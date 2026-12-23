import CoreGraphics
import Foundation

// Pure logic behind acting on the screen: circle-to-act, "write here", the quick bar, and letting
// go of ⌥⌘ to cancel. No AppKit here, so every rule is unit-tested in TarnTests.

/// Which job the floating box is doing. Each has its own system prompt and its own one-click row.
enum PanelKind: Equatable {
    /// Something was circled: ask about it, or act on it.
    case ask
    /// A click without a drag: Tarn writes text for the spot that was clicked.
    case write
    /// The global shortcut: no picture, just a box (and the copied text, if any).
    case quick
}

/// One request from the box: a one-click action, or something typed.
enum ActRequest: Equatable {
    case action(TextAction)
    case typed(String)

    var action: TextAction? {
        if case .action(let a) = self { return a }
        return nil
    }

    /// Short words for the bubble in the box ("Reply", or what was typed).
    var label: String {
        switch self {
        case .action(let a): a.label
        case .typed(let t): t
        }
    }

    /// True when the answer is text for another app (typed there or copied, see TextDelivery)
    /// rather than read in the box. `message`: what was circled is a message to the person.
    func producesText(in kind: PanelKind, message: Bool = false) -> Bool {
        switch self {
        case .action(let a): a.producesText
        case .typed(let t): kind == .write || ActIntent.asksForText(t, message: message)
        }
    }
}

/// The one-click options, per box. At most three sit beside the field (the owner's rule: the box
/// stays quiet and the field is the main way in); the rest are behind one small "more" menu.
enum ActMenu {
    /// Under a circled region, after Copy text (which needs no AI). Explain is also Return on an
    /// empty field ("What is this?").
    static let circlePrimary: [TextAction] = [.summarize, .reply]
    static let circleMore: [TextAction] = [.explain, .table, .translate]
    /// At a click without a drag ("I'm writing here").
    static let writePrimary: [TextAction] = [.reply, .fix, .continueWriting]
    static let writeMore: [TextAction] = [.shorter, .formal]
    /// In the quick bar, on the copied text.
    static let quickPrimary: [TextAction] = [.fix, .reply, .summarize]
    static let quickMore: [TextAction] = [.shorter, .translate]
    /// After Tarn wrote something: rewrite it and hand it over again (Copy again is the third).
    static let followPrimary: [TextAction] = [.shorter, .formal]
    static let followMore: [TextAction] = [.longer, .friendly]

    static var circle: [TextAction] { circlePrimary + circleMore }
    static var write: [TextAction] { writePrimary + writeMore }
    static var quick: [TextAction] { quickPrimary + quickMore }
    static var followUps: [TextAction] { followPrimary + followMore }

    /// The label a write-here action shows at the click.
    static func writeLabel(_ a: TextAction) -> String {
        a == .reply ? "Draft a reply" : a.label
    }
}

/// Reads what was typed in the box and decides what Tarn does with it, by plain rules (no AI, so
/// it costs no time and behaves the same every time):
///
/// - a question ("what does this error mean?") is answered in the box;
/// - new text ("reply that I'm late", "friendly", "a polite no") is written and typed into the
///   person's app;
/// - a change to what is there ("translate to Hindi", "make it shorter", "copy the phone number")
///   is shown and copied, never typed over anything;
/// - "copy" and "copy as CSV" are the two no-AI buttons.
///
/// When unsure it says question: answering in the box touches neither the clipboard nor anyone's app.
enum ActIntent {
    enum Route: Equatable {
        /// Answered in the box.
        case question
        /// New text to send: written, then typed into the person's app.
        case write
        /// What was circled, changed or pulled out: shown and copied.
        case produce
        /// "copy": every word that was circled, as it is.
        case copyAll
        /// "copy as csv", "copy the table".
        case copyTable
        /// "copy the phone number": the model finds that part; it is copied.
        case copyPart
    }

    /// What `route` found, and how: the model's instruction depends on both.
    struct Reading: Equatable {
        var route: Route
        /// Only a tone or a kind of writing ("friendly", "a formal reply"), with no verb.
        var bare = false
        /// Only a language ("in Hindi").
        var language = false
        /// What the reply should say, not only how it should sound ("yes, but ask for Friday",
        /// "a polite no", "say yes"; not "friendly").
        var says = false
        /// To a circled message: the words are about the reply to it, a tone or what to say.
        var reply = false
    }

    /// Verbs that start a request for new text to send.
    static let composeVerbs: Set<String> = [
        "write", "type", "draft", "reply", "respond", "compose", "say", "tell", "decline", "accept", "thank", "apologize", "apologise",
        "continue", "finish", "complete", "ask", "let", "congratulate", "wish", "invite", "remind", "refuse", "reject",
    ]
    /// Verbs that start a request to change or pull out what is already there.
    static let changeVerbs: Set<String> = [
        "rewrite", "rephrase", "reword", "paraphrase", "translate", "fix", "correct", "proofread", "polish", "shorten", "expand",
        "lengthen", "simplify", "make", "turn", "convert", "extract", "transcribe", "format", "improve", "tighten", "clean",
    ]
    static var writeVerbs: Set<String> { composeVerbs.union(changeVerbs).union(["copy", "summarise", "summarize", "list"]) }
    /// Polite openings that don't change what is asked ("can you write…" still asks for text).
    static let openings = ["please ", "can you ", "could you ", "would you ", "will you ", "pls ", "now ", "just "]
    /// A request that starts with one of these is a question, and so is one with a question word in it.
    static let questionStarts: Set<String> = [
        "what", "what's", "whats", "why", "how", "how's", "who", "who's", "whose", "whom", "when", "where", "which",
        "is", "isn't", "are", "aren't", "was", "were", "does", "doesn't", "do", "did", "should", "would", "could", "can", "will", "has",
        "have", "am", "explain", "describe", "define", "identify", "check", "review", "analyze", "analyse", "compare", "count",
        "calculate", "solve", "find", "show", "help", "any", "anything", "verify", "tl", "tldr", "eli5",
    ]
    static let questionWords: Set<String> = ["what", "what's", "whats", "why", "how", "who", "whose", "when", "where", "which"]
    /// Things to read rather than send ("a simple explanation", "summary").
    static let readingNouns: Set<String> = [
        "explanation", "summary", "meaning", "definition", "overview", "breakdown", "analysis", "thoughts", "opinion", "feedback",
    ]
    /// A tone or a manner, said without a verb ("friendly", "more formal", "keep it short").
    static let tones: Set<String> = [
        "friendly", "friendlier", "formal", "formally", "informal", "casual", "casually", "polite", "politely", "politer",
        "professional", "professionally", "funny", "funnier", "witty", "sarcastic", "serious", "warm", "warmer", "firm", "firmer",
        "kinder", "nicer", "rude", "blunt", "confident", "humble", "excited", "enthusiastic", "apologetic", "grateful", "shorter",
        "brief", "briefer", "concise", "longer", "detailed", "simpler", "clearer", "chill", "flirty", "romantic", "angry", "calm",
        "cheerful", "neutral", "diplomatic", "assertive", "persuasive", "empathetic", "sweet", "savage", "corporate", "crisp",
        "punchy", "respectful", "tone", "style", "voice", "vibe", "wording", "emoji", "emojis",
    ]
    /// A kind of writing to send ("a polite no", "tweet about this").
    static let writingNouns: Set<String> = [
        "reply", "response", "comeback", "email", "mail", "message", "msg", "dm", "tweet", "post", "comment", "note", "letter",
        "caption", "apology", "intro", "pitch", "bio", "headline", "subject", "poem", "haiku", "joke", "roast", "toast",
    ]
    /// Words that begin a direction rather than a question ("more excited", "as a pirate", "in two lines").
    static let directionStarts: Set<String> = [
        "more", "less", "but", "with", "without", "like", "as", "in", "keep", "sound", "something", "same", "another", "again",
        "very", "slightly", "a", "an", "to", "into",
    ]
    /// To a message, these verbs ask for the reply to it ("say yes", "decline, I'm at capacity",
    /// "ask what the deadline is"). "Write", "draft" and the like ask for one only with one of
    /// `replySignals` ("write a polite no", "draft a reply"): "write a tweet about this" is new text.
    static let replyVerbs: Set<String> = composeVerbs.subtracting(["write", "type", "draft", "compose", "continue", "finish", "complete"])
    static var replySignals: Set<String> { replyStarts.union(["reply", "response", "answer", "back"]) }
    /// Words that only say how a reply should sound or look, or that it is one ("a friendly
    /// reply", "more formal", "write back"). Anything else says what to answer.
    static var mannerWords: Set<String> {
        tones.union(writingNouns).union(directionStarts).union([
            "write", "draft", "compose", "type", "reply", "respond", "back", "this", "that", "it", "to", "her", "him", "them",
            "and", "bit", "little", "too", "so", "really", "extra", "super", "quite", "short", "nice", "kind", "gentle", "gently", "warmly", "kindly",
        ])
    }
    /// The ones among them that begin remarks just as often.
    static let weakStarts: Set<String> = ["a", "an", "to", "into", "in", "as", "like", "with", "but"]
    /// To a message, these begin what the reply should say ("yes, but ask for Friday").
    static let replyStarts: Set<String> = ["yes", "yeah", "yep", "no", "nope", "nah", "sure", "ok", "okay", "sorry", "maybe"]
    static let languages: Set<String> = [
        "english", "hindi", "hinglish", "spanish", "french", "german", "italian", "portuguese", "chinese", "mandarin", "japanese",
        "korean", "arabic", "russian", "bengali", "tamil", "telugu", "marathi", "gujarati", "punjabi", "urdu", "kannada",
        "malayalam", "dutch", "turkish", "polish", "swedish", "greek", "hebrew", "thai", "vietnamese", "indonesian",
    ]
    /// Words that don't narrow "copy" down to a part ("copy all of this text").
    static let copyFillers: Set<String> = [
        "this", "it", "that", "all", "everything", "the", "text", "words", "whole", "thing", "to", "clipboard", "my", "of", "here",
        "selection", "selected", "circled", "part", "as", "is", "exactly", "please", "a",
    ]
    static let tableWords: Set<String> = ["csv", "tsv", "table", "spreadsheet", "sheet", "excel", "rows", "columns"]
    /// The longest request that can be only a tone or a kind of writing (words).
    static let bareLimit = 7

    /// `message`: what was circled is a message to the person, so a bare tone means a reply in it.
    static func read(_ typed: String, message: Bool = false) -> Reading {
        var s = typed.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return Reading(route: .question) }
        var stripped = true
        while stripped {
            stripped = false
            for o in openings where s.hasPrefix(o) {
                s = String(s.dropFirst(o.count)).trimmingCharacters(in: .whitespaces)
                stripped = true
            }
        }
        let words = s.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }).map { $0.replacingOccurrences(of: "’", with: "'") }
        guard let first = words.first else { return Reading(route: .question) }
        let rest = words.dropFirst()

        // Copying needs no thought about tone: all of it, the table, or the part that is named.
        if first == "copy" {
            if !tableWords.isDisjoint(with: rest) { return Reading(route: .copyTable) }
            return Reading(route: rest.allSatisfy(copyFillers.contains) ? .copyAll : .copyPart)
        }
        if words.count <= 2, tableWords.contains(first) || (first == "as" && rest.first.map(tableWords.contains) == true) {
            return Reading(route: .copyTable)
        }
        // "Summarize this" answers in the box like the Summarize button; "summarize this as an
        // email" asks for text to send.
        if first == "summarize" || first == "summarise" || first == "list" {
            let asText = s.contains(" as ") || s.contains(" into ") || s.contains("email") || s.contains("message")
            return Reading(route: !asText ? .question : first == "list" ? .produce : .write)
        }
        // "Tell me…" and "let me…" are questions; "tell him I'm late" is text to send.
        if first == "tell" || first == "let", rest.first == "me" { return Reading(route: .question) }
        // "Can you write a reply?" still asks for text: the verb decides, not the question mark.
        if composeVerbs.contains(first) {
            let replying = message && (replyVerbs.contains(first) || !replySignals.isDisjoint(with: rest))
            return Reading(route: .write, says: replying && !words.allSatisfy(mannerWords.contains), reply: replying)
        }
        if changeVerbs.contains(first) { return Reading(route: .produce) }

        // No verb. Anything shaped like a question is one.
        if s.contains("?") || questionStarts.contains(first) || !questionWords.isDisjoint(with: words) || !readingNouns.isDisjoint(with: words) {
            return Reading(route: .question)
        }
        // Longer than a tone: with a message circled it is what the reply should say ("haan bol
        // de, 4 log, kabir ko nahi bola"); with anything else it is taken for a question.
        guard words.count <= bareLimit else { return message ? Reading(route: .write, bare: true, says: true, reply: true) : Reading(route: .question) }
        // Only a language: a translation.
        let named = words.filter(languages.contains)
        if !named.isEmpty, words.allSatisfy({ languages.contains($0) || ["in", "to", "into", "translation"].contains($0) }) {
            return Reading(route: .produce, language: true)
        }
        // Only a tone or a kind of writing ("friendly", "a formal reply", "more excited"): new
        // text when there is someone to answer or a kind of message is named; otherwise what is
        // there, said that way.
        let tone = !tones.isDisjoint(with: words) || !named.isEmpty
        let writing = !writingNouns.isDisjoint(with: words)
        let leads = directionStarts.contains(first) && words.count >= 2
        // "a", "in", "like" begin remarks as often as directions ("a bug in the code"): alone they
        // count only when a message was circled.
        let weak = weakStarts.contains(first)
        if tone || writing || (leads && (!weak || message)) {
            return Reading(route: message || writing ? .write : .produce, bare: true, says: message && !words.allSatisfy(mannerWords.contains), reply: message)
        }
        if message, replyStarts.contains(first) { return Reading(route: .write, bare: true, says: true, reply: true) }
        return Reading(route: .question)
    }

    /// Words that point at text already there ("fix this", "what does it mean").
    static let pointers: Set<String> = [
        "this", "that", "it", "it's", "these", "those", "them", "above", "copied", "clipboard", "selection", "selected", "pasted",
    ]
    /// Things a request can name with "the" that mean the text already there ("reply to the email").
    static let pointedAt: Set<String> = ["text", "message", "email", "mail", "paragraph", "sentence", "code", "link", "error", "note", "draft"]
    /// "This", "that", "these" and "those" point at the text only when nothing after them names
    /// something else: "fix this", "what does this mean", "is this a yes", "translate this note"
    /// do; "how do I say this deadline is too tight" doesn't (the deadline is somewhere on the
    /// person's screen, which the quick bar can't see, and the clipboard may hold anything). These are the words that may follow
    /// one that still points; any other word is taken for a thing it names. A word missing here
    /// only leaves the copied text unticked, and the person can tick it.
    static let demonstratives: Set<String> = ["this", "that", "these", "those"]
    static let stillPointing: Set<String> = [
        "is", "isn't", "was", "does", "do", "did", "has", "have", "can", "could", "should", "would", "will", "mean", "means", "say",
        "says", "sound", "sounds", "look", "looks", "read", "reads", "seem", "seems", "feel", "feels", "work", "works", "make", "makes",
        "need", "needs", "in", "into", "to", "for", "from", "as", "like", "with", "without", "and", "but", "or", "so", "more", "less",
        "a", "an", "the", "please", "again", "better", "up", "out", "over", "one", "right", "correct", "ok", "okay", "all", "here",
        "there", "now", "too", "very", "really", "properly", "of", "about", "on",
    ]

    /// True when a word of `pointers` in `words` points at the text already there (see `demonstratives`).
    static func pointsAtText(_ words: [String]) -> Bool {
        for (i, w) in words.enumerated() where pointers.contains(w) {
            guard demonstratives.contains(w), i + 1 < words.count else { return true }
            let next = words[i + 1]
            let one = next.hasSuffix("s") ? String(next.dropLast()) : next
            if pointedAt.contains(next) || pointedAt.contains(one) || stillPointing.contains(next) || tones.contains(next) || languages.contains(next) { return true }
        }
        return false
    }

    /// One-word requests that only make sense on text already there.
    static let needText: Set<String> = [
        "summarize", "summarise", "summary", "explain", "reply", "respond", "tldr", "tl", "eli5", "meaning", "shorten", "continue",
    ]

    /// The quick bar opens with whatever was copied last, which may have nothing to do with what
    /// is asked next. True when what was typed is about that text: it points at it ("fix this",
    /// "what does it mean", "reply to the email"), or it is a manner or a bare verb with nothing
    /// of its own to work on ("shorter", "in Hindi", "translate", "rewrite more casually").
    /// False for a request that stands by itself ("what is the capital of France", "write an
    /// email to my landlord about the leak"): the copied text is then left out of it.
    static func refersToText(_ typed: String) -> Bool {
        let r = read(typed)
        let lower = typed.lowercased()
        let words = lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }).map { $0.replacingOccurrences(of: "’", with: "'") }
        guard let first = words.first else { return false }
        if pointsAtText(words) { return true }
        for (a, b) in zip(words, words.dropFirst()) where a == "the" && pointedAt.contains(b) { return true }
        // A reply is always to something.
        if words.contains("reply") || words.contains("respond") || words.contains("response") { return true }
        if r.language || r.route == .copyAll || r.route == .copyTable || r.route == .copyPart { return true }
        // Only a manner ("shorter", "more formal") needs words to apply it to; a kind of writing
        // that is named ("a polite email to my landlord") is something new.
        if r.bare { return writingNouns.isDisjoint(with: words) }
        if words.count <= 2, needText.contains(first) { return true }
        // "Rewrite more casually", "fix the typos": a change with nothing named to change.
        // "Translate good morning to French" brings its own words.
        var rest = lower.trimmingCharacters(in: .whitespacesAndNewlines)
        for o in openings where rest.hasPrefix(o) { rest = String(rest.dropFirst(o.count)) }
        let verb = rest.split(whereSeparator: { !$0.isLetter }).first.map(String.init) ?? first
        return changeVerbs.contains(verb) && words.count <= 4
    }

    static func route(_ typed: String, message: Bool = false) -> Route { read(typed, message: message).route }

    /// True when what was typed asks for text to use somewhere, not for an answer to read.
    static func asksForText(_ typed: String, message: Bool = false) -> Bool {
        switch route(typed, message: message) {
        case .write, .produce, .copyPart: true
        case .question, .copyAll, .copyTable: false
        }
    }

    /// What the model is told for a typed request for text (nil for a question, which goes as it
    /// was typed). `ownText`: the request is about the person's own selected or copied words, not
    /// about something circled.
    static func instruction(_ typed: String, message: Bool = false, ownText: Bool = false, post: Bool = false,
                            channel: Sense.Channel = .unknown, name: String? = nil) -> String? {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let r = read(t, message: message)
        let only = "Reply with only the text itself: no explanation, no quotation marks."
        switch r.route {
        case .question, .copyAll, .copyTable:
            return nil
        case .copyPart:
            return "Find what they name here and give exactly it, character for character as it is written: “\(t)”. Reply with only that text."
        case .produce where r.language:
            return "Translate this as they ask: “\(t)”. Reply with only the translation."
        case .produce where r.bare && ownText, .write where r.bare && ownText:
            // With the text itself at hand the box sends TextAction.rewrite(as:of:) instead.
            return "Rewrite the attached text the way they describe: “\(t)”. Keep everything it says, and the language unless they name another. \(only)"
        case .produce where r.bare:
            // Nothing says this is a message to them, and they gave only a manner: most often
            // it is something to answer.
            return "They said only how the text should be: “\(t)”. Write the reply they would send to what is shown, that way. Only if what is shown is plainly their own unfinished writing, rewrite it that way instead. \(only)"
        case .write where r.reply || (r.bare && post):
            // A tone, or what to say: the reply for that place (TextAction.reply), told how. Words
            // that say what to answer decide it, whatever the message asks for.
            return TextAction.reply(channel: post ? .post : channel, name: name, told: t, decides: r.says)
        case .write where r.bare:
            return "Write what they describe, about what is here: “\(t)”. Ready to send. \(only)"
        case .write, .produce:
            return TextAction.custom(t, producesText: true)
        }
    }
}

/// Reading the text in a circled picture before asking the model. Measured in docs/SCREEN_ASK.md.
enum ReadText {
    /// Fewer words than this is a label or a button, which the model reads fine from pixels;
    /// passing it along adds nothing.
    static let minWords = 5
    /// The most text passed along with one picture. A full window of text is about 2,000 words.
    static let maxChars = 12_000

    static func words(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).filter { $0.contains(where: \.isLetter) || $0.contains(where: \.isNumber) }.count
    }

    /// True when the text read from a picture is worth giving the model along with it.
    static func meaningful(_ text: String) -> Bool { words(text) >= minWords }

    /// The text as the model gets it: trimmed to `maxChars`.
    static func forModel(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count > maxChars ? String(t.prefix(maxChars)) + "\n[…]" : t
    }

    /// A circled picture reaches the model at most `sentSide` pixels on its longer side. Words
    /// survive that when the circle is small. A large one is shrunk until its letters are a few
    /// pixels tall, and the model, unable to read them, makes something up: a 476-word paragraph
    /// circled at 2,940 pixels wide went as 1,024 × 551 and came back as a reply to nothing
    /// (4 December 2026). True when the picture is shrunk to under `legibleScale` of its size.
    static func shrunkPastReading(pixels: CGSize, sentSide: CGFloat = 1024) -> Bool {
        let longer = max(pixels.width, pixels.height)
        return longer > 0 && sentSide / longer < legibleScale
    }
    static let legibleScale: CGFloat = 0.7
    /// From this many words on, the words go along even with a picture that is readable: long
    /// text read from pixels loses lines.
    static let manyWords = 120

    /// True when the words the Mac read in a circled picture should go to the model with it:
    /// the picture can no longer be read, or there is a lot of text. For a small circle the
    /// picture alone was measured to be better (docs/SCREEN_ASK.md, "read the text first?").
    static func goesAlong(_ text: String, shrunk: Bool) -> Bool {
        meaningful(text) && (shrunk || words(text) >= manyWords)
    }

    /// One line of text in a picture and where it sits across it (0 is the left edge, 1 the right).
    struct Row: Equatable, Sendable {
        var text: String
        var minX: CGFloat
        var maxX: CGFloat
    }

    /// A chat as text with its two sides marked. In a chat app the person's own messages sit
    /// against the right edge and the other side's against the left; read as plain lines, that is
    /// lost, and the 9B then answers its own side or repeats the whole exchange. A line clearly
    /// nearer the right edge is "You:", one clearly nearer the left is "Them:", and anything in
    /// between (a date in the middle, a line as wide as the picture) is left unmarked.
    static func sided(_ rows: [Row]) -> String {
        let marked = rows.map { r -> (who: String, text: String) in
            let left = r.minX, right = 1 - r.maxX
            return (left - right > 0.12 ? "You: " : right - left > 0.12 ? "Them: " : "", r.text)
        }
        // Only one side was circled: marks would be noise (and "You:" with nothing under it
        // made the 9B ask the user where their message was).
        guard marked.contains(where: { $0.who == "You: " }) else { return marked.map(\.text).joined(separator: "\n") }
        return marked.map { $0.who + $0.text }.joined(separator: "\n")
    }

    /// Numbers and times a reply states that nobody said. Asked "how many are coming?" or "what
    /// time is the meeting?", the 9B answers "4 log" or "11 AM" from nowhere whatever it is told
    /// beforehand (4 December 2026: three of eleven chats). Every figure in a reply must already
    /// be in what the reply was written from (`source`: the conversation as read, and whatever
    /// the person typed). Returns the figures that are not, in the order they appear.
    static func madeUpNumbers(in reply: String, source: String) -> [String] {
        let figures = { (s: String) in s.matches(of: /\d+(?:[.:,\/-]\d+)*/).map { String($0.output) } }
        let known = Set(figures(source).flatMap { [$0] + $0.split(whereSeparator: { !$0.isNumber }).map(String.init) })
        var made: [String] = []
        for f in figures(reply) where !known.contains(f) && !made.contains(f) {
            // "3-4" when neither 3 nor 4 was said; "1:10" when only 1 and 10 were is still made up.
            made.append(f)
        }
        return made
    }

    /// Phrases of a model talking to the person it works for, or about the screen, instead of
    /// writing their message ("Here's what to send:", "I don't see any post content… please share").
    static let asides = ["here's your", "here’s your", "here is your", "sure, here", "here's what to send", "here’s what to send", "here is the reply", "here's the reply", "here’s the reply", "here is a reply", "you said to", "you asked me",
                         "i can't see", "i can’t see", "i don't see", "i don’t see", "i cannot see", "please share", "please provide", "the screenshot", "the image", "the picture",
                         "these instructions", "as an ai", "reply as ", "so i can reply", "want me to"]

    /// What is wrong with a reply before it is typed, as the correction to give the model, or nil
    /// when nothing is. Checked in this order: it talks to the user or about the screen; it is the
    /// person's typed note sent back as it was; it states figures nobody gave.
    /// `source`: what the reply was written from. `told`: what the person typed about it, if anything.
    static func correction(for reply: String, source: String, told: String?) -> String? {
        let lower = reply.lowercased()
        if asides.contains(where: { lower.contains($0) }) {
            return "That was written to the user, or about the screen. Write only the message the user sends to the other person: their words, nothing around them."
        }
        let plain = { (s: String) in s.lowercased().filter { $0.isLetter || $0.isNumber } }
        if let told, !told.isEmpty, plain(reply) == plain(told) {
            return "That is the user’s note to you, sent back as it is. Write the message that says what the note asks, the way the conversation is written, with every fact in the note kept."
        }
        let made = madeUpNumbers(in: reply, source: source)
        return made.isEmpty ? nil : withoutMadeUp(made)
    }

    /// What the model is told when its reply stated figures nobody gave.
    static func withoutMadeUp(_ figures: [String]) -> String {
        "Your message says \(figures.map { "“\($0)”" }.joined(separator: ", ")), which nobody in the conversation said: it is made up. Write the message again without it. Where it was, say that part will follow. Keep the same language and style, and reply with only the message."
    }

    /// What the attached words of a chat are called, for the model.
    static func chatName(_ sided: String) -> String {
        sided.contains("You: ") ? "The chat so far, read by the Mac (You = the user’s own messages, Them = the other person’s)" : "The other person’s messages, read by the Mac"
    }

    /// A short preview for the "Copied" confirmation: the first few lines, each cut short.
    static func preview(_ text: String, lines: Int = 3, width: Int = 60) -> String {
        let all = text.split(separator: "\n", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
        var shown = all.prefix(lines).map { $0.count > width ? String($0.prefix(width - 1)) + "…" : $0 }
        if all.count > lines { shown.append("…") }
        return shown.joined(separator: "\n")
    }
}

/// The overlay's pointer gesture: a click without a drag means "I'm writing here"; a stroke
/// means "this is what I mean".
enum PointerGesture: Equatable {
    case click(CGPoint)
    case stroke

    /// How far the pointer may wander during a click (points). A trackpad tap moves a point or two.
    static let clickSlop: CGFloat = 4

    /// A press and release whose points all stay within `clickSlop` of where it started is a click.
    static func classify(_ points: [CGPoint]) -> PointerGesture {
        guard let start = points.first else { return .stroke }
        let far = points.contains { hypot($0.x - start.x, $0.y - start.y) >= clickSlop }
        return far ? .stroke : .click(start)
    }
}

/// What closes the overlay when nobody circles anything.
///
/// The overlay opens while ⌥⌘ is held and stays when the keys are let go: holding two keys while
/// circling with the other hand was awkward (until 0.4.1, letting go before moving closed it).
/// Without a selection it closes on Esc, on any ordinary key while nothing is drawn, on ⌥⌘ again,
/// and by itself when nobody has touched the pointer for `untouched` seconds after it opened
/// (it was opened by accident). The 30-second failsafe (OverlayFailsafe) still applies.
struct OverlayExit: Equatable {
    /// How far the pointer may drift and still count as untouched (points).
    static let slop: CGFloat = 6
    /// Opened and never touched for this long: it goes away by itself.
    static let untouched: TimeInterval = 10

    let start: CGPoint
    /// When the overlay opened (same clock as key times).
    let shownAt: TimeInterval
    /// How long it may sit untouched (scripted runs shorten it).
    var untouchedAfter: TimeInterval = OverlayExit.untouched
    /// Moved past `slop`, or pressed: somebody is using it.
    private(set) var engaged = false
    /// A stroke is in progress or a selection was made: key presses no longer cancel.
    private(set) var drawn = false

    init(start: CGPoint, shownAt: TimeInterval) {
        self.start = start
        self.shownAt = shownAt
    }

    mutating func pointer(_ p: CGPoint) {
        if hypot(p.x - start.x, p.y - start.y) > Self.slop { engaged = true }
    }

    /// The mouse went down in the overlay (the start of a circle or a click).
    mutating func pressed() {
        engaged = true
        drawn = true
    }

    /// A stroke ended without a selection: the screen is clean again, so keys cancel once more.
    mutating func strokeDiscarded() { drawn = false }

    /// Nobody has moved the pointer or pressed since it opened, `untouchedAfter` seconds ago.
    /// True: close the overlay.
    func abandoned(at now: TimeInterval) -> Bool {
        !engaged && now - shownAt >= untouchedAfter
    }

    /// ⌥⌘ held again while it is open closes it, unless a circle is being drawn.
    var chordCloses: Bool { !drawn }

    /// A key went down at `t` (any key; Esc is handled before this). True: close the overlay.
    func cancels(keyAt t: TimeInterval) -> Bool {
        t > shownAt && !drawn
    }
}

/// Where "write here" looks for context: the window under the click, or a generous region
/// around the click when no window is found.
enum WriteGeometry {
    struct WindowInfo: Equatable {
        /// Global Quartz coordinates (points, top-left of the main display is the origin).
        var bounds: CGRect
        var pid: Int32
        var layer: Int
    }

    /// The front ordinary window under `point` (Quartz coordinates), skipping Tarn's own windows.
    /// `windows` is front to back, as CGWindowList returns them.
    static func window(at point: CGPoint, in windows: [WindowInfo], ownPid: Int32) -> CGRect? {
        windows.first { $0.pid != ownPid && $0.layer == 0 && $0.bounds.width >= 80 && $0.bounds.height >= 60 && $0.bounds.contains(point) }?.bounds
    }

    /// A region around the click when there is no window to use: wide, and taller above the click
    /// than below, because the message being answered is usually above where you type.
    static func fallback(click p: CGPoint, bounds: CGSize) -> CGRect {
        let r = CGRect(x: p.x - 450, y: p.y - 480, width: 900, height: 640)
        return r.intersection(CGRect(origin: .zero, size: bounds))
    }

    /// Converts a global Quartz rectangle (top-left origin at the main display) to one display's
    /// overlay coordinates (top-left origin at that display). `mainHeight` is the main display's
    /// height; `screenFrame` is the display in AppKit coordinates (bottom-left origin).
    static func quartzToLocal(_ r: CGRect, screenFrame: CGRect, mainHeight: CGFloat) -> CGRect {
        let appKitMinY = mainHeight - r.maxY
        return CGRect(x: r.minX - screenFrame.minX, y: screenFrame.maxY - (appKitMinY + r.height), width: r.width, height: r.height)
    }

    /// The overlay point (top-left origin on one display) in global Quartz coordinates.
    static func localToQuartz(_ p: CGPoint, screenFrame: CGRect, mainHeight: CGFloat) -> CGPoint {
        CGPoint(x: screenFrame.minX + p.x, y: mainHeight - screenFrame.maxY + p.y)
    }

    /// The region to read for a click: the window clipped to the display, or the fallback when
    /// the window is missing or too small to hold anything.
    static func region(click: CGPoint, window: CGRect?, bounds: CGSize) -> CGRect {
        let display = CGRect(origin: .zero, size: bounds)
        if let w = window?.intersection(display), !w.isNull, w.width >= 80, w.height >= 60, w.contains(click) { return w }
        return fallback(click: click, bounds: bounds)
    }
}

/// What "write here" tells the model, around the shared action wording (TextAction).
enum WriteHere {
    /// Text lines within this distance above or below the click count as "near" it (points).
    static let nearBand: CGFloat = 70

    static func instruction(_ request: ActRequest) -> String {
        switch request {
        case .action(.reply):
            "Draft what they should write at the ring: a reply to the message shown in this window (the most recent one above the ring). " + TextAction.reply.instruction()
        case .action(.continueWriting):
            "Their unfinished text is at the ring. " + TextAction.continueWriting.instruction()
        case .action(let a):
            "“This” means the text they wrote at the ring, not the rest of the window. " + a.instruction()
        case .typed(let t):
            TextAction.custom("Write what they should put at the ring. Their request: \(t)", producesText: true)
        }
    }

    /// The text attachment: what is near the click first, then the whole window.
    static func context(near: String, all: String) -> String {
        var parts: [String] = []
        let n = near.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { parts.append("Near the ring (where they are writing):\n\(n)") }
        let a = ReadText.forModel(all)
        if !a.isEmpty { parts.append("The whole window:\n\(a)") }
        return parts.joined(separator: "\n\n")
    }
}

/// The global shortcut that opens the quick bar, stored as modifiers and a key joined by "+"
/// ("option+space"). Settings offers a short list instead of a recorder: each one is checked to
/// be free on a stock Mac, and a recorder would let people pick ⌘Space and break Spotlight.
struct QuickBarShortcut: Equatable, Hashable {
    struct Mods: OptionSet, Hashable {
        let rawValue: Int
        static let command = Mods(rawValue: 1)
        static let shift = Mods(rawValue: 2)
        static let option = Mods(rawValue: 4)
        static let control = Mods(rawValue: 8)
    }

    var mods: Mods
    /// The key's macOS virtual key code (49 is Space).
    var keyCode: UInt32
    var keyName: String

    static let choices = ["option+space", "control+space", "option+command+space", "shift+command+space"]
    static let keys: [String: (code: UInt32, symbol: String)] = [
        "space": (49, "Space"), "return": (36, "Return"), "k": (40, "K"), "j": (38, "J"), "t": (17, "T"),
    ]

    /// nil for anything that isn't at least one modifier and one known key.
    static func parse(_ raw: String) -> QuickBarShortcut? {
        var mods: Mods = []
        var key: String?
        for part in raw.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch part {
            case "command", "cmd": mods.insert(.command)
            case "shift": mods.insert(.shift)
            case "option", "alt", "opt": mods.insert(.option)
            case "control", "ctrl": mods.insert(.control)
            default:
                guard key == nil, keys[part] != nil else { return nil }
                key = part
            }
        }
        guard let key, let k = keys[key], !mods.isEmpty else { return nil }
        return QuickBarShortcut(mods: mods, keyCode: k.code, keyName: k.symbol)
    }

    /// As macOS menus write it: ⌃⌥⇧⌘ order, then the key.
    var display: String {
        var s = ""
        if mods.contains(.control) { s += "⌃" }
        if mods.contains(.option) { s += "⌥" }
        if mods.contains(.shift) { s += "⇧" }
        if mods.contains(.command) { s += "⌘" }
        return s + keyName
    }

    /// Carbon's modifier mask for RegisterEventHotKey (cmdKey, shiftKey, optionKey, controlKey).
    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if mods.contains(.command) { m |= 0x0100 }
        if mods.contains(.shift) { m |= 0x0200 }
        if mods.contains(.option) { m |= 0x0800 }
        if mods.contains(.control) { m |= 0x1000 }
        return m
    }
}
