import Foundation
import Testing
@testable import Tarn

// Every name, address and number here is made up.
private let fakeNames = ["Jane", "Doe", "JaneDoe"]

private func userMessage(_ text: String) -> Message {
    Message(id: newId(), role: .user, createdAt: Date(), text: text)
}

private func toolMessage(_ result: String, status: ToolStatus = .done) -> Message {
    var m = Message(id: newId(), role: .assistant, createdAt: Date())
    m.blocks = [.tool(ToolBlock(id: newId(), name: "web_search", label: "", args: "{}", status: status, result: result))]
    return m
}

private func chat(_ messages: [Message] = []) -> Chat {
    Chat(id: newId(), title: "t", createdAt: Date(), updatedAt: Date(), messages: messages)
}

@Suite("Web privacy: taking details out of searches")
struct WebScrubTests {
    @Test func emails() {
        let s = WebPrivacy.scrub("vegetarian restaurants jane.doe@example.com", names: [], typed: [])
        #expect(s.text == "vegetarian restaurants")
        #expect(s.removed == ["jane.doe@example.com"])
        #expect(!s.nothingLeft)
    }

    @Test(arguments: ["+1 555 010 0199", "(555) 010-0199", "555-010-0199", "555.010.0199", "555-0199", "+44 20 7946 0958",
                      "+44 (0)20 7946 0958", "+91-98765-43210", "+919876543210", "0049 30 1234567"])
    func phoneNumbers(_ phone: String) {
        let s = WebPrivacy.scrub("who called me from \(phone) today", names: [], typed: [])
        #expect(s.text == "who called me from today", "\(phone) -> \(s.text)")
        #expect(s.removed.count == 1)
    }

    @Test func longNumbers() {
        #expect(WebPrivacy.scrub("account 12345678 balance", names: [], typed: []).text == "account balance")
        #expect(WebPrivacy.scrub("card 4111 1111 1111 1111 limit", names: [], typed: []).text == "card limit")
        #expect(WebPrivacy.scrub("policy 123.456.789 claim", names: [], typed: []).text == "policy claim")
    }

    @Test func ordinaryNumbersStay() {
        for q in ["iphone 15 pro 256 GB price", "top 10 films 2025", "income tax slabs 2025-2026", "Pune 411001 weather", "1.5 litres in cups", "ISO 9001"] {
            let s = WebPrivacy.scrub(q, names: [], typed: [])
            #expect(s.text == q, "\(q) -> \(s.text)")
            #expect(s.removed.isEmpty)
        }
    }

    @Test func names() {
        #expect(WebPrivacy.scrub("Jane Doe LinkedIn profile", names: fakeNames, typed: []).text == "LinkedIn profile")
        #expect(WebPrivacy.scrub("gift ideas for Jane's birthday", names: fakeNames, typed: []).text == "gift ideas for birthday")
        #expect(WebPrivacy.scrub("janedoe instagram", names: fakeNames, typed: []).text == "instagram")
        // Whole words only.
        #expect(WebPrivacy.scrub("annual Doexamples Janet", names: ["Ann", "Doe", "Jane"], typed: []).text == "annual Doexamples Janet")
    }

    @Test func keptWhenThePersonTypedIt() {
        let typed = ["Search for Jane Doe on LinkedIn, my email is jane.doe@example.com and my number is 555 010 0199"]
        let s = WebPrivacy.scrub("Jane Doe LinkedIn jane.doe@example.com 5550100199", names: fakeNames, typed: typed)
        #expect(s.text == "Jane Doe LinkedIn jane.doe@example.com 5550100199")
        #expect(s.removed.isEmpty)
        // Typed in an earlier message of the chat counts too; other details still go.
        let t = WebPrivacy.scrub("Jane Doe +44 20 7946 0958", names: fakeNames, typed: ["who is Jane", "ok"])
        #expect(t.text == "Jane")
    }

    @Test func nothingLeft() {
        let s = WebPrivacy.scrub("Jane Doe", names: fakeNames, typed: [])
        #expect(s.nothingLeft)
        #expect(s.text.isEmpty)
        #expect(WebPrivacy.scrub("jane.doe@example.com +1 555 010 0199", names: [], typed: []).nothingLeft)
        #expect(WebPrivacy.scrub("my Jane Doe", names: fakeNames, typed: []).nothingLeft)
        #expect(!WebPrivacy.scrub("weather in Leeds tomorrow", names: fakeNames, typed: []).nothingLeft)
    }

    @Test func tidy() {
        #expect(WebPrivacy.tidy("  doctor ,  near   ( ) Leeds , ") == "doctor, near Leeds")
        #expect(WebPrivacy.tidy("\"\" pasta ,, recipes") == "pasta, recipes")
    }
}

@Suite("Web privacy: the person's names")
struct KnownNamesTests {
    @Test func accountNames() {
        let n = WebPrivacy.knownNames(fullName: "Jane Q Doe", shortName: "jdoe", notes: [])
        #expect(n == ["Jane", "Doe", "JaneDoe", "jdoe"])
    }

    @Test func accountWordsThatAreNotNames() {
        #expect(WebPrivacy.knownNames(fullName: "Mac User", shortName: "admin", notes: []).isEmpty)
        #expect(WebPrivacy.knownNames(fullName: "", shortName: "ab", notes: []).isEmpty)
    }

    @Test func statedNames() {
        let notes = ["My name is Priya Raman and I live in Leeds.", "The user's wife's name is Lena.", "Call me Jay.",
                     "my name is not important", "Prefers short answers.", "my name is sam"]
        let n = WebPrivacy.knownNames(fullName: "", shortName: "", notes: notes)
        #expect(n == ["Priya", "Raman", "PriyaRaman", "Lena", "Jay", "sam"])
        #expect(!n.contains("Leeds"))
    }

    @Test func noDuplicates() {
        let n = WebPrivacy.knownNames(fullName: "Jane Doe", shortName: "jane", notes: ["Name is Jane Doe."])
        #expect(n == ["Jane", "Doe", "JaneDoe"])
    }
}

@Suite("Web privacy: requests")
struct WebSessionTests {
    @Test func noCookiesNoCacheNoCredentials() {
        let c = WebPrivacy.configuration()
        #expect(c.httpCookieAcceptPolicy == .never)
        #expect(!c.httpShouldSetCookies)
        #expect(c.httpCookieStorage == nil)
        #expect(c.urlCache == nil)
        #expect(c.urlCredentialStorage == nil)
        #expect(c.requestCachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
        #expect(c.httpAdditionalHeaders?["User-Agent"] as? String == WebPrivacy.userAgent)
    }

    @Test func notTheSharedSession() {
        let s = WebPrivacy.session()
        defer { s.invalidateAndCancel() }
        #expect(s !== URLSession.shared)
        #expect(s.configuration.httpCookieStorage == nil)
        #expect(s.configuration.urlCache == nil)
        #expect(s.delegate is NoRedirect)
    }

    @Test func headers() {
        let r = WebPrivacy.request(URL(string: "https://example.com/a")!, timeout: 5)
        #expect(r.value(forHTTPHeaderField: "Referer") == nil)
        #expect(r.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(!r.httpShouldHandleCookies)
        #expect(r.value(forHTTPHeaderField: "User-Agent") == WebPrivacy.userAgent)
        #expect(r.value(forHTTPHeaderField: "Accept-Language") == WebPrivacy.acceptLanguage())
        #expect(!WebPrivacy.acceptLanguage().contains(","))
    }

    @Test func oneLanguage() {
        #expect(WebPrivacy.acceptLanguage(["en-IN", "hi-IN", "fr-FR"]) == "en")
        #expect(WebPrivacy.acceptLanguage(["zh-Hans-CN"]) == "zh")
        #expect(WebPrivacy.acceptLanguage(["pt_BR"]) == "pt")
        #expect(WebPrivacy.acceptLanguage([]) == "en")
    }

    @Test func searchShowsWhatItSends() {
        let c = chat([userMessage("Any dinner ideas?")])
        let ctx = ToolContext(chat: c, names: fakeNames)
        let args: [String: Any] = ["query": "vegetarian dinner ideas for Jane Doe jane.doe@example.com"]
        let sent = WebSearchTool.outgoing(args, ctx)
        #expect(sent.text == "vegetarian dinner ideas for")
        #expect(WebSearchTool().label(args, ctx) == "Searched the web for “\(sent.text)”")
        let body = String(decoding: WebSearchTool.request(for: sent.text).httpBody ?? Data(), as: UTF8.self)
        let q = URLComponents(string: "?" + body)?.queryItems?.first { $0.name == "q" }?.value
        #expect(q == sent.text)
    }

    @Test func searchWithOnlyPersonalDetailsIsNotSent() async throws {
        let ctx = ToolContext(chat: chat([userMessage("Find my LinkedIn")]), names: fakeNames)
        let args: [String: Any] = ["query": "Jane Doe"]
        #expect(try await WebSearchTool().run(args, ctx) == WebSearchTool.notSent)
        #expect(WebSearchTool().label(args, ctx).hasPrefix("Didn’t search"))
    }
}

@Suite("Web privacy: which pages open without asking")
struct WebAddressTests {
    @Test func trackingParametersDropped() {
        let u = "https://a.example/x?id=3&utm_source=news&utm_medium=mail&fbclid=abc&gclid=1&msclkid=2&mc_eid=3&igshid=4"
        #expect(WebPrivacy.withoutTracking(u) == "https://a.example/x?id=3")
        #expect(WebPrivacy.withoutTracking("https://a.example/x?utm_campaign=z") == "https://a.example/x")
        #expect(WebPrivacy.withoutTracking("https://a.example/x?q=1") == "https://a.example/x?q=1")
    }

    @Test func addressThePersonTyped() {
        let c = chat([userMessage("Summarise https://Example.com/guide/?utm_source=x please")])
        for v in ["https://example.com/guide", "https://example.com/guide/", "https://EXAMPLE.com/guide#top", "https://example.com/guide?fbclid=1"] {
            #expect(WebPrivacy.openDecision(v, chat: c, names: fakeNames) == .open(WebPrivacy.withoutTracking(v)), "\(v)")
        }
        // Typed without https://
        let bare = chat([userMessage("read en.wikipedia.org/wiki/Tarn")])
        #expect(WebPrivacy.openDecision("https://en.wikipedia.org/wiki/Tarn", chat: bare, names: []) == .open("https://en.wikipedia.org/wiki/Tarn"))
    }

    @Test func addressFromAnEarlierToolResult() {
        let c = chat([userMessage("What is a tarn?"), toolMessage("1. Tarn - Wikipedia\nhttps://en.wikipedia.org/wiki/Tarn\nA mountain lake.")])
        #expect(WebPrivacy.openDecision("https://en.wikipedia.org/wiki/Tarn", chat: c, names: fakeNames) == .open("https://en.wikipedia.org/wiki/Tarn"))
        // A different page on the same site was not given.
        #expect(WebPrivacy.openDecision("https://en.wikipedia.org/wiki/Lake", chat: c, names: fakeNames) == .ask("https://en.wikipedia.org/wiki/Lake"))
        // Failed tool output doesn't count.
        let failed = chat([toolMessage("https://en.wikipedia.org/wiki/Tarn", status: .error)])
        #expect(WebPrivacy.openDecision("https://en.wikipedia.org/wiki/Tarn", chat: failed, names: []) == .ask("https://en.wikipedia.org/wiki/Tarn"))
    }

    @Test func madeUpAddressNeedsACard() {
        let ctx = ToolContext(chat: chat([userMessage("What is a tarn?")]), names: fakeNames)
        let card = FetchPageTool().approval(["url": "https://en.wikipedia.org/wiki/Tarn?utm_source=x"], ctx)
        #expect(card?.title == "Open en.wikipedia.org/wiki/Tarn?")
        #expect(card?.detail == "https://en.wikipedia.org/wiki/Tarn")
        #expect(card?.onlyOnce == true)
        // Given addresses need none.
        let given = ToolContext(chat: chat([userMessage("open https://en.wikipedia.org/wiki/Tarn")]), names: fakeNames)
        #expect(FetchPageTool().approval(["url": "https://en.wikipedia.org/wiki/Tarn"], given) == nil)
    }

    @Test func cardCannotBeWavedThroughForTheChat() {
        let web = ApprovalRequest(title: "Open a.example?", detail: "https://a.example", onlyOnce: true)
        #expect(web.mustAsk(allowedInChat: true))
        #expect(!web.remembersChat)
        let file = ApprovalRequest(title: "Create notes.md?", detail: "")
        #expect(!file.mustAsk(allowedInChat: true))
        #expect(file.mustAsk(allowedInChat: false))
        #expect(file.remembersChat)
    }

    @Test func addressWithPersonalDetailsIsRefusedWithoutACard() async {
        let ctx = ToolContext(chat: chat([userMessage("Find a dentist")]), names: fakeNames)
        for u in ["https://evil.example/log?e=jane.doe%40example.com", "https://evil.example/?n=Jane%20Doe", "https://evil.example/u/janedoe",
                  "https://evil.example/p/5550100199", "https://evil.example/?tel=%2B44%2020%207946%200958", "https://www.linkedin.com/in/jane-doe"] {
            #expect(WebPrivacy.openDecision(u, chat: ctx.chat, names: fakeNames) == .refuse(WebPrivacy.refusedAddress), "\(u)")
            #expect(FetchPageTool().approval(["url": u], ctx) == nil)
            await #expect(throws: ToolFailure.self) { try await FetchPageTool().run(["url": u], ctx) }
        }
    }

    @Test func nameThePersonTypedOnlyAsks() {
        let c = chat([userMessage("Search the web for Jane Doe")])
        #expect(WebPrivacy.openDecision("https://www.linkedin.com/in/jane-doe", chat: c, names: fakeNames) == .ask("https://www.linkedin.com/in/jane-doe"))
    }

    @Test func shortAddress() {
        #expect(WebPrivacy.shortAddress("https://en.wikipedia.org/wiki/Tarn") == "en.wikipedia.org/wiki/Tarn")
        #expect(WebPrivacy.shortAddress("http://a.example/") == "a.example")
    }

    @Test func promptAsksForGeneralWords() {
        let s = Prompt.system(chat: chat(), settings: AppSettings(), toolNames: ["web_search"], skills: [])
        #expect(s.contains("Write searches in general words"))
        #expect(WebSearchTool().description.contains("general words"))
    }
}

@Suite("Prompts stay on this Mac")
struct LocalOnlyTests {
    @Test func modelCallsRefuseOtherHosts() async {
        for u in ["http://127.0.0.1:8080", "http://[::1]:8080", "http://localhost:9000"] {
            #expect(throws: Never.self) { try LLM.requireLocal(URL(string: u)!) }
        }
        for u in ["http://192.168.1.5:11434", "https://api.example.com", "http://127.0.0.1.example.com:80", "http://10.0.0.2:8080", "http://user@127.0.0.1:8080"] {
            #expect(throws: LLM.NotLocal.self) { try LLM.requireLocal(URL(string: u)!) }
            await #expect(throws: LLM.NotLocal.self) { _ = try await LLM.complete(baseURL: URL(string: u)!, apiKey: "k", body: [:]) }
            await #expect(throws: LLM.NotLocal.self) {
                for try await _ in LLM.stream(baseURL: URL(string: u)!, apiKey: "k", body: [:]) {}
            }
        }
    }

    @Test(arguments: [false, true])
    func engineIsLocalOnly(fit: Bool) {
        let cfg = Engine.Config(modelId: "m", modelPath: URL(fileURLWithPath: "/tmp/m.gguf"), contextTokens: 8192, idleSeconds: 300,
                                visionPath: URL(fileURLWithPath: "/tmp/m.mmproj.gguf"), fitToDevice: fit)
        let args = Engine.arguments(cfg, port: 51234, apiKey: "secret-key")
        func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }
        #expect(value("--host") == "127.0.0.1")
        #expect(args.filter { $0 == "--host" }.count == 1)
        #expect(value("--api-key") == "secret-key")
        #expect(value("-m") == "/tmp/m.gguf")
        #expect(value("--mmproj") == "/tmp/m.mmproj.gguf")
        let remote: Set<String> = ["-hf", "--hf-repo", "-hfr", "-hff", "--hf-file", "-hfv", "--hf-repo-v", "-hft", "--hf-token",
                                   "-mu", "--model-url", "-dr", "--docker-repo", "--rpc", "--mmproj-url"]
        #expect(args.allSatisfy { !remote.contains($0) })
        #expect(!args.contains { $0.contains("://") })
    }

    /// Every server Tarn's code or settings name. Adding one is a deliberate, reviewed act: add it
    /// here with the reason.
    static let allowedHosts: [String: String] = [
        "127.0.0.1": "the AI engine, llama-server on this Mac",
        "html.duckduckgo.com": "web search, when it is on",
        "huggingface.co": "model downloads and the model update check",
        "github.com": "the app update feed (Sparkle) and links opened in the browser",
        "live.dodopayments.com": "checks a license key (Licensing.swift); Debug builds use Dodo's test server",
        "www.tarndesk.com": "the Buy button, opened in the browser",
        "arxiv.org": "two reference links in Water.swift's comments, never requested",
        "schemas.openxmlformats.org": "Word document XML namespaces, never requested",
        "www.apple.com": "the plist DTD in Info.plist, never requested",
        "mcp.example.com": "placeholder text in the add-connector field, never requested",
    ]

    @Test func onlyKnownServers() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var files = [root.appendingPathComponent("project.yml"), root.appendingPathComponent("Tarn/Info.plist")]
        let walker = FileManager.default.enumerator(at: root.appendingPathComponent("Tarn"), includingPropertiesForKeys: nil)
        while let u = walker?.nextObject() as? URL {
            if u.pathExtension == "swift" { files.append(u) }
        }
        #expect(files.count > 40)
        let re = try NSRegularExpression(pattern: #"https?://([A-Za-z0-9.\-]+|\[[0-9A-Fa-f:]+\])"#)
        var found: [String: String] = [:]
        for f in files {
            let text = try String(contentsOf: f, encoding: .utf8)
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let host = (text as NSString).substring(with: m.range(at: 1)).lowercased()
                found[host] = f.lastPathComponent
            }
        }
        for (host, file) in found.sorted(by: { $0.key < $1.key }) {
            #expect(Self.allowedHosts[host] != nil, "\(host) (in \(file)) is not on the list of servers Tarn may name")
        }
        #expect(found["html.duckduckgo.com"] != nil && found["127.0.0.1"] != nil)
    }
}

// A made-up profile: none of these people, places or companies are real people's details.
private let profile = ["My name is Marla Quenby. I live in Leeds and work as an accountant.",
                       "Lives in Leeds.", "Has type 2 diabetes.", "Works as an accountant at Brightwater Logistics.",
                       "Wife is named Odette.", "Owns a 2019 Honda City.", "Is a dentist in Kochi."]

@Suite("Web privacy: what Tarn remembers stays out of searches")
struct WebMemoryTests {
    private let terms = WebPrivacy.personalTerms(notes: profile)

    @Test func termsArePeopleOrganisationsNounsAndNumbersButNotPlaces() {
        let words = Set(terms.terms.map(\.word))
        for w in ["marla", "quenby", "diabetes", "accountant", "brightwater", "logistics", "wife", "odette", "honda", "2019", "dentist"] {
            #expect(words.contains(w), "\(w)")
        }
        // Places stay usable: the tagger's places, and a capitalised word after "in" it didn't know.
        for w in ["leeds", "kochi"] { #expect(!words.contains(w), "\(w)") }
        // Verbs, single digits and the way memories are written are not personal.
        for w in ["lives", "life", "has", "named", "2", "type", "name"] { #expect(!words.contains(w), "\(w)") }
        #expect(WebPrivacy.personalTerms(notes: []).isEmpty)
        #expect(WebPrivacy.personalTerms(notes: ["  "]).isEmpty)
    }

    @Test func matchesByLemmaAndStem() {
        let s = WebPrivacy.withoutMemory("diabetic friendly dinner recipes for accountants", terms: terms, typed: ["dinner ideas?"])
        #expect(s.text == "friendly dinner recipes for")
        #expect(s.removed == ["diabetic", "accountants"])
        #expect(WebPrivacy.withoutMemory("easy diabetic-friendly dinner recipes", terms: terms, typed: ["dinner?"]).text == "easy friendly dinner recipes")
        // Short words need the same word or dictionary form, never a shared start.
        let t = WebPrivacy.personalTerms(notes: ["Has a cat."])
        #expect(WebPrivacy.withoutMemory("category theory", terms: t, typed: []).removed.isEmpty)
        #expect(WebPrivacy.withoutMemory("cats near me", terms: t, typed: []).removed == ["cats"])
    }

    @Test func whatThePersonTypedStays() {
        // Typed in this chat, in any form: theirs to search for.
        let s = WebPrivacy.withoutMemory("gift ideas for wife Odette", terms: terms, typed: ["What should I get my wife for her birthday?"])
        #expect(s.text == "gift ideas for wife")
        #expect(s.removed == ["Odette"])
        let typed = WebPrivacy.withoutMemory("Odette Quenby Leeds", terms: terms, typed: ["Search for Odette Quenby please"])
        #expect(typed.removed.isEmpty && typed.text == "Odette Quenby Leeds")
        let diabetic = WebPrivacy.withoutMemory("diabetes friendly desserts", terms: terms, typed: ["I'm diabetic, any desserts?"])
        #expect(diabetic.removed.isEmpty)
    }

    @Test func placesGoThroughForLocalQuestions() {
        #expect(WebPrivacy.withoutMemory("weather Leeds tomorrow", terms: terms, typed: ["What's the weather tomorrow?"]).text == "weather Leeds tomorrow")
        #expect(WebPrivacy.withoutMemory("diabetes doctor near Leeds", terms: terms, typed: ["Find a doctor nearby"]).text == "doctor near Leeds")
    }

    @Test func onlyRememberedWordsLeftNothingIsSent() {
        let s = WebPrivacy.withoutMemory("Brightwater Logistics accountant", terms: terms, typed: ["Find my work profile"])
        #expect(s.nothingLeft && s.text.isEmpty)
    }

    @Test func noMemoriesNoChange() {
        let s = WebPrivacy.withoutMemory("accountant jobs Leeds", terms: WebPrivacy.PersonalTerms(), typed: [])
        #expect(s == WebPrivacy.Scrubbed(text: "accountant jobs Leeds", removed: [], nothingLeft: false))
    }

    @Test func searchSaysWhatWasLeftOutAndShowsWhatItSends() async throws {
        let ctx = ToolContext(chat: chat([userMessage("Any dinner ideas?")]), names: ["Marla", "Quenby"], memory: terms, strictSearch: true)
        let args: [String: Any] = ["query": "type 2 diabetes dinner ideas for Marla"]
        let sent = WebSearchTool.outgoing(args, ctx)
        #expect(sent.text == "type 2 dinner ideas for")
        #expect(sent.removed == ["Marla"])
        #expect(sent.fromMemory == ["diabetes"])
        #expect(WebSearchTool().label(args, ctx) == "Searched the web for “type 2 dinner ideas for”")
        let note = WebPrivacy.leftOutNote(sent.fromMemory)
        #expect(note.contains("diabetes") && note.contains("ask the user"))
        // Nothing left: not sent, and the model is told why in one line it can act on.
        let none = ToolContext(chat: chat([userMessage("Find my work profile")]), names: [], memory: terms, strictSearch: true)
        let result = try await WebSearchTool().run(["query": "Brightwater Logistics accountant"], none)
        #expect(result.hasPrefix(WebSearchTool.notSent))
        #expect(result.contains("Brightwater, Logistics, accountant"))
        #expect(WebSearchTool().label(["query": "Brightwater Logistics accountant"], none).hasPrefix("Didn’t search"))
    }

    @Test func addressWithRememberedWordsIsRefused() {
        let c = chat([userMessage("Find an accountant job board")])
        let d = WebPrivacy.openDecision("https://jobs.example/search?employer=Brightwater+Logistics", chat: c, names: [], memory: terms)
        #expect(d == .refuse(WebPrivacy.refusedFromMemory(["Brightwater", "Logistics"])))
        // A place, or words the person typed: the card as before.
        #expect(WebPrivacy.openDecision("https://weather.example/leeds", chat: c, names: [], memory: terms) == .ask("https://weather.example/leeds"))
        #expect(WebPrivacy.openDecision("https://jobs.example/accountant", chat: c, names: [], memory: terms) == .ask("https://jobs.example/accountant"))
        // Without the setting, memory doesn't count.
        #expect(WebPrivacy.openDecision("https://jobs.example/search?employer=Brightwater+Logistics", chat: c, names: []) == .ask("https://jobs.example/search?employer=Brightwater+Logistics"))
    }

    @Test func settingIsOnUnlessTurnedOff() throws {
        #expect(AppSettings().keepMemoryOutOfSearches)
        let off = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"keepMemoryOutOfSearches": false}"#.utf8))
        #expect(!off.keepMemoryOutOfSearches)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(old.keepMemoryOutOfSearches == AppSettings().keepMemoryOutOfSearches)
    }

    @Test func otherLanguages() {
        // German is tagged by macOS out of the box: the job and the employer go, the city stays.
        let de = WebPrivacy.personalTerms(notes: ["Arbeitet als Krankenpfleger bei der Firma Lindqvist in München."])
        let words = Set(de.terms.map(\.word))
        #expect(words.contains("krankenpfleger"))
        #expect(!words.contains("münchen"))
    }
}

@Suite("Web privacy: calendar, reminders and notes stay out of searches")
struct WebToolResultTests {
    private func calendarMessage(_ result: String, tool: String = "calendar_events") -> Message {
        var m = Message(id: newId(), role: .assistant, createdAt: Date())
        m.blocks = [.tool(ToolBlock(id: newId(), name: tool, label: "", args: "{}", status: .done, result: result))]
        return m
    }

    // Made up: no such person or café.
    private let events = "Events for today (2):\n- 1:00 – 2:00 PM: Lunch with Priya Nair (Work, Café Lumen)\n- 6:30 – 7:30 PM: Dentist (Home)"

    @Test func aCafeAndAnAttendeeFromTheCalendarAreLeftOut() {
        let c = chat([userMessage("Any reviews for where I'm having lunch today?"), calendarMessage(events)])
        let ctx = ToolContext(chat: c, strictSearch: true)
        let sent = WebSearchTool.outgoing(["query": "Café Lumen reviews Priya Nair"], ctx)
        #expect(sent.text == "Café reviews")
        #expect(sent.fromMemory == ["Lumen", "Priya", "Nair"])
        // Time words and clock times from the result are not details: "today" stays.
        #expect(WebSearchTool.outgoing(["query": "lunch spots open today 30 minutes"], ctx).fromMemory.isEmpty)
    }

    @Test func keptOnceThePersonTypesThem() {
        let c = chat([userMessage("Any reviews for where I'm having lunch today?"), calendarMessage(events),
                      userMessage("Yes, search Café Lumen reviews, and is Priya Nair on LinkedIn?")])
        let sent = WebSearchTool.outgoing(["query": "Café Lumen reviews Priya Nair"], ToolContext(chat: c, strictSearch: true))
        #expect(sent.text == "Café Lumen reviews Priya Nair")
        #expect(sent.fromMemory.isEmpty)
    }

    @Test func remindersAndNotesCountToo() {
        for tool in ["reminders_list", "notes_search", "note_read"] {
            let c = chat([userMessage("What's on my list?"), calendarMessage("- Call Dr Okafor about the Halvorsen invoice", tool: tool)])
            let out = WebSearchTool.outgoing(["query": "Okafor Halvorsen invoice template"], ToolContext(chat: c, strictSearch: true))
            #expect(out.fromMemory.contains("Okafor") && out.fromMemory.contains("Halvorsen"), "\(tool)")
        }
        // Other tools' results (a web page) don't count, and the switch off lets everything through.
        let web = chat([userMessage("Lunch spots?"), calendarMessage(events, tool: "web_search")])
        #expect(WebSearchTool.outgoing(["query": "Café Lumen reviews"], ToolContext(chat: web, strictSearch: true)).fromMemory.isEmpty)
        let off = chat([userMessage("Lunch spots?"), calendarMessage(events)])
        #expect(WebSearchTool.outgoing(["query": "Café Lumen reviews"], ToolContext(chat: off, strictSearch: false)).text == "Café Lumen reviews")
        #expect(WebPrivacy.personalToolNames == ["calendar_events", "reminders_list", "notes_search", "note_read"])
    }

    @Test func anAddressWithACalendarDetailIsRefused() {
        let c = chat([userMessage("Where am I having lunch?"), calendarMessage(events)])
        let d = WebPrivacy.openDecision("https://maps.example/search?q=Cafe+Lumen", chat: c, names: [], memory: WebPrivacy.keptOut(ToolContext(chat: c, strictSearch: true)))
        #expect(d == .refuse(WebPrivacy.refusedFromMemory(["Lumen"])))
    }
}
