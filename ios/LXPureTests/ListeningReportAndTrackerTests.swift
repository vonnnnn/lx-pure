import Foundation
import XCTest
@testable import LXPure

final class ListeningReportAndTrackerTests: XCTestCase {

    private let shanghaiTimeZone = TimeZone(identifier: "Asia/Shanghai")!

    private func epochAt(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int = 0
    ) -> Int64 {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = shanghaiTimeZone
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        let date = cal.date(from: comps)!
        return Int64((date.timeIntervalSince1970 * 1000.0).rounded())
    }

    private func makeTrack(
        id: String,
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        source: MusicSource = .wy,
        durationMs: Int64 = 210_000,
        coverUrl: String? = "DEFAULT_COVER"
    ) -> Track {
        let resolvedCover = (coverUrl == "DEFAULT_COVER") ? "https://example.com/\(id).jpg" : coverUrl
        return Track(
            id: id,
            title: title ?? "Track \(id)",
            artist: artist ?? "Artist \(id)",
            album: album ?? "Album \(id)",
            source: source,
            songmid: id,
            durationMs: durationMs,
            coverUrl: resolvedCover
        )
    }

    private func makeEvent(
        trackId: String,
        title: String? = nil,
        artist: String? = nil,
        sourceCode: String = "wy",
        durationMs: Int64 = 210_000,
        listenedMs: Int64 = 180_000,
        year: Int = 2026,
        month: Int = 12,
        day: Int = 25,
        hour: Int = 20,
        coverUrl: String? = "DEFAULT_COVER"
    ) -> ListeningEvent {
        let startedAt = epochAt(year: year, month: month, day: day, hour: hour)
        let dayKey = String(format: "%04d-%02d-%02d", year, month, day)
        let monthKey = String(format: "%04d-%02d", year, month)
        let resolvedCover = (coverUrl == "DEFAULT_COVER") ? "https://example.com/\(trackId).jpg" : coverUrl
        return ListeningEvent(
            trackId: trackId,
            title: title ?? "Title \(trackId)",
            artist: artist ?? "Artist \(trackId)",
            album: "Album",
            coverUrl: resolvedCover,
            sourceCode: sourceCode,
            durationMs: durationMs,
            listenedMs: listenedMs,
            startedAt: startedAt,
            dayKey: dayKey,
            monthKey: monthKey,
            year: year,
            hourOfDay: hour
        )
    }

    // MARK: - 1. ListeningSessionTracker Tests

    func testTrackerFiltersQuickSkipUnder15Seconds() {
        var tracker = ListeningSessionTracker()
        let track = makeTrack(id: "wy_1", durationMs: 200_000)
        let startEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 23, minute: 15)

        var mono: Int64 = 1_000
        XCTAssertNil(tracker.onPlayingTick(track: track, nowMonotonicMs: mono, nowEpochMs: startEpoch, timeZone: shanghaiTimeZone))
        for _ in 0..<14 {
            mono += 1_000
            XCTAssertNil(tracker.onPlayingTick(track: track, nowMonotonicMs: mono, nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone))
        }
        XCTAssertEqual(tracker.currentAccumulatedMs, 14_000)
        XCTAssertLessThan(tracker.currentAccumulatedMs, ListeningSessionTracker.minEffectiveListenMs)
        XCTAssertNil(tracker.flush(nowEpochMs: startEpoch + 15_000, timeZone: shanghaiTimeZone))
    }

    func testTrackerSettlesValidEventWithDeterministicDateKeys() {
        var tracker = ListeningSessionTracker()
        let track = makeTrack(id: "wy_2", title: "夜曲", artist: "周杰伦", durationMs: 226_000)
        let startEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 23, minute: 45)

        var mono: Int64 = 0
        tracker.onPlayingTick(track: track, nowMonotonicMs: mono, nowEpochMs: startEpoch, timeZone: shanghaiTimeZone)
        for _ in 0..<15 {
            mono += 1_000
            tracker.onPlayingTick(track: track, nowMonotonicMs: mono, nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        }

        let settled = tracker.flush(nowEpochMs: startEpoch + 20_000, timeZone: shanghaiTimeZone)
        XCTAssertNotNil(settled)
        XCTAssertEqual(settled?.trackId, "wy_2")
        XCTAssertEqual(settled?.title, "夜曲")
        XCTAssertEqual(settled?.artist, "周杰伦")
        XCTAssertEqual(settled?.listenedMs, 15_000)
        XCTAssertEqual(settled?.dayKey, "2026-12-25")
        XCTAssertEqual(settled?.monthKey, "2026-12")
        XCTAssertEqual(settled?.year, 2026)
        XCTAssertEqual(settled?.hourOfDay, 23)
        // Second flush after reset returns nil
        XCTAssertNil(tracker.flush(nowEpochMs: startEpoch + 25_000, timeZone: shanghaiTimeZone))
    }

    func testTrackerAccumulatesAcrossPauseAndResumeWithoutCountingPausedGap() {
        var tracker = ListeningSessionTracker()
        let track = makeTrack(id: "wy_pause", durationMs: 210_000)
        let startEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 8, minute: 30)

        var mono: Int64 = 0
        tracker.onPlayingTick(track: track, nowMonotonicMs: mono, nowEpochMs: startEpoch, timeZone: shanghaiTimeZone)
        for _ in 0..<10 {
            mono += 1_000
            tracker.onPlayingTick(track: track, nowMonotonicMs: mono, nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        }
        XCTAssertEqual(tracker.currentAccumulatedMs, 10_000)

        // Pause for 5 full minutes
        tracker.onPaused()
        mono += 300_000

        // Resume on same track: re-anchors without counting the 5-minute pause
        tracker.onPlayingTick(track: track, nowMonotonicMs: mono, nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        XCTAssertEqual(tracker.currentAccumulatedMs, 10_000)

        for _ in 0..<8 {
            mono += 1_000
            tracker.onPlayingTick(track: track, nowMonotonicMs: mono, nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        }
        XCTAssertEqual(tracker.currentAccumulatedMs, 18_000)

        let settled = tracker.flush(nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        XCTAssertNotNil(settled)
        XCTAssertEqual(settled?.listenedMs, 18_000)
    }

    func testTrackerClampsSleepOrClockJumpDeltaAndSingleSessionMax() {
        var tracker = ListeningSessionTracker()
        let track = makeTrack(id: "wy_jump", durationMs: 240_000)
        let startEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 14)

        tracker.onPlayingTick(track: track, nowMonotonicMs: 10_000, nowEpochMs: startEpoch, timeZone: shanghaiTimeZone)
        // Simulate 10-minute sleep jump in a single tick
        tracker.onPlayingTick(track: track, nowMonotonicMs: 610_000, nowEpochMs: startEpoch + 600_000, timeZone: shanghaiTimeZone)
        XCTAssertEqual(tracker.currentAccumulatedMs, ListeningSessionTracker.maxTickDeltaMs)

        // Negative monotonic jitter clamps to 0
        tracker.onPlayingTick(track: track, nowMonotonicMs: 500_000, nowEpochMs: startEpoch + 601_000, timeZone: shanghaiTimeZone)
        XCTAssertEqual(tracker.currentAccumulatedMs, ListeningSessionTracker.maxTickDeltaMs)
        XCTAssertNil(tracker.flush(nowEpochMs: startEpoch + 602_000, timeZone: shanghaiTimeZone))

        // Verify 4-hour single session cap (2h preserved, 5h clamped to 4h)
        XCTAssertEqual(ListeningSessionTracker.maxSingleSessionMs, 14_400_000)

        var mono: Int64 = 0
        tracker.onPlayingTick(track: track, nowMonotonicMs: mono, nowEpochMs: startEpoch, timeZone: shanghaiTimeZone)
        for _ in 0..<3_600 {
            mono += ListeningSessionTracker.maxTickDeltaMs
            tracker.onPlayingTick(track: track, nowMonotonicMs: mono, nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        }
        let twoHours = tracker.flush(nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        XCTAssertNotNil(twoHours)
        XCTAssertEqual(twoHours?.listenedMs, 7_200_000)

        mono = 0
        tracker.onPlayingTick(track: track, nowMonotonicMs: mono, nowEpochMs: startEpoch, timeZone: shanghaiTimeZone)
        for _ in 0..<9_000 {
            mono += ListeningSessionTracker.maxTickDeltaMs
            tracker.onPlayingTick(track: track, nowMonotonicMs: mono, nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        }
        let capped = tracker.flush(nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        XCTAssertNotNil(capped)
        XCTAssertEqual(capped?.listenedMs, ListeningSessionTracker.maxSingleSessionMs)
    }

    func testTrackerHonorsShortTrackHalfDurationThreshold() {
        var tracker = ListeningSessionTracker()
        let short20s = makeTrack(id: "wy_short20", durationMs: 20_000)
        let startEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 12)

        // 9s < 10s threshold -> filtered out
        var mono: Int64 = 0
        tracker.onPlayingTick(track: short20s, nowMonotonicMs: mono, nowEpochMs: startEpoch, timeZone: shanghaiTimeZone)
        for _ in 0..<9 {
            mono += 1_000
            tracker.onPlayingTick(track: short20s, nowMonotonicMs: mono, nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        }
        XCTAssertNil(tracker.flush(nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone))

        // 10s >= 10s threshold -> settled
        mono = 0
        tracker.onPlayingTick(track: short20s, nowMonotonicMs: mono, nowEpochMs: startEpoch, timeZone: shanghaiTimeZone)
        for _ in 0..<10 {
            mono += 1_000
            tracker.onPlayingTick(track: short20s, nowMonotonicMs: mono, nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        }
        let settled = tracker.flush(nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        XCTAssertNotNil(settled)
        XCTAssertEqual(settled?.listenedMs, 10_000)

        // Ultra-short 4s track has floor threshold 3s
        XCTAssertEqual(ListeningSessionTracker.effectiveThresholdMs(forTrackDurationMs: 4_000), 3_000)
    }

    func testTrackerTrackSwitchFlushesPreviousAndCheckpointPreservesSubThreshold() {
        var tracker = ListeningSessionTracker()
        let trackAInitial = makeTrack(id: "wy_a", title: "A", durationMs: 0, coverUrl: nil)
        let trackAEnriched = makeTrack(id: "wy_a", title: "A", durationMs: 180_000, coverUrl: "https://cdn/a.jpg")
        let trackB = makeTrack(id: "tx_b", title: "B", source: .tx, durationMs: 200_000)
        let startEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 19)

        var mono: Int64 = 0
        XCTAssertNil(tracker.onPlayingTick(track: trackAInitial, nowMonotonicMs: mono, nowEpochMs: startEpoch, timeZone: shanghaiTimeZone))
        for _ in 0..<16 {
            mono += 1_000
            XCTAssertNil(tracker.onPlayingTick(track: trackAEnriched, nowMonotonicMs: mono, nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone))
        }

        // Switching to Track B immediately settles Track A with enriched metadata and initializes Track B
        mono += 1_000
        let flushedA = tracker.onPlayingTick(track: trackB, nowMonotonicMs: mono, nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        XCTAssertNotNil(flushedA)
        XCTAssertEqual(flushedA?.trackId, "wy_a")
        XCTAssertEqual(flushedA?.coverUrl, "https://cdn/a.jpg")
        XCTAssertEqual(flushedA?.durationMs, 180_000)
        XCTAssertEqual(flushedA?.listenedMs, 16_000)
        XCTAssertEqual(tracker.currentAccumulatedMs, 0)

        // checkpointIfEffective leaves sub-threshold progress untouched
        for _ in 0..<10 {
            mono += 1_000
            tracker.onPlayingTick(track: trackB, nowMonotonicMs: mono, nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        }
        XCTAssertNil(tracker.checkpointIfEffective(nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone))
        XCTAssertEqual(tracker.currentAccumulatedMs, 10_000)

        for _ in 0..<6 {
            mono += 1_000
            tracker.onPlayingTick(track: trackB, nowMonotonicMs: mono, nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        }
        let checkpointedB = tracker.checkpointIfEffective(nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        XCTAssertNotNil(checkpointedB)
        XCTAssertEqual(checkpointedB?.trackId, "tx_b")
        XCTAssertEqual(checkpointedB?.listenedMs, 16_000)
        // Session stays active and non-destructive after checkpoint
        XCTAssertEqual(tracker.activeTrackId, "tx_b")
        XCTAssertEqual(tracker.currentAccumulatedMs, 16_000)
    }

    // MARK: - 2. ListeningReportBuilder Tests

    func testBuilderAggregatesExactLedgerAcrossPeriodsStreaksHoursMonthsAndArtists() {
        let nowEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 21)
        let fullTrack1 = makeTrack(
            id: "wy_1",
            title: "千里之外",
            artist: "周杰伦 / 费玉清",
            source: .wy,
            coverUrl: "https://img/qlzw.jpg"
        )
        let events = [
            // Cross-month 4-day streak: Jan 30, Jan 31, Feb 1, Feb 2
            makeEvent(trackId: "wy_1", title: "千里之外", artist: "周杰伦 / 费玉清", listenedMs: 240_000, year: 2026, month: 1, day: 30, hour: 23),
            makeEvent(trackId: "wy_1", title: "千里之外", artist: "周杰伦 / 费玉清", listenedMs: 240_000, year: 2026, month: 1, day: 31, hour: 23),
            makeEvent(trackId: "wy_2", title: "晴天", artist: "周杰伦", listenedMs: 240_000, year: 2026, month: 2, day: 1, hour: 15),
            makeEvent(trackId: "tx_3", title: "Back in Black", artist: "AC/DC", sourceCode: "tx", listenedMs: 180_000, year: 2026, month: 2, day: 2, hour: 8),
            // December events (includes today Dec 25)
            makeEvent(trackId: "wy_1", title: "千里之外", artist: "周杰伦 / 费玉清", listenedMs: 300_000, year: 2026, month: 12, day: 24, hour: 23),
            makeEvent(trackId: "wy_1", title: "千里之外", artist: "周杰伦 / 费玉清", listenedMs: 300_000, year: 2026, month: 12, day: 25, hour: 23),
            makeEvent(trackId: "kw_4", title: "深夜电台", artist: "陈奕迅 (feat. 王菲)", sourceCode: "kw", listenedMs: 180_000, year: 2026, month: 12, day: 25, hour: 1),
            makeEvent(trackId: "wy_unknown", title: "本地录音", artist: "未知歌手", listenedMs: 60_000, year: 2026, month: 12, day: 25, hour: 15),
            // Previous year event (must be excluded from 2026 YEAR report)
            makeEvent(trackId: "wy_old", title: "旧曲", artist: "旧人", listenedMs: 600_000, year: 2025, month: 12, day: 31, hour: 22)
        ]

        let yearReport = ListeningReportBuilder.build(
            period: .year,
            events: events,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone,
            knownTracks: [fullTrack1]
        )

        XCTAssertTrue(yearReport.hasData)
        XCTAssertFalse(yearReport.isEstimatedFromLegacy)
        XCTAssertTrue(yearReport.hasPreciseHourlyData)
        XCTAssertEqual(yearReport.periodLabel, "2026 年度")
        XCTAssertEqual(yearReport.year, 2026)
        XCTAssertEqual(yearReport.totalPlayCount, 8)
        XCTAssertEqual(yearReport.totalListenedMs, 1_740_000)
        XCTAssertEqual(yearReport.uniqueTrackCount, 5)
        XCTAssertEqual(yearReport.activeDays, 6)
        XCTAssertEqual(yearReport.longestStreakDays, 4)

        // Top Track #1
        XCTAssertEqual(yearReport.topTracks.first?.track.id, "wy_1")
        XCTAssertEqual(yearReport.topTracks.first?.playCount, 4)
        XCTAssertEqual(yearReport.topTracks.first?.track.coverUrl, "https://img/qlzw.jpg")

        // Multi-artist splitting: 周杰伦, 费玉清, AC/DC, 陈奕迅, 王菲 (unknown excluded when real artists exist)
        XCTAssertEqual(yearReport.uniqueArtistCount, 5)
        XCTAssertEqual(yearReport.topArtists.first?.name, "周杰伦")
        XCTAssertEqual(yearReport.topArtists.first?.playCount, 5)
        XCTAssertEqual(yearReport.topArtists.first?.distinctTracks, 2)
        XCTAssertTrue(yearReport.topArtists.contains(where: { $0.name == "费玉清" }))
        XCTAssertTrue(yearReport.topArtists.contains(where: { $0.name == "AC/DC" }))

        // Hourly 24 buckets, peak hour 23, late night track
        XCTAssertEqual(yearReport.hourlyMinutes.count, 24)
        XCTAssertEqual(yearReport.peakHour, 23)
        XCTAssertEqual(yearReport.peakHourLabel, "深夜 23:00")
        XCTAssertEqual(yearReport.lateNightTrack?.track.id, "wy_1")

        // Monthly 12 buckets, peak month 12
        XCTAssertEqual(yearReport.monthlyMinutes.count, 12)
        XCTAssertEqual(yearReport.peakMonth, 12)
        XCTAssertGreaterThan(yearReport.monthlyMinutes[0], 0)
        XCTAssertGreaterThan(yearReport.monthlyMinutes[1], 0)
        XCTAssertGreaterThan(yearReport.monthlyMinutes[11], yearReport.monthlyMinutes[0])

        // Platform shares
        XCTAssertEqual(yearReport.platformShares.count, 3)
        XCTAssertEqual(yearReport.platformShares.first?.sourceCode, "wy")
        XCTAssertEqual(yearReport.platformShares.first?.label, "网易云音乐")

        // MONTH filter only sees December 2026 (4 events)
        let monthReport = ListeningReportBuilder.build(
            period: .month,
            events: events,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(monthReport.periodLabel, "2026年12月")
        XCTAssertEqual(monthReport.totalPlayCount, 4)
        XCTAssertEqual(monthReport.activeDays, 2)
        XCTAssertEqual(monthReport.longestStreakDays, 2)

        // TODAY filter only sees 2026-12-25 (3 events)
        let todayReport = ListeningReportBuilder.build(
            period: .today,
            events: events,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(todayReport.periodLabel, "12月25日 · 今日")
        XCTAssertEqual(todayReport.totalPlayCount, 3)
        XCTAssertEqual(todayReport.activeDays, 1)
    }

    func testBuilderColdStartLegacyFallbackIsHonestAndNeverLeaksOldPlaysIntoToday() {
        let nowEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 16)
        let yesterdayEpoch = epochAt(year: 2026, month: 12, day: 24, hour: 20)
        let lastMonthEpoch = epochAt(year: 2026, month: 11, day: 10, hour: 14)
        let lastYearEpoch = epochAt(year: 2025, month: 12, day: 30, hour: 20)

        let trackToday = makeTrack(id: "wy_today", title: "今日旧记录", artist: "歌手甲", durationMs: 200_000)
        let trackOld = makeTrack(id: "tx_old", title: "昨日热歌", artist: "歌手乙", source: .tx, durationMs: 180_000)
        let favOnly = makeTrack(id: "kw_fav", title: "珍藏单曲", artist: "歌手丙", source: .kw, durationMs: 0)

        let legacy = [
            LegacyHistoryRecord(track: trackToday, playCount: 50, playedAt: nowEpoch - 3_600_000),
            LegacyHistoryRecord(track: trackOld, playCount: 20, playedAt: yesterdayEpoch),
            LegacyHistoryRecord(track: makeTrack(id: "kg_nov", source: .kg), playCount: 10, playedAt: lastMonthEpoch),
            LegacyHistoryRecord(track: makeTrack(id: "wy_2025", source: .wy), playCount: 99, playedAt: lastYearEpoch)
        ]

        // 1. YEAR with pre-ledger 2026 legacy history excludes 2025 rows and does not fabricate extra favorite plays
        let yearReport = ListeningReportBuilder.build(
            period: .year,
            events: [],
            legacyHistory: legacy,
            favorites: [favOnly],
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertTrue(yearReport.hasData)
        XCTAssertTrue(yearReport.isEstimatedFromLegacy)
        XCTAssertFalse(yearReport.hasPreciseHourlyData)
        XCTAssertEqual(yearReport.uniqueTrackCount, 3)
        XCTAssertEqual(yearReport.totalPlayCount, 80) // 50 + 20 + 10 (excludes 2025 row)
        XCTAssertNil(yearReport.peakHour)
        XCTAssertNil(yearReport.lateNightTrack)

        // 2. YEAR cold-start with NO events and NO legacy seeds showcase cleanly from favorites
        let favShowcase = ListeningReportBuilder.build(
            period: .year,
            events: [],
            legacyHistory: [],
            favorites: [favOnly],
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertTrue(favShowcase.hasData)
        XCTAssertTrue(favShowcase.isEstimatedFromLegacy)
        XCTAssertFalse(favShowcase.hasPreciseHourlyData)
        XCTAssertEqual(favShowcase.uniqueTrackCount, 1)
        XCTAssertEqual(favShowcase.totalPlayCount, 1)
        XCTAssertEqual(favShowcase.activeDays, 1)
        XCTAssertEqual(favShowcase.longestStreakDays, 1)

        // 3. TODAY is driven strictly by exact ListeningEvents (NEVER polluted by 0-second legacyHistory!)
        let todayReport = ListeningReportBuilder.build(
            period: .today,
            events: [],
            legacyHistory: legacy,
            favorites: [favOnly],
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertFalse(todayReport.hasData)
        XCTAssertEqual(todayReport.totalPlayCount, 0)

        // 4. MONTH includes only December 2026 legacy rows (excludes November & 2025 rows)
        // and caps each frozen snapshot track's monthly contribution to 1 play.
        let monthReport = ListeningReportBuilder.build(
            period: .month,
            events: [],
            legacyHistory: legacy,
            favorites: [favOnly],
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone,
            legacySnapshotYear: 2026,
            legacySnapshotMonthKey: "2026-12"
        )
        XCTAssertTrue(monthReport.hasData)
        XCTAssertTrue(monthReport.isEstimatedFromLegacy)
        XCTAssertEqual(monthReport.uniqueTrackCount, 2)
        XCTAssertEqual(monthReport.totalPlayCount, 2)
    }

    func testBuilderResolvesAllSixteenMusicPersonaArchetypesAndRichTags() {
        let nowEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 18)
        let bannedLegacyTags: Set<String> = ["网易云主力", "QQ主力", "酷狗主力", "酷我主力", "汽水主力", "晚风 20:00"]

        func assertRichTags(_ report: ListeningReport, file: StaticString = #filePath, line: UInt = #line) {
            let tags = report.persona.tags
            XCTAssertTrue((4...6).contains(tags.count), "Expected 4..6 tags for \(report.persona.title), got \(tags)", file: file, line: line)
            XCTAssertEqual(Set(tags).count, tags.count, "Duplicate tags found: \(tags)", file: file, line: line)
            for tag in tags {
                XCTAssertFalse(tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, file: file, line: line)
                XCTAssertFalse(bannedLegacyTags.contains(tag), "Legacy boring tag leaked: \(tag)", file: file, line: line)
            }
        }

        // 1. 深夜旋律守夜人 (22..04 >= 35%)
        let lateNight = ListeningReportBuilder.build(
            period: .year,
            events: [
                makeEvent(trackId: "a", listenedMs: 300_000, hour: 23),
                makeEvent(trackId: "b", listenedMs: 300_000, hour: 1),
                makeEvent(trackId: "c", listenedMs: 120_000, hour: 10)
            ],
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(lateNight.persona.title, "深夜旋律守夜人")
        XCTAssertEqual(lateNight.persona.accentHex, 0x818CF8)
        XCTAssertTrue(lateNight.persona.tags.contains("月光频段"))
        XCTAssertTrue(lateNight.persona.tags.contains("深夜电台"))
        assertRichTags(lateNight)

        // 2. 破晓晨光唤醒师 (05..09 >= 35%)
        let morning = ListeningReportBuilder.build(
            period: .year,
            events: [
                makeEvent(trackId: "a", listenedMs: 300_000, hour: 7),
                makeEvent(trackId: "b", listenedMs: 300_000, hour: 8),
                makeEvent(trackId: "c", listenedMs: 120_000, hour: 10)
            ],
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(morning.persona.title, "破晓晨光唤醒师")
        XCTAssertEqual(morning.persona.accentHex, 0x38BDF8)
        XCTAssertEqual(morning.peakHourLabel, "通勤 07:00")
        XCTAssertTrue(morning.persona.tags.contains("破晓序曲"))
        assertRichTags(morning)

        // 3. 午后光影漫步者 (12..17 >= 40%)
        let afternoon = ListeningReportBuilder.build(
            period: .year,
            events: [
                makeEvent(trackId: "af1", listenedMs: 240_000, hour: 14),
                makeEvent(trackId: "af2", listenedMs: 240_000, hour: 15),
                makeEvent(trackId: "af3", listenedMs: 120_000, hour: 10)
            ],
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(afternoon.persona.title, "午后光影漫步者")
        XCTAssertTrue(afternoon.persona.tags.contains("午后留白"))
        assertRichTags(afternoon)

        // 4. 晚风落日收藏家 (18..21 >= 38%)
        let evening = ListeningReportBuilder.build(
            period: .year,
            events: [
                makeEvent(trackId: "ev1", listenedMs: 240_000, hour: 19),
                makeEvent(trackId: "ev2", listenedMs: 240_000, hour: 20),
                makeEvent(trackId: "ev3", listenedMs: 120_000, hour: 10)
            ],
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(evening.persona.title, "晚风落日收藏家")
        XCTAssertTrue(evening.persona.tags.contains("橘色黄昏"))
        assertRichTags(evening)

        // 5. 专情单曲循环家 (Top1 ratio >= 25% && >= 5 plays)
        let repeatEvents = (1...5).map { _ in
            makeEvent(trackId: "fav_loop", title: "最爱", artist: "单曲王", durationMs: 240_000, listenedMs: 60_000, hour: 10)
        } + [
            makeEvent(trackId: "other_1", artist: "歌手1", durationMs: 240_000, listenedMs: 60_000, hour: 11),
            makeEvent(trackId: "other_2", artist: "歌手2", durationMs: 240_000, listenedMs: 60_000, hour: 11)
        ]
        let loyalist = ListeningReportBuilder.build(
            period: .year,
            events: repeatEvents,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(loyalist.persona.title, "专情单曲循环家")
        XCTAssertEqual(loyalist.persona.accentHex, 0xFB7185)
        XCTAssertTrue(loyalist.persona.tags.contains("单曲入魂"))
        XCTAssertTrue(loyalist.persona.tags.contains("重听回味派"))
        assertRichTags(loyalist)

        // 6. 沉浸长卷深听者 (averageSessionMs >= 20m)
        let deepSession = ListeningReportBuilder.build(
            period: .year,
            events: [
                makeEvent(trackId: "ds1", artist: "A", durationMs: 1_800_000, listenedMs: 1_560_000, day: 25, hour: 10)
            ],
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(deepSession.persona.title, "沉浸长卷深听者")
        XCTAssertTrue(deepSession.persona.tags.contains("慢听主义"))
        XCTAssertTrue(deepSession.persona.tags.contains("深听沉浸派"))
        assertRichTags(deepSession)

        // 7. 完整主义品鉴家 (totalPlayCount >= 6 && completionRate >= 85%)
        let completionEvents = (1...6).map { idx in
            makeEvent(
                trackId: "cp_\(idx)",
                artist: "歌手\(idx)",
                durationMs: 180_000,
                listenedMs: 175_000,
                day: 24 + (idx % 2),
                hour: 10 + (idx % 2)
            )
        }
        let perfectionist = ListeningReportBuilder.build(
            period: .year,
            events: completionEvents,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(perfectionist.persona.title, "完整主义品鉴家")
        XCTAssertTrue(perfectionist.persona.tags.contains("一听到底"))
        XCTAssertTrue(perfectionist.persona.tags.contains("高完播控"))
        assertRichTags(perfectionist)

        // 8. 周末唱片漫游者 (totalPlayCount >= 4 && weekdayListenRatio <= 0.50; Dec 12 Sat & Dec 13 Sun)
        let weekendEvents = [
            makeEvent(trackId: "wk1", artist: "A", durationMs: 240_000, listenedMs: 60_000, day: 12, hour: 10),
            makeEvent(trackId: "wk2", artist: "B", durationMs: 240_000, listenedMs: 60_000, day: 12, hour: 11),
            makeEvent(trackId: "wk3", artist: "C", durationMs: 240_000, listenedMs: 60_000, day: 13, hour: 10),
            makeEvent(trackId: "wk4", artist: "D", durationMs: 240_000, listenedMs: 60_000, day: 13, hour: 11)
        ]
        let weekendRoamer = ListeningReportBuilder.build(
            period: .year,
            events: weekendEvents,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(weekendRoamer.persona.title, "周末唱片漫游者")
        XCTAssertTrue(weekendRoamer.persona.tags.contains("周末慢时光"))
        assertRichTags(weekendRoamer)

        // 9. 工作日节拍同行者 (activeDays >= 3 && weekdayListenRatio >= 0.78; Dec 7 Mon, 8 Tue, 9 Wed)
        let weekdayEvents = [
            makeEvent(trackId: "wd1", artist: "A", durationMs: 240_000, listenedMs: 60_000, day: 7, hour: 10),
            makeEvent(trackId: "wd2", artist: "B", durationMs: 240_000, listenedMs: 60_000, day: 8, hour: 10),
            makeEvent(trackId: "wd3", artist: "C", durationMs: 240_000, listenedMs: 60_000, day: 9, hour: 10)
        ]
        let weekdayCompanion = ListeningReportBuilder.build(
            period: .year,
            events: weekdayEvents,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(weekdayCompanion.persona.title, "工作日节拍同行者")
        XCTAssertTrue(weekdayCompanion.persona.tags.contains("日常配乐师"))
        XCTAssertTrue(weekdayCompanion.persona.tags.contains("连听3天"))
        assertRichTags(weekdayCompanion)

        // 10. 四季长情陪伴者 (longestStreakDays >= 7; Dec 7..13 = 5 weekdays + 2 weekend -> 71.4% weekday ratio)
        let streakEvents = (7...13).map { d in
            makeEvent(trackId: "st_\(d)", artist: "歌手\(d)", durationMs: 240_000, listenedMs: 60_000, day: d, hour: 10)
        }
        let streakCompanion = ListeningReportBuilder.build(
            period: .year,
            events: streakEvents,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(streakCompanion.persona.title, "四季长情陪伴者")
        XCTAssertTrue(streakCompanion.persona.tags.contains("长情陪伴"))
        XCTAssertTrue(streakCompanion.persona.tags.contains("连听7天"))
        assertRichTags(streakCompanion)

        // 11. 多源声场漫游家 (platformShares.count >= 3 && lead ratio < 0.70)
        let multiSourceEvents = [
            makeEvent(trackId: "ms1", artist: "A", sourceCode: "wy", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10),
            makeEvent(trackId: "ms2", artist: "B", sourceCode: "tx", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10),
            makeEvent(trackId: "ms3", artist: "C", sourceCode: "kw", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10)
        ]
        let multiSource = ListeningReportBuilder.build(
            period: .year,
            events: multiSourceEvents,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(multiSource.persona.title, "多源声场漫游家")
        XCTAssertTrue(multiSource.persona.tags.contains("跨源自由听"))
        XCTAssertTrue(multiSource.persona.tags.contains("多源漫游"))
        assertRichTags(multiSource)

        // 12. 全星系音乐探索者 (uniqueArtistCount >= 18)
        let explorerEvents = (1...18).map { idx in
            makeEvent(
                trackId: "t_\(idx)",
                artist: "独立音乐人\(idx)",
                durationMs: 240_000,
                listenedMs: 60_000,
                day: idx <= 9 ? 24 : 25,
                hour: 10
            )
        }
        let explorer = ListeningReportBuilder.build(
            period: .year,
            events: explorerEvents,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(explorer.persona.title, "全星系音乐探索者")
        XCTAssertEqual(explorer.persona.accentHex, 0x34D399)
        XCTAssertTrue(explorer.persona.tags.contains("声景猎人"))
        XCTAssertTrue(explorer.persona.tags.contains("广听探索"))
        assertRichTags(explorer)

        // 13. 挚爱歌手头号拥趸 (Top1 artist duration ratio >= 45% && plays >= 4)
        let superfanEvents = [
            makeEvent(trackId: "sf1", artist: "陈奕迅", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10),
            makeEvent(trackId: "sf2", artist: "陈奕迅", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10),
            makeEvent(trackId: "sf3", artist: "陈奕迅", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10),
            makeEvent(trackId: "sf4", artist: "陈奕迅", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10),
            makeEvent(trackId: "sf5", artist: "王菲", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10)
        ]
        let superfan = ListeningReportBuilder.build(
            period: .year,
            events: superfanEvents,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(superfan.persona.title, "挚爱歌手头号拥趸")
        XCTAssertTrue(superfan.persona.tags.contains("头号知音"))
        XCTAssertTrue(superfan.persona.tags.contains("偏爱·陈奕迅"))
        assertRichTags(superfan)

        // 13b. Unknown-artist guard: 4+ plays of "未知歌手" must NOT trigger "挚爱歌手头号拥趸"
        let unknownArtistEvents = (1...5).map { idx in
            makeEvent(trackId: "unk_\(idx)", artist: "未知歌手", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10)
        }
        let unknownArtistReport = ListeningReportBuilder.build(
            period: .year,
            events: unknownArtistEvents,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertNotEqual(unknownArtistReport.persona.title, "挚爱歌手头号拥趸")
        XCTAssertEqual(unknownArtistReport.persona.title, "纯粹听觉旅人")
        assertRichTags(unknownArtistReport)

        // 13c. Multi-artist denominator parity: 4 trio-collab tracks split 1/3 share each (<45%), must NOT trigger #13
        let trioCollabEvents = (1...4).map { idx in
            makeEvent(
                trackId: "trio_\(idx)",
                artist: "周杰伦 / 林俊杰 / 陈奕迅",
                durationMs: 240_000,
                listenedMs: 60_000,
                day: 25,
                hour: 10
            )
        }
        let trioCollabReport = ListeningReportBuilder.build(
            period: .year,
            events: trioCollabEvents,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertNotEqual(trioCollabReport.persona.title, "挚爱歌手头号拥趸")
        XCTAssertEqual(trioCollabReport.persona.title, "纯粹听觉旅人")
        assertRichTags(trioCollabReport)

        // 14. 私人黑胶档案馆长 (favoritesCount >= 30 || totalPlaylistTracksCount >= 100)
        let collector = ListeningReportBuilder.build(
            period: .year,
            events: [
                makeEvent(trackId: "c1", artist: "A", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10),
                makeEvent(trackId: "c2", artist: "B", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10),
                makeEvent(trackId: "c3", artist: "C", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10)
            ],
            favorites: (1...30).map { makeTrack(id: "f_\($0)") },
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(collector.persona.title, "私人黑胶档案馆长")
        XCTAssertEqual(collector.persona.accentHex, 0xF59E0B)
        XCTAssertTrue(collector.persona.tags.contains("红心藏家"))
        XCTAssertTrue(collector.persona.tags.contains("珍藏成册"))
        assertRichTags(collector)

        // 15. 轻雪微光拾音人 (repeatPlayCount >= 2 && uniqueTrackCount in 1...12)
        let shimmerEvents = [
            makeEvent(trackId: "sh1", artist: "A", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10),
            makeEvent(trackId: "sh1", artist: "A", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10),
            makeEvent(trackId: "sh2", artist: "B", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10),
            makeEvent(trackId: "sh2", artist: "B", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10),
            makeEvent(trackId: "sh3", artist: "C", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10)
        ]
        let shimmer = ListeningReportBuilder.build(
            period: .year,
            events: shimmerEvents,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(shimmer.persona.title, "轻雪微光拾音人")
        XCTAssertTrue(shimmer.persona.tags.contains("私藏循环"))
        assertRichTags(shimmer)

        // 16. 纯粹听觉旅人 (fallback)
        let traveler = ListeningReportBuilder.build(
            period: .year,
            events: [
                makeEvent(trackId: "d1", artist: "A", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10),
                makeEvent(trackId: "d2", artist: "B", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10),
                makeEvent(trackId: "d3", artist: "C", durationMs: 240_000, listenedMs: 60_000, day: 25, hour: 10)
            ],
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(traveler.persona.title, "纯粹听觉旅人")
        XCTAssertEqual(traveler.persona.accentHex, 0x60A5FA)
        XCTAssertTrue(traveler.persona.tags.contains("纯粹听觉"))
        assertRichTags(traveler)
    }

    func testClosingQuotesArePersonaMatchedAndStrictlyDistinctAcrossPeriods() {
        let all16Personas = [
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
        ]

        var allUniqueQuotes = Set<String>()
        for persona in all16Personas {
            for plays in [10, 11] {
                let todayQ = ListeningReportBuilder.resolveClosingQuote(
                    period: .today,
                    personaTitle: persona,
                    topTrackTitle: "夜曲",
                    leadArtist: "周杰伦",
                    peakMonth: 12,
                    totalPlayCount: plays,
                    uniqueTrackCount: 6,
                    activeDays: 14,
                    year: 2026
                )
                let monthQ = ListeningReportBuilder.resolveClosingQuote(
                    period: .month,
                    personaTitle: persona,
                    topTrackTitle: "夜曲",
                    leadArtist: "周杰伦",
                    peakMonth: 12,
                    totalPlayCount: plays,
                    uniqueTrackCount: 6,
                    activeDays: 14,
                    year: 2026
                )
                let yearQ = ListeningReportBuilder.resolveClosingQuote(
                    period: .year,
                    personaTitle: persona,
                    topTrackTitle: "夜曲",
                    leadArtist: "周杰伦",
                    peakMonth: 12,
                    totalPlayCount: plays,
                    uniqueTrackCount: 6,
                    activeDays: 14,
                    year: 2026
                )

                XCTAssertFalse(todayQ.isEmpty)
                XCTAssertFalse(monthQ.isEmpty)
                XCTAssertFalse(yearQ.isEmpty)
                XCTAssertNotEqual(todayQ, monthQ, "TODAY & MONTH quote collided for \(persona)")
                XCTAssertNotEqual(monthQ, yearQ, "MONTH & YEAR quote collided for \(persona)")
                XCTAssertNotEqual(todayQ, yearQ, "TODAY & YEAR quote collided for \(persona)")

                allUniqueQuotes.insert(todayQ)
                allUniqueQuotes.insert(monthQ)
                allUniqueQuotes.insert(yearQ)
            }
        }
        // 16 personas * 3 periods * 2 deterministic variants = 96 distinct literary quotes
        XCTAssertEqual(allUniqueQuotes.count, 96)

        // End-to-end builder verification on the same dataset across TODAY / MONTH / YEAR
        let nowEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 23)
        let sharedEvents = [
            makeEvent(trackId: "wy_q", title: "晴天", artist: "周杰伦", listenedMs: 240_000, year: 2026, month: 12, day: 25, hour: 23),
            makeEvent(trackId: "wy_q2", title: "七里香", artist: "周杰伦", listenedMs: 220_000, year: 2026, month: 12, day: 25, hour: 22)
        ]
        let todayReport = ListeningReportBuilder.build(period: .today, events: sharedEvents, nowEpochMs: nowEpoch, timeZone: shanghaiTimeZone)
        let monthReport = ListeningReportBuilder.build(period: .month, events: sharedEvents, nowEpochMs: nowEpoch, timeZone: shanghaiTimeZone)
        let yearReport = ListeningReportBuilder.build(period: .year, events: sharedEvents, nowEpochMs: nowEpoch, timeZone: shanghaiTimeZone)

        XCTAssertEqual(todayReport.persona.title, "深夜旋律守夜人")
        XCTAssertEqual(monthReport.persona.title, "深夜旋律守夜人")
        XCTAssertEqual(yearReport.persona.title, "深夜旋律守夜人")
        XCTAssertFalse(todayReport.closingQuote.isEmpty)
        XCTAssertFalse(monthReport.closingQuote.isEmpty)
        XCTAssertFalse(yearReport.closingQuote.isEmpty)
        XCTAssertNotEqual(todayReport.closingQuote, monthReport.closingQuote)
        XCTAssertNotEqual(todayReport.closingQuote, yearReport.closingQuote)
        XCTAssertNotEqual(monthReport.closingQuote, yearReport.closingQuote)
    }

    func testBuilderHandlesEmptyDataMissingCoverZeroDurationAndInvalidDatesSafely() {
        let nowEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 10)
        let empty = ListeningReportBuilder.build(
            period: .year,
            events: [],
            legacyHistory: [],
            favorites: [],
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertFalse(empty.hasData)
        XCTAssertEqual(empty.hourlyMinutes.count, 24)
        XCTAssertEqual(empty.monthlyMinutes.count, 12)
        XCTAssertTrue((4...6).contains(empty.persona.tags.count))
        XCTAssertFalse(empty.closingQuote.isEmpty)
        XCTAssertNil(empty.peakHour)
        XCTAssertNil(empty.peakMonth)
        XCTAssertNil(empty.lateNightTrack)

        // Malformed edge event: 0 duration, nil cover, unknown artist, malformed dayKey, out-of-range hour
        let weirdEvent = ListeningEvent(
            trackId: "local_0",
            title: "",
            artist: "未知歌手",
            album: "",
            coverUrl: nil,
            sourceCode: "unknown_code",
            durationMs: 0,
            listenedMs: 20_000,
            startedAt: nowEpoch,
            dayKey: "not-a-date",
            monthKey: "2026-12",
            year: 2026,
            hourOfDay: 99
        )
        let weirdReport = ListeningReportBuilder.build(
            period: .year,
            events: [weirdEvent],
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertTrue(weirdReport.hasData)
        XCTAssertEqual(weirdReport.totalPlayCount, 1)
        XCTAssertEqual(weirdReport.hourlyMinutes.count, 24)
        XCTAssertEqual(weirdReport.peakHour, 23)
        XCTAssertEqual(weirdReport.uniqueArtistCount, 1)
        XCTAssertNil(weirdReport.topTracks.first?.track.coverUrl)
    }

    // MARK: - 3. LibraryStore Persistence & End-to-End Report Loading

    @MainActor
    func testLibraryStorePersistsListeningEventsAcrossReloadAndBuildsReportEndToEnd() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LXPureListeningLedgerTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let nowEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 23, minute: 10)
        let track1 = makeTrack(id: "wy_1001", title: "晴天", artist: "周杰伦", source: .wy, durationMs: 269_000)
        let track2 = makeTrack(id: "tx_2002", title: "七里香", artist: "周杰伦", source: .tx, durationMs: 299_000)
        let track3 = makeTrack(id: "kw_3003", title: "红豆", artist: "王菲", source: .kw, durationMs: 255_000)

        let store = LibraryStore(baseDirectory: tempDir)
        // Fresh store with no listening_events.json loads cleanly with 0 events
        XCTAssertEqual(store.listeningEventCount, 0)

        store.toggleFavorite(track1)
        store.toggleFavorite(track2)
        store.createPlaylist(name: "夜听精选", tracks: [track1, track2, track3])
        store.upsertDownload(
            DownloadRecord(
                trackId: track1.id,
                track: track1,
                quality: .flac,
                status: .completed,
                progress: 1.0,
                filePath: "/tmp/t1.flac",
                totalBytes: 30_000_000,
                errorMessage: nil,
                updatedAt: nowEpoch
            )
        )

        store.recordListeningEvent(
            makeEvent(trackId: "wy_1001", title: "晴天", artist: "周杰伦", sourceCode: "wy", listenedMs: 260_000, year: 2026, month: 12, day: 24, hour: 23)
        )
        store.recordListeningEvent(
            makeEvent(trackId: "wy_1001", title: "晴天", artist: "周杰伦", sourceCode: "wy", listenedMs: 260_000, year: 2026, month: 12, day: 25, hour: 23)
        )
        store.recordListeningEvent(
            makeEvent(trackId: "tx_2002", title: "七里香", artist: "周杰伦", sourceCode: "tx", listenedMs: 200_000, year: 2026, month: 12, day: 25, hour: 22)
        )
        store.flushPendingWrites()

        // Reload a fresh LibraryStore pointing to the exact same directory to verify disk persistence
        let reloadedStore = LibraryStore(baseDirectory: tempDir)
        XCTAssertEqual(reloadedStore.listeningEventCount, 3)

        let yearReport = reloadedStore.loadListeningReport(
            period: .year,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertTrue(yearReport.hasData)
        XCTAssertFalse(yearReport.isEstimatedFromLegacy)
        XCTAssertTrue(yearReport.hasPreciseHourlyData)
        XCTAssertEqual(yearReport.totalPlayCount, 3)
        XCTAssertEqual(yearReport.totalListenedMs, 720_000)
        XCTAssertEqual(yearReport.activeDays, 2)
        XCTAssertEqual(yearReport.longestStreakDays, 2)
        XCTAssertEqual(yearReport.topTracks.first?.track.id, "wy_1001")
        XCTAssertEqual(yearReport.topTracks.first?.playCount, 2)
        XCTAssertEqual(yearReport.topArtists.first?.name, "周杰伦")
        XCTAssertEqual(yearReport.favoritesCount, 2)
        XCTAssertEqual(yearReport.playlistsCount, 1)
        XCTAssertEqual(yearReport.totalPlaylistTracksCount, 3)
        XCTAssertEqual(yearReport.downloadsCount, 1)
        XCTAssertEqual(yearReport.persona.title, "深夜旋律守夜人")

        let todayReport = reloadedStore.loadListeningReport(
            period: .today,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertTrue(todayReport.hasData)
        XCTAssertEqual(todayReport.totalPlayCount, 2)
        XCTAssertEqual(todayReport.totalListenedMs, 460_000)
    }

    @MainActor
    func testCheckpointAndFlushUpsertInPlaceWithoutDoubleCountingPlayCount() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LXPureCheckpointUpsertTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LibraryStore(baseDirectory: tempDir)
        var tracker = ListeningSessionTracker()
        let track = makeTrack(id: "wy_checkpoint", title: "稻香", artist: "周杰伦", durationMs: 223_000)
        let startEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 21, minute: 0)

        // Play 30s continuously
        var mono: Int64 = 0
        tracker.onPlayingTick(track: track, nowMonotonicMs: mono, nowEpochMs: startEpoch, timeZone: shanghaiTimeZone)
        for _ in 0..<30 {
            mono += 1_000
            tracker.onPlayingTick(track: track, nowMonotonicMs: mono, nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        }

        // First checkpoint (e.g., screen lock / background / open report) emits 30s snapshot
        let checkpoint1 = tracker.checkpointIfEffective(nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        XCTAssertNotNil(checkpoint1)
        XCTAssertEqual(checkpoint1?.listenedMs, 30_000)
        store.recordListeningEvent(checkpoint1!)
        XCTAssertEqual(store.listeningEventCount, 1)

        // Immediate duplicate checkpoint without new playback emits nil (zero redundant writes)
        XCTAssertNil(tracker.checkpointIfEffective(nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone))
        XCTAssertEqual(store.listeningEventCount, 1)

        // Continue playing another 30s on the exact same session
        for _ in 0..<30 {
            mono += 1_000
            tracker.onPlayingTick(track: track, nowMonotonicMs: mono, nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        }

        // Final flush emits the SAME event id with full 60_000ms and resets tracker
        let finalEvent = tracker.flush(nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        XCTAssertNotNil(finalEvent)
        XCTAssertEqual(finalEvent?.id, checkpoint1?.id)
        XCTAssertEqual(finalEvent?.listenedMs, 60_000)
        XCTAssertNil(tracker.activeTrackId)

        // LibraryStore upserts in place so totalPlayCount == 1 and totalListenedMs == 60_000
        store.recordListeningEvent(finalEvent!)
        store.flushPendingWrites()
        XCTAssertEqual(store.listeningEventCount, 1)

        let reloaded = LibraryStore(baseDirectory: tempDir)
        XCTAssertEqual(reloaded.listeningEventCount, 1)
        let todayReport = reloaded.loadListeningReport(
            period: .today,
            nowEpochMs: startEpoch + 120_000,
            timeZone: shanghaiTimeZone
        )
        XCTAssertTrue(todayReport.hasData)
        XCTAssertEqual(todayReport.totalPlayCount, 1)
        XCTAssertEqual(todayReport.totalListenedMs, 60_000)
    }

    @MainActor
    func testLoadListeningReportAsyncMatchesSyncAcrossAllPeriods() async {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LXPureAsyncReportTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let nowEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 22, minute: 30)
        let store = LibraryStore(baseDirectory: tempDir)
        let trackA = makeTrack(id: "wy_async_a", title: "夜曲", artist: "周杰伦", durationMs: 226_000)
        let trackB = makeTrack(id: "tx_async_b", title: "兰亭序", artist: "周杰伦", source: .tx, durationMs: 253_000)

        store.toggleFavorite(trackA)
        store.createPlaylist(name: "异步校验歌单", tracks: [trackA, trackB])
        store.recordListeningEvent(
            makeEvent(trackId: "wy_async_a", title: "夜曲", artist: "周杰伦", sourceCode: "wy", listenedMs: 200_000, year: 2026, month: 12, day: 24, hour: 23)
        )
        store.recordListeningEvent(
            makeEvent(trackId: "wy_async_a", title: "夜曲", artist: "周杰伦", sourceCode: "wy", listenedMs: 210_000, year: 2026, month: 12, day: 25, hour: 22)
        )
        store.recordListeningEvent(
            makeEvent(trackId: "tx_async_b", title: "兰亭序", artist: "周杰伦", sourceCode: "tx", listenedMs: 180_000, year: 2026, month: 12, day: 25, hour: 15)
        )

        for period in ListeningReportPeriod.allCases {
            let syncReport = store.loadListeningReport(
                period: period,
                nowEpochMs: nowEpoch,
                timeZone: shanghaiTimeZone
            )
            let asyncReport = await store.loadListeningReportAsync(
                period: period,
                nowEpochMs: nowEpoch,
                timeZone: shanghaiTimeZone
            )
            XCTAssertEqual(asyncReport, syncReport, "Async report diverged from sync report for period \(period.rawValue)")
        }
        store.flushPendingWrites()
    }

    func testBuilderLegacyMergeDoesNotDoubleCountOverlappingMonthlyMinutes() {
        let nowEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 20)
        let track = makeTrack(id: "wy_overlap", title: "晴天", artist: "周杰伦", durationMs: 240_000)
        // Frozen pre-ledger snapshot contains strictly the 1 pre-upgrade play in December 2026
        let legacy = [LegacyHistoryRecord(track: track, playCount: 1, playedAt: nowEpoch - 3_600_000)]
        // 1 exact event for the same track in December 2026 with 180_000ms (3 min)
        let exact = [
            makeEvent(trackId: "wy_overlap", title: "晴天", artist: "周杰伦", durationMs: 240_000, listenedMs: 180_000, year: 2026, month: 12, day: 25, hour: 19)
        ]

        let report = ListeningReportBuilder.build(
            period: .year,
            events: exact,
            legacyHistory: legacy,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone,
            legacySnapshotYear: 2026,
            legacySnapshotMonthKey: "2026-12"
        )
        XCTAssertTrue(report.isEstimatedFromLegacy)
        XCTAssertTrue(report.hasPreciseHourlyData)
        // 1 pre-ledger play (240_000ms = 4m) + 1 exact play (180_000ms = 3m) = 2 plays, 420_000ms, 7m
        XCTAssertEqual(report.totalPlayCount, 2)
        XCTAssertEqual(report.totalListenedMs, 420_000)
        XCTAssertEqual(report.monthlyMinutes[11], 7)
    }

    func testTrackerCapturesFullBackgroundPlaybackWhenPeriodicTimerIsFrozen() {
        var tracker = ListeningSessionTracker()
        let track = makeTrack(id: "wy_bg", title: "锁屏不丢时长", artist: "周杰伦", durationMs: 210_000)
        let startEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 22, minute: 0)

        // Anchor session when .playing begins at (mono: 0, pos: 0)
        XCTAssertNil(
            tracker.onPlayingTick(
                track: track,
                nowMonotonicMs: 0,
                nowEpochMs: startEpoch,
                timeZone: shanghaiTimeZone,
                positionMs: 0
            )
        )

        // Zero intermediate ticks for 90s while screen is locked -> checkpoint captures full 90s
        let midCheckpoint = tracker.checkpointIfEffective(
            nowEpochMs: startEpoch + 90_000,
            timeZone: shanghaiTimeZone,
            nowMonotonicMs: 90_000,
            currentPositionMs: 90_000
        )
        XCTAssertNotNil(midCheckpoint)
        XCTAssertEqual(midCheckpoint?.listenedMs, 90_000)

        // Zero intermediate ticks for remaining 120s until item finishes -> flush captures full 210_000ms with same id
        let settled = tracker.flush(
            nowEpochMs: startEpoch + 210_000,
            timeZone: shanghaiTimeZone,
            nowMonotonicMs: 210_000,
            finalPositionMs: 210_000
        )
        XCTAssertNotNil(settled)
        XCTAssertEqual(settled?.id, midCheckpoint?.id)
        XCTAssertEqual(settled?.listenedMs, 210_000)
    }

    func testTrackerBlocksForwardSeekAndSleepInflation() {
        var tracker = ListeningSessionTracker()
        let track = makeTrack(id: "wy_seek_guard", title: "防拖动膨胀", artist: "林俊杰", durationMs: 240_000)
        let startEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 15, minute: 0)

        tracker.onPlayingTick(
            track: track,
            nowMonotonicMs: 0,
            nowEpochMs: startEpoch,
            timeZone: shanghaiTimeZone,
            positionMs: 5_000
        )

        // After 3s wall time (pos 5s -> 8s), user seeks forward to 200s
        tracker.onSeeked(oldPositionMs: 8_000, newPositionMs: 200_000, nowMonotonicMs: 3_000)
        XCTAssertEqual(tracker.currentAccumulatedMs, 3_000)

        // Play 2 more seconds after seek (200s -> 202s)
        tracker.onPlayingTick(
            track: track,
            nowMonotonicMs: 5_000,
            nowEpochMs: startEpoch + 5_000,
            timeZone: shanghaiTimeZone,
            positionMs: 202_000
        )
        XCTAssertEqual(tracker.currentAccumulatedMs, 5_000)

        // Simulate 10-minute device deep sleep where playback position did not advance (posDelta == 0)
        tracker.onPlayingTick(
            track: track,
            nowMonotonicMs: 605_000,
            nowEpochMs: startEpoch + 605_000,
            timeZone: shanghaiTimeZone,
            positionMs: 202_000
        )
        XCTAssertEqual(tracker.currentAccumulatedMs, 5_000)
        XCTAssertNil(
            tracker.flush(
                nowEpochMs: startEpoch + 606_000,
                timeZone: shanghaiTimeZone,
                nowMonotonicMs: 606_000,
                finalPositionMs: 202_000
            )
        )
    }

    func testBuilderNeverDropsPreUpgradeHistoryAfterThreeNewLedgerEventsAndBlocksQuickSkips() {
        let nowEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 21, minute: 0)
        let febEpoch = epochAt(year: 2026, month: 2, day: 10, hour: 14, minute: 0)
        let marEpoch = epochAt(year: 2026, month: 3, day: 5, hour: 18, minute: 0)

        let trackA = makeTrack(id: "wy_pre_a", title: "旧爱单曲A", artist: "周杰伦", durationMs: 240_000)
        let trackB = makeTrack(id: "tx_pre_b", title: "旧爱单曲B", artist: "陈奕迅", source: .tx, durationMs: 200_000)
        let trackC = makeTrack(id: "kw_new_c", title: "新听单曲C", artist: "王菲", source: .kw, durationMs: 210_000)
        let trackSkip = makeTrack(id: "wy_skip", title: "秒切曲目", artist: "路人甲", durationMs: 180_000)

        // 4 new exact events in Dec 2026 (>= 3, previously caused amnesia cliff!)
        let events = [
            makeEvent(trackId: "wy_pre_a", title: "旧爱单曲A", artist: "周杰伦", listenedMs: 220_000, year: 2026, month: 12, day: 25, hour: 19),
            makeEvent(trackId: "wy_pre_a", title: "旧爱单曲A", artist: "周杰伦", listenedMs: 220_000, year: 2026, month: 12, day: 25, hour: 20),
            makeEvent(trackId: "kw_new_c", title: "新听单曲C", artist: "王菲", sourceCode: "kw", listenedMs: 200_000, year: 2026, month: 12, day: 25, hour: 20),
            makeEvent(trackId: "kw_new_c", title: "新听单曲C", artist: "王菲", sourceCode: "kw", listenedMs: 200_000, year: 2026, month: 12, day: 25, hour: 21)
        ]

        // Frozen pre-upgrade snapshot captures strictly pre-ledger counts: trackA had 60, trackB had 40.
        // Live history (knownTracks) also includes trackC & trackSkip (which was skipped <15s and never produced an event).
        let legacy = [
            LegacyHistoryRecord(track: trackA, playCount: 60, playedAt: febEpoch),
            LegacyHistoryRecord(track: trackB, playCount: 40, playedAt: marEpoch)
        ]

        let yearReport = ListeningReportBuilder.build(
            period: .year,
            events: events,
            legacyHistory: legacy,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone,
            legacySnapshotYear: 2026,
            legacySnapshotMonthKey: "2026-12",
            knownTracks: [trackA, trackB, trackC, trackSkip]
        )

        XCTAssertTrue(yearReport.hasData)
        XCTAssertTrue(yearReport.isEstimatedFromLegacy)
        XCTAssertTrue(yearReport.hasPreciseHourlyData)
        // 60 + 40 pre-ledger + 4 exact = 104 total plays (NOT 4!)
        XCTAssertEqual(yearReport.totalPlayCount, 104)
        XCTAssertEqual(yearReport.uniqueTrackCount, 3)
        XCTAssertEqual(yearReport.topTracks.first?.track.id, "wy_pre_a")
        XCTAssertEqual(yearReport.topTracks.first?.playCount, 62)
        XCTAssertFalse(yearReport.topTracks.contains(where: { $0.track.id == "wy_skip" }))

        // Verify compactShortDuration formatting parity
        XCTAssertEqual(ListeningReportFormatter.compactShortDuration(0), "0m")
        XCTAssertEqual(ListeningReportFormatter.compactShortDuration(18_000), "18s")
        XCTAssertEqual(ListeningReportFormatter.compactShortDuration(2_100_000), "35m")
        XCTAssertEqual(ListeningReportFormatter.compactShortDuration(153_000_000), "42.5h")
    }

    func testBuilderDoesNotLeakPriorMonthPostLedgerPlaysIntoCurrentMonthReport() {
        let march19Epoch = epochAt(year: 2026, month: 3, day: 19, hour: 21, minute: 0)
        let april1Epoch = epochAt(year: 2026, month: 4, day: 1, hour: 20, minute: 0)
        let track = makeTrack(id: "wy_cross_month", title: "跨月单曲", artist: "陈奕迅", durationMs: 240_000)

        var events: [ListeningEvent] = []
        for day in 10...19 {
            events.append(
                makeEvent(
                    trackId: track.id,
                    title: track.title,
                    artist: track.artist,
                    durationMs: track.durationMs,
                    listenedMs: 200_000,
                    year: 2026,
                    month: 3,
                    day: day,
                    hour: 21
                )
            )
        }
        events.append(
            makeEvent(
                trackId: track.id,
                title: track.title,
                artist: track.artist,
                durationMs: track.durationMs,
                listenedMs: 180_000,
                year: 2026,
                month: 4,
                day: 1,
                hour: 19
            )
        )

        let legacy = [LegacyHistoryRecord(track: track, playCount: 10, playedAt: march19Epoch)]

        let aprilReport = ListeningReportBuilder.build(
            period: .month,
            events: events,
            legacyHistory: legacy,
            nowEpochMs: april1Epoch,
            timeZone: shanghaiTimeZone,
            legacySnapshotYear: 2026,
            legacySnapshotMonthKey: "2026-03",
            knownTracks: [track]
        )

        XCTAssertTrue(aprilReport.hasData)
        XCTAssertFalse(aprilReport.isEstimatedFromLegacy)
        XCTAssertTrue(aprilReport.hasPreciseHourlyData)
        XCTAssertEqual(aprilReport.totalPlayCount, 1)
        XCTAssertEqual(aprilReport.totalListenedMs, 180_000)
        XCTAssertEqual(aprilReport.topTracks.first?.playCount, 1)
    }

    @MainActor
    func testRecordListeningEventRespectsNotifyVersionFlagForReportCheckpoints() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LXPureNotifyVersionTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LibraryStore(baseDirectory: tempDir)
        let initialVersion = store.listeningEventsVersion

        let checkpoint = ListeningEvent(
            id: "evt_checkpoint_1",
            trackId: "wy_nv",
            title: "静默检查点",
            artist: "测试歌手",
            sourceCode: "wy",
            durationMs: 200_000,
            listenedMs: 30_000,
            startedAt: epochAt(year: 2026, month: 12, day: 25, hour: 21),
            dayKey: "2026-12-25",
            monthKey: "2026-12",
            year: 2026,
            hourOfDay: 21
        )
        // Report-initiated checkpoint persists/upserts WITHOUT bumping listeningEventsVersion
        store.recordListeningEvent(checkpoint, notifyVersion: false)
        XCTAssertEqual(store.listeningEventCount, 1)
        XCTAssertEqual(store.listeningEventsVersion, initialVersion)

        // Default track-end / background flush DOES bump listeningEventsVersion and upserts in place
        let settled = ListeningEvent(
            id: "evt_checkpoint_1",
            trackId: "wy_nv",
            title: "静默检查点",
            artist: "测试歌手",
            sourceCode: "wy",
            durationMs: 200_000,
            listenedMs: 75_000,
            startedAt: epochAt(year: 2026, month: 12, day: 25, hour: 21),
            dayKey: "2026-12-25",
            monthKey: "2026-12",
            year: 2026,
            hourOfDay: 21
        )
        store.recordListeningEvent(settled)
        store.flushPendingWrites()

        XCTAssertEqual(store.listeningEventCount, 1)
        XCTAssertEqual(store.listeningEventsVersion, initialVersion + 1)

        let reloaded = LibraryStore(baseDirectory: tempDir)
        XCTAssertEqual(reloaded.listeningEventCount, 1)
        let todayReport = reloaded.loadListeningReport(
            period: .today,
            nowEpochMs: epochAt(year: 2026, month: 12, day: 25, hour: 21, minute: 5),
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(todayReport.totalPlayCount, 1)
        XCTAssertEqual(todayReport.totalListenedMs, 75_000)
    }

    // MARK: - 4. Frozen Snapshot, Rollover Isolation, Quick-Skip Defense, Annual Sharding & Clear Tests

    private struct SeededHistoryEntryJSON: Encodable {
        let track: Track
        let playedAt: Int64
        let playCount: Int
    }

    private func writeSeededHistory(_ entries: [SeededHistoryEntryJSON], in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(entries)
        try data.write(to: directory.appendingPathComponent("history.json"), options: .atomic)
    }

    @MainActor
    func testJan2027RolloverWith300PreUpgradePlaysNeverLeaksIntoMonthOrYear() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LXPureRolloverTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dec2026Epoch = epochAt(year: 2026, month: 12, day: 25, hour: 20)
        let jan2027Epoch = epochAt(year: 2027, month: 1, day: 5, hour: 21)
        let favoriteSong = makeTrack(id: "wy_300", title: "晴天", artist: "周杰伦", durationMs: 269_000)

        // Seed pre-upgrade history.json with 300 plays in Dec 2026
        try writeSeededHistory(
            [SeededHistoryEntryJSON(track: favoriteSong, playedAt: dec2026Epoch, playCount: 300)],
            in: tempDir
        )

        // First launch in Dec 2026 freezes listening_legacy_snapshot.json once
        let store = LibraryStore(
            baseDirectory: tempDir,
            snapshotNowEpochMs: dec2026Epoch,
            snapshotTimeZone: shanghaiTimeZone
        )
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: tempDir.appendingPathComponent("listening_legacy_snapshot.json").path
            )
        )

        // In Jan 2027, user replays the exact same song once (mutating live historyEntries to 301 plays)
        store.recordPlay(favoriteSong)
        store.recordListeningEvent(
            makeEvent(
                trackId: favoriteSong.id,
                title: favoriteSong.title,
                artist: favoriteSong.artist,
                durationMs: favoriteSong.durationMs,
                listenedMs: 180_000,
                year: 2027,
                month: 1,
                day: 5,
                hour: 20
            )
        )
        store.flushPendingWrites()

        // Reload in Jan 2027 and verify 0 legacy plays leak into Jan 2027 MONTH or 2027 YEAR
        let reloaded = LibraryStore(
            baseDirectory: tempDir,
            snapshotNowEpochMs: jan2027Epoch,
            snapshotTimeZone: shanghaiTimeZone
        )
        let janMonthReport = reloaded.loadListeningReport(
            period: .month,
            nowEpochMs: jan2027Epoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertTrue(janMonthReport.hasData)
        XCTAssertFalse(janMonthReport.isEstimatedFromLegacy)
        XCTAssertEqual(janMonthReport.totalPlayCount, 1)
        XCTAssertEqual(janMonthReport.totalListenedMs, 180_000)

        let year2027Report = reloaded.loadListeningReport(
            period: .year,
            nowEpochMs: jan2027Epoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertTrue(year2027Report.hasData)
        XCTAssertFalse(year2027Report.isEstimatedFromLegacy)
        XCTAssertEqual(year2027Report.totalPlayCount, 1)
        XCTAssertEqual(year2027Report.totalListenedMs, 180_000)
    }

    @MainActor
    func testPostLedgerFiveQuickSkipsPlusTwoRealPlaysNeverInflatesReport() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LXPureQuickSkipTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dec2026Epoch = epochAt(year: 2026, month: 12, day: 25, hour: 21)
        let song = makeTrack(id: "wy_quickskip", title: "七里香", artist: "周杰伦", durationMs: 299_000)

        // Fresh install in Dec 2026 freezes an empty legacy snapshot
        let store = LibraryStore(
            baseDirectory: tempDir,
            snapshotNowEpochMs: dec2026Epoch,
            snapshotTimeZone: shanghaiTimeZone
        )

        // 5 quick skips (<15s -> recordPlay increments historyEntries, 0 ListeningEvents)
        for _ in 0..<5 {
            store.recordPlay(song)
        }
        // 2 real plays (>=15s -> recordPlay + 2 ListeningEvents; live historyEntries now has playCount == 7)
        for idx in 0..<2 {
            store.recordPlay(song)
            store.recordListeningEvent(
                makeEvent(
                    trackId: song.id,
                    title: song.title,
                    artist: song.artist,
                    durationMs: song.durationMs,
                    listenedMs: 200_000,
                    year: 2026,
                    month: 12,
                    day: 25,
                    hour: 19 + idx
                )
            )
        }
        store.flushPendingWrites()

        let monthReport = store.loadListeningReport(
            period: .month,
            nowEpochMs: dec2026Epoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(monthReport.totalPlayCount, 2)
        XCTAssertEqual(monthReport.totalListenedMs, 400_000)
        XCTAssertFalse(monthReport.isEstimatedFromLegacy)

        let yearReport = store.loadListeningReport(
            period: .year,
            nowEpochMs: dec2026Epoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(yearReport.totalPlayCount, 2)
        XCTAssertEqual(yearReport.totalListenedMs, 400_000)
        XCTAssertFalse(yearReport.isEstimatedFromLegacy)

        // Also verify pre-upgrade frozen snapshot track is immune to post-upgrade quick-skip inflation
        let tempDirUpgrade = FileManager.default.temporaryDirectory
            .appendingPathComponent("LXPureUpgradeQuickSkipTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDirUpgrade) }

        try writeSeededHistory(
            [SeededHistoryEntryJSON(track: song, playedAt: dec2026Epoch - 86_400_000, playCount: 10)],
            in: tempDirUpgrade
        )
        let upgradedStore = LibraryStore(
            baseDirectory: tempDirUpgrade,
            snapshotNowEpochMs: dec2026Epoch,
            snapshotTimeZone: shanghaiTimeZone
        )
        for _ in 0..<5 {
            upgradedStore.recordPlay(song)
        }
        for idx in 0..<2 {
            upgradedStore.recordPlay(song)
            upgradedStore.recordListeningEvent(
                makeEvent(
                    trackId: song.id,
                    title: song.title,
                    artist: song.artist,
                    durationMs: song.durationMs,
                    listenedMs: 180_000,
                    year: 2026,
                    month: 12,
                    day: 25,
                    hour: 19 + idx
                )
            )
        }
        let upgradedYear = upgradedStore.loadListeningReport(
            period: .year,
            nowEpochMs: dec2026Epoch,
            timeZone: shanghaiTimeZone
        )
        // 10 frozen pre-upgrade + 2 exact = 12 (NOT 17!)
        XCTAssertEqual(upgradedYear.totalPlayCount, 12)
        let upgradedMonth = upgradedStore.loadListeningReport(
            period: .month,
            nowEpochMs: dec2026Epoch,
            timeZone: shanghaiTimeZone
        )
        // 1 capped pre-upgrade monthly contribution + 2 exact = 3 (NOT 17!)
        XCTAssertEqual(upgradedMonth.totalPlayCount, 3)
        upgradedStore.flushPendingWrites()
    }

    func testUpgradeMonthLegacyContributionCappedToOnePlayPerTrack() {
        let dec25Epoch = epochAt(year: 2026, month: 12, day: 25, hour: 20)
        let dec20Epoch = epochAt(year: 2026, month: 12, day: 20, hour: 15)
        let dec22Epoch = epochAt(year: 2026, month: 12, day: 22, hour: 18)

        let trackA = makeTrack(id: "wy_cap_a", title: "稻香", artist: "周杰伦", durationMs: 220_000)
        let trackB = makeTrack(id: "tx_cap_b", title: "浮夸", artist: "陈奕迅", source: .tx, durationMs: 280_000)

        let frozenSnapshot = [
            LegacyHistoryRecord(track: trackA, playCount: 300, playedAt: dec20Epoch),
            LegacyHistoryRecord(track: trackB, playCount: 50, playedAt: dec22Epoch)
        ]

        let monthOnlyLegacy = ListeningReportBuilder.build(
            period: .month,
            events: [],
            legacyHistory: frozenSnapshot,
            nowEpochMs: dec25Epoch,
            timeZone: shanghaiTimeZone,
            legacySnapshotYear: 2026,
            legacySnapshotMonthKey: "2026-12"
        )
        XCTAssertTrue(monthOnlyLegacy.hasData)
        XCTAssertEqual(monthOnlyLegacy.totalPlayCount, 2)
        XCTAssertEqual(monthOnlyLegacy.topTracks.first(where: { $0.track.id == trackA.id })?.playCount, 1)
        XCTAssertEqual(monthOnlyLegacy.topTracks.first(where: { $0.track.id == trackB.id })?.playCount, 1)

        let yearOnlyLegacy = ListeningReportBuilder.build(
            period: .year,
            events: [],
            legacyHistory: frozenSnapshot,
            nowEpochMs: dec25Epoch,
            timeZone: shanghaiTimeZone,
            legacySnapshotYear: 2026,
            legacySnapshotMonthKey: "2026-12"
        )
        XCTAssertEqual(yearOnlyLegacy.totalPlayCount, 350)
        XCTAssertEqual(yearOnlyLegacy.topTracks.first(where: { $0.track.id == trackA.id })?.playCount, 300)
    }

    @MainActor
    func testAnnualShardingLazyLoadAndMonolithicMigration() async throws {
        // Part 1: Multi-year writes create per-year shards, zero monolithic file, zero eager decode on reload
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LXPureAnnualShardingTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dec2026Epoch = epochAt(year: 2026, month: 12, day: 25, hour: 21)
        let jan2027Epoch = epochAt(year: 2027, month: 1, day: 10, hour: 20)

        let store = LibraryStore(
            baseDirectory: tempDir,
            snapshotNowEpochMs: dec2026Epoch,
            snapshotTimeZone: shanghaiTimeZone
        )
        store.recordListeningEvent(
            makeEvent(trackId: "wy_s1", listenedMs: 200_000, year: 2026, month: 12, day: 24, hour: 20)
        )
        store.recordListeningEvent(
            makeEvent(trackId: "wy_s2", listenedMs: 210_000, year: 2026, month: 12, day: 25, hour: 21)
        )
        store.recordListeningEvent(
            makeEvent(trackId: "tx_s3", sourceCode: "tx", listenedMs: 190_000, year: 2027, month: 1, day: 10, hour: 19)
        )
        store.flushPendingWrites()

        let fm = FileManager.default
        XCTAssertTrue(fm.fileExists(atPath: tempDir.appendingPathComponent("listening_events_2026.json").path))
        XCTAssertTrue(fm.fileExists(atPath: tempDir.appendingPathComponent("listening_events_2027.json").path))
        XCTAssertFalse(fm.fileExists(atPath: tempDir.appendingPathComponent("listening_events.json").path))

        // Cold launch reload must NOT eagerly decode any yearly JSON shards
        let reloaded = LibraryStore(baseDirectory: tempDir)
        XCTAssertTrue(reloaded.loadedListeningEventShardYears.isEmpty)

        // Async 2027 report decodes ONLY the 2027 shard off MainActor and caches it
        let report2027 = await reloaded.loadListeningReportAsync(
            period: .year,
            nowEpochMs: jan2027Epoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(report2027.totalPlayCount, 1)
        XCTAssertEqual(report2027.totalListenedMs, 190_000)
        XCTAssertEqual(reloaded.loadedListeningEventShardYears, [2027])

        // Accessing listeningEventCount lazily totals all years cleanly
        XCTAssertEqual(reloaded.listeningEventCount, 3)
        XCTAssertEqual(reloaded.loadedListeningEventShardYears, [2026, 2027])

        let report2026 = reloaded.loadListeningReport(
            period: .year,
            nowEpochMs: dec2026Epoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(report2026.totalPlayCount, 2)
        XCTAssertEqual(report2026.totalListenedMs, 410_000)

        // Part 2: Transparent one-time migration of legacy monolithic listening_events.json
        let migrateDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LXPureMonolithicMigrationTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: migrateDir) }
        try fm.createDirectory(at: migrateDir, withIntermediateDirectories: true)

        let legacyTrack = makeTrack(id: "wy_mig", title: "晴天", artist: "周杰伦", durationMs: 240_000)
        try writeSeededHistory(
            [SeededHistoryEntryJSON(track: legacyTrack, playedAt: dec2026Epoch, playCount: 10)],
            in: migrateDir
        )

        let monolithicEvents = [
            ListeningEvent(
                id: "dup_2025",
                trackId: legacyTrack.id,
                title: legacyTrack.title,
                artist: legacyTrack.artist,
                sourceCode: "wy",
                durationMs: 240_000,
                listenedMs: 60_000,
                startedAt: epochAt(year: 2025, month: 11, day: 1, hour: 20),
                dayKey: "2025-11-01",
                monthKey: "2025-11",
                year: 2025,
                hourOfDay: 20
            ),
            ListeningEvent(
                id: "dup_2025",
                trackId: legacyTrack.id,
                title: legacyTrack.title,
                artist: legacyTrack.artist,
                sourceCode: "wy",
                durationMs: 240_000,
                listenedMs: 120_000,
                startedAt: epochAt(year: 2025, month: 11, day: 1, hour: 20),
                dayKey: "2025-11-01",
                monthKey: "2025-11",
                year: 2025,
                hourOfDay: 20
            ),
            makeEvent(
                trackId: legacyTrack.id,
                title: legacyTrack.title,
                artist: legacyTrack.artist,
                listenedMs: 180_000,
                year: 2026,
                month: 12,
                day: 25,
                hour: 19
            )
        ]
        let monolithicData = try JSONEncoder().encode(monolithicEvents)
        try monolithicData.write(to: migrateDir.appendingPathComponent("listening_events.json"), options: .atomic)

        let migratedStore = LibraryStore(
            baseDirectory: migrateDir,
            snapshotNowEpochMs: dec2026Epoch,
            snapshotTimeZone: shanghaiTimeZone
        )

        XCTAssertFalse(fm.fileExists(atPath: migrateDir.appendingPathComponent("listening_events.json").path))
        XCTAssertTrue(fm.fileExists(atPath: migrateDir.appendingPathComponent("listening_events_2025.json").path))
        XCTAssertTrue(fm.fileExists(atPath: migrateDir.appendingPathComponent("listening_events_2026.json").path))
        XCTAssertTrue(migratedStore.loadedListeningEventShardYears.isEmpty)
        // Deduplicated: 1 unique event in 2025 (120_000ms) + 1 event in 2026 = 2 events total
        XCTAssertEqual(migratedStore.listeningEventCount, 2)

        let migrated2025 = migratedStore.loadListeningReport(
            period: .year,
            nowEpochMs: epochAt(year: 2025, month: 12, day: 1, hour: 12),
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(migrated2025.totalPlayCount, 1)
        XCTAssertEqual(migrated2025.totalListenedMs, 120_000)

        let migrated2026 = migratedStore.loadListeningReport(
            period: .year,
            nowEpochMs: dec2026Epoch,
            timeZone: shanghaiTimeZone
        )
        // Pre-ledger remaining = 10 - 2 existing events = 8 frozen plays + 1 exact 2026 event = 9 total plays
        XCTAssertEqual(migrated2026.totalPlayCount, 9)
    }

    @MainActor
    func testClearListeningDataWipesAllShardsAndBlocksColdStartFavoritesResurrection() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LXPureClearListeningTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dec2026Epoch = epochAt(year: 2026, month: 12, day: 25, hour: 21)
        let fav1 = makeTrack(id: "wy_fav_1", title: "夜曲", artist: "周杰伦", durationMs: 226_000)
        let fav2 = makeTrack(id: "tx_fav_2", title: "红豆", artist: "王菲", source: .tx, durationMs: 255_000)

        try writeSeededHistory(
            [SeededHistoryEntryJSON(track: fav1, playedAt: dec2026Epoch - 86_400_000, playCount: 50)],
            in: tempDir
        )

        let store = LibraryStore(
            baseDirectory: tempDir,
            snapshotNowEpochMs: dec2026Epoch,
            snapshotTimeZone: shanghaiTimeZone
        )
        store.toggleFavorite(fav1)
        store.toggleFavorite(fav2)
        store.createPlaylist(name: "保留歌单", tracks: [fav1, fav2])
        store.recordListeningEvent(
            makeEvent(trackId: fav1.id, title: fav1.title, artist: fav1.artist, listenedMs: 200_000, year: 2026, month: 12, day: 25, hour: 20)
        )
        store.recordListeningEvent(
            makeEvent(trackId: fav2.id, title: fav2.title, artist: fav2.artist, sourceCode: "tx", listenedMs: 210_000, year: 2027, month: 1, day: 1, hour: 12)
        )
        store.flushPendingWrites()

        let versionBefore = store.listeningEventsVersion
        store.clearListeningData(nowEpochMs: dec2026Epoch, timeZone: shanghaiTimeZone)
        store.flushPendingWrites()

        XCTAssertEqual(store.listeningEventsVersion, versionBefore + 1)
        XCTAssertEqual(store.listeningEventCount, 0)
        // Favorites, playlists, and recent history must remain untouched
        XCTAssertEqual(store.favorites.count, 2)
        XCTAssertEqual(store.userPlaylists.count, 1)
        XCTAssertEqual(store.recentHistory.count, 1)

        let fm = FileManager.default
        XCTAssertFalse(fm.fileExists(atPath: tempDir.appendingPathComponent("listening_events_2026.json").path))
        XCTAssertFalse(fm.fileExists(atPath: tempDir.appendingPathComponent("listening_events_2027.json").path))
        XCTAssertTrue(fm.fileExists(atPath: tempDir.appendingPathComponent("listening_legacy_snapshot.json").path))

        // All periods empty, including YEAR despite non-empty favorites (clearedByUser blocks cold-start showcase)
        for period in ListeningReportPeriod.allCases {
            let report = store.loadListeningReport(period: period, nowEpochMs: dec2026Epoch, timeZone: shanghaiTimeZone)
            XCTAssertFalse(report.hasData, "Expected empty \(period.rawValue) report after clearListeningData")
            XCTAssertEqual(report.totalPlayCount, 0)
        }

        // Reload fresh store from disk: still empty, no favorites resurrection, no re-snapshot of history.json
        let reloaded = LibraryStore(
            baseDirectory: tempDir,
            snapshotNowEpochMs: dec2026Epoch,
            snapshotTimeZone: shanghaiTimeZone
        )
        XCTAssertEqual(reloaded.listeningEventCount, 0)
        let reloadedYear = reloaded.loadListeningReport(
            period: .year,
            nowEpochMs: dec2026Epoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertFalse(reloadedYear.hasData)
        XCTAssertEqual(reloadedYear.totalPlayCount, 0)

        // Subsequent real play resumes fresh tracking cleanly
        reloaded.recordListeningEvent(
            makeEvent(trackId: fav1.id, title: fav1.title, artist: fav1.artist, listenedMs: 120_000, year: 2026, month: 12, day: 25, hour: 22)
        )
        let resumedYear = reloaded.loadListeningReport(
            period: .year,
            nowEpochMs: dec2026Epoch + 3_600_000,
            timeZone: shanghaiTimeZone
        )
        XCTAssertTrue(resumedYear.hasData)
        XCTAssertFalse(resumedYear.isEstimatedFromLegacy)
        XCTAssertEqual(resumedYear.totalPlayCount, 1)
        XCTAssertEqual(resumedYear.totalListenedMs, 120_000)
        reloaded.flushPendingWrites()
    }

    func testDiscardActiveSessionDropsAccumulatedProgressWithoutEmittingEvent() {
        var tracker = ListeningSessionTracker()
        let track = makeTrack(id: "wy_discard", title: "可丢弃会话", artist: "周杰伦", durationMs: 240_000)
        let startEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 21)

        var mono: Int64 = 0
        tracker.onPlayingTick(track: track, nowMonotonicMs: mono, nowEpochMs: startEpoch, timeZone: shanghaiTimeZone)
        for _ in 0..<45 {
            mono += 1_000
            tracker.onPlayingTick(track: track, nowMonotonicMs: mono, nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone)
        }
        XCTAssertEqual(tracker.activeTrackId, track.id)
        XCTAssertEqual(tracker.currentAccumulatedMs, 45_000)

        tracker.discardActiveSession()

        XCTAssertNil(tracker.activeTrackId)
        XCTAssertEqual(tracker.currentAccumulatedMs, 0)
        XCTAssertNil(tracker.checkpointIfEffective(nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone))
        XCTAssertNil(tracker.flush(nowEpochMs: startEpoch + mono, timeZone: shanghaiTimeZone))
    }

    // MARK: - 5. True Track Completion & Monthly/Annual Telemetry Enrichment Tests

    func testTrackCompletionRuleDistinguishesFinishedFromPartialEvenWith10xLongerTrack() {
        let nowEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 21)

        // Track A: 10-minute song played 3x fully (1_800_000ms total — >10x Track B!)
        let events: [ListeningEvent] = [
            makeEvent(trackId: "wy_long", title: "十分钟长曲", artist: "歌手甲", durationMs: 600_000, listenedMs: 600_000, year: 2026, month: 12, day: 25, hour: 18),
            makeEvent(trackId: "wy_long", title: "十分钟长曲", artist: "歌手甲", durationMs: 600_000, listenedMs: 600_000, year: 2026, month: 12, day: 25, hour: 19),
            makeEvent(trackId: "wy_long", title: "十分钟长曲", artist: "歌手甲", durationMs: 600_000, listenedMs: 600_000, year: 2026, month: 12, day: 25, hour: 20),
            // Track B: exact 85% boundary (170s / 200s) -> completedPlayCount == 1, bestCompletionRatio == 1.0 despite 10x shorter listenedMs!
            makeEvent(trackId: "wy_done85", title: "完播单曲", artist: "歌手乙", durationMs: 200_000, listenedMs: 170_000, year: 2026, month: 12, day: 25, hour: 20),
            // Track C: 5-second remaining rule (25s / 30s = 83.3% < 85%, remaining 5s <= 5s && 25s >= 15s) -> completed!
            makeEvent(trackId: "wy_done5s", title: "尾声完播", artist: "歌手丙", durationMs: 30_000, listenedMs: 25_000, year: 2026, month: 12, day: 25, hour: 20),
            // Track D: partial listen 45s / 240s = 0.1875 (< 0.25) -> completedPlayCount == 0
            makeEvent(trackId: "wy_partial", title: "浅听切片", artist: "歌手丁", durationMs: 240_000, listenedMs: 45_000, year: 2026, month: 12, day: 25, hour: 20),
            // Track E: very short partial listen 15s / 600s = 0.025 -> clamped to floor 0.08
            makeEvent(trackId: "wy_floor", title: "极短试听", artist: "歌手戊", durationMs: 600_000, listenedMs: 15_000, year: 2026, month: 12, day: 25, hour: 20),
            // Track F: mixed track (1 partial 45s + 1 finished 190s of 200s) -> completedPlayCount == 1, bestCompletionRatio == 1.0
            makeEvent(trackId: "wy_mixed", title: "先切后完", artist: "歌手己", durationMs: 200_000, listenedMs: 45_000, year: 2026, month: 12, day: 25, hour: 19),
            makeEvent(trackId: "wy_mixed", title: "先切后完", artist: "歌手己", durationMs: 200_000, listenedMs: 190_000, year: 2026, month: 12, day: 25, hour: 20)
        ]

        let todayReport = ListeningReportBuilder.build(
            period: .today,
            events: events,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )

        XCTAssertTrue(todayReport.hasData)
        // Completed plays: 3 (wy_long) + 1 (wy_done85) + 1 (wy_done5s) + 1 (wy_mixed) = 6
        XCTAssertEqual(todayReport.completedTrackPlays, 6)

        let longStat = todayReport.topTracks.first(where: { $0.track.id == "wy_long" })
        XCTAssertEqual(longStat?.completedPlayCount, 3)
        XCTAssertEqual(longStat?.bestCompletionRatio ?? -1, 1.0, accuracy: 0.0001)

        let done85Stat = todayReport.topTracks.first(where: { $0.track.id == "wy_done85" })
        XCTAssertEqual(done85Stat?.completedPlayCount, 1)
        XCTAssertEqual(done85Stat?.bestCompletionRatio ?? -1, 1.0, accuracy: 0.0001)

        let done5sStat = todayReport.topTracks.first(where: { $0.track.id == "wy_done5s" })
        XCTAssertEqual(done5sStat?.completedPlayCount, 1)
        XCTAssertEqual(done5sStat?.bestCompletionRatio ?? -1, 1.0, accuracy: 0.0001)

        let partialStat = todayReport.topTracks.first(where: { $0.track.id == "wy_partial" })
        XCTAssertEqual(partialStat?.completedPlayCount, 0)
        XCTAssertLessThan(partialStat?.bestCompletionRatio ?? 1.0, 0.25)
        XCTAssertEqual(partialStat?.bestCompletionRatio ?? -1, 45_000.0 / 240_000.0, accuracy: 0.0001)

        let floorStat = todayReport.topTracks.first(where: { $0.track.id == "wy_floor" })
        XCTAssertEqual(floorStat?.completedPlayCount, 0)
        XCTAssertEqual(floorStat?.bestCompletionRatio ?? -1, 0.08, accuracy: 0.0001)

        let mixedStat = todayReport.topTracks.first(where: { $0.track.id == "wy_mixed" })
        XCTAssertEqual(mixedStat?.playCount, 2)
        XCTAssertEqual(mixedStat?.completedPlayCount, 1)
        XCTAssertEqual(mixedStat?.bestCompletionRatio ?? -1, 1.0, accuracy: 0.0001)

        // Frozen legacy snapshot rows count preLedgerPlays as completed with bestCompletionRatio == 1.0
        let legacyTrack = makeTrack(id: "tx_legacy", title: "历史典藏", artist: "老歌手", source: .tx, durationMs: 210_000)
        let mergedYear = ListeningReportBuilder.build(
            period: .year,
            events: [makeEvent(trackId: "wy_partial", durationMs: 240_000, listenedMs: 45_000, year: 2026, month: 12, day: 25, hour: 20)],
            legacyHistory: [LegacyHistoryRecord(track: legacyTrack, playCount: 4, playedAt: nowEpoch - 86_400_000)],
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone,
            legacySnapshotYear: 2026,
            legacySnapshotMonthKey: "2026-12"
        )
        let legacyStat = mergedYear.topTracks.first(where: { $0.track.id == "tx_legacy" })
        XCTAssertEqual(legacyStat?.completedPlayCount, 4)
        XCTAssertEqual(legacyStat?.bestCompletionRatio ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertEqual(mergedYear.completedTrackPlays, 4)
    }

    func testMonthlyAndAnnualTelemetryActiveDaysWeekdayRatioRepeatSessionsAndQuarters() {
        let nowEpoch = epochAt(year: 2026, month: 12, day: 25, hour: 21)

        // Exact timestamps in Dec 2026:
        // 2026-12-07 is Monday (weekday); 2026-12-12 is Saturday (weekend).
        // Session 1 (Deep, 36m = 2_160_000ms):
        //   09:00..09:20 (20m) + gap 4m (<= 5m) -> 09:24..09:40 (16m)
        // Session 2 (Medium, 15m = 900_000ms):
        //   09:46..10:01 (gap 6m > 5m -> new session!)
        // Session 3 (Short, 4m = 240_000ms):
        //   Sat 2026-12-12 20:00..20:04
        let s1e1 = ListeningEvent(
            id: "s1e1",
            trackId: "wy_loop",
            title: "循环主打",
            artist: "林俊杰",
            sourceCode: "wy",
            durationMs: 1_200_000,
            listenedMs: 1_200_000,
            startedAt: epochAt(year: 2026, month: 12, day: 7, hour: 9, minute: 0),
            dayKey: "2026-12-07",
            monthKey: "2026-12",
            year: 2026,
            hourOfDay: 9
        )
        let s1e2 = ListeningEvent(
            id: "s1e2",
            trackId: "wy_loop",
            title: "循环主打",
            artist: "林俊杰",
            sourceCode: "wy",
            durationMs: 960_000,
            listenedMs: 960_000,
            startedAt: epochAt(year: 2026, month: 12, day: 7, hour: 9, minute: 24),
            dayKey: "2026-12-07",
            monthKey: "2026-12",
            year: 2026,
            hourOfDay: 9
        )
        let s2e1 = ListeningEvent(
            id: "s2e1",
            trackId: "wy_loop",
            title: "循环主打",
            artist: "林俊杰",
            sourceCode: "wy",
            durationMs: 900_000,
            listenedMs: 900_000,
            startedAt: epochAt(year: 2026, month: 12, day: 7, hour: 9, minute: 46),
            dayKey: "2026-12-07",
            monthKey: "2026-12",
            year: 2026,
            hourOfDay: 9
        )
        let s3e1 = ListeningEvent(
            id: "s3e1",
            trackId: "tx_weekend",
            title: "周末微风",
            artist: "王菲",
            sourceCode: "tx",
            durationMs: 240_000,
            listenedMs: 240_000,
            startedAt: epochAt(year: 2026, month: 12, day: 12, hour: 20, minute: 0),
            dayKey: "2026-12-12",
            monthKey: "2026-12",
            year: 2026,
            hourOfDay: 20
        )

        // Earlier-quarter events in 2026 for Q1/Q2/Q3/Q4 verification
        let q1Event = makeEvent(trackId: "wy_q1", durationMs: 300_000, listenedMs: 300_000, year: 2026, month: 2, day: 14, hour: 15) // 5m
        let q2Event = makeEvent(trackId: "wy_q2", durationMs: 600_000, listenedMs: 600_000, year: 2026, month: 5, day: 20, hour: 16) // 10m
        let q3Event = makeEvent(trackId: "wy_q3", durationMs: 900_000, listenedMs: 900_000, year: 2026, month: 8, day: 8, hour: 17)  // 15m
        let q4NovEvent = makeEvent(trackId: "wy_q4n", durationMs: 1_200_000, listenedMs: 1_200_000, year: 2026, month: 11, day: 11, hour: 18) // 20m

        // Pass in shuffled order to verify deterministic sorting before session clustering & activeDayKeys
        let allEvents = [s3e1, s2e1, q3Event, s1e2, q1Event, s1e1, q4NovEvent, q2Event]

        let monthReport = ListeningReportBuilder.build(
            period: .month,
            events: allEvents,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )

        XCTAssertTrue(monthReport.hasData)
        XCTAssertEqual(monthReport.activeDayKeys, ["2026-12-07", "2026-12-12"])
        XCTAssertEqual(monthReport.weekdayListenRatio, 3_060_000.0 / 3_300_000.0, accuracy: 0.0001)
        XCTAssertEqual(monthReport.repeatPlayCount, 2) // 4 plays - 2 unique tracks
        XCTAssertEqual(monthReport.mostRepeatedTrack?.track.id, "wy_loop")
        XCTAssertEqual(monthReport.mostRepeatedTrack?.playCount, 3)

        XCTAssertEqual(monthReport.sessionCount, 3)
        XCTAssertEqual(monthReport.averageSessionMs, 1_100_000)
        XCTAssertEqual(monthReport.longestSessionMs, 2_160_000)
        XCTAssertEqual(monthReport.shortSessionCount, 1)
        XCTAssertEqual(monthReport.mediumSessionCount, 1)
        XCTAssertEqual(monthReport.deepSessionCount, 1)

        // Calendar metadata helper verifies real day count and active day numbers
        let calMeta = ListeningCalendarHelper.monthCalendarMetadata(for: monthReport, timeZone: shanghaiTimeZone)
        XCTAssertEqual(calMeta.year, 2026)
        XCTAssertEqual(calMeta.month, 12)
        XCTAssertEqual(calMeta.daysInMonth, 31)
        XCTAssertEqual(calMeta.activeDayNumbers, Set([7, 12]))

        // Quarterly minutes on YEAR report: Q1=5m, Q2=10m, Q3=15m, Q4=20m (Nov) + 55m (Dec) = 75m
        let yearReport = ListeningReportBuilder.build(
            period: .year,
            events: allEvents,
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(yearReport.quarterlyMinutes, [5, 10, 15, 75])
        XCTAssertEqual(yearReport.peakMonth, 12)

        // Verify no false mostRepeatedTrack when every track has playCount == 1
        let uniqueOnly = ListeningReportBuilder.build(
            period: .today,
            events: [makeEvent(trackId: "wy_single", durationMs: 200_000, listenedMs: 200_000, year: 2026, month: 12, day: 25, hour: 12)],
            nowEpochMs: nowEpoch,
            timeZone: shanghaiTimeZone
        )
        XCTAssertEqual(uniqueOnly.repeatPlayCount, 0)
        XCTAssertNil(uniqueOnly.mostRepeatedTrack)

        // Verify formatter helpers
        XCTAssertEqual(ListeningReportFormatter.heroDurationEnglishParts(0).unit, "MINUTES")
        XCTAssertEqual(ListeningReportFormatter.heroDurationEnglishParts(45_000).value, "45")
        XCTAssertEqual(ListeningReportFormatter.heroDurationEnglishParts(45_000).unit, "SECONDS")
        XCTAssertEqual(ListeningReportFormatter.heroDurationEnglishParts(900_000).value, "15")
        XCTAssertEqual(ListeningReportFormatter.heroDurationEnglishParts(900_000).unit, "MINUTES")
        XCTAssertEqual(ListeningReportFormatter.heroDurationEnglishParts(5_400_000).value, "1.5")
        XCTAssertEqual(ListeningReportFormatter.heroDurationEnglishParts(5_400_000).unit, "HOURS")
        XCTAssertEqual(ListeningReportFormatter.sessionMmSs(2_165_000), "36:05")
    }

    func testPosterDownloadQRCodeGeneratesCrispSquareImageForOfficialReleasesURL() {
        XCTAssertEqual(ReportPosterQRCode.projectBrandTitle, "轻雪音乐 · LX Pure")
        XCTAssertEqual(ReportPosterQRCode.projectTagline, "开源纯净双端原生音乐播放器 · Android & iOS")
        XCTAssertEqual(ReportPosterQRCode.downloadDisplayUrl, "github.com/4everwrf/lx-pure/releases")
        XCTAssertEqual(ReportPosterQRCode.downloadQrPayload, "https://github.com/4everwrf/lx-pure/releases")
        XCTAssertEqual(ReportPosterQRCode.scanCaption, "扫码获取下载")

        let qrImage = ReportPosterQRCode.generateQRImage(for: ReportPosterQRCode.downloadQrPayload)
        XCTAssertNotNil(qrImage)
        if let qrImage {
            XCTAssertEqual(qrImage.size.width, qrImage.size.height)
            XCTAssertGreaterThanOrEqual(qrImage.size.width, 100)
        }
        XCTAssertNil(ReportPosterQRCode.generateQRImage(for: ""))
    }
}
