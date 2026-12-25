package com.lxpure.music

import android.content.BroadcastReceiver
import android.media.AudioDeviceInfo
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.cache.Cache as Media3Cache
import androidx.media3.datasource.cache.CacheSpan
import androidx.media3.datasource.cache.ContentMetadata
import androidx.media3.datasource.cache.ContentMetadataMutations
import androidx.media3.datasource.cache.DefaultContentMetadata
import androidx.media3.session.MediaButtonReceiver
import com.google.common.util.concurrent.ListenableFuture
import com.lxpure.music.core.download.DownloadManager
import com.lxpure.music.core.musicsdk.MusicAggregator
import com.lxpure.music.core.player.AudioHeaderInspection
import com.lxpure.music.core.player.MediaCacheManager
import com.lxpure.music.core.player.PendingNetworkRecovery
import com.lxpure.music.core.player.PlaybackForwardingPlayer
import com.lxpure.music.core.player.PlaybackRecoveryPolicy
import com.lxpure.music.core.player.PlaybackService
import com.lxpure.music.core.player.PlayerController
import com.lxpure.music.core.player.ProbeAudioContainer
import com.lxpure.music.core.userapi.UserApiManager
import com.lxpure.music.data.local.DownloadDao
import com.lxpure.music.data.local.DownloadEntity
import com.lxpure.music.data.local.roomJson
import com.lxpure.music.domain.model.AudioQuality
import com.lxpure.music.domain.model.DownloadStatus
import com.lxpure.music.domain.model.MusicSource
import com.lxpure.music.domain.model.Track
import com.lxpure.music.domain.model.UserApiRuntimeStatus
import com.lxpure.music.domain.model.UserApiSource
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.encodeToString
import okhttp3.OkHttpClient
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.RandomAccessFile
import java.lang.reflect.Proxy
import java.net.InetAddress
import java.net.ServerSocket
import java.util.NavigableSet
import java.util.TreeSet
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlin.random.Random

/**
 * Pure JVM unit tests for Android playback-interruption hardening:
 * - Item 1a: Enlarged anti-jitter ExoPlayer buffer constants (keeping 700ms fast start)
 * - Item 1b: 15s buffering stall watchdog gating policy
 * - Item 1c: Weak-network 2-minute pending auto-resume arming & trigger boundaries
 * - Item 2: FGS handoff guard (`isAwaitingPlaybackStart` & deadline boundary)
 * - Item 3: `MediaButtonReceiver` manifest wiring, `requestPlaybackResumption` contract,
 *           and `PlaybackForwardingPlayer` play/prepare delegation without double reload.
 */
class PlaybackResilienceHardeningTest {

    // =========================================================================
    // Item 1a: Anti-jitter buffer window constants
    // =========================================================================

    @Test
    fun playbackServiceBufferConstantsPreserveFastStartAndEnlargeAntiJitterWindow() {
        assertEquals(700, PlaybackService.BUFFER_FOR_PLAYBACK_MS)
        assertEquals(30_000, PlaybackService.MIN_BUFFER_MS)
        assertEquals(90_000, PlaybackService.MAX_BUFFER_MS)
        assertEquals(3_000, PlaybackService.BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS)
        assertEquals(20 * 1024 * 1024, PlaybackService.TARGET_BUFFER_BYTES)
        assertTrue(PlaybackService.MIN_BUFFER_MS >= PlaybackService.BUFFER_FOR_PLAYBACK_MS)
        assertTrue(PlaybackService.MIN_BUFFER_MS >= PlaybackService.BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS)
        assertTrue(PlaybackService.MAX_BUFFER_MS >= PlaybackService.MIN_BUFFER_MS)
    }

    // =========================================================================
    // Item 1b: Buffering stall watchdog gating
    // =========================================================================

    @Test
    fun bufferingWatchdogArmsOnlyForActiveUnsuppressedRemoteBufferingStreams() {
        assertEquals(15_000L, PlaybackRecoveryPolicy.BUFFERING_STALL_WATCHDOG_MS)

        // Baseline: remote non-cached track actively buffering with playWhenReady=true and no suppression -> true
        assertTrue(
            PlaybackRecoveryPolicy.shouldArmBufferingWatchdog(
                isRemoteTrack = true,
                isOfflineCached = false,
                isAwaitingMediaLoad = false,
                isRecoveringError = false,
                isErrorRecoverySuppressed = false,
                playWhenReady = true,
                playbackState = Player.STATE_BUFFERING,
                isPlaying = false,
                playbackSuppressionReason = Player.PLAYBACK_SUPPRESSION_REASON_NONE
            )
        )

        // Transient audio focus loss or unsuitable audio output suppression -> must NOT arm
        assertFalse(
            PlaybackRecoveryPolicy.shouldArmBufferingWatchdog(
                isRemoteTrack = true,
                isOfflineCached = false,
                isAwaitingMediaLoad = false,
                isRecoveringError = false,
                isErrorRecoverySuppressed = false,
                playWhenReady = true,
                playbackState = Player.STATE_BUFFERING,
                isPlaying = false,
                playbackSuppressionReason = Player.PLAYBACK_SUPPRESSION_REASON_TRANSIENT_AUDIO_FOCUS_LOSS
            )
        )
        assertFalse(
            PlaybackRecoveryPolicy.shouldArmBufferingWatchdog(
                isRemoteTrack = true,
                isOfflineCached = false,
                isAwaitingMediaLoad = false,
                isRecoveringError = false,
                isErrorRecoverySuppressed = false,
                playWhenReady = true,
                playbackState = Player.STATE_BUFFERING,
                isPlaying = false,
                playbackSuppressionReason = Player.PLAYBACK_SUPPRESSION_REASON_UNSUITABLE_AUDIO_OUTPUT
            )
        )

        // Local track -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldArmBufferingWatchdog(
                isRemoteTrack = false,
                isOfflineCached = false,
                isAwaitingMediaLoad = false,
                isRecoveringError = false,
                isErrorRecoverySuppressed = false,
                playWhenReady = true,
                playbackState = Player.STATE_BUFFERING,
                isPlaying = false,
                playbackSuppressionReason = Player.PLAYBACK_SUPPRESSION_REASON_NONE
            )
        )

        // Offline cached file -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldArmBufferingWatchdog(
                isRemoteTrack = true,
                isOfflineCached = true,
                isAwaitingMediaLoad = false,
                isRecoveringError = false,
                isErrorRecoverySuppressed = false,
                playWhenReady = true,
                playbackState = Player.STATE_BUFFERING,
                isPlaying = false,
                playbackSuppressionReason = Player.PLAYBACK_SUPPRESSION_REASON_NONE
            )
        )

        // Paused (playWhenReady = false) -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldArmBufferingWatchdog(
                isRemoteTrack = true,
                isOfflineCached = false,
                isAwaitingMediaLoad = false,
                isRecoveringError = false,
                isErrorRecoverySuppressed = false,
                playWhenReady = false,
                playbackState = Player.STATE_BUFFERING,
                isPlaying = false,
                playbackSuppressionReason = Player.PLAYBACK_SUPPRESSION_REASON_NONE
            )
        )

        // Already playing -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldArmBufferingWatchdog(
                isRemoteTrack = true,
                isOfflineCached = false,
                isAwaitingMediaLoad = false,
                isRecoveringError = false,
                isErrorRecoverySuppressed = false,
                playWhenReady = true,
                playbackState = Player.STATE_BUFFERING,
                isPlaying = true,
                playbackSuppressionReason = Player.PLAYBACK_SUPPRESSION_REASON_NONE
            )
        )

        // Non-buffering states (READY, IDLE, ENDED) -> false
        for (state in listOf(Player.STATE_READY, Player.STATE_IDLE, Player.STATE_ENDED)) {
            assertFalse(
                "State $state must not arm watchdog",
                PlaybackRecoveryPolicy.shouldArmBufferingWatchdog(
                    isRemoteTrack = true,
                    isOfflineCached = false,
                    isAwaitingMediaLoad = false,
                    isRecoveringError = false,
                    isErrorRecoverySuppressed = false,
                    playWhenReady = true,
                    playbackState = state,
                    isPlaying = false,
                    playbackSuppressionReason = Player.PLAYBACK_SUPPRESSION_REASON_NONE
                )
            )
        }

        // Awaiting media load / recovering error / error recovery suppressed -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldArmBufferingWatchdog(
                isRemoteTrack = true,
                isOfflineCached = false,
                isAwaitingMediaLoad = true,
                isRecoveringError = false,
                isErrorRecoverySuppressed = false,
                playWhenReady = true,
                playbackState = Player.STATE_BUFFERING,
                isPlaying = false,
                playbackSuppressionReason = Player.PLAYBACK_SUPPRESSION_REASON_NONE
            )
        )
        assertFalse(
            PlaybackRecoveryPolicy.shouldArmBufferingWatchdog(
                isRemoteTrack = true,
                isOfflineCached = false,
                isAwaitingMediaLoad = false,
                isRecoveringError = true,
                isErrorRecoverySuppressed = false,
                playWhenReady = true,
                playbackState = Player.STATE_BUFFERING,
                isPlaying = false,
                playbackSuppressionReason = Player.PLAYBACK_SUPPRESSION_REASON_NONE
            )
        )
        assertFalse(
            PlaybackRecoveryPolicy.shouldArmBufferingWatchdog(
                isRemoteTrack = true,
                isOfflineCached = false,
                isAwaitingMediaLoad = false,
                isRecoveringError = false,
                isErrorRecoverySuppressed = true,
                playWhenReady = true,
                playbackState = Player.STATE_BUFFERING,
                isPlaying = false,
                playbackSuppressionReason = Player.PLAYBACK_SUPPRESSION_REASON_NONE
            )
        )
    }

    // =========================================================================
    // Item 1c: Weak-network pending auto-resume arming & trigger policy
    // =========================================================================

    @Test
    fun shouldArmNetworkAutoResumeRequiresOfflineRemoteTrackWithReadySourceAndNoUserOverride() {
        // Offline remote track with ready source, not paused/suppressed, not manual alt-source switch -> true
        assertTrue(
            PlaybackRecoveryPolicy.shouldArmNetworkAutoResume(
                isLocalTrack = false,
                hasReadySource = true,
                isNetworkConnected = false,
                isUserPausedOrSuppressed = false,
                preserveExclusions = false
            )
        )

        // Online -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldArmNetworkAutoResume(
                isLocalTrack = false,
                hasReadySource = true,
                isNetworkConnected = true,
                isUserPausedOrSuppressed = false,
                preserveExclusions = false
            )
        )

        // Local track -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldArmNetworkAutoResume(
                isLocalTrack = true,
                hasReadySource = true,
                isNetworkConnected = false,
                isUserPausedOrSuppressed = false,
                preserveExclusions = false
            )
        )

        // No ready source -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldArmNetworkAutoResume(
                isLocalTrack = false,
                hasReadySource = false,
                isNetworkConnected = false,
                isUserPausedOrSuppressed = false,
                preserveExclusions = false
            )
        )

        // User paused or suppressed -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldArmNetworkAutoResume(
                isLocalTrack = false,
                hasReadySource = true,
                isNetworkConnected = false,
                isUserPausedOrSuppressed = true,
                preserveExclusions = false
            )
        )

        // Manual alternate source switch (preserveExclusions = true) -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldArmNetworkAutoResume(
                isLocalTrack = false,
                hasReadySource = true,
                isNetworkConnected = false,
                isUserPausedOrSuppressed = false,
                preserveExclusions = true
            )
        )
    }

    @Test
    fun shouldTriggerNetworkAutoResumeEnforcesTwoMinuteWindowAndLiveStateGuards() {
        assertEquals(120_000L, PlaybackRecoveryPolicy.NETWORK_AUTO_RESUME_WINDOW_MS)
        val armedAt = 500_000L
        val pending = PendingNetworkRecovery(
            trackId = "wy_2026",
            queueIndex = 3,
            resumePositionMs = 42_500L,
            armedAtMs = armedAt
        )

        // Within 2-minute window -> true
        assertTrue(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending = pending,
                isNetworkConnected = true,
                currentTrackId = "wy_2026",
                isPlaying = false,
                isBuffering = false,
                isTransitioningOrRecovering = false,
                nowMs = armedAt + 30_000L
            )
        )

        // Exact 120_000ms boundary -> true
        assertTrue(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending = pending,
                isNetworkConnected = true,
                currentTrackId = "wy_2026",
                isPlaying = false,
                isBuffering = false,
                isTransitioningOrRecovering = false,
                nowMs = armedAt + 120_000L
            )
        )

        // 120_001ms (expired) -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending = pending,
                isNetworkConnected = true,
                currentTrackId = "wy_2026",
                isPlaying = false,
                isBuffering = false,
                isTransitioningOrRecovering = false,
                nowMs = armedAt + 120_001L
            )
        )

        // Clock skew (nowMs < armedAtMs) -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending = pending,
                isNetworkConnected = true,
                currentTrackId = "wy_2026",
                isPlaying = false,
                isBuffering = false,
                isTransitioningOrRecovering = false,
                nowMs = armedAt - 1L
            )
        )

        // Track switched or null -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending = pending,
                isNetworkConnected = true,
                currentTrackId = "tx_9999",
                isPlaying = false,
                isBuffering = false,
                isTransitioningOrRecovering = false,
                nowMs = armedAt + 5_000L
            )
        )
        assertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending = pending,
                isNetworkConnected = true,
                currentTrackId = null,
                isPlaying = false,
                isBuffering = false,
                isTransitioningOrRecovering = false,
                nowMs = armedAt + 5_000L
            )
        )

        // Already playing / buffering / transitioning -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending = pending,
                isNetworkConnected = true,
                currentTrackId = "wy_2026",
                isPlaying = true,
                isBuffering = false,
                isTransitioningOrRecovering = false,
                nowMs = armedAt + 5_000L
            )
        )
        assertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending = pending,
                isNetworkConnected = true,
                currentTrackId = "wy_2026",
                isPlaying = false,
                isBuffering = true,
                isTransitioningOrRecovering = false,
                nowMs = armedAt + 5_000L
            )
        )
        assertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending = pending,
                isNetworkConnected = true,
                currentTrackId = "wy_2026",
                isPlaying = false,
                isBuffering = false,
                isTransitioningOrRecovering = true,
                nowMs = armedAt + 5_000L
            )
        )

        // Still offline -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending = pending,
                isNetworkConnected = false,
                currentTrackId = "wy_2026",
                isPlaying = false,
                isBuffering = false,
                isTransitioningOrRecovering = false,
                nowMs = armedAt + 5_000L
            )
        )

        // Null pending -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending = null,
                isNetworkConnected = true,
                currentTrackId = "wy_2026",
                isPlaying = false,
                isBuffering = false,
                isTransitioningOrRecovering = false,
                nowMs = armedAt + 5_000L
            )
        )

        // All sources disabled/removed while offline (hasReadySource = false) -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending = pending,
                isNetworkConnected = true,
                currentTrackId = "wy_2026",
                isPlaying = false,
                isBuffering = false,
                isTransitioningOrRecovering = false,
                nowMs = armedAt + 5_000L,
                hasReadySource = false
            )
        )
    }

    @Test
    fun externalAudioOutputDeviceClassificationIdentifiesHeadphonesBluetoothAndUsbOnly() {
        val externalTypes = listOf(
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
            AudioDeviceInfo.TYPE_USB_DEVICE,
            AudioDeviceInfo.TYPE_USB_HEADSET,
            23, // AudioDeviceInfo.TYPE_HEARING_AID (API 28)
            26, // AudioDeviceInfo.TYPE_BLE_HEADSET (API 31)
            27  // AudioDeviceInfo.TYPE_BLE_SPEAKER (API 31)
        )
        for (type in externalTypes) {
            assertTrue(
                "External audio output device type $type must disarm pending auto-resume on removal",
                PlaybackRecoveryPolicy.isExternalAudioOutputDeviceType(type)
            )
        }

        val internalOrNonExternalTypes = listOf(
            AudioDeviceInfo.TYPE_UNKNOWN,
            AudioDeviceInfo.TYPE_BUILTIN_EARPIECE,
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER,
            AudioDeviceInfo.TYPE_TELEPHONY,
            24, // AudioDeviceInfo.TYPE_BUILTIN_SPEAKER_SAFE (API 30)
            -1
        )
        for (type in internalOrNonExternalTypes) {
            assertFalse(
                "Built-in/non-external device type $type must not be classified as external audio output",
                PlaybackRecoveryPolicy.isExternalAudioOutputDeviceType(type)
            )
        }
    }

    // =========================================================================
    // Item 2: FGS handoff guard & deadline boundaries
    // =========================================================================

    @Test
    fun fgsHandoffGuardHoldsForegroundAcrossAsyncIpcAndRespectsDeadlineBoundaries() {
        assertEquals(6_000L, PlaybackRecoveryPolicy.FGS_HANDOFF_TIMEOUT_MS)

        // isFgsHandoffActive boundary checks: 0, negative, before deadline, exact deadline, after deadline
        assertFalse(PlaybackRecoveryPolicy.isFgsHandoffActive(handoffUntilMs = 0L, nowMs = 0L))
        assertFalse(PlaybackRecoveryPolicy.isFgsHandoffActive(handoffUntilMs = 0L, nowMs = 1_000L))
        assertFalse(PlaybackRecoveryPolicy.isFgsHandoffActive(handoffUntilMs = -10L, nowMs = -20L))
        assertTrue(PlaybackRecoveryPolicy.isFgsHandoffActive(handoffUntilMs = 10_000L, nowMs = 9_999L))
        assertFalse(PlaybackRecoveryPolicy.isFgsHandoffActive(handoffUntilMs = 10_000L, nowMs = 10_000L))
        assertFalse(PlaybackRecoveryPolicy.isFgsHandoffActive(handoffUntilMs = 10_000L, nowMs = 10_001L))

        // Holding FGS during async IPC window while playWhenReady=false, not transitioning, STATE_IDLE
        assertTrue(
            PlaybackRecoveryPolicy.shouldHoldForegroundDuringTransition(
                isPlaybackOngoing = true,
                isTransitioningOrRecovering = false,
                playbackState = Player.STATE_IDLE,
                playWhenReady = false,
                willAutoAdvanceOnEnd = false,
                hasPlayerError = false,
                canAutoRecoverFromError = false,
                isAwaitingPlaybackStart = true
            )
        )

        // Releases FGS cleanly on pause/stop once isAwaitingPlaybackStart = false
        assertFalse(
            PlaybackRecoveryPolicy.shouldHoldForegroundDuringTransition(
                isPlaybackOngoing = true,
                isTransitioningOrRecovering = false,
                playbackState = Player.STATE_IDLE,
                playWhenReady = false,
                willAutoAdvanceOnEnd = false,
                hasPlayerError = false,
                canAutoRecoverFromError = false,
                isAwaitingPlaybackStart = false
            )
        )
        assertFalse(
            PlaybackRecoveryPolicy.shouldHoldForegroundDuringTransition(
                isPlaybackOngoing = true,
                isTransitioningOrRecovering = false,
                playbackState = Player.STATE_READY,
                playWhenReady = false,
                willAutoAdvanceOnEnd = true,
                hasPlayerError = false,
                canAutoRecoverFromError = false,
                isAwaitingPlaybackStart = false
            )
        )

        // Never holds when isPlaybackOngoing = false
        assertFalse(
            PlaybackRecoveryPolicy.shouldHoldForegroundDuringTransition(
                isPlaybackOngoing = false,
                isTransitioningOrRecovering = false,
                playbackState = Player.STATE_IDLE,
                playWhenReady = false,
                willAutoAdvanceOnEnd = true,
                hasPlayerError = false,
                canAutoRecoverFromError = true,
                isAwaitingPlaybackStart = true
            )
        )

        // Explicit STATE_ENDED at sequential queue end (willAutoAdvanceOnEnd=false, isAwaitingPlaybackStart=false) -> false
        assertFalse(
            PlaybackRecoveryPolicy.shouldHoldForegroundDuringTransition(
                isPlaybackOngoing = true,
                isTransitioningOrRecovering = false,
                playbackState = Player.STATE_ENDED,
                playWhenReady = true,
                willAutoAdvanceOnEnd = false,
                hasPlayerError = false,
                canAutoRecoverFromError = false,
                isAwaitingPlaybackStart = false
            )
        )
    }

    @Test
    fun shouldClearFgsHandoffOnPlayWhenReadyFalseDistinguishesSystemInterruptionsFromSilenceForTransition() {
        assertTrue(
            PlaybackRecoveryPolicy.shouldClearFgsHandoffOnPlayWhenReadyFalse(
                Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_BECOMING_NOISY
            )
        )
        assertTrue(
            PlaybackRecoveryPolicy.shouldClearFgsHandoffOnPlayWhenReadyFalse(
                Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS
            )
        )
        assertTrue(
            PlaybackRecoveryPolicy.shouldClearFgsHandoffOnPlayWhenReadyFalse(
                Player.PLAY_WHEN_READY_CHANGE_REASON_REMOTE
            )
        )
        // Must return false for USER_REQUEST so PlaybackService.silenceForTransition() never drops FGS
        assertFalse(
            PlaybackRecoveryPolicy.shouldClearFgsHandoffOnPlayWhenReadyFalse(
                Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST
            )
        )
        assertFalse(
            PlaybackRecoveryPolicy.shouldClearFgsHandoffOnPlayWhenReadyFalse(
                Player.PLAY_WHEN_READY_CHANGE_REASON_END_OF_MEDIA_ITEM
            )
        )
    }

    // =========================================================================
    // Item 3: MediaButtonReceiver, requestPlaybackResumption & ForwardingPlayer
    // =========================================================================

    @Test
    fun playbackForwardingPlayerHandlesResumptionPlayAndReloadWithoutDoubleLoad() {
        val baseCalls = CopyOnWriteArrayList<String>()
        var simulatedState = Player.STATE_IDLE

        val fakeBasePlayer = Proxy.newProxyInstance(
            Player::class.java.classLoader,
            arrayOf(Player::class.java)
        ) { _, method, _ ->
            when (method.name) {
                "prepare" -> {
                    baseCalls.add("prepare")
                    simulatedState = Player.STATE_BUFFERING
                    null
                }
                "play" -> {
                    baseCalls.add("play")
                    null
                }
                "pause" -> {
                    baseCalls.add("pause")
                    null
                }
                "seekToDefaultPosition" -> {
                    baseCalls.add("seekToDefaultPosition")
                    null
                }
                "getPlaybackState" -> simulatedState
                else -> when (method.returnType) {
                    java.lang.Boolean.TYPE -> false
                    java.lang.Integer.TYPE -> simulatedState
                    java.lang.Long.TYPE -> 0L
                    java.lang.Float.TYPE -> 1f
                    Player.Commands::class.java -> Player.Commands.EMPTY
                    else -> null
                }
            }
        } as Player

        var deferPrepare = false
        var needsReload = false
        var resumeOrReloadCalls = 0
        var externalPlayCalls = 0

        val forwarding = PlaybackForwardingPlayer(
            basePlayer = fakeBasePlayer,
            hasQueue = { true },
            canSkipPrevious = { true },
            canSkipNext = { true },
            shouldDeferPrepareOrSeekToPlay = { deferPrepare },
            needsReloadForCurrentTrack = { needsReload || fakeBasePlayer.playbackState == Player.STATE_IDLE },
            onExternalPlay = { externalPlayCalls++ },
            onResumeOrReload = { resumeOrReloadCalls++ },
            onNext = {},
            onPrevious = {}
        )

        // 1. After onPlaybackResumption returns a prepared MediaItem (deferPrepare=false, needsReload=false),
        // Media3 Util.handlePlayButtonAction calls prepare() -> transitions STATE_IDLE -> STATE_BUFFERING -> play()
        // must invoke basePlayer.play() directly and NEVER trigger onResumeOrReload double-load.
        forwarding.prepare()
        forwarding.play()
        assertEquals(listOf("prepare", "play"), baseCalls)
        assertEquals(1, externalPlayCalls)
        assertEquals(0, resumeOrReloadCalls)

        // 2. When track needs reload (e.g. cold/stopped state with deferPrepare=true, needsReload=true),
        // prepare() & seekToDefaultPosition() are deferred and play() routes cleanly to onResumeOrReload().
        baseCalls.clear()
        deferPrepare = true
        needsReload = true
        forwarding.prepare()
        forwarding.seekToDefaultPosition()
        forwarding.play()
        assertTrue("Deferred prepare/seek/play must not hit basePlayer directly", baseCalls.isEmpty())
        assertEquals(1, resumeOrReloadCalls)
        assertEquals(1, externalPlayCalls)
    }

    @Test
    fun mediaButtonReceiverAndResumptionEntrypointsAreWired() {
        // Verify Media3 MediaButtonReceiver is present on classpath and is a BroadcastReceiver
        assertTrue(BroadcastReceiver::class.java.isAssignableFrom(MediaButtonReceiver::class.java))

        // Verify PlayerController exposes requestPlaybackResumption() returning ListenableFuture
        val resumptionMethod = PlayerController::class.java.getDeclaredMethod("requestPlaybackResumption")
        assertNotNull(resumptionMethod)
        assertEquals(ListenableFuture::class.java, resumptionMethod.returnType)

        // Verify PlayerController exposes isAwaitingPlaybackStart() returning Boolean
        val handoffMethod = PlayerController::class.java.getDeclaredMethod("isAwaitingPlaybackStart")
        assertNotNull(handoffMethod)
        assertEquals(java.lang.Boolean.TYPE, handoffMethod.returnType)

        // Verify AndroidManifest.xml registers MediaButtonReceiver for ACTION_MEDIA_BUTTON
        val manifestFile = listOf(
            File("src/main/AndroidManifest.xml"),
            File("app/src/main/AndroidManifest.xml")
        ).firstOrNull { it.exists() }
        assertNotNull("AndroidManifest.xml must exist in module path", manifestFile)
        val manifestText = manifestFile!!.readText()
        assertTrue(
            "AndroidManifest.xml must declare androidx.media3.session.MediaButtonReceiver",
            manifestText.contains("androidx.media3.session.MediaButtonReceiver")
        )
        assertTrue(
            "AndroidManifest.xml must register android.intent.action.MEDIA_BUTTON intent filter",
            manifestText.contains("android.intent.action.MEDIA_BUTTON")
        )
    }

    // =========================================================================
    // Item 4: Dual-Layer VIP Preview / Truncated Stream Defense
    // =========================================================================

    @Test
    fun parseTotalStreamBytesHandles206ContentRange200ContentLengthAndErrorStatuses() {
        // 206 Partial Content with explicit total byte count
        assertEquals(
            480_640L,
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode = 206,
                contentRangeHeader = "bytes 0-127/480640",
                contentLengthHeader = "128"
            )
        )
        assertEquals(
            28_500_000L,
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode = 206,
                contentRangeHeader = " bytes 0-127/28500000 ",
                contentLengthHeader = "128"
            )
        )

        // 206 Partial Content with wildcard /* or missing/invalid Content-Range must NEVER fall back to Content-Length
        assertNull(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode = 206,
                contentRangeHeader = "bytes 0-127/*",
                contentLengthHeader = "128"
            )
        )
        assertNull(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode = 206,
                contentRangeHeader = null,
                contentLengthHeader = "128"
            )
        )
        assertNull(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode = 206,
                contentRangeHeader = "bytes 0-127/0",
                contentLengthHeader = "128"
            )
        )
        assertNull(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode = 206,
                contentRangeHeader = "bytes 0-127/notanumber",
                contentLengthHeader = "128"
            )
        )

        // 200 OK with Content-Length vs chunked (missing Content-Length)
        assertEquals(
            4_384_000L,
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode = 200,
                contentRangeHeader = null,
                contentLengthHeader = " 4384000 "
            )
        )
        assertNull(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode = 200,
                contentRangeHeader = null,
                contentLengthHeader = null
            )
        )
        assertNull(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode = 200,
                contentRangeHeader = null,
                contentLengthHeader = "0"
            )
        )

        // Non-200/206 status codes return null
        assertNull(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode = 404,
                contentRangeHeader = "bytes 0-127/480640",
                contentLengthHeader = "480640"
            )
        )
        assertNull(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode = 500,
                contentRangeHeader = null,
                contentLengthHeader = "1024"
            )
        )
    }

    @Test
    fun isSuspectedPreviewByByteSizeDistinguishesVipTrialClipsFromFullTracks() {
        assertEquals(90_000L, PlaybackRecoveryPolicy.MIN_EXPECTED_DURATION_FOR_PREVIEW_CHECK_MS)
        assertEquals(5_500L, PlaybackRecoveryPolicy.MIN_STREAM_BYTES_PER_SECOND_FLOOR)

        // 30s 128k MP3 (~480 KB) returned for 273.96s 《情非得已》 -> suspected preview
        assertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs = 273_960L,
                totalBytes = 480_640L
            )
        )
        // 60s 128k MP3 (~960 KB) returned for 240s song -> suspected preview (min = 240 * 5_500 = 1_320_000)
        assertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs = 240_000L,
                totalBytes = 960_000L
            )
        )

        // Real 64k AAC for 240s (~1.92 MB) -> NOT preview
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs = 240_000L,
                totalBytes = 1_920_000L
            )
        )
        // Real 128k MP3 for 273.96s (~4.38 MB) -> NOT preview
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs = 273_960L,
                totalBytes = 4_384_000L
            )
        )
        // Real short 45s song (< 90s threshold) -> NOT preview
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs = 45_000L,
                totalBytes = 480_640L
            )
        )
        // Exact boundary checks: 90s floor (90 * 5_500 = 495_000 bytes) and 89_999ms duration floor
        assertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs = 90_000L,
                totalBytes = 494_999L
            )
        )
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs = 90_000L,
                totalBytes = 495_000L
            )
        )
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs = 89_999L,
                totalBytes = 480_640L
            )
        )
        // Unknown expected duration (0ms) -> NOT preview
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs = 0L,
                totalBytes = 480_640L
            )
        )
        // Unknown totalBytes (null or <= 0) -> NOT preview
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs = 273_960L,
                totalBytes = null
            )
        )
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs = 273_960L,
                totalBytes = 0L
            )
        )
    }

    @Test
    fun isSuspectedPreviewOrTruncatedDurationAppliesDurationRatioAndExclusions() {
        assertEquals(75_000L, PlaybackRecoveryPolicy.MAX_PREVIEW_ACTUAL_DURATION_MS)
        assertEquals(0.55, PlaybackRecoveryPolicy.PREVIEW_DURATION_RATIO_THRESHOLD, 1e-9)

        // 30.04s VIP clip vs 273.96s 《情非得已》 -> true
        assertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs = 273_960L,
                actualDurationMs = 30_040L,
                isLocalOrOfflineTrack = false
            )
        )
        // 60s preview vs 240s -> true
        assertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs = 240_000L,
                actualDurationMs = 60_000L,
                isLocalOrOfflineTrack = false
            )
        )
        // 45s preview vs 180s -> true
        assertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs = 180_000L,
                actualDurationMs = 45_000L,
                isLocalOrOfflineTrack = false
            )
        )

        // 195s live/radio edit vs 270s (> 75s cap) -> false
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs = 270_000L,
                actualDurationMs = 195_000L,
                isLocalOrOfflineTrack = false
            )
        )
        // 65s vs 100s (65% >= 55% threshold) -> false
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs = 100_000L,
                actualDurationMs = 65_000L,
                isLocalOrOfflineTrack = false
            )
        )
        // 30s vs 60s short song (< 90s expected floor) -> false
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs = 60_000L,
                actualDurationMs = 30_000L,
                isLocalOrOfflineTrack = false
            )
        )
        // Exact boundary checks: 89_999ms expected floor, 75_000ms vs 75_001ms cap, 49_499ms vs 49_500ms ratio at 90s
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs = 89_999L,
                actualDurationMs = 30_000L,
                isLocalOrOfflineTrack = false
            )
        )
        assertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs = 200_000L,
                actualDurationMs = 75_000L,
                isLocalOrOfflineTrack = false
            )
        )
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs = 200_000L,
                actualDurationMs = 75_001L,
                isLocalOrOfflineTrack = false
            )
        )
        assertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs = 90_000L,
                actualDurationMs = 49_499L,
                isLocalOrOfflineTrack = false
            )
        )
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs = 90_000L,
                actualDurationMs = 49_500L,
                isLocalOrOfflineTrack = false
            )
        )
        // Unknown expected duration (0ms) -> false
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs = 0L,
                actualDurationMs = 30_040L,
                isLocalOrOfflineTrack = false
            )
        )
        // Local or offline cached track -> never flagged
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs = 273_960L,
                actualDurationMs = 30_040L,
                isLocalOrOfflineTrack = true
            )
        )
    }

    @Test
    fun httpProbeRejectsVipPreviewByContentRangeWhileAcceptingFullWildcardAndShortSongs() = runBlocking {
        val server = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
        val serverThread = thread(isDaemon = true) {
            while (!server.isClosed) {
                val sock = runCatching { server.accept() }.getOrNull() ?: break
                thread(isDaemon = true) {
                    sock.use { s ->
                        val reader = s.getInputStream().bufferedReader()
                        val requestLine = reader.readLine().orEmpty()
                        while (true) {
                            val line = reader.readLine()
                            if (line.isNullOrEmpty()) break
                        }
                        val audioSlice = ByteArray(128) { 0x49 }
                        val contentRange = when {
                            requestLine.contains("/preview480k.mp3") -> "bytes 0-127/480640"
                            requestLine.contains("/full28m.flac") -> "bytes 0-127/28500000"
                            requestLine.contains("/wildcard.mp3") -> "bytes 0-127/*"
                            else -> "bytes 0-127/480640"
                        }
                        val headers = "HTTP/1.1 206 Partial Content\r\n" +
                            "Content-Type: audio/mpeg\r\n" +
                            "Content-Range: $contentRange\r\n" +
                            "Content-Length: ${audioSlice.size}\r\n" +
                            "Connection: close\r\n\r\n"
                        val out = s.getOutputStream()
                        out.write(headers.toByteArray())
                        out.write(audioSlice)
                        out.flush()
                    }
                }
            }
        }

        val probeClient = OkHttpClient.Builder()
            .connectTimeout(2, TimeUnit.SECONDS)
            .readTimeout(2, TimeUnit.SECONDS)
            .build()

        try {
            val baseUrl = "http://127.0.0.1:${server.localPort}"

            // 1. 206 + Content-Range: bytes 0-127/480640 for 273.96s song -> rejected
            assertFalse(
                "30s VIP trial clip (480640 bytes) must be rejected for 273.96s song",
                UserApiManager.verifyPlayableAudioUrlWithClient(
                    client = probeClient,
                    url = "$baseUrl/preview480k.mp3",
                    expectedDurationMs = 273_960L
                )
            )

            // 2. 206 + Content-Range: bytes 0-127/28500000 for 273.96s song -> accepted
            assertTrue(
                "Full FLAC stream (28.5 MB) must be accepted for 273.96s song",
                UserApiManager.verifyPlayableAudioUrlWithClient(
                    client = probeClient,
                    url = "$baseUrl/full28m.flac",
                    expectedDurationMs = 273_960L
                )
            )

            // 3. 206 + Content-Range: bytes 0-127/* for 273.96s song -> accepted (Layer 2 handles runtime)
            assertTrue(
                "Unknown total size (/*) must pass probe cleanly",
                UserApiManager.verifyPlayableAudioUrlWithClient(
                    client = probeClient,
                    url = "$baseUrl/wildcard.mp3",
                    expectedDurationMs = 273_960L
                )
            )

            // 4. 206 + Content-Range: bytes 0-127/480640 for real 45s short song -> accepted
            assertTrue(
                "Real short 45s track must not be rejected as preview",
                UserApiManager.verifyPlayableAudioUrlWithClient(
                    client = probeClient,
                    url = "$baseUrl/preview480k.mp3",
                    expectedDurationMs = 45_000L
                )
            )
        } finally {
            runCatching { server.close() }
            serverThread.join(1_000L)
        }
    }

    @Test
    fun multiSourceRaceRejectsFastVipPreviewFromPriorityZeroAndLetsFullFlacBackupWin() = runBlocking {
        val requestedPaths = CopyOnWriteArrayList<String>()
        val server = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
        val serverThread = thread(isDaemon = true) {
            while (!server.isClosed) {
                val sock = runCatching { server.accept() }.getOrNull() ?: break
                thread(isDaemon = true) {
                    sock.use { s ->
                        val reader = s.getInputStream().bufferedReader()
                        val requestLine = reader.readLine().orEmpty()
                        while (true) {
                            val line = reader.readLine()
                            if (line.isNullOrEmpty()) break
                        }
                        val path = requestLine.split(" ").getOrNull(1).orEmpty()
                        requestedPaths.add(path)
                        val audioSlice = ByteArray(128) { 0x49 }
                        val (contentType, contentRange) = if (path == "/full.flac") {
                            "audio/flac" to "bytes 0-127/28500000"
                        } else {
                            "audio/mpeg" to "bytes 0-127/480640"
                        }
                        val headers = "HTTP/1.1 206 Partial Content\r\n" +
                            "Content-Type: $contentType\r\n" +
                            "Content-Range: $contentRange\r\n" +
                            "Content-Length: ${audioSlice.size}\r\n" +
                            "Connection: close\r\n\r\n"
                        val out = s.getOutputStream()
                        out.write(headers.toByteArray())
                        out.write(audioSlice)
                        out.flush()
                    }
                }
            }
        }

        val httpClient = OkHttpClient.Builder()
            .connectTimeout(2, TimeUnit.SECONDS)
            .readTimeout(2, TimeUnit.SECONDS)
            .build()

        try {
            val baseUrl = "http://127.0.0.1:${server.localPort}"
            val fullTrack = Track(
                id = "wy_273960",
                title = "情非得已",
                artist = "庾澄庆",
                source = MusicSource.WY,
                durationMs = 273_960L
            )
            val priorityZeroPreviewSource = UserApiSource(
                id = "vip_preview_priority0",
                name = "VipPreviewPriority0",
                description = "",
                version = "1.0.0",
                author = "test",
                homepage = "",
                script = "/* vip_preview_priority0 */",
                sourceUrl = null,
                enabled = true,
                priority = 0,
                status = UserApiRuntimeStatus.READY,
                supportedPlatforms = mapOf("wy" to listOf("128k", "320k", "flac"))
            )
            val priorityOneFullSource = UserApiSource(
                id = "full_backup_priority1",
                name = "FullBackupPriority1",
                description = "",
                version = "1.0.0",
                author = "test",
                homepage = "",
                script = "/* full_backup_priority1 */",
                sourceUrl = null,
                enabled = true,
                priority = 1,
                status = UserApiRuntimeStatus.READY,
                supportedPlatforms = mapOf("wy" to listOf("128k", "320k", "flac"))
            )

            val manager = UserApiManager.createForTesting(
                httpClient = httpClient,
                aggregator = MusicAggregator(httpClient),
                sources = listOf(priorityZeroPreviewSource, priorityOneFullSource),
                fetchStreamUrl = { candidate, _ ->
                    if (candidate.source.id == "vip_preview_priority0") {
                        // Fast Priority #0 returns a 30s VIP trial clip immediately
                        Result.success("$baseUrl/preview30s.mp3")
                    } else {
                        // Healthy Priority #1 returns the real 28.5 MB FLAC slightly later
                        delay(80L)
                        Result.success("$baseUrl/full.flac")
                    }
                },
                verifyStreamUrl = null // Exercise real UserApiManager HTTP probe with track.durationMs
            )

            val result = manager.resolveStream(
                track = fullTrack,
                preferredQuality = AudioQuality.FLAC,
                allowCrossPlatformFallback = false
            )
            assertTrue("Expected full backup source to win race, got $result", result.isSuccess)
            val resolved = result.getOrThrow()
            assertEquals("full_backup_priority1", resolved.sourceId)
            assertEquals("FullBackupPriority1", resolved.providerName)
            assertEquals("$baseUrl/full.flac", resolved.url)
            assertEquals(AudioQuality.FLAC, resolved.quality)
            assertTrue(
                "Priority #0 preview URL must have been probed and rejected",
                requestedPaths.contains("/preview30s.mp3")
            )
            assertTrue(
                "Priority #1 full FLAC URL must have been probed and accepted",
                requestedPaths.contains("/full.flac")
            )
        } finally {
            runCatching { server.close() }
            serverThread.join(1_000L)
        }
    }

    // =========================================================================
    // Item 5: Probe-Time FLAC / MP3 Binary Header Precision Inspection
    // =========================================================================

    private fun buildFlacHeader(
        sampleRate: Int,
        totalSamples: Long,
        channels: Int = 2,
        bitsPerSample: Int = 16
    ): ByteArray {
        val out = ByteArray(42)
        out[0] = 'f'.code.toByte()
        out[1] = 'L'.code.toByte()
        out[2] = 'a'.code.toByte()
        out[3] = 'C'.code.toByte()
        out[4] = 0x00 // block type 0 (STREAMINFO)
        out[5] = 0x00
        out[6] = 0x00
        out[7] = 34 // STREAMINFO length = 34 bytes
        out[8] = 0x10
        out[10] = 0x10
        out[18] = ((sampleRate ushr 12) and 0xFF).toByte()
        out[19] = ((sampleRate ushr 4) and 0xFF).toByte()
        out[20] = (
            ((sampleRate and 0x0F) shl 4) or
                (((channels - 1) and 0x07) shl 1) or
                (((bitsPerSample - 1) ushr 4) and 0x01)
            ).toByte()
        out[21] = (
            (((bitsPerSample - 1) and 0x0F) shl 4) or
                ((totalSamples ushr 32) and 0x0FL).toInt()
            ).toByte()
        out[22] = ((totalSamples ushr 24) and 0xFFL).toInt().toByte()
        out[23] = ((totalSamples ushr 16) and 0xFFL).toInt().toByte()
        out[24] = ((totalSamples ushr 8) and 0xFFL).toInt().toByte()
        out[25] = (totalSamples and 0xFFL).toInt().toByte()
        return out
    }

    private fun mpeg1Layer3BitrateIndex(bitrateKbps: Int): Int = when (bitrateKbps) {
        32 -> 1
        40 -> 2
        48 -> 3
        56 -> 4
        64 -> 5
        80 -> 6
        96 -> 7
        112 -> 8
        128 -> 9
        160 -> 10
        192 -> 11
        224 -> 12
        256 -> 13
        320 -> 14
        else -> error("Unsupported test bitrate: $bitrateKbps")
    }

    private fun mpeg1SampleRateIndex(sampleRateHz: Int): Int = when (sampleRateHz) {
        44_100 -> 0
        48_000 -> 1
        32_000 -> 2
        else -> error("Unsupported test sample rate: $sampleRateHz")
    }

    private fun writeMpeg1Layer3FrameHeader(
        buf: ByteArray,
        offset: Int,
        bitrateKbps: Int,
        sampleRateHz: Int,
        isMono: Boolean = false
    ) {
        val brIdx = mpeg1Layer3BitrateIndex(bitrateKbps)
        val srIdx = mpeg1SampleRateIndex(sampleRateHz)
        buf[offset] = 0xFF.toByte()
        buf[offset + 1] = 0xFB.toByte() // MPEG-1, Layer III, no CRC
        buf[offset + 2] = ((brIdx shl 4) or (srIdx shl 2)).toByte()
        buf[offset + 3] = if (isMono) 0xC0.toByte() else 0x00.toByte()
    }

    private fun buildMp3CbrFrames(
        bitrateKbps: Int,
        sampleRateHz: Int = 44_100,
        frameCount: Int = 3,
        isMono: Boolean = false
    ): ByteArray {
        val frameSize = (144 * bitrateKbps * 1_000) / sampleRateHz
        val out = ByteArray(frameSize * frameCount)
        for (idx in 0 until frameCount) {
            writeMpeg1Layer3FrameHeader(out, idx * frameSize, bitrateKbps, sampleRateHz, isMono)
        }
        return out
    }

    private fun buildMp3XingFrame(
        totalFrames: Long,
        bitrateKbps: Int = 128,
        sampleRateHz: Int = 44_100,
        tag: String = "Xing",
        isMono: Boolean = false
    ): ByteArray {
        val frameSize = (144 * bitrateKbps * 1_000) / sampleRateHz
        val out = ByteArray(frameSize)
        writeMpeg1Layer3FrameHeader(out, 0, bitrateKbps, sampleRateHz, isMono)
        val sideInfo = if (isMono) 17 else 32
        val xingPos = 4 + sideInfo
        for (i in 0 until 4) {
            out[xingPos + i] = tag[i].code.toByte()
        }
        // Flags = 0x01 (FRAMES_FLAG)
        out[xingPos + 4] = 0x00
        out[xingPos + 5] = 0x00
        out[xingPos + 6] = 0x00
        out[xingPos + 7] = 0x01
        // Total frames (32-bit big-endian)
        out[xingPos + 8] = ((totalFrames ushr 24) and 0xFFL).toInt().toByte()
        out[xingPos + 9] = ((totalFrames ushr 16) and 0xFFL).toInt().toByte()
        out[xingPos + 10] = ((totalFrames ushr 8) and 0xFFL).toInt().toByte()
        out[xingPos + 11] = (totalFrames and 0xFFL).toInt().toByte()
        return out
    }

    private fun buildMp3VbriFrame(
        totalFrames: Long,
        bitrateKbps: Int = 128,
        sampleRateHz: Int = 44_100
    ): ByteArray {
        val frameSize = (144 * bitrateKbps * 1_000) / sampleRateHz
        val out = ByteArray(frameSize)
        writeMpeg1Layer3FrameHeader(out, 0, bitrateKbps, sampleRateHz, isMono = false)
        val vbriPos = 4 + 32
        out[vbriPos] = 'V'.code.toByte()
        out[vbriPos + 1] = 'B'.code.toByte()
        out[vbriPos + 2] = 'R'.code.toByte()
        out[vbriPos + 3] = 'I'.code.toByte()
        out[vbriPos + 14] = ((totalFrames ushr 24) and 0xFFL).toInt().toByte()
        out[vbriPos + 15] = ((totalFrames ushr 16) and 0xFFL).toInt().toByte()
        out[vbriPos + 16] = ((totalFrames ushr 8) and 0xFFL).toInt().toByte()
        out[vbriPos + 17] = (totalFrames and 0xFFL).toInt().toByte()
        return out
    }

    private fun prependId3v2Tag(
        bodySize: Int,
        payload: ByteArray,
        includeBodyBytes: Boolean = true
    ): ByteArray {
        val header = ByteArray(10)
        header[0] = 'I'.code.toByte()
        header[1] = 'D'.code.toByte()
        header[2] = '3'.code.toByte()
        header[3] = 3 // ID3v2.3
        header[4] = 0
        header[5] = 0
        header[6] = ((bodySize ushr 21) and 0x7F).toByte()
        header[7] = ((bodySize ushr 14) and 0x7F).toByte()
        header[8] = ((bodySize ushr 7) and 0x7F).toByte()
        header[9] = (bodySize and 0x7F).toByte()
        return if (includeBodyBytes) {
            header + ByteArray(bodySize) + payload
        } else {
            val prefix = ByteArray(PlaybackRecoveryPolicy.STREAM_PROBE_RANGE_BYTES) { 0x55 }
            System.arraycopy(header, 0, prefix, 0, header.size)
            prefix
        }
    }

    @Test
    fun binaryHeaderInspectionAccuratelyDetectsFlacAndMp3PreviewsIncludingLargeId3CoverArt() {
        assertEquals(4_096, PlaybackRecoveryPolicy.STREAM_PROBE_RANGE_BYTES)

        // 1. FLAC 30s VIP preview (~3.5 MB) beats the 5.5 KB/s byte floor, yet STREAMINFO rejects it!
        val flac30sHeader = buildFlacHeader(sampleRate = 44_100, totalSamples = 1_323_000L)
        val flac30sTotalBytes = 3_500_000L
        assertFalse(
            "3.5 MB beats naive 5.5 KB/s floor for 274s song, proving header inspection is required",
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(273_960L, flac30sTotalBytes)
        )
        val flac30sInspection = PlaybackRecoveryPolicy.inspectAudioHeader(flac30sHeader, flac30sTotalBytes)
        assertEquals(ProbeAudioContainer.FLAC, flac30sInspection.container)
        assertEquals(30_000L, flac30sInspection.durationMs)
        assertEquals(44_100, flac30sInspection.sampleRateHz)
        assertEquals(0L, flac30sInspection.audioDataOffsetBytes)
        assertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs = 273_960L,
                totalBytes = flac30sTotalBytes,
                headerInspection = flac30sInspection
            )
        )

        // 2. FLAC full song (273,960ms) -> ACCEPTED
        val flacFullHeader = buildFlacHeader(sampleRate = 44_100, totalSamples = 12_081_636L)
        val flacFullInspection = PlaybackRecoveryPolicy.inspectAudioHeader(flacFullHeader, 28_500_000L)
        assertEquals(ProbeAudioContainer.FLAC, flacFullInspection.container)
        assertEquals(273_960L, flacFullInspection.durationMs)
        assertEquals(44_100, flacFullInspection.sampleRateHz)
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs = 273_960L,
                totalBytes = 28_500_000L,
                headerInspection = flacFullInspection
            )
        )

        // 3. MP3 30.04s Xing & Info & VBRI previews even with totalBytes == null (Content-Range: /*) -> REJECTED
        for (tag in listOf("Xing", "Info")) {
            val mp3Xing30s = buildMp3XingFrame(totalFrames = 1_150L, tag = tag)
            val xingInspection = PlaybackRecoveryPolicy.inspectAudioHeader(mp3Xing30s, totalBytes = null)
            assertEquals("Tag $tag must parse as MP3", ProbeAudioContainer.MP3, xingInspection.container)
            assertEquals("Tag $tag must yield 30040ms", 30_040L, xingInspection.durationMs)
            assertEquals(128, xingInspection.bitrateKbps)
            assertEquals(44_100, xingInspection.sampleRateHz)
            assertTrue(
                "Tag $tag 30.04s preview must be rejected even when totalBytes is null",
                PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                    expectedDurationMs = 273_960L,
                    totalBytes = null,
                    headerInspection = xingInspection
                )
            )
        }
        val mp3Vbri30s = buildMp3VbriFrame(totalFrames = 1_150L)
        val vbriInspection = PlaybackRecoveryPolicy.inspectAudioHeader(mp3Vbri30s, totalBytes = null)
        assertEquals(ProbeAudioContainer.MP3, vbriInspection.container)
        assertEquals(30_040L, vbriInspection.durationMs)
        assertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs = 273_960L,
                totalBytes = null,
                headerInspection = vbriInspection
            )
        )

        // 4. MP3 30s 320kbps CBR preview (1.2 MB for 180s song beats 5.5 KB/s floor = 990 KB) -> CBR rejects it!
        val mp3Cbr320 = buildMp3CbrFrames(bitrateKbps = 320, sampleRateHz = 44_100, frameCount = 3)
        val mp3Cbr320TotalBytes = 1_200_000L
        assertFalse(
            "1.2 MB beats 5.5 KB/s byte floor for 180s song, proving CBR header math is required",
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(180_000L, mp3Cbr320TotalBytes)
        )
        val cbr320Inspection = PlaybackRecoveryPolicy.inspectAudioHeader(mp3Cbr320, mp3Cbr320TotalBytes)
        assertEquals(ProbeAudioContainer.MP3, cbr320Inspection.container)
        assertEquals(30_000L, cbr320Inspection.durationMs)
        assertEquals(320, cbr320Inspection.bitrateKbps)
        assertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs = 180_000L,
                totalBytes = mp3Cbr320TotalBytes,
                headerInspection = cbr320Inspection
            )
        )

        // 5. MP3 30s preview hiding behind a 1.2 MB ID3v2 embedded cover JPEG (totalBytes = 1.68 MB) -> REJECTED
        val hugeCoverId3Prefix = prependId3v2Tag(
            bodySize = 1_200_000,
            payload = ByteArray(0),
            includeBodyBytes = false
        )
        val hugeCoverTotalBytes = 1_680_010L // 10 + 1_200_000 cover + 480_000 audio
        assertFalse(
            "1.68 MB total exceeds 5.5 KB/s floor for 274s song before subtracting ID3v2 cover",
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(273_960L, hugeCoverTotalBytes)
        )
        val hugeCoverInspection = PlaybackRecoveryPolicy.inspectAudioHeader(hugeCoverId3Prefix, hugeCoverTotalBytes)
        assertEquals(ProbeAudioContainer.MP3, hugeCoverInspection.container)
        assertNull(hugeCoverInspection.durationMs)
        assertEquals(1_200_010L, hugeCoverInspection.audioDataOffsetBytes)
        assertTrue(
            "After subtracting 1.2 MB ID3v2 cover, remaining 480 KB audio payload must be rejected",
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs = 273_960L,
                totalBytes = hugeCoverTotalBytes,
                headerInspection = hugeCoverInspection
            )
        )
        // Edge case: corrupted ID3v2 size >= totalBytes leaves 0 effective audio bytes -> REJECTED
        assertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs = 273_960L,
                totalBytes = 1_200_010L,
                headerInspection = hugeCoverInspection
            )
        )

        // 6. Full MP3 songs (249s CBR 128k & 274s Xing) and real short 45s FLAC/MP3 -> ACCEPTED (0 false positives)
        val mp3FullCbr = prependId3v2Tag(bodySize = 128, payload = buildMp3CbrFrames(bitrateKbps = 128))
        val mp3FullCbrTotalBytes = 138L + 3_984_000L // 249s at 128kbps
        val mp3FullCbrInspection = PlaybackRecoveryPolicy.inspectAudioHeader(mp3FullCbr, mp3FullCbrTotalBytes)
        assertEquals(ProbeAudioContainer.MP3, mp3FullCbrInspection.container)
        assertEquals(249_000L, mp3FullCbrInspection.durationMs)
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs = 250_000L,
                totalBytes = mp3FullCbrTotalBytes,
                headerInspection = mp3FullCbrInspection
            )
        )

        val mp3FullXing = buildMp3XingFrame(totalFrames = 10_488L) // ~273,972ms
        val mp3FullXingInspection = PlaybackRecoveryPolicy.inspectAudioHeader(mp3FullXing, totalBytes = null)
        assertEquals(ProbeAudioContainer.MP3, mp3FullXingInspection.container)
        assertEquals(273_972L, mp3FullXingInspection.durationMs)
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs = 273_960L,
                totalBytes = null,
                headerInspection = mp3FullXingInspection
            )
        )

        // Real short 45s FLAC and 45s MP3 -> ACCEPTED
        val shortFlac45s = buildFlacHeader(sampleRate = 44_100, totalSamples = 1_984_500L)
        val shortFlacInspection = PlaybackRecoveryPolicy.inspectAudioHeader(shortFlac45s, 4_200_000L)
        assertEquals(45_000L, shortFlacInspection.durationMs)
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs = 45_000L,
                totalBytes = 4_200_000L,
                headerInspection = shortFlacInspection
            )
        )
        val shortMp345s = buildMp3XingFrame(totalFrames = 1_722L) // ~44,982ms
        val shortMp3Inspection = PlaybackRecoveryPolicy.inspectAudioHeader(shortMp345s, 720_000L)
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs = 45_000L,
                totalBytes = 720_000L,
                headerInspection = shortMp3Inspection
            )
        )

        // Anti-false-sync: random garbage with stray 0xFF 0xFB bytes does not misclassify as MP3
        val straySyncNoise = ByteArray(128) { 0x11 }.apply {
            this[10] = 0xFF.toByte()
            this[11] = 0xFB.toByte()
            this[12] = 0x90.toByte()
            this[13] = 0x00
        }
        val noiseInspection = PlaybackRecoveryPolicy.inspectAudioHeader(straySyncNoise, 4_000_000L)
        assertEquals(AudioHeaderInspection(), noiseInspection)
    }

    @Test
    fun loopbackHttpProbeAndRaceRejectLargeFlacPreviewAndWildcardXingPreviewViaBinaryHeaders() = runBlocking {
        val observedRangeHeaders = CopyOnWriteArrayList<String>()
        val requestedPaths = CopyOnWriteArrayList<String>()

        val flac30sBody = buildFlacHeader(sampleRate = 44_100, totalSamples = 1_323_000L) + ByteArray(512)
        val flacFullBody = buildFlacHeader(sampleRate = 44_100, totalSamples = 12_081_636L) + ByteArray(512)
        val mp3Xing30sBody = buildMp3XingFrame(totalFrames = 1_150L, tag = "Xing") + ByteArray(512)

        val server = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
        val serverThread = thread(isDaemon = true) {
            while (!server.isClosed) {
                val sock = runCatching { server.accept() }.getOrNull() ?: break
                thread(isDaemon = true) {
                    sock.use { s ->
                        val reader = s.getInputStream().bufferedReader()
                        val requestLine = reader.readLine().orEmpty()
                        while (true) {
                            val line = reader.readLine()
                            if (line.isNullOrEmpty()) break
                            if (line.startsWith("Range:", ignoreCase = true)) {
                                observedRangeHeaders.add(line.substringAfter(':').trim())
                            }
                        }
                        val path = requestLine.split(" ").getOrNull(1).orEmpty()
                        requestedPaths.add(path)
                        val (contentType, contentRange, body) = when (path) {
                            "/preview30s.flac" -> Triple(
                                "audio/flac",
                                "bytes 0-${flac30sBody.size - 1}/3500000",
                                flac30sBody
                            )
                            "/preview30s_wildcard_xing.mp3" -> Triple(
                                "audio/mpeg",
                                "bytes 0-${mp3Xing30sBody.size - 1}/*",
                                mp3Xing30sBody
                            )
                            else -> Triple(
                                "audio/flac",
                                "bytes 0-${flacFullBody.size - 1}/28500000",
                                flacFullBody
                            )
                        }
                        val headers = "HTTP/1.1 206 Partial Content\r\n" +
                            "Content-Type: $contentType\r\n" +
                            "Content-Range: $contentRange\r\n" +
                            "Content-Length: ${body.size}\r\n" +
                            "Connection: close\r\n\r\n"
                        val out = s.getOutputStream()
                        out.write(headers.toByteArray())
                        out.write(body)
                        out.flush()
                    }
                }
            }
        }

        val httpClient = OkHttpClient.Builder()
            .connectTimeout(2, TimeUnit.SECONDS)
            .readTimeout(2, TimeUnit.SECONDS)
            .build()

        try {
            val baseUrl = "http://127.0.0.1:${server.localPort}"
            val fullTrack = Track(
                id = "wy_273960_hdr",
                title = "情非得已",
                artist = "庾澄庆",
                source = MusicSource.WY,
                durationMs = 273_960L
            )

            // Direct probe checks
            assertFalse(
                "3.5 MB 30s FLAC VIP preview must be rejected via STREAMINFO header",
                UserApiManager.verifyPlayableAudioUrlWithClient(
                    client = httpClient,
                    url = "$baseUrl/preview30s.flac",
                    expectedDurationMs = fullTrack.durationMs
                )
            )
            assertFalse(
                "Wildcard Content-Range (/*) 30.04s MP3 Xing preview must be rejected via Xing header",
                UserApiManager.verifyPlayableAudioUrlWithClient(
                    client = httpClient,
                    url = "$baseUrl/preview30s_wildcard_xing.mp3",
                    expectedDurationMs = fullTrack.durationMs
                )
            )
            assertTrue(
                "Full 274s FLAC stream must be accepted via STREAMINFO header",
                UserApiManager.verifyPlayableAudioUrlWithClient(
                    client = httpClient,
                    url = "$baseUrl/full274s.flac",
                    expectedDurationMs = fullTrack.durationMs
                )
            )
            assertTrue(
                "Probe requests must send Range: bytes=0-4095",
                observedRangeHeaders.any { it == "bytes=0-4095" }
            )

            val priorityZeroPreview = UserApiSource(
                id = "vip_preview_priority0",
                name = "VipPreviewPriority0",
                description = "",
                version = "1.0.0",
                author = "test",
                homepage = "",
                script = "/* vip_preview_priority0 */",
                sourceUrl = null,
                enabled = true,
                priority = 0,
                status = UserApiRuntimeStatus.READY,
                supportedPlatforms = mapOf("wy" to listOf("128k", "320k", "flac"))
            )
            val priorityOneFull = UserApiSource(
                id = "full_backup_priority1",
                name = "FullBackupPriority1",
                description = "",
                version = "1.0.0",
                author = "test",
                homepage = "",
                script = "/* full_backup_priority1 */",
                sourceUrl = null,
                enabled = true,
                priority = 1,
                status = UserApiRuntimeStatus.READY,
                supportedPlatforms = mapOf("wy" to listOf("128k", "320k", "flac"))
            )

            // Race 1: Priority #0 serves 3.5 MB 30s FLAC preview; Priority #1 serves full 274s FLAC -> #1 wins!
            requestedPaths.clear()
            val flacRaceManager = UserApiManager.createForTesting(
                httpClient = httpClient,
                aggregator = MusicAggregator(httpClient),
                sources = listOf(priorityZeroPreview, priorityOneFull),
                fetchStreamUrl = { candidate, _ ->
                    if (candidate.source.id == "vip_preview_priority0") {
                        Result.success("$baseUrl/preview30s.flac")
                    } else {
                        delay(80L)
                        Result.success("$baseUrl/full274s.flac")
                    }
                },
                verifyStreamUrl = null
            )
            val flacRaceRes = flacRaceManager.resolveStream(
                track = fullTrack,
                preferredQuality = AudioQuality.FLAC,
                allowCrossPlatformFallback = false
            )
            assertTrue("Expected full backup source to win FLAC header race", flacRaceRes.isSuccess)
            assertEquals("full_backup_priority1", flacRaceRes.getOrThrow().sourceId)
            assertEquals("$baseUrl/full274s.flac", flacRaceRes.getOrThrow().url)
            assertTrue(requestedPaths.contains("/preview30s.flac"))
            assertTrue(requestedPaths.contains("/full274s.flac"))

            // Race 2: Priority #0 serves wildcard-size (/*) 30.04s MP3 Xing preview; Priority #1 serves full FLAC -> #1 wins!
            requestedPaths.clear()
            val xingRaceManager = UserApiManager.createForTesting(
                httpClient = httpClient,
                aggregator = MusicAggregator(httpClient),
                sources = listOf(priorityZeroPreview, priorityOneFull),
                fetchStreamUrl = { candidate, _ ->
                    if (candidate.source.id == "vip_preview_priority0") {
                        Result.success("$baseUrl/preview30s_wildcard_xing.mp3")
                    } else {
                        delay(80L)
                        Result.success("$baseUrl/full274s.flac")
                    }
                },
                verifyStreamUrl = null
            )
            val xingRaceRes = xingRaceManager.resolveStream(
                track = fullTrack,
                preferredQuality = AudioQuality.FLAC,
                allowCrossPlatformFallback = false
            )
            assertTrue("Expected full backup source to win wildcard Xing race", xingRaceRes.isSuccess)
            assertEquals("full_backup_priority1", xingRaceRes.getOrThrow().sourceId)
            assertEquals("$baseUrl/full274s.flac", xingRaceRes.getOrThrow().url)
            assertTrue(requestedPaths.contains("/preview30s_wildcard_xing.mp3"))
            assertTrue(requestedPaths.contains("/full274s.flac"))
        } finally {
            runCatching { server.close() }
            serverThread.join(1_000L)
        }
    }

    // =========================================================================
    // Item 6: Truncated Mid-Song EOF Auto-Skip Protection & Local/Cache Preview Guard
    // =========================================================================

    @Test
    fun isPrematureTruncatedEofTruthTableAndExactBoundaries() {
        assertEquals(60_000L, PlaybackRecoveryPolicy.MIN_DURATION_FOR_TRUNCATED_EOF_CHECK_MS)
        assertEquals(20_000L, PlaybackRecoveryPolicy.MIN_REMAINING_FOR_TRUNCATED_EOF_MS)
        assertEquals(0.85, PlaybackRecoveryPolicy.TRUNCATED_EOF_COMPLETION_RATIO_THRESHOLD, 1e-9)

        // Mid-song premature EOFs -> true
        assertTrue(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = 240_000L,
                playerDurationMs = 240_000L,
                endedPositionMs = 55_000L,
                isLocalOrOfflineTrack = false
            )
        )
        assertTrue(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = 240_000L,
                playerDurationMs = 240_000L,
                endedPositionMs = 0L,
                isLocalOrOfflineTrack = false
            )
        )
        assertTrue(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = 240_000L,
                playerDurationMs = 240_000L,
                endedPositionMs = -10L,
                isLocalOrOfflineTrack = false
            )
        )
        assertTrue(
            "60s remaining & 75% < 85% must trigger truncated EOF recovery",
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = 240_000L,
                playerDurationMs = 240_000L,
                endedPositionMs = 180_000L,
                isLocalOrOfflineTrack = false
            )
        )

        // Normal endings & exact 85% / 20s remaining boundaries
        assertFalse(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = 240_000L,
                playerDurationMs = 240_000L,
                endedPositionMs = 235_000L,
                isLocalOrOfflineTrack = false
            )
        )
        assertFalse(
            "220s of 240s is 91.6% (>= 85%) despite 20s remaining -> false",
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = 240_000L,
                playerDurationMs = 240_000L,
                endedPositionMs = 220_000L,
                isLocalOrOfflineTrack = false
            )
        )
        assertFalse(
            "Exact 85% boundary (204_000ms on 240s) -> false",
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = 240_000L,
                playerDurationMs = 240_000L,
                endedPositionMs = 204_000L,
                isLocalOrOfflineTrack = false
            )
        )
        assertTrue(
            "203_999ms on 240s (36s >= 20s left and < 85%) -> true",
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = 240_000L,
                playerDurationMs = 240_000L,
                endedPositionMs = 203_999L,
                isLocalOrOfflineTrack = false
            )
        )
        // Exact 60s reference floor & exact 20s remaining floor (40_000ms vs 40_001ms)
        assertTrue(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = 60_000L,
                playerDurationMs = 60_000L,
                endedPositionMs = 40_000L,
                isLocalOrOfflineTrack = false
            )
        )
        assertFalse(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = 60_000L,
                playerDurationMs = 60_000L,
                endedPositionMs = 40_001L,
                isLocalOrOfflineTrack = false
            )
        )

        // VBR MP3 overestimate: min(230k, 300k) = 230k -> ended at 228k is normal end -> false
        assertFalse(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = 230_000L,
                playerDurationMs = 300_000L,
                endedPositionMs = 228_000L,
                isLocalOrOfflineTrack = false
            )
        )

        // Cross-platform shorter edit: min(240k, 195k) = 195k -> ended at 193k is normal end -> false
        assertFalse(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = 240_000L,
                playerDurationMs = 195_000L,
                endedPositionMs = 193_000L,
                isLocalOrOfflineTrack = false
            )
        )

        // Single-sided known durations still protect against premature mid-song EOF
        assertTrue(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = 0L,
                playerDurationMs = 240_000L,
                endedPositionMs = 55_000L,
                isLocalOrOfflineTrack = false
            )
        )
        assertTrue(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = 240_000L,
                playerDurationMs = 0L,
                endedPositionMs = 55_000L,
                isLocalOrOfflineTrack = false
            )
        )

        // Short song (< 60s), unknown both (0ms), and local/offline tracks -> always false
        assertFalse(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = 59_999L,
                playerDurationMs = 59_999L,
                endedPositionMs = 10_000L,
                isLocalOrOfflineTrack = false
            )
        )
        assertFalse(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = 0L,
                playerDurationMs = 0L,
                endedPositionMs = 10_000L,
                isLocalOrOfflineTrack = false
            )
        )
        assertFalse(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs = 240_000L,
                playerDurationMs = 240_000L,
                endedPositionMs = 55_000L,
                isLocalOrOfflineTrack = true
            )
        )
    }

    private fun writeSizedTempAudioFile(dir: File, name: String, header: ByteArray, totalSizeBytes: Long): File {
        val file = File(dir, name)
        RandomAccessFile(file, "rw").use { raf ->
            raf.write(header)
            raf.setLength(totalSizeBytes)
        }
        return file
    }

    @Test
    fun isSuspectedPreviewLocalFileDetectsDiskPreviewsWithoutFalsePositives() {
        val tempDir = File(System.getProperty("java.io.tmpdir"), "lxpure_preview_file_test_${System.nanoTime()}")
        assertTrue("Failed to create temp dir", tempDir.mkdirs())
        try {
            // 1. 3.5 MB 30s FLAC preview file on disk for 274s track -> true
            val flac30sHeader = buildFlacHeader(sampleRate = 44_100, totalSamples = 1_323_000L)
            val flac30sFile = writeSizedTempAudioFile(tempDir, "preview_30s.flac", flac30sHeader, 3_500_000L)
            assertTrue(
                "3.5 MB 30s FLAC preview on disk must be detected via STREAMINFO header",
                PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(flac30sFile, expectedDurationMs = 273_960L)
            )
            assertTrue(
                PlaybackRecoveryPolicy.isSuspectedPreviewAudioFile(flac30sHeader, 3_500_000L, 273_960L)
            )

            // 2. 30s MP3 hiding behind 1.2 MB ID3v2 cover JPEG on disk for 240s track -> true
            val hugeCoverHeader = prependId3v2Tag(
                bodySize = 1_200_000,
                payload = ByteArray(0),
                includeBodyBytes = false
            )
            val hugeCoverFile = writeSizedTempAudioFile(tempDir, "preview_cover.mp3", hugeCoverHeader, 1_680_010L)
            assertTrue(
                "30s MP3 behind 1.2 MB ID3v2 cover JPEG on disk must be detected",
                PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(hugeCoverFile, expectedDurationMs = 240_000L)
            )

            // 3. 480 KB 30s MP3 file on disk for 274s track -> true
            val mp3480kHeader = buildMp3CbrFrames(bitrateKbps = 128, sampleRateHz = 44_100, frameCount = 3)
            val mp3480kFile = writeSizedTempAudioFile(tempDir, "preview_480k.mp3", mp3480kHeader, 480_640L)
            assertTrue(
                "480 KB 30s MP3 on disk must be detected for 274s track",
                PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(mp3480kFile, expectedDurationMs = 273_960L)
            )

            // 4. Full 274s FLAC file on disk -> false
            val fullFlacHeader = buildFlacHeader(sampleRate = 44_100, totalSamples = 12_081_636L)
            val fullFlacFile = writeSizedTempAudioFile(tempDir, "full_274s.flac", fullFlacHeader, 28_500_000L)
            assertFalse(
                "Full 274s FLAC file on disk must NOT be flagged",
                PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(fullFlacFile, expectedDurationMs = 273_960L)
            )

            // 5. Genuine 45s short FLAC and 45s short MP3 files on disk -> false
            val shortFlacHeader = buildFlacHeader(sampleRate = 44_100, totalSamples = 1_984_500L)
            val shortFlacFile = writeSizedTempAudioFile(tempDir, "short_45s.flac", shortFlacHeader, 4_200_000L)
            assertFalse(
                "Genuine 45s short FLAC must NOT be flagged",
                PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(shortFlacFile, expectedDurationMs = 45_000L)
            )
            val shortMp3Header = buildMp3XingFrame(totalFrames = 1_722L)
            val shortMp3File = writeSizedTempAudioFile(tempDir, "short_45s.mp3", shortMp3Header, 720_000L)
            assertFalse(
                "Genuine 45s short MP3 must NOT be flagged",
                PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(shortMp3File, expectedDurationMs = 45_000L)
            )

            // 6. Safety guards: missing file, directory, empty file, unknown expected duration -> false
            assertFalse(PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(File(tempDir, "missing.mp3"), 240_000L))
            assertFalse(PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(tempDir, 240_000L))
            val emptyFile = File(tempDir, "empty.mp3").apply { writeBytes(ByteArray(0)) }
            assertFalse(PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(emptyFile, 240_000L))
            assertFalse(PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(flac30sFile, expectedDurationMs = 0L))
        } finally {
            runCatching { tempDir.deleteRecursively() }
        }
    }

    // =========================================================================
    // Item 7: Deep Real-IO Integration Tests & 1,000-Case Adversarial Fuzzing
    // =========================================================================

    private class FakeInMemoryDownloadDao : DownloadDao {
        private val store = ConcurrentHashMap<String, DownloadEntity>()
        private val flow = MutableStateFlow<List<DownloadEntity>>(emptyList())

        private fun publish() {
            flow.value = store.values.sortedByDescending { it.updatedAt }
        }

        override fun observeAll(): Flow<List<DownloadEntity>> = flow

        override suspend fun getById(trackId: String): DownloadEntity? = store[trackId]

        override suspend fun getInProgressOnce(): List<DownloadEntity> =
            store.values.filter {
                it.status == DownloadStatus.QUEUED.name || it.status == DownloadStatus.DOWNLOADING.name
            }

        override suspend fun getCompletedOnce(): List<DownloadEntity> =
            store.values.filter { it.status == DownloadStatus.COMPLETED.name }

        override suspend fun countCompletedOnce(): Int =
            store.values.count { it.status == DownloadStatus.COMPLETED.name }

        override suspend fun upsert(entity: DownloadEntity) {
            store[entity.trackId] = entity
            publish()
        }

        override suspend fun delete(trackId: String) {
            store.remove(trackId)
            publish()
        }
    }

    @Test
    fun downloadManagerWriteTimeGuardRetriesAlternateAbortsOnPreviewOnlyAndSelfHealsReadTime() = runBlocking {
        val tempRoot = File(System.getProperty("java.io.tmpdir"), "lxpure_dl_integration_${System.nanoTime()}")
        val retryDir = File(tempRoot, "retry").apply { assertTrue(mkdirs()) }
        val abortDir = File(tempRoot, "abort").apply { assertTrue(mkdirs()) }
        val healDir = File(tempRoot, "heal").apply { assertTrue(mkdirs()) }

        val previewFlacHeader = buildFlacHeader(sampleRate = 44_100, totalSamples = 1_323_000L) // 30.0s
        val fullFlacHeader = buildFlacHeader(sampleRate = 44_100, totalSamples = 12_081_636L) // 273.96s
        val previewFlacPayload = ByteArray(8_192).also {
            System.arraycopy(previewFlacHeader, 0, it, 0, previewFlacHeader.size)
        }
        val fullFlacPayload = ByteArray(8_192).also {
            System.arraycopy(fullFlacHeader, 0, it, 0, fullFlacHeader.size)
        }

        val requestedPaths = CopyOnWriteArrayList<String>()
        val server = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
        val serverThread = thread(isDaemon = true) {
            while (!server.isClosed) {
                val sock = runCatching { server.accept() }.getOrNull() ?: break
                thread(isDaemon = true) {
                    sock.use { s ->
                        val reader = s.getInputStream().bufferedReader()
                        val requestLine = reader.readLine().orEmpty()
                        while (true) {
                            val line = reader.readLine()
                            if (line.isNullOrEmpty()) break
                        }
                        val path = requestLine.split(" ").getOrNull(1).orEmpty()
                        requestedPaths.add(path)
                        val body = if (path == "/full274s.flac") fullFlacPayload else previewFlacPayload
                        val headers = "HTTP/1.1 200 OK\r\n" +
                            "Content-Type: audio/flac\r\n" +
                            "Content-Length: ${body.size}\r\n" +
                            "Connection: close\r\n\r\n"
                        val out = s.getOutputStream()
                        out.write(headers.toByteArray())
                        out.write(body)
                        out.flush()
                    }
                }
            }
        }

        val httpClient = OkHttpClient.Builder()
            .connectTimeout(3, TimeUnit.SECONDS)
            .readTimeout(3, TimeUnit.SECONDS)
            .build()

        try {
            val baseUrl = "http://127.0.0.1:${server.localPort}"
            val dao = FakeInMemoryDownloadDao()

            val previewSource = UserApiSource(
                id = "dl_preview_p0",
                name = "PreviewSourceP0",
                description = "",
                version = "1.0.0",
                author = "test",
                homepage = "",
                script = "/* dl_preview_p0 */",
                sourceUrl = null,
                enabled = true,
                priority = 0,
                status = UserApiRuntimeStatus.READY,
                supportedPlatforms = mapOf("wy" to listOf("128k", "320k", "flac"))
            )
            val backupFullSource = UserApiSource(
                id = "dl_full_p1",
                name = "FullBackupP1",
                description = "",
                version = "1.0.0",
                author = "test",
                homepage = "",
                script = "/* dl_full_p1 */",
                sourceUrl = null,
                enabled = true,
                priority = 1,
                status = UserApiRuntimeStatus.READY,
                supportedPlatforms = mapOf("wy" to listOf("128k", "320k", "flac"))
            )

            // 1. Write-time 1x retry: Priority #0 serves 30s FLAC preview (bypassing probe); Backup #1 serves 274s FLAC
            val retryTrack = Track(
                id = "wy_dl_retry_01",
                title = "RetryFullSong",
                artist = "TestArtist",
                source = MusicSource.WY,
                durationMs = 273_960L
            )
            val retryUserApi = UserApiManager.createForTesting(
                httpClient = httpClient,
                aggregator = MusicAggregator(httpClient),
                sources = listOf(previewSource, backupFullSource),
                fetchStreamUrl = { candidate, _ ->
                    if (candidate.source.id == previewSource.id) {
                        Result.success("$baseUrl/preview30s.flac")
                    } else {
                        // Ensure Priority #0 wins attempt 0 deterministically before write-time guard retries Backup #1
                        delay(80L)
                        Result.success("$baseUrl/full274s.flac")
                    }
                },
                verifyStreamUrl = { true } // Simulate sneaky preview bypassing Layer 1 probe
            )
            val retryDm = DownloadManager.createForTesting(
                downloadDir = retryDir,
                downloadDao = dao,
                httpClient = httpClient,
                userApiManager = retryUserApi
            )
            val retryFeedback = CompletableDeferred<String>()
            retryDm.enqueueDownload(retryTrack, AudioQuality.FLAC) { msg ->
                retryFeedback.complete(msg)
            }
            val retryMsg = withTimeout(10_000L) { retryFeedback.await() }
            assertTrue("Expected offline save success feedback, got: $retryMsg", retryMsg.startsWith("已离线保存"))
            assertTrue("Priority #0 preview must have been attempted", requestedPaths.contains("/preview30s.flac"))
            assertTrue("Backup #1 full FLAC must have been retried", requestedPaths.contains("/full274s.flac"))

            val completedEntity = dao.getById(retryTrack.id)
            assertNotNull(completedEntity)
            assertEquals(DownloadStatus.COMPLETED.name, completedEntity!!.status)
            assertNotNull(completedEntity.filePath)
            val savedFile = File(completedEntity.filePath!!)
            assertTrue("Saved full FLAC file must exist on disk", savedFile.isFile)
            assertFalse(
                "Saved file must be the genuine full FLAC, not preview",
                PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(savedFile, retryTrack.durationMs)
            )
            val leftoverParts = retryDir.listFiles()?.filter { it.name.endsWith(".part", ignoreCase = true) }.orEmpty()
            assertTrue("No stray .part files may remain after retry: $leftoverParts", leftoverParts.isEmpty())

            // 2. Write-time abort when ONLY preview source exists -> FAILED + 0 files on disk
            requestedPaths.clear()
            val abortTrack = Track(
                id = "wy_dl_abort_02",
                title = "PreviewOnlySong",
                artist = "TestArtist",
                source = MusicSource.WY,
                durationMs = 273_960L
            )
            val abortUserApi = UserApiManager.createForTesting(
                httpClient = httpClient,
                aggregator = MusicAggregator(httpClient),
                sources = listOf(previewSource),
                fetchStreamUrl = { _, _ -> Result.success("$baseUrl/preview30s.flac") },
                verifyStreamUrl = { true }
            )
            val abortDm = DownloadManager.createForTesting(
                downloadDir = abortDir,
                downloadDao = dao,
                httpClient = httpClient,
                userApiManager = abortUserApi
            )
            val abortFeedback = CompletableDeferred<String>()
            abortDm.enqueueDownload(abortTrack, AudioQuality.FLAC) { msg ->
                abortFeedback.complete(msg)
            }
            val abortMsg = withTimeout(10_000L) { abortFeedback.await() }
            assertTrue("Expected preview-abort feedback, got: $abortMsg", abortMsg.contains("获取到试听或截断音频，已放弃保存"))
            val failedEntity = dao.getById(abortTrack.id)
            assertNotNull(failedEntity)
            assertEquals(DownloadStatus.FAILED.name, failedEntity!!.status)
            assertNull(failedEntity.filePath)
            assertEquals("获取到试听或截断音频，已放弃保存", failedEntity.errorMessage)
            val residualAbortFiles = abortDir.listFiles().orEmpty()
            assertEquals("Abort must leave 0 files on disk", 0, residualAbortFiles.size)

            // 3. Read-time self-healing via getLocalCachedPath (explicit expectedDurationMs & trackJson fallback)
            val healDm = DownloadManager.createForTesting(
                downloadDir = healDir,
                downloadDao = dao,
                httpClient = httpClient,
                userApiManager = retryUserApi
            )
            val poisonedTrack = Track(
                id = "wy_dl_poison_03",
                title = "LegacyPreviewTrack",
                artist = "TestArtist",
                source = MusicSource.WY,
                durationMs = 273_960L
            )
            val poisonedFile = writeSizedTempAudioFile(healDir, "legacy_preview_30s.flac", previewFlacHeader, 3_500_000L)
            dao.upsert(
                DownloadEntity(
                    trackId = poisonedTrack.id,
                    trackJson = roomJson.encodeToString(poisonedTrack.copy(cachedFilePath = poisonedFile.absolutePath)),
                    quality = AudioQuality.FLAC.lxType,
                    status = DownloadStatus.COMPLETED.name,
                    progress = 1f,
                    filePath = poisonedFile.absolutePath,
                    totalBytes = poisonedFile.length(),
                    errorMessage = null
                )
            )
            assertNull(
                "Poisoned 30s FLAC download must return null on getLocalCachedPath",
                healDm.getLocalCachedPath(poisonedTrack.id, poisonedTrack.durationMs)
            )
            assertFalse("Poisoned offline file must be physically deleted from disk", poisonedFile.exists())
            assertNull("Poisoned DB row must be purged from DownloadDao", dao.getById(poisonedTrack.id))

            // Read-time fallback using default expectedDurationMs = 0L (reads durationMs from record.trackJson)
            val poisonedFallbackTrack = Track(
                id = "wy_dl_poison_fallback_04",
                title = "LegacyPreviewTrackJsonFallback",
                artist = "TestArtist",
                source = MusicSource.WY,
                durationMs = 273_960L
            )
            val poisonedFallbackFile = writeSizedTempAudioFile(
                healDir,
                "legacy_preview_fallback.flac",
                previewFlacHeader,
                3_500_000L
            )
            dao.upsert(
                DownloadEntity(
                    trackId = poisonedFallbackTrack.id,
                    trackJson = roomJson.encodeToString(poisonedFallbackTrack.copy(cachedFilePath = poisonedFallbackFile.absolutePath)),
                    quality = AudioQuality.FLAC.lxType,
                    status = DownloadStatus.COMPLETED.name,
                    progress = 1f,
                    filePath = poisonedFallbackFile.absolutePath,
                    totalBytes = poisonedFallbackFile.length(),
                    errorMessage = null
                )
            )
            assertNull(
                "Default expectedDurationMs=0L must still self-heal via trackJson duration",
                healDm.getLocalCachedPath(poisonedFallbackTrack.id)
            )
            assertFalse("Fallback poisoned file must be deleted from disk", poisonedFallbackFile.exists())
            assertNull("Fallback poisoned DB row must be deleted", dao.getById(poisonedFallbackTrack.id))

            // Healthy full 274s FLAC offline file remains intact and returns its absolute path
            val healthyTrack = Track(
                id = "wy_dl_healthy_05",
                title = "HealthyFullOfflineTrack",
                artist = "TestArtist",
                source = MusicSource.WY,
                durationMs = 273_960L
            )
            val healthyFile = writeSizedTempAudioFile(healDir, "healthy_full_274s.flac", fullFlacHeader, 28_500_000L)
            dao.upsert(
                DownloadEntity(
                    trackId = healthyTrack.id,
                    trackJson = roomJson.encodeToString(healthyTrack.copy(cachedFilePath = healthyFile.absolutePath)),
                    quality = AudioQuality.FLAC.lxType,
                    status = DownloadStatus.COMPLETED.name,
                    progress = 1f,
                    filePath = healthyFile.absolutePath,
                    totalBytes = healthyFile.length(),
                    errorMessage = null
                )
            )
            assertEquals(
                healthyFile.absolutePath,
                healDm.getLocalCachedPath(healthyTrack.id, healthyTrack.durationMs)
            )
            assertTrue("Healthy offline file must remain on disk", healthyFile.exists())
            assertNotNull("Healthy DB row must remain intact", dao.getById(healthyTrack.id))
        } finally {
            runCatching { server.close() }
            serverThread.join(1_000L)
            runCatching { tempRoot.deleteRecursively() }
        }
    }

    @androidx.annotation.OptIn(UnstableApi::class)
    @Test
    fun mediaCacheManagerEvictsSuspectedPreviewSpansWhilePreservingPartialAndFullTracks() {
        val tempDir = File(System.getProperty("java.io.tmpdir"), "lxpure_cache_span_test_${System.nanoTime()}")
        assertTrue(tempDir.mkdirs())
        try {
            val spansByKey = HashMap<String, NavigableSet<CacheSpan>>()
            val metadataByKey = HashMap<String, ContentMetadata>()
            val removedKeys = CopyOnWriteArrayList<String>()

            val fakeCache = Proxy.newProxyInstance(
                Media3Cache::class.java.classLoader,
                arrayOf(Media3Cache::class.java)
            ) { _, method, args ->
                when (method.name) {
                    "getContentMetadata" -> {
                        val key = args[0] as String
                        metadataByKey[key] ?: DefaultContentMetadata.EMPTY
                    }
                    "getCachedSpans" -> {
                        val key = args[0] as String
                        spansByKey[key] ?: TreeSet<CacheSpan>()
                    }
                    "removeResource" -> {
                        val key = args[0] as String
                        removedKeys.add(key)
                        spansByKey.remove(key)
                        metadataByKey.remove(key)
                        null
                    }
                    else -> when (method.returnType) {
                        java.lang.Boolean.TYPE -> false
                        java.lang.Integer.TYPE -> 0
                        java.lang.Long.TYPE -> 0L
                        else -> null
                    }
                }
            } as Media3Cache

            fun metadataWithLength(length: Long?): ContentMetadata = if (length == null) {
                DefaultContentMetadata.EMPTY
            } else {
                val mutations = ContentMetadataMutations()
                ContentMetadataMutations.setContentLength(mutations, length)
                DefaultContentMetadata.EMPTY.copyWithMutationsApplied(mutations)
            }

            fun registerSpan(key: String, file: File, contentLength: Long?) {
                val set = TreeSet<CacheSpan>()
                set.add(CacheSpan(key, 0L, file.length(), System.currentTimeMillis(), file))
                spansByKey[key] = set
                metadataByKey[key] = metadataWithLength(contentLength)
            }

            // 1. Cached 30s FLAC preview span (3.5 MB metadata length + 30s STREAMINFO) -> EVICTED
            val flac30sSpanFile = writeSizedTempAudioFile(
                tempDir,
                "span_flac30s.v3.exo",
                buildFlacHeader(sampleRate = 44_100, totalSamples = 1_323_000L),
                64 * 1024L
            )
            registerSpan("key_flac_30s", flac30sSpanFile, contentLength = 3_500_000L)
            assertTrue(
                "Cached 30s FLAC preview span must be evicted",
                MediaCacheManager.evictIfSuspectedPreviewFromCache(fakeCache, "key_flac_30s", 273_960L)
            )
            assertTrue(removedKeys.contains("key_flac_30s"))

            // 2. Cached 30s MP3 preview span (480_640L metadata length) -> EVICTED
            val mp330sSpanFile = writeSizedTempAudioFile(
                tempDir,
                "span_mp3_30s.v3.exo",
                buildMp3CbrFrames(bitrateKbps = 128, sampleRateHz = 44_100, frameCount = 3),
                64 * 1024L
            )
            registerSpan("key_mp3_30s", mp330sSpanFile, contentLength = 480_640L)
            assertTrue(
                "Cached 30s MP3 preview span must be evicted",
                MediaCacheManager.evictIfSuspectedPreviewFromCache(fakeCache, "key_mp3_30s", 273_960L)
            )
            assertTrue(removedKeys.contains("key_mp3_30s"))

            // 3. Partially buffered full 128k MP3 track (only 256 KB on disk, authoritative length = 4_400_000L) -> PRESERVED!
            val partialFullMp3SpanFile = writeSizedTempAudioFile(
                tempDir,
                "span_partial_full_mp3.v3.exo",
                buildMp3CbrFrames(bitrateKbps = 128, sampleRateHz = 44_100, frameCount = 3),
                256 * 1024L
            )
            registerSpan("key_partial_full_mp3", partialFullMp3SpanFile, contentLength = 4_400_000L)
            assertFalse(
                "Partially buffered full MP3 (256 KB cached of 4.4 MB upstream) must NEVER be evicted",
                MediaCacheManager.evictIfSuspectedPreviewFromCache(fakeCache, "key_partial_full_mp3", 273_960L)
            )
            assertFalse(removedKeys.contains("key_partial_full_mp3"))

            // 4. Partially buffered full MP3 with unset upstream ContentMetadata length -> PRESERVED!
            registerSpan("key_partial_unset_len", partialFullMp3SpanFile, contentLength = null)
            assertFalse(
                "Partially buffered CBR MP3 with unset ContentMetadata length must NEVER be evicted",
                MediaCacheManager.evictIfSuspectedPreviewFromCache(fakeCache, "key_partial_unset_len", 273_960L)
            )
            assertFalse(removedKeys.contains("key_partial_unset_len"))

            // 5. Full 274s FLAC span -> PRESERVED!
            val fullFlacSpanFile = writeSizedTempAudioFile(
                tempDir,
                "span_full_flac.v3.exo",
                buildFlacHeader(sampleRate = 44_100, totalSamples = 12_081_636L),
                256 * 1024L
            )
            registerSpan("key_full_flac", fullFlacSpanFile, contentLength = 28_500_000L)
            assertFalse(
                "Full 274s FLAC cached span must be preserved",
                MediaCacheManager.evictIfSuspectedPreviewFromCache(fakeCache, "key_full_flac", 273_960L)
            )
            assertFalse(removedKeys.contains("key_full_flac"))

            // 6. Genuine 45s short tracks -> PRESERVED!
            val shortFlacSpanFile = writeSizedTempAudioFile(
                tempDir,
                "span_short_45s.v3.exo",
                buildFlacHeader(sampleRate = 44_100, totalSamples = 1_984_500L),
                128 * 1024L
            )
            registerSpan("key_short_45s", shortFlacSpanFile, contentLength = 4_200_000L)
            assertFalse(
                "Genuine 45s short track must be preserved",
                MediaCacheManager.evictIfSuspectedPreviewFromCache(fakeCache, "key_short_45s", 45_000L)
            )
            assertFalse(removedKeys.contains("key_short_45s"))

            // 7. Missing cache key (empty spans + unset metadata) -> false, no removeResource
            assertFalse(
                MediaCacheManager.evictIfSuspectedPreviewFromCache(fakeCache, "key_missing", 273_960L)
            )
            assertFalse(removedKeys.contains("key_missing"))
        } finally {
            runCatching { tempDir.deleteRecursively() }
        }
    }

    @Test
    fun adversarialAndOverflowFuzz1000CasesHoldAllInvariantsWithoutExceptions() {
        // Explicit QA BUG-1 overflow & invalid-FLAC parity regressions
        assertFalse(
            "Long.MAX_VALUE expectedDurationMs must never overflow signed multiplication",
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs = Long.MAX_VALUE,
                totalBytes = Long.MAX_VALUE
            )
        )
        assertFalse(
            "Corrupt astronomical expectedDurationMs must not wrap and false-reject",
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs = Long.MAX_VALUE,
                totalBytes = 480_640L
            )
        )
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs = 273_960L,
                totalBytes = Long.MAX_VALUE
            )
        )

        val fullFlacHdr = buildFlacHeader(sampleRate = 44_100, totalSamples = 12_081_636L)
        val overflowFlacInsp = PlaybackRecoveryPolicy.inspectAudioHeader(fullFlacHdr, totalBytes = Long.MAX_VALUE)
        assertEquals(ProbeAudioContainer.FLAC, overflowFlacInsp.container)
        assertEquals(273_960L, overflowFlacInsp.durationMs)
        assertNull("FLAC bitrate with Long.MAX_VALUE totalBytes must safely return null", overflowFlacInsp.bitrateKbps)
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(273_960L, Long.MAX_VALUE, overflowFlacInsp)
        )

        val cbrMp3Hdr = buildMp3CbrFrames(bitrateKbps = 128, sampleRateHz = 44_100, frameCount = 3)
        val overflowMp3Insp = PlaybackRecoveryPolicy.inspectAudioHeader(cbrMp3Hdr, totalBytes = Long.MAX_VALUE)
        assertEquals(ProbeAudioContainer.MP3, overflowMp3Insp.container)
        assertNull("MP3 CBR duration with Long.MAX_VALUE totalBytes must safely return null", overflowMp3Insp.durationMs)
        assertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(273_960L, Long.MAX_VALUE, overflowMp3Insp)
        )

        // Corrupt FLAC header with sampleRate == 0 followed by valid MP3 sync bytes must return UNKNOWN (no fall-through!)
        val corruptFlacZeroSr = buildFlacHeader(sampleRate = 0, totalSamples = 1_323_000L) + cbrMp3Hdr
        val corruptFlacInsp = PlaybackRecoveryPolicy.inspectAudioHeader(corruptFlacZeroSr, totalBytes = 480_640L)
        assertEquals(
            "FLAC STREAMINFO with sampleRate == 0 must return UNKNOWN without falling through to MP3 scan",
            AudioHeaderInspection(ProbeAudioContainer.UNKNOWN, null, null, null, 0L),
            corruptFlacInsp
        )

        // 1,000-case deterministic adversarial fuzzing
        val rng = Random(20261205)
        val extremeLongs = longArrayOf(
            Long.MIN_VALUE,
            Long.MIN_VALUE + 1L,
            -1_000_000L,
            -1L,
            0L,
            1L,
            59_999L,
            60_000L,
            89_999L,
            90_000L,
            240_000L,
            480_640L,
            Long.MAX_VALUE / 8L,
            Long.MAX_VALUE / 8L + 1L,
            Long.MAX_VALUE / 5_500L,
            Long.MAX_VALUE - 1L,
            Long.MAX_VALUE
        )

        fun pickExtremeOrRandomLong(): Long = if (rng.nextInt(3) == 0) {
            extremeLongs[rng.nextInt(extremeLongs.size)]
        } else {
            rng.nextLong()
        }

        val tempDir = File(System.getProperty("java.io.tmpdir"), "lxpure_fuzz_test_${System.nanoTime()}")
        assertTrue(tempDir.mkdirs())
        try {
            repeat(1_000) { idx ->
                val blob: ByteArray = when (idx % 6) {
                    0 -> ByteArray(rng.nextInt(0, PlaybackRecoveryPolicy.STREAM_PROBE_RANGE_BYTES + 1)).also {
                        rng.nextBytes(it)
                    }
                    1 -> {
                        // Extreme ID3v2 header (including max synchsafe 0x0FFFFFFF + footer flag 0x10)
                        val len = rng.nextInt(10, 512)
                        ByteArray(len).also { buf ->
                            rng.nextBytes(buf)
                            buf[0] = 'I'.code.toByte()
                            buf[1] = 'D'.code.toByte()
                            buf[2] = '3'.code.toByte()
                            buf[3] = rng.nextInt(0, 6).toByte()
                            buf[4] = if (rng.nextBoolean()) 0x00 else 0xFF.toByte()
                            buf[5] = if (rng.nextBoolean()) 0x10 else rng.nextInt(0, 256).toByte()
                            val extremeSize = if (rng.nextBoolean()) 0x0FFFFFFF else rng.nextInt(0, 4096)
                            buf[6] = ((extremeSize ushr 21) and 0x7F).toByte()
                            buf[7] = ((extremeSize ushr 14) and 0x7F).toByte()
                            buf[8] = ((extremeSize ushr 7) and 0x7F).toByte()
                            buf[9] = (extremeSize and 0x7F).toByte()
                        }
                    }
                    2 -> {
                        // fLaC magic with random/corrupt STREAMINFO & stray MP3 sync bytes
                        val len = rng.nextInt(4, 256)
                        ByteArray(len).also { buf ->
                            rng.nextBytes(buf)
                            buf[0] = 'f'.code.toByte()
                            buf[1] = 'L'.code.toByte()
                            buf[2] = 'a'.code.toByte()
                            buf[3] = 'C'.code.toByte()
                            if (len >= 42 && rng.nextBoolean()) {
                                buf[4] = 0x00
                                buf[5] = 0x00
                                buf[6] = 0x00
                                buf[7] = 34
                                if (rng.nextBoolean()) {
                                    // Zero sample rate edge case
                                    buf[18] = 0
                                    buf[19] = 0
                                    buf[20] = (buf[20].toInt() and 0x0F).toByte()
                                }
                            }
                        }
                    }
                    3 -> {
                        // Stray 0xFF 0xE0..0xFF sync bytes + Xing/Info/VBRI markers with extreme uint32
                        val len = rng.nextInt(64, 1024)
                        ByteArray(len).also { buf ->
                            rng.nextBytes(buf)
                            val pos = rng.nextInt(0, len - 40)
                            buf[pos] = 0xFF.toByte()
                            buf[pos + 1] = (0xE0 or rng.nextInt(0, 32)).toByte()
                            if (pos + 48 < len) {
                                val marker = when (idx % 3) {
                                    0 -> "Xing"
                                    1 -> "Info"
                                    else -> "VBRI"
                                }
                                for (k in 0..3) buf[pos + 36 + k] = marker[k].code.toByte()
                            }
                        }
                    }
                    4 -> {
                        if (rng.nextBoolean()) {
                            buildFlacHeader(
                                sampleRate = listOf(0, 8_000, 44_100, 48_000, 96_000)[rng.nextInt(5)],
                                totalSamples = listOf(0L, 1L, 1_323_000L, 12_081_636L, 0x0F_FFFF_FFFFL)[rng.nextInt(5)]
                            )
                        } else {
                            prependId3v2Tag(
                                bodySize = rng.nextInt(0, 2048),
                                payload = buildMp3CbrFrames(
                                    bitrateKbps = listOf(32, 64, 128, 192, 320)[rng.nextInt(5)],
                                    sampleRateHz = listOf(32_000, 44_100, 48_000)[rng.nextInt(3)],
                                    frameCount = 2
                                ),
                                includeBodyBytes = rng.nextBoolean()
                            )
                        }
                    }
                    else -> ByteArray(rng.nextInt(0, 17)).also { rng.nextBytes(it) }
                }

                val totalBytes: Long? = if (rng.nextInt(5) == 0) null else pickExtremeOrRandomLong()
                val expectedDur = pickExtremeOrRandomLong()
                val playerDur = pickExtremeOrRandomLong()
                val endedPos = pickExtremeOrRandomLong()

                val inspection = PlaybackRecoveryPolicy.inspectAudioHeader(blob, totalBytes)
                assertTrue("audioDataOffsetBytes must be >= 0 at case $idx", inspection.audioDataOffsetBytes >= 0L)
                assertTrue(
                    "durationMs must be null or >= 0 at case $idx",
                    inspection.durationMs == null || inspection.durationMs >= 0L
                )
                assertTrue(
                    "bitrateKbps must be null or > 0 at case $idx",
                    inspection.bitrateKbps == null || inspection.bitrateKbps > 0
                )
                assertTrue(
                    "sampleRateHz must be null or > 0 at case $idx",
                    inspection.sampleRateHz == null || inspection.sampleRateHz > 0
                )

                val probeSuspected = PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                    expectedDurationMs = expectedDur,
                    totalBytes = totalBytes,
                    headerInspection = inspection
                )
                val sizeSuspected = PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(expectedDur, totalBytes)
                if (expectedDur < PlaybackRecoveryPolicy.MIN_EXPECTED_DURATION_FOR_PREVIEW_CHECK_MS) {
                    assertFalse("expectedDur < 90s must NEVER trigger preview probe at case $idx", probeSuspected)
                    assertFalse("expectedDur < 90s must NEVER trigger size preview at case $idx", sizeSuspected)
                }

                // Local/offline tracks must NEVER trigger truncated EOF
                assertFalse(
                    "isLocalOrOfflineTrack=true must NEVER trigger truncated EOF at case $idx",
                    PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                        expectedDurationMs = expectedDur,
                        playerDurationMs = playerDur,
                        endedPositionMs = endedPos,
                        isLocalOrOfflineTrack = true
                    )
                )
                val remoteTruncated = PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                    expectedDurationMs = expectedDur,
                    playerDurationMs = playerDur,
                    endedPositionMs = endedPos,
                    isLocalOrOfflineTrack = false
                )
                if (expectedDur < PlaybackRecoveryPolicy.MIN_DURATION_FOR_TRUNCATED_EOF_CHECK_MS &&
                    playerDur < PlaybackRecoveryPolicy.MIN_DURATION_FOR_TRUNCATED_EOF_CHECK_MS
                ) {
                    assertFalse("Durations < 60s must NEVER trigger truncated EOF at case $idx", remoteTruncated)
                }

                // Exercise real disk reads on 50 representative fuzz cases
                if (idx % 20 == 0) {
                    val f = File(tempDir, "fuzz_$idx.bin").apply { writeBytes(blob) }
                    val localSuspected = PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(f, expectedDur)
                    if (expectedDur < PlaybackRecoveryPolicy.MIN_EXPECTED_DURATION_FOR_PREVIEW_CHECK_MS || blob.isEmpty()) {
                        assertFalse("Short/empty disk fuzz file must not trigger preview at case $idx", localSuspected)
                    }
                    f.delete()
                }
            }
        } finally {
            runCatching { tempDir.deleteRecursively() }
        }
    }
}
