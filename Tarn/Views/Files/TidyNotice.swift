import AppKit
import SwiftUI

/// The one quiet notice for a screenshot Tarn renamed on its own: a small panel in the corner
/// of the screen with Undo, gone after a few seconds. It never takes the keyboard from the app
/// the person is in, and it needs no notification permission.
@MainActor
enum TidyNotice {
    private static var panel: NSPanel?
    private static var hide: Task<Void, Never>?

    static func show(title: String, detail: String, seconds: Double = 8, undo: @escaping () -> Void) {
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
        let view = NoticeView(title: title, detail: detail, undo: {
            undo()
            close()
        }, close: close)
        p.contentView = NSHostingView(rootView: view)
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: f.maxX - 340 - 16, y: f.maxY - 64 - 12))
        }
        p.orderFrontRegardless()
        panel = p
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            close()
        }
    }

    static func close() {
        panel?.orderOut(nil)
        panel = nil
    }

    private struct NoticeView: View {
        var title: String
        var detail: String
        var undo: () -> Void
        var close: () -> Void

        var body: some View {
            HStack(spacing: 10) {
                Image(systemName: "text.viewfinder").font(.title3).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.callout.weight(.semibold))
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 6)
                Button("Undo", action: undo).controlSize(.small)
                Button(action: close) { Image(systemName: "xmark") }.buttonStyle(.borderless).controlSize(.small)
            }
            .padding(.horizontal, 14)
            .frame(width: 340, height: 64)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
        }
    }
}
