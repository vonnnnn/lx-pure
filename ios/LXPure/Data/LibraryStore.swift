import Combine
import Foundation
import UIKit

private struct HistoryEntry: Codable, Sendable {
    var track: Track
    var playedAt: Int64
    var playCount: Int
}

private struct ListeningLegacySnapshotEntry: Codable, Sendable {
    let track: Track
    let playCount: Int
    let playedAt: Int64
}

private struct ListeningLegacySnapshotFile: Codable, Sendable {
    let initialized: Bool
    let snapshotYear: Int
    let snapshotMonthKey: String
    let snapshotTakenAt: Int64
    let clearedByUser: Bool
    let entries: [ListeningLegacySnapshotEntry]
}

private struct TrackIdOnly: Decodable, Sendable {
    let id: String
}

private struct CachedTrackIdSetEntry: Sendable {
    let playlistId: Int64
    let ids: Set<String>
}

private struct TrackIdScanResult: Sendable {
    let matchedIds: Set<Int64>
    let recentSets: [CachedTrackIdSetEntry]
}

enum CreatePlaylistResult: Equatable, Sendable {
    case created(id: Int64, addedCount: Int, truncatedCount: Int)
    case limitReached(Int)
}

struct AddTracksResult: Equatable, Sendable {
    let addedCount: Int
    let duplicateCount: Int
    let skippedLimitCount: Int

    init(addedCount: Int, duplicateCount: Int, skippedLimitCount: Int = 0) {
        self.addedCount = addedCount
        self.duplicateCount = duplicateCount
        self.skippedLimitCount = skippedLimitCount
    }
}

@MainActor
final class LibraryStore: ObservableObject {
    nonisolated static let maxTotalPlaylists = 200
    nonisolated static let maxTracksPerPlaylist = 5_000
    nonisolated static let maxPlaylistNameLength = 60
    nonisolated static let maxCachedTrackLists = 3
    nonisolated static let maxCachedTracksTotal = 3_000
    nonisolated static let maxCachedTrackIdSets = 40
    nonisolated static let maxCachedTrackIdsTotal = 60_000

    nonisolated static func isCustomPlaylist(sourceUrl: String?) -> Bool {
        (sourceUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    nonisolated static func normalizePlaylistName(_ rawName: String) -> String {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let capped = String(trimmed.prefix(maxPlaylistNameLength)).trimmingCharacters(in: .whitespacesAndNewlines)
        return capped.isEmpty ? "未命名歌单" : capped
    }

    nonisolated static func planPlaylistTrackAdditions(
        existingTrackIds: Set<String>,
        tracksToAdd: [Track],
        maxTracksPerPlaylist: Int = LibraryStore.maxTracksPerPlaylist
    ) -> (accepted: [Track], duplicateCount: Int, skippedLimitCount: Int) {
        var seen = existingTrackIds
        var uniqueNew: [Track] = []
        var duplicateCount = 0
        for track in tracksToAdd {
            if seen.insert(track.id).inserted {
                uniqueNew.append(track)
            } else {
                duplicateCount += 1
            }
        }
        let remainingCapacity = max(maxTracksPerPlaylist - existingTrackIds.count, 0)
        if uniqueNew.count <= remainingCapacity {
            return (uniqueNew, duplicateCount, 0)
        }
        let accepted = remainingCapacity == 0 ? [] : Array(uniqueNew.prefix(remainingCapacity))
        let skippedLimit = uniqueNew.count - accepted.count
        return (accepted, duplicateCount, skippedLimit)
    }

    var customPlaylistCount: Int {
        userPlaylists.filter { Self.isCustomPlaylist(sourceUrl: $0.sourceUrl) }.count
    }

    var canCreatePlaylist: Bool {
        userPlaylists.count < Self.maxTotalPlaylists
    }

    var cachedTrackListCount: Int {
        playlistTracksCache.count
    }

    var cachedTrackTotalCount: Int {
        playlistTracksCache.values.reduce(0) { $0 + $1.count }
    }

    var cachedTrackIdSetCount: Int {
        playlistTrackIdsCache.count
    }

    var cachedTrackIdsTotalCount: Int {
        playlistTrackIdsCache.values.reduce(0) { $0 + $1.count }
    }

    @Published private(set) var favorites: [Track] = []
    @Published private(set) var favoriteIds: Set<String> = []
    @Published private(set) var recentHistory: [Track] = []
    @Published private(set) var searchHistory: [String] = []
    @Published private(set) var userPlaylists: [UserPlaylist] = []
    @Published private(set) var downloads: [DownloadRecord] = []
    @Published private(set) var playlistTracksVersion: Int = 0
    @Published private(set) var listeningEventsVersion: Int = 0

    var listeningEventCount: Int {
        var total = 0
        for year in knownListeningEventYears {
            total += ensureShardLoadedSync(year: year).count
        }
        return total
    }

    /// Read-only inspection helper exposing which yearly shards are currently decoded in memory.
    var loadedListeningEventShardYears: Set<Int> {
        Set(listeningEventsByYear.keys)
    }

    private var historyEntries: [HistoryEntry] = []
    private var listeningEventsByYear: [Int: [ListeningEvent]] = [:]
    private var knownListeningEventYears: Set<Int> = []
    private var unloadedShardCountUpperBound: [Int: Int] = [:]
    private var listeningStorageGeneration: Int = 0
    private var legacySnapshot = ListeningLegacySnapshotFile(
        initialized: false,
        snapshotYear: 1970,
        snapshotMonthKey: "1970-01",
        snapshotTakenAt: 0,
        clearedByUser: false,
        entries: []
    )
    private var playlistTracksCache: [Int64: [Track]] = [:]
    private var playlistTracksCacheOrder: [Int64] = []
    private var playlistTrackIdsCache: [Int64: Set<String>] = [:]
    private var playlistTrackIdsCacheOrder: [Int64] = []
    private var savedUserApis: [UserApiSource] = []
    private var memoryWarningCancellable: AnyCancellable?

    private let baseDir: URL
    private let ioQueue = DispatchQueue(label: "com.lxpure.library.io", qos: .utility)

    init(
        baseDirectory: URL? = nil,
        snapshotNowEpochMs: Int64? = nil,
        snapshotTimeZone: TimeZone = .current
    ) {
        if let baseDirectory {
            self.baseDir = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.baseDir = appSupport.appendingPathComponent("LXPure", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        loadAllSync(snapshotNowEpochMs: snapshotNowEpochMs, snapshotTimeZone: snapshotTimeZone)

        memoryWarningCancellable = NotificationCenter.default
            .publisher(for: UIApplication.didReceiveMemoryWarningNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.evictTrackCaches()
            }
    }

    func evictTrackCaches() {
        playlistTracksCache.removeAll(keepingCapacity: false)
        playlistTracksCacheOrder.removeAll(keepingCapacity: false)
        playlistTrackIdsCache.removeAll(keepingCapacity: false)
        playlistTrackIdsCacheOrder.removeAll(keepingCapacity: false)
    }

    func flushPendingWrites() {
        ioQueue.sync {}
    }

    nonisolated func flushPendingWritesAsync(_ completion: @escaping @Sendable () -> Void) {
        ioQueue.async {
            completion()
        }
    }

    private func fileURL(_ name: String) -> URL {
        baseDir.appendingPathComponent(name)
    }

    private func loadAllSync(snapshotNowEpochMs: Int64?, snapshotTimeZone: TimeZone) {
        favorites = readJson("favorites.json") ?? []
        favoriteIds = Set(favorites.map(\.id))

        historyEntries = readJson("history.json") ?? []
        recentHistory = historyEntries.sorted { $0.playedAt > $1.playedAt }.map(\.track)

        searchHistory = readJson("search_history.json") ?? []
        userPlaylists = readJson("playlists.json") ?? []
        downloads = (readJson("downloads.json") ?? []).sorted { $0.updatedAt > $1.updatedAt }
        savedUserApis = (readJson("user_apis.json") ?? []).sorted { $0.priority < $1.priority }

        knownListeningEventYears = scanListeningEventYearsOnDisk()
        migrateMonolithicListeningEventsIfNeeded()
        loadOrFreezeLegacySnapshot(nowEpochMs: snapshotNowEpochMs, timeZone: snapshotTimeZone)
    }

    private func readJson<T: Decodable>(_ filename: String) -> T? {
        ioQueue.sync {}
        let url = fileURL(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func writeJson<T: Encodable & Sendable>(_ value: T, to filename: String) {
        let url = fileURL(filename)
        ioQueue.async {
            guard let data = try? JSONEncoder().encode(value) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    @discardableResult
    private func writeJsonSync<T: Encodable>(_ value: T, to filename: String) -> Bool {
        let url = fileURL(filename)
        guard let data = try? JSONEncoder().encode(value) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private nonisolated static func listeningEventsFilename(forYear year: Int) -> String {
        "listening_events_\(year).json"
    }

    private nonisolated static func parseListeningEventsShardYear(from filename: String) -> Int? {
        let prefix = "listening_events_"
        let suffix = ".json"
        guard filename.hasPrefix(prefix), filename.hasSuffix(suffix) else { return nil }
        let start = filename.index(filename.startIndex, offsetBy: prefix.count)
        let end = filename.index(filename.endIndex, offsetBy: -suffix.count)
        let yearPart = filename[start..<end]
        guard yearPart.count == 4,
              yearPart.allSatisfy({ $0.isASCII && $0.isNumber }),
              let year = Int(yearPart) else {
            return nil
        }
        return year
    }

    private func scanListeningEventYearsOnDisk() -> Set<Int> {
        guard let filenames = try? FileManager.default.contentsOfDirectory(atPath: baseDir.path) else {
            return []
        }
        var years = Set<Int>()
        for name in filenames {
            if let year = Self.parseListeningEventsShardYear(from: name) {
                years.insert(year)
            }
        }
        return years
    }

    private static func mergeEventsDedupById(
        existing: [ListeningEvent],
        incoming: [ListeningEvent]
    ) -> [ListeningEvent] {
        var merged = existing
        var indexById: [String: Int] = [:]
        indexById.reserveCapacity(existing.count + incoming.count)
        for (idx, event) in merged.enumerated() {
            indexById[event.id] = idx
        }
        for event in incoming {
            if let existingIdx = indexById[event.id] {
                if event.listenedMs > merged[existingIdx].listenedMs {
                    merged[existingIdx] = event
                }
            } else {
                indexById[event.id] = merged.count
                merged.append(event)
            }
        }
        return merged
    }

    private func migrateMonolithicListeningEventsIfNeeded() {
        let legacyURL = fileURL("listening_events.json")
        guard FileManager.default.fileExists(atPath: legacyURL.path) else { return }
        guard let data = try? Data(contentsOf: legacyURL),
              let legacyEvents = try? JSONDecoder().decode([ListeningEvent].self, from: data) else {
            return
        }

        let grouped = Dictionary(grouping: legacyEvents, by: \.year)
        var allWritesSucceeded = true
        for (year, incoming) in grouped {
            let shardFilename = Self.listeningEventsFilename(forYear: year)
            let shardURL = fileURL(shardFilename)
            let existing: [ListeningEvent] = autoreleasepool {
                guard let existingData = try? Data(contentsOf: shardURL),
                      let parsed = try? JSONDecoder().decode([ListeningEvent].self, from: existingData) else {
                    return []
                }
                return parsed
            }
            let merged = Self.mergeEventsDedupById(existing: existing, incoming: incoming)
            if writeJsonSync(merged, to: shardFilename) {
                knownListeningEventYears.insert(year)
                unloadedShardCountUpperBound.removeValue(forKey: year)
            } else {
                allWritesSucceeded = false
            }
        }

        if allWritesSucceeded {
            try? FileManager.default.removeItem(at: legacyURL)
        }
    }

    private func loadOrFreezeLegacySnapshot(nowEpochMs: Int64?, timeZone: TimeZone) {
        let snapshotFilename = "listening_legacy_snapshot.json"
        if let saved: ListeningLegacySnapshotFile = readJson(snapshotFilename), saved.initialized {
            legacySnapshot = saved
            return
        }

        let effectiveNowMs = nowEpochMs ?? Int64(Date().timeIntervalSince1970 * 1000)
        let nowParts = ListeningCalendarHelper.dateParts(fromEpochMs: effectiveNowMs, timeZone: timeZone)

        var entries: [ListeningLegacySnapshotEntry] = []
        if !historyEntries.isEmpty {
            var existingCountsByTrack: [String: Int] = [:]
            if !knownListeningEventYears.isEmpty {
                let decoder = JSONDecoder()
                for year in knownListeningEventYears {
                    autoreleasepool {
                        let url = fileURL(Self.listeningEventsFilename(forYear: year))
                        guard let data = try? Data(contentsOf: url),
                              let events = try? decoder.decode([ListeningEvent].self, from: data) else {
                            return
                        }
                        for event in events {
                            existingCountsByTrack[event.trackId, default: 0] += 1
                        }
                    }
                }
            }

            entries.reserveCapacity(historyEntries.count)
            for entry in historyEntries {
                let remaining = max(0, entry.playCount - (existingCountsByTrack[entry.track.id] ?? 0))
                if remaining > 0 {
                    entries.append(
                        ListeningLegacySnapshotEntry(
                            track: entry.track,
                            playCount: remaining,
                            playedAt: entry.playedAt
                        )
                    )
                }
            }
        }

        legacySnapshot = ListeningLegacySnapshotFile(
            initialized: true,
            snapshotYear: nowParts.year,
            snapshotMonthKey: nowParts.monthKey,
            snapshotTakenAt: effectiveNowMs,
            clearedByUser: false,
            entries: entries
        )
        writeJsonSync(legacySnapshot, to: snapshotFilename)
    }

    // MARK: - Favorites

    @discardableResult
    func toggleFavorite(_ track: Track) -> Bool {
        if favoriteIds.contains(track.id) {
            favorites.removeAll { $0.id == track.id }
            favoriteIds.remove(track.id)
            writeJson(favorites, to: "favorites.json")
            return false
        } else {
            favorites.insert(track, at: 0)
            favoriteIds.insert(track.id)
            writeJson(favorites, to: "favorites.json")
            return true
        }
    }

    // MARK: - History

    func recordPlay(_ track: Track) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        if let idx = historyEntries.firstIndex(where: { $0.track.id == track.id }) {
            let oldCount = historyEntries[idx].playCount
            historyEntries.remove(at: idx)
            historyEntries.insert(HistoryEntry(track: track, playedAt: now, playCount: oldCount + 1), at: 0)
        } else {
            historyEntries.insert(HistoryEntry(track: track, playedAt: now, playCount: 1), at: 0)
        }
        if historyEntries.count > 200 {
            historyEntries = Array(historyEntries.prefix(200))
        }
        recentHistory = historyEntries.map(\.track)
        writeJson(historyEntries, to: "history.json")
    }

    func clearHistory() {
        historyEntries = []
        recentHistory = []
        writeJson(historyEntries, to: "history.json")
    }

    // MARK: - Search History

    func saveSearchQuery(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        searchHistory.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        searchHistory.insert(trimmed, at: 0)
        if searchHistory.count > 20 {
            searchHistory = Array(searchHistory.prefix(20))
        }
        writeJson(searchHistory, to: "search_history.json")
    }

    func deleteSearchQuery(_ query: String) {
        searchHistory.removeAll { $0 == query }
        writeJson(searchHistory, to: "search_history.json")
    }

    func clearSearchHistory() {
        searchHistory = []
        writeJson(searchHistory, to: "search_history.json")
    }

    // MARK: - User Playlists

    @discardableResult
    func createPlaylist(
        name: String,
        description: String = "",
        coverUrl: String? = nil,
        sourceUrl: String? = nil,
        tracks: [Track] = []
    ) -> CreatePlaylistResult {
        if userPlaylists.count >= Self.maxTotalPlaylists {
            return .limitReached(Self.maxTotalPlaylists)
        }
        let planned = Self.planPlaylistTrackAdditions(existingTrackIds: [], tracksToAdd: tracks)
        let acceptedTracks = planned.accepted
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let nextId = max((userPlaylists.map(\.id).max() ?? 0) + 1, now)
        let explicitCover = coverUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedCover = (explicitCover?.isEmpty == false)
            ? explicitCover
            : acceptedTracks.first(where: { !($0.coverUrl?.isEmpty ?? true) })?.coverUrl
        let trimmedSource = sourceUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        let playlist = UserPlaylist(
            id: nextId,
            name: Self.normalizePlaylistName(name),
            coverUrl: resolvedCover,
            description: description,
            sourceUrl: (trimmedSource?.isEmpty == false) ? trimmedSource : nil,
            trackCount: acceptedTracks.count,
            createdAt: now
        )
        userPlaylists.insert(playlist, at: 0)
        cachePlaylistTracks(acceptedTracks, for: nextId)
        playlistTracksVersion &+= 1
        // Write track payload BEFORE index so an abrupt suspension never leaves an empty playlist with stale trackCount
        writeJson(acceptedTracks, to: "playlist_\(nextId).json")
        writeJson(userPlaylists, to: "playlists.json")
        return .created(id: nextId, addedCount: acceptedTracks.count, truncatedCount: planned.skippedLimitCount)
    }

    func cachedTracksIfLoaded(forPlaylistId playlistId: Int64) -> [Track]? {
        guard userPlaylists.contains(where: { $0.id == playlistId }) else { return [] }
        return playlistTracksCache[playlistId]
    }

    func loadTracksAsync(forPlaylistId playlistId: Int64) async -> [Track] {
        guard userPlaylists.contains(where: { $0.id == playlistId }) else { return [] }
        if let cached = playlistTracksCache[playlistId] {
            touchTrackCacheOrder(playlistId)
            return cached
        }
        let url = fileURL("playlist_\(playlistId).json")
        let queue = ioQueue
        let loaded: [Track] = await withCheckedContinuation { cont in
            queue.async {
                let decoded: [Track]
                if let data = try? Data(contentsOf: url),
                   let parsed = try? JSONDecoder().decode([Track].self, from: data) {
                    decoded = parsed
                } else {
                    decoded = []
                }
                cont.resume(returning: decoded)
            }
        }
        guard let plIndex = userPlaylists.firstIndex(where: { $0.id == playlistId }) else {
            return []
        }
        // If a concurrent addTracks/removeTrack updated the cache while reading disk, prefer the newer cache
        if let fresh = playlistTracksCache[playlistId] {
            return fresh
        }
        cachePlaylistTracks(loaded, for: playlistId)
        if userPlaylists[plIndex].trackCount != loaded.count {
            userPlaylists[plIndex].trackCount = loaded.count
            writeJson(userPlaylists, to: "playlists.json")
        }
        return loaded
    }

    func tracks(forPlaylistId playlistId: Int64) -> [Track] {
        guard let plIndex = userPlaylists.firstIndex(where: { $0.id == playlistId }) else {
            return []
        }
        if let cached = playlistTracksCache[playlistId] {
            touchTrackCacheOrder(playlistId)
            return cached
        }
        let loaded: [Track] = readJson("playlist_\(playlistId).json") ?? []
        cachePlaylistTracks(loaded, for: playlistId)
        if userPlaylists[plIndex].trackCount != loaded.count {
            let expectedCount = loaded.count
            Task { @MainActor [weak self] in
                guard let self,
                      let liveIdx = self.userPlaylists.firstIndex(where: { $0.id == playlistId }),
                      self.userPlaylists[liveIdx].trackCount != expectedCount else {
                    return
                }
                self.userPlaylists[liveIdx].trackCount = expectedCount
                self.writeJson(self.userPlaylists, to: "playlists.json")
            }
        }
        return loaded
    }

    func cachedPlaylistIdsContainingIfLoaded(trackId: String) -> Set<Int64> {
        var result = Set<Int64>()
        for pl in userPlaylists {
            if let cachedIds = playlistTrackIdsCache[pl.id] {
                if cachedIds.contains(trackId) { result.insert(pl.id) }
            } else if let cachedTracks = playlistTracksCache[pl.id] {
                if cachedTracks.contains(where: { $0.id == trackId }) { result.insert(pl.id) }
            }
        }
        return result
    }

    func playlistIdsContainingAsync(trackId: String) async -> Set<Int64> {
        let playlistIds = userPlaylists.map(\.id)
        var missing: [(Int64, URL)] = []
        var result = Set<Int64>()
        for plId in playlistIds {
            if let cachedIds = playlistTrackIdsCache[plId] {
                touchTrackIdSetOrder(plId)
                if cachedIds.contains(trackId) { result.insert(plId) }
            } else if let cachedTracks = playlistTracksCache[plId] {
                let ids = Set(cachedTracks.map(\.id))
                cacheTrackIdSet(ids, for: plId)
                if ids.contains(trackId) { result.insert(plId) }
            } else {
                missing.append((plId, fileURL("playlist_\(plId).json")))
            }
        }
        if missing.isEmpty { return result }

        let pendingReads = missing
        let targetTrackId = trackId
        let maxSets = Self.maxCachedTrackIdSets
        let maxIdsTotal = Self.maxCachedTrackIdsTotal
        let queue = ioQueue
        let scanResult: TrackIdScanResult = await withCheckedContinuation { cont in
            queue.async {
                var matchedIds = Set<Int64>()
                var recentSets: [CachedTrackIdSetEntry] = []
                var recentIdsTotal = 0
                let decoder = JSONDecoder()
                for (plId, url) in pendingReads {
                    let ids: Set<String> = autoreleasepool {
                        guard let data = try? Data(contentsOf: url),
                              let minimal = try? decoder.decode([TrackIdOnly].self, from: data) else {
                            return []
                        }
                        return Set(minimal.map(\.id))
                    }
                    if ids.contains(targetTrackId) {
                        matchedIds.insert(plId)
                    }
                    recentSets.append(CachedTrackIdSetEntry(playlistId: plId, ids: ids))
                    recentIdsTotal += ids.count
                    while recentSets.count > 1 && (recentSets.count > maxSets || recentIdsTotal > maxIdsTotal) {
                        let evicted = recentSets.removeFirst()
                        recentIdsTotal -= evicted.ids.count
                    }
                }
                cont.resume(returning: TrackIdScanResult(matchedIds: matchedIds, recentSets: recentSets))
            }
        }
        let livePlaylistIds = Set(userPlaylists.map(\.id))
        result.formIntersection(livePlaylistIds)
        for (plId, _) in pendingReads {
            guard livePlaylistIds.contains(plId) else { continue }
            if let liveIds = playlistTrackIdsCache[plId] {
                touchTrackIdSetOrder(plId)
                if liveIds.contains(trackId) {
                    result.insert(plId)
                }
            } else if let liveTracks = playlistTracksCache[plId] {
                let ids = Set(liveTracks.map(\.id))
                cacheTrackIdSet(ids, for: plId)
                if ids.contains(trackId) {
                    result.insert(plId)
                }
            } else if scanResult.matchedIds.contains(plId) {
                result.insert(plId)
            }
        }
        for entry in scanResult.recentSets {
            guard livePlaylistIds.contains(entry.playlistId),
                  playlistTrackIdsCache[entry.playlistId] == nil else { continue }
            cacheTrackIdSet(entry.ids, for: entry.playlistId)
        }
        return result
    }

    func playlistIdsContaining(trackId: String) -> Set<Int64> {
        var result = Set<Int64>()
        for pl in userPlaylists {
            if let cachedIds = playlistTrackIdsCache[pl.id] {
                touchTrackIdSetOrder(pl.id)
                if cachedIds.contains(trackId) { result.insert(pl.id) }
                continue
            }
            if let cachedTracks = playlistTracksCache[pl.id] {
                let ids = Set(cachedTracks.map(\.id))
                cacheTrackIdSet(ids, for: pl.id)
                if ids.contains(trackId) { result.insert(pl.id) }
                continue
            }
            let ids: Set<String> = autoreleasepool {
                let minimal: [TrackIdOnly] = readJson("playlist_\(pl.id).json") ?? []
                return Set(minimal.map(\.id))
            }
            if ids.contains(trackId) { result.insert(pl.id) }
            cacheTrackIdSet(ids, for: pl.id)
        }
        return result
    }

    /// Adds unique tracks to a playlist up to `maxTracksPerPlaylist`.
    /// When `prepend` is true (default for manually adding songs from the player or track menu),
    /// newly added tracks appear at the very top of the playlist (#1).
    @discardableResult
    func addTracks(
        _ tracksToAdd: [Track],
        toPlaylistId playlistId: Int64,
        prepend: Bool = true
    ) -> AddTracksResult {
        guard let idx = userPlaylists.firstIndex(where: { $0.id == playlistId }) else {
            return AddTracksResult(addedCount: 0, duplicateCount: 0, skippedLimitCount: 0)
        }
        var existing = tracks(forPlaylistId: playlistId)
        let existingIds = Set(existing.map(\.id))
        let planned = Self.planPlaylistTrackAdditions(
            existingTrackIds: existingIds,
            tracksToAdd: tracksToAdd
        )
        let addedTracks = planned.accepted
        if !addedTracks.isEmpty {
            if prepend {
                existing.insert(contentsOf: addedTracks, at: 0)
            } else {
                existing.append(contentsOf: addedTracks)
            }
            cachePlaylistTracks(existing, for: playlistId)
            playlistTracksVersion &+= 1
            writeJson(existing, to: "playlist_\(playlistId).json")

            userPlaylists[idx].trackCount = existing.count
            if (userPlaylists[idx].coverUrl ?? "").isEmpty,
               let cover = addedTracks.first(where: { !($0.coverUrl?.isEmpty ?? true) })?.coverUrl {
                userPlaylists[idx].coverUrl = cover
            }
            writeJson(userPlaylists, to: "playlists.json")
        }
        return AddTracksResult(
            addedCount: addedTracks.count,
            duplicateCount: planned.duplicateCount,
            skippedLimitCount: planned.skippedLimitCount
        )
    }

    func removeTrack(trackId: String, fromPlaylistId playlistId: Int64) {
        guard let idx = userPlaylists.firstIndex(where: { $0.id == playlistId }) else { return }
        var existing = tracks(forPlaylistId: playlistId)
        let beforeCount = existing.count
        existing.removeAll { $0.id == trackId }
        guard existing.count != beforeCount else { return }
        cachePlaylistTracks(existing, for: playlistId)
        playlistTracksVersion &+= 1
        writeJson(existing, to: "playlist_\(playlistId).json")

        userPlaylists[idx].trackCount = existing.count
        writeJson(userPlaylists, to: "playlists.json")
    }

    func deletePlaylist(id playlistId: Int64) {
        userPlaylists.removeAll { $0.id == playlistId }
        playlistTracksCache.removeValue(forKey: playlistId)
        playlistTracksCacheOrder.removeAll { $0 == playlistId }
        playlistTrackIdsCache.removeValue(forKey: playlistId)
        playlistTrackIdsCacheOrder.removeAll { $0 == playlistId }
        playlistTracksVersion &+= 1
        writeJson(userPlaylists, to: "playlists.json")
        let url = fileURL("playlist_\(playlistId).json")
        ioQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func cachePlaylistTracks(_ tracks: [Track], for playlistId: Int64) {
        playlistTracksCache[playlistId] = tracks
        touchTrackCacheOrder(playlistId)
        enforceTrackCacheLimits()
        cacheTrackIdSet(Set(tracks.map(\.id)), for: playlistId)
    }

    private func touchTrackCacheOrder(_ playlistId: Int64) {
        if playlistTracksCacheOrder.last == playlistId { return }
        playlistTracksCacheOrder.removeAll { $0 == playlistId }
        playlistTracksCacheOrder.append(playlistId)
    }

    private func enforceTrackCacheLimits() {
        var totalTracks = playlistTracksCache.values.reduce(0) { $0 + $1.count }
        while playlistTracksCacheOrder.count > 1 &&
            (playlistTracksCache.count > Self.maxCachedTrackLists || totalTracks > Self.maxCachedTracksTotal) {
            let oldestId = playlistTracksCacheOrder.removeFirst()
            if let evicted = playlistTracksCache.removeValue(forKey: oldestId) {
                totalTracks -= evicted.count
            }
        }
    }

    private func cacheTrackIdSet(_ ids: Set<String>, for playlistId: Int64) {
        playlistTrackIdsCache[playlistId] = ids
        touchTrackIdSetOrder(playlistId)
        enforceTrackIdSetCacheLimits()
    }

    private func touchTrackIdSetOrder(_ playlistId: Int64) {
        if playlistTrackIdsCacheOrder.last == playlistId { return }
        playlistTrackIdsCacheOrder.removeAll { $0 == playlistId }
        playlistTrackIdsCacheOrder.append(playlistId)
    }

    private func enforceTrackIdSetCacheLimits() {
        var totalIds = playlistTrackIdsCache.values.reduce(0) { $0 + $1.count }
        while playlistTrackIdsCacheOrder.count > 1 &&
            (playlistTrackIdsCache.count > Self.maxCachedTrackIdSets || totalIds > Self.maxCachedTrackIdsTotal) {
            let oldestId = playlistTrackIdsCacheOrder.removeFirst()
            if let evicted = playlistTrackIdsCache.removeValue(forKey: oldestId) {
                totalIds -= evicted.count
            }
        }
    }

    // MARK: - Downloads

    func upsertDownload(_ record: DownloadRecord, persist: Bool = true, reorder: Bool = true) {
        if let idx = downloads.firstIndex(where: { $0.trackId == record.trackId }) {
            downloads[idx] = record
        } else {
            downloads.insert(record, at: 0)
        }
        if reorder {
            downloads.sort { $0.updatedAt > $1.updatedAt }
        }
        if persist {
            writeJson(downloads, to: "downloads.json")
        }
    }

    /// Marks persisted `.queued` / `.downloading` rows as `.failed` after an abrupt app kill
    /// and returns any orphaned partial paths for cleanup.
    func reconcileInterruptedDownloads() -> [String] {
        var orphanedPaths: [String] = []
        var changed = false
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        for idx in downloads.indices {
            if downloads[idx].status == .queued || downloads[idx].status == .downloading {
                if let path = downloads[idx].filePath, !path.isEmpty {
                    orphanedPaths.append(path)
                }
                downloads[idx].status = .failed
                downloads[idx].progress = 0
                downloads[idx].filePath = nil
                downloads[idx].totalBytes = 0
                downloads[idx].errorMessage = "下载已中断，请重试"
                downloads[idx].updatedAt = now
                changed = true
            }
        }
        if changed {
            writeJson(downloads, to: "downloads.json")
        }
        return orphanedPaths
    }

    func downloadRecord(for trackId: String) -> DownloadRecord? {
        downloads.first { $0.trackId == trackId }
    }

    func deleteDownloadRecord(trackId: String) {
        downloads.removeAll { $0.trackId == trackId }
        writeJson(downloads, to: "downloads.json")
    }

    // MARK: - Custom User API Sources

    func loadSavedUserApis() -> [UserApiSource] {
        savedUserApis.sorted { $0.priority < $1.priority }
    }

    func saveUserApis(_ list: [UserApiSource]) {
        savedUserApis = list.sorted { $0.priority < $1.priority }
        writeJson(savedUserApis, to: "user_apis.json")
    }

    // MARK: - Listening Ledger & Report

    private func ensureShardLoadedSync(year: Int) -> [ListeningEvent] {
        if let cached = listeningEventsByYear[year] {
            return cached
        }
        guard knownListeningEventYears.contains(year) else {
            return []
        }
        let loaded: [ListeningEvent] = readJson(Self.listeningEventsFilename(forYear: year)) ?? []
        listeningEventsByYear[year] = loaded
        unloadedShardCountUpperBound.removeValue(forKey: year)
        return loaded
    }

    private func upperBoundEventCount(forUnloadedYear year: Int) -> Int {
        if let cached = unloadedShardCountUpperBound[year] {
            return cached
        }
        let url = fileURL(Self.listeningEventsFilename(forYear: year))
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        // Even a minimal ListeningEvent JSON object exceeds 165 bytes; dividing by 150 guarantees a safe upper bound.
        let estimate = fileSize > 0 ? Int((fileSize + 149) / 150) : 0
        unloadedShardCountUpperBound[year] = estimate
        return estimate
    }

    func recordListeningEvent(_ event: ListeningEvent, notifyVersion: Bool = true) {
        var yearEvents = ensureShardLoadedSync(year: event.year)
        let isInsert: Bool
        if let idx = yearEvents.lastIndex(where: { $0.id == event.id }) {
            yearEvents[idx] = event
            isInsert = false
        } else {
            yearEvents.append(event)
            isInsert = true
        }
        listeningEventsByYear[event.year] = yearEvents
        knownListeningEventYears.insert(event.year)
        unloadedShardCountUpperBound.removeValue(forKey: event.year)
        listeningStorageGeneration &+= 1

        var dirtyYears: Set<Int> = [event.year]
        var deletedYears: Set<Int> = []

        if isInsert {
            var estimatedTotal = 0
            for y in knownListeningEventYears {
                if let loaded = listeningEventsByYear[y] {
                    estimatedTotal += loaded.count
                } else {
                    estimatedTotal += upperBoundEventCount(forUnloadedYear: y)
                }
            }
            if estimatedTotal > ListeningSessionTracker.maxStoredEvents {
                let sortedYears = knownListeningEventYears.sorted()
                var exactTotal = 0
                for y in sortedYears {
                    exactTotal += ensureShardLoadedSync(year: y).count
                }
                var excess = exactTotal - ListeningSessionTracker.maxStoredEvents
                if excess > 0 {
                    for y in sortedYears {
                        guard excess > 0 else { break }
                        var list = listeningEventsByYear[y] ?? []
                        if list.count <= excess {
                            excess -= list.count
                            listeningEventsByYear.removeValue(forKey: y)
                            knownListeningEventYears.remove(y)
                            unloadedShardCountUpperBound.removeValue(forKey: y)
                            dirtyYears.remove(y)
                            deletedYears.insert(y)
                        } else {
                            list.removeFirst(excess)
                            excess = 0
                            listeningEventsByYear[y] = list
                            dirtyYears.insert(y)
                        }
                    }
                }
            }
        }

        if notifyVersion {
            listeningEventsVersion &+= 1
        }

        for y in dirtyYears {
            if let list = listeningEventsByYear[y] {
                writeJson(list, to: Self.listeningEventsFilename(forYear: y))
            }
        }
        for y in deletedYears {
            let url = fileURL(Self.listeningEventsFilename(forYear: y))
            ioQueue.async {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    func clearListeningData(
        nowEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        timeZone: TimeZone = .current
    ) {
        let nowParts = ListeningCalendarHelper.dateParts(fromEpochMs: nowEpochMs, timeZone: timeZone)
        let yearsToDelete = knownListeningEventYears.union(listeningEventsByYear.keys)

        listeningEventsByYear.removeAll(keepingCapacity: false)
        knownListeningEventYears.removeAll(keepingCapacity: false)
        unloadedShardCountUpperBound.removeAll(keepingCapacity: false)
        listeningStorageGeneration &+= 1

        let clearedSnapshot = ListeningLegacySnapshotFile(
            initialized: true,
            snapshotYear: nowParts.year,
            snapshotMonthKey: nowParts.monthKey,
            snapshotTakenAt: nowEpochMs,
            clearedByUser: true,
            entries: []
        )
        legacySnapshot = clearedSnapshot

        var urlsToDelete = yearsToDelete.map { fileURL(Self.listeningEventsFilename(forYear: $0)) }
        urlsToDelete.append(fileURL("listening_events.json"))
        let dirURL = baseDir
        let snapshotURL = fileURL("listening_legacy_snapshot.json")
        ioQueue.async {
            let fm = FileManager.default
            for url in urlsToDelete {
                try? fm.removeItem(at: url)
            }
            if let filenames = try? fm.contentsOfDirectory(atPath: dirURL.path) {
                for name in filenames where LibraryStore.parseListeningEventsShardYear(from: name) != nil {
                    try? fm.removeItem(at: dirURL.appendingPathComponent(name))
                }
            }
            if let data = try? JSONEncoder().encode(clearedSnapshot) {
                try? data.write(to: snapshotURL, options: .atomic)
            }
        }

        listeningEventsVersion &+= 1
    }

    func loadListeningReport(
        period: ListeningReportPeriod,
        nowEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        timeZone: TimeZone = .current
    ) -> ListeningReport {
        let targetYear = ListeningCalendarHelper.dateParts(fromEpochMs: nowEpochMs, timeZone: timeZone).year
        let yearEvents = ensureShardLoadedSync(year: targetYear)
        let legacyRecords = legacySnapshot.entries.map {
            LegacyHistoryRecord(track: $0.track, playCount: $0.playCount, playedAt: $0.playedAt)
        }
        let knownTracks = historyEntries.map(\.track)
        let totalPlaylistTracks = userPlaylists.reduce(0) { $0 + max($1.trackCount, 0) }
        let completedDownloadsCount = downloads.filter { $0.status == .completed }.count
        return ListeningReportBuilder.build(
            period: period,
            events: yearEvents,
            legacyHistory: legacyRecords,
            favorites: favorites,
            playlistsCount: userPlaylists.count,
            totalPlaylistTracksCount: totalPlaylistTracks,
            downloadsCount: completedDownloadsCount,
            nowEpochMs: nowEpochMs,
            timeZone: timeZone,
            legacySnapshotYear: legacySnapshot.initialized ? legacySnapshot.snapshotYear : nil,
            legacySnapshotMonthKey: legacySnapshot.initialized ? legacySnapshot.snapshotMonthKey : nil,
            knownTracks: knownTracks,
            allowColdStartFavorites: !legacySnapshot.clearedByUser
        )
    }

    func loadListeningReportAsync(
        period: ListeningReportPeriod,
        nowEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        timeZone: TimeZone = .current
    ) async -> ListeningReport {
        let targetYear = ListeningCalendarHelper.dateParts(fromEpochMs: nowEpochMs, timeZone: timeZone).year
        let eventsSnapshot: [ListeningEvent]
        if let cached = listeningEventsByYear[targetYear] {
            eventsSnapshot = cached
        } else if !knownListeningEventYears.contains(targetYear) {
            eventsSnapshot = []
        } else {
            let shardURL = fileURL(Self.listeningEventsFilename(forYear: targetYear))
            let queue = ioQueue
            let generationBeforeDecode = listeningStorageGeneration
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                queue.async {
                    cont.resume()
                }
            }
            let decoded: [ListeningEvent] = await Task.detached(priority: .userInitiated) { () -> [ListeningEvent] in
                guard let data = try? Data(contentsOf: shardURL),
                      let parsed = try? JSONDecoder().decode([ListeningEvent].self, from: data) else {
                    return []
                }
                return parsed
            }.value

            if listeningStorageGeneration != generationBeforeDecode {
                if let liveCached = listeningEventsByYear[targetYear] {
                    eventsSnapshot = liveCached
                } else if knownListeningEventYears.contains(targetYear) {
                    eventsSnapshot = ensureShardLoadedSync(year: targetYear)
                } else {
                    eventsSnapshot = []
                }
            } else if let liveCached = listeningEventsByYear[targetYear] {
                eventsSnapshot = liveCached
            } else {
                listeningEventsByYear[targetYear] = decoded
                unloadedShardCountUpperBound.removeValue(forKey: targetYear)
                eventsSnapshot = decoded
            }
        }

        let legacyRecords = legacySnapshot.entries.map {
            LegacyHistoryRecord(track: $0.track, playCount: $0.playCount, playedAt: $0.playedAt)
        }
        let snapshotYear: Int? = legacySnapshot.initialized ? legacySnapshot.snapshotYear : nil
        let snapshotMonthKey: String? = legacySnapshot.initialized ? legacySnapshot.snapshotMonthKey : nil
        let allowColdStartFavorites = !legacySnapshot.clearedByUser
        let knownTracks = historyEntries.map(\.track)
        let favoritesSnapshot = favorites
        let playlistsCount = userPlaylists.count
        let totalPlaylistTracks = userPlaylists.reduce(0) { $0 + max($1.trackCount, 0) }
        let completedDownloadsCount = downloads.filter { $0.status == .completed }.count

        return await Task.detached(priority: .userInitiated) {
            ListeningReportBuilder.build(
                period: period,
                events: eventsSnapshot,
                legacyHistory: legacyRecords,
                favorites: favoritesSnapshot,
                playlistsCount: playlistsCount,
                totalPlaylistTracksCount: totalPlaylistTracks,
                downloadsCount: completedDownloadsCount,
                nowEpochMs: nowEpochMs,
                timeZone: timeZone,
                legacySnapshotYear: snapshotYear,
                legacySnapshotMonthKey: snapshotMonthKey,
                knownTracks: knownTracks,
                allowColdStartFavorites: allowColdStartFavorites
            )
        }.value
    }
}
