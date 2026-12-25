package com.lxpure.music.domain.model

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale

const val MIN_EFFECTIVE_LISTEN_MS = 15_000L
const val MIN_SHORT_TRACK_LISTEN_MS = 3_000L
const val SHORT_TRACK_DURATION_LIMIT_MS = 29_999L
const val MAX_TICK_DELTA_MS = 2_000L
const val MAX_SINGLE_SESSION_MS = 14_400_000L
const val MAX_STORED_EVENTS = 50_000
const val DEFAULT_ESTIMATED_TRACK_DURATION_MS = 210_000L

enum class ListeningReportPeriod(val label: String) {
    TODAY("今日"),
    MONTH("本月"),
    YEAR("年度")
}

enum class ReportPosterTheme(val id: String, val label: String) {
    GLACIER("glacier", "冰川夜读"),
    PAPER("paper", "暖纸手账"),
    MIST("mist", "雾蓝胶片")
}

data class ListeningEvent(
    val id: Long = 0L,
    val trackId: String,
    val title: String,
    val artist: String,
    val album: String = "",
    val coverUrl: String? = null,
    val sourceCode: String,
    val durationMs: Long,
    val listenedMs: Long,
    val startedAt: Long,
    val dayKey: String,
    val monthKey: String,
    val year: Int,
    val hourOfDay: Int
) {
    fun toTrack(): Track {
        val parsedSource = MusicSource.fromCode(sourceCode)
        val inferredMid = trackId.removePrefix("${parsedSource.code}_").ifBlank { trackId }
        return Track(
            id = trackId,
            title = title,
            artist = artist,
            album = album,
            source = parsedSource,
            songmid = inferredMid,
            durationMs = durationMs.coerceAtLeast(0L),
            coverUrl = coverUrl
        )
    }
}

data class LegacyHistoryRecord(
    val track: Track,
    val playCount: Int,
    val playedAt: Long
)

data class RankedTrackStat(
    val track: Track,
    val playCount: Int,
    val listenedMs: Long,
    val completedPlayCount: Int = 0,
    val bestCompletionRatio: Float = 1f
)

data class RankedArtistStat(
    val name: String,
    val playCount: Int,
    val listenedMs: Long,
    val distinctTracks: Int,
    val topTrackTitle: String,
    val coverUrl: String?
)

data class PlatformShareStat(
    val sourceCode: String,
    val label: String,
    val count: Int,
    val ratio: Float
)

data class MusicPersona(
    val title: String,
    val subtitle: String,
    val tags: List<String>,
    val accentHex: Long
)

data class ListeningReport(
    val period: ListeningReportPeriod,
    val periodLabel: String,
    val year: Int,
    val isEstimatedFromLegacy: Boolean,
    val hasData: Boolean,
    val hasPreciseHourlyData: Boolean,
    val totalListenedMs: Long,
    val totalPlayCount: Int,
    val uniqueTrackCount: Int,
    val uniqueArtistCount: Int,
    val activeDays: Int,
    val longestStreakDays: Int,
    val topTracks: List<RankedTrackStat>,
    val topArtists: List<RankedArtistStat>,
    val hourlyMinutes: List<Int>,
    val peakHour: Int?,
    val peakHourLabel: String?,
    val lateNightTrack: RankedTrackStat?,
    val monthlyMinutes: List<Int>,
    val peakMonth: Int?,
    val platformShares: List<PlatformShareStat>,
    val favoritesCount: Int,
    val playlistsCount: Int,
    val totalPlaylistTracksCount: Int,
    val downloadsCount: Int,
    val persona: MusicPersona,
    val completedTrackPlays: Int = 0,
    val activeDayKeys: List<String> = emptyList(),
    val weekdayListenRatio: Float = 0f,
    val repeatPlayCount: Int = 0,
    val mostRepeatedTrack: RankedTrackStat? = null,
    val sessionCount: Int = 0,
    val averageSessionMs: Long = 0L,
    val longestSessionMs: Long = 0L,
    val shortSessionCount: Int = 0,
    val mediumSessionCount: Int = 0,
    val deepSessionCount: Int = 0,
    val quarterlyMinutes: List<Int> = listOf(0, 0, 0, 0),
    val closingQuote: String = ""
)

/**
 * Pure, framework-independent tracker that converts live playing ticks into settled
 * [ListeningEvent] ledger rows while filtering quick skips, handling pause/resume continuity,
 * and clamping sleep/clock jumps.
 */
class ListeningSessionTracker {
    private var activeTrack: Track? = null
    private var accumulatedMs: Long = 0L
    private var lastTickMonotonicMs: Long? = null
    private var lastPositionMs: Long? = null
    private var startedAtEpochMs: Long = 0L
    private var lastCheckpointedMs: Long = 0L

    companion object {
        const val MIN_EFFECTIVE_LISTEN_MS: Long = com.lxpure.music.domain.model.MIN_EFFECTIVE_LISTEN_MS
        const val MAX_TICK_DELTA_MS: Long = com.lxpure.music.domain.model.MAX_TICK_DELTA_MS
        const val MAX_SINGLE_SESSION_MS: Long = com.lxpure.music.domain.model.MAX_SINGLE_SESSION_MS
        const val MAX_STORED_EVENTS: Int = com.lxpure.music.domain.model.MAX_STORED_EVENTS

        fun effectiveThresholdMs(durationMs: Long): Long {
            return if (durationMs in 1L..SHORT_TRACK_DURATION_LIMIT_MS) {
                maxOf(MIN_SHORT_TRACK_LISTEN_MS, durationMs / 2L)
            } else {
                MIN_EFFECTIVE_LISTEN_MS
            }
        }
    }

    @Synchronized
    fun onPlayingTick(
        track: Track,
        nowMonotonicMs: Long,
        nowEpochMs: Long,
        zoneId: ZoneId = ZoneId.systemDefault(),
        positionMs: Long? = null
    ): ListeningEvent? {
        val current = activeTrack
        if (current == null) {
            startSession(track, nowMonotonicMs, nowEpochMs, positionMs)
            return null
        }

        if (current.id != track.id) {
            val settled = flush(nowEpochMs = nowEpochMs, zoneId = zoneId)
            startSession(track, nowMonotonicMs, nowEpochMs, positionMs)
            return settled
        }

        advanceElapsed(nowMonotonicMs = nowMonotonicMs, positionMs = positionMs)
        activeTrack = mergeImprovedMetadata(current, track)
        return null
    }

    @Synchronized
    fun onPaused(
        nowMonotonicMs: Long,
        positionMs: Long? = null
    ) {
        if (lastTickMonotonicMs != null) {
            advanceElapsed(nowMonotonicMs = nowMonotonicMs, positionMs = positionMs)
        } else if (positionMs != null && positionMs >= 0L) {
            lastPositionMs = positionMs
        }
        lastTickMonotonicMs = null
    }

    @Synchronized
    fun onSeeked(
        oldPositionMs: Long?,
        newPositionMs: Long,
        nowMonotonicMs: Long
    ) {
        if (lastTickMonotonicMs != null) {
            advanceElapsed(
                nowMonotonicMs = nowMonotonicMs,
                positionMs = oldPositionMs?.takeIf { it >= 0L }
            )
            lastTickMonotonicMs = nowMonotonicMs
        }
        lastPositionMs = newPositionMs.coerceAtLeast(0L)
    }

    @Synchronized
    fun flush(
        nowEpochMs: Long = System.currentTimeMillis(),
        zoneId: ZoneId = ZoneId.systemDefault(),
        nowMonotonicMs: Long? = null,
        finalPositionMs: Long? = null
    ): ListeningEvent? {
        if (activeTrack != null && nowMonotonicMs != null && lastTickMonotonicMs != null) {
            advanceElapsed(nowMonotonicMs = nowMonotonicMs, positionMs = finalPositionMs)
        }
        val track = activeTrack
        val listened = accumulatedMs.coerceIn(0L, MAX_SINGLE_SESSION_MS)
        val started = if (startedAtEpochMs > 0L) startedAtEpochMs else nowEpochMs
        reset()

        if (track == null) return null
        if (listened < effectiveThresholdMs(track.durationMs)) return null
        return buildEvent(track, listened, started, zoneId)
    }

    /**
     * Non-destructively emits an updated snapshot of the active session when it has crossed the
     * effective listen threshold AND accumulated additional playback time since the last
     * checkpoint. Keeps the active session intact with the exact same `startedAt` so subsequent
     * checkpoints or the final [flush] update the same ledger row in-place without inflating plays.
     */
    @Synchronized
    fun checkpointIfEffective(
        zoneId: ZoneId = ZoneId.systemDefault(),
        nowMonotonicMs: Long? = null,
        currentPositionMs: Long? = null
    ): ListeningEvent? {
        val track = activeTrack ?: return null
        if (nowMonotonicMs != null && lastTickMonotonicMs != null) {
            advanceElapsed(nowMonotonicMs = nowMonotonicMs, positionMs = currentPositionMs)
        }
        val listened = accumulatedMs.coerceIn(0L, MAX_SINGLE_SESSION_MS)
        if (listened < effectiveThresholdMs(track.durationMs)) return null
        if (listened <= lastCheckpointedMs) return null
        val started = startedAtEpochMs
        if (started <= 0L) return null
        lastCheckpointedMs = listened
        return buildEvent(track, listened, started, zoneId)
    }

    @Synchronized
    fun discardActiveSession() {
        reset()
    }

    @Synchronized
    fun currentAccumulatedMs(): Long = accumulatedMs

    private fun advanceElapsed(nowMonotonicMs: Long, positionMs: Long?) {
        val lastMono = lastTickMonotonicMs
        if (lastMono != null) {
            val wallDelta = (nowMonotonicMs - lastMono).coerceAtLeast(0L)
            val creditDelta = if (wallDelta <= MAX_TICK_DELTA_MS) {
                wallDelta
            } else if (positionMs != null && positionMs >= 0L && lastPositionMs != null) {
                val posDelta = positionMs - lastPositionMs!!
                if (posDelta >= 0L) {
                    val boundedWall = wallDelta.coerceAtMost(MAX_SINGLE_SESSION_MS)
                    posDelta.coerceAtMost((boundedWall * 2L) + 1_500L)
                } else {
                    wallDelta.coerceAtMost(MAX_TICK_DELTA_MS)
                }
            } else {
                wallDelta.coerceAtMost(MAX_TICK_DELTA_MS)
            }
            accumulatedMs = (accumulatedMs + creditDelta).coerceAtMost(MAX_SINGLE_SESSION_MS)
        }
        lastTickMonotonicMs = nowMonotonicMs
        if (positionMs != null && positionMs >= 0L) {
            lastPositionMs = positionMs
        }
    }

    private fun startSession(
        track: Track,
        nowMonotonicMs: Long,
        nowEpochMs: Long,
        positionMs: Long? = null
    ) {
        activeTrack = track
        accumulatedMs = 0L
        lastTickMonotonicMs = nowMonotonicMs
        lastPositionMs = positionMs?.takeIf { it >= 0L }
        startedAtEpochMs = nowEpochMs
        lastCheckpointedMs = 0L
    }

    private fun reset() {
        activeTrack = null
        accumulatedMs = 0L
        lastTickMonotonicMs = null
        lastPositionMs = null
        startedAtEpochMs = 0L
        lastCheckpointedMs = 0L
    }

    private fun mergeImprovedMetadata(current: Track, latest: Track): Track {
        return current.copy(
            title = latest.title.ifBlank { current.title },
            artist = latest.artist.ifBlank { current.artist },
            album = latest.album.ifBlank { current.album },
            coverUrl = latest.coverUrl?.takeIf { it.isNotBlank() } ?: current.coverUrl,
            durationMs = if (latest.durationMs > 0L) latest.durationMs else current.durationMs,
            artistNames = latest.artistNames.ifEmpty { current.artistNames }
        )
    }

    private fun buildEvent(
        track: Track,
        listenedMs: Long,
        startedAtEpochMs: Long,
        zoneId: ZoneId
    ): ListeningEvent {
        val zoned = Instant.ofEpochMilli(startedAtEpochMs).atZone(zoneId)
        val dayKey = zoned.toLocalDate().format(DateTimeFormatter.ISO_LOCAL_DATE)
        val monthKey = "%04d-%02d".format(Locale.US, zoned.year, zoned.monthValue)
        return ListeningEvent(
            trackId = track.id,
            title = track.title.ifBlank { "未知曲目" },
            artist = track.artist.ifBlank { "未知歌手" },
            album = track.album,
            coverUrl = track.coverUrl?.takeIf { it.isNotBlank() },
            sourceCode = track.source.code,
            durationMs = track.durationMs.coerceAtLeast(0L),
            listenedMs = listenedMs,
            startedAt = startedAtEpochMs,
            dayKey = dayKey,
            monthKey = monthKey,
            year = zoned.year,
            hourOfDay = zoned.hour.coerceIn(0, 23)
        )
    }
}

object ListeningReportBuilder {

    private data class TrackAccum(
        var track: Track,
        var playCount: Int = 0,
        var listenedMs: Long = 0L,
        var completedPlayCount: Int = 0,
        var maxSingleEventRatio: Float = 0f
    ) {
        fun toRankedTrackStat(): RankedTrackStat {
            val bestRatio = if (completedPlayCount > 0) {
                1f
            } else {
                maxSingleEventRatio.coerceIn(0.08f, 0.92f)
            }
            return RankedTrackStat(
                track = track,
                playCount = playCount,
                listenedMs = listenedMs,
                completedPlayCount = completedPlayCount,
                bestCompletionRatio = bestRatio
            )
        }
    }

    private data class SessionMetrics(
        val sessionCount: Int = 0,
        val averageSessionMs: Long = 0L,
        val longestSessionMs: Long = 0L,
        val shortSessionCount: Int = 0,
        val mediumSessionCount: Int = 0,
        val deepSessionCount: Int = 0
    )

    private data class ArtistAccum(
        val displayName: String,
        var playCount: Int = 0,
        var listenedMs: Long = 0L,
        val trackIds: MutableSet<String> = LinkedHashSet(),
        val trackStats: MutableMap<String, TrackAccum> = LinkedHashMap(),
        var fallbackCoverUrl: String? = null
    )

    private data class PreLedgerContribution(
        val record: LegacyHistoryRecord,
        val preLedgerPlays: Int
    )

    fun build(
        period: ListeningReportPeriod,
        events: List<ListeningEvent>,
        legacyHistory: List<LegacyHistoryRecord> = emptyList(),
        favorites: List<Track> = emptyList(),
        playlistsCount: Int = 0,
        totalPlaylistTracksCount: Int = 0,
        downloadsCount: Int = 0,
        nowEpochMs: Long = System.currentTimeMillis(),
        zoneId: ZoneId = ZoneId.systemDefault(),
        legacySnapshotYear: Int? = null,
        legacySnapshotMonthKey: String? = null,
        knownTracks: List<Track> = emptyList(),
        allowColdStartFavorites: Boolean = true
    ): ListeningReport {
        val nowZoned = Instant.ofEpochMilli(nowEpochMs).atZone(zoneId)
        val currentYear = nowZoned.year
        val currentMonth = nowZoned.monthValue
        val currentDay = nowZoned.dayOfMonth
        val todayKey = nowZoned.toLocalDate().format(DateTimeFormatter.ISO_LOCAL_DATE)
        val currentMonthKey = "%04d-%02d".format(Locale.US, currentYear, currentMonth)
        val periodLabel = when (period) {
            ListeningReportPeriod.YEAR -> "${currentYear} 年度"
            ListeningReportPeriod.MONTH -> "${currentYear}年${currentMonth}月"
            ListeningReportPeriod.TODAY -> "${currentMonth}月${currentDay}日 · 今日"
        }

        val filteredEvents = when (period) {
            ListeningReportPeriod.TODAY -> events.filter { it.dayKey == todayKey }
            ListeningReportPeriod.MONTH -> events.filter { it.monthKey == currentMonthKey }
            ListeningReportPeriod.YEAR -> events.filter { it.year == currentYear }
        }

        val knownTracksById = buildKnownTracksMap(knownTracks, legacyHistory, favorites)

        // TODAY is driven strictly by exact ledger events (never polluted by legacy snapshots)
        if (period == ListeningReportPeriod.TODAY) {
            return if (filteredEvents.isNotEmpty()) {
                buildExactLedgerReport(
                    period = period,
                    periodLabel = periodLabel,
                    currentYear = currentYear,
                    filteredEvents = filteredEvents,
                    knownTracksById = knownTracksById,
                    favoritesCount = favorites.size,
                    playlistsCount = playlistsCount,
                    totalPlaylistTracksCount = totalPlaylistTracksCount,
                    downloadsCount = downloadsCount,
                    zoneId = zoneId
                )
            } else {
                buildEmptyReport(
                    period = period,
                    periodLabel = periodLabel,
                    currentYear = currentYear,
                    favoritesCount = favorites.size,
                    playlistsCount = playlistsCount,
                    totalPlaylistTracksCount = totalPlaylistTracksCount,
                    downloadsCount = downloadsCount
                )
            }
        }

        // MONTH & YEAR: merge immutable pre-ledger snapshot strictly within the snapshot period
        val allowLegacyForPeriod = when (period) {
            ListeningReportPeriod.MONTH -> legacySnapshotMonthKey == null || legacySnapshotMonthKey == currentMonthKey
            ListeningReportPeriod.YEAR -> legacySnapshotYear == null || legacySnapshotYear == currentYear
            ListeningReportPeriod.TODAY -> false
        }

        val preLedgerContributions = if (!allowLegacyForPeriod) {
            emptyList()
        } else {
            legacyHistory.mapNotNull { record ->
                if (record.playedAt <= 0L) return@mapNotNull null
                when (period) {
                    ListeningReportPeriod.MONTH -> {
                        if (epochToMonthKey(record.playedAt, zoneId) == currentMonthKey) {
                            // HistoryEntity only proves the last play fell in this month; cap monthly legacy credit to 1.
                            PreLedgerContribution(record, preLedgerPlays = 1)
                        } else {
                            null
                        }
                    }
                    ListeningReportPeriod.YEAR -> {
                        if (Instant.ofEpochMilli(record.playedAt).atZone(zoneId).year == currentYear) {
                            PreLedgerContribution(record, preLedgerPlays = record.playCount.coerceAtLeast(1))
                        } else {
                            null
                        }
                    }
                    ListeningReportPeriod.TODAY -> null
                }
            }
        }

        return when {
            preLedgerContributions.isEmpty() && filteredEvents.isNotEmpty() -> buildExactLedgerReport(
                period = period,
                periodLabel = periodLabel,
                currentYear = currentYear,
                filteredEvents = filteredEvents,
                knownTracksById = knownTracksById,
                favoritesCount = favorites.size,
                playlistsCount = playlistsCount,
                totalPlaylistTracksCount = totalPlaylistTracksCount,
                downloadsCount = downloadsCount,
                zoneId = zoneId
            )

            preLedgerContributions.isNotEmpty() -> buildMergedLegacyAndLedgerReport(
                period = period,
                periodLabel = periodLabel,
                currentYear = currentYear,
                filteredEvents = filteredEvents,
                preLedgerContributions = preLedgerContributions,
                coldStartFavorites = emptyList(),
                knownTracksById = knownTracksById,
                favoritesCount = favorites.size,
                playlistsCount = playlistsCount,
                totalPlaylistTracksCount = totalPlaylistTracksCount,
                downloadsCount = downloadsCount,
                zoneId = zoneId
            )

            period == ListeningReportPeriod.YEAR && allowColdStartFavorites && favorites.isNotEmpty() -> buildMergedLegacyAndLedgerReport(
                period = period,
                periodLabel = periodLabel,
                currentYear = currentYear,
                filteredEvents = emptyList(),
                preLedgerContributions = emptyList(),
                coldStartFavorites = favorites,
                knownTracksById = knownTracksById,
                favoritesCount = favorites.size,
                playlistsCount = playlistsCount,
                totalPlaylistTracksCount = totalPlaylistTracksCount,
                downloadsCount = downloadsCount,
                zoneId = zoneId
            )

            else -> buildEmptyReport(
                period = period,
                periodLabel = periodLabel,
                currentYear = currentYear,
                favoritesCount = favorites.size,
                playlistsCount = playlistsCount,
                totalPlaylistTracksCount = totalPlaylistTracksCount,
                downloadsCount = downloadsCount
            )
        }
    }

    private fun buildExactLedgerReport(
        period: ListeningReportPeriod,
        periodLabel: String,
        currentYear: Int,
        filteredEvents: List<ListeningEvent>,
        knownTracksById: Map<String, Track>,
        favoritesCount: Int,
        playlistsCount: Int,
        totalPlaylistTracksCount: Int,
        downloadsCount: Int,
        zoneId: ZoneId
    ): ListeningReport {
        val trackMap = LinkedHashMap<String, TrackAccum>()
        val dayKeys = LinkedHashSet<String>()
        val hourlyMs = LongArray(24)
        val monthlyMs = LongArray(12)
        val lateNightTracks = LinkedHashMap<String, TrackAccum>()
        val platformCounts = LinkedHashMap<MusicSource, Int>()

        var totalListenedMs = 0L
        var totalPlayCount = 0

        for (event in filteredEvents) {
            val safeMs = event.listenedMs.coerceAtLeast(0L)
            val resolvedTrack = resolveTrackFromEvent(event, knownTracksById)
            totalListenedMs += safeMs
            totalPlayCount += 1

            val acc = trackMap.getOrPut(event.trackId) { TrackAccum(track = resolvedTrack) }
            acc.track = mergeTrackCoverAndDuration(acc.track, resolvedTrack)
            acc.playCount += 1
            acc.listenedMs += safeMs
            applyExactEventCompletion(acc, event, acc.track)

            if (event.dayKey.isNotBlank()) {
                dayKeys.add(event.dayKey)
            }

            val hour = event.hourOfDay.coerceIn(0, 23)
            hourlyMs[hour] += safeMs
            if (isLateNightHour(hour)) {
                val lnAcc = lateNightTracks.getOrPut(event.trackId) { TrackAccum(track = resolvedTrack) }
                lnAcc.track = mergeTrackCoverAndDuration(lnAcc.track, resolvedTrack)
                lnAcc.playCount += 1
                lnAcc.listenedMs += safeMs
                applyExactEventCompletion(lnAcc, event, lnAcc.track)
            }

            val monthIdx = resolveMonthIndex(event, currentYear, zoneId)
            if (monthIdx in 0..11) {
                monthlyMs[monthIdx] += safeMs
            }

            val src = MusicSource.fromCode(event.sourceCode)
            platformCounts[src] = (platformCounts[src] ?: 0) + 1
        }

        val (activeDays, longestStreakDays) = computeDayMetrics(dayKeys)
        val (hourlyMinutes, peakHour, peakHourLabel) = buildHourlyStats(hourlyMs, hasPreciseHourlyData = true)
        val (monthlyMinutes, peakMonth) = buildMonthlyStats(monthlyMs)
        val lateNightTrack = lateNightTracks.values
            .sortedWith(trackStatComparator())
            .firstOrNull()
            ?.toRankedTrackStat()
        val activeDayKeys = computeSortedExactDayKeys(filteredEvents)
        val weekdayListenRatio = computeWeekdayListenRatio(filteredEvents, zoneId)
        val sessionMetrics = computeSessionMetrics(filteredEvents)

        return assembleReport(
            period = period,
            periodLabel = periodLabel,
            currentYear = currentYear,
            isEstimatedFromLegacy = false,
            hasPreciseHourlyData = true,
            totalListenedMs = totalListenedMs,
            totalPlayCount = totalPlayCount,
            trackAccums = trackMap.values.toList(),
            activeDays = activeDays,
            longestStreakDays = longestStreakDays,
            activeDayKeys = activeDayKeys,
            weekdayListenRatio = weekdayListenRatio,
            sessionMetrics = sessionMetrics,
            hourlyMinutes = hourlyMinutes,
            peakHour = peakHour,
            peakHourLabel = peakHourLabel,
            lateNightTrack = lateNightTrack,
            monthlyMinutes = monthlyMinutes,
            peakMonth = peakMonth,
            platformCounts = platformCounts,
            favoritesCount = favoritesCount,
            playlistsCount = playlistsCount,
            totalPlaylistTracksCount = totalPlaylistTracksCount,
            downloadsCount = downloadsCount
        )
    }

    private fun buildMergedLegacyAndLedgerReport(
        period: ListeningReportPeriod,
        periodLabel: String,
        currentYear: Int,
        filteredEvents: List<ListeningEvent>,
        preLedgerContributions: List<PreLedgerContribution>,
        coldStartFavorites: List<Track>,
        knownTracksById: Map<String, Track>,
        favoritesCount: Int,
        playlistsCount: Int,
        totalPlaylistTracksCount: Int,
        downloadsCount: Int,
        zoneId: ZoneId
    ): ListeningReport {
        val trackMap = LinkedHashMap<String, TrackAccum>()
        val dayKeys = LinkedHashSet<String>()
        val hourlyMs = LongArray(24)
        val monthlyMs = LongArray(12)
        val lateNightTracks = LinkedHashMap<String, TrackAccum>()

        // 1. Add strictly pre-ledger period history (already deduplicated against exact ledger plays)
        for (item in preLedgerContributions) {
            val record = item.record
            val count = item.preLedgerPlays
            val estTotalMs = estimateDurationMs(record.track) * count
            val acc = trackMap.getOrPut(record.track.id) { TrackAccum(track = record.track) }
            acc.track = mergeTrackCoverAndDuration(acc.track, record.track)
            acc.playCount += count
            acc.listenedMs += estTotalMs
            acc.completedPlayCount += count
            acc.maxSingleEventRatio = 1f

            if (record.playedAt > 0L) {
                val zoned = Instant.ofEpochMilli(record.playedAt).atZone(zoneId)
                dayKeys.add(zoned.toLocalDate().format(DateTimeFormatter.ISO_LOCAL_DATE))
                if (zoned.year == currentYear) {
                    val monthIdx = (zoned.monthValue - 1).coerceIn(0, 11)
                    monthlyMs[monthIdx] += estTotalMs
                }
            }
        }

        // 2. Cold-start favorites showcase (used ONLY for YEAR when both period history & events are empty)
        for (fav in coldStartFavorites) {
            val estMs = estimateDurationMs(fav)
            val acc = trackMap.getOrPut(fav.id) { TrackAccum(track = fav) }
            acc.track = mergeTrackCoverAndDuration(acc.track, fav)
            acc.playCount += 1
            acc.listenedMs += estMs
            acc.completedPlayCount += 1
            acc.maxSingleEventRatio = 1f
        }

        // 3. Add exact ledger events ON TOP of pre-ledger history (zero double-counting, zero amnesia cliff)
        for (event in filteredEvents) {
            val safeMs = event.listenedMs.coerceAtLeast(0L)
            val resolvedTrack = resolveTrackFromEvent(event, knownTracksById)
            val acc = trackMap.getOrPut(event.trackId) { TrackAccum(track = resolvedTrack) }
            acc.track = mergeTrackCoverAndDuration(acc.track, resolvedTrack)
            acc.playCount += 1
            acc.listenedMs += safeMs
            applyExactEventCompletion(acc, event, acc.track)

            if (event.dayKey.isNotBlank()) dayKeys.add(event.dayKey)
            val hour = event.hourOfDay.coerceIn(0, 23)
            hourlyMs[hour] += safeMs
            if (isLateNightHour(hour)) {
                val lnAcc = lateNightTracks.getOrPut(event.trackId) { TrackAccum(track = resolvedTrack) }
                lnAcc.track = mergeTrackCoverAndDuration(lnAcc.track, resolvedTrack)
                lnAcc.playCount += 1
                lnAcc.listenedMs += safeMs
                applyExactEventCompletion(lnAcc, event, lnAcc.track)
            }
            val monthIdx = resolveMonthIndex(event, currentYear, zoneId)
            if (monthIdx in 0..11) {
                monthlyMs[monthIdx] += safeMs
            }
        }

        val trackList = trackMap.values.toList()
        val totalListenedMs = trackList.sumOf { it.listenedMs }
        val totalPlayCount = trackList.sumOf { it.playCount }
        val platformCounts = LinkedHashMap<MusicSource, Int>()
        for (acc in trackList) {
            platformCounts[acc.track.source] = (platformCounts[acc.track.source] ?: 0) + acc.playCount
        }

        val hasPreciseHourlyData = filteredEvents.isNotEmpty()
        val (rawActiveDays, rawStreak) = computeDayMetrics(dayKeys)
        val activeDays = if (rawActiveDays > 0) rawActiveDays else if (trackList.isNotEmpty()) 1 else 0
        val longestStreakDays = if (rawStreak > 0) rawStreak else if (trackList.isNotEmpty()) 1 else 0

        val (hourlyMinutes, peakHour, peakHourLabel) = buildHourlyStats(hourlyMs, hasPreciseHourlyData)
        val (monthlyMinutes, peakMonth) = buildMonthlyStats(monthlyMs)
        val lateNightTrack = if (hasPreciseHourlyData) {
            lateNightTracks.values
                .sortedWith(trackStatComparator())
                .firstOrNull()
                ?.toRankedTrackStat()
        } else {
            null
        }
        val activeDayKeys = computeSortedExactDayKeys(filteredEvents)
        val weekdayListenRatio = computeWeekdayListenRatio(filteredEvents, zoneId)
        val sessionMetrics = computeSessionMetrics(filteredEvents)

        return assembleReport(
            period = period,
            periodLabel = periodLabel,
            currentYear = currentYear,
            isEstimatedFromLegacy = true,
            hasPreciseHourlyData = hasPreciseHourlyData,
            totalListenedMs = totalListenedMs,
            totalPlayCount = totalPlayCount,
            trackAccums = trackList,
            activeDays = activeDays,
            longestStreakDays = longestStreakDays,
            activeDayKeys = activeDayKeys,
            weekdayListenRatio = weekdayListenRatio,
            sessionMetrics = sessionMetrics,
            hourlyMinutes = hourlyMinutes,
            peakHour = peakHour,
            peakHourLabel = peakHourLabel,
            lateNightTrack = lateNightTrack,
            monthlyMinutes = monthlyMinutes,
            peakMonth = peakMonth,
            platformCounts = platformCounts,
            favoritesCount = favoritesCount,
            playlistsCount = playlistsCount,
            totalPlaylistTracksCount = totalPlaylistTracksCount,
            downloadsCount = downloadsCount
        )
    }

    private fun assembleReport(
        period: ListeningReportPeriod,
        periodLabel: String,
        currentYear: Int,
        isEstimatedFromLegacy: Boolean,
        hasPreciseHourlyData: Boolean,
        totalListenedMs: Long,
        totalPlayCount: Int,
        trackAccums: List<TrackAccum>,
        activeDays: Int,
        longestStreakDays: Int,
        activeDayKeys: List<String>,
        weekdayListenRatio: Float,
        sessionMetrics: SessionMetrics,
        hourlyMinutes: List<Int>,
        peakHour: Int?,
        peakHourLabel: String?,
        lateNightTrack: RankedTrackStat?,
        monthlyMinutes: List<Int>,
        peakMonth: Int?,
        platformCounts: Map<MusicSource, Int>,
        favoritesCount: Int,
        playlistsCount: Int,
        totalPlaylistTracksCount: Int,
        downloadsCount: Int
    ): ListeningReport {
        val sortedTrackAccums = trackAccums.sortedWith(trackStatComparator())
        val topTracks = sortedTrackAccums
            .take(10)
            .map { it.toRankedTrackStat() }

        val completedTrackPlays = trackAccums.sumOf { it.completedPlayCount }
        val repeatPlayCount = (totalPlayCount - trackAccums.size).coerceAtLeast(0)
        val mostRepeatedTrack = sortedTrackAccums
            .firstOrNull { it.playCount >= 2 }
            ?.toRankedTrackStat()
        val quarterlyMinutes = listOf(
            (0..2).sumOf { monthlyMinutes.getOrElse(it) { 0 } },
            (3..5).sumOf { monthlyMinutes.getOrElse(it) { 0 } },
            (6..8).sumOf { monthlyMinutes.getOrElse(it) { 0 } },
            (9..11).sumOf { monthlyMinutes.getOrElse(it) { 0 } }
        )

        val (topArtists, uniqueArtistCount) = buildArtistStats(trackAccums)

        val platformTotal = platformCounts.values.sum().coerceAtLeast(1)
        val platformShares = platformCounts.entries
            .sortedWith(compareByDescending<Map.Entry<MusicSource, Int>> { it.value }.thenBy { it.key.ordinal })
            .take(5)
            .map { (source, count) ->
                PlatformShareStat(
                    sourceCode = source.code,
                    label = source.displayName,
                    count = count,
                    ratio = count.toFloat() / platformTotal.toFloat()
                )
            }

        val persona = resolvePersona(
            hasPreciseHourlyData = hasPreciseHourlyData,
            hourlyMinutes = hourlyMinutes,
            totalListenedMs = totalListenedMs,
            totalPlayCount = totalPlayCount,
            completedTrackPlays = completedTrackPlays,
            uniqueTrackCount = trackAccums.size,
            uniqueArtistCount = uniqueArtistCount,
            activeDays = activeDays,
            longestStreakDays = longestStreakDays,
            weekdayListenRatio = weekdayListenRatio,
            repeatPlayCount = repeatPlayCount,
            sessionCount = sessionMetrics.sessionCount,
            averageSessionMs = sessionMetrics.averageSessionMs,
            longestSessionMs = sessionMetrics.longestSessionMs,
            deepSessionCount = sessionMetrics.deepSessionCount,
            topTracks = topTracks,
            topArtists = topArtists,
            lateNightTrack = lateNightTrack,
            platformShares = platformShares,
            favoritesCount = favoritesCount,
            totalPlaylistTracksCount = totalPlaylistTracksCount
        )

        val closingQuote = resolveClosingQuote(
            period = period,
            personaTitle = persona.title,
            topTrackTitle = topTracks.firstOrNull()?.track?.title,
            leadArtist = topArtists.firstOrNull()?.name,
            peakMonth = peakMonth,
            totalPlayCount = totalPlayCount,
            uniqueTrackCount = trackAccums.size,
            activeDays = activeDays,
            year = currentYear
        )

        return ListeningReport(
            period = period,
            periodLabel = periodLabel,
            year = currentYear,
            isEstimatedFromLegacy = isEstimatedFromLegacy,
            hasData = trackAccums.isNotEmpty() && totalPlayCount > 0,
            hasPreciseHourlyData = hasPreciseHourlyData,
            totalListenedMs = totalListenedMs,
            totalPlayCount = totalPlayCount,
            uniqueTrackCount = trackAccums.size,
            uniqueArtistCount = uniqueArtistCount,
            activeDays = activeDays,
            longestStreakDays = longestStreakDays,
            topTracks = topTracks,
            topArtists = topArtists,
            hourlyMinutes = hourlyMinutes,
            peakHour = peakHour,
            peakHourLabel = peakHourLabel,
            lateNightTrack = lateNightTrack,
            monthlyMinutes = monthlyMinutes,
            peakMonth = peakMonth,
            platformShares = platformShares,
            favoritesCount = favoritesCount,
            playlistsCount = playlistsCount,
            totalPlaylistTracksCount = totalPlaylistTracksCount,
            downloadsCount = downloadsCount,
            persona = persona,
            completedTrackPlays = completedTrackPlays,
            activeDayKeys = activeDayKeys,
            weekdayListenRatio = weekdayListenRatio,
            repeatPlayCount = repeatPlayCount,
            mostRepeatedTrack = mostRepeatedTrack,
            sessionCount = sessionMetrics.sessionCount,
            averageSessionMs = sessionMetrics.averageSessionMs,
            longestSessionMs = sessionMetrics.longestSessionMs,
            shortSessionCount = sessionMetrics.shortSessionCount,
            mediumSessionCount = sessionMetrics.mediumSessionCount,
            deepSessionCount = sessionMetrics.deepSessionCount,
            quarterlyMinutes = quarterlyMinutes,
            closingQuote = closingQuote
        )
    }

    private fun buildEmptyReport(
        period: ListeningReportPeriod,
        periodLabel: String,
        currentYear: Int,
        favoritesCount: Int,
        playlistsCount: Int,
        totalPlaylistTracksCount: Int,
        downloadsCount: Int
    ): ListeningReport {
        val persona = resolvePersona(
            hasPreciseHourlyData = false,
            hourlyMinutes = List(24) { 0 },
            totalListenedMs = 0L,
            totalPlayCount = 0,
            completedTrackPlays = 0,
            uniqueTrackCount = 0,
            uniqueArtistCount = 0,
            activeDays = 0,
            longestStreakDays = 0,
            weekdayListenRatio = 0f,
            repeatPlayCount = 0,
            sessionCount = 0,
            averageSessionMs = 0L,
            longestSessionMs = 0L,
            deepSessionCount = 0,
            topTracks = emptyList(),
            topArtists = emptyList(),
            lateNightTrack = null,
            platformShares = emptyList(),
            favoritesCount = favoritesCount,
            totalPlaylistTracksCount = totalPlaylistTracksCount
        )
        val closingQuote = resolveClosingQuote(
            period = period,
            personaTitle = persona.title,
            topTrackTitle = null,
            leadArtist = null,
            peakMonth = null,
            totalPlayCount = 0,
            uniqueTrackCount = 0,
            activeDays = 0,
            year = currentYear
        )
        return ListeningReport(
            period = period,
            periodLabel = periodLabel,
            year = currentYear,
            isEstimatedFromLegacy = false,
            hasData = false,
            hasPreciseHourlyData = false,
            totalListenedMs = 0L,
            totalPlayCount = 0,
            uniqueTrackCount = 0,
            uniqueArtistCount = 0,
            activeDays = 0,
            longestStreakDays = 0,
            topTracks = emptyList(),
            topArtists = emptyList(),
            hourlyMinutes = List(24) { 0 },
            peakHour = null,
            peakHourLabel = null,
            lateNightTrack = null,
            monthlyMinutes = List(12) { 0 },
            peakMonth = null,
            platformShares = emptyList(),
            favoritesCount = favoritesCount,
            playlistsCount = playlistsCount,
            totalPlaylistTracksCount = totalPlaylistTracksCount,
            downloadsCount = downloadsCount,
            persona = persona,
            closingQuote = closingQuote
        )
    }

    private fun buildArtistStats(trackAccums: List<TrackAccum>): Pair<List<RankedArtistStat>, Int> {
        val artistMap = LinkedHashMap<String, ArtistAccum>()
        for (acc in trackAccums) {
            val artists = resolveTrackArtists(acc.track)
            for (artistName in artists) {
                val key = artistName.lowercase(Locale.ROOT)
                val artistAcc = artistMap.getOrPut(key) { ArtistAccum(displayName = artistName) }
                artistAcc.playCount += acc.playCount
                artistAcc.listenedMs += acc.listenedMs
                artistAcc.trackIds.add(acc.track.id)
                val existingTrack = artistAcc.trackStats.getOrPut(acc.track.id) { TrackAccum(track = acc.track) }
                existingTrack.playCount += acc.playCount
                existingTrack.listenedMs += acc.listenedMs
                if (artistAcc.fallbackCoverUrl.isNullOrBlank() && !acc.track.coverUrl.isNullOrBlank()) {
                    artistAcc.fallbackCoverUrl = acc.track.coverUrl
                }
            }
        }

        val hasKnownArtists = artistMap.values.any { !ArtistParser.isUnknownPlaceholder(it.displayName) }
        val filteredArtists = if (hasKnownArtists) {
            artistMap.values.filter { !ArtistParser.isUnknownPlaceholder(it.displayName) }
        } else {
            artistMap.values.toList()
        }

        val ranked = filteredArtists
            .sortedWith(
                compareByDescending<ArtistAccum> { it.listenedMs }
                    .thenByDescending { it.playCount }
                    .thenBy { it.displayName }
            )
            .take(5)
            .map { artist ->
                val topTrack = artist.trackStats.values.sortedWith(trackStatComparator()).firstOrNull()
                RankedArtistStat(
                    name = artist.displayName,
                    playCount = artist.playCount,
                    listenedMs = artist.listenedMs,
                    distinctTracks = artist.trackIds.size,
                    topTrackTitle = topTrack?.track?.title ?: "",
                    coverUrl = topTrack?.track?.coverUrl?.takeIf { it.isNotBlank() } ?: artist.fallbackCoverUrl
                )
            }

        return ranked to filteredArtists.size
    }

    internal fun resolveTrackArtists(track: Track): List<String> {
        val parsed = ArtistParser.extractArtists(track)
        if (parsed.isNotEmpty()) return parsed
        val trimmed = track.artist.trim()
        return if (trimmed.isNotEmpty()) listOf(trimmed) else emptyList()
    }

    internal fun computeDayMetrics(dayKeys: Collection<String>): Pair<Int, Int> {
        val parsedDates = dayKeys
            .mapNotNull { key -> runCatching { LocalDate.parse(key) }.getOrNull() }
            .distinct()
            .sorted()
        if (parsedDates.isEmpty()) return 0 to 0

        var longest = 1
        var streak = 1
        for (i in 1 until parsedDates.size) {
            val diff = ChronoUnit.DAYS.between(parsedDates[i - 1], parsedDates[i])
            if (diff == 1L) {
                streak++
                if (streak > longest) longest = streak
            } else if (diff > 1L) {
                streak = 1
            }
        }
        return parsedDates.size to longest
    }

    private fun buildHourlyStats(
        hourlyMs: LongArray,
        hasPreciseHourlyData: Boolean
    ): Triple<List<Int>, Int?, String?> {
        if (!hasPreciseHourlyData) {
            return Triple(List(24) { 0 }, null, null)
        }
        val hourlyMinutes = List(24) { h -> msToDisplayMinutes(hourlyMs[h]) }
        var peakHour: Int? = null
        var peakMs = 0L
        for (h in 0 until 24) {
            if (hourlyMs[h] > peakMs) {
                peakMs = hourlyMs[h]
                peakHour = h
            }
        }
        val label = peakHour?.let { formatPeakHourLabel(it) }
        return Triple(hourlyMinutes, peakHour, label)
    }

    private fun buildMonthlyStats(monthlyMs: LongArray): Pair<List<Int>, Int?> {
        val monthlyMinutes = List(12) { idx -> msToDisplayMinutes(monthlyMs[idx]) }
        var peakMonth: Int? = null
        var peakMs = 0L
        for (idx in 0 until 12) {
            if (monthlyMs[idx] > peakMs) {
                peakMs = monthlyMs[idx]
                peakMonth = idx + 1
            }
        }
        return monthlyMinutes to peakMonth
    }

    internal fun formatPeakHourLabel(hour: Int): String {
        val normalized = hour.coerceIn(0, 23)
        val slot = when (normalized) {
            in 0..4, in 22..23 -> "深夜"
            in 5..6 -> "清晨"
            in 7..9 -> "通勤"
            in 10..11 -> "上午"
            in 12..13 -> "午间"
            in 14..17 -> "午后"
            else -> "晚风"
        }
        return "$slot %02d:00".format(Locale.US, normalized)
    }

    private data class PersonaArchetype(
        val title: String,
        val subtitle: String,
        val accentHex: Long,
        val poeticTags: Pair<String, String>
    )

    private fun resolvePersona(
        hasPreciseHourlyData: Boolean,
        hourlyMinutes: List<Int>,
        totalListenedMs: Long,
        totalPlayCount: Int,
        completedTrackPlays: Int,
        uniqueTrackCount: Int,
        uniqueArtistCount: Int,
        activeDays: Int,
        longestStreakDays: Int,
        weekdayListenRatio: Float,
        repeatPlayCount: Int,
        sessionCount: Int,
        averageSessionMs: Long,
        longestSessionMs: Long,
        deepSessionCount: Int,
        topTracks: List<RankedTrackStat>,
        topArtists: List<RankedArtistStat>,
        lateNightTrack: RankedTrackStat?,
        platformShares: List<PlatformShareStat>,
        favoritesCount: Int,
        totalPlaylistTracksCount: Int
    ): MusicPersona {
        val totalHourly = hourlyMinutes.sum()
        val lateNightRatio = if (hasPreciseHourlyData && totalHourly > 0) {
            listOf(22, 23, 0, 1, 2, 3, 4).sumOf { hourlyMinutes.getOrElse(it) { 0 } }.toFloat() / totalHourly.toFloat()
        } else {
            0f
        }
        val morningRatio = if (hasPreciseHourlyData && totalHourly > 0) {
            (5..9).sumOf { hourlyMinutes.getOrElse(it) { 0 } }.toFloat() / totalHourly.toFloat()
        } else {
            0f
        }
        val afternoonRatio = if (hasPreciseHourlyData && totalHourly > 0) {
            (12..17).sumOf { hourlyMinutes.getOrElse(it) { 0 } }.toFloat() / totalHourly.toFloat()
        } else {
            0f
        }
        val eveningRatio = if (hasPreciseHourlyData && totalHourly > 0) {
            (18..21).sumOf { hourlyMinutes.getOrElse(it) { 0 } }.toFloat() / totalHourly.toFloat()
        } else {
            0f
        }

        val topTrackPlays = topTracks.firstOrNull()?.playCount ?: 0
        val repeatLoyalty = topTrackPlays.toFloat() / totalPlayCount.coerceAtLeast(1).toFloat()
        val completionRate = completedTrackPlays.toFloat() / totalPlayCount.coerceAtLeast(1).toFloat()

        val leadArtist = topArtists.firstOrNull()
        val artistDenominatorMs = maxOf(
            totalListenedMs,
            topArtists.sumOf { it.listenedMs },
            1L
        )
        val leadArtistShare = (leadArtist?.listenedMs ?: 0L).toFloat() / artistDenominatorMs.toFloat()
        val leadArtistPlays = leadArtist?.playCount ?: 0
        val hasValidLeadArtist = leadArtist != null &&
            leadArtist.name.isNotBlank() &&
            !ArtistParser.isUnknownPlaceholder(leadArtist.name)

        val archetype = when {
            // 1. 深夜旋律守夜人 (22..4 >= 35%)
            hasPreciseHourlyData && lateNightRatio >= 0.35f -> PersonaArchetype(
                title = "深夜旋律守夜人",
                subtitle = "当城市渐渐安静，你的耳机里才刚刚亮起星光",
                accentHex = 0xFF818CF8L,
                poeticTags = "月光频段" to "零点微光"
            )
            // 2. 破晓晨光唤醒师 (5..9 >= 35%)
            hasPreciseHourlyData && morningRatio >= 0.35f -> PersonaArchetype(
                title = "破晓晨光唤醒师",
                subtitle = "总在清晨第一缕风里，用旋律为新的一天按下开始键",
                accentHex = 0xFF38BDF8L,
                poeticTags = "破晓序曲" to "早安节拍"
            )
            // 3. 午后光影漫步者 (12..17 >= 40%)
            hasPreciseHourlyData && afternoonRatio >= 0.40f -> PersonaArchetype(
                title = "午后光影漫步者",
                subtitle = "把慵懒的日光裁成音轨，让午后时光在耳畔慢慢舒展",
                accentHex = 0xFFFBBF24L,
                poeticTags = "午后留白" to "光影漫步"
            )
            // 4. 晚风落日收藏家 (18..21 >= 38%)
            hasPreciseHourlyData && eveningRatio >= 0.38f -> PersonaArchetype(
                title = "晚风落日收藏家",
                subtitle = "在暮色与晚风交汇的时刻，替自己收藏一整片橘色黄昏",
                accentHex = 0xFFFB923CL,
                poeticTags = "橘色黄昏" to "日落回声"
            )
            // 5. 专情单曲循环家
            repeatLoyalty >= 0.25f && topTrackPlays >= 5 -> PersonaArchetype(
                title = "专情单曲循环家",
                subtitle = "遇到真正击中内心的旋律，你愿意把同一首歌听进时光里",
                accentHex = 0xFFFB7185L,
                poeticTags = "单曲入魂" to "时光定格"
            )
            // 6. 沉浸长卷深听者
            deepSessionCount >= 2 || (sessionCount >= 1 && averageSessionMs >= 20 * 60_000L) -> PersonaArchetype(
                title = "沉浸长卷深听者",
                subtitle = "不疾不徐地潜入整张声景长卷，让时间在旋律深处失去刻度",
                accentHex = 0xFF6366F1L,
                poeticTags = "慢听主义" to "长卷沉浸"
            )
            // 7. 完整主义品鉴家
            totalPlayCount >= 6 && completionRate >= 0.85f -> PersonaArchetype(
                title = "完整主义品鉴家",
                subtitle = "认真听完每一段前奏与尾声，是对好作品最温柔的敬意",
                accentHex = 0xFF2DD4BFL,
                poeticTags = "一听到底" to "拒绝快进"
            )
            // 8. 周末唱片漫游者
            hasPreciseHourlyData && totalPlayCount >= 4 && weekdayListenRatio <= 0.50f -> PersonaArchetype(
                title = "周末唱片漫游者",
                subtitle = "把忙碌留给工作日，把整片松弛的周末交予黑胶与慢歌",
                accentHex = 0xFFA78BFAL,
                poeticTags = "周末慢时光" to "黑胶松弛感"
            )
            // 9. 工作日节拍同行者
            hasPreciseHourlyData && activeDays >= 3 && weekdayListenRatio >= 0.78f -> PersonaArchetype(
                title = "工作日节拍同行者",
                subtitle = "在通勤、专注与奔赴的日常里，用稳定节拍为生活配乐",
                accentHex = 0xFF38BDF8L,
                poeticTags = "日常配乐师" to "节奏同行"
            )
            // 10. 四季长情陪伴者
            longestStreakDays >= 7 || activeDays >= 20 -> PersonaArchetype(
                title = "四季长情陪伴者",
                subtitle = "日复一日的耳机相伴，让旋律成为你四季不曾断电的底色",
                accentHex = 0xFFEAC88EL,
                poeticTags = "长情陪伴" to "四季不断电"
            )
            // 11. 多源声场漫游家
            platformShares.size >= 3 && (platformShares.firstOrNull()?.ratio ?: 1f) < 0.70f -> PersonaArchetype(
                title = "多源声场漫游家",
                subtitle = "自由穿梭于不同音源之间，只为听见每一刻最契合的版本",
                accentHex = 0xFF22D3EEL,
                poeticTags = "跨源自由听" to "声场无界"
            )
            // 12. 全星系音乐探索者
            uniqueArtistCount >= 18 || uniqueTrackCount >= 30 -> PersonaArchetype(
                title = "全星系音乐探索者",
                subtitle = "不被单一曲风束缚，在辽阔的音乐星海里持续捕获心动",
                accentHex = 0xFF34D399L,
                poeticTags = "声景猎人" to "曲风漫游"
            )
            // 13. 挚爱歌手头号拥趸
            hasValidLeadArtist && leadArtistShare >= 0.45f && leadArtistPlays >= 4 -> PersonaArchetype(
                title = "挚爱歌手头号拥趸",
                subtitle = "穿过人海与无数曲目，你总能一眼认出那把最懂你的声音",
                accentHex = 0xFFF472B6L,
                poeticTags = "头号知音" to "声线入迷"
            )
            // 14. 私人黑胶档案馆长
            favoritesCount >= 30 || totalPlaylistTracksCount >= 100 -> PersonaArchetype(
                title = "私人黑胶档案馆长",
                subtitle = "认真收藏每一段心动旋律，把热爱筑成只属于自己的唱片墙",
                accentHex = 0xFFF59E0BL,
                poeticTags = "红心藏家" to "私人唱片墙"
            )
            // 15. 轻雪微光拾音人
            repeatPlayCount >= 2 && uniqueTrackCount in 1..12 -> PersonaArchetype(
                title = "轻雪微光拾音人",
                subtitle = "不必追逐庞杂曲库，几首私藏心头好就足以照亮日常微光",
                accentHex = 0xFF7DD3FCL,
                poeticTags = "私藏循环" to "微光拾音"
            )
            // 16. 纯粹听觉旅人 (fallback)
            else -> PersonaArchetype(
                title = "纯粹听觉旅人",
                subtitle = "以极简之心听见世界，每一首歌都是你此刻心情的注脚",
                accentHex = 0xFF60A5FAL,
                poeticTags = "纯粹听觉" to "轻雪序章"
            )
        }

        // Rich 4–6 tag pool: 2 bespoke literary tags + data-driven behavioral tags
        val tags = LinkedHashSet<String>()
        tags.add(archetype.poeticTags.first)
        tags.add(archetype.poeticTags.second)

        if (completionRate >= 0.85f && totalPlayCount >= 3) {
            tags.add("高完播控")
        }
        if (longestSessionMs >= 25 * 60_000L) {
            tags.add("深听沉浸派")
        }
        if (longestStreakDays >= 3) {
            tags.add("连听${longestStreakDays}天")
        }
        if (repeatPlayCount >= 2) {
            tags.add("重听回味派")
        }
        if (platformShares.size >= 2) {
            tags.add("多源漫游")
        }
        if (lateNightTrack != null) {
            tags.add("深夜电台")
        }
        if (uniqueTrackCount >= 15) {
            tags.add("广听探索")
        }
        if (favoritesCount >= 10) {
            tags.add("珍藏成册")
        }
        if (hasValidLeadArtist) {
            val name = leadArtist!!.name
            val shortArtist = if (name.length > 6) name.take(6) + "…" else name
            tags.add("偏爱·$shortArtist")
        }

        if (tags.size < 4 && activeDays >= 2) {
            tags.add("${activeDays}天相伴")
        }
        if (tags.size < 4 && favoritesCount > 0) {
            tags.add("心动珍藏")
        }
        for (fallback in listOf("原声留白", "静谧听感", "心绪共鸣", "旋律手账")) {
            if (tags.size >= 4) break
            tags.add(fallback)
        }

        return MusicPersona(
            title = archetype.title,
            subtitle = archetype.subtitle,
            tags = tags.take(6),
            accentHex = archetype.accentHex
        )
    }

    internal fun resolveClosingQuote(
        period: ListeningReportPeriod,
        personaTitle: String,
        topTrackTitle: String?,
        leadArtist: String?,
        peakMonth: Int?,
        totalPlayCount: Int,
        uniqueTrackCount: Int,
        activeDays: Int,
        year: Int
    ): String {
        if (totalPlayCount <= 0) {
            return when (period) {
                ListeningReportPeriod.TODAY -> "今日扉页已为你留白，按下播放，让第一段旋律落下。"
                ListeningReportPeriod.MONTH -> "这一月的黑胶母盘静待落针，等待你的第一首私藏回响。"
                ListeningReportPeriod.YEAR -> "${year}年的声景画册已翻开扉页，静候你谱下今年的第一串音符。"
            }
        }
        val track = topTrackTitle?.trim()?.takeIf { it.isNotBlank() }?.let { "《$it》" }
        val artist = leadArtist?.trim()?.takeIf { it.isNotBlank() && !ArtistParser.isUnknownPlaceholder(it) }
        val month = peakMonth?.takeIf { it in 1..12 }?.let { "${it}月" }
        val countTag = if (totalPlayCount > 0) "${totalPlayCount}次" else "每一次"
        val uniqueTag = if (uniqueTrackCount > 0) "${uniqueTrackCount}首" else "每一首"
        val variant = ((totalPlayCount * 7 + uniqueTrackCount * 13 + activeDays * 5 + year + (peakMonth ?: 0)) and 1)

        val pair: Pair<String, String> = when (personaTitle) {
            "深夜旋律守夜人" -> when (period) {
                ListeningReportPeriod.TODAY -> (
                    if (track != null) "今晚的夜色很深，还好有${track}替你亮起一盏温柔的灯。"
                    else "今晚的城市沉入梦乡，你的耳机里还亮着一盏星光。"
                ) to (
                    if (artist != null) "今夜把喧嚣关在门外，只留${artist}的声线伴你入眠。"
                    else "把今日最后的静谧，悉数留给深夜里的低回旋律。"
                )
                ListeningReportPeriod.MONTH -> (
                    if (track != null) "这个月的无数个午夜，${track}都在陪你数着窗外微光。"
                    else "这个月共有${countTag}夜色回响，替你安放白日未尽的心绪。"
                ) to (
                    if (artist != null) "本月那些不肯早睡的夜晚，多亏有${artist}在耳畔轻声守候。"
                    else "这一月共收集${uniqueTag}夜色旋律，让每个零点都不再孤单。"
                )
                ListeningReportPeriod.YEAR -> (
                    if (month != null) "${year}年的漫漫长夜里，${month}的星光与${track ?: "耳畔旋律"}曾最懂你的沉默。"
                    else "${year}年的无数个深夜，耳机里的星光陪你走过了一整个四季。"
                ) to (
                    if (artist != null) "这一年穿过${countTag}午夜回声，${artist}的声音始终是你最安心的夜航灯。"
                    else "${year}年将夜色折进音轨，愿来年的每个零点依然有歌温柔接住你。"
                )
            }

            "破晓晨光唤醒师" -> when (period) {
                ListeningReportPeriod.TODAY -> (
                    if (track != null) "今天由${track}轻轻推开晨窗，愿这一整日都步履生风。"
                    else "今日的第一缕微光，已随耳畔清澈节拍一同苏醒。"
                ) to (
                    if (artist != null) "清晨听见${artist}的那一刻，今日份的好心情便已悄然落定。"
                    else "趁天色尚清，把今天交给一场轻盈明亮的晨间序曲。"
                )
                ListeningReportPeriod.MONTH -> (
                    if (track != null) "这个月的晨风里总飘着${track}，把每个平凡早晨都染成晴天。"
                    else "本月${countTag}晨光律动，替你把每一个清晨都调成明亮频道。"
                ) to (
                    if (artist != null) "这一个月与${artist}共赴晨曦，连早起的路途也变得轻快起来。"
                    else "整个月用${uniqueTag}清醒旋律作伴，让每一段出发都充满朝气。"
                )
                ListeningReportPeriod.YEAR -> (
                    if (month != null) "${year}年从${month}的破晓到岁末微光，你用音乐唤醒了每一个奔赴的日子。"
                    else "${year}年的每一个清晨，你都在第一缕风里用旋律为自己按下开始键。"
                ) to (
                    if (track != null) "这一年以${track}开启过无数个晨曦，愿新岁依然向阳而听、步履不停。"
                    else "${year}年共奏响${countTag}破晓序曲，让明亮节拍贯穿了你的四季晨昏。"
                )
            }

            "午后光影漫步者" -> when (period) {
                ListeningReportPeriod.TODAY -> (
                    if (track != null) "今日午后阳光正好，适合在${track}的留白里慢慢散步。"
                    else "把今天最松弛的一段午后光影，轻轻折进耳机里的旋律中。"
                ) to (
                    if (artist != null) "今天午后伴着${artist}的旋律发呆，时间都变得柔软而缓慢。"
                    else "在今天的日光斜影里，偷得半日无事、一耳清风。"
                )
                ListeningReportPeriod.MONTH -> (
                    if (track != null) "这个月的慵懒午后，多亏有${track}替你裁出一段不被打扰的时光。"
                    else "本月共有${countTag}午后漫步，让音乐把忙碌日常隔出一片晴朗留白。"
                ) to (
                    if (artist != null) "这一月总在日光温热时遇见${artist}，把庸常午后听成了胶片电影。"
                    else "整个月收录${uniqueTag}午后清音，像微风翻过安静书页。"
                )
                ListeningReportPeriod.YEAR -> (
                    if (month != null) "${year}年最舒展的记忆藏在${month}的日光里，连同${track ?: "耳边慢歌"}一起闪闪发亮。"
                    else "${year}年你把无数个午后酿成了松弛的声景，让时光在旋律里缓缓流淌。"
                ) to (
                    if (artist != null) "这一年穿过四季光影，${artist}的旋律始终是你午后最好的散步搭档。"
                    else "${year}年共漫步过${uniqueTag}光影曲目，愿新的一年依然保有一方从容留白。"
                )
            }

            "晚风落日收藏家" -> when (period) {
                ListeningReportPeriod.TODAY -> (
                    if (track != null) "今天的晚风刚好吹过，耳机里的${track}替你留住了整片橘色黄昏。"
                    else "趁今日暮色渐沉，把一阵温柔晚风与心动旋律一起装进口袋。"
                ) to (
                    if (artist != null) "傍晚时分听见${artist}，今日所有的奔波都在落日余晖里慢慢融化。"
                    else "在今日白昼与黑夜的缝隙里，用一首歌接住沉落的霞光。"
                )
                ListeningReportPeriod.MONTH -> (
                    if (track != null) "这个月无数次在黄昏按下播放，${track}成了晚风最熟悉的回声。"
                    else "本月共收藏${countTag}日落声景，让每个归途都被温柔暮色包围。"
                ) to (
                    if (artist != null) "这一月的晚霞与归途，始终有${artist}在耳机里替你缓缓降温。"
                    else "这一个月用${uniqueTag}黄昏私藏，记录下每一次微风拂面的瞬间。"
                )
                ListeningReportPeriod.YEAR -> (
                    if (month != null) "${year}年最动人的黄昏落在${month}，晚风记得你循环${track ?: "心爱旋律"}时的温柔。"
                    else "${year}年你收藏了一整年的橘色日落，每一段晚风里都有旋律轻声作答。"
                ) to (
                    if (artist != null) "这一年走过四季归途，${artist}的声线与落日余晖一起写就了你的年度底色。"
                    else "${year}年用${countTag}傍晚聆听珍藏黄昏，愿来年归途依旧有晚风和歌相迎。"
                )
            }

            "专情单曲循环家" -> when (period) {
                ListeningReportPeriod.TODAY -> (
                    if (track != null) "今天的心事全都交给${track}了，好听的歌确实值得听一遍又一遍。"
                    else "今日只愿停留在最动心的那段旋律里，让单曲循环替你留住此刻。"
                ) to (
                    if (track != null) "今日份的偏爱毫无保留，${track}就是你此刻最贴切的情绪注脚。"
                    else "今天不必急着切歌，把最击中内心的那一首听个透彻。"
                )
                ListeningReportPeriod.MONTH -> (
                    if (track != null) "这个月你把${track}听进了日常纹理里，每一次重播都是心动的回响。"
                    else "本月反复落针的偏爱，让最珍贵的那几段旋律成了记忆坐标。"
                ) to (
                    if (artist != null) "这一月对${artist}的执着偏爱，让无数个瞬间都拥有了专属主题曲。"
                    else "这一个月你用${countTag}深情回味，证明真正热爱的歌从不嫌听腻。"
                )
                ListeningReportPeriod.YEAR -> (
                    if (track != null) "${year}年时光流转，唯有${track}被你一遍遍听成岁月的印章，久听不厌。"
                    else "${year}年值得反复循环的旋律，终会在回望时成为你最清澈的时光注脚。"
                ) to (
                    if (month != null && track != null) "从${month}到岁末，${track}陪你循环过无数心绪，成了${year}年最滚烫的偏爱。"
                    else "${year}年你用专注与长情把挚爱曲目刻进黑胶深纹，字字句句皆成念想。"
                )
            }

            "沉浸长卷深听者" -> when (period) {
                ListeningReportPeriod.TODAY -> (
                    if (track != null) "今天你安心潜入了一整段无打扰的声景，从${track}开始让时间慢了下来。"
                    else "今日拒绝碎片与浮躁，在绵长而安静的听觉长卷里与自己久别重逢。"
                ) to (
                    if (artist != null) "今天把整段专注时间交给${artist}，耳机之内便是自成宇宙的旷野。"
                    else "今日的每一次沉浸深听，都是给喧嚣世界按下的一次温柔静音键。"
                )
                ListeningReportPeriod.MONTH -> (
                    if (track != null) "这个月你多次沉入长卷深听，${track}像一枚书签停在最静谧的章节。"
                    else "本月以慢听主义丈量时光，每一次长段聆听都是心灵的深呼吸。"
                ) to (
                    if (artist != null) "这一月与${artist}共度的漫长声景，让琐碎日子重新拥有了完整呼吸感。"
                    else "整个月共展开${uniqueTag}曲目的沉浸画卷，不赶时间，只管倾听。"
                )
                ListeningReportPeriod.YEAR -> (
                    if (month != null) "${year}年在${month}最深的那片静谧里，你以长卷深听对抗了全年的喧嚣与匆忙。"
                    else "${year}年你用一场场不设终点的深度聆听，为自己修筑了一座安静的声音庇护所。"
                ) to (
                    if (track != null) "这一年从${track}延展出的漫长声景，见证了你每一次向内探索的宁静时刻。"
                    else "${year}年累计${countTag}沉淀与共鸣，愿新岁依然享有整片不被打断的慢听时光。"
                )
            }

            "完整主义品鉴家" -> when (period) {
                ListeningReportPeriod.TODAY -> (
                    if (track != null) "今天你认真听完了${track}的最后一秒尾奏，这是对旋律最体面的礼赞。"
                    else "今日拒绝快进与敷衍，每一首歌都在你耳畔走完了完整的起承转合。"
                ) to (
                    if (artist != null) "今天完整品鉴了${artist}的编曲细节，好作品的留白从来都在尾声里。"
                    else "今天用极高的专注听完每一段乐章，连最后的余韵也不肯错过。"
                )
                ListeningReportPeriod.MONTH -> (
                    if (track != null) "这个月你以一听到底的耐心，陪${track}走过每一个前奏与渐弱的尾音。"
                    else "本月几乎不曾草率切歌，每一首作品都在你的耳机里获得了完整生命。"
                ) to (
                    if (artist != null) "这一月完整聆听着${artist}的每处转折，细水长流才听得出真正匠心。"
                    else "整个月用${countTag}认真完播，写下属于品鉴家的从容听歌哲学。"
                )
                ListeningReportPeriod.YEAR -> (
                    if (track != null) "${year}年你始终保持着一听到底的笃定，从${track}的第一个音符直到余音散尽。"
                    else "${year}年拒绝快进的时代里，你仍愿为每一首好歌留出完整的时间与敬意。"
                ) to (
                    if (month != null) "${year}年尤以${month}的倾听最为沉静，愿来年的每一首相遇都值得你听至终章。"
                    else "${year}年累计${countTag}虔诚倾听，你听见的不仅是旋律，更是作品完整的呼吸。"
                )
            }

            "周末唱片漫游者" -> when (period) {
                ListeningReportPeriod.TODAY -> (
                    if (track != null) "今天适合把闹钟抛在脑后，让${track}伴着慢节奏填满整片闲暇时光。"
                    else "今日的松弛感由音乐签收，把缓慢而自由的节拍留给此刻的自己。"
                ) to (
                    if (artist != null) "趁今天节奏放慢，泡一杯热饮，听${artist}把闲适时光拉得很长很长。"
                    else "今日份的唱片慢漫游已开启，不必追赶任何日程。"
                )
                ListeningReportPeriod.MONTH -> (
                    if (track != null) "这个月的周末最令人期待，总有${track}陪你在慢时光里彻底卸下疲惫。"
                    else "本月把最饱满的听觉热情留给了周末，让黑胶松弛感治愈每一周。"
                ) to (
                    if (artist != null) "这一月每逢假期便打开${artist}，音乐成了你切换生活频道的温柔开关。"
                    else "整个月的周末唱片漫游里，${uniqueTag}好歌替你补足了整月电量。"
                )
                ListeningReportPeriod.YEAR -> (
                    if (month != null) "${year}年最惬意的周末落在${month}，${track ?: "耳畔唱片"}把你的休假日染成了温柔胶片。"
                    else "${year}年的无数个周末午后与夜晚，你用慢听与松弛为忙碌的一年留出了呼吸口。"
                ) to (
                    if (artist != null) "这一年每当世界放慢脚步，总有${artist}陪你在黑胶时光里自由漫游。"
                    else "${year}年收集了四季周末的温柔声景，愿新岁每一个假期都有好唱片相伴。"
                )
            }

            "工作日节拍同行者" -> when (period) {
                ListeningReportPeriod.TODAY -> (
                    if (track != null) "今天有${track}与你并肩前行，连通勤与专注的时刻都踩着轻快节拍。"
                    else "今日在忙碌与专注之间，耳机里的稳定律动一直默默替你撑起气场。"
                ) to (
                    if (artist != null) "今天伴着${artist}完成一件件小事，寻常工作日也因此闪着微光。"
                    else "把今天的效率与好心情，都交给耳畔恰到好处的日常配乐。"
                )
                ListeningReportPeriod.MONTH -> (
                    if (track != null) "这个月的通勤路与书桌旁，${track}一直在默默为你配乐加油。"
                    else "本月${countTag}日常节拍同行，让每一个认真努力的工作日都有韵律可循。"
                ) to (
                    if (artist != null) "这一月在奔赴与专注的日子里，${artist}成了你最默契的日常配乐师。"
                    else "整个月有${uniqueTag}作品随行左右，把平凡周中听出了电影感。"
                )
                ListeningReportPeriod.YEAR -> (
                    if (month != null) "${year}年走过${month}最专注的奔忙，也走过全年风尘仆仆，感谢音乐一路稳稳同行。"
                    else "${year}年的每一个日常出发与专注时刻，耳机里的节拍都曾是你最可靠的后盾。"
                ) to (
                    if (track != null) "这一年${track}伴你度过无数工作日晨昏，愿来年每一次奔赴依然自带背景音。"
                    else "${year}年用${countTag}律动陪伴了奋斗的四季，所有认真生活的日子都有回响。"
                )
            }

            "四季长情陪伴者" -> when (period) {
                ListeningReportPeriod.TODAY -> (
                    if (track != null) "又是一个与音乐相守的日子，今天的${track}续写着你的不断电陪伴。"
                    else "今天依然没有缺席耳机里的温柔约定，每一天都值得被旋律轻轻记录。"
                ) to (
                    if (artist != null) "日复一日的习惯里，今天依然由${artist}替你点亮平淡日常。"
                    else "今日再次按时赴约，让长情聆听成为生活最安稳的节拍。"
                )
                ListeningReportPeriod.MONTH -> (
                    if (track != null) "这个月几乎日日有歌作伴，${track}见证了你始终如一的听觉长情。"
                    else "本月绵延不断的相伴天数，让旋律像空气一样自然融进了你的每一天。"
                ) to (
                    if (artist != null) "这一月与${artist}朝夕相随，热爱从不是一时兴起，而是细水长流。"
                    else "整个月用${countTag}坚持与热爱，织就了一张不断电的声音日历。"
                )
                ListeningReportPeriod.YEAR -> (
                    if (month != null) "${year}年从初春到${month}再到冬雪，你以四季不断电的长情，把音乐活成了日常本身。"
                    else "${year}年日复一日的耳机陪伴，让每一段春夏秋冬都留下了清晰可辨的旋律体温。"
                ) to (
                    if (track != null) "这一年穿过漫长时光，${track}与你一同走过四季流转，长情如初、声声不息。"
                    else "${year}年累计${countTag}温柔相守，愿新的一年音乐依旧日日陪在你身旁。"
                )
            }

            "多源声场漫游家" -> when (period) {
                ListeningReportPeriod.TODAY -> (
                    if (track != null) "今天跨越不同音源遇见了${track}，真正动人的好声音从不被边界束缚。"
                    else "今日在不同声源之间自由切换，只为挑出此刻最顺耳的那一版旋律。"
                ) to (
                    if (artist != null) "今天顺着${artist}的足迹穿梭多源曲库，每一处落脚都是惊喜。"
                    else "今日跨源漫游、随心而听，好音乐值得在任何角落被发现。"
                )
                ListeningReportPeriod.MONTH -> (
                    if (track != null) "这个月你自在游走于多个声场，把${track}与各式版本悉数收入耳中。"
                    else "本月打破曲库边界自由漫游，只让最纯粹的音质与契合度做主。"
                ) to (
                    if (artist != null) "这一月在不同平台间寻觅${artist}的好声音，声场越辽阔，耳界越自由。"
                    else "整个月跨源收集${uniqueTag}心动作品，让听歌回归纯粹与无界。"
                )
                ListeningReportPeriod.YEAR -> (
                    if (month != null) "${year}年你跨越各大声源自由穿梭，尤其在${month}听见了最丰盈无界的声音版图。"
                    else "${year}年你不被任何单一平台圈定，在跨源无界的声场里拼出了独属自己的音乐地图。"
                ) to (
                    if (track != null) "这一年穿梭多源寻得${track}等${uniqueTag}好歌，愿来年继续自由漫游、听遍万物。"
                    else "${year}年累计${countTag}跨源探索，让每一次播放都直抵你最想要的那份纯粹原声。"
                )
            }

            "全星系音乐探索者" -> when (period) {
                ListeningReportPeriod.TODAY -> (
                    if (track != null) "今天又在辽阔声海里捕到${track}，好奇心永远是最好的音乐雷达。"
                    else "今日听见了这么多新鲜面孔与声景，你的听觉星图又向外扩张了一寸。"
                ) to (
                    if (artist != null) "今天从${artist}出发途经无数风格，每一次探索都藏着意想不到的心动。"
                    else "今日的耳畔是一场小型音乐节，每一首都通往新的风景。"
                )
                ListeningReportPeriod.MONTH -> (
                    if (track != null) "这个月你横跨众多创作者与曲风，从${track}一路听向更广阔的未知星海。"
                    else "本月共探索${uniqueTag}风格各异的作品，永远对下一首好歌保持热忱。"
                ) to (
                    if (artist != null) "这一月既遇见了${artist}，也邂逅了众多宝藏声音，你的曲库永远充满新鲜感。"
                    else "整个月在广阔声景里自在航行，收获了满满一册听觉奇遇。"
                )
                ListeningReportPeriod.YEAR -> (
                    if (month != null) "${year}年你像声景猎人般漫游整个音乐星系，在${month}点亮了最璀璨的一片星云。"
                    else "${year}年你与如此多的创作者擦肩共鸣，在无垠曲风里替自己收集了一整片星海。"
                ) to (
                    if (track != null) "这一年听过${uniqueTag}曲目，既有${track}作航标，也有无数新声等你来年继续发现。"
                    else "${year}年共留下${countTag}探索足迹，愿新岁依然怀抱好奇，奔赴下一场听觉奇遇。"
                )
            }

            "挚爱歌手头号拥趸" -> when (period) {
                ListeningReportPeriod.TODAY -> (
                    if (artist != null) "今天耳畔的主角毫无悬念是${artist}，熟悉的声音一响起便满心安稳。"
                    else "今天把最多的偏爱交给了那位最懂你的创作者，字字句句皆成共鸣。"
                ) to (
                    if (artist != null && track != null) "今日从${artist}的${track}里再次听见心动，有些声线天生与你契合。"
                    else "今日依然为心中那把独一无二的好声音驻足倾听。"
                )
                ListeningReportPeriod.MONTH -> (
                    if (artist != null) "这个月你把近乎一半的听歌时光献给了${artist}，这是属于头号知音的默契。"
                    else "本月在众多声音里一次次奔向挚爱歌手，热爱从来直白而热烈。"
                ) to (
                    if (artist != null && track != null) "这一月单听${artist}的${track}就足够动人，好的音乐人总能读懂你的心。"
                    else "整个月的耳机里反复回荡着同一份偏爱，陪伴你走过起落悲欢。"
                )
                ListeningReportPeriod.YEAR -> (
                    if (artist != null) "${year}年穿过人海与无数曲目，${artist}始终占据你耳机最中央的位置，无可替代。"
                    else "${year}年你把最炽热的偏爱留给了最懂你的创作者，让这一年的记忆有了清晰的声线。"
                ) to (
                    if (artist != null && month != null) "从${month}到岁末，${artist}的作品陪你度过了${year}年最难忘的时光，知音难觅，幸好有歌。"
                    else "${year}年累计${countTag}挚爱同行，愿来年的每一张新专与旧曲，依然由你第一时间签收。"
                )
            }

            "私人黑胶档案馆长" -> when (period) {
                ListeningReportPeriod.TODAY -> (
                    if (track != null) "今天从你的私人唱片墙里抽出${track}，每一张藏品都经得起岁月细听。"
                    else "今日在精心打理的曲库中随手落针，每一首都是经你认证的心头好。"
                ) to (
                    if (artist != null) "今天翻阅珍藏档案遇见${artist}，认真收藏的旋律总会在对的时刻发光。"
                    else "今日的每一段播放，都是私人黑胶馆里一次温柔的展陈。"
                )
                ListeningReportPeriod.MONTH -> (
                    if (track != null) "这个月你继续丰盈着自己的唱片档案馆，${track}已在藏品目录里熠熠生辉。"
                    else "本月一边收藏一边重温，每一颗红心都是你为好音乐盖下的印鉴。"
                ) to (
                    if (artist != null) "这一月把${artist}等心爱作品整齐归档，热爱在细心珍藏里愈发醇厚。"
                    else "整个月用${countTag}品藏与回味，将日常记忆悉数压成私人黑胶。"
                )
                ListeningReportPeriod.YEAR -> (
                    if (month != null) "${year}年你的私人黑胶档案馆愈发丰盛，${month}的珍藏与${track ?: "满墙红心"}见证了你的好品味。"
                    else "${year}年你认真收藏每一段心动旋律，亲手筑起了一座只属于自己的声音博物馆。"
                ) to (
                    if (track != null) "这一年从满柜典藏到循环最深的${track}，愿你来年继续收集世间所有温柔好歌。"
                    else "${year}年累计${countTag}精心归档，每一首被你留下的歌，终将成为往后余生的宝藏。"
                )
            }

            "轻雪微光拾音人" -> when (period) {
                ListeningReportPeriod.TODAY -> (
                    if (track != null) "今天不必贪多，一首${track}与几段私藏旋律，就足以点亮整日微光。"
                    else "今日拾起几首心爱小曲细细回味，少而精的听感最抚人心。"
                ) to (
                    if (artist != null) "今天只留${artist}的几首私藏在耳边轻轻流转，简单却足够温暖。"
                    else "今日份的轻雪微光已签收，几首私藏循环便胜过万千喧嚣。"
                )
                ListeningReportPeriod.MONTH -> (
                    if (track != null) "这个月你偏爱小而美的私藏歌单，${track}在反复聆听里愈发清澈动人。"
                    else "本月不求曲库庞杂，只留最合拍的${uniqueTag}微光旋律日日回味。"
                ) to (
                    if (artist != null) "这一月守着${artist}的几首心头好细水长流，简洁而丰盈。"
                    else "整个月以克制而深情的循环，把平凡日子听出了轻雪落肩的温柔。"
                )
                ListeningReportPeriod.YEAR -> (
                    if (track != null) "${year}年你以少胜多，把${track}等几首挚爱反复拾起，照亮了一整年的细碎微光。"
                    else "${year}年你偏爱克制而纯粹的私藏循环，几首真正懂你的歌便足以陪你走过四季。"
                ) to (
                    if (month != null) "${year}年在${month}拾起的那几段私藏微光，至今仍在耳畔轻响，愿新岁依然简单丰盈。"
                    else "${year}年用${uniqueTag}私藏写就温柔序章，好歌不必多，懂你三两首足矣。"
                )
            }

            else -> when (period) {
                ListeningReportPeriod.TODAY -> (
                    if (track != null) "今天在喧嚣之外，把一段清澈安静的时光留给了${track}。"
                    else "今日在喧嚣之外，留一处安静给音乐，让心绪随轻雪缓缓落定。"
                ) to (
                    if (artist != null) "今天与${artist}的旋律不期而遇，简单按下播放，世界便温柔了许多。"
                    else "今日以极简之心听见世界，每一个音符都是此刻心情最真实的留白。"
                )
                ListeningReportPeriod.MONTH -> (
                    if (track != null) "这个月随心听过${uniqueTag}旋律，其中${track}最轻盈地停在了你的记忆里。"
                    else "本月不设边界地随心而听，让每一首路过的歌都成为当下的温柔注脚。"
                ) to (
                    if (artist != null) "这一月途经${artist}等创作者的声景，脚步轻盈，耳畔清风常在。"
                    else "整个月留下${countTag}纯粹听觉足迹，简单、清澈、不负好时光。"
                )
                ListeningReportPeriod.YEAR -> (
                    if (month != null) "${year}年你以纯粹之心行过四季，${month}的旋律与${track ?: "每一次按下播放"}都值得久久珍藏。"
                    else "${year}年你在轻雪的陪伴下走过又一程山海，每一段旋律都是写给时光的清澈信笺。"
                ) to (
                    if (artist != null) "这一年途经${uniqueTag}曲目与${artist}的温柔回响，愿新的一年继续听见心之所向。"
                    else "${year}年共谱下${countTag}纯粹乐章，山高水长，愿音乐永远是你最轻盈的同行者。"
                )
            }
        }

        return if (variant == 0) pair.first else pair.second
    }

    private fun buildKnownTracksMap(
        knownTracks: List<Track>,
        legacyHistory: List<LegacyHistoryRecord>,
        favorites: List<Track>
    ): Map<String, Track> {
        val map = HashMap<String, Track>(knownTracks.size + legacyHistory.size + favorites.size)
        for (fav in favorites) {
            map[fav.id] = fav
        }
        for (row in legacyHistory) {
            val prev = map[row.track.id]
            map[row.track.id] = if (prev != null) mergeTrackCoverAndDuration(row.track, prev) else row.track
        }
        for (track in knownTracks) {
            val prev = map[track.id]
            map[track.id] = if (prev != null) mergeTrackCoverAndDuration(track, prev) else track
        }
        return map
    }

    private fun resolveTrackFromEvent(event: ListeningEvent, knownTracksById: Map<String, Track>): Track {
        val known = knownTracksById[event.trackId]
        val eventTrack = event.toTrack()
        return if (known != null) {
            mergeTrackCoverAndDuration(known, eventTrack)
        } else {
            eventTrack
        }
    }

    private fun mergeTrackCoverAndDuration(primary: Track, secondary: Track): Track {
        return primary.copy(
            title = primary.title.ifBlank { secondary.title },
            artist = primary.artist.ifBlank { secondary.artist },
            album = primary.album.ifBlank { secondary.album },
            coverUrl = primary.coverUrl?.takeIf { it.isNotBlank() } ?: secondary.coverUrl?.takeIf { it.isNotBlank() },
            durationMs = if (primary.durationMs > 0L) primary.durationMs else secondary.durationMs,
            artistNames = primary.artistNames.ifEmpty { secondary.artistNames }
        )
    }

    private fun applyExactEventCompletion(
        acc: TrackAccum,
        event: ListeningEvent,
        resolvedTrack: Track
    ) {
        val safeMs = event.listenedMs.coerceAtLeast(0L)
        val effectiveDur = if (event.durationMs > 0L) event.durationMs else estimateDurationMs(resolvedTrack)
        if (isEventCompleted(safeMs, effectiveDur)) {
            acc.completedPlayCount += 1
            acc.maxSingleEventRatio = maxOf(acc.maxSingleEventRatio, 1f)
        } else if (effectiveDur > 0L) {
            val ratio = (safeMs.toFloat() / effectiveDur.toFloat()).coerceIn(0f, 1f)
            acc.maxSingleEventRatio = maxOf(acc.maxSingleEventRatio, ratio)
        }
    }

    internal fun isEventCompleted(listenedMs: Long, effectiveDurationMs: Long): Boolean {
        if (effectiveDurationMs <= 0L) return false
        return listenedMs >= (effectiveDurationMs * 0.85).toLong() ||
            (effectiveDurationMs - listenedMs <= 5_000L && listenedMs >= effectiveDurationMs / 2L)
    }

    private fun computeSortedExactDayKeys(filteredEvents: List<ListeningEvent>): List<String> =
        filteredEvents
            .mapNotNull { ev -> runCatching { LocalDate.parse(ev.dayKey) }.getOrNull() }
            .distinct()
            .sorted()
            .map { it.format(DateTimeFormatter.ISO_LOCAL_DATE) }

    private fun computeWeekdayListenRatio(filteredEvents: List<ListeningEvent>, zoneId: ZoneId): Float {
        var weekdayMs = 0L
        var totalExactMs = 0L
        for (ev in filteredEvents) {
            val safeMs = ev.listenedMs.coerceAtLeast(0L)
            if (safeMs <= 0L) continue
            val date = runCatching { LocalDate.parse(ev.dayKey) }.getOrNull()
                ?: if (ev.startedAt > 0L) Instant.ofEpochMilli(ev.startedAt).atZone(zoneId).toLocalDate() else null
            if (date != null) {
                totalExactMs += safeMs
                if (date.dayOfWeek.value in 1..5) {
                    weekdayMs += safeMs
                }
            }
        }
        return if (totalExactMs > 0L) {
            (weekdayMs.toDouble() / totalExactMs.toDouble()).toFloat().coerceIn(0f, 1f)
        } else {
            0f
        }
    }

    private fun computeSessionMetrics(filteredEvents: List<ListeningEvent>): SessionMetrics {
        if (filteredEvents.isEmpty()) return SessionMetrics()
        val sorted = filteredEvents.sortedWith(
            compareBy<ListeningEvent> { it.startedAt }
                .thenBy { it.id }
                .thenBy { it.trackId }
        )
        val sessions = ArrayList<Long>()
        var currentMs = sorted[0].listenedMs.coerceAtLeast(0L)
        var prevEnd = sorted[0].startedAt + currentMs

        for (i in 1 until sorted.size) {
            val next = sorted[i]
            val nextMs = next.listenedMs.coerceAtLeast(0L)
            val gap = next.startedAt - prevEnd
            if (gap <= 300_000L) {
                currentMs += nextMs
            } else {
                sessions.add(currentMs)
                currentMs = nextMs
            }
            prevEnd = next.startedAt + nextMs
        }
        sessions.add(currentMs)

        val count = sessions.size
        val avg = if (count > 0) sessions.sum() / count else 0L
        val longest = sessions.maxOrNull() ?: 0L
        var shortCnt = 0
        var mediumCnt = 0
        var deepCnt = 0
        for (s in sessions) {
            when {
                s < 600_000L -> shortCnt++
                s < 1_800_000L -> mediumCnt++
                else -> deepCnt++
            }
        }
        return SessionMetrics(
            sessionCount = count,
            averageSessionMs = avg,
            longestSessionMs = longest,
            shortSessionCount = shortCnt,
            mediumSessionCount = mediumCnt,
            deepSessionCount = deepCnt
        )
    }

    private fun trackStatComparator(): Comparator<TrackAccum> =
        compareByDescending<TrackAccum> { it.playCount }
            .thenByDescending { it.listenedMs }
            .thenBy { it.track.title }

    private fun estimateDurationMs(track: Track): Long =
        track.durationMs.takeIf { it > 0L } ?: DEFAULT_ESTIMATED_TRACK_DURATION_MS

    private fun msToDisplayMinutes(ms: Long): Int {
        if (ms <= 0L) return 0
        return maxOf(1, ((ms + 30_000L) / 60_000L).toInt())
    }

    private fun isLateNightHour(hour: Int): Boolean = hour in 22..23 || hour in 0..4

    private fun resolveMonthIndex(event: ListeningEvent, currentYear: Int, zoneId: ZoneId): Int {
        if (event.year != currentYear) return -1
        val fromKey = event.monthKey.substringAfter("-", "").toIntOrNull()
        if (fromKey != null && fromKey in 1..12) return fromKey - 1
        if (event.startedAt > 0L) {
            val zoned = Instant.ofEpochMilli(event.startedAt).atZone(zoneId)
            if (zoned.year == currentYear) return zoned.monthValue - 1
        }
        return -1
    }

    private fun epochToDayKey(epochMs: Long, zoneId: ZoneId): String =
        Instant.ofEpochMilli(epochMs).atZone(zoneId).toLocalDate().format(DateTimeFormatter.ISO_LOCAL_DATE)

    private fun epochToMonthKey(epochMs: Long, zoneId: ZoneId): String {
        val zoned = Instant.ofEpochMilli(epochMs).atZone(zoneId)
        return "%04d-%02d".format(Locale.US, zoned.year, zoned.monthValue)
    }
}
