import SwiftUI
import UIKit

/// Player skins copied from Yingxia: Glass （玻璃） and Studio （录音室）, plus the standard look.
/// Every control (lyrics, queue, quality, heart mode, favourite, download, sleep) stays in all skins.
enum PlayerSkinStyle: String, CaseIterable {
    case standard
    case glass
    case studio

    var label: String {
        switch self {
        case .standard: return "标准"
        case .glass: return "玻璃"
        case .studio: return "录音室"
        }
    }

    var symbol: String {
        switch self {
        case .standard: return "music.note"
        case .glass: return "rectangle.on.rectangle"
        case .studio: return "dial.medium"
        }
    }
}

/// Shared motion language for the player: one spring for skin morphs,
/// one for press feedback, so every transition feels like the same app.
enum LXMotion {
    static let skin = Animation.spring(response: 0.55, dampingFraction: 0.84)
    static let stage = Animation.spring(response: 0.5, dampingFraction: 0.86)
    static let press = Animation.spring(response: 0.32, dampingFraction: 0.62)
    static let fade = Animation.easeInOut(duration: 0.45)
}

enum LXHaptics {
    static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func medium() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
}

/// Elastic press: quick squash with a springy release (mainstream-player feel).
struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.92
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(LXMotion.press, value: configuration.isPressed)
    }
}

private struct ArtistPickerData: Identifiable, Equatable {
    let id = UUID()
    let trackTitle: String
    let album: String
    let artists: [String]
}

struct FullPlayerView: View {
    let state: PlayerState
    @ObservedObject var progress: PlaybackProgressModel
    let isFavorite: Bool
    let downloadRecord: DownloadRecord?
    let preferredQuality: AudioQuality
    let fluidAmbientEnabled: Bool
    let showTranslationDefault: Bool
    let onCollapse: () -> Void
    let onTogglePlayPause: () -> Void
    let onNext: () -> Void
    let onPrevious: () -> Void
    let onSeek: (Int64) -> Void
    let onCycleRepeat: () -> Void
    let onToggleHeartMode: () -> Void
    let onAdjustLyricOffset: (Int64) -> Void
    let onResetLyricOffset: () -> Void
    let onToggleFavorite: (Track) -> Void
    let onAddToPlaylist: (Track) -> Void
    let onDownload: (Track) -> Void
    let onOpenQueue: () -> Void
    let onSelectQuality: (AudioQuality) -> Void
    let onSetSleepTimer: (Int?) -> Void
    let readySources: [UserApiSource]
    let onSelectSource: (String) -> Void
    let onSwitchAlternateSource: () -> Void
    let onArtistClick: (String) -> Void

    @Environment(\.lxPalette) private var lx
    @AppStorage("lx.playerSkinStyle") private var skinRaw = PlayerSkinStyle.standard.rawValue
    @State private var showLyrics = false
    @State private var showTranslation = true
    @State private var showQualitySheet = false
    @State private var showSleepSheet = false
    @State private var artistPickerData: ArtistPickerData?
    @State private var pendingSelectedArtist: String?
    @State private var isDraggingSlider = false
    @State private var dragPositionMs: Double = 0
    @State private var pendingSeekTargetMs: Int64?
    @State private var pendingSeekClearTask: Task<Void, Never>?
    @State private var isUserScrollingLyrics = false
    @State private var lyricScrollCooldownTask: Task<Void, Never>?
    @GestureState private var isDraggingLyrics = false
    /// Glass tap ripples: capped at 3, each auto-removed after 1.3s so the
    /// TimelineView driving them only exists while a ripple is alive.
    @State private var glassRipples: [GlassRipple] = []
    @State private var glassPanelFrame: CGRect = .zero
    @State private var glassCanvasSize: CGSize = .zero
    @State private var extrasSheet: ExtrasSheet?
    @AppStorage("lx.lyrics.wordByWord") private var wordByWordLyrics = true
    /// Interactive dismiss (swipe down / left / right to go back): the whole
    /// player follows the finger, shrinking slightly with rounded corners;
    /// releasing past the threshold slides it out, otherwise it springs back.
    @State private var dismissDragOffset: CGSize = .zero
    /// 0 undecided, 1 vertical-down, 2 horizontal, 3 rejected (slider band,
    /// utility bar, lyrics scroll area, upward drag).
    @State private var dismissDragAxis = 0
    @State private var playerSize: CGSize = .zero

    private var dismissProgress: CGFloat {
        let w = max(playerSize.width, 1)
        let h = max(playerSize.height, 1)
        return min(1, max(abs(dismissDragOffset.width) / w,
                          dismissDragOffset.height / h) * 1.7)
    }

    enum ExtrasSheet: String, Identifiable {
        case songInfo, artistAlbum, likedArtists, equalizer, lyricsLook
        var id: String { rawValue }
    }

    private var activeLyricIndex: Int {
        state.lyrics.activeIndex(at: progress.positionMs + state.lyricOffsetMs)
    }

    private var skin: PlayerSkinStyle {
        PlayerSkinStyle(rawValue: skinRaw) ?? .standard
    }

    /// Swipe down, left or right anywhere on the player to go back, with
    /// the page following the finger. Direction locks on first movement;
    /// drags starting on the progress slider band or the bottom utility
    /// bar are rejected so seeking/scrolling those still works, and in
    /// lyrics mode vertical drags below the header scroll the lyrics
    /// (horizontal still dismisses, header drag-down still dismisses).
    private var dismissDragGesture: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if dismissDragAxis == 0 {
                    let height = playerSize.height > 0 ? playerSize.height : 852
                    let startY = value.startLocation.y
                    if startY > height * 0.63 && startY < height * 0.74 {
                        dismissDragAxis = 3 // progress slider band
                    } else if startY > height * 0.88 {
                        dismissDragAxis = 3 // bottom utility bar
                    } else if abs(dx) > abs(dy) * 1.15 {
                        dismissDragAxis = 2
                    } else if dy > 0 {
                        dismissDragAxis = (showLyrics && startY > height * 0.15) ? 3 : 1
                    } else {
                        dismissDragAxis = 3 // upward drag does nothing
                    }
                }
                switch dismissDragAxis {
                case 1:
                    dismissDragOffset = CGSize(width: dx * 0.2, height: max(0, dy))
                case 2:
                    dismissDragOffset = CGSize(width: dx, height: max(0, dy) * 0.2)
                default:
                    break
                }
            }
            .onEnded { value in
                let axis = dismissDragAxis
                dismissDragAxis = 0
                guard axis == 1 || axis == 2 else { return }
                let predicted = value.predictedEndTranslation
                let shouldDismiss = axis == 1
                    ? (dismissDragOffset.height > 110 || predicted.height > 270)
                    : (abs(dismissDragOffset.width) > 90 || abs(predicted.width) > 230)
                if shouldDismiss {
                    // Slide the rest of the way out in the swipe direction,
                    // then collapse without the cover's own slide animation
                    // so the motion stays one smooth gesture.
                    let width = playerSize.width > 0 ? playerSize.width : 393
                    let height = playerSize.height > 0 ? playerSize.height : 852
                    let target = axis == 1
                        ? CGSize(width: dismissDragOffset.width, height: height)
                        : CGSize(width: (dismissDragOffset.width >= 0 ? width : -width),
                                 height: dismissDragOffset.height)
                    withAnimation(.easeOut(duration: 0.26)) {
                        dismissDragOffset = target
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) {
                        UIView.setAnimationsEnabled(false)
                        onCollapse()
                        DispatchQueue.main.async {
                            UIView.setAnimationsEnabled(true)
                            dismissDragOffset = .zero
                        }
                    }
                } else {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) {
                        dismissDragOffset = .zero
                    }
                }
            }
    }

    /// Studio is a light skin (soft greys, one red); Glass and Standard sit on the cover, in white.
    private var ink: Color {
        skin == .studio ? Color(red: 0.07, green: 0.07, blue: 0.07) : .white
    }

    private func inkDim(_ opacity: Double) -> Color {
        skin == .studio
            ? Color(red: 0.07, green: 0.07, blue: 0.07).opacity(opacity)
            : Color.white.opacity(opacity)
    }

    /// Yingxia Glass red (elapsed time) / Studio red (switches, accents).
    private var skinRed: Color {
        skin == .studio
            ? Color(red: 0.93, green: 0.2, blue: 0.2)
            : Color(red: 0.96, green: 0.26, blue: 0.19)
    }

    var body: some View {
        if let track = state.currentTrack {
            ZStack {
                VStack(spacing: 0) {
                    // Top handle & Header bar (swipe down works in BOTH cover and lyrics modes)
                    VStack(spacing: 10) {
                        Capsule()
                            .fill(inkDim(0.28))
                            .frame(width: 38, height: 4)
                            .padding(.top, 8)
                            .padding(.bottom, 6)
                            .frame(maxWidth: .infinity)

                        HStack {
                            Button(action: onCollapse) {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundColor(inkDim(0.88))
                                    .frame(width: 48, height: 48)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PressableButtonStyle(scale: 0.88))
                            .accessibilityLabel("收起播放器")

                            Spacer()

                            Button {
                                if !track.isLocal { showQualitySheet = true }
                            } label: {
                                HStack(spacing: 5) {
                                    Text(providerPillText(for: track))
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(inkDim(0.92))
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    if !track.isLocal {
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundColor(inkDim(0.65))
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(inkDim(0.14))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(PressableButtonStyle())
                            .layoutPriority(1)

                            Spacer(minLength: 8)

                            Button(action: onToggleHeartMode) {
                                HStack(spacing: 4) {
                                    Image(systemName: state.heartModeEnabled ? "heart.fill" : "heart")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text("心动")
                                        .font(.system(size: 12, weight: .semibold))
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                                .foregroundColor(state.heartModeEnabled ? Color(hex: 0xFB7185) : inkDim(0.85))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(state.heartModeEnabled ? Color(hex: 0xFB7185).opacity(0.22) : inkDim(0.14))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(PressableButtonStyle())
                            .accessibilityLabel(state.heartModeEnabled ? "关闭心动模式" : "开启心动模式")

                            Button {
                                showSleepSheet = true
                            } label: {
                                ZStack {
                                    Image(systemName: "moon.zzz")
                                        .font(.system(size: 18, weight: .medium))
                                        .foregroundColor(progress.sleepTimerRemainingMs != nil ? Color(hex: 0x38BDF8) : inkDim(0.85))
                                }
                                .frame(width: 38, height: 38)
                            }
                            .accessibilityLabel("睡眠定时")
                        }
                    }
                    .padding(.horizontal, 24)
                    .zIndex(10)

                    // Center Stage: Cover Artwork OR Synced Lyrics
                    Group {
                        if showLyrics {
                            lyricsStageView
                                .transition(.asymmetric(
                                    insertion: .opacity.combined(with: .offset(y: 26)).combined(with: .scale(scale: 0.985)),
                                    removal: .opacity.combined(with: .offset(y: -14))))
                        } else {
                            artworkStageView(track: track)
                                .transition(.asymmetric(
                                    insertion: .opacity.combined(with: .offset(y: -18)).combined(with: .scale(scale: 0.97)),
                                    removal: .opacity.combined(with: .offset(y: 16)).combined(with: .scale(scale: 0.985))))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .animation(LXMotion.stage, value: showLyrics)

                    // Track info + Favorite + Download + Lyrics toggle
                    VStack(spacing: 14) {
                        if skin == .glass && !showLyrics {
                            glassSlabHeader(track: track)
                                .transition(.opacity.combined(with: .offset(y: -10)))
                        }
                        if skin == .studio && !showLyrics {
                            studioModeCards(track: track)
                                .transition(.opacity.combined(with: .offset(y: -10)))
                        }
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(track.title)
                                    .font(.system(size: skin == .glass ? 26 : 21, weight: .bold))
                                    .tracking(-0.3)
                                    .animation(LXMotion.skin, value: skin)
                                    .foregroundColor(ink)
                                    .lineLimit(skin == .glass ? 2 : 1)
                                    .minimumScaleFactor(0.7)
                                    .truncationMode(.tail)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                PlayerArtistAlbumRow(
                                    isLightSkin: skin == .studio,
                                    trackTitle: track.title,
                                    rawArtist: track.artist,
                                    structuredArtists: track.artistNames,
                                    album: track.album,
                                    onArtistClick: onArtistClick,
                                    onOpenArtistPicker: { parsedArtists in
                                        let cleanedAlbum = track.album
                                            .replacingOccurrences(of: "\r\n", with: " ")
                                            .replacingOccurrences(of: "\r", with: " ")
                                            .replacingOccurrences(of: "\n", with: " ")
                                            .trimmingCharacters(in: .whitespacesAndNewlines)
                                        artistPickerData = ArtistPickerData(
                                            trackTitle: track.title,
                                            album: cleanedAlbum,
                                            artists: parsedArtists
                                        )
                                    }
                                )
                                .equatable()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Button {
                                LXHaptics.light(); onToggleFavorite(track)
                            } label: {
                                Image(systemName: isFavorite ? "heart.fill" : "heart")
                                    .font(.system(size: 21))
                                    .foregroundColor(isFavorite ? Color(hex: 0xFB7185) : inkDim(0.82))
                                    .scaleEffect(isFavorite ? 1.12 : 1)
                                    .animation(.spring(response: 0.35, dampingFraction: 0.45), value: isFavorite)
                                    .frame(width: 38, height: 38)
                            }
                            .buttonStyle(PressableButtonStyle(scale: 0.88))
                            .accessibilityLabel(isFavorite ? "取消喜欢" : "添加到我喜欢的")
                        }

                        if (skin == .glass || skin == .studio) && !showLyrics {
                            HStack(alignment: .lastTextBaseline, spacing: 12) {
                                Text(FormatUtils.formatTimeMs(Int64(isDraggingSlider ? dragPositionMs : Double(progress.positionMs))))
                                    .font(.system(size: skin == .glass ? 40 : 58, weight: skin == .glass ? .bold : .semibold).monospacedDigit())
                                    .tracking(skin == .studio ? -2.61 : 0)
                                    .foregroundColor(skin == .glass ? skinRed : ink)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                Spacer(minLength: 12)
                                if skin == .studio {
                                    Text(studioStatusText(track: track))
                                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                                        .foregroundColor(Color(white: 0.55))
                                        .multilineTextAlignment(.trailing)
                                        .lineLimit(2)
                                        .frame(maxWidth: 150, alignment: .trailing)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .transition(.opacity.combined(with: .offset(y: 12)))
                        }
                        // Progress Slider
                        VStack(spacing: 6) {
                            let maxDuration = Double(max(progress.durationMs, state.durationMs, track.durationMs, 1))
                            let displayedPos: Double = {
                                if isDraggingSlider { return dragPositionMs }
                                if let target = pendingSeekTargetMs { return Double(target) }
                                return Double(progress.positionMs)
                            }()

                            if skin == .glass {
                                GlassScrubber(
                                    fraction: maxDuration > 0 ? min(max(displayedPos / maxDuration, 0), 1) : 0,
                                    isDragging: isDraggingSlider,
                                    onScrub: { fraction in
                                        if !isDraggingSlider { pendingSeekClearTask?.cancel(); pendingSeekTargetMs = nil }
                                        isDraggingSlider = true
                                        dragPositionMs = fraction * maxDuration
                                    },
                                    onCommit: {
                                        let target = Int64(min(max(dragPositionMs, 0), maxDuration))
                                        isDraggingSlider = false
                                        if maxDuration > 1 {
                                            pendingSeekTargetMs = target
                                            onSeek(target)
                                            pendingSeekClearTask?.cancel()
                                            pendingSeekClearTask = Task { @MainActor in
                                                try? await Task.sleep(nanoseconds: 650_000_000)
                                                if !Task.isCancelled && pendingSeekTargetMs == target { pendingSeekTargetMs = nil }
                                            }
                                        }
                                    }
                                )
                                .id(track.id)
                            } else if skin == .standard {
                                // NetEase-style hairline progress with a small dot thumb.
                                ThinProgressBar(
                                    fraction: maxDuration > 0 ? min(max(displayedPos / maxDuration, 0), 1) : 0,
                                    onScrub: { fraction in
                                        if !isDraggingSlider {
                                            pendingSeekClearTask?.cancel()
                                            pendingSeekTargetMs = nil
                                        }
                                        isDraggingSlider = true
                                        dragPositionMs = fraction * maxDuration
                                    },
                                    onCommit: {
                                        let target = Int64(min(max(dragPositionMs, 0), maxDuration))
                                        isDraggingSlider = false
                                        if maxDuration > 1 {
                                            pendingSeekTargetMs = target
                                            onSeek(target)
                                            pendingSeekClearTask?.cancel()
                                            pendingSeekClearTask = Task { @MainActor in
                                                try? await Task.sleep(nanoseconds: 650_000_000)
                                                if !Task.isCancelled && pendingSeekTargetMs == target {
                                                    pendingSeekTargetMs = nil
                                                }
                                            }
                                        }
                                    }
                                )
                                .id(track.id)
                            } else if skin == .studio {
                            studioWaveformCard(track: track, fraction: maxDuration > 0 ? min(max(displayedPos / maxDuration, 0), 1) : 0, showLyricLines: !showLyrics)
                            } else {
                            Slider(
                                value: Binding(
                                    get: { min(max(displayedPos, 0), maxDuration) },
                                    set: { newVal in
                                        isDraggingSlider = true
                                        dragPositionMs = newVal
                                    }
                                ),
                                in: 0...maxDuration,
                                onEditingChanged: { editing in
                                    if editing {
                                        pendingSeekClearTask?.cancel()
                                        pendingSeekTargetMs = nil
                                        dragPositionMs = Double(progress.positionMs)
                                        isDraggingSlider = true
                                    } else if isDraggingSlider {
                                        let target = Int64(min(max(dragPositionMs, 0), maxDuration))
                                        isDraggingSlider = false
                                        if maxDuration > 1 {
                                            pendingSeekTargetMs = target
                                            onSeek(target)
                                            pendingSeekClearTask?.cancel()
                                            pendingSeekClearTask = Task { @MainActor in
                                                try? await Task.sleep(nanoseconds: 650_000_000)
                                                if !Task.isCancelled && pendingSeekTargetMs == target {
                                                    pendingSeekTargetMs = nil
                                                }
                                            }
                                        }
                                    }
                                }
                            )
                            .id(track.id)
                            .tint(skin == .studio ? skinRed : .white)
                            }

                            HStack {
                                Text(FormatUtils.formatTimeMs(Int64(displayedPos)))
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .foregroundColor(skin == .glass ? skinRed : inkDim(0.72))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                Spacer()
                                if let remaining = progress.sleepTimerRemainingMs {
                                    Text("定时 \(FormatUtils.formatTimeMs(remaining))")
                                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                        .foregroundColor(Color(hex: 0x38BDF8))
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                    Spacer()
                                }
                                Text(FormatUtils.formatTimeMs(Int64(maxDuration)))
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .foregroundColor(skin == .glass ? skinRed : inkDim(0.72))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }

                        // Primary Transport Controls
                        HStack {
                            Button(action: onCycleRepeat) {
                                Image(systemName: state.repeatMode.sfSymbol)
                                    .font(.system(size: 19, weight: .medium))
                                    .foregroundColor(inkDim(0.82))
                                    .frame(width: skin == .glass ? 38 : 44, height: skin == .glass ? 38 : 44)
                            }
                            .buttonStyle(PressableButtonStyle(scale: 0.88))
                            .accessibilityLabel(state.repeatMode.label)

                            Spacer()

                            Button { LXHaptics.light(); onPrevious() } label: {
                                Image(systemName: "backward.fill")
                                    .font(.system(size: skin == .studio ? 18.7 : 24, weight: .semibold))
                                    .foregroundColor(state.canSkipPrevious ? ink : inkDim(0.44))
                                    .frame(width: skin == .studio ? 56 : 50, height: skin == .studio ? 56 : 50)
                            }
                            .buttonStyle(PressableButtonStyle(scale: 0.88))
                            .accessibilityLabel(state.canSkipPrevious ? "上一首" : "上一首（重新播放当前曲目）")

                            Spacer()

                            Button { LXHaptics.medium(); onTogglePlayPause() } label: {
                                ZStack {
                                    Circle()
                                        .fill(skin == .studio ? ink : .white)
                                        .frame(width: skin == .studio ? 68 : 64, height: skin == .studio ? 68 : 64)
                                        .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
                                    if state.isBuffering {
                                        ProgressView()
                                            .tint(skin == .studio ? .white : .black)
                                    } else {
                                        Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                                            .id(state.isPlaying)
                                            .transition(.opacity.combined(with: .scale(scale: 0.6)))
                                            .font(.system(size: 27, weight: .bold))
                                            .foregroundColor(skin == .studio ? .white : Color(hex: 0x090B10))
                                            .offset(x: state.isPlaying ? 0 : 2)
                                    }
                                }
                            }
                            .buttonStyle(PressableButtonStyle(scale: 0.9))
                            .animation(LXMotion.press, value: state.isPlaying)
                            .accessibilityLabel(state.isBuffering ? "正在缓冲，点击暂停" : (state.isPlaying ? "暂停" : "播放"))

                            Spacer()

                            Button { LXHaptics.light(); onNext() } label: {
                                Image(systemName: "forward.fill")
                                    .font(.system(size: skin == .studio ? 18.7 : 24, weight: .semibold))
                                    .foregroundColor(state.canSkipNext ? ink : inkDim(0.44))
                                    .frame(width: skin == .studio ? 56 : 50, height: skin == .studio ? 56 : 50)
                            }
                            .buttonStyle(PressableButtonStyle(scale: 0.88))
                            .accessibilityLabel(state.canSkipNext ? "下一首" : "下一首（重新播放当前曲目）")

                            Spacer()

                            Button(action: onOpenQueue) {
                                Image(systemName: "list.bullet")
                                    .font(.system(size: 20, weight: .medium))
                                    .foregroundColor(inkDim(0.82))
                                    .frame(width: skin == .glass ? 38 : 44, height: skin == .glass ? 38 : 44)
                            }
                            .buttonStyle(PressableButtonStyle(scale: 0.88))
                            .accessibilityLabel("播放队列")
                        }
                        .padding(.vertical, 4)


                        // Lyric calibration gets its own full-width row so it
                        // never squeezes the utility buttons into a ball.
                        if showLyrics {
                            lyricOffsetRow
                                .transition(.opacity.combined(with: .offset(y: 8)))
                        }

                        // Bottom Utility Bar (Lyrics / Translation / Playlist / Download).
                        // ViewThatFits falls back to horizontal scrolling instead
                        // of truncating button labels on narrow widths.
                        ViewThatFits(in: .horizontal) {
                            bottomUtilityBar(track: track)
                            ScrollView(.horizontal, showsIndicators: false) {
                                bottomUtilityBar(track: track)
                            }
                        }
                        .padding(.bottom, 16)
                        if skin == .glass && !showLyrics {
                            glassLyricLines
                                .padding(.bottom, 12)
                                .transition(.opacity.combined(with: .offset(y: 10)))
                        }
                    }
                    .padding(.horizontal, skin == .standard ? 24 : 24)
                    .padding(.top, skin == .standard ? 0 : 22)
                    .padding(.bottom, skin == .glass ? 10 : 0)
                    .modifier(GlassPanelModifier(skin: skin, track: track, panelFrame: glassPanelFrame,
                                                 canvasSize: glassCanvasSize, ripples: glassRipples, isPlaying: state.isPlaying,
                                                 fallback: { skinPanelBackground }))
                    .background(GeometryReader { geo in
                        Color.clear
                            .onAppear { glassPanelFrame = geo.frame(in: .global) }
                            .onChange(of: geo.frame(in: .global)) { glassPanelFrame = $0 }
                    })
                    .padding(.horizontal, skin == .standard ? 0 : 12)
                    .padding(.bottom, skin == .standard ? 0 : 10)
                    .animation(LXMotion.skin, value: skin)
                    .animation(LXMotion.stage, value: showLyrics)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Skin backdrop lives in .background (not as a ZStack child) and
            // there is no .clipped() on the player: the old layout clipped
            // the ignoresSafeArea backdrop back to the safe-area frame,
            // leaving black bars above the status bar and below the home
            // indicator. As a background it fills the whole screen.
            .background {
                skinBackground(track: track)
                    .allowsHitTesting(false)
                    .id(skin)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 1.04)),
                        removal: .opacity))
                    .animation(LXMotion.fade, value: skin)
            }
            .simultaneousGesture(
                SpatialTapGesture()
                    .onEnded { value in
                        guard skin == .glass else { return }
                        addGlassRipple(at: value.location)
                    }
            )
            .overlay(alignment: .bottom) {
                if !showLyrics {
                    let idx = activeLyricIndex
                    FloatingLyricsView(
                        line: idx >= 0 && idx < state.lyrics.lines.count ? state.lyrics.lines[idx].text : nil,
                        translation: idx >= 0 && idx < state.lyrics.lines.count ? state.lyrics.lines[idx].translation : nil)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 118)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { playerSize = geo.size }
                        .onChange(of: geo.size) { playerSize = $0 }
                }
                .allowsHitTesting(false)
            }
            // Interactive dismiss transform: follow the finger, shrink a
            // little, round the corners so the app behind shows through
            // (the cover's presentation background is clear).
            .clipShape(RoundedRectangle(cornerRadius: 38 * dismissProgress, style: .continuous))
            .scaleEffect(1 - 0.07 * dismissProgress)
            .offset(dismissDragOffset)
            .shadow(color: .black.opacity(0.35 * Double(dismissProgress)), radius: 24, y: 10)
            .simultaneousGesture(dismissDragGesture)
            .preferredColorScheme(skin == .studio ? .light : .dark)
            .onAppear {
                showTranslation = showTranslationDefault
            }
            .onDisappear {
                pendingSelectedArtist = nil
            }
            .onChange(of: track.id) { _ in
                isDraggingSlider = false
                dragPositionMs = 0
                pendingSeekClearTask?.cancel()
                pendingSeekTargetMs = nil
                lyricScrollCooldownTask?.cancel()
                isUserScrollingLyrics = false
            }
            .onChange(of: progress.positionMs) { newPos in
                if let target = pendingSeekTargetMs, abs(newPos - target) < 1_500 {
                    pendingSeekClearTask?.cancel()
                    pendingSeekTargetMs = nil
                }
            }
            .sheet(isPresented: $showQualitySheet) {
                QualityAndSourceSheetView(
                    track: track,
                    preferredQuality: preferredQuality,
                    activeQualityBadge: state.activeQualityBadge,
                    activeProviderName: state.activeProviderName,
                    activeStreamSourceId: state.activeStreamSourceId,
                    readySources: readySources,
                    onSelectQuality: { q in
                        onSelectQuality(q)
                        showQualitySheet = false
                    },
                    onSelectSource: { sid in
                        onSelectSource(sid)
                        showQualitySheet = false
                    },
                    onSwitchAlternateSource: {
                        onSwitchAlternateSource()
                        showQualitySheet = false
                    }
                )
                .environment(\.lxPalette, lx)
                .preferredColorScheme(lx.isDark ? .dark : .light)
                .presentationDetents([.medium, .large])
            .lxSheetBackground()
                .presentationDragIndicator(.visible)
            }
            .sheet(item: $extrasSheet) { sheet in
                Group {
                    switch sheet {
                    case .songInfo: SongInfoView(track: track)
                    case .artistAlbum:
                        NavigationStack {
                            ArtistAlbumView(track: track, tracks: state.queue) { picked in
                                extrasSheet = nil
                                if let i = state.queue.firstIndex(where: { $0.id == picked.id }) {
                                    _ = i
                                }
                                onArtistClick(picked.artistNames.first ?? picked.artist)
                            }
                        }
                    case .likedArtists:
                        NavigationStack {
                            LikedArtistsView(tracks: state.queue) { artist in
                                extrasSheet = nil
                                onArtistClick(artist)
                            }
                        }
                    case .equalizer:
                        NavigationStack { EqualizerView() }
                    case .lyricsLook:
                        NavigationStack { LyricsLookSettingsView() }
                    }
                }
                .environment(\.lxPalette, lx)
            }
            .confirmationDialog("睡眠定时", isPresented: $showSleepSheet, titleVisibility: .visible) {
                ForEach([15, 30, 45, 60, 90], id: \.self) { minVal in
                    Button("\(minVal) 分钟后暂停") { onSetSleepTimer(minVal) }
                }
                if progress.sleepTimerRemainingMs != nil {
                    Button("关闭定时", role: .destructive) { onSetSleepTimer(nil) }
                }
                Button("取消", role: .cancel) {}
            }
            .sheet(item: $artistPickerData, onDismiss: {
                if let selected = pendingSelectedArtist {
                    pendingSelectedArtist = nil
                    onArtistClick(selected)
                }
            }) { data in
                ArtistPickerSheetView(
                    data: data,
                    onSelectArtist: { selected in
                        guard pendingSelectedArtist == nil else { return }
                        pendingSelectedArtist = selected
                        artistPickerData = nil
                    }
                )
                .environment(\.lxPalette, lx)
                .preferredColorScheme(lx.isDark ? .dark : .light)
                .presentationDetents([.medium, .large])
            .lxSheetBackground()
                .presentationDragIndicator(.visible)
            }
        }
    }


    /// "提前2.0s" / "延后3.0s" / "同步" (manual per-track offset only, Yingxia-style).
    /// Positive offset = lyrics appear earlier （提前）; negative = later （延后）.
    private var lyricOffsetStatusText: String {
        if state.lyricOffsetMs == 0 { return "同步" }
        let seconds = String(format: "%.1f", Double(abs(state.lyricOffsetMs)) / 1000.0)
        return state.lyricOffsetMs > 0 ? "提前\(seconds)s" : "延后\(seconds)s"
    }

    private var lyricOffsetRow: some View {
        HStack(spacing: 8) {
            Text("歌词校准")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(inkDim(0.65))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 4)
            Button { onAdjustLyricOffset(500) } label: {
                Text("提前0.5s")
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(PressableButtonStyle())
            Text(lyricOffsetStatusText)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(state.lyricOffsetMs == 0 && !state.lyricOffsetIsManual
                                 ? inkDim(0.55) : Color(hex: 0x38BDF8))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Button { onAdjustLyricOffset(-500) } label: {
                Text("延后0.5s")
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(PressableButtonStyle())
            if state.lyricOffsetIsManual {
                Button { onResetLyricOffset() } label: {
                    Text("恢复同步")
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(PressableButtonStyle())
            }
        }
        .foregroundColor(inkDim(0.85))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(inkDim(0.08))
        .clipShape(Capsule())
    }

    private func bottomUtilityBar(track: Track) -> some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(PlayerSkinStyle.allCases, id: \.self) { style in
                    Button {
                        LXHaptics.selection()
                                withAnimation(LXMotion.skin) { skinRaw = style.rawValue }
                    } label: {
                        Label(style.label, systemImage: skin == style ? "checkmark" : style.symbol)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: skin.symbol)
                    Text(skin.label).lineLimit(1)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(inkDim(0.82))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(inkDim(0.08))
                .clipShape(Capsule())
            }
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel("播放器样式，当前\(skin.label)")

            Button {
                LXHaptics.light()
                withAnimation(LXMotion.stage) { showLyrics.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "quote.bubble")
                    Text(showLyrics ? "封面" : "歌词").lineLimit(1)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(showLyrics ? Color(hex: 0x38BDF8) : inkDim(0.75))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(inkDim(showLyrics ? 0.16 : 0.08))
                .clipShape(Capsule())
            }
            .fixedSize(horizontal: true, vertical: false)

            if showLyrics && state.lyrics.hasTranslation {
                Button {
                    showTranslation.toggle()
                } label: {
                    Text("译")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(showTranslation ? Color(hex: 0x38BDF8) : inkDim(0.65))
                        .frame(width: 30, height: 30)
                        .background(inkDim(showTranslation ? 0.16 : 0.08))
                        .clipShape(Circle())
                }
                .fixedSize(horizontal: true, vertical: false)
            }

            Button {
                onAddToPlaylist(track)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "text.badge.plus")
                    Text("歌单").lineLimit(1)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(inkDim(0.82))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(inkDim(0.08))
                .clipShape(Capsule())
            }
            .fixedSize(horizontal: true, vertical: false)

            if !track.isLocal {
                Button {
                    onDownload(track)
                } label: {
                    HStack(spacing: 5) {
                        if downloadRecord?.status == .downloading || downloadRecord?.status == .queued {
                            ProgressView().tint(skin == .studio ? skinRed : .white).scaleEffect(0.7)
                            Text("\(Int((downloadRecord?.progress ?? 0) * 100))%").lineLimit(1)
                        } else if downloadRecord?.status == .completed {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(Color(hex: 0x34D399))
                            Text("已离线").lineLimit(1)
                        } else {
                            Image(systemName: "arrow.down.circle")
                            Text("离线").lineLimit(1)
                        }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(inkDim(0.80))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(inkDim(0.08))
                    .clipShape(Capsule())
                }
                .fixedSize(horizontal: true, vertical: false)
            }

            Menu {
                Button { extrasSheet = .songInfo } label: { Label("歌曲信息", systemImage: "info.circle") }
                Button { extrasSheet = .artistAlbum } label: { Label("歌手 / 专辑", systemImage: "person.crop.rectangle.stack") }
                Button { extrasSheet = .likedArtists } label: { Label("喜欢的歌手", systemImage: "heart.text.square") }
                Button { extrasSheet = .equalizer } label: { Label("均衡器", systemImage: "slider.vertical.3") }
                Button { extrasSheet = .lyricsLook } label: { Label("歌词外观", systemImage: "textformat") }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "ellipsis.circle")
                    Text("更多").lineLimit(1)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(inkDim(0.82))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(inkDim(0.08))
                .clipShape(Capsule())
            }
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel("更多功能")
        }
    }

    private func artworkStageView(track: Track) -> some View {
        VStack(spacing: 18) {
            Spacer(minLength: 10)
            GeometryReader { geo in
                let artSize = min(geo.size.width - 32, geo.size.height - 24, skin == .studio ? 296 : 330)
                skinStageArtwork(track: track, size: max(artSize, 80))
                .id(skin)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.9)).combined(with: .offset(y: 14)),
                    removal: .opacity.combined(with: .scale(scale: 1.05)).combined(with: .offset(y: -10))))
                .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
                .animation(LXMotion.skin, value: skin)
                .scaleEffect(state.isPlaying ? 1.0 : 0.90)
                .animation(.spring(response: 0.45, dampingFraction: 0.72), value: state.isPlaying)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .contentShape(Rectangle())
            .onTapGesture { LXHaptics.light(); withAnimation(LXMotion.stage) { showLyrics = true } }
            // No artwork drag here: swipe down/left/right anywhere on the
            // player is the interactive dismiss (see dismissDragGesture);
            // track skip stays on the transport buttons.

            // Preview active lyric line beneath cover (standard skin only;
            // glass/studio show lyrics inside their panels, never both).
            let idx = activeLyricIndex
            if skin == .standard && idx >= 0 && idx < state.lyrics.lines.count {
                Text(state.lyrics.lines[idx].text)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(inkDim(0.84))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 28)
                    .id(idx)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 8)),
                        removal: .opacity.combined(with: .offset(y: -8))))
                    .animation(.easeOut(duration: 0.35), value: idx)
                    .onTapGesture { LXHaptics.light(); withAnimation(LXMotion.stage) { showLyrics = true } }
            }
            AudioLevelsView(isPlaying: state.isPlaying, barCount: 24, maxHeight: 22, color: inkDim(0.75))
                .frame(height: 22)
                .padding(.horizontal, 48)
            Spacer(minLength: 10)
        }
    }

    private var lyricsStageView: some View {
        Group {
            if state.isLoadingLyrics {
                VStack(spacing: 10) {
                    ProgressView().tint(ink)
                    Text("加载歌词中...")
                        .font(.system(size: 13))
                        .foregroundColor(inkDim(0.72))
                }
            } else if state.lyrics.isEmpty {
                VStack(spacing: 8) {
                    Text("纯音乐或暂无歌词")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(inkDim(0.78))
                    Text("轻触此处返回封面")
                        .font(.system(size: 12))
                        .foregroundColor(inkDim(0.55))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { LXHaptics.light(); withAnimation(LXMotion.stage) { showLyrics = false } }
            } else if wordByWordLyrics {
                WordLyricsView(
                    lines: state.lyrics.lines,
                    positionMs: progress.positionMs + state.lyricOffsetMs,
                    isPlaying: state.isPlaying,
                    onSeek: { onSeek($0) })
            } else {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            Spacer().frame(height: 80)
                            ForEach(Array(state.lyrics.lines.enumerated()), id: \.offset) { idx, line in
                                let isActive = idx == activeLyricIndex
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(line.text)
                                        .font(.system(size: isActive ? 22 : 17, weight: isActive ? .bold : .medium))
                                        .foregroundColor(isActive ? ink : inkDim(0.58))
                                        .fixedSize(horizontal: false, vertical: true)
                                    if showTranslation, let trans = line.translation, !trans.isEmpty {
                                        Text(trans)
                                            .font(.system(size: isActive ? 14 : 13))
                                            .foregroundColor(isActive ? inkDim(0.88) : inkDim(0.46))
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(idx)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    lyricScrollCooldownTask?.cancel()
                                    isUserScrollingLyrics = false
                                    onSeek(line.timeMs)
                                }
                                .opacity(isActive ? 1 : 0.82)
                                .offset(x: isActive ? 0 : -2)
                                .animation(.spring(response: 0.45, dampingFraction: 0.85), value: isActive)
                            }
                            Spacer().frame(height: 120)
                        }
                        .padding(.horizontal, 28)
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 6)
                            .updating($isDraggingLyrics) { _, state, _ in
                                state = true
                            }
                    )
                    .onChange(of: isDraggingLyrics) { dragging in
                        lyricScrollCooldownTask?.cancel()
                        if dragging {
                            isUserScrollingLyrics = true
                        } else if isUserScrollingLyrics {
                            lyricScrollCooldownTask = Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 3_500_000_000)
                                if !Task.isCancelled {
                                    isUserScrollingLyrics = false
                                }
                            }
                        }
                    }
                    .onChange(of: isUserScrollingLyrics) { scrolling in
                        guard !scrolling else { return }
                        let cur = activeLyricIndex
                        if cur >= 0 && cur < state.lyrics.lines.count {
                            withAnimation(.easeInOut(duration: 0.35)) {
                                proxy.scrollTo(cur, anchor: .center)
                            }
                        } else if cur < 0 && !state.lyrics.lines.isEmpty {
                            withAnimation(.easeInOut(duration: 0.35)) {
                                proxy.scrollTo(0, anchor: .top)
                            }
                        }
                    }
                    .onChange(of: activeLyricIndex) { newIdx in
                        guard !isUserScrollingLyrics else { return }
                        if newIdx >= 0 && newIdx < state.lyrics.lines.count {
                            withAnimation(.easeInOut(duration: 0.35)) {
                                proxy.scrollTo(newIdx, anchor: .center)
                            }
                        } else if newIdx < 0 && !state.lyrics.lines.isEmpty {
                            withAnimation(.easeInOut(duration: 0.35)) {
                                proxy.scrollTo(0, anchor: .top)
                            }
                        }
                    }
                    .onAppear {
                        let cur = activeLyricIndex
                        if cur >= 0 && cur < state.lyrics.lines.count {
                            proxy.scrollTo(cur, anchor: .center)
                        }
                    }
                }
            }
        }
    }


    /// Yingxia ripple: life 1.4s (LiquidGlass.rippleLife), then removed
    /// so no Timeline/Canvas survives once they are gone.
    private func addGlassRipple(at point: CGPoint) {
        let ripple = GlassRipple(point: point, start: Date())
        glassRipples = Array(glassRipples.filter { Date().timeIntervalSince($0.start) < LiquidGlass.rippleLife }.suffix(3)) + [ripple]
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            glassRipples.removeAll { $0.id == ripple.id }
        }
    }

    // MARK: - Yingxia skins （玻璃 / 录音室）, layout and colours copied from Yingxia's phone skins

    @ViewBuilder
    private func skinBackground(track: Track) -> some View {
        switch skin {
        case .standard:
            // NetEase heart-mode backdrop: muted grey-purple, lighter up top,
            // deepening toward the controls (not pure black).
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.30, green: 0.26, blue: 0.30),
                             Color(red: 0.22, green: 0.19, blue: 0.22),
                             Color(red: 0.16, green: 0.14, blue: 0.16)],
                    startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Color(red: 0.45, green: 0.38, blue: 0.44).opacity(0.55), .clear],
                               center: .init(x: 0.5, y: 0.18), startRadius: 0, endRadius: 520)
            }
            .ignoresSafeArea()
        case .glass:
            // Full-screen HD cover. GeometryReader here reported the
            // safe-area size, so the cover stopped at the status bar /
            // home indicator (black bars). Size it from the window bounds
            // instead; the liquid-glass canvas is the same full-screen
            // rect, so panelFrame (global) lines up with the scene.
            let screen = UIScreen.main.bounds.size
            GlassBackdropView(coverUrl: track.coverUrl,
                              width: screen.width,
                              height: screen.height)
                .equatable()
                .frame(width: screen.width, height: screen.height)
                .ignoresSafeArea()
                .onAppear { glassCanvasSize = screen }
        case .studio:
            // Ground lit from the top left (Yingxia StudioBackdrop).
            ZStack {
                Color(red: 0.925, green: 0.925, blue: 0.94)
                RadialGradient(colors: [.white.opacity(0.85), .white.opacity(0)],
                               center: .init(x: 0.3, y: 0.15), startRadius: 0, endRadius: 900)
                RadialGradient(colors: [Color(red: 0.86, green: 0.86, blue: 0.92).opacity(0.7), .clear],
                               center: .init(x: 0.85, y: 0.95), startRadius: 0, endRadius: 700)
            }
            .ignoresSafeArea()
        }
    }

    /// Glass: thick slab (radius 34) — clear glass above, near-black panel easing in below.
    /// Studio: raised white card. Standard: nothing.
    @ViewBuilder
    private var skinPanelBackground: some View {
        switch skin {
        case .standard:
            Color.clear
        case .glass:
            ZStack {
                // Real glass material on the clear pane (top), fading out
                // where the near-black panel takes over below — material
                // only composites over the already-rasterized backdrop.
                // Frosted glass: real material blur over the cover across
                // the whole slab (strongest up top), not just a clear pane.
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                                  .init(color: .black.opacity(0.75), location: 0.35),
                                                  .init(color: .black.opacity(0.45), location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(Color.black.opacity(0.82))
                    .mask(LinearGradient(stops: [.init(color: .black.opacity(0.18), location: 0),
                                                  .init(color: .black.opacity(0.28), location: 0.20),
                                                  .init(color: .black.opacity(0.55), location: 0.36),
                                                  .init(color: .black, location: 0.54)],
                                         startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.26), .white.opacity(0.06)],
                                                 startPoint: .top, endPoint: .bottom),
                                  lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.20), radius: 28, y: 14)
        case .studio:
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.995), Color(white: 0.965)],
                                     startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.07), radius: 16, y: 8)
                .shadow(color: .white.opacity(0.9), radius: 4, x: -2, y: -2)
        }
    }

    /// Glass clear-pane header: NOW PLAYING, album/format rows, Up Next (tap opens the queue).
    private func glassSlabHeader(track: Track) -> some View {
        let nextIndex = state.currentIndex + 1
        let next = state.queue.indices.contains(nextIndex) ? state.queue[nextIndex] : nil
        return VStack(alignment: .leading, spacing: 7) {
            Text("NOW PLAYING")
                .font(.system(size: 11, weight: .semibold)).tracking(1.6)
                .foregroundColor(.white.opacity(0.62))
            if !track.album.isEmpty && track.album != track.title {
                HStack(spacing: 10) {
                    Image(systemName: "opticaldisc").font(.system(size: 13, weight: .medium)).frame(width: 18)
                        .foregroundColor(.white.opacity(0.62))
                    Text(track.album).font(.system(size: 14)).lineLimit(1).truncationMode(.tail).foregroundColor(.white)
                }
            }
            if let badge = state.activeQualityBadge {
                HStack(spacing: 10) {
                    Image(systemName: "waveform").font(.system(size: 13, weight: .medium)).frame(width: 18)
                        .foregroundColor(.white.opacity(0.62))
                    Text(badge).font(.system(size: 14)).lineLimit(1).truncationMode(.tail).foregroundColor(.white)
                }
            }
            Button(action: onOpenQueue) {
                HStack(spacing: 10) {
                    Image(systemName: "list.bullet").font(.system(size: 13, weight: .semibold)).frame(width: 18)
                        .foregroundColor(.white.opacity(0.62))
                    Text("接下来").font(.system(size: 14, weight: .semibold)).foregroundColor(.white).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    Text(next?.title ?? "没有下一首").font(.system(size: 14)).lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundColor(.white.opacity(0.62))
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.62))
                }
                .frame(height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("播放队列")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Glass lyrics: 4 lines, current 18 white, others 15 white 0.68, bottom fade (Yingxia).
    private var glassLyricLines: some View {
        let idx = activeLyricIndex
        let start = max(0, idx - 1)
        let lines = Array(state.lyrics.lines.dropFirst(start).prefix(4))
        return VStack(alignment: .leading, spacing: 9) {
            if lines.isEmpty {
                Text(state.isLoadingLyrics ? "Loading…" : "No Lyrics")
                    .font(.system(size: 15)).foregroundColor(.white.opacity(0.68))
            } else {
                ForEach(Array(lines.enumerated()), id: \.offset) { offset, line in
                    let isActive = start + offset == idx
                    Text(line.text.isEmpty ? "♪" : line.text)
                        .font(.system(size: isActive ? 18 : 15, weight: isActive ? .semibold : .regular))
                        .foregroundColor(isActive ? .white : .white.opacity(0.68))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { onSeek(line.timeMs) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .mask(LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
    }

    private func studioStatusText(track: Track) -> String {
        let nextIndex = state.currentIndex + 1
        let total = Double(max(progress.durationMs, state.durationMs, track.durationMs, 1))
        let remaining = FormatUtils.formatTimeMs(Int64(max(0, total - Double(progress.positionMs))))
        if state.queue.indices.contains(nextIndex) {
            return "Next song in \(remaining)"
        }
        return "Ends in \(remaining)"
    }

    /// Studio waveform card: 178 high, radius 26, padding 14, 2 lyric lines over dot wave.
    private func studioWaveformCard(track: Track, fraction: Double, showLyricLines: Bool = true) -> some View {
        let idx = activeLyricIndex
        let start = max(0, idx - 1)
        let lines = Array(state.lyrics.lines.dropFirst(start).prefix(2))
        return VStack(alignment: .leading, spacing: 2) {
            if showLyricLines {
            VStack(alignment: .leading, spacing: 8) {
                if lines.isEmpty {
                    Text(track.album.isEmpty ? "No Lyrics" : track.album)
                        .font(.system(size: 13)).foregroundColor(Color(white: 0.55)).lineLimit(1)
                } else {
                    ForEach(Array(lines.enumerated()), id: \.offset) { offset, line in
                        let isActive = start + offset == idx
                        Text(line.text.isEmpty ? "♪" : line.text)
                            .font(.system(size: isActive ? 16 : 13, weight: isActive ? .semibold : .regular))
                            .foregroundColor(isActive ? ink : Color(white: 0.55))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { onSeek(line.timeMs) }
                    }
                }
            }
            .frame(height: 70, alignment: .top)
            .clipped()
            }
            GeometryReader { geo in
                StudioDotWave(progress: fraction, isPlaying: state.isPlaying)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                        let total = Double(max(progress.durationMs, state.durationMs, track.durationMs, 1))
                        let f = min(max(Double(value.location.x / max(geo.size.width, 1)), 0), 1)
                        onSeek(Int64(f * total))
                    })
            }
            .frame(minHeight: 40, maxHeight: .infinity)
        }
        .padding(14)
        .frame(height: showLyricLines ? 178 : 92)
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.995), Color(white: 0.965)],
                                     startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.07), radius: 16, y: 8)
                .shadow(color: .white.opacity(0.9), radius: 4, x: -2, y: -2)
        }
    }

    /// Studio mode cards: Heart Mode and Repeat, red switches on raised cards (Yingxia Studio modes).
    private func studioModeCards(track: Track) -> some View {
        let nextIndex = state.currentIndex + 1
        let next = state.queue.indices.contains(nextIndex) ? state.queue[nextIndex] : nil
        return HStack(spacing: 10) {
            studioModeCard(symbol: "heart", title: "心动", on: state.heartModeEnabled,
                           detail: next?.title ?? "没有下一首", action: onToggleHeartMode)
            studioModeCard(symbol: state.repeatMode.sfSymbol, title: "循环",
                           on: state.repeatMode != .sequential, detail: state.repeatMode.label,
                           action: onCycleRepeat)
        }
    }

    private func studioModeCard(symbol: String, title: String, on: Bool, detail: String,
                                action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Label(title, systemImage: symbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color(white: 0.4)).lineLimit(1)
                    .padding(.horizontal, 9).frame(height: 24)
                    .background {
                        Capsule().fill(Color(white: 0.95))
                            .overlay { Capsule().strokeBorder(Color(white: 0.82), lineWidth: 0.5) }
                    }
                Spacer(minLength: 0)
                Button(action: action) {
                    Capsule()
                        .fill(on ? skinRed : Color(white: 0.84))
                        .frame(width: 44, height: 26)
                        .overlay(alignment: on ? .trailing : .leading) {
                            Circle().fill(.white).padding(3)
                                .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                        }
                        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: on)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel(title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Text(detail).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.tail).foregroundColor(ink)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.995), Color(white: 0.965)],
                                     startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.07), radius: 16, y: 8)
                .shadow(color: .white.opacity(0.9), radius: 4, x: -2, y: -2)
        }
    }

    @ViewBuilder
    private func skinStageArtwork(track: Track, size: CGFloat) -> some View {
        switch skin {
        case .standard:
            NetEaseVinylView(url: track.coverUrl, size: size, isPlaying: state.isPlaying)
        case .glass:
            Color.clear.frame(width: size, height: size)
        case .studio:
            StudioDeckView(url: track.coverUrl, size: size, isPlaying: state.isPlaying,
                           progress: studioProgress)
        }
    }

    private var studioProgress: Double {
        let total = Double(max(progress.durationMs, state.durationMs, 1))
        return min(1, max(0, Double(progress.positionMs) / total))
    }

    private func providerPillText(for track: Track) -> String {
        let base = state.activeProviderName ?? track.source.displayName
        if let badge = state.activeQualityBadge {
            return "\(base) · \(badge)"
        }
        return base
    }
}

private struct PlayerArtistAlbumRow: View, Equatable {
    var isLightSkin: Bool = false
    let trackTitle: String
    let rawArtist: String
    let structuredArtists: [String]
    let album: String
    let onArtistClick: (String) -> Void
    let onOpenArtistPicker: ([String]) -> Void

    @Environment(\.legibilityWeight) private var legibilityWeight
    @State private var availableWidth: CGFloat = 0

    private func inkDim(_ opacity: Double) -> Color {
        // NOTE: the dark-skin branch must be Color.white, never inkDim(opacity)
        // (that was an unconditional self-recursion: opening the player in the
        // standard/glass skins froze the app once the artist row measured).
        isLightSkin
            ? Color(red: 0.07, green: 0.07, blue: 0.07).opacity(opacity)
            : Color.white.opacity(opacity)
    }

    static func == (lhs: PlayerArtistAlbumRow, rhs: PlayerArtistAlbumRow) -> Bool {
        lhs.isLightSkin == rhs.isLightSkin &&
            lhs.trackTitle == rhs.trackTitle &&
            lhs.rawArtist == rhs.rawArtist &&
            lhs.structuredArtists == rhs.structuredArtists &&
            lhs.album == rhs.album
    }

    private func fontMetrics(size: CGFloat, weight: UIFont.Weight) -> UIFont {
        let adjusted: UIFont.Weight = legibilityWeight == .bold ? .bold : weight
        return UIFont.systemFont(ofSize: size, weight: adjusted)
    }

    private func measureWidth(_ text: String, size: CGFloat, weight: UIFont.Weight) -> Double {
        let font = fontMetrics(size: size, weight: weight)
        let measured = (text as NSString).size(withAttributes: [.font: font])
        return ceil(Double(measured.width))
    }

    var body: some View {
        let artists = ArtistParser.extractArtists(rawArtist: rawArtist, structuredArtists: structuredArtists)
        let trimmedAlbum = album
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        ZStack(alignment: .leading) {
            if artists.isEmpty {
                let displayArtist = ArtistParser.fallbackDisplayName(rawArtist)
                Text(trimmedAlbum.isEmpty ? displayArtist : "\(displayArtist) · \(trimmedAlbum)")
                    .font(.system(size: 14))
                    .foregroundColor(inkDim(0.62))
                    .lineLimit(1)
            } else if availableWidth <= 1 {
                Color.clear.frame(height: 28)
            } else {
                measuredRow(artists: artists, trimmedAlbum: trimmedAlbum, effectiveWidth: Double(availableWidth))
            }
        }
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        if abs(availableWidth - geo.size.width) > 0.5 {
                            availableWidth = geo.size.width
                        }
                    }
                    .onChange(of: geo.size.width) { newWidth in
                        if abs(availableWidth - newWidth) > 0.5 {
                            availableWidth = newWidth
                        }
                    }
            }
        )
    }

    @ViewBuilder
    private func measuredRow(artists: [String], trimmedAlbum: String, effectiveWidth: Double) -> some View {
        let singleChevronW: Double = 14.0
        let chipChromeW: Double = 18.0
        let minChipW: Double = 34.0
        let chipGapW: Double = 6.0
        let badgeChromeW: Double = 32.0
        let albumDisplayText = artists.count == 1 ? " · \(trimmedAlbum)" : "· \(trimmedAlbum)"
        let albumFullW: Double = trimmedAlbum.isEmpty
            ? 0
            : (measureWidth(albumDisplayText, size: 14, weight: .regular) + 2)
        let minAlbumDisplayW: Double = max(
            measureWidth(artists.count == 1 ? " · 专辑…" : "· 专辑…", size: 14, weight: .regular) + 2,
            54.0
        )
        let minTruncatedArtistW: Double = artists.count == 1
            ? max(measureWidth("歌手…", size: 14.5, weight: .medium) + 2, 54.0)
            : max(measureWidth("歌手…", size: 13.5, weight: .medium) + chipChromeW, 64.0)

        let plan = ArtistRowLayoutPlanner.plan(
            artistCount: artists.count,
            maxWidth: effectiveWidth,
            artistWidthAt: { idx in
                let name = artists[idx]
                if artists.count == 1 {
                    return measureWidth(name, size: 14.5, weight: .medium) + 2
                } else {
                    let textW = measureWidth(name, size: 13.5, weight: .medium)
                    return max(textW + chipChromeW, minChipW)
                }
            },
            separatorWidth: chipGapW,
            singleArtistChevronWidth: singleChevronW,
            overflowBadgeWidthForHidden: { hidden in
                measureWidth("+\(hidden)", size: 12, weight: .semibold) + badgeChromeW
            },
            albumFullWidth: albumFullW,
            minAlbumDisplayWidth: minAlbumDisplayW,
            minTruncatedArtistWidth: minTruncatedArtistW,
            albumLeadingGap: artists.count >= 2 ? chipGapW : 0
        )

        if artists.count == 1 {
            let singleArtist = artists[0]
            let artistCap: CGFloat? = plan.singleArtistMaxWidth.map { CGFloat($0) }

            HStack(spacing: 0) {
                Button {
                    onArtistClick(singleArtist)
                } label: {
                    HStack(spacing: 2) {
                        Text(singleArtist)
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundColor(inkDim(0.88))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(inkDim(0.58))
                            .fixedSize()
                    }
                    .padding(.vertical, 5)
                    .padding(.trailing, 4)
                    .frame(minWidth: 34, maxWidth: artistCap, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle())
                .layoutPriority(1)
                .accessibilityLabel("搜索歌手 \(singleArtist)")

                if plan.showAlbum && !trimmedAlbum.isEmpty {
                    Text(" · \(trimmedAlbum)")
                        .font(.system(size: 14))
                        .foregroundColor(inkDim(0.52))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        } else if plan.showCompactSummaryOnly {
            Button {
                onOpenArtistPicker(artists)
            } label: {
                HStack(spacing: 3) {
                    Text("共 \(artists.count) 位歌手")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(inkDim(0.92))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(inkDim(0.72))
                        .fixedSize()
                }
                .padding(.leading, 10)
                .padding(.trailing, 7)
                .padding(.vertical, 4)
                .background(inkDim(0.16))
                .clipShape(Capsule())
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("查看全部 \(artists.count) 位歌手")
        } else {
            let visibleArtists = Array(artists.prefix(plan.visibleCount))
            HStack(spacing: 6) {
                ForEach(visibleArtists, id: \.self) { artistName in
                    let isTruncatedFirst = plan.truncateSingleVisibleArtist && artistName == visibleArtists.first
                    Button {
                        onArtistClick(artistName)
                    } label: {
                        Text(artistName)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundColor(inkDim(0.90))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .frame(minWidth: 34)
                            .background(inkDim(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableButtonStyle())
                    .layoutPriority(isTruncatedFirst ? 0 : 1)
                    .accessibilityLabel("搜索歌手 \(artistName)")
                }

                if plan.hiddenCount > 0 {
                    Button {
                        onOpenArtistPicker(artists)
                    } label: {
                        HStack(spacing: 2) {
                            Text("+\(plan.hiddenCount)")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(inkDim(0.92))
                                .lineLimit(1)
                                .fixedSize()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundColor(inkDim(0.72))
                                .fixedSize()
                        }
                        .padding(.leading, 10)
                        .padding(.trailing, 6)
                        .padding(.vertical, 4)
                        .background(inkDim(0.17))
                        .clipShape(Capsule())
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableButtonStyle())
                    .layoutPriority(2)
                    .accessibilityLabel("展开查看全部 \(artists.count) 位歌手")
                } else if plan.showAlbum && !trimmedAlbum.isEmpty {
                    Text("· \(trimmedAlbum)")
                        .font(.system(size: 14))
                        .foregroundColor(inkDim(0.52))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
    }
}

private struct ArtistPickerSheetView: View {
    let data: ArtistPickerData
    let onSelectArtist: (String) -> Void

    @Environment(\.lxPalette) private var lx

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("选择歌手搜索")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(lx.textPrimary)
                    Text(data.album.isEmpty ? "《\(data.trackTitle)》" : "《\(data.trackTitle)》 · \(data.album)")
                        .font(.system(size: 13))
                        .foregroundColor(lx.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text("共 \(data.artists.count) 位")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(lx.accent)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(lx.accentSoft)
                    .clipShape(Capsule())
                    .layoutPriority(1)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)

            Divider().overlay(lx.hairline)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(data.artists.enumerated()), id: \.offset) { _, artistName in
                        Button {
                            onSelectArtist(artistName)
                        } label: {
                            HStack(spacing: 13) {
                                ZStack {
                                    Circle()
                                        .fill(lx.accentSoft)
                                        .frame(width: 36, height: 36)
                                    Image(systemName: "person.fill")
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundColor(lx.accent)
                                }
                                Text(artistName)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundColor(lx.textPrimary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundColor(lx.textTertiary)
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableButtonStyle())
                        .accessibilityLabel("搜索歌手 \(artistName)")
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .background(lx.surfaceElevated.ignoresSafeArea())
    }
}

private struct QualityAndSourceSheetView: View {
    let track: Track
    let preferredQuality: AudioQuality
    let activeQualityBadge: String?
    let activeProviderName: String?
    let activeStreamSourceId: String?
    let readySources: [UserApiSource]
    let onSelectQuality: (AudioQuality) -> Void
    let onSelectSource: (String) -> Void
    let onSwitchAlternateSource: () -> Void

    @Environment(\.lxPalette) private var lx

    private func isCurrentQuality(_ q: AudioQuality) -> Bool {
        if let badge = activeQualityBadge?.split(separator: "·").first.map({ String($0).trimmingCharacters(in: .whitespaces) }),
           AudioQuality.allCases.contains(where: { $0.badge.caseInsensitiveCompare(badge) == .orderedSame }) {
            return q.badge.caseInsensitiveCompare(badge) == .orderedSame
        }
        return q == preferredQuality
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text("切换音质")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(lx.textPrimary)
                    .padding(.bottom, 4)

                ForEach(Array(AudioQuality.allCases.reversed())) { q in
                    let isCurrent = isCurrentQuality(q)
                    Button {
                        onSelectQuality(q)
                    } label: {
                        HStack {
                            Text(q.label)
                                .font(.system(size: 15, weight: isCurrent ? .semibold : .regular))
                                .foregroundColor(isCurrent ? lx.accent : lx.textPrimary)
                            Spacer()
                            HStack(spacing: 8) {
                                Text(q.badge)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(isCurrent ? lx.accent : lx.textSecondary)
                                if isCurrent {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(lx.accent)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(isCurrent ? lx.accentSoft : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableButtonStyle())
                }

                if !track.isLocal && !readySources.isEmpty {
                    Divider()
                        .overlay(lx.hairline)
                        .padding(.vertical, 8)

                    Text("切换音源")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(lx.textPrimary)
                        .padding(.bottom, 2)

                    Button {
                        onSwitchAlternateSource()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(lx.accent)
                            Text("自动换源重试（切换其他音源/平台）")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(lx.textPrimary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(lx.textTertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(lx.hairline.opacity(0.45))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableButtonStyle())
                    .padding(.bottom, 4)

                    ForEach(readySources) { src in
                        let isActive = (activeStreamSourceId == src.id) ||
                            (activeStreamSourceId == nil && activeProviderName == src.name)
                        Button {
                            onSelectSource(src.id)
                        } label: {
                            HStack(spacing: 8) {
                                Text(src.name)
                                    .font(.system(size: 15, weight: isActive ? .semibold : .regular))
                                    .foregroundColor(isActive ? lx.accent : lx.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                if let ms = src.latencyMs {
                                    Text("\(ms)ms")
                                        .font(.system(size: 12))
                                        .foregroundColor(isActive ? lx.accent : lx.textTertiary)
                                }
                                if isActive {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(lx.accent)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(isActive ? lx.accentSoft : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableButtonStyle())
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 28)
        }
        .background(lx.surfaceElevated.ignoresSafeArea())
    }
}


/// NetEase-style vinyl record: circular cover inside a grooved black disc,
/// rotating slowly while playing and freezing in place when paused.
private struct VinylArtworkView: View {
    let url: String?
    let size: CGFloat
    let isPlaying: Bool

    @State private var frozenAngle: Double = 0
    @State private var playStartDate: Date?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying)) { timeline in
            let angle = currentAngle(at: timeline.date)
            ZStack {
                Circle()
                    .fill(Color.black.opacity(0.92))
                ForEach(0..<5, id: \.self) { ring in
                    Circle()
                        .stroke(Color.white.opacity(0.07), lineWidth: 1)
                        .padding(CGFloat(ring) * size * 0.045 + size * 0.02)
                }
                AlbumArtworkView(
                    url: url,
                    size: size * 0.72,
                    cornerRadius: size * 0.36,
                    isThumbnail: false
                )
                Circle()
                    .fill(Color.white.opacity(0.85))
                    .frame(width: size * 0.035, height: size * 0.035)
            }
            .frame(width: size, height: size)
            .rotationEffect(.degrees(angle))
        }
        .frame(width: size, height: size)
        .onChange(of: isPlaying) { playing in
            if playing {
                playStartDate = Date()
            } else {
                frozenAngle = currentAngle(at: Date())
                playStartDate = nil
            }
        }
        .onAppear {
            if isPlaying { playStartDate = Date() }
        }
    }

    private func currentAngle(at date: Date) -> Double {
        guard isPlaying, let start = playStartDate else { return frozenAngle }
        // One revolution every 20 seconds.
        return frozenAngle + date.timeIntervalSince(start) * 18.0
    }
}



/// Yingxia MusicScrubber: capsule track 7pt (12 dragging), white fill, no thumb.
/// One glass tap ripple. Bounded: max 3 alive, 1.3s lifetime, 30fps Canvas
/// with no blur — and the layer only exists while ripples are non-empty.
private struct GlassRipple: Identifiable {
    let id = UUID()
    let point: CGPoint
    let start: Date
}

/// Yingxia MusicGlassPhone rings, parameters copied verbatim:
/// fade = (1 - age/1.4)^2, radius = age * 420, strokes white 0.05*fade
/// lineWidth 18 + white 0.14*fade lineWidth 1, blur 1.5. The refraction
/// itself is LiquidGlass.metal, ported from Yingxia.
private struct GlassRippleLayer: View {
    let ripples: [GlassRipple]
    let origin: CGPoint

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
            Canvas { context, _ in
                for ripple in ripples {
                    let age = timeline.date.timeIntervalSince(ripple.start)
                    guard age >= 0, age < LiquidGlass.rippleLife else { continue }
                    let fade = pow(1 - age / LiquidGlass.rippleLife, 2)
                    let radius = CGFloat(age) * LiquidGlass.rippleSpeed
                    let point = CGPoint(x: ripple.point.x - origin.x, y: ripple.point.y - origin.y)
                    let ring = Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius,
                                                      width: radius * 2, height: radius * 2))
                    context.stroke(ring, with: .color(.white.opacity(0.05 * fade)), lineWidth: 18)
                    context.stroke(ring, with: .color(.white.opacity(0.14 * fade)), lineWidth: 1)
                }
            }
            .blur(radius: 1.5)
        }
    }
}

/// Glass slab via Yingxia's LiquidGlass (ported LiquidGlass.swift/.metal):
/// scene redrawn inside the lens, rim refraction + ripple wave in Metal,
/// dark panel easing in below (Yingxia controlPane mask 0 / 0.16 / 0.32).
private struct GlassPanelModifier<Fallback: View>: ViewModifier {
    let skin: PlayerSkinStyle
    let track: Track
    let panelFrame: CGRect
    let canvasSize: CGSize
    let ripples: [GlassRipple]
    let isPlaying: Bool
    @ViewBuilder let fallback: () -> Fallback

    func body(content: Content) -> some View {
        if skin == .glass, panelFrame.width > 0, canvasSize.width > 0 {
            // Timeline only while a ripple lives (Yingxia pauses it otherwise),
            // so the Metal wave ages smoothly without constant redraws.
            if ripples.isEmpty {
                slab(content, at: Date())
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                    slab(content, at: timeline.date)
                }
            }
        } else {
            content.background { fallback() }
        }
    }

    private func slab(_ content: Content, at date: Date) -> some View {
            let waves: [Float] = ripples.flatMap { ripple in
                [Float(ripple.point.x - panelFrame.minX),
                 Float(ripple.point.y - panelFrame.minY),
                 Float(date.timeIntervalSince(ripple.start))]
            }
            return content
                .background {
                    ZStack {
                        // Frosted glass under the liquid-glass lens: material
                        // blur + a dark tint easing in, cover still visible.
                        RoundedRectangle(cornerRadius: 34, style: .circular)
                            .fill(.ultraThinMaterial)
                        RoundedRectangle(cornerRadius: 34, style: .circular)
                            .fill(Color.black.opacity(0.82))
                            .mask(LinearGradient(stops: [.init(color: .black.opacity(0.18), location: 0),
                                                          .init(color: .black.opacity(0.28), location: 0.20),
                                                          .init(color: .black.opacity(0.55), location: 0.36),
                                                          .init(color: .black, location: 0.54)],
                                                 startPoint: .top, endPoint: .bottom))
                    }
                }
                .liquidGlass(LiquidGlassLook.unread(dark: true, lastInk: nil),
                             scene: GlassBackdropView(coverUrl: track.coverUrl,
                                                      width: canvasSize.width,
                                                      height: canvasSize.height),
                             canvas: canvasSize,
                             frame: CGRect(x: panelFrame.minX, y: panelFrame.minY,
                                           width: panelFrame.width, height: panelFrame.height),
                             radius: 34, tint: 1, ripples: waves)
                .overlay {
                    // Yingxia GlassDotField across the dark panel, fading
                    // in below the clear glass and out above the lyrics.
                    GlassDotField(isPlaying: isPlaying)
                        .opacity(0.45)
                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0.12),
                                                      .init(color: .black, location: 0.35),
                                                      .init(color: .black, location: 0.72),
                                                      .init(color: .clear, location: 0.92)],
                                             startPoint: .top, endPoint: .bottom))
                        .clipShape(RoundedRectangle(cornerRadius: 34, style: .circular))
                        .allowsHitTesting(false)
                }
                .overlay {
                    if !ripples.isEmpty {
                        GlassRippleLayer(ripples: ripples, origin: panelFrame.origin)
                            .clipShape(RoundedRectangle(cornerRadius: 34, style: .circular))
                            .allowsHitTesting(false)
                    }
                }
    }
}

/// Glass backdrop: blurred thumbnail cover, rasterized once via drawingGroup.
/// Equatable on (cover, size) so progress ticks never re-blur it.
private struct GlassBackdropView: View, Equatable {
    let coverUrl: String?
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        // Full-screen cover, like the preview: the HD artwork fills the
        // whole screen (scaled to fill, sides cropped) instead of sitting
        // as a square across the top over a blurred copy — that square's
        // edges were the unnatural top transition. Only a soft darkening
        // at the very top (header legibility) and toward the bottom
        // (panel blend) sits over it; no hard-edged layer anywhere.
        ZStack {
            Color.black
            AlbumArtworkView(url: coverUrl, size: max(width, height),
                             cornerRadius: 0, isThumbnail: false)
                .frame(width: width, height: height)
                .clipped()
            LinearGradient(stops: [.init(color: .black.opacity(0.38), location: 0),
                                   .init(color: .clear, location: 0.18),
                                   .init(color: .clear, location: 0.55),
                                   .init(color: .black.opacity(0.45), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .frame(width: width, height: height)
        .clipped()
        .drawingGroup(opaque: true)
    }
}

private struct GlassScrubber: View {
    let fraction: Double
    let isDragging: Bool
    let onScrub: (Double) -> Void
    let onCommit: () -> Void
    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let height: CGFloat = isDragging ? 12 : 7
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.22)).frame(height: height)
                Capsule().fill(Color.white.opacity(isDragging ? 1.0 : 0.78))
                    .frame(width: width * CGFloat(min(max(fraction, 0), 1)), height: height)
                    .clipShape(Capsule())
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.15), value: isDragging)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { onScrub(min(max(Double($0.location.x / width), 0), 1)) }
                .onEnded { _ in onCommit() })
        }
        .frame(height: 22)
        .accessibilityLabel("播放进度")
    }
}

/// Hairline progress bar with a small dot thumb (NetEase heart mode), drag to seek.
private struct ThinProgressBar: View {
    let fraction: Double
    let onScrub: (Double) -> Void
    let onCommit: () -> Void

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let x = width * CGFloat(min(max(fraction, 0), 1))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.22)).frame(height: 2)
                Capsule().fill(Color.white.opacity(0.85)).frame(width: x, height: 2)
                Circle().fill(Color.white)
                    .frame(width: 8, height: 8)
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .offset(x: min(max(x - 4, 0), width - 8))
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        onScrub(min(max(Double(value.location.x / width), 0), 1))
                    }
                    .onEnded { _ in onCommit() }
            )
        }
        .frame(height: 28)
        .accessibilityLabel("播放进度")
    }
}


/// Standard skin, NetEase heart-mode look: vinyl disc with a pale outer rim and a
/// white tonearm dropping onto the record while playing, lifting off when paused.
private struct NetEaseVinylView: View {
    let url: String?
    let size: CGFloat
    let isPlaying: Bool

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.10), lineWidth: size * 0.035)
                .frame(width: size * 1.015, height: size * 1.015)
                .offset(y: size * 0.11)
            VinylArtworkView(url: url, size: size, isPlaying: isPlaying)
                .offset(y: size * 0.11)
            tonearm
            // Pivot base stays put while the arm swings around it.
            ZStack {
                Circle().fill(Color.black.opacity(0.35))
                    .frame(width: size * 0.085, height: size * 0.085)
                Circle().fill(Color.white)
                    .frame(width: size * 0.045, height: size * 0.045)
                Circle().fill(Color(white: 0.75))
                    .frame(width: size * 0.016, height: size * 0.016)
            }
            .position(x: size * 0.54, y: size * 0.045)
        }
        .frame(width: size, height: size * 1.22)
    }

    private var tonearm: some View {
        ZStack {
            Path { path in
                path.move(to: CGPoint(x: size * 0.54, y: size * 0.045))
                path.addQuadCurve(
                    to: CGPoint(x: size * 0.795, y: size * 0.335),
                    control: CGPoint(x: size * 0.585, y: size * 0.30))
            }
            .stroke(Color.white, style: StrokeStyle(lineWidth: max(3, size * 0.016), lineCap: .round))
            .shadow(color: .black.opacity(0.35), radius: 3, x: 1, y: 2)
            // Headshell at the needle end.
            Capsule()
                .fill(Color.white)
                .frame(width: size * 0.035, height: size * 0.11)
                .shadow(color: .black.opacity(0.35), radius: 3, x: 1, y: 2)
                .rotationEffect(.degrees(38))
                .position(x: size * 0.81, y: size * 0.36)
        }
        .frame(width: size, height: size * 1.22)
        .rotationEffect(.degrees(isPlaying ? 0 : -24),
                        anchor: UnitPoint(x: 0.54, y: 0.045 / 1.22))
        .animation(.spring(response: 0.55, dampingFraction: 0.78), value: isPlaying)
        .allowsHitTesting(false)
    }
}


/// Yingxia Studio turntable: white square body, cover as the record with red label,
/// tonearm turning from outer to inner groove through the song, dot-wave progress beneath.
private struct StudioDeckView: View {
    let url: String?
    let size: CGFloat
    let isPlaying: Bool
    let progress: Double

    var body: some View {
        VStack(spacing: 14) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.995), Color(white: 0.965)],
                                         startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.07), radius: 16, y: 8)
                    .shadow(color: .white.opacity(0.9), radius: 4, x: -2, y: -2)
                VinylArtworkView(url: url, size: size * 0.523, isPlaying: isPlaying)
                    .overlay {
                        Circle()
                            .fill(Color(red: 0.93, green: 0.2, blue: 0.2))
                            .frame(width: size * 0.09, height: size * 0.09)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Tonearm on its base, sweeping inward with progress.
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [.white, Color(white: 0.93)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: size * 0.13, height: size * 0.13)
                        .shadow(color: .black.opacity(0.12), radius: 6, x: 2, y: 4)
                    Capsule()
                        .fill(Color(white: 0.98))
                        .frame(width: 5, height: size * 0.42)
                        .shadow(color: .black.opacity(0.18), radius: 3, x: 2, y: 2)
                        .offset(y: size * 0.21)
                        .rotationEffect(.degrees(18 + progress * 22), anchor: .top)
                }
                .padding(size * 0.05)
            }
            .frame(width: size, height: size)
        }
    }
}

/// The song as a wave of dots (Yingxia Studio): played dots in ink, the rest light grey,
/// rippling while playing, a flat line of dots while paused.
private struct StudioDotWave: View {
    let progress: Double
    let isPlaying: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying)) { context in
            Canvas { ctx, canvasSize in
                let pitch: CGFloat = 7
                let cols = max(1, Int(canvasSize.width / pitch))
                let rows = max(1, Int(canvasSize.height / pitch))
                let middle = Double(rows - 1) / 2
                let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
                for col in 0..<cols {
                    let x = cols > 1 ? Double(col) / Double(cols - 1) : 0.5
                    let taper = pow(sin(.pi * x), 0.6)
                    let ripple = 0.5 + 0.5 * sin(x * 18 - t * 4)
                    let loud = isPlaying ? 0.55 : 0.0
                    let reach = max(0.5, loud * taper * (0.2 + 0.6 * 0.5 + 0.5 * ripple) * (middle + 0.5) * 1.45)
                    for row in 0..<rows {
                        let off = abs(Double(row) - middle)
                        let inside = min(1, max(0, reach - off + 0.5))
                        guard inside > 0.05 else { continue }
                        let played = x <= progress
                        let alpha = inside * (0.6 + 0.4 * (1 - off / max(middle, 1)))
                        let rect = CGRect(x: CGFloat(col) * pitch + 1.5, y: CGFloat(row) * pitch + 1.5,
                                          width: 3.2, height: 3.2)
                        ctx.fill(Path(ellipseIn: rect),
                                 with: .color((played ? Color(white: 0.07) : Color(white: 0.8)).opacity(alpha)))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}



/// Yingxia GlassDotField: a field of dots rippling while playing,
/// still when paused. Bounded grid, 30fps, paused timeline when idle.
private struct GlassDotField: View {
    let isPlaying: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying)) { timeline in
            Canvas { ctx, size in
                let pitch: CGFloat = 16
                let cols = max(1, Int(size.width / pitch))
                let rows = max(1, Int(size.height / pitch))
                let t = timeline.date.timeIntervalSinceReferenceDate
                for col in 0..<cols {
                    for row in 0..<rows {
                        let x = CGFloat(col) * pitch + pitch / 2
                        let y = CGFloat(row) * pitch + pitch / 2
                        let wave = isPlaying
                            ? 0.5 + 0.5 * sin(Double(col) * 0.55 + Double(row) * 0.35 - t * 3.2)
                            : 0.35
                        let r = 1.1 + 1.5 * wave
                        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                                 with: .color(.white.opacity(0.10 + 0.35 * wave)))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}
