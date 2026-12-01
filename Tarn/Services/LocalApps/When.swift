import Foundation

/// Turns the person's own words for a time ("tomorrow", "next Thursday at 3", "12 December",
/// "this week") into dates, the same way every time, relative to when their message was sent.
/// The model passes the words through; it never works out a date itself. Anything that could
/// mean two things, or that Tarn can't read, comes back as `.unclear` with a sentence the
/// model can turn into a question.
///
/// Conventions follow macOS's own date detection (NSDataDetector), checked on macOS 27:
/// a weekday on its own is the next one after today; "next Thursday" is the Thursday of next
/// week (by the calendar's own first weekday); an hour without am or pm is afternoon from 1 to
/// 7 and morning from 8 to 12; morning is 9:00, afternoon 15:00, evening 18:00, tonight 19:00.
/// The approval card always shows the full resolved date, so a reading the person didn't mean
/// is caught before anything is written.
enum When {
    enum Outcome<T: Equatable>: Equatable {
        case ok(T)
        case unclear(String)

        var value: T? { if case .ok(let v) = self { v } else { nil } }
        var problem: String? { if case .unclear(let s) = self { s } else { nil } }
    }

    /// A time to write: an event's start and end or a reminder's due time. `hasTime` false is a
    /// whole day (all-day event, reminder due that day).
    struct Moment: Equatable {
        var start: Date
        var end: Date?
        var hasTime: Bool
    }

    // MARK: Public entry points

    /// The stretch of time to read events or reminders for: "today", "this week", "Friday
    /// afternoon", "12 December".
    static func span(_ words: String, now: Date, calendar: Calendar) -> Outcome<DateInterval> {
        let p: Parsed
        switch parse(words, now: now, calendar: calendar) {
        case .unclear(let why): return .unclear(why)
        case .ok(let v): p = v
        }
        let cal = calendar
        if let offset = p.offset {
            return .ok(offset > 0 ? DateInterval(start: now, end: now.addingTimeInterval(offset)) : DateInterval(start: now.addingTimeInterval(offset), end: now))
        }
        if let range = p.range, p.day == nil {
            if p.time != nil || p.part != nil { return .unclear("“\(clean(words))” mixes a time of day with more than one day. Ask the user for one day.") }
            return .ok(range)
        }
        let day = p.day ?? cal.startOfDay(for: now)
        if let t = p.time {
            let start = at(day, t, cal)
            let end = p.endTime.map { at(day, $0, cal) } ?? cal.date(byAdding: .hour, value: 1, to: start)!
            return .ok(DateInterval(start: start, end: max(end, start)))
        }
        if let part = p.part {
            let r = part.span
            return .ok(DateInterval(start: at(day, (r.lowerBound, 0), cal), end: at(day, (r.upperBound % 24, 0), cal, nextDay: r.upperBound >= 24)))
        }
        return .ok(DateInterval(start: day, end: cal.date(byAdding: .day, value: 1, to: day)!))
    }

    /// One time to write something at: "next Thursday at 3", "tomorrow morning", "12 December"
    /// (a whole day), "in 2 hours". A stretch ("next week") or a time already past is unclear.
    static func moment(_ words: String, now: Date, calendar: Calendar) -> Outcome<Moment> {
        let p: Parsed
        switch parse(words, now: now, calendar: calendar) {
        case .unclear(let why): return .unclear(why)
        case .ok(let v): p = v
        }
        let cal = calendar
        let said = clean(words)
        if let offset = p.offset {
            guard offset > 0 else { return .unclear("“\(said)” is in the past. Ask the user for a time that is still to come.") }
            return .ok(Moment(start: now.addingTimeInterval(offset), end: nil, hasTime: true))
        }
        if p.range != nil && p.day == nil {
            return .unclear("“\(said)” is more than one day. Ask the user which day, and what time if it matters.")
        }
        let day = p.day ?? cal.startOfDay(for: now)
        var m: Moment
        if let t = p.time {
            let start = at(day, t, cal)
            m = Moment(start: start, end: p.endTime.map { at(day, $0, cal) }, hasTime: true)
            if let e = m.end, e <= start { m.end = cal.date(byAdding: .day, value: 1, to: e) }
        } else if let part = p.part {
            m = Moment(start: at(day, (part.defaultHour, 0), cal), end: nil, hasTime: true)
        } else {
            m = Moment(start: day, end: nil, hasTime: false)
        }
        let finished = m.hasTime ? (m.end ?? m.start) : cal.date(byAdding: .day, value: 1, to: m.start)!
        if finished <= now {
            if p.day == nil {
                return .unclear("\(describe(m, calendar: cal)) has already passed. Ask the user which day they mean.")
            }
            return .unclear("\(describe(m, calendar: cal)) is in the past. Ask the user for a time that is still to come.")
        }
        return .ok(m)
    }

    /// An event's length in words: "30 minutes", "1.5 hours", "an hour", "1h30", "90 min",
    /// "all day". nil when the words aren't a length; `.infinity` means all day.
    static func length(_ words: String) -> TimeInterval? {
        let s = normalize(words)
        if s.isEmpty { return nil }
        if s == "all day" || s == "whole day" || s == "the whole day" || s == "full day" { return .infinity }
        if ["half an hour", "half hour", "a half hour"].contains(s) { return 1800 }
        if ["an hour", "one hour", "a hour", "hour"].contains(s) { return 3600 }
        var total = 0.0
        var rest = s
        let unit = /(\d+(?:[.,]\d+)?|an|a|one|two|three|four|five|six|eight|ten|twelve)\s*(hours|hour|hrs|hr|h|minutes|minute|mins|min|m|days|day|d)(?![a-z])/
        var found = false
        while let m = rest.firstMatch(of: unit) {
            found = true
            let n = number(String(m.output.1)) ?? 0
            let u = String(m.output.2)
            total += n * (u.hasPrefix("h") ? 3600 : u.hasPrefix("d") ? 86400 : 60)
            rest.removeSubrange(m.range)
        }
        // "1h30": minutes after an hour count with no unit.
        if found, let tail = rest.firstMatch(of: /^\s*(\d{1,2})\s*$/), let n = Double(tail.output.1) { total += n * 60; rest = "" }
        guard found, rest.trimmingCharacters(in: .whitespaces).replacing(/\b(and|for|long)\b/, with: "").trimmingCharacters(in: .whitespaces).isEmpty,
              total > 0 else { return nil }
        return total
    }

    /// The resolved time in the Mac's own date and time format, as the card and the model see it.
    static func describe(_ m: Moment, calendar: Calendar, locale given: Locale? = nil) -> String {
        let locale = given ?? calendar.locale ?? .current
        if !m.hasTime {
            let f = DateFormatter()
            f.locale = locale; f.calendar = calendar; f.timeZone = calendar.timeZone
            f.dateStyle = .full; f.timeStyle = .none
            return f.string(from: m.start)
        }
        if let end = m.end, end > m.start {
            let f = DateIntervalFormatter()
            f.locale = locale; f.calendar = calendar; f.timeZone = calendar.timeZone
            f.dateStyle = .full; f.timeStyle = .short
            return f.string(from: m.start, to: end)
        }
        let f = DateFormatter()
        f.locale = locale; f.calendar = calendar; f.timeZone = calendar.timeZone
        f.dateStyle = .full; f.timeStyle = .short
        return f.string(from: m.start)
    }

    static func describe(_ span: DateInterval, calendar: Calendar, locale given: Locale? = nil) -> String {
        let locale = given ?? calendar.locale ?? .current
        let f = DateIntervalFormatter()
        f.locale = locale; f.calendar = calendar; f.timeZone = calendar.timeZone
        let wholeDays = calendar.startOfDay(for: span.start) == span.start && calendar.startOfDay(for: span.end) == span.end
        if wholeDays {
            f.dateStyle = .full; f.timeStyle = .none
            let last = calendar.date(byAdding: .day, value: -1, to: span.end) ?? span.end
            if calendar.isDate(last, inSameDayAs: span.start) {
                let d = DateFormatter()
                d.locale = locale; d.calendar = calendar; d.timeZone = calendar.timeZone
                d.dateStyle = .full; d.timeStyle = .none
                return d.string(from: span.start)
            }
            return f.string(from: span.start, to: last)
        }
        f.dateStyle = .full; f.timeStyle = .short
        return f.string(from: span.start, to: span.end)
    }

    // MARK: Parsing

    enum Part: String, CaseIterable {
        case morning, afternoon, evening, tonight, night, lunchtime, lunch
        var defaultHour: Int {
            switch self {
            case .morning: 9
            case .afternoon: 15
            case .evening: 18
            case .tonight, .night: 19
            case .lunchtime, .lunch: 12
            }
        }
        /// Hours read for "am I free … afternoon".
        var span: ClosedRange<Int> {
            switch self {
            case .morning: 5...12
            case .afternoon: 12...17
            case .evening: 17...22
            case .tonight, .night: 17...24
            case .lunchtime, .lunch: 12...14
            }
        }
    }

    struct Parsed: Equatable {
        var day: Date?
        var range: DateInterval?
        var time: (Int, Int)?
        var endTime: (Int, Int)?
        var part: Part?
        var offset: TimeInterval?

        static func == (a: Parsed, b: Parsed) -> Bool {
            a.day == b.day && a.range == b.range && a.time?.0 == b.time?.0 && a.time?.1 == b.time?.1
                && a.endTime?.0 == b.endTime?.0 && a.endTime?.1 == b.endTime?.1 && a.part == b.part && a.offset == b.offset
        }
    }

    /// Words that make a time vague or conditional. Any of these and Tarn asks instead.
    private static let vague: Set<String> = ["or", "between", "before", "after", "sometime", "soon", "later", "early", "late",
                                             "maybe", "ish", "whenever", "end", "beginning", "start", "mid", "middle", "next-ish", "either"]

    private static let weekdays: [(String, Int)] = [
        ("sunday", 1), ("sun", 1), ("monday", 2), ("mon", 2), ("tuesday", 3), ("tues", 3), ("tue", 3),
        ("wednesday", 4), ("wed", 4), ("thursday", 5), ("thurs", 5), ("thur", 5), ("thu", 5),
        ("friday", 6), ("fri", 6), ("saturday", 7), ("sat", 7),
    ]

    static func normalize(_ s: String) -> String {
        var t = s.lowercased()
        t = t.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "a.m.", with: "am").replacingOccurrences(of: "p.m.", with: "pm")
        t = t.replacing(/[,;!?"“”()]/, with: " ")
        t = t.replacing(/\.(\s|$)/, with: " ")
        t = t.replacing(/\s+/, with: " ")
        return t.trimmingCharacters(in: .whitespaces)
    }

    private static func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80).description }

    private static func number(_ s: String) -> Double? {
        let words: [String: Double] = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
                                       "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "thirty": 30]
        return words[s] ?? Double(s.replacingOccurrences(of: ",", with: "."))
    }

    private static func at(_ day: Date, _ t: (Int, Int), _ cal: Calendar, nextDay: Bool = false) -> Date {
        let base = nextDay ? cal.date(byAdding: .day, value: 1, to: day)! : day
        return cal.date(bySettingHour: t.0, minute: t.1, second: 0, of: base) ?? base
    }

    /// Hour for a clock time with or without am/pm. macOS's own rule for a bare hour: 1–7 is
    /// afternoon, 8–12 morning (12 is noon).
    private static func hour(_ h: Int, _ suffix: String?, part: Part?) -> Int? {
        guard (0...23).contains(h) else { return nil }
        if let suffix {
            guard (1...12).contains(h) else { return nil }
            return suffix == "am" ? (h == 12 ? 0 : h) : (h == 12 ? 12 : h + 12)
        }
        if h > 12 || h == 0 { return h }
        if let part {
            switch part {
            case .morning: return h == 12 ? 12 : h
            case .afternoon, .evening, .tonight, .night: return h == 12 ? 12 : h + 12
            case .lunch, .lunchtime: return h <= 3 || h == 12 ? (h == 12 ? 12 : h + 12) : h
            }
        }
        return (1...7).contains(h) ? h + 12 : h
    }

    static func parse(_ words: String, now: Date, calendar cal: Calendar) -> Outcome<Parsed> {
        let said = clean(words)
        var s = " " + normalize(words) + " "
        var p = Parsed()
        let today = cal.startOfDay(for: now)
        var days: [Date] = []
        func take(_ r: Range<String.Index>) { s.replaceSubrange(r, with: " ") }
        func addDays(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }
        if s.trimmingCharacters(in: .whitespaces).isEmpty { return .unclear("No time was given. Ask the user when.") }

        // "now", "right now"
        if let m = s.firstMatch(of: /\s(right )?now\s/) { take(m.range); p.offset = 0.0001 }

        // "in 2 hours", "in 30 minutes", "in 3 days", "in a week"
        if let m = s.firstMatch(of: /\sin (\d+(?:[.,]\d+)?|a|an|one|two|three|four|five|six|seven|eight|nine|ten|twenty|thirty|half an) (minutes|minute|mins|min|hours|hour|hrs|hr|days|day|weeks|week)\s/) {
            let raw = String(m.output.1)
            let n = raw == "half an" ? 0.5 : (number(raw) ?? 0)
            let u = String(m.output.2)
            take(m.range)
            if u.hasPrefix("d") { days.append(addDays(Int(n))) }
            else if u.hasPrefix("w") { days.append(addDays(Int(n * 7))) }
            else { p.offset = n * (u.hasPrefix("h") ? 3600 : 60) }
        }

        // Named days.
        if let m = s.firstMatch(of: /\s(the )?day after tomorrow\s/) { take(m.range); days.append(addDays(2)) }
        while let m = s.firstMatch(of: /\s(tomorrow|tmrw|tmr|tomorow|tommorow|tommorrow)\s/) { take(m.range); days.append(addDays(1)) }
        while let m = s.firstMatch(of: /\s(today|tonight|this (morning|afternoon|evening))\s/) {
            let w = String(m.output.1)
            if w == "tonight" { p.part = .tonight }
            else if let part = m.output.2.flatMap({ Part(rawValue: String($0)) }) { p.part = part }
            take(m.range); days.append(today)
        }
        if let m = s.firstMatch(of: /\s(yesterday|last night)\s/) {
            if m.output.1 == "last night" { p.part = .night }
            take(m.range); days.append(addDays(-1))
        }

        // Stretches.
        let week = cal.dateInterval(of: .weekOfYear, for: now)!
        if let m = s.firstMatch(of: /\s(the )?(next|coming|following) (\d+|two|three|four|five|six|seven|ten|fourteen) days\s/) {
            let n = Int(number(String(m.output.3)) ?? 0)
            take(m.range)
            guard (1...62).contains(n) else { return .unclear("“\(said)” is too long a stretch. Ask for a shorter one.") }
            p.range = DateInterval(start: today, end: addDays(n))
        } else if let m = s.firstMatch(of: /\s(this|next|the coming|coming|last)? ?(week|weekend|month|fortnight)\s/) {
            let which = m.output.1.map(String.init) ?? "this"
            let unit = String(m.output.2)
            take(m.range)
            let shift = which == "next" ? 1 : which == "last" ? -1 : 0
            switch unit {
            case "week":
                let start = cal.date(byAdding: .weekOfYear, value: shift, to: week.start)!
                p.range = DateInterval(start: start, end: cal.date(byAdding: .weekOfYear, value: 1, to: start)!)
            case "fortnight":
                p.range = DateInterval(start: today, end: addDays(14))
            case "month":
                let month = cal.dateInterval(of: .month, for: now)!
                let start = cal.date(byAdding: .month, value: shift, to: month.start)!
                p.range = DateInterval(start: start, end: cal.date(byAdding: .month, value: 1, to: start)!)
            default:
                // This weekend: the one going on now, else the next one, by the calendar's own weekend.
                var weekend = cal.isDateInWeekend(now) ? cal.dateIntervalOfWeekend(containing: now) : nil
                if weekend == nil, let next = cal.nextWeekend(startingAfter: now) { weekend = next }
                if shift == 1, let w = weekend { weekend = cal.nextWeekend(startingAfter: w.end.addingTimeInterval(-1)) }
                if shift == -1, let w = weekend { weekend = cal.nextWeekend(startingAfter: w.start.addingTimeInterval(-8 * 86400)) }
                guard let w = weekend else { return .unclear("Tarn couldn’t work out the weekend. Ask the user for the days.") }
                p.range = w
            }
        }

        // Weekdays: "thursday", "this thursday", "next thursday", "on thu".
        let names = weekdays.map(\.0).joined(separator: "|")
        let weekdayRe = try! Regex("\\s(this |next |coming |this coming |last )?(\(names))s?\\s")
        while let m = s.firstMatch(of: weekdayRe) {
            let name = m.output[2].substring.map(String.init) ?? ""
            let modifier = (m.output[1].substring.map(String.init) ?? "").trimmingCharacters(in: .whitespaces)
            take(m.range)
            guard let wd = weekdays.first(where: { $0.0 == name })?.1 else { continue }
            var day: Date
            if let r = p.range, r.duration <= 8 * 86400 {
                // "Thursday next week": that weekday inside the stretch.
                day = r.start
                while cal.component(.weekday, from: day) != wd { day = cal.date(byAdding: .day, value: 1, to: day)! }
                p.range = nil
            } else if modifier.hasPrefix("next") {
                let nextWeek = cal.date(byAdding: .weekOfYear, value: 1, to: week.start)!
                day = nextWeek
                while cal.component(.weekday, from: day) != wd { day = cal.date(byAdding: .day, value: 1, to: day)! }
            } else if modifier.hasPrefix("last") {
                day = addDays(-1)
                while cal.component(.weekday, from: day) != wd { day = cal.date(byAdding: .day, value: -1, to: day)! }
            } else {
                day = addDays(1)
                while cal.component(.weekday, from: day) != wd { day = cal.date(byAdding: .day, value: 1, to: day)! }
            }
            days.append(day)
        }

        // Parts of the day.
        if let m = s.firstMatch(of: /\s(in the |this |at )?(morning|afternoon|evening|night|lunchtime|lunch)\s/) {
            p.part = Part(rawValue: String(m.output.2))
            take(m.range)
        }
        if let m = s.firstMatch(of: /\s(at )?(noon|midday)\s/) { take(m.range); p.time = (12, 0) }
        if let m = s.firstMatch(of: /\s(at )?midnight\s/) {
            take(m.range); p.time = (0, 0)
            // Midnight belongs to the end of the day named: "tomorrow at midnight" is the night after tomorrow.
            if days.isEmpty { days.append(addDays(1)) } else { days = days.map { cal.date(byAdding: .day, value: 1, to: $0)! } }
        }

        // Clock times, possibly a range: "3pm", "3:30", "15:00", "at 3", "3-4pm", "from 3 to 5".
        let rangeRe = /\s(?:from |at )?(\d{1,2})(?:[:.](\d{2}))?\s?(am|pm)?\s?(?:-|–|to|until|till|til)\s?(\d{1,2})(?:[:.](\d{2}))?\s?(am|pm)?\s/
        if let m = s.firstMatch(of: rangeRe) {
            let suffix2 = m.output.6.map(String.init)
            let suffix1 = m.output.3.map(String.init) ?? suffix2
            guard let h1 = Int(m.output.1), let h2 = Int(m.output.4),
                  var a = hour(h1, suffix1, part: p.part), let b = hour(h2, suffix2, part: p.part) else {
                return .unclear("Tarn couldn’t read the time in “\(said)”. Ask the user for a clock time.")
            }
            // "11 to 1": the start is the morning before the end.
            if suffix1 == nil, suffix2 == nil, a > b, a - 12 >= 0, a - 12 < b { a -= 12 }
            p.time = (a, Int(m.output.2 ?? "0") ?? 0)
            p.endTime = (b, Int(m.output.5 ?? "0") ?? 0)
            take(m.range)
        } else if let c = clockTime(s) {
            guard let hh = hour(c.hour, c.suffix, part: p.part), (0...59).contains(c.minute) else {
                return .unclear("Tarn couldn’t read the time in “\(said)”. Ask the user for a clock time.")
            }
            p.time = (hh, c.minute)
            take(c.range)
        }

        // Whatever is left with digits or month names: an ordinary date ("12 December",
        // "Dec 12 2026", "2026-12-12"), read by macOS's date detector.
        let rest = s.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty, rest.contains(where: \.isNumber) || monthWord(rest) {
            switch absoluteDate(rest, said: said, now: now, calendar: cal) {
            case .unclear(let why): return .unclear(why)
            case .ok(let found):
                if let d = found.date {
                    days.append(d)
                    s = " " + found.leftover + " "
                }
            }
        }

        // Anything vague left over means Tarn asks instead of picking.
        let leftover = s.split(separator: " ").map(String.init)
        if let v = leftover.first(where: { vague.contains($0) }) {
            return .unclear("“\(said)” isn’t a definite time (“\(v)”). Ask the user for a day and time.")
        }
        if leftover.contains(where: { $0.contains(where: \.isNumber) }) {
            return .unclear("Tarn couldn’t read “\(said)” as a date or time. Ask the user for a clearer one, like “12 December at 3pm”.")
        }
        let distinct = Set(days)
        if distinct.count > 1 {
            return .unclear("“\(said)” names more than one day. Ask the user which one.")
        }
        p.day = distinct.first
        if p.day != nil, p.range != nil, !(p.range!.contains(p.day!)) { p.range = nil }
        if p.day != nil { p.range = nil }
        if p.day == nil, p.range == nil, p.time == nil, p.part == nil, p.offset == nil {
            return .unclear("Tarn couldn’t find a date or time in “\(said)”. Ask the user for one, like “tomorrow at 3pm” or “12 December”.")
        }
        if p.offset != nil, p.day != nil || p.time != nil { return .unclear("“\(said)” gives two different times. Ask the user which one.") }
        return .ok(p)
    }

    /// One clock time: "3:30", "15:00", "3pm", "at 3", "3 o'clock".
    private static func clockTime(_ s: String) -> (hour: Int, minute: Int, suffix: String?, range: Range<String.Index>)? {
        if let m = s.firstMatch(of: /\s(?:at |by |around |about |for )?(\d{1,2})[:.](\d{2})\s?(am|pm)?\s/), let h = Int(m.output.1), let mi = Int(m.output.2) {
            return (h, mi, m.output.3.map(String.init), m.range)
        }
        if let m = s.firstMatch(of: /\s(?:at |by |around |about |for )?(\d{1,2})\s?(am|pm)\s/), let h = Int(m.output.1) {
            return (h, 0, String(m.output.2), m.range)
        }
        if let m = s.firstMatch(of: /\s(?:at |by |around |about )(\d{1,2})(?: o'clock| oclock)?\s/), let h = Int(m.output.1) {
            return (h, 0, nil, m.range)
        }
        if let m = s.firstMatch(of: /\s(\d{1,2})(?: o'clock| oclock)\s/), let h = Int(m.output.1) {
            return (h, 0, nil, m.range)
        }
        return nil
    }

    private static func monthWord(_ s: String) -> Bool {
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        return s.split(separator: " ").contains { w in months.contains { w.hasPrefix($0) } }
            || Calendar.current.monthSymbols.contains { s.contains($0.lowercased()) }
    }

    struct Absolute: Equatable { var date: Date?; var leftover: String }

    /// A calendar date in the text: day, month and maybe year. The detector reads the words;
    /// the year when none is given is the next time that date comes round from the day the
    /// message was sent, worked out here rather than from today's clock.
    static func absoluteDate(_ text: String, said: String, now: Date, calendar cal: Calendar) -> Outcome<Absolute> {
        // Numbers only like 3/4 or 04-03 read differently in different countries.
        if let m = text.firstMatch(of: /\b(\d{1,2})[\/.\-](\d{1,2})(?:[\/.\-](\d{2,4}))?\b/), let a = Int(m.output.1), let b = Int(m.output.2),
           !(text.firstMatch(of: /\b\d{4}-\d{1,2}-\d{1,2}\b/) != nil) {
            if a <= 12 && b <= 12 && a != b {
                return .unclear("“\(said)” could be \(dayMonth(a, b, cal)) or \(dayMonth(b, a, cal)). Ask the user which, with the month as a word.")
            }
        }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return .ok(Absolute(date: nil, leftover: text)) }
        let ns = NSRange(text.startIndex..., in: text)
        let matches = detector.matches(in: text, range: ns).filter { $0.date != nil }
        guard let first = matches.first, let found = first.date else { return ordinalDay(text, said: said, now: now, calendar: cal) }
        if matches.count > 1 { return .unclear("“\(said)” names more than one day. Ask the user which one.") }
        // The detector works in the Mac's own time zone and puts dates without a time at noon,
        // so reading the day and month back in that zone is exact.
        let local = Calendar.current.dateComponents([.year, .month, .day], from: found)
        guard let month = local.month, let dayNum = local.day else { return .ok(Absolute(date: nil, leftover: text)) }
        let piece = Range(first.range, in: text).map { String(text[$0]) } ?? ""
        // "31 February" is rolled into March by the detector: refuse a day the text doesn't say.
        let numbers = piece.matches(of: /\d+/).compactMap { Int($0.output) }.filter { $0 <= 31 }
        if !numbers.isEmpty, !numbers.contains(dayNum) {
            return .unclear("“\(said)” isn’t a real date. Ask the user to check it.")
        }
        var comps = DateComponents(year: nil, month: month, day: dayNum)
        if piece.firstMatch(of: /\b(19|20)\d{2}\b/) != nil {
            comps.year = local.year
        } else {
            let y = cal.component(.year, from: now)
            comps.year = y
            if let d = cal.date(from: comps), d < cal.startOfDay(for: now) { comps.year = y + 1 }
        }
        guard let date = cal.date(from: comps), cal.component(.day, from: date) == dayNum else {
            return .unclear("“\(said)” isn’t a real date. Ask the user to check it.")
        }
        var leftover = text
        if let r = Range(first.range, in: text) { leftover.replaceSubrange(r, with: " ") }
        // The detector may have read a time too ("12 dec at 3pm"); times were taken out
        // before, so anything it saw here is the date alone.
        leftover = leftover.replacing(/\b(on|the|of|at)\b/, with: " ")
        return .ok(Absolute(date: cal.startOfDay(for: date), leftover: leftover))
    }

    /// "the 12th" on its own: the next 12th from the day the message was sent.
    private static func ordinalDay(_ text: String, said: String, now: Date, calendar cal: Calendar) -> Outcome<Absolute> {
        guard let m = text.firstMatch(of: /\b(\d{1,2})(st|nd|rd|th)\b/), let n = Int(m.output.1) else { return .ok(Absolute(date: nil, leftover: text)) }
        guard (1...31).contains(n) else { return .unclear("“\(said)” isn’t a real date. Ask the user to check it.") }
        let today = cal.startOfDay(for: now)
        var month = cal.dateInterval(of: .month, for: now)!.start
        for _ in 0..<3 {
            if let d = cal.date(bySetting: .day, value: n, of: month), cal.component(.day, from: d) == n, cal.isDate(d, equalTo: month, toGranularity: .month), d >= today {
                var leftover = text
                leftover.replaceSubrange(m.range, with: " ")
                return .ok(Absolute(date: cal.startOfDay(for: d), leftover: leftover.replacing(/\b(on|the|of)\b/, with: " ")))
            }
            month = cal.date(byAdding: .month, value: 1, to: month)!
        }
        return .unclear("“\(said)” isn’t a real date. Ask the user to check it.")
    }

    private static func dayMonth(_ day: Int, _ month: Int, _ cal: Calendar) -> String {
        let names = cal.monthSymbols
        return "\(day) \(month >= 1 && month <= names.count ? names[month - 1] : "\(month)")"
    }
}
