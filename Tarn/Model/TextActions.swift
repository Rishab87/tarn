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
            "Explain what this is and what it means. Be brief and concrete."
        case .summarize:
            "Summarize this in a few short bullet points. Keep names, numbers and dates exact."
        case .translate:
            "Translate this into \(language). If it is already in \(language), translate it into \(otherwise) instead. Reply with only the translation."
        case .reply:
            "Write a reply to this message, in the language it is written in, in the first person, ready to send. Keep it short and natural. Reply with only the reply itself: no explanation, no quotation marks."
        case .table:
            "Extract the table as tab-separated values: one row per line, cells separated by a single tab, the header row first. Reply with only the rows."
        case .fix:
            "Correct the spelling, grammar and punctuation. Keep the wording, the tone and the language. Reply with only the corrected text."
        case .shorter:
            "Rewrite this to be shorter and clearer. Keep the meaning, the tone and the language. Reply with only the rewritten text."
        case .longer:
            "Rewrite this with a little more detail. Keep the meaning, the tone and the language. Reply with only the rewritten text."
        case .formal:
            "Rewrite this in a more formal, professional tone. Keep the meaning and the language. Reply with only the rewritten text."
        case .friendly:
            "Rewrite this in a warmer, friendlier tone. Keep the meaning and the language. Reply with only the rewritten text."
        case .continueWriting:
            "Continue this text in the same voice and language. Write only the continuation: two or three sentences, starting where it stops."
        }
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
