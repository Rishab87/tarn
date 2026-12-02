// Since 1 December 2026 nothing shows this notice outside the Debug preview: naming new
// screenshots, its only user, was switched off with Find (it ran in Find's watched folders).
import AppKit
import SwiftUI

/// The one quiet notice for a screenshot Tarn renamed on its own: a small panel in the corner
/// of the screen with Undo, gone after a few seconds. It never takes the keyboard from the app
/// the person is in, and it needs no notification permission.
@MainActor
enum TidyNotice {
    private static var panel: NSPanel?
    private static var hide: Task<Void, Never>?
    /// Scripted test runs show the notice off-screen (it is still captured by window id).
    static var offScreen = false

    static func show(title: String, detail: String, seconds: Double = 8, undo: (() -> Void)? = nil) {
        panel?.orderOut(nil)
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 64),
                        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .statusBar
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.identifier = NSUserInterfaceItemIdentifier("tarn-tidy-notice")
        p.title = "Tarn notice"
        let view = NoticeView(title: title, detail: detail, undo: undo.map { u in { u(); close() } }, close: close)
        p.contentView = NSHostingView(rootView: view)
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: f.maxX - 340 - 16, y: f.maxY - 64 - 12))
        }
        if offScreen {
            // Off-screen there is nothing behind the glass to sample, and a see-through window
            // can't be captured; give it a plain background so the screenshot shows the notice.
            p.setFrameOrigin(NSPoint(x: -12000, y: 600))
            p.backgroundColor = .windowBackgroundColor
            p.isOpaque = true
        }
        p.orderFrontRegardless()
        if offScreen { p.display() }
        panel = p
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            close()
        }
    }

    #if DEBUG
    /// The same notice in an ordinary window, for screenshots of test runs: the window server
    /// won't capture a floating panel that sits off-screen.
    static func previewWindow(title: String, detail: String) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        w.title = "Tarn notice"
        w.contentView = NSHostingView(rootView: NoticeView(title: title, detail: detail, undo: {}, close: {}).padding(18))
        return w
    }
    #endif

    static func close() {
        panel?.orderOut(nil)
        panel = nil
    }

    private struct NoticeView: View {
        var title: String
        var detail: String
        var undo: (() -> Void)?
        var close: () -> Void

        var body: some View {
            HStack(spacing: 10) {
                Image(systemName: "text.viewfinder").font(.title3).foregroundStyle(Color.water)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.callout)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 6)
                if let undo { Button("Undo", action: undo).controlSize(.small) }
                Button(action: close) { Image(systemName: "xmark") }.buttonStyle(.borderless).controlSize(.small)
            }
            .padding(.horizontal, 14)
            .frame(width: 340, height: 64)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
        }
    }
}
