import SwiftUI
import UIKit

// MARK: - Edition 3 Palette: Frameless Velvet Obsidian & Silver-Gold Editorial Art Book (极夜银雪 · 无框年度画册)

private enum AnnualPalette {
    static let velvetObsidian = Color(hex: 0x07090F)
    static let midnightAbyss = Color(hex: 0x0B101C)
    static let ivory = Color(hex: 0xF6F2E9)
    static let silverMist = Color(hex: 0xC4CEE0)
    static let slateMuted = Color(hex: 0x7C8BA3)
    static let champagneLight = Color(hex: 0xF7E6C4)
    static let champagneGold = Color(hex: 0xE8CA94)
    static let champagneDeep = Color(hex: 0xC99D5A)
    static let glacierIce = Color(hex: 0x6FC8FF)
    static let glacierCobalt = Color(hex: 0x3B82F6)
    static let hairline = Color(hex: 0xF6F2E9, alpha: 0.14)
    static let hairlineSubtle = Color(hex: 0xF6F2E9, alpha: 0.10)
    static let goldHairline = Color(hex: 0xE8CA94, alpha: 0.36)
    static let roseDot = Color(hex: 0xFB7185)
    static let emeraldDot = Color(hex: 0x34D399)
    static let violetDot = Color(hex: 0x9B87F5)

    static var metallicHeroGradient: LinearGradient {
        LinearGradient(
            colors: [champagneLight, champagneGold, Color(hex: 0xD8EAFF)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var goldBarGradient: LinearGradient {
        LinearGradient(
            colors: [champagneDeep, champagneGold, champagneLight],
            startPoint: .bottom,
            endPoint: .top
        )
    }

    static var cyanBarGradient: LinearGradient {
        LinearGradient(
            colors: [glacierCobalt.opacity(0.88), glacierIce],
            startPoint: .bottom,
            endPoint: .top
        )
    }

    static var zeroStubBarGradient: LinearGradient {
        LinearGradient(
            colors: [Color.white.opacity(0.11), Color.white.opacity(0.11)],
            startPoint: .bottom,
            endPoint: .top
        )
    }

    static var horizontalIceGoldGradient: LinearGradient {
        LinearGradient(
            colors: [glacierIce.opacity(0.85), champagneGold],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    static var matteIvoryChampagneGradient: LinearGradient {
        LinearGradient(
            colors: [Color(hex: 0xF7F1E5), Color(hex: 0xE8CA94)],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

private enum AnnualCopyHelper {
    static func timeMetaphor(for report: ListeningReport) -> String {
        let hours = Double(max(report.totalListenedMs, 0)) / 3_600_000.0
        let totalMinutes = max(report.totalListenedMs, 0) / 60_000
        if hours >= 24.0 {
            return String(format: "这一年，你在轻雪的旋律里度过了 %.1f 个昼夜", hours / 24.0)
        }
        if totalMinutes >= 42 {
            let albums = max(Int((Double(totalMinutes) / 42.0).rounded()), 1)
            return "足以伴你完整听完 \(albums) 张黑胶专辑"
        }
        return "每一段被点亮的旋律，都为 \(report.year) 留下了专属回声"
    }

    static func songOfYearCaption(_ stat: RankedTrackStat) -> String {
        if stat.listenedMs < 60_000 {
            return "这一年循环 \(stat.playCount) 次 · 初次心动相遇"
        }
        let mins = max(stat.listenedMs / 60_000, 1)
        return "这一年循环 \(stat.playCount) 次 · 陪伴你 \(mins) 分钟"
    }

    static func formatQuarterMinutes(_ minutes: Int) -> String {
        if minutes <= 0 { return "0m" }
        if minutes >= 60 {
            let hours = Double(minutes) / 60.0
            return hours >= 10.0 ? "\(Int(hours.rounded()))h" : String(format: "%.1fh", hours)
        }
        return "\(minutes)m"
    }

    static func sharePercentText(_ part: Int64, total: Int64) -> String {
        guard total > 0 else { return "0.0%" }
        let ratio = min(max(Double(max(part, 0)) / Double(total), 0.0), 1.0)
        return String(format: "%.1f%%", ratio * 100.0)
    }

    static func peakMonthMinutes(for report: ListeningReport) -> Int {
        guard let peak = report.peakMonth, peak >= 1, peak <= report.monthlyMinutes.count else {
            return 0
        }
        return max(report.monthlyMinutes[peak - 1], 0)
    }
}

// MARK: - Velvet Obsidian Ambient Background Canvas (Zero Cards, Pure Atmospheric Washes)

private struct AnnualVelvetObsidianBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [AnnualPalette.velvetObsidian, AnnualPalette.midnightAbyss, AnnualPalette.velvetObsidian],
                startPoint: .top,
                endPoint: .bottom
            )

            Canvas { ctx, size in
                guard size.width > 10, size.height > 10 else { return }
                let w = size.width
                let h = size.height

                let washes: [(CGPoint, CGFloat, Color)] = [
                    (CGPoint(x: w * 0.50, y: 185), w * 0.68, AnnualPalette.champagneGold.opacity(0.11)),
                    (CGPoint(x: w * 0.14, y: 260), w * 0.54, Color(hex: 0x2563EB).opacity(0.13)),
                    (CGPoint(x: w * 0.86, y: h * 0.34), w * 0.58, AnnualPalette.glacierIce.opacity(0.08)),
                    (CGPoint(x: w * 0.16, y: h * 0.58), w * 0.56, Color(hex: 0x312E81).opacity(0.14)),
                    (CGPoint(x: w * 0.82, y: h * 0.78), w * 0.54, AnnualPalette.champagneGold.opacity(0.09)),
                    (CGPoint(x: w * 0.48, y: max(h - 140, 320)), w * 0.60, Color(hex: 0x1E3A8A).opacity(0.10))
                ]

                for (center, radius, color) in washes {
                    let grad = Gradient(colors: [color, color.opacity(0.0)])
                    ctx.fill(
                        JournalCopyHelper.circlePath(center: center, radius: radius),
                        with: .radialGradient(grad, center: center, startRadius: 0, endRadius: radius)
                    )
                }

                let specks: [(CGFloat, CGFloat, CGFloat, Double)] = [
                    (0.11, 0.04, 1.1, 0.42), (0.88, 0.07, 1.0, 0.36), (0.76, 0.16, 1.2, 0.32),
                    (0.14, 0.29, 0.9, 0.30), (0.91, 0.41, 1.1, 0.38), (0.08, 0.55, 1.2, 0.32),
                    (0.84, 0.68, 1.0, 0.34), (0.21, 0.81, 1.1, 0.30), (0.87, 0.92, 1.0, 0.38)
                ]
                for (fx, fy, r, alpha) in specks {
                    let pt = CGPoint(x: w * fx, y: h * fy)
                    ctx.fill(
                        JournalCopyHelper.circlePath(center: pt, radius: r),
                        with: .color(AnnualPalette.champagneLight.opacity(alpha))
                    )
                }
            }
            .allowsHitTesting(false)
        }
    }
}

// MARK: - In-Screen Annual Replay Scroll Body (Frameless Editorial Art Book)

struct AnnualReplayScrollBody: View {
    let report: ListeningReport
    let dateStamp: String
    let currentPlayingTrackId: String?
    let isPlaying: Bool
    let isExportingPoster: Bool
    let onTapTrack: (Track) -> Void
    let onExportPoster: () -> Void

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                AnnualChapter0OpeningStage(
                    report: report,
                    currentPlayingTrackId: currentPlayingTrackId,
                    isPlaying: isPlaying,
                    onTapTrack: onTapTrack
                )

                AnnualChapter01Archetype(report: report)
                    .padding(.top, 38)

                AnnualChapter02TwelveMonths(report: report)
                    .padding(.top, 40)

                if !report.topTracks.isEmpty {
                    AnnualChapter03Songs(
                        report: report,
                        currentPlayingTrackId: currentPlayingTrackId,
                        isPlaying: isPlaying,
                        onTapTrack: onTapTrack
                    )
                    .padding(.top, 40)
                }

                if !report.topArtists.isEmpty {
                    AnnualChapter04Artists(report: report)
                        .padding(.top, 40)
                }

                AnnualChapter05MidnightAndArchive(
                    report: report,
                    currentPlayingTrackId: currentPlayingTrackId,
                    isPlaying: isPlaying,
                    onTapTrack: onTapTrack
                )
                .padding(.top, 40)

                AnnualChapter06Epilogue(
                    report: report,
                    dateStamp: dateStamp,
                    isExportingPoster: isExportingPoster,
                    onExportPoster: onExportPoster
                )
                .padding(.top, 44)
            }
            .padding(.horizontal, 22)
            .padding(.top, 10)
            .padding(.bottom, 52)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background {
            AnnualVelvetObsidianBackground()
                .ignoresSafeArea()
        }
    }
}

// MARK: - Shared Editorial Header & Hairline Primitives

private struct AnnualChapterHeader: View {
    let index: String
    let englishKicker: String
    let chineseTitle: String?
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 6) {
            Rectangle()
                .fill(AnnualPalette.hairline)
                .frame(height: 0.6)
                .padding(.bottom, compact ? 8 : 12)

            HStack(alignment: .firstTextBaseline, spacing: compact ? 7 : 9) {
                Text(index)
                    .font(.system(size: compact ? 20 : 28, weight: .bold, design: .serif).monospacedDigit())
                    .foregroundColor(AnnualPalette.champagneGold.opacity(0.40))
                Text("·  \(englishKicker)")
                    .font(.system(size: compact ? 8.5 : 10.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(AnnualPalette.slateMuted)
                    .tracking(compact ? 1.5 : 2.0)
                    .lineLimit(1)
            }

            if let chineseTitle, !chineseTitle.isEmpty {
                Text(chineseTitle)
                    .font(.system(size: compact ? 19 : 26, weight: .bold, design: .serif))
                    .foregroundColor(AnnualPalette.ivory)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AnnualFramelessLedgerCell: View {
    let value: String
    let label: String
    var dotColor: Color? = nil
    var compact: Bool = false

    var body: some View {
        VStack(spacing: compact ? 2.5 : 4) {
            Text(value)
                .font(.system(size: compact ? 15 : 21, weight: .bold, design: .serif).monospacedDigit())
                .foregroundColor(AnnualPalette.ivory)
                .lineLimit(1)
                .minimumScaleFactor(0.68)

            HStack(spacing: 4) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: compact ? 4 : 5, height: compact ? 4 : 5)
                }
                Text(label)
                    .font(.system(size: compact ? 8 : 10.5, weight: .medium))
                    .foregroundColor(AnnualPalette.slateMuted)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct AnnualGlidingVinylAuraCanvas: View {
    let coverSize: CGFloat
    let vinylOffsetX: CGFloat

    var body: some View {
        Canvas { ctx, size in
            guard size.width > 10, size.height > 10 else { return }
            let midY = size.height * 0.50

            // Soft radial aura behind album artwork (clamped strictly inside canvas bounds)
            let auraCenter = CGPoint(x: size.width * 0.44, y: midY)
            let auraR = max(min(coverSize * 0.56, min(size.width * 0.44, size.height * 0.49)), 24)
            let auraGrad = Gradient(colors: [
                AnnualPalette.champagneGold.opacity(0.24),
                AnnualPalette.glacierIce.opacity(0.11),
                Color.clear
            ])
            ctx.fill(
                JournalCopyHelper.circlePath(center: auraCenter, radius: auraR),
                with: .radialGradient(auraGrad, center: auraCenter, startRadius: 4, endRadius: auraR)
            )

            // Gliding obsidian vinyl disc peeking smoothly to the right
            let discCenter = CGPoint(x: size.width * 0.50 + vinylOffsetX, y: midY)
            let discR = coverSize * 0.455

            ctx.fill(
                JournalCopyHelper.circlePath(center: discCenter, radius: discR),
                with: .color(Color(hex: 0x0C101A))
            )
            ctx.stroke(
                JournalCopyHelper.circlePath(center: discCenter, radius: discR - 0.6),
                with: .color(AnnualPalette.champagneGold.opacity(0.48)),
                lineWidth: 1.0
            )

            for frac in [0.86, 0.74, 0.62, 0.50] as [CGFloat] {
                ctx.stroke(
                    JournalCopyHelper.circlePath(center: discCenter, radius: discR * frac),
                    with: .color(AnnualPalette.ivory.opacity(0.08)),
                    lineWidth: 0.6
                )
            }

            let labelR = discR * 0.32
            let labelGrad = Gradient(colors: [AnnualPalette.champagneLight, AnnualPalette.champagneDeep])
            ctx.fill(
                JournalCopyHelper.circlePath(center: discCenter, radius: labelR),
                with: .radialGradient(labelGrad, center: discCenter, startRadius: 1, endRadius: labelR)
            )
            ctx.fill(
                JournalCopyHelper.circlePath(center: discCenter, radius: discR * 0.08),
                with: .color(AnnualPalette.velvetObsidian)
            )
        }
    }
}

private struct AnnualHairlineProgressBar: View {
    let ratio: Double
    var height: CGFloat = 2.0

    var body: some View {
        let clamped = min(max(ratio, 0.0), 1.0)
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color.white.opacity(0.09))
                Rectangle()
                    .fill(AnnualPalette.horizontalIceGoldGradient)
                    .frame(width: max(w * CGFloat(clamped), 6))
            }
        }
        .frame(height: height)
    }
}

private struct AnnualPlatformRibbon: View {
    let shares: [PlatformShareStat]
    var compact: Bool = false

    private static let colors: [Color] = [
        AnnualPalette.champagneGold,
        AnnualPalette.glacierIce,
        AnnualPalette.violetDot,
        AnnualPalette.emeraldDot
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            GeometryReader { geo in
                let totalW = max(geo.size.width, 1)
                HStack(spacing: 2) {
                    ForEach(Array(shares.enumerated()), id: \.element.id) { idx, share in
                        let segColor = Self.colors[idx % Self.colors.count]
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(segColor)
                            .frame(width: max(totalW * CGFloat(share.ratio) - 2, 5))
                    }
                }
            }
            .frame(height: compact ? 3.5 : 4)

            ReportFlowLayout(spacing: compact ? 10 : 14, lineSpacing: 5) {
                ForEach(Array(shares.enumerated()), id: \.element.id) { idx, share in
                    let segColor = Self.colors[idx % Self.colors.count]
                    HStack(spacing: 4.5) {
                        Circle()
                            .fill(segColor)
                            .frame(width: compact ? 4.5 : 5.5, height: compact ? 4.5 : 5.5)
                        Text("\(share.label) \(Int((share.ratio * 100).rounded()))%")
                            .font(.system(size: compact ? 8 : 10.5, weight: .medium))
                            .foregroundColor(AnnualPalette.silverMist)
                            .lineLimit(1)
                    }
                }
            }
        }
    }
}

// MARK: - Chapter 0: Frameless Album-Aura Opening Stage

private struct AnnualChapter0OpeningStage: View {
    let report: ListeningReport
    let currentPlayingTrackId: String?
    let isPlaying: Bool
    let onTapTrack: (Track) -> Void

    var body: some View {
        let heroParts = ListeningReportFormatter.heroDurationParts(report.totalListenedMs)
        let topTrack = report.topTracks.first?.track
        let heroCoverUrl = topTrack?.coverUrl ?? report.topArtists.first?.coverUrl
        let isTopPlaying = (topTrack != nil && currentPlayingTrackId == topTrack?.id && isPlaying)

        VStack(spacing: 18) {
            // Giant subtle translucent serif watermark year behind clean frameless monospace kicker (ZERO capsules!)
            ZStack {
                Text("\(report.year)")
                    .font(.system(size: 96, weight: .bold, design: .serif).monospacedDigit())
                    .foregroundColor(AnnualPalette.ivory.opacity(0.06))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                VStack(spacing: 4) {
                    Text("\(report.year)  ·  ANNUAL REPLAY")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(AnnualPalette.champagneGold)
                        .tracking(2.6)
                    Text("极夜银雪 · 年度声纹画册")
                        .font(.system(size: 11.5, weight: .regular, design: .serif))
                        .foregroundColor(AnnualPalette.slateMuted)
                        .tracking(1.4)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 82)

            // Centerpiece: 176pt frameless #1 cover + gliding dark vinyl (tappable to play!)
            Button {
                if let topTrack {
                    onTapTrack(topTrack)
                }
            } label: {
                ZStack {
                    AnnualGlidingVinylAuraCanvas(coverSize: 176, vinylOffsetX: 48)
                        .frame(width: 288, height: 196)

                    ZStack(alignment: .bottomTrailing) {
                        AlbumArtworkView(
                            url: heroCoverUrl,
                            size: 176,
                            cornerRadius: 14,
                            isThumbnail: false
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(AnnualPalette.goldHairline, lineWidth: 0.9)
                        )
                        .shadow(color: Color.black.opacity(0.55), radius: 22, x: 0, y: 12)

                        if topTrack != nil {
                            ZStack {
                                Circle()
                                    .fill(AnnualPalette.velvetObsidian.opacity(0.76))
                                    .frame(width: 32, height: 32)
                                    .overlay(
                                        Circle()
                                            .stroke(AnnualPalette.champagneGold.opacity(0.7), lineWidth: 0.8)
                                    )
                                if isTopPlaying {
                                    JournalEqualizerBars(color: AnnualPalette.champagneLight, active: true, barHeight: 11)
                                } else {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(AnnualPalette.champagneLight)
                                        .offset(x: 1)
                                }
                            }
                            .padding(10)
                        }
                    }
                    .offset(x: -26)
                }
                .frame(height: 196)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(topTrack == nil)

            // Oversized metallic-gradient hero duration + poetic metaphor
            VStack(spacing: 6) {
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    Text(heroParts.value)
                        .font(.system(size: 64, weight: .bold, design: .serif).monospacedDigit())
                        .foregroundStyle(AnnualPalette.metallicHeroGradient)
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)

                    Text(heroParts.unit)
                        .font(.system(size: 18, weight: .semibold, design: .serif))
                        .foregroundColor(AnnualPalette.champagneGold)
                }

                Text(AnnualCopyHelper.timeMetaphor(for: report))
                    .font(.system(size: 13.5, weight: .regular, design: .serif))
                    .foregroundColor(AnnualPalette.silverMist)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
            }

            // Frameless 4-column typographic KPI ledger between 0.6pt hairlines
            VStack(spacing: 0) {
                Rectangle()
                    .fill(AnnualPalette.hairline)
                    .frame(height: 0.6)

                HStack(spacing: 0) {
                    AnnualFramelessLedgerCell(value: "\(report.totalPlayCount)", label: "累计播放")
                    Rectangle().fill(AnnualPalette.hairlineSubtle).frame(width: 0.5, height: 26)
                    AnnualFramelessLedgerCell(value: "\(report.uniqueTrackCount)", label: "年度曲目")
                    Rectangle().fill(AnnualPalette.hairlineSubtle).frame(width: 0.5, height: 26)
                    AnnualFramelessLedgerCell(value: "\(report.uniqueArtistCount)", label: "相遇歌手")
                    Rectangle().fill(AnnualPalette.hairlineSubtle).frame(width: 0.5, height: 26)
                    AnnualFramelessLedgerCell(value: "\(report.activeDays)", label: "活跃天数")
                }
                .padding(.vertical, 15)

                Rectangle()
                    .fill(AnnualPalette.hairline)
                    .frame(height: 0.6)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Chapter 01: Frameless Annual Archetype (年度音乐人格)

private struct AnnualChapter01Archetype: View {
    let report: ListeningReport

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            AnnualChapterHeader(
                index: "01",
                englishKicker: "ANNUAL ARCHETYPE",
                chineseTitle: nil
            )

            Text(report.persona.title)
                .font(.system(size: 32, weight: .bold, design: .serif))
                .foregroundColor(AnnualPalette.ivory)
                .fixedSize(horizontal: false, vertical: true)

            Text(report.persona.subtitle)
                .font(.system(size: 14.5, weight: .regular, design: .serif))
                .foregroundColor(AnnualPalette.champagneGold)
                .lineSpacing(5.5)
                .fixedSize(horizontal: false, vertical: true)

            if !report.persona.tags.isEmpty {
                ReportFlowLayout(spacing: 16, lineSpacing: 11) {
                    ForEach(report.persona.tags, id: \.self) { tag in
                        AnnualSlashTag(text: tag, compact: false)
                    }
                }
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AnnualSlashTag: View {
    let text: String
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 4) {
            HStack(spacing: 3) {
                Text("／")
                    .font(.system(size: compact ? 9.5 : 12.5, weight: .medium, design: .serif))
                    .foregroundColor(AnnualPalette.champagneGold.opacity(0.75))
                Text(text)
                    .font(.system(size: compact ? 9.5 : 13, weight: .medium, design: .serif))
                    .foregroundColor(AnnualPalette.ivory.opacity(0.92))
                    .lineLimit(1)
            }
            Rectangle()
                .fill(AnnualPalette.goldHairline)
                .frame(height: 0.6)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - Chapter 02: Frameless 12-Month Panoramic Skyline (年度十二月声景)

private struct AnnualChapter02TwelveMonths: View {
    let report: ListeningReport

    var body: some View {
        let maxMonthMin = max(report.monthlyMinutes.max() ?? 1, 1)
        let peakMin = AnnualCopyHelper.peakMonthMinutes(for: report)
        let quarters = report.quarterlyMinutes.count == 4 ? report.quarterlyMinutes : [0, 0, 0, 0]
        let maxQuarter = max(quarters.max() ?? 0, 1)
        let seasonMeta: [(name: String, code: String)] = [
            ("春", "Q1"), ("夏", "Q2"), ("秋", "Q3"), ("冬", "Q4")
        ]

        VStack(alignment: .leading, spacing: 16) {
            AnnualChapterHeader(
                index: "02",
                englishKicker: "TWELVE MONTHS",
                chineseTitle: "年度十二月声景"
            )

            // Dedicated highlight line on its own row — ZERO horizontal collision!
            if let peakMonth = report.peakMonth {
                (
                    Text("高光时刻落在 ")
                        .foregroundColor(AnnualPalette.silverMist)
                    + Text("\(peakMonth) 月")
                        .foregroundColor(AnnualPalette.champagneLight)
                        .fontWeight(.bold)
                    + Text("  ·  累计聆听 \(peakMin) 分钟")
                        .foregroundColor(AnnualPalette.champagneGold)
                )
                .font(.system(size: 13.5, weight: .medium, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("十二个月的声波正在等待点亮")
                    .font(.system(size: 13.5, weight: .medium, design: .serif))
                    .foregroundColor(AnnualPalette.slateMuted)
            }

            // Full-width edge-to-edge 12-Month Skyline with crisp numeric 1..12 axis + "月" unit cue
            VStack(spacing: 6) {
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(0..<12, id: \.self) { idx in
                        let mins = idx < report.monthlyMinutes.count ? max(report.monthlyMinutes[idx], 0) : 0
                        let ratio = Double(mins) / Double(maxMonthMin)
                        let isPeak = (report.peakMonth == idx + 1) && mins > 0
                        let barHeight: CGFloat = mins > 0 ? max(CGFloat(ratio) * 102, 8) : 3.5

                        VStack(spacing: 4) {
                            if isPeak {
                                Color.clear
                                    .frame(width: 0, height: 12)
                                    .overlay(alignment: .bottom) {
                                        Text(AnnualCopyHelper.formatQuarterMinutes(mins))
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .foregroundColor(AnnualPalette.champagneLight)
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                    }
                                Circle()
                                    .fill(AnnualPalette.champagneLight)
                                    .frame(width: 4.5, height: 4.5)
                                    .shadow(color: AnnualPalette.champagneGold, radius: 4)
                            } else {
                                Color.clear.frame(width: 4.5, height: 20.5)
                            }

                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(
                                    isPeak
                                        ? AnnualPalette.goldBarGradient
                                        : (mins > 0 ? AnnualPalette.cyanBarGradient : AnnualPalette.zeroStubBarGradient)
                                )
                                .frame(height: barHeight)
                                .shadow(
                                    color: isPeak
                                        ? AnnualPalette.champagneGold.opacity(0.45)
                                        : (mins > 0 ? AnnualPalette.glacierIce.opacity(0.18) : .clear),
                                    radius: isPeak ? 6 : 2
                                )

                            Text("\(idx + 1)")
                                .font(.system(size: 10, weight: isPeak ? .bold : .medium, design: .monospaced))
                                .foregroundColor(isPeak ? AnnualPalette.champagneLight : AnnualPalette.slateMuted)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 144, alignment: .bottom)

                HStack {
                    Spacer()
                    Text("月")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(AnnualPalette.slateMuted.opacity(0.75))
                }
            }
            .padding(.top, 4)

            // Frameless 4-Season horizontal ledger between 0.6pt hairlines (NO nested boxes!)
            VStack(spacing: 0) {
                Rectangle().fill(AnnualPalette.hairline).frame(height: 0.6)
                HStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { idx in
                        let mins = quarters[idx]
                        let isTopSeason = mins > 0 && mins == maxQuarter
                        VStack(spacing: 4) {
                            HStack(spacing: 3) {
                                Text(seasonMeta[idx].name)
                                    .font(.system(size: 12.5, weight: .bold, design: .serif))
                                    .foregroundColor(isTopSeason ? AnnualPalette.champagneLight : AnnualPalette.ivory)
                                Text(seasonMeta[idx].code)
                                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                    .foregroundColor(AnnualPalette.slateMuted)
                            }
                            Text(AnnualCopyHelper.formatQuarterMinutes(mins))
                                .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                                .foregroundColor(isTopSeason ? AnnualPalette.champagneGold : AnnualPalette.glacierIce)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)

                        if idx < 3 {
                            Rectangle()
                                .fill(AnnualPalette.hairlineSubtle)
                                .frame(width: 0.5, height: 28)
                        }
                    }
                }
                .padding(.vertical, 13)
                Rectangle().fill(AnnualPalette.hairline).frame(height: 0.6)
            }

            // Peak hour & whisper-thin multi-source ribbon
            if report.peakHourLabel != nil || !report.platformShares.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    if let peakHourLabel = report.peakHourLabel {
                        HStack {
                            Text("最常驻足时刻")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(AnnualPalette.slateMuted)
                            Spacer()
                            Text(peakHourLabel)
                                .font(.system(size: 13, weight: .semibold, design: .serif))
                                .foregroundColor(AnnualPalette.champagneLight)
                        }
                    }

                    if !report.platformShares.isEmpty {
                        AnnualPlatformRibbon(shares: Array(report.platformShares.prefix(4)))
                    }
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Chapter 03: Song of the Year #01 Magazine Spread & Frameless Top 5 Chart

private struct AnnualChapter03Songs: View {
    let report: ListeningReport
    let currentPlayingTrackId: String?
    let isPlaying: Bool
    let onTapTrack: (Track) -> Void

    var body: some View {
        let topFive = Array(report.topTracks.prefix(5))
        let maxListened = max(topFive.first?.listenedMs ?? 1, 1)

        VStack(alignment: .leading, spacing: 18) {
            AnnualChapterHeader(
                index: "03",
                englishKicker: "SONG OF THE YEAR",
                chineseTitle: "年度之歌 & TOP 5"
            )

            // Frameless #01 Magazine Spread
            if let top1 = topFive.first {
                let isActive = currentPlayingTrackId == top1.track.id
                let isCurrentlyPlaying = isActive && isPlaying

                Button {
                    onTapTrack(top1.track)
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Text("#01")
                            .font(.system(size: 64, weight: .bold, design: .serif).monospacedDigit())
                            .foregroundColor(AnnualPalette.champagneGold.opacity(0.08))
                            .offset(y: -12)

                        HStack(alignment: .center, spacing: 16) {
                            AlbumArtworkView(
                                url: top1.track.coverUrl,
                                size: 108,
                                cornerRadius: 10,
                                isThumbnail: false
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(AnnualPalette.goldHairline, lineWidth: 0.9)
                            )
                            .shadow(color: Color.black.opacity(0.48), radius: 14, x: 0, y: 8)

                            VStack(alignment: .leading, spacing: 5) {
                                Text("01 · SONG OF THE YEAR")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(AnnualPalette.champagneGold)
                                    .tracking(1.1)

                                Text(top1.track.title)
                                    .font(.system(size: 20, weight: .bold, design: .serif))
                                    .foregroundColor(isActive ? AnnualPalette.champagneLight : AnnualPalette.ivory)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)

                                Text(top1.track.artist)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(AnnualPalette.silverMist)
                                    .lineLimit(1)

                                Text(AnnualCopyHelper.songOfYearCaption(top1))
                                    .font(.system(size: 11.5, weight: .medium, design: .serif))
                                    .foregroundColor(AnnualPalette.champagneGold.opacity(0.92))
                                    .lineLimit(1)
                                    .padding(.top, 2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            ZStack {
                                Circle()
                                    .stroke(AnnualPalette.champagneGold.opacity(0.72), lineWidth: 1.0)
                                    .frame(width: 38, height: 38)
                                if isCurrentlyPlaying {
                                    JournalEqualizerBars(color: AnnualPalette.champagneLight, active: true, barHeight: 12)
                                } else {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(AnnualPalette.champagneLight)
                                        .offset(x: 1)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            // #02 - #05 Hairline-Separated Frameless Editorial List
            if topFive.count > 1 {
                VStack(spacing: 0) {
                    Rectangle().fill(AnnualPalette.hairline).frame(height: 0.5)

                    ForEach(Array(topFive.dropFirst().enumerated()), id: \.element.id) { idx, item in
                        let rank = idx + 2
                        let barRatio = Double(max(item.listenedMs, 0)) / Double(maxListened)
                        let isActive = currentPlayingTrackId == item.track.id
                        let isCurrentlyPlaying = isActive && isPlaying

                        Button {
                            onTapTrack(item.track)
                        } label: {
                            HStack(spacing: 12) {
                                Text(String(format: "%02d", rank))
                                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                                    .foregroundColor(AnnualPalette.champagneGold.opacity(0.85))
                                    .frame(width: 24, alignment: .leading)

                                AlbumArtworkView(
                                    url: item.track.coverUrl,
                                    size: 46,
                                    cornerRadius: 6,
                                    isThumbnail: true
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .stroke(Color.white.opacity(0.12), lineWidth: 0.6)
                                )

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.track.title)
                                        .font(.system(size: 15, weight: .bold, design: .serif))
                                        .foregroundColor(isActive ? AnnualPalette.champagneLight : AnnualPalette.ivory)
                                        .lineLimit(1)

                                    Text(item.track.artist)
                                        .font(.system(size: 11.5, weight: .regular))
                                        .foregroundColor(AnnualPalette.silverMist)
                                        .lineLimit(1)

                                    AnnualHairlineProgressBar(ratio: max(barRatio, 0.08), height: 2.0)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                VStack(alignment: .trailing, spacing: 2.5) {
                                    if isCurrentlyPlaying {
                                        JournalEqualizerBars(color: AnnualPalette.champagneGold, active: true, barHeight: 12)
                                    } else {
                                        Text(JournalCopyHelper.completionDotCaption(for: item))
                                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                            .foregroundColor(AnnualPalette.champagneGold)
                                            .fixedSize(horizontal: true, vertical: false)
                                        Text(ListeningReportFormatter.compactShortDuration(item.listenedMs))
                                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                                            .foregroundColor(AnnualPalette.slateMuted)
                                    }
                                }
                            }
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if idx < topFive.count - 2 {
                            Rectangle()
                                .fill(AnnualPalette.hairlineSubtle)
                                .frame(height: 0.5)
                        }
                    }

                    Rectangle().fill(AnnualPalette.hairline).frame(height: 0.5)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Chapter 04: Artist of the Year Portrait & Frameless Top 5

private struct AnnualChapter04Artists: View {
    let report: ListeningReport

    var body: some View {
        let topFive = Array(report.topArtists.prefix(5))
        let totalMs = max(report.totalListenedMs, topFive.reduce(Int64(0)) { $0 + max($1.listenedMs, 0) }, 1)
        let maxArtistMs = max(topFive.first?.listenedMs ?? 1, 1)

        VStack(alignment: .leading, spacing: 18) {
            AnnualChapterHeader(
                index: "04",
                englishKicker: "ARTIST OF THE YEAR",
                chineseTitle: "年度挚爱歌手"
            )

            // Frameless #01 Circular Portrait Spread (84pt portrait + thin champagne orbit ring)
            if let top = topFive.first {
                let shareText = AnnualCopyHelper.sharePercentText(top.listenedMs, total: totalMs)
                HStack(alignment: .center, spacing: 18) {
                    ZStack {
                        Circle()
                            .stroke(AnnualPalette.champagneGold.opacity(0.65), lineWidth: 1.1)
                            .frame(width: 92, height: 92)
                        AlbumArtworkView(
                            url: top.coverUrl,
                            size: 84,
                            cornerRadius: 42,
                            isThumbnail: false
                        )
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("01 · 年度挚爱")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(AnnualPalette.champagneGold)
                            .tracking(1.0)

                        Text(top.name)
                            .font(.system(size: 25, weight: .bold, design: .serif))
                            .foregroundColor(AnnualPalette.ivory)
                            .lineLimit(2)
                            .minimumScaleFactor(0.75)

                        let shareLine = top.topTrackTitle.isEmpty
                            ? "占年度聆听 \(shareText)"
                            : "占年度聆听 \(shareText) · 代表伴听《\(top.topTrackTitle)》"
                        Text(shareLine)
                            .font(.system(size: 12, weight: .medium, design: .serif))
                            .foregroundColor(AnnualPalette.champagneLight.opacity(0.92))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)

                        Text("\(top.distinctTracks) 首作品 · 播放 \(top.playCount) 次 · \(ListeningReportFormatter.compactDuration(top.listenedMs))")
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundColor(AnnualPalette.silverMist)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            // #02 - #05 Frameless Typographic Rows separated by 0.5pt hairlines
            if topFive.count > 1 {
                VStack(spacing: 0) {
                    Rectangle().fill(AnnualPalette.hairline).frame(height: 0.5)

                    ForEach(Array(topFive.dropFirst().enumerated()), id: \.element.id) { idx, artist in
                        let rank = idx + 2
                        let ratio = Double(max(artist.listenedMs, 0)) / Double(maxArtistMs)
                        let shareText = AnnualCopyHelper.sharePercentText(artist.listenedMs, total: totalMs)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 10) {
                                Text(String(format: "%02d", rank))
                                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                                    .foregroundColor(AnnualPalette.champagneGold.opacity(0.85))
                                    .frame(width: 24, alignment: .leading)

                                Text(artist.name)
                                    .font(.system(size: 15, weight: .bold, design: .serif))
                                    .foregroundColor(AnnualPalette.ivory)
                                    .lineLimit(1)

                                Spacer(minLength: 6)

                                Text("\(artist.playCount) 次 · \(shareText)")
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundColor(AnnualPalette.silverMist)
                            }

                            AnnualHairlineProgressBar(ratio: max(ratio, 0.08), height: 2.0)
                                .padding(.leading, 34)
                        }
                        .padding(.vertical, 12)

                        if idx < topFive.count - 2 {
                            Rectangle()
                                .fill(AnnualPalette.hairlineSubtle)
                                .frame(height: 0.5)
                        }
                    }

                    Rectangle().fill(AnnualPalette.hairline).frame(height: 0.5)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Chapter 05: Midnight Soul Song & Frameless Archive Ledger

private struct AnnualChapter05MidnightAndArchive: View {
    let report: ListeningReport
    let currentPlayingTrackId: String?
    let isPlaying: Bool
    let onTapTrack: (Track) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if let late = report.lateNightTrack {
                let isActive = currentPlayingTrackId == late.track.id
                let isCurrentlyPlaying = isActive && isPlaying

                VStack(alignment: .leading, spacing: 14) {
                    AnnualChapterHeader(
                        index: "05",
                        englishKicker: "MIDNIGHT ECHO  ·  22:00 — 04:59",
                        chineseTitle: "深夜灵魂曲"
                    )

                    Button {
                        onTapTrack(late.track)
                    } label: {
                        HStack(spacing: 14) {
                            AlbumArtworkView(
                                url: late.track.coverUrl,
                                size: 64,
                                cornerRadius: 8,
                                isThumbnail: true
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(AnnualPalette.glacierIce.opacity(0.45), lineWidth: 0.85)
                            )

                            VStack(alignment: .leading, spacing: 4) {
                                Text("《\(late.track.title)》")
                                    .font(.system(size: 17, weight: .bold, design: .serif))
                                    .foregroundColor(AnnualPalette.ivory)
                                    .lineLimit(1)

                                Text(late.track.artist)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(AnnualPalette.silverMist)
                                    .lineLimit(1)

                                Text("☾ 深夜相伴 \(late.playCount) 次 · \(ListeningReportFormatter.compactDuration(late.listenedMs))")
                                    .font(.system(size: 11.5, weight: .medium, design: .serif))
                                    .foregroundColor(AnnualPalette.glacierIce)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            ZStack {
                                Circle()
                                    .stroke(AnnualPalette.glacierIce.opacity(0.65), lineWidth: 1.0)
                                    .frame(width: 36, height: 36)
                                if isCurrentlyPlaying {
                                    JournalEqualizerBars(color: AnnualPalette.glacierIce, active: true, barHeight: 12)
                                } else {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 11.5, weight: .bold))
                                        .foregroundColor(AnnualPalette.glacierIce)
                                        .offset(x: 1)
                                }
                            }
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                AnnualChapterHeader(
                    index: "05",
                    englishKicker: "ARCHIVE LEDGER",
                    chineseTitle: "年度曲库足迹"
                )
            }

            // Frameless 4-column archive ledger between 0.6pt hairlines
            VStack(alignment: .leading, spacing: 10) {
                if report.lateNightTrack != nil {
                    Text("ARCHIVE LEDGER  ·  年度曲库足迹")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(AnnualPalette.slateMuted)
                        .tracking(1.6)
                }

                VStack(spacing: 0) {
                    Rectangle().fill(AnnualPalette.hairline).frame(height: 0.6)
                    HStack(spacing: 0) {
                        AnnualFramelessLedgerCell(
                            value: "\(report.favoritesCount)",
                            label: "红心收藏",
                            dotColor: AnnualPalette.roseDot
                        )
                        Rectangle().fill(AnnualPalette.hairlineSubtle).frame(width: 0.5, height: 26)
                        AnnualFramelessLedgerCell(
                            value: "\(report.playlistsCount)",
                            label: "自建歌单",
                            dotColor: AnnualPalette.champagneGold
                        )
                        Rectangle().fill(AnnualPalette.hairlineSubtle).frame(width: 0.5, height: 26)
                        AnnualFramelessLedgerCell(
                            value: "\(report.totalPlaylistTracksCount)",
                            label: "歌单曲目",
                            dotColor: AnnualPalette.glacierIce
                        )
                        Rectangle().fill(AnnualPalette.hairlineSubtle).frame(width: 0.5, height: 26)
                        AnnualFramelessLedgerCell(
                            value: "\(report.downloadsCount)",
                            label: "离线典藏",
                            dotColor: AnnualPalette.emeraldDot
                        )
                    }
                    .padding(.vertical, 15)
                    Rectangle().fill(AnnualPalette.hairline).frame(height: 0.6)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Chapter 06: Dedicated Annual Poetic Epilogue & Matte Ivory-Champagne Export CTA

private struct AnnualChapter06Epilogue: View {
    let report: ListeningReport
    let dateStamp: String
    let isExportingPoster: Bool
    let onExportPoster: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    Rectangle()
                        .fill(AnnualPalette.goldHairline)
                        .frame(width: 34, height: 0.6)
                    Image(systemName: "sparkle")
                        .font(.system(size: 11))
                        .foregroundColor(AnnualPalette.champagneGold)
                    Rectangle()
                        .fill(AnnualPalette.goldHairline)
                        .frame(width: 34, height: 0.6)
                }

                Text(JournalCopyHelper.poeticClosingQuote(for: report))
                    .font(.system(size: 15, weight: .regular, design: .serif))
                    .foregroundColor(AnnualPalette.ivory.opacity(0.92))
                    .multilineTextAlignment(.center)
                    .lineSpacing(7)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)

                Text("LX PURE  ·  \(report.year)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(AnnualPalette.champagneGold.opacity(0.85))
                    .tracking(2.2)
            }

            Button(action: onExportPoster) {
                HStack(spacing: 8) {
                    if isExportingPoster {
                        ProgressView()
                            .scaleEffect(0.85)
                            .tint(AnnualPalette.velvetObsidian)
                    } else {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 14, weight: .bold))
                    }
                    Text(isExportingPoster ? "正在印制年度典藏长图…" : "保存 / 分享年度典藏长图")
                        .font(.system(size: 15, weight: .bold, design: .serif))
                        .tracking(0.8)
                }
                .foregroundColor(AnnualPalette.velvetObsidian)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(AnnualPalette.matteIvoryChampagneGradient)
                }
            }
            .buttonStyle(.plain)
            .disabled(isExportingPoster)

            VStack(spacing: 8) {
                Rectangle()
                    .fill(AnnualPalette.hairline)
                    .frame(height: 0.6)

                HStack {
                    Text("轻雪音乐 · 年度声纹画册")
                        .font(.system(size: 11, weight: .medium, design: .serif))
                        .foregroundColor(AnnualPalette.slateMuted)
                    Spacer()
                    Text("LX PURE REPLAY · \(dateStamp)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(AnnualPalette.slateMuted)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Full-Length Exportable Annual Art-Book Long Poster (360 × naturalHeight @ 3x = 1080 × fullHeight)

struct AnnualReplayPosterView: View {
    let report: ListeningReport
    let dateStamp: String
    let posterCoverImages: [String: UIImage]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AnnualPosterChapter0Stage(
                report: report,
                dateStamp: dateStamp,
                posterCoverImages: posterCoverImages
            )

            AnnualPosterChapter01Archetype(report: report)
                .padding(.top, 26)

            AnnualPosterChapter02TwelveMonths(report: report)
                .padding(.top, 28)

            if !report.topTracks.isEmpty {
                AnnualPosterChapter03Songs(
                    report: report,
                    posterCoverImages: posterCoverImages
                )
                .padding(.top, 28)
            }

            if !report.topArtists.isEmpty {
                AnnualPosterChapter04Artists(
                    report: report,
                    posterCoverImages: posterCoverImages
                )
                .padding(.top, 28)
            }

            AnnualPosterChapter05MidnightAndArchive(
                report: report,
                posterCoverImages: posterCoverImages
            )
            .padding(.top, 28)

            AnnualPosterChapter06Epilogue(
                report: report,
                dateStamp: dateStamp
            )
            .padding(.top, 30)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 22)
        .frame(width: 360, alignment: .topLeading)
        .background {
            AnnualVelvetObsidianBackground()
        }
    }
}

private struct AnnualPosterChapter0Stage: View {
    let report: ListeningReport
    let dateStamp: String
    let posterCoverImages: [String: UIImage]

    var body: some View {
        let heroParts = ListeningReportFormatter.heroDurationParts(report.totalListenedMs)
        let heroUrl = report.topTracks.first?.track.coverUrl ?? report.topArtists.first?.coverUrl
        let heroImage = lookupPosterCover(heroUrl, in: posterCoverImages)

        VStack(spacing: 14) {
            HStack {
                Text("LX PURE REPLAY // \(report.year)")
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .foregroundColor(AnnualPalette.champagneGold)
                    .tracking(1.4)
                Spacer()
                Text(dateStamp)
                    .font(.system(size: 8, weight: .medium, design: .monospaced))
                    .foregroundColor(AnnualPalette.slateMuted)
            }

            ZStack {
                Text("\(report.year)")
                    .font(.system(size: 74, weight: .bold, design: .serif).monospacedDigit())
                    .foregroundColor(AnnualPalette.ivory.opacity(0.06))
                    .lineLimit(1)

                VStack(spacing: 3) {
                    Text("\(report.year)  ·  ANNUAL REPLAY")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(AnnualPalette.champagneGold)
                        .tracking(2.2)
                    Text("极夜银雪 · 年度声纹画册")
                        .font(.system(size: 9.5, weight: .regular, design: .serif))
                        .foregroundColor(AnnualPalette.slateMuted)
                        .tracking(1.2)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 62)

            ZStack {
                AnnualGlidingVinylAuraCanvas(coverSize: 132, vinylOffsetX: 36)
                    .frame(width: 224, height: 146)

                Group {
                    if let heroImage {
                        Image(uiImage: heroImage)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ZStack {
                            Color(hex: 0x131A2A)
                            Image(systemName: "music.note")
                                .font(.system(size: 32))
                                .foregroundColor(AnnualPalette.champagneGold)
                        }
                    }
                }
                .frame(width: 132, height: 132)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(AnnualPalette.goldHairline, lineWidth: 0.9)
                )
                .offset(x: -20)
            }
            .frame(height: 146)

            VStack(spacing: 4) {
                HStack(alignment: .lastTextBaseline, spacing: 5) {
                    Text(heroParts.value)
                        .font(.system(size: 48, weight: .bold, design: .serif).monospacedDigit())
                        .foregroundStyle(AnnualPalette.metallicHeroGradient)
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                    Text(heroParts.unit)
                        .font(.system(size: 14, weight: .semibold, design: .serif))
                        .foregroundColor(AnnualPalette.champagneGold)
                }

                Text(AnnualCopyHelper.timeMetaphor(for: report))
                    .font(.system(size: 10.5, weight: .regular, design: .serif))
                    .foregroundColor(AnnualPalette.silverMist)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 0) {
                Rectangle().fill(AnnualPalette.hairline).frame(height: 0.6)
                HStack(spacing: 0) {
                    AnnualFramelessLedgerCell(value: "\(report.totalPlayCount)", label: "累计播放", compact: true)
                    Rectangle().fill(AnnualPalette.hairlineSubtle).frame(width: 0.5, height: 20)
                    AnnualFramelessLedgerCell(value: "\(report.uniqueTrackCount)", label: "年度曲目", compact: true)
                    Rectangle().fill(AnnualPalette.hairlineSubtle).frame(width: 0.5, height: 20)
                    AnnualFramelessLedgerCell(value: "\(report.uniqueArtistCount)", label: "相遇歌手", compact: true)
                    Rectangle().fill(AnnualPalette.hairlineSubtle).frame(width: 0.5, height: 20)
                    AnnualFramelessLedgerCell(value: "\(report.activeDays)", label: "活跃天数", compact: true)
                }
                .padding(.vertical, 11)
                Rectangle().fill(AnnualPalette.hairline).frame(height: 0.6)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct AnnualPosterChapter01Archetype: View {
    let report: ListeningReport

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AnnualChapterHeader(
                index: "01",
                englishKicker: "ANNUAL ARCHETYPE",
                chineseTitle: nil,
                compact: true
            )

            Text(report.persona.title)
                .font(.system(size: 24, weight: .bold, design: .serif))
                .foregroundColor(AnnualPalette.ivory)
                .fixedSize(horizontal: false, vertical: true)

            Text(report.persona.subtitle)
                .font(.system(size: 11, weight: .regular, design: .serif))
                .foregroundColor(AnnualPalette.champagneGold)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)

            if !report.persona.tags.isEmpty {
                ReportFlowLayout(spacing: 12, lineSpacing: 8) {
                    ForEach(report.persona.tags, id: \.self) { tag in
                        AnnualSlashTag(text: tag, compact: true)
                    }
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AnnualPosterChapter02TwelveMonths: View {
    let report: ListeningReport

    var body: some View {
        let maxMonthMin = max(report.monthlyMinutes.max() ?? 1, 1)
        let peakMin = AnnualCopyHelper.peakMonthMinutes(for: report)
        let quarters = report.quarterlyMinutes.count == 4 ? report.quarterlyMinutes : [0, 0, 0, 0]
        let maxQuarter = max(quarters.max() ?? 0, 1)
        let seasonMeta: [(name: String, code: String)] = [
            ("春", "Q1"), ("夏", "Q2"), ("秋", "Q3"), ("冬", "Q4")
        ]

        VStack(alignment: .leading, spacing: 11) {
            AnnualChapterHeader(
                index: "02",
                englishKicker: "TWELVE MONTHS",
                chineseTitle: "年度十二月声景",
                compact: true
            )

            if let peakMonth = report.peakMonth {
                (
                    Text("高光时刻落在 ")
                        .foregroundColor(AnnualPalette.silverMist)
                    + Text("\(peakMonth) 月")
                        .foregroundColor(AnnualPalette.champagneLight)
                        .fontWeight(.bold)
                    + Text("  ·  累计聆听 \(peakMin) 分钟")
                        .foregroundColor(AnnualPalette.champagneGold)
                )
                .font(.system(size: 10.5, weight: .medium, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 4) {
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(0..<12, id: \.self) { idx in
                        let mins = idx < report.monthlyMinutes.count ? max(report.monthlyMinutes[idx], 0) : 0
                        let ratio = Double(mins) / Double(maxMonthMin)
                        let isPeak = (report.peakMonth == idx + 1) && mins > 0
                        let barHeight: CGFloat = mins > 0 ? max(CGFloat(ratio) * 74, 6) : 3

                        VStack(spacing: 3) {
                            if isPeak {
                                Color.clear
                                    .frame(width: 0, height: 10)
                                    .overlay(alignment: .bottom) {
                                        Text(AnnualCopyHelper.formatQuarterMinutes(mins))
                                            .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                                            .foregroundColor(AnnualPalette.champagneLight)
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                    }
                                Circle()
                                    .fill(AnnualPalette.champagneLight)
                                    .frame(width: 3.5, height: 3.5)
                            } else {
                                Color.clear.frame(width: 3.5, height: 16.5)
                            }

                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(
                                    isPeak
                                        ? AnnualPalette.goldBarGradient
                                        : (mins > 0 ? AnnualPalette.cyanBarGradient : AnnualPalette.zeroStubBarGradient)
                                )
                                .frame(height: barHeight)

                            Text("\(idx + 1)")
                                .font(.system(size: 8, weight: isPeak ? .bold : .medium, design: .monospaced))
                                .foregroundColor(isPeak ? AnnualPalette.champagneLight : AnnualPalette.slateMuted)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 108, alignment: .bottom)

                HStack {
                    Spacer()
                    Text("月")
                        .font(.system(size: 7.5, weight: .medium))
                        .foregroundColor(AnnualPalette.slateMuted.opacity(0.75))
                }
            }

            VStack(spacing: 0) {
                Rectangle().fill(AnnualPalette.hairline).frame(height: 0.6)
                HStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { idx in
                        let mins = quarters[idx]
                        let isTopSeason = mins > 0 && mins == maxQuarter
                        VStack(spacing: 2.5) {
                            HStack(spacing: 2.5) {
                                Text(seasonMeta[idx].name)
                                    .font(.system(size: 9.5, weight: .bold, design: .serif))
                                    .foregroundColor(isTopSeason ? AnnualPalette.champagneLight : AnnualPalette.ivory)
                                Text(seasonMeta[idx].code)
                                    .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                                    .foregroundColor(AnnualPalette.slateMuted)
                            }
                            Text(AnnualCopyHelper.formatQuarterMinutes(mins))
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundColor(isTopSeason ? AnnualPalette.champagneGold : AnnualPalette.glacierIce)
                        }
                        .frame(maxWidth: .infinity)

                        if idx < 3 {
                            Rectangle()
                                .fill(AnnualPalette.hairlineSubtle)
                                .frame(width: 0.5, height: 22)
                        }
                    }
                }
                .padding(.vertical, 9)
                Rectangle().fill(AnnualPalette.hairline).frame(height: 0.6)
            }

            if report.peakHourLabel != nil || !report.platformShares.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    if let peakHourLabel = report.peakHourLabel {
                        HStack {
                            Text("最常驻足时刻")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundColor(AnnualPalette.slateMuted)
                            Spacer()
                            Text(peakHourLabel)
                                .font(.system(size: 10, weight: .semibold, design: .serif))
                                .foregroundColor(AnnualPalette.champagneLight)
                        }
                    }
                    if !report.platformShares.isEmpty {
                        AnnualPlatformRibbon(shares: Array(report.platformShares.prefix(4)), compact: true)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AnnualPosterChapter03Songs: View {
    let report: ListeningReport
    let posterCoverImages: [String: UIImage]

    var body: some View {
        let topFive = Array(report.topTracks.prefix(5))
        let maxListened = max(topFive.first?.listenedMs ?? 1, 1)

        VStack(alignment: .leading, spacing: 12) {
            AnnualChapterHeader(
                index: "03",
                englishKicker: "SONG OF THE YEAR",
                chineseTitle: "年度之歌 & TOP 5",
                compact: true
            )

            if let top1 = topFive.first {
                let cover = lookupPosterCover(top1.track.coverUrl, in: posterCoverImages)
                ZStack(alignment: .topTrailing) {
                    Text("#01")
                        .font(.system(size: 46, weight: .bold, design: .serif).monospacedDigit())
                        .foregroundColor(AnnualPalette.champagneGold.opacity(0.08))
                        .offset(y: -8)

                    HStack(alignment: .center, spacing: 12) {
                        Group {
                            if let cover {
                                Image(uiImage: cover)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                ZStack {
                                    Color(hex: 0x131A2A)
                                    Image(systemName: "music.note")
                                        .font(.system(size: 22))
                                        .foregroundColor(AnnualPalette.champagneGold)
                                }
                            }
                        }
                        .frame(width: 78, height: 78)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(AnnualPalette.goldHairline, lineWidth: 0.85)
                        )

                        VStack(alignment: .leading, spacing: 3.5) {
                            Text("01 · SONG OF THE YEAR")
                                .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                                .foregroundColor(AnnualPalette.champagneGold)
                                .tracking(1.0)
                            Text(top1.track.title)
                                .font(.system(size: 15, weight: .bold, design: .serif))
                                .foregroundColor(AnnualPalette.ivory)
                                .lineLimit(2)
                            Text(top1.track.artist)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(AnnualPalette.silverMist)
                                .lineLimit(1)
                            Text(AnnualCopyHelper.songOfYearCaption(top1))
                                .font(.system(size: 9, weight: .medium, design: .serif))
                                .foregroundColor(AnnualPalette.champagneGold.opacity(0.92))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }

            if topFive.count > 1 {
                VStack(spacing: 0) {
                    Rectangle().fill(AnnualPalette.hairline).frame(height: 0.5)

                    ForEach(Array(topFive.dropFirst().enumerated()), id: \.element.id) { idx, item in
                        let rank = idx + 2
                        let barRatio = Double(max(item.listenedMs, 0)) / Double(maxListened)
                        let thumb = lookupPosterCover(item.track.coverUrl, in: posterCoverImages)

                        HStack(spacing: 9) {
                            Text(String(format: "%02d", rank))
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundColor(AnnualPalette.champagneGold.opacity(0.85))
                                .frame(width: 18, alignment: .leading)

                            Group {
                                if let thumb {
                                    Image(uiImage: thumb)
                                        .resizable()
                                        .scaledToFill()
                                } else {
                                    ZStack {
                                        Color(hex: 0x131A2A)
                                        Image(systemName: "music.note")
                                            .font(.system(size: 11))
                                            .foregroundColor(AnnualPalette.champagneGold)
                                    }
                                }
                            }
                            .frame(width: 34, height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                    .stroke(Color.white.opacity(0.12), lineWidth: 0.55)
                            )

                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.track.title)
                                    .font(.system(size: 11.5, weight: .bold, design: .serif))
                                    .foregroundColor(AnnualPalette.ivory)
                                    .lineLimit(1)
                                Text(item.track.artist)
                                    .font(.system(size: 9, weight: .regular))
                                    .foregroundColor(AnnualPalette.silverMist)
                                    .lineLimit(1)
                                AnnualHairlineProgressBar(ratio: max(barRatio, 0.08), height: 1.6)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            VStack(alignment: .trailing, spacing: 1.5) {
                                Text(JournalCopyHelper.completionDotCaption(for: item))
                                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                                    .foregroundColor(AnnualPalette.champagneGold)
                                    .fixedSize(horizontal: true, vertical: false)
                                Text(ListeningReportFormatter.compactShortDuration(item.listenedMs))
                                    .font(.system(size: 8, weight: .medium, design: .monospaced))
                                    .foregroundColor(AnnualPalette.slateMuted)
                            }
                        }
                        .padding(.vertical, 8)

                        if idx < topFive.count - 2 {
                            Rectangle().fill(AnnualPalette.hairlineSubtle).frame(height: 0.5)
                        }
                    }

                    Rectangle().fill(AnnualPalette.hairline).frame(height: 0.5)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AnnualPosterChapter04Artists: View {
    let report: ListeningReport
    let posterCoverImages: [String: UIImage]

    var body: some View {
        let topFive = Array(report.topArtists.prefix(5))
        let totalMs = max(report.totalListenedMs, topFive.reduce(Int64(0)) { $0 + max($1.listenedMs, 0) }, 1)
        let maxArtistMs = max(topFive.first?.listenedMs ?? 1, 1)

        VStack(alignment: .leading, spacing: 12) {
            AnnualChapterHeader(
                index: "04",
                englishKicker: "ARTIST OF THE YEAR",
                chineseTitle: "年度挚爱歌手",
                compact: true
            )

            if let top = topFive.first {
                let shareText = AnnualCopyHelper.sharePercentText(top.listenedMs, total: totalMs)
                let avatar = lookupPosterCover(top.coverUrl, in: posterCoverImages)

                HStack(alignment: .center, spacing: 14) {
                    ZStack {
                        Circle()
                            .stroke(AnnualPalette.champagneGold.opacity(0.65), lineWidth: 1.0)
                            .frame(width: 68, height: 68)
                        Group {
                            if let avatar {
                                Image(uiImage: avatar)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                ZStack {
                                    Color(hex: 0x131A2A)
                                    Image(systemName: "person.fill")
                                        .font(.system(size: 20))
                                        .foregroundColor(AnnualPalette.champagneGold)
                                }
                            }
                        }
                        .frame(width: 60, height: 60)
                        .clipShape(Circle())
                    }

                    VStack(alignment: .leading, spacing: 3.5) {
                        Text("01 · 年度挚爱")
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .foregroundColor(AnnualPalette.champagneGold)
                        Text(top.name)
                            .font(.system(size: 18, weight: .bold, design: .serif))
                            .foregroundColor(AnnualPalette.ivory)
                            .lineLimit(2)
                        let shareLine = top.topTrackTitle.isEmpty
                            ? "占年度聆听 \(shareText)"
                            : "占年度聆听 \(shareText) · 代表伴听《\(top.topTrackTitle)》"
                        Text(shareLine)
                            .font(.system(size: 9.5, weight: .medium, design: .serif))
                            .foregroundColor(AnnualPalette.champagneLight.opacity(0.92))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("\(top.distinctTracks) 首作品 · 播放 \(top.playCount) 次 · \(ListeningReportFormatter.compactDuration(top.listenedMs))")
                            .font(.system(size: 9, weight: .regular))
                            .foregroundColor(AnnualPalette.silverMist)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if topFive.count > 1 {
                VStack(spacing: 0) {
                    Rectangle().fill(AnnualPalette.hairline).frame(height: 0.5)

                    ForEach(Array(topFive.dropFirst().enumerated()), id: \.element.id) { idx, artist in
                        let rank = idx + 2
                        let ratio = Double(max(artist.listenedMs, 0)) / Double(maxArtistMs)
                        let shareText = AnnualCopyHelper.sharePercentText(artist.listenedMs, total: totalMs)

                        VStack(alignment: .leading, spacing: 4.5) {
                            HStack(spacing: 8) {
                                Text(String(format: "%02d", rank))
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundColor(AnnualPalette.champagneGold.opacity(0.85))
                                    .frame(width: 18, alignment: .leading)

                                Text(artist.name)
                                    .font(.system(size: 11.5, weight: .bold, design: .serif))
                                    .foregroundColor(AnnualPalette.ivory)
                                    .lineLimit(1)

                                Spacer(minLength: 4)

                                Text("\(artist.playCount) 次 · \(shareText)")
                                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                                    .foregroundColor(AnnualPalette.silverMist)
                            }

                            AnnualHairlineProgressBar(ratio: max(ratio, 0.08), height: 1.6)
                                .padding(.leading, 26)
                        }
                        .padding(.vertical, 8.5)

                        if idx < topFive.count - 2 {
                            Rectangle().fill(AnnualPalette.hairlineSubtle).frame(height: 0.5)
                        }
                    }

                    Rectangle().fill(AnnualPalette.hairline).frame(height: 0.5)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AnnualPosterChapter05MidnightAndArchive: View {
    let report: ListeningReport
    let posterCoverImages: [String: UIImage]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let late = report.lateNightTrack {
                let lateCover = lookupPosterCover(late.track.coverUrl, in: posterCoverImages)
                VStack(alignment: .leading, spacing: 10) {
                    AnnualChapterHeader(
                        index: "05",
                        englishKicker: "MIDNIGHT ECHO  ·  22:00 — 04:59",
                        chineseTitle: "深夜灵魂曲",
                        compact: true
                    )

                    HStack(spacing: 11) {
                        Group {
                            if let lateCover {
                                Image(uiImage: lateCover)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                ZStack {
                                    Color(hex: 0x131A2A)
                                    Image(systemName: "moon.stars.fill")
                                        .font(.system(size: 16))
                                        .foregroundColor(AnnualPalette.glacierIce)
                                }
                            }
                        }
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(AnnualPalette.glacierIce.opacity(0.45), lineWidth: 0.75)
                        )

                        VStack(alignment: .leading, spacing: 2.5) {
                            Text("《\(late.track.title)》")
                                .font(.system(size: 13, weight: .bold, design: .serif))
                                .foregroundColor(AnnualPalette.ivory)
                                .lineLimit(1)
                            Text(late.track.artist)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundColor(AnnualPalette.silverMist)
                                .lineLimit(1)
                            Text("☾ 深夜相伴 \(late.playCount) 次 · \(ListeningReportFormatter.compactDuration(late.listenedMs))")
                                .font(.system(size: 9, weight: .medium, design: .serif))
                                .foregroundColor(AnnualPalette.glacierIce)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                AnnualChapterHeader(
                    index: "05",
                    englishKicker: "ARCHIVE LEDGER",
                    chineseTitle: "年度曲库足迹",
                    compact: true
                )
            }

            VStack(alignment: .leading, spacing: 7) {
                if report.lateNightTrack != nil {
                    Text("ARCHIVE LEDGER  ·  年度曲库足迹")
                        .font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .foregroundColor(AnnualPalette.slateMuted)
                        .tracking(1.4)
                }

                VStack(spacing: 0) {
                    Rectangle().fill(AnnualPalette.hairline).frame(height: 0.6)
                    HStack(spacing: 0) {
                        AnnualFramelessLedgerCell(
                            value: "\(report.favoritesCount)",
                            label: "红心收藏",
                            dotColor: AnnualPalette.roseDot,
                            compact: true
                        )
                        Rectangle().fill(AnnualPalette.hairlineSubtle).frame(width: 0.5, height: 20)
                        AnnualFramelessLedgerCell(
                            value: "\(report.playlistsCount)",
                            label: "自建歌单",
                            dotColor: AnnualPalette.champagneGold,
                            compact: true
                        )
                        Rectangle().fill(AnnualPalette.hairlineSubtle).frame(width: 0.5, height: 20)
                        AnnualFramelessLedgerCell(
                            value: "\(report.totalPlaylistTracksCount)",
                            label: "歌单曲目",
                            dotColor: AnnualPalette.glacierIce,
                            compact: true
                        )
                        Rectangle().fill(AnnualPalette.hairlineSubtle).frame(width: 0.5, height: 20)
                        AnnualFramelessLedgerCell(
                            value: "\(report.downloadsCount)",
                            label: "离线典藏",
                            dotColor: AnnualPalette.emeraldDot,
                            compact: true
                        )
                    }
                    .padding(.vertical, 11)
                    Rectangle().fill(AnnualPalette.hairline).frame(height: 0.6)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AnnualPosterChapter06Epilogue: View {
    let report: ListeningReport
    let dateStamp: String

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                Rectangle().fill(AnnualPalette.goldHairline).frame(width: 26, height: 0.6)
                Image(systemName: "sparkle")
                    .font(.system(size: 9))
                    .foregroundColor(AnnualPalette.champagneGold)
                Rectangle().fill(AnnualPalette.goldHairline).frame(width: 26, height: 0.6)
            }

            Text(JournalCopyHelper.poeticClosingQuote(for: report))
                .font(.system(size: 11.5, weight: .regular, design: .serif))
                .foregroundColor(AnnualPalette.ivory.opacity(0.92))
                .multilineTextAlignment(.center)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)

            Text("LX PURE  ·  \(report.year)")
                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                .foregroundColor(AnnualPalette.champagneGold.opacity(0.85))
                .tracking(2.0)

            ReportPosterDownloadColophon(
                dividerColor: AnnualPalette.goldHairline,
                dividerHeight: 0.6,
                titleFont: .system(size: 10, weight: .bold, design: .serif),
                titleColor: AnnualPalette.ivory,
                taglineColor: AnnualPalette.silverMist,
                urlColor: AnnualPalette.champagneGold,
                stampText: "LX PURE REPLAY · \(report.year) · \(dateStamp)",
                stampColor: AnnualPalette.slateMuted,
                qrBorderColor: AnnualPalette.goldHairline,
                qrBorderWidth: 0.7,
                qrCornerRadius: 3.5,
                captionColor: AnnualPalette.champagneLight.opacity(0.85)
            )
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
    }
}
