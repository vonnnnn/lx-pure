import Foundation

enum ListeningReportPeriod: String, CaseIterable, Identifiable, Sendable {
    case today = "今日"
    case month = "本月"
    case year = "年度"

    var id: String { rawValue }
    var label: String { rawValue }

    var asciiKey: String {
        switch self {
        case .today: return "today"
        case .month: return "month"
        case .year: return "year"
        }
    }
}

enum ReportPosterTheme: String, CaseIterable, Identifiable, Sendable {
    case glacier
    case paper
    case mist

    var id: String { rawValue }
    var label: String {
        switch self {
        case .glacier: return "冰川夜读"
        case .paper: return "暖纸手账"
        case .mist: return "雾蓝胶片"
        }
    }
}

struct ListeningEvent: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let trackId: String
    let title: String
    let artist: String
    let album: String
    let coverUrl: String?
    let sourceCode: String
    let durationMs: Int64
    let listenedMs: Int64
    let startedAt: Int64
    let dayKey: String
    let monthKey: String
    let year: Int
    let hourOfDay: Int

    init(
        id: String = UUID().uuidString,
        trackId: String,
        title: String,
        artist: String,
        album: String = "",
        coverUrl: String? = nil,
        sourceCode: String = MusicSource.wy.code,
        durationMs: Int64 = 0,
        listenedMs: Int64,
        startedAt: Int64,
        dayKey: String,
        monthKey: String,
        year: Int,
        hourOfDay: Int
    ) {
        self.id = id
        self.trackId = trackId
        self.title = title
        self.artist = artist
        self.album = album
        self.coverUrl = coverUrl
        self.sourceCode = sourceCode
        self.durationMs = durationMs
        self.listenedMs = listenedMs
        self.startedAt = startedAt
        self.dayKey = dayKey
        self.monthKey = monthKey
        self.year = year
        self.hourOfDay = hourOfDay
    }

    func toTrack() -> Track {
        let parsedSource = MusicSource.fromCode(sourceCode)
        let prefix = "\(parsedSource.code)_"
        let stripped = trackId.hasPrefix(prefix) ? String(trackId.dropFirst(prefix.count)) : trackId
        let inferredMid = stripped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? trackId : stripped
        return Track(
            id: trackId,
            title: title,
            artist: artist,
            album: album,
            source: parsedSource,
            songmid: inferredMid,
            durationMs: max(durationMs, 0),
            coverUrl: coverUrl
        )
    }
}

struct LegacyHistoryRecord: Equatable, Sendable {
    let track: Track
    let playCount: Int
    let playedAt: Int64
}

struct RankedTrackStat: Identifiable, Equatable, Sendable {
    let track: Track
    let playCount: Int
    let listenedMs: Int64
    let completedPlayCount: Int
    let bestCompletionRatio: Double

    init(
        track: Track,
        playCount: Int,
        listenedMs: Int64,
        completedPlayCount: Int = 0,
        bestCompletionRatio: Double = 1.0
    ) {
        self.track = track
        self.playCount = playCount
        self.listenedMs = listenedMs
        self.completedPlayCount = completedPlayCount
        self.bestCompletionRatio = bestCompletionRatio
    }

    var id: String { track.id }
}

struct RankedArtistStat: Identifiable, Equatable, Sendable {
    let name: String
    let playCount: Int
    let listenedMs: Int64
    let distinctTracks: Int
    let topTrackTitle: String
    let coverUrl: String?

    var id: String { name }
}

struct PlatformShareStat: Identifiable, Equatable, Sendable {
    let sourceCode: String
    let label: String
    let count: Int
    let ratio: Double

    var id: String { sourceCode }
}

struct MusicPersona: Equatable, Sendable {
    let title: String
    let subtitle: String
    let tags: [String]
    let accentHex: UInt32
}

struct ListeningReport: Equatable, Sendable {
    let period: ListeningReportPeriod
    let periodLabel: String
    let year: Int
    let isEstimatedFromLegacy: Bool
    let hasData: Bool
    let hasPreciseHourlyData: Bool
    let totalListenedMs: Int64
    let totalPlayCount: Int
    let uniqueTrackCount: Int
    let uniqueArtistCount: Int
    let activeDays: Int
    let longestStreakDays: Int
    let topTracks: [RankedTrackStat]
    let topArtists: [RankedArtistStat]
    let hourlyMinutes: [Int]
    let peakHour: Int?
    let peakHourLabel: String?
    let lateNightTrack: RankedTrackStat?
    let monthlyMinutes: [Int]
    let peakMonth: Int?
    let platformShares: [PlatformShareStat]
    let favoritesCount: Int
    let playlistsCount: Int
    let totalPlaylistTracksCount: Int
    let downloadsCount: Int
    let persona: MusicPersona
    let closingQuote: String
    let completedTrackPlays: Int
    let activeDayKeys: [String]
    let weekdayListenRatio: Double
    let repeatPlayCount: Int
    let mostRepeatedTrack: RankedTrackStat?
    let sessionCount: Int
    let averageSessionMs: Int64
    let longestSessionMs: Int64
    let shortSessionCount: Int
    let mediumSessionCount: Int
    let deepSessionCount: Int
    let quarterlyMinutes: [Int]

    init(
        period: ListeningReportPeriod,
        periodLabel: String,
        year: Int,
        isEstimatedFromLegacy: Bool,
        hasData: Bool,
        hasPreciseHourlyData: Bool,
        totalListenedMs: Int64,
        totalPlayCount: Int,
        uniqueTrackCount: Int,
        uniqueArtistCount: Int,
        activeDays: Int,
        longestStreakDays: Int,
        topTracks: [RankedTrackStat],
        topArtists: [RankedArtistStat],
        hourlyMinutes: [Int],
        peakHour: Int?,
        peakHourLabel: String?,
        lateNightTrack: RankedTrackStat?,
        monthlyMinutes: [Int],
        peakMonth: Int?,
        platformShares: [PlatformShareStat],
        favoritesCount: Int,
        playlistsCount: Int,
        totalPlaylistTracksCount: Int,
        downloadsCount: Int,
        persona: MusicPersona,
        closingQuote: String = "",
        completedTrackPlays: Int = 0,
        activeDayKeys: [String] = [],
        weekdayListenRatio: Double = 0.0,
        repeatPlayCount: Int = 0,
        mostRepeatedTrack: RankedTrackStat? = nil,
        sessionCount: Int = 0,
        averageSessionMs: Int64 = 0,
        longestSessionMs: Int64 = 0,
        shortSessionCount: Int = 0,
        mediumSessionCount: Int = 0,
        deepSessionCount: Int = 0,
        quarterlyMinutes: [Int] = [0, 0, 0, 0]
    ) {
        self.period = period
        self.periodLabel = periodLabel
        self.year = year
        self.isEstimatedFromLegacy = isEstimatedFromLegacy
        self.hasData = hasData
        self.hasPreciseHourlyData = hasPreciseHourlyData
        self.totalListenedMs = totalListenedMs
        self.totalPlayCount = totalPlayCount
        self.uniqueTrackCount = uniqueTrackCount
        self.uniqueArtistCount = uniqueArtistCount
        self.activeDays = activeDays
        self.longestStreakDays = longestStreakDays
        self.topTracks = topTracks
        self.topArtists = topArtists
        self.hourlyMinutes = hourlyMinutes
        self.peakHour = peakHour
        self.peakHourLabel = peakHourLabel
        self.lateNightTrack = lateNightTrack
        self.monthlyMinutes = monthlyMinutes
        self.peakMonth = peakMonth
        self.platformShares = platformShares
        self.favoritesCount = favoritesCount
        self.playlistsCount = playlistsCount
        self.totalPlaylistTracksCount = totalPlaylistTracksCount
        self.downloadsCount = downloadsCount
        self.persona = persona
        self.closingQuote = closingQuote
        self.completedTrackPlays = completedTrackPlays
        self.activeDayKeys = activeDayKeys
        self.weekdayListenRatio = weekdayListenRatio
        self.repeatPlayCount = repeatPlayCount
        self.mostRepeatedTrack = mostRepeatedTrack
        self.sessionCount = sessionCount
        self.averageSessionMs = averageSessionMs
        self.longestSessionMs = longestSessionMs
        self.shortSessionCount = shortSessionCount
        self.mediumSessionCount = mediumSessionCount
        self.deepSessionCount = deepSessionCount
        self.quarterlyMinutes = quarterlyMinutes
    }
}

// MARK: - Listening Session Tracker

/// Pure, framework-independent tracker that converts live playing ticks into settled
/// `ListeningEvent` ledger rows while filtering quick skips, preserving pause/resume continuity,
/// and clamping sleep/clock jumps.
struct ListeningSessionTracker: Sendable {
    static let minEffectiveListenMs: Int64 = 15_000
    static let minShortTrackListenMs: Int64 = 3_000
    static let shortTrackDurationLimitMs: Int64 = 29_999
    static let maxTickDeltaMs: Int64 = 2_000
    static let maxSingleSessionMs: Int64 = 14_400_000
    static let maxStoredEvents: Int = 50_000

    private var activeTrack: Track?
    private var activeEventId: String?
    private var accumulatedMs: Int64 = 0
    private var lastCheckpointedMs: Int64 = 0
    private var lastTickMonotonicMs: Int64?
    private var lastPositionMs: Int64?
    private var startedAtEpochMs: Int64 = 0

    init() {}

    var activeTrackId: String? { activeTrack?.id }
    var currentAccumulatedMs: Int64 { accumulatedMs }

    static func effectiveThresholdMs(forTrackDurationMs durationMs: Int64) -> Int64 {
        if durationMs >= 1 && durationMs <= shortTrackDurationLimitMs {
            return max(minShortTrackListenMs, durationMs / 2)
        }
        return minEffectiveListenMs
    }

    @discardableResult
    mutating func onPlayingTick(
        track: Track,
        nowMonotonicMs: Int64,
        nowEpochMs: Int64,
        timeZone: TimeZone = .current,
        positionMs: Int64? = nil
    ) -> ListeningEvent? {
        if let existing = activeTrack {
            if existing.id != track.id {
                let settled = flush(nowEpochMs: nowEpochMs, timeZone: timeZone)
                beginSession(
                    track: track,
                    nowMonotonicMs: nowMonotonicMs,
                    nowEpochMs: nowEpochMs,
                    positionMs: positionMs
                )
                return settled
            }
            advanceElapsed(nowMonotonicMs: nowMonotonicMs, positionMs: positionMs)
            activeTrack = mergeImprovedMetadata(current: existing, latest: track)
            return nil
        }

        beginSession(
            track: track,
            nowMonotonicMs: nowMonotonicMs,
            nowEpochMs: nowEpochMs,
            positionMs: positionMs
        )
        return nil
    }

    mutating func onPaused(nowMonotonicMs: Int64? = nil, positionMs: Int64? = nil) {
        if let nowMono = nowMonotonicMs, lastTickMonotonicMs != nil {
            advanceElapsed(nowMonotonicMs: nowMono, positionMs: positionMs)
        }
        lastTickMonotonicMs = nil
    }

    mutating func onSeeked(oldPositionMs: Int64?, newPositionMs: Int64, nowMonotonicMs: Int64) {
        if lastTickMonotonicMs != nil {
            let validOldPos = oldPositionMs.flatMap { $0 >= 0 ? $0 : nil }
            advanceElapsed(nowMonotonicMs: nowMonotonicMs, positionMs: validOldPos)
        }
        lastPositionMs = max(newPositionMs, 0)
        if lastTickMonotonicMs != nil {
            lastTickMonotonicMs = nowMonotonicMs
        }
    }

    mutating func discardActiveSession() {
        reset()
    }

    @discardableResult
    mutating func flush(
        nowEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        timeZone: TimeZone = .current,
        nowMonotonicMs: Int64? = nil,
        finalPositionMs: Int64? = nil
    ) -> ListeningEvent? {
        guard let track = activeTrack else {
            reset()
            return nil
        }
        if let nowMono = nowMonotonicMs, lastTickMonotonicMs != nil {
            advanceElapsed(nowMonotonicMs: nowMono, positionMs: finalPositionMs)
        }
        let listened = min(max(accumulatedMs, 0), Self.maxSingleSessionMs)
        let startEpoch = startedAtEpochMs > 0 ? startedAtEpochMs : nowEpochMs
        let eventId = activeEventId ?? UUID().uuidString
        reset()

        let threshold = Self.effectiveThresholdMs(forTrackDurationMs: track.durationMs)
        guard listened >= threshold else {
            return nil
        }
        return buildEvent(
            id: eventId,
            track: track,
            listenedMs: listened,
            startedAtEpochMs: startEpoch,
            timeZone: timeZone
        )
    }

    /// Non-destructively snapshots the active session if it has crossed the effective listen threshold
    /// and accumulated new listening time since the last checkpoint.
    /// Keeps `activeTrack`, `accumulatedMs`, `startedAtEpochMs`, `activeEventId`, and `lastTickMonotonicMs`
    /// intact so background/lock-screen transitions or report views never split a single play into duplicates.
    @discardableResult
    mutating func checkpointIfEffective(
        nowEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        timeZone: TimeZone = .current,
        nowMonotonicMs: Int64? = nil,
        currentPositionMs: Int64? = nil
    ) -> ListeningEvent? {
        guard let track = activeTrack else { return nil }
        if let nowMono = nowMonotonicMs, lastTickMonotonicMs != nil {
            advanceElapsed(nowMonotonicMs: nowMono, positionMs: currentPositionMs)
        }
        let listened = min(max(accumulatedMs, 0), Self.maxSingleSessionMs)
        guard listened >= Self.effectiveThresholdMs(forTrackDurationMs: track.durationMs) else {
            return nil
        }
        guard listened > lastCheckpointedMs else {
            return nil
        }
        let eventId = activeEventId ?? UUID().uuidString
        activeEventId = eventId
        lastCheckpointedMs = listened
        let startEpoch = startedAtEpochMs > 0 ? startedAtEpochMs : nowEpochMs
        return buildEvent(
            id: eventId,
            track: track,
            listenedMs: listened,
            startedAtEpochMs: startEpoch,
            timeZone: timeZone
        )
    }

    private mutating func advanceElapsed(nowMonotonicMs: Int64, positionMs: Int64?) {
        if let lastMono = lastTickMonotonicMs {
            let wallDelta = max(nowMonotonicMs - lastMono, 0)
            let creditDelta: Int64
            if wallDelta <= Self.maxTickDeltaMs {
                creditDelta = wallDelta
            } else if let pos = positionMs, pos >= 0, let lastPos = lastPositionMs {
                let posDelta = pos - lastPos
                if posDelta >= 0 {
                    let boundedWall = min(wallDelta, Self.maxSingleSessionMs)
                    creditDelta = min(posDelta, boundedWall * 2 + 1_500)
                } else {
                    creditDelta = min(wallDelta, Self.maxTickDeltaMs)
                }
            } else {
                creditDelta = min(wallDelta, Self.maxTickDeltaMs)
            }
            accumulatedMs = min(accumulatedMs + creditDelta, Self.maxSingleSessionMs)
        }
        lastTickMonotonicMs = nowMonotonicMs
        if let pos = positionMs, pos >= 0 {
            lastPositionMs = pos
        }
    }

    private mutating func beginSession(
        track: Track,
        nowMonotonicMs: Int64,
        nowEpochMs: Int64,
        positionMs: Int64?
    ) {
        activeTrack = track
        activeEventId = UUID().uuidString
        accumulatedMs = 0
        lastCheckpointedMs = 0
        lastTickMonotonicMs = nowMonotonicMs
        lastPositionMs = positionMs.flatMap { $0 >= 0 ? $0 : nil }
        startedAtEpochMs = nowEpochMs
    }

    private mutating func reset() {
        activeTrack = nil
        activeEventId = nil
        accumulatedMs = 0
        lastCheckpointedMs = 0
        lastTickMonotonicMs = nil
        lastPositionMs = nil
        startedAtEpochMs = 0
    }

    private func mergeImprovedMetadata(current: Track, latest: Track) -> Track {
        let bestTitle = latest.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? current.title : latest.title
        let bestArtist = latest.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? current.artist : latest.artist
        let bestAlbum = latest.album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? current.album : latest.album
        let latestCover = latest.coverUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bestCover = (latestCover?.isEmpty == false) ? latestCover : current.coverUrl
        let bestDuration = latest.durationMs > 0 ? latest.durationMs : current.durationMs
        let bestArtistNames = latest.artistNames.isEmpty ? current.artistNames : latest.artistNames

        if bestTitle == current.title &&
            bestArtist == current.artist &&
            bestAlbum == current.album &&
            bestCover == current.coverUrl &&
            bestDuration == current.durationMs &&
            bestArtistNames == current.artistNames {
            return current
        }
        return Track(
            id: current.id,
            title: bestTitle,
            artist: bestArtist,
            album: bestAlbum,
            source: current.source,
            songmid: current.songmid,
            durationMs: bestDuration,
            coverUrl: bestCover,
            albumId: current.albumId,
            albumMid: current.albumMid,
            hash: current.hash,
            strMediaMid: current.strMediaMid,
            songId: current.songId,
            qualities: current.qualities,
            localUri: current.localUri,
            cachedFilePath: current.cachedFilePath,
            alternates: current.alternates,
            artistNames: bestArtistNames
        )
    }

    private func buildEvent(
        id: String,
        track: Track,
        listenedMs: Int64,
        startedAtEpochMs: Int64,
        timeZone: TimeZone
    ) -> ListeningEvent {
        let parts = ListeningCalendarHelper.dateParts(fromEpochMs: startedAtEpochMs, timeZone: timeZone)
        let cleanTitle = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCover = track.coverUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ListeningEvent(
            id: id,
            trackId: track.id,
            title: cleanTitle.isEmpty ? "未知曲目" : cleanTitle,
            artist: cleanArtist.isEmpty ? "未知歌手" : cleanArtist,
            album: track.album,
            coverUrl: (cleanCover?.isEmpty == false) ? cleanCover : nil,
            sourceCode: track.source.code,
            durationMs: max(track.durationMs, 0),
            listenedMs: listenedMs,
            startedAt: startedAtEpochMs,
            dayKey: parts.dayKey,
            monthKey: parts.monthKey,
            year: parts.year,
            hourOfDay: parts.hour
        )
    }
}

// MARK: - Calendar & Formatting Helpers

enum ListeningCalendarHelper {
    struct DateParts: Equatable, Sendable {
        let year: Int
        let month: Int
        let day: Int
        let hour: Int
        let dayKey: String
        let monthKey: String
    }

    static func gregorianCalendar(timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static func dateParts(fromEpochMs epochMs: Int64, timeZone: TimeZone) -> DateParts {
        let cal = gregorianCalendar(timeZone: timeZone)
        let date = Date(timeIntervalSince1970: Double(epochMs) / 1000.0)
        let comps = cal.dateComponents([.year, .month, .day, .hour], from: date)
        let y = comps.year ?? 1970
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        let h = min(max(comps.hour ?? 0, 0), 23)
        let dayKey = String(format: "%04d-%02d-%02d", y, m, d)
        let monthKey = String(format: "%04d-%02d", y, m)
        return DateParts(year: y, month: m, day: d, hour: h, dayKey: dayKey, monthKey: monthKey)
    }

    static func computeDayMetrics(dayKeys: Set<String>) -> (activeDays: Int, longestStreakDays: Int) {
        guard !dayKeys.isEmpty else { return (0, 0) }
        let utcCal = gregorianCalendar(timeZone: TimeZone(secondsFromGMT: 0) ?? .current)
        var dayOrdinals = Set<Int>()
        dayOrdinals.reserveCapacity(dayKeys.count)

        for key in dayKeys {
            let segments = key.split(separator: "-")
            guard segments.count == 3,
                  let y = Int(segments[0]),
                  let m = Int(segments[1]),
                  let d = Int(segments[2]),
                  (1...12).contains(m),
                  (1...31).contains(d) else {
                continue
            }
            var comps = DateComponents()
            comps.year = y
            comps.month = m
            comps.day = d
            comps.hour = 12
            guard let date = utcCal.date(from: comps) else { continue }
            let verified = utcCal.dateComponents([.year, .month, .day], from: date)
            guard verified.year == y, verified.month == m, verified.day == d else { continue }
            let ordinal = Int(floor(date.timeIntervalSince1970 / 86_400.0))
            dayOrdinals.insert(ordinal)
        }

        let sorted = dayOrdinals.sorted()
        guard !sorted.isEmpty else { return (0, 0) }

        var longest = 1
        var current = 1
        for idx in 1..<sorted.count {
            let diff = sorted[idx] - sorted[idx - 1]
            if diff == 1 {
                current += 1
                if current > longest { longest = current }
            } else if diff > 1 {
                current = 1
            }
        }
        return (sorted.count, longest)
    }

    static func normalizedValidDayKey(_ rawKey: String) -> String? {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let segments = trimmed.split(separator: "-")
        guard segments.count == 3,
              let y = Int(segments[0]),
              let m = Int(segments[1]),
              let d = Int(segments[2]),
              (1...12).contains(m),
              (1...31).contains(d) else {
            return nil
        }
        let utcCal = gregorianCalendar(timeZone: TimeZone(secondsFromGMT: 0) ?? .current)
        var comps = DateComponents()
        comps.year = y
        comps.month = m
        comps.day = d
        comps.hour = 12
        guard let date = utcCal.date(from: comps) else { return nil }
        let verified = utcCal.dateComponents([.year, .month, .day], from: date)
        guard verified.year == y, verified.month == m, verified.day == d else { return nil }
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    static func isWeekday(epochMs: Int64, dayKey: String, timeZone: TimeZone) -> Bool {
        if epochMs > 0 {
            let cal = gregorianCalendar(timeZone: timeZone)
            let date = Date(timeIntervalSince1970: Double(epochMs) / 1000.0)
            let weekday = cal.component(.weekday, from: date)
            // Gregorian: 1 = Sunday, 2 = Monday ... 6 = Friday, 7 = Saturday
            return (2...6).contains(weekday)
        }
        if let valid = normalizedValidDayKey(dayKey) {
            let parts = valid.split(separator: "-")
            if parts.count == 3,
               let y = Int(parts[0]),
               let m = Int(parts[1]),
               let d = Int(parts[2]) {
                let utcCal = gregorianCalendar(timeZone: TimeZone(secondsFromGMT: 0) ?? .current)
                var comps = DateComponents()
                comps.year = y
                comps.month = m
                comps.day = d
                comps.hour = 12
                if let date = utcCal.date(from: comps) {
                    let weekday = utcCal.component(.weekday, from: date)
                    return (2...6).contains(weekday)
                }
            }
        }
        return true
    }

    static func monthCalendarMetadata(
        for report: ListeningReport,
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> (year: Int, month: Int, daysInMonth: Int, activeDayNumbers: Set<Int>) {
        let cal = gregorianCalendar(timeZone: timeZone)
        let nowComps = cal.dateComponents([.year, .month], from: now)
        var resolvedYear = report.year > 0 ? report.year : (nowComps.year ?? 2026)
        var resolvedMonth = nowComps.month ?? 1

        if let firstKey = report.activeDayKeys.first {
            let segs = firstKey.split(separator: "-")
            if segs.count == 3, let y = Int(segs[0]), let m = Int(segs[1]), (1...12).contains(m) {
                resolvedYear = y
                resolvedMonth = m
            }
        } else if let yearRange = report.periodLabel.range(of: "年"),
                  let monthRange = report.periodLabel.range(of: "月"),
                  yearRange.upperBound < monthRange.lowerBound {
            let monthStr = String(report.periodLabel[yearRange.upperBound..<monthRange.lowerBound])
            if let parsedMonth = Int(monthStr), (1...12).contains(parsedMonth) {
                resolvedMonth = parsedMonth
            }
        }

        var comps = DateComponents()
        comps.year = resolvedYear
        comps.month = resolvedMonth
        comps.day = 1
        let daysInMonth: Int
        if let monthStart = cal.date(from: comps),
           let range = cal.range(of: .day, in: .month, for: monthStart) {
            daysInMonth = range.count
        } else {
            daysInMonth = 30
        }

        var activeDays = Set<Int>()
        for key in report.activeDayKeys {
            let segs = key.split(separator: "-")
            if segs.count == 3, let d = Int(segs[2]), (1...daysInMonth).contains(d) {
                activeDays.insert(d)
            }
        }
        return (resolvedYear, resolvedMonth, daysInMonth, activeDays)
    }

    static func formatPeakHourLabel(_ hour: Int) -> String {
        let normalized = min(max(hour, 0), 23)
        let slot: String
        switch normalized {
        case 0...4, 22...23: slot = "深夜"
        case 5...6: slot = "清晨"
        case 7...9: slot = "通勤"
        case 10...11: slot = "上午"
        case 12...13: slot = "午间"
        case 14...17: slot = "午后"
        default: slot = "晚风"
        }
        return String(format: "%@ %02d:00", slot, normalized)
    }
}

enum ListeningReportFormatter {
    static func heroDurationParts(_ totalMs: Int64) -> (value: String, unit: String) {
        let safeMs = max(totalMs, 0)
        if safeMs == 0 {
            return ("0", "分钟")
        }
        if safeMs < 60_000 {
            return ("\(max(safeMs / 1_000, 1))", "秒")
        }
        if safeMs < 3_600_000 {
            return ("\(safeMs / 60_000)", "分钟")
        }
        let hours = Double(safeMs) / 3_600_000.0
        if hours >= 100.0 {
            return ("\(Int(hours.rounded()))", "小时")
        }
        let roundedTenth = (hours * 10.0).rounded() / 10.0
        if roundedTenth == floor(roundedTenth) {
            return ("\(Int(roundedTenth))", "小时")
        }
        return (String(format: "%.1f", roundedTenth), "小时")
    }

    static func heroDurationEnglishParts(_ totalMs: Int64) -> (value: String, unit: String) {
        let safeMs = max(totalMs, 0)
        if safeMs == 0 {
            return ("0", "MINUTES")
        }
        if safeMs < 60_000 {
            return ("\(max(safeMs / 1_000, 1))", "SECONDS")
        }
        if safeMs < 3_600_000 {
            return ("\(safeMs / 60_000)", "MINUTES")
        }
        let hours = Double(safeMs) / 3_600_000.0
        if hours >= 100.0 {
            return ("\(Int(hours.rounded()))", "HOURS")
        }
        let roundedTenth = (hours * 10.0).rounded() / 10.0
        if roundedTenth == floor(roundedTenth) {
            return ("\(Int(roundedTenth))", "HOURS")
        }
        return (String(format: "%.1f", roundedTenth), "HOURS")
    }

    static func sessionMmSs(_ totalMs: Int64) -> String {
        let totalSec = max(totalMs, 0) / 1_000
        let mins = totalSec / 60
        let secs = totalSec % 60
        return String(format: "%02lld:%02lld", mins, secs)
    }

    static func compactDuration(_ totalMs: Int64) -> String {
        let safeMs = max(totalMs, 0)
        let totalMinutes = safeMs / 60_000
        if totalMinutes >= 60 {
            let h = totalMinutes / 60
            let m = totalMinutes % 60
            return m > 0 ? "\(h)小时\(m)分" : "\(h)小时"
        }
        if totalMinutes > 0 {
            return "\(totalMinutes)分钟"
        }
        let sec = safeMs / 1_000
        return sec > 0 ? "\(sec)秒" : "0分钟"
    }

    static func compactShortDuration(_ totalMs: Int64) -> String {
        let safeMs = max(totalMs, 0)
        if safeMs == 0 { return "0m" }
        if safeMs < 60_000 { return "\(max(safeMs / 1_000, 1))s" }
        if safeMs < 3_600_000 { return "\(safeMs / 60_000)m" }
        let hours = Double(safeMs) / 3_600_000.0
        if hours >= 100.0 {
            return "\(Int(hours.rounded()))h"
        }
        let roundedTenth = (hours * 10.0).rounded() / 10.0
        if roundedTenth == floor(roundedTenth) {
            return "\(Int(roundedTenth))h"
        }
        return String(format: "%.1fh", roundedTenth)
    }
}

// MARK: - Pure Deterministic Report Builder

enum ListeningReportBuilder {
    static let defaultEstimatedTrackDurationMs: Int64 = 210_000
    static let sessionGapLimitMs: Int64 = 300_000
    static let shortSessionMaxMs: Int64 = 600_000
    static let mediumSessionMaxMs: Int64 = 1_800_000

    private struct TrackAccum {
        var track: Track
        var playCount: Int
        var listenedMs: Int64
        var completedPlayCount: Int = 0
        var maxSingleEventRatio: Double = 0.0

        func toRankedTrackStat() -> RankedTrackStat {
            let ratio: Double = completedPlayCount > 0
                ? 1.0
                : min(max(maxSingleEventRatio, 0.08), 0.92)
            return RankedTrackStat(
                track: track,
                playCount: playCount,
                listenedMs: listenedMs,
                completedPlayCount: completedPlayCount,
                bestCompletionRatio: ratio
            )
        }
    }

    private struct SessionMetrics {
        let sessionCount: Int
        let averageSessionMs: Int64
        let longestSessionMs: Int64
        let shortSessionCount: Int
        let mediumSessionCount: Int
        let deepSessionCount: Int

        static let empty = SessionMetrics(
            sessionCount: 0,
            averageSessionMs: 0,
            longestSessionMs: 0,
            shortSessionCount: 0,
            mediumSessionCount: 0,
            deepSessionCount: 0
        )
    }

    private struct ExactTelemetry {
        let activeDayKeys: [String]
        let weekdayListenRatio: Double
        let sessions: SessionMetrics

        static let empty = ExactTelemetry(
            activeDayKeys: [],
            weekdayListenRatio: 0.0,
            sessions: .empty
        )
    }

    private struct ArtistAccum {
        let displayName: String
        var playCount: Int
        var listenedMs: Int64
        var trackIds: Set<String>
        var trackStats: [String: TrackAccum]
        var fallbackCoverUrl: String?
    }

    private struct PreLedgerEntry {
        let record: LegacyHistoryRecord
        let preLedgerPlays: Int
    }

    static func build(
        period: ListeningReportPeriod,
        events: [ListeningEvent],
        legacyHistory: [LegacyHistoryRecord] = [],
        favorites: [Track] = [],
        playlistsCount: Int = 0,
        totalPlaylistTracksCount: Int = 0,
        downloadsCount: Int = 0,
        nowEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        timeZone: TimeZone = .current,
        legacySnapshotYear: Int? = nil,
        legacySnapshotMonthKey: String? = nil,
        knownTracks: [Track] = [],
        allowColdStartFavorites: Bool = true
    ) -> ListeningReport {
        let nowParts = ListeningCalendarHelper.dateParts(fromEpochMs: nowEpochMs, timeZone: timeZone)
        let periodLabel: String
        switch period {
        case .year:
            periodLabel = "\(nowParts.year) 年度"
        case .month:
            periodLabel = "\(nowParts.year)年\(nowParts.month)月"
        case .today:
            periodLabel = "\(nowParts.month)月\(nowParts.day)日 · 今日"
        }

        let filteredEvents: [ListeningEvent]
        switch period {
        case .today:
            filteredEvents = events.filter { $0.dayKey == nowParts.dayKey }
        case .month:
            filteredEvents = events.filter { $0.monthKey == nowParts.monthKey }
        case .year:
            filteredEvents = events.filter { $0.year == nowParts.year }
        }

        let knownTracksById = buildKnownTracksMap(
            knownTracks: knownTracks,
            legacyHistory: legacyHistory,
            favorites: favorites
        )

        // TODAY is driven strictly by exact ListeningEvent rows (never polluted by 0-second quick skips)
        if period == .today {
            if !filteredEvents.isEmpty {
                return buildExactLedgerReport(
                    period: period,
                    periodLabel: periodLabel,
                    currentYear: nowParts.year,
                    filteredEvents: filteredEvents,
                    knownTracksById: knownTracksById,
                    favoritesCount: favorites.count,
                    playlistsCount: playlistsCount,
                    totalPlaylistTracksCount: totalPlaylistTracksCount,
                    downloadsCount: downloadsCount,
                    timeZone: timeZone
                )
            }
            return buildEmptyReport(
                period: period,
                periodLabel: periodLabel,
                currentYear: nowParts.year,
                favoritesCount: favorites.count,
                playlistsCount: playlistsCount,
                totalPlaylistTracksCount: totalPlaylistTracksCount,
                downloadsCount: downloadsCount
            )
        }

        // MONTH & YEAR: combine frozen pre-ledger snapshot (ONLY within the snapshot's own month/year)
        // with exact period ledger events. Future months/years strictly receive 0 legacy contribution.
        let allowLegacyForPeriod: Bool
        switch period {
        case .month:
            allowLegacyForPeriod = (legacySnapshotMonthKey == nil || legacySnapshotMonthKey == nowParts.monthKey)
        case .year:
            allowLegacyForPeriod = (legacySnapshotYear == nil || legacySnapshotYear == nowParts.year)
        case .today:
            allowLegacyForPeriod = false
        }

        var preLedgerRecords: [PreLedgerEntry] = []
        if allowLegacyForPeriod {
            preLedgerRecords.reserveCapacity(legacyHistory.count)
            for record in legacyHistory {
                guard record.playedAt > 0 else { continue }
                let parts = ListeningCalendarHelper.dateParts(fromEpochMs: record.playedAt, timeZone: timeZone)
                switch period {
                case .month:
                    if parts.monthKey == nowParts.monthKey {
                        // Cap each frozen snapshot track's monthly contribution to 1 play
                        preLedgerRecords.append(PreLedgerEntry(record: record, preLedgerPlays: 1))
                    }
                case .year:
                    if parts.year == nowParts.year {
                        preLedgerRecords.append(
                            PreLedgerEntry(record: record, preLedgerPlays: max(record.playCount, 1))
                        )
                    }
                case .today:
                    break
                }
            }
        }

        if preLedgerRecords.isEmpty && !filteredEvents.isEmpty {
            return buildExactLedgerReport(
                period: period,
                periodLabel: periodLabel,
                currentYear: nowParts.year,
                filteredEvents: filteredEvents,
                knownTracksById: knownTracksById,
                favoritesCount: favorites.count,
                playlistsCount: playlistsCount,
                totalPlaylistTracksCount: totalPlaylistTracksCount,
                downloadsCount: downloadsCount,
                timeZone: timeZone
            )
        }

        if !preLedgerRecords.isEmpty {
            return buildMergedPreLedgerAndExactReport(
                period: period,
                periodLabel: periodLabel,
                currentYear: nowParts.year,
                preLedgerRecords: preLedgerRecords,
                filteredEvents: filteredEvents,
                knownTracksById: knownTracksById,
                favoritesCount: favorites.count,
                playlistsCount: playlistsCount,
                totalPlaylistTracksCount: totalPlaylistTracksCount,
                downloadsCount: downloadsCount,
                timeZone: timeZone
            )
        }

        // Cold-start YEAR showcase seeded solely from favorites when no plays exist yet and user hasn't cleared records
        if period == .year && filteredEvents.isEmpty && preLedgerRecords.isEmpty && allowColdStartFavorites && !favorites.isEmpty {
            return buildFavoritesColdStartReport(
                periodLabel: periodLabel,
                currentYear: nowParts.year,
                favorites: favorites,
                playlistsCount: playlistsCount,
                totalPlaylistTracksCount: totalPlaylistTracksCount,
                downloadsCount: downloadsCount
            )
        }

        return buildEmptyReport(
            period: period,
            periodLabel: periodLabel,
            currentYear: nowParts.year,
            favoritesCount: favorites.count,
            playlistsCount: playlistsCount,
            totalPlaylistTracksCount: totalPlaylistTracksCount,
            downloadsCount: downloadsCount
        )
    }

    // MARK: - Exact Ledger Report

    private static func buildExactLedgerReport(
        period: ListeningReportPeriod,
        periodLabel: String,
        currentYear: Int,
        filteredEvents: [ListeningEvent],
        knownTracksById: [String: Track],
        favoritesCount: Int,
        playlistsCount: Int,
        totalPlaylistTracksCount: Int,
        downloadsCount: Int,
        timeZone: TimeZone
    ) -> ListeningReport {
        var trackMap: [String: TrackAccum] = [:]
        var dayKeys = Set<String>()
        var hourlyMs = [Int64](repeating: 0, count: 24)
        var monthlyMs = [Int64](repeating: 0, count: 12)
        var lateNightTracks: [String: TrackAccum] = [:]
        var platformCounts: [MusicSource: Int] = [:]

        var totalListenedMs: Int64 = 0
        var totalPlayCount = 0

        for event in filteredEvents {
            let safeMs = max(event.listenedMs, 0)
            let resolvedTrack = resolveTrackFromEvent(event, knownTracksById: knownTracksById)
            let completion = evaluateEventCompletion(event: event, resolvedTrack: resolvedTrack)
            totalListenedMs += safeMs
            totalPlayCount += 1

            if var acc = trackMap[event.trackId] {
                acc.track = mergeTrackCoverAndDuration(primary: acc.track, secondary: resolvedTrack)
                acc.playCount += 1
                acc.listenedMs += safeMs
                if completion.isCompleted { acc.completedPlayCount += 1 }
                acc.maxSingleEventRatio = max(acc.maxSingleEventRatio, completion.ratio)
                trackMap[event.trackId] = acc
            } else {
                trackMap[event.trackId] = TrackAccum(
                    track: resolvedTrack,
                    playCount: 1,
                    listenedMs: safeMs,
                    completedPlayCount: completion.isCompleted ? 1 : 0,
                    maxSingleEventRatio: completion.ratio
                )
            }

            if !event.dayKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                dayKeys.insert(event.dayKey)
            }

            let hour = min(max(event.hourOfDay, 0), 23)
            hourlyMs[hour] += safeMs
            if isLateNightHour(hour) {
                if var lnAcc = lateNightTracks[event.trackId] {
                    lnAcc.track = mergeTrackCoverAndDuration(primary: lnAcc.track, secondary: resolvedTrack)
                    lnAcc.playCount += 1
                    lnAcc.listenedMs += safeMs
                    if completion.isCompleted { lnAcc.completedPlayCount += 1 }
                    lnAcc.maxSingleEventRatio = max(lnAcc.maxSingleEventRatio, completion.ratio)
                    lateNightTracks[event.trackId] = lnAcc
                } else {
                    lateNightTracks[event.trackId] = TrackAccum(
                        track: resolvedTrack,
                        playCount: 1,
                        listenedMs: safeMs,
                        completedPlayCount: completion.isCompleted ? 1 : 0,
                        maxSingleEventRatio: completion.ratio
                    )
                }
            }

            let monthIdx = resolveMonthIndex(event: event, currentYear: currentYear, timeZone: timeZone)
            if (0..<12).contains(monthIdx) {
                monthlyMs[monthIdx] += safeMs
            }

            let src = MusicSource.fromCode(event.sourceCode)
            platformCounts[src, default: 0] += 1
        }

        let (activeDays, longestStreakDays) = ListeningCalendarHelper.computeDayMetrics(dayKeys: dayKeys)
        let hourly = buildHourlyStats(hourlyMs: hourlyMs, hasPreciseHourlyData: true)
        let monthly = buildMonthlyStats(monthlyMs: monthlyMs)
        let lateNightTrack = sortTrackAccums(Array(lateNightTracks.values))
            .first?
            .toRankedTrackStat()
        let exactTelemetry = computeExactTelemetry(filteredEvents: filteredEvents, timeZone: timeZone)

        return assembleReport(
            period: period,
            periodLabel: periodLabel,
            currentYear: currentYear,
            isEstimatedFromLegacy: false,
            hasPreciseHourlyData: true,
            totalListenedMs: totalListenedMs,
            totalPlayCount: totalPlayCount,
            trackAccums: Array(trackMap.values),
            activeDays: activeDays,
            longestStreakDays: longestStreakDays,
            hourlyMinutes: hourly.hourlyMinutes,
            peakHour: hourly.peakHour,
            peakHourLabel: hourly.peakHourLabel,
            lateNightTrack: lateNightTrack,
            monthlyMinutes: monthly.monthlyMinutes,
            peakMonth: monthly.peakMonth,
            platformCounts: platformCounts,
            favoritesCount: favoritesCount,
            playlistsCount: playlistsCount,
            totalPlaylistTracksCount: totalPlaylistTracksCount,
            downloadsCount: downloadsCount,
            exactTelemetry: exactTelemetry
        )
    }

    // MARK: - Merged Pre-Ledger & Exact Report

    private static func buildMergedPreLedgerAndExactReport(
        period: ListeningReportPeriod,
        periodLabel: String,
        currentYear: Int,
        preLedgerRecords: [PreLedgerEntry],
        filteredEvents: [ListeningEvent],
        knownTracksById: [String: Track],
        favoritesCount: Int,
        playlistsCount: Int,
        totalPlaylistTracksCount: Int,
        downloadsCount: Int,
        timeZone: TimeZone
    ) -> ListeningReport {
        var trackMap: [String: TrackAccum] = [:]
        var dayKeys = Set<String>()
        var hourlyMs = [Int64](repeating: 0, count: 24)
        var monthlyMs = [Int64](repeating: 0, count: 12)
        var lateNightTracks: [String: TrackAccum] = [:]

        // 1. Seed strictly pre-ledger plays
        for entry in preLedgerRecords {
            let count = entry.preLedgerPlays
            let enrichedTrack = knownTracksById[entry.record.track.id] ?? entry.record.track
            let perPlayMs = estimateDurationMs(enrichedTrack)
            let estTotalMs = perPlayMs * Int64(count)
            if var acc = trackMap[enrichedTrack.id] {
                acc.track = mergeTrackCoverAndDuration(primary: acc.track, secondary: enrichedTrack)
                acc.playCount += count
                acc.listenedMs += estTotalMs
                acc.completedPlayCount += count
                acc.maxSingleEventRatio = max(acc.maxSingleEventRatio, 1.0)
                trackMap[enrichedTrack.id] = acc
            } else {
                trackMap[enrichedTrack.id] = TrackAccum(
                    track: enrichedTrack,
                    playCount: count,
                    listenedMs: estTotalMs,
                    completedPlayCount: count,
                    maxSingleEventRatio: 1.0
                )
            }

            if entry.record.playedAt > 0 {
                let parts = ListeningCalendarHelper.dateParts(fromEpochMs: entry.record.playedAt, timeZone: timeZone)
                dayKeys.insert(parts.dayKey)
                if parts.year == currentYear {
                    let mIdx = min(max(parts.month - 1, 0), 11)
                    monthlyMs[mIdx] += estTotalMs
                }
            }
        }

        // 2. Add exact period ledger events cleanly on top of pre-ledger plays
        for event in filteredEvents {
            let safeMs = max(event.listenedMs, 0)
            let resolvedTrack = resolveTrackFromEvent(event, knownTracksById: knownTracksById)
            let completion = evaluateEventCompletion(event: event, resolvedTrack: resolvedTrack)
            if var acc = trackMap[event.trackId] {
                acc.track = mergeTrackCoverAndDuration(primary: acc.track, secondary: resolvedTrack)
                acc.playCount += 1
                acc.listenedMs += safeMs
                if completion.isCompleted { acc.completedPlayCount += 1 }
                acc.maxSingleEventRatio = max(acc.maxSingleEventRatio, completion.ratio)
                trackMap[event.trackId] = acc
            } else {
                trackMap[event.trackId] = TrackAccum(
                    track: resolvedTrack,
                    playCount: 1,
                    listenedMs: safeMs,
                    completedPlayCount: completion.isCompleted ? 1 : 0,
                    maxSingleEventRatio: completion.ratio
                )
            }

            if !event.dayKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                dayKeys.insert(event.dayKey)
            }
            let hour = min(max(event.hourOfDay, 0), 23)
            hourlyMs[hour] += safeMs
            if isLateNightHour(hour) {
                if var lnAcc = lateNightTracks[event.trackId] {
                    lnAcc.track = mergeTrackCoverAndDuration(primary: lnAcc.track, secondary: resolvedTrack)
                    lnAcc.playCount += 1
                    lnAcc.listenedMs += safeMs
                    if completion.isCompleted { lnAcc.completedPlayCount += 1 }
                    lnAcc.maxSingleEventRatio = max(lnAcc.maxSingleEventRatio, completion.ratio)
                    lateNightTracks[event.trackId] = lnAcc
                } else {
                    lateNightTracks[event.trackId] = TrackAccum(
                        track: resolvedTrack,
                        playCount: 1,
                        listenedMs: safeMs,
                        completedPlayCount: completion.isCompleted ? 1 : 0,
                        maxSingleEventRatio: completion.ratio
                    )
                }
            }
            let monthIdx = resolveMonthIndex(event: event, currentYear: currentYear, timeZone: timeZone)
            if (0..<12).contains(monthIdx) {
                monthlyMs[monthIdx] += safeMs
            }
        }

        let trackList = Array(trackMap.values)
        let totalListenedMs = trackList.reduce(Int64(0)) { $0 + $1.listenedMs }
        let totalPlayCount = trackList.reduce(0) { $0 + $1.playCount }
        var platformCounts: [MusicSource: Int] = [:]
        for acc in trackList {
            platformCounts[acc.track.source, default: 0] += acc.playCount
        }

        let hasPreciseHourlyData = !filteredEvents.isEmpty
        let (rawActiveDays, rawStreak) = ListeningCalendarHelper.computeDayMetrics(dayKeys: dayKeys)
        let activeDays = rawActiveDays > 0 ? rawActiveDays : (trackList.isEmpty ? 0 : 1)
        let longestStreakDays = rawStreak > 0 ? rawStreak : (trackList.isEmpty ? 0 : 1)

        let hourly = buildHourlyStats(hourlyMs: hourlyMs, hasPreciseHourlyData: hasPreciseHourlyData)
        let monthly = buildMonthlyStats(monthlyMs: monthlyMs)
        let lateNightTrack: RankedTrackStat? = hasPreciseHourlyData
            ? sortTrackAccums(Array(lateNightTracks.values))
                .first?
                .toRankedTrackStat()
            : nil
        let exactTelemetry = computeExactTelemetry(filteredEvents: filteredEvents, timeZone: timeZone)

        return assembleReport(
            period: period,
            periodLabel: periodLabel,
            currentYear: currentYear,
            isEstimatedFromLegacy: true,
            hasPreciseHourlyData: hasPreciseHourlyData,
            totalListenedMs: totalListenedMs,
            totalPlayCount: totalPlayCount,
            trackAccums: trackList,
            activeDays: activeDays,
            longestStreakDays: longestStreakDays,
            hourlyMinutes: hourly.hourlyMinutes,
            peakHour: hourly.peakHour,
            peakHourLabel: hourly.peakHourLabel,
            lateNightTrack: lateNightTrack,
            monthlyMinutes: monthly.monthlyMinutes,
            peakMonth: monthly.peakMonth,
            platformCounts: platformCounts,
            favoritesCount: favoritesCount,
            playlistsCount: playlistsCount,
            totalPlaylistTracksCount: totalPlaylistTracksCount,
            downloadsCount: downloadsCount,
            exactTelemetry: exactTelemetry
        )
    }

    private static func buildFavoritesColdStartReport(
        periodLabel: String,
        currentYear: Int,
        favorites: [Track],
        playlistsCount: Int,
        totalPlaylistTracksCount: Int,
        downloadsCount: Int
    ) -> ListeningReport {
        var trackMap: [String: TrackAccum] = [:]
        for fav in favorites {
            guard trackMap[fav.id] == nil else { continue }
            trackMap[fav.id] = TrackAccum(
                track: fav,
                playCount: 1,
                listenedMs: estimateDurationMs(fav),
                completedPlayCount: 1,
                maxSingleEventRatio: 1.0
            )
        }
        let trackList = Array(trackMap.values)
        let totalListenedMs = trackList.reduce(Int64(0)) { $0 + $1.listenedMs }
        let totalPlayCount = trackList.reduce(0) { $0 + $1.playCount }
        var platformCounts: [MusicSource: Int] = [:]
        for acc in trackList {
            platformCounts[acc.track.source, default: 0] += acc.playCount
        }

        return assembleReport(
            period: .year,
            periodLabel: periodLabel,
            currentYear: currentYear,
            isEstimatedFromLegacy: true,
            hasPreciseHourlyData: false,
            totalListenedMs: totalListenedMs,
            totalPlayCount: totalPlayCount,
            trackAccums: trackList,
            activeDays: 1,
            longestStreakDays: 1,
            hourlyMinutes: [Int](repeating: 0, count: 24),
            peakHour: nil,
            peakHourLabel: nil,
            lateNightTrack: nil,
            monthlyMinutes: [Int](repeating: 0, count: 12),
            peakMonth: nil,
            platformCounts: platformCounts,
            favoritesCount: favorites.count,
            playlistsCount: playlistsCount,
            totalPlaylistTracksCount: totalPlaylistTracksCount,
            downloadsCount: downloadsCount,
            exactTelemetry: .empty
        )
    }

    // MARK: - Assembly & Helpers

    private static func assembleReport(
        period: ListeningReportPeriod,
        periodLabel: String,
        currentYear: Int,
        isEstimatedFromLegacy: Bool,
        hasPreciseHourlyData: Bool,
        totalListenedMs: Int64,
        totalPlayCount: Int,
        trackAccums: [TrackAccum],
        activeDays: Int,
        longestStreakDays: Int,
        hourlyMinutes: [Int],
        peakHour: Int?,
        peakHourLabel: String?,
        lateNightTrack: RankedTrackStat?,
        monthlyMinutes: [Int],
        peakMonth: Int?,
        platformCounts: [MusicSource: Int],
        favoritesCount: Int,
        playlistsCount: Int,
        totalPlaylistTracksCount: Int,
        downloadsCount: Int,
        exactTelemetry: ExactTelemetry
    ) -> ListeningReport {
        let sortedAccums = sortTrackAccums(trackAccums)
        let topTracks = sortedAccums
            .prefix(10)
            .map { $0.toRankedTrackStat() }

        let completedTrackPlays = trackAccums.reduce(0) { $0 + $1.completedPlayCount }
        let repeatPlayCount = max(totalPlayCount - trackAccums.count, 0)
        let mostRepeatedTrack = sortedAccums
            .first(where: { $0.playCount >= 2 })?
            .toRankedTrackStat()

        let quarterlyMinutes = buildQuarterlyMinutes(from: monthlyMinutes)

        let (topArtists, uniqueArtistCount) = buildArtistStats(trackAccums: trackAccums)

        let sourceOrder = Dictionary(uniqueKeysWithValues: MusicSource.allCases.enumerated().map { ($1, $0) })
        let platformTotal = max(platformCounts.values.reduce(0, +), 1)
        let platformShares = platformCounts
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return (sourceOrder[lhs.key] ?? 0) < (sourceOrder[rhs.key] ?? 0)
            }
            .prefix(5)
            .map { source, count in
                PlatformShareStat(
                    sourceCode: source.code,
                    label: source.displayName,
                    count: count,
                    ratio: Double(count) / Double(platformTotal)
                )
            }

        let persona = resolvePersona(
            hasPreciseHourlyData: hasPreciseHourlyData,
            hourlyMinutes: hourlyMinutes,
            totalPlayCount: totalPlayCount,
            uniqueArtistCount: uniqueArtistCount,
            activeDays: activeDays,
            topTracks: topTracks,
            topArtists: topArtists,
            platformShares: platformShares,
            peakHourLabel: peakHourLabel,
            favoritesCount: favoritesCount,
            totalPlaylistTracksCount: totalPlaylistTracksCount,
            completedTrackPlays: completedTrackPlays,
            weekdayListenRatio: exactTelemetry.weekdayListenRatio,
            longestStreakDays: longestStreakDays,
            repeatPlayCount: repeatPlayCount,
            uniqueTrackCount: trackAccums.count,
            sessionCount: exactTelemetry.sessions.sessionCount,
            averageSessionMs: exactTelemetry.sessions.averageSessionMs,
            deepSessionCount: exactTelemetry.sessions.deepSessionCount,
            longestSessionMs: exactTelemetry.sessions.longestSessionMs,
            lateNightTrack: lateNightTrack,
            totalListenedMs: totalListenedMs
        )

        let closingQuote = resolveClosingQuote(
            period: period,
            personaTitle: persona.title,
            topTrackTitle: topTracks.first?.track.title,
            leadArtist: topArtists.first?.name,
            peakMonth: peakMonth,
            totalPlayCount: totalPlayCount,
            uniqueTrackCount: trackAccums.count,
            activeDays: activeDays,
            year: currentYear
        )

        return ListeningReport(
            period: period,
            periodLabel: periodLabel,
            year: currentYear,
            isEstimatedFromLegacy: isEstimatedFromLegacy,
            hasData: !trackAccums.isEmpty && totalPlayCount > 0,
            hasPreciseHourlyData: hasPreciseHourlyData,
            totalListenedMs: totalListenedMs,
            totalPlayCount: totalPlayCount,
            uniqueTrackCount: trackAccums.count,
            uniqueArtistCount: uniqueArtistCount,
            activeDays: activeDays,
            longestStreakDays: longestStreakDays,
            topTracks: topTracks,
            topArtists: topArtists,
            hourlyMinutes: hourlyMinutes,
            peakHour: peakHour,
            peakHourLabel: peakHourLabel,
            lateNightTrack: lateNightTrack,
            monthlyMinutes: monthlyMinutes,
            peakMonth: peakMonth,
            platformShares: platformShares,
            favoritesCount: favoritesCount,
            playlistsCount: playlistsCount,
            totalPlaylistTracksCount: totalPlaylistTracksCount,
            downloadsCount: downloadsCount,
            persona: persona,
            closingQuote: closingQuote,
            completedTrackPlays: completedTrackPlays,
            activeDayKeys: exactTelemetry.activeDayKeys,
            weekdayListenRatio: exactTelemetry.weekdayListenRatio,
            repeatPlayCount: repeatPlayCount,
            mostRepeatedTrack: mostRepeatedTrack,
            sessionCount: exactTelemetry.sessions.sessionCount,
            averageSessionMs: exactTelemetry.sessions.averageSessionMs,
            longestSessionMs: exactTelemetry.sessions.longestSessionMs,
            shortSessionCount: exactTelemetry.sessions.shortSessionCount,
            mediumSessionCount: exactTelemetry.sessions.mediumSessionCount,
            deepSessionCount: exactTelemetry.sessions.deepSessionCount,
            quarterlyMinutes: quarterlyMinutes
        )
    }

    private static func buildEmptyReport(
        period: ListeningReportPeriod,
        periodLabel: String,
        currentYear: Int,
        favoritesCount: Int,
        playlistsCount: Int,
        totalPlaylistTracksCount: Int,
        downloadsCount: Int
    ) -> ListeningReport {
        let persona = resolvePersona(
            hasPreciseHourlyData: false,
            hourlyMinutes: [Int](repeating: 0, count: 24),
            totalPlayCount: 0,
            uniqueArtistCount: 0,
            activeDays: 0,
            topTracks: [],
            topArtists: [],
            platformShares: [],
            peakHourLabel: nil,
            favoritesCount: favoritesCount,
            totalPlaylistTracksCount: totalPlaylistTracksCount
        )
        let closingQuote = resolveClosingQuote(
            period: period,
            personaTitle: persona.title,
            topTrackTitle: nil,
            leadArtist: nil,
            peakMonth: nil,
            totalPlayCount: 0,
            uniqueTrackCount: 0,
            activeDays: 0,
            year: currentYear
        )
        return ListeningReport(
            period: period,
            periodLabel: periodLabel,
            year: currentYear,
            isEstimatedFromLegacy: false,
            hasData: false,
            hasPreciseHourlyData: false,
            totalListenedMs: 0,
            totalPlayCount: 0,
            uniqueTrackCount: 0,
            uniqueArtistCount: 0,
            activeDays: 0,
            longestStreakDays: 0,
            topTracks: [],
            topArtists: [],
            hourlyMinutes: [Int](repeating: 0, count: 24),
            peakHour: nil,
            peakHourLabel: nil,
            lateNightTrack: nil,
            monthlyMinutes: [Int](repeating: 0, count: 12),
            peakMonth: nil,
            platformShares: [],
            favoritesCount: favoritesCount,
            playlistsCount: playlistsCount,
            totalPlaylistTracksCount: totalPlaylistTracksCount,
            downloadsCount: downloadsCount,
            persona: persona,
            closingQuote: closingQuote
        )
    }

    private static func buildArtistStats(trackAccums: [TrackAccum]) -> (topArtists: [RankedArtistStat], uniqueCount: Int) {
        var artistMap: [String: ArtistAccum] = [:]
        for acc in trackAccums {
            let artists = resolveTrackArtists(acc.track)
            for artistName in artists {
                let key = artistName.lowercased()
                var artistAcc = artistMap[key] ?? ArtistAccum(
                    displayName: artistName,
                    playCount: 0,
                    listenedMs: 0,
                    trackIds: [],
                    trackStats: [:],
                    fallbackCoverUrl: nil
                )
                artistAcc.playCount += acc.playCount
                artistAcc.listenedMs += acc.listenedMs
                artistAcc.trackIds.insert(acc.track.id)

                if var existingTrack = artistAcc.trackStats[acc.track.id] {
                    existingTrack.playCount += acc.playCount
                    existingTrack.listenedMs += acc.listenedMs
                    existingTrack.track = mergeTrackCoverAndDuration(primary: existingTrack.track, secondary: acc.track)
                    artistAcc.trackStats[acc.track.id] = existingTrack
                } else {
                    artistAcc.trackStats[acc.track.id] = TrackAccum(
                        track: acc.track,
                        playCount: acc.playCount,
                        listenedMs: acc.listenedMs
                    )
                }

                let coverTrimmed = acc.track.coverUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
                if (artistAcc.fallbackCoverUrl?.isEmpty ?? true), let validCover = coverTrimmed, !validCover.isEmpty {
                    artistAcc.fallbackCoverUrl = validCover
                }
                artistMap[key] = artistAcc
            }
        }

        let allArtists = Array(artistMap.values)
        let hasKnownArtists = allArtists.contains { !ArtistParser.isUnknownPlaceholder($0.displayName) }
        let filteredArtists = hasKnownArtists
            ? allArtists.filter { !ArtistParser.isUnknownPlaceholder($0.displayName) }
            : allArtists

        let ranked = filteredArtists
            .sorted { lhs, rhs in
                if lhs.listenedMs != rhs.listenedMs { return lhs.listenedMs > rhs.listenedMs }
                if lhs.playCount != rhs.playCount { return lhs.playCount > rhs.playCount }
                return lhs.displayName < rhs.displayName
            }
            .prefix(5)
            .map { artist -> RankedArtistStat in
                let topTrack = sortTrackAccums(Array(artist.trackStats.values)).first
                let topTrackCover = topTrack?.track.coverUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedCover = (topTrackCover?.isEmpty == false) ? topTrackCover : artist.fallbackCoverUrl
                return RankedArtistStat(
                    name: artist.displayName,
                    playCount: artist.playCount,
                    listenedMs: artist.listenedMs,
                    distinctTracks: artist.trackIds.count,
                    topTrackTitle: topTrack?.track.title ?? "",
                    coverUrl: resolvedCover
                )
            }

        return (Array(ranked), filteredArtists.count)
    }

    static func resolveTrackArtists(_ track: Track) -> [String] {
        let parsed = ArtistParser.extractArtists(from: track)
        if !parsed.isEmpty { return parsed }
        let trimmed = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? [] : [trimmed]
    }

    private static func buildHourlyStats(
        hourlyMs: [Int64],
        hasPreciseHourlyData: Bool
    ) -> (hourlyMinutes: [Int], peakHour: Int?, peakHourLabel: String?) {
        guard hasPreciseHourlyData else {
            return ([Int](repeating: 0, count: 24), nil, nil)
        }
        let hourlyMinutes = (0..<24).map { h in msToDisplayMinutes(hourlyMs[h]) }
        var peakHour: Int? = nil
        var peakMs: Int64 = 0
        for h in 0..<24 where hourlyMs[h] > peakMs {
            peakMs = hourlyMs[h]
            peakHour = h
        }
        let label = peakHour.map { ListeningCalendarHelper.formatPeakHourLabel($0) }
        return (hourlyMinutes, peakHour, label)
    }

    private static func buildMonthlyStats(monthlyMs: [Int64]) -> (monthlyMinutes: [Int], peakMonth: Int?) {
        let monthlyMinutes = (0..<12).map { idx in msToDisplayMinutes(monthlyMs[idx]) }
        var peakMonth: Int? = nil
        var peakMs: Int64 = 0
        for idx in 0..<12 where monthlyMs[idx] > peakMs {
            peakMs = monthlyMs[idx]
            peakMonth = idx + 1
        }
        return (monthlyMinutes, peakMonth)
    }

    static func resolvePersona(
        hasPreciseHourlyData: Bool,
        hourlyMinutes: [Int],
        totalPlayCount: Int,
        uniqueArtistCount: Int,
        activeDays: Int,
        topTracks: [RankedTrackStat],
        topArtists: [RankedArtistStat],
        platformShares: [PlatformShareStat],
        peakHourLabel: String?,
        favoritesCount: Int,
        totalPlaylistTracksCount: Int,
        completedTrackPlays: Int = 0,
        weekdayListenRatio: Double = 0.0,
        longestStreakDays: Int = 0,
        repeatPlayCount: Int = 0,
        uniqueTrackCount: Int = 0,
        sessionCount: Int = 0,
        averageSessionMs: Int64 = 0,
        deepSessionCount: Int = 0,
        longestSessionMs: Int64 = 0,
        lateNightTrack: RankedTrackStat? = nil,
        totalListenedMs: Int64 = 0
    ) -> MusicPersona {
        let totalHourly = hourlyMinutes.reduce(0, +)
        let hasValidHourly = hasPreciseHourlyData && totalHourly > 0 && hourlyMinutes.count == 24

        let lateNightRatio: Double = hasValidHourly
            ? Double([22, 23, 0, 1, 2, 3, 4].reduce(0) { $0 + hourlyMinutes[$1] }) / Double(totalHourly)
            : 0.0
        let morningRatio: Double = hasValidHourly
            ? Double((5...9).reduce(0) { $0 + hourlyMinutes[$1] }) / Double(totalHourly)
            : 0.0
        let afternoonRatio: Double = hasValidHourly
            ? Double((12...17).reduce(0) { $0 + hourlyMinutes[$1] }) / Double(totalHourly)
            : 0.0
        let eveningRatio: Double = hasValidHourly
            ? Double((18...21).reduce(0) { $0 + hourlyMinutes[$1] }) / Double(totalHourly)
            : 0.0

        let topTrackPlays = topTracks.first?.playCount ?? 0
        let repeatLoyalty = Double(topTrackPlays) / Double(max(totalPlayCount, 1))
        let completionRate = Double(completedTrackPlays) / Double(max(totalPlayCount, 1))
        let leadPlatformRatio = platformShares.first?.ratio ?? 1.0

        let artistDurationDenom = max(
            totalListenedMs,
            topArtists.reduce(Int64(0)) { $0 + max($1.listenedMs, 0) },
            1
        )
        let leadArtistName = topArtists.first?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasValidLeadArtist = !leadArtistName.isEmpty && !ArtistParser.isUnknownPlaceholder(leadArtistName)
        let leadArtistMs = max(topArtists.first?.listenedMs ?? 0, 0)
        let leadArtistShare = min(Double(leadArtistMs) / Double(artistDurationDenom), 1.0)
        let leadArtistPlays = topArtists.first?.playCount ?? 0

        let title: String
        let subtitle: String
        let accentHex: UInt32
        let personaTags: [String]

        if hasPreciseHourlyData && lateNightRatio >= 0.35 {
            title = "深夜旋律守夜人"
            subtitle = "当城市渐渐安静，你的耳机里才刚刚亮起星光"
            accentHex = 0x818CF8
            personaTags = ["月光频段", "零点微光"]
        } else if hasPreciseHourlyData && morningRatio >= 0.35 {
            title = "破晓晨光唤醒师"
            subtitle = "总在清晨第一缕微光里，用节拍为新的一天按下开始键"
            accentHex = 0x38BDF8
            personaTags = ["破晓序曲", "早安节拍"]
        } else if hasPreciseHourlyData && afternoonRatio >= 0.40 {
            title = "午后光影漫步者"
            subtitle = "在日光斜照的午后留白里，把慵懒与专注都交给流动的旋律"
            accentHex = 0x60A5FA
            personaTags = ["午后留白", "光影漫步"]
        } else if hasPreciseHourlyData && eveningRatio >= 0.38 {
            title = "晚风落日收藏家"
            subtitle = "擅长在晚风与暮色交接的时刻，将一天的余温收进耳机"
            accentHex = 0xFB923C
            personaTags = ["橘色黄昏", "日落回声"]
        } else if repeatLoyalty >= 0.25 && topTrackPlays >= 5 {
            title = "专情单曲循环家"
            subtitle = "遇到真正击中内心的旋律，你愿意把同一首歌反复听进时光里"
            accentHex = 0xFB7185
            personaTags = ["单曲入魂", "时光定格"]
        } else if deepSessionCount >= 2 || (sessionCount >= 1 && averageSessionMs >= 20 * 60_000) {
            title = "沉浸长卷深听者"
            subtitle = "不疾不徐地把时间交给音乐，在绵长而完整的声场中沉潜漫游"
            accentHex = 0xA78BFA
            personaTags = ["慢听主义", "长卷沉浸"]
        } else if totalPlayCount >= 6 && completionRate >= 0.85 {
            title = "完整主义品鉴家"
            subtitle = "尊重每一段前奏与尾声的呼吸，几乎从不在半途匆匆切歌"
            accentHex = 0x2DD4BF
            personaTags = ["一听到底", "拒绝快进"]
        } else if hasPreciseHourlyData && totalPlayCount >= 4 && weekdayListenRatio <= 0.50 {
            title = "周末唱片漫游者"
            subtitle = "把最松弛的周末留给黑胶与闲暇，任旋律在慢时光里自然铺展"
            accentHex = 0xFBBF24
            personaTags = ["周末慢时光", "黑胶松弛感"]
        } else if hasPreciseHourlyData && activeDays >= 3 && weekdayListenRatio >= 0.78 {
            title = "工作日节拍同行者"
            subtitle = "在通勤、伏案与忙碌的间隙，用熟悉的节拍为日常写下背景配乐"
            accentHex = 0x38BDF8
            personaTags = ["日常配乐师", "节奏同行"]
        } else if longestStreakDays >= 7 || activeDays >= 20 {
            title = "四季长情陪伴者"
            subtitle = "音乐早已成为你的日常呼吸，日复一日地在耳机里温柔续写"
            accentHex = 0xF472B6
            personaTags = ["长情陪伴", "四季不断电"]
        } else if platformShares.count >= 3 && leadPlatformRatio < 0.70 {
            title = "多源声场漫游家"
            subtitle = "自由穿梭于不同曲库与声场之间，只追随真正打动双耳的好声音"
            accentHex = 0x22D3EE
            personaTags = ["跨源自由听", "声场无界"]
        } else if uniqueArtistCount >= 18 || uniqueTrackCount >= 30 {
            title = "全星系音乐探索者"
            subtitle = "不被单一风格束缚，总在广阔无垠的曲库星系里收集新鲜心动"
            accentHex = 0x34D399
            personaTags = ["声景猎人", "曲风漫游"]
        } else if hasValidLeadArtist && leadArtistShare >= 0.45 && leadArtistPlays >= 4 {
            title = "挚爱歌手头号拥趸"
            subtitle = "总有一副声线能穿过人海直抵心底，陪你度过无数起落时刻"
            accentHex = 0xF43F5E
            personaTags = ["头号知音", "声线入迷"]
        } else if favoritesCount >= 30 || totalPlaylistTracksCount >= 100 {
            title = "私人黑胶档案馆长"
            subtitle = "认真整理与珍藏每一段好旋律，把热爱细心装订成私人唱片馆"
            accentHex = 0xF59E0B
            personaTags = ["红心藏家", "私人唱片墙"]
        } else if repeatPlayCount >= 2 && (1...12).contains(uniqueTrackCount) {
            title = "轻雪微光拾音人"
            subtitle = "不必贪多，偏爱在寥寥几首心头好之间反复拾起微光与余韵"
            accentHex = 0x93C5FD
            personaTags = ["私藏循环", "微光拾音"]
        } else {
            title = "纯粹听觉旅人"
            subtitle = "以极简之心听见世界，每一首歌都是你此刻心情最安静的注脚"
            accentHex = 0x60A5FA
            personaTags = ["纯粹听觉", "轻雪序章"]
        }

        var tags: [String] = []
        var seenTags = Set<String>()
        func appendTag(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, tags.count < 6, seenTags.insert(trimmed).inserted else { return }
            tags.append(trimmed)
        }

        // 1. Two bespoke literary tags unique to the matched persona
        for pTag in personaTags {
            appendTag(pTag)
        }

        // 2. Real behavioral tags (curated literary & listening traits, no generic platform-label tags)
        if completionRate >= 0.85 && totalPlayCount >= 3 {
            appendTag("高完播控")
        }
        if longestSessionMs >= 25 * 60_000 {
            appendTag("深听沉浸派")
        }
        if longestStreakDays >= 3 {
            appendTag("连听\(longestStreakDays)天")
        }
        if repeatPlayCount >= 2 {
            appendTag("重听回味派")
        }
        if platformShares.count >= 2 {
            appendTag("多源漫游")
        }
        if lateNightTrack != nil {
            appendTag("深夜电台")
        }
        if uniqueTrackCount >= 15 {
            appendTag("广听探索")
        }
        if favoritesCount >= 10 {
            appendTag("珍藏成册")
        }
        if let leadArtist = topArtists.first?.name.trimmingCharacters(in: .whitespacesAndNewlines),
           !leadArtist.isEmpty,
           !ArtistParser.isUnknownPlaceholder(leadArtist) {
            let shortArtist = leadArtist.count > 6 ? String(leadArtist.prefix(6)) + "…" : leadArtist
            appendTag("偏爱·\(shortArtist)")
        }

        // 3. Guarantee 4..6 rich poetic tags even on sparse/cold-start datasets
        for fallback in ["纯净原声", "极简听感", "心动声纹", "轻雪相伴"] {
            if tags.count >= 4 { break }
            appendTag(fallback)
        }

        return MusicPersona(
            title: title,
            subtitle: subtitle,
            tags: Array(tags.prefix(6)),
            accentHex: accentHex
        )
    }

    static func resolveClosingQuote(
        period: ListeningReportPeriod,
        personaTitle: String,
        topTrackTitle: String?,
        leadArtist: String?,
        peakMonth: Int?,
        totalPlayCount: Int,
        uniqueTrackCount: Int,
        activeDays: Int,
        year: Int
    ) -> String {
        if totalPlayCount <= 0 {
            switch period {
            case .today:
                return "今日尚未落墨，点开一首心仪的旋律，让轻雪替你记下此刻的声纹。"
            case .month:
                return "这一月的黑胶尚在静候落针，愿接下来的每一首好歌都被温柔留存。"
            case .year:
                return "\(year) 年的私人音乐画册才刚翻开扉页，静待第一段动人的回响。"
            }
        }

        let cleanTitle = topTrackTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trackRef = cleanTitle.isEmpty ? "心头那首旋律" : "《\(cleanTitle)》"
        let cleanArtist = leadArtist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let artistRef = (!cleanArtist.isEmpty && !ArtistParser.isUnknownPlaceholder(cleanArtist)) ? cleanArtist : "偏爱的声线"
        let monthRef = (peakMonth.map { (1...12).contains($0) ? "\($0) 月" : "时光深处" }) ?? "时光深处"
        let plays = max(totalPlayCount, 1)
        let tracks = max(uniqueTrackCount, 1)
        let days = max(activeDays, 1)

        let seed = abs(plays &* 31 &+ tracks &* 17 &+ days &* 13 &+ year &+ cleanTitle.count &* 7)
        let v = seed % 2

        switch personaTitle {
        case "深夜旋律守夜人":
            switch period {
            case .today:
                return v == 0
                    ? "今夜万籁俱寂，你用 \(plays) 次播放点亮耳机里的微光，让\(trackRef)替夜色留下一段柔软注脚。"
                    : "此刻窗外渐静，\(trackRef)与 \(tracks) 首旋律在耳畔轻轻落幕，愿今夜的晚安伴着余音入梦。"
            case .month:
                return v == 0
                    ? "这一月的深夜常有星光作伴，\(tracks) 首曲目与\(artistRef)的声线，替你接住了所有未眠的心事。"
                    : "翻开本月的夜色手账，\(days) 个有声之夜里，\(trackRef)始终是你最安静的守夜信号。"
            case .year:
                return v == 0
                    ? "\(year) 年的无数个零点以后，\(tracks) 首旋律在暗夜里为你长明，尤以\(monthRef)的\(trackRef)最念念不忘。"
                    : "回望 \(year) 整年，你把最真实的情绪交给深夜电台，让\(artistRef)与 \(plays) 次回响陪伴四季入眠。"
            }

        case "破晓晨光唤醒师":
            switch period {
            case .today:
                return v == 0
                    ? "今日清晨由\(trackRef)轻轻拉开帷幕，\(plays) 次明亮节拍已为这一天蓄满清澈的能量。"
                    : "伴着第一缕晨光与 \(tracks) 首旋律醒来，今天的故事从耳机里清新的前奏正式启程。"
            case .month:
                return v == 0
                    ? "这一个月的 \(days) 个清晨里，你用\(artistRef)与 \(tracks) 首好歌唤醒每一段崭新的奔赴。"
                    : "本月黑胶在晨曦中屡屡落针，\(trackRef)成了你迎向日光时最笃定的早安序曲。"
            case .year:
                return v == 0
                    ? "\(year) 年的每一场破晓都曾被歌声照亮，从\(monthRef)的高光到岁末，\(tracks) 首旋律见证你向光而行。"
                    : "一整年的清晨节拍汇聚成 \(plays) 次出发，感谢\(artistRef)与\(trackRef)陪你迎过 \(year) 的四季朝霞。"
            }

        case "午后光影漫步者":
            switch period {
            case .today:
                return v == 0
                    ? "今日午后日光微斜，\(trackRef)与 \(plays) 次轻柔流淌，为忙碌间隙留出一方舒展的留白。"
                    : "把今天最松弛的片刻交给 \(tracks) 首旋律，在光影缓步移动时听见内心的清风。"
            case .month:
                return v == 0
                    ? "本月 \(days) 个午后的光斑里，\(artistRef)的声音与\(trackRef)一起把日常调成了温暖的慢镜头。"
                    : "这一月的声纹写满从容，\(tracks) 首精选曲目陪你在光影流转间走过无数惬意午后。"
            case .year:
                return v == 0
                    ? "\(year) 年的阳光曾落在 \(tracks) 首旋律的页脚，尤其在\(monthRef)，\(trackRef)替你封存了最温柔的午后气息。"
                    : "岁末回听 \(year) 的 \(plays) 次漫游，那些被\(artistRef)陪伴的慵懒光影，已酿成一整年的松弛底色。"
            }

        case "晚风落日收藏家":
            switch period {
            case .today:
                return v == 0
                    ? "今日暮色四合时，\(trackRef)接住了白昼的余温，让 \(plays) 次聆听化作晚风里的一抹橘色。"
                    : "在今天的黄昏交界处，\(tracks) 首旋律替你拂去倦意，把一天最柔软的收尾藏进耳畔。"
            case .month:
                return v == 0
                    ? "这一月的晚风吹过 \(days) 次归途，\(artistRef)与\(trackRef)替你收藏了整片橘色黄昏的回声。"
                    : "翻阅本月黑胶档案，\(tracks) 首曲目记录着傍晚的微凉与暖灯，每一拍都恰好落进心坎。"
            case .year:
                return v == 0
                    ? "\(year) 年的日落被你折进了 \(tracks) 首旋律，\(monthRef)的晚风里，\(trackRef)至今仍在余晖中轻轻回荡。"
                    : "走过 \(year) 的四季黄昏，\(plays) 次相伴与\(artistRef)的歌声，共同写就这一年最浪漫的暮色长诗。"
            }

        case "专情单曲循环家":
            switch period {
            case .today:
                return v == 0
                    ? "今日偏爱无需多言，你在 \(plays) 次播放里反复回到\(trackRef)，把心动一帧帧定格在当下。"
                    : "这一日任万千旋律掠过，唯有\(trackRef)让你甘愿一次次按下重播，把热爱听得滚烫。"
            case .month:
                return v == 0
                    ? "本月黑胶最深的纹路都刻给了\(trackRef)，在 \(days) 天陪伴中，\(artistRef)替你留住了最炽热的偏爱。"
                    : "这一月 \(plays) 次落针里藏着极致的专情，重复不是枯燥，而是与\(trackRef)一次次重逢。"
            case .year:
                return v == 0
                    ? "\(year) 年的时光里，唯有\(trackRef)值得你反复停驻；\(monthRef)的循环与 \(plays) 次回响，皆是深情佐证。"
                    : "纵使 \(year) 曲海浩瀚，你仍把最长情的偏爱留给\(artistRef)与\(trackRef)，将一首歌听成了整年的印记。"
            }

        case "沉浸长卷深听者":
            switch period {
            case .today:
                return v == 0
                    ? "今日你选择关掉喧嚣，在连贯绵长的声场里与\(trackRef)深度对话，让 \(plays) 次流淌沉入时间深处。"
                    : "这一日不急不躁，\(tracks) 首旋律连缀成一幅完整听觉长卷，把浮躁隔绝在耳机之外。"
            case .month:
                return v == 0
                    ? "这一月的 \(days) 天里，你屡次沉潜进完整的音乐时空，与\(artistRef)及 \(tracks) 首作品共度静谧深听。"
                    : "本月每一段长卷聆听都不曾被打断，\(trackRef)像一条暗河，载着思绪缓缓流过三十日胶片。"
            case .year:
                return v == 0
                    ? "\(year) 年最珍贵的松弛，是把大段完整光阴交给 \(tracks) 首佳作，在\(monthRef)的\(trackRef)里听见浩瀚心境。"
                    : "这一年 \(plays) 次深潜与\(artistRef)同行，你用耐心与专注，将 \(year) 谱写成一册值得反复品读的沉浸长卷。"
            }

        case "完整主义品鉴家":
            switch period {
            case .today:
                return v == 0
                    ? "今日的 \(plays) 次播放皆从容听完前奏与尾声，你用对\(trackRef)的尊重，守住了音乐最原本的呼吸。"
                    : "这一日拒绝匆忙快进，\(tracks) 首作品在你的耳畔拥有了完整起承转合，余韵悠长。"
            case .month:
                return v == 0
                    ? "这一月你几乎从不半途切歌，\(days) 天里与\(artistRef)的每一次相遇，都走到了最后一个音符。"
                    : "本月黑胶每一面都被认真听尽，\(trackRef)与 \(tracks) 首佳作在极高完播里绽放出全部细节。"
            case .year:
                return v == 0
                    ? "\(year) 年你以近乎仪式感的耐心听完 \(plays) 次乐章，从\(monthRef)到年终，\(trackRef)从未被辜负过一秒。"
                    : "完整听完一首歌，是给创作者最好的礼赞；\(year) 年的 \(tracks) 首佳作与\(artistRef)，皆在你的耳畔圆满落幕。"
            }

        case "周末唱片漫游者":
            switch period {
            case .today:
                return v == 0
                    ? "今日难得卸下紧绷，让\(trackRef)与 \(tracks) 首旋律陪你在慢拍子里自由呼吸，享受此刻清闲。"
                    : "把今天的轻松时刻交给 \(plays) 次唱片转动，每一段旋律都在提醒你：好时光值得慢慢浪费。"
            case .month:
                return v == 0
                    ? "这个月最惬意的声纹都盛开在闲暇时刻，\(artistRef)与\(trackRef)为你把周末酿成了柔软的黑胶下午茶。"
                    : "翻看本月的悠闲轨迹，\(tracks) 首好歌与 \(days) 个有声之日，替你在忙碌间隙守住一份松弛感。"
            case .year:
                return v == 0
                    ? "\(year) 年的每一次周末逃离，都有 \(tracks) 首旋律在旁轻声相伴，尤其是\(monthRef)回荡的\(trackRef)。"
                    : "回顾 \(year) 整年的 \(plays) 次慢听，你与\(artistRef)在无数个自由假期里，共同拼出了最舒展的生活模样。"
            }

        case "工作日节拍同行者":
            switch period {
            case .today:
                return v == 0
                    ? "今日奔波与专注的缝隙里，\(trackRef)替你稳住节奏，\(plays) 次节拍让寻常一天也有了电影配乐。"
                    : "在今天的通勤与伏案之间，\(tracks) 首熟悉的旋律如影随形，陪你把每一件小事安稳落定。"
            case .month:
                return v == 0
                    ? "本月 \(days) 个忙碌的日子里，\(artistRef)与 \(tracks) 首曲目始终准时上线，成为你最可靠的日常配乐师。"
                    : "这一月无数次与日程并肩前行，\(trackRef)在耳机里默默打拍，把平凡工作日点缀得秩序井然。"
            case .year:
                return v == 0
                    ? "\(year) 年的每一次早出晚归，都有 \(tracks) 首作品与你同频；\(monthRef)的\(trackRef)，记下了你最专注的背影。"
                    : "这一年 \(plays) 次节拍同行，感谢\(artistRef)的歌声穿行于 \(year) 的日常山海，让每段努力都不显孤单。"
            }

        case "四季长情陪伴者":
            switch period {
            case .today:
                return v == 0
                    ? "今日依然没有缺席与音乐的约定，\(plays) 次聆听和\(trackRef)，续写着你与轻雪之间细水长流的默契。"
                    : "这一日如常按下播放键，\(tracks) 首熟悉或新鲜的曲目在耳边流淌，让陪伴成为最安心的习惯。"
            case .month:
                return v == 0
                    ? "本月 \(days) 天的不断电相伴，让 \(tracks) 首旋律与\(artistRef)的歌声悄悄长进了你的日常脉搏里。"
                    : "三十日风霜晴雨里，\(trackRef)始终在手账里静静闪烁，见证你日复一日的长情热爱。"
            case .year:
                return v == 0
                    ? "春去秋来，\(year) 年有 \(days) 天因音乐而发光；从\(monthRef)到岁末，\(tracks) 首作品与\(trackRef)陪你走过四季。"
                    : "长情是最动人的声纹，\(year) 年的 \(plays) 次相遇与\(artistRef)的温柔声线，已汇成岁月里永不褪色的底色。"
            }

        case "多源声场漫游家":
            switch period {
            case .today:
                return v == 0
                    ? "今日你不被单一曲库设限，自由采撷 \(tracks) 首好歌，在多元声场里与\(trackRef)不期而遇。"
                    : "这一日跨源穿梭 \(plays) 次，只要旋律足够动人，便值得在你的耳机里拥有一席之地。"
            case .month:
                return v == 0
                    ? "这一月你自如游走于多方声场，集齐 \(tracks) 首心仪之作，让\(artistRef)与\(trackRef)在同一册手账里交汇。"
                    : "本月黑胶兼容并蓄，\(days) 天跨源漫游证明了你的听觉标准只有一个——纯粹的好声音。"
            case .year:
                return v == 0
                    ? "\(year) 年的听觉版图辽阔无界，你在不同声场里收拢 \(tracks) 首珍品，\(monthRef)的\(trackRef)尤为璀璨。"
                    : "整整一年 \(plays) 次自由探索，你用开放的耳朵联结万千曲库，与\(artistRef)共绘 \(year) 的无界声景。"
            }

        case "全星系音乐探索者":
            switch period {
            case .today:
                return v == 0
                    ? "今日的听觉雷达依旧敏锐，你在 \(tracks) 首曲目之间穿行，以\(trackRef)为坐标点亮崭新的音乐星图。"
                    : "这一日涉猎 \(plays) 次风格流转，每一次切入新歌，都是你向未知声景递出的好奇心。"
            case .month:
                return v == 0
                    ? "这一月你一口气邂逅 \(tracks) 首不同色彩的作品，从\(artistRef)到新锐之声，把本月听成了迷你音乐节。"
                    : "翻开本月的星系航行志，\(days) 天里源源不断的新鲜旋律与\(trackRef)一起拓宽了你的听觉疆域。"
            case .year:
                return v == 0
                    ? "\(year) 年你像一位不倦的声景猎人，揽获 \(tracks) 首风格各异的佳作，在\(monthRef)与\(trackRef)撞出耀眼火花。"
                    : "回眸 \(year) 的 \(plays) 次星际漫游，你从未停下探索的脚步，让\(artistRef)与无数新声共同填满这本年度画册。"
            }

        case "挚爱歌手头号拥趸":
            switch period {
            case .today:
                return v == 0
                    ? "今日耳机里最偏心的坐标依然属于\(artistRef)，\(trackRef)与 \(plays) 次回响再次印证了那份笃定的偏爱。"
                    : "这一日听过 \(tracks) 首作品，最先击中耳膜的，仍是\(artistRef)那副无可替代的熟悉声线。"
            case .month:
                return v == 0
                    ? "这一月的声纹几乎写满\(artistRef)的名字，\(days) 天相伴里，\(trackRef)总能精准抚平每一种心情。"
                    : "本月黑胶的头号主角当属\(artistRef)，\(plays) 次倾听让你与心仪创作者的共鸣愈发深厚。"
            case .year:
                return v == 0
                    ? "\(year) 年人海浮沉，幸好总有\(artistRef)的歌声穿行左右；\(monthRef)的\(trackRef)与 \(plays) 次回放，皆是头号知音的回信。"
                    : "纵览 \(year) 整年的 \(tracks) 首珍藏，\(artistRef)依然稳居你的年度中心，替你唱尽了四季起伏与温柔。"
            }

        case "私人黑胶档案馆长":
            switch period {
            case .today:
                return v == 0
                    ? "今日你为私人曲库再添一笔温润注脚，\(trackRef)与 \(plays) 次细听，都是值得妥善归档的珍藏。"
                    : "这一日精选 \(tracks) 首佳作细细品读，在轻雪安静的唱片架上，好音乐总有归处。"
            case .month:
                return v == 0
                    ? "这一月的 \(days) 天里，你像馆长般悉心打理着每段旋律，\(artistRef)与\(trackRef)稳稳占据月度典藏位。"
                    : "本月手账记录着你对好声音的挑剔与热忱，\(tracks) 首精选曲目已编目入册，历久弥新。"
            case .year:
                return v == 0
                    ? "\(year) 年你把岁月里的心动一一装订成册，\(tracks) 首佳作与\(monthRef)的\(trackRef)，构成了独一无二的私人唱片馆。"
                    : "岁末盘点 \(year) 的 \(plays) 次典藏回放，感谢\(artistRef)与无数红心旋律，陪你建起一座永不打烊的精神档案馆。"
            }

        case "轻雪微光拾音人":
            switch period {
            case .today:
                return v == 0
                    ? "今日不必贪多，只在 \(tracks) 首心头好之间细细拾音，\(trackRef)的每一遍重温都有新的微光。"
                    : "这一日以 \(plays) 次克制而深情的播放，将最契合心境的几段旋律反复焙出暖意。"
            case .month:
                return v == 0
                    ? "这一月你偏爱小而美的私藏歌单，在 \(days) 天里反复品味\(artistRef)与\(trackRef)，愈听愈觉清澈动人。"
                    : "本月黑胶不求繁复，唯有 \(tracks) 首真正入心的作品，在一次次轻柔循环中泛起微光。"
            case .year:
                return v == 0
                    ? "\(year) 年喧嚣纷纷，你却在寥寥 \(tracks) 首私藏里拾得最纯澈的安宁，\(monthRef)的\(trackRef)余韵绵长。"
                    : "少即是多，\(year) 年的 \(plays) 次温柔回味与\(artistRef)的歌声，替你守住了一方如轻雪般清透的听觉净土。"
            }

        default: // "纯粹听觉旅人"
            switch period {
            case .today:
                return v == 0
                    ? "今日共赴 \(plays) 次旋律之约，以\(trackRef)为序，愿这一刻的安静与回响长留耳畔。"
                    : "今天的声纹已悄然落墨，\(tracks) 首作品替你留住此刻心情，静待下一段清澈重逢。"
            case .month:
                return v == 0
                    ? "这一月的星光与日常，都被 \(tracks) 首旋律和\(artistRef)的歌声悄悄折进了私人黑胶手账。"
                    : "回望本月 \(days) 天有声之旅，\(trackRef)与 \(plays) 次轻柔流淌，为这一页时光写下最极简的注脚。"
            case .year:
                return v == 0
                    ? "凡所聆听，皆成序章。\(year) 年的 \(tracks) 首作品与\(monthRef)的\(trackRef)，替你收藏了四季的温度与回声。"
                    : "以极简之心听见世界，\(year) 年的 \(plays) 次驻足与\(artistRef)相伴，化作岁月长河里最清透的回响。"
            }
        }
    }

    private static func buildKnownTracksMap(
        knownTracks: [Track],
        legacyHistory: [LegacyHistoryRecord],
        favorites: [Track]
    ) -> [String: Track] {
        var map: [String: Track] = [:]
        map.reserveCapacity(knownTracks.count + legacyHistory.count + favorites.count)
        for fav in favorites {
            map[fav.id] = fav
        }
        for row in legacyHistory {
            if let prev = map[row.track.id] {
                map[row.track.id] = mergeTrackCoverAndDuration(primary: row.track, secondary: prev)
            } else {
                map[row.track.id] = row.track
            }
        }
        for track in knownTracks {
            if let prev = map[track.id] {
                map[track.id] = mergeTrackCoverAndDuration(primary: track, secondary: prev)
            } else {
                map[track.id] = track
            }
        }
        return map
    }

    private static func resolveTrackFromEvent(
        _ event: ListeningEvent,
        knownTracksById: [String: Track]
    ) -> Track {
        let eventTrack = event.toTrack()
        if let known = knownTracksById[event.trackId] {
            return mergeTrackCoverAndDuration(primary: known, secondary: eventTrack)
        }
        return eventTrack
    }

    private static func mergeTrackCoverAndDuration(primary: Track, secondary: Track) -> Track {
        let pTitle = primary.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let pArtist = primary.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let pAlbum = primary.album.trimmingCharacters(in: .whitespacesAndNewlines)
        let pCover = primary.coverUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        let sCover = secondary.coverUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bestCover = (pCover?.isEmpty == false) ? pCover : ((sCover?.isEmpty == false) ? sCover : nil)

        return Track(
            id: primary.id,
            title: pTitle.isEmpty ? secondary.title : primary.title,
            artist: pArtist.isEmpty ? secondary.artist : primary.artist,
            album: pAlbum.isEmpty ? secondary.album : primary.album,
            source: primary.source,
            songmid: primary.songmid.isEmpty ? secondary.songmid : primary.songmid,
            durationMs: primary.durationMs > 0 ? primary.durationMs : secondary.durationMs,
            coverUrl: bestCover,
            albumId: primary.albumId ?? secondary.albumId,
            albumMid: primary.albumMid ?? secondary.albumMid,
            hash: primary.hash ?? secondary.hash,
            strMediaMid: primary.strMediaMid ?? secondary.strMediaMid,
            songId: primary.songId ?? secondary.songId,
            qualities: primary.qualities.isEmpty ? secondary.qualities : primary.qualities,
            localUri: primary.localUri ?? secondary.localUri,
            cachedFilePath: primary.cachedFilePath ?? secondary.cachedFilePath,
            alternates: primary.alternates.isEmpty ? secondary.alternates : primary.alternates,
            artistNames: primary.artistNames.isEmpty ? secondary.artistNames : primary.artistNames
        )
    }

    private static func evaluateEventCompletion(
        event: ListeningEvent,
        resolvedTrack: Track
    ) -> (isCompleted: Bool, ratio: Double) {
        let effectiveDur = event.durationMs > 0 ? event.durationMs : estimateDurationMs(resolvedTrack)
        let safeMs = max(event.listenedMs, 0)
        let isCompleted = safeMs >= Int64(Double(effectiveDur) * 0.85) ||
            (effectiveDur > 0 && effectiveDur - safeMs <= 5_000 && safeMs >= effectiveDur / 2)
        let ratio = effectiveDur > 0
            ? min(max(Double(safeMs) / Double(effectiveDur), 0.0), 1.0)
            : 1.0
        return (isCompleted, ratio)
    }

    private static func computeExactTelemetry(
        filteredEvents: [ListeningEvent],
        timeZone: TimeZone
    ) -> ExactTelemetry {
        guard !filteredEvents.isEmpty else { return .empty }

        var validDayKeySet = Set<String>()
        var totalExactMs: Int64 = 0
        var weekdayExactMs: Int64 = 0

        for event in filteredEvents {
            let safeMs = max(event.listenedMs, 0)
            totalExactMs += safeMs
            if ListeningCalendarHelper.isWeekday(epochMs: event.startedAt, dayKey: event.dayKey, timeZone: timeZone) {
                weekdayExactMs += safeMs
            }
            if let validKey = ListeningCalendarHelper.normalizedValidDayKey(event.dayKey) {
                validDayKeySet.insert(validKey)
            } else if event.startedAt > 0 {
                let parts = ListeningCalendarHelper.dateParts(fromEpochMs: event.startedAt, timeZone: timeZone)
                validDayKeySet.insert(parts.dayKey)
            }
        }

        let weekdayRatio = totalExactMs > 0 ? Double(weekdayExactMs) / Double(totalExactMs) : 0.0
        let sortedByStart = filteredEvents.sorted { lhs, rhs in
            if lhs.startedAt != rhs.startedAt { return lhs.startedAt < rhs.startedAt }
            return lhs.id < rhs.id
        }

        var sessionDurations: [Int64] = []
        sessionDurations.reserveCapacity(sortedByStart.count)
        var currentSessionMs = max(sortedByStart[0].listenedMs, 0)

        for idx in 1..<sortedByStart.count {
            let prev = sortedByStart[idx - 1]
            let next = sortedByStart[idx]
            let prevEnd = prev.startedAt + max(prev.listenedMs, 0)
            let gapMs = next.startedAt - prevEnd
            let nextMs = max(next.listenedMs, 0)
            if gapMs <= sessionGapLimitMs {
                currentSessionMs += nextMs
            } else {
                sessionDurations.append(currentSessionMs)
                currentSessionMs = nextMs
            }
        }
        sessionDurations.append(currentSessionMs)

        let sessionCount = sessionDurations.count
        let sumSessionMs = sessionDurations.reduce(Int64(0), +)
        let avgSessionMs = sessionCount > 0 ? sumSessionMs / Int64(sessionCount) : 0
        let longestSessionMs = sessionDurations.max() ?? 0
        var shortCount = 0
        var mediumCount = 0
        var deepCount = 0
        for dur in sessionDurations {
            if dur < shortSessionMaxMs {
                shortCount += 1
            } else if dur < mediumSessionMaxMs {
                mediumCount += 1
            } else {
                deepCount += 1
            }
        }

        let sessions = SessionMetrics(
            sessionCount: sessionCount,
            averageSessionMs: avgSessionMs,
            longestSessionMs: longestSessionMs,
            shortSessionCount: shortCount,
            mediumSessionCount: mediumCount,
            deepSessionCount: deepCount
        )
        return ExactTelemetry(
            activeDayKeys: validDayKeySet.sorted(),
            weekdayListenRatio: weekdayRatio,
            sessions: sessions
        )
    }

    private static func buildQuarterlyMinutes(from monthlyMinutes: [Int]) -> [Int] {
        var q = [0, 0, 0, 0]
        for idx in 0..<min(monthlyMinutes.count, 12) {
            q[idx / 3] += max(monthlyMinutes[idx], 0)
        }
        return q
    }

    private static func sortTrackAccums(_ list: [TrackAccum]) -> [TrackAccum] {
        list.sorted { lhs, rhs in
            if lhs.playCount != rhs.playCount { return lhs.playCount > rhs.playCount }
            if lhs.listenedMs != rhs.listenedMs { return lhs.listenedMs > rhs.listenedMs }
            return lhs.track.title < rhs.track.title
        }
    }

    private static func estimateDurationMs(_ track: Track) -> Int64 {
        track.durationMs > 0 ? track.durationMs : defaultEstimatedTrackDurationMs
    }

    private static func msToDisplayMinutes(_ ms: Int64) -> Int {
        guard ms > 0 else { return 0 }
        return max(1, Int((ms + 30_000) / 60_000))
    }

    private static func isLateNightHour(_ hour: Int) -> Bool {
        hour >= 22 || hour <= 4
    }

    private static func resolveMonthIndex(event: ListeningEvent, currentYear: Int, timeZone: TimeZone) -> Int {
        guard event.year == currentYear else { return -1 }
        let parts = event.monthKey.split(separator: "-")
        if parts.count == 2, let m = Int(parts[1]), (1...12).contains(m) {
            return m - 1
        }
        if event.startedAt > 0 {
            let dp = ListeningCalendarHelper.dateParts(fromEpochMs: event.startedAt, timeZone: timeZone)
            if dp.year == currentYear {
                return dp.month - 1
            }
        }
        return -1
    }
}
