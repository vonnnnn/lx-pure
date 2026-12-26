import AppIntents
import Foundation

// MARK: - 快捷指令 / Siri（映匣 MusicIntents.swift 移植）
//
// iOS 16 可行性：AppIntents、`AudioPlaybackIntent`、`AppShortcutsProvider`
// 均为 iOS 16 引入，轻雪部署目标正好 16.0，可直接用，无需降级。
// App Shortcuts 不需要 Siri entitlement；AudioPlaybackIntent 在后台执行、
// 不把 App 拉到前台（映匣注释同此结论）。Info.plist 已有 audio 后台模式（已核对）。
// 短语装上/更新后自动出现在「快捷指令」App 与 Siri 建议里，通常需先打开一次 App。
//
// ⚠️ 接线 TODO（本次只新增本文件、未改现有文件，所以现在还调不到播放器）：
// 轻雪的 PlayerController 没有单例，由 AppContainer 持有、经 environmentObject
// 传给视图；Intent 拿不到 environmentObject。因此加了下面的 MusicIntentBridge
// 弱引用桥，需要在现有文件里注册一次（二选一，推荐 A）：
//   A. AppContainer.init() 末尾加一行（AppContainer 是 @MainActor，可直接调）：
//          MusicIntentBridge.register(playerController)
//      冷启动风险：系统为 AudioPlaybackIntent 在后台拉起 App 时，SwiftUI 的
//      @StateObject container 是否已创建不保证；若实测冷启动调不到，再把
//      container 的创建/注册提前到 LXPureApp.init() 或 UIApplicationDelegateAdaptor。
//   B. RootView 里加 .task { MusicIntentBridge.register(container.playerController) }
//      （只在界面出现后有效，冷启动后台执行时 bridge 为空、Intent 会报错提示先打开 App。）
// 注册前 bridge 为空，三个 Intent 都会抛 MusicIntentError.notReady，
// 不会静默假装成功。注册后分别调 PlayerController 现有方法：
//   播放 → state.currentTrack 非空且未播放时 togglePlayPause()
//   暂停 → pause()
//   下一首 → next()
// 映匣「无当前曲目时播喜欢的歌曲」在这里没做：bridge 只有播放器、拿不到曲库；
// 将来可给 bridge 再加一个 playLiked 闭包由 AppContainer 注入（见下方 TODO）。

/// Intent 与播放器之间的弱引用桥。只持有弱引用，不延长 PlayerController 生命周期。
@MainActor
enum MusicIntentBridge {
    private(set) static weak var playerController: PlayerController?

    // TODO(接线): 将来若要「播喜欢的歌曲」，在这里加
    //   static var playLiked: (() -> Bool)?
    // 由 AppContainer 注入（读 libraryStore 收藏后 player.playTracks(...)），
    // PlayMusicIntent 无当前曲目时先调它，返回 false 再抛 noTrack。

    static func register(_ controller: PlayerController) {
        playerController = controller
    }

    static func requirePlayer() throws -> PlayerController {
        guard let playerController else {
            throw MusicIntentError.notReady
        }
        return playerController
    }
}

enum MusicIntentError: Error, CustomLocalizedStringResourceConvertible {
    /// bridge 未注册：App 还没打开过，或接线 TODO 还没做。
    case notReady
    /// 没有可播放/可切的曲目。
    case noTrack

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notReady:
            return "轻雪还没准备好，请先打开一次轻雪音乐再试。"
        case .noTrack:
            return "现在没有正在播放的歌曲，请先在轻雪里选一首歌。"
        }
    }
}

/// 「播放音乐」：接着播当前曲目；已经在播则什么都不做。
struct PlayMusicIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "播放音乐"
    static let description = IntentDescription("继续播放轻雪里上次的歌曲。")

    @MainActor
    func perform() async throws -> some IntentResult {
        let player = try MusicIntentBridge.requirePlayer()
        guard player.state.currentTrack != nil else {
            throw MusicIntentError.noTrack
        }
        if !player.state.isPlaying {
            player.togglePlayPause()
        }
        return .result()
    }
}

/// 「暂停音乐」：暂停当前播放；本来就暂停时直接成功（幂等）。
struct PauseMusicIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "暂停音乐"
    static let description = IntentDescription("暂停轻雪里正在播放的歌曲。")

    @MainActor
    func perform() async throws -> some IntentResult {
        let player = try MusicIntentBridge.requirePlayer()
        if player.state.isPlaying || player.state.isBuffering {
            player.pause()
        }
        return .result()
    }
}

/// 「下一首」：切到队列下一首（遵循现有循环/随机模式，PlayerController.next 的语义）。
struct NextTrackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "下一首"
    static let description = IntentDescription("切到轻雪队列里的下一首歌。")

    @MainActor
    func perform() async throws -> some IntentResult {
        let player = try MusicIntentBridge.requirePlayer()
        guard player.state.currentTrack != nil else {
            throw MusicIntentError.noTrack
        }
        player.next()
        return .result()
    }
}

/// App 快捷指令短语。短语必须包含 \(.applicationName)（系统要求）。
/// 注：App Shortcuts 每 App 只能有一个 AppShortcutsProvider 实现，
/// 已核对轻雪现有代码没有第二个；将来加别的快捷指令往这里追加，不要再建一个。
struct LXPureShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlayMusicIntent(),
            phrases: [
                "在\(.applicationName)播放音乐",
                "用\(.applicationName)放歌",
                "Play music in \(.applicationName)",
            ],
            shortTitle: "播放音乐",
            systemImageName: "play.fill")
        AppShortcut(
            intent: PauseMusicIntent(),
            phrases: [
                "在\(.applicationName)暂停音乐",
                "暂停\(.applicationName)的音乐",
                "Pause music in \(.applicationName)",
            ],
            shortTitle: "暂停音乐",
            systemImageName: "pause.fill")
        AppShortcut(
            intent: NextTrackIntent(),
            phrases: [
                "在\(.applicationName)切下一首",
                "\(.applicationName)下一首",
                "Next song in \(.applicationName)",
            ],
            shortTitle: "下一首",
            systemImageName: "forward.fill")
    }
}
