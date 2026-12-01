import EventKit
import Foundation

/// Calendar and Reminders on this Mac, through EventKit. Created only once the person has
/// switched the connector on: making an EKEventStore doesn't ask macOS anything, but there is
/// no reason to hold one before then.
final class EventKitStores: @unchecked Sendable {
    private let lock = NSLock()
    private var _store: EKEventStore?
    var store: EKEventStore {
        lock.withLock {
            if let s = _store { return s }
            let s = EKEventStore()
            _store = s
            return s
        }
    }
    /// Debug test runs write into a calendar and list of their own ("Tarn test") instead of the
    /// person's defaults. Always nil in the shipped app.
    var testCalendarId: String?
    var testListId: String?

    static func access(_ type: EKEntityType) -> LocalAccess {
        switch EKEventStore.authorizationStatus(for: type) {
        case .fullAccess: .granted
        case .writeOnly: .writeOnly
        case .denied: .denied
        case .restricted: .restricted
        case .notDetermined: .notAsked
        @unknown default: .denied
        }
    }

    func request(_ type: EKEntityType) async -> LocalAccess {
        let s = store
        _ = try? await (type == .event ? s.requestFullAccessToEvents() : s.requestFullAccessToReminders())
        // A store made before the answer doesn't see the calendars until it is reset.
        s.reset()
        return Self.access(type)
    }
}

final class EventKitCalendarStore: CalendarStore, @unchecked Sendable {
    let kit: EventKitStores
    init(kit: EventKitStores) { self.kit = kit }

    func access() -> LocalAccess { EventKitStores.access(.event) }
    func requestAccess() async -> LocalAccess { await kit.request(.event) }

    private var target: EKCalendar? {
        if let id = kit.testCalendarId { return kit.store.calendar(withIdentifier: id) }
        return kit.store.defaultCalendarForNewEvents
    }

    func events(in span: DateInterval) throws -> [CalendarEntry] {
        guard access() == .granted else { throw ToolFailure(LocalApp.calendar.refusedForModel) }
        let s = kit.store
        let predicate = s.predicateForEvents(withStart: span.start, end: span.end, calendars: nil)
        return s.events(matching: predicate).sorted { $0.startDate < $1.startDate }.map { e in
            CalendarEntry(title: e.title ?? "(no title)", start: e.startDate, end: e.endDate, allDay: e.isAllDay,
                          calendar: e.calendar?.title ?? "", location: e.location, notes: e.notes)
        }
    }

    func defaultCalendarName() -> String? { target?.title }

    func add(_ event: NewEvent) throws {
        guard access() == .granted || access() == .writeOnly else { throw ToolFailure(LocalApp.calendar.refusedForModel) }
        let s = kit.store
        guard let cal = target else { throw ToolFailure("Calendar has no calendar to add events to. Ask the user to choose a default calendar in Calendar’s settings.") }
        let e = EKEvent(eventStore: s)
        e.calendar = cal
        e.title = event.title
        e.startDate = event.start
        e.endDate = event.end
        e.isAllDay = event.allDay
        e.notes = event.notes
        try s.save(e, span: .thisEvent, commit: true)
    }
}

final class EventKitReminderStore: ReminderStore, @unchecked Sendable {
    let kit: EventKitStores
    init(kit: EventKitStores) { self.kit = kit }

    func access() -> LocalAccess { EventKitStores.access(.reminder) }
    func requestAccess() async -> LocalAccess { await kit.request(.reminder) }

    private var target: EKCalendar? {
        if let id = kit.testListId { return kit.store.calendar(withIdentifier: id) }
        return kit.store.defaultCalendarForNewReminders()
    }

    func listNames() -> [String] {
        guard access() == .granted else { return [] }
        return kit.store.calendars(for: .reminder).map(\.title).sorted()
    }

    func defaultListName() -> String? { access() == .granted ? target?.title : nil }

    func open(list: String?) async throws -> [ReminderEntry] {
        guard access() == .granted else { throw ToolFailure(LocalApp.reminders.refusedForModel) }
        let s = kit.store
        var calendars: [EKCalendar]?
        if let list {
            let match = s.calendars(for: .reminder).filter { $0.title.caseInsensitiveCompare(list) == .orderedSame }
            guard !match.isEmpty else {
                let names = s.calendars(for: .reminder).map(\.title).sorted().prefix(20).joined(separator: ", ")
                throw ToolFailure("There’s no list called “\(list)”. Lists: \(names).")
            }
            calendars = match
        }
        let predicate = s.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: calendars)
        let found: [ReminderSnapshot] = await withCheckedContinuation { c in
            s.fetchReminders(matching: predicate) { items in
                // EKReminder isn't Sendable: copy what Tarn needs on EventKit's own queue.
                c.resume(returning: (items ?? []).map(ReminderSnapshot.init))
            }
        }
        return found.map(\.entry)
    }

    func add(_ reminder: NewReminder) throws {
        guard access() == .granted else { throw ToolFailure(LocalApp.reminders.refusedForModel) }
        let s = kit.store
        guard let list = target else { throw ToolFailure("Reminders has no list to add to. Ask the user to choose a default list in Reminders’ settings.") }
        let r = EKReminder(eventStore: s)
        r.calendar = list
        r.title = reminder.title
        if let due = reminder.due {
            let units: Set<Calendar.Component> = reminder.dueHasTime ? [.year, .month, .day, .hour, .minute, .timeZone] : [.year, .month, .day]
            r.dueDateComponents = Calendar.current.dateComponents(units, from: due)
            // A reminder with a time alerts then, as one set in Reminders does.
            if reminder.dueHasTime { r.addAlarm(EKAlarm(absoluteDate: due)) }
        }
        try s.save(r, commit: true)
    }

    func complete(id: String) throws {
        guard access() == .granted else { throw ToolFailure(LocalApp.reminders.refusedForModel) }
        let s = kit.store
        guard let r = s.calendarItem(withIdentifier: id) as? EKReminder, !r.isCompleted else {
            throw ToolFailure("That reminder is no longer open.")
        }
        // Debug test runs may only tick off what they added themselves.
        if let only = kit.testListId, r.calendar?.calendarIdentifier != only { throw ToolFailure("Test run: only reminders in the test list can be ticked off.") }
        r.isCompleted = true
        try s.save(r, commit: true)
    }
}

private struct ReminderSnapshot: Sendable {
    let entry: ReminderEntry
    init(_ r: EKReminder) {
        let comps = r.dueDateComponents
        let hasTime = comps?.hour != nil
        var due: Date?
        if var c = comps {
            if c.calendar == nil { c.calendar = Calendar.current }
            due = c.date
        }
        entry = ReminderEntry(id: r.calendarItemIdentifier, title: r.title ?? "(no title)", list: r.calendar?.title ?? "",
                              due: due, dueHasTime: hasTime, notes: r.notes)
    }
}
