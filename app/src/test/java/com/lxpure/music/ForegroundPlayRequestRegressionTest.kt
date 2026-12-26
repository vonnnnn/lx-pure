package com.lxpure.music

import androidx.media3.common.Player
import com.lxpure.music.core.player.ExternalPlayResolution
import com.lxpure.music.core.player.NotificationUpdateOrigin
import com.lxpure.music.core.player.PlaybackForwardingPlayer
import com.lxpure.music.core.player.PlaybackRecoveryPolicy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.lang.reflect.Proxy

/**
 * Regression guard for the vivo (Android 15) background ANR
 * "Context.startForegroundService() did not then call Service.startForeground()":
 * an external Play arriving during an async reload must never be a silent no-op, and
 * PlaybackService must re-check foreground after every external Play request.
 */
class ForegroundPlayRequestRegressionTest {

    @Test
    fun externalPlayDuringInFlightLoadReassertsInsteadOfSilentNoOp() {
        // Regression: previously `if (isAwaitingMediaLoad) return` left no state diff for Media3.
        assertEquals(
            ExternalPlayResolution.REASSERT_IN_FLIGHT_LOAD,
            PlaybackRecoveryPolicy.resolveExternalPlayWhenReloadNeeded(
                suppressResumptionFailureFallbackPlay = false,
                isAwaitingMediaLoad = true,
                controllerAlreadyPlayingExpectedMedia = false,
                currentIndex = 3
            )
        )
        // In-flight load wins over "already playing" so a repeated tap always re-asserts.
        assertEquals(
            ExternalPlayResolution.REASSERT_IN_FLIGHT_LOAD,
            PlaybackRecoveryPolicy.resolveExternalPlayWhenReloadNeeded(
                suppressResumptionFailureFallbackPlay = false,
                isAwaitingMediaLoad = true,
                controllerAlreadyPlayingExpectedMedia = true,
                currentIndex = 3
            )
        )
    }

    @Test
    fun externalPlayResolutionPreservesOriginalBranchOrder() {
        // Media3's fallback play right after a failed resumption stays suppressed (highest priority).
        assertEquals(
            ExternalPlayResolution.SUPPRESSED_AFTER_RESUMPTION_FAILURE,
            PlaybackRecoveryPolicy.resolveExternalPlayWhenReloadNeeded(
                suppressResumptionFailureFallbackPlay = true,
                isAwaitingMediaLoad = true,
                controllerAlreadyPlayingExpectedMedia = true,
                currentIndex = 0
            )
        )
        assertEquals(
            ExternalPlayResolution.ALREADY_PLAYING_EXPECTED,
            PlaybackRecoveryPolicy.resolveExternalPlayWhenReloadNeeded(
                suppressResumptionFailureFallbackPlay = false,
                isAwaitingMediaLoad = false,
                controllerAlreadyPlayingExpectedMedia = true,
                currentIndex = 0
            )
        )
        assertEquals(
            ExternalPlayResolution.RELOAD_CURRENT,
            PlaybackRecoveryPolicy.resolveExternalPlayWhenReloadNeeded(
                suppressResumptionFailureFallbackPlay = false,
                isAwaitingMediaLoad = false,
                controllerAlreadyPlayingExpectedMedia = false,
                currentIndex = 0
            )
        )
        assertEquals(
            ExternalPlayResolution.NOTHING_TO_PLAY,
            PlaybackRecoveryPolicy.resolveExternalPlayWhenReloadNeeded(
                suppressResumptionFailureFallbackPlay = false,
                isAwaitingMediaLoad = false,
                controllerAlreadyPlayingExpectedMedia = false,
                currentIndex = -1
            )
        )
    }

    @Test
    fun forceForegroundOnlyWhenNotForegroundAndSessionWantsToPlay() {
        fun decide(ongoing: Boolean, pwr: Boolean, state: Int, media: Boolean) =
            PlaybackRecoveryPolicy.shouldForceForegroundAfterPlayRequest(ongoing, pwr, state, media)

        assertTrue(decide(ongoing = false, pwr = true, state = Player.STATE_BUFFERING, media = true))
        assertTrue(decide(ongoing = false, pwr = true, state = Player.STATE_READY, media = true))

        // Already foreground: never re-promote.
        assertFalse(decide(ongoing = true, pwr = true, state = Player.STATE_BUFFERING, media = true))
        // Paused / user pressed pause within the recheck window.
        assertFalse(decide(ongoing = false, pwr = false, state = Player.STATE_READY, media = true))
        // Idle / ended: Media3 would cancel the notification; never force foreground.
        assertFalse(decide(ongoing = false, pwr = true, state = Player.STATE_IDLE, media = true))
        assertFalse(decide(ongoing = false, pwr = true, state = Player.STATE_ENDED, media = true))
        // Empty timeline: nothing presentable.
        assertFalse(decide(ongoing = false, pwr = true, state = Player.STATE_BUFFERING, media = false))
    }

    @Test
    fun foregroundRecheckDelaysStayInsideSystemAllowanceAfterControllerCatchUp() {
        val delays = PlaybackRecoveryPolicy.FOREGROUND_RECHECK_DELAYS_AFTER_PLAY_MS
        assertTrue(delays.isNotEmpty())
        // First check waits for Media3's in-process notification controller snapshot to catch up.
        assertTrue(delays.first() >= 100L)
        // Ascending and comfortably inside the ~10s startForeground / allowlist window.
        for (i in 1 until delays.size) assertTrue(delays[i] > delays[i - 1])
        assertTrue(delays.last() <= 5_000L)
    }

    @Test
    fun foregroundServiceStartNotAllowedMatchedOnlyOnApi31Plus() {
        val name = "android.app.ForegroundServiceStartNotAllowedException"
        assertTrue(PlaybackRecoveryPolicy.isForegroundServiceStartNotAllowedClass(name, 31))
        assertTrue(PlaybackRecoveryPolicy.isForegroundServiceStartNotAllowedClass(name, 35))
        assertFalse(PlaybackRecoveryPolicy.isForegroundServiceStartNotAllowedClass(name, 30))
        assertFalse(PlaybackRecoveryPolicy.isForegroundServiceStartNotAllowedClass("java.lang.IllegalStateException", 35))
    }

    @Test
    fun forwardingPlayerNotifiesEveryPlayRequestOnBothBranches() {
        val baseCalls = mutableListOf<String>()
        val fakeBasePlayer = Proxy.newProxyInstance(
            Player::class.java.classLoader,
            arrayOf(Player::class.java)
        ) { _, method, _ ->
            when (method.name) {
                "play", "pause" -> {
                    baseCalls.add(method.name)
                    null
                }
                else -> when (method.returnType) {
                    java.lang.Boolean.TYPE -> false
                    java.lang.Integer.TYPE -> Player.STATE_READY
                    java.lang.Long.TYPE -> 0L
                    java.lang.Float.TYPE -> 1f
                    Player.Commands::class.java -> Player.Commands.EMPTY
                    else -> null
                }
            }
        } as Player

        var needsReload = true
        var reloads = 0
        var externalPlays = 0
        var playRequests = 0
        val forwarding = PlaybackForwardingPlayer(
            basePlayer = fakeBasePlayer,
            hasQueue = { true },
            canSkipPrevious = { true },
            canSkipNext = { true },
            needsReloadForCurrentTrack = { needsReload },
            onExternalPlay = { externalPlays++ },
            onResumeOrReload = { reloads++ },
            onNext = {},
            onPrevious = {},
            onPlayRequested = { playRequests++ }
        )

        // Reload branch (stale/idle track): still reports the play request.
        forwarding.play()
        assertEquals(1, reloads)
        assertEquals(0, externalPlays)
        assertEquals(1, playRequests)
        assertTrue(baseCalls.isEmpty())

        // Repeated tap while the reload is in flight: reported again (no silent drop).
        forwarding.play()
        assertEquals(2, playRequests)

        // Direct branch (prepared track).
        needsReload = false
        forwarding.play()
        assertEquals(1, externalPlays)
        assertEquals(3, playRequests)
        assertEquals(listOf("play"), baseCalls)

        // setPlayWhenReady(true) routes through play(); pause never reports a play request.
        forwarding.playWhenReady = true
        assertEquals(4, playRequests)
        forwarding.pause()
        assertEquals(4, playRequests)
    }

    @Test
    fun onlySelfInitiatedForegroundDenialsMayBeSwallowed() {
        // Media3-requested foreground denial must propagate: Media3's onUpdateNotificationInternal
        // reports it and, on Android 12/12L, drops the play instead of playing without FGS.
        assertFalse(PlaybackRecoveryPolicy.shouldSwallowForegroundDenial(NotificationUpdateOrigin.MEDIA3_REQUESTED_FOREGROUND))
        // Updates the service starts itself bypass Media3's catch, so they degrade instead of crashing.
        assertTrue(PlaybackRecoveryPolicy.shouldSwallowForegroundDenial(NotificationUpdateOrigin.SERVICE_ESCALATION))
        assertTrue(PlaybackRecoveryPolicy.shouldSwallowForegroundDenial(NotificationUpdateOrigin.SERVICE_DIRECT))
    }
}
