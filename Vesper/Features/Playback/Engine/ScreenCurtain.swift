import SwiftUI
import UIKit

/// The black that full-screen landscape pages change behind, so an iPhone is never seen turning and one
/// page never slides over another. There is only one: a page that opens while it is still closed for the
/// last takes it over.
///
/// It can stay closed for a while between two pages, as between two episodes. Something always opens it
/// again: the next page, `giveWay`, or in the end its own time limit.
@MainActor final class ScreenCurtain {
    static let shared = ScreenCurtain()

    private var view: CurtainView?
    private(set) var isClosed = false
    /// Closed on the way to another landscape page. The app stays on its side meanwhile.
    private(set) var isWaiting = false
    /// Stops looking for the next episode's source, so another can be chosen from the list underneath.
    var chooseAnother: (() -> Void)?
    /// Goes up with every change, so what was put off by an earlier one knows to leave it.
    private var revision = 0
    private var timeLimit: Task<Void, Never>?

    /// Fades to black over the window. Returns once nothing under it can be seen.
    func close(over window: UIWindow) async {
        revision += 1
        let view = view ?? CurtainView(over: window)
        self.view = view
        let wasClosed = isClosed
        isClosed = true
        limitTime(to: .seconds(5))
        // Half-way through opening again, it goes back from where it is.
        view.fade(to: 1, duration: 0.2)
        if !wasClosed || view.isFading { try? await Task.sleep(for: .milliseconds(200)) }
    }

    /// Stays closed until the next landscape page is there, up to a limit. An episode's name is shown
    /// while it is looked for.
    func wait(for next: NextEpisodeNote? = nil) {
        guard isClosed else { return }
        if !isWaiting {
            isWaiting = true
            OrientationLock.hold()
        }
        if let next { view?.show(next) }
        // Looking through every source gives up by itself after 15 seconds.
        limitTime(to: next == nil ? .seconds(5) : .seconds(25))
    }

    /// Fades out over whatever is there now.
    func open() async {
        guard isClosed, let view else { return }
        stopWaiting()
        timeLimit?.cancel()
        revision += 1
        isClosed = false
        let current = revision
        view.fade(to: 0, duration: 0.3)
        try? await Task.sleep(for: .milliseconds(300))
        guard current == revision else { return }
        view.removeFromSuperview()
        self.view = nil
    }

    /// There is no next page after all, or it needs an answer first: the page underneath is shown,
    /// upright.
    func giveWay() async {
        guard isWaiting else { return }
        stopWaiting()
        // Not seen turning, either.
        await view?.hideNote()
        guard let scene = view?.window?.windowScene else { return await open() }
        await OrientationLock.turnUpright(scene)
    }

    /// Shows what is there, whatever the curtain was closed for.
    func reveal() async {
        if isWaiting { await giveWay() } else { await open() }
    }

    private func stopWaiting() {
        guard isWaiting else { return }
        isWaiting = false
        chooseAnother = nil
        OrientationLock.release()
    }

    private func limitTime(to limit: Duration) {
        timeLimit?.cancel()
        timeLimit = Task { [weak self] in
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled, let self else { return }
            // Opening cancels this task, which it mustn't do to itself half-way.
            Task { await self.reveal() }
        }
    }
}

/// The episode coming up, for the time it takes to find.
struct NextEpisodeNote {
    let show: String
    let episode: String
}

private final class CurtainView: UIView {
    private var note: UIView?
    var isFading: Bool { (layer.presentation()?.opacity ?? layer.opacity) != layer.opacity }

    init(over window: UIWindow) {
        super.init(frame: window.bounds)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        alpha = 0
        // Stays in front of pages presented later, which are added to the window over it.
        layer.zPosition = 1000
        accessibilityViewIsModal = true
        // Large enough to reach the corners all the way through a turn.
        let reach = max(bounds.width, bounds.height)
        let black = UIView(frame: bounds.insetBy(dx: -reach, dy: -reach))
        black.backgroundColor = .black
        black.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(black)
        window.addSubview(self)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    func fade(to alpha: CGFloat, duration: Double) {
        UIView.animate(
            withDuration: duration, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]
        ) { self.alpha = alpha }
    }

    func show(_ next: NextEpisodeNote) {
        note?.removeFromSuperview()
        let note = UIHostingConfiguration { NextEpisodeNoteView(next: next) }.makeContentView()
        note.frame = bounds
        note.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(note)
        self.note = note
    }

    func hideNote() async {
        guard let note else { return }
        self.note = nil
        UIView.animate(withDuration: 0.2) { note.alpha = 0 }
        try? await Task.sleep(for: .milliseconds(200))
        note.removeFromSuperview()
    }
}

private struct NextEpisodeNoteView: View {
    let next: NextEpisodeNote
    @State private var isShown = false
    @State private var isTakingLong = false

    var body: some View {
        VStack(spacing: 6) {
            Text(next.show).font(.title2.bold()).foregroundStyle(.white)
            Text(next.episode).font(.body).foregroundStyle(.white.opacity(0.65))
            // Their places are kept, so the name doesn't move as they come up.
            VStack(spacing: 18) {
                ProgressView().tint(.white)
                Button("Choose Another Source") {
                    ScreenCurtain.shared.chooseAnother?()
                    Task { await ScreenCurtain.shared.giveWay() }
                }
                .buttonStyle(.glass).tint(.white)
                .opacity(ScreenCurtain.shared.chooseAnother == nil ? 0 : 1)
                .disabled(ScreenCurtain.shared.chooseAnother == nil)
            }
            .padding(.top, 18).opacity(isTakingLong ? 1 : 0)
        }
        .multilineTextAlignment(.center).lineLimit(2).padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(isShown ? 1 : 0).environment(\.colorScheme, .dark)
        .task {
            withAnimation(.easeOut(duration: 0.3)) { isShown = true }
            try? await Task.sleep(for: .seconds(1))
            withAnimation(.easeOut(duration: 0.3)) { isTakingLong = true }
        }
    }
}
