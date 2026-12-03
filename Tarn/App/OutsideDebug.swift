#if DEBUG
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
        let url = URL(fileURLWithPath: path)
        guard let file = try? AVAudioFile(forReading: url) else { log("ERROR can't read \(path)"); return }
        let seconds = Double(file.length) / file.fileFormat.sampleRate
        if d.object(forKey: "TarnTalkClean") != nil { model.update { $0.talkClean = d.bool(forKey: "TarnTalkClean") } }
        if model.settings.talkClean {
            let t0 = Date()
            do { try await model.ensureEngine() } catch { log("ERROR engine \(error.localizedDescription)"); return }
            log(String(format: "INFO engine ready in %.1fs", Date().timeIntervalSince(t0)))
        }
        soundFile = url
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
        try? await Task.sleep(for: .seconds(seconds * 0.6))
        log("HEARD-SO-FAR \(words)")
        try? await Task.sleep(for: .seconds(seconds * 0.4 + 0.5))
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
            await shot("plan")
            applyTidy()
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
