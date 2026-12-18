import AVKit
import SwiftUI

/// The system's AirPlay picker, which lists TVs and speakers and shows when one is in use. It reports
/// when its list opens and closes, so auto-hide cannot remove it while the list is up. It lives in its
/// own file because AVKit's `VideoPlayer` would clash with SwiftUI's in the player's view.
struct AirPlayButton: UIViewRepresentable {
    let presented: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(presented: presented) }

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = true
        picker.tintColor = .white
        picker.activeTintColor = .systemBlue
        picker.accessibilityLabel = "AirPlay"
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIView(_ picker: AVRoutePickerView, context: Context) {
        context.coordinator.presented = presented
    }

    final class Coordinator: NSObject, AVRoutePickerViewDelegate {
        var presented: (Bool) -> Void

        init(presented: @escaping (Bool) -> Void) { self.presented = presented }

        func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            presented(true)
        }

        func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            presented(false)
        }
    }
}
