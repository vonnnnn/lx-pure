import AVFoundation
import Combine
import Foundation
import MediaPlayer
import SwiftUI
import UIKit

struct PlayerUiEvent: Identifiable, Sendable {
    let id = UUID()
    let message: String
    let actionLabel: String?
    let openSourceManager: Bool

    init(message: String, actionLabel: String? = nil, openSourceManager: Bool = false) {
        self.message = message
        self.actionLabel = actionLabel
        self.openSourceManager = openSourceManager
    }
}

struct PlayerState: Equatable {
    var queue: [Track] = []
    var currentIndex: Int = -1
    var queueSource: PlaybackQueueSource? = nil
    var isPlaying: Bool = false
    var isBuffering: Bool = false
    var positionMs: Int64 = 0
    var durationMs: Int64 = 0
    var repeatMode: RepeatMode = .listLoop
    var heartModeEnabled: Bool = false
    var activeQualityBadge: String? = nil
    var activeProviderName: String? = nil
    var activeStreamSourceId: String? = nil
    var lyrics: ParsedLyrics = ParsedLyrics()
    var isLoadingLyrics: Bool = false
    /// Effective lyric calibration (ms). Positive = lyrics show earlier （提前）,
    /// negative = lyrics show later （延后）. Defaults to the auto estimate from
    /// the lyric source; a manual adjustment overrides it per track.
    var lyricOffsetMs: Int64 = 0
    var lyricAutoOffsetMs: Int64 = 0
    var lyricOffsetIsManual: Bool = false
    var ambientPalette: AmbientPalette = .default
    var sleepTimerRemainingMs: Int64? = nil
    var canSkipPrevious: Bool = false
    var canSkipNext: Bool = false

    var currentTrack: Track? {
        guard currentIndex >= 0 && currentIndex < queue.count else { return nil }
        return queue[currentIndex]
    }

    var activeLyricIndex: Int {
        lyrics.activeIndex(at: positionMs + lyricOffsetMs)
    }
}

private struct PreloadedNextItem {
    let forTrackId: String
    let nextIndex: Int
    let track: Track
    let playbackURL: URL
    let isRemote: Bool
    let prebuiltAsset: AVURLAsset?
    let quality: AudioQuality?
    let qualityBadge: String
    let providerName: String
    let sourceId: String?
    let resolvedTrack: Track?
    let resolvedTrackId: String?
    let resolvedPlatformCode: String?
    let cacheKey: String?
    let isUnverifiedProbeFallback: Bool
    let createdAt: Date
}

private struct PendingBackgroundCache {
    let remoteUrlString: String
    let cacheKey: String
    let quality: AudioQuality
    let expectedDurationMs: Int64
}

@MainActor
final class PlaybackProgressModel: ObservableObject {
    @Published var positionMs: Int64 = 0
    @Published var durationMs: Int64 = 0
    @Published var sleepTimerRemainingMs: Int64? = nil
}

@MainActor
final class PlayerController: ObservableObject {
    @Published private(set) var state = PlayerState()
    /// Isolated high-frequency progress observable so 0.4s playback ticks and 1s sleep timer ticks
    /// only redraw FloatingMiniPlayer / FullPlayerView instead of invalidating RootView's entire tree.
    let progress = PlaybackProgressModel()
    let events = PassthroughSubject<PlayerUiEvent, Never>()

    nonisolated static let preferredForwardBufferDurationSec: TimeInterval = 60.0

    private static let preloadWindowMs: Int64 = 20_000
    private static let minTrackDurationForPreloadMs: Int64 = 25_000
    private static let preloadMaxAgeSec: TimeInterval = 300.0
    private static let bufferingWatchdogTimeoutNs: UInt64 = 12_000_000_000
    private static let stablePlaybackResetDeltaMs: Int64 = 8_000
    private static let cursorPersistIntervalSec: TimeInterval = 10.0
    private static let chromeUserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"

    private let player = AVPlayer()
    private let queueNavigator = QueueNavigator()
    private let networkAdvisor: NetworkQualityAdvisor
    private let audioCacheManager: AudioCacheManager
    private let settingsStore: SettingsStore
    private let libraryStore: LibraryStore
    private let playbackSessionStore: PlaybackSessionStore
    private let userApiManager: UserApiManager
    private let musicAggregator: MusicAggregator
    private let downloadManager: DownloadManager
    private let autoSkipDelayNs: UInt64
    private let monotonicNowMs: () -> Int64

    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var itemEndObserver: NSObjectProtocol?
    private var itemFailedObserver: NSObjectProtocol?
    private var itemStalledObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private var sourcesCancellable: AnyCancellable?
    private var networkObserverToken: UUID?

    private var initialRestoreTask: Task<Void, Never>?
    private var resolveTask: Task<Void, Never>?
    private var manualSwitchTask: Task<Void, Never>?
    private var recoveryTask: Task<Void, Never>?
    private var bufferingWatchdogTask: Task<Void, Never>?
    private var preloadTask: Task<Void, Never>?
    private var coverTask: Task<Void, Never>?
    private var lyricTask: Task<Void, Never>?
    private var paletteTask: Task<Void, Never>?
    private var sleepTimerTask: Task<Void, Never>?
    private var lyricBoundaryTask: Task<Void, Never>?
    private var heartModeTask: Task<Void, Never>?
    private static let heartModeDefaultsKey = "lx.heartModeEnabled"

    private var activeLoadToken = UUID()
    private var manualSwitchToken = UUID()
    private var activeLyricToken = UUID()
    private var activeSeekToken = UUID()
    private var isSeeking = false
    private var isRestartingForPlay = false
    private var wantsPlayback = false
    private var hasEnteredReadyForActiveMedia = false
    private var lockedSourceIdForCurrentTrack: String?
    private var activeResolvedTrack: Track?
    private var activeStreamSourceId: String?
    private var activeResolvedTrackId: String?
    private var activeResolvedPlatformCode: String?
    private var activeCacheKey: String?
    private var activeStreamWasUnverifiedFallback = false
    private var pendingBackgroundCache: PendingBackgroundCache?
    private var pendingResumePositionMs: Int64 = 0
    private var pendingQualityOverride: AudioQuality?
    private var lastRecoveryStartPositionMs: Int64 = 0
    private var failedSourcePlatformsForCurrentTrack = Set<String>()
    private var failedSourceTracksForCurrentTrack = Set<String>()
    private var failedTrackIdsForCurrentTrack = Set<String>()
    private var runtimeRetryCount = 0
    private var autoSkippedTrackIndices = Set<Int>()
    private var allowAutoSkipForCurrentLoad = true
    private var preserveExclusionsForCurrentLoad = false
    private var isRecoveringError = false
    private var resumeAfterInterruption = false
    private var hasUserInitiatedPlayback = false
    private var hasHandledLaunchAutoPlay = false
    private var pendingNetworkRecovery: PendingNetworkRecovery?

    private var preloadAttemptedForTrackId: String?
    private var preloadedNext: PreloadedNextItem?
    private var cachedArtworkImage: UIImage?
    private var cachedArtwork: MPMediaItemArtwork?
    private var visualsTrackId: String?
    private var pendingInitialSeekMs: Int64?
    private var lyricsLoadedForTrackId: String?
    private var lastNowPlayingLyricText: String?
    private var lastCursorPersistUptime: TimeInterval = 0
    private var lastPersistedQueueCount: Int = 0
    private var lastPersistedSliceStart: Int = -1
    private var lastPersistedSliceCount: Int = 0
    private var remoteCommandTargets: [(MPRemoteCommand, Any)] = []
    private var listeningTracker = ListeningSessionTracker()

    init(
        networkAdvisor: NetworkQualityAdvisor,
        audioCacheManager: AudioCacheManager,
        settingsStore: SettingsStore,
        libraryStore: LibraryStore,
        playbackSessionStore: PlaybackSessionStore,
        userApiManager: UserApiManager,
        musicAggregator: MusicAggregator,
        downloadManager: DownloadManager,
        autoSkipDelayNs: UInt64 = 1_200_000_000,
        monotonicNowMs: @escaping () -> Int64 = { Int64(ProcessInfo.processInfo.systemUptime * 1000.0) }
    ) {
        self.networkAdvisor = networkAdvisor
        self.audioCacheManager = audioCacheManager
        self.settingsStore = settingsStore
        self.libraryStore = libraryStore
        self.playbackSessionStore = playbackSessionStore
        self.userApiManager = userApiManager
        self.musicAggregator = musicAggregator
        self.downloadManager = downloadManager
        self.autoSkipDelayNs = autoSkipDelayNs
        self.monotonicNowMs = monotonicNowMs
        self.state = PlayerState(heartModeEnabled: UserDefaults.standard.bool(forKey: Self.heartModeDefaultsKey))

        player.automaticallyWaitsToMinimizeStalling = true
        configureAudioSession()
        configureRemoteCommands()
        observePlayerState()
        observeAudioSessionNotifications()
        observeSourceConfigChanges()
        observeNetworkConnectivity()
        restoreLastSessionAsync()
    }

    private func observeNetworkConnectivity() {
        networkObserverToken = networkAdvisor.addConnectivityObserver { [weak self] isConnected in
            guard isConnected else { return }
            Task { @MainActor [weak self] in
                self?.maybeAutoResumeOnNetworkRestored()
            }
        }
    }

    private func maybeAutoResumeOnNetworkRestored() {
        guard let pending = pendingNetworkRecovery else { return }
        let nowMs = monotonicNowMs()
        if nowMs < pending.armedAtMs ||
            (nowMs - pending.armedAtMs) > PlaybackRecoveryPolicy.networkAutoResumeWindowMs {
            pendingNetworkRecovery = nil
            return
        }
        let hasReadySource = userApiManager.hasReadySource()
        guard state.currentTrack?.id == pending.trackId,
              hasReadySource else {
            pendingNetworkRecovery = nil
            return
        }
        let shouldTrigger = PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
            pending: pending,
            isNetworkConnected: networkAdvisor.isNetworkConnected(),
            hasReadySource: hasReadySource,
            currentTrackId: state.currentTrack?.id,
            isPlaying: state.isPlaying,
            isBuffering: state.isBuffering,
            isTransitioningOrRecovering: isRecoveringError || resolveTask != nil || recoveryTask != nil,
            nowMs: nowMs
        )
        guard shouldTrigger else { return }

        pendingNetworkRecovery = nil
        runtimeRetryCount = 0
        events.send(PlayerUiEvent(message: "网络已恢复，正在自动续播…"))
        loadAndPlayCurrent(resetRecoveryState: true, seekToMs: pending.resumePositionMs)
    }

    private func observeSourceConfigChanges() {
        sourcesCancellable = userApiManager.$sources
            .map { list in
                list.map { src in
                    "\(src.id):\(src.enabled):\(src.priority):\(src.status == .ready):\(UserApiManager.computeSourceRevision(for: src))"
                }
            }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                self.clearPreloadedNext()
                if let cur = self.state.currentTrack,
                   !cur.isLocal,
                   !self.state.isPlaying,
                   !self.state.isBuffering,
                   self.resolveTask == nil {
                    self.detachCurrentPlayerItem()
                }
            }
    }

    func invalidatePreload() {
        clearPreloadedNext()
    }

    private func restoreLastSessionAsync() {
        initialRestoreTask?.cancel()
        initialRestoreTask = Task { [weak self] in
            guard let self else { return }
            let restored = await self.playbackSessionStore.loadSessionAsync()
            guard !Task.isCancelled else { return }
            guard !self.hasHandledLaunchAutoPlay,
                  !self.hasUserInitiatedPlayback,
                  self.state.queue.isEmpty,
                  self.resolveTask == nil,
                  self.recoveryTask == nil,
                  !self.isRecoveringError,
                  !self.wantsPlayback,
                  !self.state.isPlaying,
                  !self.state.isBuffering else {
                return
            }
            guard let restored,
                  !restored.queue.isEmpty,
                  restored.queue.indices.contains(restored.currentIndex) else {
                self.hasHandledLaunchAutoPlay = true
                return
            }
            let track = restored.queue[restored.currentIndex]
            self.pendingResumePositionMs = restored.positionMs
            self.lastRecoveryStartPositionMs = restored.positionMs
            self.lastPersistedQueueCount = restored.queue.count
            self.lastPersistedSliceStart = 0
            self.lastPersistedSliceCount = restored.queue.count
            self.queueNavigator.onQueueReplaced(
                queueSize: restored.queue.count,
                startIndex: restored.currentIndex,
                mode: restored.repeatMode
            )
            self.progress.positionMs = restored.positionMs
            self.progress.durationMs = restored.durationMs
            self.progress.sleepTimerRemainingMs = nil
            self.state = PlayerState(
                queue: restored.queue,
                currentIndex: restored.currentIndex,
                queueSource: restored.queueSource,
                isPlaying: false,
                isBuffering: false,
                positionMs: restored.positionMs,
                durationMs: restored.durationMs,
                repeatMode: restored.repeatMode,
                heartModeEnabled: self.state.heartModeEnabled,
                activeQualityBadge: restored.activeQualityBadge,
                activeProviderName: restored.activeProviderName,
                lyrics: ParsedLyrics(),
                isLoadingLyrics: true,
                ambientPalette: .default,
                sleepTimerRemainingMs: nil,
                canSkipPrevious: self.queueNavigator.canSkipPrevious(
                    queueSize: restored.queue.count,
                    currentIndex: restored.currentIndex,
                    mode: restored.repeatMode
                ),
                canSkipNext: self.queueNavigator.canSkipNext(
                    queueSize: restored.queue.count,
                    currentIndex: restored.currentIndex,
                    mode: restored.repeatMode
                )
            )
            self.syncNavigationCapabilities()
            self.hasHandledLaunchAutoPlay = true

            if !self.settingsStore.settings.disableAutoPlayOnLaunch {
                self.loadAndPlayCurrent(resetRecoveryState: true, seekToMs: restored.positionMs)
            } else {
                self.loadMetadataAndVisuals(for: track)
                self.updateNowPlayingInfo()
            }
        }
    }

    func clearCachedArtwork() {
        cachedArtworkImage = nil
        cachedArtwork = nil
    }

    private func computeRelativePersistedIndex(queueCount: Int, currentIndex: Int) -> Int {
        if queueCount > PlaybackSessionStore.maxPersistedQueueSize && lastPersistedSliceStart >= 0 {
            return min(max(currentIndex - lastPersistedSliceStart, 0), max(lastPersistedSliceCount - 1, 0))
        }
        return currentIndex
    }

    private func persistQueueAndCursor(synchronous: Bool = false) {
        lastCursorPersistUptime = ProcessInfo.processInfo.systemUptime
        let qCount = state.queue.count
        if qCount > PlaybackSessionStore.maxPersistedQueueSize {
            let maxSize = PlaybackSessionStore.maxPersistedQueueSize
            let clamped = min(max(state.currentIndex, 0), max(qCount - 1, 0))
            let start = min(max(clamped - maxSize / 2, 0), max(qCount - maxSize, 0))
            lastPersistedQueueCount = qCount
            lastPersistedSliceStart = start
            lastPersistedSliceCount = maxSize
        } else {
            lastPersistedQueueCount = qCount
            lastPersistedSliceStart = 0
            lastPersistedSliceCount = qCount
        }
        playbackSessionStore.saveQueueAndCursor(
            queue: state.queue,
            queueSource: state.queueSource,
            currentIndex: state.currentIndex,
            positionMs: progress.positionMs,
            durationMs: max(progress.durationMs, state.durationMs),
            repeatMode: state.repeatMode,
            activeQualityBadge: state.activeQualityBadge,
            activeProviderName: state.activeProviderName,
            synchronous: synchronous
        )
    }

    private func persistCursor(force: Bool, synchronous: Bool = false) {
        guard let track = state.currentTrack, state.currentIndex >= 0 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !force && (now - lastCursorPersistUptime) < Self.cursorPersistIntervalSec {
            return
        }
        lastCursorPersistUptime = now
        if state.queue.count > PlaybackSessionStore.maxPersistedQueueSize {
            let outsideSlice = lastPersistedQueueCount != state.queue.count ||
                lastPersistedSliceStart < 0 ||
                state.currentIndex < lastPersistedSliceStart ||
                state.currentIndex >= (lastPersistedSliceStart + lastPersistedSliceCount)
            if outsideSlice {
                persistQueueAndCursor(synchronous: synchronous)
                return
            }
        }
        let persistedIdx = computeRelativePersistedIndex(queueCount: state.queue.count, currentIndex: state.currentIndex)
        playbackSessionStore.saveCursorOnly(
            currentIndex: persistedIdx,
            currentTrackId: track.id,
            positionMs: progress.positionMs,
            durationMs: max(progress.durationMs, state.durationMs),
            repeatMode: state.repeatMode,
            activeQualityBadge: state.activeQualityBadge,
            activeProviderName: state.activeProviderName,
            synchronous: synchronous
        )
    }

    func persistSnapshotNow(synchronous: Bool = true) {
        checkpointListeningSessionIfEffective()
        guard state.currentTrack != nil else {
            if synchronous {
                playbackSessionStore.flush()
            }
            return
        }
        if player.currentItem != nil, pendingInitialSeekMs == nil, !isSeeking {
            let secs = player.currentTime().seconds
            if secs.isFinite && secs >= 0 {
                let liveMs = Int64(secs * 1000.0)
                if liveMs > 0 || progress.positionMs == 0 {
                    progress.positionMs = liveMs
                    pendingResumePositionMs = liveMs
                }
            }
        }
        persistCursor(force: true, synchronous: synchronous)
    }

    private func currentLedgerPositionMs() -> Int64? {
        if player.currentItem != nil, resolveTask == nil, state.currentTrack != nil {
            let secs = player.currentTime().seconds
            if secs.isFinite && secs >= 0 {
                return Int64(secs * 1000.0)
            }
        }
        return progress.positionMs > 0 ? progress.positionMs : nil
    }

    func checkpointListeningSessionIfEffective(
        nowEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        notifyVersion: Bool = true
    ) {
        if let snapshot = listeningTracker.checkpointIfEffective(
            nowEpochMs: nowEpochMs,
            nowMonotonicMs: monotonicNowMs(),
            currentPositionMs: currentLedgerPositionMs()
        ) {
            libraryStore.recordListeningEvent(snapshot, notifyVersion: notifyVersion)
        }
    }

    func discardActiveListeningSession() {
        listeningTracker.discardActiveSession()
    }

    private func trackWithResolvedDuration(_ track: Track, resolvedDurationMs: Int64) -> Track {
        guard track.durationMs <= 0 && resolvedDurationMs > 0 else { return track }
        return Track(
            id: track.id,
            title: track.title,
            artist: track.artist,
            album: track.album,
            source: track.source,
            songmid: track.songmid,
            durationMs: resolvedDurationMs,
            coverUrl: track.coverUrl,
            albumId: track.albumId,
            albumMid: track.albumMid,
            hash: track.hash,
            strMediaMid: track.strMediaMid,
            songId: track.songId,
            qualities: track.qualities,
            localUri: track.localUri,
            cachedFilePath: track.cachedFilePath,
            artistNames: track.artistNames
        )
    }

    private func flushListeningSession(
        nowEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        finalPositionMs: Int64? = nil
    ) {
        if let settled = listeningTracker.flush(
            nowEpochMs: nowEpochMs,
            nowMonotonicMs: monotonicNowMs(),
            finalPositionMs: finalPositionMs ?? currentLedgerPositionMs()
        ) {
            libraryStore.recordListeningEvent(settled)
        }
    }

    private func cancelManualSwitch() {
        manualSwitchTask?.cancel()
        manualSwitchTask = nil
        manualSwitchToken = UUID()
    }

    private func resetTrackSourceLock() {
        lockedSourceIdForCurrentTrack = nil
        activeResolvedTrack = nil
    }

    private func currentLivePositionMs() -> Int64 {
        if player.currentItem != nil, pendingInitialSeekMs == nil, !isSeeking {
            let secs = player.currentTime().seconds
            if secs.isFinite && secs >= 0 {
                let liveMs = Int64(secs * 1000.0)
                if liveMs > 0 || progress.positionMs == 0 {
                    return liveMs
                }
            }
        }
        return max(progress.positionMs, pendingResumePositionMs, 0)
    }

    private func detachCurrentPlayerItem() {
        isRestartingForPlay = false
        hasEnteredReadyForActiveMedia = false
        pendingBackgroundCache = nil
        bufferingWatchdogTask?.cancel()
        bufferingWatchdogTask = nil
        statusObservation?.invalidate()
        statusObservation = nil
        if let obs = itemEndObserver {
            NotificationCenter.default.removeObserver(obs)
            itemEndObserver = nil
        }
        if let obs = itemFailedObserver {
            NotificationCenter.default.removeObserver(obs)
            itemFailedObserver = nil
        }
        if let obs = itemStalledObserver {
            NotificationCenter.default.removeObserver(obs)
            itemStalledObserver = nil
        }
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    deinit {
        if let token = networkObserverToken {
            networkAdvisor.removeConnectivityObserver(token)
        }
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        for (command, token) in remoteCommandTargets {
            command.removeTarget(token)
        }
        [itemEndObserver, itemFailedObserver, itemStalledObserver, interruptionObserver, routeChangeObserver].forEach {
            if let obs = $0 { NotificationCenter.default.removeObserver(obs) }
        }
    }

    // MARK: - Public Controls

    private func syncNavigationCapabilities() {
        let prev = queueNavigator.canSkipPrevious(
            queueSize: state.queue.count,
            currentIndex: state.currentIndex,
            mode: state.repeatMode
        )
        let next = queueNavigator.canSkipNext(
            queueSize: state.queue.count,
            currentIndex: state.currentIndex,
            mode: state.repeatMode
        )
        if state.canSkipPrevious != prev {
            state.canSkipPrevious = prev
        }
        if state.canSkipNext != next {
            state.canSkipNext = next
        }
        let center = MPRemoteCommandCenter.shared()
        center.previousTrackCommand.isEnabled = !state.queue.isEmpty
        center.nextTrackCommand.isEnabled = next
    }

    func playTrack(_ track: Track, inQueue queue: [Track]? = nil, queueSource: PlaybackQueueSource? = nil) {
        if let queue, !queue.isEmpty {
            let idx = queue.firstIndex(where: { $0.id == track.id }) ?? 0
            playTracks(queue, startIndex: idx, queueSource: queueSource)
        } else {
            playTracks([track], startIndex: 0, queueSource: queueSource)
        }
    }

    func playTracks(_ tracks: [Track], startIndex: Int = 0, queueSource: PlaybackQueueSource? = nil) {
        guard !tracks.isEmpty else { return }
        pendingNetworkRecovery = nil
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        let safeIndex = min(max(startIndex, 0), tracks.count - 1)
        if resolveTask != nil &&
            state.currentTrack?.id == tracks[safeIndex].id &&
            state.queue.count == tracks.count &&
            state.currentIndex == safeIndex {
            // Avoid cancelling and restarting an identical in-flight stream resolution on rapid double-taps
            return
        }
        flushListeningSession()
        cancelManualSwitch()
        resetTrackSourceLock()
        autoSkippedTrackIndices.removeAll()
        pendingQualityOverride = nil
        clearPreloadedNext()
        queueNavigator.onQueueReplaced(queueSize: tracks.count, startIndex: safeIndex, mode: state.repeatMode)
        state.queue = tracks
        state.currentIndex = safeIndex
        state.queueSource = queueSource
        state.positionMs = 0
        state.durationMs = tracks[safeIndex].durationMs
        syncNavigationCapabilities()
        progress.positionMs = 0
        progress.durationMs = tracks[safeIndex].durationMs
        persistQueueAndCursor()
        loadAndPlayCurrent(resetRecoveryState: true, seekToMs: 0)
        refillHeartQueueIfNeeded()
    }

    func selectQueueIndex(_ index: Int) {
        guard index >= 0 && index < state.queue.count else { return }
        flushListeningSession()
        pendingNetworkRecovery = nil
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        cancelManualSwitch()
        resetTrackSourceLock()
        autoSkippedTrackIndices.removeAll()
        pendingQualityOverride = nil
        clearPreloadedNext()
        queueNavigator.onManualSelectIndex(
            queueSize: state.queue.count,
            targetIndex: index,
            mode: state.repeatMode
        )
        state.currentIndex = index
        state.positionMs = 0
        state.durationMs = state.queue[index].durationMs
        syncNavigationCapabilities()
        progress.positionMs = 0
        progress.durationMs = state.queue[index].durationMs
        persistCursor(force: true)
        loadAndPlayCurrent(resetRecoveryState: true, seekToMs: 0)
    }

    func playNext(_ track: Track) {
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        if state.queue.isEmpty || state.currentIndex < 0 {
            playTracks([track], startIndex: 0)
            return
        }
        cancelPendingAutoSkipCountdown()
        var updated = state.queue
        let existingIdx = updated.firstIndex(where: { $0.id == track.id })
        if existingIdx == state.currentIndex {
            events.send(PlayerUiEvent(message: "《\(track.title)》正在播放"))
            return
        }
        if let existingIdx {
            updated.remove(at: existingIdx)
            if existingIdx < state.currentIndex {
                state.currentIndex -= 1
            }
        }
        let insertIdx = min(state.currentIndex + 1, updated.count)
        updated.insert(track, at: insertIdx)
        autoSkippedTrackIndices.removeAll()
        state.queue = updated
        queueNavigator.onTrackInsertedAsPlayNext(
            oldRemovedIndex: existingIdx,
            insertedIndex: insertIdx,
            newCurrentIndex: state.currentIndex,
            newQueueSize: updated.count,
            mode: state.repeatMode
        )
        syncNavigationCapabilities()
        clearPreloadedNext()
        persistQueueAndCursor()
        events.send(PlayerUiEvent(message: "已将《\(track.title)》设为下一首播放"))
    }

    func addToQueue(_ track: Track) {
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        if state.queue.isEmpty {
            playTracks([track], startIndex: 0)
            return
        }
        if !state.queue.contains(where: { $0.id == track.id }) {
            let wasAtQueueTail = (state.currentIndex == state.queue.count - 1)
            state.queue.append(track)
            queueNavigator.onTrackAppendedToQueue(
                appendedIndex: state.queue.count - 1,
                currentIndex: state.currentIndex,
                newQueueSize: state.queue.count,
                mode: state.repeatMode
            )
            if wasAtQueueTail || state.repeatMode == .shuffle {
                clearPreloadedNext()
            }
            syncNavigationCapabilities()
            persistQueueAndCursor()
            events.send(PlayerUiEvent(message: "已加入播放队列"))
        } else {
            events.send(PlayerUiEvent(message: "《\(track.title)》已在播放队列中"))
        }
    }

    func removeFromQueue(at index: Int) {
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        guard index >= 0 && index < state.queue.count else { return }
        pendingNetworkRecovery = nil
        cancelPendingAutoSkipCountdown()
        autoSkippedTrackIndices.removeAll()
        let removingCurrent = (index == state.currentIndex)
        state.queue.remove(at: index)
        clearPreloadedNext()

        if state.queue.isEmpty {
            stopAndReset()
            return
        }
        if index < state.currentIndex {
            state.currentIndex -= 1
            queueNavigator.onTrackRemovedFromQueue(
                removedIndex: index,
                newCurrentIndex: state.currentIndex,
                newQueueSize: state.queue.count,
                mode: state.repeatMode
            )
            syncNavigationCapabilities()
            persistQueueAndCursor()
        } else if removingCurrent {
            flushListeningSession()
            cancelManualSwitch()
            resetTrackSourceLock()
            let nextIdx = min(index, state.queue.count - 1)
            pendingQualityOverride = nil
            state.currentIndex = nextIdx
            state.positionMs = 0
            state.durationMs = state.queue[nextIdx].durationMs
            queueNavigator.onTrackRemovedFromQueue(
                removedIndex: index,
                newCurrentIndex: nextIdx,
                newQueueSize: state.queue.count,
                mode: state.repeatMode
            )
            syncNavigationCapabilities()
            progress.positionMs = 0
            progress.durationMs = state.queue[nextIdx].durationMs
            persistQueueAndCursor()
            loadAndPlayCurrent(resetRecoveryState: true, seekToMs: 0)
        } else {
            queueNavigator.onTrackRemovedFromQueue(
                removedIndex: index,
                newCurrentIndex: state.currentIndex,
                newQueueSize: state.queue.count,
                mode: state.repeatMode
            )
            syncNavigationCapabilities()
            persistQueueAndCursor()
        }
    }

    func clearQueue() {
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        stopAndReset()
    }

    func pause() {
        listeningTracker.onPaused(
            nowMonotonicMs: monotonicNowMs(),
            positionMs: currentLedgerPositionMs()
        )
        pendingNetworkRecovery = nil
        cancelManualSwitch()
        wantsPlayback = false
        resumeAfterInterruption = false
        if resolveTask != nil || recoveryTask != nil || isRecoveringError {
            autoSkippedTrackIndices.removeAll()
            resolveTask?.cancel()
            resolveTask = nil
            recoveryTask?.cancel()
            recoveryTask = nil
            bufferingWatchdogTask?.cancel()
            bufferingWatchdogTask = nil
            activeLoadToken = UUID()
            activeSeekToken = UUID()
            isSeeking = false
            isRestartingForPlay = false
            isRecoveringError = false
            player.pause()
            state.isBuffering = false
            state.isPlaying = false
            pendingResumePositionMs = max(progress.positionMs, pendingResumePositionMs)
            persistCursor(force: true)
            updateNowPlayingInfo()
            return
        }
        if state.isPlaying || state.isBuffering || isRestartingForPlay || player.timeControlStatus != .paused {
            let wasStuckBeforeReady = !hasEnteredReadyForActiveMedia
            activeSeekToken = UUID()
            isSeeking = false
            isRestartingForPlay = false
            bufferingWatchdogTask?.cancel()
            bufferingWatchdogTask = nil
            if wasStuckBeforeReady {
                // Detach stalled item so the next Play tap re-resolves cleanly instead of hanging on a dead CDN URL
                detachCurrentPlayerItem()
            } else {
                player.pause()
            }
            state.isPlaying = false
            state.isBuffering = false
            pendingResumePositionMs = progress.positionMs
            persistCursor(force: true)
            updateNowPlayingInfo()
        }
    }

    func togglePlayPause() {
        pendingNetworkRecovery = nil
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        if state.currentTrack == nil { return }
        // If user taps Play while an auto-skip countdown is pending after a failure (button visibly shows ▶),
        // cancel the countdown and immediately retry playing the current track instead of swallowing the tap.
        if recoveryTask != nil && resolveTask == nil && !isRecoveringError && !state.isPlaying && !state.isBuffering {
            recoveryTask?.cancel()
            recoveryTask = nil
            autoSkippedTrackIndices.removeAll()
            let resumeMs = max(progress.positionMs, pendingResumePositionMs)
            loadAndPlayCurrent(resetRecoveryState: true, seekToMs: resumeMs)
            return
        }
        if resolveTask != nil || recoveryTask != nil || isRecoveringError {
            pause()
            return
        }
        if player.currentItem == nil || player.currentItem?.status == .failed {
            let resumeMs = max(progress.positionMs, pendingResumePositionMs)
            loadAndPlayCurrent(resetRecoveryState: true, seekToMs: resumeMs)
            return
        }
        if state.isPlaying || state.isBuffering || isRestartingForPlay || player.timeControlStatus != .paused {
            pause()
        } else {
            wantsPlayback = true
            activateAudioSession()
            if pendingInitialSeekMs != nil && player.currentItem?.status == .unknown {
                state.isPlaying = true
                state.isBuffering = true
            } else {
                player.play()
                state.isPlaying = true
                if player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
                    state.isBuffering = true
                } else if player.timeControlStatus == .playing {
                    state.isBuffering = false
                }
            }
            scheduleBufferingWatchdogIfNeeded()
            updateNowPlayingInfo()
        }
    }

    func seek(to positionMs: Int64) {
        let clamped = max(positionMs, 0)
        let oldPos = currentLedgerPositionMs()
        listeningTracker.onSeeked(
            oldPositionMs: oldPos,
            newPositionMs: clamped,
            nowMonotonicMs: monotonicNowMs()
        )
        progress.positionMs = clamped
        state.positionMs = clamped
        pendingResumePositionMs = clamped
        if let pending = pendingNetworkRecovery, pending.trackId == state.currentTrack?.id {
            pendingNetworkRecovery = PendingNetworkRecovery(
                trackId: pending.trackId,
                queueIndex: pending.queueIndex,
                resumePositionMs: clamped,
                armedAtMs: pending.armedAtMs
            )
        }
        let resumePlayAfterSeek = isRestartingForPlay || (pendingInitialSeekMs != nil && state.isPlaying)
        isRestartingForPlay = false
        if let item = player.currentItem {
            if item.status == .readyToPlay {
                pendingInitialSeekMs = nil
                let token = UUID()
                activeSeekToken = token
                isSeeking = true
                isRestartingForPlay = resumePlayAfterSeek
                let target = CMTime(value: clamped, timescale: 1000)
                player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak item] _ in
                    Task { @MainActor in
                        guard let self, self.activeSeekToken == token else { return }
                        self.isSeeking = false
                        let shouldStartPlay = self.isRestartingForPlay
                        self.isRestartingForPlay = false
                        guard let item, self.player.currentItem == item else { return }
                        self.progress.positionMs = clamped
                        self.state.positionMs = clamped
                        self.pendingResumePositionMs = clamped
                        if shouldStartPlay && self.state.isPlaying {
                            self.activateAudioSession()
                            self.player.play()
                            self.state.isBuffering = (self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate)
                        }
                        self.updateNowPlayingInfo()
                    }
                }
            } else if item.status == .unknown {
                pendingInitialSeekMs = clamped
                updateNowPlayingInfo()
            } else {
                updateNowPlayingInfo()
            }
        } else {
            updateNowPlayingInfo()
        }
        persistCursor(force: true)
    }

    func next(isAutoAdvance: Bool = false) {
        guard !state.queue.isEmpty else { return }
        pendingNetworkRecovery = nil
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        if !isAutoAdvance { autoSkippedTrackIndices.removeAll() }

        // Check preloaded next first only if it matches QueueNavigator's exact peeked next index
        let expectedPeek: Int? = (preloadedNext != nil && state.repeatMode != .singleLoop)
            ? queueNavigator.peekNextIndexForAutoAdvance(
                queueSize: state.queue.count,
                currentIndex: state.currentIndex,
                mode: state.repeatMode
            )
            : nil
        if let preloaded = preloadedNext,
           preloaded.forTrackId == state.currentTrack?.id,
           preloaded.nextIndex == expectedPeek,
           preloaded.nextIndex >= 0,
           preloaded.nextIndex < state.queue.count,
           preloaded.track.id == state.queue[preloaded.nextIndex].id,
           (!preloaded.isRemote || Date().timeIntervalSince(preloaded.createdAt) <= Self.preloadMaxAgeSec) {
            let preloadedAsset = preloaded.prebuiltAsset
            flushListeningSession()
            queueNavigator.onPromotedPreloadedNext(
                queueSize: state.queue.count,
                promotedIndex: preloaded.nextIndex,
                mode: state.repeatMode
            )
            cancelManualSwitch()
            resetTrackSourceLock()
            activeResolvedTrack = preloaded.resolvedTrack
            resolveTask?.cancel()
            resolveTask = nil
            recoveryTask?.cancel()
            recoveryTask = nil
            clearPreloadedNext(cancelAssetLoading: false)
            activeLoadToken = UUID()
            failedSourcePlatformsForCurrentTrack.removeAll()
            failedSourceTracksForCurrentTrack.removeAll()
            failedTrackIdsForCurrentTrack.removeAll()
            runtimeRetryCount = 0
            allowAutoSkipForCurrentLoad = true
            preserveExclusionsForCurrentLoad = false
            isRecoveringError = false
            lastRecoveryStartPositionMs = 0
            pendingResumePositionMs = 0
            pendingQualityOverride = nil
            pendingInitialSeekMs = nil
            isSeeking = false

            state.currentIndex = preloaded.nextIndex
            state.positionMs = 0
            syncNavigationCapabilities()
            progress.positionMs = 0
            progress.durationMs = preloaded.track.durationMs
            persistCursor(force: true)
            playPreparedTrack(
                track: preloaded.track,
                url: preloaded.playbackURL,
                isRemote: preloaded.isRemote,
                prebuiltAsset: preloadedAsset,
                quality: preloaded.quality,
                qualityBadge: preloaded.qualityBadge,
                providerName: preloaded.providerName,
                sourceId: preloaded.sourceId,
                resolvedTrackId: preloaded.resolvedTrackId,
                resolvedPlatformCode: preloaded.resolvedPlatformCode,
                cacheKey: preloaded.cacheKey,
                isUnverifiedProbeFallback: preloaded.isUnverifiedProbeFallback,
                seekToMs: 0
            )
            return
        }

        let outcome = queueNavigator.navigateNext(
            queueSize: state.queue.count,
            currentIndex: state.currentIndex,
            mode: state.repeatMode,
            isAutoAdvance: isAutoAdvance
        )
        switch outcome {
        case .switchTo(let nextIdx):
            flushListeningSession()
            cancelManualSwitch()
            resetTrackSourceLock()
            pendingQualityOverride = nil
            state.currentIndex = nextIdx
            state.positionMs = 0
            syncNavigationCapabilities()
            progress.positionMs = 0
            progress.durationMs = state.queue[nextIdx].durationMs
            persistCursor(force: true)
            loadAndPlayCurrent(resetRecoveryState: true, seekToMs: 0)
            refillHeartQueueIfNeeded()
        case .restartCurrent(let msg):
            restartCurrentTrack(forcePlay: isAutoAdvance || msg != nil, message: msg)
        case .stayAtBoundary(let msg):
            events.send(PlayerUiEvent(message: msg))
        case .stopAtEnd(let msg):
            stopAtQueueEnd(message: msg)
        case .noOp:
            break
        }
    }

    func previous() {
        guard !state.queue.isEmpty else { return }
        pendingNetworkRecovery = nil
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        let outcome = queueNavigator.navigatePrevious(
            queueSize: state.queue.count,
            currentIndex: state.currentIndex,
            mode: state.repeatMode,
            positionMs: progress.positionMs
        )
        switch outcome {
        case .switchTo(let prevIdx):
            flushListeningSession()
            cancelManualSwitch()
            resetTrackSourceLock()
            autoSkippedTrackIndices.removeAll()
            pendingQualityOverride = nil
            state.currentIndex = prevIdx
            state.positionMs = 0
            syncNavigationCapabilities()
            progress.positionMs = 0
            progress.durationMs = state.queue[prevIdx].durationMs
            persistCursor(force: true)
            loadAndPlayCurrent(resetRecoveryState: true, seekToMs: 0)
        case .restartCurrent(let msg):
            autoSkippedTrackIndices.removeAll()
            restartCurrentTrack(forcePlay: msg != nil, message: msg)
        case .stayAtBoundary(let msg):
            events.send(PlayerUiEvent(message: msg))
        case .stopAtEnd(let msg):
            stopAtQueueEnd(message: msg)
        case .noOp:
            break
        }
    }

    private func restartCurrentTrack(forcePlay: Bool, message: String?) {
        guard state.currentTrack != nil else { return }
        flushListeningSession()
        pendingNetworkRecovery = nil
        cancelManualSwitch()
        let alreadyLoadingFromStart = resolveTask != nil &&
            !isRecoveringError &&
            pendingResumePositionMs == 0 &&
            pendingInitialSeekMs == nil
        lastRecoveryStartPositionMs = 0
        pendingResumePositionMs = 0

        if resolveTask != nil || recoveryTask != nil || isRecoveringError {
            progress.positionMs = 0
            state.positionMs = 0
            pendingInitialSeekMs = nil
            if forcePlay && !alreadyLoadingFromStart {
                loadAndPlayCurrent(resetRecoveryState: true, seekToMs: 0)
            }
            if let message, !message.isEmpty {
                events.send(PlayerUiEvent(message: message))
            }
            return
        }

        clearPreloadedNext()
        if let item = player.currentItem, item.status == .readyToPlay {
            let shouldPlay = forcePlay || state.isPlaying
            progress.positionMs = 0
            state.positionMs = 0
            pendingInitialSeekMs = nil
            let token = UUID()
            activeSeekToken = token
            isSeeking = true
            isRestartingForPlay = shouldPlay
            if shouldPlay {
                wantsPlayback = true
                state.isPlaying = true
                state.isBuffering = true
                updateNowPlayingInfo()
            }
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak item] _ in
                Task { @MainActor in
                    guard let self, self.activeSeekToken == token else { return }
                    self.isSeeking = false
                    let resumePlay = self.isRestartingForPlay || shouldPlay || self.state.isPlaying
                    self.isRestartingForPlay = false
                    guard let item, self.player.currentItem == item else { return }
                    if item.status == .failed {
                        if resumePlay {
                            self.loadAndPlayCurrent(resetRecoveryState: true, seekToMs: 0)
                        }
                        return
                    }
                    self.progress.positionMs = 0
                    self.state.positionMs = 0
                    self.pendingResumePositionMs = 0
                    if resumePlay {
                        self.activateAudioSession()
                        self.player.play()
                        self.state.isPlaying = true
                        self.state.isBuffering = (self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate)
                    } else {
                        self.state.isBuffering = false
                    }
                    self.updateNowPlayingInfo()
                }
            }
            persistCursor(force: true)
        } else if let item = player.currentItem, item.status == .unknown {
            let shouldPlay = forcePlay || state.isPlaying
            progress.positionMs = 0
            state.positionMs = 0
            pendingInitialSeekMs = nil
            isRestartingForPlay = false
            if shouldPlay {
                wantsPlayback = true
                activateAudioSession()
                player.play()
                state.isPlaying = true
                state.isBuffering = (player.timeControlStatus != .playing)
            } else {
                wantsPlayback = false
                player.pause()
                state.isPlaying = false
                state.isBuffering = false
            }
            persistCursor(force: true)
            updateNowPlayingInfo()
        } else if forcePlay || state.isPlaying {
            loadAndPlayCurrent(resetRecoveryState: true, seekToMs: 0)
        } else {
            progress.positionMs = 0
            state.positionMs = 0
            pendingInitialSeekMs = nil
            persistCursor(force: true)
            updateNowPlayingInfo()
        }

        if let message, !message.isEmpty {
            events.send(PlayerUiEvent(message: message))
        }
    }

    private func stopAtQueueEnd(message: String?) {
        flushListeningSession()
        pendingNetworkRecovery = nil
        cancelManualSwitch()
        resetTrackSourceLock()
        resolveTask?.cancel()
        resolveTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        clearPreloadedNext()
        activeLoadToken = UUID()
        activeSeekToken = UUID()
        isSeeking = false
        isRecoveringError = false
        resumeAfterInterruption = false
        pendingInitialSeekMs = nil
        pendingResumePositionMs = 0
        lastRecoveryStartPositionMs = 0
        autoSkippedTrackIndices.removeAll()

        // Detach the ended item cleanly instead of issuing an unguarded async seek(to: .zero),
        // eliminating timeObserver/timeControl races and expired-URL auto-recovery.
        wantsPlayback = false
        detachCurrentPlayerItem()
        progress.positionMs = 0
        state.positionMs = 0
        state.isPlaying = false
        state.isBuffering = false
        syncNavigationCapabilities()
        persistCursor(force: true)
        updateNowPlayingInfo()
        if let message, !message.isEmpty {
            events.send(PlayerUiEvent(message: message))
        }
    }


    // MARK: - Heart mode (taste-based recommendations)
    // Seeds come primarily from the user's listening taste profile
    // (favorites weighted highest, then recent history), with the
    // currently playing track only as a minor auxiliary seed.

    func toggleHeartMode() {
        state.heartModeEnabled.toggle()
        UserDefaults.standard.set(state.heartModeEnabled, forKey: Self.heartModeDefaultsKey)
        if state.heartModeEnabled {
            events.send(PlayerUiEvent(message: "心动模式已开启，按你的口味推荐"))
            refillHeartQueueIfNeeded(force: true)
        } else {
            heartModeTask?.cancel()
            heartModeTask = nil
            events.send(PlayerUiEvent(message: "心动模式已关闭"))
        }
    }

    private func heartSeedArtists() -> [String] {
        var scores: [String: Double] = [:]
        func add(_ track: Track, weight: Double) {
            for artist in ArtistParser.extractArtists(from: track) {
                let name = artist.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { continue }
                scores[name, default: 0] += weight
            }
        }
        // Taste profile first: favorites are the strongest signal.
        for track in libraryStore.favorites { add(track, weight: 3.0) }
        // Recent history, decaying so fresher listening counts more.
        for (idx, track) in libraryStore.recentHistory.enumerated() {
            add(track, weight: max(0.4, 2.0 - Double(idx) * 0.05))
        }
        // Current queue is a weak taste hint.
        for track in state.queue { add(track, weight: 0.3) }
        // Current track only as a small auxiliary seed.
        if let current = state.currentTrack { add(current, weight: 0.5) }
        return scores.sorted { $0.value > $1.value }.map(\.key)
    }

    func refillHeartQueueIfNeeded(force: Bool = false) {
        guard state.heartModeEnabled, heartModeTask == nil else { return }
        guard !state.queue.isEmpty, state.currentIndex >= 0 else { return }
        let remaining = state.queue.count - 1 - state.currentIndex
        guard force || remaining <= 3 else { return }
        let seeds = Array(heartSeedArtists().prefix(4))
        guard !seeds.isEmpty else { return }
        let aggregator = musicAggregator
        heartModeTask = Task { [weak self] in
            guard let self else { return }
            defer { self.heartModeTask = nil }
            // Search off the main actor: PlayerController is @MainActor, and
            // aggregated search parsing must never block the UI / startup.
            let candidates: [Track] = await Task.detached(priority: .utility) {
                var all: [Track] = []
                for seed in seeds {
                    if Task.isCancelled { break }
                    all.append(contentsOf: await aggregator.searchAggregated(query: seed, limitPerPlatform: 8))
                }
                return all
            }.value
            if Task.isCancelled { return }
            guard !Task.isCancelled, self.state.heartModeEnabled else { return }
            let variantKeywords = ["伴奏", "翻唱", "纯音乐", "钢琴版", "吉他版", "remix", "dj版",
                                   "现场版", "live版", "加速版", "慢速版", "铃声", "karaoke",
                                   "cover", "试听", "片段"]
            let queuedIds = Set(self.state.queue.map(\.id))
            var queuedKeys = Set(self.state.queue.map {
                "\($0.title.lowercased())|\($0.artist.lowercased())"
            })
            var picked: [Track] = []
            for track in candidates.shuffled() {
                if picked.count >= 10 { break }
                if queuedIds.contains(track.id) { continue }
                let key = "\(track.title.lowercased())|\(track.artist.lowercased())"
                if queuedKeys.contains(key) { continue }
                let titleLower = track.title.lowercased()
                if variantKeywords.contains(where: { titleLower.contains($0) }) { continue }
                if track.durationMs > 0 && (track.durationMs < 60_000 || track.durationMs > 600_000) { continue }
                let artists = ArtistParser.extractArtists(from: track)
                let matchesSeed = seeds.contains { seed in
                    artists.contains { $0.localizedCaseInsensitiveContains(seed) || seed.localizedCaseInsensitiveContains($0) }
                }
                guard matchesSeed else { continue }
                queuedKeys.insert(key)
                picked.append(track)
            }
            guard !picked.isEmpty, self.state.heartModeEnabled else { return }
            for track in picked {
                self.state.queue.append(track)
                self.queueNavigator.onTrackAppendedToQueue(
                    appendedIndex: self.state.queue.count - 1,
                    currentIndex: self.state.currentIndex,
                    newQueueSize: self.state.queue.count,
                    mode: self.state.repeatMode
                )
            }
            self.syncNavigationCapabilities()
            self.persistQueueAndCursor()
            self.events.send(PlayerUiEvent(message: "心动模式已按口味补了 \(picked.count) 首"))
        }
    }

    func cycleRepeatMode() {
        cancelPendingAutoSkipCountdown()
        let nextMode = state.repeatMode.next()
        state.repeatMode = nextMode
        queueNavigator.onModeChanged(
            queueSize: state.queue.count,
            currentIndex: state.currentIndex,
            newMode: nextMode
        )
        syncNavigationCapabilities()
        clearPreloadedNext()
        persistCursor(force: true)
        events.send(PlayerUiEvent(message: "已切换为\(nextMode.label)"))
    }

    func changePreferredQuality(_ quality: AudioQuality) {
        pendingNetworkRecovery = nil
        cancelManualSwitch()
        autoSkippedTrackIndices.removeAll()
        settingsStore.update { $0.preferredQuality = quality }
        clearPreloadedNext()
        guard let track = state.currentTrack, !track.isLocal else { return }
        if state.activeQualityBadge == "离线" {
            events.send(PlayerUiEvent(message: "已更新偏好音质为 \(quality.label)（当前播放离线文件）"))
            return
        }
        let resumePos = max(progress.positionMs, pendingResumePositionMs)
        pendingResumePositionMs = resumePos
        let hasHealthyLoadedItem = player.currentItem != nil && player.currentItem?.status != .failed
        if state.isPlaying || state.isBuffering || resolveTask != nil || !hasHealthyLoadedItem {
            events.send(PlayerUiEvent(message: "正在切换至 \(quality.label)"))
            loadAndPlayCurrent(resetRecoveryState: true, seekToMs: resumePos, qualityOverride: quality)
        } else {
            // Stay paused; detach current item so the next Play resolves in the newly chosen quality
            recoveryTask?.cancel()
            recoveryTask = nil
            isRecoveringError = false
            detachCurrentPlayerItem()
            pendingQualityOverride = quality
            state.activeQualityBadge = quality.badge
            persistCursor(force: true)
            events.send(PlayerUiEvent(message: "已更新偏好音质为 \(quality.label)，继续播放时生效"))
        }
    }

    func switchSource(sourceId: String) {
        pendingNetworkRecovery = nil
        guard let track = state.currentTrack else { return }
        if track.isLocal {
            events.send(PlayerUiEvent(message: "当前播放本地音频，无需切换在线音源"))
            return
        }
        cancelManualSwitch()
        let token = manualSwitchToken
        let targetTrack = track
        let sourceName = userApiManager.sources.first(where: { $0.id == sourceId })?.name ?? "指定音源"
        events.send(PlayerUiEvent(message: "正在切换至音源：\(sourceName)"))
        userApiManager.clearCooldowns(forSourceId: sourceId)

        let settings = settingsStore.settings
        let overrideQuality = pendingQualityOverride
        let qualityDecision: EffectiveQualityDecision
        if let overrideQuality {
            qualityDecision = EffectiveQualityDecision(quality: overrideQuality, downgradedForCellular: false)
        } else {
            qualityDecision = networkAdvisor.decideQuality(
                preferred: settings.preferredQuality,
                cellularDataSaverEnabled: settings.wifiOnlyHighQuality
            )
        }

        manualSwitchTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.manualSwitchToken == token {
                    self.manualSwitchTask = nil
                }
            }

            let result = await self.userApiManager.resolveStream(
                track: targetTrack,
                preferredQuality: qualityDecision.quality,
                allowCrossPlatformFallback: settings.autoFallbackSource,
                preferredSourceId: sourceId,
                strictSourceLock: true
            )

            guard !Task.isCancelled,
                  self.manualSwitchToken == token,
                  self.state.currentTrack?.id == targetTrack.id else {
                return
            }

            switch result {
            case .failure(let error):
                let errMsg = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                let displayMsg = errMsg.isEmpty
                    ? "「\(sourceName)」暂不支持或无法解析《\(targetTrack.title)》，可点自动换源重试"
                    : errMsg
                self.events.send(PlayerUiEvent(message: displayMsg))
                return

            case .success(let resolved):
                guard let remoteUrl = LxJsRuntime.parseLenientURL(resolved.url) else {
                    self.events.send(PlayerUiEvent(
                        message: "「\(sourceName)」返回的音频地址无效，可点自动换源重试"
                    ))
                    return
                }

                let finalCacheKey = AudioCacheManager.cacheKey(
                    trackId: targetTrack.id,
                    resolvedTrackId: resolved.resolvedTrack.id,
                    sourceId: resolved.sourceId,
                    sourceRevision: resolved.sourceRevision,
                    quality: resolved.quality
                )
                let cachedUrl = await self.audioCacheManager.cachedFileURLAsync(
                    for: finalCacheKey,
                    expectedDurationMs: targetTrack.durationMs
                )
                guard !Task.isCancelled,
                      self.manualSwitchToken == token,
                      self.state.currentTrack?.id == targetTrack.id else {
                    return
                }

                let livePosMs = self.currentLivePositionMs()
                self.resolveTask?.cancel()
                self.resolveTask = nil
                self.recoveryTask?.cancel()
                self.recoveryTask = nil
                self.clearPreloadedNext()
                self.detachCurrentPlayerItem()

                self.activeLoadToken = UUID()
                self.runtimeRetryCount = 0
                self.isRecoveringError = false
                self.preserveExclusionsForCurrentLoad = false
                self.lastRecoveryStartPositionMs = livePosMs
                self.pendingResumePositionMs = livePosMs
                self.pendingQualityOverride = nil
                self.failedSourcePlatformsForCurrentTrack.removeAll()
                self.failedSourceTracksForCurrentTrack.removeAll()
                self.failedTrackIdsForCurrentTrack.removeAll()
                self.autoSkippedTrackIndices.removeAll()

                self.lockedSourceIdForCurrentTrack = sourceId
                self.activeResolvedTrack = resolved.resolvedTrack
                self.allowAutoSkipForCurrentLoad = false

                if resolved.switchedPlatform {
                    self.events.send(PlayerUiEvent(
                        message: "已切换至「\(resolved.providerName)」(\(resolved.resolvedTrack.source.shortLabel))"
                    ))
                } else {
                    self.events.send(PlayerUiEvent(message: "已切换至音源：\(resolved.providerName)"))
                }

                if let cachedUrl {
                    self.playPreparedTrack(
                        track: targetTrack,
                        url: cachedUrl,
                        isRemote: false,
                        quality: resolved.quality,
                        qualityBadge: "\(resolved.quality.badge) · 缓存",
                        providerName: resolved.providerName,
                        sourceId: resolved.sourceId,
                        resolvedTrackId: resolved.resolvedTrack.id,
                        resolvedPlatformCode: resolved.resolvedTrack.source.code,
                        cacheKey: finalCacheKey,
                        seekToMs: livePosMs
                    )
                } else {
                    self.playPreparedTrack(
                        track: targetTrack,
                        url: remoteUrl,
                        isRemote: true,
                        quality: resolved.quality,
                        qualityBadge: resolved.quality.badge,
                        providerName: resolved.providerName,
                        sourceId: resolved.sourceId,
                        resolvedTrackId: resolved.resolvedTrack.id,
                        resolvedPlatformCode: resolved.resolvedTrack.source.code,
                        cacheKey: finalCacheKey,
                        isUnverifiedProbeFallback: resolved.isUnverifiedProbeFallback,
                        seekToMs: livePosMs
                    )
                }

                if self.lyricsLoadedForTrackId != targetTrack.id,
                   resolved.resolvedTrack.id != targetTrack.id,
                   self.lyricTask == nil {
                    self.loadLyricsAsync(for: targetTrack, resolvedTrack: resolved.resolvedTrack)
                }
            }
        }
    }

    func switchToAlternateSource() {
        pendingNetworkRecovery = nil
        cancelManualSwitch()
        resetTrackSourceLock()
        guard let track = state.currentTrack else { return }
        if track.isLocal {
            events.send(PlayerUiEvent(message: "当前播放本地音频，无需换源"))
            return
        }
        autoSkippedTrackIndices.removeAll()
        let curSid = activeStreamSourceId ?? state.activeStreamSourceId
        let curPlat = activeResolvedPlatformCode ?? track.source.code
        let curResolvedId = activeResolvedTrackId ?? track.id
        if let curSid, !curSid.isEmpty {
            failedSourceTracksForCurrentTrack.insert(UserApiManager.sourceTrackKey(sourceId: curSid, trackId: curResolvedId))
            failedSourcePlatformsForCurrentTrack.insert(UserApiManager.sourcePlatformKey(sourceId: curSid, platformCode: curPlat))
        }
        if curResolvedId != track.id {
            failedTrackIdsForCurrentTrack.insert(curResolvedId)
        }
        let resumePos = max(progress.positionMs, pendingResumePositionMs)
        events.send(PlayerUiEvent(message: "正在尝试切换其他音源或平台…"))
        loadAndPlayCurrent(
            resetRecoveryState: true,
            seekToMs: resumePos,
            preferredSourceId: nil,
            preserveExclusions: true,
            bypassOfflineCache: true
        )
    }

    func setSleepTimer(minutes: Int?) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil

        guard let minutes, minutes > 0 else {
            progress.sleepTimerRemainingMs = nil
            state.sleepTimerRemainingMs = nil
            events.send(PlayerUiEvent(message: "已关闭睡眠定时"))
            return
        }

        let endDate = Date().addingTimeInterval(TimeInterval(minutes * 60))
        let totalMs = Int64(minutes) * 60_000
        progress.sleepTimerRemainingMs = totalMs
        state.sleepTimerRemainingMs = totalMs
        events.send(PlayerUiEvent(message: "已设定 \(minutes) 分钟后自动暂停"))

        sleepTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                let remainingSec = endDate.timeIntervalSinceNow
                let remainingMs = Int64(max(remainingSec, 0) * 1000.0)
                guard let self else { return }
                if remainingMs <= 0 { break }
                self.progress.sleepTimerRemainingMs = remainingMs
                let sleepNs = UInt64(min(remainingMs, 1_000)) * 1_000_000
                try? await Task.sleep(nanoseconds: sleepNs)
            }
            guard !Task.isCancelled, let self else { return }
            self.pendingNetworkRecovery = nil
            self.cancelManualSwitch()
            self.wantsPlayback = false
            self.resumeAfterInterruption = false
            self.resolveTask?.cancel()
            self.resolveTask = nil
            self.recoveryTask?.cancel()
            self.recoveryTask = nil
            self.bufferingWatchdogTask?.cancel()
            self.bufferingWatchdogTask = nil
            self.activeLoadToken = UUID()
            self.activeSeekToken = UUID()
            self.isSeeking = false
            self.isRestartingForPlay = false
            self.isRecoveringError = false
            self.player.pause()
            self.state.isPlaying = false
            self.state.isBuffering = false
            self.progress.sleepTimerRemainingMs = nil
            self.state.sleepTimerRemainingMs = nil
            self.persistCursor(force: true)
            self.updateNowPlayingInfo()
            self.events.send(PlayerUiEvent(message: "睡眠定时已到，已暂停播放"))
        }
    }

    // MARK: - Core Playback Pipeline

    private func loadAndPlayCurrent(
        resetRecoveryState: Bool,
        seekToMs: Int64,
        preferredSourceId: String? = nil,
        qualityOverride: AudioQuality? = nil,
        preserveExclusions: Bool = false,
        bypassOfflineCache: Bool = false,
        allowAutoSkipOnFailure: Bool = true
    ) {
        guard let track = state.currentTrack else { return }
        pendingNetworkRecovery = nil
        cancelManualSwitch()

        let effectivePreferredSourceId = preferredSourceId ?? lockedSourceIdForCurrentTrack
        let strictSourceLock = (effectivePreferredSourceId != nil && effectivePreferredSourceId == lockedSourceIdForCurrentTrack)
        let effectiveBypassOfflineCache = bypassOfflineCache || strictSourceLock
        let effectiveAllowAutoSkip = allowAutoSkipOnFailure && !strictSourceLock

        let effectiveQualityOverride = qualityOverride ?? pendingQualityOverride
        pendingQualityOverride = nil
        let previousActiveSourceId = activeStreamSourceId
        if resetRecoveryState {
            allowAutoSkipForCurrentLoad = !preserveExclusions && effectiveAllowAutoSkip
            preserveExclusionsForCurrentLoad = preserveExclusions
        } else if strictSourceLock {
            allowAutoSkipForCurrentLoad = false
        }

        resolveTask?.cancel()
        resolveTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        clearPreloadedNext()
        detachCurrentPlayerItem()

        if resetRecoveryState {
            if !preserveExclusions {
                failedSourcePlatformsForCurrentTrack.removeAll()
                failedSourceTracksForCurrentTrack.removeAll()
                failedTrackIdsForCurrentTrack.removeAll()
            }
            activeStreamSourceId = nil
            activeResolvedTrackId = nil
            activeResolvedPlatformCode = nil
            activeResolvedTrack = nil
            activeCacheKey = nil
            activeStreamWasUnverifiedFallback = false
            runtimeRetryCount = 0
            isRecoveringError = false
            lastRecoveryStartPositionMs = preserveExclusions ? max(seekToMs, 0) : 0
        }

        let loadToken = UUID()
        activeLoadToken = loadToken
        activeSeekToken = UUID()
        isSeeking = false
        wantsPlayback = true
        activateAudioSession()
        pendingResumePositionMs = max(seekToMs, 0)
        pendingInitialSeekMs = seekToMs > 0 ? seekToMs : nil

        let reuseVisuals = visualsTrackId == track.id && (lyricsLoadedForTrackId == track.id || !resetRecoveryState)
        state.isPlaying = false
        state.isBuffering = true
        let initialPos = max(seekToMs, 0)
        let initialDur = max(track.durationMs, reuseVisuals ? max(progress.durationMs, state.durationMs) : 0)
        state.positionMs = initialPos
        state.durationMs = initialDur
        progress.positionMs = initialPos
        progress.durationMs = initialDur
        if resetRecoveryState {
            state.activeQualityBadge = effectiveQualityOverride?.badge ?? (reuseVisuals ? state.activeQualityBadge : nil)
            state.activeProviderName = nil
            state.activeStreamSourceId = nil
            if !reuseVisuals {
                loadMetadataAndVisuals(for: track)
            }
        }
        persistCursor(force: true)
        updateNowPlayingInfo()

        let settings = settingsStore.settings

        resolveTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.activeLoadToken == loadToken {
                    self.resolveTask = nil
                }
            }

            // 1. Local file track
            if track.isLocal, let localUri = track.localUri {
                let localUrl = Self.resolveLocalFileURL(from: localUri)
                guard self.activeLoadToken == loadToken else { return }
                if FileManager.default.fileExists(atPath: localUrl.path) {
                    self.playPreparedTrack(
                        track: track,
                        url: localUrl,
                        isRemote: false,
                        quality: nil,
                        qualityBadge: "LOCAL",
                        providerName: "本地音乐",
                        sourceId: nil,
                        resolvedTrackId: track.id,
                        resolvedPlatformCode: track.source.code,
                        cacheKey: nil,
                        seekToMs: self.pendingResumePositionMs
                    )
                    return
                }
            }

            // 2. Offline downloaded file (bypassed on explicit online source switch or runtime error fallback)
            if resetRecoveryState && !effectiveBypassOfflineCache,
               let offlineUrl = await self.downloadManager.localCachedFileURL(
                   for: track.id,
                   expectedDurationMs: track.durationMs
               ) {
                guard self.activeLoadToken == loadToken else { return }
                self.playPreparedTrack(
                    track: track,
                    url: offlineUrl,
                    isRemote: false,
                    quality: nil,
                    qualityBadge: "离线",
                    providerName: "已离线保存",
                    sourceId: nil,
                    resolvedTrackId: track.id,
                    resolvedPlatformCode: track.source.code,
                    cacheKey: nil,
                    seekToMs: self.pendingResumePositionMs
                )
                return
            }

            // 3. Determine effective quality (honors explicit manual quality override even on cellular)
            let qualityDecision: EffectiveQualityDecision
            if let overrideQuality = effectiveQualityOverride {
                qualityDecision = EffectiveQualityDecision(quality: overrideQuality, downgradedForCellular: false)
            } else {
                qualityDecision = self.networkAdvisor.decideQuality(
                    preferred: settings.preferredQuality,
                    cellularDataSaverEnabled: settings.wifiOnlyHighQuality
                )
            }
            let targetQuality = qualityDecision.quality

            // 4. Fast pre-resolution scoped disk cache lookup for active/ready sources
            if resetRecoveryState && !preserveExclusions && !effectiveBypassOfflineCache {
                if let cacheHit = await self.findPreResolutionCacheHit(
                    track: track,
                    targetQuality: targetQuality,
                    preferredSourceId: effectivePreferredSourceId
                ) {
                    guard self.activeLoadToken == loadToken else { return }
                    if qualityDecision.downgradedForCellular {
                        self.events.send(PlayerUiEvent(message: "当前为移动网络，已智能省流切换 \(cacheHit.quality.badge)"))
                    }
                    self.playPreparedTrack(
                        track: track,
                        url: cacheHit.url,
                        isRemote: false,
                        quality: cacheHit.quality,
                        qualityBadge: "\(cacheHit.quality.badge) · 缓存",
                        providerName: cacheHit.source.name,
                        sourceId: cacheHit.source.id,
                        resolvedTrackId: track.id,
                        resolvedPlatformCode: track.source.code,
                        cacheKey: cacheHit.cacheKey,
                        seekToMs: self.pendingResumePositionMs
                    )
                    return
                }
                guard self.activeLoadToken == loadToken else { return }
            }

            // 5. Resolve online stream via UserApiManager (racing + scoped cache lookup after resolution)
            let result = await self.userApiManager.resolveStream(
                track: track,
                preferredQuality: targetQuality,
                allowCrossPlatformFallback: settings.autoFallbackSource,
                preferredSourceId: effectivePreferredSourceId,
                strictSourceLock: strictSourceLock,
                excludedTrackIds: self.failedTrackIdsForCurrentTrack,
                excludedSourcePlatforms: self.failedSourcePlatformsForCurrentTrack,
                excludedSourceTracks: self.failedSourceTracksForCurrentTrack
            )
            guard self.activeLoadToken == loadToken else { return }

            switch result {
            case .success(let resolved):
                guard let remoteUrl = LxJsRuntime.parseLenientURL(resolved.url) else {
                    let isSourceLocked = self.lockedSourceIdForCurrentTrack != nil && strictSourceLock
                    let invalidUrlMsg = isSourceLocked
                        ? "「\(resolved.providerName)」返回的音频地址无效，可点自动换源重试"
                        : "返回的音频地址无效"
                    self.handleResolutionFailure(
                        track: track,
                        message: invalidUrlMsg,
                        allowAutoSkip: self.allowAutoSkipForCurrentLoad && !isSourceLocked,
                        preferFallbackErrorOnStop: isSourceLocked,
                        allowNetworkAutoResume: !preserveExclusions && !self.preserveExclusionsForCurrentLoad && !isSourceLocked
                    )
                    return
                }
                self.activeResolvedTrack = resolved.resolvedTrack
                let actuallySwitchedSource = resolved.switchedSource ||
                    ((!resetRecoveryState || preserveExclusions) &&
                        previousActiveSourceId != nil &&
                        resolved.sourceId != previousActiveSourceId)
                if qualityDecision.downgradedForCellular {
                    self.events.send(PlayerUiEvent(message: "当前为移动网络，已智能省流切换 \(resolved.quality.badge)"))
                } else if resolved.switchedPlatform {
                    self.events.send(PlayerUiEvent(message: "已自动换源至 \(resolved.resolvedTrack.source.shortLabel) · \(resolved.providerName)"))
                } else if actuallySwitchedSource {
                    self.events.send(PlayerUiEvent(message: "已自动切换至备用音源：\(resolved.providerName)"))
                }
                let finalCacheKey = AudioCacheManager.cacheKey(
                    trackId: track.id,
                    resolvedTrackId: resolved.resolvedTrack.id,
                    sourceId: resolved.sourceId,
                    sourceRevision: resolved.sourceRevision,
                    quality: resolved.quality
                )
                // Check scoped disk cache (keyed by track + resolvedTrack + source + script revision + quality)
                if resetRecoveryState && !preserveExclusions,
                   let cachedUrl = await self.audioCacheManager.cachedFileURLAsync(
                       for: finalCacheKey,
                       expectedDurationMs: track.durationMs
                   ) {
                    guard self.activeLoadToken == loadToken else { return }
                    self.playPreparedTrack(
                        track: track,
                        url: cachedUrl,
                        isRemote: false,
                        quality: resolved.quality,
                        qualityBadge: "\(resolved.quality.badge) · 缓存",
                        providerName: resolved.providerName,
                        sourceId: resolved.sourceId,
                        resolvedTrackId: resolved.resolvedTrack.id,
                        resolvedPlatformCode: resolved.resolvedTrack.source.code,
                        cacheKey: finalCacheKey,
                        seekToMs: self.pendingResumePositionMs
                    )
                } else {
                    self.playPreparedTrack(
                        track: track,
                        url: remoteUrl,
                        isRemote: true,
                        quality: resolved.quality,
                        qualityBadge: resolved.quality.badge,
                        providerName: resolved.providerName,
                        sourceId: resolved.sourceId,
                        resolvedTrackId: resolved.resolvedTrack.id,
                        resolvedPlatformCode: resolved.resolvedTrack.source.code,
                        cacheKey: finalCacheKey,
                        isUnverifiedProbeFallback: resolved.isUnverifiedProbeFallback,
                        seekToMs: self.pendingResumePositionMs
                    )
                }
                if self.lyricsLoadedForTrackId != track.id,
                   resolved.resolvedTrack.id != track.id,
                   self.lyricTask == nil {
                    self.loadLyricsAsync(for: track, resolvedTrack: resolved.resolvedTrack)
                }

            case .failure(let error):
                if preserveExclusions {
                    self.failedSourcePlatformsForCurrentTrack.removeAll()
                    self.failedSourceTracksForCurrentTrack.removeAll()
                    self.failedTrackIdsForCurrentTrack.removeAll()
                }
                let noSource = !self.userApiManager.hasReadySource()
                let isSourceLocked = self.lockedSourceIdForCurrentTrack != nil && strictSourceLock
                let isWeakNetworkError = (error as? LxRuntimeError)?.isWeakNetworkTimeout == true
                let unsupportedWithoutFallback = !noSource &&
                    !settings.autoFallbackSource &&
                    !self.userApiManager.hasReadySourceSupporting(platformCode: track.source.code)
                let preferFallbackErrorOnStop = isSourceLocked || isWeakNetworkError || (!noSource &&
                    !preserveExclusions &&
                    !self.userApiManager.hasReadySourceSupporting(platformCode: track.source.code))
                let msg = (preserveExclusions && !noSource)
                    ? "暂无其他可用音源或平台，点击播放可重新尝试默认音源"
                    : error.localizedDescription
                self.handleResolutionFailure(
                    track: track,
                    message: msg,
                    openSourceManager: noSource,
                    allowAutoSkip: self.allowAutoSkipForCurrentLoad && !unsupportedWithoutFallback && !isSourceLocked,
                    preferFallbackErrorOnStop: preferFallbackErrorOnStop,
                    allowNetworkAutoResume: !preserveExclusions && !self.preserveExclusionsForCurrentLoad && !unsupportedWithoutFallback && !isSourceLocked,
                    isTransientNetworkFailure: isWeakNetworkError
                )
            }
        }
    }

    private func findPreResolutionCacheHit(
        track: Track,
        targetQuality: AudioQuality,
        preferredSourceId: String?
    ) async -> (url: URL, source: UserApiSource, quality: AudioQuality, cacheKey: String)? {
        guard !track.isLocal, !failedTrackIdsForCurrentTrack.contains(track.id) else { return nil }
        let readySources = userApiManager.readySourcesSnapshot(preferredSourceId: preferredSourceId)
        guard !readySources.isEmpty else { return nil }

        let qualityChain = AudioQuality.fallbackChain(preferred: targetQuality)
        let platformCode = track.source.code.lowercased()
        var candidates: [(source: UserApiSource, quality: AudioQuality, cacheKey: String)] = []

        for quality in qualityChain {
            for source in readySources {
                guard let supported = source.supportedPlatforms[platformCode] else { continue }
                let supportsTier = supported.contains(quality.lxType) ||
                    (supported.isEmpty && quality == .q128k)
                if !supportsTier { continue }

                let platKey = UserApiManager.sourcePlatformKey(sourceId: source.id, platformCode: platformCode)
                if failedSourcePlatformsForCurrentTrack.contains(platKey) { continue }
                let trackKey = UserApiManager.sourceTrackKey(sourceId: source.id, trackId: track.id)
                if failedSourceTracksForCurrentTrack.contains(trackKey) { continue }

                let revision = UserApiManager.computeSourceRevision(for: source)
                let key = AudioCacheManager.cacheKey(
                    trackId: track.id,
                    resolvedTrackId: track.id,
                    sourceId: source.id,
                    sourceRevision: revision,
                    quality: quality
                )
                candidates.append((source: source, quality: quality, cacheKey: key))
            }
        }

        guard !candidates.isEmpty else { return nil }
        let keys = candidates.map(\.cacheKey)
        guard let hit = await audioCacheManager.firstCachedFileAsync(
            for: keys,
            expectedDurationMs: track.durationMs
        ) else { return nil }
        let matched = candidates[hit.index]
        return (url: hit.url, source: matched.source, quality: matched.quality, cacheKey: matched.cacheKey)
    }

    private func playPreparedTrack(
        track: Track,
        url: URL,
        isRemote: Bool,
        prebuiltAsset: AVURLAsset? = nil,
        quality: AudioQuality?,
        qualityBadge: String,
        providerName: String,
        sourceId: String?,
        resolvedTrackId: String?,
        resolvedPlatformCode: String?,
        cacheKey: String?,
        isUnverifiedProbeFallback: Bool = false,
        seekToMs: Int64
    ) {
        // Clear resolveTask before arming bufferingWatchdogTask (loadAndPlayCurrent's defer runs after return)
        resolveTask = nil
        pendingNetworkRecovery = nil
        activateAudioSession()
        wantsPlayback = true
        hasEnteredReadyForActiveMedia = false
        activeStreamSourceId = sourceId
        activeResolvedTrackId = resolvedTrackId
        activeResolvedPlatformCode = resolvedPlatformCode ?? track.source.code
        activeCacheKey = cacheKey
        activeStreamWasUnverifiedFallback = isUnverifiedProbeFallback && isRemote
        let effectiveSeekMs = max(seekToMs, 0)
        pendingResumePositionMs = effectiveSeekMs
        isRecoveringError = false
        isSeeking = false
        isRestartingForPlay = false
        activeSeekToken = UUID()

        state.activeQualityBadge = qualityBadge
        state.activeProviderName = providerName
        state.activeStreamSourceId = sourceId
        state.isBuffering = true
        let prepDur = max(track.durationMs, visualsTrackId == track.id ? max(progress.durationMs, state.durationMs) : 0)
        state.durationMs = prepDur
        progress.durationMs = prepDur

        // Refresh visuals & lyrics only when switching to a different track
        if visualsTrackId != track.id {
            loadMetadataAndVisuals(for: track, resolvedTrack: activeResolvedTrack)
        }

        let asset = prebuiltAsset ?? Self.makeURLAsset(url: url, isRemote: isRemote)
        let item = AVPlayerItem(asset: asset)
        if isRemote {
            item.preferredForwardBufferDuration = Self.preferredForwardBufferDurationSec
        }
        pendingInitialSeekMs = effectiveSeekMs > 0 ? effectiveSeekMs : nil
        if effectiveSeekMs > 0 {
            state.positionMs = effectiveSeekMs
            progress.positionMs = effectiveSeekMs
        }
        // Defer background disk caching until AVPlayer actually begins .playing so it never
        // competes with initial frame buffering or triggers anti-concurrency CDN rejections.
        if isRemote, let quality, let cacheKey {
            pendingBackgroundCache = PendingBackgroundCache(
                remoteUrlString: url.absoluteString,
                cacheKey: cacheKey,
                quality: quality,
                expectedDurationMs: track.durationMs
            )
        } else {
            pendingBackgroundCache = nil
        }

        observeCurrentItem(item)
        player.replaceCurrentItem(with: item)

        // When resuming at a non-zero offset, wait for .readyToPlay to perform a single seek
        // before starting playback so there is no audible 0:00 blip or double-seek stall.
        if effectiveSeekMs == 0 {
            player.play()
            if player.timeControlStatus == .playing {
                if item.duration.seconds.isFinite && item.duration.seconds > 0 {
                    let resolvedDur = Int64(item.duration.seconds * 1000.0)
                    if maybeRecoverFromSuspectedPreviewDuration(item: item, actualDurationMs: resolvedDur) {
                        return
                    }
                }
                hasEnteredReadyForActiveMedia = true
                state.isBuffering = false
                startPendingBackgroundCacheIfNeeded()
            }
        }
        state.isPlaying = true
        scheduleBufferingWatchdogIfNeeded()
        libraryStore.recordPlay(track)
        persistCursor(force: true)
        updateNowPlayingInfo()
    }

    private func startPendingBackgroundCacheIfNeeded() {
        guard let pending = pendingBackgroundCache else { return }
        pendingBackgroundCache = nil
        audioCacheManager.cacheInBackground(
            remoteUrlString: pending.remoteUrlString,
            cacheKey: pending.cacheKey,
            quality: pending.quality,
            expectedDurationMs: max(pending.expectedDurationMs, max(progress.durationMs, state.durationMs))
        )
    }

    private func scheduleBufferingWatchdogIfNeeded() {
        bufferingWatchdogTask?.cancel()
        bufferingWatchdogTask = nil
        guard wantsPlayback,
              !isRecoveringError,
              resolveTask == nil,
              let track = state.currentTrack,
              !track.isLocal,
              let item = player.currentItem,
              player.timeControlStatus != .playing else {
            return
        }
        bufferingWatchdogTask = Task { [weak self, weak item] in
            try? await Task.sleep(nanoseconds: Self.bufferingWatchdogTimeoutNs)
            guard !Task.isCancelled, let self, let item else { return }
            self.bufferingWatchdogTask = nil
            guard self.wantsPlayback,
                  !self.isRecoveringError,
                  self.resolveTask == nil,
                  self.player.currentItem == item,
                  self.player.timeControlStatus != .playing else {
                return
            }
            let watchdogError: Error = self.networkAdvisor.isNetworkConnected()
                ? LxRuntimeError.message("音频缓冲超时")
                : NSError(
                    domain: NSURLErrorDomain,
                    code: NSURLErrorNotConnectedToInternet,
                    userInfo: [NSLocalizedDescriptionKey: "网络连接已断开，音频缓冲超时"]
                )
            self.handleRuntimePlaybackError(item: item, error: watchdogError)
        }
    }

    private func cancelPendingAutoSkipCountdown() {
        guard recoveryTask != nil && resolveTask == nil && !isRecoveringError else { return }
        recoveryTask?.cancel()
        recoveryTask = nil
        activeLoadToken = UUID()
        autoSkippedTrackIndices.removeAll()
    }

    private func handleResolutionFailure(
        track: Track,
        message: String,
        openSourceManager: Bool = false,
        allowAutoSkip: Bool = true,
        preferFallbackErrorOnStop: Bool = false,
        allowNetworkAutoResume: Bool = true,
        isTransientNetworkFailure: Bool = false
    ) {
        let wasUserPausedOrSuppressed = !wantsPlayback &&
            !state.isPlaying &&
            !state.isBuffering &&
            !isRecoveringError &&
            resolveTask == nil
        pendingNetworkRecovery = nil
        resolveTask = nil
        wantsPlayback = false
        detachCurrentPlayerItem()
        isRecoveringError = false
        state.isBuffering = false
        state.isPlaying = false
        updateNowPlayingInfo()

        if openSourceManager {
            autoSkippedTrackIndices.removeAll()
            events.send(PlayerUiEvent(message: message, actionLabel: "导入音源", openSourceManager: true))
            return
        }

        let isSourceLocked = lockedSourceIdForCurrentTrack != nil
        let unsupportedWithoutFallback = !track.isLocal &&
            !settingsStore.settings.autoFallbackSource &&
            userApiManager.hasReadySource() &&
            !userApiManager.hasReadySourceSupporting(platformCode: track.source.code)
        let canAttemptAutoSkip = PlaybackRecoveryPolicy.shouldAutoSkipOnFailure(
            isLocalTrack: track.isLocal,
            allowAutoSkip: allowAutoSkip,
            isSourceLocked: isSourceLocked,
            unsupportedWithoutFallback: unsupportedWithoutFallback,
            isNetworkConnected: networkAdvisor.isNetworkConnected(),
            isTransientNetworkFailure: isTransientNetworkFailure
        ) && state.queue.indices.contains(state.currentIndex)

        let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let shouldPreferFallback = (preferFallbackErrorOnStop || isTransientNetworkFailure || isSourceLocked || !userApiManager.hasReadySourceSupporting(platformCode: track.source.code)) &&
            !trimmedMessage.isEmpty &&
            !track.isLocal
        let stopMessage = shouldPreferFallback
            ? message
            : "《\(track.title)》暂无可用音源，已停止播放"

        if canAttemptAutoSkip {
            var candidateSkipped = autoSkippedTrackIndices
            candidateSkipped.insert(state.currentIndex)
            let cap = PlaybackRecoveryPolicy.maxAutoSkipCount(queueSize: state.queue.count)
            if candidateSkipped.count < cap,
               let targetIdx = queueNavigator.peekNextIndexForFailureAutoSkip(
                   queueSize: state.queue.count,
                   currentIndex: state.currentIndex,
                   mode: state.repeatMode
               ),
               !candidateSkipped.contains(targetIdx) {
                autoSkippedTrackIndices = candidateSkipped
                events.send(PlayerUiEvent(message: "《\(track.title)》暂无可用音源，已自动跳至下一首"))
                let failedLoadToken = activeLoadToken
                let delayNs = autoSkipDelayNs
                recoveryTask?.cancel()
                recoveryTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: delayNs)
                    guard !Task.isCancelled, let self else { return }
                    self.recoveryTask = nil
                    guard self.activeLoadToken == failedLoadToken else { return }
                    self.performAutoSkipAfterFailure(stopMessage: stopMessage)
                }
                return
            } else {
                autoSkippedTrackIndices.removeAll()
                events.send(PlayerUiEvent(message: stopMessage))
                return
            }
        }

        autoSkippedTrackIndices.removeAll()
        if PlaybackRecoveryPolicy.shouldArmNetworkAutoResume(
            isLocalTrack: track.isLocal,
            hasReadySource: userApiManager.hasReadySource(),
            isNetworkConnected: networkAdvisor.isNetworkConnected(),
            isUserPausedOrSuppressed: !allowNetworkAutoResume || isSourceLocked || wasUserPausedOrSuppressed,
            preserveExclusions: !allowNetworkAutoResume || isSourceLocked
        ) {
            pendingNetworkRecovery = PendingNetworkRecovery(
                trackId: track.id,
                queueIndex: state.currentIndex,
                resumePositionMs: max(pendingResumePositionMs, progress.positionMs),
                armedAtMs: monotonicNowMs()
            )
            events.send(PlayerUiEvent(message: "网络波动导致播放中断，2 分钟内恢复网络将自动续播"))
            return
        }
        events.send(PlayerUiEvent(message: message))
    }

    private func performAutoSkipAfterFailure(stopMessage: String? = nil) {
        guard !state.queue.isEmpty else { return }
        let outcome = queueNavigator.navigateNextOnFailure(
            queueSize: state.queue.count,
            currentIndex: state.currentIndex,
            mode: state.repeatMode
        )
        switch outcome {
        case .switchTo(let nextIdx):
            guard state.queue.indices.contains(nextIdx) else { return }
            cancelManualSwitch()
            resetTrackSourceLock()
            pendingQualityOverride = nil
            state.currentIndex = nextIdx
            state.positionMs = 0
            syncNavigationCapabilities()
            progress.positionMs = 0
            progress.durationMs = state.queue[nextIdx].durationMs
            persistCursor(force: true)
            loadAndPlayCurrent(resetRecoveryState: true, seekToMs: 0)
        case .stopAtEnd, .restartCurrent, .stayAtBoundary, .noOp:
            autoSkippedTrackIndices.removeAll()
            if let track = state.currentTrack {
                events.send(PlayerUiEvent(message: stopMessage ?? "《\(track.title)》暂无可用音源，已停止播放"))
            }
        }
    }

    private func handleRuntimePlaybackError(
        item: AVPlayerItem,
        error: Error?,
        forcedKind: PlaybackErrorKind? = nil
    ) {
        guard let track = state.currentTrack, !isRecoveringError else { return }
        if track.isLocal {
            handleResolutionFailure(
                track: track,
                message: "本地音频《\(track.title)》无法播放",
                allowNetworkAutoResume: false
            )
            return
        }
        // Use wantsPlayback so a .paused KVO task firing ahead of .failed never silently kills auto-recovery
        let isPlaybackActive = wantsPlayback || state.isPlaying || state.isBuffering || player.timeControlStatus != .paused
        guard isPlaybackActive else {
            detachCurrentPlayerItem()
            state.isBuffering = false
            state.isPlaying = false
            updateNowPlayingInfo()
            return
        }

        let wasReady = hasEnteredReadyForActiveMedia
        let httpCode = item.errorLog()?.events.last?.errorStatusCode
        let normalizedCode = (httpCode != nil && httpCode! >= 400) ? httpCode : nil
        let rawKind = forcedKind ?? PlaybackRecoveryPolicy.classify(error: error, httpStatusCode: normalizedCode)
        // If an unverified probe-timeout fallback stream fails before ever becoming ready (e.g., dead
        // Cloudflare 522 CDN), exclude that source immediately instead of retrying the same dead host.
        let kind: PlaybackErrorKind = (!wasReady && activeStreamWasUnverifiedFallback)
            ? .streamOrSourceBroken
            : rawKind

        guard runtimeRetryCount < PlaybackRecoveryPolicy.maxRuntimeRetries else {
            let noSource = !userApiManager.hasReadySource()
            let lockedSid = lockedSourceIdForCurrentTrack
            let lockedName = lockedSid.flatMap { sid in
                userApiManager.sources.first(where: { $0.id == sid })?.name
            }
            let exhaustedMessage: String
            if let lockedName, !lockedName.isEmpty {
                exhaustedMessage = "「\(lockedName)」无法播放《\(track.title)》，可点自动换源重试"
            } else if lockedSid != nil {
                exhaustedMessage = "指定音源无法播放《\(track.title)》，可点自动换源重试"
            } else {
                exhaustedMessage = "《\(track.title)》播放中断，已尝试切换其他音源"
            }
            handleResolutionFailure(
                track: track,
                message: exhaustedMessage,
                openSourceManager: noSource,
                allowAutoSkip: allowAutoSkipForCurrentLoad && lockedSid == nil,
                preferFallbackErrorOnStop: lockedSid != nil,
                allowNetworkAutoResume: !preserveExclusionsForCurrentLoad && lockedSid == nil
            )
            return
        }

        let plan = PlaybackRecoveryPolicy.decideRecovery(
            kind: kind,
            retryAttemptIndex: runtimeRetryCount,
            primaryTrackId: track.id,
            resolvedTrackId: activeResolvedTrackId,
            wasReady: wasReady
        )
        runtimeRetryCount += 1
        isRecoveringError = true
        lastRecoveryStartPositionMs = progress.positionMs
        detachCurrentPlayerItem()

        if plan.evictStreamCache, let key = activeCacheKey {
            audioCacheManager.evict(cacheKey: key)
        }
        if plan.excludeCurrentSource, let sid = activeStreamSourceId {
            let plat = activeResolvedPlatformCode ?? track.source.code
            failedSourcePlatformsForCurrentTrack.insert(UserApiManager.sourcePlatformKey(sourceId: sid, platformCode: plat))
            let rtid = activeResolvedTrackId ?? track.id
            failedSourceTracksForCurrentTrack.insert(UserApiManager.sourceTrackKey(sourceId: sid, trackId: rtid))
        }
        if plan.excludeResolvedTrack, let rtid = activeResolvedTrackId {
            failedTrackIdsForCurrentTrack.insert(rtid)
        }

        pendingResumePositionMs = plan.preservePosition ? max(progress.positionMs, pendingResumePositionMs) : 0
        let lockedSid = lockedSourceIdForCurrentTrack
        let lockedLabel = lockedSid.flatMap { sid in
            userApiManager.sources.first(where: { $0.id == sid })?.name
        }.flatMap { $0.isEmpty ? nil : $0 } ?? "指定音源"
        let preferSource = lockedSid ?? (plan.preferSameSourceFirst ? activeStreamSourceId : nil)
        let backoffNs = UInt64(max(plan.backoffMs, 100)) * 1_000_000

        state.isPlaying = false
        state.isBuffering = true
        updateNowPlayingInfo()
        switch plan.kind {
        case .transientNetwork:
            events.send(PlayerUiEvent(message: "网络波动，正在自动恢复播放…"))
        case .expiredOrDeniedUrl:
            if lockedSid != nil {
                events.send(PlayerUiEvent(
                    message: plan.excludeCurrentSource
                        ? "「\(lockedLabel)」音频链接异常，正在重新尝试…"
                        : "音频链接已刷新，正在无缝续播…"
                ))
            } else {
                events.send(PlayerUiEvent(
                    message: plan.excludeCurrentSource
                        ? "当前音源不可用，正在自动换源播放…"
                        : "音频链接已刷新，正在无缝续播…"
                ))
            }
        case .streamOrSourceBroken:
            if lockedSid != nil {
                events.send(PlayerUiEvent(message: "「\(lockedLabel)」音频流异常，正在重新尝试…"))
            } else {
                let errMsg = error?.localizedDescription ?? ""
                let toastMsg = errMsg.contains("提前中断")
                    ? "音频流提前中断，正在自动切换备用音源续播…"
                    : "音频流异常，正在自动切换备用音源续播…"
                events.send(PlayerUiEvent(message: toastMsg))
            }
        }

        recoveryTask?.cancel()
        recoveryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: backoffNs)
            guard !Task.isCancelled, let self else { return }
            if plan.kind == .transientNetwork && !self.networkAdvisor.isNetworkConnected() {
                for _ in 0..<16 {
                    if Task.isCancelled || self.networkAdvisor.isNetworkConnected() { break }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
            }
            guard !Task.isCancelled else { return }
            self.recoveryTask = nil
            let targetResume = plan.preservePosition ? self.pendingResumePositionMs : 0
            self.loadAndPlayCurrent(
                resetRecoveryState: false,
                seekToMs: targetResume,
                preferredSourceId: preferSource
            )
        }
    }

    private func isOfflineOrLocalItem(_ item: AVPlayerItem, track: Track) -> Bool {
        if track.isLocal ||
            state.activeQualityBadge == "离线" ||
            state.activeProviderName == "离线缓存" ||
            state.activeProviderName == "已离线保存" {
            return true
        }
        // AudioCacheManager disk cache files play via file:// with a non-nil activeCacheKey;
        // keep them eligible for Layer 2 so previously cached 30s previews are evicted and replaced.
        if activeCacheKey == nil,
           let urlAsset = item.asset as? AVURLAsset,
           urlAsset.url.isFileURL {
            return true
        }
        return false
    }

    private func isAppOfflineDownloadItem(_ item: AVPlayerItem, track: Track) -> Bool {
        guard !track.isLocal, activeCacheKey == nil else { return false }
        return state.activeQualityBadge == "离线" ||
            state.activeProviderName == "已离线保存" ||
            state.activeProviderName == "离线缓存"
    }

    private func maybeRecoverFromSuspectedPreviewDuration(item: AVPlayerItem, actualDurationMs: Int64) -> Bool {
        guard actualDurationMs > 0,
              resolveTask == nil,
              !isRecoveringError,
              wantsPlayback,
              player.currentItem == item,
              let track = state.currentTrack else {
            return false
        }
        // User's own imported local files are always exempt from preview detection
        if track.isLocal {
            return false
        }

        if isAppOfflineDownloadItem(item, track: track) {
            guard PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs: track.durationMs,
                actualDurationMs: actualDurationMs,
                isLocalOrOfflineTrack: false
            ) else {
                return false
            }
            guard networkAdvisor.isNetworkConnected() && userApiManager.hasReadySource() else {
                return false
            }

            pendingBackgroundCache = nil
            pendingInitialSeekMs = nil
            isSeeking = false
            activeSeekToken = UUID()
            clearPreloadedNext()
            detachCurrentPlayerItem()

            pendingResumePositionMs = 0
            lastRecoveryStartPositionMs = 0
            state.durationMs = track.durationMs
            progress.durationMs = track.durationMs
            state.positionMs = 0
            progress.positionMs = 0
            state.isPlaying = false
            state.isBuffering = true
            isRecoveringError = true
            updateNowPlayingInfo()

            let previewSec = max(actualDurationMs / 1_000, 1)
            events.send(PlayerUiEvent(message: "检测到离线文件为试听片段（\(previewSec)s），正在清理并切换在线完整音源…"))

            let failedTrackId = track.id
            let dm = downloadManager
            let deleteTask = Task {
                await dm.deleteDownload(trackId: failedTrackId)
            }
            recoveryTask?.cancel()
            recoveryTask = Task { [weak self] in
                await deleteTask.value
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled, let self else { return }
                self.recoveryTask = nil
                guard self.state.currentTrack?.id == failedTrackId else {
                    self.isRecoveringError = false
                    self.state.isBuffering = false
                    return
                }
                self.loadAndPlayCurrent(
                    resetRecoveryState: true,
                    seekToMs: 0,
                    preferredSourceId: nil,
                    bypassOfflineCache: true
                )
            }
            return true
        }

        let isLocalOrOffline = isOfflineOrLocalItem(item, track: track)
        guard PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
            expectedDurationMs: track.durationMs,
            actualDurationMs: actualDurationMs,
            isLocalOrOfflineTrack: isLocalOrOffline
        ) else {
            return false
        }

        pendingBackgroundCache = nil
        pendingInitialSeekMs = nil
        isSeeking = false
        activeSeekToken = UUID()
        clearPreloadedNext()
        let keyToEvict = activeCacheKey
        let failedSourceId = activeStreamSourceId
        let failedPlatformCode = activeResolvedPlatformCode ?? track.source.code
        let failedResolvedTrackId = activeResolvedTrackId
        detachCurrentPlayerItem()
        if let keyToEvict, !keyToEvict.isEmpty {
            audioCacheManager.evict(cacheKey: keyToEvict)
        }

        pendingResumePositionMs = 0
        lastRecoveryStartPositionMs = 0
        state.durationMs = track.durationMs
        progress.durationMs = track.durationMs
        state.positionMs = 0
        progress.positionMs = 0

        let canRetryAnotherSource = runtimeRetryCount < PlaybackRecoveryPolicy.maxRuntimeRetries &&
            (!(failedSourceId ?? "").isEmpty || runtimeRetryCount == 0)

        if canRetryAnotherSource {
            runtimeRetryCount += 1
            isRecoveringError = true
            if let sid = failedSourceId, !sid.isEmpty {
                failedSourcePlatformsForCurrentTrack.insert(
                    UserApiManager.sourcePlatformKey(sourceId: sid, platformCode: failedPlatformCode)
                )
                failedSourceTracksForCurrentTrack.insert(
                    UserApiManager.sourceTrackKey(sourceId: sid, trackId: failedResolvedTrackId ?? track.id)
                )
            }
            if let rtid = failedResolvedTrackId, !rtid.isEmpty, rtid != track.id {
                failedTrackIdsForCurrentTrack.insert(rtid)
            }
            state.isPlaying = false
            state.isBuffering = true
            updateNowPlayingInfo()

            let failedTrackId = track.id
            let lockedSid = lockedSourceIdForCurrentTrack
            let lockedLabel = lockedSid.flatMap { sid in
                userApiManager.sources.first(where: { $0.id == sid })?.name
            }.flatMap { $0.isEmpty ? nil : $0 } ?? "指定音源"
            let previewSec = max(actualDurationMs / 1_000, 1)
            if lockedSid != nil {
                events.send(PlayerUiEvent(
                    message: "检测到试听片段（\(previewSec)s），正在尝试「\(lockedLabel)」其他可用版本…"
                ))
            } else {
                events.send(PlayerUiEvent(message: "检测到试听片段（\(previewSec)s），正在自动切换完整音源…"))
            }

            recoveryTask?.cancel()
            recoveryTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled, let self else { return }
                self.recoveryTask = nil
                guard self.state.currentTrack?.id == failedTrackId else {
                    self.isRecoveringError = false
                    self.state.isBuffering = false
                    return
                }
                self.loadAndPlayCurrent(resetRecoveryState: false, seekToMs: 0, preferredSourceId: lockedSid)
            }
            return true
        } else {
            let lockedSid = lockedSourceIdForCurrentTrack
            let lockedName = lockedSid.flatMap { sid in
                userApiManager.sources.first(where: { $0.id == sid })?.name
            }
            let previewStopMessage: String
            if let lockedName, !lockedName.isEmpty {
                previewStopMessage = "「\(lockedName)」无法播放《\(track.title)》，可点自动换源重试"
            } else if lockedSid != nil {
                previewStopMessage = "指定音源无法播放《\(track.title)》，可点自动换源重试"
            } else {
                previewStopMessage = "《\(track.title)》仅获取到试听片段，暂无完整音源"
            }
            handleResolutionFailure(
                track: track,
                message: previewStopMessage,
                openSourceManager: !userApiManager.hasReadySource(),
                allowAutoSkip: allowAutoSkipForCurrentLoad && lockedSid == nil,
                preferFallbackErrorOnStop: true,
                allowNetworkAutoResume: false
            )
            return true
        }
    }

    // MARK: - Gapless Preloading

    private func maybePreloadNextTrack() {
        let curDur = max(progress.durationMs, state.durationMs)
        let curPos = progress.positionMs
        let remainingMs = curDur - curPos
        guard let currentTrack = state.currentTrack else { return }
        let isLocalOrOffline = player.currentItem.map { isOfflineOrLocalItem($0, track: currentTrack) }
            ?? (currentTrack.isLocal ||
                state.activeQualityBadge == "离线" ||
                state.activeProviderName == "离线缓存" ||
                state.activeProviderName == "已离线保存")
        let actualItemDurMs: Int64
        if let durSec = player.currentItem?.duration.seconds, durSec.isFinite && durSec > 0 {
            actualItemDurMs = Int64(durSec * 1000.0)
        } else {
            actualItemDurMs = curDur
        }
        guard !PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
            expectedDurationMs: currentTrack.durationMs,
            actualDurationMs: actualItemDurMs,
            isLocalOrOfflineTrack: isLocalOrOffline
        ) else {
            return
        }
        guard state.repeatMode != .singleLoop,
              curDur >= Self.minTrackDurationForPreloadMs,
              remainingMs >= 1_000 && remainingMs <= Self.preloadWindowMs,
              preloadAttemptedForTrackId != currentTrack.id,
              let nextIdx = queueNavigator.peekNextIndexForAutoAdvance(
                  queueSize: state.queue.count,
                  currentIndex: state.currentIndex,
                  mode: state.repeatMode
              ),
              nextIdx != state.currentIndex,
              nextIdx < state.queue.count else {
            return
        }

        let nextTrack = state.queue[nextIdx]
        preloadAttemptedForTrackId = currentTrack.id
        let settings = settingsStore.settings
        let forTrackId = currentTrack.id

        preloadTask?.cancel()
        preloadTask = Task { [weak self] in
            guard let self else { return }

            @MainActor
            func commitIfStillValid(_ item: PreloadedNextItem) {
                guard !Task.isCancelled,
                      self.state.currentTrack?.id == forTrackId,
                      self.state.repeatMode != .singleLoop,
                      self.queueNavigator.peekNextIndexForAutoAdvance(
                          queueSize: self.state.queue.count,
                          currentIndex: self.state.currentIndex,
                          mode: self.state.repeatMode
                      ) == nextIdx,
                      nextIdx < self.state.queue.count,
                      self.state.queue[nextIdx].id == nextTrack.id else {
                    item.prebuiltAsset?.cancelLoading()
                    return
                }
                item.prebuiltAsset?.loadValuesAsynchronously(forKeys: ["playable", "duration"], completionHandler: nil)
                self.preloadedNext = item
            }

            if nextTrack.isLocal, let localUri = nextTrack.localUri {
                let localUrl = Self.resolveLocalFileURL(from: localUri)
                if FileManager.default.fileExists(atPath: localUrl.path) {
                    let asset = Self.makeURLAsset(url: localUrl, isRemote: false)
                    commitIfStillValid(PreloadedNextItem(
                        forTrackId: forTrackId, nextIndex: nextIdx, track: nextTrack,
                        playbackURL: localUrl, isRemote: false, prebuiltAsset: asset, quality: nil,
                        qualityBadge: "LOCAL", providerName: "本地音乐",
                        sourceId: nil, resolvedTrack: nextTrack, resolvedTrackId: nextTrack.id, resolvedPlatformCode: nextTrack.source.code,
                        cacheKey: nil, isUnverifiedProbeFallback: false, createdAt: Date()
                    ))
                    return
                }
            }

            if let offlineUrl = await self.downloadManager.localCachedFileURL(
                for: nextTrack.id,
                expectedDurationMs: nextTrack.durationMs
            ) {
                guard !Task.isCancelled else { return }
                let asset = Self.makeURLAsset(url: offlineUrl, isRemote: false)
                commitIfStillValid(PreloadedNextItem(
                    forTrackId: forTrackId, nextIndex: nextIdx, track: nextTrack,
                    playbackURL: offlineUrl, isRemote: false, prebuiltAsset: asset, quality: nil,
                    qualityBadge: "离线", providerName: "已离线保存",
                    sourceId: nil, resolvedTrack: nextTrack, resolvedTrackId: nextTrack.id, resolvedPlatformCode: nextTrack.source.code,
                    cacheKey: nil, isUnverifiedProbeFallback: false, createdAt: Date()
                ))
                return
            }

            let decision = self.networkAdvisor.decideQuality(
                preferred: settings.preferredQuality,
                cellularDataSaverEnabled: settings.wifiOnlyHighQuality
            )
            let res = await self.userApiManager.resolveStream(
                track: nextTrack,
                preferredQuality: decision.quality,
                allowCrossPlatformFallback: settings.autoFallbackSource
            )
            guard !Task.isCancelled else { return }
            if case .success(let resolved) = res, let url = LxJsRuntime.parseLenientURL(resolved.url) {
                let key = AudioCacheManager.cacheKey(
                    trackId: nextTrack.id,
                    resolvedTrackId: resolved.resolvedTrack.id,
                    sourceId: resolved.sourceId,
                    sourceRevision: resolved.sourceRevision,
                    quality: resolved.quality
                )
                if let cachedUrl = await self.audioCacheManager.cachedFileURLAsync(
                    for: key,
                    expectedDurationMs: nextTrack.durationMs
                ) {
                    guard !Task.isCancelled else { return }
                    let asset = Self.makeURLAsset(url: cachedUrl, isRemote: false)
                    commitIfStillValid(PreloadedNextItem(
                        forTrackId: forTrackId, nextIndex: nextIdx, track: nextTrack,
                        playbackURL: cachedUrl, isRemote: false, prebuiltAsset: asset, quality: resolved.quality,
                        qualityBadge: "\(resolved.quality.badge) · 缓存", providerName: resolved.providerName,
                        sourceId: resolved.sourceId, resolvedTrack: resolved.resolvedTrack, resolvedTrackId: resolved.resolvedTrack.id,
                        resolvedPlatformCode: resolved.resolvedTrack.source.code,
                        cacheKey: key, isUnverifiedProbeFallback: false, createdAt: Date()
                    ))
                    return
                }
                let asset = Self.makeURLAsset(url: url, isRemote: true)
                commitIfStillValid(PreloadedNextItem(
                    forTrackId: forTrackId, nextIndex: nextIdx, track: nextTrack,
                    playbackURL: url, isRemote: true, prebuiltAsset: asset, quality: resolved.quality,
                    qualityBadge: resolved.quality.badge, providerName: resolved.providerName,
                    sourceId: resolved.sourceId, resolvedTrack: resolved.resolvedTrack, resolvedTrackId: resolved.resolvedTrack.id,
                    resolvedPlatformCode: resolved.resolvedTrack.source.code,
                    cacheKey: key, isUnverifiedProbeFallback: resolved.isUnverifiedProbeFallback, createdAt: Date()
                ))
            }
        }
    }

    private func clearPreloadedNext(cancelAssetLoading: Bool = true) {
        preloadTask?.cancel()
        preloadTask = nil
        if cancelAssetLoading {
            preloadedNext?.prebuiltAsset?.cancelLoading()
        }
        preloadedNext = nil
        preloadAttemptedForTrackId = nil
    }

    private nonisolated static func makeURLAsset(url: URL, isRemote: Bool) -> AVURLAsset {
        if isRemote {
            return AVURLAsset(url: url, options: [
                "AVURLAssetHTTPHeaderFieldsKey": [
                    "User-Agent": chromeUserAgent
                ]
            ])
        } else {
            return AVURLAsset(url: url)
        }
    }

    // MARK: - Metadata, Cover, Lyrics & Ambient Palette

    private func loadMetadataAndVisuals(for track: Track, resolvedTrack: Track? = nil) {
        coverTask?.cancel()
        lyricTask?.cancel()
        paletteTask?.cancel()

        visualsTrackId = track.id
        state.lyrics = ParsedLyrics()
        state.isLoadingLyrics = true
        lyricsLoadedForTrackId = nil
        cachedArtworkImage = nil
        cachedArtwork = nil

        let trackId = track.id

        coverTask = Task { [weak self] in
            guard let self else { return }
            var cover = track.coverUrl
            if (cover ?? "").isEmpty {
                if let resolved = await self.musicAggregator.resolveCoverIfNeeded(for: track),
                   !Task.isCancelled {
                    cover = resolved
                    if let idx = self.state.queue.firstIndex(where: { $0.id == trackId }) {
                        self.state.queue[idx].coverUrl = resolved
                    }
                }
            }
            guard !Task.isCancelled, self.state.currentTrack?.id == trackId else { return }

            if let img = await ImageMemoryCache.shared.loadImage(from: cover, isThumbnail: false),
               !Task.isCancelled,
               self.state.currentTrack?.id == trackId {
                self.paletteTask?.cancel()
                self.paletteTask = Task { [weak self] in
                    let processed: (UIImage, AmbientPalette) = await Task.detached(priority: .utility) {
                        // Palette from a small copy; lock-screen artwork keeps
                        // the full HD cover for the immersive large artwork.
                        let small = PlayerController.downsampleArtwork(img, maxDimension: 512)
                        let pal = AmbientColorExtractor.extractPalette(from: small)
                        return (img, pal)
                    }.value
                    guard let self, !Task.isCancelled, self.state.currentTrack?.id == trackId else { return }
                    self.cachedArtworkImage = processed.0
                    self.cachedArtwork = MPMediaItemArtwork(boundsSize: processed.0.size) { _ in processed.0 }
                    self.state.ambientPalette = processed.1
                    self.updateNowPlayingInfo()
                }
            } else if !Task.isCancelled && self.state.currentTrack?.id == trackId {
                self.state.ambientPalette = .default
            }
        }

        loadLyricsAsync(for: track, resolvedTrack: resolvedTrack)
    }

    /// Manual lyric offset calibration, persisted per track. Positive delta
    /// advances lyrics （提前）; negative delays them （延后）.
    func adjustLyricOffset(by deltaMs: Int64) {
        guard let track = state.currentTrack else { return }
        let next = min(max(state.lyricOffsetMs + deltaMs, -10_000), 10_000) // Yingxia offset limit ±10s
        state.lyricOffsetMs = next
        state.lyricOffsetIsManual = true
        var dict = UserDefaults.standard.dictionary(forKey: "lx.lyricOffsets") as? [String: Int] ?? [:]
        dict[track.id] = Int(next)
        UserDefaults.standard.set(dict, forKey: "lx.lyricOffsets")
        lastNowPlayingLyricText = nil
        updateNowPlayingInfo()
    }

    /// Drop the manual override; lyrics read straight against the media clock again.
    func resetLyricOffsetToAuto() {
        guard let track = state.currentTrack else { return }
        var dict = UserDefaults.standard.dictionary(forKey: "lx.lyricOffsets") as? [String: Int] ?? [:]
        dict.removeValue(forKey: track.id)
        UserDefaults.standard.set(dict, forKey: "lx.lyricOffsets")
        state.lyricOffsetIsManual = false
        state.lyricOffsetMs = state.lyricAutoOffsetMs
        lastNowPlayingLyricText = nil
        updateNowPlayingInfo()
    }

    private func loadLyricsAsync(for track: Track, resolvedTrack: Track? = nil) {
        let saved = (UserDefaults.standard.dictionary(forKey: "lx.lyricOffsets") as? [String: Int])?[track.id]
        state.lyricAutoOffsetMs = 0
        state.lyricOffsetIsManual = saved != nil
        state.lyricOffsetMs = Int64(saved ?? 0)
        lyricTask?.cancel()
        let token = UUID()
        activeLyricToken = token
        let trackId = track.id
        if state.lyrics.isEmpty {
            state.isLoadingLyrics = true
        }

        lyricTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.activeLyricToken == token {
                    self.lyricTask = nil
                }
            }

            var fetchedResult = await self.musicAggregator.fetchLyricsCalibrated(for: track, resolvedTrack: resolvedTrack)
            var fetched = fetchedResult.lyrics
            guard !Task.isCancelled, self.state.currentTrack?.id == trackId else { return }

            if fetched.isEmpty,
               let latestResolved = self.activeResolvedTrack,
               latestResolved.id != trackId,
               latestResolved.id != resolvedTrack?.id {
                let supplementalResult = await self.musicAggregator.fetchLyricsCalibrated(for: track, resolvedTrack: latestResolved)
                let supplemental = supplementalResult.lyrics
                guard !Task.isCancelled, self.state.currentTrack?.id == trackId else { return }
                fetched = supplemental
                fetchedResult = supplementalResult
            }

            if !fetched.isEmpty {
                self.lyricsLoadedForTrackId = trackId
                self.state.lyrics = fetched
                self.state.lyricAutoOffsetMs = fetchedResult.autoOffsetMs
                if !self.state.lyricOffsetIsManual {
                    self.state.lyricOffsetMs = fetchedResult.autoOffsetMs
                }
            } else if self.state.lyrics.isEmpty {
                self.lyricsLoadedForTrackId = nil
                self.state.lyrics = ParsedLyrics()
            }
            self.state.isLoadingLyrics = false
            // Lyrics may arrive well after a restored session started playing;
            // re-align to the live position and rebuild the boundary timer
            // instead of trusting the restored/stale progress value.
            self.realignLyricsToLivePosition()
        }
    }

    private nonisolated static func resolveLocalFileURL(from uri: String) -> URL {
        LocalMusicManager.resolveStoredLocalFileURL(uri)
    }

    private nonisolated static func downsampleArtwork(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let scale = maxDimension / longest
        let targetSize = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    // MARK: - AVPlayer & AudioSession Observers

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
    }

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        let playToken = center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.handleRemotePlayCommand()
            }
            return .success
        }
        remoteCommandTargets.append((center.playCommand, playToken))

        center.pauseCommand.isEnabled = true
        let pauseToken = center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.pause()
            }
            return .success
        }
        remoteCommandTargets.append((center.pauseCommand, pauseToken))

        center.togglePlayPauseCommand.isEnabled = true
        let toggleToken = center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        remoteCommandTargets.append((center.togglePlayPauseCommand, toggleToken))

        center.nextTrackCommand.isEnabled = true
        let nextToken = center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next(isAutoAdvance: false) }
            return .success
        }
        remoteCommandTargets.append((center.nextTrackCommand, nextToken))

        center.previousTrackCommand.isEnabled = true
        let prevToken = center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.handleRemotePreviousTrackCommand() }
            return .success
        }
        remoteCommandTargets.append((center.previousTrackCommand, prevToken))

        center.changePlaybackPositionCommand.isEnabled = true
        let seekToken = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let ms = Int64(posEvent.positionTime * 1000.0)
            Task { @MainActor in self?.seek(to: ms) }
            return .success
        }
        remoteCommandTargets.append((center.changePlaybackPositionCommand, seekToken))
    }

    func handleRemotePlayCommand() {
        let isAutoSkipCountdown = recoveryTask != nil &&
            resolveTask == nil &&
            !isRecoveringError &&
            !state.isPlaying &&
            !state.isBuffering
        if isAutoSkipCountdown {
            togglePlayPause()
            return
        }
        let isActive = state.isPlaying ||
            state.isBuffering ||
            isRestartingForPlay ||
            resolveTask != nil ||
            recoveryTask != nil ||
            isRecoveringError ||
            player.timeControlStatus != .paused
        if !isActive {
            togglePlayPause()
        }
    }

    func handleRemotePreviousTrackCommand() {
        previous()
    }

    func simulateRuntimeErrorForTesting(error: Error? = nil) {
        guard let item = player.currentItem else { return }
        handleRuntimePlaybackError(item: item, error: error)
    }

    func simulateItemDidPlayToEndForTesting(
        endedPositionMs: Int64,
        playerDurationMs: Int64
    ) {
        guard let item = player.currentItem else { return }
        handleItemDidPlayToEnd(
            item: item,
            overridePositionMs: endedPositionMs,
            overridePlayerDurationMs: playerDurationMs
        )
    }

    @discardableResult
    func simulateDecodedDurationForTesting(actualDurationMs: Int64) -> Bool {
        guard let item = player.currentItem else { return false }
        return maybeRecoverFromSuspectedPreviewDuration(item: item, actualDurationMs: actualDurationMs)
    }

    func setRuntimeRetryCountForTesting(_ count: Int) {
        runtimeRetryCount = max(count, 0)
    }

    func awaitInitialSessionRestoreForTesting() async {
        await initialRestoreTask?.value
    }

    private func handleItemDidPlayToEnd(
        item: AVPlayerItem,
        overridePositionMs: Int64? = nil,
        overridePlayerDurationMs: Int64? = nil
    ) {
        let livePosMs: Int64
        if let overridePositionMs {
            livePosMs = overridePositionMs
        } else {
            let livePosSec = item.currentTime().seconds
            let rawLiveMs: Int64 = (livePosSec.isFinite && livePosSec > 0)
                ? Int64(livePosSec * 1000.0)
                : 0
            livePosMs = rawLiveMs > 0 ? rawLiveMs : max(progress.positionMs, 0)
        }
        let playerDurMs: Int64
        if let overridePlayerDurationMs {
            playerDurMs = overridePlayerDurationMs
        } else {
            let playerDurSec = item.duration.seconds
            playerDurMs = (playerDurSec.isFinite && playerDurSec > 0)
                ? Int64(playerDurSec * 1000.0)
                : 0
        }
        if let track = state.currentTrack,
           !isRecoveringError,
           resolveTask == nil,
           PlaybackRecoveryPolicy.isPrematureTruncatedEof(
               expectedDurationMs: track.durationMs,
               playerDurationMs: playerDurMs,
               endedPositionMs: livePosMs,
               isLocalOrOfflineTrack: isOfflineOrLocalItem(item, track: track)
           ) {
            pendingResumePositionMs = livePosMs
            progress.positionMs = livePosMs
            handleRuntimePlaybackError(
                item: item,
                error: LxRuntimeError.message("音频流提前中断"),
                forcedKind: .streamOrSourceBroken
            )
            return
        }
        let finalEndedPosMs: Int64 = livePosMs > 0
            ? livePosMs
            : (playerDurMs > 0 ? playerDurMs : max(state.currentTrack?.durationMs ?? 0, 0))
        flushListeningSession(finalPositionMs: finalEndedPosMs)
        next(isAutoAdvance: true)
    }

    private func observePlayerState() {
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                switch self.player.timeControlStatus {
                case .playing:
                    var resolvedItemDurMs: Int64 = 0
                    if let curItem = self.player.currentItem,
                       curItem.duration.seconds.isFinite && curItem.duration.seconds > 0 {
                        let resolvedDur = Int64(curItem.duration.seconds * 1000.0)
                        resolvedItemDurMs = resolvedDur
                        if self.maybeRecoverFromSuspectedPreviewDuration(item: curItem, actualDurationMs: resolvedDur) {
                            return
                        }
                    }
                    self.pendingNetworkRecovery = nil
                    self.hasEnteredReadyForActiveMedia = true
                    self.bufferingWatchdogTask?.cancel()
                    self.bufferingWatchdogTask = nil
                    self.state.isPlaying = true
                    self.state.isBuffering = false
                    self.autoSkippedTrackIndices.removeAll()
                    self.startPendingBackgroundCacheIfNeeded()
                    if let curTrack = self.state.currentTrack {
                        let trackedTrack = self.trackWithResolvedDuration(
                            curTrack,
                            resolvedDurationMs: resolvedItemDurMs
                        )
                        if let settled = self.listeningTracker.onPlayingTick(
                            track: trackedTrack,
                            nowMonotonicMs: self.monotonicNowMs(),
                            nowEpochMs: Int64(Date().timeIntervalSince1970 * 1000),
                            positionMs: self.currentLedgerPositionMs()
                        ) {
                            self.libraryStore.recordListeningEvent(settled)
                        }
                    }
                case .waitingToPlayAtSpecifiedRate:
                    if self.player.currentItem != nil {
                        self.state.isBuffering = true
                        if self.player.rate > 0 {
                            self.state.isPlaying = true
                        }
                        self.scheduleBufferingWatchdogIfNeeded()
                    } else if self.resolveTask == nil && !self.isRecoveringError {
                        self.player.pause()
                        self.state.isBuffering = false
                        self.state.isPlaying = false
                    }
                case .paused:
                    // Guard against stale .paused KVO Tasks during active play start, restart seek, or initial seek
                    let isTransitioningToPlay = self.player.rate > 0 ||
                        self.isRestartingForPlay ||
                        (self.pendingInitialSeekMs != nil && self.state.isPlaying)
                    if !isTransitioningToPlay {
                        self.listeningTracker.onPaused(
                            nowMonotonicMs: self.monotonicNowMs(),
                            positionMs: self.currentLedgerPositionMs()
                        )
                        self.state.isPlaying = false
                        self.pendingResumePositionMs = self.progress.positionMs
                    }
                    if self.resolveTask == nil && !self.isRecoveringError && !isTransitioningToPlay {
                        self.state.isBuffering = false
                    }
                    if !isTransitioningToPlay && self.resolveTask == nil {
                        self.persistCursor(force: true)
                    }
                @unknown default:
                    break
                }
                self.updateNowPlayingInfo()
            }
        }

        let interval = CMTime(seconds: 0.4, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, let curItem = self.player.currentItem, self.resolveTask == nil, !self.isRecoveringError else { return }
                let rawDurSec = curItem.duration.seconds
                let resolvedDur: Int64? = (rawDurSec.isFinite && rawDurSec > 0) ? Int64(rawDurSec * 1000.0) : nil
                if let resolvedDur,
                   self.maybeRecoverFromSuspectedPreviewDuration(item: curItem, actualDurationMs: resolvedDur) {
                    return
                }
                if self.player.timeControlStatus == .playing && (!self.state.isPlaying || self.state.isBuffering) {
                    self.pendingNetworkRecovery = nil
                    self.state.isPlaying = true
                    self.state.isBuffering = false
                    self.updateNowPlayingInfo()
                }
                var nextPos = self.progress.positionMs
                var nextDur = max(self.progress.durationMs, self.state.durationMs)
                let hadZeroDuration = (nextDur <= 0)

                let posSec = time.seconds
                if self.pendingInitialSeekMs == nil, !self.isSeeking, posSec.isFinite && posSec >= 0 {
                    let posMs = Int64(posSec * 1000.0)
                    nextPos = posMs
                    self.pendingResumePositionMs = posMs
                    if (self.runtimeRetryCount > 0 || self.preserveExclusionsForCurrentLoad) &&
                        posMs >= self.lastRecoveryStartPositionMs + Self.stablePlaybackResetDeltaMs {
                        self.runtimeRetryCount = 0
                        self.preserveExclusionsForCurrentLoad = false
                        self.failedSourcePlatformsForCurrentTrack.removeAll()
                        self.failedSourceTracksForCurrentTrack.removeAll()
                        self.failedTrackIdsForCurrentTrack.removeAll()
                    }
                }
                if let resolvedDur {
                    nextDur = resolvedDur
                }

                // Publish only on isolated `progress` model so RootView doesn't re-render 2.5 times/sec
                if nextPos != self.progress.positionMs {
                    self.progress.positionMs = nextPos
                }
                if nextDur != self.progress.durationMs {
                    self.progress.durationMs = nextDur
                }
                if hadZeroDuration && nextDur > 0 {
                    self.state.durationMs = nextDur
                    self.updateNowPlayingInfo()
                }
                if self.pendingInitialSeekMs == nil && !self.isSeeking {
                    self.persistCursor(force: false)
                }
                // Dynamic Island / Lock Screen lyric roll: system Now Playing has no
                // lyric field, so refresh when the active lyric line changes.
                let lyricText = self.currentLyricText(at: nextPos)
                if lyricText != self.lastNowPlayingLyricText {
                    self.updateNowPlayingInfo()
                }
                if self.player.timeControlStatus == .playing, let curTrack = self.state.currentTrack {
                    let trackedTrack = self.trackWithResolvedDuration(
                        curTrack,
                        resolvedDurationMs: nextDur
                    )
                    if let settled = self.listeningTracker.onPlayingTick(
                        track: trackedTrack,
                        nowMonotonicMs: self.monotonicNowMs(),
                        nowEpochMs: Int64(Date().timeIntervalSince1970 * 1000),
                        positionMs: nextPos
                    ) {
                        self.libraryStore.recordListeningEvent(settled)
                    }
                }
                self.maybePreloadNextTrack()
            }
        }
    }

    private func observeCurrentItem(_ item: AVPlayerItem) {
        statusObservation?.invalidate()
        if let obs = itemEndObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = itemFailedObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = itemStalledObserver { NotificationCenter.default.removeObserver(obs) }

        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, change in
            let observedStatus = change.newValue ?? observedItem.status
            guard observedStatus != .unknown else { return }
            Task { @MainActor in
                guard let self,
                      observedItem == self.player.currentItem,
                      observedItem.status == observedStatus else { return }
                switch observedStatus {
                case .readyToPlay:
                    if observedItem.duration.seconds.isFinite && observedItem.duration.seconds > 0 {
                        let resolvedDur = Int64(observedItem.duration.seconds * 1000.0)
                        if self.maybeRecoverFromSuspectedPreviewDuration(item: observedItem, actualDurationMs: resolvedDur) {
                            return
                        }
                        self.state.durationMs = resolvedDur
                        self.progress.durationMs = resolvedDur
                    }
                    self.hasEnteredReadyForActiveMedia = true
                    if let targetMs = self.pendingInitialSeekMs {
                        self.pendingInitialSeekMs = nil
                        let curDur = max(self.progress.durationMs, self.state.durationMs)
                        let clampedTarget = curDur > 0
                            ? min(targetMs, max(curDur - 1_000, 0))
                            : targetMs
                        let targetTime = CMTime(value: clampedTarget, timescale: 1000)
                        let seekTolerance = CMTime(seconds: 0.5, preferredTimescale: 600)
                        let shouldAutoPlay = self.state.isPlaying
                        let token = UUID()
                        self.activeSeekToken = token
                        self.isSeeking = true
                        self.isRestartingForPlay = shouldAutoPlay
                        self.player.seek(to: targetTime, toleranceBefore: seekTolerance, toleranceAfter: seekTolerance) { [weak self, weak observedItem] _ in
                            Task { @MainActor in
                                guard let self, self.activeSeekToken == token else { return }
                                self.isSeeking = false
                                let resumePlay = self.isRestartingForPlay || self.state.isPlaying
                                self.isRestartingForPlay = false
                                guard let observedItem, self.player.currentItem == observedItem else { return }
                                // Seek landed within tolerance, not exactly on target:
                                // align progress/lyrics to where audio actually is.
                                let landedSec = self.player.currentTime().seconds
                                let landedMs = (landedSec.isFinite && landedSec >= 0)
                                    ? Int64(landedSec * 1000.0) : clampedTarget
                                self.progress.positionMs = landedMs
                                self.state.positionMs = landedMs
                                self.pendingResumePositionMs = landedMs
                                if resumePlay {
                                    self.wantsPlayback = true
                                    self.activateAudioSession()
                                    self.player.play()
                                    self.state.isPlaying = true
                                    self.state.isBuffering = (self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate)
                                    self.scheduleBufferingWatchdogIfNeeded()
                                } else {
                                    self.state.isBuffering = false
                                }
                                self.updateNowPlayingInfo()
                            }
                        }
                    } else {
                        let status = self.player.timeControlStatus
                        self.state.isBuffering = (status == .waitingToPlayAtSpecifiedRate)
                        if status == .playing {
                            self.pendingNetworkRecovery = nil
                            self.state.isPlaying = true
                            self.bufferingWatchdogTask?.cancel()
                            self.bufferingWatchdogTask = nil
                            self.startPendingBackgroundCacheIfNeeded()
                        } else if status == .paused && self.player.rate == 0 && !self.isRestartingForPlay {
                            self.state.isPlaying = false
                        }
                        self.updateNowPlayingInfo()
                    }
                case .failed:
                    self.pendingInitialSeekMs = nil
                    self.handleRuntimePlaybackError(item: observedItem, error: observedItem.error)
                default:
                    break
                }
            }
        }

        itemEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, weak item] _ in
            MainActor.assumeIsolated {
                guard let self, let item, self.player.currentItem == item else { return }
                self.handleItemDidPlayToEnd(item: item)
            }
        }

        itemFailedObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, weak item] note in
            let err = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            MainActor.assumeIsolated {
                guard let self, let item, let curItem = self.player.currentItem, curItem == item else { return }
                self.handleRuntimePlaybackError(item: curItem, error: err)
            }
        }

        itemStalledObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: item,
            queue: .main
        ) { [weak self, weak item] _ in
            MainActor.assumeIsolated {
                guard let self, let item, self.player.currentItem == item, self.wantsPlayback else { return }
                self.state.isBuffering = true
                self.scheduleBufferingWatchdogIfNeeded()
            }
        }
    }

    private func observeAudioSessionNotifications() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let typeVal = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeVal) else { return }
            let optsVal = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor in
                guard let self else { return }
                if type == .began {
                    self.pendingNetworkRecovery = nil
                    self.cancelManualSwitch()
                    self.resumeAfterInterruption = self.wantsPlayback || self.state.isPlaying || self.state.isBuffering ||
                        self.isRestartingForPlay || self.resolveTask != nil || self.player.rate > 0
                    self.wantsPlayback = false
                    self.resolveTask?.cancel()
                    self.resolveTask = nil
                    self.recoveryTask?.cancel()
                    self.recoveryTask = nil
                    self.bufferingWatchdogTask?.cancel()
                    self.bufferingWatchdogTask = nil
                    self.activeLoadToken = UUID()
                    self.activeSeekToken = UUID()
                    self.isSeeking = false
                    self.isRestartingForPlay = false
                    self.isRecoveringError = false
                    self.player.pause()
                    self.state.isPlaying = false
                    self.state.isBuffering = false
                    self.updateNowPlayingInfo()
                } else if type == .ended {
                    let shouldResume = self.resumeAfterInterruption
                    self.resumeAfterInterruption = false
                    let opts = AVAudioSession.InterruptionOptions(rawValue: optsVal)
                    if opts.contains(.shouldResume) && shouldResume && self.state.currentTrack != nil {
                        if self.player.currentItem == nil || self.player.currentItem?.status == .failed {
                            let resumeMs = max(self.progress.positionMs, self.pendingResumePositionMs)
                            self.loadAndPlayCurrent(resetRecoveryState: true, seekToMs: resumeMs)
                        } else {
                            self.wantsPlayback = true
                            self.activateAudioSession()
                            if self.pendingInitialSeekMs != nil && self.player.currentItem?.status == .unknown {
                                self.state.isPlaying = true
                                self.state.isBuffering = true
                            } else {
                                self.player.play()
                                self.state.isPlaying = true
                                self.state.isBuffering = (self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate)
                            }
                            self.scheduleBufferingWatchdogIfNeeded()
                            self.updateNowPlayingInfo()
                        }
                    }
                }
            }
        }

        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let reasonVal = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonVal),
                  reason == .oldDeviceUnavailable else { return }
            Task { @MainActor in
                guard let self else { return }
                self.pendingNetworkRecovery = nil
                self.cancelManualSwitch()
                self.wantsPlayback = false
                self.resumeAfterInterruption = false
                self.resolveTask?.cancel()
                self.resolveTask = nil
                self.recoveryTask?.cancel()
                self.recoveryTask = nil
                self.bufferingWatchdogTask?.cancel()
                self.bufferingWatchdogTask = nil
                self.activeLoadToken = UUID()
                self.activeSeekToken = UUID()
                self.isSeeking = false
                self.isRestartingForPlay = false
                self.isRecoveringError = false
                self.player.pause()
                self.state.isPlaying = false
                self.state.isBuffering = false
                self.updateNowPlayingInfo()
            }
        }
    }

    var effectiveNowPlayingPlaybackRate: Double {
        let isResolvingOrBufferingForPlay = wantsPlayback && (state.isBuffering || resolveTask != nil)
        return (state.isPlaying && !state.isBuffering) || isResolvingOrBufferingForPlay ? 1.0 : 0.0
    }

    private func currentLyricText(at positionMs: Int64) -> String? {
        let idx = state.lyrics.activeIndex(at: positionMs + state.lyricOffsetMs)
        guard idx >= 0, idx < state.lyrics.lines.count else { return nil }
        let text = state.lyrics.lines[idx].text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Re-align lyric timeline with the player's real position and rebuild the
    /// boundary timer. Needed after session restore (kill + relaunch): the
    /// initial seek lands within its tolerance, not exactly on the restored
    /// position, and lyrics finish loading after playback has already moved,
    /// so progress/lyrics drift apart until something re-syncs them.
    private func realignLyricsToLivePosition(fallbackMs: Int64? = nil) {
        if player.currentItem != nil, pendingInitialSeekMs == nil, !isSeeking {
            let liveSec = player.currentTime().seconds
            if liveSec.isFinite && liveSec >= 0 {
                let liveMs = Int64(liveSec * 1000.0)
                progress.positionMs = liveMs
                state.positionMs = liveMs
                pendingResumePositionMs = liveMs
            } else if let fallbackMs {
                progress.positionMs = fallbackMs
                state.positionMs = fallbackMs
                pendingResumePositionMs = fallbackMs
            }
        } else if let fallbackMs {
            progress.positionMs = fallbackMs
            state.positionMs = fallbackMs
            pendingResumePositionMs = fallbackMs
        }
        lastNowPlayingLyricText = nil
        // updateNowPlayingInfo cancels and rebuilds the lyric boundary timer
        // from the live position.
        updateNowPlayingInfo()
    }

    /// The periodic time observer only ticks every 0.4s, so checking the lyric
    /// line there makes the island / lock screen (and the in-app highlight,
    /// which reads progress.positionMs) lag the sung line by up to 0.4s.
    /// Schedule a one-shot wake-up exactly at the next lyric boundary instead.
    /// activeIndex(at:) activates a line 120ms early, so the effective
    /// boundary is timeMs - 120, matching the in-app highlight.
    private func scheduleLyricBoundaryUpdate() {
        lyricBoundaryTask?.cancel()
        lyricBoundaryTask = nil
        // Allow waiting-to-play too: after a restored session the player may
        // still be buffering when lyrics land, and dropping the timer here
        // left the island/lock-screen lyric stale until the next line change
        // happened to be noticed by the 0.4s observer. The fire handler
        // re-syncs from live position and reschedules, so an early fire
        // during a stall self-corrects instead of advancing the line.
        guard player.timeControlStatus != .paused,
              player.currentItem != nil,
              pendingInitialSeekMs == nil,
              !isSeeking,
              !state.lyrics.lines.isEmpty else { return }
        let liveSec = player.currentTime().seconds
        let positionMs = (liveSec.isFinite && liveSec >= 0)
            ? Int64(liveSec * 1000.0)
            : progress.positionMs
        guard let nextLine = state.lyrics.lines.first(where: { $0.timeMs - 120 - state.lyricOffsetMs > positionMs }) else { return }
        let delayMs = max(nextLine.timeMs - 120 - state.lyricOffsetMs - positionMs, 1)
        lyricBoundaryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delayMs) * 1_000_000)
            guard let self, !Task.isCancelled else { return }
            let firedSec = self.player.currentTime().seconds
            if firedSec.isFinite && firedSec >= 0 {
                self.progress.positionMs = Int64(firedSec * 1000.0)
            }
            self.updateNowPlayingInfo()
        }
    }

    private func updateNowPlayingInfo() {
        guard let track = state.currentTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var elapsedSec = Double(progress.positionMs) / 1000.0
        if player.currentItem != nil, pendingInitialSeekMs == nil, !isSeeking {
            let liveSec = player.currentTime().seconds
            if liveSec.isFinite && liveSec >= 0 {
                elapsedSec = liveSec
            }
        }
        let playbackRate = effectiveNowPlayingPlaybackRate
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: currentLyricText(at: Int64(elapsedSec * 1000.0)) ?? track.title,
            MPMediaItemPropertyArtist: currentLyricText(at: Int64(elapsedSec * 1000.0)) == nil ? track.artist : "\(track.artist) · \(track.title)",
            MPMediaItemPropertyAlbumTitle: track.album,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsedSec,
            MPMediaItemPropertyPlaybackDuration: Double(max(progress.durationMs, state.durationMs, track.durationMs)) / 1000.0,
            MPNowPlayingInfoPropertyPlaybackRate: playbackRate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]
        if let cachedArtwork {
            info[MPMediaItemPropertyArtwork] = cachedArtwork
        }
        lastNowPlayingLyricText = currentLyricText(at: Int64(elapsedSec * 1000.0))
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        scheduleLyricBoundaryUpdate()
    }

    private func stopAndReset() {
        flushListeningSession()
        pendingNetworkRecovery = nil
        cancelManualSwitch()
        resetTrackSourceLock()
        queueNavigator.reset()
        resolveTask?.cancel()
        resolveTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        coverTask?.cancel()
        coverTask = nil
        lyricTask?.cancel()
        lyricTask = nil
        activeLyricToken = UUID()
        paletteTask?.cancel()
        paletteTask = nil
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        clearPreloadedNext()
        detachCurrentPlayerItem()

        activeLoadToken = UUID()
        activeSeekToken = UUID()
        isSeeking = false
        wantsPlayback = false
        isRecoveringError = false
        resumeAfterInterruption = false
        pendingInitialSeekMs = nil
        pendingResumePositionMs = 0
        lastRecoveryStartPositionMs = 0
        activeStreamSourceId = nil
        activeResolvedTrackId = nil
        activeResolvedPlatformCode = nil
        activeCacheKey = nil
        activeStreamWasUnverifiedFallback = false
        failedSourcePlatformsForCurrentTrack.removeAll()
        failedSourceTracksForCurrentTrack.removeAll()
        failedTrackIdsForCurrentTrack.removeAll()
        runtimeRetryCount = 0
        autoSkippedTrackIndices.removeAll()
        allowAutoSkipForCurrentLoad = true
        preserveExclusionsForCurrentLoad = false
        visualsTrackId = nil
        lyricsLoadedForTrackId = nil
        cachedArtworkImage = nil
        cachedArtwork = nil

        progress.positionMs = 0
        progress.durationMs = 0
        progress.sleepTimerRemainingMs = nil
        state = PlayerState(repeatMode: state.repeatMode, heartModeEnabled: state.heartModeEnabled)
        syncNavigationCapabilities()
        playbackSessionStore.clear()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}
