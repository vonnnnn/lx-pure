import SwiftUI
import UIKit

/// Fluid ambient mesh gradient background inspired by Apple Music / Salt Player.
/// Smoothly renders cover-derived orbs; only animates continuously when `immersive && enabled`.
struct FluidAmbientBackground: View {
    let palette: AmbientPalette
    let enabled: Bool
    let immersive: Bool

    @Environment(\.lxPalette) private var lx
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if immersive && enabled {
            let isPaused = scenePhase != .active || reduceMotion
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: isPaused)) { timeline in
                let elapsed = timeline.date.timeIntervalSinceReferenceDate
                let phase = isPaused ? 0.0 : (elapsed.truncatingRemainder(dividingBy: 22.0) / 22.0) * 2.0 * .pi
                ambientCanvas(phase: phase)
            }
            .ignoresSafeArea()
        } else {
            ambientCanvas(phase: 0)
                .ignoresSafeArea()
        }
    }

    private func ambientCanvas(phase: Double) -> some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            // Non-immersive: transparent base so the frosted cover backdrop
            // behind the tab root shows through; orbs tint over it.
            let baseColor = immersive ? Color(hex: 0x090B10) : Color.clear
            ctx.fill(Path(rect), with: .color(baseColor))
            guard enabled else { return }

            let w = size.width
            let h = size.height

            if immersive {
                let orb1 = CGPoint(
                    x: w * (0.24 + 0.14 * cos(phase)),
                    y: h * (0.20 + 0.08 * sin(phase))
                )
                let orb2 = CGPoint(
                    x: w * (0.80 + 0.12 * sin(phase * 0.8)),
                    y: h * (0.58 + 0.10 * cos(phase * 0.9))
                )
                let orb3 = CGPoint(
                    x: w * (0.32 + 0.16 * sin(phase + 1.4)),
                    y: h * (0.86 + 0.07 * cos(phase + 1.4))
                )

                drawOrb(&ctx, center: orb1, radius: w * 1.15, color: palette.primary.opacity(0.72))
                drawOrb(&ctx, center: orb2, radius: w * 1.05, color: palette.secondary.opacity(0.58))
                drawOrb(&ctx, center: orb3, radius: w * 0.95, color: palette.accent.opacity(0.28))

                let scrim = Gradient(colors: [
                    Color.black.opacity(0.28),
                    Color.black.opacity(0.38),
                    Color.black.opacity(0.62)
                ])
                ctx.fill(
                    Path(rect),
                    with: .linearGradient(scrim, startPoint: .zero, endPoint: CGPoint(x: 0, y: h))
                )
            } else {
                let alphaScale = lx.isDark ? 0.24 : 0.12
                let topOrb = CGPoint(x: w * 0.22, y: h * 0.04)
                let sideOrb = CGPoint(x: w * 0.88, y: h * 0.12)
                drawOrb(&ctx, center: topOrb, radius: w * 0.90, color: palette.primary.opacity(alphaScale))
                drawOrb(&ctx, center: sideOrb, radius: w * 0.75, color: palette.accent.opacity(alphaScale * 0.7))
            }
        }
        .animation(.easeInOut(duration: 0.9), value: palette)
    }

    private func drawOrb(_ ctx: inout GraphicsContext, center: CGPoint, radius: CGFloat, color: Color) {
        let gradient = Gradient(colors: [color, .clear])
        let circleRect = CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        )
        ctx.fill(
            Path(ellipseIn: circleRect),
            with: .radialGradient(gradient, center: center, startRadius: 0, endRadius: radius)
        )
    }
}


/// App-wide frosted-glass backdrop: the current cover, heavily blurred and
/// saturated, under a material/tint wash. Every page's translucent surface
/// tints (see LxPurePalette) sit over this, so the whole app — library,
/// discover, search, settings, sheets — reads as frosted glass, not just
/// the player. Rasterized once per cover (drawingGroup + Equatable), so
/// progress ticks never re-blur it.
struct FrostedBackdropView: View, Equatable {
    let coverUrl: String?
    let palette: AmbientPalette
    let enabled: Bool
    let isDark: Bool

    @Environment(\.lxPalette) private var lx
    @State private var loadedImage: UIImage?

    static func == (lhs: FrostedBackdropView, rhs: FrostedBackdropView) -> Bool {
        lhs.coverUrl == rhs.coverUrl && lhs.palette == rhs.palette && lhs.enabled == rhs.enabled && lhs.isDark == rhs.isDark
    }

    var body: some View {
        let screen = UIScreen.main.bounds.size
        ZStack {
            // Opaque base under everything (window is black otherwise).
            isDark ? Color(hex: 0x0A0B0F) : Color(hex: 0xF5F6FA)
            if enabled, let loadedImage {
                Image(uiImage: loadedImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: screen.width, height: screen.height)
                    .clipped()
                    .blur(radius: 55)
                    .saturation(1.35)
                    .scaleEffect(1.25)
                    .opacity(isDark ? 0.85 : 0.55)
            } else if enabled {
                // No cover yet: ambient orbs from the palette.
                FluidAmbientBackground(palette: palette, enabled: true, immersive: true)
                    .opacity(0.8)
            }
            // Frosted wash: material blur + tint for text legibility.
            Rectangle().fill(.ultraThinMaterial)
                .opacity(isDark ? 0.55 : 0.65)
            (isDark ? Color.black.opacity(0.28) : Color.white.opacity(0.22))
        }
        .frame(width: screen.width, height: screen.height)
        .clipped()
        .drawingGroup(opaque: true)
        .ignoresSafeArea()
        .task(id: coverUrl ?? "") {
            if let cached = ImageMemoryCache.shared.cachedImage(for: coverUrl, isThumbnail: true) {
                loadedImage = cached
                return
            }
            let img = await ImageMemoryCache.shared.loadImage(from: coverUrl, isThumbnail: true)
            guard !Task.isCancelled else { return }
            loadedImage = img
        }
        .animation(.easeInOut(duration: 0.6), value: coverUrl)
    }
}
