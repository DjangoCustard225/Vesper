import SwiftUI

/// The app's progress bar: a white capsule filling a dimmer track, as on Continue Watching cards.
struct CapsuleProgress: View {
    let value: Double
    var height: CGFloat = 5

    var body: some View {
        Capsule().fill(.white.opacity(0.3))
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    // Never thinner than it is tall, so a just-started bar still reads as a bar.
                    Capsule().fill(.white)
                        .frame(width: max(height, geometry.size.width * min(1, max(0, value))))
                }
            }
            .frame(height: height)
    }
}
