import Foundation

/// One line of a tidy plan: a file, the name and folder Tarn proposes, and whether to apply it.
struct TidyRow: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable { case waiting, naming, ready }
    /// Where the proposed name came from, shown so the person knows how much to trust it.
    enum Source: String, Sendable {
        case text = "Read its text"
        case picture = "Looked at it"
        case guess = "Text, no AI"
        case kept = "Name kept"
    }

    var id: String { source.path }
    var source: URL
    /// The folder being tidied; destination folders are made inside it.
    var root: URL
    var kind: FileKind = .other
    var include = false
    /// The proposed name without its extension (the extension can't be edited, so a file can't
    /// be made unopenable by a typo).
    var stem: String
    var ext: String
    /// One of `TidyNaming.folders`, or "" to stay where it is.
    var folder = ""
    var state: State = .waiting
    var how: Source = .kept
    var readSeconds: Double = 0
    var nameSeconds: Double = 0

    init(source: URL, root: URL) {
        self.source = source
        self.root = root
        ext = source.pathExtension
        stem = source.deletingPathExtension().lastPathComponent
    }

    var proposedName: String { TidyNaming.sanitize(stem, ext: ext) }
}

/// A proposed name for one file.
struct TidyProposal: Equatable, Sendable {
    var name: String
    var folder: String
    var how: TidyRow.Source
}

enum TidyPlanner {
    static let maxFiles = 500
    /// Fewer words than this in a picture and the vision model looks at it instead.
    static let minWords = 4

    typealias AskImage = (_ instruction: String, _ jpeg: Data, _ maxTokens: Int) async throws -> String

    /// The files a drop means: a dropped folder stands for the files directly inside it (not
    /// its subfolders, which are already someone's organisation); a dropped file stands for
    /// itself, tidied within its own folder. Hidden files, links and app bundles are left alone.
    static func files(in urls: [URL]) -> [(file: URL, root: URL)] {
        var out: [(URL, URL)] = []
        var seen = Set<String>()
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey]
        func usable(_ u: URL) -> Bool {
            guard let v = try? u.resourceValues(forKeys: Set(keys)) else { return false }
            return v.isRegularFile == true && v.isSymbolicLink != true && v.isHidden != true && v.isPackage != true && !u.lastPathComponent.hasPrefix(".")
        }
        for url in urls {
            let v = try? url.resourceValues(forKeys: Set(keys))
            if v?.isDirectory == true, v?.isPackage != true, v?.isSymbolicLink != true {
                let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
                for c in children.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) where usable(c) {
                    if seen.insert(c.path).inserted { out.append((c, url)) }
                }
            } else if usable(url), seen.insert(url.path).inserted {
                out.append((url, url.deletingLastPathComponent()))
            }
            if out.count >= maxFiles { break }
        }
        return Array(out.prefix(maxFiles))
    }

    /// Names one file: from its text with a short text-only prompt (the fast path), from the
    /// picture with the vision model when a picture has too little text, or by a plain guess
    /// from the text when there is no model.
    static func propose(_ f: FileFacts, ask: FileFinder.Ask?, askImage: AskImage?) async -> TidyProposal {
        let ext = f.url.pathExtension
        let original = f.url.lastPathComponent
        // Only a screenshot or photo has a date that means something on its own; a document's
        // date is whatever its text says, which the model puts in the name itself.
        let date: Date? = f.kind == .screenshot || (f.kind == .image && f.contentDate != nil) ? f.contentDate : nil
        let kept = TidyProposal(name: original, folder: TidyNaming.defaultFolder(f.kind), how: .kept)
        guard f.kind.hasText else { return kept }
        let words = f.text.split(whereSeparator: \.isWhitespace).count
        if let ask, words >= minWords || !(f.kind == .screenshot || f.kind == .image) {
            guard words > 0 else { return kept }
            if let reply = try? await ask(instruction(f.kind), describe(f), 60), let parsed = TidyNaming.parseReply(reply) {
                return TidyProposal(name: TidyNaming.compose(description: parsed.name, date: date, ext: ext),
                                    folder: TidyNaming.folder(for: f.kind, suggested: parsed.folder), how: .text)
            }
            // The model failed or answered nonsense: fall back to the text, below.
        }
        if let askImage, f.kind == .screenshot || f.kind == .image, let jpeg = FileReader.jpeg(f.url),
           let reply = try? await askImage(instruction(f.kind, picture: true), jpeg, 60), let parsed = TidyNaming.parseReply(reply) {
            return TidyProposal(name: TidyNaming.compose(description: parsed.name, date: date, ext: ext),
                                folder: TidyNaming.folder(for: f.kind, suggested: parsed.folder), how: .picture)
        }
        if let line = TidyNaming.guess(text: f.text) {
            return TidyProposal(name: TidyNaming.compose(description: line, date: date, ext: ext), folder: TidyNaming.defaultFolder(f.kind), how: .guess)
        }
        // A screenshot with nothing readable still gets the clearer dated name and its folder.
        if f.kind == .screenshot, let date {
            return TidyProposal(name: TidyNaming.compose(description: "Screenshot", date: date, ext: ext), folder: "Screenshots", how: .guess)
        }
        return kept
    }

    static func describe(_ f: FileFacts) -> String {
        "File name: \(f.url.lastPathComponent)\nKind: \(f.kind.label)\nText in it:\n\(f.text.prefix(900))"
    }

    static func instruction(_ kind: FileKind, picture: Bool = false) -> String {
        let shape = "Reply with JSON only, like {\"name\": \"...\", \"folder\": \"...\"}. No file extension, no slashes or quotes in the name."
        switch kind {
        case .screenshot:
            return """
            \(picture ? "This picture is a screenshot." : "Below is the text in a screenshot.") Suggest a short name for what it shows: the app and the screen or topic, 2 to 6 words, like "Discord profile settings", "Xcode build error", "Flight search Delhi to Goa". No date.
            \(shape) Use "Screenshots" as the folder.
            """
        case .image:
            return """
            \(picture ? "Look at this picture." : "Below is the text found in a picture.") Suggest a clear file name for it, 2 to 6 words saying what it is, like "Receipt Blue Tokai coffee", "Whiteboard sprint plan", "Passport photo page". No date.
            \(shape) folder: Receipts (receipts, bills, invoices), Travel (tickets, boarding passes, bookings), Documents (a photo of a document or notes), or Photos (anything else).
            """
        default:
            return """
            Suggest a clear file name for this file, 2 to 6 words saying what it is, the way a person would name it, like "Invoice Acme Nov 2026", "Flight ticket Delhi to Bengaluru", "Lease agreement 14 Park Road". Add the document's own month and year when its text shows one (an invoice, statement, ticket or booking date).
            \(shape) folder: Receipts (invoices, receipts, bills, orders, payment confirmations), Travel (tickets, boarding passes, bookings, itineraries), or Documents (anything else).
            """
        }
    }

    /// Where each included row ends up. Names are made unique within each destination folder,
    /// against what is already on disk and against the other rows, so nothing is ever replaced.
    static func destinations(_ rows: [TidyRow]) -> [String: URL] {
        var claimed: [String: Set<String>] = [:]
        var out: [String: URL] = [:]
        let fm = FileManager.default
        for row in rows where row.include {
            let dir = row.folder.isEmpty ? row.root : row.root.appendingPathComponent(row.folder, isDirectory: true)
            let key = dir.standardizedFileURL.path
            let name = TidyNaming.unique(row.proposedName) { candidate in
                if claimed[key, default: []].contains(candidate.lowercased()) { return true }
                let u = dir.appendingPathComponent(candidate)
                return fm.fileExists(atPath: u.path) && TidyJournal.occupied(u, by: row.source)
            }
            claimed[key, default: []].insert(name.lowercased())
            out[row.id] = dir.appendingPathComponent(name)
        }
        return out
    }
}
