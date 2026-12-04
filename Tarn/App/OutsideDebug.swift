#if DEBUG

/// -TarnWatch YES: one line per thing the person does with ⌥⌘ and the notch, appended to
/// watch.log in the data folder, so a hands-on check can be followed from outside.
enum Watch {
    private static let on = UserDefaults.standard.bool(forKey: "TarnWatch")
    private static let t0 = Date()
    static func note(_ line: String) {
        guard on, let dir = ProcessInfo.processInfo.environment["TARN_DATA_DIR"] else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("watch.log")
        let text = String(format: "%7.2f  %@\n", Date().timeIntervalSince(t0), line)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close() }
        else { try? Data(text.utf8).write(to: url) }
    }
}
import AppKit
import AVFoundation
import ApplicationServices

// Debug hooks for typing in place, hold to talk and the drop shelf (scripted runs; nothing here
// ships in Release). Their windows sit behind the person's own; `screencapture -x -l <id>` still
// captures them (the log prints `WINDOW <name> <id>`).
//
//   -TarnAccessCheck YES            Logs what macOS allows this build (Accessibility, Screen
//                                   Recording, Microphone) and quits.
//   -TarnSmartType fake             As if Accessibility were allowed: the keys Tarn would press are
//                                   logged (KEY ⌘V) instead of pressed, on a clipboard of its own.
//       -TarnSmartField "text"      What the text box holds; -TarnSmartSelected "part" is selected.
//   -TarnTalk speech.aiff           Hold ⌃⌥ (a scripted hand) while the sound file plays in place
//                                   of the microphone, let go, clean, type. Logs HEARD and TYPED.
//       -TarnTalkClean NO           Types what was heard as it is.
//   -TarnShelf tidy|summarize|table -TarnShelfFiles /folder-or-file[,more]
//                                   The shelf slides out, takes the files as a drop, runs the
//                                   action (tidy also applies and undoes), logs the result.
//       -TarnShelfHold 3            Seconds each state stays up for a screenshot.
//       -TarnShelfFront YES         Shows it in front (for a recording).
enum SmartDebug {
    @MainActor
    static func fakeTypingIfAsked(log: @escaping (String) -> Void) {
        let d = UserDefaults.standard
        guard d.string(forKey: "TarnSmartType") == "fake" else { return }
        AX.forcedTrust = true
        Keys.recorder = { log("KEY \($0)") }
        let delivery = TextDelivery.shared
        delivery.activates = false
        delivery.board = NSPasteboard.withUniqueName()
        var field: FocusedField?
        if let text = d.string(forKey: "TarnSmartField") {
            let picked = d.string(forKey: "TarnSmartSelected") ?? ""
            let at = picked.isEmpty ? NSRange(location: (text as NSString).length, length: 0) : (text as NSString).range(of: picked)
            field = FocusedField(pid: ProcessInfo.processInfo.processIdentifier, element: AXUIElementCreateSystemWide(), role: "AXTextArea",
                                 value: text, selectedText: picked, selection: at, frame: nil, canSelect: false)
        }
        delivery.assume(target: .current, field: field)
        // The scripted scenes ask which field has the keyboard as they go: they get this one.
        // -TarnSmartNoField YES: nothing had the keyboard, so Tarn has to find where to type.
        if d.bool(forKey: "TarnSmartNoField") { return }
        delivery.standIn = field ?? FocusedField(pid: ProcessInfo.processInfo.processIdentifier, element: AXUIElementCreateSystemWide(), role: "AXTextArea",
                                                 value: nil, selectedText: "", selection: nil, frame: nil, canSelect: false)
    }

    /// -TarnTypeCheck 3600: waits (up to that many seconds) until macOS allows this build
    /// Accessibility, then types for real into the Demo Note window the script opens, and checks
    /// each step through the window's own text: typing at the cursor, replacing everything, undo,
    /// replacing a selection, reading through the clipboard, and that a text box is recognised.
    /// Logs CHECK lines (PASS or FAIL) and quits.
    @MainActor
    static func typeCheck(model: AppModel, log: @escaping (String) -> Void) -> Bool {
        let d = UserDefaults.standard
        guard d.object(forKey: "TarnTypeCheck") != nil else { return false }
        let limit = max(5, d.double(forKey: "TarnTypeCheck"))
        Task { @MainActor in
            defer {
                log("DONE")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
            }
            log("WAITING accessibility=\(AXIsProcessTrusted()) microphone=\(MicrophoneAccess.shared.state)")
            let t0 = Date()
            while !AXIsProcessTrusted(), Date().timeIntervalSince(t0) < limit { try? await Task.sleep(for: .seconds(1)) }
            guard AXIsProcessTrusted() else { log("TIMEOUT Accessibility was not allowed"); return }
            MicrophoneAccess.shared.refresh()
            log(String(format: "GRANTED after %.0fs microphone=%@", Date().timeIntervalSince(t0), "\(MicrophoneAccess.shared.state)"))
            // The card is done with: put Tarn's window away so the check doesn't sit under it.
            model.markTypeIntroShown()
            for w in NSApp.windows where AppModel.isMainWindow(w) { w.orderBack(nil) }
            log("WANT-PROP")
            let ack = Paths.data.appendingPathComponent("prop.ack")
            guard await until(40, { FileManager.default.fileExists(atPath: ack.path) }) else { log("ERROR no Demo Note window"); return }
            try? await Task.sleep(for: .seconds(1.2))
            guard let note = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == "Demo Note" }) else { log("ERROR Demo Note isn't running"); return }
            // The person has just been in System Settings: the check waits until its own window
            // is the one in front (Tarn types only into the app in front).
            var front = false
            for i in 0..<90 {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == note.processIdentifier { front = true; break }
                note.activate(options: [.activateAllWindows])
                if i == 6 { log("NOTE click the “Typing check” window to bring it to the front") }
                try? await Task.sleep(for: .seconds(1))
            }
            guard front else { log("CHECK front FAIL: the Typing check window never came to the front"); return }
            try? await Task.sleep(for: .seconds(0.6))
            let delivery = TextDelivery.shared
            let board = NSPasteboard.general
            let keep = ClipboardKeep(board)
            defer { keep.restore(ifStill: nil, to: board) }
            board.clearContents()
            board.setString("the person's own clipboard", forType: .string)
            delivery.rememberFrontApp()
            guard let field = await delivery.settledField(within: 2) else { log("CHECK field FAIL: macOS described no text field in Demo Note"); return }
            let start = field.value ?? ""
            log("CHECK field PASS role=\(field.role) chars=\((start as NSString).length) cursor=\(field.selection.map { "\($0.location)" } ?? "-") canSelect=\(field.canSelect) frame=\(field.frame.map { NSStringFromRect($0) } ?? "-")")
            func value() -> String { field.refreshed()?.value ?? "<none>" }
            func check(_ name: String, _ ok: Bool, _ detail: String = "") { log("CHECK \(name) \(ok ? "PASS" : "FAIL")\(detail.isEmpty ? "" : " " + detail)") }

            var outcome = await delivery.deliver(" Typed by Tarn.", type: true)
            check("type-at-cursor", outcome == .typed && value() == start + " Typed by Tarn.", "now=\(value().suffix(40))")
            check("clipboard-back", board.string(forType: .string) == "the person's own clipboard")
            await delivery.undo()
            try? await Task.sleep(for: .milliseconds(250))
            check("undo", value() == start, "now=\(value().suffix(30))")

            outcome = await delivery.deliver("Everything replaced.", type: true, placement: .overAll)
            check("replace-all", outcome == .typed && value() == "Everything replaced.", "now=\(value().prefix(40))")
            await delivery.refreshField()
            outcome = await delivery.retype("Replaced again, shorter.")
            check("rewrite-replaces-it", outcome == .typed && value() == "Replaced again, shorter.", "now=\(value().prefix(40))")
            await delivery.undo()
            try? await Task.sleep(for: .milliseconds(250))
            check("undo-brings-back-the-original", value() == start, "now=\(value().suffix(30))")

            // A selection: the first word.
            let word = (start as NSString).range(of: start.split(separator: " ").first.map(String.init) ?? "")
            if word.length > 0, AX.select(field.element, word) {
                try? await Task.sleep(for: .milliseconds(150))
                await delivery.refreshField()
                let picked = delivery.field?.selectedText ?? ""
                outcome = await delivery.deliver("CHANGED", type: true, placement: .overSelection)
                check("replace-selection", outcome == .typed && value() == (start as NSString).replacingCharacters(in: word, with: "CHANGED"), "selected=\(picked) now=\(value().prefix(30))")
                await delivery.undo()
                try? await Task.sleep(for: .milliseconds(250))
            } else {
                check("replace-selection", false, "couldn't select a word")
            }
            // One paragraph of a longer text, selected by Tarn.
            let para = FieldScope.paragraph(in: start, at: (start as NSString).length)
            outcome = await delivery.deliver("LAST PARAGRAPH", type: true, placement: .overRange(para))
            check("replace-one-paragraph", outcome == .typed && value() == (start as NSString).replacingCharacters(in: para, with: "LAST PARAGRAPH"), "now=\(value().suffix(30))")
            await delivery.undo()
            try? await Task.sleep(for: .milliseconds(250))

            // Reading through the clipboard, as for an app that doesn't describe its field.
            AX.select(field.element, NSRange(location: (start as NSString).length, length: 0))
            let probed = await delivery.probe()
            check("read-through-clipboard", probed?.text == start, "got=\(probed?.text.suffix(30) ?? "nil")")
            check("clipboard-back-after-reading", board.string(forType: .string) == "the person's own clipboard")
            if let f = field.frame {
                check("text-box-recognised", FocusedField.takesText(at: CGPoint(x: f.midX, y: f.midY), pid: note.processIdentifier))
            }
            check("left-as-found", value() == start, "now=\(value().suffix(30))")
        }
        return true
    }

    @MainActor
    static func accessCheck(log: @escaping (String) -> Void) -> Bool {
        guard UserDefaults.standard.bool(forKey: "TarnAccessCheck") else { return false }
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        log("ACCESS accessibility=\(AXIsProcessTrusted()) postEvents=\(CGPreflightPostEventAccess()) screenRecording=\(CGPreflightScreenCaptureAccess()) microphone=\(mic == .authorized ? "granted" : mic == .notDetermined ? "notAsked" : "refused")")
        log("DONE")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
        return true
    }

    /// -TarnComposerProbe YES: for every app with a window open, asks Accessibility where a reply
    /// would go (the message box) and whether the app describes its text fields. Reads only:
    /// nothing is clicked, typed or brought forward. Logs one PROBE line per app and quits.
    @MainActor
    static func composerProbe(log: @escaping (String) -> Void) -> Bool {
        guard UserDefaults.standard.bool(forKey: "TarnComposerProbe") else { return false }
        Task { @MainActor in
            log("INFO accessibility=\(AXIsProcessTrusted())")
            for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                // Twice: an Electron app builds its description only after it is first asked.
                _ = FocusedField.composer(in: app.processIdentifier)
                try? await Task.sleep(for: .milliseconds(700))
                let t0 = Date()
                let spot = FocusedField.composer(in: app.processIdentifier)
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                let focus = FocusedField.focused(in: app.processIdentifier)
                let reply = TextDelivery.replyOpens.contains(app.bundleIdentifier ?? "") ? " (Reply opens one)" : ""
                log("PROBE \(app.localizedName ?? "?") [\(app.bundleIdentifier ?? "-")] messageBox=\(spot.map { "\(Int($0.x)),\(Int($0.y))" } ?? "none")\(reply) in \(ms)ms focusedField=\(focus.map { "\($0.role) value=\($0.value == nil ? "hidden" : "readable") canSelect=\($0.canSelect)" } ?? "none")")
            }
            log("DONE")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
        }
        return true
    }

    /// -TarnFieldProbe YES: for every app with a window open, times the question Tarn asks when
    /// ⌥⌘ or ⌃⌥ goes down ("which text field has the keyboard?"), first the way 0.4.0 asked it
    /// (macOS's own long waits) and then with Tarn's limits. Reads only: nothing is clicked,
    /// typed or brought forward. Logs one FIELD line per app and quits.
    @MainActor
    static func fieldProbe(log: @escaping (String) -> Void) -> Bool {
        guard UserDefaults.standard.bool(forKey: "TarnFieldProbe") else { return false }
        Task { @MainActor in
            log("INFO accessibility=\(AXIsProcessTrusted())")
            let system = AXUIElementCreateSystemWide()
            for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                let pid = app.processIdentifier
                func time(_ work: @escaping () -> FocusedField?) async -> (Int, FocusedField?) {
                    let t0 = Date()
                    let f = await AX.background(within: 30, work)
                    return (Int(Date().timeIntervalSince(t0) * 1000), f)
                }
                // As 0.4.0 did: no limit of Tarn's on each question but the app's own 0.35 s.
                AXUIElementSetMessagingTimeout(system, 0)
                let old = await time {
                    let a = AXUIElementCreateApplication(pid)
                    AXUIElementSetMessagingTimeout(a, 0.35)
                    guard let e = AX.element(a, kAXFocusedUIElementAttribute) else { FocusedField.wakeAccessibility(a); return nil }
                    AXUIElementSetMessagingTimeout(e, 0)
                    let role = AX.string(e, kAXRoleAttribute) ?? ""
                    _ = AX.string(e, kAXSubroleAttribute)
                    let selection = AX.range(e, kAXSelectedTextRangeAttribute)
                    guard FocusedField.textRoles.contains(role) || selection != nil else { return nil }
                    return FocusedField(pid: pid, element: e, role: role, value: AX.string(e, kAXValueAttribute), selectedText: AX.string(e, kAXSelectedTextAttribute) ?? "",
                                        selection: selection, frame: AX.frame(e), canSelect: AX.settable(e, kAXSelectedTextRangeAttribute))
                }
                AX.boundWaits()
                let new = await time { FocusedField.focused(in: pid) }
                let again = await time { FocusedField.focused(in: pid) }
                log("FIELD \(app.localizedName ?? "?") [\(app.bundleIdentifier ?? "-")] asIn040=\(old.0)ms (twice before the overlay: \(old.0 * 2)ms) now=\(new.0)ms again=\(again.0)ms, off the main thread; field=\(again.1.map { "\($0.role) chars=\((($0.value ?? "") as NSString).length)" } ?? "none")")
            }
            log("DONE")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
        }
        return true
    }

    static func until(_ seconds: Double, _ condition: @MainActor () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(60))
        }
        return await condition()
    }
}

extension TalkController {
    func debugAutomation(model: AppModel, log: @escaping (String) -> Void) -> Bool {
        let d = UserDefaults.standard
        guard let path = d.string(forKey: "TarnTalk") else { return false }
        SmartDebug.fakeTypingIfAsked(log: log)
        Task { await runTalk(path, model: model, log: log) }
        return true
    }

    private func runTalk(_ path: String, model: AppModel, log: @escaping (String) -> Void) async {
        defer { NSApp.terminate(nil) }
        let d = UserDefaults.standard
        // "mic": the real microphone, held open for -TarnTalkSeconds (default 4).
        let live = path == "mic"
        let url = URL(fileURLWithPath: path)
        var seconds = d.double(forKey: "TarnTalkSeconds") > 0 ? d.double(forKey: "TarnTalkSeconds") : 4
        if !live {
            guard let file = try? AVAudioFile(forReading: url) else { log("ERROR can't read \(path)"); return }
            seconds = Double(file.length) / file.fileFormat.sampleRate
        }
        if d.object(forKey: "TarnTalkClean") != nil { model.update { $0.talkClean = d.bool(forKey: "TarnTalkClean") } }
        if model.settings.talkClean {
            let t0 = Date()
            do { try await model.ensureEngine() } catch { log("ERROR engine \(error.localizedDescription)"); return }
            log(String(format: "INFO engine ready in %.1fs", Date().timeIntervalSince(t0)))
        }
        soundFile = live ? nil : url
        if live { log("INFO microphone=\(MicrophoneAccess.shared.state)") }
        quietWindows = !d.bool(forKey: "TarnTalkFront")
        let hold = d.double(forKey: "TarnTalkHold")
        // In a fake-typing run the app in front stays the one set up for it.
        let fake = d.string(forKey: "TarnSmartType") == "fake"
        let kept = (TextDelivery.shared.target, TextDelivery.shared.field)
        log(String(format: "INFO talking for %.1fs", seconds))
        let t0 = Date()
        model.screenAsk?.feedKeys([.control, .option])
        guard await SmartDebug.until(2, { self.phase == .listening }) else { log("FAIL holding ⌃⌥ didn't start listening (phase=\(phase))"); return }
        if fake { TextDelivery.shared.assume(target: kept.0, field: kept.1) }
        log(String(format: "INFO listening after %.0f ms", Date().timeIntervalSince(t0) * 1000))
        log("WINDOW talk-listening \(windowNumber ?? -1)")
        var loudest: Float = 0
        let end = Date().addingTimeInterval(seconds + 0.5)
        var said = false
        while Date() < end {
            loudest = max(loudest, levels.max() ?? 0)
            if !said, Date() > end.addingTimeInterval(-(seconds + 0.5) * 0.4) {
                said = true
                log("HEARD-SO-FAR \(words)")
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        log(String(format: "INFO loudest level %.2f", loudest))
        let released = Date()
        model.screenAsk?.feedKeys([])
        if await SmartDebug.until(3, { self.phase == .cleaning }) { log("WINDOW talk-cleaning \(windowNumber ?? -1)") }
        _ = await SmartDebug.until(60) {
            switch self.phase {
            case .typed, .copied, .note, .idle: true
            default: false
            }
        }
        log(String(format: "INFO finished %.2fs after letting go, phase=%@", Date().timeIntervalSince(released), "\(phase)"))
        if let r = lastRun {
            log("HEARD \(r.heard)")
            log("TYPED \(r.typed)")
            log("RUN cleaned=\(r.cleaned) outcome=\(r.outcome.map { "\($0)" } ?? "-") listenMs=\(r.listenMs) cleanMs=\(r.cleanMs)")
        }
        log("WINDOW talk-done \(windowNumber ?? -1)")
        if hold > 0 { try? await Task.sleep(for: .seconds(hold)) }
        log("DONE")
        try? await Task.sleep(for: .seconds(0.4))
    }
}

extension TalkController {
    /// The feature video's talk scene. `hold` presses and lets go of the keys as a scripted hand.
    func demoScene(file: URL, hold: (ChordDetector.Mods) -> Void, log: @escaping (String) -> Void,
                   mark: (String) -> Void, box: (String, CGRect?) -> Void) async -> Bool {
        guard let audio = try? AVAudioFile(forReading: file) else { log("ERROR can't read \(file.path)"); return false }
        let seconds = Double(audio.length) / audio.fileFormat.sampleRate
        soundFile = file
        mark("talk")
        hold([.control, .option])
        guard await SmartDebug.until(3, { self.phase == .listening }) else { log("ERROR ⌃⌥ didn't start listening"); return false }
        mark("listening")
        try? await Task.sleep(for: .seconds(0.6))
        box("pill", pillFrame)
        try? await Task.sleep(for: .seconds(seconds))
        mark("release")
        hold([])
        _ = await SmartDebug.until(60) {
            switch self.phase {
            case .typed, .copied, .note, .idle: true
            default: false
            }
        }
        mark("typed")
        if let r = lastRun {
            log("HEARD \(r.heard)")
            log("TEXT talk \(r.typed)")
            log("RESULT talk cleaned=\(r.cleaned) outcome=\(r.outcome.map { "\($0)" } ?? "-") cleanMs=\(r.cleanMs)")
        }
        try? await Task.sleep(for: .seconds(3.5))
        return lastRun?.outcome == .typed
    }
}

extension ShelfController {
    /// The feature video's shelf scene: a Finder window on `folder`, its files selected and dragged
    /// with real mouse events to the shelf, then Rename & organize and Apply. Needs Accessibility
    /// (to press keys and move the mouse). -TarnShelfDrag fake skips the drag (the files arrive
    /// on the shelf as a drop would bring them).
    func demoScene(folder: URL, screen: NSScreen, log: @escaping (String) -> Void, mark: (String) -> Void, box: (String, CGRect?) -> Void) async -> Bool {
        let v = screen.visibleFrame, top = screen.frame.maxY
        // A recording doesn't show the notch (it is hardware): the take draws it, as a person sees it.
        showNotchForRecording(on: screen)
        log("INFO notch=\(notch.map { NSStringFromSize($0) } ?? "none (glass shelf under the menu bar)")")
        NSWorkspace.shared.open(folder)
        try? await Task.sleep(for: .seconds(1.6))
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { return false }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        finder.activate()
        try? await Task.sleep(for: .seconds(0.5))
        guard let window = AX.element(app, kAXFocusedWindowAttribute) ?? (AX.value(app, kAXWindowsAttribute) as? [AXUIElement])?.first else {
            log("ERROR no Finder window")
            return false
        }
        // A known place and size: lower middle of the screen, clear of the shelf (Quartz points).
        var origin = CGPoint(x: v.midX - 380, y: top - v.maxY + 190)
        var size = CGSize(width: 760, height: 430)
        if let p = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, p) }
        if let s = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, s) }
        try? await Task.sleep(for: .seconds(0.8))
        let frame = AX.frame(window) ?? CGRect(origin: origin, size: size)
        box("finder", CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height))
        // One of the files in the window: the first thing under a grid of points that names a file.
        var item: CGPoint?
        scan: for y in stride(from: frame.minY + 96, to: frame.maxY - 36, by: 18) {
            for x in stride(from: frame.minX + 190, to: frame.maxX - 30, by: 26) where Self.isFile(app, CGPoint(x: x, y: y)) {
                item = CGPoint(x: x, y: y)
                break scan
            }
        }
        log("INFO finder window=\(NSStringFromRect(frame)) item=\(item.map { NSStringFromPoint($0) } ?? "none")")
        let fake = UserDefaults.standard.string(forKey: "TarnShelfDrag") == "fake" || item == nil
        mark("select")
        // Select everything in the folder, as someone clearing a mess would.
        Keys.press(Keys.a)
        try? await Task.sleep(for: .seconds(1.0))
        mark("drag")
        if fake {
            dragBegan()
            try? await Task.sleep(for: .seconds(1.2))
            dropped([folder])
        } else if let item {
            // The waiting shelf's middle: just under the notch (or under the menu bar), centred.
            let target = CGPoint(x: screen.frame.midX, y: notch.map { $0.height + 24 } ?? top - v.maxY + 8 + 23)
            let source = CGEventSource(stateID: .combinedSessionState)
            func post(_ type: CGEventType, _ p: CGPoint) {
                let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
                e?.flags = []
                e?.post(tap: .cghidEventTap)
            }
            post(.mouseMoved, item)
            try? await Task.sleep(for: .milliseconds(250))
            post(.leftMouseDown, item)
            try? await Task.sleep(for: .milliseconds(320))
            // A hand's path: a small start, then an eased sweep up to the shelf.
            let steps = 84
            for i in 1...steps {
                let t = Double(i) / Double(steps)
                let ease = t * t * (3 - 2 * t)
                post(.leftMouseDragged, CGPoint(x: item.x + (target.x - item.x) * ease, y: item.y + (target.y - item.y) * ease))
                try? await Task.sleep(for: .milliseconds(i < 8 ? 30 : 16))
                if i == 30 { mark("shelf") }
            }
            // Over the shelf: a moment for it to light up.
            for i in 0..<36 {
                post(.leftMouseDragged, CGPoint(x: target.x + (i % 2 == 0 ? 0.5 : -0.5), y: target.y))
                try? await Task.sleep(for: .milliseconds(22))
            }
            post(.leftMouseUp, target)
        }
        guard await SmartDebug.until(4, { self.phase == .choose }) else {
            log("ERROR the files didn't reach the shelf (phase=\(phase))")
            return false
        }
        mark("drop")
        try? await Task.sleep(for: .seconds(0.7))
        box("shelf", boxOnScreen(screen))
        try? await Task.sleep(for: .seconds(1.4))
        mark("pick")
        run(.tidy)
        try? await Task.sleep(for: .seconds(0.6))
        _ = await SmartDebug.until(240) { !self.busy }
        mark("planned")
        for r in files?.rows ?? [] {
            log("ROW \(r.source.lastPathComponent) -> \(r.folder.isEmpty ? "." : r.folder)/\(r.proposedName)\(r.include ? "" : " (unticked)")")
        }
        guard case .tidied = phase else { log("ERROR the files weren't tidied (phase=\(phase))"); return false }
        for c in changes { log("ROW \(c.from) -> \(c.to)") }
        log("APPLY \(phase)")
        box("shelf-plan", boxOnScreen(screen))
        try? await Task.sleep(for: .seconds(5.0))
        mark("applied")
        // Leave no Finder window behind.
        finder.activate()
        try? await Task.sleep(for: .milliseconds(300))
        Keys.press(Keys.w)
        return true
    }

    /// True when the thing at a point in Finder's window stands for a file.
    static func isFile(_ app: AXUIElement, _ p: CGPoint) -> Bool {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(p.x), Float(p.y), &hit) == .success, var e = hit else { return false }
        for _ in 0..<3 {
            let role = AX.string(e, kAXRoleAttribute) ?? ""
            if role == "AXWindow" || role == "AXScrollArea" || role == "AXSplitGroup" || role == "AXToolbar" { return false }
            if AX.string(e, "AXFilename") != nil || AX.value(e, kAXURLAttribute) != nil { return true }
            guard let parent = AX.element(e, kAXParentAttribute) else { return false }
            e = parent
        }
        return false
    }

    /// Roughly where the shelf is on screen (its window's upper part), for the video's camera.
    func boxOnScreen(_ screen: NSScreen) -> CGRect {
        let top = notch == nil ? screen.visibleFrame.maxY : screen.frame.maxY
        return CGRect(x: screen.frame.midX - 250, y: top - 330, width: 500, height: 330)
    }
}

extension ShelfController {
    func debugAutomation(model: AppModel, log: @escaping (String) -> Void) -> Bool {
        let d = UserDefaults.standard
        guard let what = d.string(forKey: "TarnShelf") else { return false }
        Task { await runShelf(what, model: model, log: log) }
        return true
    }

    private func runShelf(_ what: String, model: AppModel, log: @escaping (String) -> Void) async {
        defer { NSApp.terminate(nil) }
        let d = UserDefaults.standard
        let urls = (d.string(forKey: "TarnShelfFiles") ?? "").split(separator: ",").map { URL(fileURLWithPath: String($0)) }
        guard !urls.isEmpty else { log("ERROR -TarnShelfFiles wants a folder or files"); return }
        quietWindows = !d.bool(forKey: "TarnShelfFront")
        log("INFO notch=\(NSScreen.screens.first.flatMap { Shelf.notch(screen: $0.frame, left: $0.auxiliaryTopLeftArea, right: $0.auxiliaryTopRightArea, safeTop: $0.safeAreaInsets.top) }.map { NSStringFromRect($0) } ?? "none") taken=\(Shelf.notchTaken(Self.windowsOnScreen(), notch: CGRect(x: 645, y: 0, width: 179, height: 32), ownPid: ProcessInfo.processInfo.processIdentifier))")
        let hold = max(0.2, d.double(forKey: "TarnShelfHold"))
        func shot(_ name: String) async {
            try? await Task.sleep(for: .seconds(0.7))
            log("WINDOW shelf-\(name) \(windowNumber ?? -1)")
            try? await Task.sleep(for: .seconds(hold))
        }
        if model.activeModelId != nil {
            let t0 = Date()
            do { try await model.ensureEngine() } catch { log("ERROR engine \(error.localizedDescription)"); return }
            log(String(format: "INFO engine ready in %.1fs", Date().timeIntervalSince(t0)))
        }
        dragBegan()
        await shot("waiting")
        targeted = true
        await shot("over")
        dropped(urls)
        await shot("choose")
        guard let action = ShelfAction(rawValue: what) else { log("DONE"); return }
        let t0 = Date()
        run(action)
        try? await Task.sleep(for: .seconds(1.2))
        log("WINDOW shelf-working \(windowNumber ?? -1)")
        _ = await SmartDebug.until(300) { !self.busy }
        log(String(format: "INFO %@ took %.1fs phase=%@", what, Date().timeIntervalSince(t0), "\(phase)"))
        switch action {
        case .tidy:
            for r in files?.rows ?? [] {
                log("ROW \(r.source.lastPathComponent) -> \(r.folder.isEmpty ? "." : r.folder)/\(r.proposedName)\(r.include ? "" : " (unticked)")")
            }
            for c in changes { log("ROW \(c.from) -> \(c.to)") }
            log("APPLY phase=\(phase)")
            await shot("tidied")
            undoTidy()
            log("UNDO phase=\(phase)")
            await shot("undone")
        case .summarize, .table:
            log("ANSWER \(answer.replacingOccurrences(of: "\n", with: " ⏎ "))")
            if action == .table { log("CLIPBOARD \(NSPasteboard.general.string(forType: .string)?.replacingOccurrences(of: "\n", with: " ⏎ ") ?? "-")") }
            await shot("result")
        }
        log("DONE")
        try? await Task.sleep(for: .seconds(0.4))
    }
}
#endif
