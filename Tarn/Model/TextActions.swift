import Foundation

/// The one-click things Tarn can do with a piece of text or a picture, wherever it is asked: the
/// bar under a circled part of the screen, "write here", the quick bar and the Services menu all
/// use this one list, so an action is worded and behaves the same everywhere.
enum TextAction: String, CaseIterable, Identifiable {
    case explain, summarize, translate, reply, table, fix, shorter, longer, formal, friendly, continueWriting

    var id: String { rawValue }

    var label: String {
        switch self {
        case .explain: "Explain"
        case .summarize: "Summarize"
        case .translate: "Translate"
        case .reply: "Reply"
        case .table: "Table"
        case .fix: "Fix"
        case .shorter: "Shorter"
        case .longer: "Longer"
        case .formal: "More formal"
        case .friendly: "Friendlier"
        case .continueWriting: "Continue"
        }
    }

    /// SF Symbol name.
    var symbol: String {
        switch self {
        case .explain: "lightbulb"
        case .summarize: "list.bullet"
        case .translate: "character.bubble"
        case .reply: "arrowshape.turn.up.left"
        case .table: "tablecells"
        case .fix: "checkmark.circle"
        case .shorter: "arrow.down.right.and.arrow.up.left"
        case .longer: "arrow.up.left.and.arrow.down.right"
        case .formal: "briefcase"
        case .friendly: "face.smiling"
        case .continueWriting: "text.append"
        }
    }

    /// True when the result is text for the person to put somewhere (it goes to the clipboard,
    /// see TextDelivery); false when it is an answer to read in Tarn's own box.
    var producesText: Bool {
        switch self {
        case .explain, .summarize: false
        default: true
        }
    }

    /// What the model is told. `language` is the language to translate into (the Mac's own), and
    /// `otherwise` is where text goes that is already in that language.
    func instruction(language: String = TextAction.macLanguage, otherwise: String? = nil) -> String {
        let otherwise = otherwise ?? TextAction.secondLanguage(after: language)
        return switch self {
        case .explain:
            "Explain what this is and what it means, to someone seeing it for the first time. Two to five sentences: enough to understand it and no more. Be concrete, and say only what is there."
        case .summarize:
            "Summarize this. Match the length to what is there: one or two sentences for something short, three to six short bullet points for something long. Start with the main point. Keep names, numbers and dates exact, and add nothing that isn’t there."
        case .translate:
            "Translate this into \(language). If it is already in \(language), translate it into \(otherwise) instead. Translate all of it and nothing else. Reply with only the translation."
        case .reply:
            TextAction.replyWording
        case .table:
            "Extract the table as tab-separated values: one row per line, cells separated by a single tab, the header row first. Reply with only the rows."
        case .fix:
            "Correct the spelling, grammar and punctuation of all of it. Keep the wording, the tone, the language and the length. Reply with only the corrected text."
        case .shorter:
"Rewrite it to be shorter and clearer: about half the length, saying everything the writer says, start to end, in fewer words. Keep the tone and the language. Reply with only the rewritten text."
        case .longer:
            "Rewrite it with a little more detail: up to half again as long, with nothing made up. Keep the meaning, the tone and the language. Reply with only the rewritten text."
        case .formal:
            "Rewrite all of it in a more formal, professional tone. Keep every point it makes, the language, and about the same length. Reply with only the rewritten text."
        case .friendly:
            "Rewrite all of it in a warmer, friendlier tone. Keep every point it makes, the language, and about the same length. Reply with only the rewritten text."
        case .continueWriting:
            "Continue this text in the same voice and language. Write only the continuation: two or three sentences, starting where it stops."
        }
    }

    // How a reply is asked for. Three wordings, each measured on the 9B (4 December 2026,
    // docs/SCREEN_ASK.md): one for a message written to the person, one for a public post, and
    // one that says both, for when Tarn can't tell which it is.
    //
    // What each line is there for: told only "write a reply… keep it short", the 9B answered a
    // long paragraph with "Got it — thanks for clarifying. I’ll keep the reply concise" (it was
    // talking to the user about the instruction). Told "every request gets an answer" and "put a
    // [placeholder] for what only the user knows", it answered a tweet of advice as if the tweet
    // had asked the user to do something: "I’ll pick plumbing—my dad taught me early… [insert
    // your name or handle]". A public post is written to everyone, so its reply is a remark on
    // the idea, with nothing about the user and no placeholders.

    private static let onlyReply = "Reply with only the reply itself: no explanation, no quotation marks."

    /// Who writes to whom. Without the last clause the 9B, replying to a long update that ended
    /// "try it and tell me when you're happy", sent that request back to its author.
    private static let role = "Someone else wrote this; the user is answering them. Write the reply the user sends back, in the user’s voice, to that person: never to the user, never about these instructions, and never handing their own words or requests back to them. "

    /// A reply to a message or an email written to the person.
    static let replyToMessage = role
        + "Answer what it says, each thing it asks in turn. One line to a short message, a few sentences to a long one. "
        + "You don’t know the user’s facts: a number, a date, a name or an amount that is not in the message is never made up. Write a short [placeholder] in its place, like [headcount]. The same for a decision about money. "
        + "The language of the message, first person, natural, ready to send. " + onlyReply

    /// A reply under a public post (a tweet, a forum or social post, a comment).
    static let replyToPost = "This is a public post, written to everyone, not to the user. Write the short reply the user posts under it: one or two sentences about its idea: what is right about it, what it misses, or a pointed question. "
        + "Nothing about the user: not what they will do, not their life or plans, no promises. No greeting, no sign-off, no [placeholders]. "
        + "The language of the post, casual, ready to post. " + onlyReply

    /// A reply when Tarn can't tell which of the two it is: the model is told both.
    static let replyWording = role + "\n"
        + "If it is a public post (a tweet, a social or forum post, a comment), it is written to everyone: write one or two sentences about its idea (what is right about it, what it misses, or a pointed question), with nothing about the user, no greeting, no sign-off and no [placeholders].\n"
        + "If it is a message or email written to the user: answer what it asks, each thing in turn, one line to a short message and a few sentences to a long one. A number, a date, a name or an amount that is not in the message is never made up: write a short [placeholder] in its place, like [headcount]; the same for a decision about money.\n"
        + "Make nothing up about the user. The language of the message, natural, ready to send. " + onlyReply

    /// The reply wording for what was circled: a public post, a message to the person, or unknown.
    static func reply(post: Bool, message: Bool) -> String {
        post ? replyToPost : message ? replyToMessage : replyWording
    }

    /// The whole request for a change to text that is handed over (the person's own words in a
    /// text box, a selection, what they copied): the text first, in tags, then what to do with it.
    ///
    /// The order is measured, on the 9B (4 December 2026). With the instruction first and the
    /// text after it as an attachment, a message that quoted someone ("…and he wrote this Got it
    /// — thanks for clarifying. I'll keep the reply concise… Ready when you are. wtf…") came
    /// back as that quotation alone, the person's own words gone: 12 times out of 12 for
    /// Friendlier and Shorter. With the text first and these words after it, everything the
    /// person said was kept 24 times out of 24, and an ordinary message was fixed, shortened and
    /// re-toned correctly every time. More warnings in front made it worse, not better.
    static func rewrite(_ action: TextAction, of text: String, language: String = TextAction.macLanguage, otherwise: String? = nil) -> String {
        let otherwise = otherwise ?? TextAction.secondLanguage(after: language)
        let ask: String
        switch action {
        case .fix:
            ask = "Correct the spelling, grammar and punctuation of the user’s message, writing shortened words out in full. Keep its wording, its tone and its language. Don’t reply to the message. Give only the corrected message."
        case .translate:
            ask = "Translate the user’s message into \(language) (into \(otherwise) if it is already in \(language)). Translate all of it and nothing else. Don’t reply to the message. Give only the translation."
        case .shorter:
            ask = "Rewrite the user’s message to be shorter and clearer, about half as long: fewer words for each thing said, and a long quotation cut to its first words. \(keepAll)"
        case .longer:
            ask = "Rewrite the user’s message with a little more detail, up to half again as long, making nothing up. \(keepAll)"
        case .formal:
            ask = "Rewrite the user’s message in a more formal, professional tone, at about the same length. \(keepAll)"
        case .friendly:
            ask = "Rewrite the user’s message in a warmer, friendlier tone, with kind words in place of harsh ones, at about the same length. \(keepAll)"
        default:
            ask = action.instruction()
        }
        return handed(text) + ask
    }

    /// The same, for a change described in the person's own words ("more excited", "like a pirate").
    static func rewrite(as described: String, of text: String) -> String {
        handed(text) + "Rewrite the user’s message the way they describe: “\(described)”. \(keepAll)"
    }

    static let keepAll = "Say everything the user says, in the order they say it. Words they quote from someone else stay a quotation, in quotation marks. Don’t reply to the message. Give only the new message."

    static func handed(_ text: String) -> String {
        "The user wrote this message and wants it changed before sending it:\n\n<message>\n\(text)\n</message>\n\n"
    }

    /// A free instruction typed by the person ("tell Tarn what to do"). When the result is meant to
    /// be pasted somewhere, the model must not wrap it in commentary.
    static func custom(_ request: String, producesText: Bool) -> String {
        producesText ? "\(request)\n\nReply with only the text to use, with no explanation around it." : request
    }

    /// The Mac's languages by their English names ("English", "Hindi"), in the person's order.
    static var macLanguages: [String] {
        var names: [String] = []
        for id in Locale.preferredLanguages {
            let code = Locale(identifier: id).language.languageCode?.identifier ?? "en"
            let name = Locale(identifier: "en").localizedString(forLanguageCode: code) ?? "English"
            if !names.contains(name) { names.append(name) }
        }
        return names.isEmpty ? ["English"] : names
    }

    /// The Mac's first language, for the translate instruction.
    static var macLanguage: String { macLanguages[0] }

    /// Where a translation goes when the text is already in `language`: the person's next
    /// language if the Mac lists one, else English, else Spanish (an English-only Mac has to
    /// translate into something, or "Translate" on English text would do nothing).
    static func secondLanguage(after language: String, among languages: [String] = macLanguages) -> String {
        if let next = languages.first(where: { $0 != language }) { return next }
        return language == "English" ? "Spanish" : "English"
    }
}
