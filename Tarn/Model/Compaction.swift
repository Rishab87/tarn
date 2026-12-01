import Foundation

/// Summarizing instead of forgetting. When a chat no longer fits the model's memory, its older
/// messages are replaced, for the model only, by a short summary at the end of the system prompt.
///
/// The cut goes deep on purpose: what stays word for word is at most about half the room, so the
/// next summary is many turns away. In between, the start of the prompt doesn't change and
/// llama-server reuses what it already read, so each turn reads only the new message.
enum Compaction {
    /// The summarizer: the text to summarize in, the summary out (nil or empty when there is none).
    typealias Summarizer = @Sendable (String) async throws -> String?

    /// Words a summary is asked to stay under, and the most tokens the call may write.
    static let maxWords = 250
    static let summaryTokens = 600
    /// What one summarizing step should take at most, reading and writing together, on any
    /// model. The hard timeout sits above it, for when the speed estimate is wrong or the engine
    /// stalls; then the summary is skipped and the chat carries on.
    static let stepSeconds = 60.0
    static let timeoutSeconds = 90.0

    /// The engine's reading and writing speeds, measured from earlier requests (llama-server's
    /// `prompt_per_second` and `predicted_per_second`).
    struct Speed: Equatable {
        var readTokensPerSecond: Double
        var writeTokensPerSecond: Double
    }

    /// Used before anything has been measured with the loaded model: roughly a 27B on a fast Mac
    /// (people report 140 to 200 tokens a second reading), so a first summary on an unmeasured
    /// big model still stays near a minute. The 9B on an M5 Air reads about 420 and writes
    /// about 20, so this default makes its first summary shorter than it needs to be, never slower.
    static let defaultSpeed = Speed(readTokensPerSecond: 150, writeTokensPerSecond: 10)

    /// How many characters the summarizer can be handed at this speed and still finish in about
    /// `stepSeconds`: the time left after writing a summary of about `maxWords` words (some 350
    /// tokens), with at least 15 seconds for reading.
    static func readableChars(_ speed: Speed) -> Int {
        let writing = min(45, 350 / max(1, speed.writeTokensPerSecond))
        let reading = max(15, stepSeconds - writing)
        return Int(reading * max(1, speed.readTokensPerSecond) * Prompt.charsPerToken)
    }

    static let instruction = """
    The text below is the earlier part of a conversation between a person (the user) and you (Tarn, their assistant), possibly starting with a summary of even earlier messages. Those messages will be replaced by your summary, so keep everything needed to carry on: what the user asked for and decided; facts, names, numbers, dates, file names and paths, exactly as given; what the user said about themselves (write "The user's name is …", not just the name); instructions and preferences they gave for this chat; what was done and what is still open. Write plain text notes about the user, at most \(maxWords) words, with no preamble or closing remarks.
    """

    /// History tokens for these messages, sent as a chat sends them. Images count by size only,
    /// so nothing is read from disk.
    static func tokens(_ messages: [Message], attachmentChars: Int) -> Int {
        Prompt.estimateTokens(Prompt.history(messages, keepFull: 2, attachmentChars: attachmentChars, timeNotes: true, imageDataURL: { _ in "x" }))
    }

    /// Where the live history should start so that what remains is at most `target` tokens: the
    /// earliest user message that allows it. Never later than the newest user message, so the
    /// question being answered and the answer in progress are always kept; when that turn alone
    /// is over `target`, just that turn is kept. Nil when there is nothing before it to cut.
    static func cut(_ live: [Message], target: Int, tokens: ([Message]) -> Int) -> Int? {
        guard let newest = live.lastIndex(where: { $0.role == .user }), newest > 0 else { return nil }
        for k in 1...newest where live[k].role == .user {
            if tokens(Array(live[k...])) <= target { return k }
        }
        return newest
    }

    /// The text the summarizer reads: the previous summary, then the retired messages in order
    /// (user and assistant text, one short line per tool call with the start of its result,
    /// attached files by name with the start of their text, images by name).
    ///
    /// Two bounds. Size: never longer than `maxChars` (about 40% of the model's memory), whatever
    /// the messages hold; when they don't fit, the longest items are shortened first and the
    /// order is kept. Time: `timeChars` is what this engine can read in about a minute. A slow
    /// (big) model can't read even 40% of its memory that fast, so then only the newest retired
    /// turns go in and the older ones are left out, apart from what the previous summary already
    /// holds: the newest are the likeliest to matter next, and a summary that took minutes would
    /// leave the person staring at "Summarizing…".
    static func input(previous: String?, retired: [Message], maxChars: Int, timeChars: Int = .max) -> String {
        func oneLine(_ s: String, _ n: Int) -> String {
            let flat = s.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            return flat.count > n ? String(flat.prefix(n)) + "…" : flat
        }
        var items: [String] = []
        for m in retired {
            if m.role == .user {
                let text = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { items.append("Person: \(text)") }
                for a in m.attachments ?? [] {
                    if a.kind == .image { items.append("[Image attached: \(a.name)]") }
                    else { items.append("[File attached: \(a.name)] \(oneLine(a.text, 400))") }
                }
            } else {
                for b in m.blocks {
                    switch b {
                    case .text(let t):
                        let text = t.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !text.isEmpty { items.append("Tarn: \(text)") }
                    case .tool(let t):
                        let result = t.status == .denied ? "declined by the person" : oneLine(t.result ?? "no result", 160)
                        items.append("[Tool: \(oneLine(t.label, 120))] \(result)")
                    case .thinking:
                        break
                    }
                }
            }
        }
        let limit = min(maxChars, timeChars)
        var head = ""
        if let p = previous?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty {
            head = "Summary of even earlier messages:\n\(p.prefix(limit / 4))\n\nMessages after that:\n"
        }
        let room = max(0, limit - head.count)
        let sep = 2 // "\n\n"
        let marker = "[Earlier messages left out]"
        func total(_ list: [String]) -> Int { list.reduce(0) { $0 + $1.count + sep } }
        // The largest length per item at which they all fit: short items stay whole, long ones are cut.
        func cap(_ list: [String], _ room: Int) -> Int {
            var lo = 0, hi = list.map(\.count).max() ?? 0
            while lo < hi {
                let mid = (lo + hi + 1) / 2
                if list.reduce(0, { $0 + min($1.count, mid) + 1 + sep }) <= room { lo = mid } else { hi = mid - 1 }
            }
            return lo
        }
        var older = 0 // items left out at the start
        if timeChars < maxChars, total(items) > room {
            // Too much to read in time: keep the newest items that fit whole (at least the newest).
            var used = marker.count + sep
            older = items.count
            while older > 0, older == items.count || used + items[older - 1].count + sep <= room {
                used += items[older - 1].count + sep
                older -= 1
            }
        }
        // Too much for the size bound: shorten the longest items, but not below a useful length;
        // past that, leave out the oldest ones as well.
        let minLength = 240
        while items.count - older > 1, total(Array(items[older...])) > room - (older > 0 ? marker.count + sep : 0),
              cap(Array(items[older...]), room - marker.count - sep) < minLength {
            older += max(1, (items.count - older) / 8)
            older = min(older, items.count - 1)
        }
        var list = Array(items[older...])
        if older > 0 { list.insert(marker, at: 0) }
        if total(list) > room, !list.isEmpty {
            let c = cap(list, room)
            list = list.map { $0.count > c ? String($0.prefix(c)) + "…" : $0 }
        }
        items = list
        return String((head + items.joined(separator: "\n\n")).prefix(limit))
    }

    struct Timeout: Error {}

    /// Runs `op`, giving up after `seconds`. Cancelling the caller cancels `op`.
    static func withTimeout(_ seconds: Double, _ op: @escaping @Sendable () async throws -> String?) async throws -> String? {
        try await withThrowingTaskGroup(of: String?.self) { group in
            group.addTask { try await op() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw Timeout()
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
    }

    /// Before a request: when the live history doesn't fit `budget` next to `fixedTokens` (the
    /// system prompt and tools), summarizes the older part and returns the compaction to store.
    /// Nil when it fits or nothing can be cut. If the summarizer fails, returns nothing or runs
    /// out of time, the cut still moves and the previous summary (if any) is kept, so the
    /// person's message always goes through. Throws only when the caller was cancelled (Stop).
    @MainActor
    static func prepare(live: [Message], previous: ChatCompaction?, fixedTokens: Int, budget: Int, contextTokens: Int,
                        attachmentChars: Int, speed: Speed = defaultSpeed, now: Date = Date(), timeout: Double = timeoutSeconds,
                        willSummarize: () -> Void = {}, summarize: @escaping Summarizer) async throws -> ChatCompaction? {
        let measure = { (m: [Message]) in tokens(m, attachmentChars: attachmentChars) }
        guard fixedTokens + measure(live) > budget else { return nil }
        let target = max(0, budget - fixedTokens) / 2
        guard let k = cut(live, target: target, tokens: measure) else { return nil }
        let text = input(previous: previous?.summary, retired: Array(live[..<k]),
                         maxChars: Int(Double(contextTokens) * Prompt.charsPerToken * 0.4), timeChars: readableChars(speed))
        willSummarize()
        var summary: String?
        do {
            summary = try await withTimeout(timeout) { try await summarize(text) }
        } catch {
            if Task.isCancelled { throw CancellationError() }
            summary = nil
        }
        try Task.checkCancellation()
        let clean = clean(summary ?? "")
        return ChatCompaction(summary: clean.isEmpty ? (previous?.summary ?? "") : clean, throughId: live[k - 1].id, createdAt: now)
    }

    /// Drops a stray heading or wrapper the model sometimes adds and keeps the length sane.
    static func clean(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["**Summary:**", "Summary:"] where s.hasPrefix(prefix) {
            s = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        return String(s.prefix(maxWords * 12))
    }
}
