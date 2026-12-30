import SwiftUI

/// A small sun at the top centre while swiping for brightness. It reads the level itself, so a swipe
/// redraws only this and not the player.
struct PlayerBrightnessIndicator: View {
    let adjustments: PlayerSystemAdjustments
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if adjustments.showing == .brightness {
                SunSymbol(level: adjustments.brightness)
                    .frame(width: 22, height: 22)
                    .frame(width: 54, height: 36)
                    .glassEffect(.regular, in: .capsule)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: adjustments.showing)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The rays grow from faint dots to full length, turning a little, as the screen gets brighter.
private struct SunSymbol: View {
    let level: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            SunRays(level: level).fill(.white.opacity(0.55 + 0.45 * level))
                .rotationEffect(.degrees(45 * level))
            Circle().fill(.white).scaleEffect(0.36 + 0.06 * level)
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.15), value: level)
    }
}

private struct SunRays: Shape {
    var level: CGFloat

    var animatableData: CGFloat {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2
        let thickness = radius * 0.17
        let start = radius * (0.63 + 0.06 * level)
        // A round-capped line this short is a dot. At full length it ends at the edge of the frame.
        let end = start + max(0.01, (radius - thickness / 2 - start) * level)
        var rays = Path()
        for index in 0..<8 {
            let angle = CGFloat(index) * .pi / 4
            func point(_ distance: CGFloat) -> CGPoint {
                CGPoint(x: rect.midX + cos(angle) * distance, y: rect.midY + sin(angle) * distance)
            }
            rays.move(to: point(start))
            rays.addLine(to: point(end))
        }
        return rays.strokedPath(StrokeStyle(lineWidth: thickness, lineCap: .round))
    }
}
