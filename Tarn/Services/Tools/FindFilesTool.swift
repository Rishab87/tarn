// Switched off since 1 December 2026: macOS's own search covers finding files, so nothing in Tarn
// offers this chat tool (find_files) to the model. Kept so Find can come back.
import Foundation

/// Lets a chat find files in the folders the person keeps searchable (Settings → Files). The
/// chat model already understands the question, so it passes search words and filters
/// straight to the local index; no second model call. Offered only when something is indexed.
struct FindFilesTool: Tool {
    let name = "find_files"
    let description = "Find files on the person's Mac by what is in them or what they are called, in the folders they made searchable. Searches file names and the text inside documents, PDFs and screenshots. Returns paths, dates and a matching snippet."
    var search: @Sendable (FileQuery, Int) async -> [FileHit]

    var parameters: [String: Any] {
        schema([
            "words": ["type": "string", "description": "Search words likely to be in the file's name or text, including synonyms, separated by spaces (e.g. \"flight ticket boarding airline booking\")."],
            "kind": ["type": "string", "enum": FileKind.allCases.map(\.rawValue), "description": "Only files of this kind."],
            "after": ["type": "string", "description": "Only files from this date on (YYYY-MM-DD)."],
            "before": ["type": "string", "description": "Only files up to this date (YYYY-MM-DD)."],
        ], required: ["words"])
    }

    func label(_ args: [String: Any]) -> String { "Searched your files for “\((args["words"] as? String ?? "").prefix(60))”" }

    func run(_ args: [String: Any], _ ctx: ToolContext) async throws -> String {
        var q = FileFinder.plainQuery(try args.string("words"), now: Date())
        if let k = args.optString("kind").flatMap({ FileKind(rawValue: $0.lowercased()) }) {
            q.kinds = k == .image ? [.image, .screenshot] : [k]
        }
        if let a = args.optString("after").flatMap({ TidyNaming.dayFormat.date(from: String($0.prefix(10))) }) { q.after = a }
        if let b = args.optString("before").flatMap({ TidyNaming.dayFormat.date(from: String($0.prefix(10))) }) { q.before = b.addingTimeInterval(86_399) }
        var hits = await search(q, 10)
        if hits.isEmpty, q.after != nil || q.before != nil || !q.kinds.isEmpty {
            q.after = nil; q.before = nil; q.kinds = []
            hits = await search(q, 10)
            if !hits.isEmpty { return "Nothing matched with those filters. Without them:\n" + Self.format(hits) }
        }
        guard !hits.isEmpty else { return "No files matched. Try other words: what the file is about, who it is from, or a word likely in its name." }
        return Self.format(hits)
    }

    static func format(_ hits: [FileHit]) -> String {
        hits.enumerated().map { i, h in
            let date = h.date.map { TidyNaming.dayFormat.string(from: $0) } ?? "unknown date"
            let text = h.snippet.replacingOccurrences(of: "«", with: "").replacingOccurrences(of: "»", with: "")
            return "\(i + 1). \(h.name)\n   \(h.path)\n   \(h.kind.label), \(date), \(FolderAccess.size(h.size))" + (text.isEmpty ? "" : "\n   “\(text.prefix(240))”")
        }.joined(separator: "\n")
    }
}
