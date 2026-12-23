import SwiftUI
import UIKit

/// A short notice that drops in from the top of the screen and leaves by itself, like the system's own
/// for headphones or silent mode, which apps can't use. It is above everything, sheets and the player
/// included, and touches beside it go through to what is underneath.
///
/// For news with nothing to decide. What needs an answer, or explains a page with nothing on it, stays
/// in an alert or on the page with its buttons.
@MainActor @Observable
final class NoticePill {
    static let shared = NoticePill()

    struct Notice: Equatable {
        var title: String?
        let message: String
        let isError: Bool
    }

    fileprivate private(set) var current: Notice?
    @ObservationIgnored private var waiting: [Notice] = []
    /// From the first notice until the last has gone and the window with it.
    @ObservationIgnored private var active = false
    @ObservationIgnored private var hiding: Task<Void, Never>?
    @ObservationIgnored private var window: NoticeWindow?

    static func error(_ message: String, title: String? = nil) {
        shared.show(Notice(title: title, message: message, isError: true))
    }

    static func success(_ message: String, title: String? = nil) {
        shared.show(Notice(title: title, message: message, isError: false))
    }

    private func show(_ notice: Notice) {
        // The same thing going wrong again while it is being said needs no second telling.
        guard notice != current, !waiting.contains(notice) else { return }
        waiting.append(notice)
        guard !active else { return }
        active = true
        Task { await showNext() }
    }

    private func showNext() async {
        while window == nil {
            window = NoticeWindow.make(for: self)
            // At launch the scene may not be up yet.
            if window == nil { try? await Task.sleep(for: .seconds(0.5)) }
        }
        // Drawn once empty, so the notice has somewhere to drop in from.
        try? await Task.sleep(for: .seconds(0.05))
        let notice = waiting.removeFirst()
        Haptics.play(notice.isError ? .error : .success)
        withAnimation(Self.motion) { current = notice }
        let spoken = [notice.title, notice.message].compactMap { $0 }.joined(separator: ". ")
        UIAccessibility.post(notification: .announcement, argument: spoken)
        let reading = min(8, max(3.5, 2 + Double(spoken.count) / 18))
        hiding = Task {
            try? await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 10 : reading))
            if !Task.isCancelled { hide() }
        }
    }

    fileprivate func hide() {
        guard current != nil else { return }
        hiding?.cancel()
        window?.pill = .zero
        withAnimation(Self.motion) { current = nil }
        Task {
            try? await Task.sleep(for: .seconds(0.45))
            if waiting.isEmpty {
                window?.isHidden = true
                window = nil
                active = false
            } else {
                await showNext()
            }
        }
    }

    fileprivate func placed(at frame: CGRect) { if current != nil { window?.pill = frame } }

    private static var motion: Animation {
        UIAccessibility.isReduceMotionEnabled
            ? .easeOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0.25)
    }
}

extension View {
    /// Shows an error in the pill as it appears, and clears it.
    func noticePill(_ title: String? = nil, error: Binding<String?>) -> some View {
        onChange(of: error.wrappedValue, initial: true) { _, message in
            guard let message else { return }
            error.wrappedValue = nil
            NoticePill.error(message, title: title)
        }
    }
}

/// Covers the top of the screen only while a notice is up, and takes touches only on the pill itself.
private final class NoticeWindow: UIWindow {
    var pill = CGRect.zero

    static func make(for notices: NoticePill) -> NoticeWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role == .windowApplication }
        guard
            let scene = scenes.first(where: { $0.activationState == .foregroundActive })
                ?? scenes.first(where: { $0.activationState == .foregroundInactive })
        else { return nil }
        let bounds = scene.effectiveGeometry.coordinateSpace.bounds
        let inset = scene.keyWindow?.safeAreaInsets.top ?? 0
        let window = NoticeWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: bounds.width, height: min(bounds.height, inset + 220))
        window.windowLevel = .alert + 1
        window.backgroundColor = .clear
        window.overrideUserInterfaceStyle = .dark
        let controller = NoticeController(
            rootView: NoticePillView(notices: notices, topInset: max(12, inset + 4)))
        controller.view.backgroundColor = .clear
        window.rootViewController = controller
        window.isHidden = false
        return window
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { pill.contains(point) }
}

private final class NoticeController: UIHostingController<NoticePillView> {
    /// Whatever the screen underneath allows, so a notice never turns the player or the app.
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        var top = view.window?.windowScene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        guard let top, top !== self else { return OrientationLock.mask }
        return top.supportedInterfaceOrientations
    }
}

private struct NoticePillView: View {
    let notices: NoticePill
    let topInset: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            if let notice = notices.current {
                pill(notice)
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) {
                        notices.placed(at: $0)
                    }
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .top).combined(with: .scale(scale: 0.8, anchor: .top))
                                .combined(with: .opacity))
            }
        }
        .frame(maxWidth: 420)
        .padding(.top, topInset).padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }

    private func pill(_ notice: NoticePill.Notice) -> some View {
        HStack(spacing: 12) {
            Image(systemName: notice.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.title3).foregroundStyle(notice.isError ? .red : .green)
            VStack(alignment: .leading, spacing: 1) {
                if let title = notice.title { Text(title).font(.subheadline.weight(.semibold)) }
                Text(notice.message)
                    .font(notice.title == nil ? .subheadline.weight(.semibold) : .footnote)
                    .foregroundStyle(notice.title == nil ? .primary : .secondary)
                    .lineLimit(4).fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 16).padding(.trailing, 20).padding(.vertical, 12)
        .glassEffect(.regular.tint(.black.opacity(0.35)), in: .rect(cornerRadius: 26, style: .continuous))
        .contentShape(.rect(cornerRadius: 26))
        .onTapGesture { notices.hide() }
        .gesture(
            DragGesture(minimumDistance: 8).onEnded { if $0.translation.height < -8 { notices.hide() } }
        )
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityHint("Dismisses")
    }
}
