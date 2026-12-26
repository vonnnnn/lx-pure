import SwiftUI

// MARK: - Yingxia lyrics extras (ported look, LXPure data)
//
// Ported from Yingxia (~/workspace/yingxia-src/App):
//   - MusicWordLyrics.swift      word-by-word sweep: dim base at 0.32 opacity,
//                                feathered gradient edge, current syllable lifts
//                                0.045 * fontSize with a 0.1 * fontSize glow.
//   - MusicLyricsLook.swift      one shared look read by every lyrics view.
//   - MusicLyricsSettings.swift  settings form with a live preview (base 22pt,
//                                dark gradient card, 3.6s looping sung line).
//   - MusicFloatingLyrics.swift  floating line: bold, next line at 0.72 size,
//                                dark outline shadows, 0.25s line-change fade.
//
// Adapted to LXPure: LyricLine has no per-word timing, romanization or singer
// agent, so the sweep is interpolated per character across the line's duration
// (see WordLyricsView) and the romanization toggle is stored but has no data
// to show yet. Nothing here edits existing files; wire it up from
// FullPlayerView / SettingsView when ready.

// MARK: - Alignment

/// Lyrics alignment (Yingxia's MusicLyricAlignment, minus duet-side logic:
/// LXPure lines carry no singer agent).
enum LyricsTextAlignment: String, CaseIterable, Identifiable {
    case leading, center, trailing

    var id: String { rawValue }

    var title: String {
        switch self {
        case .leading: return "左对齐"
        case .center: return "居中"
        case .trailing: return "右对齐"
        }
    }

    var horizontal: HorizontalAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var frame: Alignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var text: TextAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

// MARK: - Look (settings snapshot)

/// Plain-value snapshot of the lyrics look, for non-view readers.
/// Views should prefer @AppStorage with LyricsLookStore.Keys so they refresh
/// live when the settings change; `LyricsLook.current` reads the same defaults.
struct LyricsLook: Equatable {
    /// Active-line point size. Inactive lines render at 17/22 of this and
    /// translations at 14/22, matching FullPlayerView's current lyrics stage.
    var fontSize: Double = 22
    var alignment: LyricsTextAlignment = .leading
    var showsRomanization: Bool = false
    var showsTranslation: Bool = true
    var wordByWord: Bool = true
    var floatingEnabled: Bool = false

    static let standard = LyricsLook()

    static var current: LyricsLook {
        let defaults = UserDefaults.standard
        var look = LyricsLook.standard
        if defaults.object(forKey: LyricsLookStore.Keys.fontSize) != nil {
            look.fontSize = defaults.double(forKey: LyricsLookStore.Keys.fontSize)
        }
        if let raw = defaults.string(forKey: LyricsLookStore.Keys.alignment),
           let alignment = LyricsTextAlignment(rawValue: raw) {
            look.alignment = alignment
        }
        if defaults.object(forKey: LyricsLookStore.Keys.showsRomanization) != nil {
            look.showsRomanization = defaults.bool(forKey: LyricsLookStore.Keys.showsRomanization)
        }
        if defaults.object(forKey: LyricsLookStore.Keys.showsTranslation) != nil {
            look.showsTranslation = defaults.bool(forKey: LyricsLookStore.Keys.showsTranslation)
        }
        if defaults.object(forKey: LyricsLookStore.Keys.wordByWord) != nil {
            look.wordByWord = defaults.bool(forKey: LyricsLookStore.Keys.wordByWord)
        }
        if defaults.object(forKey: LyricsLookStore.Keys.floatingEnabled) != nil {
            look.floatingEnabled = defaults.bool(forKey: LyricsLookStore.Keys.floatingEnabled)
        }
        return look
    }

    var activeFontSize: CGFloat { CGFloat(fontSize) }
    var inactiveFontSize: CGFloat { CGFloat(fontSize) * 17 / 22 }
    var auxiliaryFontSize: CGFloat { CGFloat(fontSize) * 14 / 22 }
    /// Yingxia preview/stage line spacing: 0.8 * font size (18 at 22pt stage).
    var lineSpacing: CGFloat { CGFloat(fontSize) * 0.8 }
}

/// Shared store backed by @AppStorage. Views in this file bind their own
/// @AppStorage to the same keys, so a change in LyricsLookSettingsView shows
/// at once in the player (Yingxia's MusicLyricsLook behaviour).
final class LyricsLookStore: ObservableObject {
    static let shared = LyricsLookStore()

    enum Keys {
        static let fontSize = "lx.lyrics.fontSize"
        static let alignment = "lx.lyrics.alignment"
        static let showsRomanization = "lx.lyrics.showsRomanization"
        static let showsTranslation = "lx.lyrics.showsTranslation"
        static let wordByWord = "lx.lyrics.wordByWord"
        static let floatingEnabled = "lx.lyrics.floatingEnabled"
    }

    @AppStorage(Keys.fontSize) var fontSize: Double = LyricsLook.standard.fontSize
    @AppStorage(Keys.alignment) var alignmentRaw: String = LyricsLook.standard.alignment.rawValue
    @AppStorage(Keys.showsRomanization) var showsRomanization: Bool = LyricsLook.standard.showsRomanization
    @AppStorage(Keys.showsTranslation) var showsTranslation: Bool = LyricsLook.standard.showsTranslation
    @AppStorage(Keys.wordByWord) var wordByWord: Bool = LyricsLook.standard.wordByWord
    @AppStorage(Keys.floatingEnabled) var floatingEnabled: Bool = LyricsLook.standard.floatingEnabled

    var look: LyricsLook {
        LyricsLook(
            fontSize: fontSize,
            alignment: LyricsTextAlignment(rawValue: alignmentRaw) ?? .leading,
            showsRomanization: showsRomanization,
            showsTranslation: showsTranslation,
            wordByWord: wordByWord,
            floatingEnabled: floatingEnabled
        )
    }

    func reset() {
        let standard = LyricsLook.standard
        fontSize = standard.fontSize
        alignmentRaw = standard.alignment.rawValue
        showsRomanization = standard.showsRomanization
        showsTranslation = standard.showsTranslation
        wordByWord = standard.wordByWord
        floatingEnabled = standard.floatingEnabled
    }
}

// MARK: - Word-by-word lyrics

/// Full synced-lyrics list with Yingxia-style karaoke on the active line.
///
/// LXPure lines have no word timings, so each character's slice of the line is
/// proportional to its weight (letters/CJK 1, whitespace 0.5) across
/// `line.timeMs ..< end`, where `end` is `nextLineTimeMs` when given, else the
/// following line's start, else an estimate. The singing span is capped so a
/// long instrumental gap does not make the sweep crawl.
///
/// `positionMs` only ticks every ~0.4s in LXPure, so the active row
/// interpolates from the last reported position (capped at +450ms, so a paused
/// player that stops ticking cannot run away). Pass `isPlaying: false` when
/// paused to freeze exactly on `positionMs`.
struct WordLyricsView: View {
    let lines: [LyricLine]
    let positionMs: Int64
    var nextLineTimeMs: Int64? = nil
    var isPlaying: Bool = true
    var onSeek: ((Int64) -> Void)? = nil

    @Environment(\.lxPalette) private var lx
    @AppStorage(LyricsLookStore.Keys.fontSize) private var fontSize: Double = LyricsLook.standard.fontSize
    @AppStorage(LyricsLookStore.Keys.alignment) private var alignmentRaw: String = LyricsLook.standard.alignment.rawValue
    @AppStorage(LyricsLookStore.Keys.showsTranslation) private var showsTranslation: Bool = LyricsLook.standard.showsTranslation
    @AppStorage(LyricsLookStore.Keys.wordByWord) private var wordByWord: Bool = LyricsLook.standard.wordByWord

    /// Anchor for interpolation between position ticks.
    @State private var anchorMs: Int64 = 0
    @State private var anchorDate = Date()

    private var look: LyricsLook {
        var look = LyricsLook.standard
        look.fontSize = fontSize
        look.alignment = LyricsTextAlignment(rawValue: alignmentRaw) ?? .leading
        look.showsTranslation = showsTranslation
        look.wordByWord = wordByWord
        return look
    }

    private var activeIndex: Int {
        ParsedLyrics(lines: lines).activeIndex(at: positionMs)
    }

    var body: some View {
        Group {
            if lines.isEmpty {
                VStack(spacing: 8) {
                    Text("纯音乐或暂无歌词")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(lx.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: look.alignment.horizontal, spacing: look.lineSpacing) {
                            Spacer().frame(height: 80)
                            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                                row(index: index, line: line)
                                    .id(index)
                            }
                            Spacer().frame(height: 120)
                        }
                        .padding(.horizontal, 28)
                    }
                    .onChange(of: activeIndex) { newIndex in
                        guard lines.indices.contains(newIndex) else { return }
                        withAnimation(.easeInOut(duration: 0.35)) {
                            proxy.scrollTo(newIndex, anchor: .center)
                        }
                    }
                    .onAppear {
                        if lines.indices.contains(activeIndex) {
                            proxy.scrollTo(activeIndex, anchor: .center)
                        }
                    }
                }
            }
        }
        .onAppear {
            anchorMs = positionMs
            anchorDate = Date()
        }
        .onChange(of: positionMs) { newPosition in
            anchorMs = newPosition
            anchorDate = Date()
        }
    }

    @ViewBuilder
    private func row(index: Int, line: LyricLine) -> some View {
        let isActive = index == activeIndex
        VStack(alignment: look.alignment.horizontal, spacing: 4) {
            if isActive && wordByWord {
                // Only the singing row installs a display-frame timeline;
                // inactive rows draw once (Yingxia MusicLyricText).
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !isPlaying)) { context in
                    KaraokeLineText(
                        text: line.text.isEmpty ? "♪" : line.text,
                        progress: progress(index: index, line: line, at: effectivePositionMs(now: context.date)),
                        fontSize: look.activeFontSize,
                        alignment: look.alignment,
                        litColor: lx.textPrimary,
                        dimColor: lx.textPrimary.opacity(0.32)
                    )
                }
            } else {
                Text(line.text.isEmpty ? "♪" : line.text)
                    .font(.system(
                        size: isActive ? look.activeFontSize : look.inactiveFontSize,
                        weight: isActive ? .bold : .medium
                    ))
                    .foregroundColor(isActive ? lx.textPrimary : lx.textPrimary.opacity(0.58))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showsTranslation, let translation = line.translation, !translation.isEmpty {
                // Yingxia row: translation at 0.7 opacity lit, 0.25 dim.
                Text(translation)
                    .font(.system(size: look.auxiliaryFontSize, weight: .semibold))
                    .foregroundColor(lx.textPrimary.opacity(isActive ? 0.7 : 0.25))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(look.alignment.text)
        .frame(maxWidth: .infinity, alignment: look.alignment.frame)
        .contentShape(Rectangle())
        .onTapGesture { onSeek?(line.timeMs) }
        .opacity(isActive ? 1 : 0.82)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: isActive)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.text)
    }

    private func effectivePositionMs(now: Date) -> Int64 {
        guard isPlaying else { return positionMs }
        let elapsedMs = Int64(now.timeIntervalSince(anchorDate) * 1000)
        return anchorMs + min(max(elapsedMs, 0), 450)
    }

    /// 0...1 through the active line's singing span.
    private func progress(index: Int, line: LyricLine, at position: Int64) -> Double {
        let start = line.timeMs
        var end: Int64
        if let nextLineTimeMs, nextLineTimeMs > start {
            end = nextLineTimeMs
        } else if index + 1 < lines.count {
            end = lines[index + 1].timeMs
        } else {
            end = start + Int64(max(2500, line.text.count * 280))
        }
        // Cap the span: past ~9s (or ~450ms/character) it is a gap, not singing.
        let cap = Int64(min(9000, max(2000, line.text.count * 450)))
        end = min(end, start + cap)
        guard end > start else { return position >= start ? 1 : 0 }
        return min(1, max(0, Double(position - start) / Double(end - start)))
    }
}

/// One line swept character by character: dim base, lit fill with a feathered
/// edge on the character being sung, which also lifts and glows (Yingxia
/// MusicLyricDrawing: lift 0.045 * size, shadow blur 0.1 * size at 0.28 alpha,
/// feather min(0.5 * size, half the word)).
private struct KaraokeLineText: View {
    let text: String
    /// 0...1 through the whole line.
    let progress: Double
    let fontSize: CGFloat
    let alignment: LyricsTextAlignment
    let litColor: Color
    let dimColor: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var characters: [Character] { Array(text) }

    private func weight(of character: Character) -> Double {
        character.isWhitespace ? 0.5 : 1
    }

    var body: some View {
        let chars = characters
        let totalWeight = max(chars.reduce(0) { $0 + weight(of: $1) }, 0.001)
        var starts: [Double] = []
        var cursor = 0.0
        for character in chars {
            starts.append(cursor / totalWeight)
            cursor += weight(of: character)
        }

        return LyricsFlowLayout(alignment: alignment, lineSpacing: fontSize * 0.24) {
            ForEach(Array(chars.enumerated()), id: \.offset) { index, character in
                let start = starts[index]
                let end = start + weight(of: character) / totalWeight
                let fraction = end > start
                    ? min(1, max(0, (progress - start) / (end - start)))
                    : (progress >= end ? 1 : 0)
                characterView(character, fraction: fraction)
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment.frame)
    }

    @ViewBuilder
    private func characterView(_ character: Character, fraction: Double) -> some View {
        let isCurrent = fraction > 0 && fraction < 1
        // Smoothstep in/out like Yingxia's emphasis ramp.
        let phase = isCurrent ? sin(fraction * .pi) : 0
        let lift = reduceMotion ? 0 : CGFloat(phase) * fontSize * 0.045
        Text(String(character))
            .font(.system(size: fontSize, weight: .bold))
            .foregroundColor(dimColor)
            .overlay(alignment: .leading) {
                GeometryReader { geo in
                    let feather = min(fontSize * 0.5, geo.size.width * 0.5)
                    let filled = geo.size.width * CGFloat(fraction)
                    Text(String(character))
                        .font(.system(size: fontSize, weight: .bold))
                        .foregroundColor(litColor)
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
                        .mask(alignment: .leading) {
                            HStack(spacing: 0) {
                                Rectangle()
                                    .frame(width: max(0, filled - feather / 2))
                                LinearGradient(
                                    colors: [.black, .clear],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                .frame(width: feather)
                            }
                            .frame(width: geo.size.width, alignment: .leading)
                        }
                }
            }
            .offset(y: -lift)
            .shadow(
                color: isCurrent && !reduceMotion ? litColor.opacity(0.28 * phase) : .clear,
                radius: fontSize * 0.1
            )
    }
}

/// Minimal wrapping layout for karaoke characters (iOS 16 Layout protocol),
/// honouring the look's alignment per visual row.
private struct LyricsFlowLayout: Layout {
    var alignment: LyricsTextAlignment = .leading
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = layoutRows(maxWidth: maxWidth, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height }
            + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(
            width: maxWidth.isFinite ? maxWidth : width,
            height: height
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = layoutRows(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            var x: CGFloat
            switch alignment {
            case .leading: x = bounds.minX
            case .center: x = bounds.minX + (bounds.width - row.width) / 2
            case .trailing: x = bounds.maxX - row.width
            }
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func layoutRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !row.indices.isEmpty, row.width + size.width > maxWidth {
                rows.append(row)
                row = Row()
            }
            row.indices.append(index)
            row.width += size.width
            row.height = max(row.height, size.height)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

// MARK: - Floating lyrics

/// In-app floating lyrics capsule (Yingxia floating style: bold white line,
/// translation/next at 0.72 size, dark outline shadows, 0.25s fade on change)
/// on a frosted-glass capsule. Renders nothing when `line` is nil/empty or
/// the floating toggle is off, so it can sit in an overlay unconditionally.
///
/// Note: this is the in-app bar only. Yingxia's iOS floating lyrics are
/// Picture in Picture fed with drawn stills; that engine is not ported.
struct FloatingLyricsView: View {
    var line: String?
    var translation: String? = nil
    /// Set false to preview the capsule regardless of the toggle.
    var respectsSetting: Bool = true

    @AppStorage(LyricsLookStore.Keys.fontSize) private var fontSize: Double = LyricsLook.standard.fontSize
    @AppStorage(LyricsLookStore.Keys.showsTranslation) private var showsTranslation: Bool = LyricsLook.standard.showsTranslation
    @AppStorage(LyricsLookStore.Keys.floatingEnabled) private var floatingEnabled: Bool = LyricsLook.standard.floatingEnabled

    var body: some View {
        Group {
            if let line, !line.isEmpty, floatingEnabled || !respectsSetting {
                capsule(line: line)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: line)
    }

    private func capsule(line: String) -> some View {
        // Floating size follows the look but stays bar-sized (Yingxia floats
        // at 30 * scale in its own window; a capsule over the player is less).
        let mainSize = min(CGFloat(fontSize), 20)
        return VStack(spacing: 3) {
            Text(line)
                .font(.system(size: mainSize, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if showsTranslation, let translation, !translation.isEmpty {
                Text(translation)
                    .font(.system(size: mainSize * 0.72, weight: .semibold))
                    .foregroundColor(.white.opacity(0.78))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        .multilineTextAlignment(.center)
        .shadow(color: .black.opacity(0.85), radius: 1.5)
        .shadow(color: .black.opacity(0.4), radius: 4)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background {
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(Capsule().fill(Color.black.opacity(0.28)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
        }
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
        .padding(.horizontal, 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line)
    }
}

// MARK: - Settings

/// Lyrics look settings with a live preview, after Yingxia's
/// MusicLyricsSettingsView (preview card, appearance, display toggles,
/// floating toggle, reset). Bindings write the same @AppStorage keys the
/// player views read, so changes apply immediately.
struct LyricsLookSettingsView: View {
    @AppStorage(LyricsLookStore.Keys.fontSize) private var fontSize: Double = LyricsLook.standard.fontSize
    @AppStorage(LyricsLookStore.Keys.alignment) private var alignmentRaw: String = LyricsLook.standard.alignment.rawValue
    @AppStorage(LyricsLookStore.Keys.showsRomanization) private var showsRomanization: Bool = LyricsLook.standard.showsRomanization
    @AppStorage(LyricsLookStore.Keys.showsTranslation) private var showsTranslation: Bool = LyricsLook.standard.showsTranslation
    @AppStorage(LyricsLookStore.Keys.wordByWord) private var wordByWord: Bool = LyricsLook.standard.wordByWord
    @AppStorage(LyricsLookStore.Keys.floatingEnabled) private var floatingEnabled: Bool = LyricsLook.standard.floatingEnabled

    private var look: LyricsLook {
        LyricsLook(
            fontSize: fontSize,
            alignment: LyricsTextAlignment(rawValue: alignmentRaw) ?? .leading,
            showsRomanization: showsRomanization,
            showsTranslation: showsTranslation,
            wordByWord: wordByWord,
            floatingEnabled: floatingEnabled
        )
    }

    var body: some View {
        Form {
            Section {
                LyricsLookPreview(look: look)
                    .frame(height: 150)
                    .listRowInsets(EdgeInsets())
            } footer: {
                Text("预览中的中间一行按逐字高亮循环播放，设置即时生效。")
            }

            Section("外观") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("字号")
                        Spacer()
                        Text("\(Int(fontSize.rounded()))")
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $fontSize, in: 16...30, step: 1)
                }
                Picker("对齐", selection: $alignmentRaw) {
                    ForEach(LyricsTextAlignment.allCases) { alignment in
                        Text(alignment.title).tag(alignment.rawValue)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section {
                Toggle("逐字高亮", isOn: $wordByWord)
                Toggle("显示翻译", isOn: $showsTranslation)
                Toggle("显示罗马音", isOn: $showsRomanization)
            } header: {
                Text("显示")
            } footer: {
                Text("逐字高亮按行时长逐字填充；罗马音需歌词源提供，当前歌词数据暂无此字段，开关会先保存。")
            }

            Section {
                Toggle("悬浮歌词", isOn: $floatingEnabled)
                if floatingEnabled {
                    FloatingLyricsView(
                        line: "城市灯火落如雨",
                        translation: "The city lights fall like the rain",
                        respectsSetting: false
                    )
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
            } header: {
                Text("悬浮歌词")
            } footer: {
                Text("在播放页内以毛玻璃胶囊显示当前行。画中画悬浮（切到其他 App 也显示）暂未移植。")
            }

            if look != .standard {
                Section {
                    Button("恢复默认") {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            LyricsLookStore.shared.reset()
                        }
                    }
                }
            }
        }
        .navigationTitle("歌词外观")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Three preview lines as Yingxia's MusicLyricsPreview: dim, sung, dim, on
/// its dark gradient card; the middle line loops the sweep over 3.6s (held
/// half-sung under Reduce Motion).
private struct LyricsLookPreview: View {
    let look: LyricsLook

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    var body: some View {
        let size = look.activeFontSize
        VStack(alignment: look.alignment.horizontal, spacing: size * 0.8) {
            Text("城市灯火落如雨")
                .font(.system(size: size, weight: .bold))
                .foregroundColor(.white.opacity(0.32))
            if look.wordByWord {
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion)) { context in
                    let elapsed = context.date.timeIntervalSince(start)
                        .truncatingRemainder(dividingBy: 3.6)
                    KaraokeLineText(
                        text: "每一个字随歌声亮起",
                        progress: reduceMotion ? 0.5 : min(elapsed, 3) / 3,
                        fontSize: size,
                        alignment: look.alignment,
                        litColor: .white,
                        dimColor: .white.opacity(0.32)
                    )
                }
            } else {
                Text("每一个字随歌声亮起")
                    .font(.system(size: size, weight: .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, alignment: look.alignment.frame)
            }
            if look.showsTranslation {
                Text("Every word lights up as it is sung")
                    .font(.system(size: look.auxiliaryFontSize, weight: .semibold))
                    .foregroundColor(.white.opacity(0.7))
            }
            Text("下一行在下方等待")
                .font(.system(size: size, weight: .bold))
                .foregroundColor(.white.opacity(0.32))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: look.alignment.frame)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.16, green: 0.2, blue: 0.32),
                    Color(red: 0.05, green: 0.06, blue: 0.1),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("歌词预览")
    }
}
