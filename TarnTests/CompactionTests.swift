import Foundation
import Testing
@testable import Tarn

private let t0 = Date(timeIntervalSince1970: 1_796_000_000)

private func user(_ id: String, _ text: String, at minutes: Double = 0) -> Message {
    Message(id: id, role: .user, createdAt: t0.addingTimeInterval(minutes * 60), text: text)
}

private func answer(_ id: String, _ text: String) -> Message {
    Message(id: id, role: .assistant, createdAt: t0, blocks: [.text(text)], status: .done)
}

/// u0 a0 u1 a1 … : `turns` turns of about `words` words each side.
private func conversation(turns: Int, words: Int = 100) -> [Message] {
    (0..<turns).flatMap { i in
        [user("u\(i)", String(repeating: "question\(i) ", count: words)), answer("a\(i)", String(repeating: "answer\(i) ", count: words))]
    }
}

private func chat(_ messages: [Message], compaction: ChatCompaction? = nil) -> Chat {
    var c = Chat(id: "c", title: "Test", createdAt: t0, updatedAt: t0)
    c.messages = messages
    c.compaction = compaction
    return c
}

private func tokens(_ m: [Message]) -> Int { Compaction.tokens(m, attachmentChars: 60_000) }

/// About the 9B on an M5 Air.
private let fast = Compaction.Speed(readTokensPerSecond: 420, writeTokensPerSecond: 20)

/// A realistic chat: varied sentences, about `words` words a side, with a fact in the first turn.
private func realisticChat(turns: Int, words: Int, start: Date = t0) -> [Message] {
    let pool = ["the venue", "our budget", "the caterer", "the guest list", "a backup plan", "the invitations", "the playlist",
                "the photographer", "parking", "the weather", "the cake", "a deposit", "the timeline", "the seating plan"]
    var out: [Message] = []
    for i in 0..<turns {
        var q = i == 0 ? "My name is Ishita and the budget is 48,250 rupees. " : ""
        var a = ""
        var n = 0
        while n < words {
            q += "What about \(pool[(i + n) % pool.count]) for step \(n)? "
            a += "For \(pool[(i * 3 + n) % pool.count]) I would check \(pool[(n + 5) % pool.count]) first, then confirm by day \(n + i). "
            n += 8
        }
        out.append(Message(id: "u\(i)", role: .user, createdAt: start.addingTimeInterval(Double(i) * 120), text: q))
        out.append(Message(id: "a\(i)", role: .assistant, createdAt: start, blocks: [.text(a)], status: .done))
    }
    return out
}

@Suite("Summarizing long chats: where to cut")
struct CompactionCutTests {
    @Test func cutsAtAUserMessageAndKeepsAtMostHalf() {
        let live = conversation(turns: 10)
        let whole = tokens(live)
        let target = whole / 2
        let k = Compaction.cut(live, target: target, tokens: tokens)!
        #expect(live[k].role == .user)
        #expect(tokens(Array(live[k...])) <= target)
        // The earliest cut that fits: one turn earlier would be over.
        #expect(tokens(Array(live[(k - 2)...])) > target)
    }

    @Test func neverCutsTheNewestQuestionOrTheAnswerInProgress() {
        var live = conversation(turns: 4)
        live.append(user("u-new", String(repeating: "huge ", count: 5000)))
        live.append(Message(id: "a-new", role: .assistant, createdAt: t0, blocks: [.text("Working on it")], status: .streaming))
        let k = Compaction.cut(live, target: 50, tokens: tokens)!
        #expect(live[k].id == "u-new")
        #expect(Array(live[k...]).map(\.id) == ["u-new", "a-new"])
    }

    @Test func nothingToCutWhenOnlyOneTurn() {
        let live = [user("u0", String(repeating: "x ", count: 9000)), answer("a0", "ok")]
        #expect(Compaction.cut(live, target: 10, tokens: tokens) == nil)
    }

    @Test func skipsToolAndAssistantBoundaries() {
        let tool = ToolBlock(id: "t", name: "web_search", label: "Searched the web", args: "{}", status: .done, result: String(repeating: "r ", count: 3000))
        var live = conversation(turns: 2)
        live.append(user("u2", "search please"))
        live.append(Message(id: "a2", role: .assistant, createdAt: t0, blocks: [.tool(tool), .text("Found it")], status: .done))
        live.append(user("u3", "thanks"))
        for target in [10, 400, 900, 2000] {
            if let k = Compaction.cut(live, target: target, tokens: tokens) { #expect(live[k].role == .user) }
        }
    }

    @Test func prepareDoesNothingWhenItFits() async throws {
        let live = conversation(turns: 3)
        let r = try await Compaction.prepare(live: live, previous: nil, fixedTokens: 100, budget: 100_000, contextTokens: 32768,
                                             attachmentChars: 60_000) { _ in Issue.record("summarizer called"); return "x" }
        #expect(r == nil)
    }

    @Test func prepareCutsDeepAndSummarizes() async throws {
        let live = conversation(turns: 12)
        let budget = tokens(live) + 300 - 50 // just over
        let r = try await Compaction.prepare(live: live, previous: nil, fixedTokens: 300, budget: budget, contextTokens: 32768,
                                             attachmentChars: 60_000, speed: fast, now: t0) { text in
            #expect(text.contains("Person: question0"))
            return "Summary: The person asked twelve questions."
        }
        let c = try #require(r)
        #expect(c.summary == "The person asked twelve questions.")
        let k = live.firstIndex { $0.id == c.throughId }! + 1
        #expect(live[k].role == .user)
        #expect(tokens(Array(live[k...])) <= (budget - 300) / 2)
        #expect(c.createdAt == t0)
    }
}

@Suite("Summarizing long chats: every memory size")
struct CompactionContextStepTests {
    /// The real system prompt of a chat with the usual tools, at each of Tarn's three memory
    /// sizes: the summary must leave the chat fitting with room to spare, cut at a user message,
    /// and hand the summarizer at most 40% of the memory.
    @Test(arguments: [8192, 16384, 32768])
    func fitsAfterSummarizing(ctx: Int) async throws {
        let (_, budget) = Prompt.budget(contextTokens: ctx)
        var c = chat(realisticChat(turns: 80, words: 120))
        let tools: Set<String> = ["remember", "forget", "search_past_chats", "use_skill", "web_search", "fetch_page"]
        let toolsLen = 6 * 450
        func fixed(_ c: Chat) -> Int {
            Prompt.estimateTokens([["role": "system", "content": Prompt.system(chat: c, settings: AppSettings(), toolNames: tools, skills: [], now: t0)]])
                + Int((Double(toolsLen) / Prompt.charsPerToken).rounded(.up))
        }
        let attachmentChars = Int(Double(ctx) * Prompt.charsPerToken * 0.45)
        #expect(fixed(c) + Compaction.tokens(c.liveMessages, attachmentChars: attachmentChars) > budget)
        let seen = Flag()
        let maxChars = Int(Double(ctx) * Prompt.charsPerToken * 0.4)
        let summary = String(repeating: "word ", count: Compaction.maxWords) // the longest summary asked for
        let r = try await Compaction.prepare(live: c.liveMessages, previous: nil, fixedTokens: fixed(c), budget: budget, contextTokens: ctx,
                                             attachmentChars: attachmentChars, speed: fast) { text in
            if text.count <= maxChars { seen.set() }
            return summary
        }
        c.compaction = try #require(r)
        #expect(seen.value)
        let k = try #require(c.compactedThrough) + 1
        #expect(c.messages[k].role == .user)
        let live = Compaction.tokens(c.liveMessages, attachmentChars: attachmentChars)
        #expect(live <= (budget - fixed(chat(c.messages))) / 2 + 1)
        // With the summary in place everything fits, so Prompt.fit drops nothing.
        #expect(fixed(c) + live <= budget)
        let history = Prompt.history(c.liveMessages, attachmentChars: attachmentChars, timeNotes: true, imageDataURL: { _ in nil })
        let system = Prompt.system(chat: c, settings: AppSettings(), toolNames: tools, skills: [], now: t0)
        #expect(Prompt.fit(system: system, history: history, toolsJSONLength: toolsLen, budget: budget).count == history.count + 1)
    }

    @Test func budgetsAtEachStep() {
        #expect(Prompt.budget(contextTokens: 8192).budget == 5206)
        #expect(Prompt.budget(contextTokens: 16384).budget == 10667)
        #expect(Prompt.budget(contextTokens: 32768).budget == 24320)
    }

    @Test(arguments: [8192, 16384, 32768])
    func summarizerInputIsBoundedBySize(ctx: Int) {
        let maxChars = Int(Double(ctx) * Prompt.charsPerToken * 0.4)
        // What one summary retires in practice: up to a whole budget's worth of turns. Shortened
        // to fit, every turn is still there.
        let (_, budget) = Prompt.budget(contextTokens: ctx)
        var retired: [Message] = []
        for m in realisticChat(turns: 200, words: 120) where Compaction.tokens(retired + [m], attachmentChars: 60_000) <= budget { retired.append(m) }
        let text = Compaction.input(previous: String(repeating: "earlier ", count: 300), retired: retired, maxChars: maxChars)
        #expect(text.count <= maxChars)
        #expect(text.contains("Ishita"))
        #expect(!text.contains("left out"))
        // Far more than that (huge pastes): still bounded; the newest turns stay readable.
        let huge = Compaction.input(previous: String(repeating: "earlier ", count: 3000), retired: realisticChat(turns: 400, words: 300), maxChars: maxChars)
        #expect(huge.count <= maxChars)
        #expect(huge.contains("[Earlier messages left out]"))
        #expect(huge.contains("Person: What about"))
    }
}

@Suite("Summarizing long chats: time")
struct CompactionTimeTests {
    @Test func readableCharsFollowsTheMeasuredSpeed() {
        // The 9B: about 42 s left for reading at 420 tokens a second.
        #expect(Compaction.readableChars(fast) == Int((60 - 17.5) * 420 * Prompt.charsPerToken))
        // The default before anything is measured: 25 s at 150 tokens a second.
        #expect(Compaction.readableChars(Compaction.defaultSpeed) == Int(25 * 150 * Prompt.charsPerToken))
        // A very slow writer still leaves 15 s for reading.
        #expect(Compaction.readableChars(.init(readTokensPerSecond: 100, writeTokensPerSecond: 2)) == Int(15 * 100 * Prompt.charsPerToken))
    }

    @Test(arguments: [8192, 16384, 32768])
    func slowModelGetsTheNewestTurnsOnly(ctx: Int) {
        let maxChars = Int(Double(ctx) * Prompt.charsPerToken * 0.4)
        let slow = Compaction.Speed(readTokensPerSecond: 40, writeTokensPerSecond: 4)
        let timeChars = Compaction.readableChars(slow)
        let retired = realisticChat(turns: 60, words: 120)
        let text = Compaction.input(previous: "Budget 48,250.", retired: retired, maxChars: maxChars, timeChars: timeChars)
        #expect(text.count <= min(maxChars, timeChars))
        #expect(text.contains("Budget 48,250."))      // the previous summary is always there
        #expect(text.contains("[Earlier messages left out]"))
        #expect(!text.contains("My name is Ishita"))  // the oldest turn was left out…
        #expect(text.contains("Tarn: " + retired.last!.visibleText.prefix(200))) // …the newest is there
    }

    @Test func moderateTimeBoundShortensButKeepsTheEarlyFacts() {
        // About the 9B before anything is measured: 150 tokens a second reading, 20 writing.
        let timeChars = Compaction.readableChars(.init(readTokensPerSecond: 150, writeTokensPerSecond: 20))
        let maxChars = Int(32768 * Prompt.charsPerToken * 0.4)
        var retired: [Message] = []
        for m in realisticChat(turns: 200, words: 120) where Compaction.tokens(retired + [m], attachmentChars: 60_000) <= 24320 / 2 + 1000 { retired.append(m) }
        let text = Compaction.input(previous: nil, retired: retired, maxChars: maxChars, timeChars: timeChars)
        #expect(timeChars < maxChars)
        #expect(text.count <= timeChars)
        #expect(text.contains("My name is Ishita and the budget is 48,250 rupees."))
        #expect(!text.contains("left out"))
    }

    @Test func fastModelIsBoundBySizeNotTime() {
        let maxChars = Int(8192 * Prompt.charsPerToken * 0.4)
        var retired: [Message] = []
        for m in realisticChat(turns: 60, words: 120) where Compaction.tokens(retired + [m], attachmentChars: 60_000) <= 5206 { retired.append(m) }
        let text = Compaction.input(previous: nil, retired: retired, maxChars: maxChars, timeChars: Compaction.readableChars(fast))
        #expect(!text.contains("left out"))
        #expect(text.contains("My name is Ishita"))
    }

    @Test func prepareUsesTheSpeed() async throws {
        let live = realisticChat(turns: 40, words: 120)
        let slow = Compaction.Speed(readTokensPerSecond: 40, writeTokensPerSecond: 4)
        let got = Flag()
        _ = try await Compaction.prepare(live: live, previous: nil, fixedTokens: 0, budget: tokens(live) / 2, contextTokens: 32768,
                                         attachmentChars: 60_000, speed: slow) { text in
            if text.count <= Compaction.readableChars(slow), text.contains("left out") { got.set() }
            return "s"
        }
        #expect(got.value)
    }
}

@Suite("Summarizing long chats: the prompt")
struct CompactionPromptTests {
    let settings = AppSettings()

    @Test func summaryGoesLastAndLeavesTheRestUnchanged() {
        let msgs = conversation(turns: 6)
        let plain = chat(msgs)
        let compacted = chat(msgs, compaction: ChatCompaction(summary: "They chose the blue logo.", throughId: "a2", createdAt: t0))
        let a = Prompt.system(chat: plain, settings: settings, toolNames: ["web_search"], skills: [], now: t0)
        let b = Prompt.system(chat: compacted, settings: settings, toolNames: ["web_search"], skills: [], now: t0)
        #expect(b.hasPrefix(a))
        #expect(b.hasSuffix("They chose the blue logo."))
        #expect(b.contains("same conversation"))
        #expect(b.contains("can still see"))
        #expect(!a.contains("Summary of the earlier"))
    }

    @Test func liveMessagesStartAfterTheCut() {
        let msgs = conversation(turns: 6)
        let c = chat(msgs, compaction: ChatCompaction(summary: "s", throughId: "a2", createdAt: t0))
        #expect(c.liveMessages.first?.id == "u3")
        #expect(c.liveMessages.count == 6)
        #expect(c.messages.count == 12) // everything is still stored and shown
        #expect(chat(msgs).liveMessages.count == 12)
        // A cut that points nowhere is ignored.
        #expect(chat(msgs, compaction: ChatCompaction(summary: "s", throughId: "gone", createdAt: t0)).liveMessages.count == 12)
    }

    @Test func failedSummaryStillTellsTheModel() {
        let c = chat(conversation(turns: 4), compaction: ChatCompaction(summary: "", throughId: "a1", createdAt: t0))
        let s = Prompt.system(chat: c, settings: settings, toolNames: [], skills: [], now: t0)
        #expect(s.contains("no longer fit in your memory"))
    }

    @Test func systemPromptHasTheDateButNoClock() {
        let s = Prompt.system(chat: chat([]), settings: settings, toolNames: [], skills: [], now: t0)
        #expect(s.contains("Today is"))
        #expect(s.firstMatch(of: /\d{1,2}:\d{2}/) == nil)
        // A minute (or an hour) later the system prompt is identical.
        let later = Prompt.system(chat: chat([]), settings: settings, toolNames: [], skills: [], now: t0.addingTimeInterval(61))
        #expect(s == later)
    }

    @Test func timeNoteDependsOnlyOnTheMessage() {
        let m = user("u", "hello", at: 7)
        let first = Prompt.history([m], timeNotes: true)
        let again = Prompt.history([m, answer("a", "hi"), user("u2", "more", at: 300)], timeNotes: true)
        #expect(first[0]["content"] as? String == again[0]["content"] as? String)
        let text = first[0]["content"] as? String ?? ""
        #expect(text.hasPrefix("hello\n\n[sent "))
        #expect(text.hasSuffix("]"))
        #expect(text.firstMatch(of: /\d{1,2}:\d{2}/) != nil)
        // Off by default (the screen panel's prompts don't use it).
        #expect(Prompt.history([m])[0]["content"] as? String == "hello")
    }
}

@Suite("Time notes copied into answers")
struct TimeNoteEchoTests {
    @Test func copiedNotesAreRemoved() {
        #expect(Prompt.removeTimeNotes("La capitale est Canberra.\n\n[sent Tue, 1 Dec at 3:38\u{202F}PM]") == "La capitale est Canberra.")
        #expect(Prompt.removeTimeNotes("Thanks! [sent …]") == "Thanks!")
        #expect(Prompt.removeTimeNotes("Done.\n\n**[sent Tue, 1 Dec at 15:38]**") == "Done.")
        #expect(Prompt.removeTimeNotes("It is 3:38 PM. [sent Tue, 1 Dec at 3:38 PM]: more") == "It is 3:38 PM. more")
        #expect(Prompt.removeTimeNotes(Prompt.timeNote(Message(id: "u", role: .user, createdAt: Date()))) == "")
    }

    @Test func ordinaryTextIsLeftAlone() {
        for t in ["words = [sent for sent in sentences]", "I [sent] it yesterday", "See [sent items](https://x)", "No notes here", "[sent 12 emails]"] {
            #expect(Prompt.removeTimeNotes(t) == t)
        }
    }
}

@Suite("Summarizing long chats: storage and edits")
struct CompactionStorageTests {
    @Test func oldChatWithoutTheFieldStillLoads() throws {
        let json = """
        {"id":"c1","title":"Old","createdAt":800000000,"updatedAt":800000000,"pinned":false,
         "messages":[{"id":"m1","role":"user","createdAt":800000000,"text":"hi","blocks":[]}]}
        """
        let c = try JSONDecoder().decode(Chat.self, from: Data(json.utf8))
        #expect(c.compaction == nil)
        #expect(c.messages.count == 1)
    }

    @Test func oldChatFileStillLoadsThroughTheStoreReader() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tarn-old-chat-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let json = """
        {"id":"c1","title":"Old","createdAt":"2026-11-03T15:04:58Z","updatedAt":"2026-11-03T15:04:58Z","pinned":false,
         "messages":[{"id":"m1","role":"user","createdAt":"2026-11-03T15:04:58Z","text":"hi","blocks":[]}]}
        """
        try Data(json.utf8).write(to: url)
        let c = try #require(JSONFile.read(Chat.self, from: url))
        #expect(c.compaction == nil)
        var withSummary = c
        withSummary.compaction = ChatCompaction(summary: "s", throughId: "m1", createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        try JSONFile.write(withSummary, to: url)
        #expect(JSONFile.read(Chat.self, from: url) == withSummary)
    }

    @Test func roundTripKeepsTheSummary() throws {
        let c = chat(conversation(turns: 3), compaction: ChatCompaction(summary: "Budget is 48,250.", throughId: "a0", createdAt: t0))
        let back = try JSONDecoder().decode(Chat.self, from: JSONEncoder().encode(c))
        #expect(back == c)
        #expect(back.compaction?.summary == "Budget is 48,250.")
    }

    @Test func editingASummarizedMessageClearsTheSummary() {
        var c = chat(conversation(turns: 6), compaction: ChatCompaction(summary: "s", throughId: "a2", createdAt: t0))
        c.edit(at: 2, text: "changed") // u1, covered
        #expect(c.compaction == nil)
        #expect(c.messages.count == 3)
    }

    @Test func editingAfterTheCutKeepsIt() {
        var c = chat(conversation(turns: 6), compaction: ChatCompaction(summary: "s", throughId: "a2", createdAt: t0))
        c.edit(at: 8, text: "changed") // u4, live
        #expect(c.compaction?.throughId == "a2")
    }

    @Test func editingTheFirstLiveMessageAfterTheCutKeepsIt() {
        var c = chat(conversation(turns: 6), compaction: ChatCompaction(summary: "s", throughId: "a2", createdAt: t0))
        c.edit(at: 6, text: "changed") // u3, the first live message
        #expect(c.compaction?.throughId == "a2")
    }

    @Test func tryAgainKeepsALiveSummaryAndClearsACoveredOne() {
        var c = chat(conversation(turns: 4), compaction: ChatCompaction(summary: "s", throughId: "a1", createdAt: t0))
        c.dropTrailingAnswers()
        #expect(c.compaction != nil)
        #expect(c.messages.last?.id == "u3")
        // A summary that covers the answer being regenerated (can't normally happen) is cleared.
        var d = chat(conversation(turns: 2), compaction: ChatCompaction(summary: "s", throughId: "a1", createdAt: t0))
        d.dropTrailingAnswers()
        #expect(d.compaction == nil)
    }

    @Test func removingTheCoveredMessageClearsTheSummary() {
        var c = chat(conversation(turns: 3), compaction: ChatCompaction(summary: "s", throughId: "a0", createdAt: t0))
        c.touchMessage(at: 1)
        #expect(c.compaction == nil)
    }
}

@Suite("Summarizing long chats: the summarizer")
struct CompactionSummarizerTests {
    @Test func inputIsBoundedAndKeepsOrder() {
        let file = Attachment(id: "f", name: "report.txt", kind: .text, size: 1, text: String(repeating: "filetext ", count: 5000))
        let pic = Attachment(id: "p", name: "photo.jpg", kind: .image, size: 1, text: "")
        let tool = ToolBlock(id: "t", name: "read_file", label: "Read notes/plan.md", args: "{}", status: .done, result: String(repeating: "line\n", count: 4000))
        var retired = [Message(id: "u0", role: .user, createdAt: t0, text: "FIRST " + String(repeating: "word ", count: 20000), attachments: [file, pic])]
        retired.append(Message(id: "a0", role: .assistant, createdAt: t0, blocks: [.thinking(text: "secret thoughts", ms: 1), .tool(tool), .text(String(repeating: "reply ", count: 20000))], status: .done))
        retired.append(user("u1", "LAST short one"))
        let text = Compaction.input(previous: "Earlier: chose blue.", retired: retired, maxChars: 3000)
        #expect(text.count <= 3000)
        #expect(text.hasPrefix("Summary of even earlier messages:\nEarlier: chose blue."))
        for piece in ["Person: FIRST", "[File attached: report.txt] filetext", "[Image attached: photo.jpg]", "[Tool: Read notes/plan.md] line line", "Tarn: reply", "Person: LAST short one"] {
            #expect(text.contains(piece), "missing \(piece)")
        }
        #expect(!text.contains("secret thoughts"))
        let order = ["Person: FIRST", "report.txt", "photo.jpg", "[Tool:", "Tarn: reply", "LAST short one"].map { text.range(of: $0)!.lowerBound }
        #expect(order == order.sorted())
    }

    @Test func smallInputIsKeptWhole() {
        let text = Compaction.input(previous: nil, retired: [user("u", "My name is Priya"), answer("a", "Nice to meet you")], maxChars: 10_000)
        #expect(text == "Person: My name is Priya\n\nTarn: Nice to meet you")
    }

    @Test func failingSummarizerStillMovesTheCutAndKeepsThePreviousSummary() async throws {
        struct Boom: Error {}
        let live = conversation(turns: 12)
        let budget = tokens(live) / 2
        let previous = ChatCompaction(summary: "Older summary.", throughId: "x", createdAt: t0)
        let r = try await Compaction.prepare(live: live, previous: previous, fixedTokens: 0, budget: budget, contextTokens: 32768,
                                             attachmentChars: 60_000) { _ in throw Boom() }
        let c = try #require(r)
        #expect(c.summary == "Older summary.")
        #expect(c.throughId != "x")
        #expect(live.contains { $0.id == c.throughId })
        // Empty answer, no previous summary: the cut still moves, with no summary.
        let empty = try await Compaction.prepare(live: live, previous: nil, fixedTokens: 0, budget: budget, contextTokens: 32768,
                                                 attachmentChars: 60_000) { _ in "   " }
        #expect(empty?.summary == "")
        #expect(empty?.throughId == c.throughId)
    }

    @Test func slowSummarizerTimesOut() async throws {
        let live = conversation(turns: 12)
        let start = Date()
        let r = try await Compaction.prepare(live: live, previous: nil, fixedTokens: 0, budget: tokens(live) / 2, contextTokens: 32768,
                                             attachmentChars: 60_000, timeout: 0.3) { _ in
            try await Task.sleep(for: .seconds(30))
            return "too late"
        }
        #expect(Date().timeIntervalSince(start) < 5)
        #expect(r?.summary == "")
        #expect(r != nil)
    }

    @Test func stopWhileSummarizingStoresNothing() async throws {
        let live = conversation(turns: 12)
        let started = Flag(), sawCancel = Flag()
        let task = Task { @MainActor in
            try await Compaction.prepare(live: live, previous: nil, fixedTokens: 0, budget: tokens(live) / 2, contextTokens: 32768,
                                         attachmentChars: 60_000) { _ in
                started.set()
                do { try await Task.sleep(for: .seconds(30)) } catch { sawCancel.set(); throw error }
                return "never"
            }
        }
        while !started.value { try await Task.sleep(for: .milliseconds(10)) }
        task.cancel()
        let result = await task.result
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(sawCancel.value)
    }

    @Test func stopIsHonouredEvenIfTheSummarizerIgnoresIt() async throws {
        let live = conversation(turns: 12)
        let started = Flag()
        let task = Task { @MainActor in
            try await Compaction.prepare(live: live, previous: nil, fixedTokens: 0, budget: tokens(live) / 2, contextTokens: 32768,
                                         attachmentChars: 60_000) { _ in
                started.set()
                // Like a stream that just ends when cancelled, returning what it had so far.
                while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
                return "partial"
            }
        }
        while !started.value { try await Task.sleep(for: .milliseconds(10)) }
        task.cancel()
        let result = await task.result
        #expect(throws: CancellationError.self) { try result.get() }
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    var value: Bool { lock.withLock { on } }
    func set() { lock.withLock { on = true } }
}
