package com.lxpure.music.core.player

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.drawable.BitmapDrawable
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.OptIn
import androidx.core.graphics.drawable.toBitmap
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.DeviceInfo
import androidx.media3.common.FlagSet
import androidx.media3.common.ForwardingPlayer
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Metadata
import androidx.media3.common.ParserException
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.text.Cue
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.BitmapLoader
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSourceException
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.Loader
import androidx.media3.session.CommandButton
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaNotification
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import com.google.common.collect.ImmutableList
import android.os.Bundle
import coil.ImageLoader
import coil.request.CachePolicy
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import com.lxpure.music.LxPureApp
import com.lxpure.music.MainActivity
import com.lxpure.music.core.userapi.LxQuickJsRuntime
import com.lxpure.music.domain.model.Track
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import java.io.FileNotFoundException

internal data class TransitionProjection(
    val trackId: String,
    val mediaItem: MediaItem,
    val metadata: MediaMetadata,
    val positionMs: Long,
    val durationMs: Long
)

class PlaybackService : MediaSessionService() {
    companion object {
        private const val TAG = "PlaybackService"
        internal const val HINT_INTERNAL_CONTROLLER = "com.lxpure.music.INTERNAL_CONTROLLER"
        internal const val BUFFER_FOR_PLAYBACK_MS = 700
        internal const val MIN_BUFFER_MS = 30_000
        internal const val MAX_BUFFER_MS = 90_000
        internal const val BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS = 3_000
        internal const val TARGET_BUFFER_BYTES = 20 * 1024 * 1024
        private val mainHandler: Handler by lazy { Handler(Looper.getMainLooper()) }

        @Volatile
        private var activeInstance: PlaybackService? = null

        @Volatile
        private var pendingTransitionProjection: TransitionProjection? = null

        internal fun buildTransitionProjection(track: Track, positionMs: Long): TransitionProjection {
            val metadata = MediaMetadata.Builder()
                .setTitle(track.title)
                .setArtist(track.artist)
                .setAlbumTitle(track.album)
                .apply {
                    track.coverUrl
                        ?.takeIf { it.isNotBlank() }
                        ?.let { raw -> runCatching { Uri.parse(raw) }.getOrNull() }
                        ?.let { setArtworkUri(it) }
                }
                .build()
            val mediaItem = MediaItem.Builder()
                .setMediaId(track.id)
                .setMediaMetadata(metadata)
                .build()
            return TransitionProjection(
                trackId = track.id,
                mediaItem = mediaItem,
                metadata = metadata,
                positionMs = positionMs.coerceAtLeast(0L),
                durationMs = track.durationMs.coerceAtLeast(0L)
            )
        }

        /**
         * Immediately projects the target [track] onto MediaSession / Dynamic Island / Super Island
         * in BUFFERING state while its audio URL resolves asynchronously, silencing the old raw
         * ExoPlayer item without flashing "old song paused".
         */
        fun beginTransitionProjection(track: Track, positionMs: Long) {
            val projection = buildTransitionProjection(track, positionMs)
            pendingTransitionProjection = projection
            val runProject = {
                if (pendingTransitionProjection === projection) {
                    activeInstance?.applyTransitionProjection(projection)
                }
            }
            if (Looper.myLooper() == Looper.getMainLooper()) {
                runProject()
            } else {
                mainHandler.post { runProject() }
            }
        }

        /**
         * Clears any active [TransitionProjection] when an async load is cancelled, paused,
         * stopped, or fails terminally, optionally broadcasting the real underlying player state
         * back to MediaSession and system notifications.
         */
        fun clearTransitionProjection(refreshSession: Boolean = true) {
            pendingTransitionProjection = null
            val runClear = {
                activeInstance?.clearTransitionProjectionInternal(refreshSession = refreshSession)
            }
            if (Looper.myLooper() == Looper.getMainLooper()) {
                runClear()
            } else {
                mainHandler.post { runClear() }
            }
        }

        /**
         * Silently pauses the underlying ExoPlayer during an async track transition
         * without clearing MediaItems, cancelling the notification, or cancelling PlayerController's
         * pending resolution. Keeps the mediaPlayback foreground service continuously intact.
         */
        fun silenceForTransition() {
            val runSilence = {
                val service = activeInstance
                val transitioning = (service?.application as? LxPureApp)
                    ?.container?.playerController?.isTransitioningOrRecovering() == true
                service?.exoPlayerRef?.let { player ->
                    if (transitioning && player.playWhenReady) {
                        player.pause()
                    }
                }
            }
            if (Looper.myLooper() == Looper.getMainLooper()) {
                runSilence()
            } else {
                mainHandler.post { runSilence() }
            }
        }

        /**
         * Re-evaluates foreground service / notification state after an async transition finishes
         * with a terminal error or explicit queue clear so foreground is cleanly released.
         */
        @OptIn(UnstableApi::class)
        fun refreshNotificationIfNeeded() {
            val runRefresh = {
                activeInstance?.let { service ->
                    service.mediaSession?.let { session ->
                        service.onUpdateNotification(session, false)
                    }
                }
            }
            if (Looper.myLooper() == Looper.getMainLooper()) {
                runRefresh()
            } else {
                mainHandler.post { runRefresh() }
            }
        }

        /**
         * Propagates updated queue navigation capabilities (canSkipPrevious / canSkipNext / hasQueue)
         * to MediaSession & system notifications after `_state` commits.
         */
        fun refreshAvailableCommands() {
            mainHandler.post {
                activeInstance?.notifyAvailableCommandsChanged?.invoke()
            }
        }
    }

    private var mediaSession: MediaSession? = null
    private var exoPlayerRef: ExoPlayer? = null
    private var forwardingPlayerRef: PlaybackForwardingPlayer? = null
    private var wrappedListenersRef: java.util.IdentityHashMap<Player.Listener, Player.Listener>? = null
    private var bitmapLoaderRef: CoilBitmapLoader? = null
    private var activeTransitionProjection: TransitionProjection? = null
    private var notifyAvailableCommandsChanged: (() -> Unit)? = null
    private val foregroundRecheckRunnables: List<Runnable> =
        PlaybackRecoveryPolicy.FOREGROUND_RECHECK_DELAYS_AFTER_PLAY_MS.map { Runnable { maybeForceForegroundAfterPlay() } }

    /**
     * Every external Play (notification, lock screen, Bluetooth, SystemUI binder) may come with a
     * pending `startForegroundService()` that must be honored within ~10s. Media3 only refreshes
     * the notification on state diffs, so re-check shortly after the request (after its internal
     * notification controller has caught up) and force its own notification into foreground.
     */
    private fun scheduleForegroundRecheckAfterPlay() {
        PlaybackRecoveryPolicy.FOREGROUND_RECHECK_DELAYS_AFTER_PLAY_MS.forEachIndexed { i, delayMs ->
            val r = foregroundRecheckRunnables[i]
            mainHandler.removeCallbacks(r)
            mainHandler.postDelayed(r, delayMs)
        }
    }

    @OptIn(UnstableApi::class)
    private fun maybeForceForegroundAfterPlay() {
        val session = mediaSession ?: return
        val player = forwardingPlayerRef ?: return
        if (!PlaybackRecoveryPolicy.shouldForceForegroundAfterPlayRequest(
                isPlaybackOngoing = isPlaybackOngoing,
                playWhenReady = player.playWhenReady,
                playbackState = player.playbackState,
                hasPresentableMedia = !player.currentTimeline.isEmpty
            )
        ) {
            return
        }
        updateNotificationFromService(session, true)
    }

    private fun handleForegroundStartNotAllowed(origin: String, error: Throwable?) {
        Log.w(TAG, "Foreground service start not allowed ($origin); notification posted without foreground", error)
    }

    private fun isForegroundStartNotAllowed(error: Throwable): Boolean =
        generateSequence<Class<*>>(error.javaClass) { it.superclass }.any { cls ->
            PlaybackRecoveryPolicy.isForegroundServiceStartNotAllowedClass(cls.name, android.os.Build.VERSION.SDK_INT)
        }

    @OptIn(UnstableApi::class)
    private fun broadcastForwardingPlayerState(
        forwardingPlayer: PlaybackForwardingPlayer,
        wrappedListeners: java.util.IdentityHashMap<Player.Listener, Player.Listener>,
        timeline: Timeline,
        mediaItem: MediaItem?,
        metadata: MediaMetadata,
        playbackState: Int,
        playWhenReady: Boolean,
        isPlaying: Boolean
    ) {
        val listenersSnapshot = synchronized(wrappedListeners) { wrappedListeners.keys.toList() }
        val events = Player.Events(
            FlagSet.Builder()
                .addAll(
                    Player.EVENT_TIMELINE_CHANGED,
                    Player.EVENT_MEDIA_ITEM_TRANSITION,
                    Player.EVENT_MEDIA_METADATA_CHANGED,
                    Player.EVENT_PLAYBACK_STATE_CHANGED,
                    Player.EVENT_PLAY_WHEN_READY_CHANGED,
                    Player.EVENT_IS_PLAYING_CHANGED,
                    Player.EVENT_IS_LOADING_CHANGED
                )
                .build()
        )
        val isLoading = forwardingPlayer.isLoading
        for (listener in listenersSnapshot) {
            val stillRegistered = synchronized(wrappedListeners) { wrappedListeners.containsKey(listener) }
            if (!stillRegistered) continue
            listener.onTimelineChanged(timeline, Player.TIMELINE_CHANGE_REASON_PLAYLIST_CHANGED)
            listener.onMediaItemTransition(mediaItem, Player.MEDIA_ITEM_TRANSITION_REASON_PLAYLIST_CHANGED)
            listener.onMediaMetadataChanged(metadata)
            listener.onPlaybackStateChanged(playbackState)
            listener.onPlayWhenReadyChanged(playWhenReady, Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
            listener.onIsPlayingChanged(isPlaying)
            listener.onIsLoadingChanged(isLoading)
            listener.onEvents(forwardingPlayer, events)
        }
    }

    @OptIn(UnstableApi::class)
    private fun applyTransitionProjection(projection: TransitionProjection) {
        activeTransitionProjection = projection
        exoPlayerRef?.let { player ->
            if (player.playWhenReady) {
                player.pause()
            }
        }
        val fp = forwardingPlayerRef
        val listeners = wrappedListenersRef
        if (fp != null && listeners != null) {
            broadcastForwardingPlayerState(
                forwardingPlayer = fp,
                wrappedListeners = listeners,
                timeline = fp.currentTimeline,
                mediaItem = projection.mediaItem,
                metadata = projection.metadata,
                playbackState = Player.STATE_BUFFERING,
                playWhenReady = true,
                isPlaying = false
            )
        }
        mediaSession?.let { updateNotificationFromService(it, isPlaybackOngoing) }
    }

    @OptIn(UnstableApi::class)
    private fun clearTransitionProjectionInternal(refreshSession: Boolean) {
        val hadProjection = activeTransitionProjection != null
        activeTransitionProjection = null
        pendingTransitionProjection = null
        if (hadProjection && refreshSession) {
            val fp = forwardingPlayerRef
            val listeners = wrappedListenersRef
            if (fp != null && listeners != null) {
                broadcastForwardingPlayerState(
                    forwardingPlayer = fp,
                    wrappedListeners = listeners,
                    timeline = fp.currentTimeline,
                    mediaItem = fp.currentMediaItem,
                    metadata = fp.mediaMetadata,
                    playbackState = fp.playbackState,
                    playWhenReady = fp.playWhenReady,
                    isPlaying = fp.isPlaying
                )
            }
            mediaSession?.let { onUpdateNotification(it, false) }
        }
    }

    @OptIn(UnstableApi::class)
    override fun onCreate() {
        super.onCreate()
        activeInstance = this
        val app = application as LxPureApp

        val okHttpFactory = OkHttpDataSource.Factory(app.container.streamHttpClient)
            .setUserAgent(LxQuickJsRuntime.CHROME_USER_AGENT)
        val upstreamFactory = DefaultDataSource.Factory(this, okHttpFactory)
        // Disk-backed 300 MB LRU cache: replays, loops, and seek-backs consume 0 mobile data
        val cachedDataSourceFactory = app.container.mediaCacheManager.wrapWithAudioCache(upstreamFactory)

        // Fail immediately on deterministic HTTP 401/403/404/410/416 and cap transient network retries
        // to 2 fast attempts (0.5s, 1.0s) so dead CDNs trigger source fallback in <2s instead of stalling 10-90s.
        val mediaSourceFactory = DefaultMediaSourceFactory(cachedDataSourceFactory)
            .setLoadErrorHandlingPolicy(FastFailLoadErrorHandlingPolicy())

        // Anti-jitter load control: 700ms fast start, 30s-90s anti-jitter buffer, capped at 20 MB RAM
        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMs(
                /* minBufferMs = */ MIN_BUFFER_MS,
                /* maxBufferMs = */ MAX_BUFFER_MS,
                /* bufferForPlaybackMs = */ BUFFER_FOR_PLAYBACK_MS,
                /* bufferForPlaybackAfterRebufferMs = */ BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS
            )
            .setTargetBufferBytes(TARGET_BUFFER_BYTES)
            .setPrioritizeTimeOverSizeThresholds(false)
            .build()

        val audioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
            .build()

        val exoPlayer = ExoPlayer.Builder(this)
            .setMediaSourceFactory(mediaSourceFactory)
            .setLoadControl(loadControl)
            .setAudioAttributes(audioAttributes, true)
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .build()
        exoPlayerRef = exoPlayer

        val pending = pendingTransitionProjection
        if (pending != null && app.container.playerController.isTransitioningOrRecovering()) {
            activeTransitionProjection = pending
        } else {
            pendingTransitionProjection = null
        }

        // Bridge system/Bluetooth/Lock-Screen controls directly to our queue controller and intercept
        // ExoPlayer's raw onAvailableCommandsChanged so shrinking 2->1 preloaded items never strips Next.
        val wrappedListeners = java.util.IdentityHashMap<Player.Listener, Player.Listener>()
        wrappedListenersRef = wrappedListeners
        fun computeForwardingCommands(base: Player.Commands): Player.Commands {
            val pc = app.container.playerController
            val builder = base.buildUpon()
            if (pc.hasQueue()) {
                builder.add(Player.COMMAND_SEEK_TO_PREVIOUS)
                if (pc.hasPrevious()) {
                    builder.add(Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
                } else {
                    builder.remove(Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
                }
                if (pc.hasNext()) {
                    builder.add(Player.COMMAND_SEEK_TO_NEXT)
                    builder.add(Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
                } else {
                    builder.remove(Player.COMMAND_SEEK_TO_NEXT)
                    builder.remove(Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
                }
            } else {
                builder.remove(Player.COMMAND_SEEK_TO_PREVIOUS)
                builder.remove(Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
                builder.remove(Player.COMMAND_SEEK_TO_NEXT)
                builder.remove(Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
            }
            return builder.build()
        }

        val forwardingPlayer = PlaybackForwardingPlayer(
            basePlayer = exoPlayer,
            wrappedListeners = wrappedListeners,
            transformCommands = ::computeForwardingCommands,
            hasQueue = { app.container.playerController.hasQueue() },
            canSkipPrevious = { app.container.playerController.hasPrevious() },
            canSkipNext = { app.container.playerController.hasNext() },
            shouldDeferPrepareOrSeekToPlay = { app.container.playerController.shouldDeferPrepareOrSeekToPlay() },
            needsReloadForCurrentTrack = { app.container.playerController.needsReloadForCurrentTrack(exoPlayer) },
            onExternalPause = {
                val session = mediaSession
                val caller = session?.controllerForCurrentRequest
                val isInternalAppController = caller != null &&
                    caller.uid == android.os.Process.myUid() &&
                    caller.connectionHints.getBoolean(HINT_INTERNAL_CONTROLLER, false) &&
                    !session.isMediaNotificationController(caller)
                if (!isInternalAppController) {
                    app.container.playerController.onExternalPauseRequested()
                }
            },
            onExternalPlay = { app.container.playerController.onExternalPlayRequested() },
            onResumeOrReload = { app.container.playerController.resumeOrReloadCurrent() },
            onNext = { app.container.playerController.next() },
            onPrevious = { app.container.playerController.previous() },
            onPlayRequested = { scheduleForegroundRecheckAfterPlay() },
            getTransitionProjection = { activeTransitionProjection },
            onClearTransitionProjection = {
                pendingTransitionProjection = null
                activeTransitionProjection = null
            },
            onRefreshAfterProjectionCleared = {
                val fp = forwardingPlayerRef
                if (fp != null) {
                    broadcastForwardingPlayerState(
                        forwardingPlayer = fp,
                        wrappedListeners = wrappedListeners,
                        timeline = fp.currentTimeline,
                        mediaItem = fp.currentMediaItem,
                        metadata = fp.mediaMetadata,
                        playbackState = fp.playbackState,
                        playWhenReady = fp.playWhenReady,
                        isPlaying = fp.isPlaying
                    )
                }
                mediaSession?.let { onUpdateNotification(it, false) }
            }
        )
        forwardingPlayerRef = forwardingPlayer
        notifyAvailableCommandsChanged = {
            val listenersSnapshot = synchronized(wrappedListeners) { wrappedListeners.keys.toList() }
            val updatedCommands = forwardingPlayer.availableCommands
            for (listener in listenersSnapshot) {
                val stillRegistered = synchronized(wrappedListeners) { wrappedListeners.containsKey(listener) }
                if (stillRegistered) {
                    listener.onAvailableCommandsChanged(updatedCommands)
                }
            }
            // MediaNotificationManager on API 26-32 does not listen to onAvailableCommandsChanged;
            // explicitly re-trigger notification refresh while playback is active/prepared.
            if (isPlaybackOngoing || exoPlayer.playbackState != Player.STATE_IDLE || activeTransitionProjection != null) {
                mediaSession?.let { onUpdateNotification(it, false) }
            }
        }

        val sessionActivityIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val coilBitmapLoader = CoilBitmapLoader(applicationContext, app.container.imageLoader)
        bitmapLoaderRef = coilBitmapLoader

        mediaSession = MediaSession.Builder(this, forwardingPlayer)
            .setSessionActivity(sessionActivityIntent)
            .setBitmapLoader(coilBitmapLoader)
            .setCallback(object : MediaSession.Callback {
                @OptIn(UnstableApi::class)
                override fun onPlaybackResumption(
                    mediaSession: MediaSession,
                    controller: MediaSession.ControllerInfo
                ): ListenableFuture<MediaSession.MediaItemsWithStartPosition> {
                    return app.container.playerController.requestPlaybackResumption()
                }
            })
            .build()

        // Same notification (id 1001 / default channel) as Media3's default provider; only its
        // async artwork callback is guarded. That callback calls startForegroundService() from a
        // bitmap future (12-24 crash stack) and never passes through onUpdateNotification().
        val defaultNotificationProvider = DefaultMediaNotificationProvider.Builder(applicationContext).build()
        setMediaNotificationProvider(object : MediaNotification.Provider {
            override fun createNotification(
                mediaSession: MediaSession,
                customLayout: ImmutableList<CommandButton>,
                actionFactory: MediaNotification.ActionFactory,
                onNotificationChangedCallback: MediaNotification.Provider.Callback
            ): MediaNotification = defaultNotificationProvider.createNotification(
                mediaSession,
                customLayout,
                actionFactory
            ) { updated ->
                try {
                    onNotificationChangedCallback.onNotificationChanged(updated)
                } catch (e: IllegalStateException) {
                    if (!isForegroundStartNotAllowed(e)) throw e
                    handleForegroundStartNotAllowed("artworkCallback", e)
                }
            }

            override fun handleCustomCommand(session: MediaSession, action: String, extras: Bundle): Boolean =
                defaultNotificationProvider.handleCustomCommand(session, action, extras)
        })

        // Fires when Media3's own foreground request (e.g. its Android 12/12L play guard) is
        // rejected; Media3 then drops that play itself. Our override never swallows those.
        setListener(object : MediaSessionService.Listener {
            override fun onForegroundServiceStartNotAllowedException() {
                handleForegroundStartNotAllowed("media3", null)
            }
        })
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = mediaSession

    @OptIn(UnstableApi::class)
    override fun onUpdateNotification(session: MediaSession, startInForegroundRequired: Boolean) {
        val app = application as LxPureApp
        val controller = app.container.playerController
        val player = session.player
        val keepForeground = PlaybackRecoveryPolicy.shouldHoldForegroundDuringTransition(
            isPlaybackOngoing = isPlaybackOngoing,
            isTransitioningOrRecovering = controller.isTransitioningOrRecovering(),
            playbackState = player.playbackState,
            playWhenReady = player.playWhenReady,
            willAutoAdvanceOnEnd = controller.willAutoAdvanceOnEnd(),
            hasPlayerError = player.playerError != null,
            canAutoRecoverFromError = controller.canAutoRecoverFromError(),
            isAwaitingPlaybackStart = controller.isAwaitingPlaybackStart()
        )
        val hasPresentableMedia = !player.currentTimeline.isEmpty && player.playbackState != Player.STATE_IDLE
        if (!startInForegroundRequired && keepForeground) {
            if (hasPresentableMedia) {
                updateNotificationCatchingDenial(session, NotificationUpdateOrigin.SERVICE_ESCALATION)
            }
            return
        }
        // Media3-requested foreground must propagate a denial so onUpdateNotificationInternal can
        // report it and (on Android 12/12L) drop the play instead of playing without FGS.
        super.onUpdateNotification(session, startInForegroundRequired)
    }

    /**
     * Foreground update started by this service (escalation or forced recheck), which bypasses
     * Media3's internal catch: degrade to a plain notification instead of crashing.
     */
    @OptIn(UnstableApi::class)
    private fun updateNotificationCatchingDenial(session: MediaSession, origin: NotificationUpdateOrigin) {
        try {
            super.onUpdateNotification(session, true)
        } catch (e: IllegalStateException) {
            if (!PlaybackRecoveryPolicy.shouldSwallowForegroundDenial(origin) || !isForegroundStartNotAllowed(e)) throw e
            handleForegroundStartNotAllowed(origin.name, e)
            super.onUpdateNotification(session, false)
        }
    }

    /** Entry point for notification refreshes initiated by this service (not by Media3). */
    private fun updateNotificationFromService(session: MediaSession, startInForeground: Boolean) {
        if (startInForeground) {
            updateNotificationCatchingDenial(session, NotificationUpdateOrigin.SERVICE_DIRECT)
        } else {
            onUpdateNotification(session, false)
        }
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        val app = application as LxPureApp
        app.container.playerController.persistSnapshotNow()
        val player = mediaSession?.player
        val keepAlive = isPlaybackOngoing ||
            app.container.playerController.isTransitioningOrRecovering() ||
            app.container.playerController.isAwaitingPlaybackStart() ||
            (player != null &&
                player.playWhenReady &&
                player.playbackState != Player.STATE_IDLE &&
                player.playbackState != Player.STATE_ENDED &&
                player.mediaItemCount > 0)
        if (!keepAlive) {
            stopSelf()
        }
    }

    @OptIn(UnstableApi::class)
    override fun onDestroy() {
        runCatching {
            (application as? LxPureApp)?.container?.playerController?.persistSnapshotNow()
        }
        if (activeInstance === this) {
            activeInstance = null
        }
        foregroundRecheckRunnables.forEach { mainHandler.removeCallbacks(it) }
        clearListener()
        pendingTransitionProjection = null
        activeTransitionProjection = null
        notifyAvailableCommandsChanged = null
        forwardingPlayerRef = null
        wrappedListenersRef = null
        bitmapLoaderRef?.release()
        bitmapLoaderRef = null
        exoPlayerRef = null
        mediaSession?.run {
            player.release()
            release()
        }
        mediaSession = null
        super.onDestroy()
    }
}

private class ProjectedTimeline(
    private val projection: TransitionProjection
) : Timeline() {
    private val periodUid = "projected_${projection.trackId}"
    private val durationUs = if (projection.durationMs > 0L) {
        projection.durationMs * 1_000L
    } else {
        C.TIME_UNSET
    }

    override fun getWindowCount(): Int = 1

    override fun getWindow(
        windowIndex: Int,
        window: Window,
        defaultPositionProjectionUs: Long
    ): Window = window.set(
        /* uid = */ Window.SINGLE_WINDOW_UID,
        /* mediaItem = */ projection.mediaItem,
        /* manifest = */ null,
        /* presentationStartTimeMs = */ C.TIME_UNSET,
        /* windowStartTimeMs = */ C.TIME_UNSET,
        /* elapsedRealtimeEpochOffsetMs = */ C.TIME_UNSET,
        /* isSeekable = */ projection.durationMs > 0L,
        /* isDynamic = */ false,
        /* liveConfiguration = */ null,
        /* defaultPositionUs = */ projection.positionMs.coerceAtLeast(0L) * 1_000L,
        /* durationUs = */ durationUs,
        /* firstPeriodIndex = */ 0,
        /* lastPeriodIndex = */ 0,
        /* positionInFirstPeriodUs = */ 0L
    )

    override fun getPeriodCount(): Int = 1

    override fun getPeriod(
        periodIndex: Int,
        period: Period,
        setIds: Boolean
    ): Period = period.set(
        /* id = */ if (setIds) projection.trackId else null,
        /* uid = */ if (setIds) periodUid else null,
        /* windowIndex = */ 0,
        /* durationUs = */ durationUs,
        /* positionInWindowUs = */ 0L
    )

    override fun getIndexOfPeriod(uid: Any): Int =
        if (uid == periodUid) 0 else C.INDEX_UNSET

    override fun getUidOfPeriod(periodIndex: Int): Any = periodUid
}

@OptIn(UnstableApi::class)
internal class CoilBitmapLoader(
    private val context: Context,
    private val imageLoader: ImageLoader,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
) : BitmapLoader {

    override fun supportsMimeType(mimeType: String): Boolean =
        mimeType.startsWith("image/", ignoreCase = true)

    override fun decodeBitmap(data: ByteArray): ListenableFuture<Bitmap> {
        val future = SettableFuture.create<Bitmap>()
        scope.launch {
            try {
                val bitmap = BitmapFactory.decodeByteArray(data, 0, data.size)
                if (bitmap != null) {
                    future.set(bitmap)
                } else {
                    future.setException(IllegalArgumentException("Could not decode image data"))
                }
            } catch (t: Throwable) {
                future.setException(t)
            }
        }
        return future
    }

    override fun loadBitmap(uri: Uri): ListenableFuture<Bitmap> {
        val future = SettableFuture.create<Bitmap>()
        val job = scope.launch {
            try {
                val request = ImageRequest.Builder(context)
                    .data(uri)
                    .allowHardware(false)
                    .memoryCachePolicy(CachePolicy.ENABLED)
                    .diskCachePolicy(CachePolicy.ENABLED)
                    .size(512)
                    .build()
                val result = imageLoader.execute(request)
                val bitmap = (result as? SuccessResult)
                    ?.drawable
                    ?.let { drawable -> (drawable as? BitmapDrawable)?.bitmap ?: drawable.toBitmap() }
                if (bitmap != null) {
                    future.set(bitmap)
                } else {
                    future.setException(IllegalStateException("Failed to load artwork bitmap: $uri"))
                }
            } catch (ce: CancellationException) {
                future.cancel(false)
                throw ce
            } catch (t: Throwable) {
                future.setException(t)
            }
        }
        future.addListener(
            { if (future.isCancelled) job.cancel() },
            { r -> r.run() }
        )
        return future
    }

    fun release() {
        scope.cancel()
    }
}

@OptIn(UnstableApi::class)
internal class PlaybackForwardingPlayer(
    basePlayer: Player,
    private val wrappedListeners: java.util.IdentityHashMap<Player.Listener, Player.Listener> = java.util.IdentityHashMap(),
    private val transformCommands: (Player.Commands) -> Player.Commands = { it },
    private val hasQueue: () -> Boolean,
    private val canSkipPrevious: () -> Boolean,
    private val canSkipNext: () -> Boolean,
    private val shouldDeferPrepareOrSeekToPlay: () -> Boolean = { false },
    private val needsReloadForCurrentTrack: () -> Boolean = { false },
    private val onExternalPause: () -> Unit = {},
    private val onExternalPlay: () -> Unit = {},
    private val onResumeOrReload: () -> Unit = {},
    private val onNext: () -> Unit,
    private val onPrevious: () -> Unit,
    private val onPlayRequested: () -> Unit = {},
    private val getTransitionProjection: () -> TransitionProjection? = { null },
    private val onClearTransitionProjection: () -> Unit = {},
    private val onRefreshAfterProjectionCleared: () -> Unit = {}
) : ForwardingPlayer(basePlayer) {

    override fun addListener(listener: Player.Listener) {
        val proxy = synchronized(wrappedListeners) {
            wrappedListeners.getOrPut(listener) {
                CommandOverridingPlayerListener(
                    delegate = listener,
                    isTransitionProjected = { getTransitionProjection() != null },
                    transformCommands = transformCommands
                )
            }
        }
        super.addListener(proxy)
    }

    override fun removeListener(listener: Player.Listener) {
        val proxy = synchronized(wrappedListeners) {
            wrappedListeners.remove(listener)
        } ?: listener
        super.removeListener(proxy)
    }

    override fun getCurrentMediaItem(): MediaItem? =
        getTransitionProjection()?.mediaItem ?: super.getCurrentMediaItem()

    override fun getMediaMetadata(): MediaMetadata =
        getTransitionProjection()?.metadata ?: super.getMediaMetadata()

    override fun getPlaybackState(): Int =
        if (getTransitionProjection() != null) Player.STATE_BUFFERING else super.getPlaybackState()

    override fun getPlayWhenReady(): Boolean =
        if (getTransitionProjection() != null) true else super.getPlayWhenReady()

    override fun isPlaying(): Boolean =
        if (getTransitionProjection() != null) false else super.isPlaying()

    override fun isLoading(): Boolean =
        if (getTransitionProjection() != null) true else super.isLoading()

    override fun getCurrentPosition(): Long =
        getTransitionProjection()?.positionMs?.coerceAtLeast(0L) ?: super.getCurrentPosition()

    override fun getContentPosition(): Long =
        getTransitionProjection()?.positionMs?.coerceAtLeast(0L) ?: super.getContentPosition()

    override fun getBufferedPosition(): Long =
        getTransitionProjection()?.positionMs?.coerceAtLeast(0L) ?: super.getBufferedPosition()

    override fun getBufferedPercentage(): Int =
        if (getTransitionProjection() != null) 0 else super.getBufferedPercentage()

    override fun getDuration(): Long {
        val proj = getTransitionProjection() ?: return super.getDuration()
        return proj.durationMs.takeIf { it > 0L } ?: C.TIME_UNSET
    }

    override fun getContentDuration(): Long {
        val proj = getTransitionProjection() ?: return super.getContentDuration()
        return proj.durationMs.takeIf { it > 0L } ?: C.TIME_UNSET
    }

    override fun getCurrentTimeline(): Timeline =
        getTransitionProjection()?.let { ProjectedTimeline(it) } ?: super.getCurrentTimeline()

    override fun getCurrentMediaItemIndex(): Int =
        if (getTransitionProjection() != null) 0 else super.getCurrentMediaItemIndex()

    override fun getCurrentPeriodIndex(): Int =
        if (getTransitionProjection() != null) 0 else super.getCurrentPeriodIndex()

    override fun getMediaItemCount(): Int =
        if (getTransitionProjection() != null) 1 else super.getMediaItemCount()

    override fun getMediaItemAt(index: Int): MediaItem {
        val proj = getTransitionProjection()
        return if (proj != null && index == 0) proj.mediaItem else super.getMediaItemAt(index)
    }

    override fun getPlayerError(): PlaybackException? =
        if (getTransitionProjection() != null) null else super.getPlayerError()

    override fun getPlaybackSuppressionReason(): Int =
        if (getTransitionProjection() != null) Player.PLAYBACK_SUPPRESSION_REASON_NONE else super.getPlaybackSuppressionReason()

    override fun isPlayingAd(): Boolean =
        if (getTransitionProjection() != null) false else super.isPlayingAd()

    override fun getAvailableCommands(): Player.Commands =
        transformCommands(super.getAvailableCommands())

    override fun isCommandAvailable(command: Int): Boolean = when (command) {
        Player.COMMAND_SEEK_TO_PREVIOUS -> hasQueue()
        Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM -> canSkipPrevious()
        Player.COMMAND_SEEK_TO_NEXT,
        Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM -> canSkipNext()
        else -> super.isCommandAvailable(command)
    }

    override fun hasNextMediaItem(): Boolean = canSkipNext()
    override fun hasPreviousMediaItem(): Boolean = canSkipPrevious()

    override fun setMediaItem(mediaItem: MediaItem) {
        onClearTransitionProjection()
        super.setMediaItem(mediaItem)
    }

    override fun setMediaItem(mediaItem: MediaItem, startPositionMs: Long) {
        onClearTransitionProjection()
        super.setMediaItem(mediaItem, startPositionMs)
    }

    override fun setMediaItem(mediaItem: MediaItem, resetPosition: Boolean) {
        onClearTransitionProjection()
        super.setMediaItem(mediaItem, resetPosition)
    }

    override fun setMediaItems(mediaItems: MutableList<MediaItem>) {
        onClearTransitionProjection()
        super.setMediaItems(mediaItems)
    }

    override fun setMediaItems(mediaItems: MutableList<MediaItem>, resetPosition: Boolean) {
        onClearTransitionProjection()
        super.setMediaItems(mediaItems, resetPosition)
    }

    override fun setMediaItems(
        mediaItems: MutableList<MediaItem>,
        startIndex: Int,
        startPositionMs: Long
    ) {
        onClearTransitionProjection()
        super.setMediaItems(mediaItems, startIndex, startPositionMs)
    }

    override fun clearMediaItems() {
        val wasProjected = getTransitionProjection() != null
        onClearTransitionProjection()
        super.clearMediaItems()
        if (wasProjected) {
            onRefreshAfterProjectionCleared()
        }
    }

    override fun stop() {
        val wasProjected = getTransitionProjection() != null
        onClearTransitionProjection()
        super.stop()
        if (wasProjected) {
            onRefreshAfterProjectionCleared()
        }
    }

    override fun prepare() {
        if (shouldDeferPrepareOrSeekToPlay()) return
        super.prepare()
    }

    override fun seekTo(positionMs: Long) {
        if (getTransitionProjection() != null) return
        super.seekTo(positionMs)
    }

    override fun seekTo(mediaItemIndex: Int, positionMs: Long) {
        if (getTransitionProjection() != null) return
        super.seekTo(mediaItemIndex, positionMs)
    }

    override fun seekToDefaultPosition() {
        if (shouldDeferPrepareOrSeekToPlay()) return
        super.seekToDefaultPosition()
    }

    override fun setPlayWhenReady(playWhenReady: Boolean) {
        if (playWhenReady) play() else pause()
    }

    override fun pause() {
        val wasProjected = getTransitionProjection() != null
        onClearTransitionProjection()
        onExternalPause()
        super.pause()
        if (wasProjected) {
            onRefreshAfterProjectionCleared()
        }
    }

    override fun play() {
        if (needsReloadForCurrentTrack()) {
            onResumeOrReload()
        } else {
            onExternalPlay()
            super.play()
        }
        onPlayRequested()
    }

    override fun seekToNext() {
        onNext()
    }

    override fun seekToNextMediaItem() {
        onNext()
    }

    override fun seekToPrevious() {
        onPrevious()
    }

    override fun seekToPreviousMediaItem() {
        onPrevious()
    }
}

/**
 * Explicit forwarding proxy for [Player.Listener].
 *
 * IMPORTANT: Do NOT replace with Kotlin `by delegate`! Every method on Java interface
 * [Player.Listener] is a Java 8 `default` no-op method, and Kotlin interface delegation does NOT
 * generate forwarding stubs for Java `default` methods — using `by` silently swallows every
 * ExoPlayer callback (`onIsPlayingChanged`, `onPlaybackStateChanged`, `onMediaItemTransition`,
 * `onPlayerError`, etc.) except overridden ones.
 */
internal class CommandOverridingPlayerListener(
    private val delegate: Player.Listener,
    private val isTransitionProjected: () -> Boolean,
    private val transformCommands: (Player.Commands) -> Player.Commands
) : Player.Listener {

    constructor(
        delegate: Player.Listener,
        transformCommands: (Player.Commands) -> Player.Commands
    ) : this(
        delegate = delegate,
        isTransitionProjected = { false },
        transformCommands = transformCommands
    )

    override fun onEvents(player: Player, events: Player.Events) {
        if (isTransitionProjected()) return
        delegate.onEvents(player, events)
    }

    override fun onTimelineChanged(timeline: Timeline, reason: Int) {
        if (isTransitionProjected()) return
        delegate.onTimelineChanged(timeline, reason)
    }

    override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
        if (isTransitionProjected()) return
        delegate.onMediaItemTransition(mediaItem, reason)
    }

    override fun onTracksChanged(tracks: Tracks) =
        delegate.onTracksChanged(tracks)

    override fun onMediaMetadataChanged(mediaMetadata: MediaMetadata) {
        if (isTransitionProjected()) return
        delegate.onMediaMetadataChanged(mediaMetadata)
    }

    override fun onPlaylistMetadataChanged(mediaMetadata: MediaMetadata) =
        delegate.onPlaylistMetadataChanged(mediaMetadata)

    override fun onIsLoadingChanged(isLoading: Boolean) {
        if (isTransitionProjected()) return
        delegate.onIsLoadingChanged(isLoading)
    }

    @Deprecated("Deprecated in Java")
    @Suppress("DEPRECATION")
    override fun onLoadingChanged(isLoading: Boolean) {
        if (isTransitionProjected()) return
        delegate.onLoadingChanged(isLoading)
    }

    override fun onAvailableCommandsChanged(availableCommands: Player.Commands) =
        delegate.onAvailableCommandsChanged(transformCommands(availableCommands))

    override fun onTrackSelectionParametersChanged(parameters: TrackSelectionParameters) =
        delegate.onTrackSelectionParametersChanged(parameters)

    @Deprecated("Deprecated in Java")
    @Suppress("DEPRECATION")
    override fun onPlayerStateChanged(playWhenReady: Boolean, playbackState: Int) {
        if (isTransitionProjected()) return
        delegate.onPlayerStateChanged(playWhenReady, playbackState)
    }

    override fun onPlaybackStateChanged(playbackState: Int) {
        if (isTransitionProjected()) return
        delegate.onPlaybackStateChanged(playbackState)
    }

    override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
        if (isTransitionProjected()) return
        delegate.onPlayWhenReadyChanged(playWhenReady, reason)
    }

    override fun onPlaybackSuppressionReasonChanged(playbackSuppressionReason: Int) {
        if (isTransitionProjected()) return
        delegate.onPlaybackSuppressionReasonChanged(playbackSuppressionReason)
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        if (isTransitionProjected()) return
        delegate.onIsPlayingChanged(isPlaying)
    }

    override fun onRepeatModeChanged(repeatMode: Int) =
        delegate.onRepeatModeChanged(repeatMode)

    override fun onShuffleModeEnabledChanged(shuffleModeEnabled: Boolean) =
        delegate.onShuffleModeEnabledChanged(shuffleModeEnabled)

    override fun onPlayerError(error: PlaybackException) {
        if (isTransitionProjected()) return
        delegate.onPlayerError(error)
    }

    override fun onPlayerErrorChanged(error: PlaybackException?) {
        if (isTransitionProjected()) return
        delegate.onPlayerErrorChanged(error)
    }

    @Deprecated("Deprecated in Java")
    @Suppress("DEPRECATION")
    override fun onPositionDiscontinuity(reason: Int) {
        if (isTransitionProjected()) return
        delegate.onPositionDiscontinuity(reason)
    }

    override fun onPositionDiscontinuity(
        oldPosition: Player.PositionInfo,
        newPosition: Player.PositionInfo,
        reason: Int
    ) {
        if (isTransitionProjected()) return
        delegate.onPositionDiscontinuity(oldPosition, newPosition, reason)
    }

    override fun onPlaybackParametersChanged(playbackParameters: PlaybackParameters) =
        delegate.onPlaybackParametersChanged(playbackParameters)

    override fun onSeekBackIncrementChanged(seekBackIncrementMs: Long) =
        delegate.onSeekBackIncrementChanged(seekBackIncrementMs)

    override fun onSeekForwardIncrementChanged(seekForwardIncrementMs: Long) =
        delegate.onSeekForwardIncrementChanged(seekForwardIncrementMs)

    override fun onMaxSeekToPreviousPositionChanged(maxSeekToPreviousPositionMs: Long) =
        delegate.onMaxSeekToPreviousPositionChanged(maxSeekToPreviousPositionMs)

    @OptIn(UnstableApi::class)
    override fun onAudioSessionIdChanged(audioSessionId: Int) =
        delegate.onAudioSessionIdChanged(audioSessionId)

    override fun onAudioAttributesChanged(audioAttributes: AudioAttributes) =
        delegate.onAudioAttributesChanged(audioAttributes)

    override fun onVolumeChanged(volume: Float) =
        delegate.onVolumeChanged(volume)

    override fun onSkipSilenceEnabledChanged(skipSilenceEnabled: Boolean) =
        delegate.onSkipSilenceEnabledChanged(skipSilenceEnabled)

    override fun onDeviceInfoChanged(deviceInfo: DeviceInfo) =
        delegate.onDeviceInfoChanged(deviceInfo)

    override fun onDeviceVolumeChanged(volume: Int, muted: Boolean) =
        delegate.onDeviceVolumeChanged(volume, muted)

    override fun onVideoSizeChanged(videoSize: VideoSize) =
        delegate.onVideoSizeChanged(videoSize)

    override fun onSurfaceSizeChanged(width: Int, height: Int) =
        delegate.onSurfaceSizeChanged(width, height)

    override fun onRenderedFirstFrame() =
        delegate.onRenderedFirstFrame()

    @Deprecated("Deprecated in Java")
    @Suppress("DEPRECATION")
    override fun onCues(cues: MutableList<Cue>) =
        delegate.onCues(cues)

    override fun onCues(cueGroup: CueGroup) =
        delegate.onCues(cueGroup)

    @OptIn(UnstableApi::class)
    override fun onMetadata(metadata: Metadata) =
        delegate.onMetadata(metadata)

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is CommandOverridingPlayerListener) return false
        return delegate == other.delegate
    }

    override fun hashCode(): Int = delegate.hashCode()
}

@OptIn(UnstableApi::class)
internal class FastFailLoadErrorHandlingPolicy : DefaultLoadErrorHandlingPolicy(MAX_TRANSIENT_RETRIES) {
    override fun getRetryDelayMsFor(loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo): Long {
        if (isNonRetryableLoadException(loadErrorInfo.exception)) {
            return C.TIME_UNSET
        }
        if (loadErrorInfo.errorCount > MAX_TRANSIENT_RETRIES) {
            return C.TIME_UNSET
        }
        return minOf(loadErrorInfo.errorCount * 500L, 1_000L)
    }

    companion object {
        internal const val MAX_TRANSIENT_RETRIES = 2
        private val deterministicHttpCodes = setOf(
            400, 401, 403, 404, 410, 416, 422, 451, 501,
            520, 521, 522, 523, 524
        )

        internal fun isNonRetryableLoadException(ex: Throwable?): Boolean {
            var cur = ex
            var depth = 0
            while (cur != null && depth < 6) {
                when (cur) {
                    is HttpDataSource.CleartextNotPermittedException,
                    is ParserException,
                    is FileNotFoundException,
                    is Loader.UnexpectedLoaderException -> return true
                    is HttpDataSource.InvalidResponseCodeException -> {
                        if (cur.responseCode in deterministicHttpCodes) return true
                    }
                    is DataSourceException -> {
                        if (cur.reason == PlaybackException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE) return true
                    }
                }
                cur = cur.cause
                depth++
            }
            return false
        }
    }
}
