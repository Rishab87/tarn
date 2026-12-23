import AppKit
import Foundation
import Testing
@testable import Tarn

@Suite("The shade round what was circled")
struct SelectionMarkTests {
    /// The circled part, given in screen coordinates (y upwards, the main display's corner as the
    /// origin), lands in the right place in the shade's own window on any display.
    @Test func theBrightPartIsWhereTheCircleWas() {
        let main = CGRect(x: 0, y: 0, width: 1470, height: 956)
        #expect(SelectionMark.hole(CGRect(x: 300, y: 456, width: 500, height: 200), in: main) == CGRect(x: 300, y: 300, width: 500, height: 200))
        // A second display to the left and higher up.
        let left = CGRect(x: -1920, y: 200, width: 1920, height: 1080)
        #expect(SelectionMark.hole(CGRect(x: -1820, y: 1080, width: 400, height: 100), in: left) == CGRect(x: 100, y: 100, width: 400, height: 100))
    }

    /// The box is above the shade, and the shade above the Dock and the menu bar, so the whole
    /// display dims evenly and the box never does.
    @MainActor @Test func theBoxSitsAboveTheShade() {
        #expect(AskPanel.front.rawValue > SelectionMark.level.rawValue)
        #expect(SelectionMark.level.rawValue > NSWindow.Level.mainMenu.rawValue)
        #expect(SelectionMark.level.rawValue < NSWindow.Level.popUpMenu.rawValue)
        #expect(SelectionMark.dim > 0.2 && SelectionMark.dim < 0.5)
    }
}

@Suite("A public post is not a message to the person")
struct PublicPostTests {
    static let tweet = """
    Nikita Bier @nikitabier Follow
    If you want to get rich on X, it isn't going to be through creator revenue or meme coins.
    Instead, think about one subject matter that you know more about than anyone else in the world.
    Post one unexpected insight you picked from your experience in that area. Do this every day for 6 months.
    9:05 AM · Sep 4, 2025 · 5.5M Views
    """
    static let email = "Hi Rishab,\nCould we move Thursday's design review to Friday at 11:15 AM? Please bring the Q3 mockups.\nThanks,\nPriya"

    @Test func aTweetAForumPostAndAThreadAreToldByWhatTheyCarry() {
        #expect(Sense.isPublicPost(text: Self.tweet, title: nil))
        #expect(Sense.isPublicPost(text: "r/macapps · Posted by u/quietkernel · 3h\nIs there any local AI app for Mac?\n42 comments  Share  Save", title: nil))
        #expect(Sense.isPublicPost(text: "Show HN: a tarn on your desk\n128 points by someone 3 hours ago | 57 comments", title: nil))
        // An email, a chat and plain prose are not.
        #expect(!Sense.isPublicPost(text: Self.email, title: "Inbox"))
        #expect(!Sense.isPublicPost(text: "Arjun 2:14 PM\nhey are we still on for lunch tomorrow at 1?", title: nil))
        #expect(!Sense.isPublicPost(text: "Write to me at priya@lumenworks.io and follow the steps below.", title: nil))
    }

    @Test func orByTheWindowTheyAreIn() {
        #expect(Sense.isPublicPost(text: "anything at all here", title: "Nikita Bier on X: \"If you want to get rich on X\" / X"))
        #expect(Sense.isPublicPost(text: "anything at all here", title: "Ask HN: who is hiring? | Hacker News"))
        // The private side of the same places is a message.
        #expect(!Sense.isPublicPost(text: "anything at all here", title: "Messages / X"))
    }

    /// A post is something to answer (so a typed tone means a reply), but its reply is worded
    /// as a remark on the idea, with nothing made up about the person.
    @Test func itsReplyIsARemarkOnTheIdea() {
        let s = Sense.circle(text: Self.tweet, language: "en", confidence: 0.99, macLanguages: ["en"], tableRows: 0, tableColumns: 0, app: "com.google.Chrome", title: nil)
        #expect(s.post && s.message)
        let mail = Sense.circle(text: Self.email, language: "en", confidence: 0.99, macLanguages: ["en"], tableRows: 0, tableColumns: 0, app: "com.apple.mail", title: "Inbox")
        #expect(mail.message && !mail.post)
        #expect(s.channel == .post && mail.channel == .email)
        let post = TextAction.reply(channel: .post)
        #expect(post.contains("public post") && post.contains("one or two sentences") && post.contains("nothing about their life or plans"))
        // A tone typed under a post asks for that remark in that tone.
        let typed = ActIntent.instruction("funny", message: true, post: true) ?? ""
        #expect(typed.contains("public post") && typed.contains("says what the reply should do: funny") && typed.contains("an instruction to you, not the message"))
    }
}

@Suite("A reply is worded for where the message was written")
struct ReplyChannelTests {
    @Test func theChannelComesFromTheAppTheTitleOrTheText() {
        #expect(Sense.channel(text: "kal milte hai", app: "net.whatsapp.WhatsApp", title: nil) == .chat)
        #expect(Sense.channel(text: "x", app: "com.apple.MobileSMS", title: nil) == .chat)
        #expect(Sense.channel(text: "x", app: "com.tinyspeck.slackmacgap", title: nil) == .work)
        #expect(Sense.channel(text: "x", app: "com.apple.mail", title: nil) == .email)
        // In a browser the window's title says.
        #expect(Sense.channel(text: "x", app: "com.google.Chrome", title: "Re: Catch-up on the pilot - Gmail") == .email)
        #expect(Sense.channel(text: "x", app: "com.google.Chrome", title: "WhatsApp") == .chat)
        #expect(Sense.channel(text: "x", app: "com.google.Chrome", title: "Messaging | LinkedIn") == .work)
        // Or the text reads like a letter.
        #expect(Sense.channel(text: "From: Priya\nTo: Rishab\nSubject: Friday", app: nil, title: nil) == .email)
        #expect(Sense.channel(text: "hello", app: nil, title: nil) == .unknown)
    }

    /// Each wording carries the lines that fixed an output seen on the 9B.
    @Test func eachChannelHasItsOwnWording() {
        let chat = TextAction.reply(channel: .chat, name: "Rishab")
        #expect(chat.hasPrefix("Write the text message Rishab sends next in this chat") && chat.contains("Hinglish stays Hinglish") && chat.contains("no brackets"))
        #expect(chat.contains("don’t guess it") && chat.contains("Agree to plans"))
        let work = TextAction.reply(channel: .work, name: "Rishab")
        #expect(work.contains("work chat") && work.contains("no greeting") && work.contains("Say yes to what is asked of Rishab") && work.contains("no brackets"))
        let email = TextAction.reply(channel: .email, name: "Rishab")
        #expect(email.contains("Answer each thing it asks") && email.contains("is never made up") && email.contains("close with Rishab") && email.contains("[square brackets] for Rishab to fill in"))
        #expect(TextAction.reply(channel: .email).contains("close with the user’s first name"))
        for c in [Sense.Channel.chat, .work, .email, .post, .unknown] {
            let w = TextAction.reply(channel: c)
            // No example to leak ("[headcount] is what Henrik needs"), no "keep it short", and
            // the rules against talking about the screen or to the user.
            #expect(!w.contains("headcount") && !w.lowercased().contains("keep it short"), "\(c)")
            #expect(w.contains("never write to the user") && w.contains("never say what you can or can’t see") && w.contains("don’t repeat anyone’s words back"), "\(c)")
        }
        #expect(TextAction.replyWording == TextAction.reply())
        // What the person typed is an instruction about the reply, not the reply.
        let told = TextAction.reply(channel: .chat, name: "Rishab", told: "haan bol de, 4 log, kabir ko nahi bola")
        #expect(told.contains("Rishab says what the reply should do: haan bol de, 4 log, kabir ko nahi bola.") && told.contains("an instruction to you, not the message") && told.contains("every fact as given"))
        #expect(ActIntent.instruction("friendly", message: true, channel: .chat, name: "Rishab") == TextAction.reply(channel: .chat, name: "Rishab", told: "friendly"))
    }

    /// A reply may not state a number or a time that nobody gave.
    @Test func figuresNobodySaidAreCaught() {
        let chat = "Them: bhai kal ka plan pakka hai na? 6:02 PM\nThem: 7 baje CP, Social pe 6:02 PM\nThem: tu bata kitne log aa rhe, table book karni hai 6:11 PM"
        #expect(ReadText.madeUpNumbers(in: "4 hain, haan Kabir ko bol diya.", source: chat) == ["4"])
        #expect(ReadText.madeUpNumbers(in: "3-4 log aa rahe hain", source: chat) == ["3-4"])
        // What was said may be said back, and so may a figure the person typed themselves.
        #expect(ReadText.madeUpNumbers(in: "haan pakka, 7 baje milte hain", source: chat).isEmpty)
        #expect(ReadText.madeUpNumbers(in: "4 log aa rahe", source: chat + "\nRishab says what the reply should do: haan bol de, 4 log").isEmpty)
        #expect(ReadText.madeUpNumbers(in: "Friday at 11:15 works, I'll bring v7.", source: "Could we move it to Friday at 11:15 AM? Bring the Q3 mockups (v7).").isEmpty)
        #expect(ReadText.madeUpNumbers(in: "The meeting is at 11 AM and I'll be there by 5:30.", source: "कल मीटिंग कितने बजे है? 5:20 PM") == ["11", "5:30"])
        #expect(ReadText.madeUpNumbers(in: "no numbers here", source: "").isEmpty)
        #expect(ReadText.withoutMadeUp(["4", "11 AM"]).contains("“4”, “11 AM”"))
    }

    /// A reply that talks to the user, or is their own note sent back, is caught too.
    @Test func aRemarkToTheUserIsNotAReply() {
        let chat = "Them: tu bata kitne log aa rhe 6:11 PM"
        let aside = "Yes, you said to tell them it’s four people. Here’s what to send:\n\n4 log aa rahe hain."
        #expect(ReadText.correction(for: aside, source: chat + " 4", told: nil)?.contains("written to the user") == true)
        #expect(ReadText.correction(for: "I don’t see any post content to respond to. Please share what the post says.", source: "", told: nil) != nil)
        // The typed note sent back as it was.
        #expect(ReadText.correction(for: "haan bol de, 4 log, kabir ko nahi bola.", source: chat, told: "haan bol de, 4 log, kabir ko nahi bola")?.contains("note to you") == true)
        // A proper message with a figure nobody gave, and one with nothing wrong.
        #expect(ReadText.correction(for: "5 log aa rahe", source: chat, told: nil)?.contains("“5”") == true)
        #expect(ReadText.correction(for: "thodi der me batata hu", source: chat, told: nil) == nil)
        #expect(ReadText.correction(for: "4 log aa rahe, kabir ko nahi bola", source: chat + "\nsays what the reply should do: haan bol de, 4 log, kabir ko nahi bola", told: "haan bol de, 4 log, kabir ko nahi bola") == nil)
    }

    /// A machine's message gets no reply.
    @Test func automatedMessagesAreTold() {
        #expect(Sense.isAutomated("OTP is 482913 for txn of INR 2,499.00 at AMAZON. Valid for 10 mins. Do not share with anyone. - HDFC Bank"))
        #expect(Sense.isAutomated("The Pragmatic Engineer <no-reply@newsletter.example>\nThis week: how Stripe migrated 300 services. Unsubscribe any time."))
        #expect(Sense.isAutomated("Rs 1,200.00 debited from A/c XX4821 on 04-12 via UPI"))
        #expect(!Sense.isAutomated("bhai kal ka plan pakka hai na? 7 baje CP"))
        #expect(!Sense.isAutomated("Could you send over the deck and your current numbers? Are you free Thursday at 4pm?"))
    }

    /// In a chat the person's own messages sit against the right edge.
    @Test func aChatIsReadWithItsSides() {
        let rows = [ReadText.Row(text: "TODAY", minX: 0.46, maxX: 0.54),
                    ReadText.Row(text: "bhai kal ka plan pakka hai na? 6:02 PM", minX: 0.06, maxX: 0.38),
                    ReadText.Row(text: "haan pakka, bas thoda late ho sakta hu 6:10 PM", minX: 0.52, maxX: 0.94),
                    ReadText.Row(text: "a long message of my own that fills most of the bubble's width 6:12 PM", minX: 0.33, maxX: 0.94),
                    ReadText.Row(text: "koi ni. tu bata kitne log aa rhe, table book karni hai 6:11 PM", minX: 0.06, maxX: 0.6)]
        let sided = ReadText.sided(rows)
        #expect(sided == """
        TODAY
        Them: bhai kal ka plan pakka hai na? 6:02 PM
        You: haan pakka, bas thoda late ho sakta hu 6:10 PM
        You: a long message of my own that fills most of the bubble's width 6:12 PM
        Them: koi ni. tu bata kitne log aa rhe, table book karni hai 6:11 PM
        """)
        #expect(ReadText.chatName(sided).contains("You = the user’s own messages"))
        // Only the other person's messages circled: no marks at all.
        let theirs = ReadText.sided([ReadText.Row(text: "sunday ko free hai? 7:33 PM", minX: 0.02, maxX: 0.7), ReadText.Row(text: "cricket khelne chalein", minX: 0.02, maxX: 0.5)])
        #expect(theirs == "sunday ko free hai? 7:33 PM\ncricket khelne chalein")
        #expect(ReadText.chatName(theirs) == "The other person’s messages, read by the Mac")
    }
}

@Suite("The options under a circle")
struct CircleOptionsTests {
    /// The same three, in the same places, whatever was circled: Reply first.
    @Test func replyIsAlwaysFirstAndNothingMoves() {
        #expect(Sense.circleOptions.primary == [.action(.reply), .action(.summarize), .copyText])
        #expect(Sense.circleOptions.more == [.action(.explain), .action(.translate), .copyCSV])
        // Every choice the ranked list could offer is still there, once.
        let all = Sense.circleOptions.primary + Sense.circleOptions.more
        #expect(Set(all.map { "\($0)" }).count == all.count)
        for s in [CircleSense(words: 0), CircleSense(words: 40, message: true), CircleSense(words: 40, table: true), CircleSense(words: 12, foreign: "German")] {
            let ranked = Sense.options(s)
            for c in ranked.primary + ranked.more { #expect(all.contains(c), "\(c)") }
        }
    }
}

@Suite("What counts as a table")
struct GridTests {
    @Test func aColumnOfParagraphsIsNotATable() {
        // What Apple's document recognition returned for an email: every second cell empty.
        let email = [["Moving Thursday's design review", ""], ["From: Priya Nair", ""], ["Hi Rishab,", ""], ["Could we move it?", ""], ["Thanks,", ""], ["Priya", ""]]
        #expect(!Sense.isGrid(email))
        #expect(!Sense.isGrid([["one"], ["two"], ["three"]]))
        #expect(!Sense.isGrid([["a", "b"]]))
        // One stray word in the second column does not make it one either.
        #expect(!Sense.isGrid([["Hi", ""], ["Could we move it?", "PM"], ["Thanks", ""]]))
    }

    @Test func rowsAndColumnsAreATable() {
        #expect(Sense.isGrid([["Item", "Price"], ["Tea", "4.00"], ["Cake", "6.50"]]))
        // A ragged one, and one with an empty column in the middle.
        #expect(Sense.isGrid([["Item", "Price"], ["Tea"], ["Cake", "6.50"]]))
        #expect(Sense.isGrid([["Item", "", "Price"], ["Tea", "", "4.00"]]))
    }
}

@Suite("Smart options: what was circled decides what the box offers")
struct SenseTests {
    private func sense(_ text: String, language: String? = "en", confidence: Double = 0.99, rows: Int = 0, columns: Int = 0,
                       app: String? = nil, title: String? = nil) -> CircleSense {
        Sense.circle(text: text, language: language, confidence: confidence, macLanguages: ["en", "hi"],
                     tableRows: rows, tableColumns: columns, app: app, title: title)
    }

    private let email = """
        Hi Rishab,
        Thanks for sending the draft over. Could you let me know whether Friday still works for the review call?
        I have a clash at 3 so earlier would suit me better.
        Regards, Maya
        """

    @Test func aMessageOffersReplyFirst() {
        let s = sense(email)
        #expect(s.message && !s.table && !s.code && s.foreign == nil)
        #expect(Sense.options(s).primary == [.action(.reply), .action(.summarize), .copyText])
    }

    @Test func aMessagingAppMakesAnyTextAMessage() {
        let s = sense("the build is green again, shipping after lunch unless someone objects", app: "com.tinyspeck.slackmacgap")
        #expect(s.message)
        #expect(Sense.options(s).primary.first == .action(.reply))
        // A browser tab on Gmail counts too.
        #expect(sense("the build is green again, shipping after lunch", title: "Inbox (3) - Gmail").message)
        // A chat thread is recognised by its "Name 10:02 AM" lines, whatever the app.
        #expect(sense("Marco Ruiz 10:02 AM\nhas anyone deployed the billing fix yet?\nAiko Tanaka 10:05 AM\nnot yet, CI is red").message)
        // An email shown with its header, with no greeting first and no sign-off from the list.
        #expect(sense("From: Sam Ortiz\nSubject: Saturday on-call\n\nHey, any chance you could cover my shift this Saturday? I'd take one of yours in January.\n\nSam").message)
        // A dialog asking a question is not a message.
        #expect(!sense("This connection is not private. The certificate for this server is invalid. Do you want to connect anyway? Your data may be at risk.").message)
        // The same words in a text editor are not a message.
        #expect(!sense("the build is green again, shipping after lunch unless someone objects", app: "com.apple.TextEdit").message)
    }

    @Test func anotherLanguageOffersTranslateFirst() {
        let s = sense("Sehr geehrte Damen und Herren, die Lieferung verzögert sich leider um zwei Wochen.", language: "de")
        #expect(s.foreign == "German")
        #expect(Sense.options(s).primary.first == .action(.translate))
        // A language the Mac is set to is not foreign.
        #expect(sense("यह एक परीक्षण संदेश है जो हिंदी में लिखा गया है", language: "hi").foreign == nil)
        // Too little text, or an unsure guess, is never called foreign.
        #expect(sense("OK Abbrechen", language: "de").foreign == nil)
        #expect(sense("Sehr geehrte Damen und Herren, die Lieferung", language: "de", confidence: 0.4).foreign == nil)
    }

    @Test func aForeignMessageOffersTranslateThenReply() {
        let s = sense("Hola, ¿puedes enviarme el informe antes del viernes? Gracias por tu ayuda.", language: "es", app: "net.whatsapp.WhatsApp")
        #expect(Array(Sense.options(s).primary.prefix(2)) == [.action(.translate), .action(.reply)])
    }

    @Test func aTableOffersCopyCSVFirst() {
        let grid = sense("Name Qty Price\nPen 2 4.00\nBook 1 12.50", rows: 3, columns: 3)
        #expect(grid.table)
        #expect(Sense.options(grid).primary.first == .copyCSV)
        // A receipt has no grid, but its lines end in amounts.
        let receipt = sense("Blue Tokai Coffee\nFlat white 240.00\nCroissant 180.00\nGST 21.00\nTotal 441.00")
        #expect(receipt.table)
        #expect(Sense.options(receipt).primary.first == .copyCSV)
        // A table inside a mail window is still a table first.
        #expect(!sense("Name Qty Price\nPen 2 4.00\nBook 1 12.50", rows: 3, columns: 3, app: "com.apple.mail").message)
    }

    @Test func codeAndErrorsOfferExplainFirst() {
        let error = sense("Traceback (most recent call last):\n  File \"main.py\", line 4\nTypeError: unsupported operand")
        #expect(error.code)
        #expect(Sense.options(error).primary.first == .action(.explain))
        let code = sense("func greet() {\n    let name = \"x\"\n    return name\n}")
        #expect(code.code && !code.table)
        #expect(!sense("We met on Friday and agreed the plan.\nThe budget is fine.").code)
    }

    @Test func aLabelGetsTwoOptionsAndAPictureOne() {
        let label = sense("Export PDF")
        #expect(Sense.options(label).primary == [.action(.explain), .copyText])
        let picture = sense("")
        #expect(Sense.options(picture).primary == [.action(.explain)])
        #expect(!Sense.options(picture).more.contains(.copyText))
    }

    @Test func ordinaryProseOffersSummarizeWhenLongAndExplainWhenShort() {
        let long = sense(String(repeating: "The quarterly numbers improved across every region this year. ", count: 5))
        #expect(Sense.options(long).primary == [.action(.summarize), .copyText, .action(.explain)])
        let short = sense("The quarterly numbers improved across every region.")
        #expect(Sense.options(short).primary.first == .action(.explain))
    }

    @Test func neverMoreThanThreeAndNothingTwice() {
        for s in [sense(email), sense("x y z a b c d", language: "de"), sense("Total 4.00\nTax 1.00\nSum 5.00", rows: 3, columns: 2), sense("")] {
            let o = Sense.options(s)
            #expect(o.primary.count <= 3)
            let all = o.primary + o.more
            #expect(Set(all).count == all.count)
        }
    }

    @Test func aTextBoxOffersWhatFitsWhatIsInIt() {
        #expect(Sense.writeOptions(hasText: true, hasSelection: false).primary == [.action(.fix), .action(.shorter), .action(.continueWriting)])
        #expect(Sense.writeOptions(hasText: true, hasSelection: true).primary == [.action(.fix), .action(.shorter), .action(.formal)])
        // An empty box: there is nothing to fix, only something to write.
        #expect(Sense.writeOptions(hasText: false, hasSelection: false).primary == [.action(.reply)])
    }
}

@Suite("Typing in place: which text, and where the result goes")
struct FieldScopeTests {
    @Test func aSelectionWinsAndIsReplaced() {
        let s = FieldScope.rewrite(value: "one two three", selection: NSRange(location: 4, length: 3), selectedText: "two")
        #expect(s == FieldScope(text: "two", placement: .overSelection))
    }

    @Test func noSelectionMeansTheWholeField() {
        let s = FieldScope.rewrite(value: "teh quick fox", selection: NSRange(location: 13, length: 0), selectedText: "")
        #expect(s == FieldScope(text: "teh quick fox", placement: .overAll))
    }

    @Test func anEmptyFieldHasNothingToRewrite() {
        #expect(FieldScope.rewrite(value: "  \n", selection: nil, selectedText: "") == nil)
        #expect(FieldScope.rewrite(value: nil, selection: nil, selectedText: "") == nil)
    }

    @Test func aLongDocumentGivesOnlyTheParagraphAtTheCursor() {
        let filler = String(repeating: "Lorem ipsum dolor sit amet. ", count: 300)
        let doc = filler + "\nThis is teh paragraph.\n" + filler
        let caret = (filler as NSString).length + 8
        let s = FieldScope.rewrite(value: doc, selection: NSRange(location: caret, length: 0), selectedText: "")
        #expect(s?.text == "This is teh paragraph.")
        #expect(s?.placement == .overRange(NSRange(location: (filler as NSString).length + 1, length: 22)))
        // Without a cursor Tarn doesn't guess which paragraph.
        #expect(FieldScope.rewrite(value: doc, selection: nil, selectedText: "") == nil)
    }

    @Test func paragraphBoundaries() {
        let t = "First line.\nSecond line here.\n\nFourth."
        #expect(FieldScope.paragraph(in: t, at: 0) == NSRange(location: 0, length: 11))
        #expect(FieldScope.paragraph(in: t, at: 15) == NSRange(location: 12, length: 17))
        #expect(FieldScope.paragraph(in: t, at: (t as NSString).length) == NSRange(location: 31, length: 7))
        #expect(FieldScope.paragraph(in: "", at: 0).length == 0)
        // Emoji are two UTF-16 units; offsets stay UTF-16.
        #expect(FieldScope.paragraph(in: "hi 👋 there\nnext", at: 3) == NSRange(location: 0, length: 11))
    }

    @Test func continueUsesWhatIsBeforeTheCursor() {
        let s = FieldScope.before(value: "I think we should", selection: NSRange(location: 17, length: 0))
        #expect(s == FieldScope(text: "I think we should", placement: .atCaret))
        let mid = FieldScope.before(value: "Dear Sam, thanks. Bye", selection: NSRange(location: 17, length: 0))
        #expect(mid?.text == "Dear Sam, thanks.")
        // With something selected the continuation goes after it, not over it.
        #expect(FieldScope.before(value: "abc def", selection: NSRange(location: 0, length: 3))?.placement == .afterSelection)
        #expect(FieldScope.before(value: "", selection: nil) == nil)
    }

    @Test func aContinuationIsSpacedFromWhatItFollows() {
        #expect(FieldScope.joined("and then some.", after: "I think") == " and then some.")
        #expect(FieldScope.joined("and then some.", after: "I think ") == "and then some.")
        #expect(FieldScope.joined(", which helps.", after: "I think") == ", which helps.")
        #expect(FieldScope.joined("Hello", after: "") == "Hello")
    }

    @Test func onlyRewritesGoOverThePersonsText() {
        for a in [TextAction.fix, .shorter, .longer, .formal, .friendly, .translate] { #expect(a.rewritesOwnText) }
        for a in [TextAction.reply, .continueWriting, .summarize, .explain, .table] { #expect(!a.rewritesOwnText) }
    }
}

@Suite("Finding where a reply goes")
struct MessageBoxTests {
    private let window = CGRect(x: 100, y: 50, width: 1000, height: 800)

    @Test func theMessageBoxIsTheWideOneAtTheBottom() {
        let search = FocusedField.Candidate(role: "AXTextField", subrole: "AXSearchField", frame: CGRect(x: 120, y: 60, width: 300, height: 28), hint: "Search")
        let composer = FocusedField.Candidate(role: "AXTextArea", subrole: "", frame: CGRect(x: 380, y: 760, width: 700, height: 60), hint: "Message #general")
        let nameField = FocusedField.Candidate(role: "AXTextField", subrole: "", frame: CGRect(x: 380, y: 300, width: 200, height: 24), hint: "Name")
        #expect(FocusedField.messageBox([search, nameField, composer], window: window) == composer.frame)
    }

    @Test func aBrowsersAddressBarIsNeverTheReply() {
        let address = FocusedField.Candidate(role: "AXTextField", subrole: "", frame: CGRect(x: 300, y: 70, width: 600, height: 30), hint: "Address and search bar")
        // Nothing else to type in: Tarn asks the person to click where it goes instead.
        #expect(FocusedField.messageBox([address], window: window) == nil)
        // Even with no hint, a one-line field in the toolbar is not a message box.
        let bare = FocusedField.Candidate(role: "AXTextField", subrole: "", frame: CGRect(x: 300, y: 70, width: 600, height: 30), hint: "")
        #expect(FocusedField.messageBox([bare], window: window) == nil)
    }

    @Test func passwordsAndTinyFieldsAreSkipped() {
        let password = FocusedField.Candidate(role: "AXTextField", subrole: "AXSecureTextField", frame: CGRect(x: 300, y: 500, width: 300, height: 28), hint: "")
        let tiny = FocusedField.Candidate(role: "AXTextField", subrole: "", frame: CGRect(x: 300, y: 600, width: 60, height: 20), hint: "")
        #expect(FocusedField.messageBox([password, tiny], window: window) == nil)
    }
}

@Suite("Typing in place: keys and the clipboard")
@MainActor
struct TextDeliveryTests {
    /// A delivery with a clipboard of its own and recorded keys: nothing real is pressed.
    private func harness(trusted: Bool) -> (TextDelivery, NSPasteboard, () -> [String]) {
        let d = TextDelivery()
        let board = NSPasteboard.withUniqueName()
        d.board = board
        d.activates = false
        d.assume(target: .current, field: nil)
        AX.forcedTrust = trusted
        let box = KeyLog()
        Keys.recorder = { box.keys.append($0) }
        return (d, board, { box.keys })
    }

    private final class KeyLog { var keys: [String] = [] }

    private func reset() {
        AX.forcedTrust = nil
        Keys.recorder = nil
    }

    @Test func typingPastesAndPutsTheClipboardBack() async {
        let (d, board, keys) = harness(trusted: true)
        defer { reset() }
        board.clearContents()
        board.setString("what I had copied", forType: .string)
        let outcome = await d.deliver("Hello there.", type: true)
        #expect(outcome == .typed)
        #expect(keys() == ["⌘V"])
        #expect(board.string(forType: .string) == "what I had copied")
        #expect(d.last?.text == "Hello there.")
    }

    @Test func rewritingEverythingSelectsAllFirst() async {
        let (d, _, keys) = harness(trusted: true)
        defer { reset() }
        #expect(await d.deliver("Fixed.", type: true, placement: .overAll) == .typed)
        #expect(keys() == ["⌘A", "⌘V"])
    }

    @Test func aContinuationLetsGoOfTheSelectionFirst() async {
        let (d, _, keys) = harness(trusted: true)
        defer { reset() }
        #expect(await d.deliver(" more", type: true, placement: .afterSelection) == .typed)
        #expect(keys() == ["→", "⌘V"])
    }

    @Test func oneStretchOfADocumentIsNeverGuessed() async {
        let (d, board, keys) = harness(trusted: true)
        defer { reset() }
        // No field Tarn can select in: the text is copied, nothing is pressed.
        let outcome = await d.deliver("New paragraph.", type: true, placement: .overRange(NSRange(location: 10, length: 5)))
        #expect(outcome == .copied)
        #expect(keys().isEmpty)
        #expect(board.string(forType: .string) == "New paragraph.")
    }

    @Test func withoutThePermissionItOnlyCopies() async {
        let (d, board, keys) = harness(trusted: false)
        defer { reset() }
        #expect(await d.deliver("Hello", type: true) == .copied)
        #expect(keys().isEmpty)
        #expect(board.string(forType: .string) == "Hello")
        // And so does the switch being off.
        AX.forcedTrust = true
        #expect(await d.deliver("Again", type: false) == .copied)
        #expect(keys().isEmpty)
    }

    @Test func aRewriteUndoesThenTypesTheSameWay() async {
        let (d, _, keys) = harness(trusted: true)
        defer { reset() }
        _ = await d.deliver("First version.", type: true, placement: .overAll)
        #expect(await d.retype("Shorter.") == .typed)
        #expect(keys() == ["⌘A", "⌘V", "⌘Z", "⌘A", "⌘V"])
        await d.undo()
        #expect(keys().last == "⌘Z")
        #expect(d.last == nil)
        // Nothing left to take back.
        let before = keys().count
        await d.undo()
        #expect(keys().count == before)
    }

    @Test func theClipboardComesBackExactlyWithEveryKind() {
        let board = NSPasteboard.withUniqueName()
        let item = NSPasteboardItem()
        item.setString("plain", forType: .string)
        item.setData(Data([1, 2, 3]), forType: NSPasteboard.PasteboardType("com.example.custom"))
        board.clearContents()
        board.writeObjects([item])
        let keep = ClipboardKeep(board)
        let lent = ClipboardKeep.lend("Tarn's text", to: board)
        #expect(board.string(forType: .string) == "Tarn's text")
        // Marked so clipboard managers skip it.
        #expect(board.types?.contains(ClipboardKeep.transient) == true)
        keep.restore(ifStill: lent, to: board)
        #expect(board.string(forType: .string) == "plain")
        #expect(board.data(forType: NSPasteboard.PasteboardType("com.example.custom")) == Data([1, 2, 3]))
    }

    @Test func somethingCopiedMeanwhileIsNotOverwritten() {
        let board = NSPasteboard.withUniqueName()
        board.clearContents()
        board.setString("old", forType: .string)
        let keep = ClipboardKeep(board)
        let lent = ClipboardKeep.lend("Tarn's text", to: board)
        board.clearContents()
        board.setString("the person copied this", forType: .string)
        keep.restore(ifStill: lent, to: board)
        #expect(board.string(forType: .string) == "the person copied this")
    }
}

@Suite("Where the box opens")
struct PanelPlacementTests {
    private let screen = CGRect(x: 0, y: 0, width: 1470, height: 920)
    private let tall = CGSize(width: 400, height: 500)

    @Test func growsDownAndRightFromAClick() {
        let p = CGPoint(x: 500, y: 700)
        let a = PanelPlacement.anchor(pointer: p, selection: CGRect(x: p.x, y: p.y, width: 1, height: 1), tall: tall, visible: screen)
        #expect(a == .topLeading)
        #expect(PanelPlacement.corner(pointer: p, anchor: a, tall: tall, visible: screen) == CGPoint(x: 514, y: 686))
    }

    @Test func flipsNearTheEdges() {
        let nearBottomRight = CGPoint(x: 1400, y: 120)
        let a = PanelPlacement.anchor(pointer: nearBottomRight, selection: nil, tall: tall, visible: screen)
        #expect(a == .bottomTrailing)
        let c = PanelPlacement.corner(pointer: nearBottomRight, anchor: a, tall: tall, visible: screen)
        let box = PanelPlacement.box(corner: c, anchor: a, size: tall)
        #expect(screen.contains(box))
        // The corner is a gap from the pointer, toward the middle of the screen.
        #expect(c == CGPoint(x: 1386, y: 134))
    }

    @Test func growsAwayFromWhatWasCircled() {
        let circled = CGRect(x: 400, y: 400, width: 300, height: 200)
        // Let go at the left edge of the loop, above its middle: grow up and to the left.
        #expect(PanelPlacement.anchor(pointer: CGPoint(x: 405, y: 560), selection: circled, tall: CGSize(width: 300, height: 90), visible: screen) == .bottomTrailing)
        // Let go at the bottom right: grow down and to the right.
        #expect(PanelPlacement.anchor(pointer: CGPoint(x: 690, y: 410), selection: circled, tall: CGSize(width: 300, height: 90), visible: screen) == .topLeading)
    }

    /// The box opens beside what was circled, never on its outline, on the side nearest the pointer.
    @Test func aCircledPartKeepsTheBoxOutsideIt() {
        let gap = PanelPlacement.clear
        // Room on both sides only. Let go on the right edge: to the right, level with the pointer.
        let mid = CGRect(x: 600, y: 380, width: 300, height: 160)
        let r = PanelPlacement.forCircle(pointer: CGPoint(x: 898, y: 500), selection: mid, tall: tall, visible: screen)
        #expect(r?.anchor == .topLeading && r?.corner == CGPoint(x: 900 + gap, y: 500))
        // Let go on the left edge: to the left. Low on the screen the tall size only fits upwards.
        let l = PanelPlacement.forCircle(pointer: CGPoint(x: 602, y: 400), selection: mid, tall: tall, visible: screen)
        #expect(l?.anchor == .bottomTrailing && l?.corner == CGPoint(x: 600 - gap, y: 400))
        // High on the screen, let go on the bottom edge: under it, starting at the pointer.
        let high = CGRect(x: 500, y: 700, width: 300, height: 150)
        let b = PanelPlacement.forCircle(pointer: CGPoint(x: 650, y: 702), selection: high, tall: tall, visible: screen)
        #expect(b?.anchor == .topLeading && b?.corner == CGPoint(x: 650, y: 700 - gap))
        // Low on the screen, let go on the top edge: over it.
        let low = CGRect(x: 500, y: 60, width: 300, height: 150)
        let a = PanelPlacement.forCircle(pointer: CGPoint(x: 640, y: 208), selection: low, tall: tall, visible: screen)
        #expect(a?.anchor == .bottomLeading && a?.corner == CGPoint(x: 640, y: 210 + gap))
        // A wide message near the top, let go at its bottom right: under it, growing leftwards.
        let wide = CGRect(x: 20, y: 541, width: 1400, height: 340)
        let w = PanelPlacement.forCircle(pointer: CGPoint(x: 1420, y: 541), selection: wide, tall: tall, visible: screen)
        #expect(w?.anchor == .topTrailing && w?.corner == CGPoint(x: 1420, y: 541 - gap))
        #expect([r, l, b, a, w].allSatisfy { $0?.height == 500 })
        #expect([r, l, b, a, w].allSatisfy { $0?.inside == false })
        // A click: the old rule (at the pointer) applies.
        #expect(PanelPlacement.forCircle(pointer: CGPoint(x: 500, y: 500), selection: CGRect(x: 500, y: 500, width: 1, height: 1), tall: tall, visible: screen) == nil)
    }

    /// A big part of the screen circled leaves no room beside it: the box goes inside, clear of
    /// the line, near the pointer and growing towards the middle.
    @Test func aBigCircleKeepsTheBoxInsideIt() {
        let gap = PanelPlacement.clear
        // Nearly the whole screen, let go on the left half, above the middle: right and down.
        let most = screen.insetBy(dx: 40, dy: 40)
        let m = PanelPlacement.forCircle(pointer: CGPoint(x: 700, y: 878), selection: most, tall: tall, visible: screen)
        #expect(m?.inside == true && m?.anchor == .topLeading)
        #expect(m?.corner == CGPoint(x: 700, y: most.maxY - gap) && m?.height == 500)
        // The whole screen, let go at its bottom right corner: up and to the left, off the edges.
        let all = PanelPlacement.forCircle(pointer: CGPoint(x: 1470, y: 0), selection: screen, tall: tall, visible: screen)
        #expect(all?.inside == true && all?.anchor == .bottomTrailing && all?.corner == CGPoint(x: 1470 - gap, y: gap))
        // A big circle in the middle, with the Dock and the menu bar taking room.
        let visible = CGRect(x: 0, y: 82, width: 1470, height: 841)
        let big = CGRect(x: 300, y: 250, width: 870, height: 520)
        let inside = PanelPlacement.forCircle(pointer: CGPoint(x: 700, y: 252), selection: big, tall: tall, visible: visible)
        #expect(inside?.inside == true && inside?.anchor == .bottomLeading)
        #expect(inside?.corner == CGPoint(x: 700, y: 250 + gap) && inside?.height == 520 - 2 * gap)
        let box = PanelPlacement.box(corner: inside?.corner ?? .zero, anchor: inside?.anchor ?? .center, size: CGSize(width: 400, height: inside?.height ?? 0))
        #expect(big.insetBy(dx: gap, dy: gap).contains(box))
    }

    /// With the Dock and the menu bar taking room, a wide circle leaves less than the box's full
    /// height under it: the box is squeezed to fit there rather than opening on the line.
    @Test func aConversationIsSqueezedToFitUnderAWideCircle() {
        let visible = CGRect(x: 0, y: 82, width: 1470, height: 841)
        let wide = CGRect(x: 20, y: 541, width: 1400, height: 340)
        let out = PanelPlacement.forCircle(pointer: CGPoint(x: 1420, y: 541), selection: wide, tall: tall, visible: visible)
        #expect(out?.anchor == .topTrailing && out?.corner == CGPoint(x: 1420, y: 517))
        #expect(out?.height == 435)
    }

    /// Wherever the circle is and wherever the hand ends, the box is on the display and never on
    /// the line: wholly outside the circle, or wholly inside it.
    @Test func theBoxNeverOpensOnTheLine() {
        var placed = 0, inside = 0
        let gap = PanelPlacement.clear - 1
        for visible in [screen, CGRect(x: 0, y: 82, width: 1470, height: 841)] {
            for sx in stride(from: 0.0, through: 1100, by: 137) {
                for sy in stride(from: 90.0, through: 700, by: 113) {
                    for size in [CGSize(width: 120, height: 60), CGSize(width: 360, height: 220), CGSize(width: 700, height: 300), CGSize(width: 900, height: 480), CGSize(width: 1400, height: 800)] {
                        let s = CGRect(origin: CGPoint(x: sx, y: sy), size: size).intersection(visible)
                        for p in [CGPoint(x: s.minX, y: s.midY), CGPoint(x: s.maxX, y: s.midY), CGPoint(x: s.midX, y: s.minY), CGPoint(x: s.midX, y: s.maxY), CGPoint(x: s.maxX, y: s.minY)] {
                            guard let out = PanelPlacement.forCircle(pointer: p, selection: s, tall: tall, visible: visible) else { continue }
                            placed += 1
                            let grown = PanelPlacement.box(corner: out.corner, anchor: out.anchor, size: CGSize(width: 400, height: out.height))
                            #expect(visible.contains(grown), "\(s) \(p) -> \(grown)")
                            if out.inside {
                                inside += 1
                                #expect(s.insetBy(dx: gap, dy: gap).contains(grown), "\(s) \(p) -> \(grown)")
                                #expect(out.height >= PanelPlacement.leastInside)
                            } else {
                                #expect(!grown.intersects(s.insetBy(dx: -gap, dy: -gap)), "\(s) \(p) -> \(grown)")
                                #expect(out.height >= PanelPlacement.leastTall)
                            }
                        }
                    }
                }
            }
        }
        #expect(placed > 800 && inside > 50)
    }

    @Test func theTallBoxAlwaysFitsOnTheDisplay() {
        for p in [CGPoint(x: 5, y: 5), CGPoint(x: 1465, y: 915), CGPoint(x: 5, y: 915), CGPoint(x: 1465, y: 5), CGPoint(x: 735, y: 460)] {
            let a = PanelPlacement.anchor(pointer: p, selection: nil, tall: tall, visible: screen)
            let c = PanelPlacement.corner(pointer: p, anchor: a, tall: tall, visible: screen)
            #expect(screen.contains(PanelPlacement.box(corner: c, anchor: a, size: tall)), "\(p)")
        }
        // A second display to the left of the main one, and above it.
        let other = CGRect(x: -1920, y: 300, width: 1920, height: 1080)
        let p = CGPoint(x: -30, y: 320)
        let a = PanelPlacement.anchor(pointer: p, selection: nil, tall: tall, visible: other)
        let c = PanelPlacement.corner(pointer: p, anchor: a, tall: tall, visible: other)
        #expect(other.contains(PanelPlacement.box(corner: c, anchor: a, size: tall)))
    }

    @Test func theWindowPutsTheBoxCornerWhereAsked() {
        let c = CGPoint(x: 600, y: 500)
        let m = PanelPlacement.margin, s = PanelPlacement.canvas
        #expect(PanelPlacement.window(corner: c, anchor: .topLeading) == CGRect(x: 600 - m, y: 500 - s.height + m, width: s.width, height: s.height))
        #expect(PanelPlacement.window(corner: c, anchor: .bottomTrailing) == CGRect(x: 600 - s.width + m, y: 500 - m, width: s.width, height: s.height))
        #expect(PanelPlacement.window(corner: c, anchor: .top).midX == 600)
        // The quick bar (540 wide) and the tall conversation both fit inside the canvas.
        #expect(s.width >= 540 + 2 * m && s.height >= 500 + 2 * m)
    }
}

@Suite("Hold ⌃⌥ to talk")
struct TalkDetectorTests {
    private let keys: ChordDetector.Mods = [.control, .option]

    private func sample(_ t: TimeInterval, _ mods: ChordDetector.Mods, key: TimeInterval = -100, mouse: TimeInterval = -100, flags: TimeInterval? = nil) -> ChordPoller.Sample {
        ChordPoller.Sample(now: t, mods: mods, keyAt: key, mouseAt: mouse, flagsAt: flags ?? t)
    }

    @Test func aHoldStartsAndLettingGoStops() {
        var d = TalkDetector()
        #expect(d.update(sample(10.00, keys)) == nil)
        #expect(d.update(sample(10.10, keys, flags: 10.0)) == nil)
        #expect(d.update(sample(10.26, keys, flags: 10.0)) == .start)
        #expect(d.talking)
        #expect(d.update(sample(11.00, keys, flags: 10.0)) == nil)
        guard case .stop(let held)? = d.update(sample(12.26, [], flags: 12.26)) else { Issue.record("no stop"); return }
        #expect(abs(held - 2.0) < 0.001)
        #expect(!d.talking)
        // And it can start again.
        _ = d.update(sample(13.0, keys))
        #expect(d.update(sample(13.3, keys, flags: 13.0)) == .start)
    }

    @Test func aShortcutNeverStartsIt() {
        var d = TalkDetector()
        // ⌃⌥→ (a window manager): the arrow arrives 80 ms after the keys.
        #expect(d.update(sample(5.00, keys)) == nil)
        #expect(d.update(sample(5.10, keys, key: 5.08, flags: 5.0)) == nil)
        #expect(d.update(sample(5.40, keys, key: 5.08, flags: 5.0)) == nil)
        // Still held a second later: nothing, until both keys are up.
        #expect(d.update(sample(6.40, keys, key: 5.08, flags: 5.0)) == nil)
        _ = d.update(sample(6.50, [], flags: 6.5))
        #expect(d.update(sample(7.00, keys)) == nil)
        #expect(d.update(sample(7.30, keys, flags: 7.0)) == .start)
    }

    @Test func aKeyThatLandedInTheSamePollAsThePressSpoilsIt() {
        var d = TalkDetector()
        _ = d.update(sample(1.00, []))
        // The poll at 1.10 sees ⌃⌥ already down and a key pressed since the previous poll.
        #expect(d.update(sample(1.10, keys, key: 1.06, flags: 1.05)) == nil)
        #expect(d.update(sample(1.50, keys, key: 1.06, flags: 1.05)) == nil)
    }

    @Test func aMouseClickBeforeItStartsSpoilsIt() {
        var d = TalkDetector()
        _ = d.update(sample(1.0, keys))
        #expect(d.update(sample(1.1, keys, mouse: 1.05, flags: 1.0)) == nil)
        #expect(d.update(sample(1.4, keys, mouse: 1.05, flags: 1.0)) == nil)
    }

    @Test func aKeyWhileTalkingDropsWhatWasSaid() {
        var d = TalkDetector()
        _ = d.update(sample(1.0, keys))
        #expect(d.update(sample(1.3, keys, flags: 1.0)) == .start)
        #expect(d.update(sample(2.0, keys, key: 1.9, flags: 1.0)) == .cancel)
        // Letting go afterwards types nothing.
        #expect(d.update(sample(2.5, [], flags: 2.5)) == nil)
    }

    @Test func anotherModifierIsADifferentShortcut() {
        var d = TalkDetector()
        // ⌃⌥⌘ from the start never arms.
        #expect(d.update(sample(1.0, [.control, .option, .command])) == nil)
        #expect(d.update(sample(1.5, [.control, .option, .command], flags: 1.0)) == nil)
        _ = d.update(sample(2.0, []))
        // ⌘ joining while talking cancels.
        _ = d.update(sample(3.0, keys))
        #expect(d.update(sample(3.3, keys, flags: 3.0)) == .start)
        #expect(d.update(sample(3.6, [.control, .option, .command], flags: 3.6)) == .cancel)
    }

    @Test func oneKeyAloneDoesNothing() {
        var d = TalkDetector()
        #expect(d.update(sample(1.0, [.option])) == nil)
        #expect(d.update(sample(2.0, [.option], flags: 1.0)) == nil)
        #expect(d.update(sample(3.0, [.control], flags: 3.0)) == nil)
        #expect(!d.talking)
    }

    @Test func itDoesNotFireTheScreenChord() {
        var chord = ChordPoller()
        #expect(chord.update(sample(1.0, keys)) == nil)
        #expect(chord.update(sample(2.0, keys, flags: 1.0)) == nil)
        // And ⌥⌘ does not start talking.
        var talk = TalkDetector()
        #expect(talk.update(sample(1.0, [.option, .command])) == nil)
        #expect(talk.update(sample(2.0, [.option, .command], flags: 1.0)) == nil)
    }

    @Test func pollsFastOnlyWhileAKeyIsDown() {
        var d = TalkDetector()
        #expect(!d.wantsFastPolling)
        _ = d.update(sample(1.0, [.control]))
        #expect(d.wantsFastPolling)
        _ = d.update(sample(1.1, []))
        #expect(!d.wantsFastPolling)
    }
}

@Suite("What was said, cleaned")
struct DictatedTests {
    @Test func aFewPlainWordsAreTypedAsSaid() {
        #expect(!Dictated.needsCleaning("On my way now"))
        #expect(!Dictated.needsCleaning("Sounds good, see you at five."))
        #expect(Dictated.tidy("  on my way now ") == "On my way now")
        #expect(Dictated.tidy("") == "")
    }

    @Test func fillersAndLongSpeechAreCleaned() {
        #expect(Dictated.needsCleaning("um can you send it"))
        #expect(Dictated.needsCleaning("I was, you know, thinking"))
        #expect(Dictated.needsCleaning("I think we should move the meeting to Friday because Sam is out on Thursday"))
    }

    @Test func anAnswerInsteadOfACleaningIsRefused() {
        let raw = "um what time is the meeting tomorrow"
        // The model answered the question instead of cleaning it: what was said is typed.
        let answered = "The meeting tomorrow is at 3 PM in the main conference room, and it will cover the quarterly budget, hiring plans and the product roadmap for next year."
        #expect(Dictated.cleaned(answered, raw: raw) == "Um what time is the meeting tomorrow")
        #expect(Dictated.cleaned("What time is the meeting tomorrow?", raw: raw) == "What time is the meeting tomorrow?")
        #expect(Dictated.cleaned("", raw: raw) == "Um what time is the meeting tomorrow")
        // Quotes and code fences the model adds are dropped.
        #expect(Dictated.cleaned("\"What time is the meeting tomorrow?\"", raw: raw) == "What time is the meeting tomorrow?")
    }
}

@Suite("Tables as CSV")
struct CSVTests {
    @Test func cellsAreQuotedOnlyWhenNeeded() {
        let csv = CSV.encode([["Name", "Note", "Price"], ["Pen, blue", "says \"hi\"", "4.00"], ["Book"]])
        #expect(csv == "Name,Note,Price\n\"Pen, blue\",\"says \"\"hi\"\"\",4.00\nBook,,")
        #expect(CSV.rowCount(csv) == 3)
    }

    @Test func lineBreaksInsideACellBecomeSpaces() {
        #expect(CSV.cell("two\nlines") == "two lines")
    }

    @Test func tabbedRowsFromTheModelBecomeProperCSV() {
        // The model is asked for tabs; a comma inside a cell is then quoted by Tarn, not left to it.
        let answer = "File\tWhat\tAmount\na.pdf\tYoga classes (Mon, Wed)\t\nb.png\tCafe receipt\t10.50"
        #expect(CSV.fromTabbedAnswer(answer) == "File,What,Amount\na.pdf,\"Yoga classes (Mon, Wed)\",\nb.png,Cafe receipt,10.50")
        // A code block around it, and a lead-in line, are dropped.
        #expect(CSV.fromTabbedAnswer("```\nA\tB\n1\t2\n```") == "A,B\n1,2")
        #expect(CSV.fromTabbedAnswer("Here are the rows:\nA\tB\n1\t2") == "A,B\n1,2")
        // It answered with commas after all: taken as it is.
        #expect(CSV.fromTabbedAnswer("A,B\n1,2") == "A,B\n1,2")
    }

    @Test func theModelsAnswerIsCleaned() {
        #expect(CSV.fromAnswer("```csv\na,b\n1,2\n```") == "a,b\n1,2")
        #expect(CSV.fromAnswer("Here is the CSV:\na,b\n1,2") == "a,b\n1,2")
        #expect(CSV.fromAnswer("a,b\n\n1,2\n") == "a,b\n1,2")
    }
}

@Suite("The drop shelf")
struct ShelfTests {
    @Test func sitsCentredUnderTheMenuBar() {
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let f = Shelf.frame(screen: screen, safeTop: 36, size: CGSize(width: 640, height: 520), gap: 0)
        #expect(f.midX == 735)
        #expect(f.maxY == 920)
        // A display to the left of the main one.
        let left = Shelf.frame(screen: CGRect(x: -1920, y: 0, width: 1920, height: 1080), safeTop: 25, size: CGSize(width: 640, height: 520))
        #expect(left.midX == -960 && left.maxY == 1080 - 25 - 6)
    }

    @Test func theNotchIsTheGapBetweenTheTwoFreeStrips() {
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let n = Shelf.notch(screen: screen, left: CGRect(x: 0, y: 924, width: 645.5, height: 32), right: CGRect(x: 824.5, y: 924, width: 645.5, height: 32), safeTop: 32)
        #expect(n == CGRect(x: 645.5, y: 924, width: 179, height: 32))
        // A display without a notch has no strips, or no safe area.
        #expect(Shelf.notch(screen: screen, left: nil, right: nil, safeTop: 0) == nil)
        #expect(Shelf.notch(screen: screen, left: CGRect(x: 0, y: 924, width: 645, height: 32), right: CGRect(x: 824, y: 924, width: 646, height: 32), safeTop: 0) == nil)
    }

    @Test func anotherNotchAppKeepsTheNotch() {
        let notch = CGRect(x: 645.5, y: 0, width: 179, height: 32)
        let system = [Shelf.ScreenWindow(owner: "Window Server", pid: 1, layer: 24, bounds: CGRect(x: 0, y: 0, width: 1470, height: 33)),
                      Shelf.ScreenWindow(owner: "Dock", pid: 2, layer: 20, bounds: CGRect(x: 0, y: 0, width: 1470, height: 956)),
                      Shelf.ScreenWindow(owner: "Control Center", pid: 3, layer: 25, bounds: CGRect(x: 1200, y: 0, width: 200, height: 33))]
        // macOS's own windows across the top are not a notch app.
        #expect(!Shelf.notchTaken(system, notch: notch, ownPid: 99))
        // A notch app keeps a window over the notch: Tarn leaves it alone.
        let other = Shelf.ScreenWindow(owner: "NotchNook", pid: 50, layer: 25, bounds: CGRect(x: 585, y: 0, width: 300, height: 120))
        #expect(Shelf.notchTaken(system + [other], notch: notch, ownPid: 99))
        // Tarn's own window there doesn't count, nor an ordinary app window that reaches the top.
        #expect(!Shelf.notchTaken(system + [Shelf.ScreenWindow(owner: "Tarn", pid: 99, layer: 25, bounds: other.bounds)], notch: notch, ownPid: 99))
        #expect(!Shelf.notchTaken(system + [Shelf.ScreenWindow(owner: "Safari", pid: 51, layer: 0, bounds: CGRect(x: 0, y: 0, width: 1470, height: 956))], notch: notch, ownPid: 99))
        // A status item beside the notch doesn't cover it.
        #expect(!Shelf.notchTaken(system + [Shelf.ScreenWindow(owner: "Bartender", pid: 52, layer: 25, bounds: CGRect(x: 830, y: 0, width: 60, height: 32))], notch: notch, ownPid: 99))
    }

    @Test func aBigBatchSharesTheModelsReading() {
        #expect(Shelf.charsPerFile(count: 2) == 2000)
        #expect(Shelf.charsPerFile(count: 9) == 1000)
        #expect(Shelf.charsPerFile(count: 40) == 300)
        let text = Shelf.describe([("a.pdf", String(repeating: "x", count: 5000)), ("b.png", "  ")])
        #expect(text.contains("File 1: a.pdf\n" + String(repeating: "x", count: 2000) + "\n"))
        #expect(text.hasSuffix("File 2: b.png\n(no readable text)"))
    }

    @Test func threeActionsAtMost() {
        #expect(ShelfAction.allCases.count == 3)
        #expect(ShelfAction.allCases.map(\.label) == ["Rename & organize", "Summarize", "Extract table"])
    }
}

@Suite("Asking for Accessibility and the microphone")
@MainActor
struct AccessAskTests {
    @Test func allowAsksMacOSOnceThenOpensSettings() {
        let a = AccessibilityAccess(forced: nil)
        var asked = 0, opened = 0, saved: [Bool] = []
        var granted = false
        a.check = { granted }
        a.askMacOS = { asked += 1 }
        a.openSettings = { opened += 1 }
        a.saveAsked = { saved.append($0) }
        a.refresh()
        #expect(!a.granted && a.buttonTitle == "Allow")
        a.allow()
        #expect(asked == 1 && opened == 0 && saved == [true])
        #expect(a.buttonTitle == "Open Settings")
        a.allow()
        // Later presses open Settings, and ask again so Tarn is back in the list if it was removed.
        #expect(asked == 2 && opened == 1)
        // Back from Settings and still off: the row explains the switch-is-on-but-doesn't-count case.
        #expect(!a.stuck)
        a.cameBack()
        #expect(a.stuck)
        // The person flips the switch in System Settings: it shows at the next check, and Tarn is told.
        var told = 0
        a.onGranted = { told += 1 }
        granted = true
        a.refresh()
        #expect(a.granted && told == 1 && !a.stuck)
        a.allow()
        #expect(asked == 2 && opened == 1)
    }

    @Test func theMicrophoneIsAskedOnceAndARefusalOpensSettings() async {
        let m = MicrophoneAccess(forced: nil)
        var state = MicrophoneAccess.State.notAsked
        var asked = 0, opened = 0
        m.check = { state }
        m.askMacOS = { asked += 1; state = .refused; return false }
        m.openSettings = { opened += 1 }
        m.refresh()
        #expect(m.buttonTitle == "Allow")
        #expect(await m.allow() == false)
        #expect(asked == 1 && m.state == .refused && m.buttonTitle == "Open Settings")
        #expect(await m.allow() == false)
        #expect(asked == 1 && opened == 1)
        state = .granted
        #expect(await m.allow())
    }

    @Test func theCardShowsOnceForPeopleWhoHadTarnBefore() {
        #expect(TypeIntro.shows(onboarded: true, alreadyShown: false, accessibility: false, microphone: false))
        #expect(TypeIntro.shows(onboarded: true, alreadyShown: false, accessibility: true, microphone: false))
        #expect(!TypeIntro.shows(onboarded: true, alreadyShown: true, accessibility: false, microphone: false))
        // During onboarding the step asks instead; with both already allowed there is nothing to ask.
        #expect(!TypeIntro.shows(onboarded: false, alreadyShown: false, accessibility: false, microphone: false))
        #expect(!TypeIntro.shows(onboarded: true, alreadyShown: false, accessibility: true, microphone: true))
    }

    @Test func settingsFromBeforeGetTheNewDefaults() throws {
        // A settings file saved by 0.3.0: "Paste for me" off, none of the new keys.
        let old = #"{"onboarded": true, "pasteForMe": false, "screenAsk": true}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(old.utf8))
        #expect(s.typeForMe && s.talk && s.talkClean && s.shelf)
        #expect(!s.typeIntroShown && !s.accessibilityAsked)
        // And they survive a save.
        var changed = s
        changed.talk = false
        changed.typeIntroShown = true
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(changed))
        #expect(!back.talk && back.typeIntroShown && back.typeForMe)
    }
}

@Suite("The conversation can leave its picture behind")
struct TextOnlyRequestTests {
    @Test func aRewriteOfTheirOwnTextCarriesNoPicture() {
        var s = ScreenAskSession(kind: .write)
        let picture = Attachment(id: "p", name: "Where you’re writing", kind: .image, size: 10, text: "")
        s.add(picture, mode: .fresh, kind: .write)
        let own = Attachment(id: "t", name: "Their text", kind: .text, size: 3, text: "teh")
        let m = s.submit("", instruction: "Fix", label: "Fix", context: [own], withCaptures: false)
        #expect(m?.attachments?.map(\.id) == ["t"])
        // The picture is still waiting for a request that needs it (Draft a reply).
        #expect(s.pending.map(\.id) == ["p"])
        let reply = s.submit("", instruction: "Reply", label: "Draft a reply")
        #expect(reply?.attachments?.map(\.id) == ["p"])
        #expect(s.pending.isEmpty)
    }
}

@Suite("Shelf: dropping more files")
struct ShelfTakingTests {
    private func u(_ name: String) -> URL { URL(fileURLWithPath: "/tmp/shelf/\(name)") }

    @Test func droppingOneByOneAddsUp() {
        var held = Shelf.taking([u("a.pdf")], onto: [], adding: false)
        held = Shelf.taking([u("b.png")], onto: held, adding: true)
        held = Shelf.taking([u("c.txt"), u("d.txt")], onto: held, adding: true)
        #expect(held.map(\.lastPathComponent) == ["a.pdf", "b.png", "c.txt", "d.txt"])
    }

    @Test func theSameFileIsHeldOnce() {
        let held = Shelf.taking([u("a.pdf"), u("b.png"), u("b.png")], onto: [u("a.pdf")], adding: true)
        #expect(held.map(\.lastPathComponent) == ["a.pdf", "b.png"])
        // The same file by another spelling of its path.
        let again = Shelf.taking([URL(fileURLWithPath: "/tmp/shelf/../shelf/a.pdf")], onto: [u("a.pdf")], adding: true)
        #expect(again.count == 1)
    }

    @Test func afterAResultADropStartsAfresh() {
        #expect(Shelf.taking([u("new.pdf")], onto: [u("old.pdf")], adding: false).map(\.lastPathComponent) == ["new.pdf"])
    }
}
