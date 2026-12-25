import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

// MARK: - Glacier & Snow Paper Literary Journal Theme Tokens

private struct JournalThemeSpec {
    let bg: Color
    let heroCard: Color
    let leftSlab: Color
    let floatPillBg: Color
    let floatPillBorder: Color
    let cardBg: Color
    let blueprintStroke: Color
    let ripple: Color
    let accent: Color
    let ink: Color
    let inkSub: Color
    let inkMuted: Color
    let heroText: Color
    let vinylDisc: Color
    let swatchPrimary: Color
    let swatchSecondary: Color
    let isLight: Bool

    static func spec(for theme: ReportPosterTheme) -> JournalThemeSpec {
        switch theme {
        case .glacier:
            return JournalThemeSpec(
                bg: Color(hex: 0x0B0F17),
                heroCard: Color(hex: 0x23344C),
                leftSlab: Color(hex: 0x58789E).opacity(0.14),
                floatPillBg: Color(hex: 0x11161F).opacity(0.96),
                floatPillBorder: Color(hex: 0x2E4057).opacity(0.75),
                cardBg: Color(hex: 0x101723).opacity(0.89),
                blueprintStroke: Color(hex: 0x58789E).opacity(0.65),
                ripple: Color(hex: 0x7AA5D2),
                accent: Color(hex: 0x7BB3E0),
                ink: Color(hex: 0xF3EFE6),
                inkSub: Color(hex: 0xA6B7CB),
                inkMuted: Color(hex: 0x6F839B),
                heroText: Color(hex: 0xF4F1EA),
                vinylDisc: Color(hex: 0x182230),
                swatchPrimary: Color(hex: 0x23344C),
                swatchSecondary: Color(hex: 0x7BB3E0),
                isLight: false
            )
        case .paper:
            return JournalThemeSpec(
                bg: Color(hex: 0xF2EFE8),
                heroCard: Color(hex: 0x23354D),
                leftSlab: Color(hex: 0x6985A5).opacity(0.14),
                floatPillBg: Color(hex: 0xFAF8F3).opacity(0.97),
                floatPillBorder: Color(hex: 0xB8C5D4).opacity(0.78),
                cardBg: Color(hex: 0xFAF8F3).opacity(0.93),
                blueprintStroke: Color(hex: 0x6985A5).opacity(0.66),
                ripple: Color(hex: 0x5E82AA),
                accent: Color(hex: 0x2E5E8E),
                ink: Color(hex: 0x15202E),
                inkSub: Color(hex: 0x4E6178),
                inkMuted: Color(hex: 0x7C8EA3),
                heroText: Color(hex: 0xF4F1EA),
                vinylDisc: Color(hex: 0x1E2B3C),
                swatchPrimary: Color(hex: 0xF2EFE8),
                swatchSecondary: Color(hex: 0x2E5E8E),
                isLight: true
            )
        case .mist:
            return JournalThemeSpec(
                bg: Color(hex: 0x121A26),
                heroCard: Color(hex: 0x2B415E),
                leftSlab: Color(hex: 0x749BC4).opacity(0.15),
                floatPillBg: Color(hex: 0x16202E).opacity(0.96),
                floatPillBorder: Color(hex: 0x3A5270).opacity(0.75),
                cardBg: Color(hex: 0x172231).opacity(0.90),
                blueprintStroke: Color(hex: 0x6A8EB5).opacity(0.67),
                ripple: Color(hex: 0x8BB8E8),
                accent: Color(hex: 0x8CC4F0),
                ink: Color(hex: 0xF5F2EB),
                inkSub: Color(hex: 0xB3C4D8),
                inkMuted: Color(hex: 0x7D93AC),
                heroText: Color(hex: 0xF6F3EC),
                vinylDisc: Color(hex: 0x1B2738),
                swatchPrimary: Color(hex: 0x2B415E),
                swatchSecondary: Color(hex: 0x8CC4F0),
                isLight: false
            )
        }
    }
}

internal enum JournalCopyHelper {
    static func dateRangeStamp(for period: ListeningReportPeriod, now: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let comps = calendar.dateComponents([.year, .month, .day], from: now)
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        switch period {
        case .year:
            return String(format: "%04d.01.01 — %02d.%02d", y, m, d)
        case .month:
            return String(format: "%04d.%02d.01 — %02d.%02d", y, m, m, d)
        case .today:
            return String(format: "%04d.%02d.%02d", y, m, d)
        }
    }

    static func heroPillItems(for report: ListeningReport) -> [(label: String, value: String)] {
        let thirdItem: (String, String)
        if let peakHour = report.peakHour {
            thirdItem = ("高峰时段", String(format: "%02d:00", peakHour))
        } else if report.period == .today {
            thirdItem = ("相遇歌手", "\(report.uniqueArtistCount) 位")
        } else {
            thirdItem = ("累计播放", "\(report.totalPlayCount) 次")
        }

        if report.period == .today {
            return [
                ("今日播放", "\(report.totalPlayCount) 次"),
                ("听过曲目", "\(report.uniqueTrackCount) 首"),
                thirdItem
            ]
        } else {
            return [
                ("活跃天数", "\(report.activeDays) 天"),
                ("最长连续", "\(report.longestStreakDays) 天"),
                thirdItem
            ]
        }
    }

    static func poeticClosingQuote(for report: ListeningReport) -> String {
        let trimmed = report.closingQuote.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        return ListeningReportBuilder.resolveClosingQuote(
            period: report.period,
            personaTitle: report.persona.title,
            topTrackTitle: report.topTracks.first?.track.title,
            leadArtist: report.topArtists.first?.name,
            peakMonth: report.peakMonth,
            totalPlayCount: report.totalPlayCount,
            uniqueTrackCount: report.uniqueTrackCount,
            activeDays: report.activeDays,
            year: report.year
        )
    }

    static func personaProgressRatio(for report: ListeningReport) -> Double {
        let base: Double
        switch report.period {
        case .today: base = Double(report.totalPlayCount) / 12.0
        case .month: base = Double(report.activeDays) / 30.0
        case .year: base = Double(report.activeDays) / 120.0
        }
        return min(max(base, 0.22), 0.96)
    }

    static func completionDotCaption(for stat: RankedTrackStat) -> String {
        if stat.completedPlayCount > 0 {
            return "完播 \(stat.completedPlayCount) 次"
        } else if stat.listenedMs < 60_000 {
            return "不足 1 分钟"
        } else {
            return "听了 \(max(stat.listenedMs / 60_000, 1)) 分钟"
        }
    }

    static func circlePath(center: CGPoint, radius: CGFloat) -> Path {
        Path(
            ellipseIn: CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            )
        )
    }
}

internal struct ReportFlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let itemProposal = ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil)
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(itemProposal)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + lineSpacing
                rowHeight = 0
            }
            usedWidth = max(usedWidth, min(currentX + size.width, maxWidth))
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }

        return CGSize(
            width: maxWidth.isFinite ? maxWidth : usedWidth,
            height: currentY + rowHeight
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = max(bounds.width, 1)
        let itemProposal = ProposedViewSize(width: maxWidth, height: nil)
        var currentX: CGFloat = bounds.minX
        var currentY: CGFloat = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(itemProposal)
            let itemWidth = min(size.width, maxWidth)
            if currentX > bounds.minX && (currentX - bounds.minX) + itemWidth > maxWidth {
                currentX = bounds.minX
                currentY += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: itemWidth, height: size.height)
            )
            currentX += itemWidth + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

internal func lookupPosterCover(_ rawUrl: String?, in images: [String: UIImage]) -> UIImage? {
    guard let trimmed = rawUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
          !trimmed.isEmpty else {
        return nil
    }
    return images[trimmed]
}

// MARK: - Scannable Project Showcase & Download QR Colophon (Exported Posters Only)

internal enum ReportPosterQRCode {
    static let projectBrandTitle = "轻雪音乐 · LX Pure"
    static let projectTagline = "开源纯净双端原生音乐播放器 · Android & iOS"
    static let downloadDisplayUrl = "github.com/4everwrf/lx-pure/releases"
    static let downloadQrPayload = "https://github.com/4everwrf/lx-pure/releases"
    static let scanCaption = "扫码获取下载"

    static let sharedDownloadQRImage: UIImage? = generateQRImage(for: downloadQrPayload)

    static func generateQRImage(for payload: String) -> UIImage? {
        guard !payload.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let context = CIContext(options: nil)
        guard let cgImage = context.createCGImage(outputImage, from: outputImage.extent) else {
            return nil
        }
        let moduleW = max(cgImage.width, 1)
        let moduleH = max(cgImage.height, 1)
        let pixelScale = 4
        let targetSize = CGSize(width: moduleW * pixelScale, height: moduleH * pixelScale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let source = UIImage(cgImage: cgImage)
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: targetSize))
            ctx.cgContext.interpolationQuality = .none
            ctx.cgContext.setShouldAntialias(false)
            source.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }
}

internal struct ReportPosterDownloadColophon: View {
    let dividerColor: Color
    let dividerHeight: CGFloat
    let titleFont: Font
    let titleColor: Color
    let taglineColor: Color
    let urlColor: Color
    let stampText: String
    let stampColor: Color
    let qrBorderColor: Color
    let qrBorderWidth: CGFloat
    let qrCornerRadius: CGFloat
    let captionColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Rectangle()
                .fill(dividerColor)
                .frame(height: dividerHeight)

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(ReportPosterQRCode.projectBrandTitle)
                        .font(titleFont)
                        .foregroundColor(titleColor)
                        .lineLimit(1)

                    Text(ReportPosterQRCode.projectTagline)
                        .font(.system(size: 7.5, weight: .medium))
                        .foregroundColor(taglineColor)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(ReportPosterQRCode.downloadDisplayUrl)
                        .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(urlColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .padding(.top, 1)

                    Text(stampText)
                        .font(.system(size: 6.8, weight: .medium, design: .monospaced))
                        .foregroundColor(stampColor)
                        .lineLimit(1)
                        .padding(.top, 1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(spacing: 3) {
                    ZStack {
                        RoundedRectangle(cornerRadius: qrCornerRadius, style: .continuous)
                            .fill(Color.white)
                            .frame(width: 50, height: 50)
                            .overlay(
                                RoundedRectangle(cornerRadius: qrCornerRadius, style: .continuous)
                                    .stroke(qrBorderColor, lineWidth: qrBorderWidth)
                            )

                        if let qrImage = ReportPosterQRCode.sharedDownloadQRImage {
                            Image(uiImage: qrImage)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 44, height: 44)
                        }
                    }

                    Text(ReportPosterQRCode.scanCaption)
                        .font(.system(size: 6.5, weight: .medium))
                        .foregroundColor(captionColor)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ReportSharePayload: Identifiable {
    let id = UUID()
    let items: [Any]
}

private struct ReportShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Adaptive Top Masthead Palette across 3 Editions

private struct ReportMastheadPalette {
    let bg: Color
    let ink: Color
    let inkSub: Color
    let inkMuted: Color
    let accent: Color
    let buttonBg: Color
    let buttonStroke: Color
    let divider: Color
    let ctaBg: Color
    let ctaInk: Color
    let ripple: Color
    let isLight: Bool

    static func palette(for period: ListeningReportPeriod, todaySpec: JournalThemeSpec) -> ReportMastheadPalette {
        switch period {
        case .today:
            return ReportMastheadPalette(
                bg: todaySpec.bg,
                ink: todaySpec.ink,
                inkSub: todaySpec.inkSub,
                inkMuted: todaySpec.inkMuted,
                accent: todaySpec.accent,
                buttonBg: todaySpec.cardBg,
                buttonStroke: todaySpec.blueprintStroke.opacity(0.45),
                divider: todaySpec.blueprintStroke.opacity(0.38),
                ctaBg: todaySpec.heroCard,
                ctaInk: todaySpec.heroText,
                ripple: todaySpec.ripple,
                isLight: todaySpec.isLight
            )
        case .month:
            return ReportMastheadPalette(
                bg: Color(hex: 0xB5DAEE),
                ink: Color(hex: 0x111318),
                inkSub: Color(hex: 0x111318, alpha: 0.74),
                inkMuted: Color(hex: 0x111318, alpha: 0.54),
                accent: Color(hex: 0x111318),
                buttonBg: Color(hex: 0x111318, alpha: 0.08),
                buttonStroke: Color(hex: 0x111318, alpha: 0.28),
                divider: Color(hex: 0x111318, alpha: 0.22),
                ctaBg: Color(hex: 0x111318),
                ctaInk: Color(hex: 0xF5F3EE),
                ripple: Color(hex: 0x111318, alpha: 0.25),
                isLight: true
            )
        case .year:
            return ReportMastheadPalette(
                bg: Color(hex: 0x07090F),
                ink: Color(hex: 0xF6F2E9),
                inkSub: Color(hex: 0xC4CEE0),
                inkMuted: Color(hex: 0x7C8BA3),
                accent: Color(hex: 0xE8CA94),
                buttonBg: Color(hex: 0x111623, alpha: 0.88),
                buttonStroke: Color(hex: 0xE8CA94, alpha: 0.34),
                divider: Color(hex: 0xF6F2E9, alpha: 0.14),
                ctaBg: Color(hex: 0xEFE1C4),
                ctaInk: Color(hex: 0x07090F),
                ripple: Color(hex: 0xE8CA94, alpha: 0.32),
                isLight: false
            )
        }
    }
}

// MARK: - Root Listening Report View (3 Bespoke Editions: Today / Month / Year)

struct ListeningReportView: View {
    @Environment(\.lxPalette) private var lx

    @ObservedObject var libraryStore: LibraryStore
    let currentPlayingTrackId: String?
    let isPlaying: Bool
    let onCheckpointListeningSession: () -> Void
    let onPlayTrack: (Track, [Track]) -> Void
    let onTogglePlayPause: () -> Void
    let onClose: () -> Void

    @State private var selectedPeriod: ListeningReportPeriod = .year
    @State private var selectedPosterTheme: ReportPosterTheme = .glacier
    @State private var didInitTheme = false
    @State private var loadedReports: [ListeningReportPeriod: ListeningReport] = [:]
    @State private var posterCoverImages: [String: UIImage] = [:]
    @State private var isExportingPoster = false
    @State private var sharePayload: ReportSharePayload?
    @State private var exportNotice: String?

    @MainActor
    private var reportRefreshKey: String {
        "\(libraryStore.listeningEventsVersion)_\(libraryStore.favorites.count)_\(libraryStore.recentHistory.count)_\(libraryStore.userPlaylists.count)_\(libraryStore.downloads.count)"
    }

    @MainActor
    private var coverLoadKey: String {
        guard let active = loadedReports[selectedPeriod] else {
            return "loading_\(selectedPeriod.rawValue)"
        }
        let urls = collectPosterCoverUrls(for: active)
        return "\(active.period.rawValue)_\(active.totalPlayCount)_\(urls.joined(separator: "|"))"
    }

    var body: some View {
        let activeReport = loadedReports[selectedPeriod]
        let todaySpec = JournalThemeSpec.spec(for: selectedPosterTheme)
        let masthead = ReportMastheadPalette.palette(for: selectedPeriod, todaySpec: todaySpec)
        let dateStamp = JournalCopyHelper.dateRangeStamp(for: selectedPeriod)

        ZStack {
            masthead.bg
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.25), value: selectedPeriod)
                .animation(.easeInOut(duration: 0.25), value: selectedPosterTheme)

            VStack(spacing: 0) {
                JournalTopMasthead(
                    selectedPeriod: selectedPeriod,
                    dateStamp: dateStamp,
                    topTrack: activeReport?.topTracks.first?.track,
                    canExport: activeReport?.hasData == true,
                    isExporting: isExportingPoster,
                    currentPlayingTrackId: currentPlayingTrackId,
                    isPlaying: isPlaying,
                    masthead: masthead,
                    onSelectPeriod: { switchPeriod(to: $0) },
                    onToggleBgm: {
                        if let activeReport {
                            handlePlayOrToggleTopTrack(activeReport)
                        }
                    },
                    onExport: {
                        if let activeReport, activeReport.hasData {
                            exportPoster(for: activeReport)
                        }
                    },
                    onClose: onClose
                )

                TabView(selection: $selectedPeriod) {
                    ForEach(ListeningReportPeriod.allCases) { period in
                        reportPageView(for: period, todaySpec: todaySpec)
                            .tag(period)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let exportNotice {
                VStack {
                    Spacer()
                    Text(exportNotice)
                        .font(.system(size: 13, weight: .medium, design: .serif))
                        .foregroundColor(masthead.ink)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background {
                            Capsule()
                                .fill(masthead.bg.opacity(0.96))
                                .overlay(
                                    Capsule()
                                        .stroke(masthead.buttonStroke, lineWidth: 0.9)
                                )
                        }
                        .padding(.bottom, 28)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .preferredColorScheme(masthead.isLight ? .light : .dark)
        .onAppear {
            if !didInitTheme {
                selectedPosterTheme = lx.isDark ? .glacier : .paper
                didInitTheme = true
            }
        }
        .task(id: reportRefreshKey) {
            onCheckpointListeningSession()
            let priorityPeriod = selectedPeriod
            let primaryReport = await libraryStore.loadListeningReportAsync(period: priorityPeriod)
            guard !Task.isCancelled else { return }
            loadedReports[priorityPeriod] = primaryReport

            let otherPeriods = ListeningReportPeriod.allCases.filter { $0 != priorityPeriod }
            for other in otherPeriods {
                guard !Task.isCancelled else { return }
                let preloaded = await libraryStore.loadListeningReportAsync(period: other)
                guard !Task.isCancelled else { return }
                loadedReports[other] = preloaded
            }
        }
        .task(id: coverLoadKey) {
            guard let active = loadedReports[selectedPeriod] else { return }
            await preloadPosterCovers(for: active)
        }
        .sheet(item: $sharePayload) { payload in
            ReportShareSheet(items: payload.items)
        }
    }

    @ViewBuilder
    private func reportPageView(
        for period: ListeningReportPeriod,
        todaySpec: JournalThemeSpec
    ) -> some View {
        let pageMasthead = ReportMastheadPalette.palette(for: period, todaySpec: todaySpec)
        let pageDateStamp = JournalCopyHelper.dateRangeStamp(for: period)

        Group {
            if let report = loadedReports[period] {
                if report.hasData {
                    switch period {
                    case .today:
                        JournalScrollBody(
                            report: report,
                            dateStamp: pageDateStamp,
                            selectedTheme: $selectedPosterTheme,
                            spec: todaySpec,
                            currentPlayingTrackId: currentPlayingTrackId,
                            isPlaying: isPlaying,
                            isExportingPoster: isExportingPoster,
                            onTapTrack: { track in
                                handleTrackTap(track, in: report)
                            },
                            onExportPoster: {
                                exportPoster(for: report)
                            }
                        )
                    case .month:
                        MonthlyEditorialScrollBody(
                            report: report,
                            dateStamp: pageDateStamp,
                            currentPlayingTrackId: currentPlayingTrackId,
                            isPlaying: isPlaying,
                            isExportingPoster: isExportingPoster,
                            onTapTrack: { track in
                                handleTrackTap(track, in: report)
                            },
                            onExportPoster: {
                                exportPoster(for: report)
                            }
                        )
                    case .year:
                        AnnualReplayScrollBody(
                            report: report,
                            dateStamp: pageDateStamp,
                            currentPlayingTrackId: currentPlayingTrackId,
                            isPlaying: isPlaying,
                            isExportingPoster: isExportingPoster,
                            onTapTrack: { track in
                                handleTrackTap(track, in: report)
                            },
                            onExportPoster: {
                                exportPoster(for: report)
                            }
                        )
                    }
                } else {
                    JournalEmptyStateView(
                        period: period,
                        masthead: pageMasthead,
                        onPrimaryAction: {
                            if period == .today || period == .month {
                                switchPeriod(to: .year)
                            } else {
                                onClose()
                            }
                        }
                    )
                }
            } else {
                JournalLoadingView(masthead: pageMasthead)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { pageMasthead.bg }
    }

    private func handlePlayOrToggleTopTrack(_ activeReport: ListeningReport) {
        guard let topTrack = activeReport.topTracks.first?.track else { return }
        handleTrackTap(topTrack, in: activeReport)
    }

    private func handleTrackTap(_ track: Track, in activeReport: ListeningReport) {
        if currentPlayingTrackId == track.id {
            onTogglePlayPause()
        } else {
            let queue = activeReport.topTracks.map(\.track)
            let effectiveQueue = queue.contains(where: { $0.id == track.id }) ? queue : [track] + queue
            onPlayTrack(track, effectiveQueue)
        }
    }

    @MainActor
    private func switchPeriod(to newPeriod: ListeningReportPeriod) {
        guard newPeriod != selectedPeriod else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            selectedPeriod = newPeriod
        }
    }

    private func collectPosterCoverUrls(for report: ListeningReport) -> [String] {
        var urls: [String] = []
        var seen = Set<String>()
        func add(_ raw: String?) {
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty,
                  seen.insert(trimmed).inserted else { return }
            urls.append(trimmed)
        }
        for item in report.topTracks.prefix(5) {
            add(item.track.coverUrl)
        }
        for artist in report.topArtists.prefix(5) {
            add(artist.coverUrl)
        }
        add(report.lateNightTrack?.track.coverUrl)
        add(report.mostRepeatedTrack?.track.coverUrl)
        return urls
    }

    @MainActor
    private func preloadPosterCovers(for activeReport: ListeningReport) async {
        let urls = collectPosterCoverUrls(for: activeReport)
        guard !urls.isEmpty else { return }

        for url in urls {
            guard !Task.isCancelled else { return }
            if posterCoverImages[url] != nil { continue }
            if let img = await ImageMemoryCache.shared.loadImage(from: url, isThumbnail: false) {
                guard !Task.isCancelled else { return }
                posterCoverImages[url] = img
            }
        }
    }

    @MainActor
    private func renderPosterImage(
        for activeReport: ListeningReport,
        theme: ReportPosterTheme,
        dateStamp: String,
        coverImages: [String: UIImage]
    ) -> UIImage? {
        switch activeReport.period {
        case .today:
            let posterView = ListeningReportPosterView(
                report: activeReport,
                theme: theme,
                dateStamp: dateStamp,
                posterCoverImages: coverImages
            )
            let renderer = ImageRenderer(content: posterView)
            renderer.scale = 3.0
            renderer.proposedSize = ProposedViewSize(width: 360, height: nil)
            return renderer.uiImage
        case .month:
            let posterView = MonthlyEditorialPosterView(
                report: activeReport,
                dateStamp: dateStamp,
                posterCoverImages: coverImages
            )
            let renderer = ImageRenderer(content: posterView)
            renderer.scale = 3.0
            renderer.proposedSize = ProposedViewSize(width: 360, height: nil)
            return renderer.uiImage
        case .year:
            let posterView = AnnualReplayPosterView(
                report: activeReport,
                dateStamp: dateStamp,
                posterCoverImages: coverImages
            )
            let renderer = ImageRenderer(content: posterView)
            renderer.scale = 3.0
            renderer.proposedSize = ProposedViewSize(width: 360, height: nil)
            return renderer.uiImage
        }
    }

    @MainActor
    private func exportPoster(for activeReport: ListeningReport) {
        guard !isExportingPoster else { return }
        isExportingPoster = true

        let themeSnapshot = selectedPosterTheme
        let dateStampSnapshot = JournalCopyHelper.dateRangeStamp(for: activeReport.period)

        Task { @MainActor in
            defer { isExportingPoster = false }
            await preloadPosterCovers(for: activeReport)
            await Task.yield()

            let coverSnapshot = posterCoverImages
            guard let renderedImage = renderPosterImage(
                for: activeReport,
                theme: themeSnapshot,
                dateStamp: dateStampSnapshot,
                coverImages: coverSnapshot
            ) else {
                showNotice("长图生成失败，请稍后重试")
                return
            }

            // Encode lossless PNG off the MainActor to an ASCII temp filename.
            // Saving via "存储图像" inside UIActivityViewController requires NSPhotoLibraryAddUsageDescription in Info.plist.
            let editionTag: String
            switch activeReport.period {
            case .today: editionTag = themeSnapshot.rawValue
            case .month: editionTag = "vinyl"
            case .year: editionTag = "replay"
            }
            let safeFileName = "LXPure_Report_\(activeReport.period.asciiKey)_\(editionTag)_\(activeReport.year).png"
            let savedURL: URL? = await Task.detached(priority: .userInitiated) {
                let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(safeFileName)
                guard let pngData = renderedImage.pngData(),
                      (try? pngData.write(to: tempURL, options: .atomic)) != nil else {
                    return nil
                }
                return tempURL
            }.value

            if let savedURL {
                sharePayload = ReportSharePayload(items: [savedURL])
            } else {
                sharePayload = ReportSharePayload(items: [renderedImage])
            }
        }
    }

    @MainActor
    private func showNotice(_ message: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            exportNotice = message
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            withAnimation(.easeInOut(duration: 0.2)) {
                exportNotice = nil
            }
        }
    }
}

// MARK: - Docked Architectural Top Masthead (Zero Capsules)

private struct JournalTopMasthead: View {
    let selectedPeriod: ListeningReportPeriod
    let dateStamp: String
    let topTrack: Track?
    let canExport: Bool
    let isExporting: Bool
    let currentPlayingTrackId: String?
    let isPlaying: Bool
    let masthead: ReportMastheadPalette
    let onSelectPeriod: (ListeningReportPeriod) -> Void
    let onToggleBgm: () -> Void
    let onExport: () -> Void
    let onClose: () -> Void

    private var isTopTrackPlaying: Bool {
        guard let topTrack else { return false }
        return isPlaying && currentPlayingTrackId == topTrack.id
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: onClose) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(masthead.ink)
                        .frame(width: 32, height: 32, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")

                Text("聆听报告")
                    .font(.system(size: 20, weight: .bold, design: .serif))
                    .foregroundColor(masthead.ink)

                Spacer(minLength: 8)

                if topTrack != nil {
                    Button(action: onToggleBgm) {
                        Group {
                            if isTopTrackPlaying {
                                JournalEqualizerBars(color: masthead.accent, active: true, barHeight: 12)
                            } else {
                                Image(systemName: "music.note")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundColor(masthead.accent)
                            }
                        }
                        .frame(width: 34, height: 34)
                        .background {
                            Circle()
                                .fill(masthead.buttonBg)
                                .overlay(
                                    Circle()
                                        .stroke(masthead.buttonStroke, lineWidth: 0.8)
                                )
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isTopTrackPlaying ? "暂停主题单曲" : "播放主题单曲")
                }

                Button(action: onExport) {
                    Group {
                        if isExporting {
                            ProgressView()
                                .scaleEffect(0.75)
                                .tint(masthead.ink)
                        } else {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(canExport ? masthead.ink : masthead.inkMuted.opacity(0.5))
                        }
                    }
                    .frame(width: 34, height: 34)
                    .background {
                        Circle()
                            .fill(masthead.buttonBg)
                            .overlay(
                                Circle()
                                    .stroke(masthead.buttonStroke, lineWidth: 0.8)
                            )
                    }
                }
                .buttonStyle(.plain)
                .disabled(!canExport || isExporting)
                .accessibilityLabel("分享聆听长图")
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 10)

            HStack(alignment: .bottom, spacing: 12) {
                HStack(spacing: 26) {
                    ForEach(ListeningReportPeriod.allCases) { period in
                        let isSelected = period == selectedPeriod
                        Button {
                            onSelectPeriod(period)
                        } label: {
                            VStack(spacing: 5.5) {
                                Text(period.label)
                                    .font(
                                        isSelected
                                            ? .system(size: 15, weight: .bold, design: .serif)
                                            : .system(size: 14, weight: .medium)
                                    )
                                    .foregroundColor(isSelected ? masthead.ink : masthead.inkMuted)

                                Rectangle()
                                    .fill(isSelected ? masthead.accent : Color.clear)
                                    .frame(width: 20, height: 2)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer(minLength: 8)

                Text(dateStamp)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(masthead.inkMuted)
                    .lineLimit(1)
                    .padding(.bottom, 8)
            }
            .padding(.horizontal, 18)

            Rectangle()
                .fill(masthead.divider)
                .frame(height: 0.8)
        }
        .background { masthead.bg }
    }
}

// MARK: - Unified Vertical Scrollable Journal Body

private struct JournalScrollBody: View {
    let report: ListeningReport
    let dateStamp: String
    @Binding var selectedTheme: ReportPosterTheme
    let spec: JournalThemeSpec
    let currentPlayingTrackId: String?
    let isPlaying: Bool
    let isExportingPoster: Bool
    let onTapTrack: (Track) -> Void
    let onExportPoster: () -> Void

    private var hasMonthlyArchive: Bool {
        report.period == .year && report.monthlyMinutes.contains(where: { $0 > 0 })
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 18) {
                JournalSplitHeroSection(report: report, spec: spec)

                JournalPersonaSection(report: report, spec: spec)

                if report.hasPreciseHourlyData {
                    JournalRhythmSection(
                        report: report,
                        spec: spec,
                        onTapLateNightTrack: onTapTrack
                    )
                    if hasMonthlyArchive {
                        JournalMonthlyArchiveSection(report: report, spec: spec)
                    }
                } else {
                    JournalCollectionSection(report: report, spec: spec)
                }

                if !report.topTracks.isEmpty {
                    JournalSelectedWorksSection(
                        tracks: Array(report.topTracks.prefix(5)),
                        spec: spec,
                        currentPlayingTrackId: currentPlayingTrackId,
                        isPlaying: isPlaying,
                        onTapTrack: onTapTrack
                    )
                }

                if !report.topArtists.isEmpty {
                    JournalFavoriteArtistsSection(
                        artists: Array(report.topArtists.prefix(5)),
                        spec: spec
                    )
                }

                JournalClosingAndEditionFooter(
                    report: report,
                    dateStamp: dateStamp,
                    selectedTheme: $selectedTheme,
                    spec: spec,
                    isExportingPoster: isExportingPoster,
                    onExportPoster: onExportPoster
                )
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
            .background {
                JournalRippleConstellation(color: spec.ripple)
                    .allowsHitTesting(false)
            }
        }
        .background {
            spec.bg.ignoresSafeArea()
        }
    }
}

// MARK: - Section A: Asymmetric Split Hero Bento

private struct JournalSplitHeroSection: View {
    let report: ListeningReport
    let spec: JournalThemeSpec

    var body: some View {
        let heroParts = ListeningReportFormatter.heroDurationParts(report.totalListenedMs)
        let pills = JournalCopyHelper.heroPillItems(for: report)

        GeometryReader { geo in
            let totalWidth = max(geo.size.width, 1)
            let gap: CGFloat = 12
            let leftWidth = floor((totalWidth - gap) * 0.44)
            let rightWidth = max(totalWidth - gap - leftWidth, 1)

            HStack(alignment: .center, spacing: gap) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(spec.leftSlab)
                        .frame(width: leftWidth * 0.86, height: 174)

                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(pills.enumerated()), id: \.offset) { index, item in
                            JournalFloatingMetricPill(
                                label: item.label,
                                value: item.value,
                                spec: spec
                            )
                            .padding(.leading, index == 1 ? 14 : 0)
                        }
                    }
                    .frame(width: leftWidth, alignment: .leading)
                }
                .frame(width: leftWidth, height: 184)

                VStack(alignment: .trailing, spacing: 0) {
                    Text(report.period == .today ? "今日聆听" : "聆听报告")
                        .font(.system(size: 13, weight: .semibold, design: .serif))
                        .foregroundColor(spec.heroText.opacity(0.78))
                        .tracking(2)

                    Spacer(minLength: 8)

                    Text(heroParts.value)
                        .font(.system(size: 72, weight: .bold, design: .serif))
                        .foregroundColor(spec.heroText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .shadow(color: Color.black.opacity(0.28), radius: 8, x: 0, y: 4)

                    Spacer(minLength: 4)

                    Text(heroParts.unit)
                        .font(.system(size: 15, weight: .medium, design: .serif))
                        .foregroundColor(spec.heroText.opacity(0.86))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .frame(width: rightWidth, height: 184, alignment: .trailing)
                .background {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(spec.heroCard)
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(spec.blueprintStroke.opacity(0.42), lineWidth: 0.9)
                        )
                }
            }
        }
        .frame(height: 184)
    }
}

private struct JournalFloatingMetricPill: View {
    let label: String
    let value: String
    let spec: JournalThemeSpec

    var body: some View {
        HStack(spacing: 7) {
            JournalConcentricNode(color: spec.accent, outerDiameter: 9)

            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(spec.inkMuted)
                    .lineLimit(1)

                Text(value)
                    .font(.system(size: 14, weight: .bold, design: .serif))
                    .foregroundColor(spec.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(spec.floatPillBg)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(spec.floatPillBorder, lineWidth: 0.85)
                )
        }
    }
}

// MARK: - Section B: Persona Blueprint Card

private struct JournalPersonaSection: View {
    let report: ListeningReport
    let spec: JournalThemeSpec

    var body: some View {
        GlacierBlueprintCard(
            chineseTitle: "本期画像",
            englishTag: "PERSONA",
            spec: spec
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(report.persona.title)
                        .font(.system(size: 24, weight: .bold, design: .serif))
                        .foregroundColor(spec.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    Spacer(minLength: 4)

                    Text("\(report.uniqueTrackCount) 首 · \(report.uniqueArtistCount) 位创作者")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(spec.inkSub)
                        .lineLimit(1)
                }

                JournalPearlDotMeter(
                    totalDots: 22,
                    ratio: JournalCopyHelper.personaProgressRatio(for: report),
                    activeColor: spec.accent,
                    inactiveColor: spec.blueprintStroke.opacity(0.32),
                    dotSize: 5.5
                )

                Text(report.persona.subtitle)
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundColor(spec.inkSub)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)

                if !report.persona.tags.isEmpty {
                    ReportFlowLayout(spacing: 8, lineSpacing: 8) {
                        ForEach(report.persona.tags, id: \.self) { tag in
                            Text("# \(tag)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(spec.inkSub)
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .stroke(spec.blueprintStroke.opacity(0.55), lineWidth: 0.8)
                                }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Section C: 24H Acoustic Spindle Rhythm / 12M Archive / Collection

private struct JournalRhythmSection: View {
    let report: ListeningReport
    let spec: JournalThemeSpec
    let onTapLateNightTrack: (Track) -> Void

    var body: some View {
        GlacierBlueprintCard(
            chineseTitle: "一日节律",
            englishTag: "24H RHYTHM",
            spec: spec
        ) {
            VStack(alignment: .leading, spacing: 10) {
                SpindleRhythmCanvas(
                    hourlyMinutes: report.hourlyMinutes,
                    accent: spec.accent,
                    axisColor: spec.blueprintStroke.opacity(0.35),
                    ringColor: spec.ink.opacity(0.85)
                )
                .frame(height: 104)

                HStack {
                    ForEach(["00", "06", "12", "18", "24"], id: \.self) { mark in
                        Text(mark)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(spec.inkMuted)
                        if mark != "24" {
                            Spacer()
                        }
                    }
                }

                HStack(alignment: .center, spacing: 8) {
                    if let peakLabel = report.peakHourLabel {
                        Text("高峰 · \(peakLabel)")
                            .font(.system(size: 13, weight: .semibold, design: .serif))
                            .foregroundColor(spec.ink)
                    }
                    Spacer()
                    Text("共 \(report.totalPlayCount) 次播放")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(spec.inkMuted)
                }

                if let lateTrack = report.lateNightTrack {
                    Rectangle()
                        .fill(spec.blueprintStroke.opacity(0.28))
                        .frame(height: 0.7)
                        .padding(.vertical, 2)

                    Button {
                        onTapLateNightTrack(lateTrack.track)
                    } label: {
                        HStack(spacing: 10) {
                            Text("☾ 深夜相伴")
                                .font(.system(size: 11, weight: .semibold, design: .serif))
                                .foregroundColor(spec.accent)
                                .fixedSize(horizontal: true, vertical: false)

                            Text("《\(lateTrack.track.title)》")
                                .font(.system(size: 13, weight: .semibold, design: .serif))
                                .foregroundColor(spec.ink)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            Text(lateTrack.track.artist)
                                .font(.system(size: 11, weight: .regular))
                                .foregroundColor(spec.inkMuted)
                                .lineLimit(1)

                            Image(systemName: "play.fill")
                                .font(.system(size: 10))
                                .foregroundColor(spec.accent)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct JournalMonthlyArchiveSection: View {
    let report: ListeningReport
    let spec: JournalThemeSpec

    var body: some View {
        let maxMinute = max(report.monthlyMinutes.max() ?? 1, 1)

        GlacierBlueprintCard(
            chineseTitle: "四季轨迹",
            englishTag: "12M ARCHIVE",
            spec: spec
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(0..<12, id: \.self) { idx in
                        let mins = idx < report.monthlyMinutes.count ? report.monthlyMinutes[idx] : 0
                        let ratio = Double(mins) / Double(maxMinute)
                        let isPeak = report.peakMonth == (idx + 1) && mins > 0
                        VStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(
                                    isPeak
                                        ? spec.accent
                                        : (mins > 0 ? spec.accent.opacity(0.45) : spec.blueprintStroke.opacity(0.22))
                                )
                                .frame(height: max(CGFloat(ratio) * 52, 4))

                            Text("\(idx + 1)")
                                .font(.system(size: 9, weight: isPeak ? .bold : .regular, design: .monospaced))
                                .foregroundColor(isPeak ? spec.ink : spec.inkMuted)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 70, alignment: .bottom)

                if let peakMonth = report.peakMonth {
                    Text("最常聆听的月份 · \(peakMonth) 月")
                        .font(.system(size: 12, weight: .medium, design: .serif))
                        .foregroundColor(spec.inkSub)
                }
            }
        }
    }
}

private struct JournalCollectionSection: View {
    let report: ListeningReport
    let spec: JournalThemeSpec

    var body: some View {
        GlacierBlueprintCard(
            chineseTitle: "曲库馆藏",
            englishTag: "COLLECTION",
            spec: spec
        ) {
            VStack(alignment: .leading, spacing: 14) {
                if !report.platformShares.isEmpty {
                    VStack(spacing: 9) {
                        ForEach(report.platformShares.prefix(4)) { share in
                            HStack(spacing: 10) {
                                Text(share.label)
                                    .font(.system(size: 12, weight: .medium, design: .serif))
                                    .foregroundColor(spec.ink)
                                    .frame(width: 66, alignment: .leading)
                                    .lineLimit(1)

                                JournalPearlDotMeter(
                                    totalDots: 14,
                                    ratio: share.ratio,
                                    activeColor: spec.accent,
                                    inactiveColor: spec.blueprintStroke.opacity(0.28),
                                    dotSize: 5
                                )

                                Text("\(Int((share.ratio * 100).rounded()))%")
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundColor(spec.inkSub)
                                    .frame(width: 36, alignment: .trailing)
                            }
                        }
                    }

                    Rectangle()
                        .fill(spec.blueprintStroke.opacity(0.3))
                        .frame(height: 0.7)
                }

                HStack(spacing: 0) {
                    JournalCollectionStatCell(label: "喜欢", value: "\(report.favoritesCount)", spec: spec)
                    JournalCollectionStatCell(label: "歌单", value: "\(report.playlistsCount)", spec: spec)
                    JournalCollectionStatCell(label: "收录", value: "\(report.totalPlaylistTracksCount)", spec: spec)
                    JournalCollectionStatCell(label: "离线", value: "\(report.downloadsCount)", spec: spec)
                }
            }
        }
    }
}

private struct JournalCollectionStatCell: View {
    let label: String
    let value: String
    let spec: JournalThemeSpec

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .serif))
                .foregroundColor(spec.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(spec.inkMuted)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Section D: Selected Works (Zero-Overlap Mini Vinyl + True Completion Pearl Meter)

private struct JournalSelectedWorksSection: View {
    let tracks: [RankedTrackStat]
    let spec: JournalThemeSpec
    let currentPlayingTrackId: String?
    let isPlaying: Bool
    let onTapTrack: (Track) -> Void

    var body: some View {
        GlacierBlueprintCard(
            chineseTitle: "相伴作品",
            englishTag: "SELECTED WORKS",
            spec: spec
        ) {
            VStack(spacing: 0) {
                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, item in
                    let isActive = currentPlayingTrackId == item.track.id
                    let isCurrentlyPlaying = isActive && isPlaying
                    let completionRatio = item.completedPlayCount > 0 ? 1.0 : item.bestCompletionRatio

                    Button {
                        onTapTrack(item.track)
                    } label: {
                        HStack(alignment: .center, spacing: 14) {
                            MiniVinylCoverThumb(
                                coverUrl: item.track.coverUrl,
                                vinylColor: spec.vinylDisc,
                                accentColor: spec.accent,
                                borderColor: spec.blueprintStroke.opacity(0.45)
                            )

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .center, spacing: 6) {
                                    Text(String(format: "TRACK %02d", index + 1))
                                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                        .foregroundColor(spec.accent)

                                    Spacer(minLength: 4)

                                    if isCurrentlyPlaying {
                                        JournalEqualizerBars(color: spec.accent, active: true, barHeight: 11)
                                    } else {
                                        Text(JournalCopyHelper.completionDotCaption(for: item))
                                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                            .foregroundColor(spec.inkMuted)
                                            .fixedSize(horizontal: true, vertical: false)
                                    }
                                }

                                Text(item.track.title)
                                    .font(.system(size: 15, weight: .bold, design: .serif))
                                    .foregroundColor(isActive ? spec.accent : spec.ink)
                                    .lineLimit(1)

                                HStack(spacing: 8) {
                                    Text(item.track.artist)
                                        .font(.system(size: 11.5, weight: .regular))
                                        .foregroundColor(spec.inkSub)
                                        .lineLimit(1)

                                    Spacer(minLength: 4)

                                    JournalPearlDotMeter(
                                        totalDots: 16,
                                        ratio: completionRatio,
                                        activeColor: spec.accent,
                                        inactiveColor: spec.blueprintStroke.opacity(0.28),
                                        dotSize: 4,
                                        strictPartialCap: item.completedPlayCount == 0
                                    )
                                    .frame(width: 96)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if index < tracks.count - 1 {
                        Rectangle()
                            .fill(spec.blueprintStroke.opacity(0.24))
                            .frame(height: 0.65)
                    }
                }
            }
        }
    }
}

// MARK: - Section E: Favorite Artists

private struct JournalFavoriteArtistsSection: View {
    let artists: [RankedArtistStat]
    let spec: JournalThemeSpec

    var body: some View {
        let maxPlays = max(artists.first?.playCount ?? 1, 1)

        GlacierBlueprintCard(
            chineseTitle: "偏爱创作者",
            englishTag: "FAVORITE ARTISTS",
            spec: spec
        ) {
            VStack(alignment: .leading, spacing: 14) {
                if let topArtist = artists.first {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .stroke(spec.blueprintStroke.opacity(0.55), lineWidth: 1)
                                .frame(width: 62, height: 62)

                            Circle()
                                .stroke(spec.accent.opacity(0.45), lineWidth: 0.8)
                                .frame(width: 56, height: 56)

                            AlbumArtworkView(
                                url: topArtist.coverUrl,
                                size: 48,
                                cornerRadius: 24,
                                isThumbnail: true
                            )
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("01 · MUSE")
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .foregroundColor(spec.accent)

                            Text(topArtist.name)
                                .font(.system(size: 19, weight: .bold, design: .serif))
                                .foregroundColor(spec.ink)
                                .lineLimit(1)

                            Text("\(topArtist.distinctTracks) 首作品 · 播放 \(topArtist.playCount) 次")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(spec.inkSub)
                                .lineLimit(1)

                            if !topArtist.topTrackTitle.isEmpty {
                                Text("常听《\(topArtist.topTrackTitle)》")
                                    .font(.system(size: 11, weight: .regular, design: .serif))
                                    .foregroundColor(spec.inkMuted)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }

                if artists.count > 1 {
                    Rectangle()
                        .fill(spec.blueprintStroke.opacity(0.28))
                        .frame(height: 0.7)

                    VStack(spacing: 10) {
                        ForEach(Array(artists.dropFirst().enumerated()), id: \.element.id) { idx, artist in
                            let rank = idx + 2
                            let ratio = Double(artist.playCount) / Double(maxPlays)

                            HStack(spacing: 10) {
                                Text(String(format: "%02d", rank))
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundColor(spec.inkMuted)
                                    .frame(width: 22, alignment: .leading)

                                Text(artist.name)
                                    .font(.system(size: 13.5, weight: .semibold, design: .serif))
                                    .foregroundColor(spec.ink)
                                    .lineLimit(1)
                                    .layoutPriority(1)

                                Spacer(minLength: 6)

                                JournalPearlDotMeter(
                                    totalDots: 14,
                                    ratio: ratio,
                                    activeColor: spec.accent,
                                    inactiveColor: spec.blueprintStroke.opacity(0.28),
                                    dotSize: 4
                                )
                                .frame(width: 84)

                                Text("\(artist.playCount)次")
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundColor(spec.inkMuted)
                                    .frame(width: 38, alignment: .trailing)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Section F: Poetic Closing Quote, 3-Edition Switcher & Export Button

private struct JournalClosingAndEditionFooter: View {
    let report: ListeningReport
    let dateStamp: String
    @Binding var selectedTheme: ReportPosterTheme
    let spec: JournalThemeSpec
    let isExportingPoster: Bool
    let onExportPoster: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 10) {
                JournalConcentricNode(color: spec.accent, outerDiameter: 11)

                Text(JournalCopyHelper.poeticClosingQuote(for: report))
                    .font(.system(size: 13.5, weight: .regular, design: .serif))
                    .foregroundColor(spec.inkSub)
                    .multilineTextAlignment(.center)
                    .lineSpacing(5)
                    .padding(.horizontal, 12)
            }
            .padding(.top, 8)

            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    ForEach(ReportPosterTheme.allCases) { theme in
                        let themeSpec = JournalThemeSpec.spec(for: theme)
                        let isSelected = theme == selectedTheme

                        Button {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                selectedTheme = theme
                            }
                        } label: {
                            HStack(spacing: 7) {
                                ZStack {
                                    Circle()
                                        .fill(themeSpec.swatchPrimary)
                                        .frame(width: 14, height: 14)
                                        .overlay(
                                            Circle()
                                                .stroke(spec.blueprintStroke.opacity(0.65), lineWidth: 0.7)
                                        )
                                    Circle()
                                        .fill(themeSpec.swatchSecondary)
                                        .frame(width: 5.5, height: 5.5)
                                }

                                Text(theme.label)
                                    .font(.system(size: 12, weight: isSelected ? .bold : .medium, design: .serif))
                                    .foregroundColor(isSelected ? spec.ink : spec.inkMuted)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(isSelected ? spec.floatPillBg : spec.cardBg.opacity(0.5))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .stroke(
                                                isSelected ? spec.accent : spec.blueprintStroke.opacity(0.36),
                                                lineWidth: isSelected ? 1.15 : 0.75
                                            )
                                    )
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                Button(action: onExportPoster) {
                    HStack(spacing: 8) {
                        if isExportingPoster {
                            ProgressView()
                                .scaleEffect(0.85)
                                .tint(spec.heroText)
                        } else {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 14, weight: .medium))
                        }
                        Text(isExportingPoster ? "正在印制聆听长图…" : "保存 / 分享私人聆听长图")
                            .font(.system(size: 14.5, weight: .semibold, design: .serif))
                            .tracking(0.6)
                    }
                    .foregroundColor(spec.heroText)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(spec.heroCard)
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(spec.accent.opacity(0.42), lineWidth: 0.9)
                            )
                    }
                }
                .buttonStyle(.plain)
                .disabled(isExportingPoster)
            }

            VStack(spacing: 6) {
                Rectangle()
                    .fill(spec.blueprintStroke.opacity(0.32))
                    .frame(height: 0.7)

                HStack {
                    Text("轻雪音乐 · 私人聆听报告")
                        .font(.system(size: 11, weight: .medium, design: .serif))
                        .foregroundColor(spec.inkMuted)
                    Spacer()
                    Text("LX PURE · \(dateStamp)")
                        .font(.system(size: 10, weight: .regular, design: .monospaced))
                        .foregroundColor(spec.inkMuted)
                }
            }
            .padding(.top, 4)
        }
    }
}

// MARK: - Reusable Architectural Primitives (Blueprint Card, Mini Vinyl, Spindle Waveform, Ripples)

private struct GlacierBlueprintCard<Content: View>: View {
    let chineseTitle: String
    let englishTag: String
    let spec: JournalThemeSpec
    var compact: Bool = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 12) {
            VStack(alignment: .leading, spacing: compact ? 4 : 7) {
                HStack(alignment: .center, spacing: compact ? 5 : 7) {
                    JournalConcentricNode(
                        color: spec.accent,
                        outerDiameter: compact ? 7 : 9.5
                    )
                    Text(chineseTitle)
                        .font(.system(size: compact ? 10 : 14, weight: .bold, design: .serif))
                        .foregroundColor(spec.ink)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text(englishTag)
                        .font(.system(size: compact ? 7 : 9.5, weight: .medium, design: .monospaced))
                        .foregroundColor(spec.inkMuted)
                        .tracking(compact ? 0.6 : 1.0)
                        .lineLimit(1)
                }

                JournalAcousticHorizonRule(color: spec.blueprintStroke.opacity(0.45))
                    .frame(height: compact ? 4 : 5)
            }

            content()
        }
        .padding(.horizontal, compact ? 10 : 16)
        .padding(.vertical, compact ? 7.5 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: compact ? 10 : 16, style: .continuous)
                .fill(spec.cardBg)
                .overlay(
                    RoundedRectangle(cornerRadius: compact ? 10 : 16, style: .continuous)
                        .stroke(spec.blueprintStroke.opacity(0.46), lineWidth: compact ? 0.7 : 0.85)
                )
        }
    }
}

private struct JournalConcentricNode: View {
    let color: Color
    var outerDiameter: CGFloat = 9

    var body: some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.72), lineWidth: 1)
                .frame(width: outerDiameter, height: outerDiameter)
            Circle()
                .fill(color)
                .frame(width: outerDiameter * 0.42, height: outerDiameter * 0.42)
        }
    }
}

private struct JournalAcousticHorizonRule: View {
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            guard size.width > 0, size.height > 0 else { return }
            let midY = size.height * 0.5
            var line = Path()
            line.move(to: CGPoint(x: 0, y: midY))
            line.addLine(to: CGPoint(x: size.width, y: midY))
            ctx.stroke(line, with: .color(color), lineWidth: 0.75)

            let notches: [CGFloat] = [0.18, 0.42, 0.68, 0.88]
            for frac in notches {
                let x = size.width * frac
                var tick = Path()
                tick.move(to: CGPoint(x: x, y: 0))
                tick.addLine(to: CGPoint(x: x, y: size.height))
                ctx.stroke(tick, with: .color(color), lineWidth: 0.75)
            }
        }
    }
}

private struct JournalPearlDotMeter: View {
    let totalDots: Int
    let ratio: Double
    let activeColor: Color
    let inactiveColor: Color
    var dotSize: CGFloat = 5
    var strictPartialCap: Bool = false

    var body: some View {
        let safeTotal = max(totalDots, 1)
        let clamped = min(max(ratio, 0), 1)
        let filledCount: Int = {
            if clamped <= 0 { return 0 }
            if strictPartialCap {
                if clamped >= 0.99 { return safeTotal }
                let upper = max(safeTotal - 2, 2)
                return min(max(Int(clamped * Double(safeTotal)), 2), upper)
            }
            if clamped >= 0.99 { return safeTotal }
            return max(1, Int((clamped * Double(safeTotal)).rounded()))
        }()

        HStack(spacing: 0) {
            ForEach(0..<safeTotal, id: \.self) { idx in
                Circle()
                    .fill(idx < filledCount ? activeColor : inactiveColor)
                    .frame(width: dotSize, height: dotSize)
                if idx < safeTotal - 1 {
                    Spacer(minLength: 1)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Fixed 66×50 frame: 50×50 cover on the left + peeking dark-slate vinyl centered at x=42 (radius 23 -> right edge 65pt).
/// Followed by 14pt HStack spacing, guaranteeing zero overlap with TRACK 01 or song titles on every theme.
private struct MiniVinylCoverThumb: View {
    let coverUrl: String?
    let vinylColor: Color
    let accentColor: Color
    let borderColor: Color

    var body: some View {
        ZStack(alignment: .leading) {
            Canvas { ctx, _ in
                let center = CGPoint(x: 42, y: 25)
                let radius: CGFloat = 23
                ctx.fill(JournalCopyHelper.circlePath(center: center, radius: radius), with: .color(vinylColor))
                ctx.stroke(JournalCopyHelper.circlePath(center: center, radius: radius - 0.5), with: .color(borderColor), lineWidth: 0.8)
                ctx.stroke(JournalCopyHelper.circlePath(center: center, radius: 17.5), with: .color(Color.white.opacity(0.10)), lineWidth: 0.7)
                ctx.stroke(JournalCopyHelper.circlePath(center: center, radius: 12.5), with: .color(Color.white.opacity(0.08)), lineWidth: 0.7)
                ctx.fill(JournalCopyHelper.circlePath(center: center, radius: 7.5), with: .color(accentColor.opacity(0.85)))
                ctx.fill(JournalCopyHelper.circlePath(center: center, radius: 2.3), with: .color(vinylColor))
            }
            .frame(width: 66, height: 50)

            AlbumArtworkView(
                url: coverUrl,
                size: 50,
                cornerRadius: 7,
                isThumbnail: true
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(borderColor, lineWidth: 0.8)
            )
        }
        .frame(width: 66, height: 50, alignment: .leading)
    }
}

/// Mirrored closed-tip acoustic spindle waveform: cosine-interpolated over 24 hours with
/// sin(pi * t)^0.28 edge taper so both 00 and 24 close cleanly onto the horizon axis.
private struct SpindleRhythmCanvas: View {
    let hourlyMinutes: [Int]
    let accent: Color
    let axisColor: Color
    let ringColor: Color

    var body: some View {
        Canvas { ctx, size in
            guard size.width > 4, size.height > 8 else { return }
            let w = size.width
            let h = size.height
            let midY = h * 0.5
            let maxAmp = h * 0.44

            let normalized = Self.normalizedHours(from: hourlyMinutes)
            let controlX = Self.controlXPositions()
            let controlY = [0.0] + normalized + [0.0]

            let sampleCount = 144
            var upperPoints: [CGPoint] = []
            var lowerPoints: [CGPoint] = []
            upperPoints.reserveCapacity(sampleCount + 1)
            lowerPoints.reserveCapacity(sampleCount + 1)

            for step in 0...sampleCount {
                let t = Double(step) / Double(sampleCount)
                let rawVal = Self.cosineSample(at: t, xs: controlX, ys: controlY)
                let sinEdge = max(sin(Double.pi * t), 0.0)
                let taper = pow(sinEdge, 0.28)
                let amp = CGFloat(rawVal * taper) * maxAmp
                let x = CGFloat(t) * w
                upperPoints.append(CGPoint(x: x, y: midY - amp))
                lowerPoints.append(CGPoint(x: x, y: midY + amp))
            }

            // Horizon axis hairline
            var axis = Path()
            axis.move(to: CGPoint(x: 0, y: midY))
            axis.addLine(to: CGPoint(x: w, y: midY))
            ctx.stroke(axis, with: .color(axisColor), lineWidth: 0.8)

            // Closed spindle fill
            var fillPath = Path()
            if let first = upperPoints.first {
                fillPath.move(to: first)
                for pt in upperPoints.dropFirst() {
                    fillPath.addLine(to: pt)
                }
                for pt in lowerPoints.reversed() {
                    fillPath.addLine(to: pt)
                }
                fillPath.closeSubpath()
            }
            ctx.fill(fillPath, with: .color(accent.opacity(0.22)))

            // Upper & lower contour strokes
            var upperPath = Path()
            if let first = upperPoints.first {
                upperPath.move(to: first)
                for pt in upperPoints.dropFirst() {
                    upperPath.addLine(to: pt)
                }
            }
            var lowerPath = Path()
            if let first = lowerPoints.first {
                lowerPath.move(to: first)
                for pt in lowerPoints.dropFirst() {
                    lowerPath.addLine(to: pt)
                }
            }
            ctx.stroke(upperPath, with: .color(accent), lineWidth: 1.2)
            ctx.stroke(lowerPath, with: .color(accent.opacity(0.85)), lineWidth: 1.1)

            // Tiny concentric acoustic rings inside the top 1-3 separated peaks
            let peaks = Self.separatedPeakHours(from: hourlyMinutes, maxCount: 3, minHourGap: 3)
            for peakHour in peaks {
                let t = (Double(peakHour) + 0.5) / 24.0
                let x = CGFloat(t) * w
                let amp = CGFloat(normalized[peakHour]) * maxAmp
                let outerR = min(max(amp * 0.26, 3.0), 6.5)
                let innerR = outerR * 0.48
                let center = CGPoint(x: x, y: midY)
                ctx.stroke(
                    JournalCopyHelper.circlePath(center: center, radius: outerR),
                    with: .color(ringColor.opacity(0.65)),
                    lineWidth: 0.9
                )
                ctx.fill(
                    JournalCopyHelper.circlePath(center: center, radius: innerR),
                    with: .color(accent)
                )
            }
        }
    }

    private static func normalizedHours(from raw: [Int]) -> [Double] {
        let padded = (0..<24).map { idx in idx < raw.count ? max(raw[idx], 0) : 0 }
        let peak = max(padded.max() ?? 0, 1)
        return padded.map { val in
            guard val > 0 else { return 0.0 }
            let linear = Double(val) / Double(peak)
            return 0.14 + 0.86 * sqrt(linear)
        }
    }

    private static func controlXPositions() -> [Double] {
        var xs: [Double] = [0.0]
        xs.reserveCapacity(26)
        for h in 0..<24 {
            xs.append((Double(h) + 0.5) / 24.0)
        }
        xs.append(1.0)
        return xs
    }

    private static func cosineSample(at x: Double, xs: [Double], ys: [Double]) -> Double {
        guard xs.count == ys.count, xs.count >= 2 else { return 0.0 }
        if x <= xs[0] { return ys[0] }
        if x >= xs[xs.count - 1] { return ys[ys.count - 1] }
        for i in 0..<(xs.count - 1) {
            if x >= xs[i] && x <= xs[i + 1] {
                let span = xs[i + 1] - xs[i]
                let localT = span > 0 ? (x - xs[i]) / span : 0.0
                let mu = (1.0 - cos(localT * Double.pi)) * 0.5
                return ys[i] * (1.0 - mu) + ys[i + 1] * mu
            }
        }
        return 0.0
    }

    private static func separatedPeakHours(from raw: [Int], maxCount: Int, minHourGap: Int) -> [Int] {
        let ranked = (0..<24)
            .map { idx in (hour: idx, minutes: idx < raw.count ? raw[idx] : 0) }
            .filter { $0.minutes > 0 }
            .sorted { lhs, rhs in
                if lhs.minutes != rhs.minutes { return lhs.minutes > rhs.minutes }
                return lhs.hour < rhs.hour
            }
        var chosen: [Int] = []
        for candidate in ranked {
            if chosen.allSatisfy({ abs($0 - candidate.hour) >= minHourGap }) {
                chosen.append(candidate.hour)
                if chosen.count >= maxCount { break }
            }
        }
        return chosen
    }
}

private struct JournalRippleConstellation: View {
    let color: Color
    var clipTopY: CGFloat = 0

    var body: some View {
        Canvas { ctx, size in
            guard size.width > 0, size.height > 0 else { return }
            if clipTopY > 0 {
                ctx.clip(to: Path(CGRect(x: 0, y: clipTopY, width: size.width, height: max(size.height - clipTopY, 0))))
            }

            let centers: [(CGPoint, [CGFloat], Double)] = [
                (CGPoint(x: size.width * 0.14, y: 120), [28, 52, 78], 0.18),
                (CGPoint(x: size.width * 0.88, y: 240), [22, 44, 68], 0.14),
                (CGPoint(x: size.width * 0.10, y: size.height * 0.62), [24, 46], 0.12),
                (CGPoint(x: size.width * 0.86, y: max(size.height - 130, 360)), [26, 50, 76], 0.16)
            ]

            for (center, radii, baseAlpha) in centers {
                for (idx, radius) in radii.enumerated() {
                    let alpha = max(baseAlpha - Double(idx) * 0.035, 0.07)
                    ctx.stroke(
                        JournalCopyHelper.circlePath(center: center, radius: radius),
                        with: .color(color.opacity(alpha)),
                        lineWidth: 1.0
                    )
                }
                ctx.fill(
                    JournalCopyHelper.circlePath(center: center, radius: 2.2),
                    with: .color(color.opacity(baseAlpha + 0.06))
                )
            }
        }
    }
}

internal struct JournalEqualizerBars: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    let color: Color
    let active: Bool
    var barHeight: CGFloat = 12

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !active || reduceMotion || scenePhase != .active)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let h1 = active ? CGFloat(0.35 + 0.65 * abs(sin(t * 5.2))) : 0.45
            let h2 = active ? CGFloat(0.35 + 0.65 * abs(sin(t * 6.4 + 1.1))) : 0.85
            let h3 = active ? CGFloat(0.35 + 0.65 * abs(sin(t * 4.8 + 2.3))) : 0.55

            HStack(alignment: .bottom, spacing: 2) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(color)
                    .frame(width: 2.2, height: max(3, barHeight * h1))
                RoundedRectangle(cornerRadius: 1)
                    .fill(color)
                    .frame(width: 2.2, height: max(3, barHeight * h2))
                RoundedRectangle(cornerRadius: 1)
                    .fill(color)
                    .frame(width: 2.2, height: max(3, barHeight * h3))
            }
            .frame(height: barHeight, alignment: .bottom)
        }
    }
}

// MARK: - Loading & Empty States

private struct JournalLoadingView: View {
    let masthead: ReportMastheadPalette

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            JournalConcentricNode(color: masthead.accent, outerDiameter: 18)
            Text("正在整理私人声纹手账…")
                .font(.system(size: 14, weight: .medium, design: .serif))
                .foregroundColor(masthead.inkSub)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct JournalEmptyStateView: View {
    let period: ListeningReportPeriod
    let masthead: ReportMastheadPalette
    let onPrimaryAction: () -> Void

    private var titleText: String {
        switch period {
        case .today: return "今日尚未落墨"
        case .month: return "本月尚无聆听足迹"
        case .year: return "聆听手账正在等待第一首曲目"
        }
    }

    private var subtitleText: String {
        switch period {
        case .today: return "播放一首喜欢的音乐，今天的声纹节律便会自动记入此页。"
        case .month: return "这个月还没有完整的聆听记录，可以先回看年度音乐手账。"
        case .year: return "随手点开一首曲目，轻雪会悄悄为你保存每一段相伴时光。"
        }
    }

    private var buttonLabel: String {
        switch period {
        case .today, .month: return "查看年度报告"
        case .year: return "回到音乐库"
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            Spacer()

            JournalConcentricNode(color: masthead.accent, outerDiameter: 26)

            Text(titleText)
                .font(.system(size: 20, weight: .bold, design: .serif))
                .foregroundColor(masthead.ink)
                .multilineTextAlignment(.center)

            Text(subtitleText)
                .font(.system(size: 13.5, weight: .regular))
                .foregroundColor(masthead.inkSub)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .padding(.horizontal, 36)

            Button(action: onPrimaryAction) {
                Text(buttonLabel)
                    .font(.system(size: 14, weight: .semibold, design: .serif))
                    .foregroundColor(masthead.ctaInk)
                    .padding(.horizontal, 26)
                    .padding(.vertical, 12)
                    .background {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(masthead.ctaBg)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(masthead.accent.opacity(0.45), lineWidth: 0.9)
                            )
                    }
            }
            .buttonStyle(.plain)
            .padding(.top, 6)

            Spacer()
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            JournalRippleConstellation(color: masthead.ripple)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Full-Length Exportable Daily Long Poster (360 × naturalHeight @ 3x = 1080 × fullHeight)

private struct ListeningReportPosterView: View {
    let report: ListeningReport
    let theme: ReportPosterTheme
    let dateStamp: String
    let posterCoverImages: [String: UIImage]

    var body: some View {
        let spec = JournalThemeSpec.spec(for: theme)

        VStack(alignment: .leading, spacing: 12) {
            PosterMastheadRow(dateStamp: dateStamp, spec: spec)

            PosterSplitHeroRow(report: report, spec: spec)

            PosterPersonaCard(report: report, spec: spec)

            if report.hasPreciseHourlyData {
                PosterRhythmCard(report: report, spec: spec)
            } else {
                PosterCollectionCard(report: report, spec: spec)
            }

            if !report.topTracks.isEmpty {
                PosterSelectedWorksCard(
                    tracks: Array(report.topTracks.prefix(5)),
                    posterCoverImages: posterCoverImages,
                    spec: spec
                )
            }

            if !report.topArtists.isEmpty {
                PosterFavoriteArtistsCard(
                    artists: Array(report.topArtists.prefix(5)),
                    posterCoverImages: posterCoverImages,
                    spec: spec
                )
            }

            PosterClosingFooter(
                report: report,
                dateStamp: dateStamp,
                spec: spec
            )
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 18)
        .frame(width: 360, alignment: .topLeading)
        .background {
            ZStack {
                spec.bg
                JournalRippleConstellation(color: spec.ripple, clipTopY: 30)
            }
        }
    }
}

private struct PosterMastheadRow: View {
    let dateStamp: String
    let spec: JournalThemeSpec

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("LX PURE / LISTENING")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(spec.inkSub)
                    .tracking(1.2)

                Spacer()

                Text(dateStamp)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundColor(spec.inkMuted)
            }

            Rectangle()
                .fill(spec.blueprintStroke.opacity(0.48))
                .frame(height: 0.75)
        }
    }
}

private struct PosterSplitHeroRow: View {
    let report: ListeningReport
    let spec: JournalThemeSpec

    var body: some View {
        let heroParts = ListeningReportFormatter.heroDurationParts(report.totalListenedMs)
        let pills = JournalCopyHelper.heroPillItems(for: report)
        let leftWidth: CGFloat = 148

        HStack(alignment: .center, spacing: 10) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(spec.leftSlab)
                    .frame(width: leftWidth * 0.86, height: 118)

                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(pills.enumerated()), id: \.offset) { index, item in
                        HStack(spacing: 5.5) {
                            JournalConcentricNode(color: spec.accent, outerDiameter: 7)

                            Text(item.label)
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundColor(spec.inkMuted)
                                .lineLimit(1)

                            Spacer(minLength: 2)

                            Text(item.value)
                                .font(.system(size: 10.5, weight: .bold, design: .serif))
                                .foregroundColor(spec.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5.5)
                        .frame(maxWidth: .infinity)
                        .background {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(spec.floatPillBg)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .stroke(spec.floatPillBorder, lineWidth: 0.75)
                                )
                        }
                        .padding(.leading, index == 1 ? 8 : 0)
                    }
                }
                .frame(width: leftWidth)
            }
            .frame(width: leftWidth, height: 126)

            VStack(alignment: .trailing, spacing: 0) {
                Text(report.period == .today ? "今日聆听" : "聆听报告")
                    .font(.system(size: 10.5, weight: .semibold, design: .serif))
                    .foregroundColor(spec.heroText.opacity(0.78))
                    .tracking(1.6)

                Spacer(minLength: 4)

                Text(heroParts.value)
                    .font(.system(size: 52, weight: .bold, design: .serif))
                    .foregroundColor(spec.heroText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .shadow(color: Color.black.opacity(0.24), radius: 6, x: 0, y: 3)

                Spacer(minLength: 2)

                Text(heroParts.unit)
                    .font(.system(size: 11.5, weight: .medium, design: .serif))
                    .foregroundColor(spec.heroText.opacity(0.86))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .frame(height: 126)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(spec.heroCard)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(spec.blueprintStroke.opacity(0.42), lineWidth: 0.8)
                    )
            }
        }
        .frame(height: 126)
    }
}

private struct PosterPersonaCard: View {
    let report: ListeningReport
    let spec: JournalThemeSpec

    var body: some View {
        GlacierBlueprintCard(
            chineseTitle: "本期画像",
            englishTag: "PERSONA",
            spec: spec,
            compact: true
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(report.persona.title)
                        .font(.system(size: 18, weight: .bold, design: .serif))
                        .foregroundColor(spec.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    Spacer(minLength: 4)

                    Text("\(report.uniqueTrackCount) 首 · \(report.uniqueArtistCount) 位创作者")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(spec.inkSub)
                        .lineLimit(1)
                }

                JournalPearlDotMeter(
                    totalDots: 24,
                    ratio: JournalCopyHelper.personaProgressRatio(for: report),
                    activeColor: spec.accent,
                    inactiveColor: spec.blueprintStroke.opacity(0.32),
                    dotSize: 4
                )

                Text(report.persona.subtitle)
                    .font(.system(size: 10, weight: .regular))
                    .foregroundColor(spec.inkSub)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)

                if !report.persona.tags.isEmpty {
                    ReportFlowLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(report.persona.tags, id: \.self) { tag in
                            Text("# \(tag)")
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundColor(spec.inkSub)
                                .lineLimit(1)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3.5)
                                .background {
                                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                        .stroke(spec.blueprintStroke.opacity(0.55), lineWidth: 0.7)
                                }
                        }
                    }
                }
            }
        }
    }
}

private struct PosterRhythmCard: View {
    let report: ListeningReport
    let spec: JournalThemeSpec

    var body: some View {
        GlacierBlueprintCard(
            chineseTitle: "一日节律",
            englishTag: "24H RHYTHM",
            spec: spec,
            compact: true
        ) {
            VStack(alignment: .leading, spacing: 7) {
                SpindleRhythmCanvas(
                    hourlyMinutes: report.hourlyMinutes,
                    accent: spec.accent,
                    axisColor: spec.blueprintStroke.opacity(0.35),
                    ringColor: spec.ink.opacity(0.85)
                )
                .frame(height: 68)

                HStack {
                    ForEach(["00", "06", "12", "18", "24"], id: \.self) { mark in
                        Text(mark)
                            .font(.system(size: 7.5, weight: .medium, design: .monospaced))
                            .foregroundColor(spec.inkMuted)
                        if mark != "24" {
                            Spacer()
                        }
                    }
                }

                HStack {
                    if let peakLabel = report.peakHourLabel {
                        Text("高峰 · \(peakLabel)")
                            .font(.system(size: 10, weight: .semibold, design: .serif))
                            .foregroundColor(spec.ink)
                            .lineLimit(1)
                    }
                    Spacer()
                    Text("共 \(report.totalPlayCount) 次播放")
                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                        .foregroundColor(spec.inkMuted)
                }

                if let lateTrack = report.lateNightTrack {
                    Rectangle()
                        .fill(spec.blueprintStroke.opacity(0.28))
                        .frame(height: 0.6)

                    HStack(spacing: 6) {
                        Text("☾ 深夜相伴")
                            .font(.system(size: 8.5, weight: .semibold, design: .serif))
                            .foregroundColor(spec.accent)
                            .fixedSize(horizontal: true, vertical: false)

                        Text("《\(lateTrack.track.title)》")
                            .font(.system(size: 9.5, weight: .semibold, design: .serif))
                            .foregroundColor(spec.ink)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Text(lateTrack.track.artist)
                            .font(.system(size: 8.5, weight: .regular))
                            .foregroundColor(spec.inkMuted)
                            .lineLimit(1)
                    }
                }
            }
        }
    }
}

private struct PosterCollectionCard: View {
    let report: ListeningReport
    let spec: JournalThemeSpec

    var body: some View {
        GlacierBlueprintCard(
            chineseTitle: "曲库馆藏",
            englishTag: "COLLECTION",
            spec: spec,
            compact: true
        ) {
            VStack(alignment: .leading, spacing: 8) {
                if !report.platformShares.isEmpty {
                    VStack(spacing: 5.5) {
                        ForEach(report.platformShares.prefix(4)) { share in
                            HStack(spacing: 8) {
                                Text(share.label)
                                    .font(.system(size: 9, weight: .medium, design: .serif))
                                    .foregroundColor(spec.ink)
                                    .frame(width: 56, alignment: .leading)
                                    .lineLimit(1)

                                JournalPearlDotMeter(
                                    totalDots: 14,
                                    ratio: share.ratio,
                                    activeColor: spec.accent,
                                    inactiveColor: spec.blueprintStroke.opacity(0.28),
                                    dotSize: 3.5
                                )

                                Text("\(Int((share.ratio * 100).rounded()))%")
                                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                                    .foregroundColor(spec.inkMuted)
                                    .frame(width: 28, alignment: .trailing)
                            }
                        }
                    }

                    Rectangle()
                        .fill(spec.blueprintStroke.opacity(0.28))
                        .frame(height: 0.6)
                }

                HStack(spacing: 0) {
                    posterStatMini(label: "喜欢", value: "\(report.favoritesCount)", spec: spec)
                    posterStatMini(label: "歌单", value: "\(report.playlistsCount)", spec: spec)
                    posterStatMini(label: "收录", value: "\(report.totalPlaylistTracksCount)", spec: spec)
                    posterStatMini(label: "离线", value: "\(report.downloadsCount)", spec: spec)
                }
            }
        }
    }

    private func posterStatMini(label: String, value: String, spec: JournalThemeSpec) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .serif))
                .foregroundColor(spec.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.system(size: 8, weight: .medium))
                .foregroundColor(spec.inkMuted)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct PosterSelectedWorksCard: View {
    let tracks: [RankedTrackStat]
    let posterCoverImages: [String: UIImage]
    let spec: JournalThemeSpec

    var body: some View {
        GlacierBlueprintCard(
            chineseTitle: "相伴作品",
            englishTag: "SELECTED WORKS",
            spec: spec,
            compact: true
        ) {
            VStack(spacing: 7) {
                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, item in
                    let coverImage = lookupPosterCover(item.track.coverUrl, in: posterCoverImages)
                    let completionRatio = item.completedPlayCount > 0 ? 1.0 : item.bestCompletionRatio

                    HStack(alignment: .center, spacing: 11) {
                        PosterMiniVinylThumb(
                            image: coverImage,
                            vinylColor: spec.vinylDisc,
                            accentColor: spec.accent,
                            borderColor: spec.blueprintStroke.opacity(0.5)
                        )

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .center, spacing: 4) {
                                Text(String(format: "TRACK %02d", index + 1))
                                    .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                                    .foregroundColor(spec.accent)
                                    .fixedSize(horizontal: true, vertical: false)

                                Spacer(minLength: 4)

                                Text(JournalCopyHelper.completionDotCaption(for: item))
                                    .font(.system(size: 8, weight: .medium, design: .monospaced))
                                    .foregroundColor(spec.inkMuted)
                                    .fixedSize(horizontal: true, vertical: false)
                            }

                            Text(item.track.title)
                                .font(.system(size: 11.5, weight: .bold, design: .serif))
                                .foregroundColor(spec.ink)
                                .lineLimit(1)
                                .layoutPriority(1)

                            HStack(spacing: 6) {
                                Text(item.track.artist)
                                    .font(.system(size: 8.5, weight: .regular))
                                    .foregroundColor(spec.inkSub)
                                    .lineLimit(1)

                                Spacer(minLength: 4)

                                JournalPearlDotMeter(
                                    totalDots: 16,
                                    ratio: completionRatio,
                                    activeColor: spec.accent,
                                    inactiveColor: spec.blueprintStroke.opacity(0.28),
                                    dotSize: 3.1,
                                    strictPartialCap: item.completedPlayCount == 0
                                )
                                .frame(width: 82)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if index < tracks.count - 1 {
                        Rectangle()
                            .fill(spec.blueprintStroke.opacity(0.24))
                            .frame(height: 0.6)
                    }
                }
            }
        }
    }
}

private struct PosterFavoriteArtistsCard: View {
    let artists: [RankedArtistStat]
    let posterCoverImages: [String: UIImage]
    let spec: JournalThemeSpec

    var body: some View {
        let maxPlays = max(artists.first?.playCount ?? 1, 1)

        GlacierBlueprintCard(
            chineseTitle: "偏爱创作者",
            englishTag: "FAVORITE ARTISTS",
            spec: spec,
            compact: true
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if let topArtist = artists.first {
                    let avatar = lookupPosterCover(topArtist.coverUrl, in: posterCoverImages)
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .stroke(spec.blueprintStroke.opacity(0.55), lineWidth: 0.9)
                                .frame(width: 48, height: 48)

                            Circle()
                                .stroke(spec.accent.opacity(0.45), lineWidth: 0.75)
                                .frame(width: 43, height: 43)

                            Group {
                                if let avatar {
                                    Image(uiImage: avatar)
                                        .resizable()
                                        .scaledToFill()
                                } else {
                                    ZStack {
                                        spec.vinylDisc
                                        Image(systemName: "person.fill")
                                            .font(.system(size: 14))
                                            .foregroundColor(spec.accent)
                                    }
                                }
                            }
                            .frame(width: 37, height: 37)
                            .clipShape(Circle())
                        }

                        VStack(alignment: .leading, spacing: 2.5) {
                            Text("01 · MUSE")
                                .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                                .foregroundColor(spec.accent)

                            Text(topArtist.name)
                                .font(.system(size: 14.5, weight: .bold, design: .serif))
                                .foregroundColor(spec.ink)
                                .lineLimit(1)

                            Text("\(topArtist.distinctTracks) 首作品 · 播放 \(topArtist.playCount) 次")
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundColor(spec.inkSub)
                                .lineLimit(1)

                            if !topArtist.topTrackTitle.isEmpty {
                                Text("常听《\(topArtist.topTrackTitle)》")
                                    .font(.system(size: 8, weight: .regular, design: .serif))
                                    .foregroundColor(spec.inkMuted)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }

                if artists.count > 1 {
                    Rectangle()
                        .fill(spec.blueprintStroke.opacity(0.28))
                        .frame(height: 0.6)

                    VStack(spacing: 6.5) {
                        ForEach(Array(artists.dropFirst().enumerated()), id: \.element.id) { idx, artist in
                            let rank = idx + 2
                            let ratio = Double(artist.playCount) / Double(maxPlays)

                            HStack(spacing: 8) {
                                Text(String(format: "%02d", rank))
                                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                    .foregroundColor(spec.inkMuted)
                                    .frame(width: 18, alignment: .leading)

                                Text(artist.name)
                                    .font(.system(size: 10.5, weight: .semibold, design: .serif))
                                    .foregroundColor(spec.ink)
                                    .lineLimit(1)
                                    .layoutPriority(1)

                                Spacer(minLength: 4)

                                JournalPearlDotMeter(
                                    totalDots: 14,
                                    ratio: ratio,
                                    activeColor: spec.accent,
                                    inactiveColor: spec.blueprintStroke.opacity(0.28),
                                    dotSize: 3.1
                                )
                                .frame(width: 72)

                                Text("\(artist.playCount)次")
                                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                                    .foregroundColor(spec.inkMuted)
                                    .frame(width: 30, alignment: .trailing)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// Fixed 46×34 frame: 34×34 cover + peeking dark-slate vinyl centered at x=29 (radius 15.5 -> right edge 44.5pt).
private struct PosterMiniVinylThumb: View {
    let image: UIImage?
    let vinylColor: Color
    let accentColor: Color
    let borderColor: Color

    var body: some View {
        ZStack(alignment: .leading) {
            Canvas { ctx, _ in
                let center = CGPoint(x: 29, y: 17)
                let radius: CGFloat = 15.5
                ctx.fill(JournalCopyHelper.circlePath(center: center, radius: radius), with: .color(vinylColor))
                ctx.stroke(JournalCopyHelper.circlePath(center: center, radius: radius - 0.4), with: .color(borderColor), lineWidth: 0.6)
                ctx.stroke(JournalCopyHelper.circlePath(center: center, radius: 11.2), with: .color(Color.white.opacity(0.10)), lineWidth: 0.5)
                ctx.fill(JournalCopyHelper.circlePath(center: center, radius: 5.0), with: .color(accentColor.opacity(0.85)))
                ctx.fill(JournalCopyHelper.circlePath(center: center, radius: 1.7), with: .color(vinylColor))
            }
            .frame(width: 46, height: 34)

            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        vinylColor
                        JournalConcentricNode(color: accentColor, outerDiameter: 13)
                    }
                }
            }
            .frame(width: 34, height: 34)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(borderColor, lineWidth: 0.7)
            )
        }
        .frame(width: 46, height: 34, alignment: .leading)
    }
}

private struct PosterClosingFooter: View {
    let report: ListeningReport
    let dateStamp: String
    let spec: JournalThemeSpec

    var body: some View {
        VStack(alignment: .center, spacing: 9) {
            JournalConcentricNode(color: spec.accent, outerDiameter: 8.5)
                .padding(.top, 2)

            Text(JournalCopyHelper.poeticClosingQuote(for: report))
                .font(.system(size: 9.5, weight: .regular, design: .serif))
                .foregroundColor(spec.inkSub)
                .multilineTextAlignment(.center)
                .lineSpacing(3.5)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6)

            ReportPosterDownloadColophon(
                dividerColor: spec.blueprintStroke.opacity(0.45),
                dividerHeight: 0.75,
                titleFont: .system(size: 10, weight: .bold, design: .serif),
                titleColor: spec.ink,
                taglineColor: spec.inkSub,
                urlColor: spec.accent,
                stampText: "LX PURE · \(dateStamp)",
                stampColor: spec.inkMuted,
                qrBorderColor: spec.blueprintStroke.opacity(0.65),
                qrBorderWidth: 0.8,
                qrCornerRadius: 4,
                captionColor: spec.inkMuted
            )
            .padding(.top, 2)
        }
    }
}
