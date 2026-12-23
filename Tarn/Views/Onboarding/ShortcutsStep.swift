import AppKit
import SwiftUI

/// The shortcuts that work in every app, as the last onboarding screen lists them: the same list
/// as Settings → General → Shortcuts, only those switched on, with the quick bar's own keys.
enum ShortcutGuide {
    struct Row: Equatable, Identifiable {
        var id: String
        /// The keys, in the order they are held.
        var keys: [String]
        /// What follows the keys when it isn't a key ("click").
        var then: String?
        /// A picture in place of keys (the shelf has none).
        var symbol: String?
        var title: String
        var line: String

        /// The keys as VoiceOver says them: "Option Command, then click".
        var spoken: String {
            let names = keys.map { ShortcutGuide.keyNames[$0] ?? $0 }.joined(separator: " ")
            return [names, then.map { "then \($0)" }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        }
    }

    static let keyNames = ["⌃": "Control", "⌥": "Option", "⇧": "Shift", "⌘": "Command"]

    /// `notch`: the shelf grows out of this Mac's notch; without one it opens under the menu bar
    /// (ShelfController.place).
    static func rows(_ s: AppSettings, notch: Bool) -> [Row] {
        var rows: [Row] = []
        if s.screenAsk {
            rows.append(Row(id: "circle", keys: ["⌥", "⌘"], title: "Circle and ask",
                            line: "Hold, circle anything on screen, and ask about it."))
            rows.append(Row(id: "click", keys: ["⌥", "⌘"], then: "click", title: "Help with what you’re writing",
                            line: "Hold and click in any text box to fix, shorten or continue it."))
        }
        // A shortcut Tarn can't read isn't registered (ScreenAskController.applyQuickBar), so it isn't offered.
        if s.quickBar, let q = QuickBarShortcut.parse(s.quickBarShortcut) {
            let mods = q.display.dropLast(q.keyName.count).map(String.init)
            rows.append(Row(id: "quick", keys: mods + [q.keyName], title: "Quick bar",
                            line: "Ask anything from any app, or work on text you copied."))
        }
        if s.talk {
            rows.append(Row(id: "talk", keys: ["⌃", "⌥"], title: "Hold to talk",
                            line: "Hold and talk. What you say is typed where your cursor is."))
        }
        if s.shelf {
            let opens = notch ? "it opens out of the notch" : "it opens under the menu bar"
            rows.append(Row(id: "shelf", keys: [], symbol: "tray.and.arrow.down", title: "Drop files on the shelf",
                            line: "Start dragging files and \(opens): rename and sort them, summarize them, or pull out a table."))
        }
        return rows
    }

    /// True when a display of this Mac has a notch for the shelf to grow out of.
    @MainActor static var macHasNotch: Bool {
        NSScreen.screens.contains {
            Shelf.notch(screen: $0.frame, left: $0.auxiliaryTopLeftArea, right: $0.auxiliaryTopRightArea, safeTop: $0.safeAreaInsets.top) != nil
        }
    }
}

/// The last onboarding screen: every shortcut on one page, after the practice, then into Tarn.
struct ShortcutsStep: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let rows = ShortcutGuide.rows(model.settings, notch: ShortcutGuide.macHasNotch)
        VStack(spacing: 0) {
            Text("Shortcuts for every app")
                .font(.display(40))
                .multilineTextAlignment(.center)
                .padding(.bottom, 10)
                .accessibilityAddTraits(.isHeader)
            Text("They work in every app. Find them again in Settings → General → Shortcuts.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 600)
                .padding(.bottom, 26)
            if !rows.isEmpty {
                VStack(spacing: 14) {
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Divider().opacity(0.5) }
                        ShortcutRow(row: row)
                    }
                }
                .padding(20)
                .frame(maxWidth: 600)
                .glassEffect(.regular, in: .rect(cornerRadius: 20))
                .padding(.bottom, 26)
            }
            Button { model.finishOnboarding() } label: { Text(model.activeModelId != nil ? "Start chatting" : "Continue to Tarn").frame(minWidth: 150) }
                .primaryButton()
                .controlSize(.extraLarge)
                .keyboardShortcut(.defaultAction)
        }
    }
}

private struct ShortcutRow: View {
    let row: ShortcutGuide.Row

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            HStack(spacing: 6) {
                if let symbol = row.symbol { KeyChip(text: "", symbol: symbol) }
                ForEach(Array(row.keys.enumerated()), id: \.offset) { _, key in KeyChip(text: key) }
                if let then = row.then { Text("+ \(then)").foregroundStyle(.secondary) }
            }
            .frame(width: 150, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                Text(row.line)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken.isEmpty ? row.title : "\(row.title), \(row.spoken)")
        .accessibilityValue(row.line)
    }
}

/// One key in the list: the practice screen's key cap, small. A word ("Space") gets a wider cap.
private struct KeyChip: View {
    let text: String
    var symbol: String?

    var body: some View {
        Group {
            if let symbol { Image(systemName: symbol) } else { Text(text).lineLimit(1).fixedSize() }
        }
        .font(.system(size: text.count > 1 ? 13 : 16))
        .padding(.horizontal, text.count > 1 ? 10 : 0)
        .frame(minWidth: 34, minHeight: 30)
        .glassEffect(.regular, in: .rect(cornerRadius: 9))
    }
}
