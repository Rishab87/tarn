import AppKit
import MarkdownUI
import SwiftUI

/// The floating prompt box beside the circled region. Non-activating like Spotlight: typing in
/// it doesn't bring Tarn's main window forward.
final class AskPanel: NSPanel {
    var onEscape: (() -> Void)?

    init(size: CGSize) {
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel, .resizable],
                   backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

/// The box for all three jobs (PanelKind): a circled region (ask, or act with one click), a click
/// where the person is writing (Tarn writes there), and the quick bar (no picture).
struct AskPanelView: View {
    @Environment(ScreenAskController.self) private var ctl
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if ctl.showPermissions {
                permissions
            } else {
                switch ctl.session.kind {
                case .ask: askContent
                case .write: writeContent
                case .quick: quickContent
                }
            }
        }
        .padding(14)
        .frame(width: ctl.panelWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Glow.water.opacity(0.35), lineWidth: 1))
        .onAppear { focused = true }
        .onChange(of: ctl.focusRequest) { focused = true }
        // The box gives the keyboard back to your app after it hands text over, so it is often not
        // the key window; inactive glass buttons would then look disabled exactly when they are
        // the next step. It always draws as active.
        .environment(\.controlActiveState, .key)
    }

    /// First run, or permission switched off later: say what's needed and why, in plain words.
    private var permissions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Hold ⌥⌘ in any app, circle what you see, and ask Tarn about it. To see your screen, Tarn needs your OK in macOS first:")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            ScreenAskPermissionsView()
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Done") { ctl.close() }.controlSize(.small)
            }
        }
        .onAppear { ctl.refreshPermissions() }
    }

    // MARK: The three jobs

    /// Something circled: thumbnails, the conversation, three options and "more", the field.
    @ViewBuilder private var askContent: some View {
        if !ctl.session.captures.isEmpty { thumbnails }
        if ctl.session.messages.isEmpty {
            Spacer(minLength: 0)
        } else {
            transcript
        }
        if let c = ctl.copied { copiedNote(c) }
        noticeLine
        // After something was handed over, its rewrites are the next step; the circle's own
        // options come back with the next question.
        if ctl.lastDelivered != nil {
            delivered
        } else {
            options([Option("Copy text", "doc.on.doc") { ctl.copyText() }] + ActMenu.circlePrimary.map(item), more: ActMenu.circleMore.map(item))
                .disabled(ctl.answering || ctl.session.captures.isEmpty)
        }
        input(placeholder: ctl.session.messages.isEmpty ? "Ask, or tell Tarn what to do…" : "Ask a follow-up, or tell Tarn what to do…")
        HStack {
            Text("⇧⌥⌘ add another part · ⌥⌘ start over")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            continueButton
        }
    }

    /// A click where the person is writing: three options and "more" by the field, then what
    /// Tarn wrote.
    @ViewBuilder private var writeContent: some View {
        if ctl.session.messages.isEmpty {
            Spacer(minLength: 0)
        } else {
            transcript
        }
        noticeLine
        if ctl.lastDelivered != nil {
            delivered
        } else {
            options(ActMenu.writePrimary.map(writeItem), more: ActMenu.writeMore.map(writeItem))
                .disabled(ctl.answering)
        }
        input(placeholder: "Tell Tarn what to write…")
        HStack {
            Text("Tarn reads this window on your Mac").font(.caption).foregroundStyle(.secondary)
            Spacer()
            continueButton
        }
    }

    /// The quick bar: the field first, then (with copied text) three options and "more" for it.
    @ViewBuilder private var quickContent: some View {
        input(placeholder: ctl.useClip ? "Tell Tarn what to do with the copied text…" : "Ask Tarn anything…", large: true)
        if !ctl.session.messages.isEmpty {
            transcript
        }
        noticeLine
        if ctl.lastDelivered != nil {
            delivered
        } else if let clip = ctl.clipText {
            @Bindable var ctl = ctl
            HStack(spacing: 8) {
                if ctl.useClip {
                    options(ActMenu.quickPrimary.map(item), more: ActMenu.quickMore.map(item))
                        .disabled(ctl.answering)
                }
                Spacer(minLength: 0)
                // Quiet, not a fourth option: whether the options work on the copied text.
                Toggle(isOn: $ctl.useClip) {
                    Text("Copied text · \(ReadText.words(clip)) \(ReadText.words(clip) == 1 ? "word" : "words")")
                }
                .toggleStyle(.checkbox)
                .font(.caption)
                .foregroundStyle(.secondary)
                .help(ReadText.preview(clip, lines: 4, width: 80))
            }
        }
        if !ctl.session.messages.isEmpty {
            HStack {
                Spacer()
                continueButton
            }
        }
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: 8) {
            Mark(size: 18)
            Text(title).font(.system(size: 13, weight: .semibold))
            Spacer()
            Button { ctl.close() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                .buttonStyle(.borderless)
                .help("Close (Esc)")
                .accessibilityLabel("Close")
        }
    }

    private var title: String {
        switch ctl.session.kind {
        case .ask: "Ask about your screen"
        case .write: "Write here"
        case .quick: "Tarn"
        }
    }

    private var thumbnails: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ctl.session.captures) { a in
                    CaptureThumb(attachment: a, pending: ctl.session.pending.contains(a))
                }
            }
        }
        .frame(height: 64)
    }

    /// One one-click option.
    struct Option {
        var label: String
        var symbol: String
        var action: () -> Void
        init(_ label: String, _ symbol: String, action: @escaping () -> Void) {
            self.label = label
            self.symbol = symbol
            self.action = action
        }
    }

    private func item(_ a: TextAction) -> Option { Option(a.label, a.symbol) { ctl.send(.action(a)) } }
    private func writeItem(_ a: TextAction) -> Option { Option(ActMenu.writeLabel(a), a.symbol) { ctl.send(.action(a)) } }

    /// At most three options beside the field, in the app's glass, and the rest behind one small
    /// "more" menu: the box stays quiet, and the field is still the main way in.
    private func options(_ primary: [Option], more: [Option]) -> some View {
        let shown = Array(primary.prefix(3))
        let rest = Array(primary.dropFirst(3)) + more
        return GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(shown.indices, id: \.self) { i in
                    Button(action: shown[i].action) {
                        Label(shown[i].label, systemImage: shown[i].symbol)
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel(shown[i].label)
                }
                if !rest.isEmpty {
                    Menu {
                        ForEach(rest.indices, id: \.self) { i in
                            Button(action: rest[i].action) { Label(rest[i].label, systemImage: rest[i].symbol) }
                        }
                    } label: {
                        // As tall as the labelled options beside it (a bare symbol sits lower).
                        Image(systemName: "ellipsis").frame(width: 14, height: 16)
                    }
                    .menuIndicator(.hidden)
                    .buttonStyle(.glass)
                    .fixedSize()
                    .help("More")
                    .accessibilityLabel("More options")
                }
            }
        }
    }

    /// After Tarn wrote something for another app: where it went, and quick rewrites.
    @ViewBuilder private var delivered: some View {
        if let m = ctl.lastDelivered, let outcome = ctl.deliveries[m.id] {
            VStack(alignment: .leading, spacing: 8) {
                Label(outcome == .pasted ? "Pasted" : "Copied. Press ⌘V where you want it.", systemImage: "checkmark")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                let rewrite = { (a: TextAction) in Option(a.label, a.symbol) { ctl.rewrite(a) } }
                options(ActMenu.followPrimary.map(rewrite) + [Option("Copy again", "doc.on.doc") { ctl.deliverAgain() }],
                        more: ActMenu.followMore.map(rewrite))
                    .disabled(ctl.answering)
            }
        }
    }

    private func copiedNote(_ c: ScreenAskController.CopyNote) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(c.outcome == .pasted ? "Pasted \(c.words) words" : "Copied \(c.words) \(c.words == 1 ? "word" : "words"). Press ⌘V where you want it.",
                  systemImage: "checkmark")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(c.preview)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(4)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(.regular, in: .rect(cornerRadius: 14))
        }
    }

    @ViewBuilder private var noticeLine: some View {
        if let note = ctl.notice {
            Text(note).font(.callout).foregroundStyle(Color.warning).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var continueButton: some View {
        Button("Continue in chat") { ctl.continueInChat() }
            .controlSize(.small)
            .disabled(!ctl.canContinue)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(ctl.session.messages) { m in
                        if m.role == .user {
                            Text(ctl.session.label(m))
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(6)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Color.bubble, in: .rect(cornerRadius: 12))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        } else {
                            AnswerView(message: m, writing: ctl.writes(m.id))
                        }
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.vertical, 2)
            }
            .onChange(of: ctl.session.messages.last?.visibleText) { proxy.scrollTo("end", anchor: .bottom) }
            // The box changes below the transcript (a "Copied" line, chips) after the last words arrive.
            .onChange(of: ctl.deliveries.count) { DispatchQueue.main.async { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: ctl.session.messages.count) { DispatchQueue.main.async { proxy.scrollTo("end", anchor: .bottom) } }
        }
        .frame(maxHeight: .infinity)
        .clipShape(.rect) // earlier lines must not scroll up under the thumbnails
    }

    private func input(placeholder: String, large: Bool = false) -> some View {
        @Bindable var ctl = ctl
        return HStack(alignment: .bottom, spacing: 8) {
            TextField(placeholder, text: $ctl.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: large ? 17 : 14))
                .lineLimit(1...4)
                .focused($focused)
                .onKeyPress(.return, phases: .down) { press in
                    if press.modifiers.contains(.shift) { ctl.draft += "\n"; return .handled }
                    ctl.submit()
                    return .handled
                }
                .onKeyPress(.escape) { ctl.close(); return .handled }
            if Dictation.available {
                let dictating = Dictation.shared.active
                Button {
                    if !dictating { focused = true }
                    DispatchQueue.main.async { Dictation.shared.toggle() }
                } label: {
                    Image(systemName: dictating ? "mic.fill" : "mic").font(.system(size: 13)).frame(width: 24, height: 24)
                        .foregroundStyle(dictating ? Color.water : .secondary)
                        .background(dictating ? Color.water.opacity(0.13) : .clear, in: .rect(cornerRadius: 7))
                }
                .buttonStyle(.borderless)
                .help(dictating ? "Stop dictating" : "Dictate (uses macOS Dictation)")
                .accessibilityLabel(dictating ? "Stop dictating" : "Dictate")
            }
            if ctl.answering {
                Button { ctl.stopAnswer() } label: { Image(systemName: "stop.fill").font(.system(size: 10)) }
                    .buttonStyle(SendButtonStyle())
                    .accessibilityLabel("Stop answering")
            } else {
                Button { ctl.submit() } label: { Image(systemName: "arrow.up") }
                    .buttonStyle(SendButtonStyle())
                    .accessibilityLabel(ctl.session.kind == .write ? "Write" : "Ask")
            }
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, large ? 9 : 6)
        .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 18))
    }
}

private struct CaptureThumb: View {
    let attachment: Attachment
    let pending: Bool

    var body: some View {
        Group {
            if let url = Attachments.imageURL(attachment), let img = NSImage(contentsOf: url) {
                // Fit, not fill: a thin strip (a table row, a toolbar) must stay recognisable.
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
            } else {
                Color.secondary.opacity(0.2)
            }
        }
        .frame(width: 88, height: 60)
        .background(Color.primary.opacity(0.05))
        .clipShape(.rect(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(pending ? Glow.water : Color.primary.opacity(0.12), lineWidth: pending ? 2 : 1))
        .help(pending ? "Goes with your next question" : attachment.name)
    }
}

private struct AnswerView: View {
    let message: Message
    /// Text written for another app: shown plain, as it will be pasted (no Markdown styling).
    var writing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let text = message.visibleText
            if text.isEmpty, message.status == .streaming {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(writing ? "Writing…" : "Looking…").font(.callout).foregroundStyle(.secondary)
                }
            } else if writing {
                Text(DeliveredText.clean(text))
                    .font(.system(size: 13.5))
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassEffect(.regular, in: .rect(cornerRadius: 14))
            } else {
                Markdown(text).markdownTheme(.tarn)
                    .markdownTextStyle(\.text) { FontSize(14) } // the chat's 16.5 pt is too big for a 400 pt panel
                    .textSelection(.enabled)
            }
            if message.status == .error, let e = message.error {
                Text(e).font(.callout).foregroundStyle(Color.warning)
            }
            if message.status == .stopped { Text("Stopped").font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Explains the two macOS permissions in plain words, with live status. Shown in Settings and
/// in the panel when something is missing.
struct ScreenAskPermissionsView: View {
    @Environment(ScreenAskController.self) private var ctl

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row(ok: ctl.screenRecording, title: "Screen Recording",
                detail: "Lets Tarn take a picture of the screen when you hold ⌥⌘. Only the part you circle is kept, and it goes to Tarn’s AI on this Mac, nowhere else.",
                open: ScreenAskController.screenRecordingSettings) { ScreenCapture.requestPermission() }
            if !ctl.screenRecording {
                Text("After you switch Tarn on in System Settings, macOS may ask you to quit and reopen Tarn.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func row(ok: Bool, title: String, detail: String, open: URL, request: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(ok ? Color.water : .secondary)
                .font(.system(size: 15))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if !ok {
                Button("Allow…") {
                    request()
                    NSWorkspace.shared.open(open)
                }
                .controlSize(.small)
            }
        }
    }
}
