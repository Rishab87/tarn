import AppKit
@preconcurrency import UserNotifications

/// What macOS lets Tarn do with notifications.
enum AlertPermission: Equatable, Sendable {
    /// Tarn has never asked.
    case notAsked
    /// Banners or alerts are shown.
    case allowed
    /// Allowed, but delivered without a banner (provisional, or the style is set to None).
    case quiet
    case denied
}

/// What the person did with a notification.
enum ApprovalNoteAction: Equatable, Sendable { case allow, show, dismiss }

/// One notification for one waiting card.
struct ApprovalNote: Equatable, Sendable {
    var id: String
    /// Tells this card's notification apart from any other, so an old one can't answer a new card.
    var token: String
    var title: String
    var body: String
    /// Allow is offered only when the body shows everything the card shows.
    var canAllow: Bool
}

/// The notification centre, behind a protocol: tests and scripted runs use a fake, so they never
/// ask macOS for permission or put a notification in front of whoever is using the Mac.
@MainActor protocol ApprovalNotifier: AnyObject {
    func permission() async -> AlertPermission
    /// Shows macOS's own "Allow notifications?" question. Called only from `ApprovalAlerts`, at
    /// the first moment a card waits while Tarn is in the background.
    func requestPermission() async -> Bool
    func post(_ note: ApprovalNote)
    func withdraw(_ ids: [String])
    /// Notifications left from an earlier run: their cards are gone.
    func withdrawAll()
    var onAnswer: ((_ id: String, _ token: String, _ action: ApprovalNoteAction) -> Void)? { get set }
}

/// What needs no permission: the Dock icon asking for attention, the count on it, and a mark
/// on the menu bar icon.
@MainActor protocol AttentionSignals: AnyObject {
    func bounce() -> Int
    func stopBounce(_ token: Int)
    func setWaiting(_ count: Int)
}

/// Tells the person when a card is waiting for them and Tarn isn't in front: the work stops at
/// the card, and nothing else would say so.
///
/// It never approves anything by itself. Allow in a notification approves that one card, once
/// (never "for this chat"), and only while that card is still waiting; a notification for a card
/// that was answered or stopped is withdrawn, and its buttons do nothing.
@MainActor
final class ApprovalAlerts {
    struct Waiting: Equatable {
        var chatId: String
        var token: String
        var canAllow: Bool
        var fallback = false
        var bounceToken: Int?
    }

    private(set) var waiting: [String: Waiting] = [:]
    private let notifier: ApprovalNotifier
    private let attention: AttentionSignals
    /// Tarn is the app in front and its chat window can be seen.
    var appInFront: () -> Bool
    /// The card is still waiting in the chat (AppModel's approvals).
    var isWaiting: (_ blockId: String) -> Bool
    /// Answers the card "Allow once".
    var approveOnce: (_ blockId: String) -> Void
    /// Brings Tarn forward at the chat with the card.
    var reveal: (_ chatId: String) -> Void
    /// Debug runs log what happened.
    var log: ((String) -> Void)?

    init(notifier: ApprovalNotifier, attention: AttentionSignals, appInFront: @escaping () -> Bool, isWaiting: @escaping (String) -> Bool,
         approveOnce: @escaping (String) -> Void, reveal: @escaping (String) -> Void) {
        self.notifier = notifier
        self.attention = attention
        self.appInFront = appInFront
        self.isWaiting = isWaiting
        self.approveOnce = approveOnce
        self.reveal = reveal
    }

    /// At launch: listen for answers and clear notifications a previous run left. Never asks
    /// macOS for permission.
    func start() {
        notifier.onAnswer = { [weak self] id, token, action in self?.handle(id: id, token: token, action: action) }
        notifier.withdrawAll()
    }

    nonisolated static let idPrefix = "tarn-approval-"
    static func noteId(_ blockId: String) -> String { idPrefix + blockId }

    /// A card started waiting. Does nothing while Tarn is in front: the card is right there.
    func cardWaiting(blockId: String, chatId: String, request: ApprovalRequest) {
        guard !appInFront(), waiting[blockId] == nil else { return }
        let text = Self.body(for: request)
        let token = UUID().uuidString
        waiting[blockId] = Waiting(chatId: chatId, token: token, canAllow: text.complete)
        let note = ApprovalNote(id: Self.noteId(blockId), token: token, title: request.title, body: text.body, canAllow: text.complete)
        Task { await deliver(note, blockId: blockId) }
    }

    private func deliver(_ note: ApprovalNote, blockId: String) async {
        guard waiting[blockId]?.token == note.token else { return }
        var permission = await notifier.permission()
        guard waiting[blockId]?.token == note.token else { return }
        // Until macOS says notifications are shown, the Dock and the menu bar say it.
        if permission != .allowed { startFallback(blockId) }
        if permission == .notAsked {
            log?("ALERT asking for notifications")
            permission = await notifier.requestPermission() ? await notifier.permission() : .denied
        }
        // Answered while macOS was asking: nothing to say any more.
        guard waiting[blockId]?.token == note.token else { return }
        switch permission {
        case .allowed:
            stopFallback(blockId)
            fallthrough
        case .quiet:
            notifier.post(note)
            log?("ALERT posted \(note.title) allow=\(note.canAllow)")
        case .denied, .notAsked:
            log?("ALERT no notifications: Dock and menu bar only")
        }
    }

    private func startFallback(_ blockId: String) {
        guard var w = waiting[blockId], !w.fallback else { return }
        w.fallback = true
        w.bounceToken = attention.bounce()
        waiting[blockId] = w
        updateCount()
        log?("ALERT fallback on")
    }

    private func stopFallback(_ blockId: String) {
        guard var w = waiting[blockId], w.fallback else { return }
        if let t = w.bounceToken { attention.stopBounce(t) }
        w.fallback = false
        w.bounceToken = nil
        waiting[blockId] = w
        updateCount()
    }

    private func updateCount() {
        attention.setWaiting(waiting.values.filter(\.fallback).count)
    }

    /// The card was answered, here or in the chat, or its chat was stopped.
    func answered(_ blockId: String) {
        guard let w = waiting.removeValue(forKey: blockId) else { return }
        notifier.withdraw([Self.noteId(blockId)])
        if let t = w.bounceToken { attention.stopBounce(t) }
        updateCount()
    }

    /// Tarn came to the front: the Dock can stop bouncing (the count and the mark stay while a
    /// card waits).
    func appBecameActive() {
        for (id, w) in waiting {
            guard let t = w.bounceToken else { continue }
            attention.stopBounce(t)
            waiting[id]?.bounceToken = nil
        }
    }

    func handle(id: String, token: String, action: ApprovalNoteAction) {
        let blockId = id.hasPrefix(Self.idPrefix) ? String(id.dropFirst(Self.idPrefix.count)) : id
        // A card that was answered or stopped meanwhile, or a notification from an earlier run.
        guard let w = waiting[blockId], w.token == token, isWaiting(blockId) else {
            log?("ALERT stale \(action)")
            notifier.withdraw([id])
            return
        }
        switch action {
        case .allow where w.canAllow:
            log?("ALERT allow once")
            answered(blockId)
            approveOnce(blockId)
        case .allow, .show:
            log?("ALERT show")
            reveal(w.chatId)
        case .dismiss:
            break
        }
    }

    // MARK: What the notification says

    /// Lines and characters a notification shows in full (macOS cuts a longer body).
    static let maxLines = 4
    static let maxChars = 180

    /// The notification's text for a card, and whether it is the card's whole detail. When it
    /// isn't (a long command, a file's new contents), the notification offers only Show.
    static func body(for request: ApprovalRequest) -> (body: String, complete: Bool) {
        // Blank lines only separate the card's parts ("Replace: … With: …"); a notification has
        // no room for them, and leaving them out hides nothing.
        let lines = request.detail.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let detail = lines.joined(separator: "\n").trimmingCharacters(in: .whitespaces)
        if detail.count <= maxChars, lines.count <= maxLines { return (detail, true) }
        let first = lines.first.map(String.init) ?? ""
        let short = first.count > 100 ? String(first.prefix(100)) + "…" : first + (lines.count > 1 ? " …" : "")
        return (short + "\nOpen Tarn to see all of it before you allow.", false)
    }
}

// MARK: - The real notification centre

@MainActor
final class SystemApprovalNotifier: NSObject, ApprovalNotifier, UNUserNotificationCenterDelegate {
    static let allowCategory = "tarn-approval-allow"
    static let showCategory = "tarn-approval-show"
    static let allowAction = "allow"
    static let showAction = "show"

    var onAnswer: ((String, String, ApprovalNoteAction) -> Void)?
    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
        // Allow needs the Mac unlocked; Show brings Tarn forward.
        let allow = UNNotificationAction(identifier: Self.allowAction, title: "Allow", options: [.authenticationRequired])
        let show = UNNotificationAction(identifier: Self.showAction, title: "Show", options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.allowCategory, actions: [allow, show], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: Self.showCategory, actions: [show], intentIdentifiers: [], options: []),
        ])
    }

    func permission() async -> AlertPermission {
        let s = await center.notificationSettings()
        switch s.authorizationStatus {
        case .notDetermined: return .notAsked
        case .denied: return .denied
        case .provisional: return .quiet
        default: return s.alertSetting == .enabled && s.alertStyle != .none ? .allowed : .quiet
        }
    }

    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func post(_ note: ApprovalNote) {
        let content = UNMutableNotificationContent()
        content.title = note.title
        content.body = note.body
        content.sound = .default
        content.threadIdentifier = "tarn-approvals"
        content.categoryIdentifier = note.canAllow ? Self.allowCategory : Self.showCategory
        content.userInfo = ["token": note.token]
        center.add(UNNotificationRequest(identifier: note.id, content: content, trigger: nil))
    }

    func withdraw(_ ids: [String]) {
        center.removeDeliveredNotifications(withIdentifiers: ids)
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    func withdrawAll() {
        center.getDeliveredNotifications { [center] notes in
            let ids = notes.map(\.request.identifier).filter { $0.hasPrefix(ApprovalAlerts.idPrefix) }
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.identifier
        let token = response.notification.request.content.userInfo["token"] as? String ?? ""
        let action: ApprovalNoteAction = switch response.actionIdentifier {
        case Self.allowAction: .allow
        case Self.showAction, UNNotificationDefaultActionIdentifier: .show
        default: .dismiss
        }
        Task { @MainActor in
            self.onAnswer?(id, token, action)
            completionHandler()
        }
    }

    /// Tarn in front: the card is in the window, no banner needed.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([])
    }
}

/// The Dock icon and the menu bar mark: no permission needed.
@MainActor
final class SystemAttention: AttentionSignals {
    private let setMark: (Int) -> Void
    init(setMark: @escaping (Int) -> Void) { self.setMark = setMark }

    func bounce() -> Int { NSApp.requestUserAttention(.criticalRequest) }
    func stopBounce(_ token: Int) { NSApp.cancelUserAttentionRequest(token) }
    func setWaiting(_ count: Int) {
        NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
        setMark(count)
    }
}

#if DEBUG
/// Scripted runs and the test host: logs instead of notifying, and never asks macOS.
///   -TarnFakeNotify allowed|quiet|denied|notAsked   what the fake says macOS allows (default notAsked)
///   -TarnFakeNotifyGrant YES                        the fake "asking" grants permission
@MainActor
final class LoggingApprovalNotifier: ApprovalNotifier {
    var onAnswer: ((String, String, ApprovalNoteAction) -> Void)?
    var state: AlertPermission
    var grant: Bool
    var log: (String) -> Void
    private(set) var posted: [ApprovalNote] = []
    private(set) var withdrawn: [String] = []
    private(set) var asked = 0

    init(state: AlertPermission = .notAsked, grant: Bool = false, log: @escaping (String) -> Void = { _ in }) {
        self.state = state
        self.grant = grant
        self.log = log
    }

    static func fromLaunchArguments(log: @escaping (String) -> Void) -> LoggingApprovalNotifier {
        let d = UserDefaults.standard
        let state: AlertPermission = switch d.string(forKey: "TarnFakeNotify") {
        case "allowed": .allowed
        case "quiet": .quiet
        case "denied": .denied
        default: .notAsked
        }
        return LoggingApprovalNotifier(state: state, grant: d.bool(forKey: "TarnFakeNotifyGrant"), log: log)
    }

    func permission() async -> AlertPermission { state }
    func requestPermission() async -> Bool {
        asked += 1
        state = grant ? .allowed : .denied
        log("NOTIFY asked permission -> \(grant)")
        return grant
    }
    func post(_ note: ApprovalNote) {
        posted.append(note)
        log("NOTIFY post \(note.id) title=\(note.title) allow=\(note.canAllow) body=\(note.body.replacingOccurrences(of: "\n", with: " / "))")
    }
    func withdraw(_ ids: [String]) {
        withdrawn += ids
        log("NOTIFY withdraw \(ids.joined(separator: ","))")
    }
    func withdrawAll() { log("NOTIFY withdraw all from earlier runs") }

    /// What a click on the notification would send.
    func answer(_ note: ApprovalNote, _ action: ApprovalNoteAction) { onAnswer?(note.id, note.token, action) }
}

@MainActor
final class LoggingAttention: AttentionSignals {
    var log: (String) -> Void
    private(set) var bounces = 0
    private(set) var stopped: [Int] = []
    private(set) var count = 0
    init(log: @escaping (String) -> Void = { _ in }) { self.log = log }
    func bounce() -> Int {
        bounces += 1
        log("ATTENTION dock bounce \(bounces)")
        return bounces
    }
    func stopBounce(_ token: Int) {
        stopped.append(token)
        log("ATTENTION stop bounce \(token)")
    }
    func setWaiting(_ count: Int) {
        self.count = count
        log("ATTENTION waiting=\(count)")
    }
}
#endif
