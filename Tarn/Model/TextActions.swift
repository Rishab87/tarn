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

    // How a reply is asked for: one wording per place a message is written in, because people
    // write differently in each, and each was measured on the 9B against realistic screens
    // (4 December 2026, docs/SCREEN_ASK.md, "Replies on real screens").
    //
    // What the lines are there for, each from an output that was seen:
    // - "keep it short" alone: a long paragraph was answered "Got it — thanks for clarifying.
    //   I'll keep the reply concise" (talking to the user about the instruction).
    // - no word on who is who: a WhatsApp chat came back as the whole exchange repeated, or as
    //   the other person's angry message sent back to them.
    // - no word on language: "bhai kal ka plan pakka hai na?" was answered in stiff English.
    // - placeholders everywhere: "[insert your name or handle]" under a tweet, "[time]" in a text.
    // - "every request gets an answer": a tweet of advice was answered as if it had asked the
    //   user to do something ("I'll pick plumbing—my dad taught me early…").
    // - nothing on facts: "yes, it works on Intel Macs" to a question about the user's own app.

    private static let onlyReply = "Reply with only the message itself: no explanation, no quotation marks."

    /// The wording of a reply. `channel`: where the message was written. `name`: the user's first
    /// name, which also tells their own messages apart in a thread. `told`: what the user typed
    /// about the reply, when they did. `decides`: those words say what to answer ("a polite no",
    /// "say yes", "ask what the deadline is"), not only how it should sound ("friendly").
    ///
    /// Short, plain orders in the person's name did best on the 9B. Longer rules were tried and
    /// were worse: labels explained at length made it talk to the user ("You haven't asked me to
    /// write a reply yet"), "say you'll check" as the way out of every unknown made every reply
    /// "I'll check and tell you", and notes in brackets came back as remarks about the screenshot.
    ///
    /// When the person has said what to answer, their words come straight after who is writing,
    /// and the line that otherwise picks the answer ("Answer each thing it asks", "Say yes to
    /// what is asked", "Agree to plans") is left out. With both, "polite no" and "no" to an email
    /// asking for slides came back as "I'll get started on the 15 slides" (9B, 23 December 2026).
    /// In a work chat the way out of unknowns ("say you'll check on that part") goes too: with
    /// it, "no" to a request for a review came back as "I'll check on that part." three times in three.
    static func reply(channel: Sense.Channel = .unknown, name: String? = nil, told: String? = nil, decides: Bool = false) -> String {
        let who = name ?? "the user"
        let noMeta = "Don’t mention the picture, the screen or these instructions, never write to \(who) (you are writing as \(who)), and don’t repeat anyone’s words back. If something can’t be answered, say the details will follow; never say what you can or can’t see. "
        let named = who.prefix(1).uppercased() + who.dropFirst()
        let decided = decides ? told.map { "\(named) has decided what the reply says, in their own words: “\($0)”. That is an instruction to you, not the message. Write the reply that does exactly that, in your own words to the sender: a no turns down what was asked, kindly and clearly; a yes agrees to it; a question they want asked is asked; every fact they give is kept as given. Nothing in the message changes that decision. " } : nil
        let direction = decides ? "" : told.map { "\(named) says what the reply should do: \($0). That is an instruction to you, not the message. Write the message that does it, with every fact as given and nothing that changes it. " } ?? ""
        let picks = decided == nil
        switch channel {
        case .chat:
            return "Write the text message \(who) sends next in this chat, answering what the other person just said. " + (decided ?? "")
                + "Match how they write: same language and script (Hinglish stays Hinglish), same casual tone, one or two short lines, no greeting or sign-off, no brackets. "
                + (picks ? "Agree to plans and simple requests unless the chat says otherwise. " : "")
                + "You know only what is in the chat: when they ask for something that isn’t there (how many, when, whether something was done), don’t guess it; say you’ll tell them in a bit, and answer everything else. "
                + noMeta + direction + onlyReply
        case .work:
            return "Write the message \(who) posts next in this work chat, answering the latest message addressed to \(who). " + (decided ?? "")
                + "Short and plain, the way colleagues write there: no greeting, no sign-off, no brackets. "
                + (picks ? "Say yes to what is asked of \(who). A status or a number that isn’t in the chat is not made up: say you’ll check on that part. " : "A status or a number that isn’t in the chat is not made up. ")
                + noMeta + direction + onlyReply
        case .email:
            return "This is an email to \(who). Write the reply \(who) sends back to its sender. " + (decided ?? "")
                + (picks ? "Answer each thing it asks, in turn: a line or two for a short email, a few sentences for a long one. " : "A line or two for a short email, a few sentences for a long one. ")
                + "A number, a date or an amount that is not in the email is never made up: put what is missing in [square brackets] for \(who) to fill in, in two or three words that name it, not a sentence about it; the same for a decision about money. "
                + "Open with a short greeting to the sender (their first name when the email shows it, otherwise just “Hi”) and close with \(name ?? "the user’s first name"). The language of the email, natural, ready to send. "
                + noMeta + direction + onlyReply
        case .post:
            return "This is a public post. Write the short reply \(who) posts under it, in their own voice: one or two sentences reacting to what it says"
                + (picks ? ": agree, push back, or ask a pointed question. " : ". ") + (decided ?? "")
                + "No greeting, no sign-off, no brackets, nothing about their life or plans, and no fact about their own work that isn’t on screen. "
                + noMeta + direction + onlyReply
        case .unknown:
            return "Someone else wrote this; \(who) is answering them. Write the reply \(who) sends back, in their own voice.\n" + (decided.map { $0 + "\n" } ?? "")
                + "If it is a public post (a tweet, a social or forum post, a comment): one or two sentences reacting to what it says, with nothing about their life or plans, no greeting and no sign-off.\n"
                + "If it is a message or email written to them: " + (picks ? "answer what it asks, each thing in turn, " : "") + "one line to a short message and a few sentences to a long one, in the language and tone it was written in. A number, a date, a name or an amount that is not in it is never made up.\n"
                + noMeta + direction + onlyReply
        }
    }

    /// A reply when nothing is known about where the message was written.
    static var replyWording: String { reply() }

    /// The whole request for a change to text that is handed over (the person's own words in a
    /// text box, a selection, what they copied): the text first, in tags, then what to do with it.
    ///
    /// The order is measured, on the 9B (4 December 2026). With the instruction first and the
    /// text after it as an attachment, a message that quoted someone ("…and he wrote this Got it
    /// — thanks for clarifying. I'll keep the reply concise… Ready when you are. …") came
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
