import SwiftUI
import UIKit

// MARK: - Edition 2 Palette: Editorial Vinyl Press Collage (本月黑胶手账)

private enum MonthlyPalette {
    static let skyBlue = Color(hex: 0xB5DAEE)
    static let inkBlack = Color(hex: 0x111318)
    static let pitchBlack = Color(hex: 0x0C0E12)
    static let amberGold = Color(hex: 0xF2B84B)
    static let amberBright = Color(hex: 0xFFE08A)
    static let burntOrange = Color(hex: 0xDC4B2A)
    static let acidLime = Color(hex: 0xD6F16D)
    static let warmPaper = Color(hex: 0xF5F3EE)
    static let kleinBlue = Color(hex: 0x1C45B8)
    static let paperInkMuted = Color(hex: 0x525660)
    static let darkTextSub = Color(hex: 0x9BA3B4)
}

private enum MonthlyCopyHelper {
    static func peakMood(for peakHour: Int?) -> (title: String, range: String) {
        guard let hour = peakHour else {
            return ("静待声波", "24H 节律观测")
        }
        switch hour {
        case 5...10:
            return ("晨间序曲", "05:00 — 10:59")
        case 11...16:
            return ("午后漫游", "11:00 — 16:59")
        case 17...20:
            return ("黄昏声场", "17:00 — 20:59")
        default:
            return ("深夜巡航", "21:00 — 04:59")
        }
    }

    static func percentText(_ ratio: Double) -> String {
        let clamped = min(max(ratio, 0.0), 1.0)
        return String(format: "%.1f%%", clamped * 100.0)
    }

    static func trackShare(_ listenedMs: Int64, totalMs: Int64) -> Double {
        guard totalMs > 0 else { return 0.0 }
        return min(max(Double(max(listenedMs, 0)) / Double(totalMs), 0.0), 1.0)
    }
}

// MARK: - In-Screen Monthly Editorial Scroll Body

struct MonthlyEditorialScrollBody: View {
    let report: ListeningReport
    let dateStamp: String
    let currentPlayingTrackId: String?
    let isPlaying: Bool
    let isExportingPoster: Bool
    let onTapTrack: (Track) -> Void
    let onExportPoster: () -> Void

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                MonthlyBand1VinylHero(report: report)

                MonthlyBand2CircadianWave(report: report)

                MonthlyBand3StudioMatrix(report: report)

                if !report.topTracks.isEmpty {
                    MonthlyBand4HeavyRotation(
                        report: report,
                        currentPlayingTrackId: currentPlayingTrackId,
                        isPlaying: isPlaying,
                        onTapTrack: onTapTrack
                    )
                }

                if !report.topArtists.isEmpty {
                    MonthlyBand5ArtistBilling(report: report)
                }

                MonthlyBand6StudioTelemetry(
                    report: report,
                    dateStamp: dateStamp,
                    currentPlayingTrackId: currentPlayingTrackId,
                    isPlaying: isPlaying,
                    isExportingPoster: isExportingPoster,
                    onTapTrack: onTapTrack,
                    onExportPoster: onExportPoster
                )
            }
            .frame(maxWidth: .infinity)
        }
        .background {
            VStack(spacing: 0) {
                MonthlyPalette.skyBlue
                MonthlyPalette.warmPaper
            }
            .ignoresSafeArea()
        }
    }
}

// MARK: - Band 1: Sky-Blue Vinyl Hero (#B5DAEE)

private struct MonthlyBand1VinylHero: View {
    let report: ListeningReport

    var body: some View {
        let heroParts = ListeningReportFormatter.heroDurationEnglishParts(report.totalListenedMs)

        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                MonthlyHeroVinylCanvas(compact: false)
                    .frame(height: 204)
                    .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 8) {
                    Text("SIDE A // \(report.periodLabel)")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(MonthlyPalette.inkBlack.opacity(0.68))
                        .tracking(1.1)

                    Spacer(minLength: 4)

                    Text(heroParts.value)
                        .font(.system(size: 76, weight: .black, design: .default).monospacedDigit())
                        .foregroundColor(MonthlyPalette.inkBlack)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.trailing, 132)

                    HStack(spacing: 8) {
                        Text(heroParts.unit)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)
                            .tracking(1.3)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(MonthlyPalette.inkBlack)
                            }

                        Text("本月累计聆听 · \(report.totalPlayCount) 次")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(MonthlyPalette.inkBlack.opacity(0.75))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity, minHeight: 204, alignment: .topLeading)
            }
            .clipped()

            Rectangle()
                .fill(MonthlyPalette.inkBlack)
                .frame(height: 1)

            HStack(spacing: 0) {
                MonthlyHeroStatCell(
                    value: "\(report.uniqueTrackCount)",
                    label: "落针唱片"
                )
                Rectangle()
                    .fill(MonthlyPalette.inkBlack.opacity(0.32))
                    .frame(width: 1, height: 34)
                MonthlyHeroStatCell(
                    value: "\(report.completedTrackPlays)",
                    label: "完播曲目"
                )
                Rectangle()
                    .fill(MonthlyPalette.inkBlack.opacity(0.32))
                    .frame(width: 1, height: 34)
                MonthlyHeroStatCell(
                    value: "\(report.longestStreakDays) 天",
                    label: "最长连听"
                )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 14)
        }
        .frame(maxWidth: .infinity)
        .background { MonthlyPalette.skyBlue }
    }
}

private struct MonthlyHeroStatCell: View {
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 20, weight: .black, design: .default).monospacedDigit())
                .foregroundColor(MonthlyPalette.inkBlack)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(MonthlyPalette.inkBlack.opacity(0.70))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct MonthlyHeroVinylCanvas: View {
    let compact: Bool

    var body: some View {
        Canvas { ctx, size in
            guard size.width > 20, size.height > 20 else { return }
            let radius: CGFloat = compact ? 58 : 108
            let center = CGPoint(
                x: size.width - (compact ? 22 : 34),
                y: compact ? 38 : 66
            )

            // Outer dark vinyl disc
            ctx.fill(
                JournalCopyHelper.circlePath(center: center, radius: radius),
                with: .color(Color(hex: 0x12151C))
            )
            ctx.stroke(
                JournalCopyHelper.circlePath(center: center, radius: radius - 0.6),
                with: .color(Color.white.opacity(0.14)),
                lineWidth: compact ? 0.8 : 1.1
            )

            // Subtle vinyl specular arc sheen
            var sheen = Path()
            sheen.move(to: center)
            sheen.addArc(
                center: center,
                radius: radius - 2,
                startAngle: .degrees(132),
                endAngle: .degrees(162),
                clockwise: false
            )
            sheen.closeSubpath()
            ctx.fill(sheen, with: .color(Color.white.opacity(0.06)))

            // Concentric micro-grooves
            let grooveFractions: [CGFloat] = [0.92, 0.86, 0.80, 0.74, 0.68, 0.62, 0.56, 0.50, 0.44]
            for (idx, frac) in grooveFractions.enumerated() {
                let alpha = idx % 2 == 0 ? 0.11 : 0.06
                ctx.stroke(
                    JournalCopyHelper.circlePath(center: center, radius: radius * frac),
                    with: .color(Color.white.opacity(alpha)),
                    lineWidth: compact ? 0.5 : 0.75
                )
            }

            // Burnt-orange center label (#DC4B2A)
            let labelR = radius * 0.34
            ctx.fill(
                JournalCopyHelper.circlePath(center: center, radius: labelR),
                with: .color(MonthlyPalette.burntOrange)
            )
            ctx.stroke(
                JournalCopyHelper.circlePath(center: center, radius: labelR * 0.78),
                with: .color(MonthlyPalette.warmPaper.opacity(0.65)),
                lineWidth: compact ? 0.6 : 0.9
            )
            ctx.fill(
                JournalCopyHelper.circlePath(center: center, radius: radius * 0.065),
                with: .color(MonthlyPalette.inkBlack)
            )

            // Metallic tonearm from top-right edge resting over the vinyl
            let pivot = CGPoint(x: size.width - (compact ? 10 : 18), y: compact ? 10 : 18)
            let elbow = CGPoint(x: center.x - radius * 0.42, y: center.y + radius * 0.48)
            let tip = CGPoint(x: center.x - radius * 0.56, y: center.y + radius * 0.60)

            var arm = Path()
            arm.move(to: pivot)
            arm.addQuadCurve(
                to: elbow,
                control: CGPoint(x: pivot.x - (compact ? 10 : 18), y: center.y + radius * 0.16)
            )
            arm.addLine(to: tip)

            ctx.stroke(
                arm,
                with: .color(Color(hex: 0xD8DEE8)),
                style: StrokeStyle(lineWidth: compact ? 2.2 : 3.6, lineCap: .round, lineJoin: .round)
            )
            ctx.stroke(
                arm,
                with: .color(MonthlyPalette.inkBlack.opacity(0.55)),
                style: StrokeStyle(lineWidth: compact ? 0.7 : 1.0, lineCap: .round)
            )

            // Pivot hub & headshell cartridge
            ctx.fill(
                JournalCopyHelper.circlePath(center: pivot, radius: compact ? 4.5 : 8),
                with: .color(Color(hex: 0x262C36))
            )
            ctx.stroke(
                JournalCopyHelper.circlePath(center: pivot, radius: compact ? 4.5 : 8),
                with: .color(Color(hex: 0xD8DEE8)),
                lineWidth: compact ? 0.8 : 1.2
            )

            let cartW: CGFloat = compact ? 7 : 12
            let cartH: CGFloat = compact ? 4 : 6.5
            let cartRect = CGRect(x: tip.x - cartW * 0.5, y: tip.y - cartH * 0.5, width: cartW, height: cartH)
            ctx.fill(
                Path(roundedRect: cartRect, cornerRadius: 1.5),
                with: .color(MonthlyPalette.inkBlack)
            )
        }
    }
}

// MARK: - Band 2: Pitch-Black Circadian Wave (#0C0E12)

private struct MonthlyBand2CircadianWave: View {
    let report: ListeningReport

    var body: some View {
        let mood = MonthlyCopyHelper.peakMood(for: report.hasPreciseHourlyData ? report.peakHour : nil)

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("CIRCADIAN WAVE // 24H")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundColor(MonthlyPalette.darkTextSub)
                    .tracking(1.2)
                Spacer()
                Text("+")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundColor(MonthlyPalette.amberGold)
            }

            HStack(alignment: .bottom, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(mood.title)
                        .font(.system(size: 26, weight: .black))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    Text(mood.range)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(MonthlyPalette.darkTextSub)
                }

                Spacer(minLength: 6)

                if report.hasPreciseHourlyData, let peakHour = report.peakHour {
                    Text(String(format: "PEAK HOUR / %02d:00", peakHour))
                        .font(.system(size: 10.5, weight: .black, design: .monospaced))
                        .foregroundColor(MonthlyPalette.pitchBlack)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(MonthlyPalette.amberGold)
                        }
                } else {
                    Text("STANDBY // 24H")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(MonthlyPalette.amberGold)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(MonthlyPalette.amberGold.opacity(0.6), lineWidth: 1)
                        }
                }
            }

            MonthlyCircadianCanvas(
                hourlyMinutes: report.hourlyMinutes,
                peakHour: report.peakHour,
                hasPreciseData: report.hasPreciseHourlyData,
                compact: false
            )
            .frame(height: 118)

            HStack {
                ForEach(["00:00", "06:00", "12:00", "18:00", "23:00"], id: \.self) { label in
                    Text(label)
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundColor(MonthlyPalette.darkTextSub.opacity(0.82))
                    if label != "23:00" {
                        Spacer()
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { MonthlyPalette.pitchBlack }
    }
}

private struct MonthlyCircadianCanvas: View {
    let hourlyMinutes: [Int]
    let peakHour: Int?
    let hasPreciseData: Bool
    let compact: Bool

    var body: some View {
        Canvas { ctx, size in
            guard size.width > 12, size.height > 12 else { return }
            let w = size.width
            let h = size.height
            let horizonY = h * 0.72
            let maxBarH = horizonY - (compact ? 6 : 12)
            let reflectMaxH = (h - horizonY) - (compact ? 3 : 6)

            // Dashed amber horizon line
            var horizon = Path()
            horizon.move(to: CGPoint(x: 0, y: horizonY))
            horizon.addLine(to: CGPoint(x: w, y: horizonY))
            ctx.stroke(
                horizon,
                with: .color(MonthlyPalette.amberGold.opacity(0.55)),
                style: StrokeStyle(lineWidth: compact ? 0.75 : 1.0, dash: [4, 3])
            )

            let slotW = w / 24.0
            let barW = max(slotW * 0.56, compact ? 2.6 : 4.2)

            if !hasPreciseData {
                // Clean standby rhythm graphic
                for idx in 0..<24 {
                    let x = (CGFloat(idx) + 0.5) * slotW - barW * 0.5
                    let wave = 0.16 + 0.14 * abs(sin(Double(idx) * 0.65))
                    let barH = maxBarH * CGFloat(wave)
                    let rect = CGRect(x: x, y: horizonY - barH - 2, width: barW, height: barH)
                    ctx.fill(
                        Path(roundedRect: rect, cornerRadius: 1.5),
                        with: .color(MonthlyPalette.amberGold.opacity(0.24))
                    )
                    let refRect = CGRect(x: x, y: horizonY + 2, width: barW, height: barH * 0.30)
                    ctx.fill(
                        Path(roundedRect: refRect, cornerRadius: 1),
                        with: .color(MonthlyPalette.amberGold.opacity(0.09))
                    )
                }
                return
            }

            let values = (0..<24).map { idx in idx < hourlyMinutes.count ? max(hourlyMinutes[idx], 0) : 0 }
            let maxVal = max(values.max() ?? 1, 1)

            for idx in 0..<24 {
                let val = values[idx]
                let x = (CGFloat(idx) + 0.5) * slotW - barW * 0.5
                let isPeak = (peakHour == idx && val > 0)

                if val > 0 {
                    let ratio = max(Double(val) / Double(maxVal), 0.10)
                    let barH = max(CGFloat(ratio) * maxBarH, compact ? 4 : 7)
                    let rect = CGRect(x: x, y: horizonY - barH - 2, width: barW, height: barH)
                    let color = isPeak ? MonthlyPalette.amberBright : MonthlyPalette.amberGold
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(color))

                    if isPeak {
                        let dotCenter = CGPoint(x: x + barW * 0.5, y: horizonY - barH - (compact ? 5.5 : 8))
                        ctx.fill(
                            JournalCopyHelper.circlePath(center: dotCenter, radius: compact ? 1.8 : 2.6),
                            with: .color(MonthlyPalette.amberBright)
                        )
                    }

                    let refH = min(barH * 0.34, reflectMaxH)
                    let refRect = CGRect(x: x, y: horizonY + 2.5, width: barW, height: max(refH, 2))
                    ctx.fill(
                        Path(roundedRect: refRect, cornerRadius: 1),
                        with: .color(color.opacity(isPeak ? 0.32 : 0.18))
                    )
                } else {
                    let stubH: CGFloat = compact ? 2 : 3
                    let rect = CGRect(x: x, y: horizonY - stubH - 2, width: barW, height: stubH)
                    ctx.fill(
                        Path(roundedRect: rect, cornerRadius: 1),
                        with: .color(MonthlyPalette.amberGold.opacity(0.16))
                    )
                }
            }
        }
    }
}

// MARK: - Band 3: Acid-Lime Studio Matrix (#D6F16D)

private struct MonthlyBand3StudioMatrix: View {
    let report: ListeningReport

    var body: some View {
        let calMeta = ListeningCalendarHelper.monthCalendarMetadata(for: report)
        let activeCount = !calMeta.activeDayNumbers.isEmpty
            ? calMeta.activeDayNumbers.count
            : min(report.activeDays, calMeta.daysInMonth)
        let weekdayRatio = min(max(report.weekdayListenRatio, 0.0), 1.0)
        let weekendRatio = max(1.0 - weekdayRatio, 0.0)

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("MONTHLY STUDIO MATRIX")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundColor(MonthlyPalette.inkBlack.opacity(0.78))
                    .tracking(1.2)
                Spacer()
                Text("+")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundColor(MonthlyPalette.inkBlack)
            }

            if report.hasPreciseHourlyData {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text("工作日 \(MonthlyCopyHelper.percentText(weekdayRatio))")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundColor(MonthlyPalette.inkBlack)
                        Spacer()
                        Text("周末 \(MonthlyCopyHelper.percentText(weekendRatio))")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundColor(MonthlyPalette.inkBlack.opacity(0.75))
                    }

                    GeometryReader { geo in
                        let totalW = max(geo.size.width, 1)
                        let leftW = totalW * CGFloat(weekdayRatio)
                        HStack(spacing: 0) {
                            Rectangle()
                                .fill(MonthlyPalette.inkBlack)
                                .frame(width: leftW)
                            Rectangle()
                                .fill(MonthlyPalette.inkBlack.opacity(0.16))
                                .frame(maxWidth: .infinity)
                        }
                        .overlay(
                            Rectangle()
                                .stroke(MonthlyPalette.inkBlack, lineWidth: 1)
                        )
                    }
                    .frame(height: 11)
                }
            }

            HStack(alignment: .center, spacing: 10) {
                Text("\(activeCount)/\(calMeta.daysInMonth) ACTIVE DAYS")
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .foregroundColor(MonthlyPalette.acidLime)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(MonthlyPalette.inkBlack)
                    }

                Spacer()

                Text("本月活跃记录")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(MonthlyPalette.inkBlack)
            }

            MonthlyCalendarMatrixGrid(
                daysInMonth: calMeta.daysInMonth,
                activeDays: calMeta.activeDayNumbers,
                compact: false
            )

            HStack {
                Text(String(format: "本月日历 // %04d.%02d", calMeta.year, calMeta.month))
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(MonthlyPalette.inkBlack.opacity(0.65))
                Spacer()
                Text("● 实心为有声之日")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(MonthlyPalette.inkBlack.opacity(0.70))
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { MonthlyPalette.acidLime }
    }
}

private struct MonthlyCalendarMatrixGrid: View {
    let daysInMonth: Int
    let activeDays: Set<Int>
    let compact: Bool

    private var rowCount: Int {
        max((daysInMonth + 6) / 7, 1)
    }

    var body: some View {
        let cellDiameter: CGFloat = compact ? 15.5 : 34
        let vSpacing: CGFloat = compact ? 3 : 8

        VStack(spacing: vSpacing) {
            ForEach(0..<rowCount, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { col in
                        let day = row * 7 + col + 1
                        if day <= daysInMonth {
                            let isActive = activeDays.contains(day)
                            MonthlyCalendarDayCircle(
                                day: day,
                                isActive: isActive,
                                diameter: cellDiameter,
                                compact: compact
                            )
                            .frame(maxWidth: .infinity)
                        } else {
                            Color.clear
                                .frame(height: cellDiameter)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }
}

private struct MonthlyCalendarDayCircle: View {
    let day: Int
    let isActive: Bool
    let diameter: CGFloat
    let compact: Bool

    var body: some View {
        ZStack {
            if isActive {
                Circle()
                    .fill(MonthlyPalette.inkBlack)
                    .frame(width: diameter, height: diameter)
                Circle()
                    .stroke(
                        Color.white.opacity(0.45),
                        style: StrokeStyle(
                            lineWidth: compact ? 0.55 : 0.9,
                            dash: compact ? [1.5, 1.5] : [2.2, 2.2]
                        )
                    )
                    .frame(width: diameter - (compact ? 2.8 : 5.5), height: diameter - (compact ? 2.8 : 5.5))
                Text("\(day)")
                    .font(.system(size: compact ? 7 : 12.5, weight: .black, design: .monospaced))
                    .foregroundColor(.white)
            } else {
                Circle()
                    .stroke(MonthlyPalette.inkBlack.opacity(0.26), lineWidth: compact ? 0.6 : 1.0)
                    .frame(width: diameter, height: diameter)
                Text("\(day)")
                    .font(.system(size: compact ? 6.5 : 11.5, weight: .medium, design: .monospaced))
                    .foregroundColor(MonthlyPalette.inkBlack.opacity(0.45))
            }
        }
    }
}

// MARK: - Band 4: Warm Newsprint Paper — HEAVY ROTATION (#F5F3EE)

private struct MonthlyBand4HeavyRotation: View {
    let report: ListeningReport
    let currentPlayingTrackId: String?
    let isPlaying: Bool
    let onTapTrack: (Track) -> Void

    var body: some View {
        let topFive = Array(report.topTracks.prefix(5))
        let maxListened = max(topFive.first?.listenedMs ?? 1, 1)

        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("HEAVY ROTATION")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundColor(MonthlyPalette.paperInkMuted)
                            .tracking(1.2)
                        Text("+")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundColor(MonthlyPalette.inkBlack)
                    }
                    Text("常听黑胶")
                        .font(.system(size: 26, weight: .black))
                        .foregroundColor(MonthlyPalette.inkBlack)
                }

                Spacer()

                MonthlyHollowOutlineNumber(text: "#01", fontSize: 44, fillColor: MonthlyPalette.warmPaper)
            }

            if let first = topFive.first {
                let share = MonthlyCopyHelper.trackShare(first.listenedMs, totalMs: report.totalListenedMs)
                let isActive = currentPlayingTrackId == first.track.id
                let isCurrentlyPlaying = isActive && isPlaying

                Button {
                    onTapTrack(first.track)
                } label: {
                    HStack(alignment: .center, spacing: 14) {
                        MonthlyHeroTrackVinylThumb(coverUrl: first.track.coverUrl)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(first.track.title)
                                    .font(.system(size: 17, weight: .black))
                                    .foregroundColor(isActive ? MonthlyPalette.kleinBlue : MonthlyPalette.inkBlack)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)

                                Spacer(minLength: 4)

                                if isCurrentlyPlaying {
                                    JournalEqualizerBars(color: MonthlyPalette.kleinBlue, active: true, barHeight: 13)
                                } else {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(MonthlyPalette.inkBlack)
                                }
                            }

                            Text(first.track.artist)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(MonthlyPalette.paperInkMuted)
                                .lineLimit(1)

                            Spacer(minLength: 6)

                            Text(ListeningReportFormatter.compactDuration(first.listenedMs))
                                .font(.system(size: 14, weight: .black, design: .monospaced))
                                .foregroundColor(MonthlyPalette.inkBlack)

                            Text("占总时长 \(MonthlyCopyHelper.percentText(share))")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(MonthlyPalette.paperInkMuted)

                            MonthlyEditorialBar(ratio: max(share, 0.14), fillColor: MonthlyPalette.inkBlack, trackColor: MonthlyPalette.inkBlack.opacity(0.14), height: 4.5)
                        }
                        .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if topFive.count > 1 {
                Rectangle()
                    .fill(MonthlyPalette.inkBlack)
                    .frame(height: 1)

                VStack(spacing: 0) {
                    ForEach(Array(topFive.dropFirst().enumerated()), id: \.element.id) { idx, item in
                        let rank = idx + 2
                        let barRatio = Double(max(item.listenedMs, 0)) / Double(maxListened)
                        let isActive = currentPlayingTrackId == item.track.id
                        let isCurrentlyPlaying = isActive && isPlaying

                        Button {
                            onTapTrack(item.track)
                        } label: {
                            VStack(spacing: 7) {
                                HStack(spacing: 10) {
                                    Text(String(format: "%02d", rank))
                                        .font(.system(size: 15, weight: .black, design: .monospaced))
                                        .foregroundColor(MonthlyPalette.inkBlack)
                                        .frame(width: 26, alignment: .leading)

                                    AlbumArtworkView(
                                        url: item.track.coverUrl,
                                        size: 42,
                                        cornerRadius: 3,
                                        isThumbnail: true
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                                            .stroke(MonthlyPalette.inkBlack.opacity(0.65), lineWidth: 0.8)
                                    )

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.track.title)
                                            .font(.system(size: 14.5, weight: .bold))
                                            .foregroundColor(isActive ? MonthlyPalette.kleinBlue : MonthlyPalette.inkBlack)
                                            .lineLimit(1)
                                        Text(item.track.artist)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundColor(MonthlyPalette.paperInkMuted)
                                            .lineLimit(1)
                                    }

                                    Spacer(minLength: 6)

                                    if isCurrentlyPlaying {
                                        JournalEqualizerBars(color: MonthlyPalette.kleinBlue, active: true, barHeight: 12)
                                    } else {
                                        Text(ListeningReportFormatter.compactShortDuration(item.listenedMs))
                                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                                            .foregroundColor(MonthlyPalette.inkBlack)
                                            .fixedSize(horizontal: true, vertical: false)
                                    }
                                }

                                MonthlyEditorialBar(
                                    ratio: max(barRatio, 0.08),
                                    fillColor: MonthlyPalette.inkBlack,
                                    trackColor: MonthlyPalette.inkBlack.opacity(0.12),
                                    height: 2.5
                                )
                                .padding(.leading, 36)
                            }
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if idx < topFive.count - 2 {
                            Rectangle()
                                .fill(MonthlyPalette.inkBlack.opacity(0.14))
                                .frame(height: 0.7)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { MonthlyPalette.warmPaper }
    }
}

private struct MonthlyHeroTrackVinylThumb: View {
    let coverUrl: String?

    var body: some View {
        ZStack(alignment: .leading) {
            Canvas { ctx, _ in
                let center = CGPoint(x: 108, y: 62)
                let radius: CGFloat = 57
                ctx.fill(JournalCopyHelper.circlePath(center: center, radius: radius), with: .color(Color(hex: 0x12151C)))
                ctx.stroke(JournalCopyHelper.circlePath(center: center, radius: radius - 0.5), with: .color(Color.white.opacity(0.16)), lineWidth: 0.9)
                for frac in [0.85, 0.72, 0.58] as [CGFloat] {
                    ctx.stroke(JournalCopyHelper.circlePath(center: center, radius: radius * frac), with: .color(Color.white.opacity(0.10)), lineWidth: 0.7)
                }
                ctx.fill(JournalCopyHelper.circlePath(center: center, radius: 19), with: .color(MonthlyPalette.amberGold))
                ctx.fill(JournalCopyHelper.circlePath(center: center, radius: 5), with: .color(MonthlyPalette.inkBlack))
            }
            .frame(width: 168, height: 124)

            AlbumArtworkView(
                url: coverUrl,
                size: 124,
                cornerRadius: 4,
                isThumbnail: false
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(MonthlyPalette.inkBlack, lineWidth: 1.1)
            )
        }
        .frame(width: 168, height: 124, alignment: .leading)
    }
}

private struct MonthlyHollowOutlineNumber: View {
    let text: String
    let fontSize: CGFloat
    let fillColor: Color

    var body: some View {
        let offsets: [(CGFloat, CGFloat)] = [
            (-1.2, 0), (1.2, 0), (0, -1.2), (0, 1.2),
            (-0.9, -0.9), (0.9, -0.9), (-0.9, 0.9), (0.9, 0.9)
        ]
        ZStack {
            ForEach(0..<offsets.count, id: \.self) { idx in
                Text(text)
                    .font(.system(size: fontSize, weight: .black, design: .monospaced))
                    .foregroundColor(MonthlyPalette.inkBlack)
                    .offset(x: offsets[idx].0, y: offsets[idx].1)
            }
            Text(text)
                .font(.system(size: fontSize, weight: .black, design: .monospaced))
                .foregroundColor(fillColor)
        }
        .fixedSize()
    }
}

// MARK: - Band 5: Klein-Cobalt Royal Blue — ARTIST BILLING (#1C45B8)

private struct MonthlyBand5ArtistBilling: View {
    let report: ListeningReport

    var body: some View {
        let topFive = Array(report.topArtists.prefix(5))
        let totalArtistMs = max(topFive.reduce(Int64(0)) { $0 + max($1.listenedMs, 0) }, 1)
        let denomMs = max(report.totalListenedMs, totalArtistMs)
        let maxArtistMs = max(topFive.first?.listenedMs ?? 1, 1)

        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("ARTIST BILLING")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundColor(.white.opacity(0.72))
                        .tracking(1.2)
                    Text("偏爱创作者")
                        .font(.system(size: 26, weight: .black))
                        .foregroundColor(.white)
                }

                Spacer()

                HStack(spacing: 8) {
                    Text("\(report.uniqueArtistCount) ARTISTS")
                        .font(.system(size: 10.5, weight: .black, design: .monospaced))
                        .foregroundColor(MonthlyPalette.inkBlack)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(MonthlyPalette.acidLime)
                        }
                    Text("+")
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                }
            }

            if let first = topFive.first {
                let share = MonthlyCopyHelper.trackShare(first.listenedMs, totalMs: denomMs)

                VStack(alignment: .leading, spacing: 8) {
                    Text(first.name)
                        .font(.system(size: 32, weight: .black))
                        .foregroundColor(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.68)

                    HStack(alignment: .center, spacing: 10) {
                        Text("01 / \(MonthlyCopyHelper.percentText(share))")
                            .font(.system(size: 12, weight: .black, design: .monospaced))
                            .foregroundColor(MonthlyPalette.acidLime)

                        Text(ListeningReportFormatter.compactDuration(first.listenedMs))
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)

                        Spacer()

                        Text("\(first.distinctTracks) 首 · \(first.playCount) 次")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.76))
                    }

                    Rectangle()
                        .fill(Color.white)
                        .frame(height: 2)
                }
            }

            if topFive.count > 1 {
                VStack(spacing: 12) {
                    ForEach(Array(topFive.dropFirst().enumerated()), id: \.element.id) { idx, artist in
                        let rank = idx + 2
                        let ratio = Double(max(artist.listenedMs, 0)) / Double(maxArtistMs)
                        let share = MonthlyCopyHelper.trackShare(artist.listenedMs, totalMs: denomMs)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 10) {
                                Text(String(format: "%02d", rank))
                                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                                    .foregroundColor(.white.opacity(0.70))
                                    .frame(width: 24, alignment: .leading)

                                Text(artist.name)
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)

                                Spacer(minLength: 6)

                                Text(ListeningReportFormatter.compactShortDuration(artist.listenedMs))
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundColor(.white)

                                Text(MonthlyCopyHelper.percentText(share))
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundColor(MonthlyPalette.acidLime.opacity(0.92))
                                    .frame(width: 44, alignment: .trailing)
                            }

                            MonthlyEditorialBar(
                                ratio: max(ratio, 0.08),
                                fillColor: .white,
                                trackColor: .white.opacity(0.20),
                                height: 2
                            )
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { MonthlyPalette.kleinBlue }
    }
}

// MARK: - Band 6: Warm Newsprint Paper — STUDIO TELEMETRY & CTA (#F5F3EE)

private struct MonthlyBand6StudioTelemetry: View {
    let report: ListeningReport
    let dateStamp: String
    let currentPlayingTrackId: String?
    let isPlaying: Bool
    let isExportingPoster: Bool
    let onTapTrack: (Track) -> Void
    let onExportPoster: () -> Void

    var body: some View {
        let denomPlays = Double(max(report.totalPlayCount, 1))
        let discoveryRatio = min(Double(report.uniqueTrackCount) / denomPlays, 1.0)
        let completionRatio = min(Double(report.completedTrackPlays) / denomPlays, 1.0)
        let repeatRatio = min(Double(report.repeatPlayCount) / denomPlays, 1.0)

        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("STUDIO TELEMETRY")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundColor(MonthlyPalette.paperInkMuted)
                        .tracking(1.2)
                    Text("探索与沉浸")
                        .font(.system(size: 26, weight: .black))
                        .foregroundColor(MonthlyPalette.inkBlack)
                }
                Spacer()
                Text("+")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundColor(MonthlyPalette.inkBlack)
            }

            // Sub-block A: 初次记录 / 重听
            VStack(alignment: .leading, spacing: 12) {
                Text("初次记录 / 重听")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundColor(MonthlyPalette.paperInkMuted)

                HStack(spacing: 10) {
                    MonthlyBorderedTelemetryBox(
                        title: "首次探索",
                        primaryValue: MonthlyCopyHelper.percentText(discoveryRatio),
                        detail: "\(report.uniqueTrackCount) 首曲目"
                    )
                    MonthlyBorderedTelemetryBox(
                        title: "完播率",
                        primaryValue: MonthlyCopyHelper.percentText(completionRatio),
                        detail: "\(report.completedTrackPlays) 次完播"
                    )
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("重听 \(report.repeatPlayCount) 次")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(MonthlyPalette.inkBlack)
                        Spacer()
                        Text("占比 \(MonthlyCopyHelper.percentText(repeatRatio))")
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .foregroundColor(MonthlyPalette.paperInkMuted)
                    }
                    MonthlyEditorialBar(
                        ratio: repeatRatio,
                        fillColor: MonthlyPalette.inkBlack,
                        trackColor: MonthlyPalette.inkBlack.opacity(0.14),
                        height: 6
                    )
                }

                if let repeated = report.mostRepeatedTrack {
                    let isActive = currentPlayingTrackId == repeated.track.id
                    let isCurrentlyPlaying = isActive && isPlaying

                    Button {
                        onTapTrack(repeated.track)
                    } label: {
                        HStack(spacing: 10) {
                            AlbumArtworkView(
                                url: repeated.track.coverUrl,
                                size: 42,
                                cornerRadius: 3,
                                isThumbnail: true
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .stroke(MonthlyPalette.inkBlack, lineWidth: 0.9)
                            )

                            VStack(alignment: .leading, spacing: 2) {
                                Text("最常重听 · REPEAT PICK")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(MonthlyPalette.burntOrange)
                                Text(repeated.track.title)
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(MonthlyPalette.inkBlack)
                                    .lineLimit(1)
                                Text(repeated.track.artist)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundColor(MonthlyPalette.paperInkMuted)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 6)

                            if isCurrentlyPlaying {
                                JournalEqualizerBars(color: MonthlyPalette.inkBlack, active: true, barHeight: 12)
                            } else {
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("\(repeated.playCount) 次")
                                        .font(.system(size: 13, weight: .black, design: .monospaced))
                                        .foregroundColor(MonthlyPalette.inkBlack)
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 10))
                                        .foregroundColor(MonthlyPalette.inkBlack)
                                }
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.white.opacity(0.62))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .stroke(MonthlyPalette.inkBlack, lineWidth: 1)
                                )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            // Sub-block B: 聆听深度 (when sessionCount > 0)
            if report.sessionCount > 0 {
                MonthlySessionDepthBlock(report: report)
            }

            // Editorial Closing Quote (Monthly-exclusive quote)
            HStack(alignment: .top, spacing: 10) {
                Rectangle()
                    .fill(MonthlyPalette.inkBlack)
                    .frame(width: 2.5)
                Text(JournalCopyHelper.poeticClosingQuote(for: report))
                    .font(.system(size: 13, weight: .medium, design: .serif))
                    .foregroundColor(MonthlyPalette.inkBlack.opacity(0.84))
                    .lineSpacing(4.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 2)

            // Editorial Footer & Pitch-Black Export CTA
            VStack(spacing: 14) {
                Rectangle()
                    .fill(MonthlyPalette.inkBlack)
                    .frame(height: 1)

                HStack {
                    Text("LX PURE AUDIO PRESS // END OF SIDE")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundColor(MonthlyPalette.inkBlack.opacity(0.72))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(dateStamp)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(MonthlyPalette.paperInkMuted)
                }

                Button(action: onExportPoster) {
                    HStack(spacing: 8) {
                        if isExportingPoster {
                            ProgressView()
                                .scaleEffect(0.85)
                                .tint(.white)
                        } else {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 14, weight: .bold))
                        }
                        Text(isExportingPoster ? "正在压制本月黑胶手账…" : "保存 / 分享本月黑胶手账")
                            .font(.system(size: 14.5, weight: .black))
                            .tracking(0.5)
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(MonthlyPalette.inkBlack)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isExportingPoster)
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 42)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { MonthlyPalette.warmPaper }
    }
}

private struct MonthlyBorderedTelemetryBox: View {
    let title: String
    let primaryValue: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(MonthlyPalette.paperInkMuted)
            Text(primaryValue)
                .font(.system(size: 23, weight: .black, design: .monospaced))
                .foregroundColor(MonthlyPalette.inkBlack)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(detail)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(MonthlyPalette.inkBlack.opacity(0.72))
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.white.opacity(0.52))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(MonthlyPalette.inkBlack, lineWidth: 1)
                )
        }
    }
}

private struct MonthlySessionDepthBlock: View {
    let report: ListeningReport

    var body: some View {
        let maxBucket = max(report.shortSessionCount, report.mediumSessionCount, report.deepSessionCount, 1)

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("聆听深度")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundColor(MonthlyPalette.paperInkMuted)
                Spacer()
                Text("\(report.sessionCount) 段连续聆听")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(MonthlyPalette.inkBlack)
            }

            HStack(spacing: 10) {
                MonthlyBorderedTelemetryBox(
                    title: "平均时长",
                    primaryValue: ListeningReportFormatter.sessionMmSs(report.averageSessionMs),
                    detail: "单次连续平均"
                )
                MonthlyBorderedTelemetryBox(
                    title: "最长时长",
                    primaryValue: ListeningReportFormatter.sessionMmSs(report.longestSessionMs),
                    detail: "单次最长沉浸"
                )
            }

            HStack(alignment: .bottom, spacing: 10) {
                MonthlySessionBucketBar(
                    label: "<10m",
                    count: report.shortSessionCount,
                    ratio: Double(report.shortSessionCount) / Double(maxBucket),
                    accent: MonthlyPalette.inkBlack.opacity(0.72)
                )
                MonthlySessionBucketBar(
                    label: "10–30m",
                    count: report.mediumSessionCount,
                    ratio: Double(report.mediumSessionCount) / Double(maxBucket),
                    accent: MonthlyPalette.kleinBlue
                )
                MonthlySessionBucketBar(
                    label: "深听 ≥30m",
                    count: report.deepSessionCount,
                    ratio: Double(report.deepSessionCount) / Double(maxBucket),
                    accent: MonthlyPalette.burntOrange
                )
            }
            .padding(12)
            .background {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.white.opacity(0.52))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(MonthlyPalette.inkBlack, lineWidth: 1)
                    )
            }
        }
    }
}

private struct MonthlySessionBucketBar: View {
    let label: String
    let count: Int
    let ratio: Double
    let accent: Color

    var body: some View {
        VStack(spacing: 5) {
            Text("\(count)")
                .font(.system(size: 13, weight: .black, design: .monospaced))
                .foregroundColor(MonthlyPalette.inkBlack)

            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(MonthlyPalette.inkBlack.opacity(0.10))
                    .frame(height: 44)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(count > 0 ? accent : Color.clear)
                    .frame(height: count > 0 ? max(CGFloat(ratio) * 44, 6) : 0)
            }

            Text(label)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundColor(MonthlyPalette.inkBlack.opacity(0.8))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct MonthlyEditorialBar: View {
    let ratio: Double
    let fillColor: Color
    let trackColor: Color
    let height: CGFloat

    var body: some View {
        let clamped = min(max(ratio, 0.0), 1.0)
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(trackColor)
                Rectangle()
                    .fill(fillColor)
                    .frame(width: w * CGFloat(clamped))
            }
        }
        .frame(height: height)
    }
}

// MARK: - Full-Length Exportable Monthly Editorial Long Poster (360 × naturalHeight @ 3x = 1080 × fullHeight)

struct MonthlyEditorialPosterView: View {
    let report: ListeningReport
    let dateStamp: String
    let posterCoverImages: [String: UIImage]

    var body: some View {
        VStack(spacing: 0) {
            MonthlyPosterBand1Hero(report: report, dateStamp: dateStamp)
            MonthlyPosterBand2Wave(report: report)
            MonthlyPosterBand3Matrix(report: report)
            if !report.topTracks.isEmpty {
                MonthlyPosterBand4Tracks(
                    report: report,
                    posterCoverImages: posterCoverImages
                )
            }
            if !report.topArtists.isEmpty {
                MonthlyPosterBand5Artists(report: report)
            }
            MonthlyPosterBand6Telemetry(
                report: report,
                dateStamp: dateStamp,
                posterCoverImages: posterCoverImages
            )
        }
        .frame(width: 360, alignment: .top)
        .background { MonthlyPalette.warmPaper }
    }
}

private struct MonthlyPosterBand1Hero: View {
    let report: ListeningReport
    let dateStamp: String

    var body: some View {
        let heroParts = ListeningReportFormatter.heroDurationEnglishParts(report.totalListenedMs)

        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                MonthlyHeroVinylCanvas(compact: false)
                    .frame(height: 162)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("SIDE A // \(report.periodLabel)")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundColor(MonthlyPalette.inkBlack.opacity(0.72))
                            .tracking(0.8)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                    }
                    .padding(.trailing, 112)

                    Text(dateStamp)
                        .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(MonthlyPalette.inkBlack.opacity(0.56))
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text(heroParts.value)
                        .font(.system(size: 60, weight: .black).monospacedDigit())
                        .foregroundColor(MonthlyPalette.inkBlack)
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .padding(.trailing, 134)

                    HStack(spacing: 6) {
                        Text(heroParts.unit)
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)
                            .tracking(1.1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background {
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .fill(MonthlyPalette.inkBlack)
                            }

                        Text("本月累计聆听 · \(report.totalPlayCount) 次")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(MonthlyPalette.inkBlack.opacity(0.78))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, minHeight: 162, alignment: .topLeading)
            }
            .clipped()

            Rectangle()
                .fill(MonthlyPalette.inkBlack)
                .frame(height: 0.9)

            HStack(spacing: 0) {
                posterStat(value: "\(report.uniqueTrackCount)", label: "落针唱片")
                Rectangle().fill(MonthlyPalette.inkBlack.opacity(0.3)).frame(width: 0.8, height: 24)
                posterStat(value: "\(report.completedTrackPlays)", label: "完播曲目")
                Rectangle().fill(MonthlyPalette.inkBlack.opacity(0.3)).frame(width: 0.8, height: 24)
                posterStat(value: "\(report.longestStreakDays) 天", label: "最长连听")
            }
            .padding(.vertical, 10)
        }
        .background { MonthlyPalette.skyBlue }
    }

    private func posterStat(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 15, weight: .black).monospacedDigit())
                .foregroundColor(MonthlyPalette.inkBlack)
                .lineLimit(1)
            Text(label)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundColor(MonthlyPalette.inkBlack.opacity(0.72))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct MonthlyPosterBand2Wave: View {
    let report: ListeningReport

    var body: some View {
        let mood = MonthlyCopyHelper.peakMood(for: report.hasPreciseHourlyData ? report.peakHour : nil)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("CIRCADIAN WAVE // 24H")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundColor(MonthlyPalette.darkTextSub)
                    .tracking(1.0)
                Spacer()
                Text("+")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(MonthlyPalette.amberGold)
            }

            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(mood.title)
                        .font(.system(size: 20, weight: .black))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(mood.range)
                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                        .foregroundColor(MonthlyPalette.darkTextSub)
                }

                Spacer(minLength: 4)

                if report.hasPreciseHourlyData, let peakHour = report.peakHour {
                    Text(String(format: "PEAK HOUR / %02d:00", peakHour))
                        .font(.system(size: 8.5, weight: .black, design: .monospaced))
                        .foregroundColor(MonthlyPalette.pitchBlack)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background {
                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .fill(MonthlyPalette.amberGold)
                        }
                } else {
                    Text("STANDBY // 24H")
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundColor(MonthlyPalette.amberGold)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background {
                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .stroke(MonthlyPalette.amberGold.opacity(0.6), lineWidth: 0.8)
                        }
                }
            }

            MonthlyCircadianCanvas(
                hourlyMinutes: report.hourlyMinutes,
                peakHour: report.peakHour,
                hasPreciseData: report.hasPreciseHourlyData,
                compact: false
            )
            .frame(height: 82)

            HStack {
                ForEach(["00:00", "06:00", "12:00", "18:00", "23:00"], id: \.self) { label in
                    Text(label)
                        .font(.system(size: 7.5, weight: .medium, design: .monospaced))
                        .foregroundColor(MonthlyPalette.darkTextSub.opacity(0.84))
                    if label != "23:00" { Spacer() }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { MonthlyPalette.pitchBlack }
    }
}

private struct MonthlyPosterBand3Matrix: View {
    let report: ListeningReport

    var body: some View {
        let calMeta = ListeningCalendarHelper.monthCalendarMetadata(for: report)
        let activeCount = !calMeta.activeDayNumbers.isEmpty
            ? calMeta.activeDayNumbers.count
            : min(report.activeDays, calMeta.daysInMonth)
        let weekdayRatio = min(max(report.weekdayListenRatio, 0.0), 1.0)
        let weekendRatio = max(1.0 - weekdayRatio, 0.0)

        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("MONTHLY STUDIO MATRIX")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundColor(MonthlyPalette.inkBlack.opacity(0.78))
                    .tracking(1.0)
                Spacer()
                Text("+")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(MonthlyPalette.inkBlack)
            }

            if report.hasPreciseHourlyData {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("工作日 \(MonthlyCopyHelper.percentText(weekdayRatio))")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(MonthlyPalette.inkBlack)
                        Spacer()
                        Text("周末 \(MonthlyCopyHelper.percentText(weekendRatio))")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(MonthlyPalette.inkBlack.opacity(0.75))
                    }

                    GeometryReader { geo in
                        let totalW = max(geo.size.width, 1)
                        let leftW = totalW * CGFloat(weekdayRatio)
                        HStack(spacing: 0) {
                            Rectangle()
                                .fill(MonthlyPalette.inkBlack)
                                .frame(width: leftW)
                            Rectangle()
                                .fill(MonthlyPalette.inkBlack.opacity(0.16))
                                .frame(maxWidth: .infinity)
                        }
                        .overlay(
                            Rectangle()
                                .stroke(MonthlyPalette.inkBlack, lineWidth: 0.9)
                        )
                    }
                    .frame(height: 9)
                }
            }

            HStack(alignment: .center, spacing: 8) {
                Text("\(activeCount)/\(calMeta.daysInMonth) ACTIVE DAYS")
                    .font(.system(size: 8.5, weight: .black, design: .monospaced))
                    .foregroundColor(MonthlyPalette.acidLime)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background {
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(MonthlyPalette.inkBlack)
                    }

                Spacer()

                Text("本月活跃记录")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(MonthlyPalette.inkBlack)
            }

            MonthlyPosterCalendarGrid(
                daysInMonth: calMeta.daysInMonth,
                activeDays: calMeta.activeDayNumbers
            )

            HStack {
                Text(String(format: "本月日历 // %04d.%02d", calMeta.year, calMeta.month))
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundColor(MonthlyPalette.inkBlack.opacity(0.66))
                Spacer()
                Text("● 实心为有声之日")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundColor(MonthlyPalette.inkBlack.opacity(0.70))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { MonthlyPalette.acidLime }
    }
}

private struct MonthlyPosterCalendarGrid: View {
    let daysInMonth: Int
    let activeDays: Set<Int>

    private var rowCount: Int {
        max((daysInMonth + 6) / 7, 1)
    }

    var body: some View {
        let cellDiameter: CGFloat = 27
        VStack(spacing: 6) {
            ForEach(0..<rowCount, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { col in
                        let day = row * 7 + col + 1
                        if day <= daysInMonth {
                            let isActive = activeDays.contains(day)
                            MonthlyCalendarDayCircle(
                                day: day,
                                isActive: isActive,
                                diameter: cellDiameter,
                                compact: false
                            )
                            .frame(maxWidth: .infinity)
                        } else {
                            Color.clear
                                .frame(height: cellDiameter)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }
}

private struct MonthlyPosterBand4Tracks: View {
    let report: ListeningReport
    let posterCoverImages: [String: UIImage]

    var body: some View {
        let topFive = Array(report.topTracks.prefix(5))
        let maxMs = max(topFive.first?.listenedMs ?? 1, 1)

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("HEAVY ROTATION +")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(MonthlyPalette.paperInkMuted)
                        .tracking(1.0)
                    Text("常听黑胶")
                        .font(.system(size: 20, weight: .black))
                        .foregroundColor(MonthlyPalette.inkBlack)
                }
                Spacer()
                MonthlyHollowOutlineNumber(text: "#01", fontSize: 32, fillColor: MonthlyPalette.warmPaper)
            }

            if let first = topFive.first {
                let share = MonthlyCopyHelper.trackShare(first.listenedMs, totalMs: report.totalListenedMs)
                let img = lookupPosterCover(first.track.coverUrl, in: posterCoverImages)

                HStack(alignment: .center, spacing: 12) {
                    ZStack(alignment: .leading) {
                        Canvas { ctx, _ in
                            let c = CGPoint(x: 78, y: 45)
                            let r: CGFloat = 41
                            ctx.fill(JournalCopyHelper.circlePath(center: c, radius: r), with: .color(Color(hex: 0x12151C)))
                            ctx.stroke(JournalCopyHelper.circlePath(center: c, radius: r - 0.5), with: .color(Color.white.opacity(0.15)), lineWidth: 0.7)
                            for frac in [0.84, 0.70, 0.56] as [CGFloat] {
                                ctx.stroke(JournalCopyHelper.circlePath(center: c, radius: r * frac), with: .color(Color.white.opacity(0.10)), lineWidth: 0.55)
                            }
                            ctx.fill(JournalCopyHelper.circlePath(center: c, radius: 13.5), with: .color(MonthlyPalette.amberGold))
                            ctx.fill(JournalCopyHelper.circlePath(center: c, radius: 3.6), with: .color(MonthlyPalette.inkBlack))
                        }
                        .frame(width: 122, height: 90)

                        Group {
                            if let img {
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                ZStack {
                                    Color(hex: 0x1E2430)
                                    Image(systemName: "music.note")
                                        .font(.system(size: 20))
                                        .foregroundColor(MonthlyPalette.amberGold)
                                }
                            }
                        }
                        .frame(width: 90, height: 90)
                        .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .stroke(MonthlyPalette.inkBlack, lineWidth: 1.0)
                        )
                    }
                    .frame(width: 122, height: 90, alignment: .leading)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(first.track.title)
                            .font(.system(size: 13.5, weight: .black))
                            .foregroundColor(MonthlyPalette.inkBlack)
                            .lineLimit(2)
                        Text(first.track.artist)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(MonthlyPalette.paperInkMuted)
                            .lineLimit(1)
                        Text(ListeningReportFormatter.compactDuration(first.listenedMs))
                            .font(.system(size: 11, weight: .black, design: .monospaced))
                            .foregroundColor(MonthlyPalette.inkBlack)
                            .padding(.top, 2)
                        Text("占总时长 \(MonthlyCopyHelper.percentText(share))")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(MonthlyPalette.paperInkMuted)
                        MonthlyEditorialBar(
                            ratio: max(share, 0.14),
                            fillColor: MonthlyPalette.inkBlack,
                            trackColor: MonthlyPalette.inkBlack.opacity(0.14),
                            height: 3.5
                        )
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if topFive.count > 1 {
                Rectangle()
                    .fill(MonthlyPalette.inkBlack)
                    .frame(height: 0.9)

                VStack(spacing: 0) {
                    ForEach(Array(topFive.dropFirst().enumerated()), id: \.element.id) { idx, item in
                        let rank = idx + 2
                        let ratio = Double(max(item.listenedMs, 0)) / Double(maxMs)
                        let thumb = lookupPosterCover(item.track.coverUrl, in: posterCoverImages)

                        VStack(spacing: 5.5) {
                            HStack(spacing: 8) {
                                Text(String(format: "%02d", rank))
                                    .font(.system(size: 11.5, weight: .black, design: .monospaced))
                                    .foregroundColor(MonthlyPalette.inkBlack)
                                    .frame(width: 20, alignment: .leading)

                                Group {
                                    if let thumb {
                                        Image(uiImage: thumb)
                                            .resizable()
                                            .scaledToFill()
                                    } else {
                                        ZStack {
                                            Color(hex: 0x1E2430)
                                            Image(systemName: "music.note")
                                                .font(.system(size: 11))
                                                .foregroundColor(MonthlyPalette.amberGold)
                                        }
                                    }
                                }
                                .frame(width: 32, height: 32)
                                .clipShape(RoundedRectangle(cornerRadius: 2.5, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                        .stroke(MonthlyPalette.inkBlack.opacity(0.65), lineWidth: 0.7)
                                )

                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text(item.track.title)
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(MonthlyPalette.inkBlack)
                                        .lineLimit(1)
                                    Text(item.track.artist)
                                        .font(.system(size: 9, weight: .medium))
                                        .foregroundColor(MonthlyPalette.paperInkMuted)
                                        .lineLimit(1)
                                }

                                Spacer(minLength: 4)

                                Text(ListeningReportFormatter.compactShortDuration(item.listenedMs))
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(MonthlyPalette.inkBlack)
                                    .fixedSize(horizontal: true, vertical: false)
                            }

                            MonthlyEditorialBar(
                                ratio: max(ratio, 0.08),
                                fillColor: MonthlyPalette.inkBlack,
                                trackColor: MonthlyPalette.inkBlack.opacity(0.12),
                                height: 2
                            )
                            .padding(.leading, 28)
                        }
                        .padding(.vertical, 7.5)

                        if idx < topFive.count - 2 {
                            Rectangle()
                                .fill(MonthlyPalette.inkBlack.opacity(0.14))
                                .frame(height: 0.6)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { MonthlyPalette.warmPaper }
    }
}

private struct MonthlyPosterBand5Artists: View {
    let report: ListeningReport

    var body: some View {
        let topFive = Array(report.topArtists.prefix(5))
        let totalArtistMs = max(topFive.reduce(Int64(0)) { $0 + max($1.listenedMs, 0) }, 1)
        let denomMs = max(report.totalListenedMs, totalArtistMs)
        let maxArtistMs = max(topFive.first?.listenedMs ?? 1, 1)

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ARTIST BILLING")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(.white.opacity(0.74))
                        .tracking(1.0)
                    Text("偏爱创作者")
                        .font(.system(size: 20, weight: .black))
                        .foregroundColor(.white)
                }
                Spacer()
                Text("\(report.uniqueArtistCount) ARTISTS")
                    .font(.system(size: 8.5, weight: .black, design: .monospaced))
                    .foregroundColor(MonthlyPalette.inkBlack)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background {
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(MonthlyPalette.acidLime)
                    }
            }

            if let first = topFive.first {
                let share = MonthlyCopyHelper.trackShare(first.listenedMs, totalMs: denomMs)
                VStack(alignment: .leading, spacing: 6) {
                    Text(first.name)
                        .font(.system(size: 24, weight: .black))
                        .foregroundColor(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)

                    HStack(spacing: 8) {
                        Text("01 / \(MonthlyCopyHelper.percentText(share))")
                            .font(.system(size: 9.5, weight: .black, design: .monospaced))
                            .foregroundColor(MonthlyPalette.acidLime)
                        Text(ListeningReportFormatter.compactDuration(first.listenedMs))
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)
                        Spacer()
                        Text("\(first.distinctTracks) 首 · \(first.playCount) 次")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundColor(.white.opacity(0.78))
                    }

                    Rectangle()
                        .fill(Color.white)
                        .frame(height: 1.6)
                }
            }

            if topFive.count > 1 {
                VStack(spacing: 9) {
                    ForEach(Array(topFive.dropFirst().enumerated()), id: \.element.id) { idx, artist in
                        let rank = idx + 2
                        let ratio = Double(max(artist.listenedMs, 0)) / Double(maxArtistMs)
                        let share = MonthlyCopyHelper.trackShare(artist.listenedMs, totalMs: denomMs)

                        VStack(alignment: .leading, spacing: 4.5) {
                            HStack(spacing: 8) {
                                Text(String(format: "%02d", rank))
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundColor(.white.opacity(0.72))
                                    .frame(width: 20, alignment: .leading)

                                Text(artist.name)
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)

                                Spacer(minLength: 4)

                                Text(ListeningReportFormatter.compactShortDuration(artist.listenedMs))
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(.white)

                                Text(MonthlyCopyHelper.percentText(share))
                                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                    .foregroundColor(MonthlyPalette.acidLime.opacity(0.94))
                                    .frame(width: 36, alignment: .trailing)
                            }

                            MonthlyEditorialBar(
                                ratio: max(ratio, 0.08),
                                fillColor: .white,
                                trackColor: .white.opacity(0.20),
                                height: 1.8
                            )
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { MonthlyPalette.kleinBlue }
    }
}

private struct MonthlyPosterBand6Telemetry: View {
    let report: ListeningReport
    let dateStamp: String
    let posterCoverImages: [String: UIImage]

    var body: some View {
        let denomPlays = Double(max(report.totalPlayCount, 1))
        let discoveryRatio = min(Double(report.uniqueTrackCount) / denomPlays, 1.0)
        let completionRatio = min(Double(report.completedTrackPlays) / denomPlays, 1.0)
        let repeatRatio = min(Double(report.repeatPlayCount) / denomPlays, 1.0)
        let maxBucket = max(report.shortSessionCount, report.mediumSessionCount, report.deepSessionCount, 1)

        VStack(alignment: .leading, spacing: 13) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("STUDIO TELEMETRY")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(MonthlyPalette.paperInkMuted)
                        .tracking(1.0)
                    Text("探索与沉浸")
                        .font(.system(size: 20, weight: .black))
                        .foregroundColor(MonthlyPalette.inkBlack)
                }
                Spacer()
                Text("+")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(MonthlyPalette.inkBlack)
            }

            // Sub-block A: 初次记录 / 重听
            VStack(alignment: .leading, spacing: 9) {
                Text("初次记录 / 重听")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundColor(MonthlyPalette.paperInkMuted)

                HStack(spacing: 8) {
                    posterTelemetryBox(
                        title: "首次探索",
                        primaryValue: MonthlyCopyHelper.percentText(discoveryRatio),
                        detail: "\(report.uniqueTrackCount) 首曲目"
                    )
                    posterTelemetryBox(
                        title: "完播率",
                        primaryValue: MonthlyCopyHelper.percentText(completionRatio),
                        detail: "\(report.completedTrackPlays) 次完播"
                    )
                }

                VStack(alignment: .leading, spacing: 4.5) {
                    HStack {
                        Text("重听 \(report.repeatPlayCount) 次")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(MonthlyPalette.inkBlack)
                        Spacer()
                        Text("占比 \(MonthlyCopyHelper.percentText(repeatRatio))")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundColor(MonthlyPalette.paperInkMuted)
                    }
                    MonthlyEditorialBar(
                        ratio: repeatRatio,
                        fillColor: MonthlyPalette.inkBlack,
                        trackColor: MonthlyPalette.inkBlack.opacity(0.14),
                        height: 4.5
                    )
                }

                if let repeated = report.mostRepeatedTrack {
                    let repeatCover = lookupPosterCover(repeated.track.coverUrl, in: posterCoverImages)
                    HStack(spacing: 9) {
                        Group {
                            if let repeatCover {
                                Image(uiImage: repeatCover)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                ZStack {
                                    Color(hex: 0x1E2430)
                                    Image(systemName: "repeat")
                                        .font(.system(size: 12))
                                        .foregroundColor(MonthlyPalette.amberGold)
                                }
                            }
                        }
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 2.5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .stroke(MonthlyPalette.inkBlack, lineWidth: 0.8)
                        )

                        VStack(alignment: .leading, spacing: 1.5) {
                            Text("最常重听 · REPEAT PICK")
                                .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                                .foregroundColor(MonthlyPalette.burntOrange)
                            Text(repeated.track.title)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(MonthlyPalette.inkBlack)
                                .lineLimit(1)
                            Text(repeated.track.artist)
                                .font(.system(size: 9, weight: .medium))
                                .foregroundColor(MonthlyPalette.paperInkMuted)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        Text("\(repeated.playCount) 次")
                            .font(.system(size: 10.5, weight: .black, design: .monospaced))
                            .foregroundColor(MonthlyPalette.inkBlack)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(Color.white.opacity(0.62))
                            .overlay(
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .stroke(MonthlyPalette.inkBlack, lineWidth: 0.85)
                            )
                    }
                }
            }

            // Sub-block B: 聆听深度
            if report.sessionCount > 0 {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("聆听深度")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundColor(MonthlyPalette.paperInkMuted)
                        Spacer()
                        Text("\(report.sessionCount) 段连续聆听")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundColor(MonthlyPalette.inkBlack)
                    }

                    HStack(spacing: 8) {
                        posterTelemetryBox(
                            title: "平均时长",
                            primaryValue: ListeningReportFormatter.sessionMmSs(report.averageSessionMs),
                            detail: "单次连续平均"
                        )
                        posterTelemetryBox(
                            title: "最长时长",
                            primaryValue: ListeningReportFormatter.sessionMmSs(report.longestSessionMs),
                            detail: "单次最长沉浸"
                        )
                    }

                    HStack(alignment: .bottom, spacing: 8) {
                        posterSessionBucket(
                            label: "<10m",
                            count: report.shortSessionCount,
                            ratio: Double(report.shortSessionCount) / Double(maxBucket),
                            accent: MonthlyPalette.inkBlack.opacity(0.72)
                        )
                        posterSessionBucket(
                            label: "10–30m",
                            count: report.mediumSessionCount,
                            ratio: Double(report.mediumSessionCount) / Double(maxBucket),
                            accent: MonthlyPalette.kleinBlue
                        )
                        posterSessionBucket(
                            label: "深听 ≥30m",
                            count: report.deepSessionCount,
                            ratio: Double(report.deepSessionCount) / Double(maxBucket),
                            accent: MonthlyPalette.burntOrange
                        )
                    }
                    .padding(9)
                    .background {
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(Color.white.opacity(0.52))
                            .overlay(
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .stroke(MonthlyPalette.inkBlack, lineWidth: 0.85)
                            )
                    }
                }
            }

            // Monthly closing quote pull-out
            HStack(alignment: .top, spacing: 8) {
                Rectangle()
                    .fill(MonthlyPalette.inkBlack)
                    .frame(width: 2)
                Text(JournalCopyHelper.poeticClosingQuote(for: report))
                    .font(.system(size: 9.5, weight: .medium, design: .serif))
                    .foregroundColor(MonthlyPalette.inkBlack.opacity(0.84))
                    .lineSpacing(3.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .fixedSize(horizontal: false, vertical: true)

            ReportPosterDownloadColophon(
                dividerColor: MonthlyPalette.inkBlack,
                dividerHeight: 1.0,
                titleFont: .system(size: 10.5, weight: .black),
                titleColor: MonthlyPalette.inkBlack,
                taglineColor: MonthlyPalette.inkBlack.opacity(0.76),
                urlColor: MonthlyPalette.inkBlack,
                stampText: "LX PURE AUDIO PRESS // \(dateStamp)",
                stampColor: MonthlyPalette.paperInkMuted,
                qrBorderColor: MonthlyPalette.inkBlack,
                qrBorderWidth: 1.0,
                qrCornerRadius: 2,
                captionColor: MonthlyPalette.inkBlack.opacity(0.78)
            )
            .padding(.top, 2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { MonthlyPalette.warmPaper }
    }

    private func posterTelemetryBox(title: String, primaryValue: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2.5) {
            Text(title)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundColor(MonthlyPalette.paperInkMuted)
            Text(primaryValue)
                .font(.system(size: 17, weight: .black, design: .monospaced))
                .foregroundColor(MonthlyPalette.inkBlack)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(detail)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundColor(MonthlyPalette.inkBlack.opacity(0.72))
                .lineLimit(1)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .fill(Color.white.opacity(0.52))
                .overlay(
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .stroke(MonthlyPalette.inkBlack, lineWidth: 0.85)
                )
        }
    }

    private func posterSessionBucket(label: String, count: Int, ratio: Double, accent: Color) -> some View {
        VStack(spacing: 4) {
            Text("\(count)")
                .font(.system(size: 10, weight: .black, design: .monospaced))
                .foregroundColor(MonthlyPalette.inkBlack)

            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(MonthlyPalette.inkBlack.opacity(0.10))
                    .frame(height: 32)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(count > 0 ? accent : Color.clear)
                    .frame(height: count > 0 ? max(CGFloat(ratio) * 32, 5) : 0)
            }

            Text(label)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundColor(MonthlyPalette.inkBlack.opacity(0.8))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }
}
