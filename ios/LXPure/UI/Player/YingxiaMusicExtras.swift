import SwiftUI

// MARK: - 映匣音乐功能移植（轻雪）
//
// 来源（只借鉴样式/数据，不依赖映匣的 Store / TVCore / Brand / L10n）：
//   MusicSoundView.swift（MusicEqualizerGraph / MusicSoundForm）、
//   Sources/TVCore/MusicSound.swift（10 段频率、预设曲线、±12 dB、Q=1.41）、
//   MusicSongInfoView.swift、MusicLikedArtistsView.swift、MusicAudioLevels.swift。
// 部署目标 iOS 16：只用 iOS 16 及更早的 API（不用 symbolEffect 等 iOS 17 API）。
// 本文件只新增 UI + @AppStorage 持久化，不改 PlayerController、不改任何现有文件。
// 快捷指令在同目录 MusicIntents.swift。
//
// 接线总览（后续改现有文件时做，本次未做）：
//   均衡器   .sheet { EqualizerView() }                      // 真实处理见 EqualizerSettings 注释
//   歌曲信息 .sheet { SongInfoView(track: track) }
//   歌手/专辑 .sheet / NavigationLink { ArtistAlbumView(track: track, tracks: allTracks) { player.playTrack($0, inQueue: allTracks) } }
//   喜欢歌手 NavigationLink { LikedArtistsView(tracks: allTracks) { name in /* 按歌手名筛选/跳转 */ } }
//   电平条   AudioLevelsView(isPlaying: player.state.isPlaying)

// MARK: - 均衡器设置存储（UI 与将来音频处理的共同契约）

/// 均衡器的持久化契约。`EqualizerView` 用 @AppStorage 写这几个键；
/// 将来 PlayerController 接真实音频处理时用 `EqualizerSettings.load()` 读同一份值，
/// 并监听 `UserDefaults.didChangeNotification`（或在切歌/建 item 时重读）即可，
/// 不需要视图和播放器互相持有引用。
///
/// 真实音频处理的接线点（本次只写 UI + 存储，未接，调滑杆暂时不会改变声音）：
/// 轻雪 `PlayerController` 现在是 `AVPlayer`（`private let player = AVPlayer()`）。
/// `AVAudioUnitEQ` 只能挂在 `AVAudioEngine` 的节点图里，不能直接塞进 `AVPlayer`，
/// 所以有两条路，二选一：
///   A.（推荐，改动小）给每个 `AVPlayerItem` 挂 `MTAudioProcessingTap`，在 tap 里跑
///      10 个 peaking biquad（中心频率 `frequencies`、Q = 1.41、增益 = bands，
///      映匣 MusicSoundController / MusicAudioLevels 就是这条路）。挂载点是
///      PlayerController 每次创建/替换 item 的地方（loadAndPlayCurrent /
///      playPreparedTrack 及其预载提升路径），每个新 item 都要重挂；
///      同时把 `preamp - max(0, bands.max() ?? 0)` 作为整体增益留 headroom 防削波
///      （映匣的自动 headroom 做法），最好再加一个 limiter。
///   B.（改动大）把播放引擎换成 `AVAudioEngine + AVAudioPlayerNode + AVAudioUnitEQ(numberOfBands: 10)`：
///      `eq.bands[i].filterType = .parametric`、`.frequency = Float(frequencies[i])`、
///      `.bandwidth = 1.0`（约对应 Q=1.41）、`.gain = Float(bands[i])`、
///      `eq.globalGain = Float(preamp)`、`eq.bypass = !enabled`。
///      但 AVAudioPlayerNode 不擅长流式网络音频（要自己下载/解码喂 buffer），
///      会牵动现有的取链、缓存、预载、后台播放逻辑，不建议为均衡器换引擎。
/// 注意：HLS 流的 audio track 挂 tap 可能拿不到 PCM（映匣对此有 unreachable 提示）；
/// 轻雪多为文件流，接入时需实测各来源，拿不到时应提示「此来源不支持音效」而非静默无效。
enum EqualizerSettings {
    static let enabledKey = "lx.eq.enabled"
    static let bandsKey = "lx.eq.bands"       // 逗号分隔的 10 个 Double（dB），如 "0,1.5,-2,..."
    static let preampKey = "lx.eq.preamp"     // Double（dB）
    static let presetKey = "lx.eq.preset"     // 预设 id；手动调过后为 "custom"

    /// 映匣的 10 段倍频程中心频率：31.25 Hz … 16 kHz。
    static let frequencies: [Double] = (0..<10).map { 1000 * pow(2, Double($0 - 5)) }
    static let labels = ["31", "62", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]
    static let range: ClosedRange<Double> = -12...12
    static let q = 1.41

    struct Preset: Identifiable {
        let id: String
        let name: String
        let bands: [Double]
    }

    /// 映匣 MusicSoundPreset.presets 的曲线原样移植（中文名自拟）。
    static let presets: [Preset] = [
        Preset(id: "flat", name: "平直", bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        Preset(id: "bassBoost", name: "低音增强", bands: [6, 5.5, 4.5, 2.5, 1, 0, 0, 0, 0, 0]),
        Preset(id: "bassReducer", name: "低音减弱", bands: [-6, -5.5, -4.5, -2.5, -1, 0, 0, 0, 0, 0]),
        Preset(id: "trebleBoost", name: "高音增强", bands: [0, 0, 0, 0, 0, 1, 2.5, 4, 5, 6]),
        Preset(id: "vocal", name: "人声", bands: [-2, -3, -2.5, 1, 3.5, 3.5, 3, 1.5, 0, -1]),
        Preset(id: "rock", name: "摇滚", bands: [5, 4, 3, 1.5, -0.5, -1, 0.5, 2.5, 3.5, 4.5]),
        Preset(id: "pop", name: "流行", bands: [-1.5, -1, 0, 2, 4, 4, 2, 0, -1, -1.5]),
        Preset(id: "classical", name: "古典", bands: [4.5, 3.5, 3, 2.5, -1.5, -1.5, 0, 2, 3, 3.5]),
        Preset(id: "jazz", name: "爵士", bands: [4, 3, 1.5, 2, -1.5, -1.5, 0, 1.5, 3, 3.5]),
        Preset(id: "electronic", name: "电子", bands: [4.5, 4, 1, 0, -2, 2, 1, 1, 4, 5]),
        Preset(id: "acoustic", name: "原声", bands: [4.5, 4.5, 3.5, 1, 2, 1.5, 3, 3.5, 3, 2]),
        Preset(id: "loudness", name: "响度", bands: [6, 4.5, 2.5, 1, 0, 0, 0, 1, 2.5, 3.5]),
        Preset(id: "smallSpeakers", name: "小音箱", bands: [-3, 2, 4.5, 3, 1, 0, -0.5, -1, 0, 0]),
        Preset(id: "lateNight", name: "深夜", bands: [-4, -3, -1.5, 0, 1, 2, 2.5, 1.5, 0, -1]),
    ]

    static func clamp(_ value: Double) -> Double {
        value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : 0
    }

    static func encodeBands(_ bands: [Double]) -> String {
        (0..<frequencies.count)
            .map { String(clamp(bands.indices.contains($0) ? bands[$0] : 0)) }
            .joined(separator: ",")
    }

    static func decodeBands(_ raw: String) -> [Double] {
        let parts = raw.split(separator: ",").map { clamp(Double($0) ?? 0) }
        return (0..<frequencies.count).map { parts.indices.contains($0) ? parts[$0] : 0 }
    }

    /// 供将来 PlayerController 的音频处理读取（与 EqualizerView 的 @AppStorage 同键）。
    static func load(_ defaults: UserDefaults = .standard)
        -> (enabled: Bool, bands: [Double], preamp: Double) {
        (
            enabled: defaults.bool(forKey: enabledKey),
            bands: decodeBands(defaults.string(forKey: bandsKey) ?? ""),
            preamp: clamp(defaults.double(forKey: preampKey))
        )
    }
}

// MARK: - 1. 均衡器

/// 多段均衡器：映匣样式的响应曲线图（可拖动圆点）+ 10 根竖滑杆 + 预设 + 前级增益。
/// 增益经 @AppStorage 持久化；真实音频处理未接（见 EqualizerSettings 注释），
/// 界面底部明说这一点，避免误以为已经生效。
struct EqualizerView: View {
    @AppStorage(EqualizerSettings.enabledKey) private var enabled = false
    @AppStorage(EqualizerSettings.bandsKey) private var bandsRaw = EqualizerSettings.encodeBands(
        Array(repeating: 0, count: EqualizerSettings.frequencies.count))
    @AppStorage(EqualizerSettings.preampKey) private var preamp = 0.0
    @AppStorage(EqualizerSettings.presetKey) private var presetId = "flat"
    @Environment(\.dismiss) private var dismiss

    private var bands: [Double] { EqualizerSettings.decodeBands(bandsRaw) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("均衡器", isOn: $enabled)
                        .accessibilityIdentifier("lx.eq.enabled")
                    if enabled {
                        VStack(spacing: 4) {
                            EqualizerGraphView(bands: bands) { band, value in
                                setBand(band, to: value)
                            }
                            .frame(height: 190)
                            EqualizerLabelsView(bands: bands)
                        }
                        .padding(.vertical, 6)
                        verticalSliders
                        presetMenu
                        HStack(spacing: 12) {
                            Text("前级增益")
                            Slider(value: $preamp, in: EqualizerSettings.range, step: 0.5)
                                .accessibilityLabel("前级增益")
                                .accessibilityValue(decibels(preamp))
                            Text(decibels(preamp))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 64, alignment: .trailing)
                        }
                        Button("重置为平直", role: .destructive) {
                            apply(EqualizerSettings.presets[0])
                            preamp = 0
                        }
                    }
                } header: {
                    Text("音效")
                } footer: {
                    Text(enabled
                        ? "提升会自动留出余量（headroom），避免削波失真。注：当前版本只保存设置，真实音频处理尚未接入播放器，调动滑杆暂时不会改变声音。"
                        : "开启后可拖动曲线圆点或滑杆调整各频段。注：真实音频处理尚未接入播放器，设置会先保存下来。")
                }
            }
            .navigationTitle("均衡器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("关闭")
                }
            }
        }
        .presentationDetents([.medium, .large])
            .presentationBackground(.ultraThinMaterial)
        .presentationDragIndicator(.visible)
    }

    /// 10 根竖滑杆（映匣靠拖曲线，这里额外给滑杆方便精确调，步进 0.5 dB）。
    private var verticalSliders: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(bands.indices, id: \.self) { band in
                VStack(spacing: 2) {
                    Slider(
                        value: Binding(
                            get: { bands[band] },
                            set: { setBand(band, to: $0) }
                        ),
                        in: EqualizerSettings.range,
                        step: 0.5
                    )
                    .frame(width: 110)
                    .rotationEffect(.degrees(-90))
                    .frame(width: 30, height: 116)
                    .accessibilityLabel(bandName(band))
                    .accessibilityValue(decibels(bands[band]))
                    Text(EqualizerSettings.labels[band])
                        .font(.caption2.weight(.semibold))
                    Text(bands[band] == 0 ? "0" : String(format: "%+.1f", bands[band]))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 4)
    }

    private var presetMenu: some View {
        Menu {
            ForEach(EqualizerSettings.presets) { preset in
                Button { apply(preset) } label: {
                    if presetId == preset.id {
                        Label(preset.name, systemImage: "checkmark")
                    } else {
                        Text(preset.name)
                    }
                }
            }
        } label: {
            HStack {
                Text("预设").foregroundStyle(.primary)
                Spacer()
                Text(currentPresetName).foregroundStyle(.secondary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("lx.eq.preset")
    }

    private var currentPresetName: String {
        EqualizerSettings.presets.first(where: { $0.id == presetId })?.name ?? "自定义"
    }

    private func setBand(_ band: Int, to value: Double) {
        guard bands.indices.contains(band) else { return }
        var next = bands
        next[band] = EqualizerSettings.clamp((value * 2).rounded() / 2)
        bandsRaw = EqualizerSettings.encodeBands(next)
        presetId = "custom"
    }

    private func apply(_ preset: EqualizerSettings.Preset) {
        bandsRaw = EqualizerSettings.encodeBands(preset.bands)
        presetId = preset.id
    }

    private func bandName(_ band: Int) -> String {
        let label = EqualizerSettings.labels[band]
        return label.hasSuffix("K") ? "\(label.dropLast()) kHz" : "\(label) Hz"
    }

    private func decibels(_ value: Double) -> String {
        value == 0 ? "0 dB" : String(format: "%+.1f dB", value)
    }
}

/// 映匣 MusicEqualizerGraph 的移植：20 Hz–20 kHz 对数横轴、±12 dB 纵轴、
/// 网格线 + 曲线下填充 + 每段一个可拖圆点。曲线用圆点间平滑插值近似
/// （映匣画的是 biquad 真实响应；这里没有 DSP 模型，属降级，见报告）。
private struct EqualizerGraphView: View {
    let bands: [Double]
    var onChange: ((Int, Double) -> Void)?
    @State private var dragging: Int?

    private static func x(_ frequency: Double, width: CGFloat) -> CGFloat {
        CGFloat(log2(frequency / 20) / log2(1000)) * width
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let inset: CGFloat = 12
            let plot = max(height - inset * 2, 1)
            let y = { (db: Double) -> CGFloat in
                inset + CGFloat((12 - min(12, max(-12, db))) / 24) * plot
            }
            let points = bands.indices.map { band in
                CGPoint(
                    x: Self.x(EqualizerSettings.frequencies[band], width: width),
                    y: y(bands[band]))
            }
            Canvas { context, _ in
                for db in [-12.0, -6, 0, 6, 12] {
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y(db)))
                    line.addLine(to: CGPoint(x: width, y: y(db)))
                    context.stroke(
                        line,
                        with: .color(.secondary.opacity(db == 0 ? 0.45 : 0.18)),
                        lineWidth: db == 0 ? 1 : 0.5)
                }
                for frequency in EqualizerSettings.frequencies {
                    var line = Path()
                    let at = Self.x(frequency, width: width)
                    line.move(to: CGPoint(x: at, y: inset))
                    line.addLine(to: CGPoint(x: at, y: height - inset))
                    context.stroke(line, with: .color(.secondary.opacity(0.1)), lineWidth: 0.5)
                }
                var curve = Path()
                if let first = points.first {
                    curve.move(to: CGPoint(x: 0, y: first.y))
                    curve.addLine(to: first)
                    // 相邻圆点间用中点二次曲线平滑，近似映匣的响应曲线观感。
                    for index in 1..<points.count {
                        let previous = points[index - 1]
                        let current = points[index]
                        let mid = CGPoint(
                            x: (previous.x + current.x) / 2,
                            y: (previous.y + current.y) / 2)
                        curve.addQuadCurve(to: mid, control: previous)
                        curve.addQuadCurve(to: current, control: mid)
                    }
                    if let last = points.last {
                        curve.addLine(to: CGPoint(x: width, y: last.y))
                    }
                }
                var area = curve
                area.addLine(to: CGPoint(x: width, y: y(0)))
                area.addLine(to: CGPoint(x: 0, y: y(0)))
                area.closeSubpath()
                context.fill(area, with: .color(Color.accentColor.opacity(0.14)))
                context.stroke(
                    curve,
                    with: .color(Color.accentColor),
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                for (band, center) in points.enumerated() {
                    let active = band == dragging
                    let radius: CGFloat = active ? 9 : 6
                    let dot = Path(ellipseIn: CGRect(
                        x: center.x - radius, y: center.y - radius,
                        width: radius * 2, height: radius * 2))
                    context.fill(dot, with: .color(active ? Color.accentColor : Color(white: 0.97)))
                    context.stroke(dot, with: .color(Color.accentColor), lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard let onChange, width > 0 else { return }
                        let band = dragging ?? Self.nearest(drag.startLocation.x, width: width)
                        dragging = band
                        let db = 12 - Double((drag.location.y - inset) / plot) * 24
                        onChange(band, min(12, max(-12, db)))
                    }
                    .onEnded { _ in dragging = nil },
                including: onChange != nil ? .all : .none)
        }
        .accessibilityHidden(true) // 精确调整走下方竖滑杆（带无障碍标签）
    }

    private static func nearest(_ x: CGFloat, width: CGFloat) -> Int {
        EqualizerSettings.frequencies.indices.min {
            abs(Self.x(EqualizerSettings.frequencies[$0], width: width) - x)
                < abs(Self.x(EqualizerSettings.frequencies[$1], width: width) - x)
        } ?? 0
    }
}

/// 曲线下方每段的名称与数值，位置与圆点对齐（映匣 MusicEqualizerLabels）。
private struct EqualizerLabelsView: View {
    let bands: [Double]

    var body: some View {
        GeometryReader { proxy in
            ForEach(bands.indices, id: \.self) { band in
                VStack(spacing: 1) {
                    Text(EqualizerSettings.labels[band])
                        .font(.caption2.weight(.semibold))
                    Text(bands[band] == 0 ? "0" : String(format: "%+.1f", bands[band]))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .monospacedDigit()
                .fixedSize()
                .position(
                    x: CGFloat(log2(EqualizerSettings.frequencies[band] / 20) / log2(1000))
                        * proxy.size.width,
                    y: proxy.size.height / 2)
            }
        }
        .frame(height: 30)
        .accessibilityHidden(true)
    }
}

// MARK: - 共用小工具

private enum YingxiaExtrasFormat {
    static func duration(ms: Int64) -> String? {
        guard ms > 0 else { return nil }
        let totalSeconds = Int(ms / 1000)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    static func display(_ value: String?) -> String {
        guard let value, !value.trimmingCharacters(in: .whitespaces).isEmpty else {
            return "暂无"
        }
        return value
    }

    /// 一首歌的歌手名列表：优先 artistNames，空时按常见分隔符拆 artist 串。
    static func artistNames(of track: Track) -> [String] {
        let fromList = track.artistNames
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if !fromList.isEmpty { return fromList }
        let separators = CharacterSet(charactersIn: "/、,&;；")
        return track.artist
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// 音质类型的人话标签；未知类型原样显示，不冒充已知档位。
    static func qualityLabel(_ type: String) -> String {
        if let quality = AudioQuality(rawValue: type.lowercased()) {
            return quality.label
        }
        return type
    }

    static func highestQuality(of track: Track) -> String? {
        let known = track.qualities.compactMap { AudioQuality(rawValue: $0.type.lowercased()) }
        if let best = known.max(by: { $0.priority < $1.priority }) {
            return best.label
        }
        return track.qualities.first?.type
    }
}

private struct YingxiaExtrasSectionHeading: View {
    let title: String
    let symbol: String

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.headline)
            .padding(.horizontal, 2)
    }
}

private struct YingxiaExtrasCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .background(
                Color.secondary.opacity(0.12),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - 2. 歌曲信息

/// 歌曲信息页（映匣 MusicSongInfoView 样式：头部卡 + 规格小卡 + 明细行）。
/// 映匣显示的是实际播放流的探测结果（编码/采样率/码率/文件大小）；轻雪 Track
/// 只有曲目元数据与可选音质列表，没有流探测数据，所以这里显示元数据层面的
/// 时长/来源/最高可选音质/专辑/ID 等，属降级（见报告）。
/// 以 sheet 呈现（自带 NavigationStack 与关闭按钮）。
struct SongInfoView: View {
    let track: Track
    @Environment(\.dismiss) private var dismiss

    private let columns = [
        GridItem(.flexible(), alignment: .leading),
        GridItem(.flexible(), alignment: .leading),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    audioSection
                    detailSection
                    if !track.qualities.isEmpty {
                        qualitySection
                    }
                }
                .padding(20)
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .navigationTitle("歌曲信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("关闭")
                }
            }
        }
        .presentationDetents([.medium, .large])
            .presentationBackground(.ultraThinMaterial)
        .presentationDragIndicator(.visible)
    }

    private var header: some View {
        HStack(spacing: 15) {
            AlbumArtworkView(url: track.coverUrl, size: 72, cornerRadius: 12, isThumbnail: false)
            VStack(alignment: .leading, spacing: 5) {
                Text(YingxiaExtrasFormat.display(track.title))
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(YingxiaExtrasFormat.display(track.artist))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(
            Color.secondary.opacity(0.12),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var audioSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            YingxiaExtrasSectionHeading(title: "音频", symbol: "waveform")
            LazyVGrid(columns: columns, spacing: 10) {
                specTile("时长", value: YingxiaExtrasFormat.duration(ms: track.durationMs), symbol: "clock")
                specTile("来源", value: track.source.displayName, symbol: "antenna.radiowaves.left.and.right")
                specTile("最高可选音质", value: YingxiaExtrasFormat.highestQuality(of: track), symbol: "waveform")
                specTile(
                    "本地文件",
                    value: (track.localUri != nil || track.cachedFilePath != nil) ? "已下载/本地" : "在线播放",
                    symbol: "externaldrive")
            }
        }
    }

    private var detailSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            YingxiaExtrasSectionHeading(title: "曲目详情", symbol: "music.note.list")
            YingxiaExtrasCard {
                VStack(spacing: 0) {
                    detailRow("歌手", value: track.artist, symbol: "music.mic")
                    Divider().padding(.leading, 32)
                    detailRow("专辑", value: track.album, symbol: "square.stack")
                    Divider().padding(.leading, 32)
                    detailRow("来源平台", value: "\(track.source.displayName)（\(track.source.code)）",
                              symbol: "antenna.radiowaves.left.and.right")
                    if !track.songmid.isEmpty {
                        Divider().padding(.leading, 32)
                        detailRow("歌曲 ID", value: track.songmid, symbol: "number")
                    }
                    if let albumId = track.albumId ?? track.albumMid, !albumId.isEmpty {
                        Divider().padding(.leading, 32)
                        detailRow("专辑 ID", value: albumId, symbol: "number")
                    }
                }
                .padding(.horizontal, 13)
            }
        }
    }

    private var qualitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            YingxiaExtrasSectionHeading(title: "可选音质", symbol: "slider.horizontal.3")
            YingxiaExtrasCard {
                VStack(spacing: 0) {
                    ForEach(Array(track.qualities.enumerated()), id: \.offset) { index, quality in
                        if index > 0 {
                            Divider().padding(.leading, 32)
                        }
                        detailRow(
                            YingxiaExtrasFormat.qualityLabel(quality.type),
                            value: quality.size.isEmpty ? quality.type : "\(quality.type) · \(quality.size)",
                            symbol: "waveform")
                    }
                }
                .padding(.horizontal, 13)
            }
        }
    }

    private func specTile(_ title: String, value: String?, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(YingxiaExtrasFormat.display(value))
                .font(.body.weight(.semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
        .padding(12)
        .background(
            Color.secondary.opacity(0.12),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func detailRow(_ title: String, value: String?, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 12)
            Text(YingxiaExtrasFormat.display(value))
                .font(.callout.weight(.medium))
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .textSelection(.enabled)
        }
        .padding(.vertical, 9)
    }
}

// MARK: - 3. 歌手 / 专辑页

/// 歌手/专辑页：不发网络请求，只从传入的现有曲目（歌单/收藏/队列等）聚合
/// 该歌手的歌曲与专辑。点专辑筛选该专辑的歌，点歌曲回调 onPlay。
/// 局限：曲目池之外该歌手的歌不会出现（真·歌手页需接各平台歌手接口，见报告）。
struct ArtistAlbumView: View {
    let track: Track
    let tracks: [Track]
    let onPlay: (Track) -> Void

    /// 选中的专辑名；nil = 全部歌曲。
    @State private var selectedAlbum: String?

    private var artistNames: [String] {
        YingxiaExtrasFormat.artistNames(of: track)
    }

    private var artistDisplayName: String {
        artistNames.first ?? YingxiaExtrasFormat.display(track.artist)
    }

    /// 该歌手的全部曲目（按 id 去重，保序）；池子里没有时至少含当前曲目。
    private var artistTracks: [Track] {
        let names = Set(artistNames)
        var seen = Set<String>()
        var result: [Track] = []
        for candidate in tracks {
            let candidateNames = YingxiaExtrasFormat.artistNames(of: candidate)
            let matches = !names.isEmpty
                ? !names.isDisjoint(with: candidateNames)
                : candidate.artist == track.artist
            if matches, seen.insert(candidate.id).inserted {
                result.append(candidate)
            }
        }
        if !seen.contains(track.id) {
            result.insert(track, at: 0)
        }
        return result
    }

    private struct AlbumGroup: Identifiable {
        let name: String
        let tracks: [Track]
        var id: String { name }
        var coverUrl: String? { tracks.first(where: { $0.coverUrl != nil })?.coverUrl }
    }

    private var albums: [AlbumGroup] {
        var order: [String] = []
        var grouped: [String: [Track]] = [:]
        for item in artistTracks where !item.album.trimmingCharacters(in: .whitespaces).isEmpty {
            if grouped[item.album] == nil {
                order.append(item.album)
            }
            grouped[item.album, default: []].append(item)
        }
        return order
            .map { AlbumGroup(name: $0, tracks: grouped[$0] ?? []) }
            .sorted { $0.tracks.count > $1.tracks.count }
    }

    private var visibleTracks: [Track] {
        guard let selectedAlbum else { return artistTracks }
        return artistTracks.filter { $0.album == selectedAlbum }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                header
                if !albums.isEmpty {
                    albumSection
                }
                songSection
            }
            .padding(20)
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .navigationTitle(artistDisplayName)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        HStack(spacing: 15) {
            AlbumArtworkView(url: track.coverUrl, size: 84, cornerRadius: 42, isThumbnail: false)
            VStack(alignment: .leading, spacing: 5) {
                Text(artistDisplayName)
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                Text("\(artistTracks.count) 首歌曲 · \(albums.count) 张专辑")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if artistNames.count > 1 {
                    Text(artistNames.joined(separator: " / "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(
            Color.secondary.opacity(0.12),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var albumSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            YingxiaExtrasSectionHeading(title: "专辑", symbol: "square.stack")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    albumChip(name: nil, title: "全部歌曲", subtitle: "\(artistTracks.count) 首",
                              coverUrl: track.coverUrl)
                    ForEach(albums) { album in
                        albumChip(name: album.name, title: album.name,
                                  subtitle: "\(album.tracks.count) 首", coverUrl: album.coverUrl)
                    }
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 2)
            }
        }
    }

    private func albumChip(name: String?, title: String, subtitle: String, coverUrl: String?) -> some View {
        let selected = selectedAlbum == name
        return Button {
            selectedAlbum = name
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                AlbumArtworkView(url: coverUrl, size: 104, cornerRadius: 12)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 104, alignment: .leading)
            .padding(8)
            .background(
                selected ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.10),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)，\(subtitle)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var songSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            YingxiaExtrasSectionHeading(
                title: selectedAlbum ?? "全部歌曲", symbol: "music.note.list")
            if visibleTracks.isEmpty {
                Text("暂无歌曲")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                YingxiaExtrasCard {
                    VStack(spacing: 0) {
                        ForEach(Array(visibleTracks.enumerated()), id: \.element.id) { index, item in
                            if index > 0 {
                                Divider().padding(.leading, 68)
                            }
                            Button {
                                onPlay(item)
                            } label: {
                                HStack(spacing: 12) {
                                    AlbumArtworkView(url: item.coverUrl, size: 44, cornerRadius: 8)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(YingxiaExtrasFormat.display(item.title))
                                            .font(.body.weight(item.id == track.id ? .semibold : .regular))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(detailLine(for: item))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: "play.circle")
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func detailLine(for item: Track) -> String {
        var parts: [String] = []
        if !item.album.isEmpty { parts.append(item.album) }
        if let duration = YingxiaExtrasFormat.duration(ms: item.durationMs) {
            parts.append(duration)
        }
        parts.append(item.source.shortLabel)
        return parts.joined(separator: " · ")
    }
}

// MARK: - 4. 喜欢的歌手

/// 喜欢的歌手（映匣 MusicLikedArtistsView 样式：圆形头像 + 名字 + 心）。
/// 映匣的收藏存在 iCloud 同步的 favorites 里；这里按要求用 @AppStorage 存
/// 收藏歌手名（JSON 数组，最新收藏在前）。歌手列表从传入曲目按曲目数聚合，
/// 点行回调 onSelect(歌手名)，点心收藏/取消。
/// 局限：只存名字不存头像，头像取该歌手在曲目池里第一首有封面的歌；
/// 收藏了但曲目池里没有的歌手仍会列出（无封面、无曲目数）。
struct LikedArtistsView: View {
    let tracks: [Track]
    let onSelect: (String) -> Void

    @AppStorage("lx.likedArtists") private var likedRaw = "[]"

    private struct ArtistSummary: Identifiable {
        let name: String
        let trackCount: Int
        let coverUrl: String?
        var id: String { name }
    }

    private var likedNames: [String] {
        (try? JSONDecoder().decode([String].self, from: Data(likedRaw.utf8))) ?? []
    }

    /// 按曲目数聚合全部歌手（多歌手合作曲每个歌手各计一首），曲目数降序、同数按名字。
    private var allArtists: [ArtistSummary] {
        var counts: [String: Int] = [:]
        var covers: [String: String] = [:]
        for track in tracks {
            for name in YingxiaExtrasFormat.artistNames(of: track) {
                counts[name, default: 0] += 1
                if covers[name] == nil, let cover = track.coverUrl, !cover.isEmpty {
                    covers[name] = cover
                }
            }
        }
        return counts
            .map { ArtistSummary(name: $0.key, trackCount: $0.value, coverUrl: covers[$0.key]) }
            .sorted {
                $0.trackCount != $1.trackCount
                    ? $0.trackCount > $1.trackCount
                    : $0.name < $1.name
            }
    }

    private var likedArtists: [ArtistSummary] {
        let byName = Dictionary(uniqueKeysWithValues: allArtists.map { ($0.name, $0) })
        return likedNames.map {
            byName[$0] ?? ArtistSummary(name: $0, trackCount: 0, coverUrl: nil)
        }
    }

    private var otherArtists: [ArtistSummary] {
        let liked = Set(likedNames)
        return allArtists.filter { !liked.contains($0.name) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if allArtists.isEmpty && likedNames.isEmpty {
                    emptyState
                }
                if !likedArtists.isEmpty {
                    section(title: "喜欢的歌手", symbol: "heart.fill", artists: likedArtists)
                }
                if !otherArtists.isEmpty {
                    section(title: "全部歌手", symbol: "music.mic", artists: otherArtists)
                }
            }
            .padding(20)
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .navigationTitle("喜欢的歌手")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "music.mic")
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(.secondary)
            Text("还没有歌手")
                .font(.headline)
            Text("曲目里出现歌手后会在这里按歌曲数排列，点心即可收藏。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private func section(title: String, symbol: String, artists: [ArtistSummary]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            YingxiaExtrasSectionHeading(title: title, symbol: symbol)
            YingxiaExtrasCard {
                VStack(spacing: 0) {
                    ForEach(Array(artists.enumerated()), id: \.element.id) { index, artist in
                        if index > 0 {
                            Divider().padding(.leading, 68)
                        }
                        artistRow(artist)
                    }
                }
            }
        }
    }

    private func artistRow(_ artist: ArtistSummary) -> some View {
        let liked = likedNames.contains(artist.name)
        return HStack(spacing: 4) {
            Button {
                onSelect(artist.name)
            } label: {
                HStack(spacing: 12) {
                    AlbumArtworkView(url: artist.coverUrl, size: 44, cornerRadius: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(artist.name)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(artist.trackCount > 0 ? "\(artist.trackCount) 首歌曲" : "暂无歌曲")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                toggleLiked(artist.name)
            } label: {
                Image(systemName: liked ? "heart.fill" : "heart")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(liked ? Color.pink : Color.secondary)
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(liked ? "取消收藏\(artist.name)" : "收藏\(artist.name)")
        }
        .padding(.horizontal, 12)
        .contextMenu {
            Button(role: liked ? .destructive : nil) {
                toggleLiked(artist.name)
            } label: {
                Label(liked ? "取消收藏" : "收藏歌手",
                      systemImage: liked ? "heart.slash" : "heart")
            }
        }
    }

    private func toggleLiked(_ name: String) {
        var names = likedNames
        if let index = names.firstIndex(of: name) {
            names.remove(at: index)
        } else {
            names.insert(name, at: 0) // 最新收藏在前（映匣同序）
        }
        if let data = try? JSONEncoder().encode(names),
           let raw = String(data: data, encoding: .utf8) {
            likedRaw = raw
        }
    }
}

// MARK: - 5. 电平可视化条

/// 电平可视化条（映匣 MusicAudioLevels 的观感：随响度起伏的竖条）。
/// 降级说明：映匣是真电平——MTAudioProcessingTap 读 PCM 算 RMS（50 ms 一格）。
/// 这里没有接 tap，用确定性正弦叠加做有界动画（高度封顶、帧率封顶 15 fps），
/// 暂停 / 切后台 / 开启「减弱动态效果」时静止为低条，不空转耗电。
/// 将来接真电平时：PlayerController 给当前 item 挂 tap 算 RMS，
/// 把最近 N 格电平（0...1）传进来替换 `level(bar:at:)` 即可，视图结构不用改。
struct AudioLevelsView: View {
    let isPlaying: Bool
    var barCount: Int = 24
    var maxHeight: CGFloat = 36
    var color: Color = .accentColor

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var animating: Bool {
        isPlaying && scenePhase == .active && !reduceMotion
    }

    var body: some View {
        Group {
            if animating {
                TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: false)) { timeline in
                    bars(at: timeline.date.timeIntervalSinceReferenceDate)
                }
            } else {
                bars(at: nil)
            }
        }
        .frame(height: maxHeight, alignment: .center)
        .accessibilityHidden(true)
    }

    private func bars(at time: TimeInterval?) -> some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(0..<max(barCount, 1), id: \.self) { bar in
                Capsule()
                    .fill(color.opacity(time == nil ? 0.35 : 0.9))
                    .frame(width: 3, height: height(bar: bar, at: time))
            }
        }
    }

    private func height(bar: Int, at time: TimeInterval?) -> CGFloat {
        let floorHeight: CGFloat = 4
        guard let time else {
            // 静止态：低矮的固定波形（中间略高），不假装在播放。
            let center = Double(max(barCount, 1)) / 2
            let falloff = 1 - min(abs(Double(bar) - center) / max(center, 1), 1) * 0.6
            return floorHeight + (maxHeight * 0.22 - floorHeight) * CGFloat(falloff)
        }
        return floorHeight + (maxHeight - floorHeight) * CGFloat(level(bar: bar, at: time))
    }

    /// 确定性伪电平 0...1：几个不同频率正弦叠加 + 中间高两边低的包络，有界不跳变。
    private func level(bar: Int, at time: TimeInterval) -> Double {
        let phase = Double(bar) * 0.55
        let wave = 0.55
            + 0.28 * sin(time * 6.2 + phase)
            + 0.17 * sin(time * 10.7 + phase * 1.7)
        let center = Double(max(barCount, 1)) / 2
        let envelope = 1 - min(abs(Double(bar) - center) / max(center, 1), 1) * 0.45
        return min(1, max(0.04, wave * envelope))
    }
}
