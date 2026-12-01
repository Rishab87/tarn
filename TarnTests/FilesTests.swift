import AppKit
import Foundation
import Testing
@testable import Tarn

/// A fresh folder under the system temp directory, removed by the caller.
private func scratch(_ name: String = "files") -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("tarn-\(name)-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func write(_ text: String, _ url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? Data(text.utf8).write(to: url)
}

private func read(_ url: URL) -> String? { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }

private func facts(_ url: URL, kind: FileKind, text: String, date: Date? = nil) -> FileFacts {
    FileFacts(url: url, kind: kind, size: 10, created: nil, modified: Date(), contentDate: date, text: text,
              isSystemScreenshot: kind == .screenshot, isScreenRecording: false)
}

@Suite("Files: tidy names")
struct TidyNamingTests {
    @Test func sanitisedNamesAreSafeAndKeepTheExtension() {
        #expect(TidyNaming.sanitize("Invoice: Acme / Nov 2026", ext: "pdf") == "Invoice Acme Nov 2026.pdf")
        #expect(TidyNaming.sanitize("Invoice.pdf", ext: "pdf") == "Invoice.pdf")
        #expect(TidyNaming.sanitize("..hidden name", ext: "txt") == "hidden name.txt")
        #expect(TidyNaming.sanitize("  \n\t ", ext: "png") == "Untitled.png")
        #expect(TidyNaming.sanitize("a\u{7}b\"c*d?e<f>g|h\\i", ext: "") == "a b c d e f g h i")
        let long = TidyNaming.sanitize(String(repeating: "word ", count: 40), ext: "md")
        #expect(long.hasSuffix(".md"))
        #expect(long.count <= 84)
        #expect(!long.contains("  "))
        // The extension keeps its case exactly.
        #expect(TidyNaming.sanitize("Photo", ext: "JPG") == "Photo.JPG")
    }

    @Test func meaningfulDatesGoFirstOnce() {
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 14))!
        #expect(TidyNaming.compose(description: "Discord profile settings", date: date, ext: "png") == "2026-11-30 Discord profile settings.png")
        #expect(TidyNaming.compose(description: "2026-11-30 Discord settings", date: date, ext: "png") == "2026-11-30 Discord settings.png")
        #expect(TidyNaming.compose(description: "Invoice Acme Nov 2026", date: nil, ext: "pdf") == "Invoice Acme Nov 2026.pdf")
    }

    @Test func clashesGetANumber() {
        let taken: Set<String> = ["report.pdf", "report 2.pdf"]
        #expect(TidyNaming.unique("report.pdf") { taken.contains($0) } == "report 3.pdf")
        #expect(TidyNaming.unique("fresh.pdf") { taken.contains($0) } == "fresh.pdf")
        #expect(TidyNaming.unique("Makefile") { $0 == "Makefile" } == "Makefile 2")
    }

    @Test func modelRepliesInAnyCommonShapeParse() {
        #expect(TidyNaming.parseReply("{\"name\": \"Invoice Acme\", \"folder\": \"Receipts\"}")! == ("Invoice Acme", "Receipts"))
        #expect(TidyNaming.parseReply("```json\n{\"name\":\"Boarding pass\",\"folder\":\"Travel\"}\n```")!.name == "Boarding pass")
        #expect(TidyNaming.parseReply("Sure! {\"name\": \"Lease\"} hope that helps")!.name == "Lease")
        #expect(TidyNaming.parseReply("Xcode build error")!.name == "Xcode build error")
        #expect(TidyNaming.parseReply("Invoice Acme Nov 2026 | Receipts")! == ("Invoice Acme Nov 2026", "Receipts"))
        #expect(TidyNaming.parseReply("\"Flight ticket Delhi to Goa | Travel\"\nThis is a ticket.")! == ("Flight ticket Delhi to Goa", "Travel"))
        #expect(TidyNaming.parseReply("") == nil)
    }

    @Test func foldersStayInTheFixedSet() {
        #expect(TidyNaming.folder(for: .pdf, suggested: "receipts") == "Receipts")
        #expect(TidyNaming.folder(for: .pdf, suggested: "Taxes 2025") == "Documents")
        #expect(TidyNaming.folder(for: .screenshot, suggested: "Travel") == "Screenshots")
        #expect(TidyNaming.folder(for: .image, suggested: nil) == "Photos")
        #expect(TidyNaming.folder(for: .image, suggested: "Receipts") == "Receipts")
        #expect(TidyNaming.folder(for: .installer, suggested: "Documents") == "Installers")
    }

    @Test func proposalsUseTheModelOrFallBack() async {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let shot = dir.appendingPathComponent("Screenshot 2026-11-30 at 14.23.05.png")
        let date = Screenshots.date(fromName: shot.lastPathComponent)
        let f = facts(shot, kind: .screenshot, text: "Discord User Settings My Account Profiles Edit profile", date: date)
        var asked: [String] = []
        let ask: FileFinder.Ask = { instruction, _, _ in
            asked.append(instruction)
            return "Discord profile settings | Travel"
        }
        let p = await TidyPlanner.propose(f, ask: ask, askImage: nil)
        #expect(p == TidyProposal(name: "2026-11-30 Discord profile settings.png", folder: "Screenshots", how: .text))
        #expect(asked.count == 1)

        // A model that fails: the same fallback as no model.
        let failed = await TidyPlanner.propose(f, ask: { _, _, _ in throw ToolFailure("engine stopped") }, askImage: nil)
        #expect(failed.how == .guess)

        // No model: the clearest line of text, and still the date.
        let g = await TidyPlanner.propose(f, ask: nil, askImage: nil)
        #expect(g.how == .guess)
        #expect(g.name.hasPrefix("2026-11-30 "))

        // A picture with almost no text goes to the vision model, not the text prompt.
        let bare = facts(shot, kind: .screenshot, text: "OK", date: date)
        var looked = false
        let p2 = await TidyPlanner.propose(bare, ask: { _, _, _ in Issue.record("text prompt used"); return "" },
                                           askImage: { _, _, _ in looked = true; return "{\"name\":\"Mountain photo\"}" })
        // The file doesn't exist, so there's no picture to send: it falls back to the dated name.
        #expect(!looked)
        #expect(p2.name == "2026-11-30 Screenshot.png")

        // Kinds without text keep their name and go to their folder.
        let dmg = facts(dir.appendingPathComponent("Tool-1.2.dmg"), kind: .installer, text: "")
        #expect(await TidyPlanner.propose(dmg, ask: ask, askImage: nil) == TidyProposal(name: "Tool-1.2.dmg", folder: "Installers", how: .kept))
    }

    @Test func aDroppedFolderMeansItsOwnFiles() {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        write("a", dir.appendingPathComponent("a.txt"))
        write("b", dir.appendingPathComponent("b.pdf"))
        write("h", dir.appendingPathComponent(".hidden"))
        write("n", dir.appendingPathComponent("Sub/nested.txt"))
        let items = TidyPlanner.files(in: [dir])
        #expect(items.map(\.file.lastPathComponent) == ["a.txt", "b.pdf"])
        #expect(items.allSatisfy { $0.root.standardizedFileURL == dir.standardizedFileURL })
        let single = TidyPlanner.files(in: [dir.appendingPathComponent("Sub/nested.txt")])
        #expect(single.first?.root.lastPathComponent == "Sub")
    }

    @Test func plannedNamesAreUniqueAgainstDiskAndEachOther() {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        write("existing", dir.appendingPathComponent("Receipts/Invoice Acme.pdf"))
        var rows: [TidyRow] = []
        for name in ["one.pdf", "two.pdf", "three.pdf"] {
            let src = dir.appendingPathComponent(name)
            write(name, src)
            var r = TidyRow(source: src, root: dir)
            r.stem = "Invoice Acme"
            r.folder = "Receipts"
            r.include = true
            rows.append(r)
        }
        rows[2].stem = "invoice acme" // same name in another case is the same file on a Mac disk
        let out = TidyPlanner.destinations(rows).mapValues(\.lastPathComponent)
        #expect(Set(out.values) == ["Invoice Acme 2.pdf", "Invoice Acme 3.pdf", "invoice acme 4.pdf"])
    }
}

@Suite("Files: apply and undo")
struct TidyJournalTests {
    @Test func applyNeverOverwrites() {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.txt"), b = dir.appendingPathComponent("b.txt")
        write("A", a)
        write("B", b)
        let journal = TidyJournal(url: dir.appendingPathComponent("log/tidy.json"))
        let o = journal.apply([(from: a, to: b)], kind: .tidy)
        #expect(o.moved == 1)
        #expect(o.renamedOnClash == 1)
        #expect(read(b) == "B")
        #expect(read(dir.appendingPathComponent("b 2.txt")) == "A")
        #expect(!FileManager.default.fileExists(atPath: a.path))
        // The kernel-level guard on its own: an exclusive rename refuses an existing name.
        write("C", a)
        #expect(!TidyJournal.move(a, to: b))
        #expect(read(b) == "B")
    }

    @Test func undoPutsEverythingBackAlsoAfterARestart() {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = dir.appendingPathComponent("data/tidy.json")
        let root = dir.appendingPathComponent("Downloads")
        let names = ["IMG_1.png", "scan.pdf", "notes.txt"]
        for n in names { write(n, root.appendingPathComponent(n)) }
        do {
            let journal = TidyJournal(url: log)
            let moves = [
                (from: root.appendingPathComponent("IMG_1.png"), to: root.appendingPathComponent("Screenshots/2026-11-30 Settings.png")),
                (from: root.appendingPathComponent("scan.pdf"), to: root.appendingPathComponent("Receipts/Invoice Acme.pdf")),
                (from: root.appendingPathComponent("notes.txt"), to: root.appendingPathComponent("Meeting notes.txt")),
            ]
            #expect(journal.apply(moves, kind: .tidy).moved == 3)
            #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Receipts/Invoice Acme.pdf").path))
        }
        // A new journal reads the log from disk, as after Tarn restarts.
        let reopened = TidyJournal(url: log)
        #expect(reopened.lastUndoable?.moves.count == 3)
        let u = reopened.undoLast()
        #expect(u == UndoOutcome(restored: 3, restoredAsCopyName: 0, missing: 0))
        for n in names { #expect(read(root.appendingPathComponent(n)) == n) }
        // The folders Tidy made are gone again, because they are empty.
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Screenshots").path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Receipts").path))
        #expect(TidyJournal(url: log).lastUndoable == nil)
    }

    @Test func undoNeverReplacesANewFileOrRemovesAFolderWithFilesInIt() {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let src = dir.appendingPathComponent("report.txt")
        write("old", src)
        let journal = TidyJournal(url: dir.appendingPathComponent("tidy.json"))
        _ = journal.apply([(from: src, to: dir.appendingPathComponent("Documents/Report Q3.txt"))], kind: .tidy)
        write("someone else's", src) // a new file took the old name
        write("keep me", dir.appendingPathComponent("Documents/other.txt"))
        let u = journal.undoLast()
        #expect(u?.restored == 1)
        #expect(u?.restoredAsCopyName == 1)
        #expect(read(src) == "someone else's")
        #expect(read(dir.appendingPathComponent("report 2.txt")) == "old")
        #expect(read(dir.appendingPathComponent("Documents/other.txt")) == "keep me")
    }

    @Test func renamingOnlyTheCaseIsNotAClash() {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let src = dir.appendingPathComponent("invoice.pdf")
        write("x", src)
        let journal = TidyJournal(url: dir.appendingPathComponent("tidy.json"))
        let o = journal.apply([(from: src, to: dir.appendingPathComponent("Invoice.pdf"))], kind: .tidy)
        #expect(o.moved == 1)
        #expect(o.renamedOnClash == 0)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        #expect(names.contains("Invoice.pdf"))
    }
}

@Suite("Files: screenshots")
struct ScreenshotDetectorTests {
    @Test func macOSNamesAreRecognised() {
        for name in ["Screenshot 2026-11-30 at 14.23.05.png", "Screenshot 2026-11-30 at 9.03.05.png", "Screen Shot 2020-01-01 at 1.23.45 PM.png",
                     "Screenshot 2026-11-30 at 14.23.05 (2).png", "Screenshot 2026-11-30 at 14.23.05 2.png", "Screen Recording 2026-11-30 at 14.23.05.mov"] {
            #expect(Screenshots.isSystemScreenshotName(name), "\(name)")
        }
        for name in ["2026-11-30 Discord settings.png", "Screenshot of my cat.png", "Screenshot.png", "screenshot 2026-11-30 at 14.23.05.png",
                     "Screenshot 2026-11-30 at 14.23.05.png.txt bak", "My Screenshot 2026-11-30 at 14.23.05.png"] {
            #expect(!Screenshots.isSystemScreenshotName(name), "\(name)")
        }
        #expect(Screenshots.isScreenRecordingName("Screen Recording 2026-11-30 at 14.23.05.mov"))
        #expect(!Screenshots.isScreenRecordingName("Screenshot 2026-11-30 at 14.23.05.png"))
    }

    @Test func theDateComesFromTheName() {
        let cal = Calendar.current
        let d = Screenshots.date(fromName: "Screen Shot 2020-01-02 at 1.23.45 PM.png")!
        #expect(cal.dateComponents([.year, .month, .day, .hour, .minute], from: d) == DateComponents(year: 2020, month: 1, day: 2, hour: 13, minute: 23))
        let e = Screenshots.date(fromName: "Screenshot 2026-11-30 at 14.23.05.png")!
        #expect(cal.component(.hour, from: e) == 14)
        #expect(Screenshots.date(fromName: "notes.png") == nil)
    }

    @Test func kindsFollowTheExtension() {
        #expect(FileReader.kind(of: URL(fileURLWithPath: "/x/a.pdf")) == .pdf)
        #expect(FileReader.kind(of: URL(fileURLWithPath: "/x/a.PNG")) == .image)
        #expect(FileReader.kind(of: URL(fileURLWithPath: "/x/a.png"), screenshot: true) == .screenshot)
        #expect(FileReader.kind(of: URL(fileURLWithPath: "/x/a.docx")) == .document)
        #expect(FileReader.kind(of: URL(fileURLWithPath: "/x/a.dmg")) == .installer)
        #expect(FileReader.kind(of: URL(fileURLWithPath: "/x/a.mov")) == .video)
        #expect(FileReader.kind(of: URL(fileURLWithPath: "/x/a.swift")) == .code)
    }
}

@Suite("Files: index and search")
struct FileIndexTests {
    @Test func fts5IsInTheSystemSQLite() {
        #expect(FileIndex.hasFTS5)
    }

    @Test func addUpdateAndRemove() async throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let index = try FileIndex(url: dir.appendingPathComponent("db/index.sqlite"))
        let root = dir.appendingPathComponent("Docs").path
        let a = URL(fileURLWithPath: root + "/Tax/return_2025.pdf")
        let b = URL(fileURLWithPath: root + "/ticket.pdf")
        await index.upsert(facts(a, kind: .pdf, text: "Income tax return for assessment year 2025-26. Refund due."), root: root)
        await index.upsert(facts(b, kind: .pdf, text: "E-ticket. Boarding pass. Indigo 6E 203 Delhi to Bengaluru."), root: root)
        #expect(await index.count() == 2)
        #expect(await index.search(FileQuery(words: ["refund"])).map(\.name) == ["return_2025.pdf"])
        // Names count: "return" is in the name (split on _), so it is found by name too.
        #expect(await index.search(FileQuery(words: ["return"])).first?.name == "return_2025.pdf")
        // Word starts match: "board" finds "Boarding".
        let hit = await index.search(FileQuery(words: ["board"])).first
        #expect(hit?.name == "ticket.pdf")
        #expect(hit?.snippet.contains("«Boarding»") == true)
        // Update replaces the text.
        await index.upsert(facts(b, kind: .pdf, text: "Hotel booking, Goa."), root: root)
        #expect(await index.count() == 2)
        #expect(await index.search(FileQuery(words: ["boarding"])).isEmpty)
        #expect(await index.search(FileQuery(words: ["goa"])).count == 1)
        // Kind filter.
        #expect(await index.search(FileQuery(words: ["goa"], kinds: [.image])).isEmpty)
        // Remove one, then a whole folder.
        await index.remove(path: b.path)
        #expect(await index.count() == 1)
        let other = dir.appendingPathComponent("Other").path
        await index.upsert(facts(URL(fileURLWithPath: other + "/x.txt"), kind: .text, text: "refund"), root: other)
        await index.removeRoot(root)
        #expect(await index.count() == 1)
        #expect(await index.count(root: root) == 0)
        #expect(await index.search(FileQuery(words: ["refund"])).map(\.name) == ["x.txt"])
        #expect(await index.lastUpdate != nil)
    }

    @Test func searchWordsCantBreakTheQuery() async throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let index = try FileIndex(url: dir.appendingPathComponent("index.sqlite"))
        await index.upsert(facts(URL(fileURLWithPath: dir.path + "/n.txt"), kind: .text, text: "plain note"), root: dir.path)
        // FTS5 syntax characters are only ever words.
        #expect(await index.search(FileQuery(words: ["\"note", "NEAR(", "*", "OR", "-x"])).count == 1)
        #expect(FileIndex.matchExpression(["", "  "]) == nil)
    }

    @Test func plainQuestionsBecomeQueries() {
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10))!
        let q = FileFinder.plainQuery("the tax PDF from last year", now: now)
        #expect(q.words == ["tax"])
        #expect(q.kinds == [.pdf])
        #expect(Calendar.current.component(.year, from: q.after!) == 2025)
        #expect(Calendar.current.component(.year, from: q.before!) == 2025)
        let t = FileFinder.plainQuery("Where’s my flight tickets?", now: now)
        #expect(t.words == ["flight", "ticket"])
        #expect(t.after == nil)
        let s = FileFinder.plainQuery("screenshots from yesterday", now: now)
        #expect(s.kinds == [.screenshot])
        #expect(s.words.isEmpty)
        #expect(Calendar.current.component(.day, from: s.after!) == 30)
    }

    @Test func searchWorksWithAndWithoutAModel() async throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let index = try FileIndex(url: dir.appendingPathComponent("index.sqlite"))
        let root = dir.path
        await index.upsert(facts(URL(fileURLWithPath: root + "/6E-203.pdf"), kind: .pdf, text: "Boarding pass. PNR QX7Z2. Indigo 6E 203, DEL to BLR."), root: root)
        await index.upsert(facts(URL(fileURLWithPath: root + "/ticket-concert.pdf"), kind: .pdf, text: "Concert entry ticket, gate 4."), root: root)
        await index.upsert(facts(URL(fileURLWithPath: root + "/notes.txt"), kind: .text, text: "Groceries: milk, eggs."), root: root)
        let search: (FileQuery, Int) async -> [FileHit] = { q, limit in await index.search(q, limit: limit) }

        // No model: keywords only. "flight ticket" finds the concert ticket by its word, not the boarding pass.
        let plain = FileFinder(search: search, ask: nil)
        let r1 = await plain.find("where's my flight ticket")
        #expect(!r1.usedModel)
        #expect(r1.hits.map(\.name) == ["ticket-concert.pdf"])

        // With a model: it adds synonyms (boarding, pnr) and then picks the boarding pass with a reason.
        var calls = 0
        let ask: FileFinder.Ask = { instruction, text, _ in
            calls += 1
            if calls == 1 { return "{\"words\": [\"flight\", \"ticket\", \"boarding\", \"pnr\", \"airline\"], \"kinds\": [\"pdf\"], \"after\": null, \"before\": null}" }
            #expect(text.contains("6E-203.pdf"))
            let n = text.split(separator: "\n").firstIndex { $0.contains("6E-203.pdf") }! + 1
            return "[{\"n\": \(n), \"why\": \"Indigo boarding pass, Delhi to Bengaluru\"}]"
        }
        let smart = FileFinder(search: search, ask: ask)
        let r2 = await smart.find("where's my flight ticket")
        #expect(r2.usedModel)
        #expect(r2.hits.first?.name == "6E-203.pdf")
        #expect(r2.hits.first?.why == "Indigo boarding pass, Delhi to Bengaluru")
        #expect(r2.hits.count == 2)
        #expect(calls == 2)

        // A model that fails or talks nonsense still leaves the keyword answer.
        let broken = FileFinder(search: search, ask: { _, _, _ in throw ToolFailure("engine stopped") })
        let r3 = await broken.find("flight ticket")
        #expect(r3.hits.map(\.name) == ["ticket-concert.pdf"])
        #expect(!r3.usedModel)
        let chatty = FileFinder(search: search, ask: { _, _, _ in "I think you should look in Downloads." })
        #expect(await chatty.find("flight ticket").hits.map(\.name) == ["ticket-concert.pdf"])
    }

    @Test func filtersThatRuleOutEverythingAreDropped() async throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let index = try FileIndex(url: dir.appendingPathComponent("index.sqlite"))
        await index.upsert(facts(URL(fileURLWithPath: dir.path + "/tax.pdf"), kind: .pdf, text: "Tax return"), root: dir.path)
        let finder = FileFinder(search: { q, l in await index.search(q, limit: l) }, ask: nil,
                                now: Calendar.current.date(from: DateComponents(year: 2040, month: 1, day: 1))!)
        // "Last year" is 2039 here, and the file is from today: the date is relaxed, not the answer.
        #expect(await finder.find("tax pdf from last year").hits.map(\.name) == ["tax.pdf"])
    }

    @Test func modelPicksAreValidated() {
        let picks = FileFinder.parsePicks("[{\"n\": 2, \"why\": \"a\"}, {\"n\": 2, \"why\": \"dup\"}, {\"n\": 9}, {\"n\": \"1\", \"why\": \"b\"}]", count: 3)
        #expect(picks.map(\.index) == [1, 0])
        #expect(FileFinder.parsePicks("none of them", count: 3).isEmpty)
        let q = FileFinder.parseQuery("{\"words\":[\"tax\"],\"kinds\":[\"image\",\"nonsense\"],\"after\":\"2025-01-01\",\"before\":\"2025-12-31\"}")!
        #expect(q.kinds == [.image, .screenshot])
        #expect(q.after != nil && q.before! > q.after!)
    }
}

@Suite("Files: reading files")
struct FileReaderTests {
    @Test func textFilesAreReadFromTheStartAndCapped() async {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("long.txt")
        write(String(repeating: "flight ticket ", count: 2000), url)
        let f = await FileReader.facts(url, maxChars: 100, pdfPages: 1, priority: .background)
        #expect(f.kind == .text)
        #expect(f.text.count <= 100)
        #expect(f.text.hasPrefix("flight ticket"))
    }

    @Test func aRenderedScreenshotIsReadAndDated() async throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Screenshot 2026-11-30 at 14.23.05.png")
        let image = NSImage(size: NSSize(width: 900, height: 200), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            ("Discord Profile Settings" as NSString).draw(at: NSPoint(x: 40, y: 80), withAttributes: [.font: NSFont.systemFont(ofSize: 48)])
            return true
        }
        let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
        try rep.representation(using: .png, properties: [:])!.write(to: url)
        let f = await FileReader.facts(url, maxChars: 500, pdfPages: 1, priority: .background)
        #expect(f.kind == .screenshot)
        #expect(f.contentDate != nil)
        #expect(f.text.localizedCaseInsensitiveContains("profile settings"))
    }
}
