import AppKit
import MarkdownUI
import SwiftUI

/// The floating box. Non-activating like Spotlight: typing in it doesn't bring Tarn's main window
/// forward. The window is a fixed, see-through canvas (PanelPlacement) bigger than the box ever
/// gets; clicks on the empty part go to whatever is underneath. So the box inside can spring
/// between its sizes without the window resizing, and its shadow is never cut off.
final class AskPanel: NSPanel {
    var onEscape: (() -> Void)?
    /// Above the shade that darkens the display round what was circled (SelectionMark), which is
    /// itself above the Dock and the menu bar.
    static let front = NSWindow.Level(rawValue: SelectionMark.level.rawValue + 1)

    init() {
        super.init(contentRect: CGRect(origin: .zero, size: PanelPlacement.canvas), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = Self.front
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        // The view draws its own shadow: a window shadow would trail behind the springing box.
        hasShadow = false
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

/// The box for all three jobs (PanelKind), in the stage the controller says (Stage):
/// - two or three options right at the pointer, picked for what was circled or clicked;
/// - one line while Tarn writes into the person's app, and one after ("Typed in Mail", Undo);
/// - a conversation, only when there is an answer to read;
/// - the quick bar.
struct AskPanelView: View {
    @Environment(ScreenAskController.self) private var ctl
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @FocusState private var pillsFocused: Bool
    /// False for a frame each time the box opens, so it springs out from the pointer.
    @State private var shown = false

    var body: some View {
        let stage = ctl.stage
        surface(stage)
            .scaleEffect(shown || reduceMotion ? 1 : 0.84, anchor: unit)
            .opacity(shown ? 1 : 0)
            .blur(radius: shown || reduceMotion ? 0 : 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .padding(PanelPlacement.margin)
            .onAppear { if stage != .pills { focused = true } }
            .onChange(of: ctl.focusRequest) { if ctl.stage != .pills || ctl.fieldOpen { focused = true } }
            .onChange(of: ctl.showCount, initial: true) { appear() }
            // The box gives the keyboard back to your app after it hands text over, so it is often not
            // the key window; inactive glass buttons would then look disabled exactly when they are
            // the next step. It always draws as active.
            .environment(\.controlActiveState, .key)
    }

    /// The glass, around whichever stage is showing. Its size follows the contents, and the
    /// change between stages is one spring.
    private func surface(_ stage: ScreenAskController.Stage) -> some View {
        let small = stage == .pills || stage == .working || stage == .done || stage == .place
        let radius: CGFloat = small ? 20 : 22
        return ZStack(alignment: alignment) {
            switch stage {
            case .permissions: permissions.frame(width: 400).transition(swap)
            case .pills: pills.transition(swap)
            case .working: working.transition(swap)
            case .place: place.transition(swap)
            case .done: done.transition(swap)
            case .box: box.transition(swap)
            }
        }
        .padding(small ? 10 : 14)
        .glassEffect(.regular, in: .rect(cornerRadius: radius))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Glow.water.opacity(0.35), lineWidth: 1))
        .shadow(color: .black.opacity(0.2), radius: 16, y: 7)
        .background(GeometryReader { g in
            Color.clear.onChange(of: g.size, initial: true) { _, s in ctl.contentSize = s }
        })
        .onHover { ctl.hovering = $0 }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.42, bounce: 0.2), value: stage)
        .animation(.smooth(duration: 0.25), value: ctl.notice)
    }

    /// One stage leaves as the next arrives: a soft blur, no slide.
    private var swap: AnyTransition { reduceMotion ? .opacity : AnyTransition(.blurReplace) }

    private var alignment: Alignment {
        switch ctl.anchor {
        case .topLeading: .topLeading
        case .topTrailing: .topTrailing
        case .bottomLeading: .bottomLeading
        case .bottomTrailing: .bottomTrailing
        case .top: .top
        case .center: .center
        }
    }

    private var unit: UnitPoint {
        switch ctl.anchor {
        case .topLeading: .topLeading
        case .topTrailing: .topTrailing
        case .bottomLeading: .bottomLeading
        case .bottomTrailing: .bottomTrailing
        case .top: .top
        case .center: .center
        }
    }

    private func appear() {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { shown = false }
        DispatchQueue.main.async {
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.36, bounce: 0.32)) { shown = true }
        }
    }

    // MARK: Stages

    /// Right at the pointer: the two or three options that fit what was circled or clicked, and
    /// nothing else. Typing (or "Ask something else" behind "…") opens the field under them.
    private var pills: some View {
        let c = ctl.choices
        let make = { (c: ActChoice) in Option(ctl.label(c), c.symbol) { ctl.choose(c) } }
        let ask = Option(ctl.session.kind == .write ? "Say what to write…" : "Ask something else…", "text.cursor") { openField() }
        let showField = ctl.fieldOpen || !ctl.draft.isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            options(c.primary.map(make), more: c.more.map(make) + [ask], stagger: true)
                .disabled(ctl.busy)
            noticeLine.frame(maxWidth: 320, alignment: .leading)
            if showField {
                input(placeholder: ctl.session.kind == .write ? "Say what to write…" : "Ask about it…")
                    .frame(minWidth: 300)
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }
        }
        .fixedSize()
        // The box has the keyboard: a letter opens the field with that letter in it, and Return
        // on its own asks "What is this?" as it always has.
        .focusable(!showField)
        .focusEffectDisabled()
        .focused($pillsFocused)
        .onKeyPress(phases: .down) { press in
            guard !showField else { return .ignored }
            if press.key == .escape { ctl.close(); return .handled }
            if press.key == .return {
                if ctl.session.kind == .ask { ctl.submit() }
                return .handled
            }
            guard press.modifiers.isDisjoint(with: [.command, .control]), let first = press.characters.unicodeScalars.first,
                  !CharacterSet.controlCharacters.contains(first), first.value < 0xF700 else { return .ignored }
            ctl.draft += press.characters
            openField()
            return .handled
        }
        .onAppear { pillsFocused = !showField }
        .onChange(of: ctl.showCount) { pillsFocused = !showField }
        .animation(.spring(duration: 0.3, bounce: 0.15), value: showField)
    }

    private func openField() {
        ctl.fieldOpen = true
        DispatchQueue.main.async { focused = true }
    }

    /// Finished text that Tarn is about to type, waiting for one thing from the person: a click on
    /// the place it goes, or the Accessibility permission. Never a ⌘V.
    private var place: some View {
        let permission = ctl.awaiting == .permission
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: permission ? "keyboard" : "cursorarrow.click.2")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.water)
                    .symbolEffect(.pulse, isActive: !reduceMotion)
                Text(permission ? "Allow Accessibility and Tarn types this for you." : "Click where it should go. Tarn types it there.")
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if permission {
                    Button(AccessibilityAccess.shared.buttonTitle) { ctl.allowTyping() }
                        .buttonStyle(.glass)
                }
                Button { ctl.close() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Close")
            }
            Text(ctl.waitingText)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 330, alignment: .leading)
    }

    /// While Tarn writes text that goes into the person's app: one quiet line, and the words as
    /// they come.
    private var working: some View {
        let text = ctl.session.messages.last.map { DeliveredText.clean($0.visibleText) } ?? ""
        return HStack(alignment: .top, spacing: 10) {
            Mark(size: 17).modifier(Breathing(active: !reduceMotion))
            VStack(alignment: .leading, spacing: 4) {
                Text(ctl.workingLabel)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .modifier(Shimmer(active: !reduceMotion))
                if !text.isEmpty {
                    Text(text)
                        .font(.system(size: 13))
                        .lineLimit(3)
                        .truncationMode(.head)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
            Spacer(minLength: 6)
            Button { ctl.stopAnswer() } label: { Image(systemName: "stop.fill").font(.system(size: 9)) }
                .buttonStyle(SendButtonStyle())
                .help("Stop")
                .accessibilityLabel("Stop writing")
        }
        .frame(width: 320, alignment: .leading)
        .animation(.smooth(duration: 0.2), value: text.isEmpty)
    }

    /// After Tarn typed into the person's app, or copied something: what happened, and the next
    /// steps. It leaves by itself.
    @ViewBuilder private var done: some View {
        if let c = ctl.copied {
            HStack(alignment: .top, spacing: 10) {
                Tick()
                VStack(alignment: .leading, spacing: 3) {
                    Text(c.title).font(.system(size: 13))
                    Text(c.preview)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .frame(width: 300, alignment: .leading)
        } else if let m = ctl.lastDelivered {
            let rewrite = { (a: TextAction) in Option(a.label, a.symbol) { ctl.rewrite(a) } }
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    Tick()
                    Text(typedLine(m)).font(.system(size: 13))
                    Spacer(minLength: 0)
                }
                options([Option("Undo", "arrow.uturn.backward") { ctl.undoTyped() }] + ActMenu.followPrimary.map(rewrite),
                        more: ActMenu.followMore.map(rewrite) + [Option("Copy", "doc.on.doc") { ctl.deliverAgain() }])
                    .disabled(ctl.busy)
            }
            .frame(minWidth: 300, alignment: .leading)
            .fixedSize()
        }
    }

    /// "Typed in Mail" for new text, "Replaced in Mail" when it went over the person's own.
    private func typedLine(_ m: Message) -> String {
        let over = switch ctl.typing[m.id] {
        case .overSelection, .overAll, .overRange: true
        default: false
        }
        let verb = over ? "Replaced" : "Typed"
        return ctl.targetName.map { "\(verb) in \($0)" } ?? verb
    }

    /// A conversation, or the quick bar.
    private var box: some View {
        let talk = !ctl.session.messages.isEmpty
        return VStack(alignment: .leading, spacing: 10) {
            header
            switch ctl.session.kind {
            case .ask: askContent
            case .write: writeContent
            case .quick: quickContent
            }
        }
        .frame(width: ctl.panelWidth)
        .frame(height: talk ? ctl.tallHeight - 28 : nil, alignment: .top)
    }

    /// First run, or permission switched off later: say what's needed and why, in plain words.
    private var permissions: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Text("Hold ⌥⌘ in any app, circle something, and ask Tarn about it. To see the part you circle, macOS asks you to allow Screen Recording once.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            // The same row, wording and Allow button as onboarding and the one-time card.
            ScreenRecordingRow()
            HStack {
                Spacer()
                Button("Done") { ctl.close() }.controlSize(.small)
            }
        }
        .onAppear { ctl.refreshPermissions() }
    }

    // MARK: The three jobs, as conversations

    /// Something circled: thumbnails, the conversation, the options, the field.
    @ViewBuilder private var askContent: some View {
        if !ctl.session.captures.isEmpty { thumbnails }
        if ctl.session.messages.isEmpty {
            Spacer(minLength: 0)
        } else {
            transcript
        }
        noticeLine
        // After something was handed over, its rewrites are the next step; the circle's own
        // options come back with the next question.
        if ctl.lastDelivered != nil {
            delivered
        } else {
            let c = ctl.choices
            options(c.primary, more: c.more)
                .disabled(ctl.busy || ctl.session.captures.isEmpty)
        }
        input(placeholder: ctl.session.messages.isEmpty ? "Ask, or tell Tarn what to do…" : "Ask a follow-up, or tell Tarn what to do…")
        HStack {
            Text("⇧⌥⌘ add another part · ⌥⌘ start over")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            continueButton
        }
    }

    /// A click where the person is writing, when what Tarn wrote is shown rather than typed.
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
            let c = ctl.choices
            options(c.primary, more: c.more)
                .disabled(ctl.busy)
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
        input(placeholder: ctl.onSelection && ctl.useClip ? "Say how to change it, or ask about it…"
              : ctl.useClip ? "Ask anything, or say what to do with the copied text…" : "Ask Tarn anything…", large: true)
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
                    let c = ctl.choices
                    options(c.primary, more: c.more)
                        .disabled(ctl.busy)
                }
                Spacer(minLength: 0)
                // Quiet, not a fourth option: whether the options work on the copied text. Off
                // when the box opens; ticking it brings the options for that text.
                Toggle(isOn: $ctl.useClip) {
                    Text("\(ctl.onSelection ? "Selected text" : "Copied text") · \(ReadText.words(clip)) \(ReadText.words(clip) == 1 ? "word" : "words")")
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

    private func options(_ primary: [ActChoice], more: [ActChoice], stagger: Bool = false) -> some View {
        let make = { (c: ActChoice) in Option(ctl.label(c), c.symbol) { ctl.choose(c) } }
        return options(primary.map(make), more: more.map(make), stagger: stagger)
    }

    /// At most three options, in the app's glass, and the rest behind one small "more" menu: the
    /// box stays quiet, and the field is still the main way in. `stagger`: they arrive one after
    /// another as the box springs out.
    private func options(_ primary: [Option], more: [Option], stagger: Bool = false) -> some View {
        let shown = Array(primary.prefix(3))
        let rest = Array(primary.dropFirst(3)) + more
        let arrive = { (i: Int) -> Animation in
            reduceMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.4, bounce: 0.3).delay(0.05 + Double(i) * 0.045)
        }
        let here = !stagger || self.shown
        return GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(shown.indices, id: \.self) { i in
                    Button(action: shown[i].action) {
                        Label(shown[i].label, systemImage: shown[i].symbol)
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel(shown[i].label)
                    .opacity(here ? 1 : 0)
                    .offset(y: here || reduceMotion ? 0 : 7)
                    .animation(arrive(i), value: here)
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
                    .opacity(here ? 1 : 0)
                    .animation(arrive(shown.count), value: here)
                }
            }
        }
    }

    /// After Tarn wrote something for another app, in a conversation: where it went, and quick
    /// rewrites.
    @ViewBuilder private var delivered: some View {
        if let m = ctl.lastDelivered, let outcome = ctl.deliveries[m.id] {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Label(outcome == .typed ? typedLine(m) : "Copied", systemImage: "checkmark")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    // Once Accessibility is allowed, this would have been typed: offer it here,
                    // where it would have helped.
                    if outcome == .copied, ctl.couldType {
                        Button("Type it for me…") { AccessibilityAccess.shared.allow() }
                            .buttonStyle(.link)
                            .font(.callout)
                            .help("Allow Accessibility and Tarn puts what it writes straight into your app")
                    }
                }
                let rewrite = { (a: TextAction) in Option(a.label, a.symbol) { ctl.rewrite(a) } }
                let third = outcome == .typed ? Option("Undo", "arrow.uturn.backward") { ctl.undoTyped() } : Option("Copy again", "doc.on.doc") { ctl.deliverAgain() }
                options(ActMenu.followPrimary.map(rewrite) + [third], more: ActMenu.followMore.map(rewrite))
                    .disabled(ctl.busy)
            }
        }
    }

    @ViewBuilder private var noticeLine: some View {
        if let note = ctl.notice {
            Text(note).font(.callout).foregroundStyle(Color.warning).fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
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

/// The tick after Tarn finished: it draws itself in.
struct Tick: View {
    @State private var drawn = false

    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 17))
            .foregroundStyle(Color.water)
            .scaleEffect(drawn ? 1 : 0.4)
            .opacity(drawn ? 1 : 0)
            .onAppear { withAnimation(.spring(duration: 0.4, bounce: 0.45)) { drawn = true } }
            .accessibilityHidden(true)
    }
}

/// Tarn's mark, slowly breathing while it works.
struct Breathing: ViewModifier {
    var active = true
    @State private var up = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(active && up ? 1.12 : 0.94)
            .opacity(active && up ? 1 : 0.75)
            .onAppear {
                guard active else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { up = true }
            }
    }
}

/// A soft band of light crossing text while Tarn works on it.
struct Shimmer: ViewModifier {
    var active = true
    @State private var phase: CGFloat = -0.6

    func body(content: Content) -> some View {
        content
            .overlay {
                if active {
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, .white.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.6)
                            .offset(x: g.size.width * phase)
                            .blendMode(.plusLighter)
                    }
                    .mask(content)
                    .allowsHitTesting(false)
                }
            }
            .onAppear {
                guard active else { return }
                withAnimation(.linear(duration: 1.5).repeatForever(autoreverses: false)) { phase = 1.1 }
            }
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
