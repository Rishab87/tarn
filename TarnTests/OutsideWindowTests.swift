import AppKit
import Foundation
import Testing
@testable import Tarn

@Suite("Screen ask on by default: the one-time switch-on")
struct ScreenAskDefaultTests {
    private func decode(_ json: String) throws -> AppSettings {
        try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
    }

    @Test func freshInstallIsOn() {
        var s = AppSettings()
        #expect(s.screenAsk)
        let changed = s.turnScreenAskOnOnce()
        #expect(changed)
        #expect(s.screenAsk && s.screenAskDefaultApplied)
    }

    /// 0.2.1 and earlier saved `false` for everyone who never touched the switch.
    @Test func olderVersionsSavedOffAndGetTurnedOn() throws {
        var s = try decode(#"{"onboarded":true,"screenAsk":false}"#)
        #expect(!s.screenAsk && !s.screenAskDefaultApplied)
        let changed = s.turnScreenAskOnOnce()
        #expect(changed)
        #expect(s.screenAsk && s.screenAskDefaultApplied)
    }

    @Test func olderVersionsAlreadyOnStayOn() throws {
        var s = try decode(#"{"onboarded":true,"screenAsk":true}"#)
        let changed = s.turnScreenAskOnOnce()
        #expect(changed)
        #expect(s.screenAsk && s.screenAskDefaultApplied)
    }

    @Test func turnedOffAfterTheSwitchOnStaysOff() throws {
        var s = try decode(#"{"onboarded":true,"screenAsk":false,"screenAskDefaultApplied":true}"#)
        let changed = s.turnScreenAskOnOnce()
        #expect(!changed)
        #expect(!s.screenAsk)
    }

    @Test func onAfterTheSwitchOnStaysOn() throws {
        var s = try decode(#"{"screenAsk":true,"screenAskDefaultApplied":true}"#)
        let changed = s.turnScreenAskOnOnce()
        #expect(!changed)
        #expect(s.screenAsk)
    }

    /// The whole life: an old file, the first launch of this version, the person switching it off,
    /// and every launch after that.
    @Test func runsOnceAcrossSavesAndLaunches() throws {
        var s = try decode(#"{"onboarded":true,"screenAsk":false}"#)
        let changed = s.turnScreenAskOnOnce()
        #expect(changed)
        s.screenAsk = false // the person turns it off in Settings
        for _ in 0..<3 {
            var relaunched = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
            let changed = relaunched.turnScreenAskOnOnce()
            #expect(!changed)
            #expect(!relaunched.screenAsk)
            s = relaunched
        }
    }

    @Test func aBrokenMarkerCountsAsNotRun() throws {
        var s = try decode(#"{"screenAsk":false,"screenAskDefaultApplied":"yes"}"#)
        let changed = s.turnScreenAskOnOnce()
        #expect(changed)
        #expect(s.screenAsk)
    }

    /// Tarn stays running without a window only once onboarding is done and something needs it.
    @MainActor @Test func keepsRunningWithoutAWindow() throws {
        try #require(ProcessInfo.processInfo.environment["TARN_DATA_DIR"] != nil)
        let model = AppModel()
        model.settings = AppSettings()
        #expect(!model.worksWithoutWindow) // onboarding: closing the window quits
        model.settings.onboarded = true
        #expect(model.worksWithoutWindow)
        model.settings.screenAsk = false
        #expect(model.worksWithoutWindow) // the quick bar shortcut still needs Tarn running
        model.settings.quickBar = false
        #expect(model.worksWithoutWindow) // ⌃⌥ to talk still needs Tarn running
        model.settings.talk = false
        #expect(model.worksWithoutWindow) // and so does the drop shelf
        model.settings.shelf = false
        #expect(!model.worksWithoutWindow)
    }

    @MainActor @Test func pausedIsNotListening() throws {
        try #require(ProcessInfo.processInfo.environment["TARN_DATA_DIR"] != nil)
        let model = AppModel()
        model.settings = AppSettings()
        model.settings.onboarded = true
        #expect(model.screenAskListening)
        model.screenAskPaused = true
        #expect(!model.screenAskListening)
        model.screenAskPaused = false
        model.settings.onboarded = false
        #expect(!model.screenAskListening)
    }
}

@Suite("Menu bar icon")
struct MenuBarTests {
    private func onboarded(_ change: (inout AppSettings) -> Void = { _ in }) -> AppSettings {
        var s = AppSettings()
        s.onboarded = true
        change(&s)
        return s
    }

    @Test func thePanelHangsUnderTheIconAndStaysOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let size = CGSize(width: 232, height: 210)
        // Under the icon, centred, a little below the menu bar.
        let icon = CGRect(x: 1131, y: 923, width: 38, height: 33)
        #expect(MenuBarPlacement.origin(anchor: icon, panel: size, screen: screen) == CGPoint(x: 1034, y: 707))
        // An icon at the right edge: the panel is pushed back inside the screen.
        let edge = CGRect(x: 1440, y: 923, width: 30, height: 33)
        let pushed: CGFloat = 1470 - 8 - 232
        #expect(MenuBarPlacement.origin(anchor: edge, panel: size, screen: screen).x == pushed)
        // A second display to the left of the main one (negative x): still inside that display.
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let far = CGRect(x: -1915, y: 1056, width: 30, height: 24)
        let o = MenuBarPlacement.origin(anchor: far, panel: size, screen: left)
        #expect(o == CGPoint(x: -1912, y: 840))
    }

    @Test func theMenu() {
        let e = MenuBarMenu.entries(settings: onboarded(), paused: false)
        #expect(e.map(\.title) == ["Ask Tarn…", "Tidy files…", "Pause ⌥⌘", "", "Open Tarn", "Settings…", "", "Quit Tarn"])
        #expect(e.map(\.action) == [.ask, .tidy, .pauseScreen, nil, .openTarn, .settings, nil, .quit])
        #expect(e[0].shortcut == "⌥Space")
        #expect(e.allSatisfy { $0.enabled })
    }

    @Test func pausedAndOff() {
        let paused = MenuBarMenu.entries(settings: onboarded(), paused: true)
        #expect(paused[2] == MenuBarMenu.Entry(title: "Resume ⌥⌘", action: .resumeScreen))
        let off = MenuBarMenu.entries(settings: onboarded { $0.screenAsk = false }, paused: false)
        #expect(off[2] == MenuBarMenu.Entry(title: "Turn On ⌥⌘", action: .turnOnScreen))
    }

    @Test func duringOnboardingOnlyOpenSettingsAndQuitWork() {
        let e = MenuBarMenu.entries(settings: AppSettings(), paused: false).filter { !$0.isSeparator }
        #expect(e.filter(\.enabled).map(\.action) == [.openTarn, .settings, .quit])
    }

    @Test func showsTheQuickBarShortcutOnlyWhenItIsOn() {
        let custom = MenuBarMenu.entries(settings: onboarded { $0.quickBarShortcut = "command+shift+k" }, paused: false)
        #expect(custom[0].shortcut == "⇧⌘K")
        let off = MenuBarMenu.entries(settings: onboarded { $0.quickBar = false }, paused: false)
        #expect(off[0].shortcut == "")
        let broken = MenuBarMenu.entries(settings: onboarded { $0.quickBarShortcut = "banana" }, paused: false)
        #expect(broken[0].shortcut == "")
    }

    @Test func readsShortcuts() {
        #expect(MenuBarShortcut("option+space")?.display == "⌥Space")
        #expect(MenuBarShortcut("option+space")?.key == " ")
        #expect(MenuBarShortcut("Ctrl + Option + T")?.display == "⌃⌥T")
        #expect(MenuBarShortcut("space") == nil) // a bare key is not a global shortcut
        #expect(MenuBarShortcut("hyper+k") == nil)
        #expect(MenuBarShortcut("option+command") == nil)
    }

    @MainActor @Test func theMarkIsATemplateImage() {
        let image = MenuBarController.markImage()
        #expect(image.isTemplate)
        #expect(image.size == NSSize(width: 18, height: 18))
    }
}

@Suite("Services menu: rewriting selected text")
struct TextServicesTests {
    /// A private pasteboard holding `text`, as the requesting app would hand it over.
    private func board(_ text: String) -> NSPasteboard {
        let b = NSPasteboard(name: NSPasteboard.Name("tarn-test-\(UUID().uuidString)"))
        b.clearContents()
        b.setString(text, forType: .string)
        return b
    }

    /// Calls the provider the way AppKit delivers a Services request: on the main thread from a
    /// run loop event, not from inside a block on the main dispatch queue.
    @MainActor
    private func callAsAppKitDoes(_ services: TextServices, _ pboard: NSPasteboard, _ key: String) async -> String? {
        await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
                MainActor.assumeIsolated {
                    var error: NSString?
                    services.rewrite(pboard, userData: key, error: &error)
                    done.resume(returning: error as String?)
                }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
    }

    /// A stand-in model: answers after a short wait on the main actor, as `oneShot` does.
    private static func answering(_ reply: String, after ms: Int = 150, seen: Seen? = nil) -> TextServices.Producer {
        { instruction, text, maxTokens in
            seen?.instruction = instruction
            seen?.text = text
            seen?.maxTokens = maxTokens
            return AsyncThrowingStream { c in
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(ms))
                    c.yield(String(reply.prefix(reply.count / 2)))
                    try? await Task.sleep(for: .milliseconds(ms))
                    c.yield(reply)
                    c.finish()
                }
            }
        }
    }

    final class Seen: @unchecked Sendable {
        var instruction = "", text = "", maxTokens = 0
    }

    @MainActor @Test func replacesTheSelectionWithTheAnswer() async {
        let seen = Seen()
        let services = TextServices(model: nil, produce: Self.answering("  I have attached the report.\n", seen: seen))
        var shown: [String] = []
        services.onFailure = { shown.append($0) }
        let b = board("\n  i has attach the reprot  \n")
        defer { b.releaseGlobally() }

        let error = await callAsAppKitDoes(services, b, "fix")

        #expect(error == nil)
        #expect(shown.isEmpty)
        // The answer, without the model's stray whitespace, inside the selection's own.
        #expect(b.string(forType: .string) == "\n  I have attached the report.  \n")
        // The text is inside the request, first, and the task after it (TextAction.rewrite).
        #expect(seen.instruction == TextAction.rewrite(.fix, of: "i has attach the reprot"))
        #expect(seen.text.isEmpty)
        #expect(seen.maxTokens == 256)
    }

    @MainActor @Test func everyServiceUsesItsSharedInstruction() async {
        for (key, action) in TextServices.actions {
            let seen = Seen()
            let services = TextServices(model: nil, produce: Self.answering("ok", after: 5, seen: seen))
            let b = board("Some text.")
            defer { b.releaseGlobally() }
            #expect(await callAsAppKitDoes(services, b, key) == nil)
            #expect(seen.instruction == TextAction.rewrite(action, of: "Some text."), "\(key)")
        }
    }

    /// No model installed (a fresh Tarn): the selection stays as it was, and Tarn says why.
    @MainActor @Test func withoutAModelTheTextIsLeftAlone() async throws {
        try #require(ProcessInfo.processInfo.environment["TARN_DATA_DIR"] != nil)
        let model = AppModel()
        model.booted = true
        model.licensing.noteOwnedBefore()
        try #require(model.activeModelId == nil)
        let services = TextServices(model: model)
        var shown: [String] = []
        services.onFailure = { shown.append($0) }
        let b = board("Leave me be.")
        defer { b.releaseGlobally() }

        let error = await callAsAppKitDoes(services, b, "shorter")

        #expect(error?.contains("no AI model") == true)
        #expect(shown == [error ?? ""])
        #expect(b.string(forType: .string) == "Leave me be.")
    }

    @MainActor @Test func aFailingEngineLeavesTheTextAlone() async {
        let services = TextServices(model: nil) { _, _, _ in
            AsyncThrowingStream { $0.finish(throwing: ToolFailure("The AI engine didn’t start.")) }
        }
        var shown: [String] = []
        services.onFailure = { shown.append($0) }
        let b = board("Keep this.")
        defer { b.releaseGlobally() }
        let error = await callAsAppKitDoes(services, b, "formal")
        #expect(error == "Tarn couldn’t rewrite that: The AI engine didn’t start.")
        #expect(shown.count == 1)
        #expect(b.string(forType: .string) == "Keep this.")
    }

    /// "Tarn: Ask…" opens the box on the selection and hands nothing back, so the other app's
    /// text is untouched until the person says what to do with it.
    @MainActor @Test func askOpensTheBoxOnTheSelectionAndLeavesTheTextAlone() {
        let services = TextServices(model: nil, produce: Self.answering("never"))
        var opened: [String] = []
        var shown: [String] = []
        services.onAsk = { opened.append($0) }
        services.onFailure = { shown.append($0) }
        let b = board("\n  see you at nine tomorow  \n")
        defer { b.releaseGlobally() }
        var error: NSString?
        services.ask(b, userData: nil, error: &error)
        #expect(error == nil && shown.isEmpty)
        #expect(opened == ["see you at nine tomorow"])
        #expect(b.string(forType: .string) == "\n  see you at nine tomorow  \n")
        // Nothing selected: no box, and the reason goes back to the app.
        let blank = board("  \n")
        defer { blank.releaseGlobally() }
        services.ask(blank, userData: nil, error: &error)
        #expect((error as String?)?.contains("Select some text") == true)
        #expect(opened.count == 1)
        // More than fits: said in Tarn's window, and no box.
        let long = board(String(repeating: "word ", count: 3000))
        defer { long.releaseGlobally() }
        services.ask(long, userData: nil, error: &error)
        #expect(opened.count == 1 && shown.count == 1)
    }

    @MainActor @Test func emptyOrUnknownRequestsFailAtOnce() async {
        let services = TextServices(model: nil, produce: Self.answering("never"))
        services.onFailure = { _ in }
        let blank = board("   \n")
        defer { blank.releaseGlobally() }
        #expect(await callAsAppKitDoes(services, blank, "fix")?.contains("Select some text") == true)
        #expect(blank.string(forType: .string) == "   \n")
        let b = board("Hello")
        defer { b.releaseGlobally() }
        #expect(await callAsAppKitDoes(services, b, "explode") != nil)
        #expect(b.string(forType: .string) == "Hello")
    }

    /// A model that never answers: Tarn gives up by its own deadline, before the requesting app's
    /// NSTimeout, and leaves the text alone.
    @MainActor @Test func givesUpAtTheDeadline() async {
        let services = TextServices(model: nil, produce: Self.answering("late", after: 5_000))
        services.deadline = 0.6
        services.onFailure = { _ in }
        let b = board("Wait for it.")
        defer { b.releaseGlobally() }
        let start = Date()
        let error = await callAsAppKitDoes(services, b, "friendly")
        #expect(error?.contains("too long") == true)
        #expect(Date().timeIntervalSince(start) < 3)
        #expect(b.string(forType: .string) == "Wait for it.")
    }

    /// Called from inside a main-queue block, main-actor work can't run while the provider waits.
    /// It must notice and fail within a second, not freeze for the whole deadline.
    @MainActor @Test func neverHangsWhenTheMainQueueCantDrain() {
        let services = TextServices(model: nil, produce: Self.answering("unreachable", after: 10))
        services.onFailure = { _ in }
        let start = Date()
        let result = services.run("fix", text: "Hello there")
        #expect(Date().timeIntervalSince(start) < 2)
        if case .success = result { Issue.record("expected a failure from inside a main-queue block") }
    }

    @Test func tidiesTheAnswer() {
        #expect(TextServices.clean("\n<text>\nFixed.\n</text>\n") == "Fixed.")
        #expect(TextServices.clean("  Fixed.  ") == "Fixed.")
        #expect(TextServices.reattach("B", around: "  a\n") == "  B\n")
        #expect(TextServices.reattach("B", around: "a") == "B")
        #expect(TextServices.reattach("B", around: "   ") == "B")
    }

    /// The services macOS reads from Info.plist match the provider's actions.
    @Test func declaredInInfoPlist() throws {
        let list = try #require(Bundle.main.object(forInfoDictionaryKey: "NSServices") as? [[String: Any]])
        let names = list.compactMap { ($0["NSMenuItem"] as? [String: String])?["default"] }
        #expect(names == ["Tarn: Fix", "Tarn: Ask…", "Tarn: Shorter", "Tarn: More formal", "Tarn: Friendlier", "Tarn: Translate"])
        for s in list {
            #expect(s["NSPortName"] as? String == "Tarn")
            #expect(s["NSSendTypes"] as? [String] == ["public.utf8-plain-text"])
            if s["NSMessage"] as? String == "ask" {
                // Opens the box and hands nothing back: the other app never waits for it.
                #expect(s["NSReturnTypes"] == nil && s["NSTimeout"] == nil)
                continue
            }
            #expect(s["NSMessage"] as? String == "rewrite")
            #expect(TextServices.actions[s["NSUserData"] as? String ?? ""] != nil)
            #expect(s["NSReturnTypes"] as? [String] == ["public.utf8-plain-text"])
            #expect(Int(s["NSTimeout"] as? String ?? "") ?? 0 > 50_000)
        }
        #expect(TextServices.instancesRespond(to: NSSelectorFromString("ask:userData:error:")))
        #expect(TextServices.instancesRespond(to: NSSelectorFromString("rewrite:userData:error:")))
    }
}

@Suite("Asking for Screen Recording")
struct ScreenRecordingAskTests {
    /// The intro card: only on the launch that switched ⌥⌘ on for an existing install, with the
    /// feature still on and the permission missing, and never twice.
    @Test func introShowsOnceForExistingUsersWhoNeedIt() {
        func shows(_ switched: Bool = true, onboarded: Bool = true, on: Bool = true, granted: Bool = false, shown: Bool = false) -> Bool {
            ScreenAskIntro.shows(switchedOnThisLaunch: switched, onboarded: onboarded, screenAsk: on, granted: granted, alreadyShown: shown)
        }
        #expect(shows())
        #expect(!shows(false))              // not the launch that switched it on
        #expect(!shows(onboarded: false))   // a new person: onboarding asks instead
        #expect(!shows(on: false))          // switched off
        #expect(!shows(granted: true))      // nothing to ask
        #expect(!shows(shown: true))        // already shown once
    }

    /// The whole upgrade: the old file, the first launch (card), then every later launch (no card).
    @Test func introAcrossLaunches() throws {
        var s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"onboarded":true,"screenAsk":false}"#.utf8))
        let switched = s.turnScreenAskOnOnce()
        #expect(ScreenAskIntro.shows(switchedOnThisLaunch: switched, onboarded: s.onboarded, screenAsk: s.screenAsk, granted: false, alreadyShown: s.screenAskIntroShown))
        s.screenAskIntroShown = true
        var next = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        let again = next.turnScreenAskOnOnce()
        #expect(!ScreenAskIntro.shows(switchedOnThisLaunch: again, onboarded: next.onboarded, screenAsk: next.screenAsk, granted: false, alreadyShown: next.screenAskIntroShown))
    }

    /// A new person: the switch-on runs during their first (onboarding) launch, so no card ever.
    @Test func newPeopleNeverSeeTheIntro() {
        var s = AppSettings()
        let switched = s.turnScreenAskOnOnce()
        #expect(!ScreenAskIntro.shows(switchedOnThisLaunch: switched, onboarded: s.onboarded, screenAsk: s.screenAsk, granted: false, alreadyShown: false))
    }

    @MainActor @Test func introHidesDuringOnboardingOrWhenSwitchedOff() throws {
        try #require(ProcessInfo.processInfo.environment["TARN_DATA_DIR"] != nil)
        let model = AppModel()
        model.settings = AppSettings()
        model.screenAskIntroOpen = true
        #expect(!model.showsScreenAskIntro)
        model.settings.onboarded = true
        #expect(model.showsScreenAskIntro)
        model.settings.screenAsk = false
        #expect(!model.showsScreenAskIntro)
    }

    @Test func whatAllowDoes() {
        #expect(ScreenRecordingAccess.action(asked: false, granted: false) == .askMacOS)
        #expect(ScreenRecordingAccess.action(asked: true, granted: false) == .openSettings)
        #expect(ScreenRecordingAccess.action(asked: true, granted: true) == .none)
        #expect(ScreenRecordingAccess.action(asked: false, granted: true) == .none)
    }

    /// First press: macOS's own dialog, remembered. Every later press, this launch or the next:
    /// System Settings, because macOS won't show its dialog again.
    @MainActor @Test func allowAsksOnceThenOpensSettings() {
        var saved = false
        var log: [String] = []
        func make() -> ScreenRecordingAccess {
            let a = ScreenRecordingAccess(forced: nil)
            a.check = { false }
            a.askMacOS = { log.append("ask") }
            a.openSettings = { log.append("settings") }
            a.saveAsked = { saved = $0 }
            a.loadAsked = { saved }
            a.refresh()
            return a
        }
        let a = make()
        #expect(a.buttonTitle == "Allow")
        a.allow()
        #expect(log == ["ask"])
        #expect(saved && a.asked)
        #expect(a.buttonTitle == "Open Settings")
        a.allow()
        a.allow()
        #expect(log == ["ask", "settings", "settings"])
        // The next launch remembers.
        let b = make()
        #expect(b.asked)
        b.allow()
        #expect(log.last == "settings" && log.filter { $0 == "ask" }.count == 1)
    }

    @MainActor @Test func grantedMeansNothingToDo() {
        var granted = false
        var log: [String] = []
        let a = ScreenRecordingAccess(forced: nil)
        a.check = { granted }
        a.askMacOS = { log.append("ask") }
        a.openSettings = { log.append("settings") }
        a.refresh()
        #expect(!a.granted)
        granted = true // switched on in System Settings; the next poll sees it
        a.refresh()
        #expect(a.granted)
        a.allow()
        #expect(log.isEmpty)
    }

    /// Holding ⌥⌘ before pressing Allow asks macOS through the capture; the button must then
    /// open System Settings rather than ask again into silence.
    @MainActor @Test func aChordUsesUpTheDialog() {
        var log: [String] = []
        let a = ScreenRecordingAccess(forced: nil)
        a.check = { false }
        a.askMacOS = { log.append("ask") }
        a.openSettings = { log.append("settings") }
        a.refresh()
        a.noteAsked()
        a.allow()
        #expect(log == ["settings"])
    }

    @Test func decodesTheNewFields() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"screenRecordingAsked":true,"screenAskIntroShown":true}"#.utf8))
        #expect(s.screenRecordingAsked && s.screenAskIntroShown)
        let d = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!d.screenRecordingAsked && !d.screenAskIntroShown)
    }
}
