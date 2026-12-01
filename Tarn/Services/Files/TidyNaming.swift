import Foundation

/// The rules for a tidy name, kept free of the model and the disk so they can be tested: what
/// a proposed name may contain, where a file goes, and how clashes get a number.
enum TidyNaming {
    /// The only folders Tidy proposes. Few and plain, so a tidied folder stays easy to scan.
    static let folders = ["Screenshots", "Photos", "Receipts", "Travel", "Documents", "Videos", "Audio", "Archives", "Installers"]
    /// The folders the model may choose between for a document.
    static let documentFolders = ["Receipts", "Travel", "Documents"]

    static func defaultFolder(_ kind: FileKind) -> String {
        switch kind {
        case .screenshot: "Screenshots"
        case .image: "Photos"
        case .video: "Videos"
        case .audio: "Audio"
        case .archive: "Archives"
        case .installer: "Installers"
        default: "Documents"
        }
    }

    /// The folder for a file: the model's choice when it is one Tidy offers for that kind of file,
    /// otherwise the plain default for the kind.
    static func folder(for kind: FileKind, suggested: String?) -> String {
        if kind == .screenshot || kind == .video || kind == .audio || kind == .archive || kind == .installer { return defaultFolder(kind) }
        let pick = suggested.flatMap { s in folders.first { $0.caseInsensitiveCompare(s.trimmingCharacters(in: .whitespaces)) == .orderedSame } }
        if kind == .image { return pick == "Receipts" || pick == "Travel" || pick == "Documents" ? pick! : "Photos" }
        if let pick, documentFolders.contains(pick) { return pick }
        return defaultFolder(kind)
    }

    static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// A safe, short file name: no path separators, colons or control characters, no leading
    /// dot, collapsed spaces, at most `maxLength` characters before the extension, and the
    /// original extension kept exactly (added back if the description dropped or changed it).
    static func sanitize(_ raw: String, ext: String, maxLength: Int = 80) -> String {
        let banned = CharacterSet(charactersIn: "/\\:\"*?<>|").union(.controlCharacters).union(.newlines)
        var s = String(String.UnicodeScalarView(raw.unicodeScalars.map { banned.contains($0) ? " " : $0 }))
        s = s.replacing(/\s+/, with: " ").trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".-_'`")))
        // Drop any extension the description already carries, so "Invoice.pdf" doesn't become "Invoice.pdf.pdf".
        if !ext.isEmpty {
            let lower = s.lowercased()
            if lower.hasSuffix("." + ext.lowercased()) { s = String(s.dropLast(ext.count + 1)) }
        }
        s = s.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        if s.count > maxLength {
            // Cut at a word boundary where possible.
            let cut = String(s.prefix(maxLength))
            s = cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? cut
            s = s.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".,-")))
        }
        if s.isEmpty { s = "Untitled" }
        return ext.isEmpty ? s : "\(s).\(ext)"
    }

    /// "2026-11-30 Discord profile settings.png": the date goes first only when the file has a
    /// meaningful one (when a screenshot or photo was taken), and only once.
    static func compose(description: String, date: Date?, ext: String) -> String {
        var d = description
        if let date {
            let day = dayFormat.string(from: date)
            // The model sometimes starts with the date itself; don't say it twice.
            d = d.replacing(/^\d{4}-\d{2}-\d{2}[ _-]*/, with: "")
            d = "\(day) \(d.isEmpty ? "Screenshot" : d)"
        }
        return sanitize(d, ext: ext)
    }

    /// `name`, or "name 2.ext", "name 3.ext"… — the first that is not `taken` (compared without
    /// regard to case, as the Mac's disks do).
    static func unique(_ name: String, taken: (String) -> Bool) -> String {
        guard taken(name) else { return name }
        let url = URL(fileURLWithPath: name)
        let ext = url.pathExtension
        let stem = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
        for n in 2...9999 {
            let candidate = ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
            if !taken(candidate) { return candidate }
        }
        return "\(stem) \(UUID().uuidString.prefix(6))" + (ext.isEmpty ? "" : ".\(ext)")
    }

    /// The model is asked for one line, "name | folder". Small models sometimes answer in JSON,
    /// wrap the answer in a code fence or quotes, or give the name alone; all of those work.
    static func parseReply(_ reply: String) -> (name: String, folder: String?)? {
        var text = reply.replacing(/(?s)<think>.*?<\/think>/, with: "")
        if let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end {
            let json = String(text[start...end])
            if let obj = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any],
               let name = (obj["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                return (name, obj["folder"] as? String)
            }
        }
        text = text.replacing(/```[a-z]*/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let line = text.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: CharacterSet(charactersIn: " \"'*`")),
              !line.isEmpty, line.count <= 140, !line.contains("{") else { return nil }
        let parts = line.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'*`")) }
        guard let name = parts.first, !name.isEmpty else { return nil }
        return (name, parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil)
    }

    /// A name without the model: the clearest short line of text in the file; nil when the
    /// text gives nothing better than the name the file already has.
    static func guess(text: String) -> String? {
        for raw in text.split(separator: "\n").prefix(25) {
            // Markdown headings and bullets are decoration, not part of a name.
            var line = raw.trimmingCharacters(in: .whitespaces).replacing(/^[#•*\-–>\s]+/, with: "")
            // A cut-off word at either edge of a cropped screenshot starts lower-case; skip such lines.
            guard let first = line.first, first.isUppercase || first.isNumber else { continue }
            if line.contains("...") || line.contains("…") { continue }
            // A long heading in capitals reads better in title case; short acronyms stay.
            if line == line.uppercased(), line.count > 12 { line = line.capitalized }
            let words = line.split(separator: " ")
            let letters = line.filter(\.isLetter).count
            guard (2...8).contains(words.count), letters >= 6, Double(letters) / Double(max(1, line.count)) > 0.6,
                  line.firstMatch(of: /https?:|www\.|@/) == nil else { continue }
            return line
        }
        return nil
    }
}
