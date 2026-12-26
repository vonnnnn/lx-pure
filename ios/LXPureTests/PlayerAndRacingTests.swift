import AVFoundation
import Combine
import Foundation
import MediaPlayer
import XCTest
@testable import LXPure

private struct MockHttpStub: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
    let delaySeconds: TimeInterval
    let error: NSError?
    let streamErrorAfterHeaders: NSError?

    init(
        statusCode: Int = 200,
        headers: [String: String] = ["Content-Type": "application/json"],
        body: Data = Data(),
        delaySeconds: TimeInterval = 0,
        error: NSError? = nil,
        streamErrorAfterHeaders: NSError? = nil
    ) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
        self.delaySeconds = delaySeconds
        self.error = error
        self.streamErrorAfterHeaders = streamErrorAfterHeaders
    }
}

private func readRequestBodyText(_ req: URLRequest) -> String {
    if let data = req.httpBody {
        return String(data: data, encoding: .utf8) ?? ""
    }
    guard let stream = req.httpBodyStream else { return "" }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count > 0 {
            data.append(buffer, count: count)
        } else {
            break
        }
    }
    return String(data: data, encoding: .utf8) ?? ""
}

private final class SendableStringLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []

    func append(_ value: String) {
        lock.lock()
        items.append(value)
        lock.unlock()
    }

    var values: [String] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}

private final class SendableOnlineFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var _isOnline: Bool

    init(_ initial: Bool) {
        self._isOnline = initial
    }

    var isOnline: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _isOnline
        }
        set {
            lock.lock()
            _isOnline = newValue
            lock.unlock()
        }
    }
}

private final class SendableClockBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _nowMs: Int64

    init(_ initialMs: Int64) {
        self._nowMs = initialMs
    }

    var nowMs: Int64 {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _nowMs
        }
        set {
            lock.lock()
            _nowMs = newValue
            lock.unlock()
        }
    }
}

private final class SendableIntCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count: Int = 0

    @discardableResult
    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

private final class SendableTimeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _time: TimeInterval?

    var time: TimeInterval? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _time
        }
        set {
            lock.lock()
            _time = newValue
            lock.unlock()
        }
    }
}

private final class MockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var requestHandler: (@Sendable (URLRequest) -> MockHttpStub)?
    private static var requestedURLsList: [String] = []
    private static var cancelledURLsList: [String] = []

    private let instanceLock = NSLock()
    private var cancelled = false
    private var scheduledWork: DispatchWorkItem?

    static func configure(handler: @escaping @Sendable (URLRequest) -> MockHttpStub) {
        lock.lock()
        requestHandler = handler
        requestedURLsList.removeAll()
        cancelledURLsList.removeAll()
        lock.unlock()
    }

    static func reset() {
        lock.lock()
        requestHandler = nil
        requestedURLsList.removeAll()
        cancelledURLsList.removeAll()
        lock.unlock()
    }

    static var requestedURLs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return requestedURLsList
    }

    static var cancelledURLs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return cancelledURLsList
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let urlStr = request.url?.absoluteString ?? ""
        Self.lock.lock()
        Self.requestedURLsList.append(urlStr)
        let handler = Self.requestHandler
        Self.lock.unlock()

        let stub = handler?(request) ?? MockHttpStub(statusCode: 404, body: Data())
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.instanceLock.lock()
            let isCancelled = self.cancelled
            self.scheduledWork = nil
            self.instanceLock.unlock()
            guard !isCancelled else { return }

            if let err = stub.error {
                self.client?.urlProtocol(self, didFailWithError: err)
                return
            }
            guard let url = self.request.url,
                  let resp = HTTPURLResponse(
                      url: url,
                      statusCode: stub.statusCode,
                      httpVersion: "HTTP/1.1",
                      headerFields: stub.headers
                  ) else {
                self.client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            self.client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            if !stub.body.isEmpty {
                self.client?.urlProtocol(self, didLoad: stub.body)
            }
            if let streamErr = stub.streamErrorAfterHeaders {
                let failWork = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.instanceLock.lock()
                    let isCancelledNow = self.cancelled
                    self.scheduledWork = nil
                    self.instanceLock.unlock()
                    guard !isCancelledNow else { return }
                    self.client?.urlProtocol(self, didFailWithError: streamErr)
                }
                self.instanceLock.lock()
                if self.cancelled {
                    self.instanceLock.unlock()
                    return
                }
                self.scheduledWork = failWork
                self.instanceLock.unlock()
                DispatchQueue.global(qos: .userInitiated).asyncAfter(
                    deadline: .now() + 0.015,
                    execute: failWork
                )
            } else {
                self.client?.urlProtocolDidFinishLoading(self)
            }
        }

        instanceLock.lock()
        if cancelled {
            instanceLock.unlock()
            return
        }
        scheduledWork = work
        instanceLock.unlock()

        if stub.delaySeconds > 0 {
            DispatchQueue.global(qos: .userInitiated).asyncAfter(
                deadline: .now() + stub.delaySeconds,
                execute: work
            )
        } else {
            DispatchQueue.global(qos: .userInitiated).async(execute: work)
        }
    }

    override func stopLoading() {
        let urlStr = request.url?.absoluteString ?? ""
        instanceLock.lock()
        cancelled = true
        let work = scheduledWork
        scheduledWork = nil
        instanceLock.unlock()
        work?.cancel()

        Self.lock.lock()
        Self.cancelledURLsList.append(urlStr)
        Self.lock.unlock()
    }
}

final class PlayerAndRacingTests: XCTestCase {
    private var tempDirs: [URL] = []
    private var userDefaultsSuites: [String] = []

    override func tearDown() {
        MockURLProtocol.reset()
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

    private func makeTestEnvironment(
        isConnected: Bool = true,
        isMetered: Bool = false,
        autoSkipDelayNs: UInt64 = 25_000_000,
        scriptUrlTimeoutSec: Double = UserApiManager.scriptUrlTimeoutSec,
        phaseBScriptUrlTimeoutSec: Double = UserApiManager.phaseBScriptUrlTimeoutSec,
        streamProbeTimeoutSec: Double = UserApiManager.streamProbeTimeoutSec,
        resolveTotalBudgetSec: TimeInterval = UserApiManager.resolveTotalBudgetSec
    ) async throws -> (
        tempDir: URL,
        session: URLSession,
        advisor: NetworkQualityAdvisor,
        settingsStore: SettingsStore,
        libraryStore: LibraryStore,
        audioCache: AudioCacheManager,
        userApi: UserApiManager,
        player: PlayerController
    ) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LXPurePlayerTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        tempDirs.append(tempDir)

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        cfg.timeoutIntervalForRequest = 5
        cfg.timeoutIntervalForResource = 8
        let session = URLSession(configuration: cfg)

        let suiteName = "com.lxpure.tests.\(UUID().uuidString)"
        userDefaultsSuites.append(suiteName)
        let defaults = UserDefaults(suiteName: suiteName)!

        let advisor = NetworkQualityAdvisor(
            startMonitoring: false,
            initialConnected: isConnected,
            initialMetered: isMetered
        )
        let settingsStore = await MainActor.run { SettingsStore(defaults: defaults) }
        let libraryStore = await MainActor.run {
            LibraryStore(baseDirectory: tempDir.appendingPathComponent("lib", isDirectory: true))
        }
        let sessionStore = PlaybackSessionStore(baseDirectory: tempDir.appendingPathComponent("session", isDirectory: true))
        let audioCache = AudioCacheManager(
            session: session,
            cacheDirectory: tempDir.appendingPathComponent("cache", isDirectory: true)
        )
        let aggregator = MusicAggregator(session: session)
        let userApi = UserApiManager(
            libraryStore: libraryStore,
            session: session,
            aggregator: aggregator,
            networkAdvisor: advisor,
            scriptUrlTimeoutSec: scriptUrlTimeoutSec,
            phaseBScriptUrlTimeoutSec: phaseBScriptUrlTimeoutSec,
            streamProbeTimeoutSec: streamProbeTimeoutSec,
            resolveTotalBudgetSec: resolveTotalBudgetSec
        )
        let downloadManager = DownloadManager(
            libraryStore: libraryStore,
            session: session,
            userApiManager: userApi
        )
        await userApi.awaitInitialLoadIfNeeded(timeoutSec: 2.0)
        let player = await MainActor.run {
            PlayerController(
                networkAdvisor: advisor,
                audioCacheManager: audioCache,
                settingsStore: settingsStore,
                libraryStore: libraryStore,
                playbackSessionStore: sessionStore,
                userApiManager: userApi,
                musicAggregator: aggregator,
                downloadManager: downloadManager,
                autoSkipDelayNs: autoSkipDelayNs
            )
        }
        return (tempDir, session, advisor, settingsStore, libraryStore, audioCache, userApi, player)
    }

    private func makeTrack(_ index: Int, source: MusicSource = .wy) -> Track {
        Track(
            id: "\(source.code)_t\(index)",
            title: "Track \(index)",
            artist: "Artist \(index)",
            source: source,
            songmid: "\(1000 + index)",
            durationMs: 180_000,
            qualities: [QualityInfo(type: "128k"), QualityInfo(type: "320k")]
        )
    }

    private func makeHttpScript(
        name: String,
        version: String = "1.0.0",
        requestUrlExpr: String
    ) -> String {
        """
        /**
         * @name \(name)
         * @version \(version)
         * @author TestSuite
         */
        const { EVENT_NAMES, on, send, request } = globalThis.lx
        on(EVENT_NAMES.request, ({ action, info }) => {
          if (action !== 'musicUrl') return Promise.reject(new Error('unsupported'))
          return new Promise((resolve, reject) => {
            request(\(requestUrlExpr), { method: 'get', timeout: 5000 }, (err, resp, body) => {
              if (err) return reject(err)
              if (resp && resp.statusCode === 200 && body && body.url) {
                return resolve(body.url)
              }
              reject(new Error((body && body.error) || 'failed'))
            })
          })
        })
        send(EVENT_NAMES.inited, {
          status: true,
          sources: {
            wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac'] },
            tx: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac'] },
          }
        })
        """
    }

    private func makeFailingScript(name: String) -> String {
        """
        /**
         * @name \(name)
         * @version 1.0.0
         * @author TestSuite
         */
        const { EVENT_NAMES, on, send } = globalThis.lx
        on(EVENT_NAMES.request, () => Promise.reject(new Error('failed')))
        send(EVENT_NAMES.inited, {
          status: true,
          sources: {
            wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k'] }
          }
        })
        """
    }

    private func waitUntil(
        timeoutSeconds: TimeInterval = 5.0,
        pollIntervalNs: UInt64 = 15_000_000,
        condition: @Sendable () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if condition() {
                return true
            }
            try? await Task.sleep(nanoseconds: pollIntervalNs)
        }
        return condition()
    }

    @MainActor
    private func waitUntilOnMain(
        timeoutSeconds: TimeInterval = 5.0,
        pollIntervalNs: UInt64 = 15_000_000,
        condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if condition() {
                return true
            }
            try? await Task.sleep(nanoseconds: pollIntervalNs)
        }
        return condition()
    }

    private func importAndWaitReady(
        _ script: String,
        into userApi: UserApiManager
    ) async throws -> UserApiSource {
        let res = await userApi.importRawScript(script)
        let source = try res.get()
        let sourceId = source.id
        let becameReady = await waitUntil(timeoutSeconds: 8.0) {
            userApi.readySourcesSnapshot().contains { $0.id == sourceId }
        }
        XCTAssertTrue(becameReady, "Source \(source.name) failed to become ready")
        return source
    }

    // MARK: - R2: Direct Previous Track Navigation

    @MainActor
    func testDirectPreviousNavigationAtUnderAndOverFiveSecondsAllModesAndRemoteCommand() async throws {
        MockURLProtocol.configure { _ in
            MockHttpStub(statusCode: 404, body: Data())
        }
        let env = try await makeTestEnvironment(isConnected: false, autoSkipDelayNs: 60_000_000_000)
        let player = env.player
        defer { player.clearQueue() }
        let tracks = [makeTrack(0), makeTrack(1), makeTrack(2)]

        // 1. Sequential mode: previous at < 5s (2_000ms) and >= 5s (10_000ms) both jump directly
        player.playTracks(tracks, startIndex: 2)
        XCTAssertEqual(player.state.repeatMode, .listLoop)
        player.cycleRepeatMode() // -> .sequential
        XCTAssertEqual(player.state.repeatMode, .sequential)

        player.seek(to: 2_000)
        player.previous()
        XCTAssertEqual(player.state.currentIndex, 1)

        player.seek(to: 10_000)
        player.previous()
        XCTAssertEqual(player.state.currentIndex, 0)

        // Circular wrap at index 0 in sequential jumps directly to last track (index 2),
        // and manual next at index 2 wraps directly back to index 0.
        XCTAssertTrue(player.state.canSkipPrevious)
        player.seek(to: 12_000)
        player.previous()
        XCTAssertEqual(player.state.currentIndex, 2)
        XCTAssertTrue(player.state.canSkipNext)
        player.next(isAutoAdvance: false)
        XCTAssertEqual(player.state.currentIndex, 0)

        // 2. ListLoop mode: index 0 wraps to last track even when positionMs >= 5s
        player.cycleRepeatMode() // -> .shuffle
        player.cycleRepeatMode() // -> .singleLoop
        player.cycleRepeatMode() // -> .listLoop
        XCTAssertEqual(player.state.repeatMode, .listLoop)
        player.selectQueueIndex(0)
        player.seek(to: 14_000)
        player.previous()
        XCTAssertEqual(player.state.currentIndex, 2)

        // 3. SingleLoop mode: previous at >= 5s still switches to previous track & wraps 0 -> 2
        player.cycleRepeatMode() // -> .sequential
        player.cycleRepeatMode() // -> .shuffle
        player.cycleRepeatMode() // -> .singleLoop
        XCTAssertEqual(player.state.repeatMode, .singleLoop)
        player.selectQueueIndex(1)
        player.seek(to: 9_500)
        player.previous()
        XCTAssertEqual(player.state.currentIndex, 0)
        player.seek(to: 11_000)
        player.previous()
        XCTAssertEqual(player.state.currentIndex, 2)

        // 4. Shuffle mode + MPRemoteCommandCenter previousTrackCommand path at >= 5s
        player.cycleRepeatMode() // -> .listLoop
        player.cycleRepeatMode() // -> .sequential
        player.cycleRepeatMode() // -> .shuffle
        XCTAssertEqual(player.state.repeatMode, .shuffle)
        player.selectQueueIndex(0)
        player.next()
        let secondShuffleIdx = player.state.currentIndex
        XCTAssertNotEqual(secondShuffleIdx, 0)

        XCTAssertTrue(MPRemoteCommandCenter.shared().previousTrackCommand.isEnabled)
        player.seek(to: 16_000)
        player.handleRemotePreviousTrackCommand()
        XCTAssertEqual(player.state.currentIndex, 0)

        // 5. Cold-start restored session in .shuffle (non-first index) and .sequential (index 0)
        // must transition remote commands from disabled -> enabled and switch tracks without tapping Play first.
        player.clearQueue()
        XCTAssertFalse(MPRemoteCommandCenter.shared().previousTrackCommand.isEnabled)
        XCTAssertFalse(MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled)

        let coldTracks = (0..<5).map { makeTrack($0) }
        let shuffleSessionDir = env.tempDir.appendingPathComponent("cold_restore_shuffle", isDirectory: true)
        let shuffleStore = PlaybackSessionStore(baseDirectory: shuffleSessionDir)
        shuffleStore.saveQueueAndCursor(
            queue: coldTracks,
            queueSource: nil,
            currentIndex: 3,
            positionMs: 42_000,
            durationMs: 180_000,
            repeatMode: .shuffle,
            activeQualityBadge: "HQ",
            activeProviderName: nil,
            synchronous: true
        )
        let coldShufflePlayer = PlayerController(
            networkAdvisor: env.advisor,
            audioCacheManager: env.audioCache,
            settingsStore: env.settingsStore,
            libraryStore: env.libraryStore,
            playbackSessionStore: shuffleStore,
            userApiManager: env.userApi,
            musicAggregator: MusicAggregator(session: env.session),
            downloadManager: DownloadManager(libraryStore: env.libraryStore, session: env.session, userApiManager: env.userApi),
            autoSkipDelayNs: 60_000_000_000
        )
        defer { coldShufflePlayer.clearQueue() }
        let restoredShuffle = await waitUntilOnMain(timeoutSeconds: 3.0) {
            coldShufflePlayer.state.queue.count == 5 && coldShufflePlayer.state.currentIndex == 3
        }
        XCTAssertTrue(restoredShuffle)
        XCTAssertEqual(coldShufflePlayer.state.repeatMode, .shuffle)
        XCTAssertTrue(coldShufflePlayer.state.canSkipPrevious)
        XCTAssertTrue(coldShufflePlayer.state.canSkipNext)
        XCTAssertTrue(MPRemoteCommandCenter.shared().previousTrackCommand.isEnabled)
        XCTAssertTrue(MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled)

        coldShufflePlayer.previous()
        let prevAfterColdShuffle = coldShufflePlayer.state.currentIndex
        XCTAssertNotEqual(prevAfterColdShuffle, 3)
        XCTAssertTrue(prevAfterColdShuffle >= 0 && prevAfterColdShuffle < 5)
        coldShufflePlayer.next(isAutoAdvance: false)
        XCTAssertEqual(coldShufflePlayer.state.currentIndex, 3)
        coldShufflePlayer.clearQueue()

        // 5b. Cold-start restored session in .sequential at index 0 wraps Previous -> last (4) and Next -> 0
        XCTAssertFalse(MPRemoteCommandCenter.shared().previousTrackCommand.isEnabled)
        let seqSessionDir = env.tempDir.appendingPathComponent("cold_restore_seq", isDirectory: true)
        let seqStore = PlaybackSessionStore(baseDirectory: seqSessionDir)
        seqStore.saveQueueAndCursor(
            queue: coldTracks,
            queueSource: nil,
            currentIndex: 0,
            positionMs: 15_000,
            durationMs: 180_000,
            repeatMode: .sequential,
            activeQualityBadge: "HQ",
            activeProviderName: nil,
            synchronous: true
        )
        let coldSeqPlayer = PlayerController(
            networkAdvisor: env.advisor,
            audioCacheManager: env.audioCache,
            settingsStore: env.settingsStore,
            libraryStore: env.libraryStore,
            playbackSessionStore: seqStore,
            userApiManager: env.userApi,
            musicAggregator: MusicAggregator(session: env.session),
            downloadManager: DownloadManager(libraryStore: env.libraryStore, session: env.session, userApiManager: env.userApi),
            autoSkipDelayNs: 60_000_000_000
        )
        defer { coldSeqPlayer.clearQueue() }
        let restoredSeq = await waitUntilOnMain(timeoutSeconds: 3.0) {
            coldSeqPlayer.state.queue.count == 5 && coldSeqPlayer.state.currentIndex == 0
        }
        XCTAssertTrue(restoredSeq)
        XCTAssertEqual(coldSeqPlayer.state.repeatMode, .sequential)
        XCTAssertTrue(coldSeqPlayer.state.canSkipPrevious)
        XCTAssertTrue(coldSeqPlayer.state.canSkipNext)
        XCTAssertTrue(MPRemoteCommandCenter.shared().previousTrackCommand.isEnabled)
        XCTAssertTrue(MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled)

        coldSeqPlayer.previous()
        XCTAssertEqual(coldSeqPlayer.state.currentIndex, 4)
        coldSeqPlayer.next(isAutoAdvance: false)
        XCTAssertEqual(coldSeqPlayer.state.currentIndex, 0)
    }

    // MARK: - R3: Auto-Skip Across All 4 Modes & Stop Boundaries

    @MainActor
    func testAutoSkipOnAllSourcesFailingAcrossAllFourModesAndStopBoundaries() async throws {
        MockURLProtocol.configure { _ in
            MockHttpStub(statusCode: 404, body: Data())
        }
        let env = try await makeTestEnvironment(autoSkipDelayNs: 20_000_000)
        let player = env.player
        defer { player.clearQueue() }
        _ = try await importAndWaitReady(makeFailingScript(name: "AlwaysFail"), into: env.userApi)

        var events: [PlayerUiEvent] = []
        let bag = player.events.sink { events.append($0) }
        defer { bag.cancel() }

        let tracks3 = [makeTrack(0), makeTrack(1), makeTrack(2)]

        // 1. Sequential: 0 -> 1 -> 2 -> stops cleanly at index 2
        player.cycleRepeatMode() // .listLoop -> .sequential
        XCTAssertEqual(player.state.repeatMode, .sequential)
        player.playTracks(tracks3, startIndex: 0)

        let seqStopped = await waitUntilOnMain(timeoutSeconds: 15.0) {
            events.contains { $0.message == "《Track 2》暂无可用音源，已停止播放" }
        }
        XCTAssertTrue(seqStopped)
        XCTAssertEqual(player.state.currentIndex, 2)
        XCTAssertFalse(player.state.isPlaying)
        XCTAssertFalse(player.state.isBuffering)
        XCTAssertTrue(events.contains { $0.message == "《Track 0》暂无可用音源，已自动跳至下一首" })
        XCTAssertTrue(events.contains { $0.message == "《Track 1》暂无可用音源，已自动跳至下一首" })

        // 2. SingleLoop: 1 -> 2 -> 0 -> stops cleanly without infinite loop
        events.removeAll()
        player.cycleRepeatMode() // .shuffle
        player.cycleRepeatMode() // .singleLoop
        XCTAssertEqual(player.state.repeatMode, .singleLoop)
        player.playTracks(tracks3, startIndex: 1)

        let singleLoopStopped = await waitUntilOnMain(timeoutSeconds: 15.0) {
            events.contains { $0.message == "《Track 0》暂无可用音源，已停止播放" }
        }
        XCTAssertTrue(singleLoopStopped)
        XCTAssertEqual(player.state.currentIndex, 0)
        XCTAssertTrue(events.contains { $0.message == "《Track 1》暂无可用音源，已自动跳至下一首" })
        XCTAssertTrue(events.contains { $0.message == "《Track 2》暂无可用音源，已自动跳至下一首" })

        // 3. ListLoop with 2 tracks: 0 -> 1 -> stops cleanly (does not revisit 0)
        events.removeAll()
        player.cycleRepeatMode() // .listLoop
        XCTAssertEqual(player.state.repeatMode, .listLoop)
        player.playTracks([makeTrack(0), makeTrack(1)], startIndex: 0)

        let listLoopStopped = await waitUntilOnMain(timeoutSeconds: 15.0) {
            events.contains { $0.message == "《Track 1》暂无可用音源，已停止播放" }
        }
        XCTAssertTrue(listLoopStopped)
        XCTAssertEqual(player.state.currentIndex, 1)
        XCTAssertEqual(events.filter { $0.message.contains("已自动跳至下一首") }.count, 1)

        // 4. Shuffle with 3 tracks: visits all 3 and stops cleanly
        events.removeAll()
        player.cycleRepeatMode() // .sequential
        player.cycleRepeatMode() // .shuffle
        XCTAssertEqual(player.state.repeatMode, .shuffle)
        player.playTracks(tracks3, startIndex: 0)

        let shuffleStopped = await waitUntilOnMain(timeoutSeconds: 15.0) {
            events.contains { $0.message.hasSuffix("暂无可用音源，已停止播放") }
        }
        XCTAssertTrue(shuffleStopped)
        XCTAssertEqual(events.filter { $0.message.contains("已自动跳至下一首") }.count, 2)

        // 5. Single-track queue: stops immediately without skipping
        events.removeAll()
        player.playTracks([makeTrack(9)], startIndex: 0)
        let singleTrackStopped = await waitUntilOnMain(timeoutSeconds: 6.0) {
            events.contains { $0.message == "《Track 9》暂无可用音源，已停止播放" }
        }
        XCTAssertTrue(singleTrackStopped)
        XCTAssertEqual(events.filter { $0.message.contains("已自动跳至下一首") }.count, 0)
    }

    @MainActor
    func testAutoSkipOfflineFastFailAndNoReadySourcePrompt() async throws {
        MockURLProtocol.configure { _ in
            MockHttpStub(statusCode: 404, body: Data())
        }

        // 1. Offline mode preserves A3 fast-fail (no auto-skip)
        let offlineEnv = try await makeTestEnvironment(isConnected: false, autoSkipDelayNs: 20_000_000)
        defer { offlineEnv.player.clearQueue() }
        _ = try await importAndWaitReady(makeFailingScript(name: "OfflineFail"), into: offlineEnv.userApi)
        var offlineEvents: [PlayerUiEvent] = []
        let offlineBag = offlineEnv.player.events.sink { offlineEvents.append($0) }
        defer { offlineBag.cancel() }

        offlineEnv.player.playTracks([makeTrack(0), makeTrack(1)], startIndex: 0)
        let gotOfflineFailure = await waitUntilOnMain(timeoutSeconds: 6.0) {
            !offlineEvents.isEmpty && !offlineEnv.player.state.isBuffering
        }
        XCTAssertTrue(gotOfflineFailure)
        try? await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(offlineEnv.player.state.currentIndex, 0)
        XCTAssertFalse(offlineEvents.contains { $0.message.contains("已自动跳至下一首") })

        // 2. No ready sources emits openSourceManager action prompt and stops cleanly
        let noSourceEnv = try await makeTestEnvironment(isConnected: true, autoSkipDelayNs: 20_000_000)
        defer { noSourceEnv.player.clearQueue() }
        await noSourceEnv.userApi.awaitInitialLoadIfNeeded(timeoutSec: 1.0)
        var noSourceEvents: [PlayerUiEvent] = []
        let noSourceBag = noSourceEnv.player.events.sink { noSourceEvents.append($0) }
        defer { noSourceBag.cancel() }

        noSourceEnv.player.playTracks([makeTrack(0), makeTrack(1)], startIndex: 0)
        let gotImportPrompt = await waitUntilOnMain(timeoutSeconds: 6.0) {
            noSourceEvents.contains { $0.openSourceManager && $0.actionLabel == "导入音源" }
        }
        XCTAssertTrue(gotImportPrompt)
        XCTAssertEqual(noSourceEnv.player.state.currentIndex, 0)
    }

    @MainActor
    func testAutoSkipAfterExhaustedRuntimePlaybackRetries() async throws {
        MockURLProtocol.configure { _ in
            MockHttpStub(statusCode: 404, body: Data())
        }
        let env = try await makeTestEnvironment(autoSkipDelayNs: 20_000_000)
        let player = env.player
        defer { player.clearQueue() }

        let track0 = makeTrack(0)
        let track1 = makeTrack(1)
        let fakeSource = try await importAndWaitReady(
            makeHttpScript(name: "RuntimeSource", requestUrlExpr: "'https://mock.runtime.test/resolve'"),
            into: env.userApi
        )
        let rev = UserApiManager.computeSourceRevision(for: fakeSource)
        let cacheKey = AudioCacheManager.cacheKey(
            trackId: track0.id,
            resolvedTrackId: track0.id,
            sourceId: fakeSource.id,
            sourceRevision: rev,
            quality: .q320k
        )
        let cacheDir = env.tempDir.appendingPathComponent("cache", isDirectory: true)
        let valid180sFlac = Self.makePaddedFlacSample(sampleRateHz: 44_100, totalSamples: 7_938_000)
        try valid180sFlac.write(to: cacheDir.appendingPathComponent("\(cacheKey).flac"))

        var events: [PlayerUiEvent] = []
        let bag = player.events.sink { events.append($0) }
        defer { bag.cancel() }

        player.playTracks([track0, track1], startIndex: 0)
        let loadedTrack0 = await waitUntilOnMain(timeoutSeconds: 6.0) {
            player.state.activeQualityBadge == "HQ · 缓存"
        }
        XCTAssertTrue(loadedTrack0)

        // Trigger a runtime playback error; recovery retries online, fails when all sources reject,
        // and transitions cleanly through handleResolutionFailure to auto-skip onto track 1.
        let dummyErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotOpenFile)
        player.simulateRuntimeErrorForTesting(error: dummyErr)

        let autoSkippedToTrack1 = await waitUntilOnMain(timeoutSeconds: 10.0) {
            player.state.currentIndex == 1 &&
                events.contains { $0.message == "《Track 0》暂无可用音源，已自动跳至下一首" }
        }
        XCTAssertTrue(autoSkippedToTrack1)
    }

    // MARK: - R4: Multi-Source Racing, Per-Request Cancellation & Pre-Resolution Cache

    func testMultiSourceRacingSelectsFasterLowerPrioritySourceCancelsSlowAndFallsBack() async throws {
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/slow-api") {
                let body = Data(#"{"url":"https://mock.racing.test/slow.mp3"}"#.utf8)
                return MockHttpStub(statusCode: 200, body: body, delaySeconds: 2.8)
            }
            if url.contains("/fast-api") {
                let body = Data(#"{"url":"https://mock.racing.test/fast.mp3"}"#.utf8)
                return MockHttpStub(statusCode: 200, body: body, delaySeconds: 0.02)
            }
            if url.contains("/fast.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Length": "4096"],
                    body: Data(repeating: 0x11, count: 128)
                )
            }
            if url.contains("/slow.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Length": "4096"],
                    body: Data(repeating: 0x22, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment()
        let slowSource = try await importAndWaitReady(
            makeHttpScript(name: "SlowPriority0", requestUrlExpr: "'https://mock.racing.test/slow-api'"),
            into: env.userApi
        )
        let fastSource = try await importAndWaitReady(
            makeHttpScript(name: "FastPriority1", requestUrlExpr: "'https://mock.racing.test/fast-api'"),
            into: env.userApi
        )
        XCTAssertLessThan(slowSource.priority, fastSource.priority)

        let track = makeTrack(10)
        let started = Date()
        let result = await env.userApi.resolveStream(
            track: track,
            preferredQuality: .q320k,
            allowCrossPlatformFallback: false
        )
        let elapsed = Date().timeIntervalSince(started)

        let resolved = try result.get()
        XCTAssertEqual(resolved.sourceId, fastSource.id)
        XCTAssertEqual(resolved.url, "https://mock.racing.test/fast.mp3")
        XCTAssertFalse(resolved.switchedSource)
        XCTAssertLessThan(elapsed, 1.5, "Wave-1 racing must not block behind slow priority-0 source")

        let cancelledSlow = await waitUntil(timeoutSeconds: 3.0) {
            MockURLProtocol.cancelledURLs.contains { $0.contains("/slow-api") }
        }
        XCTAssertTrue(cancelledSlow, "Losing priority-0 HTTP task must be cancelled immediately")

        // Fallback test: fast source returns an unplayable 404 URL, slower source succeeds
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/fast-api") {
                let body = Data(#"{"url":"https://mock.racing.test/broken.mp3"}"#.utf8)
                return MockHttpStub(statusCode: 200, body: body, delaySeconds: 0.01)
            }
            if url.contains("/slow-api") {
                let body = Data(#"{"url":"https://mock.racing.test/fallback-ok.mp3"}"#.utf8)
                return MockHttpStub(statusCode: 200, body: body, delaySeconds: 0.08)
            }
            if url.contains("/fallback-ok.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Length": "4096"],
                    body: Data(repeating: 0x33, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let fallbackResult = await env.userApi.resolveStream(
            track: track,
            preferredQuality: .q320k,
            allowCrossPlatformFallback: false
        )
        let fallbackResolved = try fallbackResult.get()
        XCTAssertEqual(fallbackResolved.sourceId, slowSource.id)
        XCTAssertEqual(fallbackResolved.url, "https://mock.racing.test/fallback-ok.mp3")
    }

    func testLxJsRuntimeCancelsChildHttpTasksWhenOtherRequestsPending() async throws {
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("id=wy_slow") {
                let body = Data(#"{"url":"https://mock.js.test/slow.mp3"}"#.utf8)
                return MockHttpStub(statusCode: 200, body: body, delaySeconds: 3.0)
            }
            if url.contains("id=wy_keep") {
                let body = Data(#"{"url":"https://mock.js.test/keep.mp3"}"#.utf8)
                return MockHttpStub(statusCode: 200, body: body, delaySeconds: 0.30)
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: cfg)

        let script = makeHttpScript(
            name: "ConcurrentJs",
            requestUrlExpr: "'https://mock.js.test/resolve?id=' + info.musicInfo.id"
        )
        let source = UserApiSource(
            id: "js_concurrent_test",
            name: "ConcurrentJs",
            description: "",
            version: "1.0.0",
            author: "TestSuite",
            homepage: "",
            script: script,
            sourceUrl: nil,
            enabled: true,
            priority: 0,
            status: .ready
        )
        let runtime = LxJsRuntime(session: session, source: source)
        defer { runtime.destroy() }

        let initRes = await runtime.initialize(timeoutSeconds: 5.0)
        XCTAssertTrue(initRes.success)

        let slowTrack = Track(id: "wy_slow", title: "Slow", artist: "A", source: .wy, songmid: "1")
        let keepTrack = Track(id: "wy_keep", title: "Keep", artist: "B", source: .wy, songmid: "2")

        let slowTask = Task {
            await runtime.requestMusicUrl(track: slowTrack, quality: .q320k, timeoutSeconds: 5.0)
        }
        let keepTask = Task {
            await runtime.requestMusicUrl(track: keepTrack, quality: .q320k, timeoutSeconds: 5.0)
        }

        let bothStarted = await waitUntil(timeoutSeconds: 5.0) {
            let urls = MockURLProtocol.requestedURLs
            return urls.contains { $0.contains("id=wy_slow") } && urls.contains { $0.contains("id=wy_keep") }
        }
        XCTAssertTrue(bothStarted)

        // Cancel slowTask WHILE keepTask is still pending (!pendingActions.isEmpty)
        slowTask.cancel()
        let slowRes = await slowTask.value
        if case .success = slowRes {
            XCTFail("Expected slowTask to fail/cancel")
        }

        let slowHttpCancelled = await waitUntil(timeoutSeconds: 3.0) {
            MockURLProtocol.cancelledURLs.contains { $0.contains("id=wy_slow") }
        }
        XCTAssertTrue(slowHttpCancelled, "Cancelled musicUrl must cancel its child URLSessionDataTask even while keepTask is pending")

        let keepRes = await keepTask.value
        let keepUrl = try keepRes.get()
        XCTAssertEqual(keepUrl, "https://mock.js.test/keep.mp3")
    }

    @MainActor
    func testPreResolutionCacheHitAndSourceRevisionIsolation() async throws {
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/v1/resolve") {
                let body = Data(#"{"url":"https://mock.cache.test/v1/stream.mp3"}"#.utf8)
                return MockHttpStub(statusCode: 200, body: body)
            }
            if url.contains("/v1/stream.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Length": "4096"],
                    body: Data(repeating: 0x55, count: 128)
                )
            }
            return MockHttpStub(statusCode: 500, body: Data())
        }

        let env = try await makeTestEnvironment()
        let scriptV1 = makeHttpScript(name: "CacheSource", version: "1.0.0", requestUrlExpr: "'https://mock.cache.test/v1/resolve'")
        let sourceV1 = try await importAndWaitReady(scriptV1, into: env.userApi)
        let rev1 = UserApiManager.computeSourceRevision(for: sourceV1)

        let track = makeTrack(42)
        let keyV1 = AudioCacheManager.cacheKey(
            trackId: track.id,
            resolvedTrackId: track.id,
            sourceId: sourceV1.id,
            sourceRevision: rev1,
            quality: .q320k
        )
        let cacheDir = env.tempDir.appendingPathComponent("cache", isDirectory: true)
        let valid180sFlac = Self.makePaddedFlacSample(sampleRateHz: 44_100, totalSamples: 7_938_000)
        try valid180sFlac.write(to: cacheDir.appendingPathComponent("\(keyV1).flac"))

        // With valid v1 cache, pre-resolution cache hit succeeds without invoking JS or stream probing
        // (unrelated background cover/lyric metadata fetches via MusicAggregator's shared session are ignored)
        env.player.playTracks([track], startIndex: 0)
        let hitCache = await waitUntilOnMain(timeoutSeconds: 6.0) {
            env.player.state.activeQualityBadge == "HQ · 缓存"
        }
        XCTAssertTrue(hitCache)
        XCTAssertEqual(env.player.state.activeProviderName, sourceV1.name)
        XCTAssertEqual(env.player.state.activeStreamSourceId, sourceV1.id)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertFalse(
            MockURLProtocol.requestedURLs.contains { $0.contains("mock.cache.test") },
            "Pre-resolution cache hit must skip JS & HTTP probe"
        )
        env.player.clearQueue()

        // Updating the source script changes sourceRevision -> stale v1 cache MUST NOT be reused
        let scriptV2 = makeHttpScript(name: "CacheSource", version: "2.0.0", requestUrlExpr: "'https://mock.cache.test/v2/resolve'")
        let sourceV2 = try await importAndWaitReady(scriptV2, into: env.userApi)
        let rev2 = UserApiManager.computeSourceRevision(for: sourceV2)
        XCTAssertNotEqual(rev1, rev2)

        MockURLProtocol.configure { _ in
            MockHttpStub(statusCode: 500, body: Data())
        }
        env.player.playTracks([track], startIndex: 0)
        let hitNetworkInstead = await waitUntil(timeoutSeconds: 6.0) {
            MockURLProtocol.requestedURLs.contains { $0.contains("https://mock.cache.test/v2") }
        }
        XCTAssertTrue(hitNetworkInstead, "After source revision bump, PlayerController must not read stale v1 cache")
        XCTAssertNotEqual(env.player.state.activeQualityBadge, "HQ · 缓存")
        env.player.clearQueue()
    }

    func testColdStartAwaitInitialLoadCapsPrimaryWaitWhenBackupReady() async throws {
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/backup-ok") {
                let body = Data(#"{"url":"https://mock.coldstart.test/ok.mp3"}"#.utf8)
                return MockHttpStub(statusCode: 200, body: body)
            }
            if url.contains("/ok.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Length": "4096"],
                    body: Data(repeating: 0x44, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment()
        let slowInitScript = """
        /**
         * @name SlowInitPrimary
         * @version 1.0.0
         * @author TestSuite
         */
        const { EVENT_NAMES, on, send } = globalThis.lx
        on(EVENT_NAMES.request, () => Promise.reject(new Error('slow')))
        setTimeout(() => {
          send(EVENT_NAMES.inited, {
            status: true,
            sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k'] } }
          })
        }, 3000)
        """
        let fastInitScript = makeHttpScript(
            name: "FastInitBackup",
            requestUrlExpr: "'https://mock.coldstart.test/backup-ok'"
        )

        // Import slow primary first (priority 0) without waiting for it to settle, then fast backup (priority 1)
        let slowSource = try await env.userApi.importRawScript(slowInitScript).get()
        let fastSource = try await importAndWaitReady(fastInitScript, into: env.userApi)

        let started = Date()
        let res = await env.userApi.resolveStream(
            track: makeTrack(77),
            preferredQuality: .q320k,
            allowCrossPlatformFallback: false
        )
        let elapsed = Date().timeIntervalSince(started)
        await env.userApi.toggleEnabled(id: slowSource.id, enabled: false)
        let resolved = try res.get()
        XCTAssertEqual(resolved.sourceId, fastSource.id)
        XCTAssertLessThan(elapsed, 1.8, "Cold-start wait must cap primary grace once a backup source is ready")
    }

    func testAwaitInitialLoadWaitsForPreferredSourceEvenWhenBackupReady() async throws {
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/pref-ok") {
                let body = Data(#"{"url":"https://mock.pref.test/preferred.mp3"}"#.utf8)
                return MockHttpStub(statusCode: 200, body: body)
            }
            if url.contains("/backup-ok") {
                let body = Data(#"{"url":"https://mock.pref.test/backup.mp3"}"#.utf8)
                return MockHttpStub(statusCode: 200, body: body)
            }
            if url.contains("/preferred.mp3") || url.contains("/backup.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Length": "4096"],
                    body: Data(repeating: 0x55, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment()
        let fastBackupScript = makeHttpScript(
            name: "FastBackup",
            requestUrlExpr: "'https://mock.pref.test/backup-ok'"
        )
        let slowPreferredScript = """
        /**
         * @name SlowPreferred
         * @version 1.0.0
         * @author TestSuite
         */
        const { EVENT_NAMES, on, send, request } = globalThis.lx
        on(EVENT_NAMES.request, ({ action }) => {
          if (action !== 'musicUrl') return Promise.reject(new Error('unsupported'))
          return new Promise((resolve, reject) => {
            request('https://mock.pref.test/pref-ok', { method: 'get', timeout: 5000 }, (err, resp, body) => {
              if (err) return reject(err)
              if (resp && resp.statusCode === 200 && body && body.url) return resolve(body.url)
              reject(new Error('failed'))
            })
          })
        })
        setTimeout(() => {
          send(EVENT_NAMES.inited, {
            status: true,
            sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k'] } }
          })
        }, 1000)
        """

        let fastBackup = try await importAndWaitReady(fastBackupScript, into: env.userApi)
        let slowPreferred = try await env.userApi.importRawScript(slowPreferredScript).get()

        let res = await env.userApi.resolveStream(
            track: makeTrack(88),
            preferredQuality: .q320k,
            allowCrossPlatformFallback: false,
            preferredSourceId: slowPreferred.id
        )
        await env.userApi.toggleEnabled(id: slowPreferred.id, enabled: false)
        await env.userApi.toggleEnabled(id: fastBackup.id, enabled: false)

        let resolved = try res.get()
        XCTAssertEqual(resolved.sourceId, slowPreferred.id)
        XCTAssertEqual(resolved.url, "https://mock.pref.test/preferred.mp3")
        XCTAssertFalse(resolved.switchedSource)
    }

    @MainActor
    func testQueueEditAndCycleRepeatModeCancelPendingAutoSkipCountdown() async throws {
        MockURLProtocol.configure { _ in
            MockHttpStub(statusCode: 404, body: Data())
        }
        let env = try await makeTestEnvironment(autoSkipDelayNs: 500_000_000)
        let player = env.player
        defer { player.clearQueue() }
        _ = try await importAndWaitReady(makeFailingScript(name: "AlwaysFail"), into: env.userApi)

        var events: [PlayerUiEvent] = []
        let bag = player.events.sink { events.append($0) }
        defer { bag.cancel() }

        // 1. cycleRepeatMode cancels pending 500ms auto-skip countdown
        player.playTracks([makeTrack(0), makeTrack(1), makeTrack(2)], startIndex: 0)
        let enteredCountdownA = await waitUntilOnMain(timeoutSeconds: 8.0, pollIntervalNs: 10_000_000) {
            !player.state.isBuffering &&
                events.contains { $0.message == "《Track 0》暂无可用音源，已自动跳至下一首" }
        }
        XCTAssertTrue(enteredCountdownA)
        player.cycleRepeatMode()
        try? await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(player.state.currentIndex, 0)
        XCTAssertEqual(player.state.repeatMode, .sequential)

        // 2. playNext cancels pending 500ms auto-skip countdown
        events.removeAll()
        player.playTracks([makeTrack(0), makeTrack(1), makeTrack(2)], startIndex: 0)
        let enteredCountdownB = await waitUntilOnMain(timeoutSeconds: 8.0, pollIntervalNs: 10_000_000) {
            !player.state.isBuffering &&
                events.contains { $0.message == "《Track 0》暂无可用音源，已自动跳至下一首" }
        }
        XCTAssertTrue(enteredCountdownB)
        player.playNext(makeTrack(2))
        try? await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(player.state.currentIndex, 0)
        XCTAssertEqual(player.state.queue[1].id, makeTrack(2).id)

        // 3. removeFromQueue(at:) on non-current index cancels pending 500ms auto-skip countdown
        events.removeAll()
        player.playTracks([makeTrack(0), makeTrack(1), makeTrack(2)], startIndex: 0)
        let enteredCountdownC = await waitUntilOnMain(timeoutSeconds: 8.0, pollIntervalNs: 10_000_000) {
            !player.state.isBuffering &&
                events.contains { $0.message == "《Track 0》暂无可用音源，已自动跳至下一首" }
        }
        XCTAssertTrue(enteredCountdownC)
        player.removeFromQueue(at: 2)
        try? await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(player.state.currentIndex, 0)
        XCTAssertEqual(player.state.queue.count, 2)
    }

    func testLxJsRuntimeCancelsParentTimersWithoutAffectingOtherRequests() async throws {
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/keep") {
                let body = Data(#"{"url":"https://mock.timer.test/keep.mp3"}"#.utf8)
                return MockHttpStub(statusCode: 200, body: body)
            }
            if url.contains("/should-not-fire") {
                let body = Data(#"{"url":"https://mock.timer.test/never.mp3"}"#.utf8)
                return MockHttpStub(statusCode: 200, body: body)
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: cfg)

        let script = """
        /**
         * @name TimerCleanupJs
         * @version 1.0.0
         * @author TestSuite
         */
        const { EVENT_NAMES, on, send, request } = globalThis.lx
        on(EVENT_NAMES.request, ({ action, info }) => {
          if (action !== 'musicUrl') return Promise.reject(new Error('unsupported'))
          const target = info.musicInfo.id === 'wy_timer_cancel'
            ? 'https://mock.timer.test/should-not-fire'
            : 'https://mock.timer.test/keep'
          const delayMs = info.musicInfo.id === 'wy_timer_cancel' ? 250 : 80
          return new Promise((resolve, reject) => {
            setTimeout(() => {
              request(target, { method: 'get', timeout: 5000 }, (err, resp, body) => {
                if (err) return reject(err)
                if (resp && resp.statusCode === 200 && body && body.url) return resolve(body.url)
                reject(new Error('failed'))
              })
            }, delayMs)
          })
        })
        send(EVENT_NAMES.inited, {
          status: true,
          sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k'] } }
        })
        """
        let source = UserApiSource(
            id: "js_timer_cleanup_test",
            name: "TimerCleanupJs",
            description: "",
            version: "1.0.0",
            author: "TestSuite",
            homepage: "",
            script: script,
            sourceUrl: nil,
            enabled: true,
            priority: 0,
            status: .ready
        )
        let runtime = LxJsRuntime(session: session, source: source)
        defer { runtime.destroy() }

        let initRes = await runtime.initialize(timeoutSeconds: 5.0)
        XCTAssertTrue(initRes.success)

        let cancelTrack = Track(id: "wy_timer_cancel", title: "Cancel", artist: "A", source: .wy, songmid: "1")
        let keepTrack = Track(id: "wy_timer_keep", title: "Keep", artist: "B", source: .wy, songmid: "2")

        let cancelTask = Task {
            await runtime.requestMusicUrl(track: cancelTrack, quality: .q320k, timeoutSeconds: 5.0)
        }
        let keepTask = Task {
            await runtime.requestMusicUrl(track: keepTrack, quality: .q320k, timeoutSeconds: 5.0)
        }

        try? await Task.sleep(nanoseconds: 40_000_000)
        cancelTask.cancel()
        let cancelRes = await cancelTask.value
        if case .success = cancelRes {
            XCTFail("Expected cancelled requestMusicUrl task to fail")
        }

        let keepRes = await keepTask.value
        let keepUrl = try keepRes.get()
        XCTAssertEqual(keepUrl, "https://mock.timer.test/keep.mp3")

        try? await Task.sleep(nanoseconds: 350_000_000)
        XCTAssertFalse(
            MockURLProtocol.requestedURLs.contains { $0.contains("should-not-fire") },
            "Pending JS timer for cancelled parent request must be cancelled and never fire"
        )
    }

    func testNetEasePlaylistAndLeaderboardUseEapiAndSurviveLinuxForward502() async {
        let playlistJson = """
        {
          "code": 200,
          "playlist": {
            "id": 19723756,
            "name": "飙升榜",
            "coverImgUrl": "http://p1.music.126.net/cover.jpg",
            "playCount": 1234567,
            "description": "每日飙升",
            "trackCount": 1,
            "creator": { "nickname": "网易云音乐" },
            "tracks": [
              {
                "id": 1001,
                "name": "飙升测试曲",
                "ar": [{ "name": "歌手甲" }],
                "al": { "id": 2001, "name": "专辑A", "picUrl": "http://p2.music.126.net/song.jpg" },
                "dt": 210000,
                "l": { "size": 3200000 },
                "h": { "size": 8400000 }
              }
            ],
            "trackIds": [{ "id": 1001 }]
          },
          "privileges": [
            { "id": 1001, "maxbr": 320000, "maxBrLevel": "exhigh" }
          ]
        }
        """

        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("linux/forward") {
                return MockHttpStub(statusCode: 502, body: Data("502 Bad Gateway".utf8))
            }
            if url.contains("/eapi/v6/playlist/detail") {
                return MockHttpStub(statusCode: 200, body: Data(playlistJson.utf8))
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: cfg)
        let aggregator = MusicAggregator(session: session)

        let board = aggregator.getLeaderboards(source: .wy)[0]
        let result = await aggregator.getLeaderboardDetail(board: board)

        switch result {
        case .success(let detail):
            XCTAssertEqual(detail.playlist.id, "19723756")
            XCTAssertEqual(detail.playlist.name, "飙升榜")
            XCTAssertEqual(detail.playlist.coverUrl, "https://p1.music.126.net/cover.jpg")
            XCTAssertEqual(detail.tracks.count, 1)
            XCTAssertEqual(detail.tracks[0].id, "wy_1001")
            XCTAssertEqual(detail.tracks[0].coverUrl, "https://p2.music.126.net/song.jpg")
        case .failure(let error):
            XCTFail("Expected eapi/v6 leaderboard load to succeed, got error: \(error)")
        }

        let requested = MockURLProtocol.requestedURLs
        XCTAssertTrue(requested.contains { $0.contains("/eapi/v6/playlist/detail") })
        XCTAssertFalse(requested.contains { $0.contains("linux/forward") })
    }

    func testNetEasePlaylistDetailFallsBackToEapiV3AndSongDetailHydration() async {
        let v3PlaylistJson = """
        {
          "code": 200,
          "playlist": {
            "id": 18428485896,
            "name": "回退测试歌单",
            "coverImgUrl": "http://p1.music.126.net/pl.jpg",
            "playCount": 5000,
            "description": "v3 fallback",
            "trackCount": 2,
            "creator": { "nickname": "测试用户" },
            "tracks": [
              {
                "id": 1001,
                "name": "直出曲目",
                "ar": [{ "name": "歌手1" }],
                "al": { "id": 2001, "name": "专辑1", "picUrl": "http://p2.music.126.net/a1.jpg" },
                "dt": 180000
              }
            ],
            "trackIds": [{ "id": 1001 }, { "id": 1002 }]
          },
          "privileges": [
            { "id": 1001, "maxbr": 320000, "maxBrLevel": "exhigh" }
          ]
        }
        """
        let eapiSongDetailJson = """
        {
          "code": 200,
          "songs": [
            {
              "id": 1002,
              "name": "补全曲目",
              "ar": [{ "name": "歌手2" }],
              "al": { "id": 2002, "name": "专辑2", "picUrl": "http://p2.music.126.net/a2.jpg" },
              "dt": 200000
            }
          ],
          "privileges": [
            { "id": 1002, "maxbr": 999000, "maxBrLevel": "lossless" }
          ]
        }
        """

        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("linux/forward") {
                return MockHttpStub(statusCode: 502, body: Data("502 Bad Gateway".utf8))
            }
            if url.contains("/eapi/v6/playlist/detail") {
                return MockHttpStub(statusCode: 502, body: Data("502".utf8))
            }
            if url.contains("/eapi/v3/playlist/detail") {
                return MockHttpStub(statusCode: 200, body: Data(v3PlaylistJson.utf8))
            }
            if url.contains("/weapi/v3/song/detail") {
                return MockHttpStub(statusCode: 502, body: Data("502".utf8))
            }
            if url.contains("/eapi/v3/song/detail") {
                return MockHttpStub(statusCode: 200, body: Data(eapiSongDetailJson.utf8))
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: cfg)
        let aggregator = MusicAggregator(session: session)

        let successResult = await aggregator.getPlaylistDetail(source: .wy, idOrUrl: "18428485896")
        switch successResult {
        case .success(let detail):
            XCTAssertEqual(detail.tracks.map(\.songmid), ["1001", "1002"])
            XCTAssertEqual(detail.playlist.trackCount, 2)
        case .failure(let error):
            XCTFail("Expected v3 playlist + eapi song hydration fallback to succeed, got \(error)")
        }

        let requested = MockURLProtocol.requestedURLs
        XCTAssertTrue(requested.contains { $0.contains("/eapi/v6/playlist/detail") })
        XCTAssertTrue(requested.contains { $0.contains("/eapi/v3/playlist/detail") })
        XCTAssertTrue(requested.contains { $0.contains("/weapi/v3/song/detail") })
        XCTAssertTrue(requested.contains { $0.contains("/eapi/v3/song/detail") })
        XCTAssertFalse(requested.contains { $0.contains("linux/forward") })

        // Verify clean failure when both v6 (non-200 code) and v3 (502) fail
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/eapi/v6/playlist/detail") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"code":500}"#.utf8))
            }
            return MockHttpStub(statusCode: 502, body: Data())
        }
        let failResult = await aggregator.getPlaylistDetail(source: .wy, idOrUrl: "18428485896")
        if case .success = failResult {
            XCTFail("Expected failure when both eapi v6 and v3 fail")
        }
    }

    @MainActor
    func testDiscoverStatePreservesSelectedPlatformAndCacheAcrossBackNavigation() async {
        let wyHotJson = """
        {
          "code": 200,
          "playlists": [
            {
              "id": "wy_p1",
              "name": "网易热歌",
              "coverImgUrl": "http://p1.music.126.net/wy.jpg",
              "playCount": 10000,
              "description": "",
              "trackCount": 10,
              "creator": { "nickname": "WY" }
            }
          ]
        }
        """
        let txHotJson = """
        {
          "playlist": {
            "data": {
              "v_playlist": [
                {
                  "tid": "tx_p1",
                  "title": "QQ热歌",
                  "cover_url_medium": "http://y.qq.com/tx.jpg",
                  "access_num": 50000,
                  "desc": "",
                  "creator_info": { "nick": "TX" },
                  "song_ids": [1, 2]
                }
              ]
            }
          }
        }
        """
        let kwHotJson = """
        {
          "data": {
            "data": [
              {
                "id": "kw_p1",
                "name": "酷我热歌",
                "img": "http://img.kuwo.cn/kw.jpg",
                "uname": "KW",
                "listencnt": 20000,
                "desc": "",
                "total": 15
              }
            ]
          }
        }
        """
        let sodaHotJson = """
        {
          "inner_block": [
            {
              "resources": [
                {
                  "entity": {
                    "playlist": {
                      "id": "soda_p1",
                      "title": "汽水热歌",
                      "url_cover": {
                        "uri": "ies-music/cover1.jpeg",
                        "template_prefix": "tplv-b829550vbb",
                        "urls": ["https://p3-luna.douyinpic.com/img/"]
                      },
                      "owner": { "public_name": "汽水官方" },
                      "stats": { "count_collected": 30000 },
                      "resource_cnt": { "track_cnt": 25 }
                    }
                  }
                }
              ]
            }
          ]
        }
        """

        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("music.163.com/weapi/playlist/list") {
                return MockHttpStub(statusCode: 200, body: Data(wyHotJson.utf8))
            }
            if url.contains("u.y.qq.com/cgi-bin/musicu.fcg") {
                return MockHttpStub(statusCode: 200, body: Data(txHotJson.utf8))
            }
            if url.contains("wapi.kuwo.cn/api/pc/classify/playlist/getRcmPlayList") {
                return MockHttpStub(statusCode: 200, body: Data(kwHotJson.utf8))
            }
            if url.contains("api.qishui.com/luna/pc/discover/mix") {
                return MockHttpStub(statusCode: 200, body: Data(sodaHotJson.utf8))
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        XCTAssertEqual(DiscoverState.supportedSources, [.wy, .tx, .kw, .soda])

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: cfg)
        let aggregator = MusicAggregator(session: session)
        let state = DiscoverState()

        XCTAssertEqual(state.selectedSource, .wy)
        await state.loadHotPlaylistsIfNeeded(aggregator: aggregator)
        XCTAssertEqual(state.hotPlaylists.map(\.id), ["wy_p1"])
        XCTAssertFalse(state.isLoading)

        // Switch to QQ Music (.tx), load, then simulate pop-back re-entry (force: false)
        state.selectSource(.tx)
        XCTAssertEqual(state.selectedSource, .tx)
        await state.loadHotPlaylistsIfNeeded(aggregator: aggregator)
        XCTAssertEqual(state.hotPlaylists.map(\.id), ["tx_p1"])
        let qqRequestsBeforePop = MockURLProtocol.requestedURLs.filter { $0.contains("u.y.qq.com") }.count

        await state.loadHotPlaylistsIfNeeded(aggregator: aggregator, force: false)
        XCTAssertEqual(state.selectedSource, .tx)
        XCTAssertEqual(state.hotPlaylists.map(\.id), ["tx_p1"])
        let qqRequestsAfterPop = MockURLProtocol.requestedURLs.filter { $0.contains("u.y.qq.com") }.count
        XCTAssertEqual(qqRequestsAfterPop, qqRequestsBeforePop, "Pop-back re-entry must reuse cached QQ playlists without duplicate HTTP requests")

        // Switch to Kuwo (.kw), load, simulate pop-back re-entry (force: false)
        state.selectSource(.kw)
        XCTAssertEqual(state.selectedSource, .kw)
        await state.loadHotPlaylistsIfNeeded(aggregator: aggregator)
        XCTAssertEqual(state.hotPlaylists.map(\.id), ["kw_p1"])
        let kwRequestsBeforePop = MockURLProtocol.requestedURLs.filter { $0.contains("wapi.kuwo.cn") }.count

        await state.loadHotPlaylistsIfNeeded(aggregator: aggregator, force: false)
        XCTAssertEqual(state.selectedSource, .kw)
        XCTAssertEqual(state.hotPlaylists.map(\.id), ["kw_p1"])
        let kwRequestsAfterPop = MockURLProtocol.requestedURLs.filter { $0.contains("wapi.kuwo.cn") }.count
        XCTAssertEqual(kwRequestsAfterPop, kwRequestsBeforePop, "Pop-back re-entry must reuse cached Kuwo playlists without duplicate HTTP requests")

        // Switch to Qishui (.soda), load, simulate pop-back re-entry (force: false) & force refresh
        state.selectSource(.soda)
        XCTAssertEqual(state.selectedSource, .soda)
        await state.loadHotPlaylistsIfNeeded(aggregator: aggregator)
        XCTAssertEqual(state.hotPlaylists.map(\.id), ["soda_p1"])
        let sodaRequestsBeforePop = MockURLProtocol.requestedURLs.filter { $0.contains("qishui.com/luna/pc/discover/mix") }.count
        XCTAssertEqual(sodaRequestsBeforePop, 2)

        await state.loadHotPlaylistsIfNeeded(aggregator: aggregator, force: false)
        XCTAssertEqual(state.selectedSource, .soda)
        XCTAssertEqual(state.hotPlaylists.map(\.id), ["soda_p1"])
        let sodaRequestsAfterPop = MockURLProtocol.requestedURLs.filter { $0.contains("qishui.com/luna/pc/discover/mix") }.count
        XCTAssertEqual(sodaRequestsAfterPop, sodaRequestsBeforePop, "Pop-back re-entry must reuse cached Qishui playlists")

        await state.loadHotPlaylistsIfNeeded(aggregator: aggregator, force: true)
        XCTAssertEqual(state.selectedSource, .soda)
        XCTAssertEqual(state.hotPlaylists.map(\.id), ["soda_p1"])
        let sodaRequestsAfterForce = MockURLProtocol.requestedURLs.filter { $0.contains("qishui.com/luna/pc/discover/mix") }.count
        XCTAssertEqual(sodaRequestsAfterForce, sodaRequestsBeforePop + 2)

        // Switch back to .tx -> cached immediately; manual force reload refreshes without resetting selectedSource
        state.selectSource(.tx)
        XCTAssertEqual(state.selectedSource, .tx)
        XCTAssertEqual(state.hotPlaylists.map(\.id), ["tx_p1"])
        await state.loadHotPlaylistsIfNeeded(aggregator: aggregator, force: true)
        XCTAssertEqual(state.selectedSource, .tx)
        XCTAssertEqual(state.hotPlaylists.map(\.id), ["tx_p1"])
        let qqRequestsAfterForce = MockURLProtocol.requestedURLs.filter { $0.contains("u.y.qq.com") }.count
        XCTAssertEqual(qqRequestsAfterForce, qqRequestsBeforePop + 1)

        // Unsupported source normalizes to .wy
        state.selectSource(.kg)
        XCTAssertEqual(state.selectedSource, .wy)

        // Stale async response guard: slow .soda load must not overwrite .tx selection/cache
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("qishui.com/luna/pc/discover/mix") {
                return MockHttpStub(statusCode: 200, body: Data(sodaHotJson.utf8), delaySeconds: 0.25)
            }
            if url.contains("u.y.qq.com/cgi-bin/musicu.fcg") {
                return MockHttpStub(statusCode: 200, body: Data(txHotJson.utf8))
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }
        let raceState = DiscoverState(initialSource: .soda)
        let slowTask = Task { @MainActor in
            await raceState.loadHotPlaylistsIfNeeded(aggregator: aggregator, force: true)
        }
        try? await Task.sleep(nanoseconds: 40_000_000)
        raceState.selectSource(.tx)
        await raceState.loadHotPlaylistsIfNeeded(aggregator: aggregator)
        await slowTask.value
        XCTAssertEqual(raceState.selectedSource, .tx)
        XCTAssertEqual(raceState.hotPlaylists.map(\.id), ["tx_p1"])
        XCTAssertNil(raceState.hotPlaylistsBySource[.soda], "Stale Qishui response must not pollute cache after switching away")
    }

    func testQishuiProviderParsingPaginationDirtyJsonAndSearchIsolation() async throws {
        let mixChannel0Json = """
        {
          "inner_block": [
            {
              "resources": [
                {
                  "entity": {
                    "playlist": {
                      "id": "pl_empty",
                      "title": "空歌单应过滤",
                      "resource_cnt": { "track_cnt": 0 }
                    }
                  }
                },
                {
                  "entity": {
                    "playlist": {
                      "id": 7096700219496368135,
                      "title": "汽水精选集",
                      "desc": "好听 &amp; 精选",
                      "url_cover": {
                        "uri": "ies-music/단체1.jpeg",
                        "urls": ["http://p3-luna.douyinpic.com/img/"]
                      },
                      "owner": { "public_name": "编辑部" },
                      "stats": { "count_collected": 125000 },
                      "resource_cnt": { "track_cnt": 2 }
                    }
                  }
                }
              ]
            }
          ]
        }
        """
        let mixChannel14Json = """
        {
          "inner_block": [
            null,
            {
              "resources": [
                {
                  "entity": {
                    "playlist": {
                      "id": "7096700219496368135",
                      "title": "重复歌单应去重",
                      "resource_cnt": { "track_cnt": 2 }
                    }
                  }
                },
                {
                  "entity": {
                    "playlist": {
                      "id": "pl_pop",
                      "title": "流行热歌",
                      "url_cover": {
                        "uri": "/ies-music/pop_cover.jpg",
                        "template_prefix": "tplv-custom123"
                      },
                      "owner": { "nickname": "汽水流行" },
                      "stats": { "count_played": 8800 },
                      "count_tracks": 10
                    }
                  }
                }
              ]
            }
          ]
        }
        """
        let playlistPage1Json = """
        {
          "playlist": {
            "id": "7096700219496368135",
            "title": "汽水精选集",
            "desc": "分页测试",
            "url_cover": { "uri": "ies-music/pl_cover.jpg" },
            "owner": { "public_name": "编辑部" },
            "stats": { "count_collected": 125000 }
          },
          "has_more": true,
          "next_cursor": "cursor_2",
          "media_resources": [
            null,
            {
              "entity": {
                "track_wrapper": {
                  "track": {
                    "id": 9001,
                    "name": "第一首",
                    "duration": 205000,
                    "artists": [null, { "name": "歌手A" }, { "name": "歌手B" }],
                    "album": {
                      "id": "alb_1",
                      "name": "专辑一",
                      "url_cover": { "uri": "ies-music/t1.jpg" }
                    },
                    "bit_rates": [
                      { "quality": "medium", "size": 3145728 },
                      { "quality": "lossless", "size": 31457280 }
                    ]
                  }
                }
              }
            }
          ]
        }
        """
        let playlistPage2Json = """
        {
          "has_more": true,
          "next_cursor": "cursor_2",
          "media_resources": [
            {
              "entity": {
                "track": {
                  "id": "9002",
                  "name": "第二首",
                  "duration": null,
                  "artists": null,
                  "album": null,
                  "bit_rates": null
                }
              }
            }
          ]
        }
        """
        let playlistFallbackGetJson = """
        {
          "playlist": {
            "id": "7096700219496368999",
            "title": "首页回退歌单",
            "url_cover": { "uri": "ies-music/fallback_pl.jpg" }
          },
          "has_more": true,
          "next_cursor": "cursor_post",
          "media_resources": []
        }
        """
        let playlistFallbackPostJson = """
        {
          "playlist": {
            "id": "7096700219496368999",
            "title": "首页回退歌单",
            "url_cover": { "uri": "ies-music/fallback_pl.jpg" }
          },
          "has_more": true,
          "next_cursor": "cursor_empty_page",
          "media_resources": [
            {
              "entity": {
                "track": {
                  "id": "9901",
                  "name": "回退首曲",
                  "duration": 210000,
                  "artists": [{ "name": "回退歌手" }],
                  "bit_rates": [
                    { "quality": "hi_res", "size": 52428800 },
                    { "quality": "lossless", "size": 31457280 },
                    { "quality": "highest", "size": 6291456 },
                    { "quality": "higher", "size": 3145728 },
                    { "quality": "medium", "size": 1572864 }
                  ]
                }
              }
            }
          ]
        }
        """
        let playlistEmptyPageJson = """
        {
          "has_more": true,
          "next_cursor": "cursor_never_fetched",
          "media_resources": []
        }
        """
        let chartFallbackJson = """
        {
          "chart": {
            "id": "7036274230471712007",
            "title": "汽水热歌榜",
            "style": { "desc": "每周四更新" },
            "track_ranks": [
              {
                "track": {
                  "id": "8801",
                  "name": "榜单金曲",
                  "duration": 190000,
                  "artists": [{ "name": "榜首歌手" }],
                  "album": {
                    "name": "榜单专辑",
                    "url_cover": {
                      "uri": "ies-music/chart_track.png",
                      "template_prefix": "tplv-b829550vbb"
                    }
                  },
                  "bit_rates": [{ "quality": "hi_res" }]
                }
              }
            ]
          }
        }
        """
        let seoTrackJson = """
        {
          "lyric": {
            "content": "[00:02.50]<0,300,0>汽<300,300,0>水<600,400,0>词"
          }
        }
        """

        let mixBodies = SendableStringLog()
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            let bodyText = readRequestBodyText(req)
            if url.contains("api.qishui.com/luna/pc/discover/mix") {
                mixBodies.append(bodyText)
                if bodyText.contains("\"14\"") {
                    return MockHttpStub(statusCode: 200, body: Data(mixChannel14Json.utf8))
                }
                return MockHttpStub(statusCode: 200, body: Data(mixChannel0Json.utf8))
            }
            if url.contains("api.qishui.com/luna/pc/playlist/detail") {
                if url.contains("playlist_id=7096700219496368999") {
                    if url.contains("cursor=cursor_empty_page") {
                        return MockHttpStub(statusCode: 200, body: Data(playlistEmptyPageJson.utf8))
                    }
                    return MockHttpStub(statusCode: 200, body: Data(playlistFallbackGetJson.utf8))
                }
                if url.contains("cursor=cursor_2") {
                    return MockHttpStub(statusCode: 200, body: Data(playlistPage2Json.utf8))
                }
                return MockHttpStub(statusCode: 200, body: Data(playlistPage1Json.utf8))
            }
            if url.contains("api.qishui.com/luna/playlist/detail") {
                if bodyText.contains("7096700219496368999") && !bodyText.contains("cursor_empty_page") {
                    return MockHttpStub(statusCode: 200, body: Data(playlistFallbackPostJson.utf8))
                }
                return MockHttpStub(statusCode: 200, body: Data(playlistEmptyPageJson.utf8))
            }
            if url.contains("api.qishui.com/luna/pc/charts/") {
                return MockHttpStub(statusCode: 502, body: Data())
            }
            if url.contains("api5-lf.qishui.com/luna/charts/") {
                return MockHttpStub(statusCode: 200, body: Data(chartFallbackJson.utf8))
            }
            if url.contains("beta-luna.douyin.com/luna/h5/seo_track") {
                return MockHttpStub(statusCode: 200, body: Data(seoTrackJson.utf8))
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: cfg)
        let aggregator = MusicAggregator(session: session)

        // 1. Hot playlists: merged channels 0 & 14, filtered trackCount > 0, deduped, encoded non-ASCII cover URI
        let hot = await aggregator.getHotPlaylists(source: .soda)
        XCTAssertEqual(hot.map(\.id), ["7096700219496368135", "pl_pop"])
        XCTAssertEqual(mixBodies.values.count, 2)
        for body in mixBodies.values {
            let parsedBody = JsonSafe.parseObject(body)
            XCTAssertEqual(JsonSafe.asString(parsedBody?["block_type"]), "discover_playlist_mix")
            XCTAssertEqual(JsonSafe.asInt(parsedBody?["count"]), 20)
        }
        XCTAssertEqual(hot[0].name, "汽水精选集")
        XCTAssertEqual(hot[0].description, "好听 & 精选")
        XCTAssertEqual(hot[0].playCount, "12.5万")
        XCTAssertTrue(hot[0].coverUrl.hasPrefix("https://p3-luna.douyinpic.com/img/ies-music/"))
        XCTAssertTrue(hot[0].coverUrl.contains("~tplv-b829550vbb-resize:500:500.png"))
        XCTAssertFalse(hot[0].coverUrl.contains("단체"))
        XCTAssertEqual(
            hot[1].coverUrl,
            "https://p3-luna.douyinpic.com/img/ies-music/pop_cover.jpg~tplv-custom123-resize:500:500.png"
        )

        // Never emit bare /img/{uri} and percent-encode non-ASCII in /img/ URL fallback
        XCTAssertNil(QishuiProvider.buildCoverUrl(from: ["urls": ["https://p3-luna.douyinpic.com/img/"]]))
        XCTAssertEqual(
            QishuiProvider.buildCoverUrl(from: ["urls": ["http://p3-luna.douyinpic.com/img/ies-music/단체 1.jpeg"]]),
            "https://p3-luna.douyinpic.com/img/ies-music/%EB%8B%A8%EC%B2%B4%201.jpeg~tplv-b829550vbb-resize:500:500.png"
        )

        // 2. Playlist detail: cursor pagination + repeated-cursor cycle guard + dirty JSON survival
        let detailRes = await aggregator.getPlaylistDetail(source: .soda, idOrUrl: "https://music.douyin.com/qishui/playlist/7096700219496368135")
        let detail = try detailRes.get()
        XCTAssertEqual(detail.playlist.source, .soda)
        XCTAssertEqual(detail.playlist.trackCount, 2)
        XCTAssertEqual(detail.tracks.map(\.id), ["soda_9001", "soda_9002"])
        XCTAssertEqual(detail.tracks[0].artist, "歌手A / 歌手B")
        XCTAssertEqual(detail.tracks[0].artistNames, ["歌手A", "歌手B"])
        XCTAssertEqual(detail.tracks[0].qualities.map(\.type), ["128k", "flac"])
        XCTAssertEqual(detail.tracks[1].artist, "未知歌手")
        XCTAssertEqual(detail.tracks[1].album, "")
        XCTAssertTrue(detail.tracks[1].qualities.isEmpty, "Missing/null bit_rates should return empty qualities")

        // 2b. Page-1 GET returning playlist metadata + empty media_resources falls back to POST /luna/playlist/detail
        // and stops pagination when subsequent page adds 0 tracks; bit_rates map higher->128k, highest->320k in canonical order
        let fallbackDetailRes = await aggregator.getPlaylistDetail(source: .soda, idOrUrl: "7096700219496368999")
        let fallbackDetail = try fallbackDetailRes.get()
        XCTAssertEqual(fallbackDetail.tracks.map(\.id), ["soda_9901"])
        XCTAssertEqual(fallbackDetail.tracks[0].qualities.map(\.type), ["128k", "320k", "flac", "flac24bit"])
        XCTAssertFalse(MockURLProtocol.requestedURLs.contains { $0.contains("cursor_never_fetched") })

        let qishuiProvider = QishuiProvider(session: session)
        let higherVsHighestTrack = qishuiProvider.parseTrackObj([
            "id": "9902",
            "name": "音质映射验证",
            "bit_rates": [
                ["quality": "highest", "size": 6_291_456],
                ["quality": "higher", "size": 3_145_728]
            ]
        ])
        XCTAssertEqual(higherVsHighestTrack?.qualities.map(\.type), ["128k", "320k"])
        XCTAssertEqual(higherVsHighestTrack?.qualities.map(\.size), ["3.0MB", "6.0MB"])

        // 3. Charts: 4 official boards & fallback endpoint
        let boards = aggregator.getLeaderboards(source: .soda)
        XCTAssertEqual(boards.map(\.bangId), [
            "7036274230471712007",
            "7060812597884869927",
            "7061475546400005410",
            "7415959718721494311"
        ])
        let boardDetail = try (await aggregator.getLeaderboardDetail(board: boards[0])).get()
        XCTAssertEqual(boardDetail.tracks.first?.id, "soda_8801")
        XCTAssertEqual(boardDetail.tracks.first?.qualities.map(\.type), ["flac24bit"])

        // 4. Lyrics fetch & <...> tag stripping
        let lyrics = await aggregator.fetchLyrics(for: boardDetail.tracks[0])
        XCTAssertEqual(lyrics.lines.count, 1)
        XCTAssertEqual(lyrics.lines[0].text, "汽水词")

        // 5. Search isolation: searchSinglePlatform(.soda), searchAggregated, findAlternativeTracks never query Qishui
        let beforeSearchRequests = MockURLProtocol.requestedURLs.count
        let directSodaSearch = await aggregator.searchSinglePlatform(source: .soda, query: "晴天")
        XCTAssertTrue(directSodaSearch.isEmpty)
        XCTAssertEqual(MockURLProtocol.requestedURLs.count, beforeSearchRequests)

        _ = await aggregator.searchAggregated(query: "晴天")
        _ = await aggregator.findAlternativeTracks(
            for: Track(id: "wy_probe", title: "晴天", artist: "周杰伦", source: .wy, songmid: "1"),
            allowedPlatformCodes: ["wy", "tx", "kw", "kg", "soda"]
        )
        let searchUrls = MockURLProtocol.requestedURLs.dropFirst(beforeSearchRequests)
        XCTAssertFalse(searchUrls.contains { $0.contains("qishui.com") || $0.contains("douyin.com") })
    }

    @MainActor
    func testQishuiPlaybackCrossPlatformFallbackAndUnsupportedFastFail() async throws {
        let weapiSearchJson = """
        {
          "code": 200,
          "result": {
            "songs": [
              {
                "id": 556677,
                "name": "汽水热曲",
                "ar": [{ "name": "汽水歌手" }],
                "al": { "id": 10, "name": "测试专辑", "picUrl": "https://p1.music.126.net/a.jpg" },
                "dt": 180000
              }
            ]
          }
        }
        """

        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("music.163.com/weapi/cloudsearch/get/web") {
                return MockHttpStub(statusCode: 200, body: Data(weapiSearchJson.utf8))
            }
            if url.contains("mock.qishui.fallback/wy") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.qishui.fallback/stream.mp3"}"#.utf8))
            }
            if url.contains("mock.qishui.fallback/stream.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Length": "4096"],
                    body: Data(repeating: 0x44, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment(autoSkipDelayNs: 20_000_000)
        let player = env.player
        defer { player.clearQueue() }

        _ = try await importAndWaitReady(
            makeHttpScript(name: "WyOnlySource", requestUrlExpr: "'https://mock.qishui.fallback/' + info.musicInfo.source"),
            into: env.userApi
        )

        let sodaTrack0 = Track(
            id: "soda_101",
            title: "汽水热曲",
            artist: "汽水歌手",
            source: .soda,
            songmid: "101",
            durationMs: 180_000
        )
        let sodaTrack1 = Track(
            id: "soda_102",
            title: "第二首汽水",
            artist: "汽水歌手",
            source: .soda,
            songmid: "102",
            durationMs: 180_000
        )

        // 1. allowCrossPlatformFallback = true -> resolves via WY alternative match
        let fallbackRes = await env.userApi.resolveStream(
            track: sodaTrack0,
            preferredQuality: .q320k,
            allowCrossPlatformFallback: true
        )
        let resolved = try fallbackRes.get()
        XCTAssertTrue(resolved.switchedPlatform)
        XCTAssertEqual(resolved.resolvedTrack.source, .wy)
        XCTAssertEqual(resolved.resolvedTrack.songmid, "556677")
        XCTAssertEqual(resolved.url, "https://mock.qishui.fallback/stream.mp3")

        // 2. allowCrossPlatformFallback = true but no match on WY/TX/KW/KG -> explicit message
        MockURLProtocol.configure { _ in MockHttpStub(statusCode: 404, body: Data()) }
        let noMatchRes = await env.userApi.resolveStream(
            track: sodaTrack0,
            preferredQuality: .q320k,
            allowCrossPlatformFallback: true
        )
        if case .failure(let err) = noMatchRes {
            XCTAssertEqual(
                err.localizedDescription,
                "当前自定义音源不支持汽水音乐，且暂未在其他平台匹配到《汽水热曲》"
            )
        } else {
            XCTFail("Expected failure when no cross-platform match exists")
        }

        // 2b. PlayerController-level stop with autoFallbackSource = true and no cross-platform match
        // must preserve the explicit Qishui unsupported message (1-track queue & sequential boundary)
        var uiEvents: [PlayerUiEvent] = []
        let bag = player.events.sink { uiEvents.append($0) }
        defer { bag.cancel() }

        env.settingsStore.update { $0.autoFallbackSource = true }
        player.playTracks([sodaTrack0], startIndex: 0)
        let receivedSingleStopMsg = await waitUntilOnMain(timeoutSeconds: 5.0) {
            uiEvents.contains {
                $0.message == "当前自定义音源不支持汽水音乐，且暂未在其他平台匹配到《汽水热曲》"
            } && !player.state.isBuffering
        }
        XCTAssertTrue(receivedSingleStopMsg)
        XCTAssertFalse(player.state.isPlaying)

        uiEvents.removeAll()
        player.cycleRepeatMode() // .listLoop -> .sequential
        XCTAssertEqual(player.state.repeatMode, .sequential)
        player.playTracks([sodaTrack0, sodaTrack1], startIndex: 1)
        let receivedBoundaryStopMsg = await waitUntilOnMain(timeoutSeconds: 5.0) {
            uiEvents.contains {
                $0.message == "当前自定义音源不支持汽水音乐，且暂未在其他平台匹配到《第二首汽水》"
            } && !player.state.isBuffering
        }
        XCTAssertTrue(receivedBoundaryStopMsg)
        XCTAssertFalse(player.state.isPlaying)
        player.cycleRepeatMode() // .shuffle
        player.cycleRepeatMode() // .singleLoop
        player.cycleRepeatMode() // .listLoop

        // 3. allowCrossPlatformFallback = false -> fast-fails with zero search requests and no playlist auto-skip
        let beforeDisabledRequests = MockURLProtocol.requestedURLs.count
        let disabledRes = await env.userApi.resolveStream(
            track: sodaTrack0,
            preferredQuality: .q320k,
            allowCrossPlatformFallback: false
        )
        if case .failure(let err) = disabledRes {
            XCTAssertEqual(
                err.localizedDescription,
                "当前自定义音源不支持汽水音乐，请在设置开启「无感自动换源兜底」或导入支持汽水音乐的音源"
            )
        } else {
            XCTFail("Expected fast-fail when auto-fallback is disabled")
        }
        XCTAssertEqual(MockURLProtocol.requestedURLs.count, beforeDisabledRequests)

        uiEvents.removeAll()
        env.settingsStore.update { $0.autoFallbackSource = false }
        player.playTracks([sodaTrack0, sodaTrack1], startIndex: 0)
        let receivedUnsupportedEvent = await waitUntilOnMain(timeoutSeconds: 5.0) {
            uiEvents.contains { $0.message.contains("当前自定义音源不支持汽水音乐") }
        }
        XCTAssertTrue(receivedUnsupportedEvent)
        try? await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(player.state.currentIndex, 0, "Unsupported Qishui track with fallback disabled must not auto-skip")
        XCTAssertFalse(player.state.isPlaying)
    }

    // MARK: - Weak-Network Auto-Resume Parity

    @MainActor
    func testOfflineFailureAutoResumesFromSavedPositionWhenConnectivityRestored() async throws {
        let onlineFlag = SendableOnlineFlag(false)
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("mock.autoresume.test/resolve") {
                if !onlineFlag.isOnline {
                    return MockHttpStub(
                        error: NSError(
                            domain: NSURLErrorDomain,
                            code: NSURLErrorNotConnectedToInternet,
                            userInfo: [NSLocalizedDescriptionKey: "网络连接已断开"]
                        )
                    )
                }
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.autoresume.test/stream.mp3"}"#.utf8)
                )
            }
            if url.contains("mock.autoresume.test/stream.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Length": "4096"],
                    body: Data(repeating: 0x33, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment(isConnected: false, autoSkipDelayNs: 20_000_000)
        defer { env.player.clearQueue() }
        let source = try await importAndWaitReady(
            makeHttpScript(name: "AutoResumeSource", requestUrlExpr: "'https://mock.autoresume.test/resolve'"),
            into: env.userApi
        )

        let track0 = makeTrack(0)
        let track1 = makeTrack(1)
        let savedPositionMs: Int64 = 37_500
        let sessionDir = env.tempDir.appendingPathComponent("autoresume_session", isDirectory: true)
        let sessionStore = PlaybackSessionStore(baseDirectory: sessionDir)
        sessionStore.saveQueueAndCursor(
            queue: [track0, track1],
            queueSource: nil,
            currentIndex: 0,
            positionMs: savedPositionMs,
            durationMs: 180_000,
            repeatMode: .listLoop,
            activeQualityBadge: "HQ",
            activeProviderName: nil,
            synchronous: true
        )

        let clock = SendableClockBox(10_000)
        let resumePlayer = PlayerController(
            networkAdvisor: env.advisor,
            audioCacheManager: env.audioCache,
            settingsStore: env.settingsStore,
            libraryStore: env.libraryStore,
            playbackSessionStore: sessionStore,
            userApiManager: env.userApi,
            musicAggregator: MusicAggregator(session: env.session),
            downloadManager: DownloadManager(
                libraryStore: env.libraryStore,
                session: env.session,
                userApiManager: env.userApi
            ),
            autoSkipDelayNs: 20_000_000,
            monotonicNowMs: { clock.nowMs }
        )
        defer { resumePlayer.clearQueue() }

        let restored = await waitUntilOnMain(timeoutSeconds: 3.0) {
            resumePlayer.state.queue.count == 2 &&
                resumePlayer.state.currentIndex == 0 &&
                resumePlayer.progress.positionMs == savedPositionMs
        }
        XCTAssertTrue(restored)

        var uiEvents: [PlayerUiEvent] = []
        let bag = resumePlayer.events.sink { uiEvents.append($0) }
        defer { bag.cancel() }

        // Start playback while offline -> must stop cleanly on track 0 and arm pending auto-resume
        resumePlayer.togglePlayPause()
        let armedOffline = await waitUntilOnMain(timeoutSeconds: 6.0) {
            uiEvents.contains { $0.message == "网络波动导致播放中断，2 分钟内恢复网络将自动续播" } &&
                !resumePlayer.state.isBuffering &&
                !resumePlayer.state.isPlaying
        }
        XCTAssertTrue(armedOffline)
        XCTAssertEqual(resumePlayer.state.currentIndex, 0)
        XCTAssertEqual(resumePlayer.state.currentTrack?.id, track0.id)
        XCTAssertFalse(uiEvents.contains { $0.message.contains("已自动跳至下一首") })

        // Connectivity returns within 2-minute window -> automatically resumes same track from saved position
        clock.nowMs = 10_000 + 60_000
        let resolveRequestsBefore = MockURLProtocol.requestedURLs.filter {
            $0.contains("mock.autoresume.test/resolve")
        }.count
        onlineFlag.isOnline = true
        env.advisor.simulateConnectivityChangeForTesting(isConnected: true)

        let autoResumed = await waitUntilOnMain(timeoutSeconds: 6.0) {
            uiEvents.contains { $0.message == "网络已恢复，正在自动续播…" } &&
                resumePlayer.state.activeProviderName == source.name
        }
        XCTAssertTrue(autoResumed)
        XCTAssertEqual(resumePlayer.state.currentIndex, 0)
        XCTAssertEqual(resumePlayer.state.currentTrack?.id, track0.id)
        XCTAssertEqual(resumePlayer.state.activeStreamSourceId, source.id)
        XCTAssertEqual(resumePlayer.state.positionMs, savedPositionMs)
        XCTAssertEqual(resumePlayer.progress.positionMs, savedPositionMs)
        let resolveRequestsAfter = MockURLProtocol.requestedURLs.filter {
            $0.contains("mock.autoresume.test/resolve")
        }.count
        XCTAssertGreaterThan(resolveRequestsAfter, resolveRequestsBefore)
    }

    @MainActor
    func testManualPauseExpiryAndRouteDisconnectDisarmPendingNetworkAutoResume() async throws {
        let onlineFlag = SendableOnlineFlag(false)
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("mock.disarm.test/resolve") {
                if !onlineFlag.isOnline {
                    return MockHttpStub(
                        error: NSError(
                            domain: NSURLErrorDomain,
                            code: NSURLErrorNotConnectedToInternet,
                            userInfo: [NSLocalizedDescriptionKey: "网络连接已断开"]
                        )
                    )
                }
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.disarm.test/stream.mp3"}"#.utf8)
                )
            }
            if url.contains("mock.disarm.test/stream.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Length": "4096"],
                    body: Data(repeating: 0x22, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment(isConnected: false, autoSkipDelayNs: 20_000_000)
        defer { env.player.clearQueue() }
        _ = try await importAndWaitReady(
            makeHttpScript(name: "DisarmSource", requestUrlExpr: "'https://mock.disarm.test/resolve'"),
            into: env.userApi
        )

        let clock = SendableClockBox(50_000)
        let sessionStore = PlaybackSessionStore(
            baseDirectory: env.tempDir.appendingPathComponent("disarm_session", isDirectory: true)
        )
        let player = PlayerController(
            networkAdvisor: env.advisor,
            audioCacheManager: env.audioCache,
            settingsStore: env.settingsStore,
            libraryStore: env.libraryStore,
            playbackSessionStore: sessionStore,
            userApiManager: env.userApi,
            musicAggregator: MusicAggregator(session: env.session),
            downloadManager: DownloadManager(
                libraryStore: env.libraryStore,
                session: env.session,
                userApiManager: env.userApi
            ),
            autoSkipDelayNs: 20_000_000,
            monotonicNowMs: { clock.nowMs }
        )
        defer { player.clearQueue() }

        var uiEvents: [PlayerUiEvent] = []
        let bag = player.events.sink { uiEvents.append($0) }
        defer { bag.cancel() }

        let tracks = [makeTrack(0), makeTrack(1)]

        // 1. Calling pause() disarms pending network recovery
        player.playTracks(tracks, startIndex: 0)
        let armed1 = await waitUntilOnMain(timeoutSeconds: 6.0) {
            uiEvents.contains { $0.message == "网络波动导致播放中断，2 分钟内恢复网络将自动续播" } &&
                !player.state.isBuffering &&
                !player.state.isPlaying
        }
        XCTAssertTrue(armed1)

        player.pause()
        let requestsBeforeReconnect1 = MockURLProtocol.requestedURLs.filter {
            $0.contains("mock.disarm.test/resolve")
        }.count
        onlineFlag.isOnline = true
        env.advisor.simulateConnectivityChangeForTesting(isConnected: true)
        try? await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertFalse(uiEvents.contains { $0.message == "网络已恢复，正在自动续播…" })
        XCTAssertEqual(
            MockURLProtocol.requestedURLs.filter { $0.contains("mock.disarm.test/resolve") }.count,
            requestsBeforeReconnect1
        )
        XCTAssertFalse(player.state.isPlaying)
        XCTAssertFalse(player.state.isBuffering)

        // 2. Exceeding the 2-minute window disarms pending network recovery
        uiEvents.removeAll()
        onlineFlag.isOnline = false
        env.advisor.simulateConnectivityChangeForTesting(isConnected: false)
        player.playTracks(tracks, startIndex: 0)
        let armed2 = await waitUntilOnMain(timeoutSeconds: 6.0) {
            uiEvents.contains { $0.message == "网络波动导致播放中断，2 分钟内恢复网络将自动续播" } &&
                !player.state.isBuffering &&
                !player.state.isPlaying
        }
        XCTAssertTrue(armed2)

        clock.nowMs += PlaybackRecoveryPolicy.networkAutoResumeWindowMs + 1
        let requestsBeforeReconnect2 = MockURLProtocol.requestedURLs.filter {
            $0.contains("mock.disarm.test/resolve")
        }.count
        onlineFlag.isOnline = true
        env.advisor.simulateConnectivityChangeForTesting(isConnected: true)
        try? await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertFalse(uiEvents.contains { $0.message == "网络已恢复，正在自动续播…" })
        XCTAssertEqual(
            MockURLProtocol.requestedURLs.filter { $0.contains("mock.disarm.test/resolve") }.count,
            requestsBeforeReconnect2
        )
        XCTAssertFalse(player.state.isPlaying)

        // 3. Bluetooth / headphone disconnect (.oldDeviceUnavailable) disarms pending network recovery
        uiEvents.removeAll()
        onlineFlag.isOnline = false
        env.advisor.simulateConnectivityChangeForTesting(isConnected: false)
        player.playTracks(tracks, startIndex: 0)
        let armed3 = await waitUntilOnMain(timeoutSeconds: 6.0) {
            uiEvents.contains { $0.message == "网络波动导致播放中断，2 分钟内恢复网络将自动续播" } &&
                !player.state.isBuffering &&
                !player.state.isPlaying
        }
        XCTAssertTrue(armed3)

        NotificationCenter.default.post(
            name: AVAudioSession.routeChangeNotification,
            object: nil,
            userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue]
        )
        try? await Task.sleep(nanoseconds: 60_000_000)

        let requestsBeforeReconnect3 = MockURLProtocol.requestedURLs.filter {
            $0.contains("mock.disarm.test/resolve")
        }.count
        onlineFlag.isOnline = true
        env.advisor.simulateConnectivityChangeForTesting(isConnected: true)
        try? await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertFalse(uiEvents.contains { $0.message == "网络已恢复，正在自动续播…" })
        XCTAssertEqual(
            MockURLProtocol.requestedURLs.filter { $0.contains("mock.disarm.test/resolve") }.count,
            requestsBeforeReconnect3
        )
        XCTAssertFalse(player.state.isPlaying)
    }

    @MainActor
    func testSeekWhileOfflineArmedUpdatesAutoResumePosition() async throws {
        let onlineFlag = SendableOnlineFlag(false)
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("mock.seekresume.test/resolve") {
                if !onlineFlag.isOnline {
                    return MockHttpStub(
                        error: NSError(
                            domain: NSURLErrorDomain,
                            code: NSURLErrorNotConnectedToInternet,
                            userInfo: [NSLocalizedDescriptionKey: "网络连接已断开"]
                        )
                    )
                }
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.seekresume.test/stream.mp3"}"#.utf8)
                )
            }
            if url.contains("mock.seekresume.test/stream.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Length": "4096"],
                    body: Data(repeating: 0x11, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment(isConnected: false, autoSkipDelayNs: 20_000_000)
        defer { env.player.clearQueue() }
        let source = try await importAndWaitReady(
            makeHttpScript(name: "SeekResumeSource", requestUrlExpr: "'https://mock.seekresume.test/resolve'"),
            into: env.userApi
        )

        var uiEvents: [PlayerUiEvent] = []
        let bag = env.player.events.sink { uiEvents.append($0) }
        defer { bag.cancel() }

        let track0 = makeTrack(0)
        env.player.playTracks([track0], startIndex: 0)
        let armed = await waitUntilOnMain(timeoutSeconds: 6.0) {
            uiEvents.contains { $0.message == "网络波动导致播放中断，2 分钟内恢复网络将自动续播" } &&
                !env.player.state.isBuffering &&
                !env.player.state.isPlaying
        }
        XCTAssertTrue(armed)

        // Manual seek while offline-armed must update the pending auto-resume target position
        let targetSeekMs: Int64 = 88_000
        env.player.seek(to: targetSeekMs)
        XCTAssertEqual(env.player.state.positionMs, targetSeekMs)
        XCTAssertEqual(env.player.progress.positionMs, targetSeekMs)

        onlineFlag.isOnline = true
        env.advisor.simulateConnectivityChangeForTesting(isConnected: true)

        let autoResumed = await waitUntilOnMain(timeoutSeconds: 6.0) {
            uiEvents.contains { $0.message == "网络已恢复，正在自动续播…" } &&
                env.player.state.activeProviderName == source.name
        }
        XCTAssertTrue(autoResumed)
        XCTAssertEqual(env.player.state.currentTrack?.id, track0.id)
        XCTAssertEqual(env.player.state.positionMs, targetSeekMs)
        XCTAssertEqual(env.player.progress.positionMs, targetSeekMs)
    }

    // MARK: - VIP Trial Preview / Truncated Stream Defense

    @MainActor
    func testProbeRejectsThirtySecondVipPreviewAndBackupSourceWinsRace() async throws {
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/preview-api") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.preview.test/vip-30s.mp3"}"#.utf8),
                    delaySeconds: 0.01
                )
            }
            if url.contains("/backup-api") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.preview.test/full.flac"}"#.utf8),
                    delaySeconds: 0.08
                )
            }
            if url.contains("/vip-30s.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: [
                        "Content-Type": "audio/mpeg",
                        "Content-Length": "128",
                        "Content-Range": "bytes 0-127/480640"
                    ],
                    body: Data(repeating: 0x11, count: 128)
                )
            }
            if url.contains("/full.flac") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: [
                        "Content-Type": "audio/flac",
                        "Content-Length": "128",
                        "Content-Range": "bytes 0-127/28500000"
                    ],
                    body: Data(repeating: 0x22, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment()
        defer { env.player.clearQueue() }

        let previewSource = try await importAndWaitReady(
            makeHttpScript(name: "VipPreviewPriority0", requestUrlExpr: "'https://mock.preview.test/preview-api'"),
            into: env.userApi
        )
        let backupSource = try await importAndWaitReady(
            makeHttpScript(name: "FullBackupPriority1", requestUrlExpr: "'https://mock.preview.test/backup-api'"),
            into: env.userApi
        )
        XCTAssertLessThan(previewSource.priority, backupSource.priority)

        // 1. Full-length 273.96s track (情非得已): fast 480KB preview from Priority #0 MUST be rejected
        // so Priority #1's 28.5MB full FLAC wins the race.
        let fullLengthTrack = Track(
            id: "wy_273960",
            title: "情非得已",
            artist: "庾澄庆",
            source: .wy,
            songmid: "273960",
            durationMs: 273_960,
            qualities: [QualityInfo(type: "128k"), QualityInfo(type: "320k"), QualityInfo(type: "flac")]
        )
        let fullRes = await env.userApi.resolveStream(
            track: fullLengthTrack,
            preferredQuality: .flac,
            allowCrossPlatformFallback: false
        )
        let resolvedFull = try fullRes.get()
        XCTAssertEqual(resolvedFull.sourceId, backupSource.id)
        XCTAssertEqual(resolvedFull.url, "https://mock.preview.test/full.flac")
        XCTAssertEqual(resolvedFull.quality, .flac)
        XCTAssertTrue(
            MockURLProtocol.requestedURLs.contains { $0.contains("/vip-30s.mp3") },
            "Expected Priority #0 preview URL to be probed and rejected rather than skipped"
        )

        // 2. Genuine 45s short track: 480KB stream MUST be accepted without false positive.
        let shortTrack = Track(
            id: "wy_45000",
            title: "间奏短曲",
            artist: "测试歌手",
            source: .wy,
            songmid: "45000",
            durationMs: 45_000,
            qualities: [QualityInfo(type: "128k"), QualityInfo(type: "320k"), QualityInfo(type: "flac")]
        )
        let shortRes = await env.userApi.resolveStream(
            track: shortTrack,
            preferredQuality: .flac,
            allowCrossPlatformFallback: false,
            preferredSourceId: previewSource.id
        )
        let resolvedShort = try shortRes.get()
        XCTAssertEqual(resolvedShort.sourceId, previewSource.id)
        XCTAssertEqual(resolvedShort.url, "https://mock.preview.test/vip-30s.mp3")
    }

    @MainActor
    func testProbeBinaryHeaderRejectsFlacAndWildcardXingPreviewAndBackupWins() async throws {
        func makeFlacHeader(sampleRateHz: Int, totalSamples: Int64) -> Data {
            var bytes = [UInt8](repeating: 0, count: 42)
            bytes[0] = 0x66; bytes[1] = 0x4C; bytes[2] = 0x61; bytes[3] = 0x43
            bytes[4] = 0x00; bytes[5] = 0x00; bytes[6] = 0x00; bytes[7] = 0x22
            bytes[18] = UInt8((sampleRateHz >> 12) & 0xFF)
            bytes[19] = UInt8((sampleRateHz >> 4) & 0xFF)
            let srLowNibble: Int = (sampleRateHz & 0x0F) << 4
            bytes[20] = UInt8(srLowNibble | 0x02)
            let totalSamplesTop4: Int = Int((totalSamples >> 32) & 0x0F)
            bytes[21] = UInt8(0xF0 | totalSamplesTop4)
            bytes[22] = UInt8((totalSamples >> 24) & 0xFF)
            bytes[23] = UInt8((totalSamples >> 16) & 0xFF)
            bytes[24] = UInt8((totalSamples >> 8) & 0xFF)
            bytes[25] = UInt8(totalSamples & 0xFF)
            return Data(bytes)
        }

        func makeMp3InfoFrame(totalFrames: UInt32) -> Data {
            var bytes = [UInt8](repeating: 0, count: 417)
            bytes[0] = 0xFF; bytes[1] = 0xFB; bytes[2] = 0x90; bytes[3] = 0x00 // MPEG-1 L3 128k 44.1k stereo
            let xingOffset = 36
            bytes[xingOffset] = 0x49; bytes[xingOffset + 1] = 0x6E
            bytes[xingOffset + 2] = 0x66; bytes[xingOffset + 3] = 0x6F // "Info"
            bytes[xingOffset + 7] = 0x01 // flags: frames present
            bytes[xingOffset + 8] = UInt8((totalFrames >> 24) & 0xFF)
            bytes[xingOffset + 9] = UInt8((totalFrames >> 16) & 0xFF)
            bytes[xingOffset + 10] = UInt8((totalFrames >> 8) & 0xFF)
            bytes[xingOffset + 11] = UInt8(totalFrames & 0xFF)
            return Data(bytes)
        }

        let flac30sBody = makeFlacHeader(sampleRateHz: 44_100, totalSamples: 1_323_000)
        let flacFullBody = makeFlacHeader(sampleRateHz: 44_100, totalSamples: 12_081_636)
        let mp3Xing30sBody = makeMp3InfoFrame(totalFrames: 1_150)
        let opaqueM4aBody = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x4D, 0x34, 0x41, 0x20, 0x00, 0x00, 0x00, 0x00])

        let recordedRanges = SendableStringLog()
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/flac-preview-api") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.binprobe.test/preview-30s.flac"}"#.utf8),
                    delaySeconds: 0.01
                )
            }
            if url.contains("/flac-backup-api") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.binprobe.test/full-274s.flac"}"#.utf8),
                    delaySeconds: 0.08
                )
            }
            if url.contains("/preview-30s.flac") {
                if let range = req.value(forHTTPHeaderField: "Range") {
                    recordedRanges.append(range)
                }
                return MockHttpStub(
                    statusCode: 206,
                    headers: [
                        "Content-Type": "audio/flac",
                        "Content-Length": "\(flac30sBody.count)",
                        "Content-Range": "bytes 0-4095/3500000"
                    ],
                    body: flac30sBody
                )
            }
            if url.contains("/full-274s.flac") {
                if let range = req.value(forHTTPHeaderField: "Range") {
                    recordedRanges.append(range)
                }
                return MockHttpStub(
                    statusCode: 206,
                    headers: [
                        "Content-Type": "audio/flac",
                        "Content-Length": "\(flacFullBody.count)",
                        "Content-Range": "bytes 0-4095/28500000"
                    ],
                    body: flacFullBody
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment()
        defer { env.player.clearQueue() }

        let previewSource = try await importAndWaitReady(
            makeHttpScript(name: "FlacPreviewPriority0", requestUrlExpr: "'https://mock.binprobe.test/flac-preview-api'"),
            into: env.userApi
        )
        let backupSource = try await importAndWaitReady(
            makeHttpScript(name: "FullFlacBackupPriority1", requestUrlExpr: "'https://mock.binprobe.test/flac-backup-api'"),
            into: env.userApi
        )
        XCTAssertLessThan(previewSource.priority, backupSource.priority)

        let fullTrack = Track(
            id: "wy_273960_bin",
            title: "情非得已",
            artist: "庾澄庆",
            source: .wy,
            songmid: "273960",
            durationMs: 273_960,
            qualities: [QualityInfo(type: "128k"), QualityInfo(type: "320k"), QualityInfo(type: "flac")]
        )

        // 1. Priority #0 returns a 3.5 MB 30s FLAC preview (above 1.5 MB byte floor) -> binary STREAMINFO rejects it, Priority #1 wins
        let flacRaceRes = await env.userApi.resolveStream(
            track: fullTrack,
            preferredQuality: .flac,
            allowCrossPlatformFallback: false
        )
        let flacWinner = try flacRaceRes.get()
        XCTAssertEqual(flacWinner.sourceId, backupSource.id)
        XCTAssertEqual(flacWinner.url, "https://mock.binprobe.test/full-274s.flac")
        XCTAssertTrue(
            MockURLProtocol.requestedURLs.contains { $0.contains("/preview-30s.flac") },
            "Expected Priority #0 FLAC preview URL to be probed and rejected"
        )
        XCTAssertTrue(recordedRanges.values.contains("bytes=0-4095"))

        // 2. Priority #0 returns wildcard Content-Range `bytes 0-4095/*` with 30.04s Xing/Info MP3 -> rejected, Priority #1 wins
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/flac-preview-api") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.binprobe.test/wildcard-xing-30s.mp3"}"#.utf8),
                    delaySeconds: 0.01
                )
            }
            if url.contains("/flac-backup-api") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.binprobe.test/full-274s.flac"}"#.utf8),
                    delaySeconds: 0.08
                )
            }
            if url.contains("/wildcard-xing-30s.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: [
                        "Content-Type": "audio/mpeg",
                        "Content-Length": "\(mp3Xing30sBody.count)",
                        "Content-Range": "bytes 0-4095/*"
                    ],
                    body: mp3Xing30sBody
                )
            }
            if url.contains("/full-274s.flac") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: [
                        "Content-Type": "audio/flac",
                        "Content-Length": "\(flacFullBody.count)",
                        "Content-Range": "bytes 0-4095/28500000"
                    ],
                    body: flacFullBody
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let xingRaceRes = await env.userApi.resolveStream(
            track: fullTrack,
            preferredQuality: .flac,
            allowCrossPlatformFallback: false
        )
        let xingWinner = try xingRaceRes.get()
        XCTAssertEqual(xingWinner.sourceId, backupSource.id)
        XCTAssertEqual(xingWinner.url, "https://mock.binprobe.test/full-274s.flac")
        XCTAssertTrue(
            MockURLProtocol.requestedURLs.contains { $0.contains("/wildcard-xing-30s.mp3") },
            "Expected wildcard Xing preview URL to be probed and rejected"
        )

        // 3. Wildcard `bytes 0-4095/*` with unknown/opaque container (M4A) is accepted without false positive
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/flac-preview-api") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.binprobe.test/wildcard-unknown.m4a"}"#.utf8)
                )
            }
            if url.contains("/wildcard-unknown.m4a") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: [
                        "Content-Type": "audio/mp4",
                        "Content-Length": "\(opaqueM4aBody.count)",
                        "Content-Range": "bytes 0-4095/*"
                    ],
                    body: opaqueM4aBody
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let opaqueRes = await env.userApi.resolveStream(
            track: fullTrack,
            preferredQuality: .flac,
            allowCrossPlatformFallback: false,
            preferredSourceId: previewSource.id
        )
        let opaqueWinner = try opaqueRes.get()
        XCTAssertEqual(opaqueWinner.sourceId, previewSource.id)
        XCTAssertEqual(opaqueWinner.url, "https://mock.binprobe.test/wildcard-unknown.m4a")
    }

    // MARK: - Truncated Mid-Song EOF & Offline Download Preview Protection

    private static func writeUInt16LE(_ value: UInt16, into bytes: inout [UInt8], at offset: Int) {
        let b0: UInt16 = value & 0xFF
        let s1: UInt16 = value >> 8
        let b1: UInt16 = s1 & 0xFF
        bytes[offset] = UInt8(b0)
        bytes[offset + 1] = UInt8(b1)
    }

    private static func writeUInt32LE(_ value: UInt32, into bytes: inout [UInt8], at offset: Int) {
        let b0: UInt32 = value & 0xFF
        let s1: UInt32 = value >> 8
        let b1: UInt32 = s1 & 0xFF
        let s2: UInt32 = value >> 16
        let b2: UInt32 = s2 & 0xFF
        let s3: UInt32 = value >> 24
        let b3: UInt32 = s3 & 0xFF
        bytes[offset] = UInt8(b0)
        bytes[offset + 1] = UInt8(b1)
        bytes[offset + 2] = UInt8(b2)
        bytes[offset + 3] = UInt8(b3)
    }

    private static func makeSilentPcm16MonoWav(sampleRateHz: UInt32, durationSeconds: Int) -> Data {
        let bytesPerSample: UInt32 = 2
        let byteRate: UInt32 = sampleRateHz * bytesPerSample
        let dataSize: UInt32 = byteRate * UInt32(durationSeconds)
        let riffSize: UInt32 = 36 + dataSize
        let totalSize: Int = 44 + Int(dataSize)
        var bytes = [UInt8](repeating: 0, count: totalSize)
        // "RIFF"
        bytes[0] = 0x52; bytes[1] = 0x49; bytes[2] = 0x46; bytes[3] = 0x46
        writeUInt32LE(riffSize, into: &bytes, at: 4)
        // "WAVE"
        bytes[8] = 0x57; bytes[9] = 0x41; bytes[10] = 0x56; bytes[11] = 0x45
        // "fmt "
        bytes[12] = 0x66; bytes[13] = 0x6D; bytes[14] = 0x74; bytes[15] = 0x20
        writeUInt32LE(16, into: &bytes, at: 16)
        writeUInt16LE(1, into: &bytes, at: 20)
        writeUInt16LE(1, into: &bytes, at: 22)
        writeUInt32LE(sampleRateHz, into: &bytes, at: 24)
        writeUInt32LE(byteRate, into: &bytes, at: 28)
        writeUInt16LE(2, into: &bytes, at: 32)
        writeUInt16LE(16, into: &bytes, at: 34)
        // "data"
        bytes[36] = 0x64; bytes[37] = 0x61; bytes[38] = 0x74; bytes[39] = 0x61
        writeUInt32LE(dataSize, into: &bytes, at: 40)
        return Data(bytes)
    }

    private static func makePaddedFlacSample(
        sampleRateHz: Int,
        totalSamples: Int64,
        totalLength: Int = 8_192
    ) -> Data {
        let size = max(42, totalLength)
        var bytes = [UInt8](repeating: 0, count: size)
        bytes[0] = 0x66; bytes[1] = 0x4C; bytes[2] = 0x61; bytes[3] = 0x43
        bytes[4] = 0x00; bytes[5] = 0x00; bytes[6] = 0x00; bytes[7] = 0x22
        bytes[8] = 0x10; bytes[9] = 0x00; bytes[10] = 0x10; bytes[11] = 0x00

        let srShift12: Int = sampleRateHz >> 12
        let srByte18: Int = srShift12 & 0xFF
        bytes[18] = UInt8(srByte18)

        let srShift4: Int = sampleRateHz >> 4
        let srByte19: Int = srShift4 & 0xFF
        bytes[19] = UInt8(srByte19)

        let srLow4: Int = sampleRateHz & 0x0F
        let srHighNibble: Int = srLow4 << 4
        let byte20Val: Int = srHighNibble | 0x02
        bytes[20] = UInt8(byte20Val)

        let tsShift32: Int64 = totalSamples >> 32
        let tsTop4Int64: Int64 = tsShift32 & 0x0F
        let tsTop4: Int = Int(tsTop4Int64)
        let byte21Val: Int = 0xF0 | tsTop4
        bytes[21] = UInt8(byte21Val)

        let tsShift24: Int64 = totalSamples >> 24
        let tsByte22: Int64 = tsShift24 & 0xFF
        bytes[22] = UInt8(tsByte22)

        let tsShift16: Int64 = totalSamples >> 16
        let tsByte23: Int64 = tsShift16 & 0xFF
        bytes[23] = UInt8(tsByte23)

        let tsShift8: Int64 = totalSamples >> 8
        let tsByte24: Int64 = tsShift8 & 0xFF
        bytes[24] = UInt8(tsByte24)

        let tsByte25: Int64 = totalSamples & 0xFF
        bytes[25] = UInt8(tsByte25)

        return Data(bytes)
    }

    @MainActor
    func testPrematureTruncatedEofRecoversToBackupSourceWithoutAutoSkipping() async throws {
        let fullFlac = Self.makePaddedFlacSample(sampleRateHz: 44_100, totalSamples: 4_410_000)
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/eof-primary-api") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.eof.test/primary.flac"}"#.utf8),
                    delaySeconds: 0.01
                )
            }
            if url.contains("/eof-backup-api") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.eof.test/backup.flac"}"#.utf8),
                    delaySeconds: 0.04
                )
            }
            if url.contains("/primary.flac") || url.contains("/backup.flac") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: [
                        "Content-Type": "audio/flac",
                        "Content-Length": "\(fullFlac.count)",
                        "Content-Range": "bytes 0-4095/12000000"
                    ],
                    body: fullFlac
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment(autoSkipDelayNs: 5_000_000_000)
        let player = env.player
        defer { player.clearQueue() }

        let primarySource = try await importAndWaitReady(
            makeHttpScript(name: "EofPrimaryPriority0", requestUrlExpr: "'https://mock.eof.test/eof-primary-api'"),
            into: env.userApi
        )
        let backupSource = try await importAndWaitReady(
            makeHttpScript(name: "EofBackupPriority1", requestUrlExpr: "'https://mock.eof.test/eof-backup-api'"),
            into: env.userApi
        )

        let track0 = Track(
            id: "wy_eof_0",
            title: "EOF Track 0",
            artist: "Artist 0",
            source: .wy,
            songmid: "5001",
            durationMs: 100_000,
            qualities: [QualityInfo(type: "128k"), QualityInfo(type: "320k")]
        )
        let track1 = Track(
            id: "wy_eof_1",
            title: "EOF Track 1",
            artist: "Artist 1",
            source: .wy,
            songmid: "5002",
            durationMs: 100_000,
            qualities: [QualityInfo(type: "128k"), QualityInfo(type: "320k")]
        )

        // Pre-seed valid 80s WAV cache for Primary #0 so AVPlayer stays stably loaded on local file://
        let wav80s = Self.makeSilentPcm16MonoWav(sampleRateHz: 8_000, durationSeconds: 80)
        let cacheDir = env.tempDir.appendingPathComponent("cache", isDirectory: true)
        let primaryRev = UserApiManager.computeSourceRevision(for: primarySource)
        let primaryKey = AudioCacheManager.cacheKey(
            trackId: track0.id,
            resolvedTrackId: track0.id,
            sourceId: primarySource.id,
            sourceRevision: primaryRev,
            quality: .q320k
        )
        let primaryCacheUrl = cacheDir.appendingPathComponent("\(primaryKey).wav")
        try wav80s.write(to: primaryCacheUrl)

        var uiEvents: [PlayerUiEvent] = []
        let bag = player.events.sink { uiEvents.append($0) }
        defer { bag.cancel() }

        player.playTracks([track0, track1], startIndex: 0)
        let loadedPrimary = await waitUntilOnMain(timeoutSeconds: 6.0) {
            player.state.activeStreamSourceId == primarySource.id &&
                player.state.activeQualityBadge == "HQ · 缓存"
        }
        XCTAssertTrue(loadedPrimary)

        // 1. Premature EOF at 30s / 80s MUST NOT auto-skip to track 1; MUST recover to Backup #1 at 30s
        player.simulateItemDidPlayToEndForTesting(endedPositionMs: 30_000, playerDurationMs: 80_000)

        let switchedToBackup = await waitUntilOnMain(timeoutSeconds: 8.0) {
            player.state.activeStreamSourceId == backupSource.id &&
                uiEvents.contains { $0.message == "音频流提前中断，正在自动切换备用音源续播…" }
        }
        XCTAssertTrue(switchedToBackup)
        XCTAssertEqual(player.state.currentIndex, 0)
        XCTAssertEqual(player.state.currentTrack?.id, track0.id)
        XCTAssertEqual(player.state.positionMs, 30_000)
        XCTAssertEqual(player.progress.positionMs, 30_000)

        let primaryEvicted = await waitUntil(timeoutSeconds: 3.0) {
            !FileManager.default.fileExists(atPath: primaryCacheUrl.path)
        }
        XCTAssertTrue(primaryEvicted)

        // 2. Normal completion near end (79s / 80s) MUST auto-advance to track 1
        player.clearQueue()
        let backupRev = UserApiManager.computeSourceRevision(for: backupSource)
        let backupKey = AudioCacheManager.cacheKey(
            trackId: track0.id,
            resolvedTrackId: track0.id,
            sourceId: backupSource.id,
            sourceRevision: backupRev,
            quality: .q320k
        )
        try wav80s.write(to: cacheDir.appendingPathComponent("\(backupKey).wav"))
        player.playTracks([track0, track1], startIndex: 0)
        let loadedBackupCache = await waitUntilOnMain(timeoutSeconds: 6.0) {
            player.state.activeStreamSourceId == backupSource.id &&
                player.state.activeQualityBadge == "HQ · 缓存"
        }
        XCTAssertTrue(loadedBackupCache)

        player.simulateItemDidPlayToEndForTesting(endedPositionMs: 79_000, playerDurationMs: 80_000)
        let advancedToTrack1 = await waitUntilOnMain(timeoutSeconds: 5.0) {
            player.state.currentIndex == 1 && player.state.currentTrack?.id == track1.id
        }
        XCTAssertTrue(advancedToTrack1)
    }

    @MainActor
    func testSingleLoopExhaustedTruncatedEofStopsCleanlyWithoutInfiniteReplay() async throws {
        MockURLProtocol.configure { _ in
            MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment(autoSkipDelayNs: 20_000_000)
        let player = env.player
        defer { player.clearQueue() }

        let src = try await importAndWaitReady(
            makeHttpScript(name: "SingleLoopEofSource", requestUrlExpr: "'https://mock.eofloop.test/api'"),
            into: env.userApi
        )

        let track0 = Track(
            id: "wy_singleloop_eof_0",
            title: "SingleLoop Track 0",
            artist: "Artist 0",
            source: .wy,
            songmid: "8001",
            durationMs: 100_000,
            qualities: [QualityInfo(type: "128k"), QualityInfo(type: "320k")]
        )
        let track1 = Track(
            id: "wy_singleloop_eof_1",
            title: "SingleLoop Track 1",
            artist: "Artist 1",
            source: .wy,
            songmid: "8002",
            durationMs: 100_000,
            qualities: [QualityInfo(type: "128k"), QualityInfo(type: "320k")]
        )

        let wav80s = Self.makeSilentPcm16MonoWav(sampleRateHz: 8_000, durationSeconds: 80)
        let cacheDir = env.tempDir.appendingPathComponent("cache", isDirectory: true)
        let rev = UserApiManager.computeSourceRevision(for: src)
        let key0 = AudioCacheManager.cacheKey(
            trackId: track0.id,
            resolvedTrackId: track0.id,
            sourceId: src.id,
            sourceRevision: rev,
            quality: .q320k
        )
        let key1 = AudioCacheManager.cacheKey(
            trackId: track1.id,
            resolvedTrackId: track1.id,
            sourceId: src.id,
            sourceRevision: rev,
            quality: .q320k
        )
        try wav80s.write(to: cacheDir.appendingPathComponent("\(key0).wav"))
        try wav80s.write(to: cacheDir.appendingPathComponent("\(key1).wav"))

        var uiEvents: [PlayerUiEvent] = []
        let bag = player.events.sink { uiEvents.append($0) }
        defer { bag.cancel() }

        // Put player into .singleLoop mode (.listLoop -> .sequential -> .shuffle -> .singleLoop)
        player.cycleRepeatMode()
        player.cycleRepeatMode()
        player.cycleRepeatMode()
        XCTAssertEqual(player.state.repeatMode, .singleLoop)

        // 1. Single-track queue in .singleLoop: exhausted truncated EOF must stop cleanly without infinite replay
        player.playTracks([track0], startIndex: 0)
        let loadedSingle = await waitUntilOnMain(timeoutSeconds: 6.0) {
            player.state.activeStreamSourceId == src.id &&
                player.state.activeQualityBadge == "HQ · 缓存"
        }
        XCTAssertTrue(loadedSingle)

        let resolveRequestsBeforeSingle = MockURLProtocol.requestedURLs.filter {
            $0.contains("mock.eofloop.test")
        }.count
        player.setRuntimeRetryCountForTesting(PlaybackRecoveryPolicy.maxRuntimeRetries)
        player.simulateItemDidPlayToEndForTesting(endedPositionMs: 30_000, playerDurationMs: 80_000)

        let stoppedCleanly = await waitUntilOnMain(timeoutSeconds: 5.0) {
            !player.state.isPlaying &&
                !player.state.isBuffering &&
                uiEvents.contains { $0.message == "《SingleLoop Track 0》暂无可用音源，已停止播放" }
        }
        XCTAssertTrue(stoppedCleanly)
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertFalse(player.state.isPlaying)
        XCTAssertFalse(player.state.isBuffering)
        XCTAssertEqual(
            MockURLProtocol.requestedURLs.filter { $0.contains("mock.eofloop.test") }.count,
            resolveRequestsBeforeSingle
        )

        // 2. Two-track queue in .singleLoop: exhausted truncated EOF must auto-skip to track 1 instead of looping track 0
        uiEvents.removeAll()
        player.clearQueue()
        player.playTracks([track0, track1], startIndex: 0)
        let loadedMulti = await waitUntilOnMain(timeoutSeconds: 6.0) {
            player.state.currentIndex == 0 &&
                player.state.activeStreamSourceId == src.id &&
                player.state.activeQualityBadge == "HQ · 缓存"
        }
        XCTAssertTrue(loadedMulti)

        player.setRuntimeRetryCountForTesting(PlaybackRecoveryPolicy.maxRuntimeRetries)
        player.simulateItemDidPlayToEndForTesting(endedPositionMs: 30_000, playerDurationMs: 80_000)

        let skippedToTrack1 = await waitUntilOnMain(timeoutSeconds: 6.0) {
            player.state.currentIndex == 1 &&
                player.state.currentTrack?.id == track1.id &&
                uiEvents.contains { $0.message == "《SingleLoop Track 0》暂无可用音源，已自动跳至下一首" }
        }
        XCTAssertTrue(skippedToTrack1)
    }

    @MainActor
    func testDownloadManagerRejectsPreviewRetriesBackupAndSelfHealsLegacyOfflineFile() async throws {
        let preview30sFlac = Self.makePaddedFlacSample(sampleRateHz: 44_100, totalSamples: 1_323_000, totalLength: 12_288)
        let full274sFlac = Self.makePaddedFlacSample(sampleRateHz: 44_100, totalSamples: 12_081_636, totalLength: 16_384)
        let opaqueProbeM4a = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x4D, 0x34, 0x41, 0x20, 0x00, 0x00, 0x00, 0x00])

        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/dl-preview-api") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.dlguard.test/sneaky-preview.flac"}"#.utf8),
                    delaySeconds: 0.01
                )
            }
            if url.contains("/dl-backup-api") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.dlguard.test/healthy-full.flac"}"#.utf8),
                    delaySeconds: 0.05
                )
            }
            if url.contains("/sneaky-preview.flac") {
                // Range probe returns wildcard opaque bytes to bypass Layer 1, while full GET delivers a 30s FLAC preview
                if req.value(forHTTPHeaderField: "Range") != nil {
                    return MockHttpStub(
                        statusCode: 206,
                        headers: [
                            "Content-Type": "audio/mp4",
                            "Content-Length": "\(opaqueProbeM4a.count)",
                            "Content-Range": "bytes 0-4095/*"
                        ],
                        body: opaqueProbeM4a
                    )
                }
                return MockHttpStub(
                    statusCode: 200,
                    headers: [
                        "Content-Type": "audio/flac",
                        "Content-Length": "\(preview30sFlac.count)"
                    ],
                    body: preview30sFlac
                )
            }
            if url.contains("/healthy-full.flac") {
                if req.value(forHTTPHeaderField: "Range") != nil {
                    return MockHttpStub(
                        statusCode: 206,
                        headers: [
                            "Content-Type": "audio/flac",
                            "Content-Length": "\(full274sFlac.count)",
                            "Content-Range": "bytes 0-4095/28500000"
                        ],
                        body: full274sFlac
                    )
                }
                return MockHttpStub(
                    statusCode: 200,
                    headers: [
                        "Content-Type": "audio/flac",
                        "Content-Length": "\(full274sFlac.count)"
                    ],
                    body: full274sFlac
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment()
        defer { env.player.clearQueue() }

        let dlDir = env.tempDir.appendingPathComponent("downloads_guard", isDirectory: true)
        try FileManager.default.createDirectory(at: dlDir, withIntermediateDirectories: true)
        let dm = DownloadManager(
            libraryStore: env.libraryStore,
            session: env.session,
            userApiManager: env.userApi,
            downloadDirectory: dlDir
        )

        let trackA = Track(
            id: "wy_dl_273960_a",
            title: "Download Guard A",
            artist: "Tester",
            source: .wy,
            songmid: "6001",
            durationMs: 273_960,
            qualities: [QualityInfo(type: "flac")]
        )

        // 1. Read-time self-healing deletes legacy polluted 30s FLAC and removes stale record
        let legacyPreviewName = "legacy_preview.flac"
        let legacyPreviewUrl = dlDir.appendingPathComponent(legacyPreviewName)
        try preview30sFlac.write(to: legacyPreviewUrl)
        env.libraryStore.upsertDownload(DownloadRecord(
            trackId: trackA.id,
            track: trackA,
            quality: .flac,
            status: .completed,
            progress: 1.0,
            filePath: legacyPreviewName,
            totalBytes: Int64(preview30sFlac.count),
            errorMessage: nil,
            updatedAt: 1_000
        ))

        let healedUrl = await dm.localCachedFileURL(for: trackA.id, expectedDurationMs: trackA.durationMs)
        XCTAssertNil(healedUrl)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyPreviewUrl.path))
        XCTAssertNil(env.libraryStore.downloadRecord(for: trackA.id))

        // Healthy full 274s offline FLAC remains intact
        let legacyFullName = "legacy_full.flac"
        let legacyFullUrl = dlDir.appendingPathComponent(legacyFullName)
        try full274sFlac.write(to: legacyFullUrl)
        env.libraryStore.upsertDownload(DownloadRecord(
            trackId: trackA.id,
            track: trackA,
            quality: .flac,
            status: .completed,
            progress: 1.0,
            filePath: legacyFullName,
            totalBytes: Int64(full274sFlac.count),
            errorMessage: nil,
            updatedAt: 2_000
        ))
        let validOfflineUrl = await dm.localCachedFileURL(for: trackA.id, expectedDurationMs: trackA.durationMs)
        XCTAssertEqual(validOfflineUrl?.lastPathComponent, legacyFullName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacyFullUrl.path))
        await dm.deleteDownload(trackId: trackA.id)

        // 2. Write-time guard catches sneaky 30s preview, excludes Priority #0, retries Backup #1, and saves full FLAC
        _ = try await importAndWaitReady(
            makeHttpScript(name: "DlPreviewPriority0", requestUrlExpr: "'https://mock.dlguard.test/dl-preview-api'"),
            into: env.userApi
        )
        let backupSrc = try await importAndWaitReady(
            makeHttpScript(name: "DlBackupPriority1", requestUrlExpr: "'https://mock.dlguard.test/dl-backup-api'"),
            into: env.userApi
        )

        let feedbackLog = SendableStringLog()
        dm.enqueueDownload(track: trackA, preferredQuality: .flac) { msg in
            feedbackLog.append(msg)
        }

        let completedWithBackup = await waitUntilOnMain(timeoutSeconds: 8.0) {
            env.libraryStore.downloadRecord(for: trackA.id)?.status == .completed
        }
        XCTAssertTrue(completedWithBackup)
        XCTAssertTrue(MockURLProtocol.requestedURLs.contains { $0.contains("/sneaky-preview.flac") })
        XCTAssertTrue(MockURLProtocol.requestedURLs.contains { $0.contains("/healthy-full.flac") })
        let savedUrl = await dm.localCachedFileURL(for: trackA.id, expectedDurationMs: trackA.durationMs)
        XCTAssertNotNil(savedUrl)

        // 3. When no healthy backup exists, write-time guard aborts and never saves the preview file
        await env.userApi.toggleEnabled(id: backupSrc.id, enabled: false)
        let trackB = Track(
            id: "wy_dl_273960_b",
            title: "Download Guard B",
            artist: "Tester",
            source: .wy,
            songmid: "6002",
            durationMs: 273_960,
            qualities: [QualityInfo(type: "flac")]
        )
        dm.enqueueDownload(track: trackB, preferredQuality: .flac) { msg in
            feedbackLog.append(msg)
        }

        let failedOnPreview = await waitUntilOnMain(timeoutSeconds: 8.0) {
            env.libraryStore.downloadRecord(for: trackB.id)?.status == .failed
        }
        XCTAssertTrue(failedOnPreview)
        XCTAssertEqual(
            env.libraryStore.downloadRecord(for: trackB.id)?.errorMessage,
            "获取到试听或截断音频，已放弃保存"
        )
        XCTAssertTrue(feedbackLog.values.contains { $0.contains("获取到试听或截断音频，已放弃保存") })
        let rejectedUrl = await dm.localCachedFileURL(for: trackB.id, expectedDurationMs: trackB.durationMs)
        XCTAssertNil(rejectedUrl)
    }

    @MainActor
    func testOpaqueOfflinePreviewRuntimeSelfHealingOnlineVsOfflineAndLocalExemption() async throws {
        let fullFlac = Self.makePaddedFlacSample(sampleRateHz: 44_100, totalSamples: 8_820_000)
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/offline-heal-api") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.offheal.test/full.flac"}"#.utf8)
                )
            }
            if url.contains("/full.flac") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: [
                        "Content-Type": "audio/flac",
                        "Content-Length": "\(fullFlac.count)",
                        "Content-Range": "bytes 0-4095/24000000"
                    ],
                    body: fullFlac
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment(isConnected: false, autoSkipDelayNs: 20_000_000)
        defer { env.player.clearQueue() }
        let onlineSource = try await importAndWaitReady(
            makeHttpScript(name: "OnlineHealSource", requestUrlExpr: "'https://mock.offheal.test/offline-heal-api'"),
            into: env.userApi
        )

        let dlDir = env.tempDir.appendingPathComponent("offline_runtime_heal", isDirectory: true)
        try FileManager.default.createDirectory(at: dlDir, withIntermediateDirectories: true)
        let dm = DownloadManager(
            libraryStore: env.libraryStore,
            session: env.session,
            userApiManager: env.userApi,
            downloadDirectory: dlDir
        )
        let sessionStore = PlaybackSessionStore(
            baseDirectory: env.tempDir.appendingPathComponent("offline_heal_session", isDirectory: true)
        )
        let player = PlayerController(
            networkAdvisor: env.advisor,
            audioCacheManager: env.audioCache,
            settingsStore: env.settingsStore,
            libraryStore: env.libraryStore,
            playbackSessionStore: sessionStore,
            userApiManager: env.userApi,
            musicAggregator: MusicAggregator(session: env.session),
            downloadManager: dm,
            autoSkipDelayNs: 20_000_000
        )
        defer { player.clearQueue() }

        // Real 30s PCM WAV (~1.32 MB > 1.1 MB byte floor for 200s track) passes read-time check
        // and exercises runtime Layer 2 self-healing for opaque app-downloaded offline files.
        let wav30s = Self.makeSilentPcm16MonoWav(sampleRateHz: 22_050, durationSeconds: 30)
        let offlineTrack = Track(
            id: "wy_offline_opaque_200s",
            title: "Opaque Offline Track",
            artist: "Tester",
            source: .wy,
            songmid: "7001",
            durationMs: 200_000,
            qualities: [QualityInfo(type: "flac")]
        )
        let offlineFileName = "opaque_offline_preview.wav"
        let offlineFileUrl = dlDir.appendingPathComponent(offlineFileName)
        try wav30s.write(to: offlineFileUrl)
        env.libraryStore.upsertDownload(DownloadRecord(
            trackId: offlineTrack.id,
            track: offlineTrack,
            quality: .flac,
            status: .completed,
            progress: 1.0,
            filePath: offlineFileName,
            totalBytes: Int64(wav30s.count),
            errorMessage: nil,
            updatedAt: 5_000
        ))

        var uiEvents: [PlayerUiEvent] = []
        let bag = player.events.sink { uiEvents.append($0) }
        defer { bag.cancel() }

        // 1. When offline, opaque preview offline file MUST NOT be deleted or interrupted
        player.playTracks([offlineTrack], startIndex: 0)
        let loadedOffline = await waitUntilOnMain(timeoutSeconds: 6.0) {
            player.state.activeQualityBadge == "离线"
        }
        XCTAssertTrue(loadedOffline)
        XCTAssertFalse(player.simulateDecodedDurationForTesting(actualDurationMs: 30_000))
        XCTAssertTrue(FileManager.default.fileExists(atPath: offlineFileUrl.path))
        XCTAssertEqual(env.libraryStore.downloadRecord(for: offlineTrack.id)?.status, .completed)

        // 2. When online with a ready source, runtime self-healing purges the polluted file & switches online
        env.advisor.simulateConnectivityChangeForTesting(isConnected: true)
        _ = player.simulateDecodedDurationForTesting(actualDurationMs: 30_000)

        let healedToOnline = await waitUntilOnMain(timeoutSeconds: 8.0) {
            player.state.activeStreamSourceId == onlineSource.id &&
                env.libraryStore.downloadRecord(for: offlineTrack.id) == nil &&
                uiEvents.contains { $0.message == "检测到离线文件为试听片段（30s），正在清理并切换在线完整音源…" }
        }
        XCTAssertTrue(healedToOnline)
        XCTAssertFalse(FileManager.default.fileExists(atPath: offlineFileUrl.path))

        // 3. User's own imported local file (track.isLocal == true) is ALWAYS exempt
        let userLocalUrl = env.tempDir.appendingPathComponent("user_local_clip.wav")
        try wav30s.write(to: userLocalUrl)
        let localTrack = Track(
            id: "local_user_200s",
            title: "User Local Track",
            artist: "Local Artist",
            source: .local,
            durationMs: 200_000,
            localUri: userLocalUrl.path
        )
        player.playTracks([localTrack], startIndex: 0)
        let loadedLocal = await waitUntilOnMain(timeoutSeconds: 6.0) {
            player.state.activeQualityBadge == "LOCAL"
        }
        XCTAssertTrue(loadedLocal)
        XCTAssertFalse(player.simulateDecodedDurationForTesting(actualDurationMs: 30_000))
        XCTAssertTrue(FileManager.default.fileExists(atPath: userLocalUrl.path))
    }

    // MARK: - Strict Source Lock & Cross-Platform Lyrics Regression Tests

    @MainActor
    func testStrictSourceLockHonorsTargetSourceOnlyAndEmitsClearChineseErrors() async throws {
        let allowTxOnB = SendableOnlineFlag(true)
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/source-a-api") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.lock.test/a.mp3"}"#.utf8))
            }
            if url.contains("/source-b-api") {
                if allowTxOnB.isOnline && url.contains("s=tx") && url.contains("q=128k") {
                    return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.lock.test/b-tx.mp3"}"#.utf8))
                }
                return MockHttpStub(statusCode: 404, body: Data())
            }
            if url.contains("/a.mp3") || url.contains("/b-tx.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Length": "4096"],
                    body: Data(repeating: 0x22, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment()
        defer { env.player.clearQueue() }

        let sourceA = try await importAndWaitReady(
            makeHttpScript(
                name: "SourceA",
                requestUrlExpr: "'https://mock.lock.test/source-a-api?s=' + info.musicInfo.source + '&q=' + info.type"
            ),
            into: env.userApi
        )
        let sourceB = try await importAndWaitReady(
            makeHttpScript(
                name: "SourceB",
                requestUrlExpr: "'https://mock.lock.test/source-b-api?s=' + info.musicInfo.source + '&q=' + info.type"
            ),
            into: env.userApi
        )

        let txAlt = Track(
            id: "tx_lock_1",
            title: "锁定测试曲",
            artist: "测试歌手",
            source: .tx,
            songmid: "tx_001",
            durationMs: 180_000
        )
        let wyTrack = Track(
            id: "wy_lock_1",
            title: "锁定测试曲",
            artist: "测试歌手",
            source: .wy,
            songmid: "wy_001",
            durationMs: 180_000,
            qualities: [QualityInfo(type: "128k"), QualityInfo(type: "320k"), QualityInfo(type: "flac")],
            alternates: [txAlt]
        )
        let sodaTrack = Track(
            id: "soda_lock_1",
            title: "汽水锁定曲",
            artist: "测试歌手",
            source: .soda,
            songmid: "soda_001",
            durationMs: 180_000
        )

        // 1. Empty or missing source ID fails fast without touching sources
        let beforeEmptyReqs = MockURLProtocol.requestedURLs.count
        let emptyIdRes = await env.userApi.resolveStream(
            track: wyTrack,
            preferredQuality: .flac,
            allowCrossPlatformFallback: true,
            preferredSourceId: "   ",
            strictSourceLock: true
        )
        if case .failure(let err) = emptyIdRes {
            XCTAssertEqual(err.localizedDescription, "未指定有效音源")
        } else {
            XCTFail("Expected empty preferredSourceId under strictSourceLock to fail")
        }
        XCTAssertEqual(MockURLProtocol.requestedURLs.count, beforeEmptyReqs)

        let missingIdRes = await env.userApi.resolveStream(
            track: wyTrack,
            preferredQuality: .flac,
            allowCrossPlatformFallback: true,
            preferredSourceId: "nonexistent_source_id",
            strictSourceLock: true
        )
        if case .failure(let err) = missingIdRes {
            XCTAssertEqual(err.localizedDescription, "指定音源不存在或已移除")
        } else {
            XCTFail("Expected nonexistent preferredSourceId under strictSourceLock to fail")
        }

        // 2. Disabled target source fails with source name and never touches SourceA
        await env.userApi.toggleEnabled(id: sourceB.id, enabled: false)
        let disabledRes = await env.userApi.resolveStream(
            track: wyTrack,
            preferredQuality: .flac,
            allowCrossPlatformFallback: true,
            preferredSourceId: sourceB.id,
            strictSourceLock: true
        )
        if case .failure(let err) = disabledRes {
            XCTAssertEqual(err.localizedDescription, "「\(sourceB.name)」当前未就绪或已停用，无法切换")
        } else {
            XCTFail("Expected disabled target source under strictSourceLock to fail")
        }
        XCTAssertFalse(MockURLProtocol.requestedURLs.contains { $0.contains("/source-a-api") })

        await env.userApi.toggleEnabled(id: sourceB.id, enabled: true)
        let reReady = await waitUntil(timeoutSeconds: 6.0) {
            env.userApi.readySourcesSnapshot().contains { $0.id == sourceB.id }
        }
        XCTAssertTrue(reReady)

        // 3. Unsupported platform with cross-platform fallback disabled returns exact prompt
        let unsupportedRes = await env.userApi.resolveStream(
            track: sodaTrack,
            preferredQuality: .q320k,
            allowCrossPlatformFallback: false,
            preferredSourceId: sourceB.id,
            strictSourceLock: true
        )
        if case .failure(let err) = unsupportedRes {
            XCTAssertEqual(
                err.localizedDescription,
                "「\(sourceB.name)」暂不支持汽水音乐，可开启跨平台兜底或点自动换源重试"
            )
        } else {
            XCTFail("Expected unsupported platform with fallback disabled under strictSourceLock to fail")
        }

        // 4. Original platform fails all qualities on SourceB -> SourceB cross-platform alternate succeeds (SourceA never called)
        let crossPlatformWin = try await env.userApi.resolveStream(
            track: wyTrack,
            preferredQuality: .flac,
            allowCrossPlatformFallback: true,
            preferredSourceId: sourceB.id,
            strictSourceLock: true
        ).get()
        XCTAssertEqual(crossPlatformWin.sourceId, sourceB.id)
        XCTAssertTrue(crossPlatformWin.switchedPlatform)
        XCTAssertEqual(crossPlatformWin.resolvedTrack.source, .tx)
        XCTAssertEqual(crossPlatformWin.url, "https://mock.lock.test/b-tx.mp3")
        XCTAssertFalse(MockURLProtocol.requestedURLs.contains { $0.contains("/source-a-api") })

        // 5. SourceB fails all platforms/qualities -> fails with source-named prompt and NEVER falls back to SourceA
        allowTxOnB.isOnline = false
        let totalFailRes = await env.userApi.resolveStream(
            track: wyTrack,
            preferredQuality: .flac,
            allowCrossPlatformFallback: true,
            preferredSourceId: sourceB.id,
            strictSourceLock: true
        )
        if case .failure(let err) = totalFailRes {
            XCTAssertEqual(
                err.localizedDescription,
                "「\(sourceB.name)」暂不支持或无法解析《\(wyTrack.title)》，可点自动换源重试"
            )
        } else {
            XCTFail("Expected strictSourceLock to fail instead of falling back to SourceA")
        }
        XCTAssertFalse(MockURLProtocol.requestedURLs.contains { $0.contains("/source-a-api") })

        // 6. Default strictSourceLock = false preserves fallback to other ready sources
        let unlockedFallback = try await env.userApi.resolveStream(
            track: wyTrack,
            preferredQuality: .q320k,
            allowCrossPlatformFallback: false,
            preferredSourceId: sourceB.id
        ).get()
        XCTAssertEqual(unlockedFallback.sourceId, sourceA.id)
        XCTAssertTrue(unlockedFallback.switchedSource)
    }

    @MainActor
    func testManualSwitchSourceFailurePreservesActivePlaybackAndDoesNotCallOtherSources() async throws {
        let allowSourceBSuccess = SendableOnlineFlag(false)
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/switch-b-api") {
                if allowSourceBSuccess.isOnline {
                    return MockHttpStub(
                        statusCode: 200,
                        body: Data(#"{"url":"https://mock.switchfail.test/b.mp3"}"#.utf8),
                        delaySeconds: 0.35
                    )
                }
                return MockHttpStub(statusCode: 404, body: Data())
            }
            if url.contains("/b.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Length": "4096"],
                    body: Data(repeating: 0x33, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment(autoSkipDelayNs: 20_000_000)
        let player = env.player
        defer { player.clearQueue() }

        let sourceA = try await importAndWaitReady(
            makeHttpScript(name: "ActiveSourceA", requestUrlExpr: "'https://mock.switchfail.test/switch-a-api'"),
            into: env.userApi
        )
        let sourceB = try await importAndWaitReady(
            makeHttpScript(name: "FailingSourceB", requestUrlExpr: "'https://mock.switchfail.test/switch-b-api'"),
            into: env.userApi
        )

        let track0 = makeTrack(10)
        let track1 = makeTrack(11)
        let wav80s = Self.makeSilentPcm16MonoWav(sampleRateHz: 8_000, durationSeconds: 80)
        let cacheDir = env.tempDir.appendingPathComponent("cache", isDirectory: true)
        let revA = UserApiManager.computeSourceRevision(for: sourceA)
        let keyA = AudioCacheManager.cacheKey(
            trackId: track0.id,
            resolvedTrackId: track0.id,
            sourceId: sourceA.id,
            sourceRevision: revA,
            quality: .q320k
        )
        try wav80s.write(to: cacheDir.appendingPathComponent("\(keyA).wav"))

        var uiEvents: [PlayerUiEvent] = []
        let bag = player.events.sink { uiEvents.append($0) }
        defer { bag.cancel() }

        player.playTracks([track0, track1], startIndex: 0)
        let playingOnA = await waitUntilOnMain(timeoutSeconds: 6.0) {
            player.state.activeStreamSourceId == sourceA.id &&
                player.state.activeProviderName == sourceA.name &&
                player.state.activeQualityBadge == "HQ · 缓存" &&
                player.state.isPlaying &&
                !player.state.isBuffering
        }
        XCTAssertTrue(playingOnA)

        let sourceARequestsBeforeSwitch = MockURLProtocol.requestedURLs.filter {
            $0.contains("/switch-a-api")
        }.count

        // 1. Switch to failing SourceB -> active playback on SourceA continues uninterrupted
        player.switchSource(sourceId: sourceB.id)
        let receivedFailureToast = await waitUntilOnMain(timeoutSeconds: 6.0) {
            uiEvents.contains {
                $0.message == "「\(sourceB.name)」暂不支持或无法解析《\(track0.title)》，可点自动换源重试"
            }
        }
        XCTAssertTrue(receivedFailureToast)
        XCTAssertEqual(player.state.currentTrack?.id, track0.id)
        XCTAssertEqual(player.state.currentIndex, 0)
        XCTAssertEqual(player.state.activeStreamSourceId, sourceA.id)
        XCTAssertEqual(player.state.activeProviderName, sourceA.name)
        XCTAssertEqual(player.state.activeQualityBadge, "HQ · 缓存")
        XCTAssertTrue(player.state.isPlaying)
        XCTAssertFalse(player.state.isBuffering)
        XCTAssertEqual(
            MockURLProtocol.requestedURLs.filter { $0.contains("/switch-a-api") }.count,
            sourceARequestsBeforeSwitch,
            "Failed manual switch must never invoke SourceA"
        )

        // 2. Calling pause() while a delayed switchSource is in-flight cancels it and never auto-resumes
        allowSourceBSuccess.isOnline = true
        let bCountBeforePauseTest = MockURLProtocol.requestedURLs.filter { $0.contains("/switch-b-api") }.count
        player.switchSource(sourceId: sourceB.id)
        let bRequestStarted = await waitUntil(timeoutSeconds: 2.0) {
            MockURLProtocol.requestedURLs.filter { $0.contains("/switch-b-api") }.count > bCountBeforePauseTest
        }
        XCTAssertTrue(bRequestStarted)
        player.pause()
        try? await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertFalse(player.state.isPlaying)
        XCTAssertEqual(player.state.activeStreamSourceId, sourceA.id)
    }

    @MainActor
    func testManualSwitchSourceLockPersistsAcrossRuntimeRetryAndAutoEnrichesCrossPlatformLyrics() async throws {
        let allowSourceBWy = SendableOnlineFlag(true)
        let allowWyLyrics = SendableOnlineFlag(false)
        let wySearchJson = """
        {
          "code": 200,
          "result": {
            "songs": [
              {
                "id": 778899,
                "name": "跨平台歌词测试",
                "ar": [{ "name": "测试歌手" }],
                "al": { "id": 100, "name": "专辑", "picUrl": "https://p1.music.126.net/c.jpg" },
                "dt": 180000
              }
            ]
          }
        }
        """
        let wyLyricJson = """
        {
          "code": 200,
          "lrc": { "lyric": "[00:01.00]跨平台补拉歌词成功\\n[00:05.00]第二行歌词" }
        }
        """

        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/lock-a-api") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.switchlock.test/a.mp3"}"#.utf8)
                )
            }
            if url.contains("/lock-b-api") {
                if allowSourceBWy.isOnline && url.contains("s=wy") {
                    return MockHttpStub(
                        statusCode: 200,
                        body: Data(#"{"url":"https://mock.switchlock.test/b-wy.mp3"}"#.utf8)
                    )
                }
                return MockHttpStub(statusCode: 404, body: Data())
            }
            if url.contains("/a.mp3") || url.contains("/b-wy.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Length": "4096"],
                    body: Data(repeating: 0x44, count: 128)
                )
            }
            if url.contains("music.163.com/weapi/cloudsearch/get/web") {
                return MockHttpStub(statusCode: 200, body: Data(wySearchJson.utf8))
            }
            if url.contains("interface3.music.163.com/eapi/song/lyric/v1") ||
                url.contains("music.163.com/api/song/lyric") {
                if allowWyLyrics.isOnline {
                    return MockHttpStub(statusCode: 200, body: Data(wyLyricJson.utf8))
                }
                return MockHttpStub(statusCode: 404, body: Data())
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment(autoSkipDelayNs: 20_000_000)
        let player = env.player
        defer { player.clearQueue() }

        let sourceA = try await importAndWaitReady(
            """
            /**
             * @name LockSourceA
             * @version 1.0.0
             * @author TestSuite
             */
            const { EVENT_NAMES, on, send, request } = globalThis.lx
            on(EVENT_NAMES.request, ({ action }) => {
              if (action !== 'musicUrl') return Promise.reject(new Error('unsupported'))
              return new Promise((resolve, reject) => {
                request('https://mock.switchlock.test/lock-a-api', { method: 'get', timeout: 5000 }, (err, resp, body) => {
                  if (err) return reject(err)
                  if (resp && resp.statusCode === 200 && body && body.url) return resolve(body.url)
                  reject(new Error('failed'))
                })
              })
            })
            send(EVENT_NAMES.inited, {
              status: true,
              sources: {
                soda: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k'] },
                wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k'] }
              }
            })
            """,
            into: env.userApi
        )
        let sourceB = try await importAndWaitReady(
            """
            /**
             * @name WyOnlySourceB
             * @version 1.0.0
             * @author TestSuite
             */
            const { EVENT_NAMES, on, send, request } = globalThis.lx
            on(EVENT_NAMES.request, ({ action, info }) => {
              if (action !== 'musicUrl') return Promise.reject(new Error('unsupported'))
              return new Promise((resolve, reject) => {
                request('https://mock.switchlock.test/lock-b-api?s=' + info.musicInfo.source, { method: 'get', timeout: 5000 }, (err, resp, body) => {
                  if (err) return reject(err)
                  if (resp && resp.statusCode === 200 && body && body.url) return resolve(body.url)
                  reject(new Error('failed'))
                })
              })
            })
            send(EVENT_NAMES.inited, {
              status: true,
              sources: {
                wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k'] }
              }
            })
            """,
            into: env.userApi
        )

        let sodaTrack = Track(
            id: "soda_lyric_9001",
            title: "跨平台歌词测试",
            artist: "测试歌手",
            source: .soda,
            songmid: "9001",
            durationMs: 180_000,
            qualities: [QualityInfo(type: "128k"), QualityInfo(type: "320k")]
        )
        let nextTrack = makeTrack(99)

        // Pre-seed cached WAV for SourceA so initial playback has no initial WY lyrics
        let wav80s = Self.makeSilentPcm16MonoWav(sampleRateHz: 8_000, durationSeconds: 80)
        let cacheDir = env.tempDir.appendingPathComponent("cache", isDirectory: true)
        let revA = UserApiManager.computeSourceRevision(for: sourceA)
        let keyA = AudioCacheManager.cacheKey(
            trackId: sodaTrack.id,
            resolvedTrackId: sodaTrack.id,
            sourceId: sourceA.id,
            sourceRevision: revA,
            quality: .q320k
        )
        try wav80s.write(to: cacheDir.appendingPathComponent("\(keyA).wav"))

        var uiEvents: [PlayerUiEvent] = []
        let bag = player.events.sink { uiEvents.append($0) }
        defer { bag.cancel() }

        env.settingsStore.update { $0.autoFallbackSource = true }
        player.playTracks([sodaTrack, nextTrack], startIndex: 0)
        let loadedOnA = await waitUntilOnMain(timeoutSeconds: 6.0) {
            player.state.activeStreamSourceId == sourceA.id &&
                player.state.activeQualityBadge == "HQ · 缓存"
        }
        XCTAssertTrue(loadedOnA)

        // Initial lyric load finds empty lyrics because allowWyLyrics is false
        let lyricSettled = await waitUntilOnMain(timeoutSeconds: 4.0) {
            !player.state.isLoadingLyrics
        }
        XCTAssertTrue(lyricSettled)
        XCTAssertTrue(player.state.lyrics.isEmpty)

        let sourceARequestsBeforeSwitch = MockURLProtocol.requestedURLs.filter {
            $0.contains("/lock-a-api")
        }.count

        // 1. Switch to SourceB (supports only .wy) -> succeeds via cross-platform .wy match, locks to SourceB,
        // and auto-enriches cross-platform lyrics
        allowWyLyrics.isOnline = true
        player.switchSource(sourceId: sourceB.id)
        let switchedToB = await waitUntilOnMain(timeoutSeconds: 8.0) {
            player.state.activeStreamSourceId == sourceB.id &&
                player.state.activeProviderName == sourceB.name &&
                !player.state.lyrics.isEmpty
        }
        XCTAssertTrue(switchedToB)
        XCTAssertEqual(player.state.lyrics.lines.first?.text, "跨平台补拉歌词成功")
        XCTAssertTrue(uiEvents.contains { $0.message == "已切换至「\(sourceB.name)」(网易)" })
        XCTAssertEqual(
            MockURLProtocol.requestedURLs.filter { $0.contains("/lock-a-api") }.count,
            sourceARequestsBeforeSwitch,
            "Cross-platform switch to SourceB must not call SourceA"
        )

        // 2. While locked on SourceB, runtime failure when SourceB fails must stay locked (never call SourceA,
        // never auto-skip to nextTrack, and never overwrite source-named message with generic stop prompt)
        uiEvents.removeAll()
        allowSourceBWy.isOnline = false
        let dummyErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotOpenFile)
        player.simulateRuntimeErrorForTesting(error: dummyErr)

        let stoppedWithSourcePrompt = await waitUntilOnMain(timeoutSeconds: 8.0) {
            !player.state.isPlaying &&
                !player.state.isBuffering &&
                uiEvents.contains { $0.message.contains("「\(sourceB.name)」") && $0.message.contains("可点自动换源重试") }
        }
        XCTAssertTrue(stoppedWithSourcePrompt)
        XCTAssertTrue(uiEvents.contains { $0.message == "「\(sourceB.name)」音频流异常，正在重新尝试…" })
        XCTAssertFalse(uiEvents.contains { $0.message.contains("自动切换备用音源") || $0.message.contains("正在自动换源") })
        XCTAssertEqual(player.state.currentIndex, 0, "Locked source failure must not auto-skip to next track")
        XCTAssertFalse(uiEvents.contains { $0.message == "《\(sodaTrack.title)》暂无可用音源，已停止播放" })
        XCTAssertEqual(
            MockURLProtocol.requestedURLs.filter { $0.contains("/lock-a-api") }.count,
            sourceARequestsBeforeSwitch,
            "Runtime recovery under strict lock must not leak to SourceA"
        )

        // 3. User tapping switchToAlternateSource() clears the lock and succeeds via SourceA
        player.switchToAlternateSource()
        let recoveredViaA = await waitUntilOnMain(timeoutSeconds: 6.0) {
            player.state.activeStreamSourceId == sourceA.id &&
                player.state.activeProviderName == sourceA.name
        }
        XCTAssertTrue(recoveredViaA)
    }

    @MainActor
    func testLockedSourceOfflineFailureNeverArmsNetworkAutoResumeAndLayer2UsesLockedMessage() async throws {
        let allowSourceBResolve = SendableOnlineFlag(true)
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/offline-lock-a") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.offlock.test/a.mp3"}"#.utf8)
                )
            }
            if url.contains("/offline-lock-b") {
                if allowSourceBResolve.isOnline {
                    return MockHttpStub(
                        statusCode: 200,
                        body: Data(#"{"url":"https://mock.offlock.test/b.mp3"}"#.utf8)
                    )
                }
                return MockHttpStub(
                    error: NSError(
                        domain: NSURLErrorDomain,
                        code: NSURLErrorNotConnectedToInternet,
                        userInfo: [NSLocalizedDescriptionKey: "网络连接已断开"]
                    )
                )
            }
            if url.contains("/a.mp3") || url.contains("/b.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Length": "4096"],
                    body: Data(repeating: 0x33, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment(isConnected: true, autoSkipDelayNs: 20_000_000)
        let player = env.player
        defer { player.clearQueue() }

        let sourceA = try await importAndWaitReady(
            makeHttpScript(name: "OffLockSourceA", requestUrlExpr: "'https://mock.offlock.test/offline-lock-a'"),
            into: env.userApi
        )
        let sourceB = try await importAndWaitReady(
            makeHttpScript(name: "OffLockSourceB", requestUrlExpr: "'https://mock.offlock.test/offline-lock-b'"),
            into: env.userApi
        )

        let track200s = Track(
            id: "wy_offlock_200s",
            title: "离线锁定测试曲",
            artist: "测试歌手",
            source: .wy,
            songmid: "9101",
            durationMs: 200_000,
            qualities: [QualityInfo(type: "128k"), QualityInfo(type: "320k")]
        )
        let cacheDir = env.tempDir.appendingPathComponent("cache", isDirectory: true)
        let wav80s = Self.makeSilentPcm16MonoWav(sampleRateHz: 8_000, durationSeconds: 80)

        let revA = UserApiManager.computeSourceRevision(for: sourceA)
        let keyA = AudioCacheManager.cacheKey(
            trackId: track200s.id,
            resolvedTrackId: track200s.id,
            sourceId: sourceA.id,
            sourceRevision: revA,
            quality: .q320k
        )
        try wav80s.write(to: cacheDir.appendingPathComponent("\(keyA).wav"))

        let revB = UserApiManager.computeSourceRevision(for: sourceB)
        let keyB320 = AudioCacheManager.cacheKey(
            trackId: track200s.id,
            resolvedTrackId: track200s.id,
            sourceId: sourceB.id,
            sourceRevision: revB,
            quality: .q320k
        )
        try wav80s.write(to: cacheDir.appendingPathComponent("\(keyB320).wav"))

        var uiEvents: [PlayerUiEvent] = []
        let bag = player.events.sink { uiEvents.append($0) }
        defer { bag.cancel() }

        player.playTracks([track200s], startIndex: 0)
        let loadedA = await waitUntilOnMain(timeoutSeconds: 6.0) {
            player.state.activeStreamSourceId == sourceA.id
        }
        XCTAssertTrue(loadedA)

        // Lock onto SourceB via switchSource
        player.switchSource(sourceId: sourceB.id)
        let switchedToB = await waitUntilOnMain(timeoutSeconds: 6.0) {
            player.state.activeStreamSourceId == sourceB.id &&
                player.state.activeProviderName == sourceB.name
        }
        XCTAssertTrue(switchedToB)

        // 1. Go offline and trigger changePreferredQuality(.q128k) where SourceB fails ->
        //    must NEVER arm network auto-resume, must preserve SourceB notice, and never call SourceA
        uiEvents.removeAll()
        allowSourceBResolve.isOnline = false
        env.advisor.simulateConnectivityChangeForTesting(isConnected: false)
        let aReqsBefore = MockURLProtocol.requestedURLs.filter { $0.contains("/offline-lock-a") }.count

        player.changePreferredQuality(.q128k)
        let failedOfflineLocked = await waitUntilOnMain(timeoutSeconds: 6.0) {
            !player.state.isBuffering &&
                !player.state.isPlaying &&
                uiEvents.contains { $0.message.contains("「\(sourceB.name)」") && $0.message.contains("可点自动换源重试") }
        }
        XCTAssertTrue(failedOfflineLocked)
        XCTAssertFalse(uiEvents.contains { $0.message == "网络波动导致播放中断，2 分钟内恢复网络将自动续播" })

        // Reconnect network: locked failure must NOT auto-resume
        allowSourceBResolve.isOnline = true
        env.advisor.simulateConnectivityChangeForTesting(isConnected: true)
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertFalse(uiEvents.contains { $0.message == "网络已恢复，正在自动续播…" })
        XCTAssertFalse(player.state.isPlaying)
        XCTAssertEqual(
            MockURLProtocol.requestedURLs.filter { $0.contains("/offline-lock-a") }.count,
            aReqsBefore
        )

        // 2. Layer 2 preview detection under strict lock emits SourceB-locked message instead of auto-switch toast
        uiEvents.removeAll()
        env.settingsStore.update { $0.preferredQuality = .q320k }
        player.playTracks([track200s], startIndex: 0)
        let reloadedA = await waitUntilOnMain(timeoutSeconds: 6.0) {
            player.state.activeStreamSourceId == sourceA.id
        }
        XCTAssertTrue(reloadedA)
        player.switchSource(sourceId: sourceB.id)
        let switchedToBForPreview = await waitUntilOnMain(timeoutSeconds: 6.0) {
            player.state.activeStreamSourceId == sourceB.id &&
                player.state.activeQualityBadge == "HQ · 缓存"
        }
        XCTAssertTrue(switchedToBForPreview)

        uiEvents.removeAll()
        allowSourceBResolve.isOnline = false
        XCTAssertTrue(player.simulateDecodedDurationForTesting(actualDurationMs: 30_000))
        let sawLockedPreviewNotice = await waitUntilOnMain(timeoutSeconds: 6.0) {
            uiEvents.contains {
                $0.message == "检测到试听片段（30s），正在尝试「\(sourceB.name)」其他可用版本…"
            } && uiEvents.contains {
                $0.message.contains("「\(sourceB.name)」") && $0.message.contains("可点自动换源重试")
            }
        }
        XCTAssertTrue(sawLockedPreviewNotice)
        XCTAssertFalse(uiEvents.contains { $0.message.contains("正在自动切换完整音源") })
    }

    func testKuwoAndNetEaseLyricsEndpointsAndAggregatorThreeTierFallback() async throws {
        let kuwoGetLyricJson = """
        {
          "status": 200,
          "data": {
            "lrclist": [
              { "time": "2.50", "lineLyric": "酷我主接口歌词" }
            ]
          }
        }
        """
        let kuwoH5Json = """
        {
          "status": 200,
          "data": {
            "lrclist": [
              { "time": "3.00", "lineLyric": "酷我兜底接口歌词" }
            ]
          }
        }
        """
        let wyFallbackJson = """
        {
          "code": 200,
          "lrc": { "lyric": "[00:01.00]网易云兜底接口歌词" }
        }
        """
        let qqSearchJson = """
        {
          "code": 0,
          "music.search.SearchCgiService": {
            "data": {
              "body": {
                "song": {
                  "list": [
                    {
                      "mid": "qq_match_1",
                      "title": "三层兜底曲",
                      "singer": [{ "name": "歌手甲", "mid": "s1" }],
                      "album": { "name": "专辑", "mid": "a1" },
                      "interval": 200,
                      "file": { "media_mid": "qq_match_1", "size_128mp3": 3200000 }
                    }
                  ]
                }
              }
            }
          }
        }
        """
        let qqLyricB64 = Data("[00:02.00]QQ搜索兜底歌词".utf8).base64EncodedString()
        let qqLyricJson = #"{"code":0,"lyric":"\#(qqLyricB64)"}"#

        let modeFlag = SendableOnlineFlag(true) // true = primary kw, false = fallback kw + wy fallback + aggregator tiers
        let recordedReferers = SendableStringLog()
        let recordedOrigins = SendableStringLog()

        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if let ref = req.value(forHTTPHeaderField: "Referer") {
                recordedReferers.append("\(url)|\(ref)")
            }
            if let orig = req.value(forHTTPHeaderField: "Origin") {
                recordedOrigins.append("\(url)|\(orig)")
            }

            if url.contains("www.kuwo.cn/openapi/v1/www/lyric/getlyric") {
                if modeFlag.isOnline && url.contains("musicId=111") {
                    return MockHttpStub(statusCode: 200, body: Data(kuwoGetLyricJson.utf8))
                }
                return MockHttpStub(statusCode: 502, body: Data())
            }
            if url.contains("m.kuwo.cn/newh5/singles/songinfoandlrc") {
                if url.contains("musicId=222") {
                    return MockHttpStub(statusCode: 200, body: Data(kuwoH5Json.utf8))
                }
                return MockHttpStub(statusCode: 404, body: Data())
            }
            if url.contains("interface3.music.163.com/eapi/song/lyric/v1") {
                return MockHttpStub(statusCode: 502, body: Data())
            }
            if url.contains("music.163.com/api/song/lyric") {
                if url.contains("id=wy_hit") || url.contains("id=333") {
                    return MockHttpStub(statusCode: 200, body: Data(wyFallbackJson.utf8))
                }
                return MockHttpStub(statusCode: 200, body: Data(#"{"code":200,"lrc":{"lyric":""}}"#.utf8))
            }
            if url.contains("u.y.qq.com/cgi-bin/musics.fcg") {
                return MockHttpStub(statusCode: 200, body: Data(qqSearchJson.utf8))
            }
            if url.contains("c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg") {
                if url.contains("songmid=qq_match_1") || url.contains("songmid=tx_alt_hit") {
                    return MockHttpStub(statusCode: 200, body: Data(qqLyricJson.utf8))
                }
                return MockHttpStub(statusCode: 404, body: Data())
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: cfg)
        let aggregator = MusicAggregator(session: session)

        // 1. Kuwo empty songmid guard
        let emptyKw = await aggregator.kuwo.getLyric(songmid: "   ")
        XCTAssertTrue(emptyKw.isEmpty)
        XCTAssertTrue(MockURLProtocol.requestedURLs.isEmpty)

        // 2. Kuwo primary getlyric endpoint + Referer check
        let kwPrimary = await aggregator.kuwo.getLyric(songmid: "111")
        XCTAssertEqual(kwPrimary.lines.first?.text, "酷我主接口歌词")
        XCTAssertTrue(recordedReferers.values.contains {
            $0.contains("https://www.kuwo.cn/openapi/v1/www/lyric/getlyric") && $0.hasSuffix("|https://www.kuwo.cn/")
        })

        // 3. Kuwo fallback to https://m.kuwo.cn/newh5/singles/songinfoandlrc + Referer check
        modeFlag.isOnline = false
        let kwFallback = await aggregator.kuwo.getLyric(songmid: "222")
        XCTAssertEqual(kwFallback.lines.first?.text, "酷我兜底接口歌词")
        XCTAssertTrue(recordedReferers.values.contains {
            $0.contains("https://m.kuwo.cn/newh5/singles/songinfoandlrc") && $0.hasSuffix("|https://m.kuwo.cn/")
        })

        // 4. NetEase empty songmid guard & fallback to https://music.163.com/api/song/lyric
        let beforeEmptyWy = MockURLProtocol.requestedURLs.count
        let emptyWy = await aggregator.netEase.getLyric(songmid: "")
        XCTAssertTrue(emptyWy.isEmpty)
        XCTAssertEqual(MockURLProtocol.requestedURLs.count, beforeEmptyWy)

        let wyFallback = await aggregator.netEase.getLyric(songmid: "333")
        XCTAssertEqual(wyFallback.lines.first?.text, "网易云兜底接口歌词")
        XCTAssertTrue(recordedReferers.values.contains {
            $0.contains("https://music.163.com/api/song/lyric?id=333") && $0.hasSuffix("|https://music.163.com/")
        })
        XCTAssertTrue(recordedOrigins.values.contains {
            $0.contains("https://music.163.com/api/song/lyric?id=333") && $0.hasSuffix("|https://music.163.com")
        })

        // 5. MusicAggregator.fetchLyrics Tier 2a (resolvedTrack) without search
        let beforeResolvedFetch = MockURLProtocol.requestedURLs.count
        let sodaPrimary = Track(id: "soda_t1", title: "三层兜底曲", artist: "歌手甲", source: .soda, songmid: "s_missing", durationMs: 200_000)
        let wyResolved = Track(id: "wy_hit", title: "三层兜底曲", artist: "歌手甲", source: .wy, songmid: "wy_hit", durationMs: 200_000)
        let tier2a = await aggregator.fetchLyrics(for: sodaPrimary, resolvedTrack: wyResolved)
        XCTAssertEqual(tier2a.lines.first?.text, "网易云兜底接口歌词")
        let tier2aUrls = MockURLProtocol.requestedURLs.dropFirst(beforeResolvedFetch)
        XCTAssertFalse(tier2aUrls.contains { $0.contains("search") || $0.contains("musics.fcg") })

        // 6. MusicAggregator.fetchLyrics Tier 2b (track.alternates) without search
        let beforeAltFetch = MockURLProtocol.requestedURLs.count
        let txAlt = Track(id: "tx_alt_hit", title: "三层兜底曲", artist: "歌手甲", source: .tx, songmid: "tx_alt_hit", durationMs: 200_000)
        let kwWithAlt = Track(
            id: "kw_miss",
            title: "三层兜底曲",
            artist: "歌手甲",
            source: .kw,
            songmid: "kw_miss",
            durationMs: 200_000,
            alternates: [txAlt]
        )
        let tier2b = await aggregator.fetchLyrics(for: kwWithAlt, resolvedTrack: nil)
        XCTAssertEqual(tier2b.lines.first?.text, "QQ搜索兜底歌词")
        let tier2bUrls = MockURLProtocol.requestedURLs.dropFirst(beforeAltFetch)
        XCTAssertFalse(tier2bUrls.contains { $0.contains("search") || $0.contains("musics.fcg") })

        // 7. MusicAggregator.fetchLyrics Tier 3 (concurrent NetEase & QQ search fallback)
        let noAltTrack = Track(id: "kw_miss_2", title: "三层兜底曲", artist: "歌手甲", source: .kw, songmid: "kw_miss_2", durationMs: 200_000)
        let tier3 = await aggregator.fetchLyrics(for: noAltTrack, resolvedTrack: nil)
        XCTAssertEqual(tier3.lines.first?.text, "QQ搜索兜底歌词")
    }

    // MARK: - Launch Auto-Play Toggle (GitHub Issue #4)

    @MainActor
    func testLaunchAutoPlayDisabledByDefaultRestoresQueueWithoutPlaybackOrStreamResolution() async throws {
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("mock.launchautoplay.test/resolve") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.launchautoplay.test/stream.mp3"}"#.utf8)
                )
            }
            if url.contains("mock.launchautoplay.test/stream.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Length": "4096"],
                    body: Data(repeating: 0x11, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment(isConnected: true, autoSkipDelayNs: 20_000_000)
        defer { env.player.clearQueue() }
        _ = try await importAndWaitReady(
            makeHttpScript(name: "LaunchDefaultSource", requestUrlExpr: "'https://mock.launchautoplay.test/resolve'"),
            into: env.userApi
        )
        XCTAssertTrue(env.settingsStore.settings.disableAutoPlayOnLaunch)

        let track0 = makeTrack(0)
        let track1 = makeTrack(1)
        let sessionStore = PlaybackSessionStore(
            baseDirectory: env.tempDir.appendingPathComponent("launch_default_session", isDirectory: true)
        )
        sessionStore.saveQueueAndCursor(
            queue: [track0, track1],
            queueSource: PlaybackQueueSource(type: .favorites, title: "我喜欢的"),
            currentIndex: 1,
            positionMs: 42_500,
            durationMs: 180_000,
            repeatMode: .sequential,
            activeQualityBadge: "HQ",
            activeProviderName: "LaunchDefaultSource",
            synchronous: true
        )

        let coldPlayer = PlayerController(
            networkAdvisor: env.advisor,
            audioCacheManager: env.audioCache,
            settingsStore: env.settingsStore,
            libraryStore: env.libraryStore,
            playbackSessionStore: sessionStore,
            userApiManager: env.userApi,
            musicAggregator: MusicAggregator(session: env.session),
            downloadManager: DownloadManager(
                libraryStore: env.libraryStore,
                session: env.session,
                userApiManager: env.userApi
            ),
            autoSkipDelayNs: 20_000_000
        )
        defer { coldPlayer.clearQueue() }

        await coldPlayer.awaitInitialSessionRestoreForTesting()
        XCTAssertEqual(coldPlayer.state.queue.map(\.id), [track0.id, track1.id])
        XCTAssertEqual(coldPlayer.state.currentIndex, 1)
        XCTAssertEqual(coldPlayer.state.positionMs, 42_500)
        XCTAssertEqual(coldPlayer.progress.positionMs, 42_500)
        XCTAssertEqual(coldPlayer.state.repeatMode, .sequential)
        XCTAssertFalse(coldPlayer.state.isPlaying)
        XCTAssertFalse(coldPlayer.state.isBuffering)
        XCTAssertTrue(
            MockURLProtocol.requestedURLs.filter { $0.contains("mock.launchautoplay.test") }.isEmpty,
            "Default disableAutoPlayOnLaunch=true must not resolve streams or start playback on launch"
        )

        // Toggling the setting later in the same session must NOT trigger retroactive auto-play
        env.settingsStore.update { $0.disableAutoPlayOnLaunch = false }
        try? await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertFalse(coldPlayer.state.isPlaying)
        XCTAssertFalse(coldPlayer.state.isBuffering)
        XCTAssertTrue(
            MockURLProtocol.requestedURLs.filter { $0.contains("mock.launchautoplay.test") }.isEmpty
        )
    }

    @MainActor
    func testLaunchAutoPlayEnabledResumesOnlineLocalAndHandlesMissingSourceGracefully() async throws {
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("mock.launchautoplay.test/resolve") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.launchautoplay.test/stream.mp3"}"#.utf8)
                )
            }
            if url.contains("mock.launchautoplay.test/stream.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Length": "4096"],
                    body: Data(repeating: 0x22, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        // 1. Online track resumes automatically from saved positionMs when disableAutoPlayOnLaunch == false
        let env = try await makeTestEnvironment(isConnected: true, autoSkipDelayNs: 20_000_000)
        defer { env.player.clearQueue() }
        let source = try await importAndWaitReady(
            makeHttpScript(name: "LaunchAutoSource", requestUrlExpr: "'https://mock.launchautoplay.test/resolve'"),
            into: env.userApi
        )
        env.settingsStore.update { $0.disableAutoPlayOnLaunch = false }

        let track0 = makeTrack(0)
        let track1 = makeTrack(1)
        let savedOnlinePosMs: Int64 = 25_000
        let onlineSessionStore = PlaybackSessionStore(
            baseDirectory: env.tempDir.appendingPathComponent("launch_auto_online", isDirectory: true)
        )
        onlineSessionStore.saveQueueAndCursor(
            queue: [track0, track1],
            queueSource: nil,
            currentIndex: 1,
            positionMs: savedOnlinePosMs,
            durationMs: 180_000,
            repeatMode: .listLoop,
            activeQualityBadge: "HQ",
            activeProviderName: nil,
            synchronous: true
        )

        let autoOnlinePlayer = PlayerController(
            networkAdvisor: env.advisor,
            audioCacheManager: env.audioCache,
            settingsStore: env.settingsStore,
            libraryStore: env.libraryStore,
            playbackSessionStore: onlineSessionStore,
            userApiManager: env.userApi,
            musicAggregator: MusicAggregator(session: env.session),
            downloadManager: DownloadManager(
                libraryStore: env.libraryStore,
                session: env.session,
                userApiManager: env.userApi
            ),
            autoSkipDelayNs: 20_000_000
        )
        defer { autoOnlinePlayer.clearQueue() }

        await autoOnlinePlayer.awaitInitialSessionRestoreForTesting()
        let startedOnlineAutoPlay = await waitUntilOnMain(timeoutSeconds: 6.0) {
            autoOnlinePlayer.state.activeStreamSourceId == source.id &&
                autoOnlinePlayer.state.activeProviderName == source.name
        }
        XCTAssertTrue(startedOnlineAutoPlay)
        XCTAssertEqual(autoOnlinePlayer.state.currentIndex, 1)
        XCTAssertEqual(autoOnlinePlayer.state.currentTrack?.id, track1.id)
        XCTAssertEqual(autoOnlinePlayer.state.positionMs, savedOnlinePosMs)
        XCTAssertEqual(autoOnlinePlayer.progress.positionMs, savedOnlinePosMs)
        XCTAssertTrue(
            MockURLProtocol.requestedURLs.contains { $0.contains("mock.launchautoplay.test/resolve") }
        )
        autoOnlinePlayer.clearQueue()

        // 2. Local track resumes playback at saved position even while offline
        let offlineEnv = try await makeTestEnvironment(isConnected: false, autoSkipDelayNs: 20_000_000)
        defer { offlineEnv.player.clearQueue() }
        offlineEnv.settingsStore.update { $0.disableAutoPlayOnLaunch = false }

        let localAudioUrl = offlineEnv.tempDir.appendingPathComponent("launch_local_resume.wav")
        try Self.makeSilentPcm16MonoWav(sampleRateHz: 8_000, durationSeconds: 60).write(to: localAudioUrl)
        let localTrack = Track(
            id: "local_launch_1",
            title: "Local Launch Resume",
            artist: "Tester",
            source: .local,
            songmid: "local_launch_1",
            durationMs: 60_000,
            localUri: localAudioUrl.absoluteString
        )
        let localSessionStore = PlaybackSessionStore(
            baseDirectory: offlineEnv.tempDir.appendingPathComponent("launch_auto_local", isDirectory: true)
        )
        localSessionStore.saveQueueAndCursor(
            queue: [localTrack],
            queueSource: nil,
            currentIndex: 0,
            positionMs: 18_000,
            durationMs: 60_000,
            repeatMode: .listLoop,
            activeQualityBadge: "LOCAL",
            activeProviderName: "本地音乐",
            synchronous: true
        )

        let autoLocalPlayer = PlayerController(
            networkAdvisor: offlineEnv.advisor,
            audioCacheManager: offlineEnv.audioCache,
            settingsStore: offlineEnv.settingsStore,
            libraryStore: offlineEnv.libraryStore,
            playbackSessionStore: localSessionStore,
            userApiManager: offlineEnv.userApi,
            musicAggregator: MusicAggregator(session: offlineEnv.session),
            downloadManager: DownloadManager(
                libraryStore: offlineEnv.libraryStore,
                session: offlineEnv.session,
                userApiManager: offlineEnv.userApi
            ),
            autoSkipDelayNs: 20_000_000
        )
        defer { autoLocalPlayer.clearQueue() }

        await autoLocalPlayer.awaitInitialSessionRestoreForTesting()
        let startedLocalAutoPlay = await waitUntilOnMain(timeoutSeconds: 6.0) {
            autoLocalPlayer.state.activeQualityBadge == "LOCAL" &&
                autoLocalPlayer.state.isPlaying &&
                !autoLocalPlayer.state.isBuffering
        }
        XCTAssertTrue(startedLocalAutoPlay)
        XCTAssertGreaterThanOrEqual(autoLocalPlayer.progress.positionMs, 18_000)
        XCTAssertLessThan(autoLocalPlayer.progress.positionMs, 30_000)
        autoLocalPlayer.clearQueue()

        // 3. No ready sources with disableAutoPlayOnLaunch == false fails gracefully (A3)
        let noSourceEnv = try await makeTestEnvironment(isConnected: true, autoSkipDelayNs: 20_000_000)
        defer { noSourceEnv.player.clearQueue() }
        noSourceEnv.settingsStore.update { $0.disableAutoPlayOnLaunch = false }
        let noSourceSessionStore = PlaybackSessionStore(
            baseDirectory: noSourceEnv.tempDir.appendingPathComponent("launch_auto_nosource", isDirectory: true)
        )
        noSourceSessionStore.saveQueueAndCursor(
            queue: [track0],
            queueSource: nil,
            currentIndex: 0,
            positionMs: 15_000,
            durationMs: 180_000,
            repeatMode: .listLoop,
            activeQualityBadge: "HQ",
            activeProviderName: nil,
            synchronous: true
        )
        let failAutoPlayer = PlayerController(
            networkAdvisor: noSourceEnv.advisor,
            audioCacheManager: noSourceEnv.audioCache,
            settingsStore: noSourceEnv.settingsStore,
            libraryStore: noSourceEnv.libraryStore,
            playbackSessionStore: noSourceSessionStore,
            userApiManager: noSourceEnv.userApi,
            musicAggregator: MusicAggregator(session: noSourceEnv.session),
            downloadManager: DownloadManager(
                libraryStore: noSourceEnv.libraryStore,
                session: noSourceEnv.session,
                userApiManager: noSourceEnv.userApi
            ),
            autoSkipDelayNs: 20_000_000
        )
        defer { failAutoPlayer.clearQueue() }

        var uiEvents: [PlayerUiEvent] = []
        let bag = failAutoPlayer.events.sink { uiEvents.append($0) }
        defer { bag.cancel() }

        await failAutoPlayer.awaitInitialSessionRestoreForTesting()
        let handledMissingSource = await waitUntilOnMain(timeoutSeconds: 6.0) {
            !failAutoPlayer.state.isPlaying &&
                !failAutoPlayer.state.isBuffering &&
                uiEvents.contains { $0.openSourceManager && $0.actionLabel == "导入音源" }
        }
        XCTAssertTrue(handledMissingSource)
        XCTAssertEqual(failAutoPlayer.state.currentIndex, 0)
        XCTAssertEqual(failAutoPlayer.progress.positionMs, 15_000)
    }

    @MainActor
    func testLaunchAutoPlayEmptySessionAndUserPlaybackRaceGuards() async throws {
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("mock.launchrace.test/resolve") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.launchrace.test/stream.mp3"}"#.utf8)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment(isConnected: true, autoSkipDelayNs: 20_000_000)
        defer { env.player.clearQueue() }
        _ = try await importAndWaitReady(
            makeHttpScript(name: "LaunchRaceSource", requestUrlExpr: "'https://mock.launchrace.test/resolve'"),
            into: env.userApi
        )
        env.settingsStore.update { $0.disableAutoPlayOnLaunch = false }

        // 1. Empty saved session with disableAutoPlayOnLaunch == false stays idle cleanly with no errors
        let emptySessionStore = PlaybackSessionStore(
            baseDirectory: env.tempDir.appendingPathComponent("launch_empty_session", isDirectory: true)
        )
        let emptyPlayer = PlayerController(
            networkAdvisor: env.advisor,
            audioCacheManager: env.audioCache,
            settingsStore: env.settingsStore,
            libraryStore: env.libraryStore,
            playbackSessionStore: emptySessionStore,
            userApiManager: env.userApi,
            musicAggregator: MusicAggregator(session: env.session),
            downloadManager: DownloadManager(
                libraryStore: env.libraryStore,
                session: env.session,
                userApiManager: env.userApi
            ),
            autoSkipDelayNs: 20_000_000
        )
        defer { emptyPlayer.clearQueue() }

        var emptyEvents: [PlayerUiEvent] = []
        let emptyBag = emptyPlayer.events.sink { emptyEvents.append($0) }
        defer { emptyBag.cancel() }

        await emptyPlayer.awaitInitialSessionRestoreForTesting()
        XCTAssertTrue(emptyPlayer.state.queue.isEmpty)
        XCTAssertNil(emptyPlayer.state.currentTrack)
        XCTAssertFalse(emptyPlayer.state.isPlaying)
        XCTAssertFalse(emptyPlayer.state.isBuffering)
        XCTAssertTrue(emptyEvents.isEmpty)
        XCTAssertTrue(
            MockURLProtocol.requestedURLs.filter { $0.contains("mock.launchrace.test") }.isEmpty
        )

        // 2. User-initiated playTracks() before restore completes suppresses stale launch auto-play
        let savedTrack = makeTrack(10)
        let userTrack = makeTrack(99)
        let raceSessionStore = PlaybackSessionStore(
            baseDirectory: env.tempDir.appendingPathComponent("launch_race_session", isDirectory: true)
        )
        raceSessionStore.saveQueueAndCursor(
            queue: [savedTrack],
            queueSource: nil,
            currentIndex: 0,
            positionMs: 55_000,
            durationMs: 180_000,
            repeatMode: .singleLoop,
            activeQualityBadge: "HQ",
            activeProviderName: nil,
            synchronous: true
        )

        let racePlayer = PlayerController(
            networkAdvisor: env.advisor,
            audioCacheManager: env.audioCache,
            settingsStore: env.settingsStore,
            libraryStore: env.libraryStore,
            playbackSessionStore: raceSessionStore,
            userApiManager: env.userApi,
            musicAggregator: MusicAggregator(session: env.session),
            downloadManager: DownloadManager(
                libraryStore: env.libraryStore,
                session: env.session,
                userApiManager: env.userApi
            ),
            autoSkipDelayNs: 20_000_000
        )
        defer { racePlayer.clearQueue() }

        racePlayer.playTracks([userTrack], startIndex: 0)
        await racePlayer.awaitInitialSessionRestoreForTesting()

        XCTAssertEqual(racePlayer.state.queue.map(\.id), [userTrack.id])
        XCTAssertEqual(racePlayer.state.currentTrack?.id, userTrack.id)
        XCTAssertEqual(racePlayer.state.repeatMode, .listLoop)
        XCTAssertEqual(racePlayer.state.positionMs, 0)

        // 3. Remote/manual togglePlayPause() before restore completes also suppresses stale launch auto-play
        let remoteRacePlayer = PlayerController(
            networkAdvisor: env.advisor,
            audioCacheManager: env.audioCache,
            settingsStore: env.settingsStore,
            libraryStore: env.libraryStore,
            playbackSessionStore: raceSessionStore,
            userApiManager: env.userApi,
            musicAggregator: MusicAggregator(session: env.session),
            downloadManager: DownloadManager(
                libraryStore: env.libraryStore,
                session: env.session,
                userApiManager: env.userApi
            ),
            autoSkipDelayNs: 20_000_000
        )
        defer { remoteRacePlayer.clearQueue() }

        remoteRacePlayer.togglePlayPause()
        await remoteRacePlayer.awaitInitialSessionRestoreForTesting()

        XCTAssertTrue(remoteRacePlayer.state.queue.isEmpty)
        XCTAssertFalse(remoteRacePlayer.state.isPlaying)
        XCTAssertFalse(remoteRacePlayer.state.isBuffering)
    }

    // MARK: - Weak-Network Racing, Probe Verdict & Dynamic Island Responsiveness

    func testStreamProbeThreeStateVerdictAndWeakNetworkRacingFallback() async throws {
        let timedOutErr = NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorTimedOut,
            userInfo: [NSLocalizedDescriptionKey: "The request timed out."]
        )
        let preview30sFlac = Self.makePaddedFlacSample(
            sampleRateHz: 44_100,
            totalSamples: 1_323_000,
            totalLength: 4_096
        )

        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            let method = req.httpMethod ?? "GET"
            if url.contains("/probe-playable.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Range": "bytes 0-4095/4800000", "Content-Length": "4096"],
                    body: Data(repeating: 0x11, count: 128)
                )
            }
            if url.contains("/probe-timeout.mp3") {
                return MockHttpStub(error: timedOutErr)
            }
            if url.contains("/probe-head-timeout.mp3") {
                if method == "GET" {
                    return MockHttpStub(statusCode: 416, headers: [:], body: Data())
                }
                return MockHttpStub(error: timedOutErr)
            }
            if url.contains("/probe-body-timeout.flac") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/flac", "Content-Range": "bytes 0-4095/28000000", "Content-Length": "4096"],
                    body: Data([0x66, 0x4C, 0x61, 0x43]),
                    streamErrorAfterHeaders: timedOutErr
                )
            }
            if url.contains("/probe-body-timeout-preview") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Range": "bytes 0-4095/480000", "Content-Length": "4096"],
                    body: Data([0x00, 0x00, 0x00, 0x18]),
                    streamErrorAfterHeaders: timedOutErr
                )
            }
            if url.contains("/probe-body-timeout-flac-preview") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/flac", "Content-Range": "bytes 0-4095/3500000", "Content-Length": "4096"],
                    body: Data(preview30sFlac.prefix(42)),
                    streamErrorAfterHeaders: timedOutErr
                )
            }
            if url.contains("/probe-403.mp3") {
                return MockHttpStub(statusCode: 403, headers: ["Content-Type": "text/plain"], body: Data("Forbidden".utf8))
            }
            if url.contains("/probe-html.mp3") {
                return MockHttpStub(statusCode: 200, headers: ["Content-Type": "text/html"], body: Data("<html>denied</html>".utf8))
            }
            if url.contains("/probe-tiny200.mp3") {
                return MockHttpStub(statusCode: 200, headers: ["Content-Type": "audio/mpeg", "Content-Length": "512"], body: Data(repeating: 0x22, count: 512))
            }
            if url.contains("/probe-preview30s.flac") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/flac", "Content-Range": "bytes 0-4095/480640", "Content-Length": "4096"],
                    body: preview30sFlac
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment()

        // 1. Direct three-state StreamProbeVerdict assertions
        let playableVerdict = await env.userApi.probePlayableAudioUrl("https://mock.probe.test/probe-playable.mp3", expectedDurationMs: 180_000)
        XCTAssertEqual(playableVerdict, .playable)

        let timeoutVerdict = await env.userApi.probePlayableAudioUrl("https://mock.probe.test/probe-timeout.mp3", expectedDurationMs: 180_000)
        XCTAssertEqual(timeoutVerdict, .timedOut)

        let headTimeoutVerdict = await env.userApi.probePlayableAudioUrl("https://mock.probe.test/probe-head-timeout.mp3", expectedDurationMs: 180_000)
        XCTAssertEqual(headTimeoutVerdict, .timedOut)

        let bodyTimeoutVerdict = await env.userApi.probePlayableAudioUrl("https://mock.probe.test/probe-body-timeout.flac", expectedDurationMs: 180_000)
        XCTAssertEqual(bodyTimeoutVerdict, .timedOut)

        let bodyTimeoutPreviewVerdict = await env.userApi.probePlayableAudioUrl("https://mock.probe.test/probe-body-timeout-preview", expectedDurationMs: 180_000)
        XCTAssertEqual(bodyTimeoutPreviewVerdict, .rejected, "Small-byte preview stalling mid-body must be rejected, never timedOut")

        let bodyTimeoutFlacPreviewVerdict = await env.userApi.probePlayableAudioUrl("https://mock.probe.test/probe-body-timeout-flac-preview", expectedDurationMs: 180_000)
        XCTAssertEqual(bodyTimeoutFlacPreviewVerdict, .rejected, "30s FLAC STREAMINFO preview stalling mid-body must be rejected, never timedOut")

        let forbiddenVerdict = await env.userApi.probePlayableAudioUrl("https://mock.probe.test/probe-403.mp3", expectedDurationMs: 180_000)
        XCTAssertEqual(forbiddenVerdict, .rejected)

        let htmlVerdict = await env.userApi.probePlayableAudioUrl("https://mock.probe.test/probe-html.mp3", expectedDurationMs: 180_000)
        XCTAssertEqual(htmlVerdict, .rejected)

        let tinyVerdict = await env.userApi.probePlayableAudioUrl("https://mock.probe.test/probe-tiny200.mp3", expectedDurationMs: 180_000)
        XCTAssertEqual(tinyVerdict, .rejected)

        let previewVerdict = await env.userApi.probePlayableAudioUrl("https://mock.probe.test/probe-preview30s.flac", expectedDurationMs: 180_000)
        XCTAssertEqual(previewVerdict, .rejected)

        // 2. Racing Case A: .playable beats .timedOutFallback without early cancellation
        let sourceA = try await importAndWaitReady(
            makeHttpScript(name: "ProbeTimeoutSourceA", requestUrlExpr: "'https://mock.raceprobe.test/src-a'"),
            into: env.userApi
        )
        let sourceB = try await importAndWaitReady(
            makeHttpScript(name: "ProbePlayableSourceB", requestUrlExpr: "'https://mock.raceprobe.test/src-b'"),
            into: env.userApi
        )

        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/src-a") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.raceprobe.test/a-timeout.mp3"}"#.utf8), delaySeconds: 0.01)
            }
            if url.contains("/src-b") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.raceprobe.test/b-ok.mp3"}"#.utf8), delaySeconds: 0.08)
            }
            if url.contains("/a-timeout.mp3") {
                return MockHttpStub(error: timedOutErr)
            }
            if url.contains("/b-ok.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Range": "bytes 0-4095/4800000", "Content-Length": "4096"],
                    body: Data(repeating: 0x33, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let track = makeTrack(101)
        let playableWin = try await env.userApi.resolveStream(
            track: track,
            preferredQuality: .q320k,
            allowCrossPlatformFallback: false
        ).get()
        XCTAssertEqual(playableWin.sourceId, sourceB.id)
        XCTAssertEqual(playableWin.url, "https://mock.raceprobe.test/b-ok.mp3")
        XCTAssertFalse(playableWin.isUnverifiedProbeFallback)

        // 3. Racing Case B: .timedOutFallback wins when no .playable candidate arrives
        env.userApi.clearCooldowns(forSourceId: sourceA.id)
        env.userApi.clearCooldowns(forSourceId: sourceB.id)
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/src-a") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.raceprobe.test/a-timeout.mp3"}"#.utf8), delaySeconds: 0.01)
            }
            if url.contains("/src-b") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.raceprobe.test/b-403.mp3"}"#.utf8), delaySeconds: 0.02)
            }
            if url.contains("/a-timeout.mp3") {
                return MockHttpStub(error: timedOutErr)
            }
            if url.contains("/b-403.mp3") {
                return MockHttpStub(statusCode: 403, headers: ["Content-Type": "text/plain"], body: Data())
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let fallbackWin = try await env.userApi.resolveStream(
            track: track,
            preferredQuality: .q320k,
            allowCrossPlatformFallback: false
        ).get()
        XCTAssertEqual(fallbackWin.sourceId, sourceA.id)
        XCTAssertEqual(fallbackWin.url, "https://mock.raceprobe.test/a-timeout.mp3")
        XCTAssertTrue(fallbackWin.isUnverifiedProbeFallback)

        // 4. Racing Case C: .rejected (403 / HTML / 30s VIP preview / mid-body-timeout preview) NEVER enters timedOutFallback
        env.userApi.clearCooldowns(forSourceId: sourceA.id)
        env.userApi.clearCooldowns(forSourceId: sourceB.id)
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/src-a") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.raceprobe.test/a-preview-body-timeout.flac"}"#.utf8))
            }
            if url.contains("/src-b") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.raceprobe.test/b-html.mp3"}"#.utf8))
            }
            if url.contains("/a-preview-body-timeout.flac") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/flac", "Content-Range": "bytes 0-4095/3500000", "Content-Length": "4096"],
                    body: Data(preview30sFlac.prefix(42)),
                    streamErrorAfterHeaders: timedOutErr
                )
            }
            if url.contains("/b-html.mp3") {
                return MockHttpStub(statusCode: 200, headers: ["Content-Type": "text/html"], body: Data("<html>blocked</html>".utf8))
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let rejectedRes = await env.userApi.resolveStream(
            track: track,
            preferredQuality: .q320k,
            allowCrossPlatformFallback: false
        )
        switch rejectedRes {
        case .success(let unexpected):
            XCTFail("Rejected preview/HTML URL must never win racing, got \(unexpected.url)")
        case .failure(let err):
            let isWeakTimeout = (err as? LxRuntimeError)?.isWeakNetworkTimeout == true
            XCTAssertFalse(isWeakTimeout, "Explicit probe rejections must not be classified as weak-network timeout")
        }
    }

    func testPhaseATimeoutDoesNotPruneSourceAndPhaseBSerialRetryRecoversBeforeDynamicSearch() async throws {
        // Part 1: Real Phase A script timeout enters short cooldown without pruning, and Early Phase B
        // (with longer phaseBScriptUrlTimeoutSec) recovers original track BEFORE dynamic search runs.
        let attemptCountA = SendableIntCounter()
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/phaseb-src-a") {
                let n = attemptCountA.increment()
                let body = Data(#"{"url":"https://mock.phaseb.test/recovered-a.mp3"}"#.utf8)
                // Attempt 1 (Phase A, 0.35s timeout): 0.85s triggers real LxJsRuntime timeout
                // Attempt 2 (Phase B, 1.50s timeout): 0.50s exceeds Phase A but succeeds in Phase B
                let delay: TimeInterval = (n == 1) ? 0.85 : 0.50
                return MockHttpStub(statusCode: 200, body: body, delaySeconds: delay)
            }
            if url.contains("/recovered-a.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Range": "bytes 0-4095/4800000", "Content-Length": "4096"],
                    body: Data(repeating: 0x44, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment(
            scriptUrlTimeoutSec: 0.35,
            phaseBScriptUrlTimeoutSec: 1.50,
            streamProbeTimeoutSec: 1.20,
            resolveTotalBudgetSec: 10.0
        )
        let singleTierScriptA = """
        /**
         * @name PhaseBRecoverA
         * @version 1.0.0
         * @author TestSuite
         */
        const { EVENT_NAMES, on, send, request } = globalThis.lx
        on(EVENT_NAMES.request, ({ action }) => {
          if (action !== 'musicUrl') return Promise.reject(new Error('unsupported'))
          return new Promise((resolve, reject) => {
            request('https://mock.phaseb.test/phaseb-src-a', { method: 'get', timeout: 5000 }, (err, resp, body) => {
              if (err) return reject(err)
              if (resp && resp.statusCode === 200 && body && body.url) return resolve(body.url)
              reject(new Error('failed'))
            })
          })
        })
        send(EVENT_NAMES.inited, {
          status: true,
          sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k'] } }
        })
        """
        let sourceA = try await importAndWaitReady(singleTierScriptA, into: env.userApi)

        let track = makeTrack(201)
        let recovered = try await env.userApi.resolveStream(
            track: track,
            preferredQuality: .q128k,
            allowCrossPlatformFallback: true
        ).get()
        XCTAssertEqual(recovered.sourceId, sourceA.id)
        XCTAssertEqual(recovered.url, "https://mock.phaseb.test/recovered-a.mp3")
        XCTAssertEqual(attemptCountA.value, 2, "Source A must be retried in Phase B after Phase A timeout")
        XCTAssertFalse(
            MockURLProtocol.requestedURLs.contains { url in
                url.contains("music.163.com") || url.contains("u.y.qq.com") || url.contains("kuwo.cn") || url.contains("kugou.com")
            },
            "Early Phase B retry on original track must execute BEFORE spending budget on dynamic cross-platform search"
        )

        // Part 2: Phase B retries cooling sources serially (waveSize == 1) with zero overlap
        let timedOutErr = NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorTimedOut,
            userInfo: [NSLocalizedDescriptionKey: "The request timed out."]
        )
        let s0Count = SendableIntCounter()
        let s1Count = SendableIntCounter()
        let s0PhaseBStart = SendableTimeBox()
        let s1PhaseBStart = SendableTimeBox()

        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/serial-s0") {
                let n = s0Count.increment()
                if n == 1 {
                    return MockHttpStub(error: timedOutErr)
                }
                s0PhaseBStart.time = ProcessInfo.processInfo.systemUptime
                return MockHttpStub(delaySeconds: 0.18, error: timedOutErr)
            }
            if url.contains("/serial-s1") {
                let n = s1Count.increment()
                if n == 1 {
                    return MockHttpStub(error: timedOutErr)
                }
                s1PhaseBStart.time = ProcessInfo.processInfo.systemUptime
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.serial.test/s1-ok.mp3"}"#.utf8))
            }
            if url.contains("/s1-ok.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Range": "bytes 0-4095/4800000", "Content-Length": "4096"],
                    body: Data(repeating: 0x55, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let serialEnv = try await makeTestEnvironment(
            scriptUrlTimeoutSec: 1.0,
            phaseBScriptUrlTimeoutSec: 2.0,
            streamProbeTimeoutSec: 1.0,
            resolveTotalBudgetSec: 10.0
        )
        let makeSingleWyScript: (String, String) -> String = { name, url in
            """
            /**
             * @name \(name)
             * @version 1.0.0
             * @author TestSuite
             */
            const { EVENT_NAMES, on, send, request } = globalThis.lx
            on(EVENT_NAMES.request, ({ action }) => {
              if (action !== 'musicUrl') return Promise.reject(new Error('unsupported'))
              return new Promise((resolve, reject) => {
                request('\(url)', { method: 'get', timeout: 5000 }, (err, resp, body) => {
                  if (err) return reject(err)
                  if (resp && resp.statusCode === 200 && body && body.url) return resolve(body.url)
                  reject(new Error('failed'))
                })
              })
            })
            send(EVENT_NAMES.inited, {
              status: true,
              sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k'] } }
            })
            """
        }
        _ = try await importAndWaitReady(makeSingleWyScript("SerialPhaseB0", "https://mock.serial.test/serial-s0"), into: serialEnv.userApi)
        let serialS1 = try await importAndWaitReady(makeSingleWyScript("SerialPhaseB1", "https://mock.serial.test/serial-s1"), into: serialEnv.userApi)

        let serialWin = try await serialEnv.userApi.resolveStream(
            track: makeTrack(202),
            preferredQuality: .q128k,
            allowCrossPlatformFallback: false
        ).get()
        XCTAssertEqual(serialWin.sourceId, serialS1.id)
        XCTAssertEqual(s0Count.value, 2)
        XCTAssertEqual(s1Count.value, 2)
        if let t0 = s0PhaseBStart.time, let t1 = s1PhaseBStart.time {
            XCTAssertGreaterThanOrEqual(t1 - t0, 0.12, "Phase B must execute cooling sources serially (waveSize == 1)")
        } else {
            XCTFail("Expected both Phase B timestamps to be recorded")
        }
    }

    @MainActor
    func testAllTimeoutResolveReturnsWeakNetworkTimeoutAndPreventsAutoSkip() async throws {
        let timedOutErr = NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorTimedOut,
            userInfo: [NSLocalizedDescriptionKey: "The request timed out."]
        )
        let timeoutMode = SendableOnlineFlag(true)

        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/weak-api") {
                if timeoutMode.isOnline {
                    return MockHttpStub(error: timedOutErr)
                }
                return MockHttpStub(statusCode: 200, body: Data(#"{"error":"无版权"}"#.utf8))
            }
            return MockHttpStub(error: timedOutErr)
        }

        let env = try await makeTestEnvironment(
            isConnected: true,
            autoSkipDelayNs: 20_000_000,
            scriptUrlTimeoutSec: 1.0,
            phaseBScriptUrlTimeoutSec: 1.5,
            streamProbeTimeoutSec: 1.0,
            resolveTotalBudgetSec: 6.0
        )
        let player = env.player
        defer { player.clearQueue() }

        let singleTierScript = """
        /**
         * @name WeakNetSource
         * @version 1.0.0
         * @author TestSuite
         */
        const { EVENT_NAMES, on, send, request } = globalThis.lx
        on(EVENT_NAMES.request, ({ action }) => {
          if (action !== 'musicUrl') return Promise.reject(new Error('unsupported'))
          return new Promise((resolve, reject) => {
            request('https://mock.weaknet.test/weak-api', { method: 'get', timeout: 5000 }, (err, resp, body) => {
              if (err) return reject(err)
              if (resp && resp.statusCode === 200 && body && body.url) return resolve(body.url)
              reject(new Error((body && body.error) || 'failed'))
            })
          })
        })
        send(EVENT_NAMES.inited, {
          status: true,
          sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k'] } }
        })
        """
        let weakSource = try await importAndWaitReady(singleTierScript, into: env.userApi)

        let tracks = [makeTrack(0), makeTrack(1), makeTrack(2)]

        // 1. Direct resolveStream produces LxRuntimeError.weakNetworkTimeout
        let directRes = await env.userApi.resolveStream(
            track: tracks[0],
            preferredQuality: .q128k,
            allowCrossPlatformFallback: false
        )
        switch directRes {
        case .success:
            XCTFail("Expected weak-network timeout failure")
        case .failure(let error):
            XCTAssertTrue((error as? LxRuntimeError)?.isWeakNetworkTimeout == true)
            XCTAssertEqual(error.localizedDescription, "网络信号较弱，解析《Track 0》超时，点击播放重试")
        }

        // 2. PlayerController must NOT auto-skip on weak-network timeout and must preserve friendly retry prompt
        env.userApi.clearCooldowns(forSourceId: weakSource.id)
        var events: [PlayerUiEvent] = []
        let bag = player.events.sink { events.append($0) }
        defer { bag.cancel() }

        env.settingsStore.update { $0.autoFallbackSource = false }
        player.playTracks(tracks, startIndex: 0)

        let sawWeakTimeoutToast = await waitUntilOnMain(timeoutSeconds: 6.0) {
            !player.state.isBuffering &&
                events.contains { $0.message == "网络信号较弱，解析《Track 0》超时，点击播放重试" }
        }
        XCTAssertTrue(sawWeakTimeoutToast)
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(player.state.currentIndex, 0, "Weak-network timeout must never auto-skip to next track")
        XCTAssertFalse(player.state.isPlaying)
        XCTAssertFalse(player.state.isBuffering)
        XCTAssertFalse(events.contains { $0.message.contains("已自动跳至下一首") })
        XCTAssertEqual(player.effectiveNowPlayingPlaybackRate, 0.0)

        // 3. Contrast: explicit copyright/resource miss MUST still auto-skip cleanly
        env.userApi.clearCooldowns(forSourceId: weakSource.id)
        events.removeAll()
        timeoutMode.isOnline = false
        player.playTracks([tracks[0], tracks[1]], startIndex: 0)
        let didAutoSkipOnExplicitMiss = await waitUntilOnMain(timeoutSeconds: 8.0) {
            player.state.currentIndex == 1 &&
                events.contains { $0.message == "《Track 0》暂无可用音源，已自动跳至下一首" }
        }
        XCTAssertTrue(didAutoSkipOnExplicitMiss, "Explicit resource miss must preserve auto-skip behavior")
    }

    @MainActor
    func testRemotePlayCommandDuringAutoSkipCountdownCancelsCountdownAndKeepsNowPlayingResponsiveWhileResolving() async throws {
        let shouldSucceed = SendableOnlineFlag(false)
        let slowDelay = SendableOnlineFlag(false)

        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/remote-play-api") {
                if !shouldSucceed.isOnline {
                    return MockHttpStub(statusCode: 200, body: Data(#"{"error":"无版权"}"#.utf8))
                }
                let delay: TimeInterval = slowDelay.isOnline ? 2.0 : 0.35
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.remoteplay.test/ok.mp3"}"#.utf8),
                    delaySeconds: delay
                )
            }
            if url.contains("/ok.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Range": "bytes 0-4095/4800000", "Content-Length": "4096"],
                    body: Data(repeating: 0x66, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        // Long 3s auto-skip delay so we deterministically tap remote Play during the pending countdown
        let env = try await makeTestEnvironment(isConnected: true, autoSkipDelayNs: 3_000_000_000)
        let player = env.player
        defer { player.clearQueue() }
        env.settingsStore.update { $0.autoFallbackSource = false }

        let source = try await importAndWaitReady(
            makeHttpScript(name: "RemotePlaySource", requestUrlExpr: "'https://mock.remoteplay.test/remote-play-api'"),
            into: env.userApi
        )

        var events: [PlayerUiEvent] = []
        let bag = player.events.sink { events.append($0) }
        defer { bag.cancel() }

        let tracks = [makeTrack(0), makeTrack(1)]
        player.playTracks(tracks, startIndex: 0)

        let enteredCountdown = await waitUntilOnMain(timeoutSeconds: 6.0) {
            !player.state.isBuffering &&
                !player.state.isPlaying &&
                events.contains { $0.message == "《Track 0》暂无可用音源，已自动跳至下一首" }
        }
        XCTAssertTrue(enteredCountdown)
        XCTAssertEqual(player.state.currentIndex, 0)
        XCTAssertEqual(player.effectiveNowPlayingPlaybackRate, 0.0)

        // User taps Play on Dynamic Island / Lock Screen during the auto-skip countdown
        shouldSucceed.isOnline = true
        player.handleRemotePlayCommand()

        // Must immediately cancel countdown, start retrying track 0, and keep Now Playing rate == 1.0 while resolving
        XCTAssertEqual(player.state.currentIndex, 0)
        XCTAssertTrue(player.state.isBuffering, "handleRemotePlayCommand must NOT swallow tap during auto-skip countdown")
        XCTAssertEqual(player.effectiveNowPlayingPlaybackRate, 1.0, "Now Playing playback rate must remain 1.0 while resolving for active Dynamic Island responsiveness")

        // A duplicate Play command while already resolving must NOT cancel/pause resolution
        player.handleRemotePlayCommand()
        XCTAssertTrue(player.state.isBuffering)

        let retriedSucceeded = await waitUntilOnMain(timeoutSeconds: 6.0) {
            player.state.activeStreamSourceId == source.id &&
                player.state.activeProviderName == source.name
        }
        XCTAssertTrue(retriedSucceeded)
        XCTAssertEqual(player.state.currentIndex, 0, "Retried track 0 must stay active without auto-skipping to track 1")

        // Pausing while resolving must immediately drop Now Playing playback rate back to 0.0
        slowDelay.isOnline = true
        player.selectQueueIndex(1)
        XCTAssertEqual(player.state.currentIndex, 1)
        XCTAssertTrue(player.state.isBuffering)
        XCTAssertEqual(player.effectiveNowPlayingPlaybackRate, 1.0)

        player.pause()
        XCTAssertFalse(player.state.isBuffering)
        XCTAssertFalse(player.state.isPlaying)
        XCTAssertEqual(player.effectiveNowPlayingPlaybackRate, 0.0, "Pausing during resolve must immediately reset Now Playing playback rate to 0.0")
    }

    func testWaveTimeoutWatchdogPreventsSlowLosingProbeFromStallingTimedOutFallback() async throws {
        let timedOutErr = NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorTimedOut,
            userInfo: [NSLocalizedDescriptionKey: "The request timed out."]
        )

        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/wd-src-a") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.watchdog.test/a-timeout.mp3"}"#.utf8), delaySeconds: 0.01)
            }
            if url.contains("/wd-src-b") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.watchdog.test/b-hung-probe.mp3"}"#.utf8), delaySeconds: 0.01)
            }
            if url.contains("/a-timeout.mp3") {
                return MockHttpStub(error: timedOutErr)
            }
            if url.contains("/b-hung-probe.mp3") {
                // Deliberately hangs well past waveTimeoutSec (1.0s) and streamProbeTimeoutSec (4.0s)
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Range": "bytes 0-4095/4800000", "Content-Length": "4096"],
                    body: Data(repeating: 0x11, count: 128),
                    delaySeconds: 6.0
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        // resolveTotalBudgetSec = 1.0s clamps waveTimeoutSec to ~1.0s while streamProbeTimeoutSec = 4.0s
        // so the raceFirstValid waveTimeout watchdog (not probeSession) deterministically cuts off the hung probe.
        let env = try await makeTestEnvironment(
            scriptUrlTimeoutSec: 0.35,
            phaseBScriptUrlTimeoutSec: 0.80,
            streamProbeTimeoutSec: 4.0,
            resolveTotalBudgetSec: 1.0
        )
        let sourceA = try await importAndWaitReady(
            makeHttpScript(name: "WatchdogFallbackA", requestUrlExpr: "'https://mock.watchdog.test/wd-src-a'"),
            into: env.userApi
        )
        _ = try await importAndWaitReady(
            makeHttpScript(name: "WatchdogHungProbeB", requestUrlExpr: "'https://mock.watchdog.test/wd-src-b'"),
            into: env.userApi
        )

        let started = Date()
        let resolved = try await env.userApi.resolveStream(
            track: makeTrack(301),
            preferredQuality: .q320k,
            allowCrossPlatformFallback: false
        ).get()
        let elapsed = Date().timeIntervalSince(started)

        XCTAssertEqual(resolved.sourceId, sourceA.id)
        XCTAssertEqual(resolved.url, "https://mock.watchdog.test/a-timeout.mp3")
        XCTAssertTrue(resolved.isUnverifiedProbeFallback)
        XCTAssertLessThan(elapsed, 2.2, "Wave-timeout watchdog must return timedOutFallback promptly without waiting for hung losing probe")

        let cancelledHungProbe = await waitUntil(timeoutSeconds: 2.0) {
            MockURLProtocol.cancelledURLs.contains { $0.contains("/b-hung-probe.mp3") }
        }
        XCTAssertTrue(cancelledHungProbe, "Wave-timeout watchdog must cancel hung losing probe task")
    }

    func testPreferredSourceAndStrictSourceLockTimeoutHandlingParity() async throws {
        let timedOutErr = NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorTimedOut,
            userInfo: [NSLocalizedDescriptionKey: "The request timed out."]
        )

        // Part A: preferredSourceId != nil, strictSourceLock = false
        // Timing out on FLAC must immediately break out of preferredSource's quality chain after 1 attempt
        // and hand off to healthy backup otherSources without hammering 320k / 128k.
        let prefTiersLogged = SendableStringLog()
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/pref-slow") {
                if let range = url.range(of: "t=") {
                    prefTiersLogged.append(String(url[range.upperBound...]))
                }
                return MockHttpStub(error: timedOutErr)
            }
            if url.contains("/backup-fast") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.preflock.test/backup-flac.flac"}"#.utf8))
            }
            if url.contains("/backup-flac.flac") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/flac", "Content-Range": "bytes 0-4095/28000000", "Content-Length": "4096"],
                    body: Data(repeating: 0x22, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment(
            scriptUrlTimeoutSec: 1.0,
            phaseBScriptUrlTimeoutSec: 1.8,
            streamProbeTimeoutSec: 1.0,
            resolveTotalBudgetSec: 10.0
        )
        let prefSource = try await importAndWaitReady(
            makeHttpScript(name: "PreferredSlowSource", requestUrlExpr: "'https://mock.preflock.test/pref-slow?t=' + info.type"),
            into: env.userApi
        )
        let backupSource = try await importAndWaitReady(
            makeHttpScript(name: "BackupFastSource", requestUrlExpr: "'https://mock.preflock.test/backup-fast?t=' + info.type"),
            into: env.userApi
        )

        let handoffWin = try await env.userApi.resolveStream(
            track: makeTrack(401),
            preferredQuality: .flac,
            allowCrossPlatformFallback: false,
            preferredSourceId: prefSource.id,
            strictSourceLock: false
        ).get()
        XCTAssertEqual(handoffWin.sourceId, backupSource.id)
        XCTAssertTrue(handoffWin.switchedSource)
        XCTAssertEqual(handoffWin.quality, .flac)
        XCTAssertEqual(
            prefTiersLogged.values,
            ["flac"],
            "Non-strict preferredSource must break after 1 timeout attempt and hand off immediately to backup sources"
        )

        // Part B: strictSourceLock = true
        // Timing out on FLAC must skip intermediate 320k tier and execute at most 1 relaxed phaseBScriptUrlTimeoutSec
        // retry on 128k, succeeding if that retry responds within the relaxed budget.
        let lockedTiersLogged = SendableStringLog()
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/strict-locked") {
                let tier = url.range(of: "t=").map { String(url[$0.upperBound...]) } ?? ""
                lockedTiersLogged.append(tier)
                if tier == "flac" {
                    // Exceeds Phase A 0.35s timeout -> triggers real LxJsRuntime timeout
                    return MockHttpStub(
                        statusCode: 200,
                        body: Data(#"{"url":"https://mock.strictlock.test/never-flac.flac"}"#.utf8),
                        delaySeconds: 0.85
                    )
                }
                // Exceeds Phase A 0.35s, succeeds within relaxed phaseBScriptUrlTimeoutSec (1.50s)
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.strictlock.test/locked-128k.mp3"}"#.utf8),
                    delaySeconds: 0.50
                )
            }
            if url.contains("/locked-128k.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Range": "bytes 0-4095/4800000", "Content-Length": "4096"],
                    body: Data(repeating: 0x33, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let strictEnv = try await makeTestEnvironment(
            scriptUrlTimeoutSec: 0.35,
            phaseBScriptUrlTimeoutSec: 1.50,
            streamProbeTimeoutSec: 1.20,
            resolveTotalBudgetSec: 10.0
        )
        let lockedSource = try await importAndWaitReady(
            makeHttpScript(name: "StrictLockedSource", requestUrlExpr: "'https://mock.strictlock.test/strict-locked?t=' + info.type"),
            into: strictEnv.userApi
        )

        let strictWin = try await strictEnv.userApi.resolveStream(
            track: makeTrack(402),
            preferredQuality: .flac,
            allowCrossPlatformFallback: false,
            preferredSourceId: lockedSource.id,
            strictSourceLock: true
        ).get()
        XCTAssertEqual(strictWin.sourceId, lockedSource.id)
        XCTAssertEqual(strictWin.quality, .q128k)
        XCTAssertEqual(strictWin.url, "https://mock.strictlock.test/locked-128k.mp3")
        XCTAssertEqual(
            lockedTiersLogged.values,
            ["flac", "128k"],
            "strictSourceLock must skip intermediate 320k tier and perform 1 relaxed retry on 128k"
        )

        // Part B2: When strictSourceLock relaxed 128k retry also times out, fail cleanly after at most 1 retry
        let capTiersLogged = SendableStringLog()
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/strict-locked") {
                let tier = url.range(of: "t=").map { String(url[$0.upperBound...]) } ?? ""
                capTiersLogged.append(tier)
                return MockHttpStub(error: timedOutErr)
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }
        strictEnv.userApi.clearCooldowns(forSourceId: lockedSource.id)

        let strictFail = await strictEnv.userApi.resolveStream(
            track: makeTrack(403),
            preferredQuality: .flac,
            allowCrossPlatformFallback: false,
            preferredSourceId: lockedSource.id,
            strictSourceLock: true
        )
        if case .success(let unexpected) = strictFail {
            XCTFail("Expected strictSourceLock failure when both Phase A and relaxed retry time out, got \(unexpected.url)")
        }
        XCTAssertEqual(
            capTiersLogged.values,
            ["flac", "128k"],
            "strictSourceLock must execute at most 1 relaxed retry after Phase A timeout"
        )
    }

    func testResolveWideTimedOutFallbackDoesNotShortCircuitHealthyWaveOrLowerTier() async throws {
        let timedOutErr = NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorTimedOut,
            userInfo: [NSLocalizedDescriptionKey: "The request timed out."]
        )

        // Subtest A: Multi-wave regression (exact real-device Cloudflare 522 bug)
        // Metered waveSize = 2: Wave 0 = [P0, P1] both hit probe .timedOut; Wave 1 = [P2] returns .playable.
        // Wave 0 probe timeouts MUST NOT short-circuit Wave 1!
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/mw-p0") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.multiwave.test/cf522-0.flac"}"#.utf8))
            }
            if url.contains("/mw-p1") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.multiwave.test/cf522-1.flac"}"#.utf8))
            }
            if url.contains("/mw-p2") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.multiwave.test/healthy-2.flac"}"#.utf8))
            }
            if url.contains("/cf522-0.flac") || url.contains("/cf522-1.flac") {
                return MockHttpStub(error: timedOutErr)
            }
            if url.contains("/healthy-2.flac") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/flac", "Content-Range": "bytes 0-4095/28000000", "Content-Length": "4096"],
                    body: Data(repeating: 0x11, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let waveEnv = try await makeTestEnvironment(isConnected: true, isMetered: true)
        _ = try await importAndWaitReady(
            makeHttpScript(name: "Wave0Blackhole0", requestUrlExpr: "'https://mock.multiwave.test/mw-p0'"),
            into: waveEnv.userApi
        )
        _ = try await importAndWaitReady(
            makeHttpScript(name: "Wave0Blackhole1", requestUrlExpr: "'https://mock.multiwave.test/mw-p1'"),
            into: waveEnv.userApi
        )
        let wave1Healthy2 = try await importAndWaitReady(
            makeHttpScript(name: "Wave1Healthy2", requestUrlExpr: "'https://mock.multiwave.test/mw-p2'"),
            into: waveEnv.userApi
        )

        let multiWaveWin = try await waveEnv.userApi.resolveStream(
            track: makeTrack(501),
            preferredQuality: .flac,
            allowCrossPlatformFallback: false
        ).get()
        XCTAssertEqual(multiWaveWin.sourceId, wave1Healthy2.id, "Wave 0 probe timeouts must not short-circuit Wave 1 healthy source")
        XCTAssertEqual(multiWaveWin.url, "https://mock.multiwave.test/healthy-2.flac")
        XCTAssertFalse(multiWaveWin.isUnverifiedProbeFallback)
        XCTAssertTrue(multiWaveWin.switchedSource)

        // Subtest B: High-tier FLAC probe timeout must cool down that source in Phase A and allow lower-tier 128k .playable to win
        let flacBlackholeAttempts = SendableIntCounter()
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/lt-flac-blackhole") {
                flacBlackholeAttempts.increment()
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.lowertier.test/cf522.flac"}"#.utf8))
            }
            if url.contains("/lt-128k-ok") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.lowertier.test/ok-128k.mp3"}"#.utf8))
            }
            if url.contains("/cf522.flac") {
                return MockHttpStub(error: timedOutErr)
            }
            if url.contains("/ok-128k.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Range": "bytes 0-4095/4800000", "Content-Length": "4096"],
                    body: Data(repeating: 0x22, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let tierEnv = try await makeTestEnvironment(isConnected: true, isMetered: false)
        _ = try await importAndWaitReady(
            makeHttpScript(name: "FlacBlackholeSource", requestUrlExpr: "'https://mock.lowertier.test/lt-flac-blackhole'"),
            into: tierEnv.userApi
        )
        let only128kScript = """
        /**
         * @name Healthy128kSource
         * @version 1.0.0
         * @author TestSuite
         */
        const { EVENT_NAMES, on, send, request } = globalThis.lx
        on(EVENT_NAMES.request, ({ action }) => {
          if (action !== 'musicUrl') return Promise.reject(new Error('unsupported'))
          return new Promise((resolve, reject) => {
            request('https://mock.lowertier.test/lt-128k-ok', { method: 'get', timeout: 5000 }, (err, resp, body) => {
              if (err) return reject(err)
              if (resp && resp.statusCode === 200 && body && body.url) return resolve(body.url)
              reject(new Error('failed'))
            })
          })
        })
        send(EVENT_NAMES.inited, {
          status: true,
          sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k'] } }
        })
        """
        let healthy128kSource = try await importAndWaitReady(only128kScript, into: tierEnv.userApi)

        let lowerTierWin = try await tierEnv.userApi.resolveStream(
            track: makeTrack(502),
            preferredQuality: .flac,
            allowCrossPlatformFallback: false
        ).get()
        XCTAssertEqual(lowerTierWin.sourceId, healthy128kSource.id, "Lower quality tier playable source must beat upper-tier probe timeout")
        XCTAssertEqual(lowerTierWin.quality, .q128k)
        XCTAssertFalse(lowerTierWin.isUnverifiedProbeFallback)
        XCTAssertEqual(flacBlackholeAttempts.value, 1, "Probe-timed-out source must enter 15s cooldown and not be re-probed on 320k/128k in Phase A")

        // Subtest C: When ALL healthy sources across ALL waves return probe .timedOut, resolveStream returns global
        // timedOutFallback (isUnverifiedProbeFallback == true) right after Phase A without dynamic search stall;
        // and strictSourceLock with a probe-timeout URL skips redundant 8s 128k script retry.
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/allto-s0") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.allto.test/s0-timeout.flac"}"#.utf8))
            }
            if url.contains("/allto-s1") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.allto.test/s1-timeout.flac"}"#.utf8))
            }
            if url.contains("/allto-s2") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.allto.test/s2-timeout.flac"}"#.utf8))
            }
            if url.contains("mock.allto.test/") {
                return MockHttpStub(error: timedOutErr)
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let allToEnv = try await makeTestEnvironment(isConnected: true, isMetered: true)
        let s0 = try await importAndWaitReady(
            makeHttpScript(name: "AllTimeoutS0", requestUrlExpr: "'https://mock.allto.test/allto-s0?t=' + info.type"),
            into: allToEnv.userApi
        )
        let s1 = try await importAndWaitReady(
            makeHttpScript(name: "AllTimeoutS1", requestUrlExpr: "'https://mock.allto.test/allto-s1?t=' + info.type"),
            into: allToEnv.userApi
        )
        _ = try await importAndWaitReady(
            makeHttpScript(name: "AllTimeoutS2", requestUrlExpr: "'https://mock.allto.test/allto-s2?t=' + info.type"),
            into: allToEnv.userApi
        )

        let globalFallback = try await allToEnv.userApi.resolveStream(
            track: makeTrack(503),
            preferredQuality: .flac,
            allowCrossPlatformFallback: true
        ).get()
        XCTAssertTrue(globalFallback.sourceId == s0.id || globalFallback.sourceId == s1.id)
        XCTAssertTrue(globalFallback.isUnverifiedProbeFallback)
        XCTAssertFalse(
            MockURLProtocol.requestedURLs.contains { url in
                url.contains("music.163.com") || url.contains("u.y.qq.com") || url.contains("kuwo.cn") || url.contains("kugou.com")
            },
            "Global probe-timeout fallback after Phase A must return immediately without stalling on dynamic search"
        )

        // strictSourceLock probe-timeout verification: script succeeded -> probe timed out -> no redundant 128k retry
        allToEnv.userApi.clearCooldowns(forSourceId: s0.id)
        let strictTiers = SendableStringLog()
        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/allto-s0") {
                if let range = url.range(of: "t=") {
                    strictTiers.append(String(url[range.upperBound...]))
                }
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.allto.test/s0-timeout.flac"}"#.utf8))
            }
            if url.contains("mock.allto.test/s0-timeout.flac") {
                return MockHttpStub(error: timedOutErr)
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let strictProbeFallback = try await allToEnv.userApi.resolveStream(
            track: makeTrack(504),
            preferredQuality: .flac,
            allowCrossPlatformFallback: false,
            preferredSourceId: s0.id,
            strictSourceLock: true
        ).get()
        XCTAssertEqual(strictProbeFallback.sourceId, s0.id)
        XCTAssertTrue(strictProbeFallback.isUnverifiedProbeFallback)
        XCTAssertEqual(
            strictTiers.values,
            ["flac"],
            "strictSourceLock must not run a redundant 128k script retry once a probe-timeout fallback URL is already saved"
        )
    }

    @MainActor
    func testPlayerControllerExcludesUnverifiedProbeFallbackImmediatelyOnStartupFailure() async throws {
        let timedOutErr = NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorTimedOut,
            userInfo: [NSLocalizedDescriptionKey: "The request timed out."]
        )
        let dead522Attempts = SendableIntCounter()
        let backupAttempts = SendableIntCounter()

        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/dead522-api") {
                dead522Attempts.increment()
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.unverified.test/dead522.mp3"}"#.utf8))
            }
            if url.contains("/dead522.mp3") {
                return MockHttpStub(error: timedOutErr)
            }
            if url.contains("/backup-recovery-api") {
                let n = backupAttempts.increment()
                if n == 1 {
                    return MockHttpStub(statusCode: 200, body: Data(#"{"error":"无版权"}"#.utf8))
                }
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.unverified.test/backup-ok.mp3"}"#.utf8))
            }
            if url.contains("/backup-ok.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Range": "bytes 0-4095/4800000", "Content-Length": "4096"],
                    body: Data(repeating: 0x33, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        let env = try await makeTestEnvironment(isConnected: true, autoSkipDelayNs: 20_000_000)
        let player = env.player
        defer { player.clearQueue() }
        env.settingsStore.update { $0.autoFallbackSource = false }

        let dead522Source = try await importAndWaitReady(
            makeHttpScript(name: "Dead522Source", requestUrlExpr: "'https://mock.unverified.test/dead522-api'"),
            into: env.userApi
        )
        let backupSource = try await importAndWaitReady(
            makeHttpScript(name: "HealthyRecoverySource", requestUrlExpr: "'https://mock.unverified.test/backup-recovery-api'"),
            into: env.userApi
        )

        var events: [PlayerUiEvent] = []
        let bag = player.events.sink { events.append($0) }
        defer { bag.cancel() }

        player.playTracks([makeTrack(601)], startIndex: 0)
        let loadedDeadFallback = await waitUntilOnMain(timeoutSeconds: 6.0) {
            player.state.activeStreamSourceId == dead522Source.id &&
                player.state.activeProviderName == dead522Source.name
        }
        XCTAssertTrue(loadedDeadFallback)
        XCTAssertEqual(dead522Attempts.value, 1)

        // Trigger a transient timeout error BEFORE media ever becomes ready.
        // Because the active stream is an unverified probe-timeout fallback, PlayerController must override
        // kind to .streamOrSourceBroken (excludeCurrentSource = true, preferSameSourceFirst = false) and switch
        // directly to HealthyRecoverySource without retrying Dead522Source.
        player.simulateRuntimeErrorForTesting(error: timedOutErr)

        let switchedToHealthyBackup = await waitUntilOnMain(timeoutSeconds: 8.0) {
            events.contains { $0.message == "音频流异常，正在自动切换备用音源续播…" } &&
                (player.state.activeStreamSourceId == backupSource.id || backupAttempts.value >= 2)
        }
        XCTAssertTrue(switchedToHealthyBackup, "Startup failure on unverified probe fallback must exclude dead source and switch to backup")
        // Real AVPlayer in simulator cannot resolve mock.unverified.test after switching to HealthyRecoverySource
        // and may emit a subsequent transient-network toast for the verified backup stream; assert that no
        // same-source transient-network retry occurred before switching away from the unverified fallback.
        let switchEventIndex = events.firstIndex { $0.message == "音频流异常，正在自动切换备用音源续播…" }
        let eventsBeforeSwitch = switchEventIndex.map { Array(events[..<$0]) } ?? events
        XCTAssertFalse(
            eventsBeforeSwitch.contains { $0.message == "网络波动，正在自动恢复播放…" },
            "Startup failure on unverified probe fallback must not use same-source transient network retry"
        )
        XCTAssertEqual(dead522Attempts.value, 1, "Unverified probe fallback source must NEVER be retried after failing at startup")
        XCTAssertGreaterThanOrEqual(backupAttempts.value, 2)
    }

    func testTenSourceSlidingWindowReplayPrunesBrokenAndRecoversOn320kWithoutBarrierStall() async throws {
        let timedOutErr = NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorTimedOut,
            userInfo: [NSLocalizedDescriptionKey: "The request timed out."]
        )

        let s0Calls = SendableStringLog()
        let s1Calls = SendableStringLog()
        let s2Calls = SendableStringLog()
        let s4Calls = SendableStringLog()
        let s5Calls = SendableStringLog()
        let s7Calls = SendableStringLog()
        let s3FlacStart = SendableTimeBox()
        let s6FlacStart = SendableTimeBox()

        MockURLProtocol.configure { req in
            let url = req.url?.absoluteString ?? ""
            let tier = url.range(of: "t=").map { String(url[$0.upperBound...]) } ?? ""

            if url.contains("/r10-s0") {
                s0Calls.append(tier)
                return MockHttpStub(statusCode: 200, body: Data(#"{"error":"获取服务器令牌失败"}"#.utf8))
            }
            if url.contains("/r10-s1") {
                s1Calls.append(tier)
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.replay10.test/cf522-a.flac"}"#.utf8))
            }
            if url.contains("/r10-s2") {
                s2Calls.append(tier)
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.replay10.test/cf522-b.flac"}"#.utf8))
            }
            if url.contains("/r10-s3") {
                if tier == "flac" && s3FlacStart.time == nil {
                    s3FlacStart.time = ProcessInfo.processInfo.systemUptime
                }
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.replay10.test/never-s3.flac"}"#.utf8),
                    delaySeconds: 0.90
                )
            }
            if url.contains("/r10-s4") {
                s4Calls.append(tier)
                return MockHttpStub(statusCode: 200, body: Data(#"{"error":"Chain validation failed"}"#.utf8))
            }
            if url.contains("/r10-s5") {
                s5Calls.append(tier)
                return MockHttpStub(statusCode: 200, body: Data(#"{"error":"所有音质尝试均失败"}"#.utf8))
            }
            if url.contains("/r10-s6") {
                if tier == "flac" && s6FlacStart.time == nil {
                    s6FlacStart.time = ProcessInfo.processInfo.systemUptime
                }
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.replay10.test/never-s6.flac"}"#.utf8),
                    delaySeconds: 0.90
                )
            }
            if url.contains("/r10-s7") {
                s7Calls.append(tier)
                if tier == "flac" {
                    return MockHttpStub(error: timedOutErr)
                }
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.replay10.test/winner-320k.mp3"}"#.utf8),
                    delaySeconds: 0.01
                )
            }
            if url.contains("/r10-s8") {
                return MockHttpStub(
                    statusCode: 200,
                    body: Data(#"{"url":"https://mock.replay10.test/never-s8.flac"}"#.utf8),
                    delaySeconds: 0.90
                )
            }
            if url.contains("/r10-s9") {
                return MockHttpStub(statusCode: 200, body: Data(#"{"url":"https://mock.replay10.test/403-s9.mp3"}"#.utf8))
            }
            if url.contains("/cf522-a.flac") || url.contains("/cf522-b.flac") {
                return MockHttpStub(error: timedOutErr)
            }
            if url.contains("/403-s9.mp3") {
                return MockHttpStub(statusCode: 403, headers: ["Content-Type": "text/plain"], body: Data())
            }
            if url.contains("/winner-320k.mp3") {
                return MockHttpStub(
                    statusCode: 206,
                    headers: ["Content-Type": "audio/mpeg", "Content-Range": "bytes 0-4095/4800000", "Content-Length": "4096"],
                    body: Data(repeating: 0x44, count: 128)
                )
            }
            return MockHttpStub(statusCode: 404, body: Data())
        }

        // Unmetered maxConcurrency = 4; scriptUrlTimeoutSec = 0.45s so rigid 3-wave barriers for S3/S6/S8
        // would take >= 1.35s, whereas sliding-window backfills freed slots immediately while S3 is still pending.
        let env = try await makeTestEnvironment(
            isConnected: true,
            isMetered: false,
            scriptUrlTimeoutSec: 0.45,
            phaseBScriptUrlTimeoutSec: 1.00,
            streamProbeTimeoutSec: 0.80,
            resolveTotalBudgetSec: 12.0
        )

        var importedSources: [UserApiSource] = []
        for idx in 0..<10 {
            let src = try await importAndWaitReady(
                makeHttpScript(
                    name: "Replay10Source\(idx)",
                    requestUrlExpr: "'https://mock.replay10.test/r10-s\(idx)?t=' + info.type"
                ),
                into: env.userApi
            )
            importedSources.append(src)
        }
        let s7WinnerSource = importedSources[7]

        let started = Date()
        let resolved = try await env.userApi.resolveStream(
            track: makeTrack(701),
            preferredQuality: .flac,
            allowCrossPlatformFallback: false
        ).get()
        let elapsed = Date().timeIntervalSince(started)

        XCTAssertEqual(resolved.sourceId, s7WinnerSource.id)
        XCTAssertEqual(resolved.quality, .q320k)
        XCTAssertEqual(resolved.url, "https://mock.replay10.test/winner-320k.mp3")
        XCTAssertFalse(resolved.isUnverifiedProbeFallback, "Verified 320k playable stream must beat 522 probe-timeout fallback")

        // Sliding-window verification: S6 must start while S3 is still in-flight (before S3's 0.45s timeout),
        // and total resolve elapsed time must stay well under rigid 3-wave barrier time (>= 1.35s).
        if let t3 = s3FlacStart.time, let t6 = s6FlacStart.time {
            XCTAssertLessThan(t6 - t3, 0.35, "Sliding window must immediately backfill freed slots while slow S3 is still pending")
        } else {
            XCTFail("Expected both S3 and S6 FLAC start timestamps to be recorded")
        }
        XCTAssertLessThan(elapsed, 1.30, "Sliding-window 10-source resolve must avoid multi-wave barrier stalls")

        // Pruning & cooldown verification: broken/522 sources called ONLY once on flac and 0 times on 320k;
        // S7's 1st script timeout on flac must NOT cooldown S7 when lower tiers (320k/128k) remain.
        XCTAssertEqual(s0Calls.values, ["flac"], "Server-token failure must be pruned after flac and called 0 times on 320k")
        XCTAssertEqual(s1Calls.values, ["flac"], "522 probe-timeout source S1 must cool down after flac and not re-probe on 320k")
        XCTAssertEqual(s2Calls.values, ["flac"], "522 probe-timeout source S2 must cool down after flac and not re-probe on 320k")
        XCTAssertEqual(s4Calls.values, ["flac"], "SSL Chain validation failed must be pruned after flac and called 0 times on 320k")
        XCTAssertEqual(s5Calls.values, ["flac"], "All-qualities-exhausted miss must be pruned after flac and called 0 times on 320k")
        XCTAssertEqual(s7Calls.values, ["flac", "320k"], "1st script timeout on flac with lower tiers must allow immediate 320k win")
    }
}
