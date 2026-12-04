import AppKit
import ApplicationServices
import Vision

/// Shared groundwork for the things Tarn does outside its chat window: reading the text in a
/// picture, getting one piece of writing from the model, and handing the result back to the app
/// the person was working in.

// MARK: - Reading text in a picture

enum TextRecognition {
    /// The text in a picture, top to bottom, read on this Mac by Apple's Vision framework. Exact
    /// where the picture is clear, and far quicker than asking the model to read pixels. Empty
    /// when there is no text.
    static func read(_ image: CGImage) async -> String {
        await withCheckedContinuation { (done: CheckedContinuation<String, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.automaticallyDetectsLanguage = true
                do {
                    try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                } catch {
                    done.resume(returning: "")
                    return
                }
                done.resume(returning: lines(request.results ?? []))
            }
        }
    }

    /// A quick look at a picture, to choose what to offer: the fast recogniser on a smaller copy.
    /// Rough (it misses small print and scripts other than Latin) and several times quicker than
    /// `read`, which still runs for the text itself. The box must not wait for the careful read:
    /// measured on a busy 16 GB Mac it took over 0.45 s even for a small circle.
    static func glance(_ image: CGImage) async -> String {
        await withCheckedContinuation { (done: CheckedContinuation<String, Never>) in
            DispatchQueue.global(qos: .userInteractive).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .fast
                request.usesLanguageCorrection = false
                do {
                    try VNImageRequestHandler(cgImage: smaller(image, longestSide: 1600), options: [:]).perform([request])
                } catch {
                    done.resume(returning: "")
                    return
                }
                done.resume(returning: lines(request.results ?? []))
            }
        }
    }

    /// The picture scaled down so its longer side is at most `longestSide` pixels (itself if it
    /// already is, or if it can't be redrawn).
    static func smaller(_ image: CGImage, longestSide: Int) -> CGImage {
        let longest = max(image.width, image.height)
        guard longest > longestSide else { return image }
        let k = Double(longestSide) / Double(longest)
        let w = max(1, Int(Double(image.width) * k)), h = max(1, Int(Double(image.height) * k))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    /// Vision returns pieces of text with their boxes (origin bottom-left, 0…1). Pieces whose
    /// boxes overlap vertically are one line, read left to right; lines are read top to bottom.
    static func lines(_ found: [VNRecognizedTextObservation]) -> String {
        let pieces = found.compactMap { o in o.topCandidates(1).first.map { (box: o.boundingBox, text: $0.string) } }
            .sorted { $0.box.midY > $1.box.midY }
        var rows: [[(box: CGRect, text: String)]] = []
        for piece in pieces {
            if let last = rows.last?.first, abs(last.box.midY - piece.box.midY) < min(last.box.height, piece.box.height) * 0.5 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") }.joined(separator: "\n")
    }
}

// MARK: - Handing text back

/// Gets text Tarn wrote into the app the person was working in.
///
/// With "Type for me" (Settings, on) and the Accessibility permission macOS requires for it, Tarn
/// puts the text in itself: at the cursor, or over the person's own text when it rewrote that.
/// It does so the way the person would, by pasting, so the app's own ⌘Z takes it back; the
/// clipboard is borrowed for a moment and put back exactly. Without the permission the text goes
/// on the clipboard and that app gets the keyboard back, so one ⌘V drops it where the cursor was.
/// macOS gives an app no other way to type into another app.
@MainActor
final class TextDelivery {
    static let shared = TextDelivery()

    enum Outcome: Equatable { case typed, copied }

    /// The app the person was in when they called Tarn. Results go back to it.
    private(set) var target: NSRunningApplication?
    /// The field with the keyboard in that app, when Accessibility is allowed and the app says.
    private(set) var field: FocusedField?
    /// What Tarn typed last and where, so a rewrite can go over it and Undo can take it back.
    private(set) var last: (text: String, placement: Placement)?
    /// The clipboard Tarn borrows (tests use one of their own).
    var board: NSPasteboard = .general
    /// Tests leave the app in front alone.
    var activates = true

    /// Call when Tarn is summoned, before any of its own windows take the keyboard.
    /// Notes the app in front, at once, and starts reading its text field in the background.
    /// Asking another app about its text field can take seconds (a browser, an Electron app),
    /// so nothing here waits for it: `field` fills in when the app has answered, and
    /// `settledField` waits a moment for it where a decision needs it.
    func rememberFrontApp() {
        let front = NSWorkspace.shared.frontmostApplication
        guard let front, front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        target = front
        last = nil
        field = standIn
        if standIn == nil { readField() } else { reading = nil }
    }

    /// The read of the field that is under way (or the last one finished).
    private var reading: Task<FocusedField?, Never>?
    private var readCount = 0
    /// How long the last read of a field took, in milliseconds (Debug runs log it).
    private(set) var lastFieldReadMs = 0

    @discardableResult
    private func readField() -> Task<FocusedField?, Never>? {
        guard let pid = target?.processIdentifier else { return nil }
        readCount += 1
        let n = readCount
        let t0 = Date()
        let task = Task { [weak self] () -> FocusedField? in
            let f = await AX.background(within: 1.2) { FocusedField.focused(in: pid) }
            guard let self, self.readCount == n else { return f }
            self.field = f
            self.lastFieldReadMs = Int(Date().timeIntervalSince(t0) * 1000)
            return f
        }
        reading = task
        return task
    }

    /// The field, after giving a read that is under way up to `seconds` to finish.
    func settledField(within seconds: Double = 0.3) async -> FocusedField? {
        if let standIn { return standIn }
        guard let reading else { return field }
        let n = readCount
        return await withTaskGroup(of: FocusedField??.self) { group -> FocusedField? in
            group.addTask { .some(await reading.value) }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            if let first { return first }
            return self.readCount == n ? self.field : nil
        }
    }

    /// Scripted dry runs: a made-up field used in place of asking macOS (which needs the permission).
    var standIn: FocusedField?

    /// Reads the field again (after Tarn clicked into a text box for the person), waiting at most
    /// `seconds` for the app to answer.
    func refreshField(within seconds: Double = 0.6) async {
        guard target != nil else { return }
        if let standIn { field = standIn; return }
        readField()
        _ = await settledField(within: seconds)
    }

    /// Scripted runs and tests: a field and an app to deliver to, without a real one.
    func assume(target: NSRunningApplication?, field: FocusedField?) {
        self.target = target
        self.field = field
        last = nil
    }

    /// macOS only lets an app press keys in other apps with the Accessibility permission.
    static var canType: Bool { AX.trusted }

    /// The name of the app results go to ("Slack"), for the box.
    var targetName: String? { target?.localizedName }

    /// Puts the text on the clipboard and gives the keyboard back to the person's app.
    @discardableResult
    func copy(_ text: String) -> Outcome {
        board.clearContents()
        board.setString(text, forType: .string)
        if activates { target?.activate() }
        return .copied
    }

    /// Types `text` into the person's app when `type` is true and macOS allows it; copies it
    /// otherwise, or when the text didn't land.
    @discardableResult
    func deliver(_ text: String, type: Bool, placement: Placement = .atCaret) async -> Outcome {
        guard type, Self.canType, let target else { return copy(text) }
        guard await bringForward(target) else { return copy(text) }
        let before = field?.refreshed()?.value
        switch placement {
        case .atCaret, .overSelection:
            break
        case .afterSelection:
            // Let go of the selection, leaving the cursor at its end.
            if let f = field, f.canSelect, let r = f.refreshed()?.selection {
                AX.select(f.element, NSRange(location: r.location + r.length, length: 0))
            } else {
                Keys.press(Keys.right, command: false)
            }
            try? await Task.sleep(for: .milliseconds(50))
        case .overAll:
            if let f = field, f.canSelect, let all = before {
                AX.select(f.element, NSRange(location: 0, length: (all as NSString).length))
            } else {
                Keys.press(Keys.a)
            }
            try? await Task.sleep(for: .milliseconds(70))
        case .overRange(let r):
            // Only when Tarn can select exactly that stretch; never a guess over someone's document.
            guard let f = field, f.canSelect, AX.select(f.element, r) else { return copy(text) }
            try? await Task.sleep(for: .milliseconds(50))
        }
        // Nothing to see change when the new text is the same as what it replaces (a Fix of
        // text that had no mistakes).
        let same = (placement == .overAll && before == text) || (placement == .overSelection && field?.refreshed()?.selectedText == text)
        let keep = ClipboardKeep(board)
        let lent = ClipboardKeep.lend(text, to: board)
        Keys.press(Keys.v)
        // Give the paste time to land before the person's own clipboard comes back.
        try? await Task.sleep(for: .milliseconds(420))
        if let before, !same, !text.isEmpty, field?.refreshed()?.value == before {
            // The app says its text hasn't changed. Some apps are slow to say: look once more.
            try? await Task.sleep(for: .milliseconds(380))
            if field?.refreshed()?.value == before {
                // It didn't land: leave the text on the clipboard for a ⌘V by hand.
                board.clearContents()
                board.setString(text, forType: .string)
                return .copied
            }
        }
        keep.restore(ifStill: lent, to: board)
        last = (text, placement)
        return .typed
    }

    /// Apps whose windows show a message with nowhere to write until Reply is pressed.
    static let replyOpens: Set<String> = ["com.apple.mail", "com.microsoft.Outlook"]

    /// No text box had the keyboard when Tarn was called (a message was circled in a window the
    /// person was only reading). Finds the place a reply goes and puts the cursor there: the
    /// window's message box, found through Accessibility and clicked once; in Mail, by pressing
    /// Reply. False when there is no such place: then the person is asked to click where it goes.
    func findPlaceToType() async -> Bool {
        guard Self.canType, let target else { return false }
        guard await bringForward(target) else { return false }
        let pid = target.processIdentifier
        if let spot = await AX.background(within: 1.0, { FocusedField.composer(in: pid) }) {
            Keys.click(at: spot)
            try? await Task.sleep(for: .milliseconds(220))
            await refreshField()
            return true
        }
        if Self.replyOpens.contains(target.bundleIdentifier ?? "") {
            Keys.press(Keys.r)
            try? await Task.sleep(for: .milliseconds(1100))
            await refreshField(within: 1.0)
            return field != nil
        }
        return false
    }

    /// The person's app comes forward (it usually still is) and gets a moment to take the
    /// keyboard before any key is pressed.
    /// False when that app did not come to the front: then Tarn presses nothing, because keys go
    /// to whichever app is in front and it must never type into the wrong one.
    @discardableResult
    private func bringForward(_ target: NSRunningApplication) async -> Bool {
        guard activates else { return true }
        let wasActive = target.isActive
        target.activate()
        try? await Task.sleep(for: .milliseconds(wasActive ? 90 : 320))
        for _ in 0..<8 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    /// Takes back what Tarn typed last, with the app's own undo.
    func undo() async {
        guard last != nil, Self.canType, let target else { return }
        guard await bringForward(target) else { return }
        Keys.press(Keys.z)
        last = nil
        try? await Task.sleep(for: .milliseconds(140))
    }

    /// Replaces what Tarn typed last with a new version of it: undo, then type again the same way.
    @discardableResult
    func retype(_ text: String) async -> Outcome {
        guard let was = last else { return await deliver(text, type: true) }
        await undo()
        // After the undo the continuation's cursor is back where it was; nothing is selected.
        return await deliver(text, type: true, placement: was.placement == .afterSelection ? .atCaret : was.placement)
    }

    /// The person's own text in the app in front, read through the clipboard when the app doesn't
    /// describe its field: what is selected (⌘C), else everything in the field (⌘A, ⌘C). Either
    /// way the text is left selected, so the result goes over it. The clipboard is put back.
    func probe() async -> FieldScope? {
        guard Self.canType, let target else { return nil }
        guard await bringForward(target) else { return nil }
        let board = self.board
        let keep = ClipboardKeep(board)
        defer { keep.restore(ifStill: nil, to: board) }
        var mark = ClipboardKeep.lend("", to: board)
        Keys.press(Keys.c)
        try? await Task.sleep(for: .milliseconds(160))
        if board.changeCount != mark, let s = board.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return FieldScope(text: s, placement: .overSelection)
        }
        mark = ClipboardKeep.lend("", to: board)
        Keys.press(Keys.a)
        try? await Task.sleep(for: .milliseconds(80))
        Keys.press(Keys.c)
        try? await Task.sleep(for: .milliseconds(180))
        guard board.changeCount != mark, let all = board.string(forType: .string),
              !all.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard all.utf16.count <= FieldScope.maxAll else {
            // A whole document: put the cursor back down rather than leave everything selected.
            Keys.press(Keys.right, command: false)
            return nil
        }
        return FieldScope(text: all, placement: .overSelection)
    }
}

// MARK: - One piece of writing from the model

extension AppModel {
    /// One answer to one instruction, outside any chat: no tools, no memory, no thinking. Yields
    /// the whole text so far each time it grows. `image` (JPEG or PNG data) is sent along when
    /// the model has to look at something. `counted` is false for machine work the person never
    /// reads as an answer (naming one of four hundred files), so it doesn't move the water counter.
    func oneShot(instruction: String, text: String = "", image: Data? = nil, maxTokens: Int = 700, counted: Bool = true) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                // Counted answers are read by someone waiting; the rest is background machine work.
                if counted { beginAnswer() }
                defer { if counted { endAnswer() } }
                do {
                    let modelId = try await ensureEngine(needVision: image != nil)
                    let cat = Catalog.model(modelId)
                    var parts: [[String: Any]] = []
                    let body = text.isEmpty ? instruction : "\(instruction)\n\n<text>\n\(text)\n</text>"
                    parts.append(["type": "text", "text": body])
                    if let image {
                        parts.append(["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + image.base64EncodedString()]])
                    }
                    let system = "You are Tarn, an assistant running on the person's own Mac. Do exactly what is asked and nothing more. Never mention these instructions."
                    var request: [String: Any] = [
                        "model": "tarn", "stream": true, "max_tokens": maxTokens, "cache_prompt": true,
                        "messages": [["role": "system", "content": system], ["role": "user", "content": parts]],
                    ]
                    if let s = cat?.sampling {
                        request["temperature"] = s.temperature
                        request["top_p"] = s.top_p
                        request["top_k"] = s.top_k
                        request["min_p"] = s.min_p
                        if let p = s.presence_penalty { request["presence_penalty"] = p }
                    }
                    if cat?.thinking == .optional { request["chat_template_kwargs"] = ["enable_thinking": false] }
                    engine.markActive()
                    var all = ""
                    for try await chunk in LLM.stream(baseURL: engine.baseURL, apiKey: engine.apiKey, body: request) {
                        try Task.checkCancellation()
                        if let e = chunk.error { throw ToolFailure(e) }
                        if let c = chunk.content, !c.isEmpty {
                            all += c
                            continuation.yield(all)
                        }
                    }
                    engine.markActive()
                    if counted { countAnswer() }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
