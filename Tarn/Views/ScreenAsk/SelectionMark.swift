import AppKit
import SwiftUI

/// The part of the screen that was circled stays marked while Tarn's box is open on it, so it is
/// plain what an answer or a follow-up question is about: the rest of that display goes a little
/// darker and the circled part keeps its outline, as it did on the paused screen. The paused
/// screen itself goes away with the circle (the Mac is live again); this is a see-through window
/// over the live one that lets every click through. It goes the moment a result is ready (before
/// Tarn types or copies it), and when the box closes; after a question it stays until Esc or a
/// click somewhere else, because there may be another question.
@MainActor
final class SelectionMark {
    private var panel: NSPanel?
    private var shows = 0
    private static let margin: CGFloat = 14
    /// How much darker the rest of the display goes (the paused screen used 0.46 for a moment;
    /// this stays up while the person reads, over a screen they can still use).
    static let dim = 0.34
    /// Over the Dock and the menu bar, so the whole display dims evenly. Tarn's box sits one above.
    static let level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    /// What is marked, in global AppKit coordinates.
    private(set) var rect: CGRect = .zero
    /// Asked once a second while the mark is up: false (the box it belongs to has gone) takes it
    /// down. A darkened screen must never be left behind.
    var stillWanted: (() -> Bool)?
    private var watch: Timer?
    private var shownAt = Date.distantPast

    var isShown: Bool { (panel?.isVisible ?? false) && (panel?.alphaValue ?? 0) > 0.5 }
    /// Its window while it is on screen, so that a screen capture can leave it out.
    var windowNumber: Int? { (panel?.isVisible ?? false) ? panel?.windowNumber : nil }

    /// True for a point (global AppKit coordinates) on what is marked.
    func contains(_ point: CGPoint) -> Bool { isShown && rect.insetBy(dx: -Self.margin, dy: -Self.margin).contains(point) }

    /// `rect`: the circled region, in global AppKit coordinates. `quiet`: scripted runs keep
    /// their windows behind the person's, and never darken the screen.
    func show(_ rect: CGRect, quiet: Bool = false) {
        guard rect.width > 4, rect.height > 4 else { return }
        let mid = CGPoint(x: rect.midX, y: rect.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mid) }) ?? NSScreen.main else { return }
        shows += 1
        self.rect = rect
        let p = panel ?? make()
        panel = p
        p.setFrame(screen.frame, display: false)
        let hole = Self.hole(rect, in: screen.frame)
        let host = NSHostingView(rootView: SelectionShade(hole: hole, dim: quiet ? 0 : Self.dim))
        host.sizingOptions = []
        p.contentView = host
        p.alphaValue = 1
        if quiet {
            p.level = .normal
            p.orderBack(nil)
        } else {
            p.level = Self.level
            p.orderFrontRegardless()
        }
        shownAt = Date()
        arm()
    }

    /// The circled region in the window's own coordinates (top-left origin, like the view's).
    nonisolated static func hole(_ rect: CGRect, in screen: CGRect) -> CGRect {
        CGRect(x: rect.minX - screen.minX, y: screen.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    /// `fast`: a result is ready and Tarn is about to type it.
    func hide(fast: Bool = false) {
        watch?.invalidate()
        watch = nil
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

    #if DEBUG
    /// The shade as a picture over `screen` (a fixture standing in for the display), drawn off
    /// screen: scripted runs never darken the real one.
    static func picture(of rect: CGRect, over screen: CGImage, frame: CGRect) -> Data? {
        let view = ZStack(alignment: .topLeading) {
            Image(decorative: screen, scale: 1).resizable().frame(width: frame.width, height: frame.height)
            SelectionShade(hole: hole(rect, in: frame), dim: dim, still: true)
        }
        .frame(width: frame.width, height: frame.height)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let cg = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }
    #endif

    private func arm() {
        watch?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isShown, Date().timeIntervalSince(self.shownAt) > 2 else { return }
                if self.stillWanted?() == false { self.hide() }
            }
        }
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        watch = t
    }

    private func make() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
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

/// The display a little darker, with what was circled left as it is and outlined: the outline is
/// the one the overlay settles on when a circle is finished.
private struct SelectionShade: View {
    let hole: CGRect
    let dim: Double
    @State private var shown: Bool

    /// `still`: drawn once, already faded in (a picture of it).
    init(hole: CGRect, dim: Double, still: Bool = false) {
        self.hole = hole
        self.dim = dim
        _shown = State(initialValue: still)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ShadeShape(hole: hole)
                .fill(Color.black.opacity(dim), style: FillStyle(eoFill: true))
            // The glow sits just outside the edge, so what was circled stays crisp.
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Glow.foam, lineWidth: 5).blur(radius: 5)
                .frame(width: hole.width + 10, height: hole.height + 10)
                .offset(x: hole.minX - 5, y: hole.minY - 5)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white, lineWidth: 1.6)
                .frame(width: hole.width, height: hole.height)
                .offset(x: hole.minX, y: hole.minY)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .opacity(shown ? 1 : 0)
        .onAppear { withAnimation(.easeOut(duration: 0.22)) { shown = true } }
        .allowsHitTesting(false)
    }
}

private struct ShadeShape: Shape {
    let hole: CGRect

    func path(in rect: CGRect) -> Path {
        var p = Path(rect)
        p.addRoundedRect(in: hole, cornerSize: CGSize(width: 12, height: 12), style: .continuous)
        return p
    }
}
