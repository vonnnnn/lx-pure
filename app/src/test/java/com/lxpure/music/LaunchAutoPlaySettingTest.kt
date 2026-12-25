package com.lxpure.music

import android.app.Application
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import coil.ImageLoader
import com.lxpure.music.core.download.DownloadManager
import com.lxpure.music.core.musicsdk.MusicAggregator
import com.lxpure.music.core.network.EffectiveQualityDecision
import com.lxpure.music.core.network.NetworkQualityAdvisor
import com.lxpure.music.core.player.MediaCacheManager
import com.lxpure.music.core.player.PlaybackStartDispatchForTesting
import com.lxpure.music.core.player.PlayerController
import com.lxpure.music.core.player.PlayerUiEvent
import com.lxpure.music.core.userapi.UserApiManager
import com.lxpure.music.data.local.DownloadDao
import com.lxpure.music.data.local.DownloadEntity
import com.lxpure.music.data.local.PlaybackSessionStore
import com.lxpure.music.data.local.SettingsDataStore
import com.lxpure.music.data.repository.LibraryRepository
import com.lxpure.music.domain.model.AppSettings
import com.lxpure.music.domain.model.AudioQuality
import com.lxpure.music.domain.model.MusicSource
import com.lxpure.music.domain.model.PlaybackQueueSource
import com.lxpure.music.domain.model.QueueSourceType
import com.lxpure.music.domain.model.RepeatMode
import com.lxpure.music.domain.model.Track
import com.lxpure.music.domain.model.UserApiRuntimeStatus
import com.lxpure.music.domain.model.UserApiSource
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.IOException
import java.lang.reflect.Proxy
import java.nio.file.Files
import java.util.concurrent.CopyOnWriteArrayList

class LaunchAutoPlaySettingTest {

    @Suppress("UNCHECKED_CAST")
    private fun <T> allocateStub(clazz: Class<T>): T {
        val unsafeClass = Class.forName("sun.misc.Unsafe")
        val field = unsafeClass.getDeclaredField("theUnsafe").apply { isAccessible = true }
        val unsafe = field.get(null)
        val allocateInstance = unsafeClass.getMethod("allocateInstance", Class::class.java)
        return allocateInstance.invoke(unsafe, clazz) as T
    }

    private fun createDummyImageLoader(): ImageLoader =
        Proxy.newProxyInstance(
            ImageLoader::class.java.classLoader,
            arrayOf(ImageLoader::class.java)
        ) { _, method, _ ->
            when (method.returnType) {
                java.lang.Boolean.TYPE -> false
                java.lang.Integer.TYPE -> 0
                java.lang.Long.TYPE -> 0L
                else -> null
            }
        } as ImageLoader

    private fun createMockHttpClient(): OkHttpClient =
        OkHttpClient.Builder()
            .addInterceptor(Interceptor { chain ->
                Response.Builder()
                    .request(chain.request())
                    .protocol(Protocol.HTTP_1_1)
                    .code(200)
                    .message("OK")
                    .body("""{"code": 200}""".toResponseBody("application/json; charset=utf-8".toMediaType()))
                    .build()
            })
            .build()

    private class FakeDownloadDao : DownloadDao {
        private val records = linkedMapOf<String, DownloadEntity>()
        override fun observeAll(): Flow<List<DownloadEntity>> = flowOf(records.values.toList())
        override suspend fun getById(trackId: String): DownloadEntity? = records[trackId]
        override suspend fun getInProgressOnce(): List<DownloadEntity> = emptyList()
        override suspend fun getCompletedOnce(): List<DownloadEntity> = emptyList()
        override suspend fun countCompletedOnce(): Int = 0
        override suspend fun upsert(entity: DownloadEntity) {
            records[entity.trackId] = entity
        }
        override suspend fun delete(trackId: String) {
            records.remove(trackId)
        }
    }

    private fun testSource(id: String = "src_1"): UserApiSource = UserApiSource(
        id = id,
        name = "TestSource-$id",
        description = "",
        version = "1.0.0",
        author = "dev",
        homepage = "",
        script = "/* $id */",
        sourceUrl = null,
        enabled = true,
        priority = 0,
        status = UserApiRuntimeStatus.READY,
        supportedPlatforms = mapOf("wy" to listOf("128k", "320k", "flac", "flac24bit"))
    )

    private fun sampleOnlineTracks(): List<Track> = listOf(
        Track(
            id = "wy_1001",
            title = "晴天",
            artist = "周杰伦",
            album = "叶惠美",
            source = MusicSource.WY,
            songmid = "1001",
            durationMs = 269_000L
        ),
        Track(
            id = "wy_1002",
            title = "七里香",
            artist = "周杰伦",
            album = "七里香",
            source = MusicSource.WY,
            songmid = "1002",
            durationMs = 299_000L
        )
    )

    private fun sampleLocalTrack(): Track = Track(
        id = "local_9001",
        title = "Local Lossless",
        artist = "Indie Artist",
        album = "Studio Tape",
        source = MusicSource.LOCAL,
        durationMs = 215_000L,
        localUri = "content://media/external/audio/media/9001"
    )

    private fun createTestHarness(
        settings: AppSettings = AppSettings(),
        sources: List<UserApiSource> = listOf(testSource()),
        fetchStreamUrl: suspend (String) -> Result<String> = { id ->
            Result.success("https://cdn.example.com/$id.flac")
        }
    ): TestHarness {
        val tempRoot = Files.createTempDirectory("lx_launch_autoplay_test").toFile().apply {
            deleteOnExit()
        }
        val sessionDir = File(tempRoot, "session").apply { mkdirs() }
        val downloadDir = File(tempRoot, "downloads").apply { mkdirs() }
        val httpClient = createMockHttpClient()
        val aggregator = MusicAggregator(httpClient)
        val resolveCalls = CopyOnWriteArrayList<String>()
        val apiManager = UserApiManager.createForTesting(
            httpClient = httpClient,
            aggregator = aggregator,
            sources = sources,
            fetchStreamUrl = { cand, _ ->
                resolveCalls.add("${cand.source.id}:${cand.track.id}:${cand.quality.lxType}")
                fetchStreamUrl(cand.track.id)
            }
        )
        val downloadManager = DownloadManager.createForTesting(
            downloadDir = downloadDir,
            downloadDao = FakeDownloadDao(),
            httpClient = httpClient,
            userApiManager = apiManager
        )
        val sessionStore = PlaybackSessionStore(sessionDir)
        val settingsFlow = MutableStateFlow(settings)
        val startedPlaybacks = CopyOnWriteArrayList<PlaybackStartDispatchForTesting>()
        val controller = PlayerController.createForTesting(
            context = allocateStub(Application::class.java),
            imageLoader = createDummyImageLoader(),
            networkAdvisor = allocateStub(NetworkQualityAdvisor::class.java),
            mediaCacheManager = allocateStub(MediaCacheManager::class.java),
            settingsDataStore = allocateStub(SettingsDataStore::class.java),
            libraryRepository = allocateStub(LibraryRepository::class.java),
            playbackSessionStore = sessionStore,
            userApiManager = apiManager,
            musicAggregator = aggregator,
            downloadManager = downloadManager,
            mainDispatcher = Dispatchers.Unconfined,
            settingsFlow = settingsFlow,
            qualityDecisionOverride = { appSettings ->
                EffectiveQualityDecision(appSettings.preferredQuality, downgradedForCellular = false)
            },
            onStartPlaybackForTesting = { dispatch ->
                startedPlaybacks.add(dispatch)
            }
        )
        return TestHarness(
            controller = controller,
            sessionStore = sessionStore,
            settingsFlow = settingsFlow,
            resolveCalls = resolveCalls,
            startedPlaybacks = startedPlaybacks
        )
    }

    private data class TestHarness(
        val controller: PlayerController,
        val sessionStore: PlaybackSessionStore,
        val settingsFlow: MutableStateFlow<AppSettings>,
        val resolveCalls: CopyOnWriteArrayList<String>,
        val startedPlaybacks: CopyOnWriteArrayList<PlaybackStartDispatchForTesting>
    )

    // =========================================================================
    // 1. SettingsDataStore default (true), legacy compatibility, round-trip & IOException fallback
    // =========================================================================

    @Test
    fun settingsDataStoreDefaultsDisableAutoPlayOnLaunchTrueAndRoundTripsPersistence() = runBlocking {
        assertTrue(AppSettings().disableAutoPlayOnLaunch)

        val tempDir = Files.createTempDirectory("lx_settings_datastore_test").toFile().apply {
            deleteOnExit()
        }
        val scope1 = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val dsFile = File(tempDir, "lx_pure_settings.preferences_pb")
        try {
            val dataStore1 = PreferenceDataStoreFactory.create(
                scope = scope1,
                produceFile = { dsFile }
            )
            // Seed legacy preference payload without `disable_auto_play_on_launch`
            dataStore1.edit { prefs ->
                prefs[stringPreferencesKey("preferred_quality")] = AudioQuality.Q320K.lxType
            }

            val store1 = SettingsDataStore(dataStore1)
            val initial = store1.settings.first()
            assertTrue("Missing key must default disableAutoPlayOnLaunch to true", initial.disableAutoPlayOnLaunch)
            assertEquals(AudioQuality.Q320K, initial.preferredQuality)

            // Toggle OFF -> false
            store1.setDisableAutoPlayOnLaunch(false)
            assertFalse(store1.settings.first().disableAutoPlayOnLaunch)

            // Toggle back ON -> true
            store1.setDisableAutoPlayOnLaunch(true)
            assertTrue(store1.settings.first().disableAutoPlayOnLaunch)

            // Persist false across a new DataStore instance (simulates cold restart)
            store1.setDisableAutoPlayOnLaunch(false)
        } finally {
            scope1.coroutineContext[Job]?.cancelAndJoin()
        }

        val scope2 = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        try {
            val dataStore2 = PreferenceDataStoreFactory.create(
                scope = scope2,
                produceFile = { dsFile }
            )
            val reloaded = SettingsDataStore(dataStore2).settings.first()
            assertFalse(reloaded.disableAutoPlayOnLaunch)
            assertEquals(AudioQuality.Q320K, reloaded.preferredQuality)
        } finally {
            scope2.coroutineContext[Job]?.cancelAndJoin()
        }

        // IOException fallback on DataStore read emits default AppSettings with disableAutoPlayOnLaunch = true
        val failingDataStore = object : DataStore<Preferences> {
            override val data: Flow<Preferences> = flow { throw IOException("simulated disk error") }
            override suspend fun updateData(transform: suspend (t: Preferences) -> Preferences): Preferences =
                throw IOException("simulated write error")
        }
        val fallbackSettings = SettingsDataStore(failingDataStore).settings.first()
        assertTrue(fallbackSettings.disableAutoPlayOnLaunch)
    }

    // =========================================================================
    // 2. Default-ON (disableAutoPlayOnLaunch = true): restores paused queue without playback
    // =========================================================================

    @Test
    fun defaultDisableAutoPlayOnLaunchRestoresQueueAndPositionWithoutStartingPlayback() = runBlocking {
        val harness = createTestHarness(settings = AppSettings(disableAutoPlayOnLaunch = true))
        val tracks = sampleOnlineTracks()
        val queueSource = PlaybackQueueSource(QueueSourceType.HISTORY, "最近播放")
        harness.sessionStore.saveQueueAndCursor(
            queue = tracks,
            queueSource = queueSource,
            currentIndex = 1,
            positionMs = 45_678L,
            durationMs = 299_000L,
            repeatMode = RepeatMode.SINGLE_LOOP,
            activeQualityBadge = "SQ",
            activeProviderName = "TestSource"
        )

        harness.controller.markUiLaunchedForAutoPlay()
        harness.controller.restoreSessionOnLaunchForTesting()

        val state = harness.controller.state.value
        assertEquals(tracks, state.queue)
        assertEquals(1, state.currentIndex)
        assertEquals("wy_1002", state.currentTrack?.id)
        assertEquals(45_678L, state.positionMs)
        assertEquals(299_000L, state.durationMs)
        assertEquals(RepeatMode.SINGLE_LOOP, state.repeatMode)
        assertEquals(queueSource, state.queueSource)
        assertEquals("SQ", state.activeQualityBadge)
        assertEquals("TestSource", state.activeProviderName)
        assertFalse(state.isPlaying)
        assertFalse(state.isBuffering)
        assertEquals(45_678L, harness.controller.progress.value.positionMs)
        assertTrue("Default ON must not resolve streams on launch", harness.resolveCalls.isEmpty())
        assertTrue("Default ON must not start playback on launch", harness.startedPlaybacks.isEmpty())
        assertTrue(harness.controller.hasHandledLaunchAutoPlayForTesting())

        // User explicitly taps Play after paused restore -> resumes from restored position
        harness.controller.togglePlayPause()
        harness.controller.awaitLaunchAutoPlayForTesting()
        assertEquals(1, harness.startedPlaybacks.size)
        assertEquals("wy_1002", harness.startedPlaybacks[0].track.id)
        assertEquals(45_678L, harness.startedPlaybacks[0].startPositionMs)
        assertTrue(harness.controller.state.value.isPlaying)
    }

    // =========================================================================
    // 3. Disabled (disableAutoPlayOnLaunch = false): auto-plays across both UI-launch orderings
    //    for both online stream tracks and local tracks
    // =========================================================================

    @Test
    fun disabledAutoPlayGuardStartsPlaybackAcrossBothUiLaunchOrderingsForOnlineAndLocalTracks() = runBlocking {
        // Ordering A: markUiLaunchedForAutoPlay() called BEFORE restore completes (online track)
        run {
            val harness = createTestHarness(settings = AppSettings(disableAutoPlayOnLaunch = false))
            val tracks = sampleOnlineTracks()
            harness.sessionStore.saveQueueAndCursor(
                queue = tracks,
                queueSource = PlaybackQueueSource(QueueSourceType.FAVORITES, "我喜欢的"),
                currentIndex = 1,
                positionMs = 62_500L,
                durationMs = 299_000L,
                repeatMode = RepeatMode.LIST_LOOP,
                activeQualityBadge = "HQ",
                activeProviderName = "TestSource"
            )

            harness.controller.markUiLaunchedForAutoPlay()
            harness.controller.restoreSessionOnLaunchForTesting()

            assertEquals(1, harness.resolveCalls.size)
            assertEquals(1, harness.startedPlaybacks.size)
            val dispatch = harness.startedPlaybacks[0]
            assertEquals("wy_1002", dispatch.track.id)
            assertEquals("https://cdn.example.com/wy_1002.flac", dispatch.mediaUri)
            assertEquals(62_500L, dispatch.startPositionMs)
            assertTrue(harness.controller.state.value.isPlaying)
            assertFalse(harness.controller.state.value.isBuffering)
            assertEquals(62_500L, harness.controller.state.value.positionMs)
        }

        // Ordering B: restore completes BEFORE markUiLaunchedForAutoPlay() (local track)
        run {
            val harness = createTestHarness(settings = AppSettings(disableAutoPlayOnLaunch = false))
            val localTrack = sampleLocalTrack()
            harness.sessionStore.saveQueueAndCursor(
                queue = listOf(localTrack),
                queueSource = PlaybackQueueSource(QueueSourceType.LOCAL, "本地音乐"),
                currentIndex = 0,
                positionMs = 31_200L,
                durationMs = 215_000L,
                repeatMode = RepeatMode.SEQUENTIAL,
                activeQualityBadge = "LOCAL",
                activeProviderName = "本地音频"
            )

            // Restore completes before MainActivity.onCreate()
            harness.controller.restoreSessionOnLaunchForTesting()
            assertFalse("Before UI launch, restore must remain paused", harness.controller.state.value.isPlaying)
            assertTrue("Before UI launch, playback must not start", harness.startedPlaybacks.isEmpty())
            assertFalse(harness.controller.hasHandledLaunchAutoPlayForTesting())

            // Now MainActivity.onCreate() signals UI launch
            harness.controller.markUiLaunchedForAutoPlay()
            harness.controller.awaitLaunchAutoPlayForTesting()

            assertTrue("Local track does not hit online UserApiManager", harness.resolveCalls.isEmpty())
            assertEquals(1, harness.startedPlaybacks.size)
            val dispatch = harness.startedPlaybacks[0]
            assertEquals("local_9001", dispatch.track.id)
            assertEquals("content://media/external/audio/media/9001", dispatch.mediaUri)
            assertEquals("LOCAL", dispatch.qualityBadge)
            assertEquals(31_200L, dispatch.startPositionMs)
            assertTrue(harness.controller.state.value.isPlaying)
            assertTrue(harness.controller.hasHandledLaunchAutoPlayForTesting())
        }
    }

    // =========================================================================
    // 4. Background-only service startup (never calling markUiLaunchedForAutoPlay)
    // =========================================================================

    @Test
    fun backgroundOnlyColdRestoreSuppressesAutoPlayEvenWhenSettingDisabled() = runBlocking {
        val harness = createTestHarness(settings = AppSettings(disableAutoPlayOnLaunch = false))
        val tracks = sampleOnlineTracks()
        harness.sessionStore.saveQueueAndCursor(
            queue = tracks,
            queueSource = null,
            currentIndex = 0,
            positionMs = 18_000L,
            durationMs = 269_000L,
            repeatMode = RepeatMode.LIST_LOOP,
            activeQualityBadge = "SQ",
            activeProviderName = null
        )

        harness.controller.restoreSessionOnLaunchForTesting()

        val state = harness.controller.state.value
        assertEquals(2, state.queue.size)
        assertEquals(0, state.currentIndex)
        assertEquals(18_000L, state.positionMs)
        assertFalse(state.isPlaying)
        assertFalse(state.isBuffering)
        assertTrue(harness.resolveCalls.isEmpty())
        assertTrue(harness.startedPlaybacks.isEmpty())
        assertFalse(harness.controller.hasHandledLaunchAutoPlayForTesting())
    }

    // =========================================================================
    // 5. Boundary & race guards (empty session, one-shot, requestPlaybackResumption,
    //    manual/external entry points, and offline/no-source graceful failure A3)
    // =========================================================================

    @Test
    fun emptySessionOneShotAndManualOrResumptionRaceGuardsSuppressStaleAutoPlay() = runBlocking {
        // 5a. Empty/missing session with disableAutoPlayOnLaunch = false is a safe no-op
        run {
            val harness = createTestHarness(settings = AppSettings(disableAutoPlayOnLaunch = false))
            val events = CopyOnWriteArrayList<PlayerUiEvent>()
            val collector = launch(Dispatchers.Unconfined) {
                harness.controller.events.collect { events.add(it) }
            }
            harness.controller.markUiLaunchedForAutoPlay()
            harness.controller.restoreSessionOnLaunchForTesting()
            collector.cancel()

            assertTrue(harness.controller.state.value.queue.isEmpty())
            assertFalse(harness.controller.state.value.isPlaying)
            assertFalse(harness.controller.state.value.isBuffering)
            assertTrue(harness.resolveCalls.isEmpty())
            assertTrue(harness.startedPlaybacks.isEmpty())
            assertTrue(events.isEmpty())
            assertTrue(harness.controller.hasHandledLaunchAutoPlayForTesting())
        }

        // 5b. One-shot guard: toggling disableAutoPlayOnLaunch false after paused launch or calling
        //     markUiLaunchedForAutoPlay() again must NEVER trigger spurious auto-play
        run {
            val harness = createTestHarness(settings = AppSettings(disableAutoPlayOnLaunch = true))
            val tracks = sampleOnlineTracks()
            harness.sessionStore.saveQueueAndCursor(
                queue = tracks,
                queueSource = null,
                currentIndex = 0,
                positionMs = 12_000L,
                durationMs = 269_000L,
                repeatMode = RepeatMode.LIST_LOOP,
                activeQualityBadge = null,
                activeProviderName = null
            )

            harness.controller.markUiLaunchedForAutoPlay()
            harness.controller.restoreSessionOnLaunchForTesting()
            assertTrue(harness.startedPlaybacks.isEmpty())

            harness.settingsFlow.value = AppSettings(disableAutoPlayOnLaunch = false)
            harness.controller.markUiLaunchedForAutoPlay()
            harness.controller.awaitLaunchAutoPlayForTesting()

            assertTrue(harness.resolveCalls.isEmpty())
            assertTrue(harness.startedPlaybacks.isEmpty())
            assertFalse(harness.controller.state.value.isPlaying)
        }

        // 5c. requestPlaybackResumption() synchronously marks hasHandledLaunchAutoPlay = true and
        //     wins any race against restoreLastSessionAsync() and markUiLaunchedForAutoPlay()
        run {
            val tempRoot = Files.createTempDirectory("lx_resumption_race_test").toFile().apply {
                deleteOnExit()
            }
            val sessionDir = File(tempRoot, "session").apply { mkdirs() }
            val sessionStore = PlaybackSessionStore(sessionDir)
            val tracks = sampleOnlineTracks()
            sessionStore.saveQueueAndCursor(
                queue = tracks,
                queueSource = null,
                currentIndex = 0,
                positionMs = 5_000L,
                durationMs = 269_000L,
                repeatMode = RepeatMode.LIST_LOOP,
                activeQualityBadge = null,
                activeProviderName = null
            )

            val settingsGate = CompletableDeferred<Unit>()
            val gatedSettingsFlow = flow {
                settingsGate.await()
                emit(AppSettings(disableAutoPlayOnLaunch = false))
            }
            val startedPlaybacks = CopyOnWriteArrayList<PlaybackStartDispatchForTesting>()
            val httpClient = createMockHttpClient()
            val aggregator = MusicAggregator(httpClient)
            val apiManager = UserApiManager.createForTesting(
                httpClient = httpClient,
                aggregator = aggregator,
                sources = listOf(testSource()),
                fetchStreamUrl = { _, _ -> Result.failure(IllegalStateException("abort stream")) }
            )
            val controller = PlayerController.createForTesting(
                context = allocateStub(Application::class.java),
                imageLoader = createDummyImageLoader(),
                networkAdvisor = allocateStub(NetworkQualityAdvisor::class.java),
                mediaCacheManager = allocateStub(MediaCacheManager::class.java),
                settingsDataStore = allocateStub(SettingsDataStore::class.java),
                libraryRepository = allocateStub(LibraryRepository::class.java),
                playbackSessionStore = sessionStore,
                userApiManager = apiManager,
                musicAggregator = aggregator,
                downloadManager = DownloadManager.createForTesting(
                    downloadDir = File(tempRoot, "dl").apply { mkdirs() },
                    downloadDao = FakeDownloadDao(),
                    httpClient = httpClient,
                    userApiManager = apiManager
                ),
                mainDispatcher = Dispatchers.Unconfined,
                settingsFlow = gatedSettingsFlow,
                onStartPlaybackForTesting = { startedPlaybacks.add(it) }
            )

            // Launch cold restore which suspends on gatedSettingsFlow
            val restoreJob: Job = launch { controller.restoreSessionOnLaunchForTesting() }

            // Bluetooth / MediaButton resumption arrives synchronously before restore completes
            controller.requestPlaybackResumption()
            assertTrue(
                "requestPlaybackResumption() must synchronously mark hasHandledLaunchAutoPlay = true",
                controller.hasHandledLaunchAutoPlayForTesting()
            )

            settingsGate.complete(Unit)
            withTimeout(5_000L) { restoreJob.join() }

            // Even if MainActivity later launches, stale launch auto-play must remain suppressed
            controller.markUiLaunchedForAutoPlay()
            controller.awaitLaunchAutoPlayForTesting()
            assertTrue(startedPlaybacks.isEmpty())
        }

        // 5d. Manual & external entry points (playTracks, onExternalPlayRequested, togglePlayPause, clearQueue, etc.)
        //     all mark hasHandledLaunchAutoPlay = true and suppress stale launch auto-play
        run {
            val tracks = sampleOnlineTracks()
            val otherTrack = Track(
                id = "wy_9999",
                title = "用户点播",
                artist = "歌手",
                source = MusicSource.WY,
                songmid = "9999",
                durationMs = 200_000L
            )

            // playTracks before restore commits
            val h1 = createTestHarness(settings = AppSettings(disableAutoPlayOnLaunch = false))
            h1.sessionStore.saveQueueAndCursor(
                queue = tracks,
                queueSource = null,
                currentIndex = 1,
                positionMs = 40_000L,
                durationMs = 299_000L,
                repeatMode = RepeatMode.LIST_LOOP,
                activeQualityBadge = null,
                activeProviderName = null
            )
            h1.controller.playTracks(listOf(otherTrack), 0)
            assertTrue(h1.controller.hasHandledLaunchAutoPlayForTesting())
            h1.controller.markUiLaunchedForAutoPlay()
            h1.controller.restoreSessionOnLaunchForTesting()
            assertEquals(listOf(otherTrack), h1.controller.state.value.queue)
            assertEquals(1, h1.startedPlaybacks.size)
            assertEquals("wy_9999", h1.startedPlaybacks[0].track.id)

            // onExternalPlayRequested after background restore suppresses subsequent markUiLaunchedForAutoPlay
            val h2 = createTestHarness(settings = AppSettings(disableAutoPlayOnLaunch = false))
            h2.sessionStore.saveQueueAndCursor(
                queue = tracks,
                queueSource = null,
                currentIndex = 0,
                positionMs = 25_000L,
                durationMs = 269_000L,
                repeatMode = RepeatMode.LIST_LOOP,
                activeQualityBadge = null,
                activeProviderName = null
            )
            h2.controller.restoreSessionOnLaunchForTesting()
            assertFalse(h2.controller.hasHandledLaunchAutoPlayForTesting())
            h2.controller.onExternalPlayRequested()
            assertTrue(h2.controller.hasHandledLaunchAutoPlayForTesting())
            h2.controller.markUiLaunchedForAutoPlay()
            h2.controller.awaitLaunchAutoPlayForTesting()
            assertTrue(h2.startedPlaybacks.isEmpty())

            // togglePlayPause, playSingle, selectQueueIndex, next, previous, resumeOrReloadCurrent, clearQueue
            val h3 = createTestHarness(settings = AppSettings(disableAutoPlayOnLaunch = false))
            h3.sessionStore.saveQueueAndCursor(
                queue = tracks,
                queueSource = null,
                currentIndex = 0,
                positionMs = 15_000L,
                durationMs = 269_000L,
                repeatMode = RepeatMode.LIST_LOOP,
                activeQualityBadge = null,
                activeProviderName = null
            )
            h3.controller.restoreSessionOnLaunchForTesting()
            h3.controller.clearQueue()
            assertTrue(h3.controller.hasHandledLaunchAutoPlayForTesting())
            h3.controller.markUiLaunchedForAutoPlay()
            h3.controller.awaitLaunchAutoPlayForTesting()
            assertTrue(h3.startedPlaybacks.isEmpty())
            assertTrue(h3.controller.state.value.queue.isEmpty())
        }

        // 5e. Adversarial A3: disableAutoPlayOnLaunch = false with no custom sources fails gracefully
        run {
            val harness = createTestHarness(
                settings = AppSettings(disableAutoPlayOnLaunch = false),
                sources = emptyList()
            )
            val events = CopyOnWriteArrayList<PlayerUiEvent>()
            val collector = launch(Dispatchers.Unconfined) {
                harness.controller.events.collect { events.add(it) }
            }
            val tracks = sampleOnlineTracks()
            harness.sessionStore.saveQueueAndCursor(
                queue = tracks,
                queueSource = null,
                currentIndex = 0,
                positionMs = 10_000L,
                durationMs = 269_000L,
                repeatMode = RepeatMode.LIST_LOOP,
                activeQualityBadge = null,
                activeProviderName = null
            )
            harness.controller.markUiLaunchedForAutoPlay()
            harness.controller.restoreSessionOnLaunchForTesting()
            collector.cancel()

            assertFalse(harness.controller.state.value.isPlaying)
            assertFalse(harness.controller.state.value.isBuffering)
            assertTrue(harness.startedPlaybacks.isEmpty())
            assertTrue("Should emit source onboarding event", events.any { it.openSourceManager })
        }
    }
}
