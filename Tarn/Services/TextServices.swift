import AppKit

/// "Tarn: Fix", "Tarn: Shorter" and the other rewrites in the Services menu (right-click on a
/// selection, or the app menu → Services). The requesting app hands over the selected text on a
/// pasteboard and replaces the selection with what comes back. macOS asks for no permission.
/// "Tarn: Ask…" is the odd one out: it opens Tarn's box on the selection instead (see `ask`).
///
/// The services are declared under NSServices in project.yml; each names `rewrite` as its message
/// and its action as NSUserData. NSTimeout there is 60 s and `deadline` here stays under it, so
/// Tarn always answers (with the text, or with an error) before the other app gives up waiting.
///
/// The hard part: AppKit calls the provider on the main thread and wants the result before the
/// method returns, while the answer comes from `AppModel.oneShot`, which is async and needs the
/// main actor. So the method starts the request as a main-actor task and runs the main run loop
/// in short slices until it finishes. That works because a Services request arrives as a run
/// loop event, not as a block on the main dispatch queue: running the loop then also runs the
/// queued main-actor work. If it ever were called from inside a main-queue block, the queue could
/// not drain; `waitFor` notices that within a few milliseconds and fails cleanly rather than
/// hanging the other app until its timeout.
@MainActor
final class TextServices: NSObject {
    /// The actions offered in the Services menu, by NSUserData key.
    nonisolated static let actions: [String: TextAction] = [
        "fix": .fix, "shorter": .shorter, "formal": .formal, "friendly": .friendly, "translate": .translate,
    ]

    /// Longer selections would not fit the model's context with room for the answer.
    nonisolated static let maxCharacters = 12_000

    /// Where the answer comes from. `AppModel.oneShot` in the app; a stub in tests.
    typealias Producer = (_ instruction: String, _ text: String, _ maxTokens: Int) -> AsyncThrowingStream<String, Error>

    private weak var model: AppModel?
    private let produce: Producer?
    var deadline: TimeInterval = 50
    private var busy = false
    /// How a failure is shown beyond the error string AppKit passes back (which most apps only
    /// log): Tarn's window comes forward with the reason. Tests replace it.
    lazy var onFailure: (String) -> Void = { [weak self] message in
        self?.model?.showMainWindow()
        self?.model?.showToast(message, error: true)
    }

    init(model: AppModel) {
        self.model = model
        self.produce = nil
    }

    /// Tests: answers come from `produce`, and `model` (if any) supplies only boot and model state.
    init(model: AppModel?, produce: @escaping Producer) {
        self.model = model
        self.produce = produce
    }

    // MARK: The Services entry point

    /// Called by AppKit for every Tarn service (selector `rewrite:userData:error:`).
    @objc(rewrite:userData:error:)
    func rewrite(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let original = pboard.string(forType: .string) ?? ""
        let result = run(userData ?? "", text: original)
        #if DEBUG
        // For checking Services from a script: which request came in and how it ended.
        FileHandle.standardOutput.write(Data("SERVICE \(userData ?? "?") main=\(Thread.isMainThread) -> \(result)\n".utf8))
        #endif
        switch result {
        case .success(let text):
            pboard.clearContents()
            pboard.setString(text, forType: .string)
        case .failure(let failure):
            // Leaving the pasteboard alone leaves the selection as it was.
            error.pointee = failure.message as NSString
            onFailure(failure.message)
        }
    }

    /// "Tarn: Ask…" (selector `ask:userData:error:`): opens Tarn's box at the pointer on the
    /// selected text, to say what to do with it or to ask about it. Nothing goes back on the
    /// pasteboard and the method returns at once, so the other app never waits; what Tarn then
    /// writes is typed over the selection like anything else it types (ScreenAskController).
    @objc(ask:userData:error:)
    func ask(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let body = (pboard.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let problem: String? = body.isEmpty ? "Select some text first, then choose a Tarn service."
            : body.count > Self.maxCharacters ? "That’s too much text at once. Select a few paragraphs at a time." : nil
        #if DEBUG
        FileHandle.standardOutput.write(Data("SERVICE ask main=\(Thread.isMainThread) -> \(problem ?? "box on \(body.count) characters")\n".utf8))
        #endif
        if let problem {
            error.pointee = problem as NSString
            if !body.isEmpty { onFailure(problem) }
            return
        }
        onAsk(body)
    }

    /// Opens the box on the selection. Tarn may have been launched by this very request: the box
    /// waits for it to finish starting. Tests replace it.
    lazy var onAsk: (String) -> Void = { [weak self] text in
        Task { @MainActor in
            guard let model = self?.model else { return }
            for _ in 0..<400 where !model.booted { try? await Task.sleep(for: .milliseconds(50)) }
            model.screenAsk?.openOnSelection(text)
        }
    }

    struct Failure: Error, Equatable {
        var message: String
    }

    /// The whole request, synchronously: checks, the model's answer, tidying. Never throws.
    func run(_ key: String, text: String) -> Result<String, Failure> {
        guard let action = Self.actions[key] else { return .failure(Failure(message: "Tarn doesn’t know that service.")) }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return .failure(Failure(message: "Select some text first, then choose a Tarn service.")) }
        guard body.count <= Self.maxCharacters else {
            return .failure(Failure(message: "That’s too much text for one rewrite. Select a few paragraphs at a time."))
        }
        guard model?.mayWork() ?? true else { return .failure(Failure(message: License.needsKeyLine)) }
        guard !busy else { return .failure(Failure(message: "Tarn is still working on the last request. Try again in a moment.")) }
        busy = true
        defer { busy = false }

        let outcome = Box<Result<String, Failure>?>(nil)
        let task = Task { @MainActor in
            outcome.value = await self.answer(action, body)
        }
        guard waitFor({ outcome.value != nil }), let result = outcome.value else {
            task.cancel()
            return .failure(Failure(message: "Tarn took too long to answer, so the text was left as it was. Try again in a moment."))
        }
        return result.map { Self.reattach($0, around: text) }
    }

    /// Asks the model and returns the rewritten text without its outer whitespace.
    private func answer(_ action: TextAction, _ text: String) async -> Result<String, Failure> {
        let maxTokens = min(4096, max(256, text.count / 2))
        let stream: AsyncThrowingStream<String, Error>
        if let produce {
            stream = produce(TextAction.rewrite(action, of: text), "", maxTokens)
        } else {
            guard let model else { return .failure(Failure(message: "Tarn isn’t ready yet.")) }
            // Tarn may have been opened just now to answer this request.
            while !model.booted {
                if Task.isCancelled { return .failure(Failure(message: "Tarn took too long to start.")) }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard model.activeModelId != nil else {
                return .failure(Failure(message: "Tarn has no AI model yet. Open Tarn to finish setting it up, then try again."))
            }
            // The text is inside the request, first (TextAction.rewrite), not after it.
            stream = model.oneShot(instruction: TextAction.rewrite(action, of: text), maxTokens: maxTokens)
        }
        var all = ""
        do {
            for try await sofar in stream { all = sofar }
        } catch is CancellationError {
            return .failure(Failure(message: "Tarn took too long to answer, so the text was left as it was."))
        } catch {
            return .failure(Failure(message: "Tarn couldn’t rewrite that: \(error.localizedDescription)"))
        }
        let cleaned = Self.clean(all)
        guard !cleaned.isEmpty else { return .failure(Failure(message: "Tarn’s AI returned nothing, so the text was left as it was.")) }
        return .success(cleaned)
    }

    /// Runs the main run loop in short slices until `done()` or the deadline. False on timeout,
    /// or at once when main-actor work can't run from here (see the type's comment).
    private func waitFor(_ done: () -> Bool) -> Bool {
        let probed = Box(false)
        DispatchQueue.main.async { probed.value = true }
        let end = Date().addingTimeInterval(deadline)
        let probeBy = Date().addingTimeInterval(0.5)
        while !done() {
            if Date() > end { return false }
            if !probed.value, Date() > probeBy { return false }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        return true
    }

    // MARK: Tidying

    /// Drops whitespace and a `<text>` wrapper the model may echo from the prompt.
    nonisolated static func clean(_ answer: String) -> String {
        var s = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        for tag in ["text", "message"] {
            if s.hasPrefix("<\(tag)>") { s.removeFirst(tag.count + 2) }
            if s.hasSuffix("</\(tag)>") { s.removeLast(tag.count + 3) }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Puts back the selection's own leading and trailing whitespace, so replacing a selected
    /// line keeps its line break and indentation.
    nonisolated static func reattach(_ rewritten: String, around original: String) -> String {
        let lead = original.prefix { $0.isWhitespace || $0.isNewline }
        let trail = String(original.reversed().prefix { $0.isWhitespace || $0.isNewline }.reversed())
        guard lead.count < original.count else { return rewritten }
        return String(lead) + rewritten + trail
    }
}

/// A value the run-loop wait and the main-actor task both see.
private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}
