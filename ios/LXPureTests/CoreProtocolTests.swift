import XCTest
@testable import LXPure

final class CoreProtocolTests: XCTestCase {

    func testParseLxScriptMetadataHeader() {
        let sampleScript = """
        /**
         * @name Demo LX Source
         * @description High quality community custom source
         * @version 2.3.1
         * @author OpenSourceDev
         * @homepage https://example.com
         */
        const { EVENT_NAMES, on, send } = globalThis.lx
        """

        let meta = LxScriptParser.parse(sampleScript)
        XCTAssertEqual(meta.name, "Demo LX Source")
        XCTAssertEqual(meta.description, "High quality community custom source")
        XCTAssertEqual(meta.version, "2.3.1")
        XCTAssertEqual(meta.author, "OpenSourceDev")
        XCTAssertEqual(meta.homepage, "https://example.com")
        XCTAssertTrue(meta.id.hasPrefix("user_api_"))

        let bangHeaderScript = """
        /*!
         * @name Demo Bang Header Source
         * @version v4.0.2
         * @author DemoTeam
         */
        """
        let bangMeta = LxScriptParser.parse(bangHeaderScript)
        XCTAssertEqual(bangMeta.name, "Demo Bang Header Source")
        XCTAssertEqual(bangMeta.version, "v4.0.2")
        XCTAssertEqual(bangMeta.author, "DemoTeam")
    }

    func testFormatVersionBadgeDeduplicatesVPrefix() {
        XCTAssertEqual(LxScriptParser.formatVersionBadge("3.2.18"), "v3.2.18")
        XCTAssertEqual(LxScriptParser.formatVersionBadge("v3.2.18"), "v3.2.18")
        XCTAssertEqual(LxScriptParser.formatVersionBadge("V3.2.18"), "v3.2.18")
        XCTAssertEqual(LxScriptParser.formatVersionBadge("vv1.0"), "v1.0")
        XCTAssertEqual(LxScriptParser.formatVersionBadge(""), "v1.0.0")
        XCTAssertEqual(LxScriptParser.formatVersionBadge(nil), "v1.0.0")
    }

    func testSafeJsonExtensionsAndNetEaseParseSurviveNull() {
        let dirtyJson = """
        {
          "id": 123456,
          "name": "热歌测试曲",
          "ar": [null, {"name": "歌手A"}, {"name": null}],
          "al": null,
          "dt": 215000,
          "l": null,
          "h": null,
          "sq": null,
          "hr": null,
          "flag": null
        }
        """

        let root = JsonSafe.parseObject(dirtyJson)
        XCTAssertNotNil(root)
        XCTAssertNil(JsonSafe.asObject(root?["al"]))
        XCTAssertNil(JsonSafe.asArray(root?["l"]))
        XCTAssertNil(JsonSafe.asString(root?["flag"]))
        XCTAssertNil(JsonSafe.asInt64(root?["flag"]))
        XCTAssertNil(JsonSafe.asInt(root?["flag"]))
        XCTAssertNil(JsonSafe.asBool(root?["flag"]))

        let privilege = JsonSafe.parseObject(#"{"maxbr": 999000, "maxBrLevel": "hires"}"#)
        let provider = NetEaseProvider(session: .shared)
        let track = provider.parseSongObj(root!, privilege: privilege)

        XCTAssertNotNil(track)
        XCTAssertEqual(track?.id, "wy_123456")
        XCTAssertEqual(track?.title, "热歌测试曲")
        XCTAssertEqual(track?.artist, "歌手A")
        XCTAssertEqual(track?.album, "")
        XCTAssertNil(track?.coverUrl)
        XCTAssertEqual(track?.durationMs, 215_000)
        XCTAssertEqual(track?.qualities.count, 4)
    }

    func testAggregatedSearchPrioritizesReliablePlatformsOverKugou() {
        let kgTrack = Track(
            id: "kg_1", title: "Someone Like You", artist: "Adele", source: .kg,
            coverUrl: "https://img.example.com/kg.jpg",
            qualities: [
                QualityInfo(type: "128k"), QualityInfo(type: "320k"),
                QualityInfo(type: "flac"), QualityInfo(type: "flac24bit")
            ]
        )
        let kwTrack = Track(
            id: "kw_1", title: "Someone Like You", artist: "Adele", source: .kw,
            coverUrl: nil, qualities: [QualityInfo(type: "128k")]
        )
        let txTrack = Track(
            id: "tx_1", title: "Someone Like You", artist: "Adele", source: .tx,
            coverUrl: "https://img.example.com/tx.jpg",
            qualities: [QualityInfo(type: "128k"), QualityInfo(type: "flac")]
        )
        let wyTrack = Track(
            id: "wy_1", title: "Someone Like You", artist: "Adele", source: .wy,
            coverUrl: nil, qualities: [QualityInfo(type: "128k")]
        )
        let mgTrack = Track(
            id: "mg_1", title: "Someone Like You", artist: "Adele", source: .mg,
            coverUrl: "https://img.example.com/mg.jpg",
            qualities: [QualityInfo(type: "128k"), QualityInfo(type: "320k"), QualityInfo(type: "flac")]
        )

        let selected = MusicAggregator.selectPrimaryAndAlternates([kgTrack, mgTrack, kwTrack, txTrack, wyTrack])
        XCTAssertEqual(selected.source, .wy)
        XCTAssertEqual(selected.alternates.map(\.source), [.tx, .kw, .kg, .mg])

        let withoutWy = MusicAggregator.selectPrimaryAndAlternates([kgTrack, txTrack, kwTrack])
        XCTAssertEqual(withoutWy.source, .tx)
        XCTAssertEqual(withoutWy.alternates.map(\.source), [.kw, .kg])
    }

    func testKuwoImageUrlNormalizationPreventsSslMismatch() {
        XCTAssertEqual(
            KuwoProvider.normalizeKuwoImageUrl("https://img1.kwcdn.kuwo.cn/star/albumcover/500/12/34.jpg"),
            "http://img1.kwcdn.kuwo.cn/star/albumcover/500/12/34.jpg"
        )
        XCTAssertEqual(
            KuwoProvider.normalizeKuwoImageUrl("120/abc.jpg"),
            "http://img1.kuwo.cn/star/albumcover/500/abc.jpg"
        )
        XCTAssertNil(KuwoProvider.normalizeKuwoImageUrl("   "))
    }

    func testParseLrcAndTranslationMerge() {
        let lrc = """
        [00:01.50]First line
        [00:05.20]Second line
        [00:10.00]Third line
        """
        let trans = """
        [00:01.55]第一句翻译
        [00:10.05]第三句翻译
        """

        let parsed = LrcParser.parse(lrc, translation: trans)
        XCTAssertEqual(parsed.lines.count, 3)
        XCTAssertTrue(parsed.hasTranslation)
        XCTAssertEqual(parsed.lines[0].translation, "第一句翻译")
        XCTAssertNil(parsed.lines[1].translation)
        XCTAssertEqual(parsed.lines[2].translation, "第三句翻译")
        XCTAssertEqual(parsed.activeIndex(at: 6_000), 1)
    }

    func testParseNetEaseYrcLines() {
        let yrc = """
        {"t":0,"c":[{"tx":"作词: Test"}]}
        [1230,2000](1230,500,0)Hello (1730,600,0)World
        [4500,1500](4500,800,0)Second
        """

        let parsed = LrcParser.parse(yrc)
        XCTAssertEqual(parsed.lines.count, 2)
        XCTAssertEqual(parsed.lines[0].timeMs, 1230)
        XCTAssertEqual(parsed.lines[0].text, "Hello World")
        XCTAssertEqual(parsed.lines[1].timeMs, 4500)
    }

    func testParseQishuiWordTimingLyricsAndMusicSourceSodaContract() {
        let qishuiLrc = """
        [00:01.20]<0,250,0>汽<250,300,0>水<550,400,0>音<950,300,0>乐
        [00:05.50]<0,500>Hello <500,600>World
        [6800,1200]<0,400,0>第<400,400,0>三<800,400,0>行
        """
        let parsed = LrcParser.parse(qishuiLrc)
        XCTAssertEqual(parsed.lines.count, 3)
        XCTAssertEqual(parsed.lines[0].timeMs, 1200)
        XCTAssertEqual(parsed.lines[0].text, "汽水音乐")
        XCTAssertEqual(parsed.lines[1].timeMs, 5500)
        XCTAssertEqual(parsed.lines[1].text, "Hello World")
        XCTAssertEqual(parsed.lines[2].timeMs, 6800)
        XCTAssertEqual(parsed.lines[2].text, "第三行")

        XCTAssertEqual(MusicSource.soda.code, "soda")
        XCTAssertEqual(MusicSource.soda.displayName, "汽水音乐")
        XCTAssertEqual(MusicSource.soda.shortLabel, "汽水")
        XCTAssertEqual(MusicSource.fromCode("SODA"), .soda)
        XCTAssertEqual(MusicAggregator.platformPriority(.soda), -1)

        let sodaTrack = Track(
            id: "soda_999",
            title: "测试汽水曲",
            artist: "测试歌手",
            source: .soda,
            songmid: "999",
            durationMs: 185_000
        )
        let dict = sodaTrack.toLxMusicInfoDictionary()
        XCTAssertEqual(dict["source"] as? String, "soda")
        XCTAssertEqual(dict["songmid"] as? String, "999")
    }

    func testTrackSerializesToLxMusicInfoContract() {
        let track = Track(
            id: "tx_001abc",
            title: "晴天",
            artist: "周杰伦",
            album: "叶惠美",
            source: .tx,
            songmid: "001abc",
            durationMs: 269_000,
            coverUrl: "https://example.com/cover.jpg",
            strMediaMid: "media_001",
            qualities: [
                QualityInfo(type: "128k", size: "4.1MB"),
                QualityInfo(type: "flac", size: "28.4MB")
            ]
        )

        let dict = track.toLxMusicInfoDictionary()
        XCTAssertEqual(dict["name"] as? String, "晴天")
        XCTAssertEqual(dict["singer"] as? String, "周杰伦")
        XCTAssertEqual(dict["source"] as? String, "tx")
        XCTAssertEqual(dict["songmid"] as? String, "001abc")
        XCTAssertEqual(dict["interval"] as? String, "04:29")
        XCTAssertEqual(dict["strMediaMid"] as? String, "media_001")
        XCTAssertEqual((dict["types"] as? [[String: Any]])?.count, 2)
        let typesMap = dict["_types"] as? [String: [String: Any]]
        XCTAssertEqual(typesMap?["flac"]?["size"] as? String, "28.4MB")
    }

    func testNetworkQualityAdvisorBalancesCellularAndWifi() {
        let cellularSaved = NetworkQualityAdvisor.decideQualityForNetwork(
            preferred: .flac, cellularDataSaverEnabled: true, isMetered: true
        )
        XCTAssertEqual(cellularSaved.quality, .q128k)
        XCTAssertTrue(cellularSaved.downgradedForCellular)

        let wifiLossless = NetworkQualityAdvisor.decideQualityForNetwork(
            preferred: .flac, cellularDataSaverEnabled: true, isMetered: false
        )
        XCTAssertEqual(wifiLossless.quality, .flac)
        XCTAssertFalse(wifiLossless.downgradedForCellular)

        let saverDisabled = NetworkQualityAdvisor.decideQualityForNetwork(
            preferred: .flac24, cellularDataSaverEnabled: false, isMetered: true
        )
        XCTAssertEqual(saverDisabled.quality, .flac24)
        XCTAssertFalse(saverDisabled.downgradedForCellular)
    }

    func testCoverUrlOptimizationReducesThumbnailTraffic() {
        XCTAssertEqual(
            optimizeCoverUrlForSize("https://p2.music.126.net/abc/123.jpg", isThumbnail: true),
            "https://p2.music.126.net/abc/123.jpg?param=400y400"
        )
        XCTAssertEqual(
            optimizeCoverUrlForSize("https://p2.music.126.net/abc/123.jpg", isThumbnail: false),
            "https://p2.music.126.net/abc/123.jpg?param=3000y3000"
        )
        // Existing small param is upgraded to the 3000px original for full size
        XCTAssertEqual(
            optimizeCoverUrlForSize("https://p2.music.126.net/abc/123.jpg?param=200y200", isThumbnail: false),
            "https://p2.music.126.net/abc/123.jpg?param=3000y3000"
        )
        XCTAssertEqual(
            optimizeCoverUrlForSize("https://y.gtimg.cn/music/photo_new/T002R500x500M000001abc.jpg", isThumbnail: true),
            "https://y.gtimg.cn/music/photo_new/T002R500x500M000001abc.jpg"
        )
        // QQ largest existing bucket is 1500 (2000/3000 404 on live CDN)
        XCTAssertEqual(
            optimizeCoverUrlForSize("https://y.gtimg.cn/music/photo_new/T002R500x500M000001abc.jpg", isThumbnail: false),
            "https://y.gtimg.cn/music/photo_new/T002R1500x1500M000001abc.jpg"
        )
        XCTAssertEqual(
            optimizeCoverUrlForSize(
                "https://p3-luna.douyinpic.com/img/ies-music/abc.jpeg~tplv-b829550vbb-resize:500:500.png",
                isThumbnail: true
            ),
            "https://p3-luna.douyinpic.com/img/ies-music/abc.jpeg~tplv-b829550vbb-resize:400:400.png"
        )
        XCTAssertEqual(
            optimizeCoverUrlForSize(
                "https://p3-luna.douyinpic.com/img/ies-music/abc.jpeg~tplv-b829550vbb-resize:500:500.png",
                isThumbnail: false
            ),
            "https://p3-luna.douyinpic.com/img/ies-music/abc.jpeg~tplv-b829550vbb-resize:3000:3000.jpeg"
        )
    }

    func testSourceUrlValidationAndScriptSanityCheck() {
        XCTAssertEqual(
            SourceUrlUtils.buildUpdateCandidateUrls("  https://example.com/custom-source.js  "),
            ["https://example.com/custom-source.js"]
        )
        XCTAssertTrue(SourceUrlUtils.buildUpdateCandidateUrls("file:///local.js").isEmpty)
        XCTAssertTrue(SourceUrlUtils.buildUpdateCandidateUrls(nil).isEmpty)

        let hexEscapedScript = "/**\n * @name Demo Hex Source\n * @version 1\n */\n" +
            "let x = globalThis['\\x6c\\x78']; " + String(repeating: "a", count: 200)
        XCTAssertTrue(UserApiManager.isValidDownloadedScript(hexEscapedScript))
        XCTAssertFalse(UserApiManager.isValidDownloadedScript("<html><body>404 Not Found</body></html>" + String(repeating: " ", count: 200)))
    }

    func testPlaybackRecoveryPolicyPreservesPositionAndNeverBansPrimaryTrack() {
        let netKind = PlaybackRecoveryPolicy.classifyError(
            errorDomain: NSURLErrorDomain,
            errorCode: NSURLErrorNotConnectedToInternet
        )
        XCTAssertEqual(netKind, .transientNetwork)
        let netPlan = PlaybackRecoveryPolicy.decideRecovery(
            kind: netKind, retryAttemptIndex: 0,
            primaryTrackId: "wy_1001", resolvedTrackId: "wy_1001"
        )
        XCTAssertFalse(netPlan.excludeCurrentSource)
        XCTAssertFalse(netPlan.excludeResolvedTrack)
        XCTAssertFalse(netPlan.evictStreamCache)
        XCTAssertTrue(netPlan.preferSameSourceFirst)
        XCTAssertTrue(netPlan.preservePosition)

        let expiredKind = PlaybackRecoveryPolicy.classifyError(httpStatusCode: 403)
        XCTAssertEqual(expiredKind, .expiredOrDeniedUrl)
        let refreshPlan = PlaybackRecoveryPolicy.decideRecovery(
            kind: expiredKind, retryAttemptIndex: 0,
            primaryTrackId: "wy_1001", resolvedTrackId: "wy_1001"
        )
        XCTAssertFalse(refreshPlan.excludeCurrentSource)
        XCTAssertTrue(refreshPlan.preferSameSourceFirst)
        XCTAssertTrue(refreshPlan.preservePosition)

        let brokenPrimary = PlaybackRecoveryPolicy.decideRecovery(
            kind: .streamOrSourceBroken, retryAttemptIndex: 0,
            primaryTrackId: "wy_1001", resolvedTrackId: "wy_1001"
        )
        XCTAssertTrue(brokenPrimary.excludeCurrentSource)
        XCTAssertFalse(brokenPrimary.excludeResolvedTrack)
        XCTAssertTrue(brokenPrimary.evictStreamCache)
        XCTAssertTrue(brokenPrimary.preservePosition)

        let brokenAlt = PlaybackRecoveryPolicy.decideRecovery(
            kind: .streamOrSourceBroken, retryAttemptIndex: 1,
            primaryTrackId: "wy_1001", resolvedTrackId: "tx_9999"
        )
        XCTAssertTrue(brokenAlt.excludeCurrentSource)
        XCTAssertTrue(brokenAlt.excludeResolvedTrack)
        XCTAssertTrue(brokenAlt.evictStreamCache)
    }

    func testCryptoPrimitivesAndPlatformSignatures() {
        XCTAssertEqual(LxCrypto.md5Hex("hello"), "5d41402abc4b2a76b9719d911017c592")
        XCTAssertEqual(LxCrypto.sha1Hex("hello"), "aaf4c61ddcc5e8a2dabede0f3b482cd9aea9434d")

        let eapiParams = NetEaseCrypto.eapi(path: "/api/test", jsonBody: #"{"id":1}"#)
        XCTAssertFalse((eapiParams["params"] ?? "").isEmpty)

        let weapiParams = NetEaseCrypto.weapi(jsonBody: #"{"s":"test","type":1}"#)
        XCTAssertFalse((weapiParams["params"] ?? "").isEmpty)
        XCTAssertEqual(weapiParams["encSecKey"]?.count, 256) // 1024-bit RSA -> 128 bytes -> 256 hex chars

        let qqSign = QqSign.zzcSign(#"{"comm":{"ct":"19"}}"#)
        XCTAssertTrue(qqSign.hasPrefix("zzc"))
        XCTAssertGreaterThan(qqSign.count, 20)
    }

    func testJavaScriptCoreSandboxEndToEndWithMockLxScript() async {
        let mockScript = """
        /**
         * @name UnitTest Mock Source
         * @description Mock script verifying JSC preload bridge
         * @version 1.2.3
         * @author LXPureTests
         */
        const { EVENT_NAMES, on, send, utils } = globalThis.lx

        on(EVENT_NAMES.request, ({ source, action, info }) => {
          return new Promise((resolve, reject) => {
            if (action !== 'musicUrl') return reject(new Error('unsupported'))
            const digest = utils.crypto.md5(String(info.musicInfo.songmid))
            const aesBuf = utils.crypto.aesEncrypt('test', 'aes-128-cbc', '0123456789abcdef', '0123456789abcdef')
            const hexLen = utils.buffer.bufToString(aesBuf, 'hex').length
            setTimeout(() => {
              resolve(`https://cdn.example.com/${source}/${info.type}/${digest}/${hexLen}.flac`)
            }, 20)
          })
        })

        send(EVENT_NAMES.inited, {
          sources: {
            wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac'] },
            tx: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k'] },
            soda: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k'] }
          }
        })
        """

        let meta = LxScriptParser.parse(mockScript)
        let source = UserApiSource(
            id: meta.id,
            name: meta.name,
            description: meta.description,
            version: meta.version,
            author: meta.author,
            homepage: meta.homepage,
            script: mockScript,
            sourceUrl: nil,
            enabled: true,
            priority: 0
        )

        let runtime = LxJsRuntime(session: .shared, source: source)
        defer { runtime.destroy() }

        let initRes = await runtime.initialize(timeoutSeconds: 5.0)
        XCTAssertTrue(initRes.success, "Expected JSC init success, got error: \(initRes.errorMessage ?? "none")")
        XCTAssertEqual(initRes.supportedPlatforms["wy"], ["128k", "320k", "flac"])
        XCTAssertEqual(initRes.supportedPlatforms["tx"], ["128k", "320k"])
        XCTAssertEqual(initRes.supportedPlatforms["soda"], ["128k", "320k"])

        let track = Track(id: "wy_12345", title: "测试曲", artist: "测试歌手", source: .wy, songmid: "12345")
        let urlRes = await runtime.requestMusicUrl(track: track, quality: .flac, timeoutSeconds: 5.0)
        switch urlRes {
        case .success(let url):
            let expectedDigest = LxCrypto.md5Hex("12345")
            XCTAssertEqual(url, "https://cdn.example.com/wy/flac/\(expectedDigest)/32.flac")
        case .failure(let err):
            XCTFail("Expected mock script URL resolution success, got error: \(err.localizedDescription)")
        }

        let sodaTrack = Track(id: "soda_67890", title: "汽水测试曲", artist: "测试歌手", source: .soda, songmid: "67890")
        let sodaRes = await runtime.requestMusicUrl(track: sodaTrack, quality: .q320k, timeoutSeconds: 5.0)
        switch sodaRes {
        case .success(let url):
            let expectedDigest = LxCrypto.md5Hex("67890")
            XCTAssertEqual(url, "https://cdn.example.com/soda/320k/\(expectedDigest)/32.flac")
        case .failure(let err):
            XCTFail("Expected mock script soda URL resolution success, got error: \(err.localizedDescription)")
        }
    }

    @MainActor
    func testLibraryStorePersistenceRoundTrip() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LXPureStoreTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LibraryStore(baseDirectory: tempDir)
        let sample = Track(id: "wy_777", title: "夜曲", artist: "周杰伦", source: .wy, songmid: "777")

        XCTAssertTrue(store.toggleFavorite(sample))
        XCTAssertTrue(store.favoriteIds.contains("wy_777"))

        store.recordPlay(sample)
        XCTAssertEqual(store.recentHistory.first?.id, "wy_777")

        guard case .created(let plId, let addedCount, let truncatedCount) = store.createPlaylist(name: "测试歌单", tracks: [sample]) else {
            XCTFail("Expected playlist creation to succeed")
            return
        }
        XCTAssertEqual(addedCount, 1)
        XCTAssertEqual(truncatedCount, 0)
        XCTAssertEqual(store.userPlaylists.first?.name, "测试歌单")
        XCTAssertEqual(store.tracks(forPlaylistId: plId).count, 1)

        store.removeTrack(trackId: sample.id, fromPlaylistId: plId)
        XCTAssertEqual(store.tracks(forPlaylistId: plId).count, 0)

        store.deletePlaylist(id: plId)
        XCTAssertTrue(store.userPlaylists.isEmpty)
    }

    func testPlaybackSessionStorePersistsQueuePlaylistContextAndProgressRoundTrip() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LXPureSessionTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = PlaybackSessionStore(baseDirectory: tempDir)
        let t1 = Track(id: "wy_1", title: "晴天", artist: "周杰伦", album: "叶惠美", source: .wy, songmid: "1", durationMs: 269_000)
        let t2 = Track(id: "tx_2", title: "稻香", artist: "周杰伦", album: "魔杰座", source: .tx, songmid: "2", durationMs: 223_000)
        let t3 = Track(id: "wy_3", title: "夜曲", artist: "周杰伦", album: "十一月的萧邦", source: .wy, songmid: "3", durationMs: 226_000)
        let source = PlaybackQueueSource(type: .userPlaylist, title: "通勤歌单", userPlaylistId: 42)

        store.saveQueueAndCursor(
            queue: [t1, t2, t3],
            queueSource: source,
            currentIndex: 1,
            positionMs: 95_000,
            durationMs: 223_000,
            repeatMode: .shuffle,
            activeQualityBadge: "SQ",
            activeProviderName: "测试源",
            synchronous: true
        )

        store.saveCursorOnly(
            currentIndex: 2,
            currentTrackId: "wy_3",
            positionMs: 142_500,
            durationMs: 226_000,
            repeatMode: .singleLoop,
            activeQualityBadge: "HR",
            activeProviderName: "测试源",
            synchronous: true
        )

        let reloaded = PlaybackSessionStore(baseDirectory: tempDir).loadSession()
        XCTAssertNotNil(reloaded)
        XCTAssertEqual(reloaded?.queue.count, 3)
        XCTAssertEqual(reloaded?.currentIndex, 2)
        XCTAssertEqual(reloaded?.queue[2].id, "wy_3")
        XCTAssertEqual(reloaded?.positionMs, 142_500)
        XCTAssertEqual(reloaded?.durationMs, 226_000)
        XCTAssertEqual(reloaded?.repeatMode, .singleLoop)
        XCTAssertEqual(reloaded?.queueSource?.title, "通勤歌单")
        XCTAssertEqual(reloaded?.queueSource?.userPlaylistId, 42)
        XCTAssertEqual(reloaded?.activeQualityBadge, "HR")

        // Index drift + near-end timestamp clamping
        let reconciled = PlaybackSessionStore.resolveRestoredSession(
            queueSnapshot: PlaybackQueueSnapshot(queue: [t1, t2, t3], queueSource: source),
            cursorSnapshot: PlaybackCursorSnapshot(currentIndex: 0, currentTrackId: "tx_2", positionMs: 222_500, durationMs: 223_000)
        )
        XCTAssertEqual(reconciled?.currentIndex, 1)
        XCTAssertEqual(reconciled?.positionMs, 221_000)

        // Oversized queue slicing
        let bigQueue = (0..<6000).map { Track(id: "wy_\($0)", title: "Song \($0)", artist: "Artist") }
        let (sliced, remapped) = PlaybackSessionStore.sliceQueueForPersistence(bigQueue, currentIndex: 3456)
        XCTAssertEqual(sliced.count, PlaybackSessionStore.maxPersistedQueueSize)
        XCTAssertEqual(sliced[remapped].id, "wy_3456")

        store.clear(synchronous: true)
        XCTAssertNil(store.loadSession())
    }

    @MainActor
    func testAppUpdateVersionComparisonAndGithubReleaseParsing() {
        XCTAssertTrue(AppUpdateManager.isNewerVersion(current: "1.1.0", remote: "1.1.1"))
        XCTAssertTrue(AppUpdateManager.isNewerVersion(current: "1.1.0-beta", remote: "v1.1.1"))
        XCTAssertTrue(AppUpdateManager.isNewerVersion(current: "1.2.0", remote: "1.10.0"))
        XCTAssertFalse(AppUpdateManager.isNewerVersion(current: "1.1.1", remote: "v1.1.1"))
        XCTAssertFalse(AppUpdateManager.isNewerVersion(current: "1.2.0", remote: "1.1.9"))
        XCTAssertEqual(AppUpdateManager.compareVersions(remote: "v1.2", current: "1.2.0"), 0)

        let releaseJson = """
        {
          "tag_name": "v1.1.1",
          "name": "v1.1.1",
          "draft": false,
          "prerelease": false,
          "html_url": "https://github.com/4everwrf/lx-pure/releases/tag/v1.1.1",
          "body": "## 轻雪音乐 (LX Pure) v1.1.1\\n\\n### 本版变更记录\\n- 修复播放页误触切歌\\n- 新增退出后自动记录歌单与进度",
          "assets": [
            {
              "name": "lx-pure-v1.1.1-release.apk",
              "size": 8200000,
              "digest": "sha256:5aa7222a07e8ce0775389a3f3611bc03c08a3f48dd02108de4a97b3acd76ed10",
              "browser_download_url": "https://github.com/4everwrf/lx-pure/releases/download/v1.1.1/lx-pure-v1.1.1-release.apk"
            },
            {
              "name": "lx-pure-ios-v1.1.1-unsigned.ipa",
              "size": 1350000,
              "digest": "sha256:311d2cd87bd93693f69b96f82dfa1394d64ef804fc40730aadb2d0647dc442b3",
              "browser_download_url": "https://github.com/4everwrf/lx-pure/releases/download/v1.1.1/lx-pure-ios-v1.1.1-unsigned.ipa"
            }
          ]
        }
        """

        let parsed = AppUpdateManager.parseGithubReleaseJson(releaseJson)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.versionName, "1.1.1")
        XCTAssertEqual(parsed?.tagName, "v1.1.1")
        XCTAssertEqual(parsed?.assetName, "lx-pure-ios-v1.1.1-unsigned.ipa")
        XCTAssertEqual(parsed?.assetSizeBytes, 1_350_000)
        XCTAssertEqual(parsed?.expectedSha256, "311d2cd87bd93693f69b96f82dfa1394d64ef804fc40730aadb2d0647dc442b3")
        XCTAssertTrue(parsed?.releaseNotes.contains("修复播放页误触切歌") == true)

        let draftJson = releaseJson.replacingOccurrences(of: "\"draft\": false", with: "\"draft\": true")
        XCTAssertNil(AppUpdateManager.parseGithubReleaseJson(draftJson))

        XCTAssertEqual(
            AppUpdateManager.extractTagFromReleaseUrl("https://github.com/4everwrf/lx-pure/releases/tag/v1.2.3?ref=app"),
            "v1.2.3"
        )
        XCTAssertTrue(AppUpdateManager.isValidZipOrIpaMagic(Data([0x50, 0x4B, 0x03, 0x04])))
        XCTAssertFalse(AppUpdateManager.isValidZipOrIpaMagic(Data("<html>".utf8)))
        XCTAssertNotNil(AppUpdateManager.trollStoreInstallURL(for: "https://github.com/4everwrf/lx-pure/releases/download/v1.1.1/lx-pure-ios-v1.1.1-unsigned.ipa"))
    }

    func testNormalizeScriptStripsBomAndUnifiesLineEndings() {
        let unixScript = "/**\n * @name Demo\n * @version 1\n */\nconst s = \"\\r\\n\";\n"
        let windowsBomScript = "\u{FEFF}/**\r\n * @name Demo\r\n * @version 1\r\n */\rconst s = \"\\r\\n\";\r\n"

        let normalized = LxScriptParser.normalizeScript(windowsBomScript)
        XCTAssertEqual(normalized, unixScript)
        XCTAssertEqual(
            LxCrypto.md5Hex(unixScript.trimmingCharacters(in: .whitespacesAndNewlines)),
            LxCrypto.md5Hex(normalized.trimmingCharacters(in: .whitespacesAndNewlines))
        )
        XCTAssertEqual(LxScriptParser.parse(windowsBomScript).name, "Demo")
    }

    func testBatchUpdateSummaryFormatsAccurateMessagesForLocalAndOnlineSources() {
        XCTAssertEqual(
            BatchUpdateSummary(updatedNames: [], latestCount: 0, failedCount: 0, skippedLocalCount: 7).formatUserMessage(),
            "当前均为本地导入脚本，未绑定在线更新链接"
        )
        XCTAssertEqual(
            BatchUpdateSummary(updatedNames: [], latestCount: 2, failedCount: 0, skippedLocalCount: 3).formatUserMessage(),
            "全部 2 个在线音源均已是最新版本（已跳过 3 个本地脚本）"
        )
        XCTAssertEqual(
            BatchUpdateSummary(updatedNames: [], latestCount: 2, failedCount: 0, skippedLocalCount: 0).formatUserMessage(),
            "全部 2 个在线音源均已是最新版本"
        )
        XCTAssertEqual(
            BatchUpdateSummary(updatedNames: ["源A v2.0"], latestCount: 0, failedCount: 1, skippedLocalCount: 2).formatUserMessage(),
            "已更新 1 个音源：源A v2.0（另有 1 个拉取失败）"
        )
        XCTAssertEqual(
            BatchUpdateSummary(updatedNames: [], latestCount: 1, failedCount: 2, skippedLocalCount: 0).formatUserMessage(),
            "1 个已最新，2 个拉取失败"
        )
        XCTAssertEqual(
            BatchUpdateSummary(updatedNames: [], latestCount: 0, failedCount: 2, skippedLocalCount: 3).formatUserMessage(),
            "更新检查失败，请检查网络连接后重试"
        )
        XCTAssertEqual(
            BatchUpdateSummary(updatedNames: [], latestCount: 0, failedCount: 0, skippedLocalCount: 0).formatUserMessage(),
            "暂无可检查更新的音源"
        )
    }

    @MainActor
    func testCustomPlaylistLimitAndAddToExternalPlaylist() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lxpure_playlist_limit_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LibraryStore(baseDirectory: tempDir)
        XCTAssertEqual(LibraryStore.maxTotalPlaylists, 200)
        XCTAssertEqual(LibraryStore.maxTracksPerPlaylist, 5_000)
        XCTAssertEqual(LibraryStore.maxPlaylistNameLength, 60)
        XCTAssertTrue(LibraryStore.isCustomPlaylist(sourceUrl: nil))
        XCTAssertTrue(LibraryStore.isCustomPlaylist(sourceUrl: "   "))
        XCTAssertFalse(LibraryStore.isCustomPlaylist(sourceUrl: "https://music.163.com/playlist?id=1"))

        // Playlist name normalization: blank fallback, whitespace trim, 60-char safety cap
        XCTAssertEqual(LibraryStore.normalizePlaylistName("   \n\t  "), "未命名歌单")
        XCTAssertEqual(LibraryStore.normalizePlaylistName("  我的歌单  "), "我的歌单")
        XCTAssertEqual(
            LibraryStore.normalizePlaylistName(String(repeating: "a", count: 59) + "   extra"),
            String(repeating: "a", count: 59)
        )
        XCTAssertEqual(LibraryStore.normalizePlaylistName(String(repeating: "歌", count: 80)).count, 60)

        // Dedup-before-cap planner rules
        let nearFullExisting = Set((1...4_998).map { "ex_\($0)" })
        let plannedPartial = LibraryStore.planPlaylistTrackAdditions(
            existingTrackIds: nearFullExisting,
            tracksToAdd: [
                Track(id: "ex_1", title: "Existing Dup", artist: "A"),
                Track(id: "new_1", title: "New 1", artist: "A"),
                Track(id: "new_1", title: "Batch Dup", artist: "A"),
                Track(id: "new_2", title: "New 2", artist: "A"),
                Track(id: "new_3", title: "New 3", artist: "A"),
                Track(id: "new_4", title: "New 4", artist: "A")
            ]
        )
        XCTAssertEqual(plannedPartial.accepted.map(\.id), ["new_1", "new_2"])
        XCTAssertEqual(plannedPartial.duplicateCount, 2)
        XCTAssertEqual(plannedPartial.skippedLimitCount, 2)

        let seedTrack = Track(id: "wy_seed", title: "原曲目", artist: "歌手A", source: .wy)
        let extRes = store.createPlaylist(
            name: "外部导入歌单",
            sourceUrl: "https://music.163.com/playlist?id=888",
            tracks: [seedTrack]
        )
        guard case .created(let externalId, let extAdded, let extTruncated) = extRes else {
            XCTFail("Expected external playlist creation to succeed")
            return
        }
        XCTAssertEqual(extAdded, 1)
        XCTAssertEqual(extTruncated, 0)
        XCTAssertEqual(store.customPlaylistCount, 0)
        XCTAssertTrue(store.canCreatePlaylist)

        // Per-playlist 5,000 track safety cap on creation & incremental additions
        let oversizedTracks = (0..<5_003).map { idx in
            Track(id: "cap_\(idx)", title: "曲目\(idx)", artist: "歌手", source: .wy)
        } + [
            Track(id: "cap_0", title: "重复曲目0", artist: "歌手", source: .wy),
            Track(id: "cap_1", title: "重复曲目1", artist: "歌手", source: .wy)
        ]
        guard case .created(let cappedId, let cappedAdded, let cappedTruncated) = store.createPlaylist(
            name: "超大容量歌单",
            tracks: oversizedTracks
        ) else {
            XCTFail("Expected oversized playlist creation to succeed with truncation")
            return
        }
        XCTAssertEqual(cappedAdded, LibraryStore.maxTracksPerPlaylist)
        XCTAssertEqual(cappedTruncated, 3)
        XCTAssertEqual(store.tracks(forPlaylistId: cappedId).count, LibraryStore.maxTracksPerPlaylist)
        XCTAssertEqual(
            store.addTracks([Track(id: "cap_overflow", title: "溢出曲目", artist: "歌手")], toPlaylistId: cappedId),
            AddTracksResult(addedCount: 0, duplicateCount: 0, skippedLimitCount: 1)
        )
        XCTAssertEqual(
            store.addTracks([Track(id: "cap_42", title: "已存在曲目", artist: "歌手")], toPlaylistId: cappedId),
            AddTracksResult(addedCount: 0, duplicateCount: 1, skippedLimitCount: 0)
        )
        store.removeTrack(trackId: "cap_0", fromPlaylistId: cappedId)
        XCTAssertEqual(
            store.addTracks([
                Track(id: "cap_refill_1", title: "补位1", artist: "歌手"),
                Track(id: "cap_refill_2", title: "补位2", artist: "歌手")
            ], toPlaylistId: cappedId),
            AddTracksResult(addedCount: 1, duplicateCount: 0, skippedLimitCount: 1)
        )

        // Creating well over 10 custom playlists succeeds up to maxTotalPlaylists (200)
        var createdCustomIds: [Int64] = [cappedId]
        let remainingSlots = LibraryStore.maxTotalPlaylists - store.userPlaylists.count
        for idx in 1...remainingSlots {
            let res = store.createPlaylist(name: "自建歌单\(idx)")
            guard case .created(let id, _, _) = res else {
                XCTFail("Expected custom playlist #\(idx) to succeed")
                return
            }
            createdCustomIds.append(id)
        }
        XCTAssertEqual(store.userPlaylists.count, LibraryStore.maxTotalPlaylists)
        XCTAssertGreaterThan(store.customPlaylistCount, 10)
        XCTAssertFalse(store.canCreatePlaylist)

        // 201st playlist (custom or external) must be rejected cleanly
        XCTAssertEqual(
            store.createPlaylist(name: "超出上限歌单"),
            .limitReached(LibraryStore.maxTotalPlaylists)
        )
        XCTAssertEqual(
            store.createPlaylist(name: "超出上限外部歌单", sourceUrl: "https://music.163.com/playlist?id=999"),
            .limitReached(LibraryStore.maxTotalPlaylists)
        )
        XCTAssertEqual(store.userPlaylists.count, LibraryStore.maxTotalPlaylists)

        // Adding a song to an externally imported playlist prepends to #1 and deduplicates properly
        let addedTrack = Track(id: "tx_new", title: "晴天", artist: "周杰伦", source: .tx, coverUrl: "https://example.com/c.jpg")
        let addRes = store.addTracks([addedTrack], toPlaylistId: externalId)
        XCTAssertEqual(addRes, AddTracksResult(addedCount: 1, duplicateCount: 0))
        XCTAssertTrue(store.playlistIdsContaining(trackId: "tx_new").contains(externalId))
        XCTAssertEqual(store.tracks(forPlaylistId: externalId).map(\.id), ["tx_new", "wy_seed"])

        // Appending explicitly (prepend: false) places track at bottom
        let tailTrack = Track(id: "kw_tail", title: "七里香", artist: "周杰伦", source: .kw)
        let tailRes = store.addTracks([tailTrack], toPlaylistId: externalId, prepend: false)
        XCTAssertEqual(tailRes, AddTracksResult(addedCount: 1, duplicateCount: 0))
        XCTAssertEqual(store.tracks(forPlaylistId: externalId).map(\.id), ["tx_new", "wy_seed", "kw_tail"])

        let dupRes = store.addTracks([addedTrack], toPlaylistId: externalId)
        XCTAssertEqual(dupRes, AddTracksResult(addedCount: 0, duplicateCount: 1))
        XCTAssertEqual(store.tracks(forPlaylistId: externalId).count, 3)

        // Deleting one playlist frees a slot
        store.deletePlaylist(id: createdCustomIds[0])
        XCTAssertEqual(store.userPlaylists.count, LibraryStore.maxTotalPlaylists - 1)
        XCTAssertTrue(store.canCreatePlaylist)
        if case .created = store.createPlaylist(name: "补建歌单") {
            XCTAssertEqual(store.userPlaylists.count, LibraryStore.maxTotalPlaylists)
        } else {
            XCTFail("Expected creating playlist after deletion to succeed")
        }
        store.flushPendingWrites()
    }

    @MainActor
    func testLargePlaylistsAndTracksMemoryBoundsAndNoRetainCycle() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lxpure_mem_stress_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        weak var weakStore: LibraryStore?
        var createdIds: [Int64] = []

        do {
            let store = LibraryStore(baseDirectory: tempDir)
            weakStore = store

            // Create 8 large external playlists (600 tracks each) + 37 custom playlists (200 tracks each) = 45 playlists (> maxCachedTrackIdSets)
            for extIdx in 1...8 {
                let tracks = (0..<600).map { i in
                    Track(
                        id: "ext_\(extIdx)_\(i)",
                        title: "外部歌单曲目 \(extIdx)-\(i)",
                        artist: "歌手 \(i)",
                        album: "专辑 \(extIdx)",
                        source: .wy,
                        coverUrl: "https://p2.music.126.net/ext_\(extIdx)_\(i).jpg"
                    )
                }
                if case .created(let id, _, _) = store.createPlaylist(
                    name: "外部大歌单\(extIdx)",
                    sourceUrl: "https://music.163.com/playlist?id=\(10_000 + extIdx)",
                    tracks: tracks
                ) {
                    createdIds.append(id)
                } else {
                    XCTFail("Expected external playlist \(extIdx) creation to succeed")
                }
            }

            for customIdx in 1...37 {
                let tracks = (0..<200).map { i in
                    Track(id: "cus_\(customIdx)_\(i)", title: "自建曲目 \(i)", artist: "歌手", source: .tx)
                }
                if case .created(let id, _, _) = store.createPlaylist(name: "自建大歌单\(customIdx)", tracks: tracks) {
                    createdIds.append(id)
                } else {
                    XCTFail("Expected custom playlist \(customIdx) creation to succeed")
                }
            }

            XCTAssertEqual(createdIds.count, 45)
            XCTAssertLessThanOrEqual(store.cachedTrackListCount, LibraryStore.maxCachedTrackLists)
            XCTAssertLessThanOrEqual(store.cachedTrackTotalCount, LibraryStore.maxCachedTracksTotal)
            XCTAssertLessThanOrEqual(store.cachedTrackIdSetCount, LibraryStore.maxCachedTrackIdSets)
            XCTAssertLessThanOrEqual(store.cachedTrackIdsTotalCount, LibraryStore.maxCachedTrackIdsTotal)

            // Flush writes, clear memory caches, and verify membership lookup uses ID-only decoding with bounded LRU ID-set cache
            store.flushPendingWrites()
            store.evictTrackCaches()
            XCTAssertEqual(store.cachedTrackListCount, 0)
            XCTAssertEqual(store.cachedTrackIdSetCount, 0)
            XCTAssertEqual(store.cachedTrackIdsTotalCount, 0)

            let matches = store.playlistIdsContaining(trackId: "ext_3_420")
            XCTAssertEqual(matches, Set([createdIds[2]]))
            XCTAssertEqual(store.cachedTrackListCount, 0, "Membership scan must not load full Track arrays into RAM")
            XCTAssertEqual(store.cachedTrackIdSetCount, LibraryStore.maxCachedTrackIdSets, "ID-set LRU cache must evict beyond maxCachedTrackIdSets")
            XCTAssertLessThanOrEqual(store.cachedTrackIdsTotalCount, LibraryStore.maxCachedTrackIdsTotal)

            // Repeatedly browsing all 45 playlists keeps both LRU caches strictly bounded
            for id in createdIds {
                let loaded = store.tracks(forPlaylistId: id)
                XCTAssertFalse(loaded.isEmpty)
                XCTAssertLessThanOrEqual(store.cachedTrackListCount, LibraryStore.maxCachedTrackLists)
                XCTAssertLessThanOrEqual(store.cachedTrackTotalCount, LibraryStore.maxCachedTracksTotal)
                XCTAssertLessThanOrEqual(store.cachedTrackIdSetCount, LibraryStore.maxCachedTrackIdSets)
                XCTAssertLessThanOrEqual(store.cachedTrackIdsTotalCount, LibraryStore.maxCachedTrackIdsTotal)
            }

            // Deleting all playlists leaves zero cached lists, zero ID sets, and zero disk playlist files
            for id in createdIds {
                store.deletePlaylist(id: id)
            }
            store.flushPendingWrites()
            XCTAssertTrue(store.userPlaylists.isEmpty)
            XCTAssertEqual(store.cachedTrackListCount, 0)
            XCTAssertEqual(store.cachedTrackIdSetCount, 0)
            XCTAssertEqual(store.cachedTrackIdsTotalCount, 0)
            for id in createdIds {
                let path = tempDir.appendingPathComponent("playlist_\(id).json").path
                XCTAssertFalse(FileManager.default.fileExists(atPath: path))
            }
        }

        // Proves zero retain cycles in LibraryStore (Combine memory-warning subscription / ioQueue closures)
        XCTAssertNil(weakStore)
    }

    func testUpdateRoutesErrorMessagesNotesParsingAndFastScrollBounds() {
        let rawUrl = "https://github.com/4everwrf/lx-pure/releases/download/v1.1.2/lx-pure-ios-v1.1.2-unsigned.ipa"
        let routes = AppUpdateManager.buildDownloadRoutes(originalUrl: rawUrl)
        XCTAssertEqual(routes.count, 3)
        XCTAssertEqual(routes[0].label, "GitHub 直连")
        XCTAssertEqual(routes[0].url, rawUrl)
        XCTAssertTrue(routes[1].url.hasSuffix(rawUrl))
        XCTAssertTrue(routes[2].url.hasSuffix(rawUrl))

        let timeoutErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [NSLocalizedDescriptionKey: "The request timed out."])
        let timeoutMsg = AppUpdateManager.formatDownloadError(timeoutErr, triedMirrors: true)
        XCTAssertTrue(timeoutMsg.contains("超时"))
        XCTAssertTrue(timeoutMsg.contains("代理"))

        let hostErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost, userInfo: nil)
        let hostMsg = AppUpdateManager.formatDownloadError(hostErr, triedMirrors: true)
        XCTAssertTrue(hostMsg.contains("无法连接"))

        let rawReleaseBody = """
        ## 轻雪音乐 (LX Pure) v1.1.2

        ### 本版变更记录
        - feat: 支持播放页添加到歌单 (6f4900e)
        - perf(ios): 修复大歌单缓存占用 (fb036db)

        ### 重要提示
        - Android 与 iOS 安装包均为**开源纯净版**

        ### 校验信息
        - SHA-256: `abc`
        """
        XCTAssertEqual(
            AppUpdateManager.parseReleaseNoteItems(rawReleaseBody),
            ["支持播放页添加到歌单", "修复大歌单缓存占用"]
        )

        XCTAssertEqual(TrackListScrollHelper.targetIndex(forFraction: 0.0, trackCount: 500), 0)
        XCTAssertEqual(TrackListScrollHelper.targetIndex(forFraction: -0.5, trackCount: 500), 0)
        XCTAssertEqual(TrackListScrollHelper.targetIndex(forFraction: 1.0, trackCount: 500), 499)
        XCTAssertEqual(TrackListScrollHelper.targetIndex(forFraction: 1.5, trackCount: 500), 499)
        XCTAssertEqual(TrackListScrollHelper.targetIndex(forFraction: 0.5, trackCount: 501), 250)
        XCTAssertEqual(TrackListScrollHelper.targetIndex(forFraction: 0.8, trackCount: 1), 0)
    }

    func testRound1PlaybackFixesUnderlyingErrorExtensionAndSessionMismatch() async {
        // 1. AVFoundationErrorDomain wrapping NSURLErrorNotConnectedToInternet with Chinese description
        let innerNetErr = NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorNotConnectedToInternet,
            userInfo: [NSLocalizedDescriptionKey: "似乎已断开与互联网的连接。"]
        )
        let outerAvErr = NSError(
            domain: "AVFoundationErrorDomain",
            code: -11800,
            userInfo: [
                NSLocalizedDescriptionKey: "这项操作无法完成",
                NSUnderlyingErrorKey: innerNetErr
            ]
        )
        XCTAssertEqual(PlaybackRecoveryPolicy.classify(error: outerAvErr), .transientNetwork)

        // 2. AudioCacheManager.inferExtension prioritizes URL extension > Content-Type > requested quality
        XCTAssertEqual(
            AudioCacheManager.inferExtension(
                urlString: "https://cdn.example.com/stream/abc.mp3?token=123",
                contentType: "audio/mpeg",
                quality: .flac
            ),
            "mp3"
        )
        XCTAssertEqual(
            AudioCacheManager.inferExtension(
                urlString: "https://cdn.example.com/stream/opaque-id?sig=1",
                contentType: "audio/mp4",
                quality: .flac
            ),
            "m4a"
        )
        XCTAssertEqual(
            AudioCacheManager.inferExtension(
                urlString: "https://cdn.example.com/stream/opaque-id",
                contentType: nil,
                quality: .flac
            ),
            "flac"
        )

        // 3. Mismatched currentTrackId resets positionMs & provider instead of applying deleted track's timestamp
        let t1 = Track(id: "wy_1", title: "Song 1", artist: "A", durationMs: 180_000)
        let t2 = Track(id: "wy_2", title: "Song 2", artist: "B", durationMs: 240_000)
        let mismatched = PlaybackSessionStore.resolveRestoredSession(
            queueSnapshot: PlaybackQueueSnapshot(queue: [t1, t2]),
            cursorSnapshot: PlaybackCursorSnapshot(
                currentIndex: 1,
                currentTrackId: "deleted_track",
                positionMs: 135_000,
                durationMs: 310_000,
                activeQualityBadge: "HR",
                activeProviderName: "OldSource"
            )
        )
        XCTAssertNotNil(mismatched)
        XCTAssertEqual(mismatched?.currentIndex, 1)
        XCTAssertEqual(mismatched?.positionMs, 0)
        XCTAssertEqual(mismatched?.durationMs, 240_000)
        XCTAssertNil(mismatched?.activeProviderName)

        // 4. Async load + flush round-trip
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lxpure_r1_session_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = PlaybackSessionStore(baseDirectory: tempDir)
        store.saveQueueAndCursor(
            queue: [t1, t2],
            queueSource: nil,
            currentIndex: 1,
            positionMs: 42_000,
            durationMs: 240_000,
            repeatMode: .listLoop,
            activeQualityBadge: "SQ",
            activeProviderName: "Mock",
            synchronous: false
        )
        store.flush()
        let asyncLoaded = await store.loadSessionAsync()
        XCTAssertEqual(asyncLoaded?.currentIndex, 1)
        XCTAssertEqual(asyncLoaded?.positionMs, 42_000)
    }

    func testRound2SdkCryptoLyricsAndUserApiRegressionSuite() async {
        // 1. LxCrypto: URL-safe Base64, CBC empty IV -> zero IV (deterministic), zlib round-trip
        let raw = "LX Pure Round 2 音频沙箱 🎵"
        let b64 = LxCrypto.str2b64(raw)
        let compressed = LxCrypto.zlibDeflateBase64(b64)
        XCTAssertFalse(compressed.isEmpty)
        XCTAssertEqual(LxCrypto.zlibInflateBase64(compressed), b64)

        let keyB64 = LxCrypto.str2b64("0123456789abcdef")
        let cbc1 = LxCrypto.aesEncryptBase64(dataB64: b64, keyB64: keyB64, ivB64: "", mode: "AES/CBC/PKCS7Padding")
        let cbc2 = LxCrypto.aesEncryptBase64(dataB64: b64, keyB64: keyB64, ivB64: "", mode: "AES/CBC/PKCS7Padding")
        XCTAssertFalse(cbc1.isEmpty)
        XCTAssertEqual(cbc1, cbc2)

        // 2. Binary-safe bufToString(..., 'base64') & zlib in JavaScriptCore sandbox
        let binaryScript = """
        /**
         * @name Binary Buffer & Zlib Test Source
         * @version 1.0.0
         */
        const { EVENT_NAMES, on, send, utils } = globalThis.lx
        on(EVENT_NAMES.request, async () => {
          const b64 = utils.buffer.bufToString(new Uint8Array([0x80, 0xFF]), 'base64')
          const zipped = await utils.zlib.deflate('hello-lx-pure')
          const unzipped = await utils.zlib.inflate(zipped)
          const text = utils.buffer.bufToString(unzipped, 'utf8')
          return `https://cdn.example.com/${b64}/${text}`
        })
        send(EVENT_NAMES.inited, {
          sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k'] } }
        })
        """
        let meta = LxScriptParser.parse(binaryScript)
        let src = UserApiSource(
            id: meta.id, name: meta.name, description: meta.description, version: meta.version,
            author: meta.author, homepage: meta.homepage, script: binaryScript,
            sourceUrl: nil, enabled: true, priority: 0
        )
        let rt = LxJsRuntime(session: .shared, source: src)
        defer { rt.destroy() }
        let initRes = await rt.initialize(timeoutSeconds: 5.0)
        XCTAssertTrue(initRes.success)
        let track = Track(id: "wy_99", title: "Test", artist: "Artist", source: .wy, songmid: "99")
        let urlRes = await rt.requestMusicUrl(track: track, quality: .q128k, timeoutSeconds: 5.0)
        if case .success(let resolvedUrl) = urlRes {
            XCTAssertEqual(resolvedUrl, "https://cdn.example.com/gP8=/hello-lx-pure")
        } else {
            XCTFail("Expected binary Base64 + zlib round-trip to succeed")
        }

        // 3. BOM HTML rejection, lenient URL parser, and transport vs track error classification
        XCTAssertFalse(UserApiManager.isValidDownloadedScript("\u{FEFF}<!DOCTYPE html><html>lx</html>" + String(repeating: " ", count: 200)))
        XCTAssertNotNil(LxJsRuntime.parseLenientURL("https://example.com/music?q=周杰伦 晴天&ext={\"a\":1}"))
        XCTAssertTrue(UserApiManager.isTransportOrRuntimeFailure("请求超时，请检查网络连接"))
        XCTAssertFalse(UserApiManager.isTransportOrRuntimeFailure("音源暂不支持解析当前曲目"))

        // 4. LrcParser: BOM, [offset:], colon/4-digit ms, "//" filter, 1-to-1 trans, unique IDs
        let lrc = "\u{FEFF}[offset:-500]\n[00:01.0000]Line One\n[00:01:20]Line Two\n[00:05.00]Dup A\n[00:05.00]Dup A"
        let trans = "[00:01.00]第一句\n[00:05.00]//"
        let parsed = LrcParser.parse(lrc, translation: trans)
        XCTAssertEqual(parsed.lines.count, 4)
        XCTAssertEqual(parsed.lines[0].timeMs, 1_500)
        XCTAssertEqual(parsed.lines[0].translation, "第一句")
        XCTAssertNil(parsed.lines[1].translation)
        XCTAssertNil(parsed.lines[2].translation)
        XCTAssertNotEqual(parsed.lines[2].id, parsed.lines[3].id)
        XCTAssertEqual(parsed.activeIndex(at: 5_600), 2)

        // 5. FormatUtils.decodeHtml, CJK share URL extraction, and track matching
        XCTAssertEqual(
            FormatUtils.decodeHtml("<em>Rock</em> &#38; Roll &#x27;99 &amp;lt;Live&gt;"),
            "Rock & Roll '99 &lt;Live>"
        )
        XCTAssertEqual(
            extractFirstHttpUrl(from: "分享歌单 http://163cn.tv/abc123（来自@网易云音乐）"),
            "http://163cn.tv/abc123"
        )
        let original = Track(id: "wy_1", title: "千里之外", artist: "周杰伦 / 费玉清", durationMs: 256_000)
        let karaoke = Track(id: "tx_2", title: "千里之外 (伴奏)", artist: "周杰伦 / 费玉清", durationMs: 256_000)
        let reversedArtist = Track(id: "kw_3", title: "千里之外", artist: "费玉清 / 周杰伦", durationMs: 257_000)
        XCTAssertFalse(MusicAggregator.isTrackMatch(original, karaoke))
        XCTAssertTrue(MusicAggregator.isTrackMatch(original, reversedArtist))
    }

    @MainActor
    func testRound3DataDownloadLocalAndUpdaterSecurityRegressionSuite() {
        // 1. AppSettings forward-compatible decoding (partial JSON & unknown enum values do not wipe settings)
        let partialJson = #"{"preferredQuality":"unknown_future","autoFallbackSource":false,"themeMode":"light"}"#
        let decodedSettings = try? JSONDecoder().decode(AppSettings.self, from: Data(partialJson.utf8))
        XCTAssertNotNil(decodedSettings)
        XCTAssertEqual(decodedSettings?.preferredQuality, .q320k)
        XCTAssertEqual(decodedSettings?.autoFallbackSource, false)
        XCTAssertEqual(decodedSettings?.themeMode, .light)
        XCTAssertEqual(decodedSettings?.wifiOnlyHighQuality, true)
        XCTAssertEqual(decodedSettings?.disableAutoPlayOnLaunch, true)

        // 2. DownloadManager MIME filter, filename sanitization, and LocalMusicManager subdirectory path distinctness
        XCTAssertTrue(DownloadManager.isDisallowedAudioContentType("text/html; charset=utf-8"))
        XCTAssertFalse(DownloadManager.isDisallowedAudioContentType("audio/flac"))
        XCTAssertEqual(DownloadManager.sanitizeFileName("...secret/track\n"), "secret_track")

        let root = URL(fileURLWithPath: "/tmp/LocalMusic", isDirectory: true)
        let a = root.appendingPathComponent("AlbumA/01.flac")
        let b = root.appendingPathComponent("AlbumB/01.flac")
        XCTAssertNotEqual(
            LocalMusicManager.relativeSubpath(of: a, under: root),
            LocalMusicManager.relativeSubpath(of: b, under: root)
        )

        // 3. AppUpdateManager SHA-256 extraction, mirror gating, and TrollStore % percent encoding
        let digestHex = "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90"
        let body = """
        ### 校验信息
        - **iOS IPA**: `lx-pure-ios-v1.1.4-unsigned.ipa`
          - SHA-256: `\(digestHex)`
        """
        XCTAssertEqual(
            AppUpdateManager.extractSha256FromReleaseBody(body, assetName: "lx-pure-ios-v1.1.4-unsigned.ipa"),
            digestHex
        )
        XCTAssertEqual(
            AppUpdateManager.extractSha256FromSumsText("\(digestHex)  lx-pure-ios-v1.1.4-unsigned.ipa", assetName: "lx-pure-ios-v1.1.4-unsigned.ipa"),
            digestHex
        )
        let unverifiedRoutes = AppUpdateManager.buildDownloadRoutes(
            originalUrl: "https://github.com/4everwrf/lx-pure/releases/download/v1.1.4/lx-pure-ios-v1.1.4-unsigned.ipa",
            allowMirrors: false
        )
        XCTAssertEqual(unverifiedRoutes.count, 1)
        let tsUrl = AppUpdateManager.trollStoreInstallURL(for: "https://example.com/a%20b.ipa?x=1&y=2")
        XCTAssertTrue(tsUrl?.absoluteString.contains("%2520") == true)

        // 4. LibraryStore orphan protection, empty cover fallback, and interrupted download recovery
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lxpure_r3_lib_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = LibraryStore(baseDirectory: tempDir)
        let track = Track(id: "wy_r3", title: "Cover Song", artist: "Singer", coverUrl: "https://img.example.com/c.jpg")
        let addToMissing = store.addTracks([track], toPlaylistId: 999_999)
        XCTAssertEqual(addToMissing.addedCount, 0)
        _ = store.createPlaylist(name: "EmptyCover", coverUrl: "", tracks: [track])
        XCTAssertEqual(store.userPlaylists.first?.coverUrl, "https://img.example.com/c.jpg")

        store.upsertDownload(DownloadRecord(
            trackId: "wy_r3",
            track: track,
            quality: .flac,
            status: .downloading,
            progress: 0.4,
            filePath: "partial.flac",
            totalBytes: 1000,
            errorMessage: nil,
            updatedAt: 100
        ))
        let orphans = store.reconcileInterruptedDownloads()
        XCTAssertEqual(orphans, ["partial.flac"])
        XCTAssertEqual(store.downloadRecord(for: "wy_r3")?.status, .failed)
        XCTAssertNil(store.downloadRecord(for: "wy_r3")?.filePath)
    }

    @MainActor
    func testRound5JsonOverflowSafetyAndAsyncPlaylistLoadingRegression() async {
        // 1. IEEE-754 2^63 boundary must safely return nil instead of trapping Int64(d)
        XCTAssertNil(JsonSafe.asInt("9223372036854775808"))
        XCTAssertNil(JsonSafe.asInt64("9223372036854775808"))
        XCTAssertNil(JsonSafe.asInt64("9223372036854775807.0"))
        XCTAssertEqual(JsonSafe.asInt("42.0"), 42)
        XCTAssertEqual(JsonSafe.asInt64("123456.0"), 123456)

        // 2. Async playlist loading & membership lookup after cache eviction
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lxpure_r5_lib_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = LibraryStore(baseDirectory: tempDir)
        let t1 = Track(id: "wy_r5_a", title: "Alpha", artist: "A")
        let t2 = Track(id: "wy_r5_b", title: "Beta", artist: "B")
        guard case .created(let plId, _, _) = store.createPlaylist(name: "AsyncTest", tracks: [t1]) else {
            XCTFail("Expected playlist creation to succeed")
            return
        }
        store.addTracks([t2], toPlaylistId: plId, prepend: true)
        store.flushPendingWrites()
        store.evictTrackCaches()

        XCTAssertNil(store.cachedTracksIfLoaded(forPlaylistId: plId))
        let loaded = await store.loadTracksAsync(forPlaylistId: plId)
        XCTAssertEqual(loaded.map(\.id), ["wy_r5_b", "wy_r5_a"])

        store.evictTrackCaches()
        let containing = await store.playlistIdsContainingAsync(trackId: "wy_r5_b")
        XCTAssertEqual(containing, [plId])
        XCTAssertLessThanOrEqual(store.cachedTrackIdSetCount, LibraryStore.maxCachedTrackIdSets)

        // 3. Streaming async membership scan across > maxCachedTrackIdSets playlists
        // Verifies an early playlist evicted from `recentSets` is still returned in `matchedIds`
        // while keeping the in-memory ID-set LRU cache strictly bounded.
        var streamIds: [Int64] = []
        for idx in 1...45 {
            let batch = (0..<4).map { j in
                Track(id: "r5_stream_\(idx)_\(j)", title: "Stream \(idx)-\(j)", artist: "A")
            }
            guard case .created(let sid, _, _) = store.createPlaylist(name: "Stream\(idx)", tracks: batch) else {
                XCTFail("Expected stream playlist \(idx) creation to succeed")
                return
            }
            streamIds.append(sid)
        }
        store.flushPendingWrites()
        store.evictTrackCaches()

        // `userPlaylists` inserts newest at index 0, so `streamIds[0]` is scanned near the end and `streamIds[44]` is scanned first (and evicted from 40-slot tail `recentSets`).
        let firstScannedMatch = await store.playlistIdsContainingAsync(trackId: "r5_stream_45_0")
        XCTAssertEqual(firstScannedMatch, Set([streamIds[44]]))
        XCTAssertEqual(store.cachedTrackListCount, 0)
        XCTAssertEqual(store.cachedTrackIdSetCount, LibraryStore.maxCachedTrackIdSets)
        XCTAssertLessThanOrEqual(store.cachedTrackIdsTotalCount, LibraryStore.maxCachedTrackIdsTotal)
        store.flushPendingWrites()
    }

    func testArtistParserAndLayoutPlannerHandleMultiArtistAndOverflowEdgeCases() {
        // Placeholders & empty strings (including \u{200B}, \u{0000}, N/A, 本地音频)
        XCTAssertTrue(ArtistParser.parseRawString("").isEmpty)
        XCTAssertTrue(ArtistParser.parseRawString("   \u{200B} ").isEmpty)
        XCTAssertTrue(ArtistParser.parseRawString("未知歌手").isEmpty)
        XCTAssertTrue(ArtistParser.parseRawString("本地音频").isEmpty)
        XCTAssertTrue(ArtistParser.parseRawString("<unknown>").isEmpty)
        XCTAssertTrue(ArtistParser.parseRawString("Unknown Artist").isEmpty)
        XCTAssertTrue(ArtistParser.parseRawString("Unknown\u{3000}Artist").isEmpty)
        XCTAssertTrue(ArtistParser.parseRawString("N/A").isEmpty)
        XCTAssertEqual(ArtistParser.parseRawString("周杰伦 / N/A / 陈奕迅"), ["周杰伦", "陈奕迅"])
        XCTAssertTrue(ArtistParser.parseRawString(" / / & , ").isEmpty)
        XCTAssertEqual(ArtistParser.fallbackDisplayName(" / / & , "), "未知歌手")
        XCTAssertEqual(ArtistParser.fallbackDisplayName("本地音频"), "本地音频")

        // Multi-artist delimiters, NUL/newline, Kuwo pre-transformed bands, protected bands & ZWJ emoji
        XCTAssertEqual(ArtistParser.parseRawString("周杰伦 / 费玉清"), ["周杰伦", "费玉清"])
        XCTAssertEqual(ArtistParser.parseRawString("周杰伦、温岚、弹头"), ["周杰伦", "温岚", "弹头"])
        XCTAssertEqual(ArtistParser.parseRawString("林俊杰&蔡卓妍"), ["林俊杰", "蔡卓妍"])
        XCTAssertEqual(ArtistParser.parseRawString("陈奕迅；王菲"), ["陈奕迅", "王菲"])
        XCTAssertEqual(ArtistParser.parseRawString("周杰伦 × 五月天"), ["周杰伦", "五月天"])
        XCTAssertEqual(ArtistParser.parseRawString("周杰伦\u{3000}×\u{3000}五月天"), ["周杰伦", "五月天"])
        XCTAssertEqual(ArtistParser.parseRawString("SPY×FAMILY"), ["SPY×FAMILY"])
        XCTAssertEqual(ArtistParser.parseRawString("AC/DC / Metallica"), ["AC/DC", "Metallica"])
        XCTAssertEqual(ArtistParser.parseRawString("K/DA / (G)I-DLE"), ["K/DA", "(G)I-DLE"])
        XCTAssertEqual(ArtistParser.parseRawString("10,000 Maniacs"), ["10,000 Maniacs"])
        XCTAssertEqual(ArtistParser.parseRawString("Tyler, The Creator / Kali Uchis"), ["Tyler, The Creator", "Kali Uchis"])
        XCTAssertEqual(ArtistParser.parseRawString("Simon & Garfunkel"), ["Simon & Garfunkel"])
        XCTAssertEqual(ArtistParser.parseRawString("Simon  /  Garfunkel"), ["Simon & Garfunkel"])
        XCTAssertEqual(ArtistParser.parseRawString("Earth, Wind & Fire & The Emotions"), ["Earth, Wind & Fire", "The Emotions"])
        XCTAssertEqual(ArtistParser.parseRawString("Daft Punk"), ["Daft Punk"])
        XCTAssertEqual(ArtistParser.parseRawString("Taylor Swift"), ["Taylor Swift"])
        XCTAssertEqual(ArtistParser.parseRawString("Artist A / Ft. Worth"), ["Artist A", "Ft. Worth"])
        XCTAssertEqual(ArtistParser.parseRawString("Jay Chou (feat. Lara & Gary)"), ["Jay Chou", "Lara", "Gary"])
        XCTAssertEqual(ArtistParser.parseRawString("陈奕迅 (feat. 王菲 (Live))"), ["陈奕迅", "王菲 (Live)"])
        XCTAssertEqual(ArtistParser.parseRawString("A (feat.)"), ["A"])
        XCTAssertEqual(ArtistParser.parseRawString("Artist A\u{0000}Artist B"), ["Artist A", "Artist B"])
        XCTAssertEqual(ArtistParser.parseRawString("👩‍🎤 DJ"), ["👩‍🎤 DJ"])
        XCTAssertEqual(ArtistParser.parseRawString("周杰伦 / 未知歌手 / 周杰伦 / 费玉清"), ["周杰伦", "费玉清"])
        XCTAssertEqual(KuwoProvider.parseKuwoArtist("Simon &amp; Garfunkel").1, ["Simon & Garfunkel"])
        XCTAssertEqual(KuwoProvider.parseKuwoArtist("&amp;").0, "未知歌手")

        // Structured artistNames precedence, newlines, HTML entity safety, & legacy JSON compatibility
        let structuredTrack = Track(
            id: "wy_band",
            title: "Test",
            artist: "Custom/Band / Foo & Bar",
            artistNames: ["Custom/Band", "Foo & Bar", "O'Connor &amp; Co."]
        )
        XCTAssertEqual(ArtistParser.extractArtists(from: structuredTrack), ["Custom/Band", "Foo & Bar", "O'Connor &amp; Co."])
        XCTAssertEqual(ArtistParser.extractArtists(rawArtist: "", structuredArtists: ["Artist A\nArtist B"]), ["Artist A", "Artist B"])

        let legacyData = Data(#"{"id":"wy_legacy","title":"千里之外","artist":"周杰伦 / 费玉清","album":"依然范特西"}"#.utf8)
        let decoded = try? JSONDecoder().decode(Track.self, from: legacyData)
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.artistNames ?? [], [])
        XCTAssertEqual(ArtistParser.extractArtists(from: decoded!), ["周杰伦", "费玉清"])

        // ReDoS safety: pathological unclosed featuring must stay linear
        let unclosedStart = Date()
        _ = ArtistParser.parseRawString("(feat." + String(repeating: " ", count: 10_000) + "x")
        XCTAssertLessThan(Date().timeIntervalSince(unclosedStart), 0.2)

        // Overflow layout planner: 70-artist chorus stops lazily and keeps badge visible
        var measureCalls = 0
        let chorusPlan = ArtistRowLayoutPlanner.plan(
            artistCount: 70,
            maxWidth: 240,
            artistWidthAt: { _ in
                measureCalls += 1
                return 80
            },
            separatorWidth: 6,
            singleArtistChevronWidth: 14,
            overflowBadgeWidthForHidden: { _ in 56 },
            albumFullWidth: 90,
            minAlbumDisplayWidth: 60,
            minTruncatedArtistWidth: 56
        )
        XCTAssertEqual(chorusPlan.visibleCount, 2)
        XCTAssertEqual(chorusPlan.hiddenCount, 68)
        XCTAssertFalse(chorusPlan.showAlbum)
        XCTAssertLessThanOrEqual(measureCalls, 4)

        // Long single artist + album: never crushed below 60%
        let balancedSingle = ArtistRowLayoutPlanner.plan(
            artistCount: 1,
            maxWidth: 300,
            artistWidthAt: { _ in 260 },
            separatorWidth: 6,
            singleArtistChevronWidth: 14,
            overflowBadgeWidthForHidden: { _ in 50 },
            albumFullWidth: 210,
            minAlbumDisplayWidth: 60,
            minTruncatedArtistWidth: 56
        )
        XCTAssertTrue(balancedSingle.showAlbum)
        XCTAssertTrue(balancedSingle.truncateSingleVisibleArtist)
        XCTAssertGreaterThanOrEqual(balancedSingle.singleArtistMaxWidth ?? 0, 180)

        // NaN / invalid maxWidth handled safely
        let nanPlan = ArtistRowLayoutPlanner.plan(
            artistCount: 5,
            maxWidth: .nan,
            artistWidthAt: { _ in 80 },
            separatorWidth: 6,
            singleArtistChevronWidth: 14,
            overflowBadgeWidthForHidden: { _ in 52 },
            albumFullWidth: 80,
            minAlbumDisplayWidth: 60,
            minTruncatedArtistWidth: 56
        )
        XCTAssertEqual(nanPlan.visibleCount, 0)
        XCTAssertFalse(nanPlan.showAlbum)

        // Absurdly narrow viewport -> compact summary pill only
        let tinyPlan = ArtistRowLayoutPlanner.plan(
            artistCount: 5,
            maxWidth: 90,
            artistWidthAt: { _ in 120 },
            separatorWidth: 6,
            singleArtistChevronWidth: 14,
            overflowBadgeWidthForHidden: { _ in 52 },
            albumFullWidth: 0,
            minAlbumDisplayWidth: 60,
            minTruncatedArtistWidth: 56
        )
        XCTAssertEqual(tinyPlan.visibleCount, 0)
        XCTAssertEqual(tinyPlan.hiddenCount, 5)
        XCTAssertTrue(tinyPlan.showCompactSummaryOnly)
    }

    private struct SeededRNG: RandomNumberGenerator {
        private var state: UInt64
        init(seed: UInt64) { self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    func testRepeatModeFourWayCycleAndQueueNavigatorBoundaries() {
        XCTAssertEqual(RepeatMode.listLoop.next(), .sequential)
        XCTAssertEqual(RepeatMode.sequential.next(), .shuffle)
        XCTAssertEqual(RepeatMode.shuffle.next(), .singleLoop)
        XCTAssertEqual(RepeatMode.singleLoop.next(), .listLoop)
        XCTAssertEqual(RepeatMode.sequential.label, "顺序播放")

        // Sequential: manual Previous & Next wrap circularly while auto-advance still stops cleanly at end
        let nav = QueueNavigator(rng: SeededRNG(seed: 42))
        nav.onQueueReplaced(queueSize: 3, startIndex: 0, mode: .sequential)
        XCTAssertTrue(nav.canSkipPrevious(queueSize: 3, currentIndex: 0, mode: .sequential))
        XCTAssertTrue(nav.canSkipNext(queueSize: 3, currentIndex: 0, mode: .sequential))
        XCTAssertEqual(
            nav.navigatePrevious(queueSize: 3, currentIndex: 0, mode: .sequential, positionMs: 5_001),
            .switchTo(2)
        )
        XCTAssertEqual(
            nav.navigatePrevious(queueSize: 3, currentIndex: 0, mode: .sequential, positionMs: 5_000),
            .switchTo(2)
        )
        XCTAssertEqual(
            nav.navigatePrevious(queueSize: 3, currentIndex: 2, mode: .sequential, positionMs: 12_000),
            .switchTo(1)
        )
        XCTAssertEqual(
            nav.navigatePrevious(queueSize: 3, currentIndex: 2, mode: .sequential, positionMs: 1_500),
            .switchTo(1)
        )
        XCTAssertTrue(nav.canSkipNext(queueSize: 3, currentIndex: 2, mode: .sequential))
        XCTAssertEqual(
            nav.navigateNext(queueSize: 3, currentIndex: 2, mode: .sequential, isAutoAdvance: false),
            .switchTo(0)
        )
        XCTAssertEqual(
            nav.navigateNext(queueSize: 3, currentIndex: 2, mode: .sequential, isAutoAdvance: true),
            .stopAtEnd(message: "顺序播放已结束")
        )
        XCTAssertFalse(nav.willAutoAdvanceOnEnd(queueSize: 3, currentIndex: 2, mode: .sequential))
        XCTAssertNil(nav.peekNextIndexForAutoAdvance(queueSize: 3, currentIndex: 2, mode: .sequential))

        // ListLoop & SingleLoop
        XCTAssertEqual(
            nav.navigatePrevious(queueSize: 4, currentIndex: 0, mode: .listLoop, positionMs: 0),
            .switchTo(3)
        )
        XCTAssertEqual(
            nav.navigateNext(queueSize: 4, currentIndex: 3, mode: .listLoop, isAutoAdvance: true),
            .switchTo(0)
        )
        XCTAssertEqual(
            nav.navigateNext(queueSize: 4, currentIndex: 2, mode: .singleLoop, isAutoAdvance: true),
            .restartCurrent(message: nil)
        )
        XCTAssertEqual(
            nav.navigateNext(queueSize: 4, currentIndex: 2, mode: .singleLoop, isAutoAdvance: false),
            .switchTo(3)
        )

        // Single-track queue
        for mode in RepeatMode.allCases {
            nav.onQueueReplaced(queueSize: 1, startIndex: 0, mode: mode)
            XCTAssertFalse(nav.canSkipPrevious(queueSize: 1, currentIndex: 0, mode: mode))
            XCTAssertFalse(nav.canSkipNext(queueSize: 1, currentIndex: 0, mode: mode))
            XCTAssertNil(nav.peekNextIndexForAutoAdvance(queueSize: 1, currentIndex: 0, mode: mode))
            XCTAssertEqual(nav.willAutoAdvanceOnEnd(queueSize: 1, currentIndex: 0, mode: mode), mode != .sequential)
            XCTAssertEqual(
                nav.navigatePrevious(queueSize: 1, currentIndex: 0, mode: mode, positionMs: 12_000),
                .restartCurrent(message: "当前队列仅 1 首，已重新播放")
            )
            XCTAssertEqual(
                nav.navigateNext(queueSize: 1, currentIndex: 0, mode: mode, isAutoAdvance: false),
                .restartCurrent(message: "当前队列仅 1 首，已重新播放")
            )
        }

        // Shuffle: cold-start Previous immediately picks a random non-self track, Next returns to origin,
        // and forward cycle visits every track without duplicates.
        let shuffleNav = QueueNavigator(rng: SeededRNG(seed: 12345))
        var cur = 1
        shuffleNav.onQueueReplaced(queueSize: 6, startIndex: cur, mode: .shuffle)
        XCTAssertTrue(shuffleNav.canSkipPrevious(queueSize: 6, currentIndex: cur, mode: .shuffle))
        XCTAssertEqual(shuffleNav.shuffleHistoryDepth, 0)
        guard case .switchTo(let originPrev) = shuffleNav.navigatePrevious(queueSize: 6, currentIndex: cur, mode: .shuffle, positionMs: 0) else {
            XCTFail("Expected switchTo for cold-start shuffle Previous")
            return
        }
        XCTAssertNotEqual(originPrev, cur)
        XCTAssertEqual(
            shuffleNav.navigateNext(queueSize: 6, currentIndex: originPrev, mode: .shuffle, isAutoAdvance: false),
            .switchTo(cur)
        )

        var visited = [cur]
        for _ in 0..<5 {
            let peek = shuffleNav.peekNextIndexForAutoAdvance(queueSize: 6, currentIndex: cur, mode: .shuffle)
            guard case .switchTo(let nextIdx) = shuffleNav.navigateNext(queueSize: 6, currentIndex: cur, mode: .shuffle, isAutoAdvance: false) else {
                XCTFail("Expected switchTo in shuffle")
                return
            }
            XCTAssertEqual(peek, nextIdx)
            XCTAssertNotEqual(cur, nextIdx)
            cur = nextIdx
            visited.append(cur)
        }
        XCTAssertEqual(Set(visited), Set(0..<6))
        // Back one step returns to visited[4], forward replays visited[5]
        XCTAssertEqual(
            shuffleNav.navigatePrevious(queueSize: 6, currentIndex: cur, mode: .shuffle, positionMs: 0),
            .switchTo(visited[4])
        )
        XCTAssertEqual(
            shuffleNav.navigateNext(queueSize: 6, currentIndex: visited[4], mode: .shuffle, isAutoAdvance: false),
            .switchTo(visited[5])
        )

        // Large-queue (> 201 tracks) continuous backward shuffle exercises Floyd's O(k) sampler with zero adjacent repeats
        let largeShuffleNav = QueueNavigator(rng: SeededRNG(seed: 20261128))
        var largeCur = 37
        largeShuffleNav.onQueueReplaced(queueSize: 500, startIndex: largeCur, mode: .shuffle)
        var firstBatch = Set<Int>()
        for step in 0..<250 {
            guard case .switchTo(let prevIdx) = largeShuffleNav.navigatePrevious(queueSize: 500, currentIndex: largeCur, mode: .shuffle, positionMs: 0) else {
                XCTFail("Expected switchTo at backward step \(step)")
                return
            }
            XCTAssertNotEqual(largeCur, prevIdx)
            XCTAssertTrue(prevIdx >= 0 && prevIdx < 500)
            XCTAssertLessThanOrEqual(largeShuffleNav.shuffleHistoryDepth, QueueNavigator.maxShuffleHistoryBehind)
            largeCur = prevIdx
            if step < QueueNavigator.maxShuffleHistoryBehind + 1 {
                firstBatch.insert(largeCur)
            }
        }
        XCTAssertEqual(firstBatch.count, QueueNavigator.maxShuffleHistoryBehind + 1)

        // Removing track at cursor 0 must not leak future unplayed track into previous history (depth stays 0)
        let removeNav = QueueNavigator(rng: SeededRNG(seed: 77))
        removeNav.onQueueReplaced(queueSize: 3, startIndex: 0, mode: .shuffle)
        removeNav.onTrackRemovedFromQueue(removedIndex: 0, newCurrentIndex: 0, newQueueSize: 2, mode: .shuffle)
        XCTAssertEqual(removeNav.shuffleHistoryDepth, 0)
        XCTAssertTrue(removeNav.canSkipPrevious(queueSize: 2, currentIndex: 0, mode: .shuffle))

        // iOS 16-safe SF Symbol for sequential mode + resilient RepeatMode & cursor decoding
        XCTAssertEqual(RepeatMode.sequential.sfSymbol, "arrow.right.to.line")
        let uppercaseCursorJson = Data(#"{"currentIndex":2,"currentTrackId":"wy_2","positionMs":42000,"repeatMode":"SEQUENTIAL"}"#.utf8)
        let decodedUppercase = try? JSONDecoder().decode(PlaybackCursorSnapshot.self, from: uppercaseCursorJson)
        XCTAssertEqual(decodedUppercase?.repeatMode, .sequential)
        XCTAssertEqual(decodedUppercase?.currentIndex, 2)
        XCTAssertEqual(decodedUppercase?.positionMs, 42_000)

        let unknownCursorJson = Data(#"{"currentIndex":3,"currentTrackId":"wy_3","positionMs":15000,"repeatMode":"future_mode_v9"}"#.utf8)
        let decodedUnknown = try? JSONDecoder().decode(PlaybackCursorSnapshot.self, from: unknownCursorJson)
        XCTAssertEqual(decodedUnknown?.repeatMode, .listLoop)
        XCTAssertEqual(decodedUnknown?.currentIndex, 3)
        XCTAssertEqual(decodedUnknown?.positionMs, 15_000)

        // Hardening guards: degenerate append, OOB remove, redundant shuffle mode change
        let hardNav = QueueNavigator(rng: SeededRNG(seed: 9))
        hardNav.onQueueReplaced(queueSize: 1, startIndex: 0, mode: .shuffle)
        hardNav.onTrackAppendedToQueue(appendedIndex: 0, currentIndex: 0, newQueueSize: 1, mode: .shuffle)
        hardNav.onTrackAppendedToQueue(appendedIndex: 1, currentIndex: 0, newQueueSize: 2, mode: .shuffle)
        XCTAssertEqual(hardNav.peekNextIndexForAutoAdvance(queueSize: 2, currentIndex: 0, mode: .shuffle), 1)
        hardNav.onTrackRemovedFromQueue(removedIndex: -1, newCurrentIndex: 0, newQueueSize: 2, mode: .shuffle)
        XCTAssertEqual(hardNav.peekNextIndexForAutoAdvance(queueSize: 2, currentIndex: 0, mode: .shuffle), 1)
    }

    func testPlaybackFastFailAndSourceSwitchingParitySuite() {
        // 1. AudioQuality.fallbackChain must strictly descend (never escalate on cellular data saver)
        XCTAssertEqual(AudioQuality.fallbackChain(preferred: .flac24), [.flac24, .flac, .q320k, .q128k])
        XCTAssertEqual(AudioQuality.fallbackChain(preferred: .flac), [.flac, .q320k, .q128k])
        XCTAssertEqual(AudioQuality.fallbackChain(preferred: .q320k), [.q320k, .q128k])
        XCTAssertEqual(AudioQuality.fallbackChain(preferred: .q128k), [.q128k])

        // 2. Startup HTTP 403 (wasReady = false) immediately switches source; mid-song 403 refreshes same source first
        let midSong403 = PlaybackRecoveryPolicy.decideRecovery(
            kind: .expiredOrDeniedUrl,
            retryAttemptIndex: 0,
            primaryTrackId: "wy_1001",
            resolvedTrackId: "wy_1001",
            wasReady: true
        )
        XCTAssertFalse(midSong403.excludeCurrentSource)
        XCTAssertTrue(midSong403.preferSameSourceFirst)

        let startup403 = PlaybackRecoveryPolicy.decideRecovery(
            kind: .expiredOrDeniedUrl,
            retryAttemptIndex: 0,
            primaryTrackId: "wy_1001",
            resolvedTrackId: "wy_1001",
            wasReady: false
        )
        XCTAssertTrue(startup403.excludeCurrentSource)
        XCTAssertFalse(startup403.preferSameSourceFirst)
        XCTAssertTrue(startup403.evictStreamCache)
        XCTAssertFalse(startup403.excludeResolvedTrack)

        // 3. Scoped AudioCacheManager cache keys isolate sourceId, resolvedTrackId, and script revision
        let k1 = AudioCacheManager.cacheKey(
            trackId: "wy_1",
            resolvedTrackId: "wy_1",
            sourceId: "src_a",
            sourceRevision: "rev11111",
            quality: .flac
        )
        let k2 = AudioCacheManager.cacheKey(
            trackId: "wy_1",
            resolvedTrackId: "wy_1",
            sourceId: "src_b",
            sourceRevision: "rev11111",
            quality: .flac
        )
        let k3 = AudioCacheManager.cacheKey(
            trackId: "wy_1",
            resolvedTrackId: "wy_1",
            sourceId: "src_a",
            sourceRevision: "rev22222",
            quality: .flac
        )
        XCTAssertNotEqual(k1, k2)
        XCTAssertNotEqual(k1, k3)
        XCTAssertTrue(k1.hasSuffix("_flac"))

        // 4. Per-platform/track keys & deterministic track-miss classification
        XCTAssertEqual(UserApiManager.sourcePlatformKey(sourceId: "s1", platformCode: "WY"), "s1_wy")
        XCTAssertEqual(UserApiManager.sourceTrackKey(sourceId: "s1", trackId: "wy_1001"), "s1_wy_1001")
        XCTAssertTrue(UserApiManager.isDeterministicTrackMiss("该歌曲暂无版权"))
        XCTAssertTrue(UserApiManager.isDeterministicTrackMiss("歌曲已下架 404"))
        // VIP / 403 on higher tiers must NOT prune full-track fallback so 128k still runs
        XCTAssertFalse(UserApiManager.isDeterministicTrackMiss("需要VIP会员才可试听无损"))
        XCTAssertFalse(UserApiManager.isDeterministicTrackMiss("HTTP 403 Forbidden"))
        XCTAssertFalse(UserApiManager.isDeterministicTrackMiss("当前音质不可用"))
    }

    @MainActor
    func testParseAndImportMeloraJsonBundlesAndFinalUrlSandboxParity() async throws {
        let scriptA = "/**\r\n * @name Alpha Demo\r\n * @version 1.2.0\r\n * @author TesterA\r\n */\r\n" +
            "const { EVENT_NAMES, on, send } = globalThis.lx;\n" +
            "on(EVENT_NAMES.request, async () => 'https://cdn.example.com/a.mp3');\n" +
            "send(EVENT_NAMES.inited, { sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k'] } } });"
        let scriptB = "globalThis.lx.on('request', async () => 'https://cdn.example.com/b.mp3');\n" +
            "globalThis.lx.send('inited', { sources: { kw: { type: 'music', actions: ['musicUrl'], qualitys: ['128k'] } } });"

        let meloraObj: [String: Any] = [
            "app": "melora",
            "type": "lx-sources",
            "scripts": [
                ["name": "Alpha_v1.2.0.js", "code": scriptA],
                ["name": "FallbackSource.js", "code": scriptB],
                ["name": "BadNumberCode.js", "code": 404],
                ["name": "HtmlStub.js", "code": "<html><body>404 Not Found</body></html>"],
                ["name": "NonLxText.js", "code": "just plain text without markers"]
            ]
        ]
        let meloraData = try JSONSerialization.data(withJSONObject: meloraObj)
        let meloraJson = String(decoding: meloraData, as: UTF8.self)

        // 1. Melora bundle parsing with BOM, CRLF normalization, fallbackName cleanup, and skipping invalid items
        let meloraResult = LxScriptParser.parseScriptBundle("\u{FEFF}" + meloraJson)
        guard case .validBundle(let entries, let skippedCount) = meloraResult else {
            XCTFail("Expected validBundle for Melora JSON, got \(meloraResult)")
            return
        }
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(skippedCount, 3)
        XCTAssertEqual(entries[0].fallbackName, "Alpha_v1.2.0")
        XCTAssertFalse(entries[0].script.contains("\r"))
        XCTAssertEqual(LxScriptParser.parse(entries[0].script, fallbackName: entries[0].fallbackName).name, "Alpha Demo")
        XCTAssertEqual(entries[1].fallbackName, "FallbackSource")
        XCTAssertEqual(LxScriptParser.parse(entries[1].script, fallbackName: entries[1].fallbackName).name, "FallbackSource")

        // Payload validator accepts Melora bundle while single-script validator keeps rejecting JSON
        XCTAssertTrue(UserApiManager.isValidDownloadedPayload(meloraJson))
        XCTAssertFalse(UserApiManager.isValidDownloadedScript(meloraJson))

        // 2. Top-level array & single wrapped object formats
        let arrayData = try JSONSerialization.data(withJSONObject: [["name": "ArrSrc.js", "script": scriptA]])
        let arrayJson = String(decoding: arrayData, as: UTF8.self)
        if case .validBundle(let arrEntries, _) = LxScriptParser.parseScriptBundle(arrayJson) {
            XCTAssertEqual(arrEntries.count, 1)
        } else {
            XCTFail("Expected validBundle for top-level script array")
        }
        // P0-1 regression: top-level JSON array bundle must NEVER pass single-script validator (guards updateSingleSource)
        XCTAssertFalse(UserApiManager.isValidDownloadedScript(arrayJson))
        XCTAssertTrue(UserApiManager.isValidDownloadedPayload(arrayJson))

        let wrappedData = try JSONSerialization.data(withJSONObject: ["name": "Wrapped.js", "code": scriptA])
        let wrappedJson = String(decoding: wrappedData, as: UTF8.self)
        if case .validBundle(let wrapEntries, _) = LxScriptParser.parseScriptBundle(wrappedJson) {
            XCTAssertEqual(wrapEntries.count, 1)
        } else {
            XCTFail("Expected validBundle for single wrapped script object")
        }

        // 3. Regular standalone .js script returns .notBundle
        XCTAssertEqual(LxScriptParser.parseScriptBundle(scriptA), .notBundle)
        XCTAssertTrue(UserApiManager.isValidDownloadedScript(scriptA))
        XCTAssertTrue(UserApiManager.isValidDownloadedPayload(scriptA))

        // 4. Adversarial / dirty JSON & oversized inputs must be rejected cleanly (A4)
        let errorJsonNumeric = #"{"code": 404, "message": "not found"}"#
        if case .invalidBundle = LxScriptParser.parseScriptBundle(errorJsonNumeric) {} else {
            XCTFail("Expected invalidBundle for numeric error JSON")
        }
        XCTAssertFalse(UserApiManager.isValidDownloadedPayload(errorJsonNumeric))

        let errorJsonString = #"{"code": "ERROR_LX_404", "message": "short string not script"}"#
        if case .invalidBundle = LxScriptParser.parseScriptBundle(errorJsonString) {} else {
            XCTFail("Expected invalidBundle for short string error JSON")
        }
        XCTAssertFalse(UserApiManager.isValidDownloadedPayload(errorJsonString))

        let shortTagArray = #"{"sources":["lx-api"]}"#
        if case .invalidBundle = LxScriptParser.parseScriptBundle(shortTagArray) {} else {
            XCTFail("Expected invalidBundle for short non-script array item")
        }
        XCTAssertFalse(UserApiManager.isValidDownloadedPayload(shortTagArray))

        let errorArrayLong = #"[{"error":"lx rate limit","detail":""# + String(repeating: "x", count: 200) + #""}]"#
        if case .invalidBundle = LxScriptParser.parseScriptBundle(errorArrayLong) {} else {
            XCTFail("Expected invalidBundle for error JSON array")
        }
        XCTAssertFalse(UserApiManager.isValidDownloadedPayload(errorArrayLong))

        let emptyScriptsJson = #"{"app":"melora","scripts":[]}"#
        if case .invalidBundle = LxScriptParser.parseScriptBundle(emptyScriptsJson) {} else {
            XCTFail("Expected invalidBundle for empty scripts array")
        }

        let allInvalidJson = #"{"app":"melora","scripts":[{"name":"bad.js","code":"<html>404</html>"}]}"#
        if case .invalidBundle = LxScriptParser.parseScriptBundle(allInvalidJson) {} else {
            XCTFail("Expected invalidBundle when all bundle entries are invalid")
        }

        let brokenJson = #"{"app":"melora","scripts":[{"name":"a","code":"broken"#
        if case .invalidBundle = LxScriptParser.parseScriptBundle(brokenJson) {} else {
            XCTFail("Expected invalidBundle for broken JSON")
        }

        let brokenContentJson = #"{"app":"melora","content":"globalThis.lx broken"#
        if case .invalidBundle = LxScriptParser.parseScriptBundle(brokenContentJson) {} else {
            XCTFail("Expected invalidBundle for broken content JSON")
        }

        let nulJson = "{\"app\":\"melora\",\"scripts\":[{\"name\":\"a\",\"code\":\"globalThis.lx\u{0000}\"}]}"
        if case .invalidBundle = LxScriptParser.parseScriptBundle(nulJson) {} else {
            XCTFail("Expected invalidBundle for NUL byte payload")
        }

        let escapedNulJson = #"{"app":"melora","scripts":[{"name":"a.js","code":"globalThis.lx.send('inited', {});\u0000padding"}]}"#
        if case .invalidBundle = LxScriptParser.parseScriptBundle(escapedNulJson) {} else {
            XCTFail("Expected invalidBundle for JSON-escaped NUL byte")
        }

        // Single-script download validator rejects NUL bytes and > 1 MB scripts
        XCTAssertFalse(UserApiManager.isValidDownloadedScript(scriptA + "\u{0000}"))
        let oversizedSingle = scriptA + "//" + String(repeating: "a", count: LxScriptParser.maxSingleScriptBytes)
        XCTAssertFalse(UserApiManager.isValidDownloadedScript(oversizedSingle))

        // > 1 MB entry inside bundle is skipped if valid siblings exist, and rejected if alone
        let mixedOversizedData = try JSONSerialization.data(withJSONObject: [
            "scripts": [
                ["name": "Huge.js", "code": oversizedSingle],
                ["name": "Ok.js", "code": scriptB]
            ]
        ])
        let mixedOversizedJson = String(decoding: mixedOversizedData, as: UTF8.self)
        if case .validBundle(let okEntries, let skippedOversized) = LxScriptParser.parseScriptBundle(mixedOversizedJson) {
            XCTAssertEqual(okEntries.count, 1)
            XCTAssertEqual(skippedOversized, 1)
        } else {
            XCTFail("Expected validBundle skipping oversized sibling entry")
        }

        let onlyOversizedData = try JSONSerialization.data(withJSONObject: [
            "scripts": [["name": "Huge.js", "code": oversizedSingle]]
        ])
        let onlyOversizedJson = String(decoding: onlyOversizedData, as: UTF8.self)
        if case .invalidBundle = LxScriptParser.parseScriptBundle(onlyOversizedJson) {} else {
            XCTFail("Expected invalidBundle when only entry exceeds 1 MB")
        }

        let hugePayload = "{\"scripts\":[\"" + String(repeating: "a", count: LxScriptParser.maxBundlePayloadBytes + 16) + "\"]}"
        if case .invalidBundle = LxScriptParser.parseScriptBundle(hugePayload) {} else {
            XCTFail("Expected invalidBundle when payload exceeds 4 MB")
        }
        XCTAssertFalse(UserApiManager.isValidDownloadedPayload(hugePayload))

        let fiftyOneItems: [[String: Any]] = (1...51).map { idx in
            ["name": "S\(idx).js", "code": scriptB]
        }
        let fiftyOneData = try JSONSerialization.data(withJSONObject: ["scripts": fiftyOneItems])
        let fiftyOneJson = String(decoding: fiftyOneData, as: UTF8.self)
        if case .invalidBundle = LxScriptParser.parseScriptBundle(fiftyOneJson) {} else {
            XCTFail("Expected invalidBundle when bundle exceeds 50 scripts")
        }
        let fiftyOneArrayData = try JSONSerialization.data(withJSONObject: fiftyOneItems)
        let fiftyOneArrayJson = String(decoding: fiftyOneArrayData, as: UTF8.self)
        if case .invalidBundle = LxScriptParser.parseScriptBundle(fiftyOneArrayJson) {} else {
            XCTFail("Expected invalidBundle when top-level array exceeds 50 scripts")
        }
        XCTAssertFalse(UserApiManager.isValidDownloadedPayload(fiftyOneArrayJson))

        // 5. SourceImportBatchResult message formatting parity
        let dummySource = UserApiSource(
            id: "s1", name: "Alpha Demo", description: "", version: "1.0.0",
            author: "Tester", homepage: "", script: scriptA, sourceUrl: nil, enabled: true, priority: 0
        )
        XCTAssertEqual(SourceImportBatchResult(imported: [], skippedCount: 0).formatUserMessage(), "未导入任何有效音源")
        XCTAssertEqual(SourceImportBatchResult(imported: [dummySource], skippedCount: 0).formatUserMessage(), "已导入音源：Alpha Demo")
        XCTAssertEqual(SourceImportBatchResult(imported: [dummySource, dummySource], skippedCount: 0).formatUserMessage(), "已导入 2 个音源")
        XCTAssertEqual(SourceImportBatchResult(imported: [dummySource], skippedCount: 2).formatUserMessage(), "已导入 1 个音源（跳过 2 个无效项）")

        // 6. End-to-end UserApiManager.importRawPayload:
        //    - Pre-existing single source keeps its sourceUrl & priority when re-imported via bundle
        //    - Duplicate ID inside same bundle deduplicates with latest winning and insertion order preserved
        //    - Bundle URL is NEVER bound as sourceUrl on newly imported scripts
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lxpure_bundle_test_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LibraryStore(baseDirectory: tempDir)
        let advisor = NetworkQualityAdvisor(startMonitoring: false, initialConnected: true, initialMetered: false)
        let userApi = UserApiManager(
            libraryStore: store,
            session: .shared,
            aggregator: MusicAggregator(session: .shared),
            networkAdvisor: advisor
        )
        await userApi.awaitInitialLoadIfNeeded(timeoutSec: 2.0)

        let existingSingleRes = await userApi.importRawScript(scriptA, sourceUrl: "https://example.com/alpha.js")
        let existingSingle = try existingSingleRes.get()
        XCTAssertEqual(existingSingle.priority, 0)
        XCTAssertEqual(existingSingle.sourceUrl, "https://example.com/alpha.js")

        let scriptAV2 = scriptA.replacingOccurrences(of: "@version 1.2.0", with: "@version 1.2.5")
        let dedupBundleData = try JSONSerialization.data(withJSONObject: [
            "app": "melora",
            "type": "lx-sources",
            "scripts": [
                ["name": "Alpha_old.js", "code": scriptA],
                ["name": "FallbackSource.js", "code": scriptB],
                ["name": "Alpha_new.js", "code": scriptAV2],
                ["name": "Invalid.js", "code": "<html>bad</html>"]
            ]
        ])
        let dedupBundleJson = String(decoding: dedupBundleData, as: UTF8.self)

        let batchRes = await userApi.importRawPayload(dedupBundleJson, sourceUrl: "https://example.com/melora-sources.json")
        let batch = try batchRes.get()
        XCTAssertEqual(batch.imported.count, 2)
        XCTAssertEqual(batch.skippedCount, 1)
        XCTAssertEqual(batch.imported[0].name, "Alpha Demo")
        XCTAssertEqual(batch.imported[0].version, "1.2.5", "Duplicate ID in same bundle must keep latest entry")
        XCTAssertEqual(batch.imported[0].priority, 0, "Existing source priority must be preserved")
        XCTAssertEqual(batch.imported[0].sourceUrl, "https://example.com/alpha.js", "Existing single-script sourceUrl must be preserved")
        XCTAssertEqual(batch.imported[1].name, "FallbackSource")
        XCTAssertEqual(batch.imported[1].priority, 1)
        XCTAssertNil(batch.imported[1].sourceUrl, "Bundle URL must not be bound as single-script update URL")

        // 7. End-to-end JavaScriptCore sandbox forwards resp.finalUrl through user-api-preload.js
        let finalUrlScript = """
        /**
         * @name FinalUrl Test Source
         * @version 1.0.0
         */
        const { EVENT_NAMES, on, send, request } = globalThis.lx
        on(EVENT_NAMES.request, () => new Promise((resolve, reject) => {
          request('https://redirect.example.com/audio.mp3', { method: 'get', timeout: 5000 }, (err, resp) => {
            if (err) return reject(err)
            resolve(resp.finalUrl || '')
          })
        }))
        send(EVENT_NAMES.inited, {
          sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k'] } }
        })
        """
        let stubCfg = URLSessionConfiguration.ephemeral
        stubCfg.protocolClasses = [FinalUrlStubURLProtocol.self]
        let stubSession = URLSession(configuration: stubCfg)
        let finalUrlMeta = LxScriptParser.parse(finalUrlScript)
        let finalUrlSrc = UserApiSource(
            id: finalUrlMeta.id, name: finalUrlMeta.name, description: finalUrlMeta.description,
            version: finalUrlMeta.version, author: finalUrlMeta.author, homepage: finalUrlMeta.homepage,
            script: finalUrlScript, sourceUrl: nil, enabled: true, priority: 0
        )
        let finalUrlRt = LxJsRuntime(session: stubSession, source: finalUrlSrc)
        defer { finalUrlRt.destroy() }
        let finalInitRes = await finalUrlRt.initialize(timeoutSeconds: 5.0)
        XCTAssertTrue(finalInitRes.success, "Expected finalUrl mock script to initialize")
        let dummyTrack = Track(id: "wy_100", title: "Demo", artist: "Tester", source: .wy, songmid: "100")
        let finalRes = await finalUrlRt.requestMusicUrl(track: dummyTrack, quality: .q128k, timeoutSeconds: 5.0)
        if case .success(let resolvedFinalUrl) = finalRes {
            XCTAssertEqual(resolvedFinalUrl, "https://redirect.example.com/audio.mp3")
        } else {
            XCTFail("Expected resp.finalUrl to be forwarded through preload bridge")
        }

        // Cleanly tear down spawned JS runtimes and flush LibraryStore writes before tempDir removal
        for imported in batch.imported {
            await userApi.removeSource(id: imported.id)
        }
        store.flushPendingWrites()
    }

    @MainActor
    func testExportScriptBundleRoundTripAndMigrationRestoreParity() async throws {
        let scriptA = "/**\r\n * @name Alpha Export\r\n * @version 2.0.1\r\n * @author AuthorA\r\n */\r\n" +
            "const { EVENT_NAMES, on, send } = globalThis.lx;\n" +
            "on(EVENT_NAMES.request, async () => 'https://cdn.example.com/a.mp3');\n" +
            "send(EVENT_NAMES.inited, { sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k'] } } });"
        let scriptB = "globalThis.lx.on('request', async () => 'https://cdn.example.com/b.mp3');\n" +
            "globalThis.lx.send('inited', { sources: { kw: { type: 'music', actions: ['musicUrl'], qualitys: ['128k'] } } });"

        let srcHigh = UserApiSource(
            id: "s_high", name: "Alpha Export", description: "", version: "2.0.1",
            author: "AuthorA", homepage: "", script: scriptA,
            sourceUrl: "  https://example.com/alpha.js  ", enabled: true, priority: 0
        )
        let srcLow = UserApiSource(
            id: "s_low", name: "Beta Export", description: "", version: "1.0.0",
            author: "AuthorB", homepage: "", script: scriptB,
            sourceUrl: "file:///local/unsafe.js", enabled: false, priority: 2
        )
        let srcBroken = UserApiSource(
            id: "s_bad", name: "Broken", description: "", version: "1.0.0",
            author: "Bad", homepage: "", script: "<html>not a script</html>",
            sourceUrl: nil, enabled: false, priority: 1
        )

        // 1. Export orders by priority, skips invalid entries, strips unsafe sourceUrl
        let exported = try LxScriptParser.buildExportBundle(
            sources: [srcLow, srcBroken, srcHigh],
            exportedAtIso: "2026-12-04T00:00:00Z"
        ).get()
        XCTAssertEqual(exported.exportedCount, 2)
        XCTAssertEqual(exported.skippedCount, 1)
        XCTAssertTrue(UserApiManager.isValidDownloadedPayload(exported.json))
        XCTAssertFalse(UserApiManager.isValidDownloadedScript(exported.json))

        // 2. Round-trip parseScriptBundle preserves order, LF normalization, and safe sourceUrl
        guard case .validBundle(let entries, let skipped) = LxScriptParser.parseScriptBundle(exported.json) else {
            XCTFail("Expected validBundle when parsing exported bundle JSON")
            return
        }
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(skipped, 0)
        XCTAssertEqual(entries[0].fallbackName, "Alpha Export")
        XCTAssertFalse(entries[0].script.contains("\r"))
        XCTAssertEqual(entries[0].sourceUrl, "https://example.com/alpha.js")
        XCTAssertEqual(entries[1].fallbackName, "Beta Export")
        XCTAssertNil(entries[1].sourceUrl)

        // 3. End-to-end migration import into a fresh LibraryStore restores priority order & safe sourceUrl
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lxpure_export_roundtrip_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LibraryStore(baseDirectory: tempDir)
        let advisor = NetworkQualityAdvisor(startMonitoring: false, initialConnected: true, initialMetered: false)
        let userApi = UserApiManager(
            libraryStore: store,
            session: .shared,
            aggregator: MusicAggregator(session: .shared),
            networkAdvisor: advisor
        )
        await userApi.awaitInitialLoadIfNeeded(timeoutSec: 2.0)

        let restored = try await userApi.importRawPayload(exported.json).get()
        XCTAssertEqual(restored.imported.count, 2)
        XCTAssertEqual(restored.skippedCount, 0)
        XCTAssertEqual(restored.imported[0].name, "Alpha Export")
        XCTAssertEqual(restored.imported[0].priority, 0)
        XCTAssertEqual(restored.imported[0].sourceUrl, "https://example.com/alpha.js")
        XCTAssertEqual(restored.imported[1].name, "Beta Export")
        XCTAssertEqual(restored.imported[1].priority, 1)
        XCTAssertNil(restored.imported[1].sourceUrl)

        for item in restored.imported {
            await userApi.removeSource(id: item.id)
        }
        store.flushPendingWrites()

        // 4. Guards: empty, all-invalid, >50 items, >4MB payload, filename format
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.year = 2026
        comps.month = 12
        comps.day = 4
        if let fixedDate = comps.date {
            XCTAssertEqual(LxScriptParser.defaultExportFileName(date: fixedDate), "lx-pure-sources-20261204.json")
        }
        if case .success = LxScriptParser.buildExportBundle(sources: []) {
            XCTFail("Expected empty export selection to fail")
        }
        if case .success = LxScriptParser.buildExportBundle(sources: [srcBroken]) {
            XCTFail("Expected all-invalid export selection to fail")
        }
        let fiftyOne = (1...51).map { idx in
            UserApiSource(
                id: "s_\(idx)", name: "Src \(idx)", description: "", version: "1.0.0",
                author: "A", homepage: "", script: scriptB, sourceUrl: nil, enabled: true, priority: idx
            )
        }
        if case .success = LxScriptParser.buildExportBundle(sources: fiftyOne) {
            XCTFail("Expected >50 sources export to fail")
        }
        let bigScript = scriptB + "\n//" + String(repeating: "x", count: 900_000)
        let oversizedBatch = (1...5).map { idx in
            UserApiSource(
                id: "big_\(idx)", name: "Big \(idx)", description: "", version: "1.0.0",
                author: "A", homepage: "", script: bigScript, sourceUrl: nil, enabled: true, priority: idx
            )
        }
        if case .success = LxScriptParser.buildExportBundle(sources: oversizedBatch) {
            XCTFail("Expected >4MB export payload to fail")
        }
    }

    func testWeakNetworkAutoResumePolicyAndBufferContract() {
        XCTAssertEqual(PlayerController.preferredForwardBufferDurationSec, 60.0)
        XCTAssertEqual(PlaybackRecoveryPolicy.networkAutoResumeWindowMs, 120_000)

        // shouldArmNetworkAutoResume truth table
        XCTAssertTrue(
            PlaybackRecoveryPolicy.shouldArmNetworkAutoResume(
                isLocalTrack: false,
                hasReadySource: true,
                isNetworkConnected: false,
                isUserPausedOrSuppressed: false,
                preserveExclusions: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldArmNetworkAutoResume(
                isLocalTrack: false,
                hasReadySource: true,
                isNetworkConnected: true,
                isUserPausedOrSuppressed: false,
                preserveExclusions: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldArmNetworkAutoResume(
                isLocalTrack: true,
                hasReadySource: true,
                isNetworkConnected: false,
                isUserPausedOrSuppressed: false,
                preserveExclusions: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldArmNetworkAutoResume(
                isLocalTrack: false,
                hasReadySource: false,
                isNetworkConnected: false,
                isUserPausedOrSuppressed: false,
                preserveExclusions: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldArmNetworkAutoResume(
                isLocalTrack: false,
                hasReadySource: true,
                isNetworkConnected: false,
                isUserPausedOrSuppressed: true,
                preserveExclusions: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldArmNetworkAutoResume(
                isLocalTrack: false,
                hasReadySource: true,
                isNetworkConnected: false,
                isUserPausedOrSuppressed: false,
                preserveExclusions: true
            )
        )

        // shouldTriggerNetworkAutoResume boundaries & guards
        let pending = PendingNetworkRecovery(
            trackId: "wy_1001",
            queueIndex: 2,
            resumePositionMs: 42_000,
            armedAtMs: 10_000
        )

        XCTAssertTrue(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending: pending,
                isNetworkConnected: true,
                currentTrackId: "wy_1001",
                isPlaying: false,
                isBuffering: false,
                isTransitioningOrRecovering: false,
                nowMs: 10_000
            )
        )
        XCTAssertTrue(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending: pending,
                isNetworkConnected: true,
                currentTrackId: "wy_1001",
                isPlaying: false,
                isBuffering: false,
                isTransitioningOrRecovering: false,
                nowMs: 130_000
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending: pending,
                isNetworkConnected: true,
                currentTrackId: "wy_1001",
                isPlaying: false,
                isBuffering: false,
                isTransitioningOrRecovering: false,
                nowMs: 130_001
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending: pending,
                isNetworkConnected: true,
                currentTrackId: "wy_1001",
                isPlaying: false,
                isBuffering: false,
                isTransitioningOrRecovering: false,
                nowMs: 9_999
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending: nil,
                isNetworkConnected: true,
                currentTrackId: "wy_1001",
                isPlaying: false,
                isBuffering: false,
                isTransitioningOrRecovering: false,
                nowMs: 20_000
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending: pending,
                isNetworkConnected: false,
                currentTrackId: "wy_1001",
                isPlaying: false,
                isBuffering: false,
                isTransitioningOrRecovering: false,
                nowMs: 20_000
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending: pending,
                isNetworkConnected: true,
                hasReadySource: false,
                currentTrackId: "wy_1001",
                isPlaying: false,
                isBuffering: false,
                isTransitioningOrRecovering: false,
                nowMs: 20_000
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending: pending,
                isNetworkConnected: true,
                currentTrackId: "wy_9999",
                isPlaying: false,
                isBuffering: false,
                isTransitioningOrRecovering: false,
                nowMs: 20_000
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending: pending,
                isNetworkConnected: true,
                currentTrackId: nil,
                isPlaying: false,
                isBuffering: false,
                isTransitioningOrRecovering: false,
                nowMs: 20_000
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending: pending,
                isNetworkConnected: true,
                currentTrackId: "wy_1001",
                isPlaying: true,
                isBuffering: false,
                isTransitioningOrRecovering: false,
                nowMs: 20_000
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending: pending,
                isNetworkConnected: true,
                currentTrackId: "wy_1001",
                isPlaying: false,
                isBuffering: true,
                isTransitioningOrRecovering: false,
                nowMs: 20_000
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldTriggerNetworkAutoResume(
                pending: pending,
                isNetworkConnected: true,
                currentTrackId: "wy_1001",
                isPlaying: false,
                isBuffering: false,
                isTransitioningOrRecovering: true,
                nowMs: 20_000
            )
        )
    }

    func testNetworkQualityAdvisorConnectivityObserverNotificationAndRemoval() {
        let advisor = NetworkQualityAdvisor(startMonitoring: false, initialConnected: true, initialMetered: false)
        let logA = SendableBoolLog()
        let logB = SendableBoolLog()

        let tokenA = advisor.addConnectivityObserver { connected in
            logA.append(connected)
        }
        let tokenB = advisor.addConnectivityObserver { connected in
            logB.append(connected)
        }

        // Same-state update must not emit duplicate connectivity transition notifications
        advisor.simulateConnectivityChangeForTesting(isConnected: true, isMetered: true)
        XCTAssertTrue(advisor.isNetworkConnected())
        XCTAssertTrue(advisor.isMeteredNetwork())
        XCTAssertEqual(logA.values, [])
        XCTAssertEqual(logB.values, [])

        // Transition true -> false delivers to both observers
        advisor.simulateConnectivityChangeForTesting(isConnected: false, isMetered: true)
        XCTAssertFalse(advisor.isNetworkConnected())
        XCTAssertEqual(logA.values, [false])
        XCTAssertEqual(logB.values, [false])

        // Removing observer B prevents further notifications while observer A continues receiving transitions
        advisor.removeConnectivityObserver(tokenB)
        advisor.simulateConnectivityChangeForTesting(isConnected: true, isMetered: false)
        XCTAssertTrue(advisor.isNetworkConnected())
        XCTAssertFalse(advisor.isMeteredNetwork())
        XCTAssertEqual(logA.values, [false, true])
        XCTAssertEqual(logB.values, [false])

        advisor.removeConnectivityObserver(tokenA)
        advisor.simulateConnectivityChangeForTesting(isConnected: false)
        XCTAssertEqual(logA.values, [false, true])
    }

    func testPreviewAndTruncatedStreamDetectionPolicy() {
        XCTAssertEqual(PlaybackRecoveryPolicy.minExpectedDurationForPreviewCheckMs, 90_000)
        XCTAssertEqual(PlaybackRecoveryPolicy.maxPreviewActualDurationMs, 75_000)
        XCTAssertEqual(PlaybackRecoveryPolicy.previewDurationRatioThreshold, 0.55, accuracy: 0.0001)
        XCTAssertEqual(PlaybackRecoveryPolicy.minStreamBytesPerSecondFloor, 5_500)

        // 1. parseTotalStreamBytes: 206 parses Content-Range total only (never falls back to Content-Length)
        XCTAssertEqual(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode: 206,
                contentRangeHeader: "bytes 0-127/480640",
                contentLengthHeader: "128"
            ),
            480_640
        )
        XCTAssertEqual(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode: 206,
                contentRangeHeader: "bytes 0-127/28500000",
                contentLengthHeader: "128"
            ),
            28_500_000
        )
        XCTAssertEqual(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode: 206,
                contentRangeHeader: " bytes 0-127/ 480640 ",
                contentLengthHeader: "128"
            ),
            480_640
        )
        XCTAssertNil(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode: 206,
                contentRangeHeader: "bytes 0-127/*",
                contentLengthHeader: "128"
            )
        )
        XCTAssertNil(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode: 206,
                contentRangeHeader: nil,
                contentLengthHeader: "4096"
            )
        )
        XCTAssertNil(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode: 206,
                contentRangeHeader: "bytes 0-127/0",
                contentLengthHeader: "128"
            )
        )
        XCTAssertNil(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode: 206,
                contentRangeHeader: "bytes 0-127/-100",
                contentLengthHeader: "128"
            )
        )
        XCTAssertNil(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode: 206,
                contentRangeHeader: "malformed",
                contentLengthHeader: "480640"
            )
        )

        // parseTotalStreamBytes: 200 parses trimmed positive Content-Length; non-200/206 returns nil
        XCTAssertEqual(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode: 200,
                contentRangeHeader: nil,
                contentLengthHeader: "480640"
            ),
            480_640
        )
        XCTAssertEqual(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode: 200,
                contentRangeHeader: "bytes 0-127/999999",
                contentLengthHeader: "  28500000  "
            ),
            28_500_000
        )
        XCTAssertNil(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode: 200,
                contentRangeHeader: nil,
                contentLengthHeader: "0"
            )
        )
        XCTAssertNil(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode: 200,
                contentRangeHeader: nil,
                contentLengthHeader: "-512"
            )
        )
        XCTAssertNil(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode: 200,
                contentRangeHeader: nil,
                contentLengthHeader: nil
            )
        )
        XCTAssertNil(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode: 404,
                contentRangeHeader: "bytes 0-127/480640",
                contentLengthHeader: "480640"
            )
        )
        XCTAssertNil(
            PlaybackRecoveryPolicy.parseTotalStreamBytes(
                statusCode: 416,
                contentRangeHeader: "bytes */480640",
                contentLengthHeader: "480640"
            )
        )

        // 2. Layer 1 byte-size detection: flags 30s VIP preview (~480KB) for full songs without false positives
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs: 273_960,
                totalBytes: 480_640
            )
        )
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs: 261_000,
                totalBytes: 480_640
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs: 273_960,
                totalBytes: 28_500_000
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs: 273_960,
                totalBytes: 4_383_360
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs: 273_960,
                totalBytes: 2_191_680
            )
        )
        // Exact 90s boundary: (90_000 / 1_000) * 5_500 = 495_000
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs: 90_000,
                totalBytes: 494_999
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs: 90_000,
                totalBytes: 495_000
            )
        )
        // Short songs (< 90s) and unknown/non-positive values never falsely rejected
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs: 45_000,
                totalBytes: 480_640
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs: 89_999,
                totalBytes: 100_000
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs: 0,
                totalBytes: 480_640
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs: 273_960,
                totalBytes: nil
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs: 273_960,
                totalBytes: 0
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs: 273_960,
                totalBytes: -100
            )
        )

        // 3. Layer 2 runtime decoded-duration detection: flags 30s-75s truncated clips on remote full songs
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs: 273_960,
                actualDurationMs: 30_040,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs: 261_000,
                actualDurationMs: 30_040,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs: 200_000,
                actualDurationMs: 60_000,
                isLocalOrOfflineTrack: false
            )
        )
        // Upper actual-duration cap boundary (75_000ms)
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs: 200_000,
                actualDurationMs: 75_000,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs: 200_000,
                actualDurationMs: 75_001,
                isLocalOrOfflineTrack: false
            )
        )
        // Exact 0.55 ratio boundary at 90s (Int64(90_000 * 0.55) == 49_500)
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs: 90_000,
                actualDurationMs: 49_499,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs: 90_000,
                actualDurationMs: 49_500,
                isLocalOrOfflineTrack: false
            )
        )
        // False-positive guards: full tracks, local/offline files, short tracks (< 90s), unknown durations
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs: 273_960,
                actualDurationMs: 273_960,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs: 273_960,
                actualDurationMs: 30_040,
                isLocalOrOfflineTrack: true
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs: 89_999,
                actualDurationMs: 30_040,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs: 45_000,
                actualDurationMs: 30_040,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs: 0,
                actualDurationMs: 30_040,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs: 273_960,
                actualDurationMs: 0,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewOrTruncatedDuration(
                expectedDurationMs: 273_960,
                actualDurationMs: -1,
                isLocalOrOfflineTrack: false
            )
        )
    }

    func testFlacAndMp3BinaryHeaderInspectionPolicy() {
        XCTAssertEqual(PlaybackRecoveryPolicy.streamProbeRangeBytes, 4_096)

        func makeFlacHeader(sampleRateHz: Int, totalSamples: Int64) -> Data {
            var bytes = [UInt8](repeating: 0, count: 42)
            bytes[0] = 0x66; bytes[1] = 0x4C; bytes[2] = 0x61; bytes[3] = 0x43 // "fLaC"
            bytes[4] = 0x00 // blockType = 0 (STREAMINFO)
            bytes[5] = 0x00; bytes[6] = 0x00; bytes[7] = 0x22 // length = 34
            bytes[8] = 0x10; bytes[9] = 0x00 // min block size 4096
            bytes[10] = 0x10; bytes[11] = 0x00 // max block size 4096
            let channelsMinus1 = 1 // stereo
            let bpsMinus1 = 15 // 16-bit
            bytes[18] = UInt8((sampleRateHz >> 12) & 0xFF)
            bytes[19] = UInt8((sampleRateHz >> 4) & 0xFF)
            let srLowNibble: Int = (sampleRateHz & 0x0F) << 4
            let chBits: Int = (channelsMinus1 & 0x07) << 1
            let bpsHighBit: Int = (bpsMinus1 >> 4) & 0x01
            bytes[20] = UInt8(srLowNibble | chBits | bpsHighBit)
            let bpsLowNibble: Int = (bpsMinus1 & 0x0F) << 4
            let totalSamplesTop4: Int = Int((totalSamples >> 32) & 0x0F)
            bytes[21] = UInt8(bpsLowNibble | totalSamplesTop4)
            bytes[22] = UInt8((totalSamples >> 24) & 0xFF)
            bytes[23] = UInt8((totalSamples >> 16) & 0xFF)
            bytes[24] = UInt8((totalSamples >> 8) & 0xFF)
            bytes[25] = UInt8(totalSamples & 0xFF)
            return Data(bytes)
        }

        func makeMp3CbrFrames(bitrateIdx: Int, sampleRateIdx: Int = 0, frameCount: Int = 2) -> Data {
            let bitrates = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0]
            let sampleRates = [44_100, 48_000, 32_000]
            let frameSize = (144 * bitrates[bitrateIdx] * 1_000) / sampleRates[sampleRateIdx]
            var bytes = [UInt8](repeating: 0, count: frameSize * frameCount)
            for idx in 0..<frameCount {
                let offset = idx * frameSize
                bytes[offset] = 0xFF
                bytes[offset + 1] = 0xFB // MPEG-1 Layer III, no CRC
                let brBits: Int = (bitrateIdx & 0x0F) << 4
                let srBits: Int = (sampleRateIdx & 0x03) << 2
                bytes[offset + 2] = UInt8(brBits | srBits)
                bytes[offset + 3] = 0x00 // stereo
            }
            return Data(bytes)
        }

        func makeMp3XingFrame(
            tag: String = "Info",
            totalFrames: UInt32,
            bitrateIdx: Int = 9,
            sampleRateIdx: Int = 0
        ) -> Data {
            var bytes = [UInt8](makeMp3CbrFrames(bitrateIdx: bitrateIdx, sampleRateIdx: sampleRateIdx, frameCount: 1))
            let xingOffset = 4 + 32 // MPEG-1 stereo side info = 32 bytes
            let tagBytes = Array(tag.utf8)
            for idx in 0..<4 {
                bytes[xingOffset + idx] = tagBytes[idx]
            }
            // flags = 0x00000001 (totalFrames field present)
            bytes[xingOffset + 4] = 0x00
            bytes[xingOffset + 5] = 0x00
            bytes[xingOffset + 6] = 0x00
            bytes[xingOffset + 7] = 0x01
            bytes[xingOffset + 8] = UInt8((totalFrames >> 24) & 0xFF)
            bytes[xingOffset + 9] = UInt8((totalFrames >> 16) & 0xFF)
            bytes[xingOffset + 10] = UInt8((totalFrames >> 8) & 0xFF)
            bytes[xingOffset + 11] = UInt8(totalFrames & 0xFF)
            return Data(bytes)
        }

        func prependId3v2Tag(bodySize: Int, payload: Data = Data()) -> Data {
            var header: [UInt8] = [
                0x49, 0x44, 0x33, // "ID3"
                0x03, 0x00,       // v2.3.0
                0x00,             // flags
                UInt8((bodySize >> 21) & 0x7F),
                UInt8((bodySize >> 14) & 0x7F),
                UInt8((bodySize >> 7) & 0x7F),
                UInt8(bodySize & 0x7F)
            ]
            if payload.isEmpty {
                let prefixBodyCount = min(bodySize, PlaybackRecoveryPolicy.streamProbeRangeBytes - 10)
                header.append(contentsOf: [UInt8](repeating: 0x00, count: prefixBodyCount))
                return Data(header)
            }
            var data = Data(header)
            data.append(Data(repeating: 0x00, count: bodySize))
            data.append(payload)
            return data
        }

        // 1. 30s FLAC VIP preview (3.5 MB totalBytes passes naive byte floor but FLAC STREAMINFO catches exact 30,000ms)
        let flac30s = makeFlacHeader(sampleRateHz: 44_100, totalSamples: 1_323_000)
        let flac30sInspection = PlaybackRecoveryPolicy.inspectAudioHeader(flac30s, totalBytes: 3_500_000)
        XCTAssertEqual(flac30sInspection.container, .flac)
        XCTAssertEqual(flac30sInspection.durationMs, 30_000)
        XCTAssertEqual(flac30sInspection.sampleRateHz, 44_100)
        XCTAssertEqual(flac30sInspection.bitrateKbps, 933)
        XCTAssertEqual(flac30sInspection.audioDataOffsetBytes, 0)
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(expectedDurationMs: 273_960, totalBytes: 3_500_000)
        )
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs: 273_960,
                totalBytes: 3_500_000,
                headerInspection: flac30sInspection
            )
        )

        // 2. Full 273.96s FLAC -> exact 273,960ms -> accepted
        let flacFull = makeFlacHeader(sampleRateHz: 44_100, totalSamples: 12_081_636)
        let flacFullInspection = PlaybackRecoveryPolicy.inspectAudioHeader(flacFull, totalBytes: 28_500_000)
        XCTAssertEqual(flacFullInspection.container, .flac)
        XCTAssertEqual(flacFullInspection.durationMs, 273_960)
        XCTAssertEqual(flacFullInspection.sampleRateHz, 44_100)
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs: 273_960,
                totalBytes: 28_500_000,
                headerInspection: flacFullInspection
            )
        )

        // 3. 30.04s MP3 Xing/Info preview even when totalBytes is nil (wildcard Content-Range: bytes 0-4095/*)
        let mp3Info30s = makeMp3XingFrame(tag: "Info", totalFrames: 1_150)
        let mp3InfoInspection = PlaybackRecoveryPolicy.inspectAudioHeader(mp3Info30s, totalBytes: nil)
        XCTAssertEqual(mp3InfoInspection.container, .mp3)
        XCTAssertEqual(mp3InfoInspection.durationMs, 30_040)
        XCTAssertEqual(mp3InfoInspection.bitrateKbps, 128)
        XCTAssertEqual(mp3InfoInspection.sampleRateHz, 44_100)
        XCTAssertEqual(mp3InfoInspection.audioDataOffsetBytes, 0)
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs: 273_960,
                totalBytes: nil,
                headerInspection: mp3InfoInspection
            )
        )

        let mp3Xing30s = makeMp3XingFrame(tag: "Xing", totalFrames: 1_150)
        let mp3XingInspection = PlaybackRecoveryPolicy.inspectAudioHeader(mp3Xing30s, totalBytes: nil)
        XCTAssertEqual(mp3XingInspection.container, .mp3)
        XCTAssertEqual(mp3XingInspection.durationMs, 30_040)
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs: 273_960,
                totalBytes: nil,
                headerInspection: mp3XingInspection
            )
        )

        // 4. 30s 320kbps MP3 CBR preview (1.2 MB for 180s song passes 990KB byte floor, caught by CBR duration)
        let mp3Cbr320k = makeMp3CbrFrames(bitrateIdx: 14, sampleRateIdx: 0, frameCount: 2)
        let mp3CbrInspection = PlaybackRecoveryPolicy.inspectAudioHeader(mp3Cbr320k, totalBytes: 1_200_000)
        XCTAssertEqual(mp3CbrInspection.container, .mp3)
        XCTAssertEqual(mp3CbrInspection.durationMs, 30_000)
        XCTAssertEqual(mp3CbrInspection.bitrateKbps, 320)
        XCTAssertEqual(mp3CbrInspection.sampleRateHz, 44_100)
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(expectedDurationMs: 180_000, totalBytes: 1_200_000)
        )
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs: 180_000,
                totalBytes: 1_200_000,
                headerInspection: mp3CbrInspection
            )
        )

        // 5. 30s MP3 preview behind 1.2 MB ID3v2 cover JPEG (totalBytes = 1.68 MB): ID3v2 offset subtracted -> rejected
        let id3LargeCover = prependId3v2Tag(bodySize: 1_200_000)
        let totalWithCover: Int64 = 1_200_010 + 480_640
        let id3Inspection = PlaybackRecoveryPolicy.inspectAudioHeader(id3LargeCover, totalBytes: totalWithCover)
        XCTAssertEqual(id3Inspection.container, .mp3)
        XCTAssertNil(id3Inspection.durationMs)
        XCTAssertEqual(id3Inspection.audioDataOffsetBytes, 1_200_010)
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(expectedDurationMs: 273_960, totalBytes: totalWithCover)
        )
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs: 273_960,
                totalBytes: totalWithCover,
                headerInspection: id3Inspection
            )
        )
        // Truncated before ID3v2 tag even finishes -> rejected
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs: 273_960,
                totalBytes: 1_000_000,
                headerInspection: id3Inspection
            )
        )

        // 6. Full 249s MP3, genuine 45s short FLAC/MP3, and stray false-sync guard -> accepted without false positives
        let mp3Full249s = makeMp3XingFrame(tag: "Info", totalFrames: 9_533)
        let mp3FullInspection = PlaybackRecoveryPolicy.inspectAudioHeader(mp3Full249s, totalBytes: 3_984_000)
        XCTAssertEqual(mp3FullInspection.container, .mp3)
        XCTAssertEqual(mp3FullInspection.durationMs, 249_025)
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs: 249_000,
                totalBytes: 3_984_000,
                headerInspection: mp3FullInspection
            )
        )

        let shortFlac45s = makeFlacHeader(sampleRateHz: 44_100, totalSamples: 1_984_500)
        let shortFlacInspection = PlaybackRecoveryPolicy.inspectAudioHeader(shortFlac45s, totalBytes: 4_500_000)
        XCTAssertEqual(shortFlacInspection.durationMs, 45_000)
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs: 45_000,
                totalBytes: 4_500_000,
                headerInspection: shortFlacInspection
            )
        )

        let shortMp345s = makeMp3XingFrame(tag: "Info", totalFrames: 1_723)
        let shortMp3Inspection = PlaybackRecoveryPolicy.inspectAudioHeader(shortMp345s, totalBytes: 720_000)
        XCTAssertEqual(shortMp3Inspection.durationMs, 45_008)
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs: 45_000,
                totalBytes: 720_000,
                headerInspection: shortMp3Inspection
            )
        )

        // Stray 0xFF 0xFB bytes inside non-MP3 data with no valid second frame must not trigger false MP3 sync
        var fakeSyncBytes = [UInt8](repeating: 0x00, count: 1_024)
        fakeSyncBytes[128] = 0xFF
        fakeSyncBytes[129] = 0xFB
        fakeSyncBytes[130] = 0x90
        fakeSyncBytes[131] = 0x00
        let fakeSyncInspection = PlaybackRecoveryPolicy.inspectAudioHeader(Data(fakeSyncBytes), totalBytes: 2_000_000)
        XCTAssertEqual(fakeSyncInspection.container, .unknown)
        XCTAssertNil(fakeSyncInspection.durationMs)
    }

    func testPrematureTruncatedEofPolicy() {
        XCTAssertEqual(PlaybackRecoveryPolicy.minDurationForTruncatedEofCheckMs, 60_000)
        XCTAssertEqual(PlaybackRecoveryPolicy.minRemainingForTruncatedEofMs, 20_000)
        XCTAssertEqual(PlaybackRecoveryPolicy.truncatedEofCompletionRatioThreshold, 0.85, accuracy: 0.0001)

        // True truncated mid-song EOF cases
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: 240_000,
                playerDurationMs: 240_000,
                endedPositionMs: 55_000,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: 240_000,
                playerDurationMs: 240_000,
                endedPositionMs: 0,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: 240_000,
                playerDurationMs: 240_000,
                endedPositionMs: -500,
                isLocalOrOfflineTrack: false
            )
        )

        // Exact 85% completion ratio boundary on 240s track: Int64(240_000 * 0.85) == 204_000
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: 240_000,
                playerDurationMs: 240_000,
                endedPositionMs: 203_999,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: 240_000,
                playerDurationMs: 240_000,
                endedPositionMs: 204_000,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: 240_000,
                playerDurationMs: 240_000,
                endedPositionMs: 220_000,
                isLocalOrOfflineTrack: false
            )
        )

        // Exact 20s remaining boundary on 100s track (85% = 85_000ms, remaining >= 20_000ms -> <= 80_000ms)
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: 100_000,
                playerDurationMs: 100_000,
                endedPositionMs: 80_000,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: 100_000,
                playerDurationMs: 100_000,
                endedPositionMs: 80_001,
                isLocalOrOfflineTrack: false
            )
        )

        // Single-sided known durations (player-only or expected-only)
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: 0,
                playerDurationMs: 240_000,
                endedPositionMs: 55_000,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: 240_000,
                playerDurationMs: 0,
                endedPositionMs: 55_000,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: 0,
                playerDurationMs: 0,
                endedPositionMs: 55_000,
                isLocalOrOfflineTrack: false
            )
        )

        // False-positive guards: VBR MP3 overestimate, shorter radio edit, short track (< 60s), local/offline
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: 230_000,
                playerDurationMs: 300_000,
                endedPositionMs: 228_000,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: 240_000,
                playerDurationMs: 195_000,
                endedPositionMs: 193_000,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: 59_999,
                playerDurationMs: 59_999,
                endedPositionMs: 10_000,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: 60_000,
                playerDurationMs: 60_000,
                endedPositionMs: 40_000,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: 240_000,
                playerDurationMs: 240_000,
                endedPositionMs: 55_000,
                isLocalOrOfflineTrack: true
            )
        )
    }

    func testAudioCacheManagerSelfHealsLegacyPreviewFilesOnDisk() async throws {
        func buildPaddedFlac(sampleRateHz: Int, totalSamples: Int64, totalLength: Int = 8_192) -> Data {
            let size = max(42, totalLength)
            var bytes = [UInt8](repeating: 0, count: size)
            bytes[0] = 0x66
            bytes[1] = 0x4C
            bytes[2] = 0x61
            bytes[3] = 0x43
            bytes[4] = 0x00
            bytes[5] = 0x00
            bytes[6] = 0x00
            bytes[7] = 0x22
            bytes[8] = 0x10
            bytes[9] = 0x00
            bytes[10] = 0x10
            bytes[11] = 0x00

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

        func buildPaddedMp3Info(totalFrames: UInt32, totalLength: Int = 8_192) -> Data {
            let size = max(417, totalLength)
            var bytes = [UInt8](repeating: 0, count: size)
            bytes[0] = 0xFF
            bytes[1] = 0xFB
            bytes[2] = 0x90
            bytes[3] = 0x00
            let xingOffset = 36
            bytes[xingOffset] = 0x49
            bytes[xingOffset + 1] = 0x6E
            bytes[xingOffset + 2] = 0x66
            bytes[xingOffset + 3] = 0x6F
            bytes[xingOffset + 7] = 0x01

            let fShift24: UInt32 = totalFrames >> 24
            let fByte0: UInt32 = fShift24 & 0xFF
            bytes[xingOffset + 8] = UInt8(fByte0)

            let fShift16: UInt32 = totalFrames >> 16
            let fByte1: UInt32 = fShift16 & 0xFF
            bytes[xingOffset + 9] = UInt8(fByte1)

            let fShift8: UInt32 = totalFrames >> 8
            let fByte2: UInt32 = fShift8 & 0xFF
            bytes[xingOffset + 10] = UInt8(fByte2)

            let fByte3: UInt32 = totalFrames & 0xFF
            bytes[xingOffset + 11] = UInt8(fByte3)

            return Data(bytes)
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LXPureCacheSelfHeal_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = AudioCacheManager(session: .shared, cacheDirectory: tempDir)
        let expectedFullMs: Int64 = 273_960

        // 1. Write 30s FLAC preview and full 274s FLAC to disk
        let previewFlacUrl = tempDir.appendingPathComponent("preview_key.flac")
        let fullFlacUrl = tempDir.appendingPathComponent("full_key.flac")
        let previewFlacData = buildPaddedFlac(sampleRateHz: 44_100, totalSamples: 1_323_000)
        let fullFlacData = buildPaddedFlac(sampleRateHz: 44_100, totalSamples: 12_081_636)
        try previewFlacData.write(to: previewFlacUrl)
        try fullFlacData.write(to: fullFlacUrl)

        XCTAssertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(
                at: previewFlacUrl,
                expectedDurationMs: expectedFullMs
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(
                at: fullFlacUrl,
                expectedDurationMs: expectedFullMs
            )
        )

        // 2. Lookup on polluted preview_key returns nil AND physically removes the file from disk
        let previewHit = await cache.cachedFileURLAsync(
            for: "preview_key",
            expectedDurationMs: expectedFullMs
        )
        XCTAssertNil(previewHit)
        XCTAssertFalse(FileManager.default.fileExists(atPath: previewFlacUrl.path))

        // 3. Lookup on healthy full_key returns valid URL and keeps file intact
        let fullHit = await cache.cachedFileURLAsync(
            for: "full_key",
            expectedDurationMs: expectedFullMs
        )
        XCTAssertEqual(fullHit?.lastPathComponent, "full_key.flac")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fullFlacUrl.path))

        // 4. Priority #0 MP3 30s preview + Priority #1 full FLAC -> purges key0 and returns index 1 (key1)
        let key0 = "priority0_preview_mp3"
        let key1 = "priority1_full_flac"
        let key0Url = tempDir.appendingPathComponent("\(key0).mp3")
        let key1Url = tempDir.appendingPathComponent("\(key1).flac")
        let mp3Preview30s = buildPaddedMp3Info(totalFrames: 1_150)
        try mp3Preview30s.write(to: key0Url)
        try fullFlacData.write(to: key1Url)

        let firstHit = await cache.firstCachedFileAsync(
            for: [key0, key1],
            expectedDurationMs: expectedFullMs
        )
        XCTAssertNotNil(firstHit)
        XCTAssertEqual(firstHit?.index, 1)
        XCTAssertEqual(firstHit?.url.lastPathComponent, "\(key1).flac")
        XCTAssertFalse(FileManager.default.fileExists(atPath: key0Url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: key1Url.path))

        // 5. Darwin directory, missing path, and empty file must safely return false (never misclassified or deleted)
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(
                at: tempDir,
                expectedDurationMs: expectedFullMs
            )
        )
        let missingUrl = tempDir.appendingPathComponent("missing_file.flac")
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(
                at: missingUrl,
                expectedDurationMs: expectedFullMs
            )
        )
        let emptyUrl = tempDir.appendingPathComponent("empty_file.flac")
        try Data().write(to: emptyUrl)
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(
                at: emptyUrl,
                expectedDurationMs: expectedFullMs
            )
        )
    }

    func testAudioCacheManagerCacheInBackgroundRejectsPreviewAndSavesFullFlac() async throws {
        func buildFlacPayload(sampleRateHz: Int, totalSamples: Int64, totalLength: Int = 8_192) -> Data {
            let size = max(42, totalLength)
            var bytes = [UInt8](repeating: 0, count: size)
            bytes[0] = 0x66
            bytes[1] = 0x4C
            bytes[2] = 0x61
            bytes[3] = 0x43
            bytes[4] = 0x00
            bytes[5] = 0x00
            bytes[6] = 0x00
            bytes[7] = 0x22
            bytes[8] = 0x10
            bytes[9] = 0x00
            bytes[10] = 0x10
            bytes[11] = 0x00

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

        let previewFlac = buildFlacPayload(sampleRateHz: 44_100, totalSamples: 1_323_000, totalLength: 12_288)
        let fullFlac = buildFlacPayload(sampleRateHz: 44_100, totalSamples: 12_081_636, totalLength: 16_384)
        let previewUrlStr = "https://mock.bgcache.test/preview-30s.flac"
        let fullUrlStr = "https://mock.bgcache.test/full-274s.flac"

        AudioCacheStubURLProtocol.configure(stubs: [
            previewUrlStr: (
                statusCode: 200,
                headers: [
                    "Content-Type": "audio/flac",
                    "Content-Length": "\(previewFlac.count)"
                ],
                body: previewFlac
            ),
            fullUrlStr: (
                statusCode: 200,
                headers: [
                    "Content-Type": "audio/flac",
                    "Content-Length": "\(fullFlac.count)"
                ],
                body: fullFlac
            )
        ])
        defer { AudioCacheStubURLProtocol.reset() }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [AudioCacheStubURLProtocol.self]
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 20
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LXPureBgCacheGuard_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = AudioCacheManager(session: session, cacheDirectory: tempDir)
        let expectedFullMs: Int64 = 273_960

        // 1. Background caching of a 30s FLAC preview must be discarded at write time
        cache.cacheInBackground(
            remoteUrlString: previewUrlStr,
            cacheKey: "bg_preview_key",
            quality: .flac,
            expectedDurationMs: expectedFullMs
        )
        let previewDeadline = Date().addingTimeInterval(15.0)
        while Date() < previewDeadline && !AudioCacheStubURLProtocol.didComplete(url: previewUrlStr) {
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
        XCTAssertTrue(AudioCacheStubURLProtocol.didComplete(url: previewUrlStr))
        try? await Task.sleep(nanoseconds: 250_000_000)

        let previewPath = tempDir.appendingPathComponent("bg_preview_key.flac")
        XCTAssertFalse(FileManager.default.fileExists(atPath: previewPath.path))
        let previewLookupWithoutDuration = await cache.cachedFileURLAsync(
            for: "bg_preview_key",
            expectedDurationMs: 0
        )
        XCTAssertNil(previewLookupWithoutDuration)

        // 2. Background caching of a healthy full 274s FLAC must persist cleanly
        cache.cacheInBackground(
            remoteUrlString: fullUrlStr,
            cacheKey: "bg_full_key",
            quality: .flac,
            expectedDurationMs: expectedFullMs
        )
        let fullPath = tempDir.appendingPathComponent("bg_full_key.flac")
        let fullDeadline = Date().addingTimeInterval(15.0)
        while Date() < fullDeadline && !FileManager.default.fileExists(atPath: fullPath.path) {
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: fullPath.path))
        let fullHit = await cache.cachedFileURLAsync(
            for: "bg_full_key",
            expectedDurationMs: expectedFullMs
        )
        XCTAssertEqual(fullHit?.lastPathComponent, "bg_full_key.flac")
    }

    func testPreviewAndTruncatedEofAdversarialFuzzingNoTraps() throws {
        // 1. Explicit Swift arithmetic overflow regression guards (Int64.max / Int64.min)
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs: Int64.max,
                totalBytes: 480_640
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isSuspectedPreviewByByteSize(
                expectedDurationMs: Int64.max,
                totalBytes: Int64.max
            )
        )

        var flac30sBytes = [UInt8](repeating: 0, count: 42)
        flac30sBytes[0] = 0x66
        flac30sBytes[1] = 0x4C
        flac30sBytes[2] = 0x61
        flac30sBytes[3] = 0x43
        flac30sBytes[4] = 0x00
        flac30sBytes[5] = 0x00
        flac30sBytes[6] = 0x00
        flac30sBytes[7] = 0x22
        flac30sBytes[18] = 0x0A
        flac30sBytes[19] = 0xC4
        flac30sBytes[20] = 0x42
        flac30sBytes[21] = 0xF0
        flac30sBytes[22] = 0x00
        flac30sBytes[23] = 0x14
        flac30sBytes[24] = 0x2F
        flac30sBytes[25] = 0xF8
        let flacHugeBytesInsp = PlaybackRecoveryPolicy.inspectAudioHeader(
            Data(flac30sBytes),
            totalBytes: Int64.max
        )
        XCTAssertEqual(flacHugeBytesInsp.container, .flac)
        XCTAssertEqual(flacHugeBytesInsp.durationMs, 30_000)
        XCTAssertNil(flacHugeBytesInsp.bitrateKbps)
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs: Int64.max,
                totalBytes: Int64.max,
                headerInspection: flacHugeBytesInsp
            )
        )

        // MP3 CBR with Int64.max totalBytes must not overflow (audioBytes * 8)
        let mp3FrameSize = (144 * 320 * 1_000) / 44_100
        var mp3CbrBytes = [UInt8](repeating: 0, count: mp3FrameSize * 2)
        mp3CbrBytes[0] = 0xFF
        mp3CbrBytes[1] = 0xFB
        mp3CbrBytes[2] = 0xE0
        mp3CbrBytes[3] = 0x00
        mp3CbrBytes[mp3FrameSize] = 0xFF
        mp3CbrBytes[mp3FrameSize + 1] = 0xFB
        mp3CbrBytes[mp3FrameSize + 2] = 0xE0
        mp3CbrBytes[mp3FrameSize + 3] = 0x00
        let mp3HugeBytesInsp = PlaybackRecoveryPolicy.inspectAudioHeader(
            Data(mp3CbrBytes),
            totalBytes: Int64.max
        )
        XCTAssertEqual(mp3HugeBytesInsp.container, .mp3)
        XCTAssertNil(mp3HugeBytesInsp.durationMs)
        XCTAssertEqual(mp3HugeBytesInsp.bitrateKbps, 320)

        // Corrupt FLAC with sampleRate == 0 must return .unknown matching Android
        var corruptZeroSrFlac = [UInt8](repeating: 0, count: 42)
        corruptZeroSrFlac[0] = 0x66
        corruptZeroSrFlac[1] = 0x4C
        corruptZeroSrFlac[2] = 0x61
        corruptZeroSrFlac[3] = 0x43
        corruptZeroSrFlac[4] = 0x00
        corruptZeroSrFlac[5] = 0x00
        corruptZeroSrFlac[6] = 0x00
        corruptZeroSrFlac[7] = 0x22
        let corruptFlacInsp = PlaybackRecoveryPolicy.inspectAudioHeader(
            Data(corruptZeroSrFlac),
            totalBytes: 5_000_000
        )
        XCTAssertEqual(corruptFlacInsp.container, .unknown)
        XCTAssertNil(corruptFlacInsp.durationMs)
        XCTAssertNil(corruptFlacInsp.bitrateKbps)
        XCTAssertNil(corruptFlacInsp.sampleRateHz)
        XCTAssertEqual(corruptFlacInsp.audioDataOffsetBytes, 0)

        // Extreme truncated EOF bounds must not overflow/trap
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: Int64.max,
                playerDurationMs: Int64.max,
                endedPositionMs: 0,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: Int64.max,
                playerDurationMs: Int64.max,
                endedPositionMs: Int64.max,
                isLocalOrOfflineTrack: false
            )
        )
        XCTAssertTrue(
            PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: 240_000,
                playerDurationMs: 240_000,
                endedPositionMs: Int64.min,
                isLocalOrOfflineTrack: false
            )
        )

        // 2. 500-case deterministic seeded PRNG adversarial fuzz loop
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LXPureFuzz_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var prngState: UInt64 = 0x5EED_CAFE_1234_5678
        func nextUInt64() -> UInt64 {
            let mul: UInt64 = prngState &* 6364136223846793005
            prngState = mul &+ 1442695040888963407
            return prngState
        }

        let candidateSizes: [Int64?] = [
            nil,
            0,
            -1,
            128,
            480_640,
            3_500_000,
            28_500_000,
            Int64.max / 8,
            Int64.max,
            Int64.min
        ]
        let candidateDurations: [Int64] = [
            Int64.min,
            -1_000,
            0,
            30_000,
            59_999,
            60_000,
            89_999,
            90_000,
            180_000,
            240_000,
            Int64.max
        ]

        for caseIdx in 0..<500 {
            let lenMod = Int(nextUInt64() % 257)
            var buf = [UInt8](repeating: 0, count: lenMod)
            for idx in 0..<lenMod {
                let raw = nextUInt64()
                let shifted: UInt64 = raw >> 24
                let masked: UInt64 = shifted & 0xFF
                buf[idx] = UInt8(masked)
            }

            // Inject structured adversarial headers on periodic iterations to hit parser branches deeply
            let mode = caseIdx % 5
            if mode == 0 && buf.count >= 42 {
                buf[0] = 0x66; buf[1] = 0x4C; buf[2] = 0x61; buf[3] = 0x43
                buf[4] = 0x00; buf[5] = 0x00; buf[6] = 0x00; buf[7] = 0x22
            } else if mode == 1 && buf.count >= 10 {
                buf[0] = 0x49; buf[1] = 0x44; buf[2] = 0x33
                buf[3] = 0x03; buf[4] = 0x00
                let b6: UInt8 = buf[6] & 0x7F
                let b7: UInt8 = buf[7] & 0x7F
                let b8: UInt8 = buf[8] & 0x7F
                let b9: UInt8 = buf[9] & 0x7F
                buf[6] = b6; buf[7] = b7; buf[8] = b8; buf[9] = b9
            } else if mode == 2 && buf.count >= 52 {
                buf[0] = 0xFF; buf[1] = 0xFB; buf[2] = 0x90; buf[3] = 0x00
                buf[36] = 0x58; buf[37] = 0x69; buf[38] = 0x6E; buf[39] = 0x67
                buf[43] = 0x01
            } else if mode == 3 && buf.count >= 56 {
                buf[0] = 0xFF; buf[1] = 0xFB; buf[2] = 0x90; buf[3] = 0x00
                buf[36] = 0x56; buf[37] = 0x42; buf[38] = 0x52; buf[39] = 0x49
            }

            let data = Data(buf)
            let totalBytes = candidateSizes[Int(nextUInt64() % UInt64(candidateSizes.count))]
            let expDur = candidateDurations[Int(nextUInt64() % UInt64(candidateDurations.count))]
            let playerDur = candidateDurations[Int(nextUInt64() % UInt64(candidateDurations.count))]
            let endedPos = candidateDurations[Int(nextUInt64() % UInt64(candidateDurations.count))]

            let inspection = PlaybackRecoveryPolicy.inspectAudioHeader(data, totalBytes: totalBytes)
            XCTAssertGreaterThanOrEqual(inspection.audioDataOffsetBytes, 0)
            if let dur = inspection.durationMs {
                XCTAssertGreaterThanOrEqual(dur, 0)
            }
            if let sr = inspection.sampleRateHz {
                XCTAssertGreaterThan(sr, 0)
            }
            if let br = inspection.bitrateKbps {
                XCTAssertGreaterThan(br, 0)
            }

            let previewDecision = PlaybackRecoveryPolicy.isSuspectedPreviewProbeResult(
                expectedDurationMs: expDur,
                totalBytes: totalBytes,
                headerInspection: inspection
            )
            if expDur < PlaybackRecoveryPolicy.minExpectedDurationForPreviewCheckMs {
                XCTAssertFalse(previewDecision)
            }

            XCTAssertFalse(
                PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                    expectedDurationMs: expDur,
                    playerDurationMs: playerDur,
                    endedPositionMs: endedPos,
                    isLocalOrOfflineTrack: true
                )
            )
            let truncatedDecision = PlaybackRecoveryPolicy.isPrematureTruncatedEof(
                expectedDurationMs: expDur,
                playerDurationMs: playerDur,
                endedPositionMs: endedPos,
                isLocalOrOfflineTrack: false
            )
            if expDur <= 0 && playerDur <= 0 {
                XCTAssertFalse(truncatedDecision)
            }
            if expDur > 0 && playerDur > 0 {
                let refDur = min(expDur, playerDur)
                if refDur < PlaybackRecoveryPolicy.minDurationForTruncatedEofCheckMs {
                    XCTAssertFalse(truncatedDecision)
                }
                if endedPos >= refDur {
                    XCTAssertFalse(truncatedDecision)
                }
            }

            if caseIdx % 25 == 0 {
                let fuzzFile = tempDir.appendingPathComponent("fuzz_\(caseIdx).bin")
                try data.write(to: fuzzFile)
                let localRes = PlaybackRecoveryPolicy.isSuspectedPreviewLocalFile(
                    at: fuzzFile,
                    expectedDurationMs: expDur
                )
                if data.isEmpty || expDur < PlaybackRecoveryPolicy.minExpectedDurationForPreviewCheckMs {
                    XCTAssertFalse(localRes)
                }
            }
        }
    }

    func testKuwoLyricJsonParsingHandlesDirtyJsonAndSequentialLineIndices() {
        let provider = KuwoProvider(session: .shared)

        // 1. lrclist with unsorted timestamps, HTML entities, null entries, non-finite/huge/invalid time
        let dirtyLrclistJson = """
        {
          "code": 200,
          "data": {
            "lrclist": [
              null,
              { "time": "not_a_number", "lineLyric": "invalid" },
              { "time": "Infinity", "lineLyric": "inf should skip" },
              { "time": "1e308", "lineLyric": "overflow inf skip" },
              { "time": "1e20", "lineLyric": "Huge Clamped" },
              { "time": "5.25", "lineLyric": "Second &amp; Line" },
              { "time": "1.50", "lineLyric": "First &lt;Line&gt;" },
              { "time": "-2.0", "lineLyric": "Intro" },
              { "time": "8.0", "lineLyric": "   " }
            ]
          }
        }
        """
        let parsedList = provider.parseKuwoLyricJson(dirtyLrclistJson)
        XCTAssertEqual(parsedList.lines.count, 4)
        XCTAssertEqual(parsedList.lines.map(\.timeMs), [0, 1500, 5250, Int64(Double(Int64.max / 2))])
        XCTAssertEqual(parsedList.lines.map(\.text), ["Intro", "First <Line>", "Second & Line", "Huge Clamped"])
        XCTAssertEqual(parsedList.lines.map(\.lineIndex), [0, 1, 2, 3])
        XCTAssertEqual(Set(parsedList.lines.map(\.id)).count, 4)

        // 2. Fallback to data.lrc when data.lrclist is null or empty
        let lrcFallbackJson = """
        {
          "data": {
            "lrclist": [],
            "lrc": "[00:02.00]Fallback Line 1\\n[00:06.50]Fallback Line 2"
          }
        }
        """
        let parsedLrc = provider.parseKuwoLyricJson(lrcFallbackJson)
        XCTAssertEqual(parsedLrc.lines.count, 2)
        XCTAssertEqual(parsedLrc.lines[0].text, "Fallback Line 1")
        XCTAssertEqual(parsedLrc.lines[1].text, "Fallback Line 2")

        // 3. Invalid JSON or data: null safely returns empty
        XCTAssertTrue(provider.parseKuwoLyricJson("not json").isEmpty)
        XCTAssertTrue(provider.parseKuwoLyricJson(#"{"data":null}"#).isEmpty)
    }

    func testNetEaseLyricResponseParsingHandlesCodeAndYrcFallback() {
        let provider = NetEaseProvider(session: .shared)

        // 1. Non-200 code returns empty safely
        XCTAssertTrue(provider.parseLyricResponse(#"{"code":-1,"lrc":{"lyric":"[00:01.00]Ignored"}}"#).isEmpty)
        XCTAssertTrue(provider.parseLyricResponse(#"{"code":404}"#).isEmpty)
        XCTAssertTrue(provider.parseLyricResponse("not json").isEmpty)
        XCTAssertTrue(provider.parseLyricResponse(nil).isEmpty)

        // 2. code == 200 with YRC + translation
        let yrcJson = """
        {
          "code": 200,
          "yrc": { "lyric": "[1200,2000](1200,500,0)Hello (1700,500,0)World" },
          "ytlrc": { "lyric": "[00:01.20]你好世界" },
          "lrc": { "lyric": "[00:01.20]Fallback LRC" }
        }
        """
        let yrcParsed = provider.parseLyricResponse(yrcJson)
        XCTAssertEqual(yrcParsed.lines.count, 1)
        XCTAssertEqual(yrcParsed.lines[0].text, "Hello World")
        XCTAssertEqual(yrcParsed.lines[0].translation, "你好世界")

        // 3. Missing code field with LRC + tlyric still parses cleanly
        let lrcOnlyJson = """
        {
          "lrc": { "lyric": "[00:03.00]Line One" },
          "tlyric": { "lyric": "[00:03.00]第一行" }
        }
        """
        let lrcParsed = provider.parseLyricResponse(lrcOnlyJson)
        XCTAssertEqual(lrcParsed.lines.count, 1)
        XCTAssertEqual(lrcParsed.lines[0].text, "Line One")
        XCTAssertEqual(lrcParsed.lines[0].translation, "第一行")
    }

    @MainActor
    func testAppSettingsDisableAutoPlayOnLaunchDefaultAndPersistenceRoundTrip() throws {
        XCTAssertTrue(AppSettings().disableAutoPlayOnLaunch)

        let suiteName = "com.lxpure.settings.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Expected isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Legacy payload missing `disableAutoPlayOnLaunch` must decode to `true`
        let legacyJson = #"{"preferredQuality":"320k","autoFallbackSource":false,"themeMode":"light","fluidAmbientBackground":false,"showTranslationLyrics":false,"wifiOnlyHighQuality":false}"#
        defaults.set(Data(legacyJson.utf8), forKey: "com.lxpure.settings.v1")

        let legacyLoaded = SettingsStore(defaults: defaults)
        XCTAssertTrue(legacyLoaded.settings.disableAutoPlayOnLaunch)
        XCTAssertEqual(legacyLoaded.settings.preferredQuality, .q320k)
        XCTAssertFalse(legacyLoaded.settings.autoFallbackSource)
        XCTAssertFalse(legacyLoaded.settings.wifiOnlyHighQuality)

        // Round-trip false -> true persistence
        legacyLoaded.update { $0.disableAutoPlayOnLaunch = false }
        let reloadedFalse = SettingsStore(defaults: defaults)
        XCTAssertFalse(reloadedFalse.settings.disableAutoPlayOnLaunch)

        reloadedFalse.update { $0.disableAutoPlayOnLaunch = true }
        let reloadedTrue = SettingsStore(defaults: defaults)
        XCTAssertTrue(reloadedTrue.settings.disableAutoPlayOnLaunch)
    }

    func testWeakNetworkTimeoutClassifierAndPolicyParity() {
        // 1. Exact weak-network timeout & cooldown contract parity with Android
        XCTAssertEqual(UserApiManager.scriptUrlTimeoutSec, 6.5, accuracy: 0.001)
        XCTAssertEqual(UserApiManager.phaseBScriptUrlTimeoutSec, 8.0, accuracy: 0.001)
        XCTAssertEqual(UserApiManager.streamProbeTimeoutSec, 3.8, accuracy: 0.001)
        XCTAssertEqual(UserApiManager.resolveTotalBudgetSec, 22.0, accuracy: 0.001)
        XCTAssertEqual(UserApiManager.cooldownDurationSec, 45.0, accuracy: 0.001)
        XCTAssertEqual(UserApiManager.timeoutCooldownDurationSec, 15.0, accuracy: 0.001)
        XCTAssertEqual(UserApiManager.initialReadyGraceSec, 0.6, accuracy: 0.001)

        // 2. Transient timeout vs hard transport/runtime failure vs per-track miss classification
        XCTAssertTrue(UserApiManager.isTransientTimeoutFailure("请求超时，请检查网络连接"))
        XCTAssertTrue(UserApiManager.isTransientTimeoutFailure("Request Timeout"))
        XCTAssertTrue(UserApiManager.isTransientTimeoutFailure("The request timed out."))
        XCTAssertTrue(UserApiManager.isTransportOrRuntimeFailure("请求超时，请检查网络连接"))

        XCTAssertFalse(UserApiManager.isTransientTimeoutFailure("无法连接音源服务器，请检查网络"))
        XCTAssertTrue(UserApiManager.isTransportOrRuntimeFailure("无法连接音源服务器，请检查网络"))
        XCTAssertFalse(UserApiManager.isTransientTimeoutFailure("音源服务器连接失败"))
        XCTAssertTrue(UserApiManager.isTransportOrRuntimeFailure("音源服务器连接失败"))
        XCTAssertFalse(UserApiManager.isTransientTimeoutFailure("安全连接校验失败"))
        XCTAssertTrue(UserApiManager.isTransportOrRuntimeFailure("安全连接校验失败"))
        XCTAssertEqual(LxJsRuntime.formatFriendlyError("Chain validation failed"), "安全连接校验失败")
        XCTAssertEqual(LxJsRuntime.formatFriendlyError("SSL certificate verify failed"), "安全连接校验失败")
        XCTAssertTrue(UserApiManager.isTransportOrRuntimeFailure("Chain validation failed"))
        XCTAssertTrue(UserApiManager.isTransportOrRuntimeFailure("SSL certificate error"))
        XCTAssertTrue(UserApiManager.isTransportOrRuntimeFailure("获取服务器令牌失败"))
        XCTAssertFalse(UserApiManager.isTransientTimeoutFailure("获取服务器令牌失败"))
        XCTAssertTrue(UserApiManager.isDeterministicTrackMiss("所有音质尝试均失败"))
        XCTAssertFalse(UserApiManager.isTransientTimeoutFailure("音源脚本运行异常"))
        XCTAssertTrue(UserApiManager.isTransportOrRuntimeFailure("音源脚本运行异常"))
        XCTAssertFalse(UserApiManager.isTransientTimeoutFailure("音源已卸载"))
        XCTAssertTrue(UserApiManager.isTransportOrRuntimeFailure("音源已卸载"))

        XCTAssertFalse(UserApiManager.isTransientTimeoutFailure("该歌曲暂无版权"))
        XCTAssertFalse(UserApiManager.isTransportOrRuntimeFailure("该歌曲暂无版权"))
        XCTAssertFalse(UserApiManager.isTransientTimeoutFailure("HTTP 403 Forbidden"))
        XCTAssertFalse(UserApiManager.isTransientTimeoutFailure(nil))
        XCTAssertFalse(UserApiManager.isTransientTimeoutFailure(""))

        // 3. LxRuntimeError.weakNetworkTimeout distinction
        let weakErr = LxRuntimeError.weakNetworkTimeout("网络信号较弱，解析《晴天》超时，点击播放重试")
        XCTAssertTrue(weakErr.isWeakNetworkTimeout)
        XCTAssertEqual(weakErr.errorDescription, "网络信号较弱，解析《晴天》超时，点击播放重试")
        let normalErr = LxRuntimeError.message("所有音源与平台均无法获取《晴天》的可用音频流")
        XCTAssertFalse(normalErr.isWeakNetworkTimeout)
        XCTAssertEqual(normalErr.errorDescription, "所有音源与平台均无法获取《晴天》的可用音频流")

        // 4. PlaybackRecoveryPolicy.shouldAutoSkipOnFailure suppresses false skip on weak-network timeout
        XCTAssertTrue(
            PlaybackRecoveryPolicy.shouldAutoSkipOnFailure(
                isLocalTrack: false,
                allowAutoSkip: true,
                isSourceLocked: false,
                unsupportedWithoutFallback: false,
                isNetworkConnected: true,
                isTransientNetworkFailure: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldAutoSkipOnFailure(
                isLocalTrack: false,
                allowAutoSkip: true,
                isSourceLocked: false,
                unsupportedWithoutFallback: false,
                isNetworkConnected: true,
                isTransientNetworkFailure: true
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldAutoSkipOnFailure(
                isLocalTrack: false,
                allowAutoSkip: true,
                isSourceLocked: false,
                unsupportedWithoutFallback: false,
                isNetworkConnected: false,
                isTransientNetworkFailure: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldAutoSkipOnFailure(
                isLocalTrack: true,
                allowAutoSkip: true,
                isSourceLocked: false,
                unsupportedWithoutFallback: false,
                isNetworkConnected: true,
                isTransientNetworkFailure: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldAutoSkipOnFailure(
                isLocalTrack: false,
                allowAutoSkip: true,
                isSourceLocked: true,
                unsupportedWithoutFallback: false,
                isNetworkConnected: true,
                isTransientNetworkFailure: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldAutoSkipOnFailure(
                isLocalTrack: false,
                allowAutoSkip: true,
                isSourceLocked: false,
                unsupportedWithoutFallback: true,
                isNetworkConnected: true,
                isTransientNetworkFailure: false
            )
        )
        XCTAssertFalse(
            PlaybackRecoveryPolicy.shouldAutoSkipOnFailure(
                isLocalTrack: false,
                allowAutoSkip: false,
                isSourceLocked: false,
                unsupportedWithoutFallback: false,
                isNetworkConnected: true,
                isTransientNetworkFailure: false
            )
        )
    }
}

private final class SendableBoolLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Bool] = []

    func append(_ value: Bool) {
        lock.lock()
        items.append(value)
        lock.unlock()
    }

    var values: [Bool] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}

private final class FinalUrlStubURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              let resp = HTTPURLResponse(
                  url: url,
                  statusCode: 200,
                  httpVersion: "HTTP/1.1",
                  headerFields: ["Content-Type": "application/json"]
              ) else {
            return
        }
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"ok":true}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class AudioCacheStubURLProtocol: URLProtocol {
    private struct StubResponse: Sendable {
        let statusCode: Int
        let headers: [String: String]
        let body: Data
    }

    private static let lock = NSLock()
    private static var stubs: [String: StubResponse] = [:]
    private static var completedUrls = Set<String>()

    private let instanceLock = NSLock()
    private var cancelled = false
    private var scheduledWork: DispatchWorkItem?

    static func configure(stubs map: [String: (statusCode: Int, headers: [String: String], body: Data)]) {
        lock.lock()
        stubs = map.mapValues { StubResponse(statusCode: $0.statusCode, headers: $0.headers, body: $0.body) }
        completedUrls.removeAll()
        lock.unlock()
    }

    static func reset() {
        lock.lock()
        stubs.removeAll()
        completedUrls.removeAll()
        lock.unlock()
    }

    static func didComplete(url: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return completedUrls.contains(url)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let key = url.absoluteString
        Self.lock.lock()
        let stub = Self.stubs[key]
        Self.lock.unlock()

        let statusCode = stub?.statusCode ?? 404
        let headers = stub?.headers ?? [:]
        let body = stub?.body ?? Data()

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.instanceLock.lock()
            let isCancelled = self.cancelled
            self.scheduledWork = nil
            self.instanceLock.unlock()
            guard !isCancelled else { return }

            guard let resp = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            ) else {
                self.client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            self.client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            if !body.isEmpty {
                self.client?.urlProtocol(self, didLoad: body)
            }
            self.client?.urlProtocolDidFinishLoading(self)
            Self.lock.lock()
            Self.completedUrls.insert(key)
            Self.lock.unlock()
        }

        instanceLock.lock()
        if cancelled {
            instanceLock.unlock()
            return
        }
        scheduledWork = work
        instanceLock.unlock()

        DispatchQueue.global(qos: .userInitiated).async(execute: work)
    }

    override func stopLoading() {
        instanceLock.lock()
        cancelled = true
        let work = scheduledWork
        scheduledWork = nil
        instanceLock.unlock()
        work?.cancel()
    }
}
