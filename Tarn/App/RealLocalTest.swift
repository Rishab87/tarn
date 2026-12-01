#if DEBUG
import EventKit
import Foundation

/// Debug only: a check of the real Calendar and Reminders paths on this Mac
/// (-TarnRealLocalTest YES with -TarnScript steps.json).
///
/// - Asks macOS once for Calendar and Reminders (the person clicks Allow) and waits up to
///   15 minutes for the answer. Without it, nothing else happens.
/// - Everything the chat adds goes into a new calendar and a new reminders list, both called
///   "Tarn test", on the Mac's own ("On My Mac") source when there is one. Ticking off is
///   limited to that list. Both are deleted at the end.
/// - Logs counts and calendar names only, never what an event or reminder says.
enum RealLocalTest {
    static let name = "Tarn test"
    nonisolated(unsafe) private static var before: (calendars: [String], lists: [String]) = ([], [])
    nonisolated(unsafe) private static var calendarId: String?
    nonisolated(unsafe) private static var listId: String?

    static var active: Bool { UserDefaults.standard.bool(forKey: "TarnRealLocalTest") }

    @MainActor
    static func setUp(_ apps: LocalApps, log: @escaping (String) -> Void) async -> Bool {
        log("ACCESS start calendar=\(EventKitStores.access(.event)) reminders=\(EventKitStores.access(.reminder))")
        // Asks macOS (its dialog appears only if it never answered before). Not awaited: the
        // request waits for as long as the dialog is open, and the 15-minute limit below must hold.
        Task { await apps.turnOn(.calendar); await apps.turnOn(.reminders) }
        let end = Date().addingTimeInterval(15 * 60)
        var last = ""
        while Date() < end {
            let c = EventKitStores.access(.event), r = EventKitStores.access(.reminder)
            let now = "calendar=\(c) reminders=\(r)"
            if now != last { log("ACCESS \(now)"); last = now }
            if c == .granted && r == .granted { break }
            if c == .denied || r == .denied { break }
            try? await Task.sleep(for: .seconds(5))
        }
        apps.refresh()
        guard EventKitStores.access(.event) == .granted, EventKitStores.access(.reminder) == .granted,
              let kit = (apps.stores.calendar as? EventKitCalendarStore)?.kit else {
            log("NOGRANT calendar=\(EventKitStores.access(.event)) reminders=\(EventKitStores.access(.reminder))")
            return false
        }
        let s = kit.store
        s.reset()
        before = (s.calendars(for: .event).map(\.title).sorted(), s.calendars(for: .reminder).map(\.title).sorted())
        log("BEFORE calendars=\(before.calendars.count) \(before.calendars) lists=\(before.lists.count) \(before.lists)")
        guard !before.calendars.contains(name), !before.lists.contains(name) else {
            log("ERROR a “\(name)” calendar or list already exists; not touching it")
            return false
        }
        func make(_ type: EKEntityType) -> EKCalendar? {
            let local = s.sources.filter { $0.sourceType == .local }
            let fallback = type == .event ? s.defaultCalendarForNewEvents?.source : s.defaultCalendarForNewReminders()?.source
            for source in local + [fallback].compactMap({ $0 }) {
                let c = EKCalendar(for: type, eventStore: s)
                c.title = name
                c.source = source
                do {
                    try s.saveCalendar(c, commit: true)
                    log("CREATED \(type == .event ? "calendar" : "list") in source type=\(source.sourceType.rawValue) (\(source.sourceType == .local ? "On My Mac" : source.title))")
                    return c
                } catch {
                    log("INFO couldn’t make the \(type == .event ? "calendar" : "list") in source type=\(source.sourceType.rawValue): \(error.localizedDescription)")
                }
            }
            return nil
        }
        guard let cal = make(.event), let list = make(.reminder) else {
            log("ERROR couldn’t make the test calendar and list")
            await cleanUp(apps, log: log)
            return false
        }
        calendarId = cal.calendarIdentifier
        listId = list.calendarIdentifier
        kit.testCalendarId = cal.calendarIdentifier
        kit.testListId = list.calendarIdentifier
        // The counts the chat should find, straight from the calendar store (Calendar.app's data).
        let day = Calendar.current.startOfDay(for: Date())
        let tomorrow = DateInterval(start: Calendar.current.date(byAdding: .day, value: 1, to: day)!, end: Calendar.current.date(byAdding: .day, value: 2, to: day)!)
        let week = Calendar.current.dateInterval(of: .weekOfYear, for: Date())!
        for (label, span) in [("tomorrow", tomorrow), ("this-week", week)] {
            let n = s.events(matching: s.predicateForEvents(withStart: span.start, end: span.end, calendars: nil)).count
            log("COUNT \(label)=\(n)")
        }
        return true
    }

    /// Deletes the test calendar and list, then checks everything else is as it was.
    @MainActor
    static func cleanUp(_ apps: LocalApps, log: @escaping (String) -> Void) async {
        guard let kit = (apps.stores.calendar as? EventKitCalendarStore)?.kit else { return }
        let s = kit.store
        if let id = calendarId, let c = s.calendar(withIdentifier: id) {
            let far = DateInterval(start: Date().addingTimeInterval(-86400 * 30), end: Date().addingTimeInterval(86400 * 60))
            let n = s.events(matching: s.predicateForEvents(withStart: far.start, end: far.end, calendars: [c])).count
            log("TESTCAL events=\(n)")
            do { try s.removeCalendar(c, commit: true); log("REMOVED calendar") } catch { log("ERROR removing calendar: \(error.localizedDescription)") }
        }
        if let id = listId, let l = s.calendar(withIdentifier: id) {
            let done: [String] = await withCheckedContinuation { c in
                s.fetchReminders(matching: s.predicateForCompletedReminders(withCompletionDateStarting: nil, ending: nil, calendars: [l])) { c.resume(returning: ($0 ?? []).map { _ in "x" }) }
            }
            let open: [String] = await withCheckedContinuation { c in
                s.fetchReminders(matching: s.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: [l])) { c.resume(returning: ($0 ?? []).map { _ in "x" }) }
            }
            log("TESTLIST completed=\(done.count) open=\(open.count)")
            do { try s.removeCalendar(l, commit: true); log("REMOVED list") } catch { log("ERROR removing list: \(error.localizedDescription)") }
        }
        kit.testCalendarId = nil
        kit.testListId = nil
        s.reset()
        let after = (s.calendars(for: .event).map(\.title).sorted(), s.calendars(for: .reminder).map(\.title).sorted())
        log("AFTER calendars=\(after.0.count) \(after.0) lists=\(after.1.count) \(after.1)")
        log(after.0 == before.calendars && after.1 == before.lists ? "SAME as before" : "DIFFERENT from before")
    }
}
#endif
