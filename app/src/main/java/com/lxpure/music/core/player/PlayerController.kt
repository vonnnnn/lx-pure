package com.lxpure.music.core.player

import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.drawable.BitmapDrawable
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import androidx.compose.ui.graphics.Color
import androidx.core.content.ContextCompat
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaController
import androidx.media3.session.MediaSession
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import androidx.palette.graphics.Palette
import coil.ImageLoader
import coil.request.CachePolicy
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.lxpure.music.core.download.DownloadManager
import com.lxpure.music.core.musicsdk.MusicAggregator
import com.lxpure.music.core.network.EffectiveQualityDecision
import com.lxpure.music.core.network.NetworkQualityAdvisor
import com.lxpure.music.core.userapi.ResolvedStream
import com.lxpure.music.core.userapi.UserApiManager
import com.lxpure.music.data.local.PlaybackSessionStore
import com.lxpure.music.data.local.SettingsDataStore
import com.lxpure.music.data.repository.LibraryRepository
import com.lxpure.music.domain.model.AppSettings
import com.lxpure.music.domain.model.AudioQuality
import com.lxpure.music.domain.model.ListeningEvent
import com.lxpure.music.domain.model.ListeningSessionTracker
import com.lxpure.music.domain.model.ParsedLyrics
import com.lxpure.music.domain.model.PlaybackQueueSource
import com.lxpure.music.domain.model.RepeatMode
import com.lxpure.music.domain.model.Track
import com.lxpure.music.domain.model.UserApiRuntimeStatus
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.guava.await
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File
import java.util.concurrent.atomic.AtomicLong

data class AmbientPalette(
    val primary: Color = Color(0xFF1E3A5F),
    val secondary: Color = Color(0xFF312E81),
    val accent: Color = Color(0xFF38BDF8)
)

data class PlayerUiEvent(
    val message: String,
    val actionLabel: String? = null,
    val openSourceManager: Boolean = false
)

/**
 * High-frequency playback progress isolated from [PlayerState] so 300ms progress ticks
 * and 1s sleep timer ticks only recompose mini/full player progress bars & lyric highlights
 * instead of triggering full root-tree recompositions.
 */
data class PlaybackProgress(
    val positionMs: Long = 0L,
    val durationMs: Long = 0L,
    val sleepTimerRemainingMs: Long? = null
)

data class PlayerState(
    val queue: List<Track> = emptyList(),
    val currentIndex: Int = -1,
    val queueSource: PlaybackQueueSource? = null,
    val isPlaying: Boolean = false,
    val isBuffering: Boolean = false,
    val positionMs: Long = 0L,
    val durationMs: Long = 0L,
    val repeatMode: RepeatMode = RepeatMode.LIST_LOOP,
    val activeQualityBadge: String? = null,
    val activeProviderName: String? = null,
    val activeStreamSourceId: String? = null,
    val lyrics: ParsedLyrics = ParsedLyrics(),
    val isLoadingLyrics: Boolean = false,
    val ambientPalette: AmbientPalette = AmbientPalette(),
    val sleepTimerRemainingMs: Long? = null,
    val canSkipPrevious: Boolean = false,
    val canSkipNext: Boolean = false
) {
    val currentTrack: Track? get() = queue.getOrNull(currentIndex)
    val activeLyricIndex: Int get() = lyrics.activeIndexAt(positionMs)
}

internal data class PlaybackStartDispatchForTesting(
    val track: Track,
    val mediaUri: String,
    val qualityBadge: String,
    val providerName: String,
    val sourceId: String?,
    val cacheKey: String?,
    val startPositionMs: Long
)

private data class PreloadedNextItem(
    val forTrackId: String,
    val nextIndex: Int,
    val track: Track,
    val mediaItem: MediaItem,
    val qualityBadge: String,
    val providerName: String,
    val sourceId: String?,
    val resolvedTrackId: String?,
    val resolvedPlatformCode: String? = null,
    val resolvedTrack: Track? = null,
    val cacheKey: String?,
    val isUnverifiedProbeFallback: Boolean = false
)

class PlayerController private constructor(
    private val context: Context,
    private val imageLoader: ImageLoader,
    private val networkAdvisor: NetworkQualityAdvisor,
    private val mediaCacheManager: MediaCacheManager,
    private val settingsDataStore: SettingsDataStore,
    private val libraryRepository: LibraryRepository,
    private val playbackSessionStore: PlaybackSessionStore,
    private val userApiManager: UserApiManager,
    private val musicAggregator: MusicAggregator,
    private val downloadManager: DownloadManager,
    mainDispatcher: CoroutineDispatcher = Dispatchers.Main.immediate,
    private val settingsFlowOverride: Flow<AppSettings>? = null,
    private val qualityDecisionOverride: ((AppSettings) -> EffectiveQualityDecision)? = null,
    private val skipInitSideEffects: Boolean = false,
    private val onStartPlaybackForTesting: ((PlaybackStartDispatchForTesting) -> Unit)? = null
) {
    constructor(
        context: Context,
        imageLoader: ImageLoader,
        networkAdvisor: NetworkQualityAdvisor,
        mediaCacheManager: MediaCacheManager,
        settingsDataStore: SettingsDataStore,
        libraryRepository: LibraryRepository,
        playbackSessionStore: PlaybackSessionStore,
        userApiManager: UserApiManager,
        musicAggregator: MusicAggregator,
        downloadManager: DownloadManager
    ) : this(
        context = context,
        imageLoader = imageLoader,
        networkAdvisor = networkAdvisor,
        mediaCacheManager = mediaCacheManager,
        settingsDataStore = settingsDataStore,
        libraryRepository = libraryRepository,
        playbackSessionStore = playbackSessionStore,
        userApiManager = userApiManager,
        musicAggregator = musicAggregator,
        downloadManager = downloadManager,
        mainDispatcher = Dispatchers.Main.immediate,
        settingsFlowOverride = null,
        qualityDecisionOverride = null,
        skipInitSideEffects = false,
        onStartPlaybackForTesting = null
    )

    companion object {
        private const val TAG = "PlayerController"
        private const val PRELOAD_WINDOW_MS = 20_000L
        private const val MIN_TRACK_DURATION_FOR_PRELOAD_MS = 25_000L
        private const val STABLE_PLAYBACK_RESET_DELTA_MS = 8_000L
        private const val CURSOR_PERSIST_INTERVAL_MS = 10_000L

        internal fun resolveActiveTrackDurationOrLastPos(
            controllerDurationMs: Long?,
            progressDurationMs: Long,
            stateDurationMs: Long,
            trackMetadataDurationMs: Long?,
            progressPositionMs: Long
        ): Long? =
            controllerDurationMs?.takeIf { it > 0L }
                ?: progressDurationMs.takeIf { it > 0L }
                ?: stateDurationMs.takeIf { it > 0L }
                ?: trackMetadataDurationMs?.takeIf { it > 0L }
                ?: progressPositionMs.takeIf { it > 0L }

        internal fun buildStreamCacheKey(
            trackId: String,
            resolvedTrackId: String?,
            sourceId: String?,
            quality: AudioQuality,
            sourceRevision: String? = null
        ): String {
            val resolvedPart = resolvedTrackId?.takeIf { it.isNotBlank() } ?: trackId
            val sourcePart = sourceId?.takeIf { it.isNotBlank() } ?: "default"
            val revPart = sourceRevision?.takeIf { it.isNotBlank() }?.let { "_$it" }.orEmpty()
            return "${trackId}_${resolvedPart}_${sourcePart}${revPart}_${quality.lxType}"
        }

        internal fun createForTesting(
            context: Context,
            imageLoader: ImageLoader,
            networkAdvisor: NetworkQualityAdvisor,
            mediaCacheManager: MediaCacheManager,
            settingsDataStore: SettingsDataStore,
            libraryRepository: LibraryRepository,
            playbackSessionStore: PlaybackSessionStore,
            userApiManager: UserApiManager,
            musicAggregator: MusicAggregator,
            downloadManager: DownloadManager,
            mainDispatcher: CoroutineDispatcher,
            settingsFlow: Flow<AppSettings>,
            qualityDecisionOverride: ((AppSettings) -> EffectiveQualityDecision)? = null,
            onStartPlaybackForTesting: ((PlaybackStartDispatchForTesting) -> Unit)? = null
        ): PlayerController = PlayerController(
            context = context,
            imageLoader = imageLoader,
            networkAdvisor = networkAdvisor,
            mediaCacheManager = mediaCacheManager,
            settingsDataStore = settingsDataStore,
            libraryRepository = libraryRepository,
            playbackSessionStore = playbackSessionStore,
            userApiManager = userApiManager,
            musicAggregator = musicAggregator,
            downloadManager = downloadManager,
            mainDispatcher = mainDispatcher,
            settingsFlowOverride = settingsFlow,
            qualityDecisionOverride = qualityDecisionOverride,
            skipInitSideEffects = true,
            onStartPlaybackForTesting = onStartPlaybackForTesting
        )
    }

    private val scope = CoroutineScope(SupervisorJob() + mainDispatcher)
    private val durableListeningPersistScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    @OptIn(ExperimentalCoroutinesApi::class)
    private val sessionPersistDispatcher = Dispatchers.IO.limitedParallelism(1)

    private val _state = MutableStateFlow(PlayerState())
    val state: StateFlow<PlayerState> = _state.asStateFlow()

    private val _progress = MutableStateFlow(PlaybackProgress())
    val progress: StateFlow<PlaybackProgress> = _progress.asStateFlow()

    private val _events = MutableSharedFlow<PlayerUiEvent>(extraBufferCapacity = 8)
    val events: SharedFlow<PlayerUiEvent> = _events.asSharedFlow()

    private val queueNavigator = QueueNavigator()
    private val listeningTracker = ListeningSessionTracker()
    private var lastPublishedCommandSignature: Int = -1

    private var mediaController: MediaController? = null
    private val controllerMutex = Mutex()
    private var resolveJob: Job? = null
    private var manualSwitchJob: Job? = null
    private var manualSwitchToken = 0L
    private var recoveryDelayJob: Job? = null
    private var bufferingWatchdogJob: Job? = null
    private var bufferingWatchdogKey: Pair<Long, String>? = null
    private var fgsHandoffTimeoutJob: Job? = null
    private var preloadJob: Job? = null
    private var coverJob: Job? = null
    private var lyricJob: Job? = null
    private var paletteJob: Job? = null
    private var sleepTimerJob: Job? = null

    // Guards against stale progress flicker, false auto-advance, and premature FGS demotion
    @Volatile
    private var isAwaitingMediaLoad = false
    @Volatile
    private var isRecoveringError = false
    @Volatile
    private var isErrorRecoverySuppressed = false
    @Volatile
    private var requiresFreshReloadOnPlay = false
    @Volatile
    private var fgsHandoffUntilRealtimeMs: Long = 0L
    @Volatile
    private var pendingNetworkRecovery: PendingNetworkRecovery? = null
    @Volatile
    private var suppressResumptionFailureFallbackPlay = false
    private var hasEnteredReadyForActiveMedia = false
    private var activeExpectedMediaId: String? = null
    private var playbackRequestId = 0L
    private var unregisterNetworkObserver: (() -> Unit)? = null
    private var pendingRecoveryNoisyReceiver: BroadcastReceiver? = null
    private var pendingRecoveryAudioDeviceCallback: AudioDeviceCallback? = null

    // Tracks failed sources & playback retries for the currently playing song
    private var activeStreamSourceId: String? = null
    private var activeStreamWasUnverifiedFallback = false
    private var activeResolvedTrackId: String? = null
    private var activeResolvedPlatformCode: String? = null
    private var activeResolvedTrack: Track? = null
    private var lockedSourceIdForCurrentTrack: String? = null
    private var activeCacheKey: String? = null
    private var pendingResumePositionMs: Long = 0L
    private var pendingQualityOverride: AudioQuality? = null
    private var lastRecoveryStartPositionMs: Long = 0L
    private val failedSourcePlatformsForCurrentTrack = mutableSetOf<String>()
    private val failedSourceTracksForCurrentTrack = mutableSetOf<String>()
    private val failedTrackIdsForCurrentTrack = mutableSetOf<String>()
    private val autoSkippedTrackIndices = mutableSetOf<Int>()
    private var runtimeRetryCount = 0
    private var allowAutoSkipForCurrentLoad = true
    private var preserveExclusionsForCurrentLoad = false

    // Gapless next-track preload state (eliminates STATE_ENDED between songs in background)
    private var preloadAttemptedForTrackId: String? = null
    private var preloadedNext: PreloadedNextItem? = null

    // Session persistence & cold-start restoration guards
    @Volatile
    private var hasUserInitiatedPlayback = false
    @Volatile
    private var hasHandledLaunchAutoPlay = false
    @Volatile
    private var isUiLaunchedForAutoPlay = false
    private var restoreSessionJob: Job? = null
    private var launchAutoPlayJob: Job? = null
    private var lyricsLoadedForTrackId: String? = null
    private var lastCursorPersistRealtimeMs = 0L
    private val queuePersistGeneration = AtomicLong(0L)
    private val cursorPersistGeneration = AtomicLong(0L)
    private var lastPersistedQueueSize = 0
    private var lastPersistedSliceStart = -1
    private var lastPersistedSliceCount = 0
    private var queuePersistJob: Job? = null
    private var cursorPersistJob: Job? = null

    init {
        if (!skipInitSideEffects) {
            startProgressTicker()
            observeSourceConfigChanges()
            unregisterNetworkObserver = networkAdvisor.observeNetworkAvailable {
                if (pendingNetworkRecovery != null) {
                    scope.launch {
                        maybeAutoResumeOnNetworkRestored()
                    }
                }
            }
            restoreLastSessionAsync()
        }
    }

    private fun elapsedRealtimeMs(): Long =
        if (skipInitSideEffects) System.nanoTime() / 1_000_000L else SystemClock.elapsedRealtime()

    private fun settingsFlow(): Flow<AppSettings> = settingsFlowOverride ?: settingsDataStore.settings

    private fun decideEffectiveQuality(settings: AppSettings): EffectiveQualityDecision =
        qualityDecisionOverride?.invoke(settings)
            ?: networkAdvisor.decideQuality(settings.preferredQuality, settings.wifiOnlyHighQuality)

    private fun observeSourceConfigChanges() {
        scope.launch {
            userApiManager.sources
                .map { list ->
                    list.map { src ->
                        "${src.id}:${src.enabled}:${src.priority}:${src.status == UserApiRuntimeStatus.READY}:${UserApiManager.computeSourceRevision(src)}"
                    }
                }
                .distinctUntilChanged()
                .drop(1)
                .flowOn(Dispatchers.Default)
                .collect {
                    // Always invalidate preloaded next track so disabled/reordered/updated sources take effect immediately
                    clearPreloadedNext(removeFromPlayer = true)
                    val st = _state.value
                    val cur = st.currentTrack
                    if (cur != null && !cur.isLocal && !st.isPlaying && !st.isBuffering && !isAwaitingMediaLoad) {
                        requiresFreshReloadOnPlay = true
                    }
                }
        }
    }

    fun markUiLaunchedForAutoPlay() {
        isUiLaunchedForAutoPlay = true
        if (hasHandledLaunchAutoPlay || hasUserInitiatedPlayback) return
        if (launchAutoPlayJob?.isActive == true) return
        if (isAwaitingMediaLoad || isRecoveringError) return
        val snapshot = _state.value
        if (snapshot.isPlaying || snapshot.isBuffering || snapshot.currentTrack == null) return

        launchAutoPlayJob = scope.launch {
            if (hasHandledLaunchAutoPlay || hasUserInitiatedPlayback) return@launch
            if (isAwaitingMediaLoad || isRecoveringError) return@launch
            val preSettingsState = _state.value
            if (preSettingsState.isPlaying || preSettingsState.isBuffering || preSettingsState.currentTrack == null) {
                return@launch
            }
            val settings = settingsFlow().first()
            if (hasHandledLaunchAutoPlay || hasUserInitiatedPlayback) return@launch
            if (isAwaitingMediaLoad || isRecoveringError) return@launch
            val current = _state.value
            if (current.isPlaying || current.isBuffering || current.currentIndex !in current.queue.indices) {
                return@launch
            }
            hasHandledLaunchAutoPlay = true
            if (!settings.disableAutoPlayOnLaunch) {
                loadAndPlayIndex(current.currentIndex, resumePositionMs = pendingResumePositionMs)
            }
        }
    }

    private fun restoreLastSessionAsync(): Job {
        val job = scope.launch {
            val restored = withContext(Dispatchers.IO) {
                playbackSessionStore.loadSession()
            }
            val settings = settingsFlow().first()

            val currentState = _state.value
            if (hasHandledLaunchAutoPlay ||
                hasUserInitiatedPlayback ||
                currentState.queue.isNotEmpty() ||
                isAwaitingMediaLoad ||
                isRecoveringError ||
                currentState.isPlaying ||
                currentState.isBuffering
            ) {
                if (!skipInitSideEffects && mediaController?.isConnected != true) {
                    ensureController(emitError = false)
                }
                return@launch
            }

            val track = restored?.queue?.getOrNull(restored.currentIndex)
            if (restored == null || track == null) {
                hasHandledLaunchAutoPlay = true
                if (!skipInitSideEffects && mediaController?.isConnected != true) {
                    ensureController(emitError = false)
                }
                return@launch
            }

            pendingResumePositionMs = restored.positionMs
            lastRecoveryStartPositionMs = restored.positionMs
            lastPersistedQueueSize = restored.queue.size
            lastPersistedSliceStart = 0
            lastPersistedSliceCount = restored.queue.size
            queueNavigator.onQueueReplaced(restored.queue.size, restored.currentIndex, restored.repeatMode)
            _progress.value = PlaybackProgress(
                positionMs = restored.positionMs,
                durationMs = restored.durationMs
            )
            _state.value = PlayerState(
                queue = restored.queue,
                currentIndex = restored.currentIndex,
                queueSource = restored.queueSource,
                isPlaying = false,
                isBuffering = false,
                positionMs = restored.positionMs,
                durationMs = restored.durationMs,
                repeatMode = restored.repeatMode,
                activeQualityBadge = restored.activeQualityBadge,
                activeProviderName = restored.activeProviderName,
                lyrics = ParsedLyrics(),
                isLoadingLyrics = true
            ).withNavCapabilities()

            if (isUiLaunchedForAutoPlay) {
                hasHandledLaunchAutoPlay = true
                if (!settings.disableAutoPlayOnLaunch) {
                    loadAndPlayIndex(restored.currentIndex, resumePositionMs = restored.positionMs)
                    return@launch
                }
            }

            loadLyricsAsync(track)
            if (!track.coverUrl.isNullOrBlank()) {
                extractAmbientPaletteAsync(track.coverUrl)
            } else {
                resolveCoverAsync(restored.currentIndex, track)
            }

            // Pre-warm MediaController asynchronously so first Play avoids Service binding delay
            if (!skipInitSideEffects && mediaController?.isConnected != true) {
                ensureController(emitError = false)
            }
        }
        restoreSessionJob = job
        return job
    }

    private fun resolveLivePositionAndDuration(snapshot: PlayerState): Pair<Long, Long> {
        val ctrl = mediaController
        val prog = _progress.value
        val isActiveMediaBound = ctrl != null &&
            ctrl.isConnected &&
            !isAwaitingMediaLoad &&
            ctrl.mediaItemCount > 0 &&
            ctrl.playbackState != Player.STATE_ENDED &&
            ctrl.playbackState != Player.STATE_IDLE &&
            ctrl.currentMediaItem?.mediaId == activeExpectedMediaId
        val livePos = if (isActiveMediaBound) {
            ctrl!!.currentPosition.coerceAtLeast(0L)
        } else {
            prog.positionMs.coerceAtLeast(0L)
        }
        val liveDur = if (isActiveMediaBound && ctrl!!.duration > 0L) {
            ctrl.duration
        } else {
            prog.durationMs.takeIf { it > 0L } ?: snapshot.durationMs
        }
        return livePos to liveDur
    }

    private fun computeRelativePersistedIndex(queueSize: Int, currentIndex: Int): Int {
        return if (queueSize > PlaybackSessionStore.MAX_PERSISTED_QUEUE_SIZE && lastPersistedSliceStart >= 0) {
            (currentIndex - lastPersistedSliceStart).coerceIn(0, (lastPersistedSliceCount - 1).coerceAtLeast(0))
        } else {
            currentIndex
        }
    }

    private fun persistQueueAndCursorAsync() {
        val snapshot = _state.value
        val (pos, dur) = resolveLivePositionAndDuration(snapshot)
        lastCursorPersistRealtimeMs = elapsedRealtimeMs()
        if (snapshot.queue.size > PlaybackSessionStore.MAX_PERSISTED_QUEUE_SIZE) {
            val maxSize = PlaybackSessionStore.MAX_PERSISTED_QUEUE_SIZE
            val clampedIdx = snapshot.currentIndex.coerceIn(0, snapshot.queue.lastIndex)
            val start = (clampedIdx - maxSize / 2).coerceIn(0, (snapshot.queue.size - maxSize).coerceAtLeast(0))
            lastPersistedQueueSize = snapshot.queue.size
            lastPersistedSliceStart = start
            lastPersistedSliceCount = maxSize
        } else {
            lastPersistedQueueSize = snapshot.queue.size
            lastPersistedSliceStart = 0
            lastPersistedSliceCount = snapshot.queue.size
        }
        val generation = queuePersistGeneration.incrementAndGet()
        cursorPersistGeneration.incrementAndGet()
        cursorPersistJob?.cancel()
        queuePersistJob?.cancel()
        queuePersistJob = scope.launch(sessionPersistDispatcher) {
            if (generation != queuePersistGeneration.get()) return@launch
            playbackSessionStore.saveQueueAndCursor(
                queue = snapshot.queue,
                queueSource = snapshot.queueSource,
                currentIndex = snapshot.currentIndex,
                positionMs = pos,
                durationMs = dur,
                repeatMode = snapshot.repeatMode,
                activeQualityBadge = snapshot.activeQualityBadge,
                activeProviderName = snapshot.activeProviderName
            )
        }
    }

    private fun persistCursorAsync(
        force: Boolean,
        livePosOverride: Long? = null,
        liveDurOverride: Long? = null
    ) {
        val snapshot = _state.value
        val track = snapshot.currentTrack ?: return
        val now = elapsedRealtimeMs()
        if (!force && now - lastCursorPersistRealtimeMs < CURSOR_PERSIST_INTERVAL_MS) return
        if (snapshot.queue.size > PlaybackSessionStore.MAX_PERSISTED_QUEUE_SIZE) {
            val outsideSlice = lastPersistedQueueSize != snapshot.queue.size ||
                lastPersistedSliceStart < 0 ||
                snapshot.currentIndex !in lastPersistedSliceStart until (lastPersistedSliceStart + lastPersistedSliceCount)
            if (outsideSlice) {
                persistQueueAndCursorAsync()
                return
            }
        }
        lastCursorPersistRealtimeMs = now
        val (pos, dur) = if (livePosOverride != null && liveDurOverride != null) {
            livePosOverride to liveDurOverride
        } else {
            resolveLivePositionAndDuration(snapshot)
        }
        val persistedIdx = computeRelativePersistedIndex(snapshot.queue.size, snapshot.currentIndex)
        val generation = cursorPersistGeneration.incrementAndGet()
        cursorPersistJob?.cancel()
        cursorPersistJob = scope.launch(sessionPersistDispatcher) {
            if (generation != cursorPersistGeneration.get()) return@launch
            playbackSessionStore.saveCursorOnly(
                currentIndex = persistedIdx,
                currentTrackId = track.id,
                positionMs = pos,
                durationMs = dur,
                repeatMode = snapshot.repeatMode,
                activeQualityBadge = snapshot.activeQualityBadge,
                activeProviderName = snapshot.activeProviderName
            )
        }
    }

    /**
     * Non-blocking cursor flush for lightweight lifecycle transitions (e.g. Activity.onPause).
     */
    fun persistSnapshotAsync() {
        checkpointListeningSessionAsync()
        val snapshot = _state.value
        if (snapshot.currentTrack == null) return
        val (pos, dur) = resolveLivePositionAndDuration(snapshot)
        pendingResumePositionMs = pos
        persistCursorAsync(force = true, livePosOverride = pos, liveDurOverride = dur)
    }

    private fun currentActivePlayerPositionOrNull(): Long? =
        mediaController?.takeIf {
            it.isConnected &&
                !isAwaitingMediaLoad &&
                it.currentMediaItem?.mediaId == activeExpectedMediaId
        }?.currentPosition?.coerceAtLeast(0L)

    private fun resolvedActiveTrackDurationOrLastPos(): Long? =
        resolveActiveTrackDurationOrLastPos(
            controllerDurationMs = mediaController?.takeIf {
                it.isConnected &&
                    !isAwaitingMediaLoad &&
                    it.currentMediaItem?.mediaId == activeExpectedMediaId
            }?.duration,
            progressDurationMs = _progress.value.durationMs,
            stateDurationMs = _state.value.durationMs,
            trackMetadataDurationMs = _state.value.currentTrack?.durationMs,
            progressPositionMs = _progress.value.positionMs
        )

    private fun recordListeningEventAsync(event: ListeningEvent) {
        if (skipInitSideEffects) return
        durableListeningPersistScope.launch {
            runCatching {
                withContext(NonCancellable) {
                    libraryRepository.recordListeningEvent(event)
                }
            }
        }
    }

    private fun anchorActiveListeningSessionIfPlaying(
        track: Track?,
        controller: MediaController?,
        positionMs: Long? = null
    ) {
        if (track == null || controller == null || !controller.isConnected || !controller.isPlaying) return
        if (isAwaitingMediaLoad || controller.currentMediaItem?.mediaId != activeExpectedMediaId) return
        val rawDur = controller.duration
        val ledgerTrack = if (rawDur > 0L && rawDur != track.durationMs) track.copy(durationMs = rawDur) else track
        val pos = (positionMs ?: controller.currentPosition).coerceAtLeast(0L)
        val settled = listeningTracker.onPlayingTick(
            track = ledgerTrack,
            nowMonotonicMs = elapsedRealtimeMs(),
            nowEpochMs = System.currentTimeMillis(),
            positionMs = pos
        )
        if (settled != null) {
            recordListeningEventAsync(settled)
        }
    }

    fun discardActiveListeningSession() {
        listeningTracker.discardActiveSession()
    }

    private fun flushListeningSessionAsync(
        nowEpochMs: Long = System.currentTimeMillis(),
        finalPositionMs: Long? = currentActivePlayerPositionOrNull()
    ) {
        val settled = listeningTracker.flush(
            nowEpochMs = nowEpochMs,
            nowMonotonicMs = elapsedRealtimeMs(),
            finalPositionMs = finalPositionMs
        )
        if (settled != null) {
            recordListeningEventAsync(settled)
        }
    }

    private fun checkpointListeningSessionAsync() {
        val checkpoint = listeningTracker.checkpointIfEffective(
            nowMonotonicMs = elapsedRealtimeMs(),
            currentPositionMs = currentActivePlayerPositionOrNull()
        )
        if (checkpoint != null) {
            recordListeningEventAsync(checkpoint)
        }
    }

    /**
     * Non-destructively checkpoints the active listening session into the local ledger if it has
     * crossed the effective listen threshold, awaiting persistence so UI reports immediately
     * reflect a song that is still playing.
     */
    suspend fun checkpointListeningSessionNow() {
        val checkpoint = listeningTracker.checkpointIfEffective(
            nowMonotonicMs = elapsedRealtimeMs(),
            currentPositionMs = currentActivePlayerPositionOrNull()
        ) ?: return
        if (skipInitSideEffects) return
        try {
            withContext(NonCancellable) {
                libraryRepository.recordListeningEvent(checkpoint, notifyVersion = false)
            }
        } catch (ce: CancellationException) {
            throw ce
        } catch (_: Throwable) {
            // Non-fatal: report still loads persisted ledger
        }
    }

    /**
     * Synchronously flushes the tiny playback cursor when the app is stopped, swiped away,
     * or destroyed so the latest second is never lost.
     */
    fun persistSnapshotNow() {
        checkpointListeningSessionAsync()
        val snapshot = _state.value
        val track = snapshot.currentTrack ?: return
        val (pos, dur) = resolveLivePositionAndDuration(snapshot)
        pendingResumePositionMs = pos
        lastCursorPersistRealtimeMs = elapsedRealtimeMs()
        cursorPersistGeneration.incrementAndGet()
        cursorPersistJob?.cancel()
        val persistedIdx = computeRelativePersistedIndex(snapshot.queue.size, snapshot.currentIndex)
        playbackSessionStore.saveCursorOnly(
            currentIndex = persistedIdx,
            currentTrackId = track.id,
            positionMs = pos,
            durationMs = dur,
            repeatMode = snapshot.repeatMode,
            activeQualityBadge = snapshot.activeQualityBadge,
            activeProviderName = snapshot.activeProviderName
        )
    }

    /**
     * Used by PlaybackService.onUpdateNotification to keep the mediaPlayback foreground service
     * alive during async track URL resolution and mid-stream error recovery.
     */
    fun isTransitioningOrRecovering(): Boolean = isAwaitingMediaLoad || isRecoveringError

    /**
     * Bridges the brief async IPC window between calling MediaController.play() / completing
     * onPlaybackResumption() and PlaybackService's ExoPlayer transitioning to active playback.
     */
    fun isAwaitingPlaybackStart(): Boolean = PlaybackRecoveryPolicy.isFgsHandoffActive(
        handoffUntilMs = fgsHandoffUntilRealtimeMs,
        nowMs = elapsedRealtimeMs()
    )

    private fun armFgsHandoffGuard() {
        val deadline = elapsedRealtimeMs() + PlaybackRecoveryPolicy.FGS_HANDOFF_TIMEOUT_MS
        fgsHandoffUntilRealtimeMs = deadline
        fgsHandoffTimeoutJob?.cancel()
        fgsHandoffTimeoutJob = scope.launch {
            delay(PlaybackRecoveryPolicy.FGS_HANDOFF_TIMEOUT_MS)
            if (!isActive) return@launch
            if (fgsHandoffUntilRealtimeMs == deadline) {
                fgsHandoffUntilRealtimeMs = 0L
                fgsHandoffTimeoutJob = null
                if (!skipInitSideEffects) PlaybackService.refreshNotificationIfNeeded()
            }
        }
    }

    private fun clearFgsHandoffGuard(refreshNotification: Boolean = false) {
        fgsHandoffUntilRealtimeMs = 0L
        fgsHandoffTimeoutJob?.cancel()
        fgsHandoffTimeoutJob = null
        if (refreshNotification && !skipInitSideEffects) {
            PlaybackService.refreshNotificationIfNeeded()
        }
    }

    private fun armPendingNetworkRecovery(pending: PendingNetworkRecovery) {
        clearPendingNetworkRecovery()
        pendingNetworkRecovery = pending
        if (skipInitSideEffects) return
        val appContext = context.applicationContext

        val noisyReceiver = object : BroadcastReceiver() {
            override fun onReceive(ctx: Context?, intent: Intent?) {
                if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) {
                    scope.launch { clearPendingNetworkRecovery() }
                }
            }
        }
        val noisyRegistered = runCatching {
            ContextCompat.registerReceiver(
                appContext,
                noisyReceiver,
                IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
                ContextCompat.RECEIVER_NOT_EXPORTED
            )
            true
        }.getOrDefault(false)
        if (noisyRegistered) {
            pendingRecoveryNoisyReceiver = noisyReceiver
        }

        val audioManager = appContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        if (audioManager != null) {
            val deviceCallback = object : AudioDeviceCallback() {
                override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) {
                    val removedExternalOutput = removedDevices?.any { device ->
                        device.isSink && PlaybackRecoveryPolicy.isExternalAudioOutputDeviceType(device.type)
                    } == true
                    if (removedExternalOutput) {
                        scope.launch { clearPendingNetworkRecovery() }
                    }
                }
            }
            val callbackRegistered = runCatching {
                audioManager.registerAudioDeviceCallback(deviceCallback, Handler(Looper.getMainLooper()))
                true
            }.getOrDefault(false)
            if (callbackRegistered) {
                pendingRecoveryAudioDeviceCallback = deviceCallback
            }
        }
    }

    private fun clearPendingNetworkRecovery() {
        pendingNetworkRecovery = null
        pendingRecoveryNoisyReceiver?.let { receiver ->
            pendingRecoveryNoisyReceiver = null
            runCatching { context.applicationContext.unregisterReceiver(receiver) }
        }
        pendingRecoveryAudioDeviceCallback?.let { callback ->
            pendingRecoveryAudioDeviceCallback = null
            val audioManager = context.applicationContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            runCatching { audioManager?.unregisterAudioDeviceCallback(callback) }
        }
    }

    private fun cancelBufferingWatchdog() {
        bufferingWatchdogJob?.cancel()
        bufferingWatchdogJob = null
        bufferingWatchdogKey = null
    }

    private fun isActiveMediaOfflineCached(controller: MediaController): Boolean {
        val st = _state.value
        if (st.activeQualityBadge == "离线" || st.activeProviderName == "离线缓存") return true
        val scheme = controller.currentMediaItem?.localConfiguration?.uri?.scheme?.lowercase()
        return scheme == "file" || scheme == "content"
    }

    private fun syncBufferingWatchdog(controller: MediaController) {
        val currentMediaId = controller.currentMediaItem?.mediaId
        val expectedId = activeExpectedMediaId
        val curTrack = _state.value.currentTrack
        val matchesActive = currentMediaId != null &&
            expectedId != null &&
            currentMediaId == expectedId &&
            curTrack != null &&
            curTrack.id == expectedId
        if (!matchesActive) {
            cancelBufferingWatchdog()
            return
        }
        val shouldArm = PlaybackRecoveryPolicy.shouldArmBufferingWatchdog(
            isRemoteTrack = !curTrack!!.isLocal,
            isOfflineCached = isActiveMediaOfflineCached(controller),
            isAwaitingMediaLoad = isAwaitingMediaLoad,
            isRecoveringError = isRecoveringError,
            isErrorRecoverySuppressed = isErrorRecoverySuppressed,
            playWhenReady = controller.playWhenReady,
            playbackState = controller.playbackState,
            isPlaying = controller.isPlaying,
            playbackSuppressionReason = controller.playbackSuppressionReason
        )
        if (!shouldArm) {
            cancelBufferingWatchdog()
            return
        }
        val key = playbackRequestId to expectedId!!
        if (bufferingWatchdogKey == key && bufferingWatchdogJob?.isActive == true) {
            return
        }
        cancelBufferingWatchdog()
        bufferingWatchdogKey = key
        val armedRequestId = playbackRequestId
        val armedTrackId = expectedId
        bufferingWatchdogJob = scope.launch {
            delay(PlaybackRecoveryPolicy.BUFFERING_STALL_WATCHDOG_MS)
            if (!isActive) return@launch
            if (playbackRequestId != armedRequestId || activeExpectedMediaId != armedTrackId) return@launch
            val liveCtrl = mediaController
            if (liveCtrl == null || !liveCtrl.isConnected) return@launch
            if (liveCtrl.currentMediaItem?.mediaId != armedTrackId) return@launch
            val liveTrack = _state.value.currentTrack
            if (liveTrack == null || liveTrack.id != armedTrackId) return@launch
            val stillStalled = PlaybackRecoveryPolicy.shouldArmBufferingWatchdog(
                isRemoteTrack = !liveTrack.isLocal,
                isOfflineCached = isActiveMediaOfflineCached(liveCtrl),
                isAwaitingMediaLoad = isAwaitingMediaLoad,
                isRecoveringError = isRecoveringError,
                isErrorRecoverySuppressed = isErrorRecoverySuppressed,
                playWhenReady = liveCtrl.playWhenReady,
                playbackState = liveCtrl.playbackState,
                isPlaying = liveCtrl.isPlaying,
                playbackSuppressionReason = liveCtrl.playbackSuppressionReason
            )
            if (!stillStalled) return@launch
            bufferingWatchdogKey = null
            bufferingWatchdogJob = null
            triggerRuntimeRecovery(
                controller = liveCtrl,
                errorKind = PlaybackErrorKind.TRANSIENT_NETWORK,
                errorSummary = "音频缓冲超时",
                allowPreloadedNextFastRescue = false
            )
        }
    }

    private fun maybeAutoResumeOnNetworkRestored() {
        val pending = pendingNetworkRecovery ?: return
        val nowMs = elapsedRealtimeMs()
        if (nowMs < pending.armedAtMs || nowMs - pending.armedAtMs > PlaybackRecoveryPolicy.NETWORK_AUTO_RESUME_WINDOW_MS) {
            clearPendingNetworkRecovery()
            return
        }
        val hasReadySource = userApiManager.hasReadySource()
        if (!hasReadySource) {
            clearPendingNetworkRecovery()
            return
        }
        val st = _state.value
        val isNetworkConnected = networkAdvisor.isNetworkConnected()
        val shouldTrigger = PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
            pending = pending,
            isNetworkConnected = isNetworkConnected,
            currentTrackId = st.currentTrack?.id,
            isPlaying = st.isPlaying,
            isBuffering = st.isBuffering,
            isTransitioningOrRecovering = isTransitioningOrRecovering(),
            nowMs = nowMs,
            hasReadySource = hasReadySource
        )
        if (!shouldTrigger) {
            if (st.currentTrack?.id != pending.trackId) {
                clearPendingNetworkRecovery()
            }
            return
        }
        clearPendingNetworkRecovery()
        val liveIdx = st.queue.indexOfFirst { it.id == pending.trackId }
            .takeIf { it >= 0 }
            ?: st.currentIndex.takeIf { it in st.queue.indices && st.queue[it].id == pending.trackId }
            ?: return
        runtimeRetryCount = 0
        isErrorRecoverySuppressed = false
        emitMessage("网络已恢复，正在自动续播…")
        loadAndPlayIndex(liveIdx, resumePositionMs = pending.resumePositionMs)
    }

    fun willAutoAdvanceOnEnd(): Boolean {
        val st = _state.value
        return queueNavigator.willAutoAdvanceOnEnd(st.queue.size, st.currentIndex, st.repeatMode)
    }

    fun hasQueue(): Boolean = _state.value.queue.isNotEmpty()

    fun onExternalPlayRequested() {
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        isErrorRecoverySuppressed = false
        clearPendingNetworkRecovery()
    }

    private fun PlayerState.withNavCapabilities(): PlayerState {
        val canPrev = queueNavigator.canSkipPrevious(queue.size, currentIndex, repeatMode)
        val canNext = queueNavigator.canSkipNext(queue.size, currentIndex, repeatMode)
        val sig = (if (queue.isNotEmpty()) 1 else 0) or
            (if (canPrev) 2 else 0) or
            (if (canNext) 4 else 0)
        if (sig != lastPublishedCommandSignature) {
            lastPublishedCommandSignature = sig
            if (!skipInitSideEffects) PlaybackService.refreshAvailableCommands()
        }
        return copy(
            canSkipPrevious = canPrev,
            canSkipNext = canNext
        )
    }

    fun canAutoRecoverFromError(): Boolean {
        if (isErrorRecoverySuppressed) return false
        val track = _state.value.currentTrack ?: return false
        return !track.isLocal && runtimeRetryCount < PlaybackRecoveryPolicy.MAX_RUNTIME_RETRIES
    }

    fun shouldDeferPrepareOrSeekToPlay(): Boolean = requiresFreshReloadOnPlay

    fun needsReloadForCurrentTrack(player: Player): Boolean {
        val expectedId = activeExpectedMediaId ?: _state.value.currentTrack?.id
        return requiresFreshReloadOnPlay ||
            player.mediaItemCount == 0 ||
            player.playerError != null ||
            player.playbackState == Player.STATE_IDLE ||
            player.playbackState == Player.STATE_ENDED ||
            (expectedId != null && player.currentMediaItem?.mediaId != expectedId)
    }

    /**
     * Called when the user explicitly taps Pause from notification / lock screen / Bluetooth
     * while an async track transition or error recovery is in progress.
     */
    fun onExternalPauseRequested() {
        listeningTracker.onPaused(elapsedRealtimeMs(), currentActivePlayerPositionOrNull())
        isErrorRecoverySuppressed = true
        clearPendingNetworkRecovery()
        cancelBufferingWatchdog()
        cancelManualSwitch(clearLock = false)
        if (isAwaitingMediaLoad || isRecoveringError) {
            playbackRequestId++
            recoveryDelayJob?.cancel()
            resolveJob?.cancel()
            isAwaitingMediaLoad = false
            isRecoveringError = false
            _state.update { it.copy(isBuffering = false, isPlaying = false) }
            if (!skipInitSideEffects) PlaybackService.clearTransitionProjection(refreshSession = true)
            clearFgsHandoffGuard(refreshNotification = true)
        } else {
            if (!skipInitSideEffects) PlaybackService.clearTransitionProjection(refreshSession = true)
            clearFgsHandoffGuard(refreshNotification = true)
        }
    }

    private fun cancelManualSwitch(clearLock: Boolean = false) {
        manualSwitchToken++
        manualSwitchJob?.cancel()
        manualSwitchJob = null
        if (clearLock) {
            lockedSourceIdForCurrentTrack = null
            activeResolvedTrack = null
        }
    }

    /**
     * Called when Play is requested from lock screen / Bluetooth after playback stopped or errored.
     */
    fun resumeOrReloadCurrent() {
        val ctrl = mediaController
        val resolution = PlaybackRecoveryPolicy.resolveExternalPlayWhenReloadNeeded(
            suppressResumptionFailureFallbackPlay = suppressResumptionFailureFallbackPlay,
            isAwaitingMediaLoad = isAwaitingMediaLoad,
            controllerAlreadyPlayingExpectedMedia = ctrl != null &&
                ctrl.isConnected &&
                ctrl.playWhenReady &&
                ctrl.currentMediaItem?.mediaId == activeExpectedMediaId &&
                !requiresFreshReloadOnPlay,
            currentIndex = _state.value.currentIndex
        )
        if (resolution == ExternalPlayResolution.SUPPRESSED_AFTER_RESUMPTION_FAILURE) {
            suppressResumptionFailureFallbackPlay = false
            return
        }
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        clearPendingNetworkRecovery()
        when (resolution) {
            ExternalPlayResolution.REASSERT_IN_FLIGHT_LOAD -> reassertInFlightLoadProjection()
            ExternalPlayResolution.RELOAD_CURRENT ->
                loadAndPlayIndex(_state.value.currentIndex, resumePositionMs = pendingResumePositionMs)
            else -> Unit
        }
    }

    /**
     * Re-broadcasts the in-flight track as BUFFERING so a repeated external Play during an async
     * load always leaves visible session state (PlaybackService then re-checks foreground).
     */
    private fun reassertInFlightLoadProjection() {
        if (skipInitSideEffects) return
        val snapshot = _state.value
        val track = activeExpectedMediaId?.let { id -> snapshot.queue.firstOrNull { it.id == id } }
            ?: snapshot.currentTrack
            ?: return
        PlaybackService.beginTransitionProjection(track, _progress.value.positionMs)
    }

    @androidx.annotation.OptIn(UnstableApi::class)
    private fun failResumptionFuture(
        future: SettableFuture<MediaSession.MediaItemsWithStartPosition>,
        error: Throwable
    ) {
        if (future.isDone) return
        suppressResumptionFailureFallbackPlay = true
        try {
            future.setException(error)
        } finally {
            suppressResumptionFailureFallbackPlay = false
        }
    }

    /**
     * Real Media3 playback resumption handler for Bluetooth / headset / SystemUI media resumption
     * (including cold-start process relaunch via MediaButtonReceiver).
     */
    @androidx.annotation.OptIn(UnstableApi::class)
    fun requestPlaybackResumption(): ListenableFuture<MediaSession.MediaItemsWithStartPosition> {
        val future = SettableFuture.create<MediaSession.MediaItemsWithStartPosition>()
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        clearPendingNetworkRecovery()
        cancelBufferingWatchdog()
        cancelManualSwitch(clearLock = false)
        recoveryDelayJob?.cancel()
        resolveJob?.cancel()
        coverJob?.cancel()

        val job = scope.launch {
            var activeRequestId: Long? = null
            try {
                if (_state.value.queue.isEmpty()) {
                    val restored = withContext(Dispatchers.IO) {
                        playbackSessionStore.loadSession()
                    }
                    if (restored != null && _state.value.queue.isEmpty()) {
                        val restoredTrack = restored.queue.getOrNull(restored.currentIndex)
                        if (restoredTrack != null) {
                            pendingResumePositionMs = restored.positionMs
                            lastRecoveryStartPositionMs = restored.positionMs
                            lastPersistedQueueSize = restored.queue.size
                            lastPersistedSliceStart = 0
                            lastPersistedSliceCount = restored.queue.size
                            queueNavigator.onQueueReplaced(
                                restored.queue.size,
                                restored.currentIndex,
                                restored.repeatMode
                            )
                            _progress.value = PlaybackProgress(
                                positionMs = restored.positionMs,
                                durationMs = restored.durationMs
                            )
                            _state.value = PlayerState(
                                queue = restored.queue,
                                currentIndex = restored.currentIndex,
                                queueSource = restored.queueSource,
                                isPlaying = false,
                                isBuffering = false,
                                positionMs = restored.positionMs,
                                durationMs = restored.durationMs,
                                repeatMode = restored.repeatMode,
                                activeQualityBadge = restored.activeQualityBadge,
                                activeProviderName = restored.activeProviderName,
                                lyrics = ParsedLyrics(),
                                isLoadingLyrics = true
                            ).withNavCapabilities()
                        }
                    }
                }

                val snapshot = _state.value
                val currentIndex = snapshot.currentIndex
                val track = snapshot.currentTrack
                if (track == null || currentIndex !in snapshot.queue.indices) {
                    failResumptionFuture(future, IllegalStateException("播放队列为空，无法恢复播放"))
                    return@launch
                }

                hasUserInitiatedPlayback = true
                clearPendingNetworkRecovery()
                cancelBufferingWatchdog()
                clearPreloadedNext(removeFromPlayer = true, resetAttemptFlag = true)

                val requestId = ++playbackRequestId
                activeRequestId = requestId
                isAwaitingMediaLoad = true
                isRecoveringError = false
                isErrorRecoverySuppressed = false
                requiresFreshReloadOnPlay = true
                hasEnteredReadyForActiveMedia = false
                activeExpectedMediaId = track.id
                activeStreamSourceId = null
                activeStreamWasUnverifiedFallback = false
                activeResolvedTrackId = null
                activeResolvedPlatformCode = null
                activeResolvedTrack = null
                activeCacheKey = null
                failedSourcePlatformsForCurrentTrack.clear()
                failedSourceTracksForCurrentTrack.clear()
                failedTrackIdsForCurrentTrack.clear()
                runtimeRetryCount = 0
                val lockedSourceId = lockedSourceIdForCurrentTrack
                val strictSourceLock = lockedSourceId != null
                allowAutoSkipForCurrentLoad = !strictSourceLock
                preserveExclusionsForCurrentLoad = false
                val startPos = pendingResumePositionMs.coerceAtLeast(0L)
                lastRecoveryStartPositionMs = startPos
                if (!skipInitSideEffects) PlaybackService.beginTransitionProjection(track, startPos)

                val reuseLyrics = lyricsLoadedForTrackId == track.id
                val targetDuration = _progress.value.durationMs.takeIf { it > 0L }
                    ?: snapshot.durationMs.takeIf { it > 0L }
                    ?: track.durationMs
                _progress.update { it.copy(positionMs = startPos, durationMs = targetDuration) }
                _state.update {
                    it.copy(
                        isPlaying = false,
                        isBuffering = true,
                        positionMs = startPos,
                        durationMs = targetDuration,
                        lyrics = if (reuseLyrics) it.lyrics else ParsedLyrics(),
                        isLoadingLyrics = !reuseLyrics
                    )
                }

                if (!reuseLyrics && lyricJob?.isActive != true) {
                    loadLyricsAsync(track)
                }
                if (!track.coverUrl.isNullOrBlank()) {
                    extractAmbientPaletteAsync(track.coverUrl)
                } else {
                    resolveCoverAsync(currentIndex, track)
                }

                val ensureControllerJob = async { ensureController(emitError = false) }
                val qualityOverride = pendingQualityOverride
                pendingQualityOverride = null
                val preparedResult = resolveTrackToPreparedItemResult(
                    track = track,
                    qualityOverride = qualityOverride,
                    preferredSourceId = lockedSourceId,
                    strictSourceLock = strictSourceLock,
                    excludedSourceIds = emptySet(),
                    excludedTrackIds = emptySet()
                )
                withTimeoutOrNull(2_000L) { ensureControllerJob.await() }

                if (!isActive || requestId != playbackRequestId || activeExpectedMediaId != track.id) {
                    failResumptionFuture(future, CancellationException("恢复播放请求已取消"))
                    return@launch
                }

                val prepared = preparedResult.getOrNull()
                if (prepared != null) {
                    val latestTrack = _state.value.queue.firstOrNull { it.id == track.id } ?: track
                    val mediaUri = prepared.mediaItem.localConfiguration?.uri
                    val finalMediaItem = if (mediaUri != null && latestTrack.coverUrl != track.coverUrl) {
                        buildMediaItem(latestTrack, mediaUri, prepared.cacheKey)
                    } else {
                        prepared.mediaItem
                    }

                    activeExpectedMediaId = latestTrack.id
                    activeStreamSourceId = prepared.sourceId
                    activeStreamWasUnverifiedFallback = prepared.isUnverifiedProbeFallback
                    activeResolvedTrackId = prepared.resolvedTrackId
                    activeResolvedPlatformCode = prepared.resolvedPlatformCode ?: latestTrack.source.code
                    activeResolvedTrack = prepared.resolvedTrack
                    activeCacheKey = prepared.cacheKey
                    requiresFreshReloadOnPlay = false
                    hasEnteredReadyForActiveMedia = false
                    pendingResumePositionMs = startPos

                    maybeLoadSupplementalLyricsForResolvedTrack(latestTrack, prepared.resolvedTrack)

                    mediaController?.takeIf { it.isConnected }?.let { ctrl ->
                        ctrl.repeatMode = if (_state.value.repeatMode == RepeatMode.SINGLE_LOOP) {
                            Player.REPEAT_MODE_ONE
                        } else {
                            Player.REPEAT_MODE_OFF
                        }
                    }

                    _state.update {
                        it.copy(
                            activeQualityBadge = prepared.qualityBadge,
                            activeProviderName = prepared.providerName,
                            activeStreamSourceId = prepared.sourceId,
                            positionMs = startPos
                        )
                    }

                    armFgsHandoffGuard()
                    isAwaitingMediaLoad = false
                    isRecoveringError = false

                    future.set(
                        MediaSession.MediaItemsWithStartPosition(
                            listOf(finalMediaItem),
                            0,
                            startPos
                        )
                    )
                    persistCursorAsync(force = true, livePosOverride = startPos, liveDurOverride = targetDuration)
                    scope.launch(Dispatchers.IO) {
                        libraryRepository.recordPlay(latestTrack)
                    }
                } else {
                    val err = preparedResult.exceptionOrNull()
                    val errorMsg = err?.message ?: "无法恢复播放：《${track.title}》"
                    val isUnsupportedPlatformError = err is UserApiManager.UnsupportedSourcePlatformException
                    val isWeakNetworkError = err is UserApiManager.WeakNetworkResolveException
                    val disableAutoSkipForUnsupportedPlatform =
                        err is UserApiManager.UnsupportedSourcePlatformException && !err.allowCrossPlatformFallback

                    // Fail Media3 resumption future BEFORE handleAllSourcesFailed so Media3's inline
                    // onFailure -> Util.handlePlayButtonAction(forwardingPlayer) runs while
                    // requiresFreshReloadOnPlay/isAwaitingMediaLoad are still active and cannot
                    // collide with an auto-skipped next track.
                    failResumptionFuture(future, IllegalStateException(errorMsg))

                    val liveIdx = _state.value.queue.indexOfFirst { it.id == track.id }
                        .takeIf { it >= 0 } ?: currentIndex
                    handleAllSourcesFailed(
                        failedIndex = liveIdx,
                        failedTrack = track,
                        preserveExclusions = false,
                        allowAutoSkip = allowAutoSkipForCurrentLoad && !disableAutoSkipForUnsupportedPlatform && !strictSourceLock,
                        allowNetworkAutoResume = !disableAutoSkipForUnsupportedPlatform && !strictSourceLock,
                        resumePositionMs = startPos,
                        fallbackErrorMessage = errorMsg,
                        preferFallbackErrorOnStop = isUnsupportedPlatformError || strictSourceLock || isWeakNetworkError,
                        isTransientNetworkFailure = isWeakNetworkError
                    )
                }
            } catch (ce: CancellationException) {
                failResumptionFuture(future, ce)
                throw ce
            } catch (t: Throwable) {
                failResumptionFuture(future, t)
                if (activeRequestId == null || activeRequestId == playbackRequestId) {
                    isAwaitingMediaLoad = false
                    isRecoveringError = false
                    requiresFreshReloadOnPlay = true
                    _state.update { it.copy(isBuffering = false, isPlaying = false) }
                    if (!skipInitSideEffects) PlaybackService.clearTransitionProjection(refreshSession = true)
                    clearFgsHandoffGuard(refreshNotification = true)
                }
            }
        }
        resolveJob = job
        return future
    }

    private suspend fun ensureController(emitError: Boolean = true): MediaController? {
        if (skipInitSideEffects) return null
        mediaController?.let { if (it.isConnected) return it }
        return controllerMutex.withLock {
            mediaController?.let { existing ->
                if (existing.isConnected) return@withLock existing
                mediaController = null
                runCatching { existing.release() }
            }
            val token = SessionToken(context, ComponentName(context, PlaybackService::class.java))
            val internalHints = Bundle().apply {
                putBoolean(PlaybackService.HINT_INTERNAL_CONTROLLER, true)
            }
            val future = MediaController.Builder(context, token)
                .setConnectionHints(internalHints)
                .setListener(object : MediaController.Listener {
                    override fun onDisconnected(controller: MediaController) {
                        if (mediaController === controller) {
                            mediaController = null
                            cancelBufferingWatchdog()
                            val hasInFlightLoad = resolveJob?.isActive == true || recoveryDelayJob?.isActive == true
                            if (!hasInFlightLoad) {
                                isAwaitingMediaLoad = false
                                isRecoveringError = false
                                _state.update { it.copy(isPlaying = false, isBuffering = false) }
                                clearFgsHandoffGuard(refreshNotification = true)
                            } else {
                                _state.update { it.copy(isPlaying = false) }
                            }
                        }
                    }
                })
                .buildAsync()
            try {
                val controller = future.await()
                attachPlayerListener(controller)
                controller.repeatMode = if (_state.value.repeatMode == RepeatMode.SINGLE_LOOP) {
                    Player.REPEAT_MODE_ONE
                } else {
                    Player.REPEAT_MODE_OFF
                }
                mediaController = controller
                if (!isAwaitingMediaLoad &&
                    activeExpectedMediaId != null &&
                    controller.currentMediaItem?.mediaId == activeExpectedMediaId &&
                    (controller.isPlaying || controller.playbackState == Player.STATE_READY)
                ) {
                    val rawDur = controller.duration
                    if (controller.playbackState == Player.STATE_READY &&
                        maybeRecoverFromSuspectedPreviewDuration(controller, rawDur)
                    ) {
                        PlaybackService.refreshAvailableCommands()
                        return@withLock controller
                    }
                    val livePlaying = controller.isPlaying
                    if (livePlaying) {
                        hasEnteredReadyForActiveMedia = true
                        isRecoveringError = false
                        isErrorRecoverySuppressed = false
                        clearPendingNetworkRecovery()
                        cancelBufferingWatchdog()
                    }
                    clearFgsHandoffGuard(refreshNotification = false)
                    val dur = rawDur.takeIf { it > 0L }
                        ?: _progress.value.durationMs.takeIf { it > 0L }
                        ?: _state.value.durationMs
                    _progress.update { it.copy(durationMs = dur) }
                    _state.update {
                        it.copy(
                            isPlaying = livePlaying,
                            isBuffering = false,
                            durationMs = dur
                        )
                    }
                }
                PlaybackService.refreshAvailableCommands()
                controller
            } catch (ce: CancellationException) {
                MediaController.releaseFuture(future)
                throw ce
            } catch (t: Throwable) {
                MediaController.releaseFuture(future)
                if (emitError) {
                    emitMessage("音频服务启动失败：${t.message}")
                }
                null
            }
        }
    }

    private fun attachPlayerListener(controller: MediaController) {
        controller.addListener(object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (isAwaitingMediaLoad || (isRecoveringError && !isPlaying)) {
                    if (!isPlaying) cancelBufferingWatchdog()
                    return
                }
                if (isPlaying && (!controller.isPlaying || controller.playbackState == Player.STATE_IDLE)) {
                    return
                }
                val currentMediaId = controller.currentMediaItem?.mediaId
                val matchesActiveTrack = currentMediaId != null && currentMediaId == activeExpectedMediaId
                if (!matchesActiveTrack && (isPlaying || currentMediaId != null)) return
                if (isPlaying) {
                    isErrorRecoverySuppressed = false
                    requiresFreshReloadOnPlay = false
                    clearPendingNetworkRecovery()
                    cancelBufferingWatchdog()
                    if (matchesActiveTrack) {
                        clearFgsHandoffGuard(refreshNotification = false)
                        if (controller.playbackState == Player.STATE_READY) {
                            hasEnteredReadyForActiveMedia = true
                            isRecoveringError = false
                            autoSkippedTrackIndices.clear()
                        }
                    }
                } else {
                    syncBufferingWatchdog(controller)
                }
                _state.update {
                    it.copy(
                        isPlaying = isPlaying,
                        isBuffering = if (isPlaying) false else (controller.playbackState == Player.STATE_BUFFERING && controller.playWhenReady)
                    )
                }
                if (isPlaying) {
                    anchorActiveListeningSessionIfPlaying(_state.value.currentTrack, controller)
                } else {
                    listeningTracker.onPaused(elapsedRealtimeMs(), currentActivePlayerPositionOrNull())
                    val (pos, _) = resolveLivePositionAndDuration(_state.value)
                    pendingResumePositionMs = pos
                    persistCursorAsync(force = true)
                }
            }

            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                if (!playWhenReady && (
                        reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_BECOMING_NOISY ||
                        reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS ||
                        reason == Player.PLAY_WHEN_READY_CHANGE_REASON_REMOTE
                    )
                ) {
                    cancelManualSwitch(clearLock = false)
                }
                if (!playWhenReady && (
                        reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_BECOMING_NOISY ||
                        reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS ||
                        reason == Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST
                    )
                ) {
                    clearPendingNetworkRecovery()
                }
                if (!playWhenReady) {
                    cancelBufferingWatchdog()
                    if (!isAwaitingMediaLoad &&
                        PlaybackRecoveryPolicy.shouldClearFgsHandoffOnPlayWhenReadyFalse(reason)
                    ) {
                        clearFgsHandoffGuard(refreshNotification = true)
                    }
                }
                if (isAwaitingMediaLoad) return
                if (controller.currentMediaItem?.mediaId != activeExpectedMediaId) return
                val livePlaying = controller.isPlaying
                if (isRecoveringError && !livePlaying) return
                val liveBuffering = controller.playbackState == Player.STATE_BUFFERING && controller.playWhenReady && !livePlaying
                if (livePlaying) {
                    isErrorRecoverySuppressed = false
                    requiresFreshReloadOnPlay = false
                    hasEnteredReadyForActiveMedia = true
                    isRecoveringError = false
                    autoSkippedTrackIndices.clear()
                    clearPendingNetworkRecovery()
                    cancelBufferingWatchdog()
                    clearFgsHandoffGuard(refreshNotification = false)
                } else if (controller.playbackState == Player.STATE_BUFFERING && playWhenReady) {
                    clearFgsHandoffGuard(refreshNotification = false)
                }
                _state.update {
                    if (it.isPlaying == livePlaying && it.isBuffering == liveBuffering) {
                        it
                    } else {
                        it.copy(isPlaying = livePlaying, isBuffering = liveBuffering)
                    }
                }
                if (!livePlaying) {
                    syncBufferingWatchdog(controller)
                }
            }

            override fun onPlaybackSuppressionReasonChanged(playbackSuppressionReason: Int) {
                if (playbackSuppressionReason != Player.PLAYBACK_SUPPRESSION_REASON_NONE) {
                    cancelBufferingWatchdog()
                } else {
                    syncBufferingWatchdog(controller)
                }
            }

            override fun onEvents(player: Player, events: Player.Events) {
                if (isAwaitingMediaLoad) return
                if (!events.containsAny(
                        Player.EVENT_IS_PLAYING_CHANGED,
                        Player.EVENT_PLAYBACK_STATE_CHANGED,
                        Player.EVENT_PLAY_WHEN_READY_CHANGED,
                        Player.EVENT_PLAYBACK_SUPPRESSION_REASON_CHANGED
                    )
                ) return
                if (controller.currentMediaItem?.mediaId != activeExpectedMediaId) return
                val livePlaying = controller.isPlaying
                if (isRecoveringError && !livePlaying) return
                val liveBuffering = controller.playbackState == Player.STATE_BUFFERING && controller.playWhenReady && !livePlaying
                if (livePlaying) {
                    isErrorRecoverySuppressed = false
                    requiresFreshReloadOnPlay = false
                    clearPendingNetworkRecovery()
                    cancelBufferingWatchdog()
                    clearFgsHandoffGuard(refreshNotification = false)
                    if (controller.playbackState == Player.STATE_READY) {
                        hasEnteredReadyForActiveMedia = true
                        isRecoveringError = false
                        autoSkippedTrackIndices.clear()
                    }
                } else if (controller.playbackState == Player.STATE_READY ||
                    (controller.playbackState == Player.STATE_BUFFERING && controller.playWhenReady)
                ) {
                    clearFgsHandoffGuard(refreshNotification = false)
                }
                _state.update {
                    if (it.isPlaying == livePlaying && it.isBuffering == liveBuffering) {
                        it
                    } else {
                        it.copy(isPlaying = livePlaying, isBuffering = liveBuffering)
                    }
                }
                if (!livePlaying) {
                    syncBufferingWatchdog(controller)
                }
            }

            override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
                if (isAwaitingMediaLoad) return
                if (handlePreloadedSeekMediaItemTransition(controller, mediaItem, reason)) {
                    return
                }
                val next = preloadedNext
                if (next != null &&
                    reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO &&
                    mediaItem != null &&
                    mediaItem.mediaId == next.track.id
                ) {
                    Log.d(TAG, "Gapless auto-transition to ${next.track.title}")
                    promotePreloadedNextTrack(controller, next)
                    return
                }
                // Guard against IPC race: ExoPlayer auto-transitioned just before clearPreloadedNext() cleared preloadedNext
                if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO &&
                    mediaItem != null &&
                    mediaItem.mediaId != activeExpectedMediaId
                ) {
                    val st = _state.value
                    preloadJob?.cancel()
                    preloadJob = null
                    preloadedNext = null
                    preloadAttemptedForTrackId = null
                    if (st.repeatMode == RepeatMode.SEQUENTIAL && st.currentIndex == st.queue.lastIndex) {
                        stopAtQueueEnd("顺序播放已结束")
                        return
                    }
                    val matchedIdx = st.queue.indexOfFirst { it.id == mediaItem.mediaId }
                    if (matchedIdx >= 0 && st.repeatMode != RepeatMode.SINGLE_LOOP) {
                        val matchedTrack = st.queue[matchedIdx]
                        if (controller.mediaItemCount > 1 && controller.currentMediaItemIndex > 0) {
                            runCatching { controller.removeMediaItems(0, controller.currentMediaItemIndex) }
                        }
                        flushListeningSessionAsync(finalPositionMs = resolvedActiveTrackDurationOrLastPos())
                        cancelManualSwitch(clearLock = true)
                        activeExpectedMediaId = matchedTrack.id
                        isRecoveringError = false
                        isErrorRecoverySuppressed = false
                        requiresFreshReloadOnPlay = false
                        clearPendingNetworkRecovery()
                        cancelBufferingWatchdog()
                        activeStreamSourceId = null
                        activeStreamWasUnverifiedFallback = false
                        activeResolvedTrackId = null
                        activeResolvedPlatformCode = null
                        activeCacheKey = null
                        pendingResumePositionMs = 0L
                        pendingQualityOverride = null
                        lastRecoveryStartPositionMs = 0L
                        runtimeRetryCount = 0
                        allowAutoSkipForCurrentLoad = true
                        preserveExclusionsForCurrentLoad = false
                        autoSkippedTrackIndices.clear()
                        failedSourcePlatformsForCurrentTrack.clear()
                        failedSourceTracksForCurrentTrack.clear()
                        failedTrackIdsForCurrentTrack.clear()
                        queueNavigator.onPromotedPreloadedNext(st.queue.size, matchedIdx, st.repeatMode)
                        val curPos = controller.currentPosition.coerceAtLeast(0L)
                        val livePlaying = controller.isPlaying
                        val liveBuffering = controller.playbackState == Player.STATE_BUFFERING && controller.playWhenReady && !livePlaying
                        _progress.update { it.copy(positionMs = curPos, durationMs = matchedTrack.durationMs) }
                        _state.update {
                            it.copy(
                                currentIndex = matchedIdx,
                                isPlaying = livePlaying,
                                isBuffering = liveBuffering,
                                positionMs = curPos,
                                durationMs = matchedTrack.durationMs,
                                activeQualityBadge = matchedTrack.bestQualityBadge,
                                activeProviderName = null,
                                activeStreamSourceId = null,
                                lyrics = ParsedLyrics(),
                                isLoadingLyrics = true
                            ).withNavCapabilities()
                        }
                        anchorActiveListeningSessionIfPlaying(matchedTrack, controller, positionMs = curPos)
                        val rawDur = controller.duration
                        if (rawDur > 0L && maybeRecoverFromSuspectedPreviewDuration(controller, rawDur)) {
                            if (_state.value.currentTrack?.id == matchedTrack.id) {
                                loadLyricsAsync(matchedTrack)
                                if (!matchedTrack.coverUrl.isNullOrBlank()) {
                                    extractAmbientPaletteAsync(matchedTrack.coverUrl)
                                } else {
                                    resolveCoverAsync(matchedIdx, matchedTrack)
                                }
                                persistCursorAsync(force = true, livePosOverride = 0L, liveDurOverride = matchedTrack.durationMs)
                            }
                            return
                        }
                        hasEnteredReadyForActiveMedia = true
                        clearFgsHandoffGuard(refreshNotification = false)
                        val dur = rawDur.takeIf { it > 0L } ?: matchedTrack.durationMs
                        if (dur != matchedTrack.durationMs) {
                            _progress.update { it.copy(durationMs = dur) }
                            _state.update { it.copy(durationMs = dur) }
                        }
                        loadLyricsAsync(matchedTrack)
                        if (!matchedTrack.coverUrl.isNullOrBlank()) {
                            extractAmbientPaletteAsync(matchedTrack.coverUrl)
                        } else {
                            resolveCoverAsync(matchedIdx, matchedTrack)
                        }
                        persistCursorAsync(force = true)
                        syncBufferingWatchdog(controller)
                        scope.launch(Dispatchers.IO) {
                            libraryRepository.recordPlay(matchedTrack)
                        }
                    } else if (st.currentIndex in st.queue.indices) {
                        loadAndPlayIndex(st.currentIndex)
                    }
                }
            }

            override fun onPlaybackStateChanged(playbackState: Int) {
                if (isAwaitingMediaLoad) return
                val currentMediaId = controller.currentMediaItem?.mediaId
                val matchesActiveTrack = currentMediaId != null && currentMediaId == activeExpectedMediaId

                when (playbackState) {
                    Player.STATE_BUFFERING -> {
                        if (matchesActiveTrack) {
                            val livePlaying = controller.isPlaying
                            if (controller.playWhenReady) {
                                clearFgsHandoffGuard(refreshNotification = false)
                            }
                            _state.update {
                                it.copy(
                                    isBuffering = controller.playWhenReady && !livePlaying,
                                    isPlaying = livePlaying
                                )
                            }
                            syncBufferingWatchdog(controller)
                        }
                    }
                    Player.STATE_READY -> {
                        cancelBufferingWatchdog()
                        if (matchesActiveTrack) {
                            val rawDur = controller.duration
                            if (maybeRecoverFromSuspectedPreviewDuration(controller, rawDur)) {
                                return
                            }
                            clearFgsHandoffGuard(refreshNotification = false)
                            hasEnteredReadyForActiveMedia = true
                            isRecoveringError = false
                            val livePlaying = controller.isPlaying
                            if (livePlaying) {
                                isErrorRecoverySuppressed = false
                                autoSkippedTrackIndices.clear()
                                clearPendingNetworkRecovery()
                            }
                            val dur = rawDur.takeIf { it > 0L }
                                ?: _progress.value.durationMs.takeIf { it > 0L }
                                ?: _state.value.durationMs
                            _progress.update { it.copy(durationMs = dur) }
                            _state.update {
                                it.copy(
                                    isPlaying = livePlaying,
                                    isBuffering = false,
                                    durationMs = dur
                                )
                            }
                        }
                    }
                    Player.STATE_ENDED -> {
                        cancelBufferingWatchdog()
                        // Only auto-advance if this exact track truly played after reaching STATE_READY
                        if (matchesActiveTrack && hasEnteredReadyForActiveMedia) {
                            val livePos = controller.currentPosition.coerceAtLeast(0L)
                            val endedPos = if (livePos > 0L) livePos else _progress.value.positionMs.coerceAtLeast(0L)
                            if (maybeRecoverFromPrematureTruncatedEof(controller, endedPos)) {
                                return
                            }
                            _state.update { it.copy(isBuffering = false, isPlaying = false) }
                            hasEnteredReadyForActiveMedia = false
                            handleTrackEnded()
                        } else {
                            _state.update { it.copy(isBuffering = false, isPlaying = false) }
                            if (matchesActiveTrack && controller.playWhenReady) {
                                requiresFreshReloadOnPlay = true
                                controller.pause()
                                clearFgsHandoffGuard(refreshNotification = true)
                            }
                        }
                    }
                    Player.STATE_IDLE -> {
                        cancelBufferingWatchdog()
                        if (!isRecoveringError) {
                            _state.update { it.copy(isBuffering = false, isPlaying = false) }
                        }
                    }
                }
            }

            override fun onPositionDiscontinuity(
                oldPosition: Player.PositionInfo,
                newPosition: Player.PositionInfo,
                reason: Int
            ) {
                if (isAwaitingMediaLoad) return
                when (reason) {
                    Player.DISCONTINUITY_REASON_SEEK,
                    Player.DISCONTINUITY_REASON_SEEK_ADJUSTMENT -> {
                        if (controller.currentMediaItem?.mediaId == activeExpectedMediaId) {
                            val clamped = newPosition.positionMs.coerceAtLeast(0L)
                            if (oldPosition.mediaItem?.mediaId == activeExpectedMediaId &&
                                newPosition.mediaItem?.mediaId == activeExpectedMediaId
                            ) {
                                listeningTracker.onSeeked(
                                    oldPositionMs = oldPosition.positionMs,
                                    newPositionMs = clamped,
                                    nowMonotonicMs = elapsedRealtimeMs()
                                )
                            }
                            pendingResumePositionMs = clamped
                            val dur = _progress.value.durationMs.takeIf { it > 0L } ?: _state.value.durationMs
                            _progress.update { it.copy(positionMs = clamped) }
                            _state.update { it.copy(positionMs = clamped) }
                            persistCursorAsync(force = true, livePosOverride = clamped, liveDurOverride = dur)
                        }
                    }
                    Player.DISCONTINUITY_REASON_AUTO_TRANSITION -> {
                        if (_state.value.repeatMode == RepeatMode.SINGLE_LOOP &&
                            oldPosition.mediaItem?.mediaId == activeExpectedMediaId &&
                            newPosition.mediaItem?.mediaId == activeExpectedMediaId
                        ) {
                            val rawOldPos = oldPosition.positionMs.coerceAtLeast(0L)
                            val endedPos = if (rawOldPos > 0L) rawOldPos else _progress.value.positionMs.coerceAtLeast(0L)
                            if (maybeRecoverFromPrematureTruncatedEof(controller, endedPos)) {
                                return
                            }
                            flushListeningSessionAsync(
                                finalPositionMs = endedPos.takeIf { it > 0L } ?: resolvedActiveTrackDurationOrLastPos()
                            )
                            anchorActiveListeningSessionIfPlaying(
                                track = _state.value.currentTrack,
                                controller = controller,
                                positionMs = newPosition.positionMs.coerceAtLeast(0L)
                            )
                        }
                        lastRecoveryStartPositionMs = 0L
                        pendingResumePositionMs = 0L
                    }
                }
            }

            override fun onPlayerError(error: PlaybackException) {
                cancelBufferingWatchdog()
                if (isAwaitingMediaLoad) return
                if (isErrorRecoverySuppressed || (!controller.playWhenReady && !isRecoveringError)) {
                    hasEnteredReadyForActiveMedia = false
                    isRecoveringError = false
                    requiresFreshReloadOnPlay = true
                    _state.update { it.copy(isBuffering = false, isPlaying = false) }
                    clearFgsHandoffGuard(refreshNotification = true)
                    return
                }
                val errorKind = PlaybackRecoveryPolicy.classifyPlaybackException(error)
                triggerRuntimeRecovery(
                    controller = controller,
                    errorKind = errorKind,
                    errorSummary = "${error.errorCodeName}: ${error.message.orEmpty()}",
                    allowPreloadedNextFastRescue = true
                )
            }
        })
    }

    private fun triggerRuntimeRecovery(
        controller: MediaController,
        errorKind: PlaybackErrorKind,
        errorSummary: String,
        allowPreloadedNextFastRescue: Boolean = false,
        overrideResumePositionMs: Long? = null
    ) {
        cancelBufferingWatchdog()
        val wasReady = hasEnteredReadyForActiveMedia
        val hadPreloadedNext = preloadedNext != null
        hasEnteredReadyForActiveMedia = false
        val curTrack = _state.value.currentTrack
        val livePos = controller.currentPosition.coerceAtLeast(0L)
        val resumePos = overrideResumePositionMs?.coerceAtLeast(0L)
            ?: maxOf(livePos, _progress.value.positionMs, pendingResumePositionMs)
        pendingResumePositionMs = resumePos

        Log.w(
            TAG,
            "Playback recovery ($errorSummary, kind=$errorKind) on ${curTrack?.title} at ${resumePos}ms"
        )

        // If Track A was already playing cleanly and a preloaded Track B failed in background,
        // strip Track B (without resetting preloadAttemptedForTrackId) and resume Track A cleanly.
        if (allowPreloadedNextFastRescue &&
            curTrack != null &&
            !curTrack.isLocal &&
            hadPreloadedNext &&
            wasReady &&
            controller.currentMediaItem?.mediaId == activeExpectedMediaId &&
            runtimeRetryCount < PlaybackRecoveryPolicy.MAX_RUNTIME_RETRIES
        ) {
            runtimeRetryCount++
            isRecoveringError = true
            isErrorRecoverySuppressed = false
            clearPreloadedNext(removeFromPlayer = true, resetAttemptFlag = false)
            val preferredSource = lockedSourceIdForCurrentTrack ?: activeStreamSourceId
            lastRecoveryStartPositionMs = resumePos
            _progress.update { it.copy(positionMs = resumePos) }
            _state.update { it.copy(isBuffering = true, isPlaying = false, positionMs = resumePos) }

            recoveryDelayJob?.cancel()
            resolveJob?.cancel()
            recoveryDelayJob = scope.launch {
                delay(200L)
                val liveIdx = _state.value.queue.indexOfFirst { it.id == curTrack.id }
                if (!isActive || liveIdx < 0 || _state.value.currentTrack?.id != curTrack.id) return@launch
                loadAndPlayIndex(
                    index = liveIdx,
                    preferredSourceId = preferredSource,
                    isRuntimeFallbackRetry = true,
                    resumePositionMs = pendingResumePositionMs
                )
            }
            return
        }

        if (curTrack != null && !curTrack.isLocal && runtimeRetryCount < PlaybackRecoveryPolicy.MAX_RUNTIME_RETRIES) {
            val attempt = runtimeRetryCount
            runtimeRetryCount++
            val effectiveErrorKind = if (!wasReady && activeStreamWasUnverifiedFallback) {
                PlaybackErrorKind.STREAM_OR_SOURCE_BROKEN
            } else {
                errorKind
            }
            val plan = PlaybackRecoveryPolicy.decideRecovery(
                kind = effectiveErrorKind,
                retryAttemptIndex = attempt,
                primaryTrackId = curTrack.id,
                resolvedTrackId = activeResolvedTrackId,
                wasReady = wasReady
            )
            isRecoveringError = true
            isErrorRecoverySuppressed = false
            clearPreloadedNext(removeFromPlayer = true, resetAttemptFlag = false)

            val keyToEvict = if (plan.evictStreamCache) activeCacheKey else null
            if (plan.evictStreamCache) {
                // Mark awaiting BEFORE controller.stop() so FGS stays alive and stale callbacks
                // (e.g. SINGLE_LOOP wrap or queued playing events) cannot reset recovery state.
                isAwaitingMediaLoad = true
                // Release ExoPlayer's SimpleCache span lock before evicting the corrupted cache entry
                runCatching { controller.stop() }
            } else if (!allowPreloadedNextFastRescue) {
                // Watchdog-triggered stall: silence stuck player during backoff while preserving FGS
                if (!skipInitSideEffects) PlaybackService.silenceForTransition()
            }
            if (plan.excludeCurrentSource) {
                activeStreamSourceId?.let { sid ->
                    val plat = activeResolvedPlatformCode ?: curTrack.source.code
                    failedSourcePlatformsForCurrentTrack.add(UserApiManager.sourcePlatformKey(sid, plat))
                    val rtid = activeResolvedTrackId ?: curTrack.id
                    failedSourceTracksForCurrentTrack.add(UserApiManager.sourceTrackKey(sid, rtid))
                }
            }
            if (plan.excludeResolvedTrack) {
                activeResolvedTrackId?.let { failedTrackIdsForCurrentTrack.add(it) }
            }

            val lockedId = lockedSourceIdForCurrentTrack
            val lockedLabel = lockedId?.let { id ->
                userApiManager.sources.value.firstOrNull { it.id == id }?.name
            } ?: "指定音源"
            val preferredSource = lockedId ?: if (plan.preferSameSourceFirst) activeStreamSourceId else null
            val targetPos = if (plan.preservePosition) resumePos else 0L
            lastRecoveryStartPositionMs = targetPos

            _progress.update { it.copy(positionMs = targetPos) }
            _state.update { it.copy(isBuffering = true, isPlaying = false, positionMs = targetPos) }
            when (plan.kind) {
                PlaybackErrorKind.TRANSIENT_NETWORK ->
                    emitMessage(if (errorSummary == "音频缓冲超时") "音频缓冲超时，正在自动恢复播放…" else "网络波动，正在自动恢复播放…")
                PlaybackErrorKind.EXPIRED_OR_DENIED_URL ->
                    emitMessage(
                        when {
                            !plan.excludeCurrentSource -> "音频链接已刷新，正在无缝续播…"
                            lockedId != null -> "「$lockedLabel」音频链接异常，正在重新尝试…"
                            else -> "当前音源不可用，正在自动换源播放…"
                        }
                    )
                PlaybackErrorKind.STREAM_OR_SOURCE_BROKEN ->
                    emitMessage(
                        when {
                            lockedId != null -> "「$lockedLabel」音频流异常，正在重新尝试…"
                            errorSummary == "音频流提前中断" -> "音频流提前中断，正在自动切换备用音源续播…"
                            else -> "音频流异常，正在自动切换备用音源续播…"
                        }
                    )
            }

            recoveryDelayJob?.cancel()
            resolveJob?.cancel()
            recoveryDelayJob = scope.launch {
                if (!keyToEvict.isNullOrBlank()) {
                    withContext(Dispatchers.IO) {
                        mediaCacheManager.removeCacheKey(keyToEvict)
                    }
                }
                delay(plan.backoffMs)
                if (plan.kind == PlaybackErrorKind.TRANSIENT_NETWORK && !networkAdvisor.isNetworkConnected()) {
                    // Wait up to 8s for Wi-Fi <-> 5G handoff to settle before resolving
                    repeat(16) {
                        if (networkAdvisor.isNetworkConnected()) return@repeat
                        delay(500L)
                    }
                }
                val liveIdx = _state.value.queue.indexOfFirst { it.id == curTrack.id }
                if (!isActive || liveIdx < 0 || _state.value.currentTrack?.id != curTrack.id) {
                    if (isActive) {
                        isAwaitingMediaLoad = false
                        isRecoveringError = false
                        _state.update { it.copy(isBuffering = false, isPlaying = false) }
                        if (!skipInitSideEffects) PlaybackService.clearTransitionProjection(refreshSession = true)
                        clearFgsHandoffGuard(refreshNotification = true)
                    }
                    return@launch
                }
                val effectiveResumePos = if (plan.preservePosition) pendingResumePositionMs else 0L
                loadAndPlayIndex(
                    index = liveIdx,
                    preferredSourceId = preferredSource,
                    isRuntimeFallbackRetry = true,
                    resumePositionMs = effectiveResumePos
                )
            }
        } else {
            val lockedId = lockedSourceIdForCurrentTrack
            val lockedLabel = lockedId?.let { id ->
                userApiManager.sources.value.firstOrNull { it.id == id }?.name
            } ?: "指定音源"
            val liveIdx = _state.value.queue.indexOfFirst { it.id == curTrack?.id }
            val terminalMsg = when {
                lockedId != null && curTrack != null ->
                    "「$lockedLabel」无法播放《${curTrack.title}》，可点自动换源重试"
                errorKind == PlaybackErrorKind.TRANSIENT_NETWORK && !networkAdvisor.isNetworkConnected() ->
                    "网络波动导致播放中断，恢复网络后点击播放可从原位置继续"
                else ->
                    "当前曲目播放失败，可尝试切换音质或手动下一首"
            }
            if (curTrack != null && liveIdx >= 0) {
                handleAllSourcesFailed(
                    failedIndex = liveIdx,
                    failedTrack = curTrack,
                    preserveExclusions = preserveExclusionsForCurrentLoad,
                    allowAutoSkip = allowAutoSkipForCurrentLoad && lockedId == null,
                    allowNetworkAutoResume = lockedId == null,
                    resumePositionMs = resumePos,
                    fallbackErrorMessage = terminalMsg,
                    preferFallbackErrorOnStop = lockedId != null
                )
            } else {
                autoSkippedTrackIndices.clear()
                isRecoveringError = false
                isAwaitingMediaLoad = false
                isErrorRecoverySuppressed = true
                requiresFreshReloadOnPlay = true
                runCatching { controller.stop() }
                _progress.update { it.copy(positionMs = resumePos) }
                _state.update { it.copy(isBuffering = false, isPlaying = false, positionMs = resumePos) }
                if (!skipInitSideEffects) PlaybackService.clearTransitionProjection(refreshSession = true)
                clearFgsHandoffGuard(refreshNotification = true)
                emitMessage(terminalMsg)
            }
        }
    }

    /**
     * Mid-song truncated EOF defense: catches remote streams that silently hit EOF far before
     * track completion (without raising an ExoPlayer IO error), evicts any partial cache entry,
     * excludes the broken source, and seamlessly resumes from [endedPositionMs] on a backup source.
     */
    private fun maybeRecoverFromPrematureTruncatedEof(
        controller: MediaController,
        endedPositionMs: Long
    ): Boolean {
        if (isAwaitingMediaLoad ||
            isRecoveringError ||
            isErrorRecoverySuppressed ||
            !controller.playWhenReady
        ) {
            return false
        }
        val curTrack = _state.value.currentTrack ?: return false
        if (curTrack.id != activeExpectedMediaId) {
            return false
        }
        val isLocalOrOffline = curTrack.isLocal || isActiveMediaOfflineCached(controller)
        val playerDur = controller.duration.coerceAtLeast(0L)
        if (!PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = curTrack.durationMs,
                playerDurationMs = playerDur,
                endedPositionMs = endedPositionMs,
                isLocalOrOfflineTrack = isLocalOrOffline
            )
        ) {
            return false
        }
        val clampedEndedPos = endedPositionMs.coerceAtLeast(0L)
        pendingResumePositionMs = clampedEndedPos
        _progress.update { it.copy(positionMs = clampedEndedPos) }
        triggerRuntimeRecovery(
            controller = controller,
            errorKind = PlaybackErrorKind.STREAM_OR_SOURCE_BROKEN,
            errorSummary = "音频流提前中断",
            allowPreloadedNextFastRescue = false,
            overrideResumePositionMs = clampedEndedPos
        )
        return true
    }

    /**
     * Layer 2 runtime safety net: catches VIP trial clips (e.g. 30s NetEase previews) or
     * truncated audio streams that slipped past HTTP probe headers, evicts the corrupted cache
     * entry (or self-heals opaque app-downloaded offline preview files when online), excludes
     * the offending source, and automatically retries a full backup source.
     */
    private fun maybeRecoverFromSuspectedPreviewDuration(
        controller: MediaController,
        rawPlayerDurationMs: Long
    ): Boolean {
        if (rawPlayerDurationMs <= 0L || isAwaitingMediaLoad || isRecoveringError || isErrorRecoverySuppressed) {
            return false
        }
        if (controller.currentMediaItem?.mediaId != activeExpectedMediaId) {
            return false
        }
        val curTrack = _state.value.currentTrack ?: return false
        if (curTrack.id != activeExpectedMediaId) {
            return false
        }
        if (curTrack.isLocal) {
            return false
        }
        val isAppOfflineFile = isActiveMediaOfflineCached(controller)
        if (!PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs = curTrack.durationMs,
                actualDurationMs = rawPlayerDurationMs,
                isLocalOrOfflineTrack = false
            )
        ) {
            return false
        }

        if (isAppOfflineFile) {
            if (!networkAdvisor.isNetworkConnected() || !userApiManager.hasReadySource()) {
                return false
            }
            val previewSec = (rawPlayerDurationMs / 1_000L).coerceAtLeast(1L)
            val offlineFilePath = controller.currentMediaItem?.localConfiguration?.uri
                ?.takeIf { it.scheme.equals("file", ignoreCase = true) }
                ?.path
                ?: curTrack.cachedFilePath
            Log.w(
                TAG,
                "Suspected preview offline file for ${curTrack.title}: " +
                    "actual=${rawPlayerDurationMs}ms vs expected=${curTrack.durationMs}ms; self-healing"
            )
            cancelBufferingWatchdog()
            clearPreloadedNext(removeFromPlayer = true, resetAttemptFlag = false)
            hasEnteredReadyForActiveMedia = false
            isAwaitingMediaLoad = true
            isRecoveringError = true
            isErrorRecoverySuppressed = false
            runCatching { controller.stop() }

            pendingResumePositionMs = 0L
            lastRecoveryStartPositionMs = 0L
            _progress.update { it.copy(positionMs = 0L, durationMs = curTrack.durationMs) }
            _state.update {
                it.copy(
                    isPlaying = false,
                    isBuffering = true,
                    positionMs = 0L,
                    durationMs = curTrack.durationMs
                )
            }
            emitMessage("检测到离线文件为试听片段（${previewSec}s），正在清理并切换在线完整音源…")

            recoveryDelayJob?.cancel()
            resolveJob?.cancel()
            recoveryDelayJob = scope.launch {
                withContext(Dispatchers.IO + NonCancellable) {
                    downloadManager.deleteDownload(curTrack.id)
                    if (!offlineFilePath.isNullOrBlank()) {
                        runCatching { File(offlineFilePath).delete() }
                    }
                }
                delay(150L)
                if (!isActive) return@launch
                val liveIdx = _state.value.queue.indexOfFirst { it.id == curTrack.id }
                if (liveIdx < 0 || _state.value.currentTrack?.id != curTrack.id) {
                    isAwaitingMediaLoad = false
                    isRecoveringError = false
                    _state.update { it.copy(isBuffering = false, isPlaying = false) }
                    if (!skipInitSideEffects) PlaybackService.clearTransitionProjection(refreshSession = true)
                    clearFgsHandoffGuard(refreshNotification = true)
                    return@launch
                }
                loadAndPlayIndex(
                    index = liveIdx,
                    preferredSourceId = lockedSourceIdForCurrentTrack,
                    isRuntimeFallbackRetry = false,
                    resumePositionMs = 0L,
                    bypassOfflineCache = true
                )
            }
            return true
        }

        Log.w(
            TAG,
            "Suspected preview/truncated stream for ${curTrack.title}: " +
                "actual=${rawPlayerDurationMs}ms vs expected=${curTrack.durationMs}ms " +
                "(source=${activeStreamSourceId ?: "unknown"}, retries=$runtimeRetryCount)"
        )

        cancelBufferingWatchdog()
        clearPreloadedNext(removeFromPlayer = true, resetAttemptFlag = false)
        hasEnteredReadyForActiveMedia = false
        val keyToEvict = activeCacheKey
        val canRetryAnotherSource = runtimeRetryCount < PlaybackRecoveryPolicy.MAX_RUNTIME_RETRIES &&
            (!activeStreamSourceId.isNullOrBlank() || runtimeRetryCount == 0)

        val lockedId = lockedSourceIdForCurrentTrack
        val lockedLabel = lockedId?.let { id ->
            userApiManager.sources.value.firstOrNull { it.id == id }?.name
        } ?: "指定音源"
        if (canRetryAnotherSource) {
            runtimeRetryCount++
            // Mark awaiting/recovering BEFORE controller.stop() so PlaybackService keeps FGS alive
            // continuously and queued stale listener callbacks from the preview cannot flip state.
            isAwaitingMediaLoad = true
            isRecoveringError = true
            isErrorRecoverySuppressed = false
            runCatching { controller.stop() }

            activeStreamSourceId?.let { sid ->
                val plat = activeResolvedPlatformCode ?: curTrack.source.code
                failedSourcePlatformsForCurrentTrack.add(UserApiManager.sourcePlatformKey(sid, plat))
                val rtid = activeResolvedTrackId ?: curTrack.id
                failedSourceTracksForCurrentTrack.add(UserApiManager.sourceTrackKey(sid, rtid))
            }
            if (!activeResolvedTrackId.isNullOrBlank() && activeResolvedTrackId != curTrack.id) {
                failedTrackIdsForCurrentTrack.add(activeResolvedTrackId!!)
            }

            pendingResumePositionMs = 0L
            lastRecoveryStartPositionMs = 0L
            _progress.update { it.copy(positionMs = 0L, durationMs = curTrack.durationMs) }
            _state.update {
                it.copy(
                    isPlaying = false,
                    isBuffering = true,
                    positionMs = 0L,
                    durationMs = curTrack.durationMs
                )
            }
            val previewSec = (rawPlayerDurationMs / 1_000L).coerceAtLeast(1L)
            emitMessage(
                if (lockedId != null) {
                    "检测到试听片段（${previewSec}s），正在尝试「$lockedLabel」其他可用版本…"
                } else {
                    "检测到试听片段（${previewSec}s），正在自动切换完整音源…"
                }
            )

            recoveryDelayJob?.cancel()
            resolveJob?.cancel()
            recoveryDelayJob = scope.launch {
                if (!keyToEvict.isNullOrBlank()) {
                    withContext(Dispatchers.IO) {
                        mediaCacheManager.removeCacheKey(keyToEvict)
                    }
                }
                delay(150L)
                if (!isActive) return@launch
                val liveIdx = _state.value.queue.indexOfFirst { it.id == curTrack.id }
                if (liveIdx < 0 || _state.value.currentTrack?.id != curTrack.id) {
                    isAwaitingMediaLoad = false
                    isRecoveringError = false
                    _state.update { it.copy(isBuffering = false, isPlaying = false) }
                    if (!skipInitSideEffects) PlaybackService.clearTransitionProjection(refreshSession = true)
                    clearFgsHandoffGuard(refreshNotification = true)
                    return@launch
                }
                loadAndPlayIndex(
                    index = liveIdx,
                    preferredSourceId = lockedSourceIdForCurrentTrack,
                    isRuntimeFallbackRetry = true,
                    resumePositionMs = 0L
                )
            }
            return true
        } else {
            // Keep FGS intact while controller.stop() dispatches in case handleAllSourcesFailed auto-skips;
            // terminal Stop or missing track clears FGS immediately below.
            isRecoveringError = true
            runCatching { controller.stop() }
            if (!keyToEvict.isNullOrBlank()) {
                scope.launch(Dispatchers.IO) {
                    mediaCacheManager.removeCacheKey(keyToEvict)
                }
            }
            pendingResumePositionMs = 0L
            lastRecoveryStartPositionMs = 0L
            _progress.update { it.copy(positionMs = 0L, durationMs = curTrack.durationMs) }
            _state.update { it.copy(positionMs = 0L, durationMs = curTrack.durationMs) }

            val liveIdx = _state.value.queue.indexOfFirst { it.id == curTrack.id }
            val exhaustedMsg = if (lockedId != null) {
                "「$lockedLabel」无法播放《${curTrack.title}》，可点自动换源重试"
            } else {
                "《${curTrack.title}》仅获取到试听片段，暂无完整音源"
            }
            if (liveIdx >= 0) {
                handleAllSourcesFailed(
                    failedIndex = liveIdx,
                    failedTrack = curTrack,
                    preserveExclusions = preserveExclusionsForCurrentLoad,
                    allowAutoSkip = allowAutoSkipForCurrentLoad && lockedId == null,
                    allowNetworkAutoResume = false,
                    resumePositionMs = 0L,
                    fallbackErrorMessage = exhaustedMsg,
                    preferFallbackErrorOnStop = true
                )
            } else {
                autoSkippedTrackIndices.clear()
                isRecoveringError = false
                isAwaitingMediaLoad = false
                isErrorRecoverySuppressed = true
                requiresFreshReloadOnPlay = true
                _progress.update { it.copy(positionMs = 0L, durationMs = curTrack.durationMs) }
                _state.update {
                    it.copy(
                        isBuffering = false,
                        isPlaying = false,
                        positionMs = 0L,
                        durationMs = curTrack.durationMs
                    )
                }
                if (!skipInitSideEffects) PlaybackService.clearTransitionProjection(refreshSession = true)
                clearFgsHandoffGuard(refreshNotification = true)
                emitMessage(exhaustedMsg)
            }
            return true
        }
    }

    /**
     * Completes state synchronization when a preloaded zero-latency seek settles on the target
     * track. Crucial when ExoPlayer transitions directly from pre-buffered Song A (STATE_READY,
     * isPlaying=true) to pre-buffered Song B (still STATE_READY, isPlaying=true), in which case
     * ExoPlayer does NOT re-emit onPlaybackStateChanged / onIsPlayingChanged.
     */
    internal fun handlePreloadedSeekMediaItemTransition(
        player: Player,
        mediaItem: MediaItem?,
        reason: Int
    ): Boolean {
        if (isAwaitingMediaLoad) return false
        if (reason != Player.MEDIA_ITEM_TRANSITION_REASON_SEEK ||
            mediaItem == null ||
            mediaItem.mediaId != activeExpectedMediaId
        ) {
            return false
        }
        if (player.mediaItemCount > 1 && player.currentMediaItemIndex > 0) {
            runCatching { player.removeMediaItems(0, player.currentMediaItemIndex) }
        }
        val rawDur = player.duration
        if (player is MediaController &&
            rawDur > 0L &&
            maybeRecoverFromSuspectedPreviewDuration(player, rawDur)
        ) {
            return true
        }
        val livePlaying = player.isPlaying
        val liveState = player.playbackState
        val liveBuffering = liveState == Player.STATE_BUFFERING && player.playWhenReady && !livePlaying
        if (liveState == Player.STATE_READY || livePlaying) {
            hasEnteredReadyForActiveMedia = true
            isRecoveringError = false
            clearFgsHandoffGuard(refreshNotification = false)
            if (livePlaying) {
                isErrorRecoverySuppressed = false
                autoSkippedTrackIndices.clear()
                clearPendingNetworkRecovery()
                cancelBufferingWatchdog()
            }
        }
        val curPos = player.currentPosition.coerceAtLeast(0L)
        val dur = rawDur.takeIf { it > 0L }
            ?: _progress.value.durationMs.takeIf { it > 0L }
            ?: _state.value.durationMs
        pendingResumePositionMs = curPos
        _progress.update { it.copy(positionMs = curPos, durationMs = dur) }
        _state.update {
            it.copy(
                isPlaying = livePlaying,
                isBuffering = liveBuffering,
                positionMs = curPos,
                durationMs = dur
            )
        }
        if (player is MediaController) {
            if (livePlaying) {
                anchorActiveListeningSessionIfPlaying(_state.value.currentTrack, player, positionMs = curPos)
            }
            syncBufferingWatchdog(player)
        }
        return true
    }

    private fun promotePreloadedNextTrack(controller: MediaController, next: PreloadedNextItem) {
        val currentQueue = _state.value.queue
        val validIdx = if (next.nextIndex in currentQueue.indices && currentQueue[next.nextIndex].id == next.track.id) {
            next.nextIndex
        } else {
            currentQueue.indexOfFirst { it.id == next.track.id }
        }
        preloadedNext = null
        preloadAttemptedForTrackId = null
        if (validIdx < 0) return

        flushListeningSessionAsync(finalPositionMs = resolvedActiveTrackDurationOrLastPos())
        cancelManualSwitch(clearLock = true)
        activeExpectedMediaId = next.track.id
        isRecoveringError = false
        isErrorRecoverySuppressed = false
        requiresFreshReloadOnPlay = false
        clearPendingNetworkRecovery()
        cancelBufferingWatchdog()
        val playerOnNextTrack = controller.currentMediaItem?.mediaId == next.track.id
        // Trim the finished track from ExoPlayer only once ExoPlayer is actually positioned on next.track
        // (when called immediately after an async seekTo(nextPlayerIndex, 0L), onMediaItemTransition(SEEK) trims index 0).
        if (playerOnNextTrack && controller.mediaItemCount > 1 && controller.currentMediaItemIndex > 0) {
            runCatching { controller.removeMediaItems(0, controller.currentMediaItemIndex) }
        }
        activeStreamSourceId = next.sourceId
        activeStreamWasUnverifiedFallback = next.isUnverifiedProbeFallback
        activeResolvedTrackId = next.resolvedTrackId
        activeResolvedPlatformCode = next.resolvedPlatformCode ?: next.track.source.code
        activeResolvedTrack = next.resolvedTrack
        activeCacheKey = next.cacheKey
        pendingResumePositionMs = 0L
        pendingQualityOverride = null
        lastRecoveryStartPositionMs = 0L
        runtimeRetryCount = 0
        allowAutoSkipForCurrentLoad = true
        preserveExclusionsForCurrentLoad = false
        autoSkippedTrackIndices.clear()
        failedSourcePlatformsForCurrentTrack.clear()
        failedSourceTracksForCurrentTrack.clear()
        failedTrackIdsForCurrentTrack.clear()

        queueNavigator.onPromotedPreloadedNext(currentQueue.size, validIdx, _state.value.repeatMode)
        val curPos = if (playerOnNextTrack) controller.currentPosition.coerceAtLeast(0L) else 0L
        val livePlaying = if (playerOnNextTrack) controller.isPlaying else false
        val liveBuffering = if (playerOnNextTrack) {
            controller.playbackState == Player.STATE_BUFFERING && controller.playWhenReady && !livePlaying
        } else {
            true
        }
        _progress.update { it.copy(positionMs = curPos, durationMs = next.track.durationMs) }
        _state.update {
            it.copy(
                currentIndex = validIdx,
                isPlaying = livePlaying,
                isBuffering = liveBuffering,
                positionMs = curPos,
                durationMs = next.track.durationMs,
                activeQualityBadge = next.qualityBadge,
                activeProviderName = next.providerName,
                activeStreamSourceId = next.sourceId,
                lyrics = ParsedLyrics(),
                isLoadingLyrics = true
            ).withNavCapabilities()
        }
        anchorActiveListeningSessionIfPlaying(next.track, controller, positionMs = curPos)

        val rawDur = if (playerOnNextTrack) controller.duration else C.TIME_UNSET
        if (playerOnNextTrack && rawDur > 0L && maybeRecoverFromSuspectedPreviewDuration(controller, rawDur)) {
            if (_state.value.currentTrack?.id == next.track.id) {
                loadLyricsAsync(next.track, resolvedTrack = next.resolvedTrack)
                if (!next.track.coverUrl.isNullOrBlank()) {
                    extractAmbientPaletteAsync(next.track.coverUrl)
                } else {
                    resolveCoverAsync(validIdx, next.track)
                }
                persistCursorAsync(force = true, livePosOverride = 0L, liveDurOverride = next.track.durationMs)
            }
            return
        }

        val readyNow = playerOnNextTrack && (controller.playbackState == Player.STATE_READY || livePlaying)
        hasEnteredReadyForActiveMedia = readyNow
        if (readyNow) {
            clearFgsHandoffGuard(refreshNotification = false)
        } else {
            armFgsHandoffGuard()
        }
        val dur = rawDur.takeIf { it > 0L } ?: next.track.durationMs
        if (dur != next.track.durationMs) {
            _progress.update { it.copy(durationMs = dur) }
            _state.update { it.copy(durationMs = dur) }
        }

        loadLyricsAsync(next.track, resolvedTrack = next.resolvedTrack)
        if (!next.track.coverUrl.isNullOrBlank()) {
            extractAmbientPaletteAsync(next.track.coverUrl)
        } else {
            resolveCoverAsync(validIdx, next.track)
        }
        persistCursorAsync(force = true)
        syncBufferingWatchdog(controller)
        scope.launch(Dispatchers.IO) {
            libraryRepository.recordPlay(next.track)
        }
    }

    fun playTracks(
        tracks: List<Track>,
        startIndex: Int = 0,
        queueSource: PlaybackQueueSource? = null
    ) {
        if (tracks.isEmpty()) return
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        clearPendingNetworkRecovery()
        autoSkippedTrackIndices.clear()
        val clamped = startIndex.coerceIn(0, tracks.lastIndex)
        val targetTrack = tracks[clamped]
        val currentSnapshot = _state.value
        if (isAwaitingMediaLoad &&
            currentSnapshot.currentTrack?.id == targetTrack.id &&
            currentSnapshot.queue.size == tracks.size &&
            currentSnapshot.currentIndex == clamped
        ) {
            // Avoid cancelling and restarting an identical in-flight stream resolution on rapid double-taps
            return
        }
        flushListeningSessionAsync()
        pendingQualityOverride = null
        cancelManualSwitch(clearLock = true)
        clearPreloadedNext(removeFromPlayer = true)
        queueNavigator.onQueueReplaced(tracks.size, clamped, _state.value.repeatMode)
        val targetDur = tracks[clamped].durationMs
        _progress.update { it.copy(positionMs = 0L, durationMs = targetDur) }
        _state.update {
            it.copy(
                queue = tracks,
                currentIndex = clamped,
                queueSource = queueSource,
                positionMs = 0L,
                durationMs = targetDur
            ).withNavCapabilities()
        }
        persistQueueAndCursorAsync()
        loadAndPlayIndex(clamped)
    }

    fun selectQueueIndex(index: Int) {
        val st = _state.value
        if (index !in st.queue.indices) return
        flushListeningSessionAsync()
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        clearPendingNetworkRecovery()
        autoSkippedTrackIndices.clear()
        pendingQualityOverride = null
        cancelManualSwitch(clearLock = true)
        clearPreloadedNext(removeFromPlayer = true)
        queueNavigator.onManualSelectIndex(st.queue.size, index, st.repeatMode)
        val targetDur = st.queue[index].durationMs
        _progress.update { it.copy(positionMs = 0L, durationMs = targetDur) }
        _state.update {
            it.copy(
                currentIndex = index,
                positionMs = 0L,
                durationMs = targetDur
            ).withNavCapabilities()
        }
        persistCursorAsync(force = true, livePosOverride = 0L, liveDurOverride = targetDur)
        loadAndPlayIndex(index)
    }

    fun playSingle(track: Track, queueSource: PlaybackQueueSource? = null) {
        flushListeningSessionAsync()
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        clearPendingNetworkRecovery()
        autoSkippedTrackIndices.clear()
        pendingQualityOverride = null
        cancelManualSwitch(clearLock = true)
        clearPreloadedNext(removeFromPlayer = true)
        val snapshot = _state.value
        val existingQueue = snapshot.queue
        val existingIdx = existingQueue.indexOfFirst { it.id == track.id }
        if (existingIdx >= 0) {
            queueNavigator.onManualSelectIndex(existingQueue.size, existingIdx, snapshot.repeatMode)
            val targetDur = existingQueue[existingIdx].durationMs
            _progress.update { it.copy(positionMs = 0L, durationMs = targetDur) }
            _state.update {
                it.copy(
                    currentIndex = existingIdx,
                    positionMs = 0L,
                    durationMs = targetDur
                ).withNavCapabilities()
            }
            persistCursorAsync(force = true)
            loadAndPlayIndex(existingIdx)
        } else {
            val currentQueue = existingQueue.toMutableList()
            val oldCurIdx = snapshot.currentIndex
            val insertAt = (oldCurIdx + 1).coerceIn(0, currentQueue.size)
            currentQueue.add(insertAt, track)
            if (existingQueue.isEmpty()) {
                queueNavigator.onQueueReplaced(currentQueue.size, insertAt, snapshot.repeatMode)
            } else {
                queueNavigator.onTrackInsertedAsPlayNext(
                    oldRemovedIndex = null,
                    insertedIndex = insertAt,
                    newCurrentIndex = oldCurIdx.coerceIn(0, currentQueue.lastIndex),
                    newQueueSize = currentQueue.size,
                    mode = snapshot.repeatMode
                )
                queueNavigator.onManualSelectIndex(currentQueue.size, insertAt, snapshot.repeatMode)
            }
            _progress.update { it.copy(positionMs = 0L, durationMs = track.durationMs) }
            _state.update {
                it.copy(
                    queue = currentQueue,
                    currentIndex = insertAt,
                    queueSource = it.queueSource ?: queueSource,
                    positionMs = 0L,
                    durationMs = track.durationMs
                ).withNavCapabilities()
            }
            persistQueueAndCursorAsync()
            loadAndPlayIndex(insertAt)
        }
    }

    fun playNextInQueue(track: Track) {
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        val snapshot = _state.value
        if (snapshot.queue.isEmpty()) {
            playTracks(listOf(track), 0)
            return
        }
        var curIdx = snapshot.currentIndex
        val existing = snapshot.queue.indexOfFirst { it.id == track.id }
        if (existing == curIdx) {
            emitMessage("《${track.title}》正在播放")
            return
        }
        clearPreloadedNext(removeFromPlayer = true)
        val currentQueue = snapshot.queue.toMutableList()
        if (existing >= 0) {
            currentQueue.removeAt(existing)
            if (existing < curIdx) curIdx--
        }
        val insertAt = (curIdx + 1).coerceIn(0, currentQueue.size)
        currentQueue.add(insertAt, track)
        queueNavigator.onTrackInsertedAsPlayNext(
            oldRemovedIndex = existing.takeIf { it >= 0 },
            insertedIndex = insertAt,
            newCurrentIndex = curIdx,
            newQueueSize = currentQueue.size,
            mode = snapshot.repeatMode
        )
        _state.update { it.copy(queue = currentQueue, currentIndex = curIdx).withNavCapabilities() }
        persistQueueAndCursorAsync()
        emitMessage("已加入下一首播放：《${track.title}》")
    }

    fun removeFromQueue(index: Int) {
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        autoSkippedTrackIndices.clear()
        clearPreloadedNext(removeFromPlayer = true)
        val snapshot = _state.value
        val queue = snapshot.queue.toMutableList()
        if (index !in queue.indices) return
        val cur = snapshot.currentIndex
        queue.removeAt(index)
        when {
            queue.isEmpty() -> {
                flushListeningSessionAsync()
                queueNavigator.reset()
                clearPendingNetworkRecovery()
                cancelBufferingWatchdog()
                cancelManualSwitch(clearLock = true)
                recoveryDelayJob?.cancel()
                resolveJob?.cancel()
                coverJob?.cancel()
                lyricJob?.cancel()
                paletteJob?.cancel()
                playbackRequestId++
                isAwaitingMediaLoad = false
                isRecoveringError = false
                isErrorRecoverySuppressed = false
                requiresFreshReloadOnPlay = false
                hasEnteredReadyForActiveMedia = false
                preserveExclusionsForCurrentLoad = false
                activeExpectedMediaId = null
                activeStreamSourceId = null
                activeStreamWasUnverifiedFallback = false
                activeResolvedTrackId = null
                activeResolvedPlatformCode = null
                activeCacheKey = null
                failedSourcePlatformsForCurrentTrack.clear()
                failedSourceTracksForCurrentTrack.clear()
                failedTrackIdsForCurrentTrack.clear()
                lyricsLoadedForTrackId = null
                pendingResumePositionMs = 0L
                pendingQualityOverride = null
                mediaController?.stop()
                mediaController?.clearMediaItems()
                _progress.update { it.copy(positionMs = 0L, durationMs = 0L) }
                _state.update {
                    it.copy(
                        queue = emptyList(),
                        currentIndex = -1,
                        queueSource = null,
                        isPlaying = false,
                        isBuffering = false,
                        positionMs = 0L,
                        durationMs = 0L,
                        activeQualityBadge = null,
                        activeProviderName = null,
                        activeStreamSourceId = null,
                        lyrics = ParsedLyrics(),
                        isLoadingLyrics = false,
                        ambientPalette = AmbientPalette()
                    ).withNavCapabilities()
                }
                persistQueueAndCursorAsync()
                if (!skipInitSideEffects) PlaybackService.clearTransitionProjection(refreshSession = true)
                clearFgsHandoffGuard(refreshNotification = true)
            }
            index < cur -> {
                val newCur = cur - 1
                queueNavigator.onTrackRemovedFromQueue(index, newCur, queue.size, snapshot.repeatMode)
                _state.update { it.copy(queue = queue, currentIndex = newCur).withNavCapabilities() }
                persistQueueAndCursorAsync()
            }
            index == cur -> {
                flushListeningSessionAsync()
                clearPendingNetworkRecovery()
                cancelBufferingWatchdog()
                cancelManualSwitch(clearLock = true)
                val nextIdx = cur.coerceAtMost(queue.lastIndex)
                val nextDur = queue[nextIdx].durationMs
                pendingQualityOverride = null
                queueNavigator.onTrackRemovedFromQueue(index, nextIdx, queue.size, snapshot.repeatMode)
                _progress.update { it.copy(positionMs = 0L, durationMs = nextDur) }
                _state.update {
                    it.copy(
                        queue = queue,
                        currentIndex = nextIdx,
                        positionMs = 0L,
                        durationMs = nextDur
                    ).withNavCapabilities()
                }
                persistQueueAndCursorAsync()
                loadAndPlayIndex(nextIdx)
            }
            else -> {
                queueNavigator.onTrackRemovedFromQueue(index, cur, queue.size, snapshot.repeatMode)
                _state.update { it.copy(queue = queue).withNavCapabilities() }
                persistQueueAndCursorAsync()
            }
        }
    }

    fun addToQueue(track: Track) {
        val snapshot = _state.value
        val current = snapshot.queue.toMutableList()
        if (current.isEmpty()) {
            playTracks(listOf(track), 0)
            return
        }
        val existing = current.indexOfFirst { it.id == track.id }
        if (existing >= 0) {
            emitMessage("《${track.title}》已在播放队列中")
            return
        }
        val wasAtQueueTail = snapshot.currentIndex == current.lastIndex
        current.add(track)
        queueNavigator.onTrackAppendedToQueue(
            appendedIndex = current.lastIndex,
            currentIndex = snapshot.currentIndex,
            newQueueSize = current.size,
            mode = snapshot.repeatMode
        )
        if (wasAtQueueTail || snapshot.repeatMode == RepeatMode.SHUFFLE) {
            clearPreloadedNext(removeFromPlayer = true)
        }
        _state.update { it.copy(queue = current).withNavCapabilities() }
        persistQueueAndCursorAsync()
        emitMessage("已加入播放队列：《${track.title}》")
    }

    fun clearQueue() {
        flushListeningSessionAsync()
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        allowAutoSkipForCurrentLoad = true
        preserveExclusionsForCurrentLoad = false
        autoSkippedTrackIndices.clear()
        clearPendingNetworkRecovery()
        cancelBufferingWatchdog()
        cancelManualSwitch(clearLock = true)
        queueNavigator.reset()
        clearPreloadedNext(removeFromPlayer = false)
        recoveryDelayJob?.cancel()
        resolveJob?.cancel()
        coverJob?.cancel()
        lyricJob?.cancel()
        paletteJob?.cancel()
        playbackRequestId++
        isAwaitingMediaLoad = false
        isRecoveringError = false
        isErrorRecoverySuppressed = false
        requiresFreshReloadOnPlay = false
        hasEnteredReadyForActiveMedia = false
        activeExpectedMediaId = null
        activeStreamSourceId = null
        activeStreamWasUnverifiedFallback = false
        activeResolvedTrackId = null
        activeResolvedPlatformCode = null
        activeCacheKey = null
        failedSourcePlatformsForCurrentTrack.clear()
        failedSourceTracksForCurrentTrack.clear()
        failedTrackIdsForCurrentTrack.clear()
        lyricsLoadedForTrackId = null
        pendingResumePositionMs = 0L
        pendingQualityOverride = null
        mediaController?.stop()
        mediaController?.clearMediaItems()
        _progress.update { it.copy(positionMs = 0L, durationMs = 0L) }
        _state.update {
            it.copy(
                queue = emptyList(),
                currentIndex = -1,
                queueSource = null,
                isPlaying = false,
                isBuffering = false,
                positionMs = 0L,
                durationMs = 0L,
                activeQualityBadge = null,
                activeProviderName = null,
                activeStreamSourceId = null,
                lyrics = ParsedLyrics(),
                isLoadingLyrics = false,
                ambientPalette = AmbientPalette()
            ).withNavCapabilities()
        }
        persistQueueAndCursorAsync()
        if (!skipInitSideEffects) PlaybackService.clearTransitionProjection(refreshSession = true)
        clearFgsHandoffGuard(refreshNotification = true)
    }

    fun togglePlayPause() {
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        clearPendingNetworkRecovery()
        if (isAwaitingMediaLoad || isRecoveringError || isAwaitingPlaybackStart()) {
            val wasAwaitingStart = isAwaitingPlaybackStart()
            mediaController?.takeIf { it.isConnected }?.pause()
            if (wasAwaitingStart) {
                if (!hasEnteredReadyForActiveMedia) {
                    requiresFreshReloadOnPlay = true
                }
                _state.update { it.copy(isBuffering = false, isPlaying = false) }
            }
            onExternalPauseRequested()
            return
        }
        val ctrl = mediaController
        if (ctrl == null || !ctrl.isConnected) {
            val idx = _state.value.currentIndex
            if (idx >= 0) loadAndPlayIndex(idx, resumePositionMs = pendingResumePositionMs)
            return
        }
        if (ctrl.isPlaying || (ctrl.playWhenReady && ctrl.playbackState == Player.STATE_BUFFERING)) {
            isErrorRecoverySuppressed = true
            cancelBufferingWatchdog()
            cancelManualSwitch(clearLock = false)
            // If user pauses a track that was stuck buffering before ever reaching STATE_READY,
            // force a fresh re-resolution on the next Play tap instead of resuming the dead URL.
            if (!ctrl.isPlaying && !hasEnteredReadyForActiveMedia) {
                requiresFreshReloadOnPlay = true
            }
            ctrl.pause()
            clearFgsHandoffGuard(refreshNotification = true)
        } else {
            if (needsReloadForCurrentTrack(ctrl) && _state.value.currentIndex >= 0) {
                loadAndPlayIndex(_state.value.currentIndex, resumePositionMs = pendingResumePositionMs)
            } else {
                isErrorRecoverySuppressed = false
                ctrl.play()
            }
        }
    }

    fun seekTo(positionMs: Long) {
        if (isAwaitingMediaLoad) return
        val clamped = positionMs.coerceAtLeast(0L)
        pendingResumePositionMs = clamped
        val pending = pendingNetworkRecovery
        if (pending != null && pending.trackId == _state.value.currentTrack?.id) {
            pendingNetworkRecovery = pending.copy(resumePositionMs = clamped)
        }
        val ctrl = mediaController
        val canSeekActiveItem = ctrl != null &&
            ctrl.isConnected &&
            ctrl.mediaItemCount > 0 &&
            ctrl.playerError == null &&
            ctrl.playbackState != Player.STATE_IDLE &&
            ctrl.playbackState != Player.STATE_ENDED &&
            ctrl.currentMediaItem?.mediaId == activeExpectedMediaId
        if (canSeekActiveItem) {
            ctrl!!.seekTo(clamped)
        }
        _progress.update { it.copy(positionMs = clamped) }
        _state.update { it.copy(positionMs = clamped) }
        persistCursorAsync(force = true)
    }

    fun hasNext(): Boolean {
        val st = _state.value
        return queueNavigator.canSkipNext(st.queue.size, st.currentIndex, st.repeatMode)
    }

    fun hasPrevious(): Boolean {
        val st = _state.value
        return queueNavigator.canSkipPrevious(st.queue.size, st.currentIndex, st.repeatMode)
    }

    fun next() {
        nextInternal(isAutoAdvance = false)
    }

    private fun nextInternal(isAutoAdvance: Boolean) {
        val st = _state.value
        if (st.queue.isEmpty()) return
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        clearPendingNetworkRecovery()
        cancelBufferingWatchdog()
        if (!isAutoAdvance) {
            autoSkippedTrackIndices.clear()
        }

        // Fast-path: if the exact next track chosen by QueueNavigator was already preloaded, play it with 0ms resolve
        val readyNext = preloadedNext
        val preloadedUri = readyNext?.mediaItem?.localConfiguration?.uri
        val expectedPeek = if (readyNext != null && st.repeatMode != RepeatMode.SINGLE_LOOP) {
            queueNavigator.peekNextIndexForAutoAdvance(st.queue.size, st.currentIndex, st.repeatMode)
        } else {
            null
        }
        if (readyNext != null &&
            preloadedUri != null &&
            readyNext.forTrackId == st.currentTrack?.id &&
            readyNext.nextIndex == expectedPeek &&
            readyNext.nextIndex in st.queue.indices &&
            st.queue[readyNext.nextIndex].id == readyNext.track.id
        ) {
            val ctrl = mediaController
            val nextPlayerIndex = ctrl?.currentMediaItemIndex?.plus(1) ?: -1
            val hasPreloadedInPlayer = ctrl != null &&
                ctrl.isConnected &&
                nextPlayerIndex in 1 until ctrl.mediaItemCount &&
                ctrl.getMediaItemAt(nextPlayerIndex).mediaId == readyNext.track.id &&
                ctrl.isCommandAvailable(Player.COMMAND_SEEK_TO_MEDIA_ITEM)
            if (hasPreloadedInPlayer) {
                if (!isAutoAdvance) {
                    flushListeningSessionAsync(finalPositionMs = currentActivePlayerPositionOrNull())
                }
                preloadJob?.cancel()
                preloadJob = null
                recoveryDelayJob?.cancel()
                resolveJob?.cancel()
                coverJob?.cancel()
                playbackRequestId++
                isAwaitingMediaLoad = false
                requiresFreshReloadOnPlay = false
                activeExpectedMediaId = readyNext.track.id
                ctrl!!.seekTo(nextPlayerIndex, 0L)
                if (!ctrl.playWhenReady) {
                    ctrl.play()
                }
                promotePreloadedNextTrack(ctrl, readyNext)
                return
            }

            flushListeningSessionAsync()
            queueNavigator.onPromotedPreloadedNext(st.queue.size, readyNext.nextIndex, st.repeatMode)
            clearPreloadedNext(removeFromPlayer = false)
            cancelManualSwitch(clearLock = true)
            recoveryDelayJob?.cancel()
            resolveJob?.cancel()
            coverJob?.cancel()
            val requestId = ++playbackRequestId
            isAwaitingMediaLoad = true
            isRecoveringError = false
            isErrorRecoverySuppressed = false
            hasEnteredReadyForActiveMedia = false
            activeExpectedMediaId = readyNext.track.id
            activeStreamSourceId = readyNext.sourceId
            activeStreamWasUnverifiedFallback = readyNext.isUnverifiedProbeFallback
            activeResolvedTrackId = readyNext.resolvedTrackId
            activeResolvedPlatformCode = readyNext.resolvedPlatformCode ?: readyNext.track.source.code
            activeResolvedTrack = readyNext.resolvedTrack
            failedSourcePlatformsForCurrentTrack.clear()
            failedSourceTracksForCurrentTrack.clear()
            failedTrackIdsForCurrentTrack.clear()
            runtimeRetryCount = 0
            allowAutoSkipForCurrentLoad = true
            preserveExclusionsForCurrentLoad = false
            lastRecoveryStartPositionMs = 0L
            pendingResumePositionMs = 0L
            pendingQualityOverride = null
            if (!skipInitSideEffects) PlaybackService.beginTransitionProjection(readyNext.track, 0L)

            _progress.update { it.copy(positionMs = 0L, durationMs = readyNext.track.durationMs) }
            _state.update {
                it.copy(
                    currentIndex = readyNext.nextIndex,
                    isPlaying = false,
                    isBuffering = true,
                    positionMs = 0L,
                    durationMs = readyNext.track.durationMs,
                    activeQualityBadge = readyNext.qualityBadge,
                    activeProviderName = readyNext.providerName,
                    activeStreamSourceId = readyNext.sourceId,
                    lyrics = ParsedLyrics(),
                    isLoadingLyrics = true
                ).withNavCapabilities()
            }
            loadLyricsAsync(readyNext.track, resolvedTrack = readyNext.resolvedTrack)
            if (!readyNext.track.coverUrl.isNullOrBlank()) {
                extractAmbientPaletteAsync(readyNext.track.coverUrl)
            } else {
                resolveCoverAsync(readyNext.nextIndex, readyNext.track)
            }
            persistCursorAsync(force = true)
            resolveJob = scope.launch {
                startPlaybackOnMedia3(
                    requestId = requestId,
                    track = readyNext.track,
                    mediaUriString = preloadedUri.toString(),
                    qualityBadge = readyNext.qualityBadge,
                    providerName = readyNext.providerName,
                    sourceId = readyNext.sourceId,
                    cacheKey = readyNext.cacheKey,
                    startPositionMs = 0L
                )
            }
            return
        }

        when (
            val outcome = queueNavigator.navigateNext(
                queueSize = st.queue.size,
                currentIndex = st.currentIndex,
                mode = st.repeatMode,
                isAutoAdvance = isAutoAdvance
            )
        ) {
            is QueueNavigationOutcome.SwitchTo -> {
                cancelManualSwitch(clearLock = true)
                pendingQualityOverride = null
                _state.update { it.copy(currentIndex = outcome.targetIndex).withNavCapabilities() }
                loadAndPlayIndex(outcome.targetIndex, isAutoAdvance = isAutoAdvance)
            }
            is QueueNavigationOutcome.RestartCurrent -> {
                cancelManualSwitch(clearLock = false)
                restartCurrentTrack(forcePlay = isAutoAdvance || outcome.message != null, message = outcome.message)
            }
            is QueueNavigationOutcome.StayAtBoundary -> {
                emitMessage(outcome.message)
            }
            is QueueNavigationOutcome.StopAtEnd -> {
                cancelManualSwitch(clearLock = true)
                stopAtQueueEnd(message = outcome.message)
            }
            QueueNavigationOutcome.NoOp -> Unit
        }
    }

    fun previous() {
        val st = _state.value
        if (st.queue.isEmpty()) return
        hasUserInitiatedPlayback = true
        hasHandledLaunchAutoPlay = true
        clearPendingNetworkRecovery()
        cancelBufferingWatchdog()
        autoSkippedTrackIndices.clear()
        val (curPos, _) = resolveLivePositionAndDuration(st)
        when (
            val outcome = queueNavigator.navigatePrevious(
                queueSize = st.queue.size,
                currentIndex = st.currentIndex,
                mode = st.repeatMode,
                positionMs = curPos
            )
        ) {
            is QueueNavigationOutcome.SwitchTo -> {
                cancelManualSwitch(clearLock = true)
                pendingQualityOverride = null
                _state.update { it.copy(currentIndex = outcome.targetIndex).withNavCapabilities() }
                loadAndPlayIndex(outcome.targetIndex)
            }
            is QueueNavigationOutcome.RestartCurrent -> {
                cancelManualSwitch(clearLock = false)
                restartCurrentTrack(forcePlay = outcome.message != null, message = outcome.message)
            }
            is QueueNavigationOutcome.StayAtBoundary -> {
                emitMessage(outcome.message)
            }
            is QueueNavigationOutcome.StopAtEnd -> {
                cancelManualSwitch(clearLock = true)
                stopAtQueueEnd(message = outcome.message)
            }
            QueueNavigationOutcome.NoOp -> Unit
        }
    }

    private fun restartCurrentTrack(forcePlay: Boolean, message: String?) {
        val st = _state.value
        val curIdx = st.currentIndex
        if (curIdx !in st.queue.indices) return
        flushListeningSessionAsync()
        val (_, curDur) = resolveLivePositionAndDuration(st)
        val alreadyLoadingFromStart = isAwaitingMediaLoad && !isRecoveringError && pendingResumePositionMs == 0L
        pendingResumePositionMs = 0L
        lastRecoveryStartPositionMs = 0L

        if (isAwaitingMediaLoad || isRecoveringError) {
            _progress.update { it.copy(positionMs = 0L) }
            _state.update { it.copy(positionMs = 0L).withNavCapabilities() }
            if (forcePlay && !alreadyLoadingFromStart) {
                loadAndPlayIndex(curIdx, resumePositionMs = 0L)
            }
            if (!message.isNullOrBlank()) emitMessage(message)
            return
        }

        clearPreloadedNext(removeFromPlayer = true)
        val ctrl = mediaController
        val expectedId = activeExpectedMediaId ?: st.currentTrack?.id
        val canSeekInPlace = !requiresFreshReloadOnPlay &&
            ctrl != null &&
            ctrl.isConnected &&
            ctrl.mediaItemCount > 0 &&
            ctrl.playerError == null &&
            ctrl.playbackState != Player.STATE_IDLE &&
            ctrl.playbackState != Player.STATE_ENDED &&
            (expectedId == null || ctrl.currentMediaItem?.mediaId == expectedId)

        if (!canSeekInPlace) {
            if (forcePlay || st.isPlaying) {
                loadAndPlayIndex(curIdx, resumePositionMs = 0L)
            } else {
                _progress.update { it.copy(positionMs = 0L) }
                _state.update { it.copy(positionMs = 0L).withNavCapabilities() }
                persistCursorAsync(force = true, livePosOverride = 0L, liveDurOverride = curDur)
            }
        } else {
            val shouldPlay = forcePlay || st.isPlaying || (ctrl!!.playWhenReady && ctrl.playbackState == Player.STATE_BUFFERING)
            if (shouldPlay) {
                isErrorRecoverySuppressed = false
            }
            hasEnteredReadyForActiveMedia = true
            ctrl!!.seekTo(0L)
            if (shouldPlay) {
                ctrl.play()
            }
            val livePlaying = ctrl.isPlaying
            _progress.update { it.copy(positionMs = 0L) }
            _state.update {
                it.copy(
                    positionMs = 0L,
                    isPlaying = if (shouldPlay) livePlaying else false,
                    isBuffering = shouldPlay && ctrl.playbackState == Player.STATE_BUFFERING && !livePlaying
                ).withNavCapabilities()
            }
            if (shouldPlay && (livePlaying || ctrl.isPlaying)) {
                anchorActiveListeningSessionIfPlaying(st.currentTrack, ctrl, positionMs = 0L)
            }
            persistCursorAsync(force = true, livePosOverride = 0L, liveDurOverride = curDur)
        }
        if (!message.isNullOrBlank()) emitMessage(message)
    }

    private fun stopAtQueueEnd(message: String?) {
        flushListeningSessionAsync()
        clearPendingNetworkRecovery()
        cancelBufferingWatchdog()
        cancelManualSwitch(clearLock = true)
        clearPreloadedNext(removeFromPlayer = true)
        recoveryDelayJob?.cancel()
        resolveJob?.cancel()
        playbackRequestId++
        isAwaitingMediaLoad = false
        isRecoveringError = false
        isErrorRecoverySuppressed = true
        requiresFreshReloadOnPlay = true
        hasEnteredReadyForActiveMedia = false
        pendingResumePositionMs = 0L
        lastRecoveryStartPositionMs = 0L
        autoSkippedTrackIndices.clear()
        val (_, curDur) = resolveLivePositionAndDuration(_state.value)
        mediaController?.let { ctrl ->
            if (ctrl.isConnected) {
                // Leave ExoPlayer paused in STATE_ENDED without seekTo(0L) so no spurious buffering
                // flash or expired-URL network fetch/auto-recovery can trigger after sequential end.
                ctrl.pause()
            }
        }
        _progress.update { it.copy(positionMs = 0L) }
        _state.update {
            it.copy(
                isPlaying = false,
                isBuffering = false,
                positionMs = 0L
            ).withNavCapabilities()
        }
        persistCursorAsync(force = true, livePosOverride = 0L, liveDurOverride = curDur)
        if (!skipInitSideEffects) PlaybackService.clearTransitionProjection(refreshSession = true)
        clearFgsHandoffGuard(refreshNotification = true)
        if (!message.isNullOrBlank()) emitMessage(message)
    }

    fun cycleRepeatMode() {
        val st = _state.value
        val nextMode = st.repeatMode.next()
        autoSkippedTrackIndices.clear()
        queueNavigator.onModeChanged(st.queue.size, st.currentIndex, nextMode)
        _state.update { it.copy(repeatMode = nextMode).withNavCapabilities() }
        mediaController?.let { ctrl ->
            if (ctrl.isConnected) {
                ctrl.repeatMode = if (nextMode == RepeatMode.SINGLE_LOOP) {
                    Player.REPEAT_MODE_ONE
                } else {
                    Player.REPEAT_MODE_OFF
                }
            }
        }
        clearPreloadedNext(removeFromPlayer = true)
        persistCursorAsync(force = true)
        emitMessage("已切换为${nextMode.label}")
    }

    fun retryWithQuality(quality: AudioQuality, preferredSourceId: String? = null) {
        val snapshot = _state.value
        val idx = snapshot.currentIndex
        val track = snapshot.currentTrack ?: return
        if (idx < 0 || track.isLocal) return
        clearPendingNetworkRecovery()
        cancelManualSwitch(clearLock = false)
        if (snapshot.activeQualityBadge == "离线" && preferredSourceId == null) {
            emitMessage("已更新偏好音质为 ${quality.label}（当前播放离线文件）")
            return
        }
        val ctrl = mediaController
        val isPausedHealthy = !snapshot.isPlaying &&
            !snapshot.isBuffering &&
            preferredSourceId == null &&
            !requiresFreshReloadOnPlay &&
            ctrl != null &&
            ctrl.isConnected &&
            !needsReloadForCurrentTrack(ctrl)
        if (isPausedHealthy) {
            // Preserve paused state when user switches quality while paused on a healthy loaded item;
            // detach stale MediaItem so next resume reloads at the newly chosen quality.
            val (curPos, curDur) = resolveLivePositionAndDuration(snapshot)
            pendingResumePositionMs = curPos
            pendingQualityOverride = quality
            clearPreloadedNext(removeFromPlayer = true)
            activeExpectedMediaId = null
            isAwaitingMediaLoad = false
            requiresFreshReloadOnPlay = true
            mediaController?.let { c ->
                if (c.isConnected) {
                    c.stop()
                    c.clearMediaItems()
                }
            }
            _state.update { it.copy(activeQualityBadge = quality.badge) }
            persistCursorAsync(force = true, livePosOverride = curPos, liveDurOverride = curDur)
            emitMessage("已更新偏好音质为 ${quality.label}，继续播放时生效")
            return
        }
        val (curPos, _) = resolveLivePositionAndDuration(snapshot)
        autoSkippedTrackIndices.clear()
        loadAndPlayIndex(
            index = idx,
            qualityOverride = quality,
            preferredSourceId = preferredSourceId,
            resumePositionMs = curPos,
            bypassOfflineCache = preferredSourceId != null
        )
    }

    /**
     * Explicitly switches playback of the current track to the user-selected custom source.
     * Resolves strictly on [sourceId] in the background without interrupting current playback;
     * only swaps the player item once [sourceId] returns a verified playable stream.
     */
    fun switchSource(sourceId: String) {
        val snapshot = _state.value
        val idx = snapshot.currentIndex
        val targetTrack = snapshot.currentTrack ?: return
        if (idx < 0) return
        if (targetTrack.isLocal) {
            emitMessage("当前播放本地音频，无需切换在线音源")
            return
        }
        val switchToken = ++manualSwitchToken
        manualSwitchJob?.cancel()
        val targetSource = userApiManager.sources.value.firstOrNull { it.id == sourceId }
        val sourceLabel = targetSource?.name ?: "指定音源"
        emitMessage("正在切换至音源：$sourceLabel")
        userApiManager.clearCooldownsForSource(sourceId)
        val requestedQualityOverride = pendingQualityOverride

        manualSwitchJob = scope.launch {
            val settings: AppSettings = settingsFlow().first()
            val qualityDecision = if (requestedQualityOverride != null) {
                EffectiveQualityDecision(requestedQualityOverride, downgradedForCellular = false)
            } else {
                decideEffectiveQuality(settings)
            }
            val streamResult = userApiManager.resolveStream(
                track = targetTrack,
                preferredQuality = qualityDecision.quality,
                allowCrossPlatformFallback = settings.autoFallbackSource,
                preferredSourceId = sourceId,
                strictSourceLock = true
            )
            if (!isActive || switchToken != manualSwitchToken || _state.value.currentTrack?.id != targetTrack.id) {
                return@launch
            }
            val resolved = streamResult.getOrElse { err ->
                if (manualSwitchJob === coroutineContext[Job]) {
                    manualSwitchJob = null
                }
                emitMessage(
                    err.message ?: "「$sourceLabel」暂不支持或无法解析《${targetTrack.title}》，可点自动换源重试"
                )
                return@launch
            }

            val latestState = _state.value
            val latestTrack = latestState.currentTrack?.takeIf { it.id == targetTrack.id } ?: targetTrack
            val (livePos, _) = resolveLivePositionAndDuration(latestState)

            resolveJob?.cancel()
            recoveryDelayJob?.cancel()
            clearPendingNetworkRecovery()
            cancelBufferingWatchdog()
            clearPreloadedNext(removeFromPlayer = true)
            resolveJob = coroutineContext[Job]
            if (manualSwitchJob === resolveJob) {
                manualSwitchJob = null
            }

            val requestId = ++playbackRequestId
            isAwaitingMediaLoad = true
            isRecoveringError = false
            isErrorRecoverySuppressed = false
            requiresFreshReloadOnPlay = true
            hasEnteredReadyForActiveMedia = false
            activeExpectedMediaId = latestTrack.id
            activeStreamSourceId = resolved.sourceId
            activeStreamWasUnverifiedFallback = resolved.isUnverifiedProbeFallback
            activeResolvedTrackId = resolved.resolvedTrack.id
            activeResolvedPlatformCode = resolved.resolvedTrack.source.code
            activeResolvedTrack = resolved.resolvedTrack
            lockedSourceIdForCurrentTrack = sourceId
            allowAutoSkipForCurrentLoad = false
            preserveExclusionsForCurrentLoad = false
            runtimeRetryCount = 0
            lastRecoveryStartPositionMs = livePos
            pendingResumePositionMs = livePos
            pendingQualityOverride = null
            failedSourcePlatformsForCurrentTrack.clear()
            failedSourceTracksForCurrentTrack.clear()
            failedTrackIdsForCurrentTrack.clear()
            autoSkippedTrackIndices.clear()
            if (!skipInitSideEffects) PlaybackService.silenceForTransition()

            val qualityBadge = if (qualityDecision.downgradedForCellular) {
                "${resolved.quality.badge} · 省流"
            } else {
                resolved.quality.badge
            }
            val cacheKey = buildStreamCacheKey(
                trackId = latestTrack.id,
                resolvedTrackId = resolved.resolvedTrack.id,
                sourceId = resolved.sourceId,
                quality = resolved.quality,
                sourceRevision = resolved.sourceRevision
            )
            if (resolved.switchedPlatform) {
                emitMessage("已切换至「${resolved.providerName}」(${resolved.resolvedTrack.source.shortLabel})")
            } else {
                emitMessage("已切换至音源：${resolved.providerName}")
            }
            maybeLoadSupplementalLyricsForResolvedTrack(latestTrack, resolved.resolvedTrack)
            startPlaybackOnMedia3(
                requestId = requestId,
                track = latestTrack,
                mediaUriString = resolved.url,
                qualityBadge = qualityBadge,
                providerName = resolved.providerName,
                sourceId = resolved.sourceId,
                cacheKey = cacheKey,
                startPositionMs = livePos
            )
        }
    }

    /**
     * Forces switching away from the currently active (source, track/platform) pair to try
     * another custom source or cross-platform alternate for the current song.
     */
    fun switchToAlternateSource() {
        val snapshot = _state.value
        val idx = snapshot.currentIndex
        val track = snapshot.currentTrack ?: return
        if (idx < 0) return
        clearPendingNetworkRecovery()
        if (track.isLocal) {
            emitMessage("当前播放本地音频，无需换源")
            return
        }
        cancelManualSwitch(clearLock = true)
        val curSid = activeStreamSourceId ?: snapshot.activeStreamSourceId
        val curPlat = activeResolvedPlatformCode ?: track.source.code
        val curResolvedId = activeResolvedTrackId ?: track.id
        if (!curSid.isNullOrBlank()) {
            failedSourceTracksForCurrentTrack.add(UserApiManager.sourceTrackKey(curSid, curResolvedId))
            failedSourcePlatformsForCurrentTrack.add(UserApiManager.sourcePlatformKey(curSid, curPlat))
        }
        if (curResolvedId != track.id) {
            failedTrackIdsForCurrentTrack.add(curResolvedId)
        }
        val (curPos, _) = resolveLivePositionAndDuration(snapshot)
        autoSkippedTrackIndices.clear()
        emitMessage("正在尝试切换其他音源或平台…")
        loadAndPlayIndex(
            index = idx,
            preferredSourceId = null,
            isRuntimeFallbackRetry = false,
            resumePositionMs = curPos,
            preserveExclusions = true,
            bypassOfflineCache = true
        )
    }

    fun setSleepTimerMinutes(minutes: Int?) {
        sleepTimerJob?.cancel()
        if (minutes == null || minutes <= 0) {
            _progress.update { it.copy(sleepTimerRemainingMs = null) }
            _state.update { it.copy(sleepTimerRemainingMs = null) }
            emitMessage("已关闭睡眠定时")
            return
        }
        val totalMs = minutes * 60_000L
        val deadlineRealtimeMs = elapsedRealtimeMs() + totalMs
        _progress.update { it.copy(sleepTimerRemainingMs = totalMs) }
        _state.update { it.copy(sleepTimerRemainingMs = totalMs) }
        emitMessage("将在 $minutes 分钟后暂停播放")
        sleepTimerJob = scope.launch {
            while (isActive) {
                val remaining = (deadlineRealtimeMs - elapsedRealtimeMs()).coerceAtLeast(0L)
                _progress.update { it.copy(sleepTimerRemainingMs = remaining) }
                if (remaining <= 0L) break
                delay(minOf(1_000L, remaining))
            }
            if (!isActive) return@launch
            clearPendingNetworkRecovery()
            onExternalPauseRequested()
            mediaController?.takeIf { it.isConnected }?.pause()
            _progress.update { it.copy(sleepTimerRemainingMs = null) }
            _state.update { it.copy(sleepTimerRemainingMs = null) }
            emitMessage("睡眠定时已到，已暂停播放")
        }
    }

    private fun handleTrackEnded() {
        flushListeningSessionAsync(
            finalPositionMs = currentActivePlayerPositionOrNull()?.takeIf { it > 0L }
                ?: resolvedActiveTrackDurationOrLastPos()
        )
        val st = _state.value
        if (st.queue.isEmpty()) return
        nextInternal(isAutoAdvance = true)
    }

    private fun clearPreloadedNext(removeFromPlayer: Boolean, resetAttemptFlag: Boolean = true) {
        preloadJob?.cancel()
        preloadJob = null
        preloadedNext = null
        if (resetAttemptFlag) {
            preloadAttemptedForTrackId = null
        }
        if (removeFromPlayer) {
            mediaController?.let { ctrl ->
                if (ctrl.isConnected && ctrl.mediaItemCount > ctrl.currentMediaItemIndex + 1) {
                    runCatching {
                        ctrl.removeMediaItems(ctrl.currentMediaItemIndex + 1, ctrl.mediaItemCount)
                    }
                }
            }
        }
    }

    private fun schedulePreloadNextTrack(currentTrackId: String, snapshot: PlayerState) {
        val nextIdx = queueNavigator.peekNextIndexForAutoAdvance(
            queueSize = snapshot.queue.size,
            currentIndex = snapshot.currentIndex,
            mode = snapshot.repeatMode
        ) ?: return
        if (nextIdx == snapshot.currentIndex) return
        val nextTrack = snapshot.queue.getOrNull(nextIdx) ?: return

        preloadAttemptedForTrackId = currentTrackId
        preloadJob?.cancel()
        preloadJob = scope.launch {
            val built = resolveTrackToPreparedItem(
                track = nextTrack,
                qualityOverride = null,
                preferredSourceId = null,
                excludedSourceIds = emptySet(),
                excludedTrackIds = emptySet()
            ) ?: return@launch

            val live = _state.value
            if (!isActive || isAwaitingMediaLoad || live.currentTrack?.id != currentTrackId) return@launch
            if (live.repeatMode == RepeatMode.SINGLE_LOOP) return@launch
            val liveExpectedNext = queueNavigator.peekNextIndexForAutoAdvance(
                queueSize = live.queue.size,
                currentIndex = live.currentIndex,
                mode = live.repeatMode
            )
            if (liveExpectedNext != nextIdx || live.queue.getOrNull(nextIdx)?.id != nextTrack.id) return@launch
            val ctrl = mediaController ?: return@launch
            if (!ctrl.isConnected || ctrl.currentMediaItem?.mediaId != currentTrackId) return@launch

            // Ensure no stale preloaded items linger after the active item
            if (ctrl.mediaItemCount > ctrl.currentMediaItemIndex + 1) {
                runCatching { ctrl.removeMediaItems(ctrl.currentMediaItemIndex + 1, ctrl.mediaItemCount) }
            }
            ctrl.addMediaItem(built.mediaItem)
            preloadedNext = built.copy(forTrackId = currentTrackId, nextIndex = nextIdx)
            Log.d(TAG, "Preloaded gapless next track: ${nextTrack.title} [${built.qualityBadge}]")
        }
    }

    private suspend fun resolveTrackToPreparedItem(
        track: Track,
        qualityOverride: AudioQuality?,
        preferredSourceId: String?,
        strictSourceLock: Boolean = false,
        excludedSourceIds: Set<String>,
        excludedTrackIds: Set<String>
    ): PreloadedNextItem? = resolveTrackToPreparedItemResult(
        track = track,
        qualityOverride = qualityOverride,
        preferredSourceId = preferredSourceId,
        strictSourceLock = strictSourceLock,
        excludedSourceIds = excludedSourceIds,
        excludedTrackIds = excludedTrackIds
    ).getOrNull()

    private suspend fun resolveValidatedCachedFilePath(track: Track): String? {
        if (track.isLocal) return null
        val path = track.cachedFilePath?.takeIf { it.isNotBlank() } ?: return null
        return withContext(Dispatchers.IO) {
            val file = File(path)
            if (!file.isFile || file.length() <= 1024L) {
                return@withContext null
            }
            if (PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(file, track.durationMs)) {
                Log.w(
                    TAG,
                    "Deleting suspected preview cachedFilePath for ${track.title}: ${file.name} (${file.length()} bytes)"
                )
                runCatching { file.delete() }
                return@withContext null
            }
            file.absolutePath
        }
    }

    private suspend fun resolveTrackToPreparedItemResult(
        track: Track,
        qualityOverride: AudioQuality?,
        preferredSourceId: String?,
        strictSourceLock: Boolean = false,
        excludedSourceIds: Set<String>,
        excludedTrackIds: Set<String>
    ): Result<PreloadedNextItem> {
        if (!track.localUri.isNullOrBlank()) {
            val item = buildMediaItem(track, Uri.parse(track.localUri), cacheKey = null)
            return Result.success(
                PreloadedNextItem(
                    forTrackId = "",
                    nextIndex = -1,
                    track = track,
                    mediaItem = item,
                    qualityBadge = "LOCAL",
                    providerName = "本地音频",
                    sourceId = null,
                    resolvedTrackId = track.id,
                    cacheKey = null
                )
            )
        }
        val cachedPath = downloadManager.getLocalCachedPath(track.id, track.durationMs)
            ?: resolveValidatedCachedFilePath(track)
        if (!cachedPath.isNullOrBlank()) {
            val item = buildMediaItem(track, Uri.fromFile(File(cachedPath)), cacheKey = null)
            return Result.success(
                PreloadedNextItem(
                    forTrackId = "",
                    nextIndex = -1,
                    track = track,
                    mediaItem = item,
                    qualityBadge = "离线",
                    providerName = "离线缓存",
                    sourceId = null,
                    resolvedTrackId = track.id,
                    cacheKey = null
                )
            )
        }
        val settings: AppSettings = settingsFlow().first()
        val qualityDecision = if (qualityOverride != null) {
            EffectiveQualityDecision(qualityOverride, downgradedForCellular = false)
        } else {
            decideEffectiveQuality(settings)
        }
        val streamResult = userApiManager.resolveStream(
            track = track,
            preferredQuality = qualityDecision.quality,
            allowCrossPlatformFallback = settings.autoFallbackSource,
            preferredSourceId = preferredSourceId,
            strictSourceLock = strictSourceLock,
            excludedSourceIds = excludedSourceIds,
            excludedTrackIds = excludedTrackIds
        )
        val resolved: ResolvedStream = streamResult.getOrElse { err ->
            return Result.failure(err)
        }

        val qualityBadge = if (qualityDecision.downgradedForCellular) {
            "${resolved.quality.badge} · 省流"
        } else {
            resolved.quality.badge
        }
        val cacheKey = buildStreamCacheKey(
            trackId = track.id,
            resolvedTrackId = resolved.resolvedTrack.id,
            sourceId = resolved.sourceId,
            quality = resolved.quality,
            sourceRevision = resolved.sourceRevision
        )
        withContext(Dispatchers.IO) {
            mediaCacheManager.evictIfSuspectedPreview(cacheKey, track.durationMs)
        }
        val item = buildMediaItem(track, Uri.parse(resolved.url), cacheKey = cacheKey)
        return Result.success(
            PreloadedNextItem(
                forTrackId = "",
                nextIndex = -1,
                track = track,
                mediaItem = item,
                qualityBadge = qualityBadge,
                providerName = resolved.providerName,
                sourceId = resolved.sourceId,
                resolvedTrackId = resolved.resolvedTrack.id,
                resolvedPlatformCode = resolved.resolvedTrack.source.code,
                resolvedTrack = resolved.resolvedTrack,
                cacheKey = cacheKey,
                isUnverifiedProbeFallback = resolved.isUnverifiedProbeFallback
            )
        )
    }

    private fun loadAndPlayIndex(
        index: Int,
        qualityOverride: AudioQuality? = null,
        preferredSourceId: String? = null,
        isRuntimeFallbackRetry: Boolean = false,
        resumePositionMs: Long = 0L,
        isAutoAdvance: Boolean = false,
        preserveExclusions: Boolean = false,
        bypassOfflineCache: Boolean = false,
        allowAutoSkipOnFailure: Boolean = true
    ) {
        val track = _state.value.queue.getOrNull(index) ?: return
        clearPendingNetworkRecovery()
        cancelBufferingWatchdog()
        cancelManualSwitch(clearLock = false)
        recoveryDelayJob?.cancel()
        resolveJob?.cancel()
        coverJob?.cancel()
        clearPreloadedNext(removeFromPlayer = true, resetAttemptFlag = !isRuntimeFallbackRetry)

        // Mark awaiting BEFORE silencing previous audio so PlaybackService NEVER drops
        // out of foreground service status while the next track URL is resolving.
        val previousMediaId = activeExpectedMediaId
        val previousActiveSourceId = activeStreamSourceId
        if (!isRuntimeFallbackRetry && previousMediaId != null && previousMediaId != track.id) {
            flushListeningSessionAsync()
            lockedSourceIdForCurrentTrack = null
            activeResolvedTrack = null
        }
        val effectivePreferredSourceId = preferredSourceId ?: lockedSourceIdForCurrentTrack
        val strictSourceLock = effectivePreferredSourceId != null &&
            effectivePreferredSourceId == lockedSourceIdForCurrentTrack
        val effectiveBypassOfflineCache = bypassOfflineCache || strictSourceLock
        val effectiveAllowAutoSkipOnFailure = allowAutoSkipOnFailure && !strictSourceLock

        val isSameTrack = isRuntimeFallbackRetry ||
            previousMediaId == track.id ||
            (previousMediaId == null && lyricsLoadedForTrackId == track.id)
        val effectiveQualityOverride = qualityOverride ?: pendingQualityOverride
        pendingQualityOverride = null

        val requestId = ++playbackRequestId
        isAwaitingMediaLoad = true
        isErrorRecoverySuppressed = false
        requiresFreshReloadOnPlay = true
        hasEnteredReadyForActiveMedia = false
        activeExpectedMediaId = track.id
        if (!skipInitSideEffects) PlaybackService.beginTransitionProjection(track, resumePositionMs)

        allowAutoSkipForCurrentLoad = PlaybackRecoveryPolicy.resolveAllowAutoSkipForLoad(
            currentAllowAutoSkip = allowAutoSkipForCurrentLoad,
            isRuntimeFallbackRetry = isRuntimeFallbackRetry,
            preserveExclusions = preserveExclusions,
            allowAutoSkipOnFailure = effectiveAllowAutoSkipOnFailure
        )
        if (!isRuntimeFallbackRetry) {
            isRecoveringError = false
            preserveExclusionsForCurrentLoad = preserveExclusions
            if (!preserveExclusions) {
                failedSourcePlatformsForCurrentTrack.clear()
                failedSourceTracksForCurrentTrack.clear()
                failedTrackIdsForCurrentTrack.clear()
            }
            activeStreamSourceId = null
            activeStreamWasUnverifiedFallback = false
            activeResolvedTrackId = null
            activeResolvedPlatformCode = null
            activeResolvedTrack = null
            activeCacheKey = null
            runtimeRetryCount = 0
            lastRecoveryStartPositionMs = resumePositionMs
        }
        pendingResumePositionMs = resumePositionMs

        val reuseLyrics = isRuntimeFallbackRetry || lyricsLoadedForTrackId == track.id
        val preservedDuration = _progress.value.durationMs.takeIf { it > 0L } ?: _state.value.durationMs
        val targetDuration = if (isSameTrack && preservedDuration > 0L) preservedDuration else track.durationMs
        _progress.update { it.copy(positionMs = resumePositionMs, durationMs = targetDuration) }
        _state.update {
            it.copy(
                currentIndex = index,
                isPlaying = false,
                isBuffering = true,
                positionMs = resumePositionMs,
                durationMs = targetDuration,
                activeQualityBadge = if (isRuntimeFallbackRetry) it.activeQualityBadge else (effectiveQualityOverride?.badge ?: it.activeQualityBadge?.takeIf { reuseLyrics } ?: track.bestQualityBadge),
                activeProviderName = if (isRuntimeFallbackRetry) it.activeProviderName else null,
                activeStreamSourceId = if (isRuntimeFallbackRetry) it.activeStreamSourceId else null,
                lyrics = if (reuseLyrics) it.lyrics else ParsedLyrics(),
                isLoadingLyrics = !reuseLyrics
            )
        }
        persistCursorAsync(force = true, livePosOverride = resumePositionMs, liveDurOverride = targetDuration)

        // Launch parallel lyrics, cover enrichment & ambient color tasks without blocking playback resolution
        if (!isRuntimeFallbackRetry) {
            if (!reuseLyrics) {
                loadLyricsAsync(track)
            }
            if (!track.coverUrl.isNullOrBlank()) {
                extractAmbientPaletteAsync(track.coverUrl)
            } else {
                resolveCoverAsync(index, track)
            }
        }

        resolveJob = scope.launch {
            val activeTrack = _state.value.queue.getOrNull(index)?.takeIf { it.id == track.id } ?: track

            // 1. Offline-first check: local audio URI
            if (!activeTrack.localUri.isNullOrBlank()) {
                activeStreamWasUnverifiedFallback = false
                startPlaybackOnMedia3(
                    requestId = requestId,
                    track = activeTrack,
                    mediaUriString = activeTrack.localUri,
                    qualityBadge = "LOCAL",
                    providerName = "本地音频",
                    startPositionMs = pendingResumePositionMs
                )
                return@launch
            }

            // 2. Offline-first check: downloaded file (bypassed on explicit online source switch or runtime error fallback)
            if (!isRuntimeFallbackRetry && !effectiveBypassOfflineCache) {
                val cachedPath = downloadManager.getLocalCachedPath(activeTrack.id, activeTrack.durationMs)
                    ?: resolveValidatedCachedFilePath(activeTrack)
                if (!cachedPath.isNullOrBlank()) {
                    activeStreamWasUnverifiedFallback = false
                    startPlaybackOnMedia3(
                        requestId = requestId,
                        track = activeTrack,
                        mediaUriString = cachedPath,
                        isLocalFile = true,
                        qualityBadge = "离线",
                        providerName = "离线缓存",
                        startPositionMs = pendingResumePositionMs
                    )
                    return@launch
                }
            }

            // 3. Resolve online stream via LX QuickJS custom sources (priority-aware + time-bounded)
            val settings: AppSettings = settingsFlow().first()
            val qualityDecision = if (effectiveQualityOverride != null) {
                EffectiveQualityDecision(effectiveQualityOverride, downgradedForCellular = false)
            } else {
                decideEffectiveQuality(settings)
            }
            val targetQuality = qualityDecision.quality
            val streamResult = userApiManager.resolveStream(
                track = activeTrack,
                preferredQuality = targetQuality,
                allowCrossPlatformFallback = settings.autoFallbackSource,
                preferredSourceId = effectivePreferredSourceId,
                strictSourceLock = strictSourceLock,
                excludedTrackIds = failedTrackIdsForCurrentTrack.toSet(),
                excludedSourcePlatforms = failedSourcePlatformsForCurrentTrack.toSet(),
                excludedSourceTracks = failedSourceTracksForCurrentTrack.toSet()
            )
            if (requestId != playbackRequestId || !isActive) return@launch

            // Re-read latest queue item in case cover finished resolving in parallel
            val latestTrack = _state.value.queue.firstOrNull { it.id == track.id } ?: activeTrack

            streamResult.onSuccess { resolved ->
                activeStreamSourceId = resolved.sourceId
                activeStreamWasUnverifiedFallback = resolved.isUnverifiedProbeFallback
                activeResolvedTrackId = resolved.resolvedTrack.id
                activeResolvedPlatformCode = resolved.resolvedTrack.source.code
                activeResolvedTrack = resolved.resolvedTrack
                maybeLoadSupplementalLyricsForResolvedTrack(latestTrack, resolved.resolvedTrack)
                val actuallySwitchedSource = resolved.switchedSource ||
                    ((isRuntimeFallbackRetry || preserveExclusions) &&
                        previousActiveSourceId != null &&
                        resolved.sourceId != previousActiveSourceId)
                when {
                    resolved.switchedPlatform -> emitMessage("已自动换源至 ${resolved.resolvedTrack.source.shortLabel} · ${resolved.providerName}")
                    actuallySwitchedSource -> emitMessage("已自动切换至备用音源：${resolved.providerName}")
                }
                val qualityBadge = if (qualityDecision.downgradedForCellular) {
                    "${resolved.quality.badge} · 省流"
                } else {
                    resolved.quality.badge
                }
                startPlaybackOnMedia3(
                    requestId = requestId,
                    track = latestTrack,
                    mediaUriString = resolved.url,
                    qualityBadge = qualityBadge,
                    providerName = resolved.providerName,
                    sourceId = resolved.sourceId,
                    cacheKey = buildStreamCacheKey(
                        trackId = latestTrack.id,
                        resolvedTrackId = resolved.resolvedTrack.id,
                        sourceId = resolved.sourceId,
                        quality = resolved.quality,
                        sourceRevision = resolved.sourceRevision
                    ),
                    startPositionMs = pendingResumePositionMs
                )
            }.onFailure { err ->
                if (preserveExclusions) {
                    // Exhausted all alternate sources/platforms during manual switch; clear exclusions so next tap starts fresh
                    failedSourcePlatformsForCurrentTrack.clear()
                    failedSourceTracksForCurrentTrack.clear()
                    failedTrackIdsForCurrentTrack.clear()
                }
                val liveIdx = _state.value.queue.indexOfFirst { it.id == latestTrack.id }
                    .takeIf { it >= 0 } ?: _state.value.currentIndex
                val isUnsupportedPlatformError = err is UserApiManager.UnsupportedSourcePlatformException
                val isWeakNetworkError = err is UserApiManager.WeakNetworkResolveException
                val disableAutoSkipForUnsupportedPlatform =
                    err is UserApiManager.UnsupportedSourcePlatformException && !err.allowCrossPlatformFallback
                handleAllSourcesFailed(
                    failedIndex = liveIdx,
                    failedTrack = latestTrack,
                    preserveExclusions = preserveExclusions,
                    allowAutoSkip = allowAutoSkipForCurrentLoad && !disableAutoSkipForUnsupportedPlatform && !strictSourceLock,
                    allowNetworkAutoResume = !disableAutoSkipForUnsupportedPlatform && !strictSourceLock,
                    resumePositionMs = resumePositionMs,
                    fallbackErrorMessage = err.message ?: "无法播放《${latestTrack.title}》",
                    preferFallbackErrorOnStop = isUnsupportedPlatformError || strictSourceLock || isWeakNetworkError,
                    isTransientNetworkFailure = isWeakNetworkError
                )
            }
        }
    }

    private fun handleAllSourcesFailed(
        failedIndex: Int,
        failedTrack: Track,
        preserveExclusions: Boolean,
        allowAutoSkip: Boolean = allowAutoSkipForCurrentLoad,
        allowNetworkAutoResume: Boolean = true,
        resumePositionMs: Long,
        fallbackErrorMessage: String?,
        preferFallbackErrorOnStop: Boolean = false,
        isTransientNetworkFailure: Boolean = false
    ) {
        val liveState = _state.value
        val hasReadySource = userApiManager.hasReadySource()
        val isNetworkConnected = networkAdvisor.isNetworkConnected()
        val decision = PlaybackRecoveryPolicy.decideAutoSkipOnFailure(
            trackTitle = failedTrack.title,
            isLocalTrack = failedTrack.isLocal,
            hasReadySource = hasReadySource,
            isNetworkConnected = isNetworkConnected,
            preserveExclusions = preserveExclusions,
            allowAutoSkip = allowAutoSkip,
            queueSize = liveState.queue.size,
            currentIndex = failedIndex,
            mode = liveState.repeatMode,
            autoSkippedIndices = autoSkippedTrackIndices,
            queueNavigator = queueNavigator,
            fallbackErrorMessage = fallbackErrorMessage,
            preferFallbackErrorOnStop = preferFallbackErrorOnStop,
            isTransientNetworkFailure = isTransientNetworkFailure
        )
        when (decision) {
            is AutoSkipDecision.SkipTo -> {
                clearPendingNetworkRecovery()
                cancelBufferingWatchdog()
                autoSkippedTrackIndices.add(failedIndex)
                if (liveState.repeatMode == RepeatMode.SHUFFLE) {
                    val navOut = queueNavigator.navigateNext(
                        queueSize = liveState.queue.size,
                        currentIndex = failedIndex,
                        mode = RepeatMode.SHUFFLE,
                        isAutoAdvance = true
                    )
                    if (navOut !is QueueNavigationOutcome.SwitchTo || navOut.targetIndex != decision.targetIndex) {
                        queueNavigator.onManualSelectIndex(
                            liveState.queue.size,
                            decision.targetIndex,
                            RepeatMode.SHUFFLE
                        )
                    }
                }
                emitMessage(decision.noticeMessage)
                _state.update { it.copy(currentIndex = decision.targetIndex).withNavCapabilities() }
                loadAndPlayIndex(decision.targetIndex, isAutoAdvance = true)
            }
            is AutoSkipDecision.Stop -> {
                val wasSuppressedBeforeStop = isErrorRecoverySuppressed
                autoSkippedTrackIndices.clear()
                cancelBufferingWatchdog()
                isAwaitingMediaLoad = false
                isRecoveringError = false
                isErrorRecoverySuppressed = true
                requiresFreshReloadOnPlay = true
                hasEnteredReadyForActiveMedia = false
                val shouldArmAutoResume = allowNetworkAutoResume &&
                    PlaybackRecoveryPolicy.shouldArmNetworkAutoResume(
                        isLocalTrack = failedTrack.isLocal,
                        hasReadySource = hasReadySource,
                        isNetworkConnected = isNetworkConnected,
                        isUserPausedOrSuppressed = wasSuppressedBeforeStop,
                        preserveExclusions = preserveExclusions || preserveExclusionsForCurrentLoad
                    )
                val finalNotice = if (shouldArmAutoResume) {
                    armPendingNetworkRecovery(
                        PendingNetworkRecovery(
                            trackId = failedTrack.id,
                            queueIndex = failedIndex,
                            resumePositionMs = resumePositionMs,
                            armedAtMs = elapsedRealtimeMs()
                        )
                    )
                    "网络波动导致播放中断，2 分钟内恢复网络将自动续播"
                } else {
                    clearPendingNetworkRecovery()
                    decision.noticeMessage
                }
                mediaController?.takeIf { it.isConnected }?.let { ctrl ->
                    runCatching { ctrl.stop() }
                }
                _progress.update { it.copy(positionMs = resumePositionMs) }
                _state.update {
                    it.copy(
                        isBuffering = false,
                        isPlaying = false,
                        positionMs = resumePositionMs
                    )
                }
                if (!skipInitSideEffects) PlaybackService.clearTransitionProjection(refreshSession = true)
                clearFgsHandoffGuard(refreshNotification = true)
                _events.tryEmit(
                    PlayerUiEvent(
                        message = finalNotice,
                        actionLabel = if (decision.promptImportSource) "导入音源" else null,
                        openSourceManager = decision.promptImportSource
                    )
                )
            }
        }
    }

    private fun resolveCoverAsync(index: Int, track: Track) {
        coverJob?.cancel()
        coverJob = scope.launch {
            val resolvedCover = withContext(Dispatchers.IO) {
                runCatching { musicAggregator.resolveCoverIfNeeded(track) }.getOrNull()
            }
            if (!isActive) return@launch
            if (!resolvedCover.isNullOrBlank() && resolvedCover != track.coverUrl) {
                val updated = track.copy(coverUrl = resolvedCover)
                _state.update { st ->
                    val targetIdx = if (index in st.queue.indices && st.queue[index].id == track.id) {
                        index
                    } else {
                        st.queue.indexOfFirst { it.id == track.id }
                    }
                    if (targetIdx < 0) {
                        st
                    } else {
                        val mutable = st.queue.toMutableList()
                        mutable[targetIdx] = updated
                        st.copy(queue = mutable)
                    }
                }
                if (_state.value.currentTrack?.id == track.id) {
                    extractAmbientPaletteAsync(resolvedCover)
                }
            }
        }
    }

    private fun buildMediaItem(track: Track, mediaUri: Uri, cacheKey: String?): MediaItem {
        val metadata = MediaMetadata.Builder()
            .setTitle(track.title)
            .setArtist(track.artist)
            .setAlbumTitle(track.album)
            .apply {
                track.coverUrl?.takeIf { it.isNotBlank() }?.let { setArtworkUri(Uri.parse(it)) }
            }
            .build()

        return MediaItem.Builder()
            .setMediaId(track.id)
            .setUri(mediaUri)
            .apply {
                if (!cacheKey.isNullOrBlank()) setCustomCacheKey(cacheKey)
            }
            .setMediaMetadata(metadata)
            .build()
    }

    private suspend fun startPlaybackOnMedia3(
        requestId: Long,
        track: Track,
        mediaUriString: String,
        isLocalFile: Boolean = false,
        qualityBadge: String,
        providerName: String,
        sourceId: String? = null,
        cacheKey: String? = null,
        startPositionMs: Long = 0L
    ) {
        val testCallback = onStartPlaybackForTesting
        if (testCallback != null) {
            if (requestId != playbackRequestId || activeExpectedMediaId != track.id) {
                return
            }
            activeExpectedMediaId = track.id
            activeStreamSourceId = sourceId
            activeCacheKey = cacheKey
            requiresFreshReloadOnPlay = false
            hasEnteredReadyForActiveMedia = true
            pendingResumePositionMs = startPositionMs
            isAwaitingMediaLoad = false
            isRecoveringError = false
            _progress.update { it.copy(positionMs = startPositionMs) }
            _state.update {
                it.copy(
                    activeQualityBadge = qualityBadge,
                    activeProviderName = providerName,
                    activeStreamSourceId = sourceId,
                    positionMs = startPositionMs,
                    isPlaying = true,
                    isBuffering = false
                )
            }
            persistCursorAsync(force = true, livePosOverride = startPositionMs, liveDurOverride = _state.value.durationMs)
            testCallback(
                PlaybackStartDispatchForTesting(
                    track = track,
                    mediaUri = mediaUriString,
                    qualityBadge = qualityBadge,
                    providerName = providerName,
                    sourceId = sourceId,
                    cacheKey = cacheKey,
                    startPositionMs = startPositionMs
                )
            )
            return
        }

        val controller = ensureController() ?: run {
            if (requestId == playbackRequestId) {
                isAwaitingMediaLoad = false
                isRecoveringError = false
                isErrorRecoverySuppressed = true
                requiresFreshReloadOnPlay = true
                hasEnteredReadyForActiveMedia = false
                _state.update { it.copy(isBuffering = false, isPlaying = false) }
                if (!skipInitSideEffects) PlaybackService.clearTransitionProjection(refreshSession = true)
                clearFgsHandoffGuard(refreshNotification = true)
            }
            return
        }
        if (requestId != playbackRequestId || activeExpectedMediaId != track.id) {
            return
        }

        if (!cacheKey.isNullOrBlank()) {
            withContext(Dispatchers.IO) {
                mediaCacheManager.evictIfSuspectedPreview(cacheKey, track.durationMs)
            }
            if (requestId != playbackRequestId || activeExpectedMediaId != track.id) {
                return
            }
        }

        val mediaUri = if (isLocalFile) Uri.fromFile(File(mediaUriString)) else Uri.parse(mediaUriString)
        val mediaItem = buildMediaItem(track, mediaUri, cacheKey)

        activeExpectedMediaId = track.id
        activeStreamSourceId = sourceId
        activeCacheKey = cacheKey
        requiresFreshReloadOnPlay = false
        hasEnteredReadyForActiveMedia = false
        pendingResumePositionMs = startPositionMs

        _state.update {
            it.copy(
                activeQualityBadge = qualityBadge,
                activeProviderName = providerName,
                activeStreamSourceId = sourceId,
                positionMs = startPositionMs
            )
        }

        controller.repeatMode = if (_state.value.repeatMode == RepeatMode.SINGLE_LOOP) {
            Player.REPEAT_MODE_ONE
        } else {
            Player.REPEAT_MODE_OFF
        }
        if (startPositionMs > 0L) {
            controller.setMediaItem(mediaItem, startPositionMs)
        } else {
            controller.setMediaItem(mediaItem)
        }
        controller.prepare()
        controller.play()

        // Arm FGS handoff guard BEFORE clearing awaiting flags so async Binder IPC to PlaybackService
        // can never drop FGS on API 31+ before ExoPlayer enters active playback.
        armFgsHandoffGuard()
        isAwaitingMediaLoad = false
        isRecoveringError = false
        val matchesNewTrack = controller.currentMediaItem?.mediaId == track.id
        if (matchesNewTrack) {
            when {
                controller.playerError != null -> {
                    requiresFreshReloadOnPlay = true
                    _state.update { it.copy(isPlaying = false, isBuffering = false) }
                    clearFgsHandoffGuard(refreshNotification = true)
                }
                controller.playbackState == Player.STATE_READY -> {
                    val rawDur = controller.duration
                    if (maybeRecoverFromSuspectedPreviewDuration(controller, rawDur)) {
                        return
                    }
                    val dur = rawDur.takeIf { it > 0L } ?: _state.value.durationMs
                    val livePlaying = controller.isPlaying
                    if (livePlaying) {
                        hasEnteredReadyForActiveMedia = true
                    }
                    clearFgsHandoffGuard(refreshNotification = false)
                    _progress.update { it.copy(durationMs = dur) }
                    _state.update {
                        it.copy(
                            isPlaying = livePlaying,
                            isBuffering = false,
                            durationMs = dur
                        )
                    }
                    if (livePlaying) {
                        anchorActiveListeningSessionIfPlaying(track, controller, positionMs = startPositionMs)
                    }
                }
                controller.isPlaying -> {
                    hasEnteredReadyForActiveMedia = true
                    clearFgsHandoffGuard(refreshNotification = false)
                    _state.update { it.copy(isPlaying = true, isBuffering = false) }
                    anchorActiveListeningSessionIfPlaying(track, controller, positionMs = startPositionMs)
                }
            }
        }
        syncBufferingWatchdog(controller)
        persistCursorAsync(force = true)

        withContext(Dispatchers.IO) {
            libraryRepository.recordPlay(track)
        }
    }

    internal fun maybeLoadSupplementalLyricsForResolvedTrack(track: Track, resolvedTrack: Track?) {
        if (resolvedTrack != null &&
            lyricsLoadedForTrackId != track.id &&
            resolvedTrack.id != track.id &&
            lyricJob?.isActive != true
        ) {
            loadLyricsAsync(track, resolvedTrack = resolvedTrack)
        }
    }

    private fun loadLyricsAsync(track: Track, resolvedTrack: Track? = null) {
        lyricJob?.cancel()
        if (lyricsLoadedForTrackId != track.id) {
            lyricsLoadedForTrackId = null
        }
        lyricJob = scope.launch {
            if (_state.value.lyrics.isEmpty) {
                _state.update { it.copy(isLoadingLyrics = true) }
            }
            val parsed = withContext(Dispatchers.IO) {
                try {
                    musicAggregator.fetchLyrics(track, resolvedTrack = resolvedTrack)
                } catch (ce: CancellationException) {
                    throw ce
                } catch (_: Throwable) {
                    null
                }
            }
            if (!isActive || _state.value.currentTrack?.id != track.id) return@launch
            if (parsed != null && !parsed.isEmpty) {
                lyricsLoadedForTrackId = track.id
                _state.update { it.copy(lyrics = parsed, isLoadingLyrics = false) }
                return@launch
            }

            // Scenario B: resolveStream succeeded with a cross-platform track while initial lyric fetch was in flight
            val latestResolved = activeResolvedTrack
            if (latestResolved != null &&
                latestResolved.id != track.id &&
                latestResolved.id != resolvedTrack?.id
            ) {
                val retryParsed = withContext(Dispatchers.IO) {
                    try {
                        musicAggregator.fetchLyrics(track, resolvedTrack = latestResolved)
                    } catch (ce: CancellationException) {
                        throw ce
                    } catch (_: Throwable) {
                        null
                    }
                }
                if (!isActive || _state.value.currentTrack?.id != track.id) return@launch
                if (retryParsed != null && !retryParsed.isEmpty) {
                    lyricsLoadedForTrackId = track.id
                    _state.update { it.copy(lyrics = retryParsed, isLoadingLyrics = false) }
                    return@launch
                }
            }

            if (_state.value.lyrics.isEmpty) {
                _state.update { it.copy(lyrics = ParsedLyrics(), isLoadingLyrics = false) }
            } else {
                _state.update { it.copy(isLoadingLyrics = false) }
            }
        }
    }

    private fun extractAmbientPaletteAsync(coverUrl: String?) {
        paletteJob?.cancel()
        if (coverUrl.isNullOrBlank()) {
            _state.update { it.copy(ambientPalette = AmbientPalette()) }
            return
        }
        paletteJob = scope.launch(Dispatchers.IO) {
            val bitmap: Bitmap? = try {
                val request = ImageRequest.Builder(context)
                    .data(coverUrl)
                    .allowHardware(false)
                    .memoryCachePolicy(CachePolicy.DISABLED)
                    .size(96)
                    .build()
                val result = imageLoader.execute(request) as? SuccessResult
                (result?.drawable as? BitmapDrawable)?.bitmap
            } catch (ce: CancellationException) {
                throw ce
            } catch (_: Throwable) {
                null
            }
            if (!isActive || bitmap == null) return@launch

            val palette = withContext(Dispatchers.Default) {
                runCatching { Palette.from(bitmap).maximumColorCount(12).generate() }.getOrNull()
            }
            if (!isActive || palette == null) return@launch
            if (_state.value.currentTrack?.coverUrl != coverUrl) return@launch

            val primaryInt = clampAmbientLightness(
                palette.getDarkVibrantColor(
                    palette.getDarkMutedColor(
                        palette.getDominantColor(0xFF1E3A5F.toInt())
                    )
                ),
                minL = 0.12f,
                maxL = 0.34f
            )
            val secondaryInt = clampAmbientLightness(
                palette.getMutedColor(
                    palette.getDarkMutedColor(0xFF312E81.toInt())
                ),
                minL = 0.12f,
                maxL = 0.34f
            )
            val accentInt = clampAmbientLightness(
                palette.getVibrantColor(
                    palette.getLightVibrantColor(0xFF38BDF8.toInt())
                ),
                minL = 0.62f,
                maxL = 0.78f
            )
            _state.update {
                if (it.currentTrack?.coverUrl != coverUrl) {
                    it
                } else {
                    it.copy(
                        ambientPalette = AmbientPalette(
                            primary = Color(primaryInt),
                            secondary = Color(secondaryInt),
                            accent = Color(accentInt)
                        )
                    )
                }
            }
        }
    }

    private fun clampAmbientLightness(colorInt: Int, minL: Float, maxL: Float): Int {
        val hsl = FloatArray(3)
        androidx.core.graphics.ColorUtils.colorToHSL(colorInt, hsl)
        hsl[2] = hsl[2].coerceIn(minL, maxL)
        return androidx.core.graphics.ColorUtils.HSLToColor(hsl)
    }

    private fun startProgressTicker() {
        // Event-driven ticker: sleeps with 0% CPU wakeup while paused; polls every 300ms only when playing
        scope.launch {
            _state.map { it.isPlaying }.distinctUntilChanged().collectLatest { playing ->
                if (!playing) return@collectLatest
                while (isActive) {
                    val ctrl = mediaController
                    if (ctrl != null &&
                        ctrl.isConnected &&
                        !isAwaitingMediaLoad &&
                        ctrl.mediaItemCount > 0 &&
                        ctrl.currentMediaItem?.mediaId == activeExpectedMediaId
                    ) {
                        val rawDur = ctrl.duration
                        if (rawDur > 0L && maybeRecoverFromSuspectedPreviewDuration(ctrl, rawDur)) {
                            delay(300L)
                            continue
                        }
                        val pos = ctrl.currentPosition.coerceAtLeast(0L)
                        val dur = rawDur.takeIf { it > 0L }
                            ?: _progress.value.durationMs.takeIf { it > 0L }
                            ?: _state.value.durationMs
                        pendingResumePositionMs = pos
                        val curProg = _progress.value
                        if (pos != curProg.positionMs || dur != curProg.durationMs) {
                            _progress.value = curProg.copy(positionMs = pos, durationMs = dur)
                        }
                        persistCursorAsync(force = false, livePosOverride = pos, liveDurOverride = dur)

                        // Once playback progresses stably by 8s after a recovery, restore fresh retry budget
                        if ((runtimeRetryCount > 0 || preserveExclusionsForCurrentLoad) &&
                            pos >= lastRecoveryStartPositionMs + STABLE_PLAYBACK_RESET_DELTA_MS
                        ) {
                            runtimeRetryCount = 0
                            preserveExclusionsForCurrentLoad = false
                            failedSourcePlatformsForCurrentTrack.clear()
                            failedSourceTracksForCurrentTrack.clear()
                            failedTrackIdsForCurrentTrack.clear()
                        }

                        // Pre-resolve the next track in the final 20s so transitions happen gaplessly
                        // inside ExoPlayer (0 wasted data if skipped early, never enters STATE_ENDED)
                        val st = _state.value
                        val curTrack = st.currentTrack
                        if (ctrl.isPlaying && curTrack != null && curTrack.id == activeExpectedMediaId) {
                            val ledgerTrack = if (dur > 0L && dur != curTrack.durationMs) {
                                curTrack.copy(durationMs = dur)
                            } else {
                                curTrack
                            }
                            val settled = listeningTracker.onPlayingTick(
                                track = ledgerTrack,
                                nowMonotonicMs = elapsedRealtimeMs(),
                                nowEpochMs = System.currentTimeMillis(),
                                positionMs = pos
                            )
                            if (settled != null) {
                                recordListeningEventAsync(settled)
                            }
                        }
                        if (curTrack != null &&
                            st.repeatMode != RepeatMode.SINGLE_LOOP &&
                            st.queue.size > 1 &&
                            dur >= MIN_TRACK_DURATION_FOR_PRELOAD_MS &&
                            (dur - pos) in 1_000L..PRELOAD_WINDOW_MS &&
                            preloadAttemptedForTrackId != curTrack.id &&
                            preloadJob?.isActive != true
                        ) {
                            schedulePreloadNextTrack(curTrack.id, st)
                        }
                    }
                    delay(300L)
                }
            }
        }
    }

    fun emitMessage(message: String) {
        _events.tryEmit(PlayerUiEvent(message))
    }

    internal fun seedPlaybackStateForTesting(
        state: PlayerState,
        lockedSourceId: String? = null,
        activeSourceId: String? = state.activeStreamSourceId,
        activeResolvedTrack: Track? = null,
        lyricsLoadedForTrackId: String? = null,
        hasEnteredReady: Boolean = false
    ) {
        _state.value = state
        _progress.value = PlaybackProgress(positionMs = state.positionMs, durationMs = state.durationMs)
        this.activeExpectedMediaId = state.currentTrack?.id
        this.activeStreamSourceId = activeSourceId
        this.lockedSourceIdForCurrentTrack = lockedSourceId
        this.activeResolvedTrack = activeResolvedTrack
        this.activeResolvedTrackId = activeResolvedTrack?.id
        this.activeResolvedPlatformCode = activeResolvedTrack?.source?.code
        this.lyricsLoadedForTrackId = lyricsLoadedForTrackId
        this.hasEnteredReadyForActiveMedia = hasEnteredReady
    }

    internal fun hasEnteredReadyForActiveMediaForTesting(): Boolean = hasEnteredReadyForActiveMedia

    internal fun invokeLoadLyricsForTesting(track: Track, resolvedTrack: Track? = null) {
        loadLyricsAsync(track, resolvedTrack = resolvedTrack)
    }

    internal suspend fun awaitManualSwitchForTesting() {
        manualSwitchJob?.join()
    }

    internal suspend fun awaitLyricJobForTesting() {
        lyricJob?.join()
    }

    internal suspend fun restoreSessionOnLaunchForTesting() {
        restoreLastSessionAsync().join()
        launchAutoPlayJob?.join()
        resolveJob?.join()
    }

    internal suspend fun awaitLaunchAutoPlayForTesting() {
        launchAutoPlayJob?.join()
        resolveJob?.join()
    }

    internal fun hasHandledLaunchAutoPlayForTesting(): Boolean = hasHandledLaunchAutoPlay

    internal fun getLockedSourceIdForTesting(): String? = lockedSourceIdForCurrentTrack

    internal fun getLyricsLoadedForTrackIdForTesting(): String? = lyricsLoadedForTrackId

    internal fun getActiveResolvedTrackForTesting(): Track? = activeResolvedTrack
}
