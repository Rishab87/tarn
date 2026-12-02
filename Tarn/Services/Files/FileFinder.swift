// Switched off since 1 December 2026: macOS's own search covers finding files, so nothing in Tarn
// calls this finder (Tidy still uses its `Ask` type). Kept, with its unit tests, so Find can come
// back.
import Foundation

/// Turns a question in plain words ("where's my flight ticket", "the tax PDF from last year")
/// into files from the index.
///
/// With the model: it turns the question into search words (with synonyms), kinds and a date
/// range, the index returns candidates, and the model picks the best few with a line each on
/// why. Without it (no model installed, or it fails), a plain keyword reading of the question
/// does the same job less cleverly, so finding a file never depends on the model.
struct FileFinder {
    /// Sends one instruction and some text to the model, returns its whole reply. Nil means
    /// there is no model to ask.
    typealias Ask = (_ instruction: String, _ text: String, _ maxTokens: Int) async throws -> String

    var search: (FileQuery, Int) async -> [FileHit]
    var ask: Ask?
    var now: Date = Date()

    struct Result: Equatable {
        var hits: [FileHit]
        /// True when the model read the question and chose among the results.
        var usedModel: Bool
        var query: FileQuery
    }

    /// The quick answer: keywords only.
    func keyword(_ question: String) async -> Result {
        let q = Self.plainQuery(question, now: now)
        return Result(hits: await searchRelaxing(q), usedModel: false, query: q)
    }

    /// The full answer: the model's reading of the question, then its pick. Falls back to
    /// keywords at every step that fails.
    func find(_ question: String) async -> Result {
        guard let ask else { return await keyword(question) }
        let plain = Self.plainQuery(question, now: now)
        var q = plain
        var answered = false
        if let reply = try? await ask(Self.queryInstruction(now: now), question, 160), let parsed = Self.parseQuery(reply) {
            answered = true
            // The model adds synonyms; the person's own words stay in, in case it drops one.
            q = parsed
            q.words = Self.merge(parsed.words, plain.words)
            if q.kinds.isEmpty { q.kinds = plain.kinds }
            if q.after == nil && q.before == nil { q.after = plain.after; q.before = plain.before }
        }
        var hits = await searchRelaxing(q)
        guard hits.count > 1 else { return Result(hits: hits, usedModel: answered, query: q) }
        let shortlist = Array(hits.prefix(12))
        if let reply = try? await ask(Self.pickInstruction(question), Self.describe(shortlist), 220) {
            let picks = Self.parsePicks(reply, count: shortlist.count)
            if !picks.isEmpty {
                answered = true
                var chosen: [FileHit] = []
                for p in picks {
                    var h = shortlist[p.index]
                    h.why = p.why
                    chosen.append(h)
                }
                let picked = Set(chosen.map(\.path))
                hits = chosen + hits.filter { !picked.contains($0.path) }
            }
        }
        return Result(hits: hits, usedModel: answered, query: q)
    }

    /// Filters are a guess; when they rule everything out, drop the date and then the kind
    /// rather than say nothing was found.
    private func searchRelaxing(_ q: FileQuery) async -> [FileHit] {
        guard !q.isEmpty else { return [] }
        var hits = await search(q, 30)
        if hits.isEmpty, q.after != nil || q.before != nil {
            var r = q
            r.after = nil
            r.before = nil
            hits = await search(r, 30)
            if hits.isEmpty, !q.kinds.isEmpty, !q.words.isEmpty {
                r.kinds = []
                hits = await search(r, 30)
            }
        } else if hits.isEmpty, !q.kinds.isEmpty, !q.words.isEmpty {
            var r = q
            r.kinds = []
            hits = await search(r, 30)
        }
        return hits
    }

    static func merge(_ a: [String], _ b: [String]) -> [String] {
        var seen = Set<String>()
        return (a + b).filter { seen.insert($0.lowercased()).inserted }
    }

    // MARK: Plain reading (no model)

    static let stopWords: Set<String> = [
        "a", "an", "the", "my", "me", "i", "is", "are", "was", "were", "where", "wheres", "what", "whats", "which", "find", "show",
        "get", "open", "look", "looking", "for", "from", "of", "in", "on", "at", "to", "with", "about", "that", "this", "these",
        "those", "it", "its", "file", "files", "folder", "some", "any", "and", "or", "did", "do", "does", "i'm", "can", "you",
        "please", "had", "have", "has", "got", "saved", "save", "downloaded", "one", "thing", "stuff", "last", "year", "week",
        "month", "today", "yesterday", "ago", "recent", "recently", "new", "old", "latest", "s", "there", "put",
    ]

    static let kindWords: [String: Set<FileKind>] = [
        "pdf": [.pdf], "pdfs": [.pdf],
        "screenshot": [.screenshot], "screenshots": [.screenshot], "screen": [.screenshot],
        "photo": [.image], "photos": [.image], "picture": [.image, .screenshot], "pictures": [.image, .screenshot],
        "image": [.image, .screenshot], "images": [.image, .screenshot], "pic": [.image], "pics": [.image],
        "document": [.document, .pdf, .text], "documents": [.document, .pdf, .text], "doc": [.document], "docs": [.document], "word": [.document],
        "spreadsheet": [.spreadsheet], "spreadsheets": [.spreadsheet], "excel": [.spreadsheet], "csv": [.spreadsheet], "sheet": [.spreadsheet],
        "presentation": [.presentation], "slides": [.presentation], "deck": [.presentation], "keynote": [.presentation],
        "video": [.video], "videos": [.video], "movie": [.video], "recording": [.video, .audio],
        "audio": [.audio], "song": [.audio], "music": [.audio], "podcast": [.audio],
        "zip": [.archive], "archive": [.archive], "installer": [.installer], "dmg": [.installer],
        "note": [.text], "notes": [.text], "code": [.code], "script": [.code],
    ]

    static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

    /// A keyword reading of a question: kind words become kinds, time words a date range, the
    /// rest search words (a plural loses its "s" so "tickets" also finds "ticket").
    static func plainQuery(_ question: String, now: Date) -> FileQuery {
        var q = FileQuery()
        let lower = question.lowercased().replacingOccurrences(of: "’", with: "'")
        let cal = Calendar.current
        let year = cal.component(.year, from: now)
        func range(_ from: Date?, _ to: Date?) { q.after = from; q.before = to }
        func yearRange(_ y: Int) { range(cal.date(from: DateComponents(year: y)), cal.date(from: DateComponents(year: y + 1))?.addingTimeInterval(-1)) }
        let startOfToday = cal.startOfDay(for: now)
        if lower.contains("last year") { yearRange(year - 1) }
        else if lower.contains("this year") { yearRange(year) }
        else if lower.contains("yesterday") { range(cal.date(byAdding: .day, value: -1, to: startOfToday), startOfToday.addingTimeInterval(-1)) }
        else if lower.contains("today") { range(startOfToday, nil) }
        else if lower.contains("last week") { range(cal.date(byAdding: .day, value: -14, to: startOfToday), startOfToday) }
        else if lower.contains("this week") { range(cal.date(byAdding: .day, value: -7, to: startOfToday), nil) }
        else if lower.contains("last month") {
            let thisMonth = cal.date(from: cal.dateComponents([.year, .month], from: now))!
            range(cal.date(byAdding: .month, value: -1, to: thisMonth), thisMonth.addingTimeInterval(-1))
        } else if lower.contains("this month") { range(cal.date(from: cal.dateComponents([.year, .month], from: now)), nil) }
        let tokens = lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).map { $0.replacingOccurrences(of: "'", with: "") }
        for t in tokens {
            if let k = kindWords[t] { q.kinds.formUnion(k); continue }
            if let y = Int(t), (1990...2100).contains(y), q.after == nil, q.before == nil {
                yearRange(y)
                q.words.append(t) // a year is often written in the file too
                continue
            }
            if stopWords.contains(t) || t.count < 2 { continue }
            if months.contains(t) { q.words.append(String(t.prefix(3))); continue }
            q.words.append(t.count > 4 && t.hasSuffix("s") && !t.hasSuffix("ss") ? String(t.dropLast()) : t)
        }
        q.words = merge(q.words, [])
        return q
    }

    // MARK: Model prompts

    static func queryInstruction(now: Date) -> String {
        let today = TidyNaming.dayFormat.string(from: now)
        return """
        Someone is looking for a file on their Mac. Turn their request into a search. Today is \(today).
        Reply with JSON only, like {"words": ["flight", "ticket", "boarding"], "kinds": ["pdf"], "after": "2025-01-01", "before": "2025-12-31"}.
        words: 3 to 10 single words likely to appear in the file's name or text: the important words of the request and close synonyms (for a flight ticket: flight, ticket, boarding, airline, booking, itinerary, pnr). No filler words.
        kinds: only if the request names a kind, from: pdf, image, screenshot, document, spreadsheet, presentation, text, code, audio, video, archive, installer. Otherwise [].
        after, before: dates as YYYY-MM-DD, only if the request names a time ("last year", "in March", "yesterday"). Otherwise null.
        """
    }

    static func parseQuery(_ reply: String) -> FileQuery? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let obj = (try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8))) as? [String: Any] else { return nil }
        var q = FileQuery()
        q.words = ((obj["words"] as? [Any]) ?? []).compactMap { $0 as? String }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(16).map { $0 }
        q.kinds = Set(((obj["kinds"] as? [Any]) ?? []).compactMap { ($0 as? String).flatMap { FileKind(rawValue: $0.lowercased()) } })
        if q.kinds.contains(.image) { q.kinds.insert(.screenshot) }
        func day(_ key: String, endOfDay: Bool) -> Date? {
            guard let s = obj[key] as? String, let d = TidyNaming.dayFormat.date(from: String(s.prefix(10))) else { return nil }
            return endOfDay ? d.addingTimeInterval(86_399) : d
        }
        q.after = day("after", endOfDay: false)
        q.before = day("before", endOfDay: true)
        guard !q.isEmpty else { return nil }
        return q
    }

    static func describe(_ hits: [FileHit]) -> String {
        hits.enumerated().map { i, h in
            let date = h.date.map { TidyNaming.dayFormat.string(from: $0) } ?? "?"
            let text = h.snippet.replacingOccurrences(of: "«", with: "").replacingOccurrences(of: "»", with: "").prefix(220)
            return "\(i + 1). \(h.name) | \(h.kind.label) | \(date) | in \(URL(fileURLWithPath: h.folder).lastPathComponent) | \(text)"
        }.joined(separator: "\n")
    }

    /// The reply's shape is described, not shown with a filled-in example: with a real-looking
    /// example ("Air India e-ticket, Delhi to Bengaluru") the 9B copied it into the note for a
    /// different ticket in 3 runs of 8, and the 4B answered [] every time; described, none of the
    /// 2B, 4B or 9B copied anything in 8 runs each (measured 1 Dec 2026).
    static func pickInstruction(_ question: String) -> String {
        """
        Someone asked: "\(question.prefix(300))". Below are files from their Mac, numbered. Pick the ones that best answer the request, best first, at most 3.
        Reply with a JSON list only, in this shape: [{"n": <file number>, "why": "<at most 10 words>"}]. Each "why" says what that file is, using only words from that file's own line below. Reply [] if none fits.
        """
    }

    static func parsePicks(_ reply: String, count: Int) -> [(index: Int, why: String)] {
        guard let start = reply.firstIndex(of: "["), let end = reply.lastIndex(of: "]"), start < end,
              let arr = (try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8))) as? [Any] else { return [] }
        var out: [(Int, String)] = []
        var seen = Set<Int>()
        for item in arr {
            guard let obj = item as? [String: Any] else { continue }
            let n = (obj["n"] as? Int) ?? (obj["n"] as? String).flatMap(Int.init) ?? 0
            guard (1...count).contains(n), seen.insert(n).inserted else { continue }
            let why = ((obj["why"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            out.append((n - 1, String(why.prefix(140))))
            if out.count == 3 { break }
        }
        return out
    }
}
