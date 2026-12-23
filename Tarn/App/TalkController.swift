import AppKit
import Observation
import SwiftUI

/// Hold to talk: hold ⌃⌥ in any app, say what you mean, let go. What was said is written down
/// on this Mac by Apple's speech recogniser (SpeechListener), Tarn's own model takes out the
/// "um"s and false starts and fixes the grammar, and the clean text is typed where the cursor
/// was (TextDelivery). Without Accessibility it is copied instead.
///
/// Watching for ⌃⌥ needs no permission (TalkDetector, fed by ChordMonitor's poll). The
/// microphone is opened only while the keys are held.
@MainActor @Observable
final class TalkController {
    enum Phase: Equatable {
        case idle
        /// The keys are down and the microphone is open.
        case listening
        /// Let go: the model is cleaning what was said.
        case cleaning
        /// Typed into the app with this name (nil: an app without one).
        case typed(String?)
        case copied
        /// Something to tell the person instead (no microphone permission, nothing heard).
        case note(String)
    }

    private(set) var phase: Phase = .idle
    /// What has been heard so far; while cleaning, the clean text as it is written.
    private(set) var words = ""
    /// The last loudness readings (0…1), newest last: the bars in the pill.
    private(set) var levels: [Float] = Array(repeating: 0, count: TalkController.bars)
    /// Bumped each time the pill opens, so it springs in again.
    private(set) var showCount = 0

    static let bars = 9

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var listener: SpeechListener?
    @ObservationIgnored private var panel: TalkPanel?
    @ObservationIgnored private var starting: Task<Bool, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var hide: Task<Void, Never>?
    @ObservationIgnored private var levelAt = Date.distantPast
    /// Tarn itself was in front when the keys went down: the words go into its own text box.
    @ObservationIgnored private var ownTextView = false
    /// Scripted runs: a sound file in place of the microphone, and windows kept behind the person's.
    @ObservationIgnored var soundFile: URL?
    @ObservationIgnored var quietWindows = false
    /// What the last run did (Debug runs log it).
    @ObservationIgnored private(set) var lastRun: Run?

    struct Run {
        var heard: String
        var typed: String
        var cleaned: Bool
        var outcome: TextDelivery.Outcome?
        var listenMs: Int
        var cleanMs: Int
    }

    init(model: AppModel) {
        self.model = model
    }

    func handle(_ event: TalkDetector.Event) {
        switch event {
        case .start: begin()
        case .stop(let held): end(held: held)
        case .cancel: cancel()
        }
    }

    // MARK: Listening

    /// The keys went down: remember where the cursor is, open the microphone, show the pill.
    func begin() {
        guard phase == .idle || !busy else { return }
        guard let model, model.settings.onboarded, model.mayWork(.shortcut) else { return }
        hide?.cancel()
        work?.cancel()
        // Before anything of Tarn's shows: the text goes back to this app, at this cursor.
        TextDelivery.shared.rememberFrontApp()
        ownTextView = NSApp.isActive && soundFile == nil
        let mic = MicrophoneAccess.shared
        mic.refresh()
        if !mic.granted, soundFile == nil {
            askForMicrophone()
            return
        }
        words = ""
        levels = Array(repeating: 0, count: Self.bars)
        phase = .listening
        #if DEBUG
        Watch.note("TALK listening")
        #endif
        show()
        // The model is needed the moment the keys come up: load it while the person talks.
        if model.settings.talkClean { model.prewarm() }
        let listener = SpeechListener()
        listener.onText = { [weak self] text in
            guard let self, self.phase == .listening else { return }
            self.words = text
        }
        listener.onLevel = { [weak self] level in self?.heard(level) }
        self.listener = listener
        let file = soundFile
        starting = Task { [weak self] in
            do {
                if let file {
                    // Scripted: the file plays in the background, as speech would arrive.
                    Task { try? await listener.play(file: file) }
                    return true
                }
                try await listener.start()
                return true
            } catch {
                self?.say((error as? LocalizedError)?.errorDescription ?? "Tarn couldn’t start listening.")
                return false
            }
        }
    }

    private func askForMicrophone() {
        let mic = MicrophoneAccess.shared
        if mic.state == .refused {
            say("The microphone is switched off for Tarn. Turn it on in System Settings → Privacy & Security → Microphone.", seconds: 5)
            return
        }
        Task {
            // macOS's own question; holding the keys again afterwards starts talking.
            let ok = await mic.allow()
            say(ok ? "Ready. Hold ⌃⌥ and talk." : "Tarn needs the microphone to hear you.", seconds: 3)
        }
    }

    /// Loudness arrives far more often than the eye needs: the bars move 24 times a second.
    private func heard(_ level: Float) {
        guard phase == .listening, Date().timeIntervalSince(levelAt) > 1.0 / 24 else { return }
        levelAt = Date()
        levels.removeFirst()
        levels.append(level)
    }

    /// A key was pressed while the keys were held: an ordinary ⌃⌥ shortcut. Drop what was heard.
    func cancel() {
        guard phase == .listening else { return }
        let listener = self.listener
        self.listener = nil
        Task { await listener?.cancel() }
        phase = .idle
        dismiss()
    }

    /// The keys came up: stop listening, clean what was said, type it.
    func end(held: TimeInterval) {
        guard phase == .listening, let listener else { return }
        self.listener = nil
        let started = starting
        let t0 = Date()
        work = Task { [weak self] in
            guard await started?.value ?? false else { return }
            let heard = await listener.finish()
            guard let self, !Task.isCancelled else { return }
            let listenMs = Int(Date().timeIntervalSince(t0) * 1000)
            guard !heard.isEmpty else {
                #if DEBUG
                Watch.note("TALK heard nothing (held \(String(format: "%.1f", held)) s)")
                #endif
                // A stray tap of the keys says nothing; a real hold with no words deserves a word.
                if held >= 1.2 { self.say("Tarn didn’t hear anything.") } else { self.phase = .idle; self.dismiss() }
                return
            }
            self.words = heard
            await self.finish(heard: heard, listenMs: listenMs)
        }
    }

    private func finish(heard: String, listenMs: Int) async {
        guard let model else { return }
        var text = Dictated.tidy(heard)
        var cleaned = false
        let c0 = Date()
        if model.settings.talkClean, model.activeModelId != nil, Dictated.needsCleaning(heard) {
            phase = .cleaning
            var answer = ""
            do {
                let tokens = min(900, ReadText.words(heard) * 2 + 60)
                for try await part in model.oneShot(instruction: Dictated.instruction, text: heard, maxTokens: tokens) {
                    answer = part
                    // The clean text takes the place of what was heard, as it is written.
                    words = DeliveredText.clean(part)
                }
                text = Dictated.cleaned(answer, raw: heard)
                cleaned = text != Dictated.tidy(heard)
            } catch {
                // The model couldn't run (still downloading, out of memory): what was said is
                // typed as it was heard.
                text = Dictated.tidy(heard)
            }
            guard !Task.isCancelled else { return }
            words = text
        }
        let cleanMs = Int(Date().timeIntervalSince(c0) * 1000)
        // Talking into Tarn's own chat box: the words go straight into it.
        if ownTextView, let box = NSApp.keyWindow?.firstResponder as? NSTextView, box.isEditable {
            let before = (box.string as NSString).substring(to: min(box.selectedRange().location, (box.string as NSString).length))
            text = FieldScope.joined(text, after: before)
            box.insertText(text, replacementRange: box.selectedRange())
            lastRun = Run(heard: heard, typed: text, cleaned: cleaned, outcome: .typed, listenMs: listenMs, cleanMs: cleanMs)
            #if DEBUG
            Watch.note("TALK done: heard \(heard.split(separator: " ").count) words, wrote \(text.split(separator: " ").count), cleaned=\(cleaned), \(cleanMs) ms after letting go")
            #endif
            phase = .typed(nil)
            hideSoon(after: 1.1)
            return
        }
        let delivery = TextDelivery.shared
        let field = await delivery.settledField(within: 0.3)
        // A space between what is already there and what was said.
        if let before = field.flatMap({ f -> String? in
            guard let value = f.value, let r = f.selection, r.location <= (value as NSString).length else { return nil }
            return (value as NSString).substring(to: r.location)
        }) {
            text = FieldScope.joined(text, after: before)
        }
        guard TextDelivery.canType else {
            // Tarn types what was said; it can't without the permission. Ask for it (the card with
            // the Allow button), and keep the words on the clipboard so they aren't lost.
            delivery.copy(text)
            lastRun = Run(heard: heard, typed: text, cleaned: cleaned, outcome: .copied, listenMs: listenMs, cleanMs: cleanMs)
            #if DEBUG
            Watch.note("TALK done: heard \(heard.split(separator: " ").count) words, wrote \(text.split(separator: " ").count), cleaned=\(cleaned), \(cleanMs) ms after letting go")
            #endif
            say("Allow Accessibility so Tarn can type what you say.", seconds: 4)
            model.askToAllowTyping()
            return
        }
        let outcome = await delivery.deliver(text, type: true, placement: field?.hasSelection == true ? .overSelection : .atCaret)
        lastRun = Run(heard: heard, typed: text, cleaned: cleaned, outcome: outcome, listenMs: listenMs, cleanMs: cleanMs)
        #if DEBUG
        Watch.note("TALK \(outcome): heard \(heard.split(separator: " ").count) words, typed \(text.split(separator: " ").count), cleaned=\(cleaned), \(cleanMs) ms after letting go")
        #endif
        phase = outcome == .typed ? .typed(delivery.targetName) : .copied
        hideSoon(after: outcome == .typed ? 1.3 : 3.2)
    }

    var busy: Bool { phase == .listening || phase == .cleaning }

    // MARK: The pill

    /// One line for someone in another app, from the rest of Tarn.
    func tell(_ text: String) {
        guard phase == .idle || !busy else { return }
        say(text, seconds: 4)
    }

    private func say(_ text: String, seconds: Double = 2.6) {
        phase = .note(text)
        show()
        hideSoon(after: seconds)
    }

    private func show() {
        let p = panel ?? makePanel()
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        if let v = screen?.visibleFrame {
            p.setFrame(CGRect(x: v.midX - TalkPanel.canvas.width / 2, y: v.minY + 18, width: TalkPanel.canvas.width, height: TalkPanel.canvas.height), display: true)
        }
        p.alphaValue = 1
        if quietWindows {
            p.level = .normal
            p.orderBack(nil)
        } else {
            p.orderFrontRegardless()
        }
        showCount += 1
    }

    private func makePanel() -> TalkPanel {
        let p = TalkPanel()
        let host = NSHostingView(rootView: TalkView().environment(self))
        host.sizingOptions = []
        p.contentView = host
        panel = p
        return p
    }

    private func hideSoon(after seconds: Double) {
        hide?.cancel()
        hide = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, !self.busy else { return }
            self.dismiss()
        }
    }

    private func dismiss() {
        guard let p = panel, p.isVisible else { phase = .idle; return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            p.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                guard !self.busy else { p.alphaValue = 1; return }
                p.orderOut(nil)
                self.phase = .idle
                self.words = ""
            }
        })
    }

    /// The pill's window (Debug runs log its number for a screenshot), and roughly where the
    /// pill is on screen.
    var windowNumber: Int? { panel?.windowNumber }
    var pillFrame: CGRect? { panel.map { CGRect(x: $0.frame.minX + 30, y: $0.frame.minY + 20, width: $0.frame.width - 60, height: 76) } }
}

/// The pill's window: a see-through canvas at the bottom of the screen that never takes the
/// keyboard, so the cursor stays where the person is typing.
final class TalkPanel: NSPanel {
    static let canvas = CGSize(width: 560, height: 170)

    init() {
        super.init(contentRect: CGRect(origin: .zero, size: Self.canvas), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        // Nothing in it to click: clicks go to whatever is underneath.
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
