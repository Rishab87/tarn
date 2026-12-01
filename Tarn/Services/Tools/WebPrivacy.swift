import Foundation
import NaturalLanguage

/// What leaves the Mac when Tarn searches the web or opens a page, and the rules that keep the
/// person's own details out of it. The model writes the searches and addresses, and its prompt
/// holds their memories and "about you", so nothing it writes goes out unchecked.
enum WebPrivacy {
    // MARK: Requests

    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    /// Only the first preferred language, without its region ("en", not "en-IN, hi-IN, …"):
    /// the full list is close to a fingerprint.
    static func acceptLanguage(_ preferred: [String] = Locale.preferredLanguages) -> String {
        let first = preferred.first?.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { $0.lowercased() } ?? ""
        return (2...3).contains(first.count) && first.allSatisfy(\.isLetter) ? first : "en"
    }

    /// One configuration for both web tools: nothing is kept from one request to the next, so
    /// the search site can't tell two searches came from the same person (beyond their internet
    /// address, which every website sees).
    static func configuration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        c.httpCookieStorage = nil
        c.urlCache = nil
        c.urlCredentialStorage = nil
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        c.httpAdditionalHeaders = ["User-Agent": userAgent, "Accept-Language": acceptLanguage()]
        return c
    }

    /// A fresh session per tool call. Redirects are never followed by URLSession: the caller
    /// checks each hop.
    static func session() -> URLSession {
        URLSession(configuration: configuration(), delegate: NoRedirect(), delegateQueue: nil)
    }

    /// The only headers Tarn sets. No Referer, no cookies.
    static func request(_ url: URL, timeout: TimeInterval) -> URLRequest {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        r.httpShouldHandleCookies = false
        r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        r.setValue(acceptLanguage(), forHTTPHeaderField: "Accept-Language")
        return r
    }

    // MARK: Taking personal details out

    struct Scrubbed: Equatable {
        /// What may be sent.
        var text: String
        /// What was taken out, for the Debug log.
        var removed: [String]
        /// Only personal details (and filler words) were in it: send nothing.
        var nothingLeft: Bool
        /// Words left out because they came from what Tarn remembers, not from this chat.
        var fromMemory: [String] = []
    }

    private static func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static let email = regex(#"[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}"#)
    /// A number with optional +, brackets and single spaces, dots or dashes between its groups:
    /// phone numbers in any country's format, account and card numbers. Possessive quantifiers
    /// keep it linear on long digit strings.
    private static let numberRun = regex(#"(?<![\p{L}\p{N}+])\+?(?:\(\d++\)|\d++)(?:[ .\-]{0,2}(?:\(\d++\)|\d++))*+(?![\p{L}\p{N}])"#)
    private static let filler: Set<String> = ["the", "a", "an", "of", "for", "and", "or", "to", "in", "on", "at", "by", "with", "my", "me", "is", "s", "from", "about"]

    private static func digits(_ s: String) -> String { s.filter(\.isNumber) }

    /// Seven or more digits, except a year or a span of years ("2025-2026").
    private static func isLongNumber(_ s: String) -> Bool {
        guard digits(s).count >= 7 else { return false }
        let groups = s.split(whereSeparator: { !$0.isNumber })
        let years = groups.allSatisfy { $0.count == 4 && (1900...2099).contains(Int($0) ?? 0) }
        return !years
    }

    private static func wordPattern(_ word: String) -> NSRegularExpression {
        regex("(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: word) + "(?![\\p{L}\\p{N}])", .caseInsensitive)
    }

    private static func contains(_ re: NSRegularExpression, _ text: String) -> Bool {
        re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Removes every match of `re` that `keep` doesn't protect, recording what went.
    private static func remove(_ re: NSRegularExpression, from text: inout String, removed: inout [String], keep: (String) -> Bool) {
        let ns = text as NSString
        var out = "", last = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let found = ns.substring(with: m.range)
            if keep(found) { continue }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last)) + " "
            last = m.range.location + m.range.length
            removed.append(found)
        }
        text = out + ns.substring(from: last)
    }

    /// Takes email addresses, phone and other long numbers, and the person's name out of text that
    /// is about to leave the Mac. Anything the person typed in this chat stays: they asked for it.
    /// - Parameters:
    ///   - names: the person's known names (`knownNames`).
    ///   - typed: the person's own messages in this chat.
    static func scrub(_ text: String, names: [String], typed: [String]) -> Scrubbed {
        let typedText = typed.joined(separator: "\n")
        let typedLower = typedText.lowercased()
        let typedNumbers = Set(numberRun.matches(in: typedText, range: NSRange(typedText.startIndex..., in: typedText))
            .compactMap { Range($0.range, in: typedText).map { digits(String(typedText[$0])) } })
        var s = text
        var removed: [String] = []
        remove(email, from: &s, removed: &removed) { typedLower.contains($0.lowercased()) }
        remove(numberRun, from: &s, removed: &removed) { !isLongNumber($0) || typedNumbers.contains(digits($0)) }
        for name in Set(names.map { $0.lowercased() }).sorted(by: { $0.count > $1.count }) where !name.isEmpty {
            let re = wordPattern(name)
            if contains(re, typedText) { continue }
            remove(re, from: &s, removed: &removed) { _ in false }
        }
        if !removed.isEmpty { s = tidy(s) }
        let words = s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let useful = words.contains { $0.count >= 2 && !filler.contains(String($0)) }
        return Scrubbed(text: useful ? s : "", removed: removed, nothingLeft: !useful)
    }

    /// Leftover spacing and punctuation after removals.
    static func tidy(_ s: String) -> String {
        func sub(_ t: String, _ pattern: String, _ with: String) -> String {
            regex(pattern).stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: with)
        }
        var t = sub(s, #"(?<=^|\s)['’]s\b"#, "")
        t = sub(t, #"\(\s*\)|\[\s*\]|"\s*"|“\s*”|'\s*'"#, " ")
        t = sub(t, #"\s+"#, " ")
        t = sub(t, #"\s+([,.;:!?])"#, "$1")
        t = sub(t, #"([,;:])(?:\s*[,;:])+"#, "$1")
        return t.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",;:-–—|/&+")))
    }

    /// Account names that are words, not names: removing them would wreck ordinary searches.
    private static let notNames: Set<String> = ["admin", "administrator", "user", "users", "mac", "macbook", "guest", "test", "owner", "home", "apple", "root", "dev", "work", "shared", "student", "staff", "office", "family", "the", "and"]
    private static let notStatedNames: Set<String> = ["a", "an", "the", "not", "is", "was", "on", "in", "at", "by", "when", "if", "please", "back", "anything", "whatever", "just", "you", "me", "my", "your", "their", "his", "her", "and", "or", "unknown", "private", "it"]
    /// Only the lead-in ignores case: the words after the first must start with a capital.
    private static let statedName = regex(#"(?i:\bmy name is|\bmy name['’]s|\bname is|\bname['’]s|\bcall me|\bgoes by)\s+(\p{L}[\p{L}'’\-]*)((?:[ \t]+\p{Lu}[\p{L}'’\-]*){0,2})"#)

    /// The person's names to keep out of searches: the words of the Mac account's full name
    /// (three letters or more), the account's short name, and names stated in memory or "about
    /// you" ("my name is X", "name is X", "call me X"). A two-word name also counts written
    /// together ("janedoe"), as in web addresses.
    static func knownNames(fullName: String, shortName: String, notes: [String]) -> [String] {
        var out: [String] = []
        func add(_ words: [String], minLength: Int, stop: Set<String>) {
            let kept = words.filter { $0.count >= minLength && !stop.contains($0.lowercased()) }
            out += kept
            if kept.count > 1 { out.append(kept.joined()) }
        }
        add(fullName.split(whereSeparator: { !$0.isLetter }).map(String.init), minLength: 3, stop: notNames)
        let short = shortName.trimmingCharacters(in: .whitespaces)
        if short.count >= 3, short.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_" }), !notNames.contains(short.lowercased()) {
            out.append(short)
        }
        for note in notes {
            let ns = note as NSString
            for m in statedName.matches(in: note, range: NSRange(location: 0, length: ns.length)) {
                let first = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: CharacterSet(charactersIn: "'’-"))
                guard !notStatedNames.contains(first.lowercased()) else { continue }
                let rest = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2))
                let words = [first] + rest.split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'’-")) }
                add(words.filter { !notStatedNames.contains($0.lowercased()) }, minLength: 2, stop: notStatedNames)
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.lowercased()).inserted }
    }

    /// The person's own words in this chat (not attached files).
    static func typed(_ chat: Chat) -> [String] {
        chat.messages.filter { $0.role == .user }.map(\.text)
    }

    // MARK: What Tarn remembers

    /// Words from the person's memories and "about you" that searches leave out unless the person
    /// typed them in this chat (Settings: "Keep what Tarn remembers about you out of web searches").
    /// A model of any size sees those notes in its prompt, and a small one copies them into
    /// searches (in a check, the 2B sent a health condition, a job and an employer).
    struct PersonalTerms: Equatable, Sendable {
        struct Term: Hashable, Sendable {
            /// The word as written, in lower case.
            var word: String
            /// Its dictionary form ("finals" → "final"), in lower case; the word itself when unknown.
            var lemma: String
        }
        var terms: [Term] = []
        /// The language the notes were read in, for reading searches the same way.
        var language: String? = nil
        var isEmpty: Bool { terms.isEmpty }
    }

    /// A word read by NLTagger.
    struct Word {
        var range: Range<String.Index>
        var word: String
        var lemma: String
        var lexical: NLTag?
        var name: NLTag?
    }

    /// Nouns that say nothing about anyone: the way memories and tool results are written ("The
    /// user's name is …", "Events for today (2):") and the time words searches need.
    private static let plainNouns: Set<String> = ["user", "users", "person", "people", "name", "names", "thing", "things", "something",
                                                  "anything", "everything", "lot", "way", "kind", "sort", "type", "part", "bit",
                                                  "event", "events", "reminder", "reminders", "note", "notes", "list", "calendar", "item", "items",
                                                  "today", "tonight", "tomorrow", "yesterday", "morning", "afternoon", "evening", "night",
                                                  "day", "days", "week", "weeks", "weekend", "month", "months", "year", "years", "time", "am", "pm",
                                                  "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
                                                  "january", "february", "march", "april", "may", "june", "july", "august", "september",
                                                  "october", "november", "december"]

    /// Tools whose results hold the person's own details (who they meet, where, what they wrote).
    /// With the switch on, their people, organisations, nouns and numbers stay out of searches
    /// like memories do, unless the person typed them. Add new tools of that kind here.
    static let personalToolNames: Set<String> = ["calendar_events", "reminders_list", "notes_search", "note_read"]

    /// Clock times ("1:00 – 2:00 PM") in tool results are formatting, not details to keep out.
    private static let clockTime = regex(#"\b\d{1,2}[:.]\d{2}\b"#)

    /// The personal terms in this chat's results from `personalToolNames`.
    static func toolTerms(_ chat: Chat) -> PersonalTerms {
        var texts: [String] = []
        for m in chat.messages where m.role == .assistant {
            for b in m.blocks {
                if case .tool(let t) = b, t.status == .done, personalToolNames.contains(t.name), let r = t.result {
                    texts.append(clockTime.stringByReplacingMatches(in: r, range: NSRange(r.startIndex..., in: r), withTemplate: " "))
                }
            }
        }
        return personalTerms(notes: texts)
    }

    /// What must stay out of this tool call: memory and "about you" (`ctx.memory`) and the chat's
    /// personal tool results; nothing when the switch is off.
    static func keptOut(_ ctx: ToolContext) -> PersonalTerms {
        guard ctx.strictSearch else { return PersonalTerms() }
        let fromTools = toolTerms(ctx.chat)
        guard !fromTools.isEmpty else { return ctx.memory }
        var all = ctx.memory
        let have = Set(all.terms)
        all.terms += fromTools.terms.filter { !have.contains($0) }
        if all.language == nil { all.language = fromTools.language }
        return all
    }

    /// Whether macOS can tell nouns and names apart in this language (English, German and a few
    /// others out of the box; more after macOS downloads their language files).
    static func canTag(_ language: NLLanguage) -> Bool {
        let schemes = NLTagger.availableTagSchemes(for: .word, language: language)
        return schemes.contains(.lexicalClass) && schemes.contains(.nameType)
    }

    /// The words of `text`, tagged in `language` (detected when nil).
    static func words(_ text: String, language: NLLanguage?) -> [Word] {
        let tagger = NLTagger(tagSchemes: [.nameType, .lexicalClass, .lemma])
        tagger.string = text
        if let language { tagger.setLanguage(language, range: text.startIndex..<text.endIndex) }
        var out: [Word] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation, .omitOther]) { tag, r in
            let w = String(text[r])
            guard w.contains(where: { $0.isLetter || $0.isNumber }) else { return true }
            let lemma = tagger.tag(at: r.lowerBound, unit: .word, scheme: .lemma).0?.rawValue.lowercased()
            let name = tagger.tag(at: r.lowerBound, unit: .word, scheme: .nameType).0
            out.append(Word(range: r, word: w.lowercased(), lemma: (lemma?.isEmpty == false ? lemma : nil) ?? w.lowercased(), lexical: tag, name: name))
            return true
        }
        return out
    }

    /// The language of these notes when macOS can tag it, else nil.
    static func taggableLanguage(_ text: String) -> NLLanguage? {
        let r = NLLanguageRecognizer()
        r.processString(text)
        guard let lang = r.dominantLanguage, canTag(lang) else { return nil }
        return lang
    }

    /// People, organisations, nouns and numbers (two digits or more) in the person's notes. Places
    /// are left alone: the search site sees roughly where the person is from their internet
    /// address anyway, and without the town weather and "near me" questions stop working.
    /// A language macOS can't tag counts every word of three letters or more, so nothing slips
    /// through, at the cost of more words left out (and places with them).
    static func personalTerms(notes: [String]) -> PersonalTerms {
        let notes = notes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !notes.isEmpty else { return PersonalTerms() }
        let language = taggableLanguage(notes.joined(separator: "\n"))
        var seen = Set<PersonalTerms.Term>()
        var terms: [PersonalTerms.Term] = []
        func add(_ word: String, _ lemma: String) {
            let t = PersonalTerms.Term(word: word, lemma: lemma)
            if seen.insert(t).inserted { terms.append(t) }
        }
        for note in notes {
            for sentence in sentences(note) {
                let all = words(sentence, language: language)
                // Memories are written without a subject ("Lives in Leeds."), which reads "Lives" as
                // a noun. A word counts as a noun only if it is one in "He lives in Leeds." too.
                var nounToo = Array(repeating: true, count: all.count)
                if language == .english {
                    let other = Array(words("He " + lowerFirst(sentence), language: .english).dropFirst())
                    if other.map(\.word) == all.map(\.word) { nounToo = other.map { $0.lexical == .noun } }
                }
                for (i, w) in all.enumerated() {
                    let digits = w.word.filter(\.isNumber).count
                    if w.word.allSatisfy({ $0.isNumber || $0 == "." || $0 == "," }) {
                        if digits >= 2 { add(w.word, w.word) }
                        continue
                    }
                    guard let language else {
                        if w.word.count >= 3 { add(w.word, w.lemma) }
                        continue
                    }
                    if w.name == .placeName { continue }
                    if w.name == .personalName || w.name == .organizationName { add(w.word, w.word); continue }
                    // A capitalised word right after "in", "from" or "near" is a place the tagger
                    // didn't know ("Is a dentist in Kochi.").
                    if language == .english, i > 0, ["in", "from", "near"].contains(all[i - 1].word),
                       let first = sentence[w.range].first, first.isUppercase { continue }
                    if w.lexical == .noun, nounToo[i], !plainNouns.contains(w.word), !plainNouns.contains(w.lemma) { add(w.word, w.lemma) }
                }
            }
        }
        return PersonalTerms(terms: terms, language: language?.rawValue)
    }

    private static func sentences(_ text: String) -> [String] {
        var out: [String] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { s, _, _, _ in
            if let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { out.append(s) }
        }
        return out.isEmpty ? [text] : out
    }

    /// "Lives in Leeds" → "lives in Leeds"; a name or an acronym at the start stays as it is.
    private static func lowerFirst(_ s: String) -> String {
        guard let first = s.split(separator: " ").first, first.count > 1,
              first.dropFirst().allSatisfy({ $0.isLowercase || !$0.isLetter }) else { return s }
        let probe = words(s, language: .english).first
        if probe?.name == .personalName || probe?.name == .placeName || probe?.name == .organizationName { return s }
        return s.prefix(1).lowercased() + s.dropFirst()
    }

    /// The same word: same spelling or dictionary form, or for longer words a shared stem
    /// ("diabetic" and "diabetes", "accountants" and "accountant").
    static func sameTerm(_ a: (word: String, lemma: String), _ t: PersonalTerms.Term) -> Bool {
        if a.word == t.word || a.word == t.lemma || a.lemma == t.word || a.lemma == t.lemma { return true }
        let x = Array(a.word), y = Array(t.word)
        let shorter = min(x.count, y.count)
        guard shorter >= 6 else { return false }
        var common = 0
        while common < shorter, x[common] == y[common] { common += 1 }
        return common >= max(6, shorter - 2)
    }

    /// Takes words that came from what Tarn remembers out of text about to leave the Mac, unless
    /// the person typed them in this chat. `removed` lists them as they were written.
    static func withoutMemory(_ text: String, terms: PersonalTerms, typed: [String]) -> Scrubbed {
        guard !terms.isEmpty, !text.isEmpty else { return Scrubbed(text: text, removed: [], nothingLeft: false) }
        let hint = terms.language.map(NLLanguage.init(rawValue:))
        let typedText = typed.joined(separator: "\n")
        let language = taggableLanguage(typedText + "\n" + text) ?? hint
        let typedWords = words(typedText, language: language).map { (word: $0.word, lemma: $0.lemma) }
        // Terms the person typed in this chat are theirs to search for.
        let blocked = terms.terms.filter { t in !typedWords.contains { sameTerm($0, t) } }
        guard !blocked.isEmpty else { return Scrubbed(text: text, removed: [], nothingLeft: false) }
        var cut: [Range<String.Index>] = []
        var removed: [String] = []
        for w in words(text, language: language) where blocked.contains(where: { sameTerm((w.word, w.lemma), $0) }) {
            // "diabetic-friendly" → "friendly": the hyphen goes with the word.
            var r = w.range
            if r.upperBound < text.endIndex, text[r.upperBound] == "-" { r = r.lowerBound..<text.index(after: r.upperBound) }
            else if r.lowerBound > text.startIndex, text[text.index(before: r.lowerBound)] == "-" { r = text.index(before: r.lowerBound)..<r.upperBound }
            cut.append(r)
            removed.append(String(text[w.range]))
        }
        guard !cut.isEmpty else { return Scrubbed(text: text, removed: [], nothingLeft: false) }
        var s = text
        for r in cut.reversed() { s.replaceSubrange(r, with: " ") }
        s = tidy(s)
        let left = s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let useful = left.contains { $0.count >= 2 && !filler.contains(String($0)) }
        var seen = Set<String>()
        return Scrubbed(text: useful ? s : "", removed: removed.filter { seen.insert($0.lowercased()).inserted }, nothingLeft: !useful)
    }

    /// One line for the model, in the tool result, when words from memory were left out.
    static func leftOutNote(_ words: [String]) -> String {
        "Left out of the search because they come from what you know about the user (memory, their calendar, reminders or notes), not from what they typed: \(words.joined(separator: ", ")). If one of them matters for the answer, ask the user."
    }

    // MARK: Addresses

    private static let trackingNames: Set<String> = [
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "mc_eid", "mc_cid", "igshid", "igsh", "yclid", "twclid",
        "ttclid", "li_fat_id", "_hsenc", "_hsmi", "mkt_tok", "srsltid", "_ga", "_gl", "oly_enc_id", "oly_anon_id", "vero_id", "rb_clickid", "s_cid",
    ]

    static func isTracking(_ name: String) -> Bool {
        let n = name.lowercased()
        return n.hasPrefix("utm_") || trackingNames.contains(n)
    }

    /// The address without tracking parameters (utm_*, fbclid, gclid, …). Everything else stays.
    static func withoutTracking(_ raw: String) -> String {
        guard var c = URLComponents(string: raw), let items = c.percentEncodedQueryItems else { return raw }
        let kept = items.filter { !isTracking($0.name) }
        guard kept.count != items.count else { return raw }
        c.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return c.string ?? raw
    }

    /// A form of the address for comparing: scheme and host in lower case, no tracking
    /// parameters, no fragment, no trailing slash.
    static func comparable(_ raw: String) -> String? {
        guard var c = URLComponents(string: withoutTracking(raw.trimmingCharacters(in: .whitespacesAndNewlines))),
              let scheme = c.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = c.host, !host.isEmpty else { return nil }
        c.scheme = scheme
        c.host = host.lowercased()
        c.fragment = nil
        if c.percentEncodedQuery?.isEmpty == true { c.percentEncodedQuery = nil }
        while c.percentEncodedPath.hasSuffix("/") { c.percentEncodedPath.removeLast() }
        return c.string
    }

    private static let link = regex(#"https?://[^\s<>"'`{}|\\^\[\]]+"#, .caseInsensitive)
    /// An address typed without http(s):// ("en.wikipedia.org/wiki/Tarn").
    private static let bareLink = regex(#"(?<![\p{L}\p{N}@/.\-])(?:[a-z0-9\-]+\.)+[a-z]{2,}(?:/[^\s<>"'`{}|\\^\[\]]*)?"#, .caseInsensitive)

    private static func trimLink(_ s: String) -> String {
        var t = s
        while let last = t.last {
            if ".,;:!?'\"’”".contains(last) { t.removeLast(); continue }
            if last == ")", t.filter({ $0 == ")" }).count > t.filter({ $0 == "(" }).count { t.removeLast(); continue }
            break
        }
        return t
    }

    static func links(in text: String, bare: Bool = false) -> [String] {
        let ns = text as NSString
        var out = link.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { trimLink(ns.substring(with: $0.range)) }
        if bare {
            for m in bareLink.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let t = trimLink(ns.substring(with: m.range))
                out += ["https://" + t, "http://" + t]
            }
        }
        return out
    }

    /// Every address the person gave in this chat or a tool brought back (search results, a page
    /// already read), in comparable form.
    static func givenAddresses(_ chat: Chat) -> Set<String> {
        var found = typed(chat).flatMap { links(in: $0, bare: true) }
        for m in chat.messages where m.role != .user {
            for b in m.blocks {
                if case .tool(let t) = b, t.status == .done, let r = t.result { found += links(in: r) }
            }
        }
        return Set(found.compactMap(comparable))
    }

    /// The address as words, so names, emails and numbers in it can be checked like a search.
    static func addressWords(_ raw: String) -> String {
        let decoded = raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? raw
        return regex(#"[/?=&#_~:,;]"#).stringByReplacingMatches(in: decoded, range: NSRange(decoded.startIndex..., in: decoded), withTemplate: " ")
    }

    enum OpenDecision: Equatable {
        /// Given by the person or a tool: open it.
        case open(String)
        /// Made up by the model: ask first.
        case ask(String)
        /// Holds the person's details: never open, never ask.
        case refuse(String)
    }

    static let refusedAddress = "Not opened: that address contains personal details (a name, email address, phone number or long number) that the user didn’t type. Don’t put personal details in addresses. Open links exactly as they appear in the search results or in the user’s message."

    static func refusedFromMemory(_ words: [String]) -> String {
        "Not opened: the address has words from what you know about the user (\(words.joined(separator: ", "))) that they didn’t type in this chat. If one of them matters, ask the user. Open links exactly as they appear in the search results or in the user’s message."
    }

    /// Whether `fetch_page` may open this address straight away. `memory` is what Tarn remembers
    /// about the person, when it must stay out (empty otherwise).
    static func openDecision(_ raw: String, chat: Chat, names: [String], memory: PersonalTerms = PersonalTerms()) -> OpenDecision {
        let url = withoutTracking(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        if let key = comparable(url), givenAddresses(chat).contains(key) { return .open(url) }
        guard comparable(url) != nil else { return .open(url) }  // not a web address: NetGuard says so
        let words = addressWords(url)
        let check = scrub(words, names: names, typed: typed(chat))
        if !check.removed.isEmpty { return .refuse(refusedAddress) }
        let remembered = withoutMemory(words, terms: memory, typed: typed(chat))
        if !remembered.removed.isEmpty { return .refuse(refusedFromMemory(remembered.removed)) }
        return .ask(url)
    }

    /// "en.wikipedia.org/wiki/Tarn" for the approval card.
    static func shortAddress(_ url: String) -> String {
        var s = url.replacing(/^[Hh][Tt][Tt][Pp][Ss]?:\/\//, with: "")
        if s.hasSuffix("/") { s.removeLast() }
        return s.count > 90 ? String(s.prefix(89)) + "…" : s
    }

    // MARK: Debug log

    /// Debug builds write every query and address that actually leaves the Mac to
    /// <data>/web-sent.log, for checking what the model sends. Release builds write nothing.
    static func log(_ line: String) {
        #if DEBUG
        let url = Paths.data.appendingPathComponent("web-sent.log")
        let data = Data("\(Date().formatted(.iso8601)) \(line)\n".utf8)
        if let h = try? FileHandle(forWritingTo: url) {
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: data)
            try? h.close()
        } else {
            try? data.write(to: url)
        }
        #endif
    }
}
