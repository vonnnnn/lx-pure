# LX Pure 核心金链路回归清单（Golden Path Regression Checklist）

> **目的**：LX Pure 是轻量极简的双端原生音乐播放器，底层播放状态机、自定义源 JS 沙箱、缓存与双端 UI 紧密联动。本清单用于确保**每次新增功能或修复 Bug 时，绝不破坏既有核心功能**。
>
> 每次改动先看「一、模块改动 → 必测回归映射表」，再逐项核对命中的「二、核心金链路（G1–G10）」与「三、破坏性冒烟用例（A1–A5）」。

---

## 一、模块改动 → 必测回归映射表（Impact Matrix）

| 本次改动触及的目录 / 核心文件 | 必须回归的金链路 | 必跑破坏性用例 |
| :--- | :--- | :--- |
| **播放引擎与服务**<br>`core/player/PlayerController.*`、`PlaybackService.kt`、`QueueNavigator.*`、`PlaybackRecoveryPolicy.*`、`MediaCacheManager.kt` / `AudioCacheManager.swift` | **G1、G2、G3、G4、G5、G9、G10** | **A1、A2、A3** |
| **自定义源与 JS 沙箱**<br>`core/userapi/*`、`user-api-preload.js`、`SourceManager*` | **G3、G4、G5、G10** | **A2、A3、A4** |
| **音乐平台聚合与解析**<br>`core/musicsdk/*`、`domain/model/ArtistParser.*`、`Models.*` | **G6、G7、G10** | **A4** |
| **歌单、收藏、持久化与本地音乐**<br>`data/local/*`、`data/repository/*`、`ios/.../Data/*`、`core/localmedia/*`、`core/download/*` | **G5、G7、G8、G10** | **A5** |
| **播放器与全局 UI**<br>`ui/player/*`、`ui/components/CommonComponents.*`、`MainActivity.kt`、`RootView.swift`、`ui/search/*` | **G1、G2、G6、G9、G10** | **A1** |
| **版本、构建与 CI 配置**<br>`app/build.gradle.kts`、`ios/project.yml`、`.github/workflows/*` | **G10** | — |

---

## 二、10 项核心金链路回归清单（Golden Path）

### G1. 播放 / 暂停 / 进度全端状态同步
- [ ] 全屏播放页、底部迷你播放条（FloatingMiniPlayer）、系统通知栏 / 锁屏控制中心 / 耳机线控四处状态完全一致，无“图标显示暂停但实际在播”或反向不同步。
- [ ] 拖动进度条（Seek）后进度准确跳变、歌词同步定位，不回弹到旧位置。
- [ ] 切歌、暂停、再播放切换干脆，无双击失灵或状态滞后。

### G2. 4 种播放模式与队列导航
- [ ] 顺序播放（`SEQUENTIAL`）：列表自然播完最后一首严格停止（`StopAtEnd`，不错误循环）；队列曲目数 > 1 时，手动点上一曲/下一曲采用循环链表语义（首曲上一曲→末曲，末曲下一曲→首曲），按钮不再置灰。
- [ ] 列表循环（`LIST_LOOP`）：末尾下一曲回到首曲，首曲上一曲回到末曲。
- [ ] 随机播放（`SHUFFLE`）：下一曲无短周期重复；上一曲优先沿播放历史栈准确回退，到达起点或冷启动重启后自动前插无重复随机轮次（绝不灰掉、不撞墙、不相邻重复），且后续下一曲可精确返回原曲目。
- [ ] 单曲循环（`SINGLE_LOOP`）：自动播完重播当前曲目；手动点上一曲/下一曲仍可循环切歌。
- [ ] 任意播放进度点击上一曲直接切至上一曲（不再受 5 秒重播阈值限制；仅在单曲队列 `queueSize == 1` 时提示重播），预加载目标与实际下一曲一致。

### G3. 自定义源导入、热切换与沙箱隔离
- [ ] 导入合法 `.js` 自定义源（含 CRLF/LF 不同换行符、标准与 `/*!` 头注释）能正确解析元信息与版本徽章。
- [ ] 播放中途或列表页切换自定义源后：旧源在途请求被取消，**不会复用旧源错误缓存**，新源可立即正常解析起播。
- [ ] 禁用/删除当前自定义源后状态优雅降级，不崩溃、不残留死循环请求。

### G4. 音源失效 / 断网 / 卡顿快速失败与恢复
- [ ] 遇到确定性 HTTP 4xx（401/403/404/410/416 等）或音频解析异常时快速失败，不长时间转圈卡死。
- [ ] 音质降级链严格向下（`FLAC24 → FLAC → 320K → 128K`），不出现向上回跳或无限重试。
- [ ] 断网或弱网超时后有清晰错误提示，网络恢复后点击播放可正常恢复。

### G5. 后台保活与冷重启状态恢复
- [ ] 播放中切到后台、息屏锁屏持续播放不中断，系统媒体控制键可正常切歌/暂停。
- [ ] 杀掉 App 进程后重新冷启动：恢复上次播放队列、当前曲目、播放进度与播放模式，且不会破坏旧版持久化数据兼容性。

### G6. 搜索与歌手点击直搜
- [ ] 关键词搜索、聚合结果展示、点击结果起播正常。
- [ ] 全屏播放页点击单歌手直接跳搜索；多歌手（含 `/`、`、`、`feat.` 等分隔格式）弹出选择器且单行溢出排版不乱。
- [ ] 上游返回脏 JSON（字段为 `null`、数组含 `null`、缺失封面/专辑对象）时不崩溃。

### G7. 歌单、收藏与大曲目量体验
- [ ] 自建/外部歌单增删改、无自建 10 个限制且具备系统级防爆保护（总歌单上限 200 个、单歌单曲目上限 5,000 首）、从播放页与歌曲菜单添加到歌单正常。
- [ ] 歌单新增曲目默认置顶，快速定位/直达底部滚动条流畅，不卡顿。
- [ ] 多歌单/大曲目量反复进出不出现明显内存暴涨或重复反序列化卡顿。

### G8. 本地音乐扫描与下载播放
- [ ] 本地音频扫描结果准确入库，离线断网下本地音乐与已下载曲目可正常起播、切歌、读时长/歌手信息。

### G9. 极简 UI 交互与防误触
- [ ] 全屏播放页完全拦截点击与滑动手势，**不穿透触发底层页面元素**。
- [ ] 迷你播放条左右滑动切歌无抖动误触，播放/暂停与上一曲/下一曲点击热区清晰（≥ 44dp/pt）。
- [ ] 弹窗、Toast 与空态样式统一，暗色/流光背景文字对比度清晰。

### G10. 双端一致性与工程纯净红线
- [ ] Android 与 iOS 对应功能行为、默认值、版本号一致（`app/build.gradle.kts` ↔ `ios/project.yml`；双端 `user-api-preload.js` 同步）。
- [ ] 自动化测试全绿：
  - Android：`.\gradlew.bat testDebugUnitTest --no-daemon --max-workers=2`
  - iOS：`ios/LXPureTests/` 同步覆盖并在 macOS CI 跑通 `xcodebuild test`
- [ ] 开源纯净红线：`main` 分支零第三方音源脚本/预设/链接、零签名密钥与本机绝对路径。

---

## 三、破坏性 / 对抗性冒烟用例（Adversarial Smoke Tests）

每次改动核心模块时，QA 至少执行命中的对抗场景：

- **A1. 狂点切歌竞态**：1 秒内连续快速点击「下一曲 / 上一曲 / 播放暂停」5 次以上，最终播放的音轨、UI 标题封面与通知栏状态必须完全一致，无双声道叠音。
- **A2. 播一半热切源**：歌曲播放 10 秒左右立即去源管理页切换另一个自定义源再切歌，确认不卡死、不误播旧缓存、无后台旧请求报错弹窗。
- **A3. 断网起播与恢复**：开启飞行模式点击未缓存歌曲，确认快速失败不假死；关闭飞行模式后重试可立即播放。
- **A4. 畸形输入压力**：导入含 CRLF 换行 / 缺失头字段 / 语法错误的 `.js` 脚本，以及模拟缺失字段与 `null` 元素的平台 JSON，App 均应安全拦截提示而不崩溃。
- **A5. 大歌单反复切换与冷启**：在包含数百首曲目的歌单中反复添加、置顶、滚动、切歌并冷重启，检查启动耗时与队列恢复准确性。

---

## 四、历史回归防复发档案（Regression Guard Log）

> 规则：每修复一次真实回归 Bug，必须补充永久自动化单测并登记于此，禁止同一个坑踩第二次。

| 版本 / 提交 | 曾发生的回归现象 | 根因摘要 | 永久防复发单测 |
| :--- | :--- | :--- | :--- |
| `v1.1.1` (`5f0b88a`) | 全屏播放页点击穿透到底层；冷启丢失队列与进度 | 浮层未消费底层点击；会话状态未完整落盘恢复 | `PlaybackSessionStore` 恢复逻辑 + UI 防穿透（G5 / G9） |
| `v1.1.4` (`fb036db`, `8087b22`) | 多歌单大曲目量内存升高与重复反序列化；双端并发与空字段异常 | 列表频繁全量反序列化；平台返回 `null` 字段与 Swift 并发隔离不足 | `CoreProtocolTest.kt` / `CoreProtocolTests.swift` |
| `v1.1.5` → `v1.1.6` (`dcbda61`) | 加迷你条切歌与 4 模式后，导致播放/暂停不同步、卡顿久等、切源异常 | Kotlin `by delegate` 吞掉 Media3 `Player.Listener` Java 默认方法；ExoPlayer 默认重试过长；切源未隔离缓存修订与取消旧请求 | `PlaybackServiceListenerDelegationTest.kt`、`PlaybackAndSourceSwitchingTest.kt`、`CoreProtocolTests.swift` |
| `v1.1.7` | R2：任意进度点击上一曲仍受 5s 重播阈值限制；R3：全音源不可播时未统一提示并覆盖全模式自动跳下一曲/末尾停播；R4：单源顺序试错与超时残留导致起播偏慢 | `seekToPreviousOrReplay` 保留 5s 重播分支；全源失败与 4 模式（含 `SINGLE_LOOP`）自动跳切边界未闭环；主链路未启用多源并发竞速、请求级子 HTTP/定时器取消及连接池/缓冲/预读缓存启动优化 | `QueueNavigationTest.kt`、`PlaybackNavigationAdversarialTest.kt`、`MultiSourceRacingAndAutoSkipTest.kt`、`CoreProtocolTests.swift`、`PlayerAndRacingTests.swift` |
| `v1.1.8` | R1：发现页网易云音乐榜单/歌单无法打开（`获取网易云歌单失败，请检查网络连接`）；R2：发现页切到 QQ/酷我音乐后点进相关歌单再返回，重置回网易云音乐且已加载列表丢失 | R1：`NetEaseProvider.getPlaylistDetail` 独占使用上游已返回 HTTP 502 的 `/api/linux/forward`，且 `fetchSongsByIds` 缺少 `eapi/v3/song/detail` 降级；R2：平台选择与歌单缓存未提升至根导航状态（`LxPureRoot` / `RootView`），离屏/重建后重置为默认 `wy` 并清空已加载歌单 | `DiscoverAndNetEaseRegressionTest.kt`、`PlayerAndRacingTests.swift` |
| `v1.1.9` | R1：自定义音源管理页冗长说明影响观感且三入口尺寸不一致；R2：发现栏新增汽水音乐需隔离于搜索页并保证不支持源的优雅兜底 | R1：入口卡片未统一等宽等高布局约束；R2：新增 `MusicSource.SODA`（`soda`）仅暴露于发现栏（`DISCOVER_SUPPORTED_SOURCES` / `DiscoverState.supportedSources`），双端 `QishuiProvider` + `user-api-preload.js` 对齐并在关闭跨平台兜底时快速提示停播 | `QishuiDiscoverAndFallbackTest.kt`、`DiscoverAndNetEaseRegressionTest.kt`、`CoreProtocolTests.swift`、`PlayerAndRacingTests.swift` |
| `v1.1.10` | 冷启动重进后随机模式（及顺序模式首曲）上一首按钮置灰且无法切歌，仅提示回到起点重播 | `QueueNavigator.canSkipPrevious` 在 `SHUFFLE` 仅判断 `shuffleCursor > 0`（冷启重置为 0）、`SEQUENTIAL` 在 `index == 0` 返回 `false`，且未提供双向循环导航；升级为 O(1) 取模循环导航 + 双向有界 Floyd/Fisher-Yates 随机洗牌牌堆，同时保持顺序播放自然播完末曲严格停播 | `QueueNavigationTest.kt`、`PlaybackNavigationAdversarialTest.kt`、`MultiSourceRacingAndAutoSkipTest.kt`、`CoreProtocolTests.swift`、`PlayerAndRacingTests.swift` |
| `v1.1.11` | 弱网/切网静默缓冲卡死、恢复网络后需手动点播；Android 后台切歌/恢复瞬时掉前台服务（FGS）导致息屏断播；蓝牙耳机/车机媒体恢复键无响应（`mediaButtonReceiver=null` / `UnsupportedOperationException`） | 原缓冲窗口偏小（Android 15–30s / iOS 8s）且 Android 缺少缓冲卡死看门狗与 2 分钟断网自动续播（含耳机/蓝牙断开防外放解防、无可用源/不支持平台隔离与离线进度拖动同步）；`MediaController.play()` 异步 IPC 窗口内提前释放过渡 FGS 保护；缺少 `MediaButtonReceiver` 注册与真实 `onPlaybackResumption` 实现 | `PlaybackResilienceHardeningTest.kt`、`PlaybackServiceListenerDelegationTest.kt`、`PlaybackNavigationAdversarialTest.kt`、`CoreProtocolTests.swift`、`PlayerAndRacingTests.swift` |
| `v1.1.13` | 优先级靠前音源对 VIP 曲目返回 30s/60s 试听片段（含 3.5 MB 30s FLAC、1.2 MB 320k CBR、大封面 ID3v2 MP3 或 `Content-Range: /*` 未知总长流）时，探测仅校验 HTTP 200/206 与 MIME 导致试听片段赢得多源竞速并唱完 30s 直接跳下一首 | 缺少双层试听/截断音频防御与二进制音频头精检：Layer 1 探测升级为 `Range: bytes=0-4095` 有界 4 KB 头部精检，支持 `fLaC + STREAMINFO`、`ID3v2`（含超大封面偏移扣除）与 MPEG 1/2/2.5 `Xing`/`Info`/`VBRI`/CBR 及防假同步校验，结合 `206 Content-Range` 总字节数 / `200 Content-Length` 码率下限（≥90s 曲目且低于 `5,500 B/s` 拦截，`206` 严禁回退 `Content-Length`）在竞速阶段直接淘汰试听流；Layer 2 播放态兜底在解码时长就绪时拦截短试听/截断流（≥90s 预期、≤75s 实测且 <55% 预期，豁免本地与离线下载，保留流缓存淘汰自愈并排除故障源自动换源重试） | `PlaybackResilienceHardeningTest.kt`、`CoreProtocolTests.swift`、`PlayerAndRacingTests.swift` |
| `v1.1.14` | R1：远端音频流播到中途被 CDN 静默断流（无 IO 报错直接触发 `STATE_ENDED` / `AVPlayerItemDidPlayToEndTime` 或 `SINGLE_LOOP` 提前回卷）时误判为正常播完直接跳下一首/死循环重播；R2：离线下载与历史磁盘缓存缺乏试听拦截与自愈，旧版或绕过 Layer 1 探测的 30s 试听片段会被长期持久化反复播放；R3：超大异常 `Content-Length` / `expectedDurationMs` 触发 64 位整数乘法溢出（iOS 崩溃 / Android 符号回绕） | 补齐双端三大闭环防护：① `isPrematureTruncatedEof`（`min(expected, player) ≥ 60s`、剩余 `≥ 20s` 且进度 `< 85%`）在正常与 `SINGLE_LOOP` 模式下拦截静默截断 EOF，淘汰损坏缓存并带原进度切备用源续播，重试耗尽统一走 R3 停播/跳切防死循环；② 缓存与下载全链路自愈（`MediaCacheManager.evictIfSuspectedPreview` 仅依权威 `ContentMetadata` 总长防误杀半缓冲曲目、`AudioCacheManager` 读写双检、`DownloadManager` 写入 1 次换源重试 + 读取 CAS 自愈、在线播放不透明试听离线文件运行时自愈且严保断网与用户本地文件豁免）；③ `PlaybackRecoveryPolicy` 补齐 `Int64`/`Long` 防溢出守卫与 `sampleRate == 0` 损坏 FLAC 双端一致返回 `UNKNOWN` | `PlaybackResilienceHardeningTest.kt`、`CoreProtocolTests.swift`、`PlayerAndRacingTests.swift` |
| `v1.1.15` | R1：歌曲页手动指定具体源 B 后仍静默回退到其他源竞速，或源 B 失败时立即中断当前正常播放；锁定源 B 后遇到运行时断流/Layer 2 试听或断网停播时发生源泄露或误自动续播；R2：Android 空歌词写入 `lyricsLoadedForTrackId` 永久锁死后续补拉，酷我裸 `http://` 缺 `Referer` 导致歌词拉取失败或异常时间值溢出，网易云 `eapi` 失败无兜底，跨平台切源后无歌词且缺失统一兜底链路 | ① R1 双端同步实现手动指定源严格锁定（`strictSourceLock`）：`UserApiManager` 仅用源 B 原平台全音质降级及允许时仅源 B 跨平台匹配，禁止回退其他源；`PlayerController.switchSource` 改为后台非中断切源（`manualSwitchJob`/`manualSwitchTask` + `manualSwitchToken`），失败保留当前曲目与音质徽章不断播并提示源 B 原因；成功切入后锁定 `lockedSourceIdForCurrentTrack`，在运行时恢复与 Layer 2 试听拦截保持单源锁定，并加 `allowNetworkAutoResume = false` 断网守卫防锁源停播后自动续播；② R2 修复 Android 仅非空歌词写入 `lyricsLoadedForTrackId`；酷我升级 `https://` + `Referer` `getlyric` 主接口与 `songinfoandlrc` 兜底及 `Double->Int64` 饱和防护；网易云补充 `api/song/lyric` 兜底；`MusicAggregator.fetchLyrics` 扩展为「原曲目直连（含 `.kg` hash 兜底）→ `resolvedTrack`/`alternates` → 网易云 & QQ 并发搜索兜底」三级链路，配合 `PlayerController` Scenario A/B 跨平台切源补拉歌词防竞态 | `SourceLockAndLyricsRegressionTest.kt`、`CoreProtocolTests.swift`、`PlayerAndRacingTests.swift` |
| `v1.1.17` | Issue #4：需要按用户偏好配置打开应用时是否自动续播上次曲目，且默认不自动出声、避免后台服务冷启或界面重建重复触发 | 双端在设置页新增「启动时不自动播放」开关（`disableAutoPlayOnLaunch`，默认 `true` 并向后兼容旧持久化数据）；`PlayerController` 增加单次生命周期 `hasHandledLaunchAutoPlay` 守卫（区分 UI 前台冷启与后台服务冷启及用户手动操作），开关开启时仅静默恢复上次队列与进度，关闭后冷启动自动从上次进度续播 | `LaunchAutoPlaySettingTest.kt`、`CoreProtocolTests.swift`、`PlayerAndRacingTests.swift` |
| `v1.1.18` | R1：弱网或多源场景下，4s/2.2s 紧超时、固定波次阻塞、首档超时全平台冷却及未区分弱网超时与真无资源导致频发跳歌或被 Cloudflare 522 死链截胡转圈；R2：Android（含 HyperOS 超级岛/通知栏）与 iOS（灵动岛/锁屏）在切歌重载或自动跳倒计时期间显示旧歌暂停、刷新滞后或吞掉播放点击 | ① R1 双端升级滑动窗口并发（Wi-Fi 4 / 流量 2 / Phase B 1 串行），放宽弱网预算（脚本 6.5s / Phase B 8s / 探活 3.8s / 总预算 22s / QuickJS 默认子请求 8s）并补齐 iOS 波次看门狗；3 态探活（`PLAYABLE`/`TIMED_OUT`/`REJECTED`）在读体超时前先执行部分音频头与字节数 Layer 1 试听拦截，并将 `timedOutFallback` 设为全局最后兜底（`isUnverifiedProbeFallback` 起播失败立即排源、不重复重试，Android 补充 Cloudflare 520–524 快速失败）；首档高音质脚本超时在仍有低音质档时不触发全平台冷却，精准剪枝 SSL 证书/令牌/全音质失败源，`preferredSourceId`/`strictSourceLock` 保持双端 Phase B 冷却与限次重试一致，全超时返回弱网超时异常禁止误跳并保留真无资源自动跳切；② R2 Android 引入 `TransitionProjection` + 1-window `ProjectedTimeline` + `CoilBitmapLoader`（`allowHardware(false)`）+ 投影期旧回调/外部 `seekTo` 屏蔽 + `onUpdateNotification` FGS 保活并同步预加载快切 `onMediaItemTransition(SEEK)` 状态；iOS 提前激活 `AVAudioSession`、修复 `handleRemotePlayCommand` 自动跳倒计时响应并保持解析期 `effectiveNowPlayingPlaybackRate == 1.0` | `WeakNetworkRacingAndIslandControlTest.kt`、`PlaybackServiceListenerDelegationTest.kt`、`CoreProtocolTests.swift`、`PlayerAndRacingTests.swift` |
| `v1.1.19` | 聆听报告上线前深度审查暴露的 7 类高危缺陷：直接读取实时 `play_history` 导致历史累计播放跨月/跨年泄露与 0 秒快切刷量膨胀、实时刷新重置滚动位置与重播动画、息屏完播优先接口元数据导致时长虚高、iOS 单文件账本全量同步读写、`BoxWithConstraints` 嵌套 `IntrinsicSize.Min` 崩溃、Android 0 尺寸 `Canvas` `radialGradient` 崩溃、单曲完播点阵误用相对时长占比及 1080×1920 固定高度截断月/年度海报 | ① Android 升级 Room `v3 → v4`（保留 `MIGRATION_1_2`/`2_3`，新增 `MIGRATION_3_4` 一次性冻结不可变 `listening_legacy_snapshot` + `listening_snapshot_meta`），iOS 启动一次性冻结 `listening_legacy_snapshot.json` 并重构为 `listening_events_<year>.json` 按年分片懒加载与原子迁移；升级当月单曲历史贡献封顶 1 次、跨月/跨年仅统计精确账本，新增设置页「清空聆听记录」彻底清空账本/快照/在播会话并阻断收藏冷启动回魂；② Android 优先使用播放器实测解码时长，单次会话上限双端提升至 4 小时（`14_400_000`），后台 checkpoint 走独立 `SupervisorJob + Dispatchers.IO + NonCancellable`；③ 曲目完播点阵改为单曲真实完播度（`≥85%` 或距尾声 `≤5s` 即 16/16 满格），双端升级 `HorizontalPager` / `.tabViewStyle(.page)` 左右滑切保位、16 大音乐画像 + 4–6 标签 + 96 条画像×周期专属寄语、三版独立视觉与动态满高完整长图（含 ISO/IEC 18004 / `CoreImage` 可扫码下载尾签），并加固全部 Compose `Canvas` 0 尺寸与 `radius >= 1f` 防护及 iOS `NSPhotoLibraryAddUsageDescription` | `ListeningReportAndTrackerTest.kt`、`ListeningReportAndTrackerTests.swift`、`LaunchAutoPlaySettingTest.kt`、`PlaybackResilienceHardeningTest.kt` |
| `v1.1.20` | Android（vivo `V2419A` / Android 15 实测）：暂停退后台被系统冻结后，在通知栏连点「播放」无声，系统报后台 ANR `Context.startForegroundService() did not then call Service.startForeground()` 并杀进程（`exit-info` 记录 12-15、12-23、12-25 三次）；另有 12-24 一次 `ForegroundServiceStartNotAllowedException` 崩溃（封面异步回调路径） | 进程内确切触发点因 logcat 滚动未能取证。已确认的代码缺陷：① `resumeOrReloadCurrent` 在加载进行中（`isAwaitingMediaLoad`）直接 `return`，重复点击不产生任何状态变化，Media3 只在状态差异时刷新通知，前台契约无人履行；② Media3 1.4.1 封面加载完成的异步回调直接调用 `startForegroundService()`，不经过 `onUpdateNotification`，同步 `try/catch` 抓不到。修复（仅 Android，iOS 无前台服务概念故不涉及）：加载进行中改为重新广播 BUFFERING 投影；每次外部播放请求后 +250ms / +1.5s 复查，未进前台且会话处于想播放状态时强制 Media3 自身通知进前台；本服务自发的前台更新被拒时降级为普通通知，Media3 自身请求的前台被拒则原样抛回（保留其 Android 12/12L 丢弃播放的保护）并经 `MediaSessionService.Listener` 记录；包装默认通知 Provider 拦截封面回调中的前台拒绝；三处恢复提前退出补清投影 | `ForegroundPlayRequestRegressionTest.kt`（已完成小米 Android 16 + vivo Android 15 `fast_freezer` 冻结与通知栏实测） |
