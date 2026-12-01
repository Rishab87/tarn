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
/// Always: the text goes on the clipboard and that app gets the keyboard back, so one ⌘V drops it
/// where the cursor was. With "Paste for me" (Settings) and the Accessibility permission macOS
/// requires for it, Tarn presses ⌘V itself and then puts back whatever was on the clipboard.
/// macOS gives an app no other way to type into another app.
@MainActor
final class TextDelivery {
    static let shared = TextDelivery()

    enum Outcome: Equatable { case pasted, copied }

    /// The app the person was in when they called Tarn. Results go back to it.
    private(set) var target: NSRunningApplication?

    /// Call when Tarn is summoned, before any of its own windows take the keyboard.
    func rememberFrontApp() {
        let front = NSWorkspace.shared.frontmostApplication
        if let front, front.processIdentifier != ProcessInfo.processInfo.processIdentifier { target = front }
    }

    /// macOS only lets an app press keys in other apps with the Accessibility permission.
    static var canPaste: Bool { AXIsProcessTrusted() }

    /// Shows the system dialog that sends the person to Privacy & Security → Accessibility.
    static func askToPaste() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    @discardableResult
    func deliver(_ text: String, paste: Bool) async -> Outcome {
        let board = NSPasteboard.general
        let before = board.string(forType: .string)
        board.clearContents()
        board.setString(text, forType: .string)
        target?.activate()
        guard paste, Self.canPaste, target != nil else { return .copied }
        // Let the other app come forward and take the keyboard before the keys are pressed.
        try? await Task.sleep(for: .milliseconds(300))
        Self.pressPaste()
        Task {
            // Give the paste time to land, then put the person's own clipboard back.
            try? await Task.sleep(for: .milliseconds(900))
            guard board.string(forType: .string) == text else { return }
            board.clearContents()
            if let before { board.setString(before, forType: .string) }
        }
        return .pasted
    }

    private static func pressPaste() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let v: CGKeyCode = 9
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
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
