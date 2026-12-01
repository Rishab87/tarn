import AppKit
import Foundation
import Testing
import ZIPFoundation
@testable import Tarn

private let GiB: Int64 = 1 << 30

@Suite("Model picks per Mac")
struct ModelPickTests {
    // gpuWorkingSet fractions as reported by macOS 26 (see docs/MODELS.md).
    func picks(ram: Int64, ws: Double, bw: Double?) -> Picks {
        ModelFit.picks(ramBytes: ram * GiB, gpuWorkingSetBytes: Int64(Double(ram * GiB) * ws), bandwidthGBs: bw)
    }

    @Test func catalogLoads() {
        #expect(Catalog.all.count == 9)
        #expect(Catalog.all.allSatisfy { $0.file.sha256.count == 64 && $0.file.size > 0 })
    }

    @Test func eightGigM1() {
        let p = picks(ram: 8, ws: 0.67, bw: 68)
        #expect(p.recommended?.model.id == "qwen3.5-4b")
        #expect(p.lighter?.model.id == "qwen3.5-2b")
        #expect(p.recommended!.footprintBytes <= p.budgetBytes)
    }

    @Test func eightGigMacBookNeo() {
        let p = picks(ram: 8, ws: 0.67, bw: Chips.bandwidth(family: "A18", variant: .pro, gpuCores: nil))
        #expect(p.recommended?.model.id == "qwen3.5-4b")
    }

    @Test func sixteenGigM5() {
        let p = picks(ram: 16, ws: 0.74, bw: 153)
        #expect(p.recommended?.model.id == "qwen3.5-9b")
        #expect(p.lighter?.model.id == "qwen3.5-4b")
        // Leaves at least half the Mac's memory for everything else.
        #expect(p.recommended!.footprintBytes <= 8 * GiB)
    }

    @Test func twentyFourGigM4Pro() {
        let p = picks(ram: 24, ws: 0.74, bw: 273)
        #expect(p.recommended?.model.id == "qwen3.5-9b")
    }

    @Test func thirtyTwoGigProGetsTheFastMoE() {
        // M3 Pro: the dense 27B would crawl (~6 tokens/s), so the 3B-active MoE wins.
        let p = picks(ram: 32, ws: 0.78, bw: 150)
        #expect(p.recommended?.model.id == "qwen3.6-35b-a3b")
        #expect(p.lighter?.model.id == "qwen3.5-9b")
    }

    @Test func m5ProStaysOnTheMoE() {
        let p = picks(ram: 36, ws: 0.78, bw: 307)
        #expect(p.recommended?.model.id == "qwen3.6-35b-a3b")
    }

    @Test func maxChipsGetTheSmartestModel() {
        let m4max = picks(ram: 32, ws: 0.78, bw: 546)
        #expect(m4max.recommended?.model.id == "qwen3.8-27b")
        #expect(m4max.lighter?.model.id == "qwen3.5-9b")
        let m5max = picks(ram: 64, ws: 0.8, bw: 614)
        #expect(m5max.recommended?.model.id == "qwen3.8-27b")
    }

    @Test func mostCapableOption() {
        // 16 GB: the 3-bit 35B fits in RAM (tight), so it's offered rather than paging the 4-bit one.
        let m5 = picks(ram: 16, ws: 0.74, bw: 153)
        #expect(m5.bigger?.model.id == "qwen3.6-35b-a3b-compact")
        #expect(ModelFit.biggerWarning(m5.bigger!, ramBytes: 16 * GiB, budgetBytes: m5.budgetBytes).contains("Other apps may slow down"))
        // 24 GB M4 Pro: the full 4-bit 35B fits and is fast.
        #expect(picks(ram: 24, ws: 0.74, bw: 273).bigger?.model.id == "qwen3.6-35b-a3b")
        // 8 GB: the 9B fits in RAM, just not comfortably.
        let m1 = picks(ram: 8, ws: 0.67, bw: 68)
        #expect(m1.bigger?.model.id == "qwen3.5-9b")
        // M3 Pro 32 GB: the dense 27B is smarter but slow there.
        let pro = picks(ram: 32, ws: 0.78, bw: 150)
        #expect(pro.bigger?.model.id == "qwen3.8-27b")
        #expect(ModelFit.biggerWarning(pro.bigger!, ramBytes: 32 * GiB, budgetBytes: pro.budgetBytes).contains("words a second"))
        // Max chips already get the strongest model: no "Most capable" option.
        #expect(picks(ram: 32, ws: 0.78, bw: 546).bigger == nil)
    }

    @Test func bigMacsAreOfferedALargerModel() {
        // 128 GB M5 Max: the best tested model stays the default. The 180B mixture-of-experts model
        // fits the budget with room to spare, so it is the opt-in "Most capable".
        let m5max = picks(ram: 128, ws: 0.8, bw: 614)
        #expect(m5max.recommended?.model.id == "qwen3.8-27b")
        #expect(m5max.bigger?.model.id == "qwen3.8-flash-next-compact")
        #expect(m5max.bigger!.footprintBytes <= Int64(Double(m5max.budgetBytes) * ModelFit.untestedHeadroom))
        #expect(ModelFit.biggerWarning(m5max.bigger!, ramBytes: 128 * GiB, budgetBytes: m5max.budgetBytes).contains("hasn’t been tested"))
        // 512 GB M3 Ultra: room for the 320B one.
        #expect(picks(ram: 512, ws: 0.8, bw: 819).bigger?.model.id == "glm-5.3-flash")
        // 64 GB: nothing stronger fits, and an untested model is never offered as a stretch.
        #expect(picks(ram: 64, ws: 0.8, bw: 614).bigger == nil)
        // Unknown speed: not offered either.
        #expect(picks(ram: 128, ws: 0.8, bw: nil).bigger == nil)
    }

    @Test func untestedModelsAreNeverRecommended() {
        #expect(Catalog.all.filter(\.isUntested).count == 3)
        for ram: Int64 in [8, 16, 32, 64, 128, 256, 512] {
            let p = picks(ram: ram, ws: 0.8, bw: 819)
            #expect(p.recommended?.model.isUntested != true)
            #expect(p.lighter?.model.isUntested != true)
        }
    }

    @Test func theMacIsOnePool() {
        let mac = HardwareProfile.appleSilicon(ramBytes: 16 * GiB, gpuWorkingSetBytes: Int64(Double(16 * GiB) * 0.74), bandwidthGBs: 153)
        #expect(mac.pools.count == 1 && mac.pools[0].kind == .unified)
        #expect(mac.budgetBytes == 8 * GiB)
        #expect(ModelFit.picks(profile: mac) == picks(ram: 16, ws: 0.74, bw: 153))
    }

    @Test func aGraphicsCardPlusRAMIsTwoPools() {
        // A made-up PC: 22 GiB usable on the card (fast), 48 GiB of system RAM behind it (slow).
        let pc = HardwareProfile(pools: [.init(kind: .gpu, budgetBytes: 22 * GiB, bytesPerSec: 400e9),
                                         .init(kind: .system, budgetBytes: 48 * GiB, bytesPerSec: 30e9)], ramBytes: 64 * GiB)
        let nine = Catalog.model("qwen3.5-9b")!
        // It fits on the card: full card speed.
        let onCard = ModelFit.fit(nine, profile: pc)!
        #expect(ModelFit.placement(nine, context: onCard.contextTokens, profile: pc) == [1, 0])
        #expect(onCard.estTokensPerSec == 400e9 / ModelFit.bytesPerToken(nine))
        // A smaller card: the rest spills into RAM, and the slow share dominates the time per token.
        var small = pc
        small.pools[0].budgetBytes = 4 * GiB
        let spilled = ModelFit.fit(nine, profile: small)!
        let shares = ModelFit.placement(nine, context: spilled.contextTokens, profile: small)!
        #expect(shares[0] > 0 && shares[1] > 0 && abs(shares[0] + shares[1] - 1) < 1e-12)
        let seconds = shares[0] * ModelFit.bytesPerToken(nine) / 400e9 + shares[1] * ModelFit.bytesPerToken(nine) / 30e9
        #expect(abs(spilled.estTokensPerSec! - 1 / seconds) < 1e-9)
        #expect(spilled.estTokensPerSec! < onCard.estTokensPerSec!)
        // The KV cache and buffers have to fit on the first pool, or the model can't run there.
        small.pools[0].budgetBytes = 100_000_000
        #expect(ModelFit.fit(nine, profile: small) == nil)
    }

    @Test func aTimedRunGivesAPoolItsSpeed() {
        // What a computer without a chip table does: time one model, derive the pool's speed.
        let nine = Catalog.model("qwen3.5-9b")!
        let speed = ModelFit.bytesPerSec(measuredTokensPerSec: 21, model: nine)
        let pc = HardwareProfile(pools: [.init(kind: .system, budgetBytes: 20 * GiB, bytesPerSec: speed)], ramBytes: 32 * GiB)
        #expect(abs(ModelFit.fit(nine, profile: pc)!.estTokensPerSec! - 21) < 1e-9)
    }

    @Test func tooLittleMemory() {
        let p = picks(ram: 4, ws: 0.67, bw: 68)
        #expect(p.recommended == nil)
    }

    @Test func unknownChipStillGetsAPick() {
        let p = picks(ram: 16, ws: 0.74, bw: nil)
        #expect(p.recommended?.model.id == "qwen3.5-9b")
    }
}

@Suite("Apple Silicon bandwidth")
struct ChipTests {
    @Test func parsing() {
        #expect(Chips.parse("Apple M5").family == "M5")
        #expect(Chips.parse("Apple M5").variant == .base)
        #expect(Chips.parse("Apple M4 Max").variant == .max)
        #expect(Chips.parse("Apple A18 Pro").family == "A18")
        #expect(Chips.parse("Intel(R) Core(TM) i9").family == nil)
    }

    @Test func bins() {
        #expect(Chips.bandwidth(family: "M5", variant: .base, gpuCores: 10) == 153)
        #expect(Chips.bandwidth(family: "M4", variant: .max, gpuCores: 40) == 546)
        #expect(Chips.bandwidth(family: "M4", variant: .max, gpuCores: 32) == 410)
        #expect(Chips.bandwidth(family: "M1", variant: .max, gpuCores: 24) == 400)
        // A newer chip than the table assumes at least the newest known chip of its tier.
        #expect(Chips.bandwidth(family: "M7", variant: .pro, gpuCores: nil) == 307)
    }
}

@Suite("Streaming parser")
struct SSETests {
    @Test func content() {
        let l = SSE.parse(#"data: {"choices":[{"delta":{"content":"Hi"},"finish_reason":null}]}"#)
        #expect(l == .chunk(StreamChunk(content: "Hi")))
    }

    @Test func reasoningAndToolCalls() {
        guard case .chunk(let c) = SSE.parse(#"data: {"choices":[{"delta":{"reasoning_content":"hmm","tool_calls":[{"index":0,"id":"c1","function":{"name":"web_search","arguments":"{\"q"}}]}}]}"#) else {
            Issue.record("not a chunk"); return
        }
        #expect(c.reasoning == "hmm")
        #expect(c.toolCalls == [ToolCallDelta(index: 0, id: "c1", name: "web_search", arguments: "{\"q")])
    }

    @Test func doneAndNoise() {
        #expect(SSE.parse("data: [DONE]") == .done)
        #expect(SSE.parse(": keep-alive") == .ignore)
        #expect(SSE.parse("data: {broken") == .ignore)
    }

    @Test func errors() {
        guard case .chunk(let c) = SSE.parse(#"data: {"error":{"message":"boom"}}"#) else { Issue.record("not a chunk"); return }
        #expect(c.error == "boom")
    }
}

@Suite("Web tools")
struct WebTests {
    @Test func duckDuckGo() {
        let html = """
        <div class="result"><a rel="nofollow" class="result__a" href="https://example.com/a?x=1&amp;y=2">Best <b>time</b> to visit</a>
        <a class="result__snippet" href="#">Visit in <b>June</b> &amp; July.</a></div>
        <div class="result"><a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Ficeland.is%2Fguide&amp;rut=1">Guide</a></div>
        """
        let r = DuckDuckGo.parse(html)
        #expect(r.count == 2)
        #expect(r[0] == SearchResult(title: "Best time to visit", url: "https://example.com/a?x=1&y=2", snippet: "Visit in June & July."))
        #expect(r[1].url == "https://iceland.is/guide")
    }

    @Test func htmlToText() {
        let t = HTMLText.toText("<html><head><title>T &amp; Co</title><script>evil()</script></head><body><nav>menu</nav><h2>Hello</h2><p>One&nbsp;two</p><ul><li>a</li><li>b</li></ul></body></html>")
        #expect(t.hasPrefix("T & Co"))
        #expect(t.contains("## Hello"))
        #expect(t.contains("• a"))
        #expect(!t.contains("evil"))
        #expect(!t.contains("menu"))
    }

    @Test func privateAddresses() {
        for ip in ["10.0.0.1", "127.0.0.1", "192.168.1.1", "172.16.5.4", "169.254.1.1", "100.64.0.1", "::1", "fd00::1", "fe80::1", "::ffff:10.0.0.1"] {
            #expect(NetGuard.isPrivate(ip), "\(ip) should be private")
        }
        for ip in ["8.8.8.8", "172.32.0.1", "1.1.1.1", "2606:4700::1111"] {
            #expect(!NetGuard.isPrivate(ip), "\(ip) should be public")
        }
    }

    @Test func blocksLocalURLs() {
        #expect(throws: ToolFailure.self) { try NetGuard.checkPublic("http://localhost:8080") }
        #expect(throws: ToolFailure.self) { try NetGuard.checkPublic("http://192.168.0.1/admin") }
        #expect(throws: ToolFailure.self) { try NetGuard.checkPublic("file:///etc/passwd") }
    }
}

@Suite("Folder access")
struct FolderTests {
    @Test func staysInside() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("tarn-folder-\(UUID().uuidString)")
        let root = base.appendingPathComponent("shared")
        let outside = base.appendingPathComponent("secret")
        try fm.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: outside.appendingPathComponent("key.txt"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: outside)
        defer { try? fm.removeItem(at: base) }

        let r = root.resolvingSymlinksInPath()
        #expect(try FolderAccess.inside(r, "sub", mustExist: true).lastPathComponent == "sub")
        #expect(try FolderAccess.inside(r, "new/file.txt", mustExist: false).lastPathComponent == "file.txt")
        #expect(throws: ToolFailure.self) { try FolderAccess.inside(r, "../secret/key.txt", mustExist: true) }
        #expect(throws: ToolFailure.self) { try FolderAccess.inside(r, "link/key.txt", mustExist: true) }
        #expect(throws: ToolFailure.self) { try FolderAccess.inside(r, "/etc/passwd", mustExist: true) }
    }
}

@Suite("Skills")
struct SkillTests {
    @Test func frontMatter() {
        let (meta, body) = Skills.parseFrontMatter("---\nname: Email Writer\ndescription: \"Write emails\"\nlong: >\n  one\n  two\n---\n\nDo it.\n")
        #expect(meta["name"] == "Email Writer")
        #expect(meta["description"] == "Write emails")
        #expect(meta["long"] == "one two")
        #expect(body.trimmingCharacters(in: .whitespacesAndNewlines) == "Do it.")
        #expect(Skills.slug("Email Writer!") == "email-writer")
    }

    @Test func builtInsLoad() {
        let names = Set(Skills.list().filter(\.builtIn).map(\.name))
        #expect(names == ["email-writer", "document-summary", "study-buddy"])
    }
}

@Suite("Prompt")
struct PromptTests {
    @Test func historyWithTools() {
        let user = Message(id: "u1", role: .user, createdAt: Date(), text: "weather?")
        var ai = Message(id: "a1", role: .assistant, createdAt: Date())
        ai.blocks = [
            .thinking(text: "let me search", ms: 10),
            .tool(ToolBlock(id: "c1", name: "web_search", label: "Searched", args: "{\"query\":\"weather\"}", status: .done, result: "Sunny")),
            .text("It's sunny."),
        ]
        let h = Prompt.history([user, ai])
        #expect(h.count == 4)
        #expect(h[0]["role"] as? String == "user")
        #expect(h[1]["role"] as? String == "assistant")
        #expect((h[1]["tool_calls"] as? [[String: Any]])?.count == 1)
        #expect(h[2]["role"] as? String == "tool")
        #expect(h[2]["content"] as? String == "Sunny")
        #expect(h[3]["content"] as? String == "It's sunny.")
        #expect(!h.contains { ($0["content"] as? String)?.contains("let me search") == true })
    }

    @Test func fitDropsOldTurns() {
        var msgs: [[String: Any]] = []
        for i in 0..<20 {
            msgs.append(["role": "user", "content": String(repeating: "q\(i) ", count: 200)])
            msgs.append(["role": "assistant", "content": String(repeating: "a\(i) ", count: 200)])
        }
        msgs.append(["role": "user", "content": "last question"])
        let fitted = Prompt.fit(system: "sys", history: msgs, toolsJSONLength: 0, budget: 1500)
        #expect(fitted.first?["role"] as? String == "system")
        #expect(fitted[1]["role"] as? String == "user")
        #expect(fitted.last?["content"] as? String == "last question")
        #expect(Prompt.estimateTokens(fitted) <= 1500)
    }

    @Test func attachmentsAreCapped() {
        let a = Attachment(id: "f", name: "big.txt", kind: .text, size: 10, text: String(repeating: "x", count: 5000))
        let m = Message(id: "u", role: .user, createdAt: Date(), text: "read", attachments: [a])
        let c = Prompt.userContent(m, attachmentChars: 1000)
        #expect(c.contains("only the beginning fits"))
        #expect(c.count < 1400)
    }
}

@Suite("Backup")
struct BackupTests {
    @Test func roundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tarn-backup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let zip = dir.appendingPathComponent("b.zip")
        var chat = Chat(id: "abc123", title: "Trip", createdAt: Date(), updatedAt: Date())
        chat.messages = [Message(id: "m1", role: .user, createdAt: Date(), text: "plan it")]
        var s = AppSettings()
        s.aboutYou = "I'm Sam"
        let conn = ConnectorConfig(id: "c1", name: "Files", kind: .stdio, command: "npx", args: ["-y", "x"], enabled: true)
        try Backup.export(to: zip, chats: [chat], settings: s, connectors: [conn])
        let back = try Backup.read(zip)
        #expect(back.chats.map(\.title) == ["Trip"])
        #expect(back.settings?.aboutYou == "I'm Sam")
        #expect(back.settings?.onboarded == false)
        #expect(back.connectors.first?.command == "npx")
    }

    @Test func rejectsNonBackups() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tarn-bad-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let notZip = dir.appendingPathComponent("x.zip")
        try Data("hello".utf8).write(to: notZip)
        #expect(throws: ToolFailure.self) { try Backup.read(notZip) }

        let otherZip = dir.appendingPathComponent("y.zip")
        let a = try Archive(url: otherZip, accessMode: .create)
        let d = Data("{}".utf8)
        try a.addEntry(with: "manifest.json", type: .file, uncompressedSize: Int64(d.count)) { pos, size in d.subdata(in: Int(pos)..<Int(pos) + size) }
        #expect(throws: ToolFailure.self) { try Backup.read(otherZip) }
    }

    @Test func skillPathsCannotEscape() {
        let n = Backup.restoreSkills([("../../escape/SKILL.md", Data("x".utf8)), ("ok-skill/../../../evil.txt", Data("x".utf8))])
        #expect(n == 0)
        #expect(!FileManager.default.fileExists(atPath: Paths.skills.deletingLastPathComponent().appendingPathComponent("evil.txt").path))
    }
}

@Suite("Formatting and settings")
struct MiscTests {
    @Test func water() {
        #expect(Water.format(0) == "0 mL")
        #expect(Water.format(999) == "999 mL")
        #expect(Water.format(1100) == "1.1 L")
        #expect(Water.format(250_000) == "250 L")
    }

    @Test func settingsDecodeDefaults() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"theme":"neon","idleUnloadMinutes":7,"water":{"answers":-1,"ml":5}}"#.utf8))
        #expect(s.theme == .system)
        #expect(s.idleUnloadMinutes == 15)
        #expect(s.water == WaterStats())
        #expect(s.webSearch)
    }

    @Test func splitsCommands() {
        #expect(splitArgs(#"npx -y "@scope/server name" '/a b'"#) == ["npx", "-y", "@scope/server name", "/a b"])
    }
}

@Suite("Memory")
struct MemoryTests {
    @Test func keepsFactsButNeverSecrets() {
        #expect(MemoryStore.normalize("Lives in Pune and is vegetarian.") == "Lives in Pune and is vegetarian.")
        #expect(MemoryStore.normalize("My card is 4111 1111 1111 1111") == nil)
        #expect(MemoryStore.normalize("wifi password is hunter2") == nil)
        #expect(MemoryStore.normalize("  ") == nil)
    }

    @Test func dedupesAndForgets() {
        var items = MemoryStore.adding("Name is Sam.", to: []).items
        let again = MemoryStore.adding("name is sam", to: items)
        #expect(!again.added)
        items = MemoryStore.adding("Works as a nurse in Pune.", to: items).items
        #expect(items.first?.text == "Works as a nurse in Pune.")
        let r = MemoryStore.removing(matching: "nurse", from: items)
        #expect(r.removed == 1 && r.items.count == 1)
        #expect(MemoryStore.promptSection(items)?.contains("- Name is Sam.") == true)
    }

    @Test func extractionParsingAndCues() {
        #expect(MemoryExtraction.parse("Sure! [\"Is a nurse.\", \"Has a dog named Bruno.\"]") == ["Is a nurse.", "Has a dog named Bruno."])
        #expect(MemoryExtraction.parse("<think>hmm</think>[]").isEmpty)
        #expect(MemoryExtraction.parse("nothing here").isEmpty)
        #expect(MemoryExtraction.parse("['Owns a 2019 Honda City.', 'Is learning the guitar that's acoustic.']") == ["Owns a 2019 Honda City.", "Is learning the guitar that's acoustic."])
        #expect(MemoryExtraction.worthChecking("I work night shifts as a nurse in Pune"))
        #expect(!MemoryExtraction.worthChecking("What's 2+2?"))
    }

    /// Replies seen from the 4B and 9B when the memory check is a turn of the chat started with "[".
    @Test func extractionReadsUnquotedLists() {
        #expect(MemoryExtraction.parse("[Has a cat named Pixel.]") == ["Has a cat named Pixel."])
        #expect(MemoryExtraction.parse("[Is vegan.\nIs training for a half marathon in March.]") == ["Is vegan.", "Is training for a half marathon in March."])
        #expect(MemoryExtraction.parse("[Has a partner named Sam. Has a nut allergy.]") == ["Has a partner named Sam.", "Has a nut allergy."])
        #expect(MemoryExtraction.parse("[Has a partner named Sam.]\n[Has a nut allergy.]") == ["Has a partner named Sam.", "Has a nut allergy."])
        #expect(MemoryExtraction.parse(#"[["Has a daughter named Meera."]]"#) == ["Has a daughter named Meera."])
        #expect(MemoryExtraction.parse("[Is learning the guitar that's acoustic.]") == ["Is learning the guitar that's acoustic."])
        for empty in ["[ ]", "[[]]", "[None]", "[No facts to save.]", "[No lasting facts about the user were mentioned in this message.]", "[No new facts to save.]"] {
            #expect(MemoryExtraction.parse(empty).isEmpty, "\(empty)")
        }
        #expect(MemoryExtraction.parse("[No longer eats meat.]") == ["No longer eats meat."])
        // Which models ask as a turn of the chat: the 9B and up; the 4B keeps its own prompt.
        #expect(Catalog.model("qwen3.5-9b").map { $0.quality >= MemoryExtraction.continuationQuality } == true)
        #expect(Catalog.model("qwen3.5-4b").map { $0.quality >= MemoryExtraction.continuationQuality } == false)
        #expect(MemoryExtraction.instruction().contains("don't call any tool") && MemoryExtraction.prefill == "[")
        #expect(!MemoryExtraction.instruction().contains("Already saved"))
        let told = MemoryExtraction.instruction(alreadySaved: ["Has a new puppy."])
        #expect(told.contains("Already saved from this conversation (don't repeat these):\n- Has a new puppy.\n\nReply with only a JSON array"))
    }

    @Test func chatTitlesAreCleaned() {
        #expect(ChatTitle.clean("\"Sourdough Starter Basics.\"") == "Sourdough Starter Basics")
        #expect(ChatTitle.clean("Title: **TCP vs UDP**") == "TCP vs UDP")
        #expect(ChatTitle.clean("\n\nPhotosynthèse expliquée\n") == "Photosynthèse expliquée")
        #expect(ChatTitle.clean("<think>x</think>Kyoto Budget Trip") == "Kyoto Budget Trip")
        // The answer going on instead of a title: the caller keeps the first words of the message.
        #expect(ChatTitle.clean("Yellow leaves on tomato plants usually point to one of these issues:") == nil)
        #expect(ChatTitle.clean("") == nil)
        #expect(!ChatTitle.instruction.contains("\"") && ChatTitle.instruction.contains("at most five words"))
        #expect(Catalog.model("qwen3.5-2b").map { $0.quality < ChatTitle.continuationQuality } == true)
        #expect(Catalog.model("qwen3.5-4b").map { $0.quality >= ChatTitle.continuationQuality } == true)
    }

    @Test func memoriesComeInAFixedOrder() {
        // Saved one after another: the dog first, the guitar last.
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let texts = ["Has a dog named Bruno.", "Is vegetarian.", "Lives in Pune.", "Works as a nurse.", "Is learning fingerstyle guitar and practices daily."]
        let items = texts.enumerated().map { MemoryItem(id: "m\($0.offset)", text: $0.element, createdAt: t0.addingTimeInterval(Double($0.offset) * 60)) }
        let section = MemoryStore.promptSection(items) ?? ""
        // Constraints first, then the rest in the order they were saved; no regrouping per message.
        #expect(section.contains("Always respect these whenever they apply:\n- Is vegetarian.\nOther things you know:\n- Has a dog named Bruno.\n- Lives in Pune.\n- Works as a nurse.\n- Is learning fingerstyle guitar and practices daily."))
        #expect(!section.contains("relevant to this message"))
        // However the list happens to be stored.
        #expect(MemoryStore.promptSection(items.reversed()) == section)
        #expect(MemoryStore.promptSection(items.shuffled()) == section)
    }

    @Test func tooManyMemoriesKeepConstraintsAndTheNewest() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var items = (0..<60).map { MemoryItem(id: String(format: "m%02d", $0), text: "Fact number \($0) about the user.", createdAt: t0.addingTimeInterval(Double($0))) }
        items.append(MemoryItem(id: "old", text: "Is allergic to peanuts.", createdAt: t0.addingTimeInterval(-1000)))
        let section = MemoryStore.promptSection(items) ?? ""
        #expect(section.contains("- Is allergic to peanuts."))
        #expect(section.contains("- Fact number 59 about the user."))
        #expect(!section.contains("- Fact number 0 about the user."))
        #expect(section.components(separatedBy: "\n- ").count - 1 == MemoryStore.promptItems)
    }

    /// The point of the fixed order: with the same memories, the system prompt is the same bytes
    /// on every turn, whatever the newest message is about, so llama-server reuses the whole chat.
    @Test func systemPromptIsIdenticalAcrossTurns() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let memories = ["Has a dog named Bruno.", "Is vegetarian.", "Lives in Pune.", "Works night shifts as a nurse.", "Is studying for CA finals in May."]
            .enumerated().map { MemoryItem(id: "m\($0.offset)", text: $0.element, createdAt: t0.addingTimeInterval(Double($0.offset))) }
        var settings = AppSettings()
        settings.memoryEnabled = true
        let tools: Set<String> = ["remember", "forget", "search_past_chats", "web_search", "fetch_page"]
        let turns = ["Hi there", "Suggest a dinner for tonight", "Where can I walk my dog in Pune?", "How do I study for CA finals?",
                     "Any tips for night shifts?", "Thanks!", "Something about Bruno", "Plan my weekend"]
        var chat = Chat(id: "c", title: "New chat", createdAt: t0, updatedAt: t0)
        var prompts: [String] = []
        for (i, text) in turns.enumerated() {
            chat.messages.append(Message(id: "u\(i)", role: .user, createdAt: t0.addingTimeInterval(Double(i) * 120), text: text))
            prompts.append(Prompt.system(chat: chat, settings: settings, toolNames: tools, skills: [], memories: memories, now: t0))
            chat.messages.append(Message(id: "a\(i)", role: .assistant, createdAt: t0.addingTimeInterval(Double(i) * 120 + 5), blocks: [.text("Sure.")]))
        }
        #expect(Set(prompts).count == 1)
        #expect(prompts[0].contains("- Has a dog named Bruno."))
        // A newly saved memory changes it, once.
        let more = memories + [MemoryItem(id: "m9", text: "Has a cat named Mochi.", createdAt: t0.addingTimeInterval(99))]
        let after = Prompt.system(chat: chat, settings: settings, toolNames: tools, skills: [], memories: more, now: t0)
        #expect(after != prompts[0])
        chat.messages.append(Message(id: "u9", role: .user, createdAt: t0.addingTimeInterval(9999), text: "And my cat?"))
        #expect(Prompt.system(chat: chat, settings: settings, toolNames: tools, skills: [], memories: more, now: t0) == after)
    }

    /// Facts saved from this chat are already in it: the system prompt stays the same when the
    /// memory check or `remember` saves one, and they come back once summarized away.
    @Test func factsSavedInThisChatDontChangeItsSystemPrompt() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let before = [MemoryItem(id: "m0", text: "Has a dog named Bruno.", createdAt: t0)]
        var settings = AppSettings()
        settings.memoryEnabled = true
        var chat = Chat(id: "c", title: "New chat", createdAt: t0, updatedAt: t0)
        chat.messages = [Message(id: "u0", role: .user, createdAt: t0, text: "I'm a nurse in Pune. Any tips for night shifts?"),
                         Message(id: "a0", role: .assistant, createdAt: t0, blocks: [.text("Sure.")], status: .done)]
        let turn1 = Prompt.system(chat: chat, settings: settings, toolNames: ["remember"], skills: [], memories: before, now: t0)
        // The memory check saved two facts after the first answer; the model saved one with remember in the next.
        chat.messages[1].memorySaved = ["Is a nurse in Pune.", "Works night shifts."]
        var a1 = Message(id: "a1", role: .assistant, createdAt: t0, status: .done)
        a1.blocks = [.tool(ToolBlock(id: "t", name: "remember", label: "", args: #"{"fact":"Has a cat named Mochi."}"#, status: .done, result: "Saved to memory.")), .text("Noted.")]
        chat.messages += [Message(id: "u1", role: .user, createdAt: t0, text: "Also I have a cat, Mochi."), a1]
        let after = before + ["Is a nurse in Pune.", "Works night shifts.", "Has a cat named Mochi."].enumerated().map {
            MemoryItem(id: "n\($0.offset)", text: $0.element, createdAt: t0.addingTimeInterval(Double($0.offset + 1)))
        }
        #expect(Prompt.system(chat: chat, settings: settings, toolNames: ["remember"], skills: [], memories: after, now: t0) == turn1)
        // Another chat sees them.
        let other = Chat(id: "d", title: "New chat", createdAt: t0, updatedAt: t0)
        #expect(Prompt.system(chat: other, settings: settings, toolNames: ["remember"], skills: [], memories: after, now: t0).contains("- Has a cat named Mochi."))
        // Summarized away: back in the prompt (which changes then anyway, for the summary).
        chat.compaction = ChatCompaction(summary: "The user is a nurse in Pune.", throughId: "a1", createdAt: t0)
        #expect(Prompt.system(chat: chat, settings: settings, toolNames: ["remember"], skills: [], memories: after, now: t0).contains("- Works night shifts."))
    }

    @Test func searchesPastChats() {
        var a = Chat(id: "a1", title: "Goa trip", createdAt: Date(), updatedAt: Date())
        a.messages = [Message(id: "m", role: .user, createdAt: Date(), text: "Book a beach shack in Goa for December")]
        var b = Chat(id: "b1", title: "Tax", createdAt: Date(), updatedAt: Date())
        b.messages = [Message(id: "n", role: .user, createdAt: Date(), text: "File my taxes")]
        let out = PastChats.search("goa beach", in: [a, b], excluding: "b1")
        #expect(out.contains("Goa trip"))
        #expect(!out.contains("Tax"))
        #expect(PastChats.search("goa", in: [a], excluding: "a1") == "No earlier chats mention that.")
    }
}

@Suite("Images")
struct ImageTests {
    @Test func recentImagesSentAsPixelsOlderAsNotes() {
        func msg(_ id: String, image: Bool) -> Message {
            Message(id: id, role: .user, createdAt: Date(), text: "look",
                    attachments: image ? [Attachment(id: "i\(id)", name: "\(id).png", kind: .image, size: 1, text: "", file: "i\(id).jpg")] : nil)
        }
        let msgs = [msg("1", image: true), msg("2", image: true), msg("3", image: true)]
        let h = Prompt.history(msgs, imageDataURL: { _ in "data:image/jpeg;base64,AAAA" })
        #expect(h[0]["content"] is String)
        #expect((h[0]["content"] as? String)?.contains("[An image was attached here: 1.png]") == true)
        #expect((h[2]["content"] as? [[String: Any]])?.contains { $0["type"] as? String == "image_url" } == true)
        #expect(Prompt.needsVision(msgs))
        #expect(!Prompt.needsVision([msg("4", image: false)]))
        #expect(Prompt.estimateTokens(h) > 2000)
    }

    @Test func everyModelHasVision() {
        #expect(Catalog.all.allSatisfy { $0.vision?.sha256.count == 64 })
    }
}

@Suite("Chat folders")
struct ChatGroupTests {
    /// Each test gets its own chats folder and groups.json, so parallel tests never collide.
    func scratch() throws -> (store: ChatStore, root: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tarn-groups-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("chats"), withIntermediateDirectories: true)
        return (reopen(root), root)
    }

    /// A fresh store over the same files: what the next launch would see.
    func reopen(_ root: URL) -> ChatStore {
        ChatStore(dir: root.appendingPathComponent("chats"), groupsFile: root.appendingPathComponent("groups.json"))
    }

    func chat(_ id: String, _ title: String, text: String = "hello", updated: Date = Date()) -> Chat {
        var c = Chat(id: id, title: title, createdAt: updated, updatedAt: updated)
        c.messages = [Message(id: "m-\(id)", role: .user, createdAt: updated, text: text)]
        return c
    }

    @Test func createRenameDelete() throws {
        let (store, root) = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        store.save(chat("a1", "Goa trip"))
        store.save(chat("b1", "Taxes"))

        #expect(store.createGroup("  \n ") == nil)
        let work = try #require(store.createGroup("  Work\nstuff  "))
        #expect(work.name == "Work stuff")
        store.createGroup("archive")
        #expect(store.groups.map(\.name) == ["archive", "Work stuff"])

        store.renameGroup(work.id, "Admin")
        store.renameGroup(work.id, "   ")
        #expect(store.groups.map(\.name) == ["Admin", "archive"])

        #expect(store.move("a1", to: work.id))
        #expect(store.move("b1", to: work.id))
        store.deleteGroup(work.id)
        #expect(store.groups.map(\.name) == ["archive"])
        #expect(store.chats.count == 2)
        #expect(store.chats.values.allSatisfy { $0.groupId == nil })

        // On disk too: the folder is gone and its chats are back in the main list.
        let next = reopen(root)
        #expect(next.groups.map(\.name) == ["archive"])
        #expect(Set(next.summaries.map(\.id)) == ["a1", "b1"])
        #expect(next.chats.values.allSatisfy { $0.groupId == nil })
    }

    @Test func moveInAndOut() throws {
        let (store, root) = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        store.save(chat("a1", "Goa trip"))
        let trips = try #require(store.createGroup("Trips"))

        #expect(store.move("a1", to: trips.id))
        #expect(!store.move("a1", to: trips.id))
        #expect(!store.move("a1", to: "no-such-folder"))
        #expect(!store.move("missing", to: trips.id))
        #expect(store.chats["a1"]?.groupId == trips.id)
        #expect(reopen(root).chats["a1"]?.groupId == trips.id)

        #expect(store.move("a1", to: nil))
        #expect(store.chats["a1"]?.groupId == nil)
        #expect(reopen(root).chats["a1"]?.groupId == nil)
    }

    @Test func collapsedStateIsRemembered() throws {
        let (store, root) = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let g = try #require(store.createGroup("Work"))
        #expect(!g.collapsed)
        store.setGroupCollapsed(g.id, true)
        #expect(reopen(root).groups.first?.collapsed == true)
        store.setGroupCollapsed(g.id, false)
        #expect(reopen(root).groups.first?.collapsed == false)
    }

    @Test func oldChatsDecodeWithoutAFolder() throws {
        // A chat file from before folders existed. `folder` is the shared folder on disk, not a ChatGroup.
        let json = #"{"createdAt":"2026-10-01T09:00:00Z","folder":"/Users/sam/Trips","id":"old1","messages":[{"blocks":[],"createdAt":"2026-10-01T09:00:00Z","id":"m1","role":"user","text":"Plan Goa"}],"pinned":false,"title":"Goa","updatedAt":"2026-10-01T09:05:00Z"}"#
        let old = try JSONFile.decoder.decode(Chat.self, from: Data(json.utf8))
        #expect(old.groupId == nil)
        #expect(old.folder == "/Users/sam/Trips")

        var filed = old
        filed.groupId = "g1"
        let back = try JSONFile.decoder.decode(Chat.self, from: JSONFile.encoder.encode(filed))
        #expect(back.groupId == "g1")
        #expect(back.folder == "/Users/sam/Trips")

        // A folder needs an id and a name; the other fields fall back to defaults.
        let g = try JSONFile.decoder.decode(ChatGroup.self, from: Data(#"{"id":"g1","name":"  Work  ","collapsed":"yes"}"#.utf8))
        #expect(g.name == "Work")
        #expect(!g.collapsed)
        #expect(throws: DecodingError.self) { try JSONFile.decoder.decode(ChatGroup.self, from: Data(#"{"id":"g1","name":"  "}"#.utf8)) }
        #expect(throws: DecodingError.self) { try JSONFile.decoder.decode(ChatGroup.self, from: Data(#"{"id":"../x","name":"Work"}"#.utf8)) }
    }

    @Test func searchFindsChatsInFolders() throws {
        let (store, root) = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        store.save(chat("a1", "Trip ideas", text: "Book a beach shack in Goa"))
        store.save(chat("b1", "Taxes", text: "File my taxes"))
        let trips = try #require(store.createGroup("Trips"))
        store.move("a1", to: trips.id)

        #expect(store.search("goa").map(\.id) == ["a1"])
        #expect(store.search("trip ideas").map(\.id) == ["a1"])
        #expect(store.search("goa").first?.groupId == trips.id)
    }

    @MainActor @Test func folderChatsLeaveTheDateList() {
        let now = Date()
        var a = chat("a1", "Older", updated: now.addingTimeInterval(-300))
        var b = chat("b1", "Newest", updated: now)
        var c = chat("c1", "Pinned", updated: now.addingTimeInterval(-600))
        let d = chat("d1", "Loose", updated: now.addingTimeInterval(-60))
        var e = chat("e1", "Folder was deleted", updated: now.addingTimeInterval(-30))
        a.groupId = "g1"; b.groupId = "g1"; c.groupId = "g1"; c.pinned = true
        e.groupId = "gone"
        // Newest first, as ChatStore.summaries returns them.
        let split = SidebarView.split([b, e, d, a, c].map(ChatSummary.init), groups: [ChatGroup(id: "g1", name: "Trips", createdAt: now)])
        #expect(split.inFolder["g1"]?.map(\.id) == ["c1", "b1", "a1"])
        #expect(split.rest.map(\.id) == ["e1", "d1"])
    }

    /// The actions the sidebar calls. Uses the test scheme's scratch data folder, never a real profile.
    @MainActor @Test func sidebarActions() throws {
        try #require(ProcessInfo.processInfo.environment["TARN_DATA_DIR"] != nil)
        let model = AppModel()
        let id = "folder-test-\(UUID().uuidString.prefix(8))"
        model.store.save(chat(id, "Draft"))
        defer { model.deleteChat(id) }
        model.openChat(id)

        // "Move to folder ▸ New folder…" with an empty name.
        model.createGroup("  ", moving: id)
        let group = try #require(model.groups.first { $0.id == model.store.chats[id]?.groupId })
        #expect(group.name == "New folder")
        #expect(model.current?.groupId == group.id)
        #expect(model.summaries.first { $0.id == id }?.groupId == group.id)

        // Drops: a stray string (say, a file path) is refused; a chat already there doesn't count.
        #expect(!model.moveChats(["/Users/sam/notes.txt"], to: group.id))
        #expect(!model.moveChats([id], to: group.id))
        model.moveChat(id, to: nil)
        #expect(model.moveChats([id], to: group.id))

        model.deleteGroup(group.id)
        #expect(!model.groups.contains { $0.id == group.id })
        #expect(model.store.chats[id] != nil)
        #expect(model.current?.groupId == nil)
        #expect(model.summaries.first { $0.id == id }?.groupId == nil)
    }

    @Test func backupKeepsFolders() throws {
        let (store, root) = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let zip = root.appendingPathComponent("b.zip")
        let t = Date(timeIntervalSince1970: 1_790_000_000) // whole seconds survive ISO 8601
        let work = ChatGroup(id: "g1", name: "Work", createdAt: t, collapsed: true)
        let trips = ChatGroup(id: "g2", name: "Trips", createdAt: t)
        var filed = chat("a1", "Q3 plan")
        filed.groupId = "g1"
        try Backup.export(to: zip, chats: [filed, chat("b1", "Loose")], groups: [trips, work], settings: AppSettings(), connectors: [])

        let back = try Backup.read(zip)
        #expect(back.groups == [trips, work])
        #expect(back.chats.first { $0.id == "a1" }?.groupId == "g1")
        #expect(back.chats.first { $0.id == "b1" }?.groupId == nil)

        // Restoring on a new Mac brings back the folders with their chats in them.
        for c in back.chats { store.save(c) }
        store.importGroups(back.groups, replace: true)
        let next = reopen(root)
        #expect(next.groups == [trips, work])
        #expect(next.chats["a1"]?.groupId == "g1")

        // Merging into a Mac that already has folders leaves those as they are.
        let (mine, mineRoot) = try scratch()
        defer { try? FileManager.default.removeItem(at: mineRoot) }
        let office = try #require(mine.createGroup("Office"))
        mine.importGroups([ChatGroup(id: office.id, name: "Renamed elsewhere", createdAt: t), work, work], replace: false)
        #expect(reopen(mineRoot).groups.map(\.name) == ["Office", "Work"])

        // Backups from before folders have no groups.json.
        let oldZip = root.appendingPathComponent("old.zip")
        let archive = try Archive(url: oldZip, accessMode: .create)
        let manifest = Data(#"{"format":"tarn-backup","version":1}"#.utf8)
        let oldChat = try JSONFile.encoder.encode(chat("old1", "Old"))
        for (path, d) in [("manifest.json", manifest), ("chats/old1.json", oldChat)] {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(d.count)) { pos, size in d.subdata(in: Int(pos)..<Int(pos) + size) }
        }
        let old = try Backup.read(oldZip)
        #expect(old.groups.isEmpty)
        #expect(old.chats.map(\.id) == ["old1"])
    }
}

@Suite("Documents")
struct DocumentTests {
    func scratchFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tarn-docs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func wordRoundTrip() throws {
        let dir = try scratchFolder()
        let url = dir.appendingPathComponent("summary.docx")
        try Documents.write("# Q4 launch\n- **Owner:** Priya\n- [ ] Fix checkout\n1. Ship on Friday", to: url)
        let data = try Data(contentsOf: url)
        #expect(data.starts(with: Data("PK".utf8)))   // a real .docx is a zip package
        let text = try #require(try Documents.text(url, data))
        #expect(text.contains("Q4 launch") && text.contains("Owner: Priya") && text.contains("Fix checkout") && text.contains("Ship on Friday"))
        #expect(!text.contains("**") && !text.contains("# "))
    }

    @Test func markdownTablesBecomeWordTables() throws {
        let dir = try scratchFolder()
        let url = dir.appendingPathComponent("plan.docx")
        try Documents.write("## Action items\n\n| Owner | Task |\n|-------|------|\n| Rahul | Fix *Android* checkout |\n\n---\nNext sync Tuesday", to: url)
        let text = try #require(try Documents.text(url, try Data(contentsOf: url)))
        #expect(text.contains("Owner") && text.contains("Rahul") && text.contains("Fix Android checkout") && text.contains("Next sync Tuesday"))
        #expect(!text.contains("|") && !text.contains("---") && !text.contains("*"))
    }

    @Test func readFileReadsPDFsAndWord() async throws {
        let dir = try scratchFolder()
        // A one-page PDF with real text.
        let pdf = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = CGContext(consumer: CGDataConsumer(data: pdf)!, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSAttributedString(string: "Security deposit: six months of rent", attributes: [.font: NSFont.systemFont(ofSize: 14)]).draw(at: CGPoint(x: 72, y: 700))
        NSGraphicsContext.restoreGraphicsState()
        ctx.endPDFPage()
        ctx.closePDF()
        try (pdf as Data).write(to: dir.appendingPathComponent("lease.pdf"))
        try Documents.write("Notes from **today**", to: dir.appendingPathComponent("notes.docx"))

        var chat = Chat(id: "d1", title: "Docs", createdAt: Date(), updatedAt: Date())
        chat.folder = dir.path
        let ctxTool = ToolContext(chat: chat)
        let lease = try await ReadFileTool().run(["path": "lease.pdf"], ctxTool)
        #expect(lease.contains("Security deposit: six months of rent"))
        let notes = try await ReadFileTool().run(["path": "notes.docx"], ctxTool)
        #expect(notes.contains("Notes from today"))
        // The model sometimes starts paths with the shared folder's own name.
        let folderName = dir.lastPathComponent
        let viaName = try await ReadFileTool().run(["path": "\(folderName)/notes.docx"], ctxTool)
        #expect(viaName.contains("Notes from today"))
        let listed = try await ListFilesTool().run(["path": folderName], ctxTool)
        #expect(listed.contains("lease.pdf"))
        // Word files are never edited in place (that would drop their formatting).
        await #expect(throws: ToolFailure.self) {
            _ = try await EditFileTool().run(["path": "notes.docx", "old_text": "today", "new_text": "Monday"], ctxTool)
        }
        // write_file to .docx makes a Word document.
        _ = try await WriteFileTool().run(["path": "clean.docx", "content": "# Clean\n- one"], ctxTool)
        let clean = try Data(contentsOf: dir.appendingPathComponent("clean.docx"))
        #expect(clean.starts(with: Data("PK".utf8)))
    }

    @Test func attachingAWordDocument() throws {
        let dir = try scratchFolder()
        let url = dir.appendingPathComponent("cover-letter.docx")
        try Documents.write("Dear hiring team,\nI build **fintech** products.", to: url)
        let a = try Attachments.read(url)
        #expect(a.kind == .text)
        #expect(a.text.contains("I build fintech products."))
    }
}

@Suite("Save reminder")
struct SaveReminderTests {
    @Test func detectsRequestsForFiles() {
        #expect(AppModel.wantsFile("Turn my notes into a clean summary and save it as a Word doc."))
        #expect(AppModel.wantsFile("Make a packing list file for it."))
        #expect(AppModel.wantsFile("Write the plan to plan.md"))
        #expect(AppModel.wantsFile("Create a document with the action items"))
        #expect(!AppModel.wantsFile("Write a short LinkedIn post about our launch."))
        #expect(!AppModel.wantsFile("Summarize this document for me."))
        #expect(!AppModel.wantsFile("What files are in this folder?"))
    }
}

@Suite("Download speed")
struct DownloadSpeedTests {
    @Test func ignoresTheSecondSpentConnecting() {
        let t0 = Date(timeIntervalSince1970: 0)
        var meter = SpeedMeter()
        meter.restart(at: t0)
        meter.add(16_000, at: t0.addingTimeInterval(1.0))       // connecting: almost nothing arrives
        #expect(meter.bytesPerSec == 0)                          // so no "about 113 hours left"
        meter.add(20_000_000, at: t0.addingTimeInterval(2.0))
        #expect(meter.bytesPerSec == 20_000_000)
        #expect(Fmt.eta((5.7e9 - 20_016_000) / meter.bytesPerSec) == "about 5 minutes")
    }

    @Test func keepsTheLastSpeedAcrossAResume() {
        let t0 = Date(timeIntervalSince1970: 0)
        var meter = SpeedMeter()
        meter.restart(at: t0)
        meter.add(1_000, at: t0.addingTimeInterval(1))
        meter.add(10_000_000, at: t0.addingTimeInterval(2))
        meter.restart(at: t0.addingTimeInterval(60))
        meter.add(1_000, at: t0.addingTimeInterval(61))
        #expect(meter.bytesPerSec == 10_000_000)
        meter.add(30_000_000, at: t0.addingTimeInterval(62))
        #expect(abs(meter.bytesPerSec - 16_000_000) < 1)
    }
}

@Suite("Pixel touches")
struct PixelTests {
    @Test func sceneFollowsTheClock() {
        func at(_ hour: Int) -> Date { Calendar.current.date(bySettingHour: hour, minute: 30, second: 0, of: Date())! }
        #expect(PixelTime.phase(at: at(6)) == "dawn")
        #expect(PixelTime.phase(at: at(12)) == "day")
        #expect(PixelTime.phase(at: at(18)) == "dusk")
        #expect(PixelTime.phase(at: at(23)) == "night")
        #expect(PixelTime.phase(at: at(3)) == "night")
        #expect(PixelTime.asset("Lake", at: at(18)) == "LakeDusk")
    }

    @Test func everyTimeOfDayHasItsImages() {
        for phase in ["Dawn", "Day", "Dusk", "Night"] {
            for (name, size) in [("Greet\(phase)", CGSize(width: 52, height: 32)), ("Lake\(phase)", CGSize(width: 140, height: 77)), ("Lake\(phase)Dry", CGSize(width: 140, height: 77))] {
                let image = NSImage(named: name)
                #expect(image != nil, "\(name) is missing from the asset catalog")
                #expect(image?.size == size)
            }
        }
    }

    @Test func waterLevelsUpAtMilestones() {
        #expect(Water.milestone(from: 998.9, to: 1000.0) == 1000)
        #expect(Water.milestone(from: 1000.0, to: 1001.1) == nil)
        #expect(Water.milestone(from: 5, to: 6.1) == nil)
        #expect(Water.level(0).level == 1)
        #expect(Water.level(500).progress == 0.5)
        #expect(Water.level(1000).level == 2)
        #expect(Water.level(1000).next == 10_000)
        #expect(Water.level(2_000_000).next == nil)
        #expect(Water.format(999.4) == "999 mL")
        #expect(Water.format(999.9) == "1.0 L")     // never "1000 mL"
        #expect(Water.format(1001) == "1.0 L")
    }

    @Test func dropSpriteRowsLineUp() {
        #expect(Set(PixelDrop.rows.map(\.count)) == [8])
        for row in PixelDrop.rows { for ch in row where ch != "." { #expect(PixelDrop.colors[ch] != nil) } }
    }
}


@Suite("Engine errors people can read")
@MainActor
struct EngineErrorTests {
    // The chat shows error.localizedDescription. Before build 8 these read
    // "The operation couldn’t be completed. (Tarn.Engine.EngineError error 0.)"
    @Test func everyEngineErrorReadsLikeASentence() {
        for error in [Engine.EngineError.missing, .exited("Your Mac didn’t have enough free memory to load the AI."), .timeout, .noPort] {
            let text = error.localizedDescription
            #expect(!text.contains("EngineError"), "raw error text: \(text)")
            #expect(!text.contains("couldn’t be completed"), "generic error text: \(text)")
        }
    }

    @Test func aCrashKeepsItsReason() {
        let reason = Engine.friendlyStartError("ggml_metal: failed to allocate buffer")
        #expect(Engine.EngineError.exited(reason).localizedDescription == reason)
        #expect(reason.contains("memory"))
    }

    @Test func missingEngineSaysWhatToDo() {
        // The test host's bundle exists, so this is the "engine file is gone" message.
        #expect(Engine.EngineError.missing.localizedDescription.contains("Download Tarn again"))
    }
}

@Suite("The rule matches its reference")
struct PortableRuleTests {
    struct Case: Decodable {
        struct Mac: Decodable { let ramGB: Int64; let workingSetShare: Double; let bandwidthGBs: Double? }
        struct Pool: Decodable { let kind: String; let budgetBytes: Int64; let bytesPerSec: Double? }
        struct Profile: Decodable { let ramBytes: Int64; let pools: [Pool] }
        struct Expect: Decodable {
            let budgetBytes: Int64
            let recommended: String?
            let recommendedContext: Int?
            let recommendedFootprint: Int64?
            let lighter: String?
            let bigger: String?
            let biggerContext: Int?
            /// Faster answers' extra memory fits next to the pick at its context step.
            let recommendedSpeedUp: Bool?
            let lighterSpeedUp: Bool?
        }
        let name: String
        let mac: Mac?
        let profile: Profile
        let expect: Expect
    }

    /// scripts/fit-vectors.json is written by scripts/model_fit.py, the rule in plain Python.
    /// The Mac app has to give the same answers, and so does any port to another system.
    @Test func swiftAndReferenceAgree() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: root.appendingPathComponent("scripts/fit-vectors.json")))
        #expect(cases.count >= 15)
        for c in cases {
            let profile = HardwareProfile(pools: c.profile.pools.map { .init(kind: .init(rawValue: $0.kind)!, budgetBytes: $0.budgetBytes, bytesPerSec: $0.bytesPerSec) },
                                          ramBytes: c.profile.ramBytes)
            if let mac = c.mac {
                let ram = mac.ramGB * GiB
                let built = HardwareProfile.appleSilicon(ramBytes: ram, gpuWorkingSetBytes: Int64(Double(ram) * mac.workingSetShare), bandwidthGBs: mac.bandwidthGBs)
                #expect(built == profile, "\(c.name): the Mac's profile")
            }
            let p = ModelFit.picks(profile: profile)
            #expect(p.budgetBytes == c.expect.budgetBytes, "\(c.name): budget")
            #expect(p.recommended?.model.id == c.expect.recommended, "\(c.name): recommended")
            #expect(p.recommended?.contextTokens == c.expect.recommendedContext, "\(c.name): recommended context")
            #expect(p.recommended?.footprintBytes == c.expect.recommendedFootprint, "\(c.name): recommended footprint")
            #expect(p.lighter?.model.id == c.expect.lighter, "\(c.name): lighter")
            #expect(p.bigger?.model.id == c.expect.bigger, "\(c.name): most capable")
            #expect(p.bigger?.contextTokens == c.expect.biggerContext, "\(c.name): most capable context")
            #expect(p.recommended.map { ModelFit.speedUpFits($0, profile: profile) } ?? false == c.expect.recommendedSpeedUp, "\(c.name): faster answers fit (recommended)")
            #expect(p.lighter.map { ModelFit.speedUpFits($0, profile: profile) } ?? false == c.expect.lighterSpeedUp, "\(c.name): faster answers fit (lighter)")
        }
    }
}

@Suite("Split models")
struct SplitModelTests {
    @Test func largeModelsAreSeveralFiles() {
        let big = Catalog.model("qwen3.8-flash-next")!
        let items = big.downloadItems
        #expect(items.count == 4)
        #expect(items.map(\.fileName) == ["qwen3.8-flash-next-00001-of-00004.gguf", "qwen3.8-flash-next-00002-of-00004.gguf",
                                          "qwen3.8-flash-next-00003-of-00004.gguf", "qwen3.8-flash-next-00004-of-00004.gguf"])
        #expect(items.reduce(0) { $0 + $1.size } == big.file.size)
        #expect(items.allSatisfy { $0.sha256.count == 64 && $0.url.absoluteString.contains(big.file.revision) })
        #expect(items[0].sha256 == big.file.sha256)
        // Every other model is still one file with the name it always had.
        let nine = Catalog.model("qwen3.5-9b")!
        #expect(nine.downloadItems.map(\.fileName) == ["qwen3.5-9b.gguf"])
        #expect(nine.downloadItems[0].url == nine.downloadURL)
        #expect(InstalledModel(id: "x", fileName: "x.gguf", sha256: "", size: 1, installedAt: Date()).fileNames == ["x.gguf"])
    }

    @Test func aFullDiskSuggestsALighterModel() {
        let lighter = DownloadSpace.Option(label: "Lighter (4B)", sizeBytes: 2_740_000_000, installed: false)
        let text = DownloadSpace.message(needed: 6_180_000_000, free: 3_500_000_000, smaller: lighter)
        #expect(text.contains("needs 6.2 GB of free space and this Mac has 3.5 GB"))
        #expect(text.contains("choose Lighter (4B) instead, which needs 2.7 GB"))
        let here = DownloadSpace.Option(label: "Lighter (4B)", sizeBytes: 2_740_000_000, installed: true)
        #expect(DownloadSpace.message(needed: 6_180_000_000, free: 3_500_000_000, smaller: here).contains("switch to Lighter (4B), which is already downloaded"))
        // Nothing lighter fits either: only the plain advice.
        #expect(DownloadSpace.message(needed: 6_180_000_000, free: 100_000_000, smaller: nil).hasSuffix("Free up some space and try again."))
    }

    @Test func finishedPartsAreKept() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tarn-split-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // Nothing listens on this address: fetching a part that is already finished would fail.
        let dead = URL(string: "http://127.0.0.1:9/part")!
        let items = (1...3).map { i in
            ModelDownloader.Item(url: dead, dest: dir.appendingPathComponent("m-0000\(i)-of-00003.gguf"), size: Int64(i * 10), sha256: String(repeating: "0", count: 64))
        }
        for item in items.prefix(2) { try Data(count: Int(item.size)).write(to: item.dest) }
        try Data(count: 7).write(to: items[2].dest.appendingPathExtension("part"))
        #expect(ModelDownloader.bytesOnDisk(items) == 10 + 20 + 7)
        // All three complete: there is nothing left to fetch, so no network is touched.
        try FileManager.default.removeItem(at: items[2].dest.appendingPathExtension("part"))
        try Data(count: 30).write(to: items[2].dest)
        try await ModelDownloader(items: items, onProgress: { _ in }, onVerifying: {}).run()
        #expect(ModelDownloader.bytesOnDisk(items) == 60)
    }
}

@Suite("Pixel sky")
struct PixelSkyTests {
    @Test func everyTimeOfDayHasItsFrames() {
        for phase in ["Dawn", "Day", "Dusk", "Night"] {
            for i in 0..<PixelFramesView.frames {
                #expect(NSImage(named: "Backdrop\(phase)\(i)") != nil, "Backdrop\(phase)\(i)")
            }
        }
    }

    @Test func theLookIsAChoiceLikeTheOthers() throws {
        let saved = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"theme":"pixel"}"#.utf8))
        #expect(saved.theme == .pixel)
        #expect(ThemeChoice.allCases.map(\.label) == ["System", "Light", "Dark", "Pixel sky"])
    }
}

@Suite("Outside the chat window")
struct OutsideTests {
    @Test func everyActionHasItsWords() {
        for action in TextAction.allCases {
            #expect(!action.label.isEmpty && !action.symbol.isEmpty)
            #expect(action.instruction(language: "Hindi").count > 20)
        }
        #expect(TextAction.translate.instruction(language: "Hindi").contains("Hindi"))
        // Text already in the Mac's language must still go somewhere, also on an English-only Mac.
        #expect(TextAction.secondLanguage(after: "English", among: ["English", "Hindi"]) == "Hindi")
        #expect(TextAction.secondLanguage(after: "English", among: ["English"]) == "Spanish")
        #expect(TextAction.secondLanguage(after: "Hindi", among: ["Hindi"]) == "English")
        #expect(TextAction.translate.instruction(language: "English", otherwise: "Hindi").contains("into Hindi instead"))
        // Text meant for another app must come back bare, with nothing around it.
        #expect(TextAction.allCases.filter(\.producesText).allSatisfy { $0.instruction().contains("Reply with only") || $0 == .continueWriting })
        #expect(TextAction.custom("Make it rhyme", producesText: true).contains("Reply with only"))
        #expect(TextAction.custom("What is this?", producesText: false) == "What is this?")
    }

    @Test func readsTheTextInAPicture() async {
        // Draw two lines of text into a picture and read them back.
        let size = NSSize(width: 520, height: 140)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 28), .foregroundColor: NSColor.black]
            ("Invoice 4471" as NSString).draw(at: NSPoint(x: 20, y: 80), withAttributes: attrs)
            ("Total due 250 dollars" as NSString).draw(at: NSPoint(x: 20, y: 30), withAttributes: attrs)
            return true
        }
        let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let text = await TextRecognition.read(cg)
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.count == 2)
        #expect(lines.first?.contains("4471") == true)
        #expect(lines.last?.contains("250") == true)
    }

    @Test func newSettingsHaveSafeDefaults() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(s.pasteForMe == false && s.autoRename == false && s.watchedFolders.isEmpty)
        #expect(s.quickBar && s.menuBarIcon && s.quickBarShortcut == "option+space")
    }
}

