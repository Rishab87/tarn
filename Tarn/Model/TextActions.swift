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

    /// How a reply is asked for. The 9B, told only "write a reply… keep it short", answered a long
    /// paragraph with "Got it — thanks for clarifying. I’ll keep the reply concise, natural, and
    /// in your voice" (4 December 2026): it was talking to the user about the instruction. So
    /// the wording says who writes to whom, that the reply answers what the message says, and
    /// that its length follows the message.
    static let replyWording = "Write the reply the user sends back to whoever wrote this. You write as the user, to that person: never to the user, and never about these instructions. "
        + "Answer what it actually says: every question or request in it gets an answer, in the user’s own words. "
        + "As long as a person would write back: one line to a short message, a few sentences to a long one that makes several points. "
        + "The language of the message, first person, natural, ready to send. Where the answer depends on something only the user knows, put a short [placeholder]. "
        + "Reply with only the reply itself: no explanation, no quotation marks."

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
