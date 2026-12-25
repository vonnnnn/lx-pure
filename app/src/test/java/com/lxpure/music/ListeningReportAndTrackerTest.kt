package com.lxpure.music

import androidx.room.DatabaseConfiguration
import androidx.room.InvalidationTracker
import androidx.sqlite.db.SupportSQLiteDatabase
import androidx.sqlite.db.SupportSQLiteOpenHelper
import com.lxpure.music.core.player.PlayerController
import com.lxpure.music.data.local.AppDatabase
import com.lxpure.music.data.local.DownloadDao
import com.lxpure.music.data.local.FavoriteDao
import com.lxpure.music.data.local.HistoryDao
import com.lxpure.music.data.local.ListeningEventDao
import com.lxpure.music.data.local.ListeningEventEntity
import com.lxpure.music.data.local.ListeningLegacySnapshotDao
import com.lxpure.music.data.local.ListeningLegacySnapshotEntity
import com.lxpure.music.data.local.ListeningSnapshotMetaEntity
import com.lxpure.music.data.local.PlaylistDao
import com.lxpure.music.data.local.SearchHistoryDao
import com.lxpure.music.data.local.UserApiDao
import com.lxpure.music.data.repository.LibraryRepository
import kotlinx.coroutines.flow.emptyFlow
import com.lxpure.music.domain.model.LegacyHistoryRecord
import com.lxpure.music.domain.model.ListeningEvent
import com.lxpure.music.domain.model.ListeningReportBuilder
import com.lxpure.music.domain.model.ListeningReportPeriod
import com.lxpure.music.domain.model.ListeningSessionTracker
import com.lxpure.music.domain.model.MAX_SINGLE_SESSION_MS
import com.lxpure.music.domain.model.MAX_TICK_DELTA_MS
import com.lxpure.music.domain.model.MIN_EFFECTIVE_LISTEN_MS
import com.lxpure.music.domain.model.MusicSource
import com.lxpure.music.domain.model.Track
import com.lxpure.music.ui.report.computeAnnualPosterHeight
import com.lxpure.music.ui.report.computeMonthlyPosterHeight
import com.lxpure.music.ui.report.computeTodayPosterHeight
import com.lxpure.music.ui.report.computeTrackCompletionDots
import com.lxpure.music.ui.report.formatTrackCompletionLabel
import com.lxpure.music.ui.report.ListeningReportPosterRenderer
import com.lxpure.music.ui.report.QrCodeMatrix
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.lang.reflect.Proxy
import java.time.LocalDateTime
import java.time.ZoneId

class ListeningReportAndTrackerTest {

    private val shanghaiZone: ZoneId = ZoneId.of("Asia/Shanghai")

    private fun epochAt(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int = 0
    ): Long = LocalDateTime.of(year, month, day, hour, minute)
        .atZone(shanghaiZone)
        .toInstant()
        .toEpochMilli()

    private fun makeTrack(
        id: String,
        title: String = "Track $id",
        artist: String = "Artist $id",
        album: String = "Album $id",
        source: MusicSource = MusicSource.WY,
        durationMs: Long = 210_000L,
        coverUrl: String? = "https://example.com/$id.jpg"
    ) = Track(
        id = id,
        title = title,
        artist = artist,
        album = album,
        source = source,
        songmid = id,
        durationMs = durationMs,
        coverUrl = coverUrl
    )

    private fun makeEvent(
        trackId: String,
        title: String = "Title $trackId",
        artist: String = "Artist $trackId",
        sourceCode: String = "wy",
        durationMs: Long = 210_000L,
        listenedMs: Long = 180_000L,
        year: Int = 2026,
        month: Int = 12,
        day: Int = 25,
        hour: Int = 20,
        coverUrl: String? = "https://example.com/$trackId.jpg"
    ): ListeningEvent {
        val startedAt = epochAt(year, month, day, hour)
        val dayKey = "%04d-%02d-%02d".format(year, month, day)
        val monthKey = "%04d-%02d".format(year, month)
        return ListeningEvent(
            trackId = trackId,
            title = title,
            artist = artist,
            album = "Album",
            coverUrl = coverUrl,
            sourceCode = sourceCode,
            durationMs = durationMs,
            listenedMs = listenedMs,
            startedAt = startedAt,
            dayKey = dayKey,
            monthKey = monthKey,
            year = year,
            hourOfDay = hour
        )
    }

    // ─────────────────────────────────────────────────────────────────────────────
    // 1. ListeningSessionTracker tests
    // ─────────────────────────────────────────────────────────────────────────────

    @Test
    fun trackerFiltersQuickSkipUnder15Seconds() {
        val tracker = ListeningSessionTracker()
        val track = makeTrack("wy_1", durationMs = 200_000L)
        val startEpoch = epochAt(2026, 12, 25, 23, 15)

        var mono = 1_000L
        assertNull(tracker.onPlayingTick(track, mono, startEpoch, shanghaiZone))
        repeat(14) {
            mono += 1_000L
            assertNull(tracker.onPlayingTick(track, mono, startEpoch + mono, shanghaiZone))
        }
        assertEquals(14_000L, tracker.currentAccumulatedMs())
        assertTrue(tracker.currentAccumulatedMs() < MIN_EFFECTIVE_LISTEN_MS)
        assertNull(tracker.flush(startEpoch + 15_000L, shanghaiZone))
    }

    @Test
    fun trackerSettlesValidEventWithDeterministicDateKeys() {
        val tracker = ListeningSessionTracker()
        val track = makeTrack("wy_2", title = "夜曲", artist = "周杰伦", durationMs = 226_000L)
        val startEpoch = epochAt(2026, 12, 25, 23, 45)

        var mono = 0L
        tracker.onPlayingTick(track, mono, startEpoch, shanghaiZone)
        repeat(15) {
            mono += 1_000L
            tracker.onPlayingTick(track, mono, startEpoch + mono, shanghaiZone)
        }

        val settled = tracker.flush(startEpoch + 20_000L, shanghaiZone)
        assertNotNull(settled)
        assertEquals("wy_2", settled!!.trackId)
        assertEquals("夜曲", settled.title)
        assertEquals("周杰伦", settled.artist)
        assertEquals(15_000L, settled.listenedMs)
        assertEquals("2026-12-25", settled.dayKey)
        assertEquals("2026-12", settled.monthKey)
        assertEquals(2026, settled.year)
        assertEquals(23, settled.hourOfDay)
        // Second flush after reset returns null
        assertNull(tracker.flush(startEpoch + 25_000L, shanghaiZone))
    }

    @Test
    fun trackerAccumulatesAcrossPauseAndResumeWithoutCountingPausedGap() {
        val tracker = ListeningSessionTracker()
        val track = makeTrack("wy_pause", durationMs = 210_000L)
        val startEpoch = epochAt(2026, 12, 25, 8, 30)

        var mono = 0L
        tracker.onPlayingTick(track, mono, startEpoch, shanghaiZone)
        repeat(10) {
            mono += 1_000L
            tracker.onPlayingTick(track, mono, startEpoch + mono, shanghaiZone)
        }
        assertEquals(10_000L, tracker.currentAccumulatedMs())

        // Pause for 5 full minutes
        tracker.onPaused(mono)
        mono += 300_000L

        // Resume on same track: first tick re-anchors without counting the 5-minute pause
        tracker.onPlayingTick(track, mono, startEpoch + mono, shanghaiZone)
        assertEquals(10_000L, tracker.currentAccumulatedMs())

        repeat(8) {
            mono += 1_000L
            tracker.onPlayingTick(track, mono, startEpoch + mono, shanghaiZone)
        }
        assertEquals(18_000L, tracker.currentAccumulatedMs())

        val settled = tracker.flush(startEpoch + mono, shanghaiZone)
        assertNotNull(settled)
        assertEquals(18_000L, settled!!.listenedMs)
    }

    @Test
    fun trackerClampsSleepOrClockJumpDeltaAndSingleSessionMax() {
        val tracker = ListeningSessionTracker()
        val track = makeTrack("wy_jump", durationMs = 240_000L)
        val startEpoch = epochAt(2026, 12, 25, 14, 0)

        tracker.onPlayingTick(track, 10_000L, startEpoch, shanghaiZone)
        // Simulate 10-minute device deep sleep jump in a single tick
        tracker.onPlayingTick(track, 610_000L, startEpoch + 600_000L, shanghaiZone)
        assertEquals(MAX_TICK_DELTA_MS, tracker.currentAccumulatedMs())
        // Negative monotonic jitter is clamped to 0
        tracker.onPlayingTick(track, 500_000L, startEpoch + 601_000L, shanghaiZone)
        assertEquals(MAX_TICK_DELTA_MS, tracker.currentAccumulatedMs())
        assertNull(tracker.flush(startEpoch + 602_000L, shanghaiZone))

        // Verify 4-hour session cap (14_400_000L): 2-hour session NOT truncated, 5-hour session clamped to 4 hours
        assertEquals(14_400_000L, MAX_SINGLE_SESSION_MS)
        var mono = 0L
        tracker.onPlayingTick(track, mono, startEpoch, shanghaiZone)
        repeat(3_600) { // 3600 * 2s = 7,200s = 2 hours (must NOT be truncated)
            mono += MAX_TICK_DELTA_MS
            tracker.onPlayingTick(track, mono, startEpoch + mono, shanghaiZone)
        }
        val twoHourSession = tracker.flush(startEpoch + mono, shanghaiZone)
        assertNotNull(twoHourSession)
        assertEquals(7_200_000L, twoHourSession!!.listenedMs)

        mono = 0L
        tracker.onPlayingTick(track, mono, startEpoch, shanghaiZone)
        repeat(9_000) { // 9000 * 2s = 18,000s = 5 hours (> 4h cap)
            mono += MAX_TICK_DELTA_MS
            tracker.onPlayingTick(track, mono, startEpoch + mono, shanghaiZone)
        }
        val capped = tracker.flush(startEpoch + mono, shanghaiZone)
        assertNotNull(capped)
        assertEquals(MAX_SINGLE_SESSION_MS, capped!!.listenedMs)
    }

    @Test
    fun trackerDiscardActiveSessionDropsInFlightProgressWithoutEmittingEvent() {
        val tracker = ListeningSessionTracker()
        val track = makeTrack("wy_discard", durationMs = 240_000L)
        val startEpoch = epochAt(2026, 12, 25, 16, 0)

        var mono = 0L
        tracker.onPlayingTick(track, mono, startEpoch, shanghaiZone)
        repeat(45) {
            mono += 1_000L
            tracker.onPlayingTick(track, mono, startEpoch + mono, shanghaiZone)
        }
        assertEquals(45_000L, tracker.currentAccumulatedMs())

        tracker.discardActiveSession()

        assertEquals(0L, tracker.currentAccumulatedMs())
        assertNull(tracker.checkpointIfEffective(shanghaiZone))
        assertNull(tracker.flush(startEpoch + mono + 1_000L, shanghaiZone))
    }

    @Test
    fun playerControllerDurationPriorityPrefersDecodedDurationOverApiMetadata() {
        // 1. Connected MediaController decoded duration wins over stale API metadata
        assertEquals(
            242_500L,
            PlayerController.resolveActiveTrackDurationOrLastPos(
                controllerDurationMs = 242_500L,
                progressDurationMs = 240_000L,
                stateDurationMs = 238_000L,
                trackMetadataDurationMs = 180_000L,
                progressPositionMs = 120_000L
            )
        )
        // 2. Live progress decoded duration wins when controller duration unavailable
        assertEquals(
            240_000L,
            PlayerController.resolveActiveTrackDurationOrLastPos(
                controllerDurationMs = null,
                progressDurationMs = 240_000L,
                stateDurationMs = 238_000L,
                trackMetadataDurationMs = 180_000L,
                progressPositionMs = 120_000L
            )
        )
        // 3. State duration wins over track metadata duration
        assertEquals(
            238_000L,
            PlayerController.resolveActiveTrackDurationOrLastPos(
                controllerDurationMs = -1L,
                progressDurationMs = 0L,
                stateDurationMs = 238_000L,
                trackMetadataDurationMs = 180_000L,
                progressPositionMs = 120_000L
            )
        )
        // 4. Track metadata duration wins over last progress position
        assertEquals(
            180_000L,
            PlayerController.resolveActiveTrackDurationOrLastPos(
                controllerDurationMs = null,
                progressDurationMs = 0L,
                stateDurationMs = 0L,
                trackMetadataDurationMs = 180_000L,
                progressPositionMs = 120_000L
            )
        )
        // 5. Fallback to progress position when all durations are missing
        assertEquals(
            120_000L,
            PlayerController.resolveActiveTrackDurationOrLastPos(
                controllerDurationMs = null,
                progressDurationMs = 0L,
                stateDurationMs = 0L,
                trackMetadataDurationMs = 0L,
                progressPositionMs = 120_000L
            )
        )
        // 6. Null when no positive value is available
        assertNull(
            PlayerController.resolveActiveTrackDurationOrLastPos(
                controllerDurationMs = null,
                progressDurationMs = 0L,
                stateDurationMs = 0L,
                trackMetadataDurationMs = null,
                progressPositionMs = 0L
            )
        )
    }

    @Test
    fun trackerHonorsShortTrackHalfDurationThreshold() {
        val tracker = ListeningSessionTracker()
        val short20s = makeTrack("wy_short20", durationMs = 20_000L)
        val startEpoch = epochAt(2026, 12, 25, 12, 0)

        // 9s < 10s threshold -> filtered out
        var mono = 0L
        tracker.onPlayingTick(short20s, mono, startEpoch, shanghaiZone)
        repeat(9) {
            mono += 1_000L
            tracker.onPlayingTick(short20s, mono, startEpoch + mono, shanghaiZone)
        }
        assertNull(tracker.flush(startEpoch + mono, shanghaiZone))

        // 10s >= 10s threshold -> settled
        mono = 0L
        tracker.onPlayingTick(short20s, mono, startEpoch, shanghaiZone)
        repeat(10) {
            mono += 1_000L
            tracker.onPlayingTick(short20s, mono, startEpoch + mono, shanghaiZone)
        }
        val settled = tracker.flush(startEpoch + mono, shanghaiZone)
        assertNotNull(settled)
        assertEquals(10_000L, settled!!.listenedMs)

        // Ultra-short 4s track has floor threshold 3s
        assertEquals(3_000L, ListeningSessionTracker.effectiveThresholdMs(4_000L))
    }

    @Test
    fun trackerTrackSwitchFlushesPreviousAndStartsNextWithImprovedMetadata() {
        val tracker = ListeningSessionTracker()
        val trackAInitial = makeTrack("wy_a", title = "A", coverUrl = null, durationMs = 0L)
        val trackAEnriched = makeTrack("wy_a", title = "A", coverUrl = "https://cdn/a.jpg", durationMs = 180_000L)
        val trackB = makeTrack("tx_b", title = "B", source = MusicSource.TX, durationMs = 200_000L)
        val startEpoch = epochAt(2026, 12, 25, 19, 0)

        var mono = 0L
        assertNull(tracker.onPlayingTick(trackAInitial, mono, startEpoch, shanghaiZone))
        repeat(16) {
            mono += 1_000L
            assertNull(tracker.onPlayingTick(trackAEnriched, mono, startEpoch + mono, shanghaiZone))
        }

        // Switching to Track B immediately settles Track A and initializes Track B
        mono += 1_000L
        val flushedA = tracker.onPlayingTick(trackB, mono, startEpoch + mono, shanghaiZone)
        assertNotNull(flushedA)
        assertEquals("wy_a", flushedA!!.trackId)
        assertEquals("https://cdn/a.jpg", flushedA.coverUrl)
        assertEquals(180_000L, flushedA.durationMs)
        assertEquals(16_000L, flushedA.listenedMs)
        assertEquals(0L, tracker.currentAccumulatedMs())

        // Checkpoint preserves sub-threshold progress on Track B
        repeat(10) {
            mono += 1_000L
            tracker.onPlayingTick(trackB, mono, startEpoch + mono, shanghaiZone)
        }
        assertNull(tracker.checkpointIfEffective(shanghaiZone))
        assertEquals(10_000L, tracker.currentAccumulatedMs())

        repeat(6) {
            mono += 1_000L
            tracker.onPlayingTick(trackB, mono, startEpoch + mono, shanghaiZone)
        }
        val checkpointB = tracker.checkpointIfEffective(shanghaiZone)
        assertNotNull(checkpointB)
        assertEquals("tx_b", checkpointB!!.trackId)
        assertEquals(16_000L, checkpointB.listenedMs)
        // Session remains active after non-destructive checkpoint
        assertEquals(16_000L, tracker.currentAccumulatedMs())
    }

    @Test
    fun checkpointAndFlushPreserveSingleSessionKeyWithoutDoubleCountingPlays() {
        val tracker = ListeningSessionTracker()
        val track = makeTrack("wy_bg", title = "青花瓷", artist = "周杰伦", durationMs = 238_000L)
        val startEpoch = epochAt(2026, 12, 25, 15, 0)

        var mono = 0L
        tracker.onPlayingTick(track, mono, startEpoch, shanghaiZone)
        repeat(30) {
            mono += 1_000L
            tracker.onPlayingTick(track, mono, startEpoch + mono, shanghaiZone)
        }

        // First checkpoint after 30s emits snapshot with original startedAt
        val checkpoint1 = tracker.checkpointIfEffective(shanghaiZone)
        assertNotNull(checkpoint1)
        assertEquals(startEpoch, checkpoint1!!.startedAt)
        assertEquals(30_000L, checkpoint1.listenedMs)
        assertEquals(30_000L, tracker.currentAccumulatedMs())

        // Immediate duplicate checkpoint (screen lock / onStop / opening report) returns null
        assertNull(tracker.checkpointIfEffective(shanghaiZone))

        // Continue playing another 30s on the same active session
        repeat(30) {
            mono += 1_000L
            tracker.onPlayingTick(track, mono, startEpoch + mono, shanghaiZone)
        }
        val finalFlushed = tracker.flush(startEpoch + mono, shanghaiZone)
        assertNotNull(finalFlushed)
        assertEquals(startEpoch, finalFlushed!!.startedAt)
        assertEquals(60_000L, finalFlushed.listenedMs)

        // Simulate in-place Room upsert keyed by (trackId, startedAt) via ListeningEventDao contract
        val table = LinkedHashMap<Long, ListeningEventEntity>()
        var nextAutoId = 1L
        val fakeDao = object : ListeningEventDao {
            override suspend fun insert(entity: ListeningEventEntity): Long {
                val id = if (entity.id == 0L) nextAutoId++ else entity.id
                table[id] = entity.copy(id = id)
                return id
            }

            override suspend fun findIdBySession(trackId: String, startedAt: Long): Long? =
                table.values.firstOrNull { it.trackId == trackId && it.startedAt == startedAt }?.id

            override suspend fun countAll(): Int = table.size
            override suspend fun getAllOnce(): List<ListeningEventEntity> = table.values.toList()
            override suspend fun getByYearOnce(year: Int): List<ListeningEventEntity> = table.values.filter { it.year == year }
            override suspend fun getByMonthOnce(monthKey: String): List<ListeningEventEntity> = table.values.filter { it.monthKey == monthKey }
            override suspend fun getByDayOnce(dayKey: String): List<ListeningEventEntity> = table.values.filter { it.dayKey == dayKey }
            override suspend fun pruneOlderThan(keepLimit: Int) = Unit
            override suspend fun clearAll() = table.clear()
        }

        kotlinx.coroutines.runBlocking {
            for (ev in listOf(checkpoint1, finalFlushed)) {
                val existingId = fakeDao.findIdBySession(ev.trackId, ev.startedAt)
                fakeDao.insert(ListeningEventEntity.fromDomain(ev).copy(id = existingId ?: 0L))
            }
        }

        // Deduplicated in-place: strictly 1 ledger row with final 60s duration (NEVER 2 plays / 90s)
        assertEquals(1, table.size)
        val persistedEvents = table.values.map { it.toDomain() }
        val report = ListeningReportBuilder.build(
            period = ListeningReportPeriod.TODAY,
            events = persistedEvents,
            nowEpochMs = startEpoch + 120_000L,
            zoneId = shanghaiZone
        )
        assertEquals(1, report.totalPlayCount)
        assertEquals(60_000L, report.totalListenedMs)
        assertEquals(1, report.topTracks.first().playCount)
    }

    @Test
    fun singleLoopCompletionsProduceDistinctSessionsAndTriggerRepeatPersona() {
        val tracker = ListeningSessionTracker()
        val loopTrack = makeTrack("wy_loop", title = "反方向的钟", artist = "周杰伦", durationMs = 240_000L)
        // Use 10:00 (neutral hour outside 22..4, 5..9, 12..17, 18..21) so repeat loyalty persona is resolved
        val baseEpoch = epochAt(2026, 12, 25, 10, 0)

        val settledEvents = mutableListOf<ListeningEvent>()
        var mono = 0L
        var epoch = baseEpoch
        repeat(5) {
            tracker.onPlayingTick(loopTrack, mono, epoch, shanghaiZone)
            repeat(20) {
                mono += 1_000L
                epoch += 1_000L
                tracker.onPlayingTick(loopTrack, mono, epoch, shanghaiZone)
            }
            // Simulate PlayerController DISCONTINUITY_REASON_AUTO_TRANSITION SINGLE_LOOP flush
            val settled = tracker.flush(epoch, shanghaiZone)
            assertNotNull(settled)
            settledEvents.add(settled!!)
            mono += 1_000L
            epoch += 1_000L
        }

        assertEquals(5, settledEvents.size)
        assertEquals(5, settledEvents.map { it.startedAt }.distinct().size)

        val report = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = settledEvents,
            nowEpochMs = epoch,
            zoneId = shanghaiZone
        )
        assertEquals(5, report.totalPlayCount)
        assertEquals(5, report.topTracks.first().playCount)
        assertEquals(100_000L, report.totalListenedMs)
        assertEquals("专情单曲循环家", report.persona.title)
        assertEquals(0xFFFB7185L, report.persona.accentHex)
    }

    @Test
    fun trackerCreditsFullPlaybackAcrossFrozenScreenOffUiTimer() {
        val tracker = ListeningSessionTracker()
        val track = makeTrack("wy_bg_full", title = "晴天", artist = "周杰伦", durationMs = 210_000L)
        val startEpoch = epochAt(2026, 12, 25, 22, 30)

        // Anchor session at (mono=0, pos=0), then simulate HyperOS/Doze freezing UI ticks for 210s
        assertNull(tracker.onPlayingTick(track, nowMonotonicMs = 0L, nowEpochMs = startEpoch, zoneId = shanghaiZone, positionMs = 0L))
        val settled = tracker.flush(
            nowEpochMs = startEpoch + 210_000L,
            zoneId = shanghaiZone,
            nowMonotonicMs = 210_000L,
            finalPositionMs = 210_000L
        )
        assertNotNull(settled)
        assertEquals(210_000L, settled!!.listenedMs)
        assertEquals("wy_bg_full", settled.trackId)

        // Also verify lock-screen/earbud pause after 120s frozen UI timer banks full 120s
        val pauseTrack = makeTrack("wy_bg_pause", durationMs = 240_000L)
        tracker.onPlayingTick(pauseTrack, nowMonotonicMs = 0L, nowEpochMs = startEpoch, zoneId = shanghaiZone, positionMs = 0L)
        tracker.onPaused(nowMonotonicMs = 120_000L, positionMs = 120_000L)
        assertEquals(120_000L, tracker.currentAccumulatedMs())
        val afterPause = tracker.checkpointIfEffective(zoneId = shanghaiZone)
        assertNotNull(afterPause)
        assertEquals(120_000L, afterPause!!.listenedMs)
    }

    @Test
    fun trackerPreventsSeekForwardAndDeviceSleepInflation() {
        val startEpoch = epochAt(2026, 12, 25, 14, 0)
        val track = makeTrack("wy_seek", durationMs = 240_000L)

        // 1. Explicit forward seek from 5s -> 200s after 3s wall playback banks only 3s, NOT 195s
        val seekTracker = ListeningSessionTracker()
        seekTracker.onPlayingTick(track, nowMonotonicMs = 0L, nowEpochMs = startEpoch, zoneId = shanghaiZone, positionMs = 2_000L)
        seekTracker.onSeeked(oldPositionMs = 5_000L, newPositionMs = 200_000L, nowMonotonicMs = 3_000L)
        assertEquals(3_000L, seekTracker.currentAccumulatedMs())
        // Subsequent normal 1s tick adds 1s (total 4s)
        seekTracker.onPlayingTick(track, nowMonotonicMs = 4_000L, nowEpochMs = startEpoch + 4_000L, zoneId = shanghaiZone, positionMs = 201_000L)
        assertEquals(4_000L, seekTracker.currentAccumulatedMs())

        // 2. Direct unannounced jump to 200s after 3s wallDelta NEVER inflates by 195s
        val rawJumpTracker = ListeningSessionTracker()
        rawJumpTracker.onPlayingTick(track, nowMonotonicMs = 0L, nowEpochMs = startEpoch, zoneId = shanghaiZone, positionMs = 5_000L)
        rawJumpTracker.onPlayingTick(track, nowMonotonicMs = 3_000L, nowEpochMs = startEpoch + 3_000L, zoneId = shanghaiZone, positionMs = 200_000L)
        assertTrue(
            "Expected wall-bounded credit (<= 7500ms), got ${rawJumpTracker.currentAccumulatedMs()}",
            rawJumpTracker.currentAccumulatedMs() <= 7_500L
        )
        assertNull(rawJumpTracker.flush(startEpoch + 3_000L, shanghaiZone))

        // 3. 10-minute device sleep with stalled position (posDelta = 0) adds 0ms
        val sleepTracker = ListeningSessionTracker()
        sleepTracker.onPlayingTick(track, nowMonotonicMs = 0L, nowEpochMs = startEpoch, zoneId = shanghaiZone, positionMs = 10_000L)
        sleepTracker.onPlayingTick(track, nowMonotonicMs = 600_000L, nowEpochMs = startEpoch + 600_000L, zoneId = shanghaiZone, positionMs = 10_000L)
        assertEquals(0L, sleepTracker.currentAccumulatedMs())
    }

    // ─────────────────────────────────────────────────────────────────────────────
    // 2. ListeningReportBuilder tests
    // ─────────────────────────────────────────────────────────────────────────────

    @Test
    fun builderAggregatesExactLedgerAcrossPeriodsStreaksHoursMonthsAndArtists() {
        val nowEpoch = epochAt(2026, 12, 25, 21, 0)
        val fullTrack1 = makeTrack(
            id = "wy_1",
            title = "千里之外",
            artist = "周杰伦 / 费玉清",
            source = MusicSource.WY,
            coverUrl = "https://img/qlzw.jpg"
        )
        val events = listOf(
            // Cross-month 4-day streak: Jan 30, Jan 31, Feb 1, Feb 2
            makeEvent("wy_1", title = "千里之外", artist = "周杰伦 / 费玉清", listenedMs = 240_000L, year = 2026, month = 1, day = 30, hour = 23),
            makeEvent("wy_1", title = "千里之外", artist = "周杰伦 / 费玉清", listenedMs = 240_000L, year = 2026, month = 1, day = 31, hour = 23),
            makeEvent("wy_2", title = "晴天", artist = "周杰伦", listenedMs = 240_000L, year = 2026, month = 2, day = 1, hour = 15),
            makeEvent("tx_3", title = "Back in Black", artist = "AC/DC", sourceCode = "tx", listenedMs = 180_000L, year = 2026, month = 2, day = 2, hour = 8),
            // December events (also includes today Dec 25)
            makeEvent("wy_1", title = "千里之外", artist = "周杰伦 / 费玉清", listenedMs = 300_000L, year = 2026, month = 12, day = 24, hour = 23),
            makeEvent("wy_1", title = "千里之外", artist = "周杰伦 / 费玉清", listenedMs = 300_000L, year = 2026, month = 12, day = 25, hour = 23),
            makeEvent("kw_4", title = "深夜电台", artist = "陈奕迅 (feat. 王菲)", sourceCode = "kw", listenedMs = 180_000L, year = 2026, month = 12, day = 25, hour = 1),
            makeEvent("wy_unknown", title = "本地录音", artist = "未知歌手", listenedMs = 60_000L, year = 2026, month = 12, day = 25, hour = 15),
            // Previous year event (must be excluded from 2026 YEAR report)
            makeEvent("wy_old", title = "旧曲", artist = "旧人", listenedMs = 600_000L, year = 2025, month = 12, day = 31, hour = 22)
        )

        val yearReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = events,
            knownTracks = listOf(fullTrack1),
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )

        assertTrue(yearReport.hasData)
        assertFalse(yearReport.isEstimatedFromLegacy)
        assertTrue(yearReport.hasPreciseHourlyData)
        assertEquals("2026 年度", yearReport.periodLabel)
        assertEquals(2026, yearReport.year)
        assertEquals(8, yearReport.totalPlayCount)
        assertEquals(1_740_000L, yearReport.totalListenedMs)
        assertEquals(5, yearReport.uniqueTrackCount)
        assertEquals(6, yearReport.activeDays)
        assertEquals(4, yearReport.longestStreakDays)

        // Top Track #1
        assertEquals("wy_1", yearReport.topTracks.first().track.id)
        assertEquals(4, yearReport.topTracks.first().playCount)
        assertEquals("https://img/qlzw.jpg", yearReport.topTracks.first().track.coverUrl)

        // Multi-artist splitting: 周杰伦, 费玉清, AC/DC, 陈奕迅, 王菲 (unknown placeholder excluded since real artists exist)
        assertEquals(5, yearReport.uniqueArtistCount)
        assertEquals("周杰伦", yearReport.topArtists.first().name)
        assertEquals(5, yearReport.topArtists.first().playCount)
        assertEquals(2, yearReport.topArtists.first().distinctTracks)
        assertTrue(yearReport.topArtists.any { it.name == "费玉清" })
        assertTrue(yearReport.topArtists.any { it.name == "AC/DC" })

        // Hourly 24 buckets, peak hour 23, late night track
        assertEquals(24, yearReport.hourlyMinutes.size)
        assertEquals(23, yearReport.peakHour)
        assertEquals("深夜 23:00", yearReport.peakHourLabel)
        assertNotNull(yearReport.lateNightTrack)
        assertEquals("wy_1", yearReport.lateNightTrack!!.track.id)

        // Monthly 12 buckets, peak month 12 (300k + 300k + 180k + 60k = 840k > Jan 480k)
        assertEquals(12, yearReport.monthlyMinutes.size)
        assertEquals(12, yearReport.peakMonth)
        assertTrue(yearReport.monthlyMinutes[0] > 0)
        assertTrue(yearReport.monthlyMinutes[1] > 0)
        assertTrue(yearReport.monthlyMinutes[11] > yearReport.monthlyMinutes[0])

        // Platform shares
        assertEquals(3, yearReport.platformShares.size)
        assertEquals("wy", yearReport.platformShares.first().sourceCode)
        assertEquals("网易云音乐", yearReport.platformShares.first().label)

        // MONTH filter only sees December 2026 (4 events)
        val monthReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.MONTH,
            events = events,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("2026年12月", monthReport.periodLabel)
        assertEquals(4, monthReport.totalPlayCount)
        assertEquals(2, monthReport.activeDays)
        assertEquals(2, monthReport.longestStreakDays)

        // TODAY filter only sees 2026-12-25 (3 events)
        val todayReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.TODAY,
            events = events,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("12月25日 · 今日", todayReport.periodLabel)
        assertEquals(3, todayReport.totalPlayCount)
        assertEquals(1, todayReport.activeDays)
    }

    @Test
    fun builderColdStartLegacyFallbackIsHonestAndNeverLeaksOldPlaysIntoToday() {
        val nowEpoch = epochAt(2026, 12, 25, 16, 0)
        val yesterdayEpoch = epochAt(2026, 12, 24, 20, 0)
        val lastMonthEpoch = epochAt(2026, 11, 10, 14, 0)
        val lastYearEpoch = epochAt(2025, 8, 15, 12, 0)

        val trackToday = makeTrack("wy_today", title = "今日零秒跳过", artist = "歌手甲", durationMs = 200_000L)
        val trackOld = makeTrack("tx_old", title = "昨日热歌", artist = "歌手乙", source = MusicSource.TX, durationMs = 180_000L)
        val trackLastYear = makeTrack("wy_2025", title = "去年旧歌", artist = "歌手戊", durationMs = 200_000L)
        val favOnly = makeTrack("kw_fav", title = "珍藏单曲", artist = "歌手丙", source = MusicSource.KW, durationMs = 0L)

        val legacy = listOf(
            LegacyHistoryRecord(trackToday, playCount = 50, playedAt = nowEpoch - 3_600_000L),
            LegacyHistoryRecord(trackOld, playCount = 20, playedAt = yesterdayEpoch),
            LegacyHistoryRecord(makeTrack("kg_nov", source = MusicSource.KG), playCount = 10, playedAt = lastMonthEpoch),
            LegacyHistoryRecord(trackLastYear, playCount = 30, playedAt = lastYearEpoch)
        )

        // 1. TODAY is driven strictly by exact ledger events — NEVER polluted by 0s play_history rows
        val todayReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.TODAY,
            events = emptyList(),
            legacyHistory = legacy,
            favorites = listOf(favOnly),
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertFalse(todayReport.hasData)
        assertEquals(0, todayReport.totalPlayCount)

        // 2. YEAR pre-ledger history filters strictly to 2026 (excludes 2025!) and does NOT inflate unplayed favorites
        val yearReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = emptyList(),
            legacyHistory = legacy,
            favorites = listOf(favOnly),
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertTrue(yearReport.hasData)
        assertTrue(yearReport.isEstimatedFromLegacy)
        assertFalse(yearReport.hasPreciseHourlyData)
        assertEquals(3, yearReport.uniqueTrackCount) // only 2026 history tracks (excludes 2025 & unplayed fav)
        assertEquals(80, yearReport.totalPlayCount) // 50 + 20 + 10
        assertNull(yearReport.peakHour)
        assertNull(yearReport.lateNightTrack)

        // 3. YEAR falls back to favorites ONLY when 2026 has 0 history & 0 events
        val favShowcaseYear = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = emptyList(),
            legacyHistory = listOf(LegacyHistoryRecord(trackLastYear, playCount = 30, playedAt = lastYearEpoch)),
            favorites = listOf(favOnly),
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertTrue(favShowcaseYear.hasData)
        assertTrue(favShowcaseYear.isEstimatedFromLegacy)
        assertEquals(1, favShowcaseYear.uniqueTrackCount)
        assertEquals("kw_fav", favShowcaseYear.topTracks.first().track.id)

        // 4. MONTH includes only December 2026 rows, excluding November & 2025, AND caps each legacy track to 1 play
        val monthReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.MONTH,
            events = emptyList(),
            legacyHistory = legacy,
            favorites = listOf(favOnly),
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone,
            legacySnapshotYear = 2026,
            legacySnapshotMonthKey = "2026-12"
        )
        assertTrue(monthReport.hasData)
        assertTrue(monthReport.isEstimatedFromLegacy)
        assertEquals(2, monthReport.uniqueTrackCount)
        assertEquals(2, monthReport.totalPlayCount)
    }

    @Test
    fun builderMergesFrozenPreUpgradeSnapshotWithExactEventsWithoutAmnesiaCliffOrQuickSkipInflation() {
        val preUpgradeEpoch = epochAt(2026, 6, 15, 18, 0)
        val decUpgradeEpoch = epochAt(2026, 12, 18, 18, 0)
        val nowEpoch = epochAt(2026, 12, 25, 20, 0)

        val preTrackA = makeTrack("wy_pre_a", title = "老歌A", artist = "歌手A", durationMs = 200_000L)
        val preTrackB = makeTrack("wy_pre_b", title = "老歌B", artist = "歌手B", durationMs = 200_000L)
        val quickSkipTrack = makeTrack("wy_skip", title = "两秒切歌", artist = "路人", durationMs = 200_000L)

        // Frozen immutable snapshot taken at v4 upgrade: 60 pre-upgrade plays on A, 40 on B
        val frozenSnapshot = listOf(
            LegacyHistoryRecord(preTrackA, playCount = 60, playedAt = preUpgradeEpoch),
            LegacyHistoryRecord(preTrackB, playCount = 40, playedAt = decUpgradeEpoch)
        )
        // Post-ledger events: 2 real plays on B + 1 on C + 1 on D.
        // quickSkipTrack was quick-skipped 5 times (<15s) so it's in live play_history (knownTracks) only, NEVER in events/snapshot.
        val exactEvents = listOf(
            makeEvent("wy_pre_b", title = "老歌B", artist = "歌手B", listenedMs = 180_000L, year = 2026, month = 12, day = 20, hour = 10),
            makeEvent("wy_pre_b", title = "老歌B", artist = "歌手B", listenedMs = 180_000L, year = 2026, month = 12, day = 25, hour = 19),
            makeEvent("wy_new_c", title = "新歌C", artist = "歌手C", listenedMs = 180_000L, year = 2026, month = 12, day = 25, hour = 19),
            makeEvent("wy_new_d", title = "新歌D", artist = "歌手D", listenedMs = 180_000L, year = 2026, month = 12, day = 25, hour = 20)
        )

        val yearReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = exactEvents,
            legacyHistory = frozenSnapshot,
            knownTracks = listOf(preTrackA, preTrackB, quickSkipTrack),
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone,
            legacySnapshotYear = 2026,
            legacySnapshotMonthKey = "2026-12"
        )

        // Preserves ALL 100 pre-upgrade plays + 4 exact events = 104 total plays, zero quick-skip pollution
        assertTrue(yearReport.hasData)
        assertTrue(yearReport.isEstimatedFromLegacy)
        assertTrue(yearReport.hasPreciseHourlyData)
        assertEquals(104, yearReport.totalPlayCount)
        assertEquals(4, yearReport.uniqueTrackCount)
        assertFalse(yearReport.topTracks.any { it.track.id == "wy_skip" })
        assertEquals("wy_pre_a", yearReport.topTracks[0].track.id)
        assertEquals(60, yearReport.topTracks[0].playCount)
        assertEquals("wy_pre_b", yearReport.topTracks[1].track.id)
        assertEquals(42, yearReport.topTracks[1].playCount)
    }

    @Test
    fun builderPreventsJan2027RolloverLeakForMonthAndYear() {
        val dec2026Epoch = epochAt(2026, 12, 20, 18, 0)
        val jan2027Now = epochAt(2027, 1, 5, 20, 0)
        val trackA = makeTrack("wy_rollover", title = "跨年老歌", artist = "歌手A", durationMs = 210_000L)

        // Frozen snapshot from Dec 2026 has 300 pre-upgrade plays; in Jan 2027 user plays Track A once.
        val frozenSnapshot = listOf(
            LegacyHistoryRecord(trackA, playCount = 300, playedAt = dec2026Epoch)
        )
        val jan2027Events = listOf(
            makeEvent("wy_rollover", title = "跨年老歌", artist = "歌手A", listenedMs = 190_000L, year = 2027, month = 1, day = 5, hour = 19)
        )

        val janMonthReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.MONTH,
            events = jan2027Events,
            legacyHistory = frozenSnapshot,
            knownTracks = listOf(trackA),
            nowEpochMs = jan2027Now,
            zoneId = shanghaiZone,
            legacySnapshotYear = 2026,
            legacySnapshotMonthKey = "2026-12"
        )
        assertTrue(janMonthReport.hasData)
        assertFalse(janMonthReport.isEstimatedFromLegacy)
        assertEquals(1, janMonthReport.totalPlayCount)
        assertEquals(190_000L, janMonthReport.totalListenedMs)
        assertEquals(1, janMonthReport.topTracks.first().playCount)

        val year2027Report = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = jan2027Events,
            legacyHistory = frozenSnapshot,
            knownTracks = listOf(trackA),
            nowEpochMs = jan2027Now,
            zoneId = shanghaiZone,
            legacySnapshotYear = 2026,
            legacySnapshotMonthKey = "2026-12"
        )
        assertTrue(year2027Report.hasData)
        assertFalse(year2027Report.isEstimatedFromLegacy)
        assertEquals(1, year2027Report.totalPlayCount)
        assertEquals(190_000L, year2027Report.totalListenedMs)
        assertEquals(1, year2027Report.topTracks.first().playCount)
    }

    @Test
    fun builderPostLedgerQuickSkipsNeverInflateMonthOrYearPlays() {
        val nowEpoch = epochAt(2026, 12, 25, 20, 0)
        val trackX = makeTrack("wy_qs", title = "反复切歌", artist = "歌手X", durationMs = 210_000L)

        // Fresh/post-ledger: 5 quick skips (<15s) + 2 real plays -> 0 rows in frozen snapshot, 2 rows in listening_events
        val exactEvents = listOf(
            makeEvent("wy_qs", title = "反复切歌", artist = "歌手X", listenedMs = 180_000L, year = 2026, month = 12, day = 25, hour = 18),
            makeEvent("wy_qs", title = "反复切歌", artist = "歌手X", listenedMs = 200_000L, year = 2026, month = 12, day = 25, hour = 19)
        )

        val monthReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.MONTH,
            events = exactEvents,
            legacyHistory = emptyList(),
            knownTracks = listOf(trackX),
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone,
            legacySnapshotYear = 2026,
            legacySnapshotMonthKey = "2026-12"
        )
        assertEquals(2, monthReport.totalPlayCount)
        assertEquals(2, monthReport.topTracks.first().playCount)
        assertFalse(monthReport.isEstimatedFromLegacy)

        val yearReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = exactEvents,
            legacyHistory = emptyList(),
            knownTracks = listOf(trackX),
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone,
            legacySnapshotYear = 2026,
            legacySnapshotMonthKey = "2026-12"
        )
        assertEquals(2, yearReport.totalPlayCount)
        assertEquals(2, yearReport.topTracks.first().playCount)
        assertFalse(yearReport.isEstimatedFromLegacy)
    }

    @Test
    fun builderCapsUpgradeMonthLegacyContributionToOnePlayPerTrack() {
        val decEpoch = epochAt(2026, 12, 10, 12, 0)
        val nowEpoch = epochAt(2026, 12, 25, 20, 0)
        val trackHeavy = makeTrack("wy_300", title = "年度单曲", artist = "歌手重度", durationMs = 200_000L)

        val frozenSnapshot = listOf(
            LegacyHistoryRecord(trackHeavy, playCount = 300, playedAt = decEpoch)
        )

        val decMonthReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.MONTH,
            events = emptyList(),
            legacyHistory = frozenSnapshot,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone,
            legacySnapshotYear = 2026,
            legacySnapshotMonthKey = "2026-12"
        )
        assertTrue(decMonthReport.hasData)
        assertTrue(decMonthReport.isEstimatedFromLegacy)
        assertEquals(1, decMonthReport.totalPlayCount)
        assertEquals(1, decMonthReport.topTracks.first().playCount)
        assertEquals(200_000L, decMonthReport.totalListenedMs)

        // YEAR still preserves all 300 pre-upgrade plays in 2026
        val decYearReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = emptyList(),
            legacyHistory = frozenSnapshot,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone,
            legacySnapshotYear = 2026,
            legacySnapshotMonthKey = "2026-12"
        )
        assertEquals(300, decYearReport.totalPlayCount)
        assertEquals(300, decYearReport.topTracks.first().playCount)
    }

    @Test
    fun builderSuppressesColdStartFavoritesWhenUserClearedListeningData() {
        val nowEpoch = epochAt(2026, 12, 25, 20, 0)
        val favorites = listOf(
            makeTrack("fav_1", title = "收藏1"),
            makeTrack("fav_2", title = "收藏2")
        )

        val clearedYearReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = emptyList(),
            legacyHistory = emptyList(),
            favorites = favorites,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone,
            legacySnapshotYear = 2026,
            legacySnapshotMonthKey = "2026-12",
            allowColdStartFavorites = false
        )
        assertFalse(clearedYearReport.hasData)
        assertEquals(0, clearedYearReport.totalPlayCount)
        assertTrue(clearedYearReport.topTracks.isEmpty())
        assertEquals(2, clearedYearReport.favoritesCount)
    }

    @Test
    fun builderDoesNotLeakPriorMonthSnapshotIntoFutureMonthReport() {
        val marchEpoch = epochAt(2026, 3, 5, 10, 0)
        val aprilNow = epochAt(2026, 4, 1, 20, 0)
        val trackX = makeTrack("wy_x", title = "跨月热歌", artist = "歌手X", durationMs = 210_000L)

        // Snapshot taken in March 2026; viewing April 2026 MONTH gets 0 legacy contribution
        val aprilEvents = listOf(
            makeEvent("wy_x", title = "跨月热歌", artist = "歌手X", listenedMs = 190_000L, year = 2026, month = 4, day = 1, hour = 19)
        )
        val frozenSnapshot = listOf(
            LegacyHistoryRecord(trackX, playCount = 10, playedAt = marchEpoch)
        )

        val aprilReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.MONTH,
            events = aprilEvents,
            legacyHistory = frozenSnapshot,
            nowEpochMs = aprilNow,
            zoneId = shanghaiZone,
            legacySnapshotYear = 2026,
            legacySnapshotMonthKey = "2026-03"
        )

        assertTrue(aprilReport.hasData)
        assertFalse(aprilReport.isEstimatedFromLegacy)
        assertTrue(aprilReport.hasPreciseHourlyData)
        assertEquals(1, aprilReport.totalPlayCount)
        assertEquals(190_000L, aprilReport.totalListenedMs)
        assertEquals(1, aprilReport.topTracks.first().playCount)
    }

    @Test
    fun builderResolvesAllSixteenMusicPersonaArchetypesAndRichTagsDeterministically() {
        val nowEpoch = epochAt(2026, 12, 25, 18, 0)

        fun assertRichTags(tags: List<String>, personaTitle: String) {
            assertTrue("Expected 4..6 tags for $personaTitle, got $tags", tags.size in 4..6)
            assertEquals("Expected unique tags for $personaTitle, got $tags", tags.size, tags.distinct().size)
            assertTrue("Tags must be non-blank for $personaTitle", tags.all { it.isNotBlank() })
            assertFalse("Tags must not use boring 网易云主力 for $personaTitle: $tags", tags.any { it.contains("网易云主力") })
            assertFalse("Tags must not use boring 晚风 20:00 for $personaTitle: $tags", tags.any { it.matches(Regex(".*\\d{2}:00")) })
        }

        // 1. 深夜旋律守夜人 (22..4 >= 35%)
        val lateNight = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = listOf(
                makeEvent("a", hour = 23, listenedMs = 300_000L),
                makeEvent("b", hour = 1, listenedMs = 300_000L),
                makeEvent("c", hour = 14, listenedMs = 120_000L)
            ),
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("深夜旋律守夜人", lateNight.persona.title)
        assertEquals(0xFF818CF8L, lateNight.persona.accentHex)
        assertRichTags(lateNight.persona.tags, lateNight.persona.title)
        assertTrue(lateNight.persona.tags.contains("月光频段"))

        // 2. 破晓晨光唤醒师 (5..9 >= 35%)
        val morning = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = listOf(
                makeEvent("a", hour = 7, listenedMs = 300_000L),
                makeEvent("b", hour = 8, listenedMs = 300_000L),
                makeEvent("c", hour = 15, listenedMs = 120_000L)
            ),
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("破晓晨光唤醒师", morning.persona.title)
        assertEquals("通勤 07:00", morning.peakHourLabel)
        assertRichTags(morning.persona.tags, morning.persona.title)
        assertTrue(morning.persona.tags.contains("破晓序曲"))

        // 3. 午后光影漫步者 (12..17 >= 40%)
        val afternoon = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = listOf(
                makeEvent("af1", hour = 14, listenedMs = 300_000L),
                makeEvent("af2", hour = 16, listenedMs = 240_000L),
                makeEvent("af3", hour = 10, listenedMs = 120_000L)
            ),
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("午后光影漫步者", afternoon.persona.title)
        assertRichTags(afternoon.persona.tags, afternoon.persona.title)
        assertTrue(afternoon.persona.tags.contains("午后留白"))

        // 4. 晚风落日收藏家 (18..21 >= 38%)
        val evening = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = listOf(
                makeEvent("ev1", hour = 19, listenedMs = 300_000L),
                makeEvent("ev2", hour = 20, listenedMs = 240_000L),
                makeEvent("ev3", hour = 10, listenedMs = 120_000L)
            ),
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("晚风落日收藏家", evening.persona.title)
        assertRichTags(evening.persona.tags, evening.persona.title)
        assertTrue(evening.persona.tags.contains("橘色黄昏"))

        // 5. 专情单曲循环家 (neutral hour 10..11, topTrackPlays >= 5 & loyalty >= 25%)
        val repeatEvents = (1..5).map { idx ->
            makeEvent("fav_loop", title = "最爱", artist = "单曲王", hour = 10, listenedMs = 180_000L)
                .copy(startedAt = epochAt(2026, 12, 25, 10, 0) + idx * 900_000L)
        } + listOf(
            makeEvent("other_1", artist = "歌手1", hour = 11, listenedMs = 180_000L),
            makeEvent("other_2", artist = "歌手2", hour = 11, listenedMs = 180_000L)
        )
        val loyalist = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = repeatEvents,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("专情单曲循环家", loyalist.persona.title)
        assertEquals(0xFFFB7185L, loyalist.persona.accentHex)
        assertRichTags(loyalist.persona.tags, loyalist.persona.title)

        // 6. 沉浸长卷深听者 (session average >= 20m, neutral hour 10)
        val deepBase = epochAt(2026, 12, 25, 10, 0)
        val deepEvents = (0 until 4).map { idx ->
            makeEvent("deep_$idx", artist = "深听歌手$idx", durationMs = 400_000L, listenedMs = 360_000L, hour = 10)
                .copy(startedAt = deepBase + idx * 365_000L)
        }
        val deepListener = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = deepEvents,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("沉浸长卷深听者", deepListener.persona.title)
        assertRichTags(deepListener.persona.tags, deepListener.persona.title)
        assertTrue(deepListener.persona.tags.contains("慢听主义"))

        // 7. 完整主义品鉴家 (totalPlayCount >= 6 & completionRate >= 85%, short separate sessions at hour 10)
        val completionEvents = (0 until 6).map { idx ->
            makeEvent("comp_$idx", artist = "品鉴歌手$idx", durationMs = 200_000L, listenedMs = 195_000L, day = 1 + idx, hour = 10)
        }
        val perfectionist = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = completionEvents,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("完整主义品鉴家", perfectionist.persona.title)
        assertRichTags(perfectionist.persona.tags, perfectionist.persona.title)
        assertTrue(perfectionist.persona.tags.contains("高完播控"))

        // 8. 周末唱片漫游者 (hasPreciseHourlyData && totalPlayCount >= 4 && weekdayListenRatio <= 0.50, partial listens so not #7)
        // Dec 12 = Saturday, Dec 13 = Sunday, Dec 19 = Saturday, Dec 20 = Sunday
        val weekendEvents = listOf(12, 13, 19, 20).mapIndexed { idx, day ->
            makeEvent("wknd_$idx", artist = "周末歌手$idx", durationMs = 240_000L, listenedMs = 90_000L, day = day, hour = 10)
        }
        val weekendRoamer = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = weekendEvents,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("周末唱片漫游者", weekendRoamer.persona.title)
        assertRichTags(weekendRoamer.persona.tags, weekendRoamer.persona.title)
        assertTrue(weekendRoamer.persona.tags.contains("周末慢时光"))

        // 9. 工作日节拍同行者 (hasPreciseHourlyData && activeDays >= 3 && weekdayListenRatio >= 0.78)
        // Dec 7 = Mon, Dec 8 = Tue, Dec 9 = Wed
        val weekdayEvents = listOf(7, 8, 9).mapIndexed { idx, day ->
            makeEvent("wkd_$idx", artist = "通勤歌手$idx", durationMs = 240_000L, listenedMs = 90_000L, day = day, hour = 10)
        }
        val weekdayCompanion = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = weekdayEvents,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("工作日节拍同行者", weekdayCompanion.persona.title)
        assertRichTags(weekdayCompanion.persona.tags, weekdayCompanion.persona.title)

        // 10. 四季长情陪伴者 (longestStreakDays >= 7 || activeDays >= 20; balance weekday/weekend ratio 0.65 so skips #8/#9)
        // Dec 6(Sun),7(Mon),8(Tue),9(Wed),10(Thu),11(Fri),12(Sat),13(Sun) -> 8-day streak, 5 weekdays + 3 weekend days -> 5/8 = 62.5%
        val streakEvents = (6..13).mapIndexed { idx, day ->
            makeEvent("str_$idx", artist = "常伴歌手$idx", durationMs = 240_000L, listenedMs = 60_000L, day = day, hour = 10)
        }
        val fourSeasons = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = streakEvents,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("四季长情陪伴者", fourSeasons.persona.title)
        assertRichTags(fourSeasons.persona.tags, fourSeasons.persona.title)
        assertTrue(fourSeasons.persona.tags.any { it.startsWith("连听") })

        // 11. 多源声场漫游家 (platformShares.size >= 3 && lead ratio < 0.70, using legacy snapshot so hourly rules skip cleanly)
        val multiSourceLegacy = listOf(
            LegacyHistoryRecord(makeTrack("wy_ms1", artist = "源A", source = MusicSource.WY), 1, epochAt(2026, 6, 1, 10)),
            LegacyHistoryRecord(makeTrack("tx_ms2", artist = "源B", source = MusicSource.TX), 1, epochAt(2026, 6, 2, 10)),
            LegacyHistoryRecord(makeTrack("kw_ms3", artist = "源C", source = MusicSource.KW), 1, epochAt(2026, 6, 3, 10))
        )
        val multiSource = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = emptyList(),
            legacyHistory = multiSourceLegacy,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("多源声场漫游家", multiSource.persona.title)
        assertRichTags(multiSource.persona.tags, multiSource.persona.title)
        assertTrue(multiSource.persona.tags.contains("多源漫游"))

        // 12. 全星系音乐探索者 (uniqueArtistCount >= 18 || uniqueTrackCount >= 30; partial listens on 2 days to skip #7/#8/#9/#10/#11)
        val explorerEvents = (1..20).map { idx ->
            makeEvent(
                "exp_$idx",
                artist = "独立音乐人$idx",
                durationMs = 240_000L,
                listenedMs = 60_000L,
                day = if (idx <= 12) 7 else 12, // 12 weekday + 8 weekend = 0.60 weekday ratio
                hour = 10
            ).copy(startedAt = epochAt(2026, 12, if (idx <= 12) 7 else 12, 10, 0) + idx * 600_000L)
        }
        val explorer = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = explorerEvents,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("全星系音乐探索者", explorer.persona.title)
        assertRichTags(explorer.persona.tags, explorer.persona.title)
        assertTrue(explorer.persona.tags.contains("广听探索"))

        // 13. 挚爱歌手头号拥趸 (leadArtistShare >= 0.45 && leadArtistPlays >= 4)
        val fanEvents = listOf(
            makeEvent("fan1", artist = "陈奕迅", durationMs = 240_000L, listenedMs = 60_000L, day = 7, hour = 10),
            makeEvent("fan2", artist = "陈奕迅", durationMs = 240_000L, listenedMs = 60_000L, day = 7, hour = 10).copy(startedAt = epochAt(2026, 12, 7, 10, 20)),
            makeEvent("fan3", artist = "陈奕迅", durationMs = 240_000L, listenedMs = 60_000L, day = 12, hour = 10),
            makeEvent("fan4", artist = "陈奕迅", durationMs = 240_000L, listenedMs = 60_000L, day = 12, hour = 10).copy(startedAt = epochAt(2026, 12, 12, 10, 20)),
            makeEvent("fan5", artist = "其他歌手", durationMs = 240_000L, listenedMs = 60_000L, day = 7, hour = 10).copy(startedAt = epochAt(2026, 12, 7, 10, 40))
        )
        val superFan = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = fanEvents,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("挚爱歌手头号拥趸", superFan.persona.title)
        assertRichTags(superFan.persona.tags, superFan.persona.title)
        assertTrue(superFan.persona.tags.contains("偏爱·陈奕迅"))

        // 14. 私人黑胶档案馆长 (favorites >= 30 || totalPlaylistTracksCount >= 100)
        val collector = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = listOf(
                makeEvent("c1", artist = "A", durationMs = 240_000L, listenedMs = 60_000L, day = 7, hour = 10),
                makeEvent("c2", artist = "B", durationMs = 240_000L, listenedMs = 60_000L, day = 12, hour = 10)
            ),
            favorites = (1..30).map { makeTrack("f_$it") },
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("私人黑胶档案馆长", collector.persona.title)
        assertRichTags(collector.persona.tags, collector.persona.title)
        assertTrue(collector.persona.tags.contains("珍藏成册"))

        // 15. 轻雪微光拾音人 (repeatPlayCount >= 2 && uniqueTrackCount in 1..12)
        val shimmerEvents = listOf(
            makeEvent("sh1", artist = "拾音A", durationMs = 240_000L, listenedMs = 60_000L, day = 7, hour = 10),
            makeEvent("sh1", artist = "拾音A", durationMs = 240_000L, listenedMs = 60_000L, day = 7, hour = 10).copy(startedAt = epochAt(2026, 12, 7, 10, 20)),
            makeEvent("sh2", artist = "拾音B", durationMs = 240_000L, listenedMs = 60_000L, day = 12, hour = 10),
            makeEvent("sh2", artist = "拾音B", durationMs = 240_000L, listenedMs = 60_000L, day = 12, hour = 10).copy(startedAt = epochAt(2026, 12, 12, 10, 20)),
            makeEvent("sh3", artist = "拾音C", durationMs = 240_000L, listenedMs = 60_000L, day = 7, hour = 10).copy(startedAt = epochAt(2026, 12, 7, 10, 40))
        )
        val shimmer = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = shimmerEvents,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("轻雪微光拾音人", shimmer.persona.title)
        assertRichTags(shimmer.persona.tags, shimmer.persona.title)
        assertTrue(shimmer.persona.tags.contains("重听回味派"))

        // 16. 纯粹听觉旅人 (fallback)
        val traveler = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = listOf(
                makeEvent("d1", artist = "A", durationMs = 240_000L, listenedMs = 60_000L, day = 7, hour = 10),
                makeEvent("d2", artist = "B", durationMs = 240_000L, listenedMs = 60_000L, day = 12, hour = 10)
            ),
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals("纯粹听觉旅人", traveler.persona.title)
        assertEquals(0xFF60A5FAL, traveler.persona.accentHex)
        assertRichTags(traveler.persona.tags, traveler.persona.title)
    }

    @Test
    fun builderGeneratesDistinctPersonaMatchedClosingQuotesAcrossAllPeriods() {
        val allPersonas = listOf(
            "深夜旋律守夜人",
            "破晓晨光唤醒师",
            "午后光影漫步者",
            "晚风落日收藏家",
            "专情单曲循环家",
            "沉浸长卷深听者",
            "完整主义品鉴家",
            "周末唱片漫游者",
            "工作日节拍同行者",
            "四季长情陪伴者",
            "多源声场漫游家",
            "全星系音乐探索者",
            "挚爱歌手头号拥趸",
            "私人黑胶档案馆长",
            "轻雪微光拾音人",
            "纯粹听觉旅人"
        )
        val all96RichQuotes = HashSet<String>()

        for (persona in allPersonas) {
            val todayV0 = ListeningReportBuilder.resolveClosingQuote(
                period = ListeningReportPeriod.TODAY,
                personaTitle = persona,
                topTrackTitle = "晴天",
                leadArtist = "周杰伦",
                peakMonth = 12,
                totalPlayCount = 2, // variant 0
                uniqueTrackCount = 2,
                activeDays = 2,
                year = 2026
            )
            val monthV0 = ListeningReportBuilder.resolveClosingQuote(
                period = ListeningReportPeriod.MONTH,
                personaTitle = persona,
                topTrackTitle = "晴天",
                leadArtist = "周杰伦",
                peakMonth = 12,
                totalPlayCount = 2,
                uniqueTrackCount = 2,
                activeDays = 2,
                year = 2026
            )
            val yearV0 = ListeningReportBuilder.resolveClosingQuote(
                period = ListeningReportPeriod.YEAR,
                personaTitle = persona,
                topTrackTitle = "晴天",
                leadArtist = "周杰伦",
                peakMonth = 12,
                totalPlayCount = 2,
                uniqueTrackCount = 2,
                activeDays = 2,
                year = 2026
            )

            // Flip variant parity via totalPlayCount += 1
            val todayV1 = ListeningReportBuilder.resolveClosingQuote(
                period = ListeningReportPeriod.TODAY,
                personaTitle = persona,
                topTrackTitle = "晴天",
                leadArtist = "周杰伦",
                peakMonth = 12,
                totalPlayCount = 3,
                uniqueTrackCount = 2,
                activeDays = 2,
                year = 2026
            )
            val monthV1 = ListeningReportBuilder.resolveClosingQuote(
                period = ListeningReportPeriod.MONTH,
                personaTitle = persona,
                topTrackTitle = "晴天",
                leadArtist = "周杰伦",
                peakMonth = 12,
                totalPlayCount = 3,
                uniqueTrackCount = 2,
                activeDays = 2,
                year = 2026
            )
            val yearV1 = ListeningReportBuilder.resolveClosingQuote(
                period = ListeningReportPeriod.YEAR,
                personaTitle = persona,
                topTrackTitle = "晴天",
                leadArtist = "周杰伦",
                peakMonth = 12,
                totalPlayCount = 3,
                uniqueTrackCount = 2,
                activeDays = 2,
                year = 2026
            )

            listOf(todayV0, monthV0, yearV0, todayV1, monthV1, yearV1).forEach { q ->
                assertTrue("Quote must not be blank for $persona", q.isNotBlank())
                all96RichQuotes.add(q)
            }
            assertNotEquals("TODAY & YEAR quotes must differ for $persona", todayV0, yearV0)
            assertNotEquals("TODAY & MONTH quotes must differ for $persona", todayV0, monthV0)
            assertNotEquals("MONTH & YEAR quotes must differ for $persona", monthV0, yearV0)
            assertNotEquals("TODAY & YEAR v1 quotes must differ for $persona", todayV1, yearV1)
            assertNotEquals("v0 & v1 TODAY must differ for $persona", todayV0, todayV1)
            assertNotEquals("v0 & v1 MONTH must differ for $persona", monthV0, monthV1)
            assertNotEquals("v0 & v1 YEAR must differ for $persona", yearV0, yearV1)
        }
        assertEquals("Expected all 96 curated quotes to be distinct", 96, all96RichQuotes.size)

        // End-to-end ListeningReportBuilder test: same underlying events produce distinct TODAY vs MONTH vs YEAR closingQuotes
        val nowEpoch = epochAt(2026, 12, 25, 23, 30)
        val events = listOf(
            makeEvent("wy_q1", title = "夜曲", artist = "周杰伦", listenedMs = 220_000L, year = 2026, month = 12, day = 25, hour = 23),
            makeEvent("wy_q2", title = "稻香", artist = "周杰伦", listenedMs = 200_000L, year = 2026, month = 12, day = 25, hour = 23)
        )
        val todayReport = ListeningReportBuilder.build(ListeningReportPeriod.TODAY, events, nowEpochMs = nowEpoch, zoneId = shanghaiZone)
        val monthReport = ListeningReportBuilder.build(ListeningReportPeriod.MONTH, events, nowEpochMs = nowEpoch, zoneId = shanghaiZone)
        val yearReport = ListeningReportBuilder.build(ListeningReportPeriod.YEAR, events, nowEpochMs = nowEpoch, zoneId = shanghaiZone)

        assertEquals("深夜旋律守夜人", todayReport.persona.title)
        assertEquals("深夜旋律守夜人", yearReport.persona.title)
        assertTrue(todayReport.closingQuote.isNotBlank())
        assertTrue(monthReport.closingQuote.isNotBlank())
        assertTrue(yearReport.closingQuote.isNotBlank())
        assertNotEquals(todayReport.closingQuote, yearReport.closingQuote)
        assertNotEquals(todayReport.closingQuote, monthReport.closingQuote)
        assertNotEquals(monthReport.closingQuote, yearReport.closingQuote)

        // Empty-state closing quotes (0 plays even with >= 30 favorites) are distinct and never say "每一次"
        val emptyToday = ListeningReportBuilder.build(
            ListeningReportPeriod.TODAY,
            emptyList(),
            favorites = (1..35).map { makeTrack("ef_$it") },
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        val emptyMonth = ListeningReportBuilder.build(
            ListeningReportPeriod.MONTH,
            emptyList(),
            favorites = (1..35).map { makeTrack("ef_$it") },
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        val emptyYear = ListeningReportBuilder.build(
            ListeningReportPeriod.YEAR,
            emptyList(),
            favorites = (1..35).map { makeTrack("ef_$it") },
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone,
            allowColdStartFavorites = false
        )
        listOf(emptyToday.closingQuote, emptyMonth.closingQuote, emptyYear.closingQuote).forEach { q ->
            assertTrue(q.isNotBlank())
            assertFalse("Empty quote must not emit 累计每一次: $q", q.contains("每一次"))
        }
        assertNotEquals(emptyToday.closingQuote, emptyMonth.closingQuote)
        assertNotEquals(emptyMonth.closingQuote, emptyYear.closingQuote)
        assertNotEquals(emptyToday.closingQuote, emptyYear.closingQuote)
    }

    @Test
    fun longPosterHeightsScaleDynamicallyBeyond1920WithinSafeCap() {
        val nowEpoch = epochAt(2026, 12, 25, 23, 30)
        val richEvents = (1..6).flatMap { idx ->
            listOf(
                makeEvent("t_$idx", title = "曲目$idx", artist = "歌手$idx", listenedMs = 210_000L, year = 2026, month = 12, day = 25, hour = 23)
                    .copy(startedAt = epochAt(2026, 12, 25, 22, 0) + idx * 240_000L),
                makeEvent("t_$idx", title = "曲目$idx", artist = "歌手$idx", listenedMs = 210_000L, year = 2026, month = 12, day = 20, hour = 20)
                    .copy(startedAt = epochAt(2026, 12, 20, 20, 0) + idx * 240_000L)
            )
        }

        val today = ListeningReportBuilder.build(ListeningReportPeriod.TODAY, richEvents, nowEpochMs = nowEpoch, zoneId = shanghaiZone)
        val month = ListeningReportBuilder.build(ListeningReportPeriod.MONTH, richEvents, nowEpochMs = nowEpoch, zoneId = shanghaiZone)
        val year = ListeningReportBuilder.build(ListeningReportPeriod.YEAR, richEvents, nowEpochMs = nowEpoch, zoneId = shanghaiZone)

        val todayH = computeTodayPosterHeight(today)
        val monthH = computeMonthlyPosterHeight(month)
        val yearH = computeAnnualPosterHeight(year)

        assertTrue("TODAY long poster should exceed 2200px, got $todayH", todayH in 2200..ListeningReportPosterRenderer.MAX_POSTER_HEIGHT)
        assertTrue("MONTH long poster should render all 6 full bands (>= 3300px), got $monthH", monthH in 3300..ListeningReportPosterRenderer.MAX_POSTER_HEIGHT)
        assertTrue("YEAR long poster should render full art book (>= 3400px), got $yearH", yearH in 3400..ListeningReportPosterRenderer.MAX_POSTER_HEIGHT)
    }

    @Test
    fun qrCodeMatrixEncodesOfficialReleasesUrlWithValidStructureBchAndZeroSyndromes() {
        val url = ListeningReportPosterRenderer.PROJECT_DOWNLOAD_QR_URL
        assertEquals("https://github.com/4everwrf/lx-pure/releases", url)

        val qr = QrCodeMatrix.encode(url)
        assertEquals("44-byte URL under ECC-M must select Version 4", 4, qr.version)
        assertEquals("Version 4 must be 33x33", 33, qr.size)
        assertTrue("Mask pattern must be in 0..7", qr.maskPattern in 0..7)
        val n = qr.size

        // 1. Verify all three 7x7 finder patterns and their 1-module white separators
        val finders = listOf(0 to 0, (n - 7) to 0, 0 to (n - 7))
        for ((ox, oy) in finders) {
            for (dy in -1..7) {
                for (dx in -1..7) {
                    val x = ox + dx
                    val y = oy + dy
                    if (x in 0 until n && y in 0 until n) {
                        val inFinder = dx in 0..6 && dy in 0..6
                        val expectedDark = inFinder && (
                            dx == 0 || dx == 6 || dy == 0 || dy == 6 || (dx in 2..4 && dy in 2..4)
                            )
                        assertEquals("Finder mismatch at ($x,$y)", expectedDark, qr.isDark(x, y))
                    }
                }
            }
        }

        // 2. Verify Version 4 alignment pattern at center (26, 26)
        for (dy in -2..2) {
            for (dx in -2..2) {
                val expectedDark = maxOf(kotlin.math.abs(dx), kotlin.math.abs(dy)) != 1
                assertEquals("Alignment mismatch at (${26 + dx},${26 + dy})", expectedDark, qr.isDark(26 + dx, 26 + dy))
            }
        }

        // 3. Verify timing patterns (row 6 and col 6 between 8..24)
        for (i in 8 until n - 8) {
            assertEquals("Row timing mismatch at ($i,6)", i % 2 == 0, qr.isDark(i, 6))
            assertEquals("Col timing mismatch at (6,$i)", i % 2 == 0, qr.isDark(6, i))
        }

        // 4. Verify mandatory dark module at (8, 4*version + 9 = 25)
        assertTrue("Dark module (8,25) must be dark", qr.isDark(8, 25))

        // 5. Read BOTH BCH(15,5) format copies and verify exact match, BCH remainder == 0, ECC == M (00), and mask
        var fmtCopy1 = 0
        for (i in 0..5) if (qr.isDark(8, i)) fmtCopy1 = fmtCopy1 or (1 shl i)
        if (qr.isDark(8, 7)) fmtCopy1 = fmtCopy1 or (1 shl 6)
        if (qr.isDark(8, 8)) fmtCopy1 = fmtCopy1 or (1 shl 7)
        if (qr.isDark(7, 8)) fmtCopy1 = fmtCopy1 or (1 shl 8)
        for (i in 9..14) if (qr.isDark(14 - i, 8)) fmtCopy1 = fmtCopy1 or (1 shl i)

        var fmtCopy2 = 0
        for (i in 0..7) if (qr.isDark(n - 1 - i, 8)) fmtCopy2 = fmtCopy2 or (1 shl i)
        for (i in 8..14) if (qr.isDark(8, n - 15 + i)) fmtCopy2 = fmtCopy2 or (1 shl i)

        assertEquals("Both format copies must match", fmtCopy1, fmtCopy2)
        assertEquals("Format bits must match computed mask", QrCodeMatrix.computeFormatBits(qr.maskPattern), fmtCopy1)

        val unmaskedFmt = fmtCopy1 xor 0x5412
        var bchRem = unmaskedFmt
        for (i in 4 downTo 0) {
            if (((bchRem ushr (i + 10)) and 1) != 0) bchRem = bchRem xor (0x537 shl i)
        }
        assertEquals("BCH(15,5) remainder must be 0", 0, bchRem)
        val ecLevelBits = (unmaskedFmt ushr 13) and 0x3
        val parsedMask = (unmaskedFmt ushr 10) and 0x7
        assertEquals("ECC level indicator must be 0b00 (M)", 0, ecLevelBits)
        assertEquals("Parsed mask must match matrix maskPattern", qr.maskPattern, parsedMask)

        // 6. Independent full zigzag decode + de-interleave + Reed-Solomon zero-syndrome check + payload round-trip!
        val isFunc = Array(n) { BooleanArray(n) }
        for ((ox, oy) in finders) {
            for (dy in -1..7) for (dx in -1..7) {
                val x = ox + dx
                val y = oy + dy
                if (x in 0 until n && y in 0 until n) isFunc[y][x] = true
            }
        }
        for (i in 8 until n - 8) {
            isFunc[6][i] = true
            isFunc[i][6] = true
        }
        for (dy in -2..2) for (dx in -2..2) isFunc[26 + dy][26 + dx] = true
        for (i in 0..8) {
            isFunc[8][i] = true
            isFunc[i][8] = true
        }
        for (i in (n - 8) until n) isFunc[8][i] = true
        for (i in (n - 8) until n) isFunc[i][8] = true

        val rawBits = ArrayList<Int>(807)
        var upward = true
        var right = n - 1
        while (right >= 1) {
            if (right == 6) right = 5
            for (step in 0 until n) {
                val y = if (upward) n - 1 - step else step
                for (dx in 0..1) {
                    val x = right - dx
                    if (!isFunc[y][x]) {
                        val masked = qr.isDark(x, y)
                        val bit = if (QrCodeMatrix.maskCondition(parsedMask, x, y)) !masked else masked
                        rawBits.add(if (bit) 1 else 0)
                    }
                }
            }
            upward = !upward
            right -= 2
        }
        assertEquals("Version 4 must contain exactly 807 raw data+ECC+remainder bits", 807, rawBits.size)

        val codewords = IntArray(100) { idx ->
            var v = 0
            for (b in 0 until 8) v = (v shl 1) or rawBits[idx * 8 + b]
            v
        }

        // De-interleave Version 4-M: 2 blocks × (32 data + 18 ECC)
        val blockData = Array(2) { IntArray(32) }
        val blockEcc = Array(2) { IntArray(18) }
        var pos = 0
        for (i in 0 until 32) for (b in 0 until 2) blockData[b][i] = codewords[pos++]
        for (i in 0 until 18) for (b in 0 until 2) blockEcc[b][i] = codewords[pos++]

        // Verify ALL 18 Reed-Solomon syndromes == 0 on BOTH blocks (C(alpha^k) == 0 for k in 0..17)
        for (b in 0 until 2) {
            val fullBlock = blockData[b] + blockEcc[b]
            for (k in 0 until 18) {
                val alphaK = QrCodeMatrix.gfExp[k]
                var syndrome = 0
                for (cw in fullBlock) {
                    syndrome = QrCodeMatrix.gfMul(syndrome, alphaK) xor cw
                }
                assertEquals("Non-zero RS syndrome in block $b at root alpha^$k", 0, syndrome)
            }
        }

        // Decode Byte-Mode bitstream from de-interleaved data blocks and assert exact URL match!
        val dataBits = ArrayList<Int>(64 * 8)
        for (b in 0 until 2) {
            for (cw in blockData[b]) {
                for (shift in 7 downTo 0) dataBits.add((cw ushr shift) and 1)
            }
        }
        fun readInt(offset: Int, count: Int): Int {
            var v = 0
            for (i in 0 until count) v = (v shl 1) or dataBits[offset + i]
            return v
        }
        assertEquals("Mode must be Byte Mode (0100)", 0b0100, readInt(0, 4))
        val byteLen = readInt(4, 8)
        assertEquals(url.toByteArray(Charsets.UTF_8).size, byteLen)
        val decodedBytes = ByteArray(byteLen) { idx -> readInt(12 + idx * 8, 8).toByte() }
        assertEquals(url, String(decodedBytes, Charsets.UTF_8))
    }

    @Test
    fun builderHandlesEmptyDataMissingCoverZeroDurationAndInvalidDatesSafely() {
        val nowEpoch = epochAt(2026, 12, 25, 10, 0)
        val empty = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = emptyList(),
            legacyHistory = emptyList(),
            favorites = emptyList(),
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertFalse(empty.hasData)
        assertEquals(24, empty.hourlyMinutes.size)
        assertEquals(12, empty.monthlyMinutes.size)
        assertTrue(empty.persona.tags.size in 4..6)
        assertTrue(empty.closingQuote.isNotBlank())
        assertNull(empty.peakHour)
        assertNull(empty.peakMonth)
        assertNull(empty.lateNightTrack)

        // Malformed edge event: 0 duration, null cover, unknown artist, malformed dayKey
        val weirdEvent = ListeningEvent(
            trackId = "local_0",
            title = "",
            artist = "未知歌手",
            album = "",
            coverUrl = null,
            sourceCode = "unknown_code",
            durationMs = 0L,
            listenedMs = 20_000L,
            startedAt = nowEpoch,
            dayKey = "not-a-date",
            monthKey = "2026-12",
            year = 2026,
            hourOfDay = 99
        )
        val weirdReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = listOf(weirdEvent),
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertTrue(weirdReport.hasData)
        assertEquals(1, weirdReport.totalPlayCount)
        assertEquals(24, weirdReport.hourlyMinutes.size)
        assertEquals(23, weirdReport.peakHour) // hourOfDay 99 clamped to 23
        assertEquals(1, weirdReport.uniqueArtistCount) // Unknown kept only when no real artists exist
        assertNull(weirdReport.topTracks.first().track.coverUrl)
    }

    // ─────────────────────────────────────────────────────────────────────────────
    // 3. Room MIGRATION_2_3 & Entity round-trip verification
    // ─────────────────────────────────────────────────────────────────────────────

    @Test
    fun roomMigration2To3CreatesExactListeningEventsTableAndIndices() {
        val migration = AppDatabase.MIGRATION_2_3
        assertEquals(2, migration.startVersion)
        assertEquals(3, migration.endVersion)

        val executedSql = mutableListOf<String>()
        val fakeDb = Proxy.newProxyInstance(
            SupportSQLiteDatabase::class.java.classLoader,
            arrayOf(SupportSQLiteDatabase::class.java)
        ) { _, method, args ->
            if (method.name == "execSQL" && args != null && args.isNotEmpty()) {
                executedSql.add(args[0] as String)
            }
            null
        } as SupportSQLiteDatabase

        migration.migrate(fakeDb)

        assertEquals(4, executedSql.size)
        val createTable = executedSql[0]
        assertTrue(createTable.contains("CREATE TABLE IF NOT EXISTS `listening_events`"))
        listOf(
            "`id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL",
            "`trackId` TEXT NOT NULL",
            "`title` TEXT NOT NULL",
            "`artist` TEXT NOT NULL",
            "`album` TEXT NOT NULL",
            "`coverUrl` TEXT,",
            "`sourceCode` TEXT NOT NULL",
            "`durationMs` INTEGER NOT NULL",
            "`listenedMs` INTEGER NOT NULL",
            "`startedAt` INTEGER NOT NULL",
            "`dayKey` TEXT NOT NULL",
            "`monthKey` TEXT NOT NULL",
            "`year` INTEGER NOT NULL",
            "`hourOfDay` INTEGER NOT NULL"
        ).forEach { expectedCol ->
            assertTrue("Missing column DDL: $expectedCol\nActual:\n$createTable", createTable.contains(expectedCol))
        }
        assertEquals(
            "CREATE INDEX IF NOT EXISTS `index_listening_events_year` ON `listening_events` (`year`)",
            executedSql[1]
        )
        assertEquals(
            "CREATE INDEX IF NOT EXISTS `index_listening_events_monthKey` ON `listening_events` (`monthKey`)",
            executedSql[2]
        )
        assertEquals(
            "CREATE INDEX IF NOT EXISTS `index_listening_events_dayKey` ON `listening_events` (`dayKey`)",
            executedSql[3]
        )

        // Verify domain <-> entity round-trip
        val original = makeEvent("wy_rt", title = "稻香", artist = "周杰伦", listenedMs = 195_000L)
        val roundTripped = ListeningEventEntity.fromDomain(original).toDomain()
        assertEquals(original, roundTripped)
    }

    @Test
    fun roomMigration3To4CreatesExactLegacySnapshotTablesAndFreezesHistory() {
        val migration = AppDatabase.MIGRATION_3_4
        assertEquals(3, migration.startVersion)
        assertEquals(4, migration.endVersion)

        val executedSql = mutableListOf<String>()
        val fakeDb = Proxy.newProxyInstance(
            SupportSQLiteDatabase::class.java.classLoader,
            arrayOf(SupportSQLiteDatabase::class.java)
        ) { _, method, args ->
            if (method.name == "execSQL" && args != null && args.isNotEmpty()) {
                executedSql.add(args[0] as String)
            }
            null
        } as SupportSQLiteDatabase

        migration.migrate(fakeDb)

        assertEquals(4, executedSql.size)
        val createSnapshot = executedSql[0]
        assertTrue(createSnapshot.contains("CREATE TABLE IF NOT EXISTS `listening_legacy_snapshot`"))
        listOf(
            "`trackId` TEXT NOT NULL",
            "`trackJson` TEXT NOT NULL",
            "`playCount` INTEGER NOT NULL",
            "`playedAt` INTEGER NOT NULL",
            "PRIMARY KEY(`trackId`)"
        ).forEach { expectedCol ->
            assertTrue("Missing snapshot column DDL: $expectedCol\nActual:\n$createSnapshot", createSnapshot.contains(expectedCol))
        }

        val createMeta = executedSql[1]
        assertTrue(createMeta.contains("CREATE TABLE IF NOT EXISTS `listening_snapshot_meta`"))
        listOf(
            "`id` INTEGER NOT NULL",
            "`initialized` INTEGER NOT NULL",
            "`snapshotYear` INTEGER NOT NULL",
            "`snapshotMonthKey` TEXT NOT NULL",
            "`snapshotTakenAt` INTEGER NOT NULL",
            "`clearedByUser` INTEGER NOT NULL",
            "PRIMARY KEY(`id`)"
        ).forEach { expectedCol ->
            assertTrue("Missing meta column DDL: $expectedCol\nActual:\n$createMeta", createMeta.contains(expectedCol))
        }

        val freezeSql = executedSql[2]
        assertTrue(freezeSql.contains("INSERT OR REPLACE INTO `listening_legacy_snapshot`"))
        assertTrue(freezeSql.contains("FROM `play_history` h"))
        assertTrue(freezeSql.contains("SELECT COUNT(*) FROM `listening_events` le WHERE le.`trackId` = h.`trackId`"))

        val initMetaSql = executedSql[3]
        assertTrue(initMetaSql.contains("INSERT OR REPLACE INTO `listening_snapshot_meta`"))
        assertTrue(initMetaSql.contains("strftime('%Y', 'now', 'localtime')"))
        assertTrue(initMetaSql.contains("strftime('%Y-%m', 'now', 'localtime')"))
        assertTrue(initMetaSql.contains("strftime('%s', 'now')"))
    }

    @Test
    fun repositoryRecordAndClearListeningDataContracts() {
        val table = LinkedHashMap<Long, ListeningEventEntity>()
        val snapshotRows = mutableListOf(
            ListeningLegacySnapshotEntity(
                trackId = "wy_legacy",
                trackJson = "{}",
                playCount = 12,
                playedAt = epochAt(2026, 6, 1, 12, 0)
            )
        )
        var metaRow: ListeningSnapshotMetaEntity? = null
        var nextAutoId = 1L

        val fakeListeningDao = object : ListeningEventDao {
            override suspend fun insert(entity: ListeningEventEntity): Long {
                val id = if (entity.id == 0L) nextAutoId++ else entity.id
                table[id] = entity.copy(id = id)
                return id
            }

            override suspend fun findIdBySession(trackId: String, startedAt: Long): Long? =
                table.values.firstOrNull { it.trackId == trackId && it.startedAt == startedAt }?.id

            override suspend fun countAll(): Int = table.size
            override suspend fun getAllOnce(): List<ListeningEventEntity> = table.values.toList()
            override suspend fun getByYearOnce(year: Int): List<ListeningEventEntity> = table.values.filter { it.year == year }
            override suspend fun getByMonthOnce(monthKey: String): List<ListeningEventEntity> = table.values.filter { it.monthKey == monthKey }
            override suspend fun getByDayOnce(dayKey: String): List<ListeningEventEntity> = table.values.filter { it.dayKey == dayKey }
            override suspend fun pruneOlderThan(keepLimit: Int) = Unit
            override suspend fun clearAll() = table.clear()
        }

        val fakeSnapshotDao = object : ListeningLegacySnapshotDao {
            override suspend fun getAllOnce(): List<ListeningLegacySnapshotEntity> = snapshotRows.toList()
            override suspend fun getMetaOnce(): ListeningSnapshotMetaEntity? = metaRow
            override suspend fun upsertMeta(meta: ListeningSnapshotMetaEntity) {
                metaRow = meta
            }
            override suspend fun clearAll() = snapshotRows.clear()
        }

        @Suppress("UNCHECKED_CAST")
        fun <T> emptyFlowDaoProxy(clazz: Class<T>): T =
            Proxy.newProxyInstance(clazz.classLoader, arrayOf(clazz)) { _, method, _ ->
                if (method.returnType == kotlinx.coroutines.flow.Flow::class.java) emptyFlow<Any>() else null
            } as T

        val stubDb = object : AppDatabase() {
            override fun favoriteDao(): FavoriteDao = emptyFlowDaoProxy(FavoriteDao::class.java)
            override fun playlistDao(): PlaylistDao = emptyFlowDaoProxy(PlaylistDao::class.java)
            override fun historyDao(): HistoryDao = emptyFlowDaoProxy(HistoryDao::class.java)
            override fun userApiDao(): UserApiDao = emptyFlowDaoProxy(UserApiDao::class.java)
            override fun downloadDao(): DownloadDao = emptyFlowDaoProxy(DownloadDao::class.java)
            override fun searchHistoryDao(): SearchHistoryDao = emptyFlowDaoProxy(SearchHistoryDao::class.java)
            override fun listeningEventDao(): ListeningEventDao = fakeListeningDao
            override fun listeningLegacySnapshotDao(): ListeningLegacySnapshotDao = fakeSnapshotDao
            override fun clearAllTables() = Unit
            override fun createInvalidationTracker(): InvalidationTracker =
                InvalidationTracker(this, emptyMap(), emptyMap(), "listening_events")
            override fun createOpenHelper(config: DatabaseConfiguration): SupportSQLiteOpenHelper =
                throw UnsupportedOperationException("Not used in unit test")
        }

        val repo = LibraryRepository(stubDb)
        val initialVersion = repo.listeningEventsVersion.value
        val nowEpoch = epochAt(2026, 12, 25, 20, 0)
        val checkpointEvent = makeEvent("wy_v", listenedMs = 30_000L, year = 2026, month = 12, day = 25, hour = 20)
        val finalFlushedEvent = checkpointEvent.copy(listenedMs = 60_000L)

        kotlinx.coroutines.runBlocking {
            // 0. Fresh install initialization creates meta with clearedByUser = false
            val initializedMeta = repo.ensureLegacySnapshotInitializedInternal(
                nowEpochMs = nowEpoch,
                zoneId = shanghaiZone,
                runInTransaction = { it() },
                snapshotDaoProvider = { fakeSnapshotDao }
            )
            assertTrue(initializedMeta.initialized)
            assertEquals(2026, initializedMeta.snapshotYear)
            assertEquals("2026-12", initializedMeta.snapshotMonthKey)
            assertFalse(initializedMeta.clearedByUser)

            // 1. Report-initiated checkpoint (notifyVersion = false): persists WITHOUT bumping version
            repo.recordListeningEventInternal(
                event = checkpointEvent,
                notifyVersion = false,
                runInTransaction = { it() },
                daoProvider = { fakeListeningDao }
            )
            assertEquals(1, table.size)
            assertEquals(30_000L, table.values.single().listenedMs)
            assertEquals(initialVersion, repo.listeningEventsVersion.value)

            // 2. Background flush (notifyVersion = true): upserts SAME session in-place AND increments version
            repo.recordListeningEventInternal(
                event = finalFlushedEvent,
                notifyVersion = true,
                runInTransaction = { it() },
                daoProvider = { fakeListeningDao }
            )
            assertEquals(1, table.size)
            assertEquals(60_000L, table.values.single().listenedMs)
            assertEquals(initialVersion + 1, repo.listeningEventsVersion.value)

            // 3. Clearing listening data wipes events + snapshot, marks clearedByUser = true, bumps version
            repo.clearListeningDataInternal(
                nowEpochMs = nowEpoch + 60_000L,
                zoneId = shanghaiZone,
                runInTransaction = { it() },
                eventDaoProvider = { fakeListeningDao },
                snapshotDaoProvider = { fakeSnapshotDao }
            )
            assertTrue(table.isEmpty())
            assertTrue(snapshotRows.isEmpty())
            assertNotNull(metaRow)
            assertTrue(metaRow!!.initialized)
            assertTrue(metaRow!!.clearedByUser)
            assertEquals(2026, metaRow!!.snapshotYear)
            assertEquals("2026-12", metaRow!!.snapshotMonthKey)
            assertEquals(initialVersion + 2, repo.listeningEventsVersion.value)
        }
    }

    // ─────────────────────────────────────────────────────────────────────────────
    // 4. Track Completion Ratio & Monthly/Annual Enriched Telemetry Tests
    // ─────────────────────────────────────────────────────────────────────────────

    @Test
    fun builderComputesTrueTrackCompletionIndependentlyOfOtherTracksListenedMs() {
        val nowEpoch = epochAt(2026, 12, 25, 21, 0)
        // Track A: 10x longer total listenedMs (10 completed plays x 240s = 2400s)
        val heavyTrackEvents = (0 until 10).map { idx ->
            makeEvent(
                trackId = "wy_heavy",
                title = "长听单曲",
                artist = "歌手甲",
                durationMs = 240_000L,
                listenedMs = 240_000L,
                year = 2026,
                month = 12,
                day = 25,
                hour = 10 + (idx / 2)
            ).copy(startedAt = epochAt(2026, 12, 25, 10, 0) + idx * 300_000L)
        }
        // Track B: Single completed play (>= 85% of 200s = 170s), total listenedMs is < 1/10th of Track A!
        val singleCompletedEvent = makeEvent(
            trackId = "wy_done_once",
            title = "一次完播曲",
            artist = "歌手乙",
            durationMs = 200_000L,
            listenedMs = 175_000L, // 87.5% >= 85%
            year = 2026,
            month = 12,
            day = 25,
            hour = 18
        )
        // Track C: Short track finishing within 5s of end (>= half duration)
        val shortTrackEndEvent = makeEvent(
            trackId = "wy_short_done",
            title = "短前奏",
            artist = "歌手丙",
            durationMs = 8_000L,
            listenedMs = 4_500L, // 8000 - 4500 = 3500 <= 5000 AND 4500 >= 4000
            year = 2026,
            month = 12,
            day = 25,
            hour = 19
        )
        // Track D: Partial listen only (45s of 240s = 18.75%)
        val partialEvent = makeEvent(
            trackId = "wy_partial",
            title = "只听前奏",
            artist = "歌手丁",
            durationMs = 240_000L,
            listenedMs = 45_000L,
            year = 2026,
            month = 12,
            day = 25,
            hour = 20
        )
        // Track E: Repeated partial listens (3 x 45s = 135s total, none completed) must NEVER falsely mark completed
        val repeatedPartialEvents = (0 until 3).map { idx ->
            makeEvent(
                trackId = "wy_partial_multi",
                title = "多次试听未完播",
                artist = "歌手戊",
                durationMs = 240_000L,
                listenedMs = 45_000L,
                year = 2026,
                month = 12,
                day = 25,
                hour = 20
            ).copy(startedAt = epochAt(2026, 12, 25, 20, 10) + idx * 60_000L)
        }

        val report = ListeningReportBuilder.build(
            period = ListeningReportPeriod.TODAY,
            events = heavyTrackEvents + listOf(singleCompletedEvent, shortTrackEndEvent, partialEvent) + repeatedPartialEvents,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )

        val statHeavy = report.topTracks.first { it.track.id == "wy_heavy" }
        val statDoneOnce = report.topTracks.first { it.track.id == "wy_done_once" }
        val statShortDone = report.topTracks.first { it.track.id == "wy_short_done" }
        val statPartial = report.topTracks.first { it.track.id == "wy_partial" }
        val statPartialMulti = report.topTracks.first { it.track.id == "wy_partial_multi" }

        assertEquals(10, statHeavy.completedPlayCount)
        assertEquals(1.0f, statHeavy.bestCompletionRatio, 0.0001f)
        assertEquals(16, computeTrackCompletionDots(statHeavy.bestCompletionRatio, 16))
        assertEquals("完播 10 次", formatTrackCompletionLabel(statHeavy))

        // Critical regression assertion: Track B MUST get 100% full 16/16 dots despite Track A having >10x listenedMs!
        assertEquals(1, statDoneOnce.completedPlayCount)
        assertEquals(1.0f, statDoneOnce.bestCompletionRatio, 0.0001f)
        assertEquals(16, computeTrackCompletionDots(statDoneOnce.bestCompletionRatio, 16))
        assertEquals("完播 1 次", formatTrackCompletionLabel(statDoneOnce))

        assertEquals(1, statShortDone.completedPlayCount)
        assertEquals(1.0f, statShortDone.bestCompletionRatio, 0.0001f)

        // Partial listen: 0 completions, ratio < 0.25f, NOT full dots, "不足 1 分钟"
        assertEquals(0, statPartial.completedPlayCount)
        assertTrue("Expected < 0.25f, got ${statPartial.bestCompletionRatio}", statPartial.bestCompletionRatio < 0.25f)
        assertEquals(0.1875f, statPartial.bestCompletionRatio, 0.001f)
        assertTrue(computeTrackCompletionDots(statPartial.bestCompletionRatio, 16) in 2..4)
        assertEquals("不足 1 分钟", formatTrackCompletionLabel(statPartial))

        // Multiple partial listens: still 0 completions, ratio < 0.25f, "听了 2 分钟"
        assertEquals(0, statPartialMulti.completedPlayCount)
        assertTrue(statPartialMulti.bestCompletionRatio < 0.25f)
        assertEquals("听了 2 分钟", formatTrackCompletionLabel(statPartialMulti))

        // Overall completedTrackPlays = 10 + 1 + 1 = 12
        assertEquals(12, report.completedTrackPlays)
    }

    @Test
    fun builderComputesMonthlyTelemetrySessionsWeekdayRatioRepeatsAndQuarters() {
        // December 2026 calendar check:
        // 2026-12-07 = Monday (weekday), 2026-12-12 = Saturday (weekend), 2026-12-13 = Sunday (weekend)
        val nowEpoch = epochAt(2026, 12, 25, 22, 0)

        // Session 1 (Short < 10m): Mon Dec 7 09:00, 1 track x 3m (180s) -> 3m total
        val monBase = epochAt(2026, 12, 7, 9, 0)
        val s1Ev1 = makeEvent(
            trackId = "wy_short",
            title = "晨曲",
            artist = "歌手A",
            durationMs = 200_000L,
            listenedMs = 180_000L,
            year = 2026,
            month = 12,
            day = 7,
            hour = 9
        ).copy(startedAt = monBase)

        // Session 2 (Medium 10m..<30m): Mon Dec 7 09:08:01 (gap = 301s > 5m -> NEW session!),
        // two tracks separated by exactly 300s (5m -> SAME session!): 6m + 6m = 12m (720_000ms)
        val s2Start = monBase + 180_000L + 300_001L
        val s2Ev1 = makeEvent(
            trackId = "wy_rep_a",
            title = "循环主打",
            artist = "歌手B",
            durationMs = 360_000L,
            listenedMs = 360_000L,
            year = 2026,
            month = 12,
            day = 7,
            hour = 9
        ).copy(startedAt = s2Start)
        val s2Ev2 = makeEvent(
            trackId = "wy_rep_a",
            title = "循环主打",
            artist = "歌手B",
            durationMs = 360_000L,
            listenedMs = 360_000L,
            year = 2026,
            month = 12,
            day = 7,
            hour = 9
        ).copy(startedAt = s2Start + 360_000L + 300_000L) // exact 5m gap -> merged into Session 2!

        // Session 3 (Deep >= 30m): Sat Dec 12 21:00, two contiguous tracks: 15m + 15m = 30m (1_800_000ms)
        val satBase = epochAt(2026, 12, 12, 21, 0)
        val s3Ev1 = makeEvent(
            trackId = "wy_rep_b",
            title = "深夜长曲",
            artist = "歌手C",
            durationMs = 900_000L,
            listenedMs = 900_000L,
            year = 2026,
            month = 12,
            day = 12,
            hour = 21
        ).copy(startedAt = satBase)
        val s3Ev2 = makeEvent(
            trackId = "wy_rep_b",
            title = "深夜长曲",
            artist = "歌手C",
            durationMs = 900_000L,
            listenedMs = 900_000L,
            year = 2026,
            month = 12,
            day = 12,
            hour = 21
        ).copy(startedAt = satBase + 900_000L + 10_000L)

        // Intentionally feed events out-of-order to verify sorting by startedAt ASC
        val decEvents = listOf(s3Ev2, s2Ev2, s1Ev1, s3Ev1, s2Ev1)

        val monthReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.MONTH,
            events = decEvents,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )

        // Active day keys sorted distinct
        assertEquals(listOf("2026-12-07", "2026-12-12"), monthReport.activeDayKeys)

        // Weekday ratio: Mon = 180k + 360k + 360k = 900k; Sat = 1800k; total = 2700k -> 1/3
        assertEquals(1f / 3f, monthReport.weekdayListenRatio, 0.001f)

        // Repeat stats: 5 plays - 3 unique tracks = 2 repeat plays
        assertEquals(2, monthReport.repeatPlayCount)
        // Tie-break on playCount == 2: wy_rep_b has 1_800_000ms > wy_rep_a 720_000ms
        assertNotNull(monthReport.mostRepeatedTrack)
        assertEquals("wy_rep_b", monthReport.mostRepeatedTrack!!.track.id)
        assertEquals(2, monthReport.mostRepeatedTrack!!.playCount)

        // Session clustering: 3 sessions -> 180k (short), 720k (medium), 1800k (deep)
        assertEquals(3, monthReport.sessionCount)
        assertEquals(900_000L, monthReport.averageSessionMs)
        assertEquals(1_800_000L, monthReport.longestSessionMs)
        assertEquals(1, monthReport.shortSessionCount)
        assertEquals(1, monthReport.mediumSessionCount)
        assertEquals(1, monthReport.deepSessionCount)

        // Quarterly minutes across the full year: Q1 (Feb 5m), Q2 (May 10m), Q3 (Aug 20m), Q4 (Dec 45m)
        val yearEvents = decEvents + listOf(
            makeEvent("q1_t", listenedMs = 300_000L, year = 2026, month = 2, day = 10, hour = 12),
            makeEvent("q2_t", listenedMs = 600_000L, year = 2026, month = 5, day = 10, hour = 12),
            makeEvent("q3_t", listenedMs = 1_200_000L, year = 2026, month = 8, day = 10, hour = 12)
        )
        val yearReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = yearEvents,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone
        )
        assertEquals(listOf(5, 10, 20, 45), yearReport.quarterlyMinutes)
    }

    @Test
    fun builderMarksFrozenLegacySnapshotRowsAsCompletedWithFullRatio() {
        val decEpoch = epochAt(2026, 12, 10, 12, 0)
        val nowEpoch = epochAt(2026, 12, 25, 20, 0)
        val legacyTrack = makeTrack("wy_leg_done", title = "历史完播曲", artist = "老歌手", durationMs = 200_000L)
        val frozenSnapshot = listOf(LegacyHistoryRecord(legacyTrack, playCount = 7, playedAt = decEpoch))

        val yearReport = ListeningReportBuilder.build(
            period = ListeningReportPeriod.YEAR,
            events = emptyList(),
            legacyHistory = frozenSnapshot,
            nowEpochMs = nowEpoch,
            zoneId = shanghaiZone,
            legacySnapshotYear = 2026,
            legacySnapshotMonthKey = "2026-12"
        )

        assertEquals(7, yearReport.completedTrackPlays)
        assertEquals(7, yearReport.topTracks.first().completedPlayCount)
        assertEquals(1.0f, yearReport.topTracks.first().bestCompletionRatio, 0.0001f)
        assertEquals(0f, yearReport.weekdayListenRatio, 0.0001f)
        assertTrue(yearReport.activeDayKeys.isEmpty())
        assertEquals(0, yearReport.sessionCount)
    }
}
