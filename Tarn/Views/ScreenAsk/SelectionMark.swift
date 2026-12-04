import AppKit
import SwiftUI

/// The part of the screen that was circled stays marked while Tarn's box is open on it, so it is
/// plain what an answer or a follow-up question is about. The paused screen itself goes away with
/// the circle (the Mac is live again); this is only its outline, in a see-through window that
/// lets every click through. It goes the moment a result is ready (before Tarn types or copies
/// it), and when the box closes; after a question it stays until Esc or a click somewhere else,
/// because there may be another question.
@MainActor
final class SelectionMark {
    private var panel: NSPanel?
    private var shows = 0
    private static let margin: CGFloat = 14
    /// What is marked, in global AppKit coordinates.
    private(set) var rect: CGRect = .zero

    /// True for a point (global AppKit coordinates) on what is marked.
    func contains(_ point: CGPoint) -> Bool { isShown && rect.insetBy(dx: -Self.margin, dy: -Self.margin).contains(point) }

    var isShown: Bool { (panel?.isVisible ?? false) && (panel?.alphaValue ?? 0) > 0.5 }
    /// Its window while it is on screen, so that a screen capture can leave it out.
    var windowNumber: Int? { (panel?.isVisible ?? false) ? panel?.windowNumber : nil }

    /// `rect`: the circled region, in global AppKit coordinates. `quiet`: scripted runs keep
    /// their windows behind the person's.
    func show(_ rect: CGRect, quiet: Bool = false) {
        guard rect.width > 4, rect.height > 4 else { return }
        shows += 1
        self.rect = rect
        let p = panel ?? make()
        panel = p
        p.setFrame(rect.insetBy(dx: -Self.margin, dy: -Self.margin), display: false)
        p.contentView = NSHostingView(rootView: SelectionOutline(margin: Self.margin))
        p.alphaValue = 1
        if quiet {
            p.level = .normal
            p.orderBack(nil)
        } else {
            p.level = .floating
            p.orderFrontRegardless()
        }
    }

    /// `fast`: a result is ready and Tarn is about to type it.
    func hide(fast: Bool = false) {
        guard let p = panel, p.isVisible else { return }
        shows += 1
        let n = shows
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = fast ? 0.12 : 0.25
            p.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.shows == n else { return }
                self.panel?.orderOut(nil)
            }
        })
    }

    private func make() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.animationBehavior = .none
        return p
    }
}

/// The outline the overlay settles on when a circle is finished, kept on screen.
private struct SelectionOutline: View {
    let margin: CGFloat
    @State private var shown = false

    var body: some View {
        ZStack {
            // The glow sits just outside the edge, so what was circled stays crisp.
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Glow.foam, lineWidth: 5).blur(radius: 5)
                .padding(margin - 5)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white, lineWidth: 1.6)
                .padding(margin)
        }
        .opacity(shown ? 1 : 0)
        .onAppear { withAnimation(.easeOut(duration: 0.18)) { shown = true } }
        .allowsHitTesting(false)
    }
}
