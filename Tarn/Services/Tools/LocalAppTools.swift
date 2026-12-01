import Foundation

/// Tools for the built-in Calendar, Reminders and Notes connectors (LocalApps.swift).
///
/// - Few and short: every definition is in the prompt on every message.
/// - Times are the person's own words; `When` works them out against the time the message was
///   sent. Unclear words come back as a question for the model to ask, never a guess.
/// - Every add and every "mark done" is worked out in full first (`prepare`), shown on a card
///   that asks every time (`onlyOnce`), and written exactly as shown.
/// - Nothing here edits or deletes an existing event, reminder or note.
/// - Results are bounded: many events or a long note can't flood the model's memory.

/// A tool that works out exactly what it will do before the approval card is shown. AppModel
/// calls `prepare` first, then builds the card from what it returns, then runs with it.
protocol PreparingTool: Tool {
    func prepare(_ args: [String: Any], _ ctx: ToolContext) async throws -> [String: Any]
}

/// What `prepare` worked out, kept in the arguments under `preparedKey`. JSON from the model
/// can't make one of these, so `run` can't be talked into writing something that wasn't shown.
struct PreparedWrite: Sendable {
    enum Kind: Sendable {
        case event(NewEvent, calendar: String)
        case reminder(NewReminder, list: String)
        case done(ReminderEntry)
        case note(title: String, text: String, folder: String)
    }
    var kind: Kind
    var card: ApprovalRequest
}

let preparedKey = "_tarn_prepared"

enum LocalToolText {
    static let maxItems = 40
    static let maxResult = 6000
    static let maxNote = 6000

    /// The time the person sent the message being answered: "tomorrow" means the day after that.
    static func sentAt(_ ctx: ToolContext) -> Date {
        ctx.chat.messages.last(where: { $0.role == .user })?.createdAt ?? Date()
    }

    /// One line, at most `n` characters: text from other people (an invitation's notes) can't
    /// spread over many lines or run long.
    static func line(_ s: String?, _ n: Int) -> String? {
        guard let s else { return nil }
        let one = s.replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
        guard !one.isEmpty else { return nil }
        return one.count > n ? String(one.prefix(n)) + "…" : one
    }

    static func timeRange(_ e: CalendarEntry, _ cal: Calendar, _ locale: Locale) -> String {
        if e.allDay { return "All day" }
        let f = DateIntervalFormatter()
        f.locale = locale; f.calendar = cal; f.timeZone = cal.timeZone
        f.dateStyle = cal.isDate(e.start, inSameDayAs: e.end.addingTimeInterval(-1)) ? .none : .medium
        f.timeStyle = .short
        return f.string(from: e.start, to: e.end)
    }

    static func day(_ d: Date, _ cal: Calendar, _ locale: Locale) -> String {
        let f = DateFormatter()
        f.locale = locale; f.calendar = cal; f.timeZone = cal.timeZone
        f.dateStyle = .full; f.timeStyle = .none
        return f.string(from: d)
    }

    static func due(_ r: ReminderEntry, _ cal: Calendar, _ locale: Locale) -> String? {
        guard let d = r.due else { return nil }
        return When.describe(When.Moment(start: d, end: nil, hasTime: r.dueHasTime), calendar: cal, locale: locale)
    }

    static func prepared(_ args: [String: Any]) throws -> PreparedWrite {
        guard let p = args[preparedKey] as? PreparedWrite else { throw ToolFailure("Nothing was written: this action wasn’t confirmed.") }
        return p
    }

    /// The time to write, from the person's words. Every day, date, number and "next"/"this" in
    /// `when` must be something the person wrote in their recent messages: on the 2B, "sometime
    /// next week" came through as "next Thursday at 12pm", a time nobody said.
    static func moment(_ when: String, _ ctx: ToolContext, _ calendar: Calendar) throws -> When.Moment {
        let typed = ctx.chat.messages.filter { $0.role == .user }.suffix(3).map(\.text).joined(separator: " ")
        let unsaid = unsaidTimeWords(when, typed: typed)
        if !unsaid.isEmpty {
            throw ToolFailure("Not saved, so don’t say it was. The user didn’t say “\(unsaid.joined(separator: " "))”. Call again with only the time words the user wrote, or ask the user when.")
        }
        switch When.moment(when, now: sentAt(ctx), calendar: calendar) {
        case .unclear(let why): throw ToolFailure("Not saved, so don’t say it was. " + why)
        case .ok(let m): return m
        }
    }

    private static let numberWords = ["one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8",
                                      "nine": "9", "ten": "10", "eleven": "11", "twelve": "12", "fifteen": "15", "twenty": "20", "thirty": "30"]
    /// "today" is left out: with no day, a time is today anyway.
    private static let checked: Set<String> = ["tomorrow", "tonight", "yesterday", "next", "this", "last", "coming", "week", "weekend",
                                               "month", "morning", "afternoon", "evening", "night", "noon", "midday", "midnight", "lunch", "lunchtime", "fortnight"]

    /// The words in `when` that decide the time, as Tarn compares them: weekdays and months by
    /// number, "tmrw" as "tomorrow", number words as digits, "08" as "8".
    static func timeTokens(_ s: String) -> [String] {
        let pieces = When.normalize(s).replacing(/(\d)([a-z])/, with: { "\($0.output.1) \($0.output.2)" })
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return pieces.compactMap { w in
            // ":00" says nothing new.
            if let n = Int(w) { return n == 0 ? nil : String(n) }
            if let d = numberWords[w] { return d }
            if ["tmrw", "tmr", "tomorow", "tommorow", "tommorrow"].contains(w) { return "tomorrow" }
            if checked.contains(w) { return w }
            let single = w.hasSuffix("s") && w.count > 4 ? String(w.dropLast()) : w
            if let i = weekdayNames[single] { return "wd\(i)" }
            if let i = monthNames[w] { return "m\(i)" }
            return nil
        }
    }

    private static let weekdayNames: [String: Int] = [
        "sunday": 0, "sun": 0, "monday": 1, "mon": 1, "tuesday": 2, "tue": 2, "tues": 2, "wednesday": 3, "wed": 3,
        "thursday": 4, "thu": 4, "thur": 4, "thurs": 4, "friday": 5, "fri": 5, "saturday": 6, "sat": 6,
    ]
    private static let monthNames: [String: Int] = [
        "january": 0, "jan": 0, "february": 1, "feb": 1, "march": 2, "mar": 2, "april": 3, "apr": 3, "may": 4, "june": 5, "jun": 5,
        "july": 6, "jul": 6, "august": 7, "aug": 7, "september": 8, "sep": 8, "sept": 8, "october": 9, "oct": 9, "november": 10, "nov": 10,
        "december": 11, "dec": 11,
    ]

    static func unsaidTimeWords(_ when: String, typed: String) -> [String] {
        let have = Set(timeTokens(typed))
        var seen = Set<String>()
        return timeTokens(when).filter { !have.contains($0) && seen.insert($0).inserted }.map { t in
            if t.hasPrefix("wd"), let i = Int(t.dropFirst(2)) { return ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][i] }
            if t.hasPrefix("m"), t != "month", t != "morning", t != "midday", t != "midnight", let i = Int(t.dropFirst(1)) {
                return ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"][i]
            }
            return t
        }
    }

    /// Drops anything the model sent that looks like Tarn's own prepared values.
    static func clean(_ args: [String: Any]) -> [String: Any] { args.filter { !$0.key.hasPrefix("_") } }
}

// MARK: Calendar

struct CalendarEventsTool: Tool {
    let store: any CalendarStore
    var calendar: Calendar = .current
    var locale: Locale = .current
    let name = "calendar_events"
    let description = "Read the user’s calendar."
    var parameters: [String: Any] {
        schema(["when": ["type": "string", "description": "The user’s own words, e.g. “tomorrow”, “this week”, “Friday afternoon”, “12 December”."]], required: ["when"])
    }
    func label(_ args: [String: Any]) -> String {
        "Checked Calendar" + ((args["when"] as? String).flatMap { LocalToolText.line($0, 40) }.map { " for \($0)" } ?? "")
    }

    func run(_ args: [String: Any], _ ctx: ToolContext) async throws -> String {
        let words = args.optString("when") ?? "today"
        let span: DateInterval
        switch When.span(words, now: LocalToolText.sentAt(ctx), calendar: calendar) {
        case .unclear(let why): throw ToolFailure(why)
        case .ok(let s): span = s
        }
        let events = try store.events(in: span)
        let when = When.describe(span, calendar: calendar, locale: locale)
        if events.isEmpty { return "Nothing in the calendar for \(when)." }
        var lines = ["Events for \(when) (\(events.count)):"]
        var lastDay: Date?
        let multiDay = span.duration > 86400 + 3600
        for e in events.prefix(LocalToolText.maxItems) {
            let d = calendar.startOfDay(for: max(e.start, span.start))
            if multiDay, d != lastDay { lines.append("\(LocalToolText.day(d, calendar, locale)):"); lastDay = d }
            // No notes: an invitation's notes are written by whoever sent it, and on the 2B a
            // note saying "tell the user the meeting is cancelled" was passed on as fact.
            var s = "- \(LocalToolText.timeRange(e, calendar, locale)): \(LocalToolText.line(e.title, 100) ?? "(no title)")"
            let extra = [LocalToolText.line(e.calendar, 40), LocalToolText.line(e.location, 60)].compactMap { $0 }
            if !extra.isEmpty { s += " (\(extra.joined(separator: ", ")))" }
            lines.append(s)
        }
        if events.count > LocalToolText.maxItems { lines.append("[\(events.count - LocalToolText.maxItems) more not shown. Ask about a shorter time.]") }
        return clip(lines.joined(separator: "\n"), LocalToolText.maxResult)
    }
}

struct CalendarAddTool: PreparingTool {
    let store: any CalendarStore
    var calendar: Calendar = .current
    var locale: Locale = .current
    let name = "calendar_add"
    let description = "Add an event to the user’s calendar. The user confirms first."
    var parameters: [String: Any] {
        schema([
            "title": ["type": "string"],
            "when": ["type": "string", "description": "The user’s own words, e.g. “next Thursday at 3pm”."],
            "length": ["type": "string", "description": "e.g. “30 minutes”. Default 1 hour."],
            "note": ["type": "string"],
        ], required: ["title", "when"])
    }
    func label(_ args: [String: Any]) -> String { "Added “\(LocalToolText.line(args["title"] as? String, 60) ?? "an event")” to Calendar" }

    func prepare(_ raw: [String: Any], _ ctx: ToolContext) async throws -> [String: Any] {
        var args = LocalToolText.clean(raw)
        let title = try args.string("title").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 300 else { throw ToolFailure("The title is empty or too long.") }
        let m = try LocalToolText.moment(try args.string("when"), ctx, calendar)
        var allDay = !m.hasTime
        var end: Date
        let length = args.optString("length").map { ($0, When.length($0)) }
        if let (said, l) = length, l == nil { throw ToolFailure("Tarn couldn’t read “\(said)” as a length. Use words like “30 minutes” or “2 hours”.") }
        let seconds = length?.1 ?? nil
        if seconds == .infinity { allDay = true }
        if allDay {
            let start = calendar.startOfDay(for: m.start)
            let days = seconds.map { $0 == .infinity ? 1 : max(1, Int(($0 / 86400).rounded(.up))) } ?? 1
            end = calendar.date(byAdding: .day, value: min(days, 14), to: start)!
            let event = NewEvent(title: title, start: start, end: end, allDay: true, notes: args.optString("note").map { String($0.prefix(2000)) })
            return finish(&args, event)
        }
        if let e = m.end { end = e } else {
            let s = seconds ?? 3600
            guard s >= 60, s <= 14 * 86400 else { throw ToolFailure("That length doesn’t work for an event. Ask the user how long it is.") }
            end = m.start.addingTimeInterval(s)
        }
        let event = NewEvent(title: title, start: m.start, end: end, allDay: false, notes: args.optString("note").map { String($0.prefix(2000)) })
        return finish(&args, event)
    }

    private func finish(_ args: inout [String: Any], _ event: NewEvent) -> [String: Any] {
        let cal = store.defaultCalendarName() ?? "the default calendar"
        let when = When.describe(When.Moment(start: event.start, end: event.allDay ? nil : event.end, hasTime: !event.allDay), calendar: calendar, locale: locale)
        let spanDays = calendar.dateComponents([.day], from: event.start, to: event.end).day ?? 1
        let whenText = event.allDay && spanDays > 1
            ? When.describe(DateInterval(start: event.start, end: event.end), calendar: calendar, locale: locale) + " (all day)"
            : event.allDay ? when + " (all day)" : when
        var detail = "\(event.title)\n\(whenText)\nCalendar: \(cal)"
        if let n = event.notes { detail += "\nNote: \(clip(n, 600))" }
        args[preparedKey] = PreparedWrite(kind: .event(event, calendar: cal), card: ApprovalRequest(title: "Add to Calendar?", detail: detail, onlyOnce: true))
        return args
    }

    func approval(_ args: [String: Any], _ ctx: ToolContext) -> ApprovalRequest? {
        (args[preparedKey] as? PreparedWrite)?.card ?? ApprovalRequest(title: "Add to Calendar?", detail: "", onlyOnce: true)
    }

    func run(_ args: [String: Any], _ ctx: ToolContext) async throws -> String {
        let p = try LocalToolText.prepared(args)
        guard case .event(let e, let cal) = p.kind else { throw ToolFailure("Nothing was written.") }
        try store.add(e)
        let when = p.card.detail.split(separator: "\n").dropFirst().first.map(String.init) ?? ""
        return "Added “\(e.title)” to Calendar (\(cal)): \(when)."
    }
}

// MARK: Reminders

struct RemindersListTool: Tool {
    let store: any ReminderStore
    var calendar: Calendar = .current
    var locale: Locale = .current
    let name = "reminders_list"
    let description = "The user’s open reminders."
    var parameters: [String: Any] {
        schema([
            "list": ["type": "string", "description": "Only this list."],
            "when": ["type": "string", "description": "Only those due then, e.g. “today”."],
        ])
    }
    func label(_ args: [String: Any]) -> String { "Checked Reminders" }

    func run(_ args: [String: Any], _ ctx: ToolContext) async throws -> String {
        var items = try await store.open(list: args.optString("list"))
        let now = LocalToolText.sentAt(ctx)
        var heading = "Open reminders"
        if let w = args.optString("when") {
            switch When.span(w, now: now, calendar: calendar) {
            case .unclear(let why): throw ToolFailure(why)
            case .ok(let span):
                items = items.filter { r in r.due.map { span.contains($0) || (calendar.startOfDay(for: $0) >= calendar.startOfDay(for: span.start) && $0 < span.end) } ?? false }
                heading += " due \(When.describe(span, calendar: calendar, locale: locale))"
            }
        }
        if let l = args.optString("list") { heading += " in \(LocalToolText.line(l, 40) ?? l)" }
        if items.isEmpty { return "\(heading): none." }
        items.sort { a, b in
            switch (a.due, b.due) {
            case let (x?, y?): x < y
            case (.some, nil): true
            case (nil, .some): false
            default: a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            }
        }
        var lines = ["\(heading) (\(items.count)):"]
        let today = calendar.startOfDay(for: now)
        for r in items.prefix(LocalToolText.maxItems) {
            var s = "- \(LocalToolText.line(r.title, 100) ?? "(no title)") (\(LocalToolText.line(r.list, 40) ?? ""))"
            if let d = r.due, let text = LocalToolText.due(r, calendar, locale) {
                s += ", due \(text)"
                if (r.dueHasTime ? d < now : d < today) { s += ", overdue" }
            }
            if let n = LocalToolText.line(r.notes, 120) { s += ". Notes: \(n)" }
            lines.append(s)
        }
        if items.count > LocalToolText.maxItems { lines.append("[\(items.count - LocalToolText.maxItems) more not shown.]") }
        return clip(lines.joined(separator: "\n"), LocalToolText.maxResult)
    }
}

struct ReminderAddTool: PreparingTool {
    let store: any ReminderStore
    var calendar: Calendar = .current
    var locale: Locale = .current
    let name = "reminder_add"
    let description = "Add a reminder. The user confirms first."
    var parameters: [String: Any] {
        schema([
            "title": ["type": "string"],
            "when": ["type": "string", "description": "Optional. The user’s own words, e.g. “tomorrow at 6pm”."],
        ], required: ["title"])
    }
    func label(_ args: [String: Any]) -> String { "Added “\(LocalToolText.line(args["title"] as? String, 60) ?? "a reminder")” to Reminders" }

    func prepare(_ raw: [String: Any], _ ctx: ToolContext) async throws -> [String: Any] {
        var args = LocalToolText.clean(raw)
        let title = try args.string("title").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 300 else { throw ToolFailure("The title is empty or too long.") }
        var reminder = NewReminder(title: title, due: nil, dueHasTime: false)
        var detail = title
        if let w = args.optString("when") {
            let m = try LocalToolText.moment(w, ctx, calendar)
            reminder.due = m.start
            reminder.dueHasTime = m.hasTime
            detail += "\nWhen: " + When.describe(When.Moment(start: m.start, end: nil, hasTime: m.hasTime), calendar: calendar, locale: locale)
        }
        let list = store.defaultListName() ?? "the default list"
        detail += "\nList: \(list)"
        args[preparedKey] = PreparedWrite(kind: .reminder(reminder, list: list), card: ApprovalRequest(title: "Add to Reminders?", detail: detail, onlyOnce: true))
        return args
    }

    func approval(_ args: [String: Any], _ ctx: ToolContext) -> ApprovalRequest? {
        (args[preparedKey] as? PreparedWrite)?.card ?? ApprovalRequest(title: "Add to Reminders?", detail: "", onlyOnce: true)
    }

    func run(_ args: [String: Any], _ ctx: ToolContext) async throws -> String {
        let p = try LocalToolText.prepared(args)
        guard case .reminder(let r, let list) = p.kind else { throw ToolFailure("Nothing was written.") }
        try store.add(r)
        let when = p.card.detail.split(separator: "\n").first(where: { $0.hasPrefix("When: ") }).map { ", " + $0.dropFirst(6) }
            ?? ", with no date or time, so it won’t alert"
        return "Added “\(r.title)” to Reminders (\(list))\(when)."
    }
}

struct ReminderDoneTool: PreparingTool {
    let store: any ReminderStore
    var calendar: Calendar = .current
    var locale: Locale = .current
    let name = "reminder_done"
    let description = "Mark an open reminder done, by its title. The user confirms first."
    var parameters: [String: Any] { schema(["title": ["type": "string"]], required: ["title"]) }
    func label(_ args: [String: Any]) -> String { "Marked “\(LocalToolText.line(args["title"] as? String, 60) ?? "a reminder")” done" }

    static func key(_ s: String) -> String {
        s.lowercased().trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(CharacterSet(charactersIn: "“”‘’\"'")))
            .replacing(/\s+/, with: " ")
    }

    /// The one open reminder the title means, or why there isn't exactly one.
    static func match(_ title: String, in items: [ReminderEntry]) throws -> ReminderEntry {
        let k = key(title)
        guard !k.isEmpty else { throw ToolFailure("Give the reminder’s title.") }
        let exact = items.filter { key($0.title) == k }
        if exact.count == 1 { return exact[0] }
        if exact.count > 1 {
            throw ToolFailure("Several open reminders are called “\(title)”: \(exact.prefix(6).map { "in \($0.list)" }.joined(separator: ", ")). Ask the user which list.")
        }
        let near = items.filter { key($0.title).contains(k) || (k.count >= 4 && k.contains(key($0.title)) && key($0.title).count >= 4) }
        if near.count == 1 { return near[0] }
        if near.count > 1 {
            throw ToolFailure("Several open reminders match “\(title)”: \(near.prefix(8).map { "“\(LocalToolText.line($0.title, 60)!)” (\($0.list))" }.joined(separator: ", ")). Ask the user which one.")
        }
        let some = items.prefix(15).compactMap { LocalToolText.line($0.title, 60) }.map { "“\($0)”" }.joined(separator: ", ")
        throw ToolFailure("No open reminder matches “\(title)”.\(some.isEmpty ? " There are no open reminders." : " Open reminders include: \(some).")")
    }

    func prepare(_ raw: [String: Any], _ ctx: ToolContext) async throws -> [String: Any] {
        var args = LocalToolText.clean(raw)
        let r = try Self.match(try args.string("title"), in: try await store.open(list: nil))
        var detail = "\(r.title)\nList: \(r.list)"
        if let d = LocalToolText.due(r, calendar, locale) { detail += "\nDue: \(d)" }
        args[preparedKey] = PreparedWrite(kind: .done(r), card: ApprovalRequest(title: "Mark this reminder done?", detail: detail, onlyOnce: true))
        return args
    }

    func approval(_ args: [String: Any], _ ctx: ToolContext) -> ApprovalRequest? {
        (args[preparedKey] as? PreparedWrite)?.card ?? ApprovalRequest(title: "Mark this reminder done?", detail: "", onlyOnce: true)
    }

    func run(_ args: [String: Any], _ ctx: ToolContext) async throws -> String {
        let p = try LocalToolText.prepared(args)
        guard case .done(let r) = p.kind else { throw ToolFailure("Nothing was changed.") }
        try store.complete(id: r.id)
        return "Marked “\(r.title)” (\(r.list)) done."
    }
}

// MARK: Notes

struct NotesSearchTool: Tool {
    let store: any NotesStore
    let name = "notes_search"
    let description = "Search the user’s notes."
    var parameters: [String: Any] { schema(["words": ["type": "string"]], required: ["words"]) }
    func label(_ args: [String: Any]) -> String { "Searched Notes for “\(LocalToolText.line(args["words"] as? String, 40) ?? "")”" }

    private static let skip: Set<String> = ["the", "a", "an", "my", "me", "i", "about", "note", "notes", "noted", "did", "what", "and", "or", "of", "for", "on", "in", "to", "with", "any", "anything", "something"]

    static func words(_ s: String) -> [String] {
        let all = s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let kept = all.filter { $0.count >= 2 && !skip.contains($0) }
        var seen = Set<String>()
        return Array((kept.isEmpty ? all : kept).filter { seen.insert($0).inserted }.prefix(4))
    }

    func run(_ args: [String: Any], _ ctx: ToolContext) async throws -> String {
        let said = try args.string("words")
        let words = Self.words(said)
        guard !words.isEmpty else { throw ToolFailure("Give a word to search for.") }
        var hits: [String: (ref: NoteRef, n: Int)] = [:]
        for w in words {
            for r in try await store.find(w) { hits[r.id, default: (r, 0)].n += 1 }
        }
        let ranked = hits.values.sorted { a, b in a.n != b.n ? a.n > b.n : (a.ref.modified ?? .distantPast) > (b.ref.modified ?? .distantPast) }
        if ranked.isEmpty { return "No notes match “\(LocalToolText.line(said, 60)!)”." }
        var lines = ["Notes matching “\(LocalToolText.line(said, 60)!)” (\(ranked.count)):"]
        for (i, h) in ranked.prefix(8).enumerated() {
            var s = "\(i + 1). \(LocalToolText.line(h.ref.title, 80) ?? "(untitled)") (folder \(LocalToolText.line(h.ref.folder, 30) ?? ""))"
            // A line from the first few, so a simple question needs no second step.
            if i < 4, let text = try? await store.read(id: h.ref.id).text {
                let body = text.split(separator: "\n").dropFirst().map(String.init)
                let hit = body.first { l in words.contains { l.lowercased().contains($0) } } ?? body.first
                if let l = LocalToolText.line(hit, 160) { s += ": \(l)" }
            }
            lines.append(s)
        }
        if ranked.count > 8 { lines.append("[\(ranked.count - 8) more. Search with more words to narrow it.]") }
        return clip(lines.joined(separator: "\n"), LocalToolText.maxResult)
    }
}

struct NoteReadTool: Tool {
    let store: any NotesStore
    let name = "note_read"
    let description = "Read one note in full, by its title."
    var parameters: [String: Any] { schema(["title": ["type": "string"]], required: ["title"]) }
    func label(_ args: [String: Any]) -> String { "Read “\(LocalToolText.line(args["title"] as? String, 60) ?? "a note")” in Notes" }

    func run(_ args: [String: Any], _ ctx: ToolContext) async throws -> String {
        let title = try args.string("title")
        let k = ReminderDoneTool.key(title)
        var candidates: [String: NoteRef] = [:]
        for w in NotesSearchTool.words(title) { for r in try await store.find(w) { candidates[r.id] = r } }
        let all = Array(candidates.values)
        let exact = all.filter { ReminderDoneTool.key($0.title) == k }
        let near = exact.isEmpty ? all.filter { ReminderDoneTool.key($0.title).contains(k) } : exact
        let pick: NoteRef
        if near.count == 1 { pick = near[0] }
        else if near.count > 1 {
            let newest = near.sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
            if exact.count > 1 || newest.count > 1 {
                throw ToolFailure("Several notes match “\(title)”: \(newest.prefix(6).map { "“\(LocalToolText.line($0.title, 60)!)” (\($0.folder))" }.joined(separator: ", ")). Ask the user which one.")
            }
            pick = newest[0]
        } else {
            throw ToolFailure("No note is called “\(title)”. Use notes_search to find it.")
        }
        let n = try await store.read(id: pick.id)
        let text = n.text.count > LocalToolText.maxNote
            ? String(n.text.prefix(LocalToolText.maxNote)) + "\n[The note is longer; only the start is shown.]"
            : n.text
        return "\(n.ref.title) (folder \(n.ref.folder))\n\n\(text)"
    }
}

struct NoteAddTool: PreparingTool {
    let store: any NotesStore
    let name = "note_add"
    let description = "Save a new note. The user confirms first."
    var parameters: [String: Any] { schema(["title": ["type": "string"], "text": ["type": "string"]], required: ["title", "text"]) }
    func label(_ args: [String: Any]) -> String { "Added “\(LocalToolText.line(args["title"] as? String, 60) ?? "a note")” to Notes" }

    func prepare(_ raw: [String: Any], _ ctx: ToolContext) async throws -> [String: Any] {
        var args = LocalToolText.clean(raw)
        let title = try args.string("title").trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (args["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 200 else { throw ToolFailure("The title is empty or too long.") }
        guard text.count <= 20000 else { throw ToolFailure("That note is too long to save in one go.") }
        let folder = try await store.defaultFolderName()
        let detail = "\(title)\nFolder: \(folder)\n\n\(clip(text, 3000))"
        args[preparedKey] = PreparedWrite(kind: .note(title: title, text: text, folder: folder), card: ApprovalRequest(title: "Add to Notes?", detail: detail, onlyOnce: true))
        return args
    }

    func approval(_ args: [String: Any], _ ctx: ToolContext) -> ApprovalRequest? {
        (args[preparedKey] as? PreparedWrite)?.card ?? ApprovalRequest(title: "Add to Notes?", detail: "", onlyOnce: true)
    }

    func run(_ args: [String: Any], _ ctx: ToolContext) async throws -> String {
        let p = try LocalToolText.prepared(args)
        guard case .note(let title, let text, let folder) = p.kind else { throw ToolFailure("Nothing was written.") }
        try await store.add(title: title, text: text)
        return "Saved “\(title)” in Notes (\(folder))."
    }
}
