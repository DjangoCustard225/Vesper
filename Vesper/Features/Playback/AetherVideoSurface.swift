import AetherEngine
import SwiftUI
import UIKit

struct AetherVideoSurface: View {
    let controller: AetherPlaybackController
    /// The view on an external screen, which the external display binds itself. Nil on this device.
    var externalSurface: AetherPlayerView?
    /// How much of the bottom the player's controls cover. Subtitles in there fade meanwhile.
    var controlsHeight: CGFloat = 0
    /// Where written subtitles always sit, above the bottom.
    var subtitleBottom: CGFloat = 28
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Subtitles go wherever the picture is.
    private var showsSubtitles: Bool {
        externalSurface != nil || !controller.showsOnExternalDisplay
    }

    var body: some View {
        ZStack {
            if let externalSurface {
                ExternalRenderSurface(view: externalSurface)
            } else {
                AetherRenderSurface(controller: controller)
            }
            if !controller.pictureInPictureState.isPresented, showsSubtitles {
                GeometryReader { geometry in
                    let cues = controller.activeSubtitleCues
                    let text = cues.compactMap(\.text).joined(separator: "\n")
                    ForEach(cues) { cue in
                        if case .image(let subtitle) = cue.body {
                            let rect = subtitleRect(subtitle, size: geometry.size)
                            Image(decorative: subtitle.cgImage, scale: 1).resizable()
                                .frame(width: rect.width, height: rect.height)
                                .position(x: rect.midX, y: rect.midY)
                                // Signs higher up stay.
                                .opacity(
                                    controlsHeight > 0 && rect.maxY > geometry.size.height - controlsHeight
                                        ? 0 : 1)
                        }
                    }
                    if !text.isEmpty {
                        VStack {
                            Spacer()
                            // A TV is seen from across the room, so its text grows with the screen.
                            let size: CGFloat =
                                externalSurface == nil ? 22 : max(22, geometry.size.height * 0.045)
                            Text(text).font(.system(size: size, weight: .medium)).multilineTextAlignment(
                                .center
                            )
                            .foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 4)
                            .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                            .padding(.horizontal, 42)
                            .padding(.bottom, subtitleBottom)
                            .opacity(controlsHeight > subtitleBottom ? 0 : 1)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }.allowsHitTesting(false)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: controlsHeight)
            }
        }
    }

    private func subtitleRect(_ subtitle: SubtitleImage, size: CGSize) -> CGRect {
        let ratio = controller.videoAspect > 0 ? controller.videoAspect : 16 / 9
        let scale =
            controller.fillsScreen
            ? max(size.width / ratio, size.height) : min(size.width / ratio, size.height)
        let video = CGSize(width: scale * ratio, height: scale)
        let canvasHeight =
            subtitle.canvasSize.width > 0
            ? video.width * subtitle.canvasSize.height / subtitle.canvasSize.width : video.height
        return CGRect(
            x: (size.width - video.width) / 2 + subtitle.position.minX * video.width,
            y: (size.height - canvasHeight) / 2 + subtitle.position.minY * canvasHeight,
            width: subtitle.position.width * video.width, height: subtitle.position.height * canvasHeight)
    }
}

private struct AetherRenderSurface: UIViewRepresentable {
    let controller: AetherPlaybackController

    func makeUIView(context: Context) -> AetherPlayerView {
        let view = AetherPlayerView(frame: .zero)
        controller.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: AetherPlayerView, context: Context) {}
}

/// The external screen's view. ExternalDisplay binds it to the engine, so this only places it.
private struct ExternalRenderSurface: UIViewRepresentable {
    let view: AetherPlayerView

    func makeUIView(context: Context) -> AetherPlayerView { view }

    func updateUIView(_ uiView: AetherPlayerView, context: Context) {}
}
