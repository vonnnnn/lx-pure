import Foundation
import XCTest
@testable import LXPure

private final class OfflineStubURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}

final class PlaylistTrackSearchAndQueueTests: XCTestCase {
    private var tempDirs: [URL] = []
    private var userDefaultsSuites: [String] = []

    override func tearDown() {
        for suite in userDefaultsSuites {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        userDefaultsSuites.removeAll()
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func makeTestPlayer() async throws -> PlayerController {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LXPurePlaylistSearchTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        tempDirs.append(tempDir)

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [OfflineStubURLProtocol.self]
        cfg.timeoutIntervalForRequest = 2
        cfg.timeoutIntervalForResource = 4
        let session = URLSession(configuration: cfg)

        let suiteName = "com.lxpure.playlistsearch.tests.\(UUID().uuidString)"
        userDefaultsSuites.append(suiteName)
        let defaults = UserDefaults(suiteName: suiteName)!

        let advisor = NetworkQualityAdvisor(
            startMonitoring: false,
            initialConnected: false,
            initialMetered: false
        )
        let settingsStore = await MainActor.run { SettingsStore(defaults: defaults) }
        let libraryStore = await MainActor.run {
            LibraryStore(baseDirectory: tempDir.appendingPathComponent("lib", isDirectory: true))
        }
        let sessionStore = PlaybackSessionStore(
            baseDirectory: tempDir.appendingPathComponent("session", isDirectory: true)
        )
        let audioCache = AudioCacheManager(
            session: session,
            cacheDirectory: tempDir.appendingPathComponent("cache", isDirectory: true)
        )
        let aggregator = MusicAggregator(session: session)
        let userApi = UserApiManager(
            libraryStore: libraryStore,
            session: session,
            aggregator: aggregator,
            networkAdvisor: advisor
        )
        let downloadManager = DownloadManager(
            libraryStore: libraryStore,
            session: session,
            userApiManager: userApi
        )
        await userApi.awaitInitialLoadIfNeeded(timeoutSec: 2.0)

        return await MainActor.run {
            PlayerController(
                networkAdvisor: advisor,
                audioCacheManager: audioCache,
                settingsStore: settingsStore,
                libraryStore: libraryStore,
                playbackSessionStore: sessionStore,
                userApiManager: userApi,
                musicAggregator: aggregator,
                downloadManager: downloadManager,
                autoSkipDelayNs: 60_000_000_000
            )
        }
    }

    private func makeSampleTracks() -> [Track] {
        [
            Track(
                id: "wy_0",
                title: "晴天",
                artist: "周杰伦",
                album: "叶惠美",
                source: .wy,
                songmid: "0",
                durationMs: 269_000,
                artistNames: ["周杰伦"]
            ),
            Track(
                id: "tx_1",
                title: "稻香",
                artist: "Jay Chou",
                album: "魔杰座",
                source: .tx,
                songmid: "1",
                durationMs: 223_000,
                artistNames: ["周杰伦", "Jay Chou"]
            ),
            Track(
                id: "wy_2",
                title: "夜曲",
                artist: "群星",
                album: "十一月的萧邦",
                source: .wy,
                songmid: "2",
                durationMs: 226_000,
                artistNames: ["周杰伦", "Featured Artist"]
            ),
            Track(
                id: "kw_3",
                title: "Unstoppable (FLAC Master)",
                artist: "Sia",
                album: "This Is Acting",
                source: .kw,
                songmid: "3",
                durationMs: 217_000,
                artistNames: ["Sia"]
            ),
            Track(
                id: "kg_4",
                title: "七里香",
                artist: "周杰伦",
                album: "七里香",
                source: .kg,
                songmid: "4",
                durationMs: 299_000,
                artistNames: ["周杰伦"]
            )
        ]
    }

    func testMultiFieldCaseInsensitiveAndWhitespaceTrimMatching() {
        let tracks = makeSampleTracks()

        // Title match with surrounding whitespace & newlines
        XCTAssertEqual(PlaylistTrackSearchHelper.normalizeQuery("  \t晴天\n "), "晴天")
        let byTitle = PlaylistTrackSearchHelper.filter(tracks: tracks, query: "  晴天  ")
        XCTAssertEqual(byTitle.map(\.originalIndex), [0])
        XCTAssertEqual(byTitle.map(\.track.id), ["wy_0"])

        // Display artist case-insensitive match
        let byArtist = PlaylistTrackSearchHelper.filter(tracks: tracks, query: "jay chou")
        XCTAssertEqual(byArtist.map(\.originalIndex), [1])

        // Structured artistNames match when display artist differs
        let byArtistNames = PlaylistTrackSearchHelper.filter(tracks: tracks, query: "featured artist")
        XCTAssertEqual(byArtistNames.map(\.originalIndex), [2])
        XCTAssertEqual(byArtistNames.first?.track.id, "wy_2")

        // Album match
        let byAlbum = PlaylistTrackSearchHelper.filter(tracks: tracks, query: "十一月的萧邦")
        XCTAssertEqual(byAlbum.map(\.originalIndex), [2])

        // Case-insensitive ASCII substring ("flac" matches "FLAC")
        let byCase = PlaylistTrackSearchHelper.filter(tracks: tracks, query: "flac")
        XCTAssertEqual(byCase.map(\.originalIndex), [3])

        // Shared keyword across title, artist, and artistNames preserves original order
        let sharedArtist = PlaylistTrackSearchHelper.filter(tracks: tracks, query: "周杰伦")
        XCTAssertEqual(sharedArtist.map(\.originalIndex), [0, 1, 2, 4])
    }

    func testEmptyWhitespaceAndNoMatchQueries() {
        let tracks = makeSampleTracks()

        let emptyResult = PlaylistTrackSearchHelper.filter(tracks: tracks, query: "")
        XCTAssertEqual(emptyResult.count, tracks.count)
        XCTAssertEqual(emptyResult.map(\.originalIndex), Array(0..<tracks.count))
        XCTAssertEqual(emptyResult.map(\.track), tracks)

        let whitespaceResult = PlaylistTrackSearchHelper.filter(tracks: tracks, query: "   \t\n ")
        XCTAssertEqual(whitespaceResult.count, tracks.count)
        XCTAssertEqual(whitespaceResult.map(\.originalIndex), Array(0..<tracks.count))
        XCTAssertEqual(whitespaceResult.map(\.track), tracks)

        let noMatch = PlaylistTrackSearchHelper.filter(tracks: tracks, query: "不存在的关键词xyz")
        XCTAssertTrue(noMatch.isEmpty)
    }

    func testOriginalIndexMappingAndDuplicateTrackIds() {
        let tracks = [
            Track(id: "dup_id", title: "Alpha First", artist: "Artist A", album: "Album 1"),
            Track(id: "mid_1", title: "Beta Match", artist: "Artist B", album: "Album 2"),
            Track(id: "mid_2", title: "Gamma", artist: "Artist C", album: "Album 3"),
            Track(id: "mid_3", title: "Delta Match", artist: "Artist D", album: "Album 4"),
            Track(id: "dup_id", title: "Epsilon Second", artist: "Artist E", album: "Target Album")
        ]

        // Matching [B, D] in [A, B, C, D, E] must report original indices 1 and 3
        let matched = PlaylistTrackSearchHelper.filter(tracks: tracks, query: "Match")
        XCTAssertEqual(matched.map(\.originalIndex), [1, 3])
        XCTAssertEqual(matched.map(\.id), ["mid_1_1", "mid_3_3"])

        // Duplicate track IDs: matching only the second occurrence must map to index 4, not 0
        let dupSecondOnly = PlaylistTrackSearchHelper.filter(tracks: tracks, query: "Target Album")
        XCTAssertEqual(dupSecondOnly.count, 1)
        XCTAssertEqual(dupSecondOnly[0].originalIndex, 4)
        XCTAssertEqual(dupSecondOnly[0].id, "dup_id_4")

        // Matching both duplicate IDs produces distinct Identifiable IDs
        let bothDups = PlaylistTrackSearchHelper.filter(tracks: tracks, query: "Artist")
        XCTAssertEqual(bothDups.map(\.originalIndex), [0, 1, 2, 3, 4])
        XCTAssertEqual(Set(bothDups.map(\.id)).count, 5)
    }

    @MainActor
    func testClickingFilteredTrackPreservesFullPlaylistQueueAndNavigation() async throws {
        let player = try await makeTestPlayer()
        defer { player.clearQueue() }

        let fullTracks = makeSampleTracks()
        let playlistSource = PlaybackQueueSource(
            type: .userPlaylist,
            title: "我的测试歌单",
            userPlaylistId: 42
        )

        // Filter yields original indices [1, 3] (2 items out of 5)
        let searchableTracks = [
            fullTracks[0],
            Track(
                id: fullTracks[1].id,
                title: "稻香 (Live Remix)",
                artist: fullTracks[1].artist,
                album: fullTracks[1].album,
                source: fullTracks[1].source,
                songmid: fullTracks[1].songmid,
                durationMs: fullTracks[1].durationMs,
                artistNames: fullTracks[1].artistNames
            ),
            fullTracks[2],
            Track(
                id: fullTracks[3].id,
                title: "Unstoppable (Club Remix)",
                artist: fullTracks[3].artist,
                album: fullTracks[3].album,
                source: fullTracks[3].source,
                songmid: fullTracks[3].songmid,
                durationMs: fullTracks[3].durationMs,
                artistNames: fullTracks[3].artistNames
            ),
            fullTracks[4]
        ]

        let filtered = PlaylistTrackSearchHelper.filter(tracks: searchableTracks, query: "remix")
        XCTAssertEqual(filtered.count, 2)
        XCTAssertEqual(filtered.map(\.originalIndex), [1, 3])

        let clickedItem = filtered[1]
        XCTAssertEqual(clickedItem.originalIndex, 3)

        player.playTracks(searchableTracks, startIndex: clickedItem.originalIndex, queueSource: playlistSource)

        // R2 invariants: full queue preserved, exact original index selected, .userPlaylist source kept
        XCTAssertEqual(player.state.queue.count, 5)
        XCTAssertEqual(player.state.queue, searchableTracks)
        XCTAssertEqual(player.state.currentIndex, 3)
        XCTAssertEqual(player.state.currentTrack?.id, searchableTracks[3].id)
        XCTAssertEqual(player.state.queueSource?.type, .userPlaylist)
        XCTAssertEqual(player.state.queueSource?.userPlaylistId, 42)
        XCTAssertEqual(player.state.queueSource?.title, "我的测试歌单")

        // Next / Previous navigate across searchableTracks (3 -> 4 -> 3 -> 2), NOT confined to [1, 3]
        player.next(isAutoAdvance: false)
        XCTAssertEqual(player.state.currentIndex, 4)
        XCTAssertEqual(player.state.currentTrack?.id, searchableTracks[4].id)

        player.previous()
        XCTAssertEqual(player.state.currentIndex, 3)
        player.previous()
        XCTAssertEqual(player.state.currentIndex, 2)
        XCTAssertEqual(player.state.currentTrack?.id, searchableTracks[2].id)

        // Switching to another filtered result keeps full playlist queue intact
        player.playTracks(searchableTracks, startIndex: filtered[0].originalIndex, queueSource: playlistSource)
        XCTAssertEqual(player.state.queue.count, 5)
        XCTAssertEqual(player.state.currentIndex, 1)
        XCTAssertEqual(player.state.currentTrack?.id, searchableTracks[1].id)
        XCTAssertEqual(player.state.queueSource?.type, .userPlaylist)
    }

    func testFilterPerformanceOn5000Tracks() {
        let tracks: [Track] = (0..<5_000).map { idx in
            let isHit = idx % 100 == 0
            return Track(
                id: "wy_\(idx)",
                title: isHit ? "Special Song \(idx)" : "Ordinary Track \(idx)",
                artist: isHit ? "Jay Chou" : "Artist \(idx)",
                album: "Album \(idx % 50)",
                source: .wy,
                songmid: "\(idx)",
                artistNames: isHit ? ["Jay Chou"] : ["Artist \(idx)"]
            )
        }

        let start = CFAbsoluteTimeGetCurrent()
        let filtered = PlaylistTrackSearchHelper.filter(tracks: tracks, query: "jay")
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        XCTAssertEqual(filtered.count, 50)
        XCTAssertEqual(filtered.first?.originalIndex, 0)
        XCTAssertEqual(filtered.last?.originalIndex, 4_900)
        #if targetEnvironment(simulator) && arch(x86_64)
        let maxSingleFilterSeconds = 1.5
        #else
        let maxSingleFilterSeconds = 0.2
        #endif
        XCTAssertLessThan(
            elapsed,
            maxSingleFilterSeconds,
            "Filtering 5,000 tracks should complete under \(maxSingleFilterSeconds)s (took \(elapsed)s)"
        )
    }

    func testSpecialCharactersAndRegexMetacharactersMatchLiterally() {
        let tracks = [
            Track(id: "r0", title: "Song (Live) [FLAC]", artist: "Artist A", album: "Vol.1"),
            Track(id: "r1", title: "A*B?C", artist: "Band$", album: "C:\\Music\\Rock"),
            Track(id: "r2", title: "Normal Track", artist: "Plain Singer", album: "Plain Album"),
            Track(id: "r3", title: "Regex foo.*bar + ^start {2}", artist: "Special", album: "Symbols")
        ]

        XCTAssertEqual(PlaylistTrackSearchHelper.filter(tracks: tracks, query: "(").map(\.originalIndex), [0])
        XCTAssertEqual(PlaylistTrackSearchHelper.filter(tracks: tracks, query: "[FLAC]").map(\.originalIndex), [0])
        XCTAssertEqual(PlaylistTrackSearchHelper.filter(tracks: tracks, query: "A*B?").map(\.originalIndex), [1])
        XCTAssertEqual(PlaylistTrackSearchHelper.filter(tracks: tracks, query: "$").map(\.originalIndex), [1])
        XCTAssertEqual(PlaylistTrackSearchHelper.filter(tracks: tracks, query: "\\Music\\").map(\.originalIndex), [1])

        // ".*" must match ONLY literal ".*" in r3, NOT act as regex wildcard
        XCTAssertEqual(PlaylistTrackSearchHelper.filter(tracks: tracks, query: ".*").map(\.originalIndex), [3])
        XCTAssertEqual(PlaylistTrackSearchHelper.filter(tracks: tracks, query: "+ ^start {2}").map(\.originalIndex), [3])
    }

    func testBlankFieldsEmptyArtistNamesUnicodeEmojiAndMultiArtistEdgeCases() {
        let tracks = [
            Track(id: "u0", title: "Solo Track", artist: "Soloist", album: "", artistNames: []),
            Track(id: "u1", title: "Blank Album", artist: "Singer B", album: "   ", artistNames: []),
            Track(
                id: "u2",
                title: "Duet Night",
                artist: "群星",
                album: "Compilation",
                artistNames: ["", "  ", "陈奕迅", "Eason Chan"]
            ),
            Track(
                id: "u3",
                title: "🎵 夜曲 CAFÉ Mix",
                artist: "Jay 周杰伦",
                album: "Édition Spéciale"
            )
        ]

        XCTAssertTrue(PlaylistTrackSearchHelper.filter(tracks: tracks, query: "nonexistent_album").isEmpty)
        XCTAssertEqual(PlaylistTrackSearchHelper.filter(tracks: tracks, query: "eason chan").map(\.originalIndex), [2])
        XCTAssertEqual(PlaylistTrackSearchHelper.filter(tracks: tracks, query: "陈奕迅").map(\.originalIndex), [2])

        XCTAssertEqual(PlaylistTrackSearchHelper.filter(tracks: tracks, query: "🎵").map(\.originalIndex), [3])
        XCTAssertEqual(PlaylistTrackSearchHelper.filter(tracks: tracks, query: "café").map(\.originalIndex), [3])
        XCTAssertEqual(PlaylistTrackSearchHelper.filter(tracks: tracks, query: "édition").map(\.originalIndex), [3])
        XCTAssertEqual(PlaylistTrackSearchHelper.filter(tracks: tracks, query: "JAY 周杰伦").map(\.originalIndex), [3])
    }

    func testRemovingTrackWhileFilteredRecomputesIndicesAndPreservesOriginalImmutability() {
        let initialTracks = [
            Track(id: "dup", title: "Match Intro", artist: "Artist 0"),
            Track(id: "t1", title: "Match Middle", artist: "Artist 1"),
            Track(id: "t2", title: "Unrelated", artist: "Artist 2"),
            Track(id: "t3", title: "Match Late", artist: "Artist 3"),
            Track(id: "dup", title: "Match Outro", artist: "Artist 4")
        ]
        let snapshot = initialTracks

        let initialFiltered = PlaylistTrackSearchHelper.filter(tracks: initialTracks, query: "Match")
        XCTAssertEqual(initialFiltered.map(\.originalIndex), [0, 1, 3, 4])

        // Simulate removing track "t1" while active query "Match" stays applied
        let afterRemoval = initialTracks.filter { $0.id != "t1" }
        let filteredAfterRemoval = PlaylistTrackSearchHelper.filter(tracks: afterRemoval, query: "Match")
        XCTAssertEqual(filteredAfterRemoval.map(\.originalIndex), [0, 2, 3])
        XCTAssertEqual(filteredAfterRemoval.map(\.track.id), ["dup", "t3", "dup"])

        XCTAssertEqual(initialTracks, snapshot)
        XCTAssertTrue(PlaylistTrackSearchHelper.filter(tracks: [], query: "Match").isEmpty)
    }

    @MainActor
    func testRapidFilteredClickSwitchingAndAllFourRepeatModesNavigateFullPlaylistQueue() async throws {
        let player = try await makeTestPlayer()
        defer { player.clearQueue() }

        let fullTracks: [Track] = (0..<6).map { idx in
            Track(
                id: "pl_\(idx)",
                title: (idx == 1 || idx == 4) ? "Target Hit \(idx)" : "Regular \(idx)",
                artist: "Artist \(idx)",
                source: .wy,
                songmid: "\(idx)",
                durationMs: 180_000
            )
        }
        let playlistSource = PlaybackQueueSource(
            type: .userPlaylist,
            title: "对抗测试歌单",
            userPlaylistId: 777
        )
        let filtered = PlaylistTrackSearchHelper.filter(tracks: fullTracks, query: "Target Hit")
        XCTAssertEqual(filtered.map(\.originalIndex), [1, 4])

        // A1: Rapid repeated filtered clicks (4 -> 1 -> 4) preserve fullTracks queue
        for clicked in [filtered[1], filtered[0], filtered[1]] {
            player.playTracks(fullTracks, startIndex: clicked.originalIndex, queueSource: playlistSource)
        }
        XCTAssertEqual(player.state.queue.count, 6)
        XCTAssertEqual(player.state.queue, fullTracks)
        XCTAssertEqual(player.state.currentIndex, 4)
        XCTAssertEqual(player.state.currentTrack?.id, "pl_4")
        XCTAssertEqual(player.state.queueSource?.type, .userPlaylist)

        // G2: Cycle through all 4 RepeatModes (.listLoop -> .sequential -> .shuffle -> .singleLoop)
        // Default mode is .listLoop: 4 -> 5 -> 0
        XCTAssertEqual(player.state.repeatMode, .listLoop)
        player.next(isAutoAdvance: false)
        XCTAssertEqual(player.state.currentIndex, 5)
        player.next(isAutoAdvance: false)
        XCTAssertEqual(player.state.currentIndex, 0)

        // .sequential: 0 -> previous wraps to 5; QueueNavigator stops on auto-advance at 5
        player.cycleRepeatMode()
        XCTAssertEqual(player.state.repeatMode, .sequential)
        player.previous()
        XCTAssertEqual(player.state.currentIndex, 5)

        let navigator = QueueNavigator()
        navigator.onQueueReplaced(queueSize: fullTracks.count, startIndex: 5, mode: .sequential)
        if case .stopAtEnd = navigator.navigateNext(queueSize: fullTracks.count, currentIndex: 5, mode: .sequential, isAutoAdvance: true) {
            // expected
        } else {
            XCTFail("Expected .stopAtEnd at tail in .sequential auto-advance")
        }

        // .shuffle: traverses full playlist indices (including non-filtered tracks)
        player.cycleRepeatMode()
        XCTAssertEqual(player.state.repeatMode, .shuffle)
        var visited: Set<Int> = [player.state.currentIndex]
        for _ in 0..<5 {
            player.next(isAutoAdvance: false)
            XCTAssertTrue((0..<fullTracks.count).contains(player.state.currentIndex))
            visited.insert(player.state.currentIndex)
        }
        XCTAssertEqual(visited, Set(0..<fullTracks.count))

        // .singleLoop: manual next/previous steps across full queue; autoAdvance restarts current
        player.cycleRepeatMode()
        XCTAssertEqual(player.state.repeatMode, .singleLoop)
        let beforeSingleLoopNext = player.state.currentIndex
        player.next(isAutoAdvance: false)
        XCTAssertEqual(player.state.currentIndex, (beforeSingleLoopNext + 1) % fullTracks.count)
        XCTAssertEqual(player.state.queue.count, 6)
    }

    func testLargePlaylist5000TracksRepeatedRefilteringStressA5() {
        let tracks: [Track] = (0..<5_000).map { idx in
            let isHit = idx % 250 == 7
            return Track(
                id: "stress_\(idx)",
                title: isHit ? "Highlight #\(idx)" : "Track \(idx)",
                artist: "Artist \(idx % 40)",
                album: "Album \(idx % 120)",
                source: .wy,
                songmid: "\(idx)",
                artistNames: ["Artist \(idx % 40)", "Collab \(idx % 15)"]
            )
        }
        let queries = ["Highlight", "Artist 7", "Album 119", "Collab 14", "NoSuchSong", "   ", ""]

        let start = CFAbsoluteTimeGetCurrent()
        for round in 0..<20 {
            let q = queries[round % queries.count]
            let res = PlaylistTrackSearchHelper.filter(tracks: tracks, query: q)
            if q == "Highlight" {
                XCTAssertEqual(res.count, 20)
                XCTAssertEqual(res.first?.originalIndex, 7)
            } else if q == "NoSuchSong" {
                XCTAssertTrue(res.isEmpty)
            } else if q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                XCTAssertEqual(res.count, 5_000)
            }
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        #if targetEnvironment(simulator) && arch(x86_64)
        let maxStressFilterSeconds = 12.0
        #else
        let maxStressFilterSeconds = 1.0
        #endif
        XCTAssertLessThan(
            elapsed,
            maxStressFilterSeconds,
            "20x 5,000-track re-filtering took \(elapsed)s (expected < \(maxStressFilterSeconds)s)"
        )
    }
}
