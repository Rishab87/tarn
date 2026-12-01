import AppKit
import Foundation
import Observation

/// The three built-in connectors: Calendar, Reminders and Notes on this Mac. No account, no
/// server, nothing to install. Each is off until the person turns it on (in onboarding, the
/// one-time card, or Settings → Connectors), and macOS is asked for its permission only at that
/// moment, never at launch.
enum LocalApp: String, CaseIterable, Codable, Identifiable, Sendable {
    case calendar, reminders, notes
    var id: String { rawValue }

    var name: String {
        switch self {
        case .calendar: "Calendar"
        case .reminders: "Reminders"
        case .notes: "Notes"
        }
    }

    var symbol: String {
        switch self {
        case .calendar: "calendar"
        case .reminders: "checklist"
        case .notes: "note.text"
        }
    }

    /// One plain line on what it lets Tarn do.
    var line: String {
        switch self {
        case .calendar: "See what’s on and add events."
        case .reminders: "See your list, add reminders and tick them off."
        case .notes: "Find, read and add notes."
        }
    }

    /// What the row says when macOS doesn't let Tarn in.
    func refusal(_ access: LocalAccess) -> String? {
        switch access {
        case .denied: "Tarn isn’t allowed to use \(name)."
        case .writeOnly: "Tarn can add events but not see them."
        case .restricted: "This Mac doesn’t allow apps to use \(name)."
        case .granted, .notAsked: nil
        }
    }

    /// What a tool tells the model when the permission is missing.
    var refusedForModel: String {
        "Tarn isn’t allowed to use \(name). Tell the user they can allow it in System Settings → Privacy & Security, or in Tarn’s Settings → Connectors."
    }

    /// Privacy & Security → the right pane.
    var settingsURL: URL {
        switch self {
        case .calendar: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!
        case .reminders: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!
        case .notes: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!
        }
    }
}

/// The three stores in use: the real apps, or made-up data for tests and scripted runs.
struct LocalStoreSet: Sendable {
    var calendar: any CalendarStore
    var reminders: any ReminderStore
    var notes: any NotesStore

    static func real() -> LocalStoreSet {
        let kit = EventKitStores()
        return LocalStoreSet(calendar: EventKitCalendarStore(kit: kit), reminders: EventKitReminderStore(kit: kit), notes: ScriptNotesStore())
    }

    /// `access`: what the fakes answer before anyone asks (scripted runs start them allowed).
    static func fakes(now: Date = Date(), access: LocalAccess = .notAsked) -> LocalStoreSet {
        LocalStoreSet(calendar: FakeCalendarStore(now: now, state: access), reminders: FakeReminderStore(now: now, state: access),
                      notes: FakeNotesStore(state: access))
    }
}

@MainActor @Observable
final class LocalApps {
    struct Saved: Codable, Equatable {
        var calendar = false
        var reminders = false
        var notes = false
        /// Offered once: in onboarding, or on the card people updating from an older version see.
        var offered = false
    }

    private(set) var saved = Saved()
    private(set) var access: [LocalApp: LocalAccess] = [:]
    /// The one-time card for people who had Tarn before these existed.
    var introOpen = false

    @ObservationIgnored private let file: URL
    @ObservationIgnored private let makeStores: () -> LocalStoreSet
    @ObservationIgnored private var _stores: LocalStoreSet?
    @ObservationIgnored var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }

    init(file: URL, makeStores: @escaping () -> LocalStoreSet = LocalApps.defaultStores) {
        self.file = file
        self.makeStores = makeStores
    }

    /// The stores exist only once something needs them: nothing touches Calendar, Reminders or
    /// Notes while every connector is off.
    var stores: LocalStoreSet {
        if let s = _stores { return s }
        let s = makeStores()
        _stores = s
        return s
    }

    nonisolated static func defaultStores() -> LocalStoreSet {
        #if DEBUG
        // -TarnFakeLocalApps YES: made-up calendar, reminders and notes (tests, scripted runs).
        if UserDefaults.standard.bool(forKey: "TarnFakeLocalApps") { return .fakes(access: .granted) }
        #endif
        return .real()
    }

    func isOn(_ app: LocalApp) -> Bool {
        switch app {
        case .calendar: saved.calendar
        case .reminders: saved.reminders
        case .notes: saved.notes
        }
    }

    /// Loads the switches and reads (never asks for) the permission of the ones that are on.
    /// `onboarded`: the person already used an older Tarn, so they get the one-time card.
    func load(onboarded: Bool) {
        saved = JSONFile.read(Saved.self, from: file) ?? Saved()
        for app in LocalApp.allCases where isOn(app) { access[app] = currentAccess(app) }
        if onboarded && !saved.offered { introOpen = true }
    }

    private func currentAccess(_ app: LocalApp) -> LocalAccess {
        switch app {
        case .calendar: stores.calendar.access()
        case .reminders: stores.reminders.access()
        case .notes: stores.notes.access()
        }
    }

    /// Reads the permission again (after the person comes back from System Settings).
    func refresh() {
        for app in LocalApp.allCases where isOn(app) {
            let now = currentAccess(app)
            // Notes can't answer while it isn't running: keep the last answer instead of "not asked".
            if app == .notes, now == .notAsked, access[app] != nil { continue }
            if access[app] != now { access[app] = now }
        }
    }

    /// The person pressed Allow or switched it on: turn it on and ask macOS now.
    func turnOn(_ app: LocalApp) async {
        set(app, true)
        let result: LocalAccess
        switch app {
        case .calendar: result = await stores.calendar.requestAccess()
        case .reminders: result = await stores.reminders.requestAccess()
        case .notes: result = await stores.notes.requestAccess()
        }
        access[app] = result
    }

    func turnOff(_ app: LocalApp) {
        set(app, false)
    }

    func setOn(_ app: LocalApp, _ on: Bool) {
        if on { Task { await turnOn(app) } } else { turnOff(app) }
    }

    func markOffered() {
        introOpen = false
        guard !saved.offered else { return }
        saved.offered = true
        persist()
    }

    func openSettings(_ app: LocalApp) { openURL(app.settingsURL) }

    private func set(_ app: LocalApp, _ on: Bool) {
        switch app {
        case .calendar: saved.calendar = on
        case .reminders: saved.reminders = on
        case .notes: saved.notes = on
        }
        persist()
    }

    private func persist() { try? JSONFile.write(saved, to: file) }

    /// Granted and on: a tick in onboarding and on the card.
    func ready(_ app: LocalApp) -> Bool { isOn(app) && access[app] == .granted }

    /// Whether the tools for this app are offered to the model: switched on and not refused.
    /// Notes reads "not asked" whenever it isn't running, so only a clear no keeps it out.
    func usable(_ app: LocalApp) -> Bool {
        guard isOn(app) else { return false }
        let a = access[app] ?? .notAsked
        return app == .notes ? (a == .granted || a == .notAsked) : a == .granted
    }

    /// The tools for the connectors that are on and allowed.
    func tools() -> [Tool] {
        var tools: [Tool] = []
        let s = _stores ?? (LocalApp.allCases.contains(where: usable) ? stores : nil)
        guard let s else { return [] }
        if usable(.calendar) { tools += [CalendarEventsTool(store: s.calendar), CalendarAddTool(store: s.calendar)] }
        if usable(.reminders) { tools += [RemindersListTool(store: s.reminders), ReminderAddTool(store: s.reminders), ReminderDoneTool(store: s.reminders)] }
        if usable(.notes) { tools += [NotesSearchTool(store: s.notes), NoteReadTool(store: s.notes), NoteAddTool(store: s.notes)] }
        return tools
    }
}
