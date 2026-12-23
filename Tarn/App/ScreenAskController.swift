import AppKit
import SwiftUI
import Vision

/// "Ask about your screen", and acting on it: hold ⌥⌘ anywhere, circle something, then ask the
/// local vision model or pick a one-click action; or click where you're writing and let Tarn
/// write there; or open the quick bar with a shortcut, no picture needed.
///
/// Flow: ChordMonitor fires → the display under the pointer is captured once (ScreenCaptureKit)
/// → OverlayView shows that frozen frame and takes the loop or the click → the crop becomes an
/// image attachment in a ScreenAskSession → AskPanelView floats beside it and streams the answer
/// from Tarn's own engine. Text meant for another app goes back through TextDelivery. The vision
/// add-on is loaded only once a capture starts.
@MainActor @Observable
final class ScreenAskController {
    static let screenRecordingSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!

    var session = ScreenAskSession()
    var draft = ""
    var notice: String?
    var showPermissions = false
    var focusRequest = 0
    var screenRecording = false
    /// The ⌥⌘ listener is running.
    var listening = false
    private(set) var answeringId: String?
    /// Answers handed to another app (by answer id), and whether they were pasted or only copied.
    private(set) var deliveries: [String: TextDelivery.Outcome] = [:]
    /// "Copy text" finished: what went to the clipboard, for the confirmation in the box.
    private(set) var copied: CopyNote?
    /// The quick bar: text on the clipboard when it opened, and whether the actions use it.
    private(set) var clipText: String?
    var useClip = false
    /// Why the quick bar's shortcut isn't working (taken by another app), for Settings.
    private(set) var quickBarProblem: String?
    /// The box is open on text selected in another app ("Tarn: Ask…" in the Services menu):
    /// `clipText` is that text, and what Tarn writes goes over the selection.
    private(set) var onSelection = false

    struct CopyNote: Equatable {
        /// "Copied 84 words", "Copied 6 rows as CSV".
        var title: String
        var words: Int
        var preview: String
        var outcome: TextDelivery.Outcome
    }

    /// What the circled part looks like (a message, a table, another language): it decides the
    /// options the box offers (Sense). nil until the picture has been read.
    private(set) var sense: CircleSense?
    /// At a click: whether the text box already holds writing, and whether some is selected.
    private(set) var writeHasText = true
    private(set) var writeHasSelection = false
    /// Answers that are typed into the person's app when complete, and where they go.
    private(set) var typing: [String: Placement] = [:]
    /// Reading the person's own text before an answer starts (a moment; the options wait).
    private(set) var preparing = false
    /// Which corner of the box stays put while it grows (PanelPlacement).
    private(set) var anchor: PanelAnchor = .topLeading
    /// Bumped each time the box opens, so it springs out again.
    private(set) var showCount = 0
    /// The pointer is over the box: it stays up.
    var hovering = false
    /// The size the box's contents take on screen, reported by the view.
    @ObservationIgnored var contentSize: CGSize = .zero

    /// What the box is showing. It opens as two or three options right at the pointer, shrinks to
    /// one line while Tarn types into the person's app, and grows into a conversation only when
    /// there is an answer to read.
    enum Stage: Equatable { case permissions, pills, working, place, done, box }

    /// What Tarn is waiting for before it can type finished text itself: the Accessibility
    /// permission, or a click from the person on the place the text goes. It never asks for ⌘V.
    enum Awaiting: Equatable { case permission, click }
    private(set) var awaiting: Awaiting?
    /// The text that is waiting (shown in the box meanwhile).
    var waitingText: String { pending?.text ?? "" }
    /// The field under the options: shown once the person starts typing or asks for it.
    var fieldOpen = false

    var stage: Stage {
        if showPermissions { return .permissions }
        if awaiting != nil { return .place }
        if session.kind == .quick { return .box }
        if copied != nil { return .done }
        guard let last = session.messages.last else { return .pills }
        if last.role == .assistant, typing[last.id] != nil {
            if answeringId == last.id { return .working }
            if deliveries[last.id] == .typed { return .done }
        }
        return .box
    }

    /// The options for what was circled or clicked: at most three, and the rest behind "more".
    var choices: (primary: [ActChoice], more: [ActChoice]) {
        switch session.kind {
        // The same every time, Reply first: nobody should have to look for an option.
        case .ask: Sense.circleOptions
        case .write: Sense.writeOptions(hasText: writeHasText, hasSelection: writeHasSelection)
        case .quick:
            // On a selection: the options for the person's own words.
            onSelection ? Sense.writeOptions(hasText: true, hasSelection: true)
                : (ActMenu.quickPrimary.map { .action($0) }, ActMenu.quickMore.map { .action($0) })
        }
    }

    func label(_ c: ActChoice) -> String {
        session.kind == .write && c == .action(.reply) ? "Draft a reply" : c.label
    }

    func choose(_ c: ActChoice) {
        #if DEBUG
        Watch.note("CHOSE \(label(c))")
        #endif
        switch c {
        case .copyText: copyText()
        case .copyCSV: copyCSV()
        case .action(let a): send(.action(a))
        }
    }

    /// The word for what Tarn is doing while it writes ("Fixing…"), from the request's label.
    var workingLabel: String {
        guard let user = session.messages.last(where: { $0.role == .user }) else { return "Writing…" }
        return switch session.label(user) {
        case "Fix": "Fixing…"
        case "Shorter": "Shortening…"
        case "Continue": "Continuing…"
        case "Translate": "Translating…"
        case "Reply", "Draft a reply": "Writing a reply…"
        default: "Writing…"
        }
    }

    /// The app Tarn types into ("Slack"), for the line after it has.
    var targetName: String? { TextDelivery.shared.targetName }
    /// Accessibility would let Tarn type this instead of copying it: the box offers it once.
    var couldType: Bool { (model?.settings.typeForMe ?? false) && !TextDelivery.canType }

    var answering: Bool { answeringId != nil }
    var busy: Bool { answering || preparing }
    var canContinue: Bool { !answering && session.messages.contains { $0.role == .assistant && $0.status == .done } }
    /// The newest answer that went to another app, while it is the last thing in the box.
    var lastDelivered: Message? {
        guard let last = session.messages.last, last.role == .assistant, deliveries[last.id] != nil else { return nil }
        return last
    }

    /// True for an answer that is text for another app (shown plain, as it will be pasted).
    func writes(_ answerId: String) -> Bool { toDeliver.contains(answerId) || deliveries[answerId] != nil }

    struct Timing: Codable {
        var engineMs: Int
        var firstTokenMs: Int?
        var totalMs: Int
        var tokens: Int
        var genMs: Int
        /// Waiting for text recognition on the circled picture, and how much text went along.
        var readMs: Int?
        var readChars: Int?
    }
    /// How long the last answer took (Debug measurements read this).
    @ObservationIgnored private(set) var lastTiming: Timing?

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private let chord = ChordMonitor()
    @ObservationIgnored private let hotKey = GlobalHotKey()
    @ObservationIgnored private var overlay: OverlayPanel?
    @ObservationIgnored private var panel: AskPanel?
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var capturing = false
    /// Takes a stuck overlay down by itself (see OverlayFailsafe).
    @ObservationIgnored private var failsafe: OverlayFailsafe?
    @ObservationIgnored private var failsafeTimer: Timer?
    @ObservationIgnored private var overlayDrawing = false
    /// What closes the overlay without a selection: a key before drawing, ⌥⌘ again, or nobody
    /// touching it (see OverlayExit). Letting go of ⌥⌘ does not.
    @ObservationIgnored private var exit: OverlayExit?
    /// Scripted runs: how long the overlay may sit untouched, in place of 10 seconds.
    @ObservationIgnored var untouchedOverride: TimeInterval?
    /// What was circled stays outlined, and the rest of the display a little darker, while the
    /// box is open on it. It goes the moment a result is ready; after a question it stays, for
    /// the next one.
    @ObservationIgnored let mark = SelectionMark()
    @ObservationIgnored private var exitTimer: Timer?
    /// The overlay was opened by holding ⌥⌘ (not the menu), so letting go of the keys counts.
    @ObservationIgnored private var overlayViaChord = false
    /// Keeps App Nap away while the overlay is up: the let-go check must run at its full rate even
    /// when Tarn has no window in front (measured: napped, it ran twice a second, not 60 times).
    @ObservationIgnored private var overlayActivity: NSObjectProtocol?
    /// How many times the let-go check ran (Debug runs measure its rate).
    @ObservationIgnored var exitTicks = 0
    /// Why the overlay last closed (Debug runs log it).
    @ObservationIgnored private(set) var lastOverlayExit: String?
    /// Text recognition on each picture, by attachment id: the text that goes along with it, its
    /// attachment name, and whether it goes along whatever its length (write here) or only when
    /// it is a meaningful amount (a circled region).
    @ObservationIgnored private var reads: [String: (name: String, always: Bool, task: Task<String, Never>)] = [:]
    /// Circled pictures too big to reach the model readable (ReadText.shrunkPastReading), by
    /// attachment id: the words read from them go along.
    @ObservationIgnored private var shrunk: Set<String> = []
    /// The same words with where each line sits across the picture, by attachment id: in a chat
    /// that tells the person's own messages (right) from the other side's (left).
    @ObservationIgnored private var rowsRead: [String: Task<[ReadText.Row], Never>] = [:]
    /// The Mac user's first name: it tells their own messages apart in a thread ("Sam 2:05 PM").
    /// It goes only to the model on this Mac.
    static let firstName: String? = {
        let first = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        return first.count >= 2 ? first : nil
    }()
    /// Answers whose text goes to another app when they finish.
    @ObservationIgnored private var toDeliver: Set<String> = []
    /// Replies, by answer id: checked for figures nobody gave before they are typed.
    @ObservationIgnored private var checked: Set<String> = []
    /// What the person typed about a reply (a tone, what to say), by answer id.
    @ObservationIgnored private var tolds: [String: String] = [:]
    /// The figures the last reply had made up and was told to take out (Debug runs log them).
    @ObservationIgnored private(set) var madeUp: [String] = []
    /// Answers that replace what Tarn typed last (a rewrite of it): undo first, then type.
    @ObservationIgnored private var retyping: Set<String> = []
    /// For a continuation: the text it follows, to space the two apart.
    @ObservationIgnored private var joins: [String: String] = [:]
    /// The table Apple's document recognition finds in each circled picture, by attachment id.
    @ObservationIgnored private var tables: [String: Task<[[String]]?, Never>] = [:]
    /// Reads what was circled or clicked, then opens the box with the options that fit it.
    @ObservationIgnored private var senseTask: Task<Void, Never>?
    /// Takes the small states of the box away by themselves (after "Typed", after "Copied").
    @ObservationIgnored private var dismissTask: Task<Void, Never>?
    @ObservationIgnored private var clickMonitor: Any?
    /// Where the box's fixed corner is on screen.
    @ObservationIgnored private var corner: CGPoint = .zero
    /// Finished text Tarn has yet to type (see `Awaiting`).
    @ObservationIgnored private var pending: (id: String, text: String, placement: Placement)?
    @ObservationIgnored private var permissionTask: Task<Void, Never>?
    /// The copied text has gone into the quick bar's conversation once; later requests see it there.
    @ObservationIgnored private var clipSent = false
    /// Top edge of the panel, kept while it grows from short to tall.
    @ObservationIgnored private var panelVisible: CGRect = .zero
    /// Reopens the main window after "Continue in chat" if the user had closed it.
    @ObservationIgnored var openWindow: OpenWindowAction?
    /// Debug runs show the panel without taking keyboard focus from whatever the user is doing.
    @ObservationIgnored var takeFocus = true
    /// Debug runs never raise macOS permission prompts.
    @ObservationIgnored var mayPrompt = true
    /// Debug runs keep their windows behind the person's own (screencapture -l still sees them),
    /// so a scripted run never covers what they are doing.
    @ObservationIgnored var quietWindows = false
    /// Scripted demo: where the "hand" is (global AppKit points), used instead of the mouse
    /// pointer to pick the display and start the ripple. nil in normal use.
    @ObservationIgnored var pointerOverride: CGPoint?
    /// Debug runs: modifier keys the scripted "hand" holds, instead of the real keyboard.
    @ObservationIgnored var simulatedMods: ChordDetector.Mods?
    /// Debug fixture runs: the window under a click, in overlay points, instead of asking
    /// CGWindowList about the real screen.
    @ObservationIgnored var windowOverride: CGRect?
    /// Debug dry runs only: a fixture image used instead of a real capture. Never set in the
    /// final demo path; see runScreenDemo.
    @ObservationIgnored var fixtureFrame: ScreenFrame?
    /// Give the model the text read from a circled picture along with the picture. Off: measured
    /// worse (docs/SCREEN_ASK.md): slower in 26 of 28 paired runs and one more wrong answer, because
    /// the model copied the text reader's own misreading. Copy text and write here still read text.
    /// Debug runs can switch it on with -TarnScreenAskReadText YES (or "both" in a batch).
    @ObservationIgnored var readTextFirst = false
    /// The last circled region, global AppKit points (the demo logs it for the camera).
    @ObservationIgnored private(set) var lastSelection: CGRect?

    init(model: AppModel) {
        self.model = model
        chord.onChord = { [weak self] mode in
            // ⌥⌘ again while the paused screen is up, with nothing drawn: it goes away.
            if let self, self.overlay != nil {
                if self.exit?.chordCloses ?? true { self.dismissOverlay(reason: "chord again") }
                return
            }
            // Before Tarn's overlay or box takes the keyboard: results go back to this app.
            TextDelivery.shared.rememberFrontApp()
            Task { await self?.begin(mode, viaChord: true) }
        }
        hotKey.onPress = { [weak self] in self?.openQuickBar() }
        // The darkened screen belongs to the box: if the box has gone by any path, so does it.
        mark.stillWanted = { [weak self] in self?.panel?.isVisible == true }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.quietWindows == false { self?.mark.hide() } }
        }
        // The outline belongs to the app it was drawn over: switching to another app takes it away.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                guard let self, self.mark.isShown, !self.quietWindows, let pid else { return }
                if pid != ProcessInfo.processInfo.processIdentifier, pid != TextDelivery.shared.target?.processIdentifier { self.mark.hide() }
            }
        }
    }

    // MARK: Quick bar

    /// Opens Tarn's small box with no picture, from the global shortcut or the menu bar: ask
    /// anything, or act on the text that was just copied. The shortcut again closes it.
    func openQuickBar() {
        guard model?.mayWork() ?? true else { return }
        mark.hide()
        TextDelivery.shared.rememberFrontApp()
        if overlay != nil { dismissOverlay(reason: "quick bar") }
        if session.kind == .quick, panel?.isVisible == true, !answering {
            close()
            return
        }
        // A question is coming: load the model now if it was let go to give memory back.
        model?.prewarm()
        start(.quick)
        let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
        clipText = clip?.isEmpty == false ? clip : nil
        // What was copied last is offered, not assumed: the box starts as a plain question box,
        // and the person ticks "Copied text" when that is what they mean. (Until 0.4.1 it started
        // ticked, so whatever was on the clipboard went along.)
        useClip = false
        let pointer = pointerOverride ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        showPanel(near: nil, visible: screen?.visibleFrame ?? .zero)
    }

    /// "Tarn: Ask…" in the Services menu (right-click on selected text, in any app): the box opens
    /// at the pointer on that text. Say what to do with it ("friendlier", "fix the grammar") and
    /// Tarn writes it over the selection; ask about it and the answer is in the box.
    func openOnSelection(_ text: String) {
        guard model?.mayWork() ?? true else { return }
        mark.hide()
        TextDelivery.shared.rememberFrontApp()
        if overlay != nil { dismissOverlay(reason: "selection") }
        model?.prewarm()
        start(.quick)
        clipText = text
        useClip = true
        onSelection = true
        let pointer = pointerOverride ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        #if DEBUG
        Watch.note("SELECTION box opened on \(ReadText.words(text)) words, for \(TextDelivery.shared.targetName ?? "?")")
        #endif
        showPanel(near: nil, visible: screen?.visibleFrame ?? .zero, pointer: pointer)
    }

    /// Matches the quick bar's global shortcut to Settings: registered only while it is on.
    func applyQuickBar(on: Bool, shortcut: String) {
        #if DEBUG
        // Scripted runs must not take the person's keys while they keep working.
        if Self.automationRequested(.standard) { hotKey.unregister(); return }
        #endif
        guard on else {
            hotKey.unregister()
            quickBarProblem = nil
            return
        }
        guard let s = QuickBarShortcut.parse(shortcut) else {
            hotKey.unregister()
            quickBarProblem = "Tarn doesn’t recognise the shortcut “\(shortcut)”. Pick one from the list."
            return
        }
        guard hotKey.registered != s else { return }
        let status = hotKey.register(s)
        quickBarProblem = status == noErr ? nil : "\(s.display) is already used by another app. Pick another shortcut."
    }

    // MARK: Listening and permissions

    func refreshPermissions() {
        screenRecording = ScreenCapture.permitted
    }

    /// Matches the ⌥⌘ listener to Settings. Listening needs no permission; only the capture
    /// needs Screen Recording, which is asked for when the setting is turned on or on first use.
    func apply(enabled: Bool) {
        refreshPermissions()
        guard enabled else {
            chord.chordEnabled = false
            listening = false
            pollTimer?.invalidate()
            pollTimer = nil
            close()
            return
        }
        // Scripted runs drive the chord themselves and must not react to the person's keyboard.
        guard mayPrompt else { return }
        chord.chordEnabled = true
        listening = true
        if !screenRecording { pollPermissions() }
    }

    /// Matches the ⌃⌥ listener (hold to talk) to Settings; it shares ⌥⌘'s keyboard poll.
    func applyTalk(enabled: Bool, handler: @escaping (TalkDetector.Event) -> Void) {
        chord.onTalk = handler
        #if DEBUG
        if Self.automationRequested(.standard) || !mayPrompt { chord.talkEnabled = false; return }
        #endif
        chord.talkEnabled = enabled
    }

    /// Debug hooks: hold these modifier keys as a scripted hand would (⌃⌥ to talk, ⌥⌘ to circle).
    func feedKeys(_ mods: ChordDetector.Mods) { chord.feed(mods) }

    /// macOS has no callback for privacy changes; check every two seconds until Screen
    /// Recording is on, so the permission card updates by itself.
    private func pollPermissions() {
        guard pollTimer == nil else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshPermissions()
                if self.screenRecording {
                    self.pollTimer?.invalidate()
                    self.pollTimer = nil
                }
            }
        }
    }

    // MARK: Capture

    /// The chord (or the menu command) fired. `viaChord`: ⌥⌘ is being held, so letting go of it
    /// before drawing cancels.
    func begin(_ mode: CaptureMode, viaChord: Bool = false) async {
        guard !capturing, overlay == nil, model?.mayWork(viaChord ? .shortcut : .tarn) ?? true else { return }
        // The chord's handler has already noted the app in front. Noting it costs nothing now: its
        // text field is read in the background, never before the overlay is up.
        if !viaChord { TextDelivery.shared.rememberFrontApp() }
        refreshPermissions()
        guard screenRecording || fixtureFrame != nil else {
            if mayPrompt {
                ScreenCapture.requestPermission()
                // macOS shows its dialog only once; remember, so the Allow buttons open Settings next time.
                ScreenRecordingAccess.shared.noteAsked()
            }
            showPermissions = true
            showPanel(near: nil, visible: ScreenCapture.screenUnderPointer()?.visibleFrame ?? .zero)
            return
        }
        let pointer = pointerOverride ?? NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? ScreenCapture.screenUnderPointer() else { return }
        capturing = true
        defer { capturing = false }
        prewarm()
        do {
            let frame: ScreenFrame
            if let fixtureFrame { frame = fixtureFrame } else {
                frame = try await ScreenCapture.capture(screen, excludingWindowNumbers: [panel?.windowNumber, mark.windowNumber].compactMap { $0 })
            }
            if mode == .fresh { mark.hide() }
            showOverlay(frame, mode: mode, pointer: pointer, viaChord: viaChord)
        } catch {
            notice = "Tarn couldn’t capture the screen. \(error.localizedDescription)"
            showPanel(near: nil, visible: screen.visibleFrame)
        }
    }

    func showOverlay(_ frame: ScreenFrame, mode: CaptureMode, pointer: CGPoint, viaChord: Bool = false) {
        // It opens even if ⌥⌘ came up while the screen was being captured, and stays after the
        // keys are let go (OverlayExit).
        var watch = OverlayExit(start: pointer, shownAt: ProcessInfo.processInfo.systemUptime)
        if let untouchedOverride { watch.untouchedAfter = untouchedOverride }
        watch.pointer(currentPointer(start: pointer))
        exit = watch
        overlayViaChord = viaChord
        #if DEBUG
        Watch.note("OVERLAY opened (keys held now: \(heldMods().isSuperset(of: [.option, .command])))")
        #endif
        let window = OverlayPanel(frame: frame.screenFrame)
        let local = CGPoint(x: pointer.x - frame.screenFrame.minX, y: frame.screenFrame.maxY - pointer.y)
        let view = OverlayView(image: frame.image, pixelsPerPoint: frame.pixelsPerPoint, origin: local, mode: mode,
                               onSelect: { [weak self] rect in self?.selected(rect, in: frame, mode: mode) },
                               onCancel: { [weak self] in self?.dismissOverlay(reason: "cancel") },
                               onDrawing: { [weak self] drawing in
                                   self?.overlayDrawing = drawing
                                   if drawing { self?.exit?.pressed() } else { self?.exit?.strokeDiscarded() }
                               },
                               onClick: { [weak self] point in self?.clicked(point, in: frame) })
        let host = OverlayHostingView(rootView: view)
        host.sizingOptions = []
        window.contentView = host
        window.setFrame(frame.screenFrame, display: false)
        window.onEscape = { [weak self] in self?.dismissOverlay(reason: "esc") }
        window.onKey = { [weak self] in self?.overlayKey() }
        // Scripted runs: clicks pass through to whatever the person at the Mac is doing.
        window.ignoresMouseEvents = !takeFocus
        if quietWindows {
            window.level = .normal
            window.orderBack(nil)
        } else {
            window.orderFrontRegardless()
            if takeFocus { window.makeKey() }
        }
        overlay = window
        if overlayActivity == nil {
            overlayActivity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Screen overlay is open")
        }
        armFailsafe()
        armExitWatch()
    }

    /// The keys held now: the real keyboard, or the scripted hand's in Debug runs.
    private func heldMods() -> ChordDetector.Mods {
        simulatedMods ?? chord.fedMods ?? ChordMonitor.mods(NSEvent.modifierFlags)
    }

    /// The pointer now. Scripted runs without focus leave the real mouse to the person at the Mac.
    private func currentPointer(start: CGPoint) -> CGPoint {
        pointerOverride ?? (takeFocus ? NSEvent.mouseLocation : start)
    }

    /// Checks the keys and the pointer while the overlay is up: a key pressed before drawing
    /// closes it, and so does nobody touching the pointer for 10 seconds (OverlayExit). Letting
    /// go of ⌥⌘ does not. Polled, like ChordMonitor, because watching keys any other way needs
    /// a permission.
    private func armExitWatch() {
        exitTimer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, var e = self.exit, self.overlay != nil else { return }
                self.exitTicks += 1
                e.pointer(self.currentPointer(start: e.start))
                self.exit = e
                if e.abandoned(at: ProcessInfo.processInfo.systemUptime) {
                    self.dismissOverlay(reason: "untouched")
                    return
                }
                // A key pressed anywhere (the overlay may not have the keyboard). Scripted runs
                // ignore the person's typing.
                guard self.takeFocus, self.simulatedMods == nil else { return }
                let ago = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
                if e.cancels(keyAt: ProcessInfo.processInfo.systemUptime - ago) { self.dismissOverlay(reason: "key") }
            }
        }
        t.tolerance = 0.004
        RunLoop.main.add(t, forMode: .common)
        exitTimer = t
    }

    /// A key reached the overlay window (Esc is handled before this).
    private func overlayKey() {
        if exit?.cancels(keyAt: ProcessInfo.processInfo.systemUptime) ?? true { dismissOverlay(reason: "key") }
    }

    /// Checks once a second whether the overlay has outstayed OverlayFailsafe's limits.
    private func armFailsafe() {
        failsafeTimer?.invalidate()
        overlayDrawing = false
        failsafe = OverlayFailsafe(shownAt: ProcessInfo.processInfo.systemUptime)
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let f = self.failsafe else { return }
                if f.shouldDismiss(at: ProcessInfo.processInfo.systemUptime, drawing: self.overlayDrawing) { self.dismissOverlay(reason: "timeout") }
            }
        }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        failsafeTimer = t
    }

    private func dismissOverlay(reason: String = "done") {
        failsafeTimer?.invalidate()
        failsafeTimer = nil
        failsafe = nil
        exitTimer?.invalidate()
        exitTimer = nil
        exit = nil
        if let a = overlayActivity { ProcessInfo.processInfo.endActivity(a) }
        overlayActivity = nil
        guard let w = overlay else { return }
        overlay = nil
        // While it fades, clicks go to the app underneath (Tarn may click a text box for the person).
        w.ignoresMouseEvents = true
        lastOverlayExit = reason
        #if DEBUG
        Watch.note("OVERLAY closed: \(reason)")
        #endif
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            w.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { w.orderOut(nil) }
        })
        if let panel, panel.isVisible, takeFocus { panel.makeKey() }
    }

    /// Starts a new conversation of `kind` in the box, forgetting the last one.
    private func start(_ kind: PanelKind) {
        stopAnswer()
        session = ScreenAskSession(kind: kind)
        draft = ""
        notice = nil
        showPermissions = false
        copied = nil
        deliveries = [:]
        toDeliver = []
        checked = []
        tolds = [:]
        retyping = []
        joins = [:]
        typing = [:]
        tables = [:]
        sense = nil
        preparing = false
        awaiting = nil
        pending = nil
        fieldOpen = false
        permissionTask?.cancel()
        writeHasText = true
        writeHasSelection = false
        senseTask?.cancel()
        dismissTask?.cancel()
        reads = [:]
        shrunk = []
        rowsRead = [:]
        clipText = nil
        useClip = false
        clipSent = false
        onSelection = false
    }

    /// The user finished a loop: keep that part of the frozen frame, read it, and open the box at
    /// the pointer with the options that fit what was circled.
    func selected(_ rect: CGRect, in frame: ScreenFrame, mode: CaptureMode) {
        let pointer = currentPointer(start: CGPoint(x: frame.screenFrame.minX + rect.maxX, y: frame.screenFrame.maxY - rect.maxY))
        var read: Task<String, Never>?
        var rows: Task<[[String]]?, Never>?
        do {
            let capture = try frame.crop(rect, name: "Screen capture")
            if mode == .fresh || session.isEmpty || session.kind != .ask { start(.ask) }
            session.add(capture, mode: mode)
            // Read the text now, while the person reads the box: Copy text and Copy CSV use it,
            // and so does telling whether this is a message to answer.
            if let full = frame.cropImage(rect) {
                let lines = Task { await TextRecognition.rows(full) }
                let r = Task { await lines.value.map(\.text).joined(separator: "\n") }
                let t = Task { await Sensing.table(in: full) }
                rowsRead[capture.id] = lines
                reads[capture.id] = ("Text read from the picture", false, r)
                if ReadText.shrunkPastReading(pixels: CGSize(width: full.width, height: full.height)) { shrunk.insert(capture.id) }
                tables[capture.id] = t
                read = r
                rows = t
            }
            notice = nil
            copied = nil
            showPermissions = false
        } catch {
            notice = error.localizedDescription
        }
        dismissOverlay(reason: "circle")
        let selection = ScreenGeometry.toGlobal(rect, screenFrame: frame.screenFrame)
        lastSelection = selection
        // The screen is live again, and what was circled stays marked while the box is open.
        mark.show(selection, quiet: quietWindows)
        let app = TextDelivery.shared.target
        // The box opens at once, with the same options every time: it waits for nothing. (Until
        // 0.4.1 it waited for the picture to be read, to rank the options by what was circled;
        // that made it late, and the options moved about.)
        showPanel(near: selection, visible: frame.visibleFrame, pointer: pointer)
        #if DEBUG
        Watch.note("BOX opened: \(choices.primary.map(label).joined(separator: " | "))")
        #endif
        // What was circled is still worked out behind the box: a message to the person makes a
        // tone typed there ("friendly") mean a reply in it.
        // The app says at once whether this is a place for messages (Mail, Slack, a Gmail tab);
        // the words follow when they have been read, which took 13.6 s for a 476-word circle on
        // a busy Mac (hands-on, 4 December 2026).
        if session.kind == .ask { sense = Sensing.circle(text: "", rows: nil, app: app) }
        senseTask?.cancel()
        senseTask = Task { [weak self] in
            let t0 = Date()
            let text = await read?.value ?? ""
            guard let self, !Task.isCancelled, self.session.kind == .ask else { return }
            // First from the words alone; the search for a table can take seconds longer.
            self.sense = Sensing.circle(text: text, rows: nil, app: app)
            self.senseMs = Int(Date().timeIntervalSince(t0) * 1000)
            let grid = await rows?.value ?? nil
            guard !Task.isCancelled, self.session.kind == .ask else { return }
            self.sense = Sensing.circle(text: text, rows: grid, app: app)
            #if DEBUG
            if let s = self.sense { Watch.note("SENSE after \(self.senseMs) ms: words=\(s.words) message=\(s.message) post=\(s.post) table=\(s.table) foreign=\(s.foreign ?? "-")") }
            #endif
        }
    }

    /// The longest "write here" waits for the words near a click before its box opens (seconds).
    static let senseWait = 0.4
    /// How long reading the last circled picture took (Debug runs log it). The box does not wait for it.
    @ObservationIgnored private(set) var senseMs = 0

    /// A click without a drag: "I'm writing here". Reads the window under the click and opens the
    /// write options at that spot. With Accessibility, a click in a text box that didn't have the
    /// keyboard is passed on to the app, so the cursor is where the person clicked.
    func clicked(_ point: CGPoint, in frame: ScreenFrame) {
        dismissOverlay(reason: "click")
        mark.hide()
        let mainHeight = NSScreen.screens.first?.frame.height ?? frame.screenFrame.height
        let quartz = WriteGeometry.localToQuartz(point, screenFrame: frame.screenFrame, mainHeight: mainHeight)
        let window: CGRect?
        if let windowOverride {
            window = windowOverride
        } else {
            // CGWindowList speaks Quartz coordinates: top-left origin at the main display.
            window = WriteGeometry.window(at: quartz, in: WriteReader.windows(), ownPid: ProcessInfo.processInfo.processIdentifier)
                .map { WriteGeometry.quartzToLocal($0, screenFrame: frame.screenFrame, mainHeight: mainHeight) }
        }
        start(.write)
        var near: Task<(near: String, all: String), Never>?
        do {
            let capture = try WriteReader.capture(click: point, window: window, frame: frame)
            session.add(capture.image, mode: .fresh, kind: .write)
            let t = Task { await WriteReader.text(capture.crop, nearY: capture.clickPx.y, band: WriteHere.nearBand * capture.pixelsPerPoint) }
            reads[capture.image.id] = ("Text in the window", true, Task { let r = await t.value; return WriteHere.context(near: r.near, all: r.all) })
            near = t
            lastWriteRegion = capture.region
            lastWriteFoundWindow = capture.foundWindow
        } catch {
            notice = error.localizedDescription
        }
        let spot = ScreenGeometry.toGlobal(CGRect(x: point.x, y: point.y, width: 1, height: 1), screenFrame: frame.screenFrame)
        lastSelection = spot
        let pointer = CGPoint(x: spot.midX, y: spot.midY)
        let types = model?.typesForYou ?? false
        senseTask?.cancel()
        senseTask = Task { [weak self] in
            let began = Date()
            let delivery = TextDelivery.shared
            // What the app says about its text box, if it answers in time: every question to it
            // is asked off the main thread and has a limit, so the box always opens.
            var field = types ? await delivery.settledField(within: 0.3) : nil
            if types, let pid = delivery.target?.processIdentifier, self?.clicksForPerson ?? false,
               !(field?.frame?.contains(quartz) ?? false),
               await AX.background(within: 0.35, { FocusedField.takesText(at: quartz, pid: pid) }) == true {
                // The text box clicked wasn't the one with the keyboard: click it for the person.
                Keys.click(at: quartz)
                try? await Task.sleep(for: .milliseconds(180))
                await delivery.refreshField(within: 0.4)
                field = delivery.field
            }
            guard let self, !Task.isCancelled else { return }
            if let f = field ?? delivery.field, f.value != nil {
                self.writeHasText = f.hasText
                self.writeHasSelection = f.hasSelection
            } else {
                // The app doesn't say what is in its text box: go by the words read near the click
                // (they have been being read since the click).
                let t0 = began
                var words: String?
                let reading = Task { @MainActor in words = await near?.value.near ?? "" }
                while words == nil, Date().timeIntervalSince(t0) < Self.senseWait, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(12)) }
                _ = reading
                self.writeHasText = !(words ?? "x").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                self.writeHasSelection = delivery.field?.hasSelection ?? false
            }
            guard !Task.isCancelled else { return }
            self.showPanel(near: spot, visible: frame.visibleFrame, pointer: pointer)
        }
    }

    /// Tarn may click into a text box for the person (not in scripted runs that leave the real
    /// mouse alone).
    @ObservationIgnored var clicksForPerson = true

    /// The region "write here" read last, in overlay points, and whether it was a real window
    /// (Debug runs log both).
    @ObservationIgnored private(set) var lastWriteRegion: CGRect?
    @ObservationIgnored private(set) var lastWriteFoundWindow = false

    /// Starts loading the vision add-on while the user draws, so the answer doesn't wait for it.
    private func prewarm() {
        guard let model, let id = model.activeModelId, !model.anyAnswering,
              model.installed.first(where: { $0.id == id })?.visionFileName != nil else { return }
        if model.engine.currentConfig?.visionPath != nil, case .ready = model.engineState { return }
        Task { try? await model.ensureEngine(needVision: true) }
    }

    // MARK: Panel

    var panelWidth: CGFloat {
        switch session.kind {
        case .ask, .write: 400
        case .quick: 540
        }
    }

    var tallHeight: CGFloat {
        let most: CGFloat = switch session.kind {
        case .ask: 500
        case .write, .quick: 460
        }
        return min(most, tallLimit ?? most)
    }

    /// How tall a conversation may grow where the box opened: less than usual when it sits under
    /// or over a circled region with little room, or inside a big one (PanelPlacement.forCircle).
    private(set) var tallLimit: CGFloat?

    /// Opens the box. With something circled it springs out beside that, on the side nearest
    /// `pointer` (where the hand already is), never on the outline, or inside it when a big part
    /// of the screen was circled; at a click it opens right at
    /// the pointer and grows away from it; the quick bar sits like Spotlight; a notice with
    /// nothing to point at sits in the middle.
    func showPanel(near selection: CGRect?, visible: CGRect, pointer: CGPoint? = nil) {
        let p = panel ?? makePanel()
        panelVisible = visible
        tallLimit = nil
        let tall = CGSize(width: panelWidth, height: tallHeight)
        if session.kind == .quick && !showPermissions && !onSelection {
            // Like Spotlight: centred, in the upper third of the screen the pointer is on.
            anchor = .top
            corner = CGPoint(x: visible.midX, y: visible.maxY - visible.height * 0.2)
        } else if let selection, let out = PanelPlacement.forCircle(pointer: pointer ?? CGPoint(x: selection.maxX, y: selection.minY),
                                                                    selection: selection, tall: tall, visible: visible) {
            // Something was circled: the box sits beside it, clear of the outline that stays
            // round it; or inside it, when a big part of the screen was circled.
            anchor = out.anchor
            corner = out.corner
            tallLimit = out.height
        } else if let at = pointer ?? selection.map({ CGPoint(x: $0.maxX, y: $0.minY) }) {
            anchor = PanelPlacement.anchor(pointer: at, selection: selection, tall: tall, visible: visible)
            corner = PanelPlacement.corner(pointer: at, anchor: anchor, tall: tall, visible: visible)
        } else {
            anchor = .center
            corner = CGPoint(x: visible.midX, y: visible.midY)
        }
        p.setFrame(PanelPlacement.window(corner: corner, anchor: anchor), display: true)
        p.alphaValue = 1
        if quietWindows {
            p.level = .normal
            p.orderBack(nil)
        } else {
            p.level = AskPanel.front
            p.orderFrontRegardless()
            if takeFocus { p.makeKey() }
        }
        dismissTask?.cancel()
        showCount += 1
        focusRequest += 1
        watchOutsideClicks()
    }

    /// Where the box itself is on screen (its window is a bigger, see-through canvas).
    var boxFrame: CGRect? {
        guard panel?.isVisible == true, contentSize.width > 0 else { return nil }
        return PanelPlacement.box(corner: corner, anchor: anchor, size: contentSize)
    }

    /// The box sizes itself (the view springs between its states inside a fixed window).
    private func resizePanel() {}

    private func makePanel() -> AskPanel {
        let p = AskPanel()
        let host = NSHostingView(rootView: AskPanelView().environment(self))
        host.sizingOptions = []
        p.contentView = host
        p.onEscape = { [weak self] in self?.close() }
        panel = p
        return p
    }

    /// The small states of the box go away like a menu when the person clicks anywhere else; a
    /// conversation stays until it is closed.
    private func watchOutsideClicks() {
        guard clickMonitor == nil, !quietWindows else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.panel?.isVisible == true else { return }
                // "Click where it should go": this click is the answer.
                if self.awaiting == .click { self.typeAtClick(); return }
                // A click on what was circled (to scroll it, to select in it) keeps the box and
                // the outline; a click anywhere else is the person moving on.
                if self.mark.isShown, self.mark.contains(NSEvent.mouseLocation) { return }
                guard !self.busy, self.awaiting == nil else { return }
                if self.stage == .pills || self.stage == .done { self.close() } else if self.mark.isShown {
                    self.mark.hide()
                    #if DEBUG
                    Watch.note("MARK gone (a click somewhere else)")
                    #endif
                }
            }
        }
    }

    /// After "Typed" or "Copied" there is nothing left to do in the box: it leaves by itself,
    /// unless the pointer is on it.
    private func dismissSoon(after seconds: Double) {
        dismissTask?.cancel()
        guard !holdOpen else { return }
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            while let self, !Task.isCancelled, self.hovering { try? await Task.sleep(for: .milliseconds(400)) }
            guard let self, !Task.isCancelled, self.stage == .done, !self.busy else { return }
            self.fadeOut()
        }
    }

    /// Debug runs keep the result on screen for a screenshot.
    @ObservationIgnored var holdOpen = false

    private func fadeOut() {
        guard let p = panel, p.isVisible else { return close() }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            p.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { self.close() }
        })
    }

    /// The box lets go of the keyboard, so keys Tarn presses (and the person's ⌘V) land in their
    /// app and not in Tarn's field.
    private func releaseKeyboard() {
        if let p = panel, p.isKeyWindow {
            p.orderOut(nil)
            if quietWindows { p.orderBack(nil) } else { p.orderFrontRegardless() }
        }
    }

    func close() {
        stopAnswer()
        permissionTask?.cancel()
        mark.hide()
        dismissOverlay(reason: "close")
        panel?.orderOut(nil)
        panel?.alphaValue = 1
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        hovering = false
        start(.ask)
    }

    // MARK: Asking and acting

    /// Return in the field: ask (or, for a request like "write a reply", write) with what was typed.
    func submit() {
        send(.typed(draft))
    }

    /// One request from the box. Questions are answered in the box; text for another app is
    /// written, then typed there (or copied) with TextDelivery when it is complete.
    func send(_ request: ActRequest) {
        guard !busy, let model else { return }
        guard model.activeModelId != nil else {
            notice = "Tarn is still setting up its AI. This works once the download finishes."
            return
        }
        let kind = session.kind
        // At a click, rewriting or continuing the person's own words works from the exact text in
        // the box, not from a picture of it, and the result goes straight over it.
        if kind == .write, let a = request.action, a.rewritesOwnText || a == .continueWriting, model.typesForYou {
            fieldOpen = false
            Task { await self.sendOnOwnText(a) }
            return
        }
        // What was circled is a message to the person: a tone alone then means a reply in it.
        let toMessage = kind == .ask && (sense?.message ?? false)
        // What is typed is sorted by plain rules (ActIntent): a question is answered in the box,
        // new text is typed into the person's app, a change to what is there is shown and copied,
        // and "copy" is the Copy text button.
        var route: ActIntent.Route?
        if case .typed(let t) = request, kind != .write {
            route = ActIntent.route(t, message: toMessage)
            #if DEBUG
            Watch.note("TYPED “\(t.prefix(60))” -> \(route.map { "\($0)" } ?? "?")\(toMessage ? " (a message)" : "")")
            #endif
            if kind == .ask, route == .copyAll || route == .copyTable {
                draft = ""
                fieldOpen = false
                if route == .copyAll { copyText() } else { copyCSV() }
                return
            }
        }
        // The quick bar opens with whatever was copied last. A one-click option works on it; so
        // does something typed that is about it ("fix this", "shorter"). Anything else typed
        // stands by itself, and the copied text is left out of it. Text selected on purpose
        // (Tarn: Ask…) always goes along.
        // "Copied text" starts unticked. Typing something that can only be about text ("fix this",
        // "shorter", "in Hindi") is asking for it: it ticks itself, so the request has something
        // to work on. With nothing copied at all, Tarn says so instead of writing something.
        if kind == .quick, !onSelection, !useClip, case .typed(let t) = request, ActIntent.refersToText(t) {
            if clipText != nil {
                useClip = true
            } else if ActIntent.asksForText(t) {
                notice = "There is no text to work on yet. Copy some first, or type it here."
                return
            }
        }
        let onClip: Bool = {
            guard kind == .quick, useClip, clipText != nil else { return false }
            if onSelection { return true }
            if case .typed(let t) = request { return ActIntent.refersToText(t) }
            return true
        }()
        // A one-time code, a bank alert, a newsletter: no one reads an answer to those.
        if kind == .ask, sense?.automated == true, request.action == .reply || route == .write {
            notice = "That looks like an automated message, so there is no one to reply to. Summarize or Copy text still work."
            draft = ""
            return
        }
        let deliver = request.producesText(in: kind, message: toMessage)
        var typed = ""
        var instruction: String?
        var context: [Attachment] = []
        // The text to change is inside the request itself (TextAction.rewrite), not attached to it.
        var inline = false
        switch (kind, request) {
        case (.write, _):
            if case .typed(let t) = request, t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
            instruction = WriteHere.instruction(request)
            // The exact words in the box, when the app says: the picture's text may be misread.
            if let own = TextDelivery.shared.field?.value, !own.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let body = String(own.suffix(4000))
                context.append(Attachment(id: newId(), name: "What they have written at the ring so far (exact)", kind: .text, size: Int64(body.utf8.count), text: body))
            }
        case (_, .action(let a)):
            // A change to text that is handed over (copied, selected): the text first, then the task.
            if kind == .quick, onClip, a.rewritesOwnText, let clip = clipText {
                instruction = TextAction.rewrite(a, of: ReadText.forModel(clip))
                inline = true
            } else if a == .reply, kind == .ask {
                // Worded for where it was written: a chat, a work chat, an email, a public post.
                instruction = TextAction.reply(channel: sense?.channel ?? .unknown, name: Self.firstName)
            } else {
                instruction = a.instruction()
            }
        case (_, .typed(let t)):
            typed = t
            let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
            // The quick bar has no picture: an empty field asks nothing.
            if kind == .quick, trimmed.isEmpty { return }
            if deliver {
                if kind == .quick, onClip, let clip = clipText, ActIntent.read(trimmed).bare {
                    // Only a manner ("friendlier", "like a pirate") for the text that is handed over.
                    instruction = TextAction.rewrite(as: trimmed, of: ReadText.forModel(clip))
                    inline = true
                } else {
                    // In the quick bar with nothing to work on, the request goes as it was typed.
                    instruction = (kind == .quick && !onClip ? nil : ActIntent.instruction(trimmed, message: toMessage, ownText: onClip, post: kind == .ask && (sense?.post ?? false),
                                                                                           channel: sense?.channel ?? .unknown, name: Self.firstName))
                        ?? TextAction.custom(trimmed, producesText: true)
                }
            }
        }
        // The copied text goes with the first request, and with every action on it (a second "Fix"
        // must work on the copied text, not on whatever was said last).
        if inline { clipSent = true }
        if onClip, !inline, let clip = clipText, !clipSent || request.action != nil {
            context.append(Attachment(id: newId(), name: onSelection ? "Their selected text" : "Copied text", kind: .text, size: Int64(clip.utf8.count), text: ReadText.forModel(clip)))
        }
        let label = kind == .write ? (request.action.map(ActMenu.writeLabel) ?? request.label) : request.label
        // Text written to be sent (a reply, anything asked for at a click or in the quick bar) is
        // typed into the person's app by Tarn itself, always: see `place`. A translation or a
        // table of what was circled is for reading, so it is shown and copied.
        let field = TextDelivery.shared.field
        let type: Bool = deliver && model.settings.typeForMe && {
            switch kind {
            case .write, .quick: true
            // Typed in place: a reply, and new text asked for in words. Anything made from
            // what was circled (a translation, a part of it) is shown and copied.
            case .ask: request.action == .reply || route == .write
            }
        }()
        let placement: Placement = (field?.hasSelection == true || onSelection) && kind != .ask ? .overSelection : .atCaret
        fieldOpen = false
        // A reply to something circled (the button, or a tone or what to say typed for it).
        let isReply = kind == .ask && (request.action == .reply || route == .write)
        ask(typed: typed, instruction: instruction, label: label, context: context, deliver: deliver, placement: type ? placement : nil, isReply: isReply)
    }

    /// Fix, Shorter, Continue and the like at a click: reads the person's own text (from the app,
    /// or through the clipboard when the app doesn't say), and asks for the rewrite of exactly that.
    private func sendOnOwnText(_ a: TextAction) async {
        preparing = true
        defer { preparing = false }
        let delivery = TextDelivery.shared
        var scope: FieldScope?
        if let f = delivery.field, f.value != nil {
            scope = a == .continueWriting ? FieldScope.before(value: f.value, selection: f.selection)
                : FieldScope.rewrite(value: f.value, selection: f.selection, selectedText: f.selectedText)
            if scope == nil {
                notice = f.hasText ? "That’s a lot of text. Select the part you want changed, then try again." : "There’s nothing written there yet."
                return
            }
        } else {
            releaseKeyboard()
            guard let probed = await delivery.probe() else {
                notice = "Tarn couldn’t read the text there. Select what you want changed, then try again."
                return
            }
            scope = a == .continueWriting ? FieldScope(text: String(probed.text.suffix(4000)), placement: .afterSelection) : probed
        }
        guard let scope else { return }
        let body = scope.text
        // A rewrite carries the text inside the request (TextAction.rewrite); a continuation reads it attached.
        let continues = a == .continueWriting
        let context = continues ? [Attachment(id: newId(), name: "Their text", kind: .text, size: Int64(body.utf8.count), text: body)] : []
        ask(typed: "", instruction: continues ? a.instruction() : TextAction.rewrite(a, of: body), label: a.label, context: context, deliver: true, placement: scope.placement,
            withCaptures: false, join: a == .continueWriting ? body : nil)
    }

    /// After Tarn wrote something: rewrite it (Shorter, Longer, More formal, Friendlier) and hand
    /// it over again; what was typed is replaced by the new version.
    func rewrite(_ a: TextAction) {
        guard !busy, let last = lastDelivered else { return }
        let typed = deliveries[last.id] == .typed
        ask(typed: "", instruction: "Rewrite the text you just wrote. " + a.instruction(), label: a.label, context: [], deliver: true,
            placement: typed ? typing[last.id] ?? .atCaret : nil, withCaptures: false, retype: typed)
    }

    /// Copy again: puts the newest written text on the clipboard once more.
    func deliverAgain() {
        guard let m = lastDelivered else { return }
        Task {
            let outcome = await hand(DeliveredText.clean(m.visibleText))
            if deliveries[m.id] != .typed { deliveries[m.id] = outcome }
        }
    }

    /// Takes back what Tarn typed, with the app's own undo, and closes.
    func undoTyped() {
        guard !busy, let m = lastDelivered, deliveries[m.id] == .typed else { return }
        Task {
            releaseKeyboard()
            await TextDelivery.shared.undo()
            close()
        }
    }

    /// `placement`: where the answer is typed in the person's app (nil: copied instead).
    private func ask(typed: String, instruction: String?, label: String, context: [Attachment], deliver: Bool,
                     placement: Placement? = nil, withCaptures: Bool = true, join: String? = nil, retype: Bool = false, isReply: Bool = false) {
        guard let user = session.submit(typed, instruction: instruction, label: label, context: context, withCaptures: withCaptures) else { return }
        if !context.isEmpty, session.kind == .quick { clipSent = true }
        draft = ""
        notice = nil
        copied = nil
        dismissTask?.cancel()
        let answer = Message(id: newId(), role: .assistant, createdAt: Date(), status: .streaming)
        session.appendAnswer(answer)
        if deliver {
            toDeliver.insert(answer.id)
            if let placement { typing[answer.id] = placement }
            if let join { joins[answer.id] = join }
            if retype { retyping.insert(answer.id) }
            if isReply {
                checked.insert(answer.id)
                if !typed.isEmpty { tolds[answer.id] = typed }
            }
        }
        answeringId = answer.id
        runTask = Task { await self.answer(answer.id, question: user.id) }
    }

    /// Copy text: the words in the circled picture go to the clipboard, read on this Mac by Apple's
    /// text recognition. No AI involved, so it is instant and exact where the picture is clear.
    func copyText() {
        guard !busy, let capture = session.captures.last, let read = reads[capture.id] else { return }
        Task {
            let text = await read.task.value
            guard !text.isEmpty else {
                notice = "Tarn didn’t find any text in that part of the screen."
                return
            }
            await unmark()
            let outcome = await hand(text)
            let words = ReadText.words(text)
            copied = CopyNote(title: "Copied \(words) \(words == 1 ? "word" : "words")", words: words, preview: ReadText.preview(text, lines: 2, width: 46), outcome: outcome)
            notice = nil
            dismissSoon(after: 2.6)
        }
    }

    /// Copy CSV: the circled table as comma-separated values. When Apple's document recognition
    /// finds the rows and columns it is instant and exact, with no AI; otherwise (a receipt, a
    /// list of prices) the model reads the picture.
    func copyCSV() {
        guard !busy, let capture = session.captures.last else { return }
        preparing = true
        Task {
            let rows = await tables[capture.id]?.value ?? nil
            preparing = false
            if let rows, rows.count >= 2 {
                let csv = CSV.encode(rows)
                await unmark()
                let outcome = await hand(csv)
                let columns = rows.map(\.count).max() ?? 0
                copied = CopyNote(title: "Copied \(rows.count) rows × \(columns) columns as CSV", words: ReadText.words(csv),
                                  preview: ReadText.preview(csv, lines: 2, width: 46), outcome: outcome)
                notice = nil
                dismissSoon(after: 2.6)
            } else {
                ask(typed: "", instruction: Self.csvInstruction, label: "Copy CSV", context: [], deliver: true)
            }
        }
    }

    static let csvInstruction = "Extract the rows shown here as tab-separated values: one row per line, cells separated by a single tab, the header row first. Keep every number exactly as shown. Reply with only the rows."

    /// Puts finished text into the person's app. Tarn types it itself, always: at the cursor when
    /// a text box had the keyboard; else into the window's message box (found through
    /// Accessibility, or opened with Reply in Mail); else it asks the person to click where the
    /// text goes and types it there. Without the Accessibility permission it asks for that first,
    /// and types once it is given. It never asks anyone to press ⌘V.
    private func place(_ text: String, id: String, placement: Placement) async {
        // The text is ready: the outline round what was circled goes first, then Tarn types.
        await unmark()
        releaseKeyboard()
        let delivery = TextDelivery.shared
        pending = (id, text, placement)
        guard TextDelivery.canType else {
            waitForPermission()
            return
        }
        var spot = placement
        if session.kind != .write, !onSelection, delivery.field == nil, !retyping.contains(id) {
            guard await delivery.findPlaceToType() else {
                awaiting = .click
                return
            }
            spot = .atCaret
        }
        let outcome = retyping.contains(id) ? await delivery.retype(text) : await delivery.deliver(text, type: true, placement: spot)
        if outcome == .typed { typed(id) } else { awaiting = .click }
    }

    private func typed(_ id: String) {
        awaiting = nil
        pending = nil
        permissionTask?.cancel()
        deliveries[id] = .typed
        dismissSoon(after: 7)
    }

    /// The Allow button in the box, while the permission is missing.
    func allowTyping() { AccessibilityAccess.shared.allow() }

    /// Checks every second until macOS allows Accessibility. The person is then coming back from
    /// System Settings, so the text goes where they click next.
    private func waitForPermission() {
        awaiting = .permission
        permissionTask?.cancel()
        permissionTask = Task { [weak self] in
            while !Task.isCancelled, !TextDelivery.canType { try? await Task.sleep(for: .seconds(1)) }
            guard let self, !Task.isCancelled, self.awaiting == .permission else { return }
            self.awaiting = .click
        }
    }

    /// The person clicked somewhere while Tarn waits to be shown where the text goes: once the
    /// click has landed, the text is typed there, unless the spot plainly can't take text.
    private func typeAtClick() {
        guard let p = pending else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(260))
            let delivery = TextDelivery.shared
            delivery.rememberFrontApp()
            guard let target = delivery.target else { return }
            let mouse = NSEvent.mouseLocation
            let quartz = CGPoint(x: mouse.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - mouse.y)
            let field = await delivery.settledField(within: 0.4)
            let pid = target.processIdentifier
            if field == nil, await AX.background(within: 0.35, { FocusedField.refusesText(at: quartz, pid: pid) }) == true { return }
            guard awaiting == .click, pending?.id == p.id else { return }
            if await delivery.deliver(p.text, type: true, placement: .atCaret) == .typed { typed(p.id) }
        }
    }

    /// The work on what was circled is done (a reply is written, text is about to be copied): its
    /// outline goes, and is gone before Tarn types or copies. After a question it stays instead,
    /// until Esc or a click somewhere else, because another question may follow.
    private func unmark() async {
        guard mark.isShown else { return }
        mark.hide(fast: true)
        #if DEBUG
        Watch.note("MARK gone (the result is ready)")
        #endif
        try? await Task.sleep(for: .milliseconds(140))
    }

    /// Puts text on the clipboard for the app the person was in (TextDelivery). The box stops
    /// taking the keyboard first, so ⌘V lands in that app and not in Tarn's field.
    private func hand(_ text: String) async -> TextDelivery.Outcome {
        releaseKeyboard()
        return TextDelivery.shared.copy(text)
    }

    func stopAnswer() {
        runTask?.cancel()
    }

    /// Waits for the current answer (Debug batch runs).
    func waitForAnswer() async {
        await runTask?.value
    }

    /// Waits for the text read from the pictures in the question, and adds it to the question.
    /// Returns how much text went along.
    private func attachReadText(to question: String) async -> Int {
        guard let m = session.messages.last(where: { $0.id == question }) else { return 0 }
        var chars = 0
        for image in (m.attachments ?? []) where image.kind == .image {
            guard let read = reads[image.id] else { continue }
            let small = shrunk.contains(image.id)
            // A conversation always goes with its words: who said what decides the reply.
            let talk = !read.always && (sense?.message ?? false)
            let text: String
            if read.always || readTextFirst || small || talk {
                // The answer depends on these words: wait for them.
                text = await read.task.value
            } else {
                // A picture the model can read: the words go along only when there are a lot of
                // them, and only if they are already read (they have been being read since the circle).
                guard let ready = await Self.value(of: read.task, within: 0.25) else { continue }
                text = ready
            }
            let goes = read.always ? !text.isEmpty : (readTextFirst || talk ? ReadText.meaningful(text) || (talk && !text.isEmpty) : ReadText.goesAlong(text, shrunk: small))
            guard goes else { continue }
            var body = read.always ? text : ReadText.forModel(text)
            var name = read.always || !small ? read.name : "The exact words in the picture, read by the Mac (the picture is too small to read them from)"
            if sense?.channel == .chat, !read.always, let rows = await rowsRead[image.id]?.value, !rows.isEmpty {
                let sided = ReadText.sided(rows)
                body = ReadText.forModel(sided)
                name = ReadText.chatName(sided)
            } else if sense?.channel == .work, !read.always {
                name = "The conversation, read by the Mac"
            }
            session.attach(Attachment(id: newId(), name: name, kind: .text, size: Int64(body.utf8.count), text: body), to: question)
            chars += body.count
        }
        return chars
    }

    /// The task's value if it comes within `seconds`.
    private static func value(of task: Task<String, Never>, within seconds: Double) async -> String? {
        await withTaskGroup(of: String?.self) { group in
            group.addTask { await task.value }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private func answer(_ id: String, question: String) async {
        let t0 = Date()
        var engineReady = t0
        var first: Date?
        var tokens = 0
        var genMs = 0.0
        var readMs: Int?
        var readChars: Int?
        madeUp = []
        let deliver = toDeliver.contains(id)
        // Someone is waiting for this answer: memory guardrails let it finish before unloading.
        let owner = model
        owner?.beginAnswer()
        defer { owner?.endAnswer() }
        do {
            guard let model else { return }
            if !reads.isEmpty {
                let r0 = Date()
                readChars = await attachReadText(to: question)
                readMs = Int(Date().timeIntervalSince(r0) * 1000)
            }
            let modelId = try await model.ensureEngine(needVision: Prompt.needsVision(session.messages))
            engineReady = Date()
            try Task.checkCancellation()
            session.updateAnswer(id) { $0.modelId = modelId }
            let cat = Catalog.model(modelId)
            let ctx: Int = if case .ready(_, let c) = model.engineState { c } else { model.contextFor(modelId) }
            // Text for another app can be longer than an answer (a table, a reply).
            let maxOutput = deliver ? 1200 : 700
            let past = session.messages.filter { $0.id != id }
            let history = Prompt.history(past, keepFull: 2, attachmentChars: 20_000)
            // At a click with only the person's own text (no picture): the plain rewriting prompt.
            let promptKind: PanelKind = session.kind == .write && !Prompt.needsVision(past) ? .quick : session.kind
            let messages = Prompt.fit(system: ScreenAskSession.systemPrompt(promptKind), history: history, toolsJSONLength: 0, budget: ctx - maxOutput - 256)
            var body: [String: Any] = ["model": "tarn", "messages": messages, "stream": true, "max_tokens": maxOutput, "cache_prompt": true]
            if let s = cat?.sampling {
                body["temperature"] = s.temperature
                body["top_p"] = s.top_p
                body["top_k"] = s.top_k
                body["min_p"] = s.min_p
                if let p = s.presence_penalty { body["presence_penalty"] = p }
            }
            // Quick answers: no thinking for screen questions.
            if cat?.thinking == .optional { body["chat_template_kwargs"] = ["enable_thinking": false] }
            model.engine.markActive()
            for try await chunk in LLM.stream(baseURL: model.engine.baseURL, apiKey: model.engine.apiKey, body: body) {
                try Task.checkCancellation()
                if let e = chunk.error { throw ToolFailure(e) }
                if let c = chunk.content, !c.isEmpty {
                    if first == nil { first = Date() }
                    session.updateAnswer(id) { m in
                        if case .text(let old) = m.blocks.last { m.blocks[m.blocks.count - 1] = .text(old + c) } else { m.blocks.append(.text(c)) }
                    }
                }
                if let n = chunk.predictedTokens { tokens += n; genMs += chunk.predictedMs ?? 0 }
            }
            // A reply may not state a number or a time that nobody gave (ReadText.madeUpNumbers):
            // one more pass takes it out. Only when the conversation went along as words, so
            // there is something exact to check against.
            if checked.contains(id), let q = session.messages.last(where: { $0.id == question }),
               (q.attachments ?? []).contains(where: { $0.kind != .image }) {
                let draft = session.messages.last(where: { $0.id == id })?.visibleText ?? ""
                let source = Prompt.userContent(q, attachmentChars: 20_000)
                if let fix = ReadText.correction(for: draft, source: source, told: tolds[id]) {
                    madeUp = ReadText.madeUpNumbers(in: draft, source: source)
                    if madeUp.isEmpty { madeUp = ["(rewritten)"] }
                    body["messages"] = messages + [["role": "assistant", "content": draft], ["role": "user", "content": fix]]
                    session.updateAnswer(id) { $0.blocks = [] }
                    for try await chunk in LLM.stream(baseURL: model.engine.baseURL, apiKey: model.engine.apiKey, body: body) {
                        try Task.checkCancellation()
                        if let e = chunk.error { throw ToolFailure(e) }
                        if let c = chunk.content, !c.isEmpty {
                            session.updateAnswer(id) { m in
                                if case .text(let old) = m.blocks.last { m.blocks[m.blocks.count - 1] = .text(old + c) } else { m.blocks.append(.text(c)) }
                            }
                        }
                        if let n = chunk.predictedTokens { tokens += n; genMs += chunk.predictedMs ?? 0 }
                    }
                }
            }
            model.engine.markActive()
            session.updateAnswer(id) { $0.status = .done }
            model.countAnswer()
        } catch {
            let cancelled = Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
            session.updateAnswer(id) { m in
                if cancelled { m.status = .stopped } else {
                    m.status = .error
                    m.error = (error as? ToolFailure)?.message ?? error.localizedDescription
                }
            }
        }
        let total = Date().timeIntervalSince(t0)
        session.updateAnswer(id) { m in
            m.tokens = tokens
            m.ms = Int(genMs > 0 ? genMs : total * 1000)
        }
        lastTiming = Timing(engineMs: Int(engineReady.timeIntervalSince(t0) * 1000), firstTokenMs: first.map { Int($0.timeIntervalSince(t0) * 1000) },
                            totalMs: Int(total * 1000), tokens: tokens, genMs: Int(genMs), readMs: readMs, readChars: readChars)
        // Text for another app goes over only when it is complete.
        if deliver, let m = session.messages.last(where: { $0.id == id }), m.status == .done {
            var text = DeliveredText.clean(m.visibleText)
            if session.label(session.messages.last(where: { $0.id == question }) ?? m) == "Copy CSV" { text = CSV.fromTabbedAnswer(text) }
            if text.isEmpty {
                typing[id] = nil
            } else if let placement = typing[id] {
                if let before = joins[id] { text = FieldScope.joined(text, after: before) }
                await place(text, id: id, placement: placement)
            } else {
                await unmark()
                deliveries[id] = await hand(text)
            }
        } else if typing[id] != nil {
            // Stopped or failed: nothing is typed, and the box shows what happened.
            typing[id] = nil
        }
        answeringId = nil
        runTask = nil
    }

    // MARK: Continue in chat

    func continueInChat() {
        guard canContinue, let chat = session.chat(), let model else { return }
        model.importChat(chat)
        close()
        if takeFocus { NSApp.activate() }
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }), w.isVisible || w.isMiniaturized {
            w.deminiaturize(nil)
            if takeFocus { w.makeKeyAndOrderFront(nil) } else { w.orderFront(nil) }
        } else {
            openWindow?(id: "main")
        }
    }
}


#if DEBUG
// MARK: - Debug hooks (scripted runs; nothing here ships in Release)
//
//   -TarnScreenAskBatch file.json   Runs fixture screenshots through the real pipeline after the
//                                   capture step (crop → session → prompt → engine → stream),
//                                   writes screen-ask-results.jsonl to the data folder, quits.
//   -TarnScreenAskShowPanel YES     ...and shows the floating panel while it answers.
//   -TarnScreenAskRender dir -TarnScreenAskFixture image.png
//                                   Renders the overlay's states offscreen to PNGs, quits.
//   -TarnScreenAskOverlayFixture image.png -TarnScreenAskSelect "x,y,w,h" [-TarnScreenAskQuestion q]
//                                   Shows the real overlay with the image as the frozen screen,
//                                   selects the rect as a finished loop would, asks, quits.
//   -TarnScreenAskTrigger fresh     Fires the chord path once (real ScreenCaptureKit) and logs
//                                   permission state; with -TarnScreenAskFeedChord YES it goes
//                                   through ChordMonitor's timer as a held ⌥⌘ would.
//
// Acting on the screen (all with a fixture image as the frozen screen; the clipboard is saved
// before and put back after, so the person's own clipboard survives):
//   -TarnScreenAskOverlayFixture image.png -TarnScreenAskSelect "x,y,w,h" -TarnScreenAskAction reply
//                                   Circle, then one action: copy, explain, summarize, reply,
//                                   table, translate. [-TarnScreenAskFollowUp shorter|longer|
//                                   formal|friendly|again] runs one follow-up chip after it.
//   -TarnScreenAskOverlayFixture image.png -TarnScreenAskClick "x,y" -TarnScreenAskWrite fix
//                                   A click without a drag (mouse events into the real overlay),
//                                   then a write-here action: reply, continueWriting, fix,
//                                   shorter, formal, or any other words as a typed request.
//                                   [-TarnScreenAskWindow "x,y,w,h"] is the window under the
//                                   click in the fixture (else the fallback region is used).
//   -TarnQuickBar fix -TarnQuickBarClipboard "text"
//   -TarnQuickBar "friendlier" -TarnQuickBarSelection "text"   the box "Tarn: Ask…" opens on selected text
//   -TarnServiceWait 20        stays up, quietly, for a real Services request (NSPerformService), then says what came
//                                   Opens the quick bar with that text on the clipboard and runs
//                                   an action (fix, shorter, reply, translate, summarize) or, for
//                                   other words, sends them as typed.
//   -TarnScreenAskLetGo image.png   Let-go-to-cancel scenarios with a scripted ⌥⌘, logs PASS/FAIL.
//   -TarnQuickBarHotKey probe       Registers each Settings shortcut with Carbon, logs the status.
//   -TarnScreenAskHold 5            Keeps the result on screen this many seconds before quitting
//                                   (for screencapture -l <WINDOW id from the log>).
//   -TarnScreenAskReadText YES      Also give the model the text read from a circled picture (off by
//                                   default; "both" runs a batch each way, paired).
//   -TarnScreenAskLook YES [-TarnScreenAskFixture busy.png]
//                                   The three boxes over busy, plain and Pixel sky backgrounds in
//                                   light and dark, one window per look (no model needed).
//   Hook windows sit behind the person's own windows; -TarnScreenAskFront YES brings them forward
//   (for a recording).
extension ScreenAskController {
    struct BatchItem: Decodable {
        var id: String
        var image: String
        var question: String
        /// Region to circle, in points of the fixture (pixels ÷ scale). Whole image if absent.
        var select: [Double]?
        var scale: Double?
        var followUp: String?
        /// A one-click action instead of the question (TextAction raw value).
        var action: String?
        /// The app the fixture stands for (bundle id) and its window title, for telling a message from a post.
        var app: String?
        var title: String?
    }

    struct BatchResult: Encodable {
        var id: String
        var question: String
        var answer: String
        var status: String
        var error: String?
        /// What Tarn took the circled thing for.
        var sense: String?
        var cropPixels: [Int]
        var timing: Timing?
        var followUp: String?
        var followUpAnswer: String?
        var followUpTiming: Timing?
        /// Whether the text read from the picture went along (-TarnScreenAskReadText both runs each
        /// question both ways, back to back, so both see the same machine load).
        var readText: Bool?
        var pass: Int?
    }

    /// The launch arguments that start one of the hooks below.
    nonisolated static let automationKeys = ["TarnScreenAskBatch", "TarnScreenAskRender", "TarnScreenAskOverlayFixture",
                                             "TarnScreenAskFindTest", "TarnScreenAskProbe", "TarnScreenAskTrigger",
                                             "TarnScreenAskLetGo", "TarnQuickBar", "TarnQuickBarHotKey", "TarnScreenAskLook", "TarnServiceWait"]
    /// False for a plain launch. A Debug build opened by a person must then behave like a Release
    /// build: the overlay takes the mouse and Esc, and turning the setting on may raise macOS's
    /// permission prompts. (It used to switch both off on every launch, so a person holding ⌥⌘
    /// got a frozen screen that neither the mouse nor Esc could reach.)
    nonisolated static func automationRequested(_ d: UserDefaults) -> Bool {
        automationKeys.contains { d.object(forKey: $0) != nil }
    }

    /// True when a hook took over the launch.
    func debugAutomation(log: @escaping (String) -> Void) -> Bool {
        let d = UserDefaults.standard
        guard Self.automationRequested(d) else { return false }
        takeFocus = d.bool(forKey: "TarnScreenAskFocus")
        mayPrompt = false
        quietWindows = !d.bool(forKey: "TarnScreenAskFront")
        if quietWindows {
            // Tarn's own chat window isn't part of any hook: keep it behind the person's windows.
            // (Not orderOut: with no visible window left, Tarn quits as if the last window closed.)
            let hideMain = { for w in NSApp.windows where w.identifier?.rawValue.hasPrefix("main") == true { w.level = .normal; w.orderBack(nil) } }
            hideMain()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: hideMain)
        }
        // Results stay up for a screenshot, and Tarn never clicks the real screen.
        holdOpen = true
        clicksForPerson = false
        SmartDebug.fakeTypingIfAsked(log: log)
        if d.bool(forKey: "TarnScreenAskLook") {
            Task { await runLookSheet(log: log) }
            return true
        }
        if d.object(forKey: "TarnScreenAskReadText") != nil { readTextFirst = d.bool(forKey: "TarnScreenAskReadText") }
        log("INFO readTextFirst=\(readTextFirst)")
        if let fixture = d.string(forKey: "TarnScreenAskLetGo") {
            Task { await runLetGo(fixture, log: log) }
            return true
        }
        if d.object(forKey: "TarnServiceWait") != nil {
            Task {
                // A real request through macOS's Services (a script calls NSPerformService): the
                // box must open on the text that came, without anything waiting on Tarn.
                let seconds = max(5, d.double(forKey: "TarnServiceWait"))
                log("INFO waiting \(Int(seconds)) s for a Services request")
                let came = await until(seconds) { self.onSelection }
                try? await Task.sleep(for: .seconds(0.4))
                log(came ? "SERVICE box opened: \(ReadText.words(self.clipText ?? "")) words, options \(self.choices.primary.map(self.label).joined(separator: " | ")), panel=\(self.panel?.isVisible ?? false) stage=\(self.stage)"
                    : "SERVICE nothing came")
                log("DONE")
                NSApp.terminate(nil)
            }
            return true
        }
        if let what = d.string(forKey: "TarnQuickBar") {
            Task { await runQuickBar(what, clipboard: d.string(forKey: "TarnQuickBarClipboard"), log: log) }
            return true
        }
        if d.string(forKey: "TarnQuickBarHotKey") != nil {
            runHotKeyProbe(log: log)
            NSApp.terminate(nil)
            return true
        }
        if let path = d.string(forKey: "TarnScreenAskBatch") {
            Task { await runBatch(path, show: d.bool(forKey: "TarnScreenAskShowPanel"), log: log) }
            return true
        }
        if let dir = d.string(forKey: "TarnScreenAskRender"), let fixture = d.string(forKey: "TarnScreenAskFixture") {
            renderOverlay(fixture: fixture, to: dir, log: log)
            NSApp.terminate(nil)
            return true
        }
        if let fixture = d.string(forKey: "TarnScreenAskOverlayFixture") {
            Task { await runOverlayFixture(fixture, log: log) }
            return true
        }
        if let img = d.string(forKey: "TarnScreenAskFindTest"), let what = d.string(forKey: "TarnScreenAskFindWhat") {
            // Offline check of the demo's aiming: text recognition on an image, then the crop it would circle.
            defer { NSApp.terminate(nil) }
            guard let cg = ScreenCapture.load(URL(fileURLWithPath: img)) else { log("ERROR image"); return true }
            let size = CGSize(width: Double(cg.width) / 2, height: Double(cg.height) / 2)
            let frame = ScreenFrame(image: cg, screenFrame: CGRect(origin: .zero, size: size), visibleFrame: CGRect(origin: .zero, size: size))
            let lines = Self.readText(frame)
            log("INFO read \(lines.count) lines")
            if let r = Self.demoRegion(what, lines), let crop = try? frame.crop(r, name: "find-test"), let url = Attachments.imageURL(crop) {
                log("FOUND \(what) \(NSStringFromRect(r)) crop=\(url.path)")
            } else {
                log("NOTFOUND \(what): \(lines.map(\.text).prefix(30))")
            }
            return true
        }
        if d.bool(forKey: "TarnScreenAskProbe") {
            Task { await runProbe(log: log) }
            return true
        }
        if let raw = d.string(forKey: "TarnScreenAskTrigger") {
            Task { await runTrigger(raw == "append" ? .append : .fresh, feed: d.bool(forKey: "TarnScreenAskFeedChord"), log: log) }
            return true
        }
        return false
    }

    private func waitReady(_ log: (String) -> Void) async -> Bool {
        guard let model, model.activeModelId != nil else { log("ERROR no model installed"); return false }
        let t0 = Date()
        do {
            try await model.ensureEngine(needVision: true)
        } catch {
            log("ERROR engine \(error.localizedDescription)")
            return false
        }
        log(String(format: "INFO engine with vision ready in %.1fs (cold load)", Date().timeIntervalSince(t0)))
        return true
    }

    private func runBatch(_ path: String, show: Bool, log: @escaping (String) -> Void) async {
        defer { NSApp.terminate(nil) }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let items = try? JSONDecoder().decode([BatchItem].self, from: data) else { log("ERROR bad batch file"); return }
        guard await waitReady(log) else { return }
        let board = PasteboardBackup()
        defer { board.restore() }
        let out = Paths.data.appendingPathComponent("screen-ask-results.jsonl")
        try? Data().write(to: out)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // "both": every question with and without the text, alternating which goes first, twice.
        let both = UserDefaults.standard.string(forKey: "TarnScreenAskReadText") == "both"
        var runs: [(item: BatchItem, read: Bool?, pass: Int)] = []
        if both {
            for pass in 1...2 {
                for (i, item) in items.enumerated() {
                    let first = (i + pass) % 2 == 0
                    runs.append((item, first, pass))
                    runs.append((item, !first, pass))
                }
            }
        } else {
            runs = items.map { ($0, nil, 1) }
        }
        for (item, read, pass) in runs {
            if let read { readTextFirst = read }
            guard let image = ScreenCapture.load(URL(fileURLWithPath: item.image)) else { log("ERROR can't load \(item.image)"); continue }
            let scale = item.scale ?? 2
            let bounds = CGRect(x: 0, y: 0, width: Double(image.width) / scale, height: Double(image.height) / scale)
            let frame = ScreenFrame(image: image, screenFrame: bounds, visibleFrame: bounds)
            let sel = item.select.map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) } ?? bounds
            close()
            do {
                let capture = try frame.crop(sel, name: "Screen capture")
                session.add(capture, mode: .fresh)
                if let full = frame.cropImage(sel) {
                    // As after a real circle: the words are read, a big picture is marked as one
                    // the model can't read, and what was circled is told (a message, a post)
                    // with the app and window title the fixture stands for.
                    let lines = Task { await TextRecognition.rows(full) }
                    let reading = Task { await lines.value.map(\.text).joined(separator: "\n") }
                    rowsRead[capture.id] = lines
                    reads[capture.id] = ("Text read from the picture", false, reading)
                    if ReadText.shrunkPastReading(pixels: CGSize(width: full.width, height: full.height)) { shrunk.insert(capture.id) }
                    sense = Sensing.circle(text: await reading.value, rows: nil, bundleId: item.app, title: item.title)
                }
            } catch {
                log("ERROR crop \(item.id): \(error.localizedDescription)"); continue
            }
            let crop = ScreenGeometry.cropRect(selection: sel, viewSize: bounds.size, imageSize: CGSize(width: image.width, height: image.height)) ?? .zero
            if show, let screen = NSScreen.main {
                let v = screen.visibleFrame
                showPanel(near: CGRect(x: v.minX + 40, y: v.maxY - 260, width: 300, height: 200), visible: v)
            }
            log("STEP \(item.id): \(item.action ?? item.question)")
            if let name = item.action, let a = TextAction(rawValue: name) {
                send(.action(a))
            } else {
                draft = item.question
                submit()
            }
            await waitForAnswer()
            let a = session.messages.last
            let told = (sense.map { "words=\($0.words) message=\($0.message) post=\($0.post) automated=\($0.automated) channel=\($0.channel)" } ?? "-") + (notice.map { " notice=\($0)" } ?? "") + (madeUp.isEmpty ? "" : " retried-without=\(madeUp.joined(separator: ","))")
            var r = BatchResult(id: item.id, question: item.question, answer: a?.visibleText ?? "", status: a?.status?.rawValue ?? "?", error: a?.error, sense: told,
                                cropPixels: [Int(crop.minX), Int(crop.minY), Int(crop.width), Int(crop.height)], timing: lastTiming,
                                readText: read, pass: both ? pass : nil)
            log("ANSWER \(item.id) ttft=\(lastTiming?.firstTokenMs ?? -1)ms total=\(lastTiming?.totalMs ?? -1)ms read=\(lastTiming?.readMs ?? -1)ms/\(lastTiming?.readChars ?? 0)ch tokens=\(lastTiming?.tokens ?? 0) \(r.answer.replacingOccurrences(of: "\n", with: " ").prefix(300))")
            if show { snapshot("panel-\(item.id)", log: log) }
            if let f = item.followUp {
                draft = f
                submit()
                await waitForAnswer()
                r.followUp = f
                r.followUpAnswer = session.messages.last?.visibleText
                r.followUpTiming = lastTiming
                log("FOLLOWUP \(item.id) ttft=\(lastTiming?.firstTokenMs ?? -1)ms \(r.followUpAnswer?.replacingOccurrences(of: "\n", with: " ").prefix(200) ?? "")")
            }
            if let line = try? enc.encode(r), let h = try? FileHandle(forWritingTo: out) {
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: line + Data("\n".utf8))
                try? h.close()
            }
        }
        close()
        log("DONE")
        try? await Task.sleep(for: .seconds(0.5))
    }

    private func renderOverlay(fixture: String, to dir: String, log: (String) -> Void) {
        guard let image = ScreenCapture.load(URL(fileURLWithPath: fixture)) else { log("ERROR fixture"); return }
        let size = CGSize(width: Double(image.width) / 2, height: Double(image.height) / 2)
        let loop: [CGPoint] = (0...40).map { i in
            let t = Double(i) / 40 * 2 * .pi * 1.06
            return CGPoint(x: size.width * 0.5 + cos(t) * size.width * 0.17 + sin(t * 3) * 6, y: size.height * 0.45 + sin(t) * size.height * 0.15)
        }
        let states: [(String, OverlayView.Preset)] = [
            ("1-ripple", .init(points: [], selection: nil, ripple: 0.22)),
            ("2-ready", .init(points: [], selection: nil, ripple: nil)),
            ("3-drawing", .init(points: Array(loop.prefix(30)), selection: nil, ripple: nil)),
            ("4-selected", .init(points: [], selection: ScreenGeometry.selection(from: loop, in: size), ripple: nil)),
        ]
        for (name, preset) in states {
            let view = OverlayView(image: image, pixelsPerPoint: 2, origin: CGPoint(x: size.width * 0.5, y: size.height * 0.45), mode: .fresh,
                                   onSelect: { _ in }, onCancel: {}, preset: preset)
                .frame(width: size.width, height: size.height)
            let r = ImageRenderer(content: view)
            r.scale = 1
            guard let cg = r.cgImage, let png = try? ScreenCapture.png(cg) else { log("ERROR render \(name)"); continue }
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("overlay-\(name).png"))
            log("INFO rendered overlay-\(name).png")
        }
    }

    private func runOverlayFixture(_ fixture: String, log: @escaping (String) -> Void) async {
        defer { NSApp.terminate(nil) }
        let d = UserDefaults.standard
        guard let image = ScreenCapture.load(URL(fileURLWithPath: fixture)), let screen = NSScreen.main else { log("ERROR fixture"); return }
        guard await waitReady(log) else { return }
        // The fixture stands in for the display: drawn at the display's size, like a capture.
        let frame = ScreenFrame(image: image, screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
        let parts = (d.string(forKey: "TarnScreenAskSelect") ?? "").split(separator: ",").compactMap { Double($0) }
        let sel = parts.count == 4 ? CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
            : CGRect(x: screen.frame.width * 0.3, y: screen.frame.height * 0.3, width: 300, height: 200)
        showOverlay(frame, mode: .fresh, pointer: CGPoint(x: screen.frame.midX, y: screen.frame.midY))
        try? await Task.sleep(for: .seconds(0.9))
        log("WINDOW overlay \(overlay?.windowNumber ?? -1)")
        snapshot("overlay-live", window: overlay, log: log)
        if let click = d.string(forKey: "TarnScreenAskClick") {
            await runWriteHere(click, frame: frame, log: log)
            return
        }
        try? await Task.sleep(for: .seconds(1.6))
        selected(sel, in: frame, mode: .fresh)
        _ = await until(3) { self.panel?.isVisible == true }
        try? await Task.sleep(for: .seconds(0.7))
        logOptions(log)
        // -TarnScreenAskShadeShot YES: the darkened display round the circle, drawn off screen
        // over the fixture, with where the box sits (shots/shade.png).
        if d.bool(forKey: "TarnScreenAskShadeShot"), let data = SelectionMark.picture(of: mark.rect, over: frame.image, frame: frame.screenFrame) {
            let dir = Paths.data.appendingPathComponent("shots", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: dir.appendingPathComponent("shade.png"))
            log("SHOT shade mark=\(NSStringFromRect(mark.rect)) box=\(boxFrame.map { NSStringFromRect($0) } ?? "-")")
        }
        // -TarnScreenAskRefine YES: also what the careful read made of it, once it has landed.
        if d.bool(forKey: "TarnScreenAskRefine") {
            try? await Task.sleep(for: .seconds(3))
            let c = choices
            if let id = session.captures.last?.id, let grid = await tables[id]?.value {
                log("GRID \(grid.count) rows × \(grid.map(\.count).max() ?? 0): \(grid.prefix(4).map { $0.map { String($0.prefix(28)) }.joined(separator: " ¦ ") }.joined(separator: " ⏎ "))")
            } else { log("GRID none") }
            log("REFINED \(c.primary.map(label).joined(separator: " | ")) words=\(sense?.words ?? -1) foreign=\(sense?.foreign ?? "-") table=\(sense?.table ?? false) message=\(sense?.message ?? false) hovering=\(hovering) stage=\(stage)")
        }
        if let name = d.string(forKey: "TarnScreenAskAction") {
            await hold("options", log: log)
            await runAction(name, log: log)
            return
        }
        try? await Task.sleep(for: .seconds(0.6))
        log("INFO panel frame=\(panel.map { NSStringFromRect($0.frame) } ?? "-") selection(global)=\(NSStringFromRect(ScreenGeometry.toGlobal(sel, screenFrame: frame.screenFrame)))")
        log("INFO capture=\(session.captures.first.map { Attachments.imageURL($0)?.path ?? "-" } ?? "none")")
        draft = d.string(forKey: "TarnScreenAskQuestion") ?? ""
        submit()
        await waitForAnswer()
        log("ANSWER ttft=\(lastTiming?.firstTokenMs ?? -1)ms total=\(lastTiming?.totalMs ?? -1)ms \(session.messages.last?.visibleText.replacingOccurrences(of: "\n", with: " ").prefix(300) ?? "")")
        snapshot("panel-answer", log: log)
        // ⇧⌥⌘: a second capture joins the same conversation and rides on the next question.
        let p2 = (d.string(forKey: "TarnScreenAskAppendSelect") ?? "").split(separator: ",").compactMap { Double($0) }
        if p2.count == 4 {
            let sel2 = CGRect(x: p2[0], y: p2[1], width: p2[2], height: p2[3])
            showOverlay(frame, mode: .append, pointer: CGPoint(x: screen.frame.midX, y: screen.frame.midY))
            try? await Task.sleep(for: .seconds(1))
            selected(sel2, in: frame, mode: .append)
            try? await Task.sleep(for: .seconds(0.5))
            log("INFO after append: captures=\(session.captures.count) pending=\(session.pending.count) messages=\(session.messages.count) panel=\(panel.map { NSStringFromRect($0.frame) } ?? "-")")
            draft = d.string(forKey: "TarnScreenAskAppendQuestion") ?? ""
            submit()
            await waitForAnswer()
            let sent = Prompt.history(session.messages.filter { $0.role == .user || $0.status == .done }).filter { ($0["content"] as? [[String: Any]])?.contains { $0["type"] as? String == "image_url" } == true }.count
            log("ANSWER2 images-in-prompt=\(sent) ttft=\(lastTiming?.firstTokenMs ?? -1)ms total=\(lastTiming?.totalMs ?? -1)ms \(session.messages.last?.visibleText.replacingOccurrences(of: "\n", with: " ").prefix(300) ?? "")")
            snapshot("panel-append", log: log)
        }
        if d.bool(forKey: "TarnScreenAskContinue") {
            let before = model?.summaries.count ?? 0
            let mainWindow = { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible } }
            log("INFO main window id=\(mainWindow()?.identifier?.rawValue ?? "none")")
            if d.bool(forKey: "TarnScreenAskCloseMain") {
                model?.update { $0.screenAsk = true } // keeps Tarn running with no window (no tap in scripted runs)
                mainWindow()?.close()
                try? await Task.sleep(for: .seconds(1))
                log("INFO closed main window; app still running, visible main window=\(mainWindow() != nil)")
            }
            continueInChat()
            try? await Task.sleep(for: .seconds(1.5))
            log("INFO continue-in-chat chats \(before) -> \(model?.summaries.count ?? 0), open=\(model?.current?.title ?? "-") messages=\(model?.current?.messages.count ?? 0) images=\(model?.current?.messages.compactMap(\.attachments).count ?? 0) panelVisible=\(panel?.isVisible ?? false) mainWindowVisible=\(mainWindow() != nil)")
            if d.bool(forKey: "TarnScreenAskCloseMain") { model?.update { $0.screenAsk = false } }
            snapshot("chat-after-continue", window: NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }, log: log)
        }
        log("DONE")
    }

    /// Draws a window's content in-process to data/shots/<name>.png. Unlike screencapture this
    /// needs no Screen Recording permission (Liquid Glass may draw flatter than on screen).
    private func snapshot(_ name: String, window: NSWindow? = nil, log: (String) -> Void) {
        guard let view = (window ?? panel)?.contentView else { log("INFO no window for \(name)"); return }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let dir = Paths.data.appendingPathComponent("shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
        log("SHOT \(name)")
    }

    private func runTrigger(_ mode: CaptureMode, feed: Bool, log: @escaping (String) -> Void) async {
        defer { NSApp.terminate(nil) }
        refreshPermissions()
        log("INFO permissions screenRecording=\(screenRecording)")
        if feed {
            var fired: CaptureMode?
            chord.onChord = { m in fired = m }
            chord.feed([.option, .command])
            try? await Task.sleep(for: .seconds(0.2))
            log("INFO after 0.2s fired=\(String(describing: fired))")
            try? await Task.sleep(for: .seconds(0.3))
            log("INFO after 0.5s fired=\(String(describing: fired))")
            chord.feed([])
            chord.onChord = { [weak self] m in Task { await self?.begin(m) } }
            guard let m = fired else { return }
            await begin(m)
        } else {
            await begin(mode)
        }
        try? await Task.sleep(for: .seconds(0.8))
        log("INFO overlayShown=\(overlay != nil) panelVisible=\(panel?.isVisible ?? false) showPermissions=\(showPermissions) notice=\(notice ?? "-")")
        snapshot("trigger-result", log: log)
        log("DONE")
    }
}
#endif

#if DEBUG
// MARK: - Debug hooks for acting on the screen

/// Saves every item on the clipboard and puts them back, so scripted runs that hand text over
/// leave the person's clipboard as it was. It is put back only if what is there now is something
/// the run wrote itself: if the person copied something meanwhile, theirs wins.
@MainActor
final class PasteboardBackup {
    private let items: [[NSPasteboard.PasteboardType: Data]]
    private let startCount = NSPasteboard.general.changeCount
    /// Text this run put on the clipboard (seeded text, delivered answers).
    var ours: Set<String> = []

    init() {
        items = (NSPasteboard.general.pasteboardItems ?? []).map { item in
            var d: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types { if let data = item.data(forType: t) { d[t] = data } }
            return d
        }
    }

    /// Remembers what is on the clipboard now as written by this run.
    func noteOurs() {
        if let s = NSPasteboard.general.string(forType: .string) { ours.insert(s) }
    }

    func restore() {
        let pb = NSPasteboard.general
        guard pb.changeCount != startCount else { return }
        guard let now = pb.string(forType: .string), ours.contains(now) else {
            print("PasteboardBackup: the clipboard changed outside this run; left as it is")
            return
        }
        pb.clearContents()
        let restored = items.map { dict -> NSPasteboardItem in
            let it = NSPasteboardItem()
            for (t, data) in dict { it.setData(data, forType: t) }
            return it
        }
        if !restored.isEmpty { pb.writeObjects(restored) }
    }
}

extension ScreenAskController {
    private static func point(_ raw: String?) -> CGPoint? {
        let n = (raw ?? "").split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        return n.count == 2 ? CGPoint(x: n[0], y: n[1]) : nil
    }

    private static func rect(_ raw: String?) -> CGRect? {
        let n = (raw ?? "").split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        return n.count == 4 ? CGRect(x: n[0], y: n[1], width: n[2], height: n[3]) : nil
    }

    /// Logs the newest answer, where it went, and what is on the clipboard now.
    private func logResult(_ tag: String, board: PasteboardBackup, log: (String) -> Void) {
        let a = session.messages.last
        let outcome = a.flatMap { deliveries[$0.id] }.map { $0 == .typed ? "typed" : "copied" } ?? "none"
        if let e = a?.error { log("ERROR answer: \(e)") }
        log("RESULT \(tag) status=\(a?.status?.rawValue ?? "?") delivered=\(outcome) ttft=\(lastTiming?.firstTokenMs ?? -1)ms total=\(lastTiming?.totalMs ?? -1)ms read=\(lastTiming?.readMs ?? -1)ms/\(lastTiming?.readChars ?? 0)ch")
        log("TEXT \(tag) \(a?.visibleText.replacingOccurrences(of: "\n", with: " ⏎ ") ?? "")")
        if outcome == "typed", let last = TextDelivery.shared.last {
            log("TYPED \(tag) placement=\(last.placement) \(last.text.replacingOccurrences(of: "\n", with: " ⏎ "))")
        } else if outcome != "none" {
            board.noteOurs()
            log("CLIPBOARD \(tag) \(TextDelivery.shared.board.string(forType: .string)?.replacingOccurrences(of: "\n", with: " ⏎ ") ?? "-")")
        }
    }

    /// -TarnScreenAskHold N: leaves the box on screen so a screenshot can be taken.
    private func hold(_ name: String, log: (String) -> Void) async {
        let seconds = UserDefaults.standard.double(forKey: "TarnScreenAskHold")
        guard seconds > 0 else { return }
        log("WINDOW \(name) \(panel?.windowNumber ?? -1) frame=\(panel.map { NSStringFromRect($0.frame) } ?? "-")")
        try? await Task.sleep(for: .seconds(seconds))
    }

    /// The optional follow-up chip after something was written.
    private func runFollowUp(board: PasteboardBackup, log: (String) -> Void) async {
        guard let name = UserDefaults.standard.string(forKey: "TarnScreenAskFollowUp") else { return }
        if name == "again" {
            NSPasteboard.general.clearContents()
            deliverAgain()
            _ = await until(3) { NSPasteboard.general.string(forType: .string) != nil }
            board.noteOurs()
            log("CLIPBOARD again \(NSPasteboard.general.string(forType: .string)?.replacingOccurrences(of: "\n", with: " ⏎ ") ?? "-")")
            return
        }
        guard let a = TextAction(rawValue: name) else { log("ERROR unknown follow-up \(name)"); return }
        rewrite(a)
        await waitForAnswer()
        logResult("followup-\(name)", board: board, log: log)
        snapshot("panel-followup-\(name)", log: log)
    }

    /// After a circle in the overlay fixture: one action from the row.
    private func runAction(_ name: String, log: @escaping (String) -> Void) async {
        let board = PasteboardBackup()
        defer { board.restore() }
        log("INFO action \(name) captures=\(session.captures.count) panel=\(panel.map { NSStringFromRect($0.frame) } ?? "-")")
        snapshot("panel-circled", log: log)
        if name == "copy" || name == "csv" {
            let t0 = Date()
            if name == "copy" { copyText() } else { copyCSV() }
            _ = await until(10) { self.copied != nil || self.notice != nil || self.answering }
            if answering {
                // No grid found: the model reads the picture.
                await waitForAnswer()
                try? await Task.sleep(for: .seconds(0.3))
                log("INFO csv by the model")
                logResult(name, board: board, log: log)
            } else {
                board.noteOurs()
                log("COPIED \(copied?.title ?? "-") in \(Int(Date().timeIntervalSince(t0) * 1000))ms notice=\(notice ?? "-")")
                log("CLIPBOARD \(name) \(TextDelivery.shared.board.string(forType: .string)?.replacingOccurrences(of: "\n", with: " ⏎ ") ?? "-")")
            }
            try? await Task.sleep(for: .seconds(0.6))
        } else {
            if let a = TextAction(rawValue: name) { send(.action(a)) } else {
                log("ROUTE “\(name)” -> \(ActIntent.route(name, message: sense?.message ?? false)) message=\(sense?.message ?? false)")
                draft = name
                submit()
            }
            // Something typed may be one of the no-AI copies.
            _ = await until(3) { self.answering || self.copied != nil || self.notice != nil }
            await holdWorking(log)
            await waitForAnswer()
            try? await Task.sleep(for: .seconds(0.3))
            if let copied {
                board.noteOurs()
                log("COPIED \(copied.title)")
                log("CLIPBOARD \(name) \(TextDelivery.shared.board.string(forType: .string)?.replacingOccurrences(of: "\n", with: " ⏎ ") ?? "-")")
            } else {
                logResult(name, board: board, log: log)
            }
        }
        log("INFO stage=\(stage) mark=\(mark.isShown) box=\(boxFrame.map { NSStringFromRect($0) } ?? "-")")
        snapshot("panel-action-\(name)", log: log)
        await runFollowUp(board: board, log: log)
        await hold("panel", log: log)
        log("DONE")
    }

    /// What the box offers, and where it opened.
    private func logOptions(_ log: (String) -> Void) {
        let c = choices
        if let s = sense {
            log("SENSE readMs=\(senseMs) words=\(s.words) foreign=\(s.foreign ?? "-") table=\(s.table) message=\(s.message) post=\(s.post) code=\(s.code)")
        } else {
            log("SENSE not back yet (the box never waits for it)")
        }
        log("MARK shown=\(mark.isShown)")
        log("OPTIONS \(c.primary.map(label).joined(separator: " | ")) … \(c.more.map(label).joined(separator: ", ")) stage=\(stage) anchor=\(anchor) box=\(boxFrame.map { NSStringFromRect($0) } ?? "-")")
    }

    /// While the answer is being written for the person's app: one screenshot of the small line.
    private func holdWorking(_ log: @escaping (String) -> Void) async {
        guard UserDefaults.standard.double(forKey: "TarnScreenAskHold") > 0 else { return }
        if await until(60, { self.stage == .working && !(self.session.messages.last?.visibleText.isEmpty ?? true) }) {
            log("WINDOW working \(panel?.windowNumber ?? -1)")
        }
    }

    /// A press and release at one spot, sent to the overlay window like a real click.
    private func clickOverlay(at local: CGPoint) async {
        guard let w = overlay else { return }
        let at = CGPoint(x: local.x, y: w.frame.height - local.y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
                w.sendEvent(e)
            }
            try? await Task.sleep(for: .milliseconds(90))
        }
    }

    /// Write here in the overlay fixture: a click without a drag, then one write action.
    private func runWriteHere(_ raw: String, frame: ScreenFrame, log: @escaping (String) -> Void) async {
        let d = UserDefaults.standard
        guard let p = Self.point(raw) else { log("ERROR -TarnScreenAskClick wants \"x,y\""); return }
        let board = PasteboardBackup()
        defer { board.restore() }
        windowOverride = Self.rect(d.string(forKey: "TarnScreenAskWindow"))
        await clickOverlay(at: p)
        guard await until(3, { self.session.kind == .write && self.panel?.isVisible == true }) else {
            log("FAIL the click didn't open the write menu (overlay=\(overlay != nil), exit=\(lastOverlayExit ?? "-"))")
            return
        }
        try? await Task.sleep(for: .seconds(0.7))
        logOptions(log)
        log("INFO write region=\(lastWriteRegion.map { NSStringFromRect($0) } ?? "-") foundWindow=\(lastWriteFoundWindow) overlayExit=\(lastOverlayExit ?? "-") panel=\(panel.map { NSStringFromRect($0.frame) } ?? "-")")
        log("INFO picture=\(session.captures.first.map { Attachments.imageURL($0)?.path ?? "-" } ?? "none")")
        snapshot("write-menu", log: log)
        await hold("write-menu", log: log)
        let what = d.string(forKey: "TarnScreenAskWrite") ?? "reply"
        if let a = TextAction(rawValue: what) { send(.action(a)) } else { draft = what; submit() }
        _ = await until(5) { self.answering || self.notice != nil }
        await holdWorking(log)
        await waitForAnswer()
        try? await Task.sleep(for: .seconds(0.6))
        log("INFO stage=\(stage) mark=\(mark.isShown) notice=\(notice ?? "-") box=\(boxFrame.map { NSStringFromRect($0) } ?? "-")")
        if let context = session.messages.first?.attachments?.first(where: { $0.kind == .text }) {
            log("CONTEXT \(context.text.replacingOccurrences(of: "\n", with: " ⏎ ").prefix(600))")
        }
        logResult("write-\(what)", board: board, log: log)
        snapshot("write-result", log: log)
        await runFollowUp(board: board, log: log)
        await hold("write-result", log: log)
        log("DONE")
    }

    /// The quick bar with text on the clipboard, then one action or a typed request.
    private func runQuickBar(_ what: String, clipboard: String?, log: @escaping (String) -> Void) async {
        defer { NSApp.terminate(nil) }
        guard let model, model.activeModelId != nil else { log("ERROR no model installed"); return }
        let t0 = Date()
        do { try await model.ensureEngine() } catch { log("ERROR engine \(error.localizedDescription)"); return }
        log(String(format: "INFO engine ready in %.1fs", Date().timeIntervalSince(t0)))
        let board = PasteboardBackup()
        defer { board.restore() }
        if let clipboard {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(clipboard, forType: .string)
            board.noteOurs()
        }
        if let selected = UserDefaults.standard.string(forKey: "TarnQuickBarSelection") { openOnSelection(selected) } else { openQuickBar() }
        log("INFO copied text ticked when the box opened: \(useClip)")
        // -TarnQuickBarTick NO leaves "Copied text" as it opened (unticked); otherwise the script
        // ticks it, as a person does who wants the options to work on what they copied.
        if !onSelection, clipText != nil, UserDefaults.standard.object(forKey: "TarnQuickBarTick") == nil || UserDefaults.standard.bool(forKey: "TarnQuickBarTick") { useClip = true }
        try? await Task.sleep(for: .seconds(0.6))
        log("INFO options \(choices.primary.map(label).joined(separator: " | ")) onSelection=\(onSelection)")
        log("INFO quick open clip=\(clipText.map { "\(ReadText.words($0)) words" } ?? "none") useClip=\(useClip) panel=\(panel.map { NSStringFromRect($0.frame) } ?? "-") screen=\(NSScreen.main.map { NSStringFromRect($0.visibleFrame) } ?? "-")")
        snapshot("quick-open", log: log)
        await hold("quick-open", log: log)
        if let a = TextAction(rawValue: what) { send(.action(a)) } else { draft = what; submit() }
        await waitForAnswer()
        try? await Task.sleep(for: .seconds(0.3))
        log("INFO the copied text went along: \(clipSent)")
        logResult("quick-\(what)", board: board, log: log)
        snapshot("quick-result", log: log)
        await runFollowUp(board: board, log: log)
        await hold("quick-result", log: log)
        log("DONE")
    }

    /// -TarnQuickBarHotKey probe: can each shortcut in Settings be registered on this Mac?
    private func runHotKeyProbe(log: (String) -> Void) {
        for raw in QuickBarShortcut.choices {
            guard let s = QuickBarShortcut.parse(raw) else { log("FAIL parse \(raw)"); continue }
            let status = hotKey.register(s)
            log("HOTKEY \(raw) \(s.display) status=\(status) \(status == noErr ? "registered" : "refused")")
            hotKey.unregister()
        }
        log("DONE")
    }

    private func mouse(_ type: NSEvent.EventType, at local: CGPoint) {
        guard let w = overlay, let e = NSEvent.mouseEvent(with: type, location: CGPoint(x: local.x, y: w.frame.height - local.y), modifierFlags: [],
                                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                                          context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { return }
        w.sendEvent(e)
    }

    private func key() {
        guard let w = overlay, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: w.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a",
                                                        isARepeat: false, keyCode: 0) else { return }
        w.sendEvent(e)
    }

    /// -TarnScreenAskLook YES: the three boxes side by side over different backgrounds, in light
    /// and dark, for checking the glass. One window, behind everything, redrawn per look.
    private func runLookSheet(log: @escaping (String) -> Void) async {
        defer { NSApp.terminate(nil) }
        guard let model else { return }
        let busy = UserDefaults.standard.string(forKey: "TarnScreenAskFixture").flatMap { ScreenCapture.load(URL(fileURLWithPath: $0)) }
        // Three boxes in typical states: just circled, a reply written and copied, the quick bar with copied text.
        let ask = ScreenAskController(model: model)
        if let busy, let crop = busy.cropping(to: CGRect(x: 224, y: 368, width: 1632, height: 360)),
           let a = try? Attachments.image(ScreenCapture.png(crop), name: "Screen capture") {
            ask.session.add(a, mode: .fresh)
        }
        let write = ScreenAskController(model: model)
        write.session = ScreenAskSession(kind: .write)
        if let busy, let a = try? Attachments.image(ScreenCapture.png(busy), name: "Window") { write.session.add(a, mode: .fresh, kind: .write) }
        let q = write.session.submit("", instruction: WriteHere.instruction(.action(.fix)), label: "Fix")
        let answer = Message(id: newId(), role: .assistant, createdAt: Date(), blocks: [.text("Hi Priya,\n\nThanks for the heads up. Friday works for me, and I will bring the mockups.")], status: .done)
        write.session.appendAnswer(answer)
        write.toDeliver.insert(answer.id)
        write.deliveries[answer.id] = .copied
        _ = q
        let quick = ScreenAskController(model: model)
        quick.session = ScreenAskSession(kind: .quick)
        quick.clipText = "hey sam, i cant make it tomorow becuase my flight got moved. can we do thrusday instead?"
        quick.useClip = true

        let size = CGSize(width: 1500, height: 560)
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: 0, y: 200), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .normal
        let backgrounds: [(String, AnyView)] = [
            ("busy", busy.map { AnyView(Image(decorative: $0, scale: 2).resizable().aspectRatio(contentMode: .fill)) } ?? AnyView(Color.gray)),
            ("plain", AnyView(Color(nsColor: .windowBackgroundColor))),
            ("pixel", AnyView(PixelBackdrop())),
        ]
        for dark in [false, true] {
            for (name, bg) in backgrounds {
                if name == "pixel" && !dark { continue } // Pixel sky is always dark
                let content = ZStack(alignment: .topLeading) {
                    bg.frame(width: size.width, height: size.height).clipped()
                    HStack(alignment: .top, spacing: 28) {
                        AskPanelView().environment(ask).frame(width: 400, height: 222)
                        AskPanelView().environment(write).frame(width: 400, height: 460)
                        AskPanelView().environment(quick).frame(width: 540, height: 156)
                    }
                    .padding(30)
                }
                .frame(width: size.width, height: size.height)
                // Drawn as the key window would be: this window sits behind the person's, and
                // inactive controls are dimmed.
                .environment(\.controlActiveState, .key)
                window.contentView = NSHostingView(rootView: content)
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.orderBack(nil)
                try? await Task.sleep(for: .seconds(1.2))
                log("WINDOW look-\(dark ? "dark" : "light")-\(name) \(window.windowNumber)")
                try? await Task.sleep(for: .seconds(1.6))
            }
        }
        window.orderOut(nil)
        log("DONE")
    }

    /// -TarnScreenAskLetGo image.png: the let-go and key-press rules, each through the real
    /// overlay and its timer with a scripted ⌥⌘ (no model needed).
    private func runLetGo(_ fixture: String, log: @escaping (String) -> Void) async {
        defer { NSApp.terminate(nil) }
        guard let image = ScreenCapture.load(URL(fileURLWithPath: fixture)), let screen = NSScreen.main else { log("ERROR fixture"); return }
        let frame = ScreenFrame(image: image, screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
        let center = CGPoint(x: screen.frame.midX, y: screen.frame.midY)
        let local = CGPoint(x: screen.frame.width / 2, y: screen.frame.height / 2)
        var passed = 0, failed = 0
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            if ok { passed += 1 } else { failed += 1 }
            log("\(ok ? "PASS" : "FAIL") \(name): \(detail)")
        }
        func open(viaChord: Bool = true) async {
            close()
            pointerOverride = center
            simulatedMods = [.option, .command]
            showOverlay(frame, mode: .fresh, pointer: center, viaChord: viaChord)
            try? await Task.sleep(for: .seconds(0.4))
        }

        // 1. Let go without moving: the overlay stays (until 0.4.1 it closed).
        await open()
        let opened = overlay != nil
        simulatedMods = []
        try? await Task.sleep(for: .seconds(0.8))
        check("let go before moving keeps it", opened && overlay != nil, "opened=\(opened) still=\(overlay != nil) reason=\(lastOverlayExit ?? "-")")

        // 2. Let go while the screen is still being captured: it opens all the same.
        close()
        simulatedMods = []
        showOverlay(frame, mode: .fresh, pointer: center, viaChord: true)
        check("let go during the capture still shows it", overlay != nil, "overlay=\(overlay != nil)")

        // 2b. Never touched: it goes away by itself (after 10 seconds; 1 second here).
        close()
        untouchedOverride = 1
        simulatedMods = []
        pointerOverride = center
        showOverlay(frame, mode: .fresh, pointer: center, viaChord: true)
        let t = Date()
        let left = await until(3) { self.overlay == nil }
        check("untouched, it closes by itself", left && lastOverlayExit == "untouched" && Date().timeIntervalSince(t) > 0.9,
              "closed=\(left) after \(Int(Date().timeIntervalSince(t) * 1000)) ms, reason=\(lastOverlayExit ?? "-")")
        // 2c. Touched (the pointer moved): it does not.
        close()
        showOverlay(frame, mode: .fresh, pointer: center, viaChord: true)
        pointerOverride = CGPoint(x: center.x + 30, y: center.y)
        try? await Task.sleep(for: .seconds(1.6))
        check("once the pointer has moved, it stays", overlay != nil, "overlay=\(overlay != nil) reason=\(lastOverlayExit ?? "-")")
        untouchedOverride = nil

        // 2d. ⌥⌘ again while it is open closes it.
        await open()
        simulatedMods = []
        chord.onChord?(.fresh)
        let again = await until(1) { self.overlay == nil }
        check("⌥⌘ again closes it", again && lastOverlayExit == "chord again", "closed=\(again) reason=\(lastOverlayExit ?? "-")")

        // 3. Moved past the slop, then let go: it stays.
        await open()
        pointerOverride = CGPoint(x: center.x + 20, y: center.y)
        try? await Task.sleep(for: .seconds(0.1))
        simulatedMods = []
        try? await Task.sleep(for: .seconds(0.4))
        check("let go after moving keeps it", overlay != nil, "overlay=\(overlay != nil)")

        // 4. Start a circle while holding, let go mid-circle: the circle still selects.
        await open()
        let loop = (0...40).map { i -> CGPoint in
            let a = Double(i) / 40 * 2 * .pi * 1.05
            return CGPoint(x: local.x + cos(a) * 120, y: local.y + sin(a) * 80)
        }
        mouse(.leftMouseDown, at: loop[0])
        for (i, p) in loop.dropFirst().enumerated() {
            try? await Task.sleep(for: .milliseconds(15))
            mouse(.leftMouseDragged, at: p)
            if i == 5 { simulatedMods = [] }
        }
        mouse(.leftMouseUp, at: loop[loop.count - 1])
        let selectedOK = await until(2) { self.overlay == nil && self.session.captures.count == 1 && self.panel?.isVisible == true }
        check("letting go mid-circle still selects", selectedOK, "captures=\(session.captures.count) reason=\(lastOverlayExit ?? "-")")

        // 5. An ordinary key while nothing is drawn closes it.
        await open()
        key()
        let keyClosed = await until(1) { self.overlay == nil }
        check("a key press before drawing closes it", keyClosed && lastOverlayExit == "key", "reason=\(lastOverlayExit ?? "-")")

        // 6. A key press while drawing doesn't.
        await open()
        mouse(.leftMouseDown, at: loop[0])
        for p in loop.dropFirst().prefix(8) {
            try? await Task.sleep(for: .milliseconds(15))
            mouse(.leftMouseDragged, at: p)
        }
        key()
        try? await Task.sleep(for: .seconds(0.2))
        let survived = overlay != nil
        for p in loop.dropFirst(9) {
            try? await Task.sleep(for: .milliseconds(10))
            mouse(.leftMouseDragged, at: p)
        }
        mouse(.leftMouseUp, at: loop[loop.count - 1])
        let finished = await until(2) { self.overlay == nil && self.session.captures.count == 1 }
        check("a key press while drawing doesn't close it", survived && finished, "survived=\(survived) selected=\(finished)")

        // 7. A click while holding: the write menu.
        await open()
        await clickOverlay(at: local)
        let wrote = await until(2) { self.session.kind == .write && self.panel?.isVisible == true }
        check("a click without a drag opens write here", wrote, "kind=\(session.kind) reason=\(lastOverlayExit ?? "-") region=\(lastWriteRegion.map { NSStringFromRect($0) } ?? "-")")

        // 8. A drag of 3 points is still a click; one of 12 points is a stroke, not a click.
        await open()
        mouse(.leftMouseDown, at: local)
        mouse(.leftMouseDragged, at: CGPoint(x: local.x + 3, y: local.y))
        mouse(.leftMouseUp, at: CGPoint(x: local.x + 3, y: local.y))
        let jitterClick = await until(2) { self.session.kind == .write }
        check("3 points of jitter is a click", jitterClick, "kind=\(session.kind)")
        await open()
        mouse(.leftMouseDown, at: local)
        mouse(.leftMouseDragged, at: CGPoint(x: local.x + 6, y: local.y))
        mouse(.leftMouseUp, at: CGPoint(x: local.x + 6, y: local.y))
        try? await Task.sleep(for: .seconds(0.5))
        check("a 6-point drag is neither a click nor a circle", overlay != nil && session.kind == .ask, "overlay=\(overlay != nil) kind=\(session.kind)")

        // 9. Opened from the menu (no keys held): it stays too.
        await open(viaChord: false)
        simulatedMods = []
        try? await Task.sleep(for: .seconds(0.5))
        check("from the menu, no keys held, it stays", overlay != nil, "overlay=\(overlay != nil)")
        // The watch still runs often enough to notice a key press at once.
        for n in 1...3 {
            await open()
            exitTicks = 0
            let t0 = Date()
            try? await Task.sleep(for: .seconds(0.6))
            let rate = Double(exitTicks) / Date().timeIntervalSince(t0)
            check("the watch runs at least 25 times a second (run \(n))", rate > 25, String(format: "%.0f per second", rate))
        }
        await open(viaChord: false)
        check("the 30-second failsafe is unchanged", OverlayFailsafe.timeout == 30 && failsafe != nil, "timeout=\(OverlayFailsafe.timeout) armed=\(failsafe != nil)")
        close()
        simulatedMods = nil
        pointerOverride = nil
        log("SUMMARY \(passed) passed, \(failed) failed")
        log("DONE")
    }
}
#endif

#if DEBUG
// MARK: - Probe and the scripted screen demo (-TarnDemo screen)

extension ScreenAskController {
    /// -TarnScreenAskProbe YES: does this process have Screen Recording, and does a real capture
    /// work? Logs sizes only (never saves the picture), then quits.
    private func runProbe(log: @escaping (String) -> Void) async {
        defer { NSApp.terminate(nil) }
        let ok = CGPreflightScreenCaptureAccess()
        log("INFO probe screenRecording=\(ok) screens=\(NSScreen.screens.map { NSStringFromRect($0.frame) })")
        guard ok, let screen = NSScreen.screens.first else { log("DONE"); return }
        do {
            let f = try await ScreenCapture.capture(screen, excludingWindowNumbers: [])
            log("INFO probe capture ok \(f.image.width)x\(f.image.height) px, \(String(format: "%.2f", f.pixelsPerPoint)) px/pt")
        } catch {
            log("INFO probe capture failed: \(error.localizedDescription)")
        }
        log("DONE")
    }

    /// The demo for video/make_screen_demo.sh: everything real (ScreenCaptureKit capture, the
    /// overlay, the model's streamed answers, Continue in chat). Only the hand is scripted: the
    /// ⌥⌘ hold goes through ChordMonitor's state machine, the loop is mouse events sent to the
    /// overlay window (the same DragGesture the mouse drives), and the question is typed into
    /// the box letter by letter.
    ///
    ///   -TarnScreenDemoRegion1 "App Name|x,y,w,h"   what to circle first, in points from the top
    ///   -TarnScreenDemoRegion2 "App Name|x,y,w,h"   left of that app's front window
    ///   -TarnScreenDemoQ1 / -TarnScreenDemoQ2       the questions
    ///   -TarnScreenDemoFixture image.png            DRY RUN ONLY: a fixture instead of the screen;
    ///                                               regions are then "fixture|x,y,w,h" in screen points
    func runScreenDemo(model: AppModel, log: @escaping (String) -> Void, mark: @escaping (String) -> Void) async {
        let d = UserDefaults.standard
        mayPrompt = false
        takeFocus = true
        func fail(_ code: String, _ message: String) {
            log("ERROR \(code) \(message)")
            NSApp.terminate(nil)
        }
        let dryRun = d.string(forKey: "TarnScreenDemoFixture")
        let permitted = CGPreflightScreenCaptureAccess()
        log("INFO screenRecording=\(permitted) dryRun=\(dryRun != nil)")
        if let dryRun {
            guard let image = ScreenCapture.load(URL(fileURLWithPath: dryRun)), let screen = NSScreen.screens.first else { return fail("FIXTURE", "can't load \(dryRun)") }
            fixtureFrame = ScreenFrame(image: image, screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
            log("INFO DRY RUN: a fixture image stands in for the screen. This run is for testing only.")
        } else if !permitted {
            // Never fall back to a fixture: the demo must show the real capture.
            return fail("NO-SCREEN-RECORDING", "This Tarn build has no Screen Recording permission, so it can't capture what you circle.")
        }
        guard await waitReady(log) else { return fail("ENGINE", "the AI didn't start") }

        // Find what to circle. Real runs aim by reading the screen (on-device text recognition on
        // a real capture), so the loop lands on the content wherever the app put its window.
        guard let main = NSScreen.screens.first else { return fail("SCREEN", "no display") }
        func spec(_ key: String) -> (app: String, what: String)? {
            let parts = (d.string(forKey: key) ?? "").split(separator: "|", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }
        func region(_ s: (app: String, what: String)) async -> CGRect? {
            if s.app == "fixture" {
                let n = s.what.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                return n.count == 4 ? ScreenGeometry.toGlobal(CGRect(x: n[0], y: n[1], width: n[2], height: n[3]), screenFrame: main.frame) : nil
            }
            guard let win = Self.frontWindow(ofApp: s.app) else { log("INFO no window for \(s.app)"); return nil }
            guard let shot = try? await ScreenCapture.capture(main, excludingWindowNumbers: [panel?.windowNumber].compactMap { $0 }) else { return nil }
            let lines = Self.readText(shot).filter { win.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }
            guard let topLeft = Self.demoRegion(s.what, lines) else {
                log("INFO couldn't find the \(s.what) text in \(s.app); read: \(lines.map(\.text).prefix(40))")
                return nil
            }
            return CGRect(x: topLeft.minX, y: main.frame.maxY - topLeft.maxY, width: topLeft.width, height: topLeft.height)
        }
        guard let s1 = spec("TarnScreenDemoRegion1"), let s2 = spec("TarnScreenDemoRegion2") else { return fail("REGIONS", "TarnScreenDemoRegion1/2 missing") }
        let q1 = d.string(forKey: "TarnScreenDemoQ1") ?? "How much free space do I have?"
        let q2 = d.string(forKey: "TarnScreenDemoQ2") ?? "Is that enough to install this?"
        func box(_ name: String, _ r: CGRect?) {
            guard let r else { return }
            log(String(format: "BOX %@ %.1f %.1f %.1f %.1f", name, r.minX - main.frame.minX, main.frame.maxY - r.maxY, r.width, r.height))
        }
        box("screen", main.frame)

        // Tarn keeps running with no window; its own window comes back with Continue in chat.
        model.update { $0.screenAsk = true; $0.theme = .system }
        for w in NSApp.windows where w.identifier?.rawValue.hasPrefix("main") == true { w.close() }
        if dryRun == nil { await bringForward(s1.app, log: log) }
        guard let first = await region(s1) else { return fail("REGION1", "couldn't find what to circle in \(s1.app)") }
        box("target1", first)

        // The recorder starts, then writes "go".
        log("WAIT-RECORDER")
        let ack = Paths.data.appendingPathComponent("tour.ack")
        let started = Date()
        while Date().timeIntervalSince(started) < 30, (try? String(contentsOf: ack, encoding: .utf8))?.contains("go") != true {
            try? await Task.sleep(for: .milliseconds(100))
        }
        mark("start")
        try? await Task.sleep(for: .seconds(2.2))

        for (n, (question, mode)) in [(q1, CaptureMode.fresh), (q2, CaptureMode.append)].enumerated() {
            let beat = n + 1
            var target = first
            if beat == 2 {
                // The hand brings the second app forward (as a click on its window would), then aims.
                if dryRun == nil, s2.app != s1.app {
                    mark("raise2")
                    await bringForward(s2.app, log: log)
                    try? await Task.sleep(for: .seconds(0.8))
                }
                guard let r = await region(s2) else { return fail("REGION2", "couldn't find what to circle in \(s2.app)") }
                target = r
                box("target2", r)
            }
            let loop = Self.loopPath(around: target)
            pointerOverride = loop.first
            mark("chord\(beat)")
            chord.feed(mode == .append ? [.shift, .option, .command] : [.option, .command])
            guard await until(4, { self.overlay != nil }) else { return fail("OVERLAY", "the overlay didn't open (beat \(beat))") }
            mark("overlay\(beat)")
            try? await Task.sleep(for: .seconds(0.9))
            mark("draw\(beat)")
            // Keys up once the loop has started.
            await drawLoop(loop, seconds: 1.1) { self.chord.feed([]) }
            guard await until(3, { self.overlay == nil && self.panel?.isVisible == true }) else { return fail("PANEL", "no panel after the loop (beat \(beat))") }
            mark("panel\(beat)")
            box("sel\(beat)", lastSelection)
            try? await Task.sleep(for: .seconds(0.6))
            mark("type\(beat)")
            for ch in question {
                draft.append(ch)
                try? await Task.sleep(for: .milliseconds(Int.random(in: 38...62)))
            }
            try? await Task.sleep(for: .seconds(0.4))
            mark("send\(beat)")
            submit()
            _ = await until(60, { self.session.messages.last.map { $0.role == .assistant && !$0.visibleText.isEmpty } ?? false })
            mark("first\(beat)")
            await waitForAnswer()
            mark("done\(beat)")
            let answer = session.messages.last
            log("ANSWER\(beat) status=\(answer?.status?.rawValue ?? "?") ttft=\(lastTiming?.firstTokenMs ?? -1)ms total=\(lastTiming?.totalMs ?? -1)ms tokens=\(lastTiming?.tokens ?? 0)")
            log("TEXT\(beat) \(answer?.visibleText.replacingOccurrences(of: "\n", with: " ⏎ ") ?? "")")
            box("panel\(beat)", boxFrame ?? panel?.frame)
            if answer?.status != .done { return fail("ANSWER", "answer \(beat) didn't finish (\(answer?.error ?? "no error"))") }
            try? await Task.sleep(for: .seconds(beat == 1 ? 2.4 : 2.0))
        }

        mark("continue")
        continueInChat()
        guard await until(4, { NSApp.windows.contains { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible } }) else {
            return fail("CHAT", "the chat window didn't open")
        }
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible }) {
            let v = main.visibleFrame
            let size = CGSize(width: min(1180, v.width - 80), height: min(780, v.height - 40))
            w.setFrame(CGRect(x: v.midX - size.width / 2, y: v.midY - size.height / 2, width: size.width, height: size.height), display: true)
            // A real click on Continue in chat activates Tarn; a scripted one can't (macOS refuses to
            // activate an app without a user event), so float the window above the others for the
            // recording, as pinWindowForRecording does for the main demo.
            w.level = .floating
            w.orderFrontRegardless()
            box("chat", w.frame)
        }
        mark("chat")
        log("INFO chat=\(model.current?.title ?? "-") messages=\(model.current?.messages.count ?? 0)")
        try? await Task.sleep(for: .seconds(4.5))
        mark("end")
        model.update { $0.screenAsk = false }
        log("DONE")
        try? await Task.sleep(for: .seconds(1))
        NSApp.terminate(nil)
    }

    /// Brings an app to the front the way the Dock or a click would, through LaunchServices
    /// (`open -a`), which needs no Accessibility or Automation permission.
    private func bringForward(_ app: String, log: (String) -> Void) async {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", app]
        try? p.run()
        p.waitUntilExit()
        _ = await until(3) { NSWorkspace.shared.frontmostApplication?.localizedName == app }
        log("INFO frontmost=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "-")")
    }

    /// Text on a real capture, with each line's box in global points from the top left.
    static func readText(_ frame: ScreenFrame) -> [(text: String, box: CGRect)] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: frame.image, options: [:]).perform([request])
        let w = frame.screenFrame.width, h = frame.screenFrame.height
        return (request.results ?? []).compactMap { o in
            guard let t = o.topCandidates(1).first?.string else { return nil }
            let b = o.boundingBox
            return (t, CGRect(x: frame.screenFrame.minX + b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h))
        }
    }

    /// The demo's two targets, found by their text. Top-left global points.
    ///   disk:  Disk Utility's volume header through the Used / Other Volumes / Free figures
    ///   guide: the install guide's "BEFORE YOU INSTALL" box
    static func demoRegion(_ what: String, _ lines: [(text: String, box: CGRect)]) -> CGRect? {
        // Legends come back as "• Free" or "O Free" (the swatch read as a letter): for exact
        // matches, accept a short line whose last word is the label.
        func isLabel(_ t: String, _ s: String) -> Bool {
            let words = t.split(whereSeparator: \.isWhitespace)
            return words.count <= 2 && words.last.map(String.init) == s
        }
        func find(_ s: String, exact: Bool = false) -> [CGRect] {
            lines.filter { exact ? isLabel($0.text, s) : $0.text.localizedCaseInsensitiveContains(s) }.map(\.box)
        }
        switch what {
        case "disk":
            // The big header (tallest "Macintosh HD"), then the "Free" legend and the figure under it.
            guard let header = find("Macintosh HD").max(by: { $0.height < $1.height }),
                  let free = find("Free", exact: true).first else { return nil }
            let figures = lines.filter { $0.text.contains("GB") && $0.box.minY > free.maxY - 2 && $0.box.minY < free.maxY + 40 }.map(\.box)
            guard let freeValue = figures.min(by: { abs($0.minX - free.minX) < abs($1.minX - free.minX) }) else { return nil }
            let capacity = lines.filter { $0.text.contains("GB") && abs($0.box.midY - header.midY) < 40 && $0.box.minX > header.maxX }.map(\.box)
            let right = max(freeValue.maxX, free.maxX + 60, capacity.map(\.maxX).max() ?? 0) + 10
            // From the volume icon (left of the header) to the figures under the legend.
            return CGRect(x: header.minX - 82, y: header.minY - 14, width: right - (header.minX - 82), height: freeValue.maxY + 8 - (header.minY - 14))
        case "guide":
            guard let top = find("BEFORE YOU INSTALL").first, let bottom = find("Apple silicon").first else { return nil }
            return CGRect(x: top.minX - 18, y: top.minY - 14, width: bottom.maxX + 24 - (top.minX - 18), height: bottom.maxY + 14 - (top.minY - 14))
        default:
            return nil
        }
    }

    private func until(_ seconds: Double, _ condition: @escaping () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return condition()
    }

    /// The front on-screen window of an app, in global points from the top left of the main display.
    /// The window with this title of the app with this name (titles need Screen Recording).
    static func window(ofApp name: String, titled title: String) -> CGRect? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list where (w[kCGWindowOwnerName as String] as? String) == name && (w[kCGWindowName as String] as? String) == title {
            if let b = w[kCGWindowBounds as String] as? [String: Double], let rect = CGRect(dictionaryRepresentation: b as CFDictionary) { return rect }
        }
        return nil
    }

    static func frontWindow(ofApp name: String) -> CGRect? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list where (w[kCGWindowOwnerName as String] as? String) == name && (w[kCGWindowLayer as String] as? Int) == 0 {
            if let b = w[kCGWindowBounds as String] as? [String: Double], let rect = CGRect(dictionaryRepresentation: b as CFDictionary),
               rect.width > 200, rect.height > 150 { return rect }
        }
        return nil
    }

    /// A hand-drawn loop around a region: a rounded, slightly uneven lap that starts at the top
    /// left, runs clockwise and overshoots its start a little. Global AppKit points.
    static func loopPath(around r: CGRect, steps: Int = 96) -> [CGPoint] {
        let c = CGPoint(x: r.midX, y: r.midY)
        let a = r.width / 2 + 8, b = r.height / 2 + 8
        let start = 0.75 * Double.pi // top left, going clockwise (y up in AppKit)
        return (0...steps).map { i in
            let u = Double(i) / Double(steps)
            let t = start - u * 2 * Double.pi * 1.08
            let wobble = 1 + 0.025 * sin(u * 9) + 0.02 * u
            // A squircle keeps the loop close to the rectangle, so the crop stays tight.
            let cx = cos(t), sy = sin(t)
            let x = a * wobble * (cx < 0 ? -1 : 1) * pow(abs(cx), 0.55)
            let y = b * wobble * (sy < 0 ? -1 : 1) * pow(abs(sy), 0.55)
            return CGPoint(x: c.x + x, y: c.y + y)
        }
    }

    /// Mouse down, drags and up sent to the overlay window, so the loop goes through the same
    /// SwiftUI DragGesture as a real mouse.
    private func drawLoop(_ points: [CGPoint], seconds: Double, started: (() -> Void)? = nil) async {
        guard let w = overlay, let first = points.first, let last = points.last else { return }
        func event(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: CGPoint(x: p.x - w.frame.minX, y: p.y - w.frame.minY), modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
        }
        if let e = event(.leftMouseDown, first) { w.sendEvent(e) }
        let step = seconds / Double(max(1, points.count - 1))
        for (i, p) in points.dropFirst().enumerated() {
            try? await Task.sleep(for: .seconds(step))
            if let e = event(.leftMouseDragged, p) { w.sendEvent(e) }
            if i == 6 { started?() }
        }
        // The box opens where the hand let go.
        pointerOverride = last
        if let e = event(.leftMouseUp, last) { w.sendEvent(e) }
    }
}
#endif

#if DEBUG
// MARK: - The feature video (-TarnDemo features), one scene per launch

extension ScreenAskController {
    /// One take of video/make_feature_demo.sh. Everything Tarn does is real: the ScreenCaptureKit
    /// capture, the overlay, the box, the model's streamed answers, the Files window's plan, apply,
    /// undo and search, the menu bar menu. Only the hand is scripted: the ⌥⌘ hold goes through
    /// ChordMonitor's state machine, the loop and the click are mouse events sent to the overlay
    /// window, the one-click options are called as their buttons would call them, the quick bar is
    /// opened as ⌥Space would open it, and the "copied" text is put on the clipboard by the script
    /// (the clipboard is put back afterwards).
    ///
    ///   -TarnFeatureScene sky|circle|write|quick|files|menubar|calendar|reminders|connectors
    ///   -TarnFeatureFolder /path     files: the messy folder
    ///   -TarnFeatureClip "text"      quick: the copied text
    func runFeatureDemo(model: AppModel, log: @escaping (String) -> Void, mark: @escaping (String) -> Void) async {
        let d = UserDefaults.standard
        let scene = d.string(forKey: "TarnFeatureScene") ?? "sky"
        mayPrompt = false
        takeFocus = true
        func fail(_ code: String, _ message: String) {
            log("ERROR \(code) \(message)")
            NSApp.terminate(nil)
        }
        guard let main = NSScreen.screens.first else { return fail("SCREEN", "no display") }
        func box(_ name: String, _ r: CGRect?) {
            guard let r else { return }
            log(String(format: "BOX %@ %.1f %.1f %.1f %.1f", name, r.minX - main.frame.minX, main.frame.maxY - r.maxY, r.width, r.height))
        }
        box("screen", main.frame)
        box("visible", main.visibleFrame)
        log("INFO scene=\(scene) theme=\(model.settings.theme.rawValue) screenRecording=\(CGPreflightScreenCaptureAccess())")
        // Tarn keeps running if its window closes (as with ⌥⌘ on); the listener itself stays off
        // (mayPrompt is false), so the real keyboard can't start anything.
        model.update { $0.screenAsk = true }

        // Tarn's own window, in the Pixel sky look, fills the screen behind everything: the
        // backdrop for every scene (and it keeps the desktop out of the picture).
        let isMain = { (w: NSWindow) in w.identifier?.rawValue.hasPrefix("main") == true && w.isVisible }
        _ = await until(8) { NSApp.windows.contains(where: isMain) }
        try? await Task.sleep(for: .seconds(0.6))
        let backdrop = NSApp.windows.first(where: isMain)
        if let backdrop {
            backdrop.setFrame(main.visibleFrame, display: true)
            box("backdrop", backdrop.frame)
        }

        let needsModel = ["circle", "write", "quick", "files", "calendar", "reminders", "reply", "fix", "talk", "shelf"].contains(scene)
        // The typing scenes are real: Tarn types into the Demo Note window through macOS's
        // Accessibility, so the take needs that permission (a signed copy started with `open`).
        let typed = ["reply", "fix", "talk", "shelf"].contains(scene)
        if typed {
            log("INFO accessibility=\(AXIsProcessTrusted()) typeForMe=\(model.settings.typeForMe)")
            // -TarnSmartType fake: a dry run of the scene (keys logged, nothing typed).
            SmartDebug.fakeTypingIfAsked(log: log)
            guard AXIsProcessTrusted() || AX.forcedTrust == true else { return fail("ACCESS", "this build isn't allowed Accessibility, so it can't type into another app") }
            holdOpen = true
        }
        if needsModel {
            guard await waitReady(log) else { return fail("ENGINE", "the AI didn't start") }
        }
        let board = PasteboardBackup()

        // A window from video/propwin.swift (a plain text window, started by the script) to act on.
        var target: CGRect?
        if ["circle", "write", "quick", "reply", "fix", "talk"].contains(scene) {
            backdrop?.orderBack(nil)
            log("WANT-PROP")
            let propAck = Paths.data.appendingPathComponent("prop.ack")
            _ = await until(30) { FileManager.default.fileExists(atPath: propAck.path) }
            try? await Task.sleep(for: .seconds(1.0))
            backdrop?.orderBack(nil)
            // The reply scene has two windows: the message to circle, and the reply being written.
            guard let win = scene == "reply" ? Self.window(ofApp: "Demo Note", titled: "Message") : Self.frontWindow(ofApp: "Demo Note") else {
                board.restore(); return fail("PROP", "no Demo Note window")
            }
            if scene == "reply", let other = Self.window(ofApp: "Demo Note", titled: "Reply") {
                log(String(format: "BOX replywin %.1f %.1f %.1f %.1f", other.minX - main.frame.minX, other.minY, other.width, other.height))
            }
            log(String(format: "BOX propwin %.1f %.1f %.1f %.1f", win.minX - main.frame.minX, win.minY, win.width, win.height))
            guard let shot = try? await ScreenCapture.capture(main, excludingWindowNumbers: []) else { board.restore(); return fail("CAPTURE", "no capture") }
            // The text lines inside the window, below its title bar. Top-left global points.
            let lines = Self.readText(shot).filter { win.insetBy(dx: 4, dy: 0).contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) && $0.box.minY > win.minY + 34 }
            log("INFO read \(lines.map(\.text))")
            // The talk scene types into an empty window: nothing to aim at.
            if scene != "talk" {
                guard !lines.isEmpty else { board.restore(); return fail("TARGET", "no text in the Demo Note window") }
                let u = lines.map(\.box).reduce(lines[0].box) { $0.union($1) }
                let pick: CGRect
                if scene == "write" || scene == "fix" {
                    // The last line of text: the click goes just after its last word.
                    pick = lines.max { $0.box.maxY < $1.box.maxY }!.box
                } else {
                    pick = u.insetBy(dx: -10, dy: -10)
                }
                target = CGRect(x: pick.minX, y: main.frame.maxY - pick.maxY, width: pick.width, height: pick.height)
                box("target", target)
            }
        }

        var folder: URL?
        if scene == "files" {
            guard let files = model.files, let raw = d.string(forKey: "TarnFeatureFolder") else { return fail("FILES", "no folder") }
            let url = URL(fileURLWithPath: raw)
            folder = url
            files.show()
            _ = await until(5) { NSApp.windows.contains { $0.identifier?.rawValue == "files" && $0.isVisible } }
            if let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "files" }) {
                let v = main.visibleFrame
                let size = CGSize(width: min(980, v.width - 120), height: min(660, v.height - 80))
                w.setFrame(CGRect(x: v.midX - size.width / 2, y: v.midY - size.height / 2, width: size.width, height: size.height), display: true)
                w.orderFront(nil)
                box("files", w.frame)
            }
        }

        if typed, scene != "shelf" {
            // What Tarn types goes to the app in front: that has to be the Demo Note window.
            let note = NSWorkspace.shared.runningApplications.first { $0.localizedName == "Demo Note" }
            note?.activate()
            try? await Task.sleep(for: .seconds(0.6))
            log("INFO front=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "-")")
        }
        // The recorder starts, then writes "go".
        log("WAIT-RECORDER")
        let ack = Paths.data.appendingPathComponent("tour.ack")
        _ = await until(60) { (try? String(contentsOf: ack, encoding: .utf8))?.contains("go") == true }
        mark("start")
        try? await Task.sleep(for: .seconds(1.8))

        switch scene {
        case "circle":
            guard let target else { break }
            let loop = Self.loopPath(around: target)
            pointerOverride = loop.first
            mark("chord")
            chord.feed([.option, .command])
            guard await until(4, { self.overlay != nil }) else { board.restore(); return fail("OVERLAY", "the overlay didn't open") }
            mark("overlay")
            try? await Task.sleep(for: .seconds(0.9))
            mark("draw")
            await drawLoop(loop, seconds: 1.3) { self.chord.feed([]) }
            guard await until(3, { self.overlay == nil && self.panel?.isVisible == true }) else { board.restore(); return fail("PANEL", "no box after the loop") }
            mark("panel")
            box("sel", lastSelection)
            box("panel", boxFrame ?? panel?.frame)
            try? await Task.sleep(for: .seconds(1.8))
            await pickAndWait(.reply, board: board, log: log, mark: mark, box: box)
        case "write":
            guard let target else { break }
            let spot = CGPoint(x: target.maxX + 4, y: target.midY)
            pointerOverride = spot
            mark("chord")
            chord.feed([.option, .command])
            guard await until(4, { self.overlay != nil }) else { board.restore(); return fail("OVERLAY", "the overlay didn't open") }
            mark("overlay")
            try? await Task.sleep(for: .seconds(1.1))
            mark("click")
            await clickOverlay(at: CGPoint(x: spot.x - main.frame.minX, y: main.frame.maxY - spot.y))
            chord.feed([])
            guard await until(3, { self.session.kind == .write && self.panel?.isVisible == true }) else {
                board.restore(); return fail("PANEL", "the click didn't open the write box (exit=\(lastOverlayExit ?? "-"))")
            }
            mark("panel")
            box("spot", CGRect(x: spot.x - 2, y: spot.y - 2, width: 4, height: 4))
            box("panel", boxFrame ?? panel?.frame)
            log("INFO write region=\(lastWriteRegion.map { NSStringFromRect($0) } ?? "-") foundWindow=\(lastWriteFoundWindow)")
            try? await Task.sleep(for: .seconds(1.8))
            await pickAndWait(.fix, board: board, log: log, mark: mark, box: box)
        case "quick":
            let clip = d.string(forKey: "TarnFeatureClip") ?? ""
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(clip, forType: .string)
            board.noteOurs()
            mark("copied")
            try? await Task.sleep(for: .seconds(1.0))
            pointerOverride = CGPoint(x: main.frame.midX, y: main.frame.midY)
            mark("open")
            openQuickBar()
            guard await until(3, { self.panel?.isVisible == true }) else { board.restore(); return fail("PANEL", "the quick bar didn't open") }
            mark("panel")
            box("panel", boxFrame ?? panel?.frame)
            try? await Task.sleep(for: .seconds(2.0))
            await pickAndWait(.summarize, board: board, log: log, mark: mark, box: box)
        case "files":
            guard let files = model.files, let folder else { break }
            mark("plan")
            files.planTidy([folder])
            try? await Task.sleep(for: .milliseconds(300))
            _ = await until(240) { !files.tidyBusy }
            mark("planned")
            for r in files.rows {
                log("ROW \(r.source.lastPathComponent) -> \(r.folder.isEmpty ? "." : r.folder)/\(r.proposedName) \(r.include ? "" : "(unticked)")")
            }
            try? await Task.sleep(for: .seconds(4.5))
            mark("apply")
            let o = files.applyTidy()
            log("APPLY moved=\(o.moved) failed=\(o.failed) message=\(files.tidyMessage ?? "-")")
            try? await Task.sleep(for: .seconds(3.0))
            mark("undo")
            if let u = files.undoLastTidy() { log("UNDO restored=\(u.restored) missing=\(u.missing) message=\(files.tidyMessage ?? "-")") }
            try? await Task.sleep(for: .seconds(3.0))
        case "reply":
            // Circle a message; the box offers Reply first (it reads like a letter); the reply is
            // typed into the other window, where the cursor was.
            guard let target else { break }
            let loop = Self.loopPath(around: target)
            pointerOverride = loop.first
            mark("chord")
            chord.feed([.option, .command])
            guard await until(4, { self.overlay != nil }) else { board.restore(); return fail("OVERLAY", "the overlay didn't open") }
            mark("overlay")
            try? await Task.sleep(for: .seconds(0.9))
            mark("draw")
            await drawLoop(loop, seconds: 1.3) { self.chord.feed([]) }
            guard await until(3, { self.overlay == nil && self.panel?.isVisible == true }) else { board.restore(); return fail("PANEL", "no options after the loop") }
            mark("panel")
            try? await Task.sleep(for: .seconds(0.5))
            box("sel", lastSelection)
            box("panel", boxFrame)
            logOptions(log)
            guard choices.primary.first == .action(.reply) else { board.restore(); return fail("OPTIONS", "Reply wasn't offered first") }
            try? await Task.sleep(for: .seconds(1.5))
            guard await pickTyped(.action(.reply), log: log, mark: mark, box: box) else { board.restore(); return fail("TYPED", "the reply wasn't typed") }
        case "fix":
            // Click in the text box after a rough sentence; Fix goes over the person's own words.
            guard let target else { break }
            let spot = CGPoint(x: target.maxX + 4, y: target.midY)
            pointerOverride = spot
            mark("chord")
            chord.feed([.option, .command])
            guard await until(4, { self.overlay != nil }) else { board.restore(); return fail("OVERLAY", "the overlay didn't open") }
            mark("overlay")
            try? await Task.sleep(for: .seconds(1.1))
            mark("click")
            await clickOverlay(at: CGPoint(x: spot.x - main.frame.minX, y: main.frame.maxY - spot.y))
            chord.feed([])
            guard await until(3, { self.session.kind == .write && self.panel?.isVisible == true }) else {
                board.restore(); return fail("PANEL", "the click didn't open the options (exit=\(lastOverlayExit ?? "-"))")
            }
            mark("panel")
            try? await Task.sleep(for: .seconds(0.5))
            box("spot", CGRect(x: spot.x - 2, y: spot.y - 2, width: 4, height: 4))
            box("panel", boxFrame)
            logOptions(log)
            try? await Task.sleep(for: .seconds(1.5))
            guard await pickTyped(.action(.fix), log: log, mark: mark, box: box) else { board.restore(); return fail("TYPED", "the fix wasn't typed") }
        case "talk":
            // Hold ⌃⌥ and talk (a sound file plays in place of the microphone), let go: the clean
            // text is typed where the cursor is.
            guard let talk = model.talk, let path = d.string(forKey: "TarnTalkFile") else { break }
            guard await talk.demoScene(file: URL(fileURLWithPath: path), hold: { self.chord.feed($0) }, log: log, mark: mark, box: box) else {
                board.restore(); return fail("TALK", "what was said wasn't typed")
            }
        case "shelf":
            // Drag the files out of a Finder window (real mouse events, a real drag): the shelf
            // slides out, takes them, renames and organizes them.
            guard let shelf = model.shelf, let raw = d.string(forKey: "TarnFeatureFolder") else { break }
            backdrop?.orderBack(nil)
            guard await shelf.demoScene(folder: URL(fileURLWithPath: raw), screen: main, log: log, mark: mark, box: box) else {
                board.restore(); return fail("SHELF", "the shelf scene failed")
            }
        case "calendar", "reminders", "connectors":
            backdrop?.makeKeyAndOrderFront(nil)
            guard await model.demoChatScene(scene, mark: mark) else { board.restore(); return fail("CHAT", "the chat scene failed") }
        case "menubar":
            guard let bar = MenuBarController.current else { return fail("MENUBAR", "no menu bar icon") }
            box("menuicon", bar.demoIconFrame)
            try? await Task.sleep(for: .seconds(0.6))
            mark("menu")
            bar.demoOpenMenu(seconds: 4.5)
            mark("menu-closed")
            try? await Task.sleep(for: .seconds(1.0))
        default:
            // sky: the window as it is, for a few seconds.
            try? await Task.sleep(for: .seconds(4.0))
        }
        mark("end")
        board.restore()
        log("DONE")
        try? await Task.sleep(for: .seconds(1))
        NSApp.terminate(nil)
    }

    /// One of the options, as its button would choose it; Tarn writes, then types it into the
    /// app in front. False when it wasn't typed.
    private func pickTyped(_ choice: ActChoice, log: @escaping (String) -> Void, mark: (String) -> Void, box: (String, CGRect?) -> Void) async -> Bool {
        mark("pick")
        choose(choice)
        _ = await until(90, { self.session.messages.last.map { $0.role == .assistant && !$0.visibleText.isEmpty } ?? false })
        mark("first")
        box("panel-working", boxFrame)
        await waitForAnswer()
        _ = await until(4, { self.stage == .done || self.stage == .box })
        mark("done")
        try? await Task.sleep(for: .seconds(0.5))
        box("panel-done", boxFrame)
        let a = session.messages.last
        log("RESULT \(choice.id) status=\(a?.status?.rawValue ?? "?") stage=\(stage) total=\(lastTiming?.totalMs ?? -1)ms")
        log("TEXT \(choice.id) \(a?.visibleText.replacingOccurrences(of: "\n", with: " ⏎ ") ?? "")")
        let typed = a.flatMap { deliveries[$0.id] } == .typed
        if let last = TextDelivery.shared.last { log("TYPED placement=\(last.placement) in=\(targetName ?? "-")") }
        try? await Task.sleep(for: .seconds(4.0))
        return typed
    }

    /// One of the box's options, as its button would choose it, then the streamed answer.
    private func pickAndWait(_ action: TextAction, board: PasteboardBackup, log: @escaping (String) -> Void,
                             mark: (String) -> Void, box: (String, CGRect?) -> Void) async {
        mark("pick")
        send(.action(action))
        _ = await until(90, { self.session.messages.last.map { $0.role == .assistant && !$0.visibleText.isEmpty } ?? false })
        mark("first")
        await waitForAnswer()
        try? await Task.sleep(for: .seconds(0.3))
        mark("done")
        logResult(action.rawValue, board: board, log: log)
        box("panel-done", boxFrame ?? panel?.frame)
        try? await Task.sleep(for: .seconds(5.0))
    }
}
#endif
