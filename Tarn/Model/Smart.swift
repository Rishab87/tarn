import CoreGraphics
import Foundation

// Pure logic behind the smart options, typing in place, hold-to-talk and the drop shelf. No
// AppKit here, so every rule is unit-tested in TarnTests (SmartTests.swift).

// MARK: - The options the box offers

/// One thing the box offers with a single click.
enum ActChoice: Equatable, Hashable, Identifiable {
    /// The words in the circled picture, read by Apple's text recognition. No AI.
    case copyText
    /// The circled table as comma-separated values, ready for a spreadsheet.
    case copyCSV
    case action(TextAction)

    var id: String {
        switch self {
        case .copyText: "copyText"
        case .copyCSV: "copyCSV"
        case .action(let a): a.rawValue
        }
    }

    var label: String {
        switch self {
        case .copyText: "Copy text"
        case .copyCSV: "Copy CSV"
        case .action(let a): a.label
        }
    }

    var symbol: String {
        switch self {
        case .copyText: "doc.on.doc"
        case .copyCSV: "tablecells"
        case .action(let a): a.symbol
        }
    }
}

/// What a circled part of the screen looks like. Worked out on this Mac in a blink from the text
/// Apple's recognition reads and a few plain rules (no AI), so the box can offer the two or three
/// things most likely wanted instead of the same list every time.
struct CircleSense: Equatable {
    /// Words read in the picture. 0: a picture, an icon or a chart with nothing to read.
    var words = 0
    /// The text's language by its English name ("German") when it isn't one the Mac is set to.
    var foreign: String?
    /// Rows and columns, or a receipt's lines of amounts.
    var table = false
    /// Someone wrote this to the person: an email, a chat message. Also true for a public post,
    /// which is something to answer too.
    var message = false
    /// A public post: a tweet, a forum or social post, a comment. Written to everyone, so a reply
    /// to it is a remark on its idea, not an answer to something asked of the person.
    var post = false
    /// Where it was written, which decides how a reply to it should sound.
    var channel: Sense.Channel = .unknown
    /// Sent by a machine (a one-time code, a bank alert, a newsletter): there is no one to answer.
    var automated = false
    /// Code, a terminal, or an error.
    var code = false
}

enum Sense {
    /// Apps whose windows are mostly messages to answer.
    static let messagingApps: Set<String> = [
        "com.apple.mail", "com.apple.MobileSMS", "com.tinyspeck.slackmacgap", "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram",
        "org.telegram.desktop", "com.hnc.Discord", "com.microsoft.teams2", "com.microsoft.teams", "com.microsoft.Outlook",
        "com.readdle.smartemail-Mac", "org.whispersystems.signal-desktop", "com.facebook.archon", "com.superhuman.electron",
        "com.linear", "com.microsoft.SkypeForBusiness",
    ]
    /// Words in a browser window's title that mean the same.
    static let messagingTitles = ["gmail", "inbox", "outlook", "whatsapp", "slack", "messenger", "telegram", "linkedin", "discord", "proton mail", "messages"]

    /// Too little text to say what language it is; a button label gets guessed wrong.
    static let minWordsForLanguage = 4
    static let minLanguageConfidence = 0.6

    /// `language` is what the Mac's language recogniser said about `text` (a code such as "de")
    /// and how sure it was; `macLanguages` are the codes the Mac is set to ("en", "hi").
    static func circle(text: String, language: String?, confidence: Double, macLanguages: [String],
                       tableRows: Int, tableColumns: Int, app: String?, title: String?) -> CircleSense {
        var s = CircleSense()
        s.words = ReadText.words(text)
        if let language, s.words >= minWordsForLanguage, confidence >= minLanguageConfidence, !macLanguages.contains(language) {
            s.foreign = Locale(identifier: "en").localizedString(forLanguageCode: language)
        }
        s.code = looksLikeCode(text)
        s.table = (tableRows >= 2 && tableColumns >= 2) || (!s.code && looksLikeAmounts(text))
        s.post = !s.table && !s.code && isPublicPost(text: text, title: title)
        s.message = s.post || (!s.table && !s.code && isMessage(text: text, app: app, title: title))
        s.channel = s.post ? .post : s.message ? channel(text: text, app: app, title: title) : .unknown
        s.automated = isAutomated(text)
        return s
    }

    /// The options under a circled region: the same three in the same places every time, Reply
    /// first, and the rest behind "more". (0.4.0 ranked them by what was circled, see `options`:
    /// the box had to wait for the picture to be read, and an option was never where it had been.)
    static let circleOptions: (primary: [ActChoice], more: [ActChoice]) =
        ([.action(.reply), .action(.summarize), .copyText], [.action(.explain), .action(.translate), .copyCSV])

    /// The options ranked by what was circled. Not used by the box since 0.4.1 (`circleOptions`);
    /// kept, with its tests, for when the ranking comes back.
    static func options(_ s: CircleSense) -> (primary: [ActChoice], more: [ActChoice]) {
        // Nothing to read: text actions have nothing to work on.
        if s.words == 0 { return ([.action(.explain)], [.action(.summarize), .copyCSV]) }
        var ranked: [ActChoice] = []
        if s.table { ranked.append(.copyCSV) }
        if s.foreign != nil { ranked.append(.action(.translate)) }
        if s.message { ranked.append(.action(.reply)) }
        if s.code || s.words < 25 { ranked.append(.action(.explain)) }
        if s.words >= 25 { ranked.append(.action(.summarize)) }
        ranked.append(.copyText)
        for c in [ActChoice.action(.explain), .action(.summarize), .action(.reply), .action(.translate), .copyCSV] where !ranked.contains(c) {
            ranked.append(c)
        }
        // A label or a button: two options are plenty.
        let shown = s.words < 5 && !s.message ? 2 : 3
        return (Array(ranked.prefix(shown)), Array(ranked.dropFirst(shown)))
    }

    /// The options at a click in a text box. `hasText`: the box already holds some writing;
    /// `hasSelection`: part of it is selected.
    static func writeOptions(hasText: Bool, hasSelection: Bool) -> (primary: [ActChoice], more: [ActChoice]) {
        if hasSelection {
            return ([.action(.fix), .action(.shorter), .action(.formal)], [.action(.friendly), .action(.longer), .action(.translate)])
        }
        if hasText {
            return ([.action(.fix), .action(.shorter), .action(.continueWriting)],
                    [.action(.formal), .action(.friendly), .action(.translate), .action(.reply)])
        }
        return ([.action(.reply)], [.action(.continueWriting)])
    }

    /// Where a message was written. People write differently in each: a letter has a greeting
    /// and a sign-off, a text has neither, a work chat is brief and plain, a post is public.
    enum Channel: String { case email, chat, work, post, unknown }

    static let emailApps: Set<String> = ["com.apple.mail", "com.microsoft.Outlook", "com.readdle.smartemail-Mac", "com.superhuman.electron"]
    static let workApps: Set<String> = ["com.tinyspeck.slackmacgap", "com.microsoft.teams2", "com.microsoft.teams", "com.linear", "com.microsoft.SkypeForBusiness"]
    static let chatApps: Set<String> = ["com.apple.MobileSMS", "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "org.telegram.desktop", "com.hnc.Discord",
                                        "org.whispersystems.signal-desktop", "com.facebook.archon"]
    static let emailTitles = ["gmail", "inbox", "outlook", "proton mail", "fastmail", "yahoo mail"]
    static let workTitles = ["slack", "microsoft teams", "linkedin"]
    static let chatTitles = ["whatsapp", "telegram", "messenger", "discord", "messages", "instagram", "signal"]

    /// The channel of something already known to be a message: by the app, then the window's
    /// title, then how the text itself reads.
    static func channel(text: String, app: String?, title: String?) -> Channel {
        if let app {
            if emailApps.contains(app) { return .email }
            if workApps.contains(app) { return .work }
            if chatApps.contains(app) { return .chat }
        }
        if let t = title?.lowercased() {
            if emailTitles.contains(where: { t.contains($0) }) { return .email }
            if workTitles.contains(where: { t.contains($0) }) { return .work }
            if chatTitles.contains(where: { t.contains($0) }) { return .chat }
        }
        let lower = text.lowercased()
        // A letter: "From:", "Subject:", or a greeting line and a sign-off.
        if lower.contains("subject:") || (lower.contains("from:") && lower.contains("to:")) { return .email }
        if ["regards", "sincerely", "best,", "thanks,"].contains(where: { lower.contains($0) }), lower.count > 200 { return .email }
        return .unknown
    }

    /// A message no person wrote and no person will read an answer to: a one-time code, a bank
    /// or delivery alert, a newsletter. Asked to reply to one, the 9B wrote "I did not authorize
    /// this transaction and have blocked my card" to a bank's OTP text (4 December 2026).
    static func isAutomated(_ text: String) -> Bool {
        let lower = text.lowercased()
        let has = { (words: [String]) in words.contains { lower.contains($0) } }
        if has(["no-reply", "noreply", "do-not-reply", "donotreply", "do not reply to this", "this is an automated", "auto-generated", "unsubscribe"]) { return true }
        if has(["otp", "one-time password", "one time password", "verification code", "security code"]), has(["do not share", "don't share", "valid for", "expires", "is your"]) { return true }
        if has(["debited", "credited", "txn of", "transaction of"]), has(["a/c", "acct", "account", "upi", "card ending"]) { return true }
        return false
    }

    /// Window titles of places where what is on screen is public posts.
    static let postTitles = [" / x", " on x:", "x.com", "twitter", "reddit", " : r/", "hacker news", "threads", "bluesky", "mastodon", "instagram", "facebook", "youtube", "tiktok", "quora"]
    /// Titles of the private side of those places.
    static let privateTitles = ["messages", "direct", "inbox", "chat"]

    /// A tweet, a forum or social post, a comment: by the window's title, or by what such a
    /// post carries on screen (a handle with its counts, a subreddit with its comments).
    static func isPublicPost(text: String, title: String?) -> Bool {
        if let t = title?.lowercased(), postTitles.contains(where: { t.contains($0) }), !privateTitles.contains(where: { t.contains($0) }) { return true }
        let lower = text.lowercased()
        let has = { (words: [String]) in words.contains { lower.contains($0) } }
        // "@nikitabier · Follow · 5.5M Views"
        // (A handle, not the second half of an email address.)
        if lower.firstMatch(of: /(^|[^a-z0-9._])@[a-z0-9_]{2,}/) != nil, has(["views", "repost", "retweet", "likes", "follow", "replying to"]) { return true }
        // "r/macapps · Posted by u/someone · 42 comments"
        if lower.firstMatch(of: /\b[ru]\/[a-z0-9_]{2,}/) != nil, has(["comment", "upvote", "share", "reply"]) { return true }
        // "128 points by someone 3 hours ago | 57 comments"
        if lower.contains("points by"), lower.contains("comment") { return true }
        return false
    }

    static func isMessage(text: String, app: String?, title: String?) -> Bool {
        if let app, messagingApps.contains(app) { return true }
        if let t = title?.lowercased(), messagingTitles.contains(where: { t.contains($0) }) { return true }
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // A chat thread anywhere: two or more "Name 10:02 AM" lines.
        let stamps = lines.filter { $0.wholeMatch(of: /[\p{L}][\p{L} .'’-]{1,40}\s+\d{1,2}:\d{2}(\s?[AaPp][Mm])?/) != nil }.count
        if stamps >= 2 { return true }
        // Anywhere else it has to read like a letter: a greeting or a sign-off, and something
        // asked of the reader. A dialog that asks "Do you want to…?" has neither, so it is not one.
        let lower = text.lowercased()
        let greeting = (lines.first?.lowercased() ?? "").wholeMatch(of: /(hi|hey|hello|dear|good (morning|afternoon|evening))\b.{0,40}/) != nil
        let signOff = ["thanks", "thank you", "regards", "cheers", "sent from my", "best,", "sincerely"].contains { lower.contains($0) }
        let asks = ["let me know", "can you", "could you", "would you", "could we", "can we", "are you", "do you", "please"].contains { lower.contains($0) }
            || (lower.contains("?") && (lower.contains(" you ") || lower.contains(" your ")))
        // An email shown with its header, in any app: "From:" and "Subject:" lines. Without this,
        // a pasted or forwarded email with no sign-off from the list above was not one, and a
        // typed "no" under it was answered as a question (23 December 2026).
        let header = lines.contains { $0.lowercased().hasPrefix("from:") } && lines.contains { $0.lowercased().hasPrefix("subject:") }
        return header || (greeting && (signOff || asks)) || (signOff && asks)
    }

    /// True for rows that are a table. Apple's document recognition also calls a column of
    /// paragraphs one (an email came back as six rows by two with the second column empty, and
    /// was offered Copy CSV in place of Reply): a table has at least two columns that each hold
    /// text in two or more rows.
    static func isGrid(_ rows: [[String]]) -> Bool {
        guard rows.count >= 2 else { return false }
        let width = rows.map(\.count).max() ?? 0
        let filled = (0..<width).filter { c in
            rows.filter { c < $0.count && !$0[c].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count >= 2
        }
        return filled.count >= 2
    }

    /// A receipt or a list of prices: most lines end in an amount.
    static func looksLikeAmounts(_ text: String) -> Bool {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard lines.count >= 3 else { return false }
        let amount = /.*?[\p{Sc}]?\s?\d{1,3}(?:[,.\s]\d{3})*(?:[.,]\d{2})\s*[\p{Sc}]?\s*$/
        let money = lines.filter { $0.wholeMatch(of: amount) != nil }.count
        return money >= 3 && Double(money) >= Double(lines.count) * 0.4
    }

    static func looksLikeCode(_ text: String) -> Bool {
        let lower = text.lowercased()
        let errors = ["error:", "exception", "traceback", "fatal:", "failed to", "undefined is not", "segmentation fault", "command not found", "stack trace", "npm err"]
        if errors.contains(where: { lower.contains($0) }) { return true }
        let lines = text.split(separator: "\n")
        guard lines.count >= 2 else { return false }
        let marks = ["{", "}", "();", "=>", "->", "==", "!=", "func ", "def ", "import ", "const ", "let ", "var ", "return ", "#include", "</", "$ ", "::"]
        let codey = lines.filter { l in marks.contains { l.contains($0) } }.count
        return codey >= 2 && Double(codey) >= Double(lines.count) * 0.4
    }
}

// MARK: - Typing in place

extension TextAction {
    /// True for the actions that rewrite the person's own text (so the result goes over it),
    /// rather than write something new at the cursor.
    var rewritesOwnText: Bool {
        switch self {
        case .fix, .shorter, .longer, .formal, .friendly, .translate: true
        default: false
        }
    }
}

/// Where typed text goes in the field the person was in.
enum Placement: Equatable {
    /// At the cursor, as if typed.
    case atCaret
    /// Over what is selected.
    case overSelection
    /// Over everything in the field.
    case overAll
    /// Over one stretch of the field (UTF-16 offsets), which Tarn selects first.
    case overRange(NSRange)
    /// Just after what is selected (a continuation of it): the selection is let go first.
    case afterSelection
}

/// Which of the person's own text an action works on, and where its result goes.
struct FieldScope: Equatable {
    var text: String
    var placement: Placement

    /// A field holding more than this is a document, not a message: Tarn works on the paragraph
    /// at the cursor instead of rewriting all of it.
    static let maxAll = 6000

    /// For an action that rewrites what the person wrote: the selection if there is one, else the
    /// whole field, else (a long document) the paragraph at the cursor. nil: nothing to work on.
    static func rewrite(value: String?, selection: NSRange?, selectedText: String) -> FieldScope? {
        let picked = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !picked.isEmpty { return FieldScope(text: selectedText, placement: .overSelection) }
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if value.utf16.count <= maxAll { return FieldScope(text: value, placement: .overAll) }
        guard let caret = selection?.location else { return nil }
        let r = paragraph(in: value, at: caret)
        guard r.length > 0, let range = Range(r, in: value) else { return nil }
        let text = String(value[range])
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : FieldScope(text: text, placement: .overRange(r))
    }

    /// For Continue: what was written before the cursor (the end of it, for a long document).
    /// The continuation goes in at the cursor.
    static func before(value: String?, selection: NSRange?) -> FieldScope? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let ns = value as NSString
        let caret = min(selection.map { $0.location + $0.length } ?? ns.length, ns.length)
        let head = ns.substring(to: caret)
        // A cursor at the very start means "continue what is here", not "continue nothing".
        let text = head.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? value : head
        return FieldScope(text: String(text.suffix(4000)), placement: (selection?.length ?? 0) > 0 ? .afterSelection : .atCaret)
    }

    /// A continuation as it is typed after `before`: one space between them unless the text
    /// already ends in one, or the continuation starts with punctuation.
    static func joined(_ continuation: String, after before: String) -> String {
        guard let last = before.last, let first = continuation.first else { return continuation }
        if last.isWhitespace || first.isWhitespace || ",.;:!?)]}’”".contains(first) { return continuation }
        return " " + continuation
    }

    /// The paragraph around a UTF-16 offset, without its line breaks.
    static func paragraph(in text: String, at offset: Int) -> NSRange {
        let ns = text as NSString
        guard ns.length > 0 else { return NSRange(location: 0, length: 0) }
        let at = min(max(0, offset), ns.length)
        var r = ns.paragraphRange(for: NSRange(location: min(at, ns.length - 1), length: 0))
        // A cursor just after a line break belongs to the paragraph it ends.
        if at == ns.length, at > 0, ns.character(at: at - 1) != 0x0A { r = ns.paragraphRange(for: NSRange(location: at - 1, length: 0)) }
        while r.length > 0, let u = Unicode.Scalar(ns.character(at: r.location + r.length - 1)), CharacterSet.newlines.contains(u) { r.length -= 1 }
        return r
    }
}

// MARK: - Where the box goes

/// Which corner of the box stays put while it grows. The box opens as a few small options right
/// at the pointer and may grow into a conversation; it grows away from the pointer.
enum PanelAnchor: Equatable {
    case topLeading, topTrailing, bottomLeading, bottomTrailing
    /// The quick bar: centred, growing down.
    case top
    /// A notice with nothing to point at.
    case center
}

/// Places the box. Its window is a fixed, see-through canvas bigger than the box ever gets (clicks
/// pass through the empty part), so the box inside can spring between sizes without the window
/// itself resizing. All points are global AppKit coordinates (bottom-left origin).
enum PanelPlacement {
    /// Between the pointer and the box.
    static let gap: CGFloat = 14
    /// See-through room around the box inside its window, for the shadow.
    static let margin: CGFloat = 30
    static let canvas = CGSize(width: 600, height: 580)

    /// Between what was circled and the box: the outline round it and its glow stay clear.
    static let clear: CGFloat = 24
    /// The least height a conversation is squeezed to so that it fits under or over what was circled.
    static let leastTall: CGFloat = 260
    /// The height of the box while it shows only its options.
    static let small: CGFloat = 46
    /// The least height a conversation needs inside a circle for the box to go there.
    static let leastInside: CGFloat = 180

    private enum Side { case right, left, below, above }

    /// Where the box opens for a circled region: never on its outline.
    ///
    /// Beside the circle when there is room: on the side nearest the pointer, level with the
    /// pointer along that side, with `height` how tall a conversation may grow there (squeezed,
    /// down to `leastTall`, when the room under or over the circle is short). When a big part of
    /// the screen was circled and no side has that room, inside the circle instead, clear of
    /// the line, near the pointer and growing towards the middle. nil for a click, and on a
    /// display too small for either: then the box opens at the pointer, as it always did.
    static func forCircle(pointer p: CGPoint, selection s: CGRect, tall: CGSize, visible v: CGRect)
        -> (anchor: PanelAnchor, corner: CGPoint, height: CGFloat, inside: Bool)? {
        guard s.width >= 2, s.height >= 2 else { return nil }
        // Coordinates are AppKit's: y grows upwards, so "below" is the smaller y.
        let full = min(tall.height, v.height)
        let roomBelow = s.minY - clear - v.minY, roomAbove = v.maxY - (s.maxY + clear)
        // Under or over it the box starts at the pointer; leftwards when the width only fits that way.
        let level = min(max(p.x, s.minX), s.maxX)
        let right = level + tall.width <= v.maxX || level - tall.width < v.minX
        let x = right ? min(max(level, v.minX), max(v.minX, v.maxX - tall.width)) : max(min(level, v.maxX), min(v.maxX, v.minX + tall.width))

        var fits: [(move: CGFloat, side: Side, height: CGFloat)] = []
        if s.maxX + clear + tall.width <= v.maxX { fits.append((abs(s.maxX + clear - p.x), .right, full)) }
        if s.minX - clear - tall.width >= v.minX { fits.append((abs(p.x - (s.minX - clear)), .left, full)) }
        if roomBelow >= leastTall { fits.append((abs(p.y - (s.minY - clear)), .below, min(full, roomBelow))) }
        if roomAbove >= leastTall { fits.append((abs(s.maxY + clear - p.y), .above, min(full, roomAbove))) }
        if let best = fits.min(by: { $0.move < $1.move }) {
            switch best.side {
            case .right, .left:
                // Beside it, its top level with the pointer; upwards when the height only fits that way.
                let leading = best.side == .right
                let at = min(max(p.y, s.minY), s.maxY)
                let down = at - full >= v.minY || at + full > v.maxY
                let y = down ? max(min(at, v.maxY), min(v.maxY, v.minY + full)) : min(max(at, v.minY), max(v.minY, v.maxY - full))
                return (down ? (leading ? .topLeading : .topTrailing) : (leading ? .bottomLeading : .bottomTrailing),
                        CGPoint(x: leading ? s.maxX + clear : s.minX - clear, y: y), full, false)
            case .below:
                return (right ? .topLeading : .topTrailing, CGPoint(x: x, y: s.minY - clear), best.height, false)
            case .above:
                return (right ? .bottomLeading : .bottomTrailing, CGPoint(x: x, y: s.maxY + clear), best.height, false)
            }
        }
        // A big part of the screen was circled: the box goes inside it, clear of the line, near
        // the pointer and growing towards the middle.
        let room = s.insetBy(dx: clear, dy: clear).intersection(v)
        guard !room.isNull, room.width >= tall.width, room.height >= leastInside else { return nil }
        let height = min(full, room.height)
        let rightwards = p.x < s.midX, down = p.y > s.midY
        let ix = rightwards ? min(max(p.x, room.minX), room.maxX - tall.width) : max(min(p.x, room.maxX), room.minX + tall.width)
        let iy = down ? min(max(p.y, room.minY + height), room.maxY) : max(min(p.y, room.maxY - height), room.minY)
        return (down ? (rightwards ? .topLeading : .topTrailing) : (rightwards ? .bottomLeading : .bottomTrailing), CGPoint(x: ix, y: iy), height, true)
    }

    /// Grows away from the middle of what was circled (so it covers as little of it as it can),
    /// down and to the right when there is nothing circled, and always the way that keeps the
    /// box's tall size on the display.
    static func anchor(pointer p: CGPoint, selection: CGRect?, tall: CGSize, visible v: CGRect) -> PanelAnchor {
        var right = selection.map { $0.width < 2 || p.x >= $0.midX } ?? true
        var down = selection.map { $0.height < 2 || p.y <= $0.midY } ?? true
        if right, p.x + gap + tall.width > v.maxX, p.x - gap - tall.width >= v.minX { right = false }
        if !right, p.x - gap - tall.width < v.minX { right = true }
        if down, p.y - gap - tall.height < v.minY, p.y + gap + tall.height <= v.maxY { down = false }
        if !down, p.y + gap + tall.height > v.maxY { down = true }
        return switch (right, down) {
        case (true, true): .topLeading
        case (false, true): .topTrailing
        case (true, false): .bottomLeading
        case (false, false): .bottomTrailing
        }
    }

    /// Where the box's fixed corner goes: a gap from the pointer, moved only as far as needed to
    /// keep the tall size on the display.
    static func corner(pointer p: CGPoint, anchor: PanelAnchor, tall: CGSize, visible v: CGRect) -> CGPoint {
        var x = p.x, y = p.y
        switch anchor {
        case .topLeading, .bottomLeading: x = min(max(p.x + gap, v.minX), max(v.minX, v.maxX - tall.width))
        case .topTrailing, .bottomTrailing: x = max(min(p.x - gap, v.maxX), min(v.maxX, v.minX + tall.width))
        case .top, .center: break
        }
        switch anchor {
        case .topLeading, .topTrailing: y = max(min(p.y - gap, v.maxY), min(v.maxY, v.minY + tall.height))
        case .bottomLeading, .bottomTrailing: y = min(max(p.y + gap, v.minY), max(v.minY, v.maxY - tall.height))
        case .top, .center: break
        }
        return CGPoint(x: x, y: y)
    }

    /// The window frame that puts the box's fixed corner at `corner`.
    static func window(corner c: CGPoint, anchor: PanelAnchor, canvas s: CGSize = canvas, margin m: CGFloat = margin) -> CGRect {
        let origin: CGPoint = switch anchor {
        case .topLeading: CGPoint(x: c.x - m, y: c.y - (s.height - m))
        case .topTrailing: CGPoint(x: c.x - (s.width - m), y: c.y - (s.height - m))
        case .bottomLeading: CGPoint(x: c.x - m, y: c.y - m)
        case .bottomTrailing: CGPoint(x: c.x - (s.width - m), y: c.y - m)
        case .top: CGPoint(x: c.x - s.width / 2, y: c.y - (s.height - m))
        case .center: CGPoint(x: c.x - s.width / 2, y: c.y - s.height / 2)
        }
        return CGRect(origin: origin, size: s)
    }

    /// Where a box of `size` sits on screen for that corner (Debug logs, outside-click checks).
    static func box(corner c: CGPoint, anchor: PanelAnchor, size: CGSize) -> CGRect {
        switch anchor {
        case .topLeading: CGRect(x: c.x, y: c.y - size.height, width: size.width, height: size.height)
        case .topTrailing: CGRect(x: c.x - size.width, y: c.y - size.height, width: size.width, height: size.height)
        case .bottomLeading: CGRect(x: c.x, y: c.y, width: size.width, height: size.height)
        case .bottomTrailing: CGRect(x: c.x - size.width, y: c.y, width: size.width, height: size.height)
        case .top: CGRect(x: c.x - size.width / 2, y: c.y - size.height, width: size.width, height: size.height)
        case .center: CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height)
        }
    }
}

// MARK: - Hold to talk

/// Detects ⌃⌥ held on its own: after `hold` seconds talking starts, and letting go ends it. A key
/// pressed meanwhile means an ordinary ⌃⌥ shortcut (a window manager's ⌃⌥→), so nothing starts,
/// or what was being said is dropped. Fed by the same polled samples as ChordPoller, so it needs
/// no permission.
struct TalkDetector: Equatable {
    static let keys: ChordDetector.Mods = [.control, .option]

    enum State: Equatable {
        case idle
        case armed(since: TimeInterval)
        case talking(since: TimeInterval)
        /// Spoiled by a key or another modifier: wait until ⌃ and ⌥ are both up.
        case blocked
    }

    enum Event: Equatable {
        case start
        /// Let go after talking for this long.
        case stop(TimeInterval)
        /// A key was pressed while talking: drop it.
        case cancel
    }

    /// Shorter than ⌥⌘'s hold: someone about to speak is already waiting. Window-manager
    /// shortcuts press their key well inside it.
    var hold: TimeInterval = 0.25
    private(set) var state: State = .idle
    private var mods: ChordDetector.Mods = []
    private var lastPoll: TimeInterval?

    var wantsFastPolling: Bool { !mods.isDisjoint(with: Self.keys) }
    var talking: Bool {
        if case .talking = state { return true }
        return false
    }

    mutating func update(_ s: ChordPoller.Sample) -> Event? {
        defer { lastPoll = s.now }
        var event: Event?
        let changed = s.mods != mods
        mods = s.mods
        switch state {
        case .idle:
            if s.mods == Self.keys {
                // Timed from the real press when macOS says when that was, never from the future.
                let at = min(s.now, max(s.flagsAt, lastPoll ?? s.flagsAt))
                state = .armed(since: at)
                // A key in the same poll window as the press is an ordinary shortcut.
                if s.keyAt >= min(at, lastPoll ?? at) || s.mouseAt >= min(at, lastPoll ?? at) { state = .blocked }
            } else if changed, s.mods.isSuperset(of: Self.keys) {
                state = .blocked
            }
        case .armed(let since):
            if s.mods != Self.keys {
                state = s.mods.isDisjoint(with: Self.keys) ? .idle : .blocked
            } else if s.keyAt >= since || s.mouseAt >= since {
                state = .blocked
            } else if s.now - since >= hold - 0.0005 {
                state = .talking(since: s.now)
                event = .start
            }
        case .talking(let since):
            if s.keyAt > since {
                state = .blocked
                event = .cancel
            } else if !s.mods.isSuperset(of: Self.keys) {
                state = s.mods.isDisjoint(with: Self.keys) ? .idle : .blocked
                event = .stop(s.now - since)
            } else if s.mods != Self.keys {
                // ⌘ or ⇧ joined in: a different shortcut after all.
                state = .blocked
                event = .cancel
            }
        case .blocked:
            if s.mods.isDisjoint(with: Self.keys) { state = .idle }
        }
        return event
    }
}

/// What was said, on its way to becoming clean text.
enum Dictated {
    /// Held for less than this, nobody said anything on purpose.
    static let minSeconds: TimeInterval = 0.35

    static let fillers: Set<String> = ["um", "uh", "uhh", "umm", "er", "erm", "hmm", "mm", "like", "basically", "actually", "literally", "so", "well", "right", "okay"]
    static let fillerPhrases = ["you know", "i mean", "sort of", "kind of"]

    /// A few plain words need no AI: they are typed as said. Anything longer, or with a filler
    /// word in it, is cleaned first.
    static func needsCleaning(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        let words = lower.split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        if words.count > 8 { return true }
        if words.contains(where: { fillers.contains($0) }) { return true }
        return fillerPhrases.contains { lower.contains($0) }
    }

    static let instruction = """
        This is dictated speech, written down as it was said. Clean it into the text the speaker meant to write: \
        remove filler words (um, uh, like, you know, basically, a leading "so" or "well"), false starts and repeated words; fix grammar, \
        capitals and punctuation. Keep their words, their meaning, their tone and their language. Do not answer it, \
        add to it, shorten it or make it formal. Reply with only the cleaned text.
        """

    /// The model's answer, as it will be typed: no wrapping quotes or code block, and never
    /// something wildly longer than what was said (then the model answered instead of cleaning,
    /// and what was said is typed as it is).
    static func cleaned(_ answer: String, raw: String) -> String {
        let t = DeliveredText.clean(answer)
        let rawWords = ReadText.words(raw), words = ReadText.words(t)
        if t.isEmpty || words > rawWords + max(6, rawWords / 2) { return tidy(raw) }
        return t
    }

    /// What was said, typed without the AI: trimmed, with a capital to start.
    static func tidy(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = t.first else { return "" }
        return first.uppercased() + t.dropFirst()
    }
}

// MARK: - Tables

enum CSV {
    /// Rows as comma-separated values: cells with a comma, a quote or a line break are quoted, and
    /// short rows are padded so every row has the same number of cells.
    static func encode(_ rows: [[String]]) -> String {
        let width = rows.map(\.count).max() ?? 0
        return rows.map { row in
            (row + Array(repeating: "", count: width - row.count)).map(cell).joined(separator: ",")
        }.joined(separator: "\n")
    }

    static func cell(_ raw: String) -> String {
        let s = raw.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard s.contains(",") || s.contains("\"") else { return s }
        return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// The model's CSV answer, cleaned: a code block or a lead-in line is dropped.
    static func fromAnswer(_ answer: String) -> String {
        let t = DeliveredText.clean(answer)
        let lines = t.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // "Here is the CSV:" before the rows.
        if lines.count > 1, let first = lines.first, !first.contains(","), first.hasSuffix(":") { return lines.dropFirst().joined(separator: "\n") }
        return lines.joined(separator: "\n")
    }

    /// The model is asked for tab-separated rows (it puts a tab between cells far more reliably
    /// than it quotes a comma inside one) and Tarn writes the CSV itself. If the answer has no
    /// tabs after all, it is taken as the CSV it claims to be.
    static func fromTabbedAnswer(_ answer: String) -> String {
        let t = DeliveredText.clean(answer)
        var lines = t.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if lines.count > 1, let first = lines.first, !first.contains("\t"), first.hasSuffix(":") { lines.removeFirst() }
        let tabbed = lines.filter { $0.contains("\t") }.count
        guard tabbed > 0, tabbed * 2 >= lines.count else { return fromAnswer(answer) }
        return encode(lines.map { $0.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) } })
    }

    static func rowCount(_ csv: String) -> Int { csv.split(separator: "\n", omittingEmptySubsequences: true).count }
}

// MARK: - The drop shelf

/// What the shelf at the top of the screen can do with what was dropped on it.
enum ShelfAction: String, CaseIterable, Identifiable {
    case tidy, summarize, table

    var id: String { rawValue }

    var label: String {
        switch self {
        case .tidy: "Rename & organize"
        case .summarize: "Summarize"
        case .table: "Extract table"
        }
    }

    var symbol: String {
        switch self {
        case .tidy: "wand.and.sparkles"
        case .summarize: "list.bullet"
        case .table: "tablecells"
        }
    }
}

enum Shelf {
    /// The most files the shelf reads for a summary or a table; a tidy takes what Tidy takes.
    static let maxRead = 40
    /// Each file's share of the model's reading, so a batch fits in one request.
    static func charsPerFile(count: Int, budget: Int = 9000) -> Int {
        max(300, min(2000, budget / max(1, count)))
    }

    /// Where the shelf sits: centred under the top edge of the screen (under the notch, where
    /// there is one), in global AppKit points. `top` is the screen's top edge and `safeTop` how
    /// far the menu bar or notch reaches down from it.
    static func frame(screen: CGRect, safeTop: CGFloat, size: CGSize, gap: CGFloat = 6) -> CGRect {
        CGRect(x: screen.midX - size.width / 2, y: screen.maxY - safeTop - gap - size.height, width: size.width, height: size.height)
    }

    /// The notch at the top of a display, in global AppKit points: the gap between the two
    /// strips macOS leaves free beside it. nil on a display without one.
    static func notch(screen: CGRect, left: CGRect?, right: CGRect?, safeTop: CGFloat) -> CGRect? {
        guard let left, let right, safeTop > 0, right.minX - left.maxX > 40 else { return nil }
        return CGRect(x: left.maxX, y: screen.maxY - safeTop, width: right.minX - left.maxX, height: safeTop)
    }

    /// One window on screen, as CGWindowList describes it (Quartz points, origin top left).
    struct ScreenWindow: Equatable {
        var owner: String
        var pid: Int32
        var layer: Int
        var bounds: CGRect
    }

    /// Parts of macOS itself that always have a window across the top of the screen.
    static let systemOwners: Set<String> = ["Window Server", "Dock", "Finder", "WindowManager", "Wallpaper", "Control Center",
                                            "SystemUIServer", "Notification Center", "Spotlight", "TextInputMenuAgent", "loginwindow"]

    /// True when another app already has a window over the notch (a notch app such as NotchNook or
    /// Alcove keeps one there all the time). Then Tarn leaves the notch alone and its shelf slides
    /// out under the menu bar instead: two apps can't both grow out of the same notch, and this
    /// way neither covers the other. `notch` is in Quartz points.
    static func notchTaken(_ windows: [ScreenWindow], notch: CGRect, ownPid: Int32) -> Bool {
        windows.contains { w in
            guard w.pid != ownPid, w.layer > 0, !systemOwners.contains(w.owner) else { return false }
            let over = w.bounds.intersection(notch)
            return !over.isNull && over.width >= notch.width * 0.5 && over.height >= notch.height * 0.5
        }
    }

    static let summaryInstruction = """
        These are files the person dropped together. Summarize the batch in a few short bullet points: what the files \
        are, and the names, dates and amounts that matter. One bullet per file when there are six or fewer. \
        Use only what is in the text; do not guess.
        """

    static let tableInstruction = """
        These are files the person dropped together. Make one table from them: one row per file (or per line item \
        when a file is a list), with the columns that fit what they are, such as file, date, what it is, and amount. \
        Write it as tab-separated values: one row per line, cells separated by a single tab, the header row first. \
        Use only what is in the text; leave a cell empty rather than guess. Reply with only the rows.
        """

    /// What the model reads: each file's name and the start of its text.
    static func describe(_ files: [(name: String, text: String)]) -> String {
        let share = charsPerFile(count: files.count)
        return files.enumerated().map { i, f in
            let text = f.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return "File \(i + 1): \(f.name)\n\(text.isEmpty ? "(no readable text)" : String(text.prefix(share)))"
        }.joined(separator: "\n\n")
    }

    /// What the shelf holds after a drop. `adding`: files are already waiting there with nothing
    /// done to them yet, so the new ones join them (each file once, in the order they came);
    /// otherwise the drop replaces what was there.
    static func taking(_ dropped: [URL], onto held: [URL], adding: Bool) -> [URL] {
        guard adding else { return dropped }
        var seen = Set(held.map { $0.standardizedFileURL.path })
        return held + dropped.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    /// "3 files", "Invoices", "report.pdf".
    static func title(names: [String], folders: Int) -> String {
        if names.count == 1 { return names[0] }
        if folders == 1, names.isEmpty { return "1 folder" }
        return "\(names.count) file\(names.count == 1 ? "" : "s")"
    }
}
