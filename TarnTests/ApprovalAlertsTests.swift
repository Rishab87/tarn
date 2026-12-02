import AppKit
import Foundation
import Testing
@testable import Tarn

/// A waiting card, the fakes, and what Tarn did: every check runs without macOS's notification
/// centre, so no test can ask for permission or show anything.
@MainActor
private final class Harness {
    let notifier: LoggingApprovalNotifier
    let dock = LoggingAttention()
    var front = false
    var waitingCards: Set<String> = []
    var approved: [String] = []
    var revealed: [String] = []
    lazy var alerts = ApprovalAlerts(notifier: notifier, attention: dock, appInFront: { [unowned self] in self.front },
                                     isWaiting: { [unowned self] in self.waitingCards.contains($0) },
                                     approveOnce: { [unowned self] id in
                                         // What AppModel.approve does: the card stops waiting.
                                         guard self.waitingCards.remove(id) != nil else { return }
                                         self.approved.append(id)
                                     },
                                     reveal: { [unowned self] in self.revealed.append($0) })

    init(_ state: AlertPermission, grant: Bool = false) {
        notifier = LoggingApprovalNotifier(state: state, grant: grant)
        // What AppModel does at launch: without it nothing listens for a notification's answer.
        alerts.start()
    }

    func wait(_ id: String, _ request: ApprovalRequest = ApprovalRequest(title: "Create notes.md?", detail: "# Notes\n- milk")) async {
        waitingCards.insert(id)
        alerts.cardWaiting(blockId: id, chatId: "chat-\(id)", request: request)
        await settle()
    }

    /// The card answered in the chat (what runTool does after the decision).
    func answerInChat(_ id: String) {
        waitingCards.remove(id)
        alerts.answered(id)
    }

    func note(_ id: String) -> ApprovalNote? { notifier.posted.last { $0.id == ApprovalAlerts.noteId(id) } }

    func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(20))
        for _ in 0..<20 { await Task.yield() }
    }
}

@Suite("Approval cards while Tarn is in the background")
@MainActor
struct ApprovalAlertsTests {
    @Test func nothingWhenTarnIsInFront() async {
        let h = Harness(.allowed)
        h.front = true
        await h.wait("a")
        #expect(h.notifier.posted.isEmpty)
        #expect(h.notifier.asked == 0)
        #expect(h.dock.bounces == 0)
        #expect(h.alerts.waiting.isEmpty)
    }

    @Test func aNotificationWhenTarnIsInTheBackground() async throws {
        let h = Harness(.allowed)
        await h.wait("a")
        let n = try #require(h.note("a"))
        #expect(n.title == "Create notes.md?")
        #expect(n.body == "# Notes\n- milk")
        #expect(n.canAllow)
        // Allowed notifications need no Dock bouncing.
        #expect(h.dock.bounces == 0)
    }

    @Test func permissionIsAskedOnlyAtTheFirstBackgroundCardNeverAtLaunch() async {
        let h = Harness(.notAsked, grant: true)
        h.alerts.start()
        await h.settle()
        #expect(h.notifier.asked == 0)
        h.front = true
        await h.wait("in-front")
        #expect(h.notifier.asked == 0)
        h.front = false
        await h.wait("a")
        #expect(h.notifier.asked == 1)
        #expect(h.note("a") != nil)
        await h.wait("b")
        #expect(h.notifier.asked == 1)
        #expect(h.note("b") != nil)
    }

    @Test func allowApprovesExactlyThatOneCardOnce() async throws {
        let h = Harness(.allowed)
        await h.wait("a")
        await h.wait("b")
        let a = try #require(h.note("a"))
        h.notifier.answer(a, .allow)
        #expect(h.approved == ["a"])
        // The same Allow again, and the other card: nothing more.
        h.notifier.answer(a, .allow)
        #expect(h.approved == ["a"])
        #expect(h.waitingCards == ["b"])
        #expect(h.notifier.withdrawn.contains(ApprovalAlerts.noteId("a")))
        #expect(h.revealed.isEmpty)
    }

    @Test func showAndTheNotificationBodyBringTarnToTheCardWithoutAnswering() async throws {
        let h = Harness(.allowed)
        await h.wait("a")
        h.notifier.answer(try #require(h.note("a")), .show)
        #expect(h.revealed == ["chat-a"])
        #expect(h.approved.isEmpty)
        #expect(h.waitingCards == ["a"])
        // Dismissing changes nothing: the card keeps waiting.
        h.notifier.answer(try #require(h.note("a")), .dismiss)
        #expect(h.approved.isEmpty && h.waitingCards == ["a"])
    }

    @Test func aStaleNotificationIsWithdrawnAndItsAllowDoesNothing() async throws {
        let h = Harness(.allowed)
        await h.wait("a")
        let old = try #require(h.note("a"))
        h.answerInChat("a")
        #expect(h.notifier.withdrawn.contains(old.id))
        h.notifier.answer(old, .allow)
        h.notifier.answer(old, .show)
        #expect(h.approved.isEmpty)
        #expect(h.revealed.isEmpty)
        // A new card with the same id: the old notification's token doesn't fit it.
        await h.wait("a")
        h.notifier.answer(old, .allow)
        #expect(h.approved.isEmpty)
        // A notification left from an earlier run (no such card): nothing.
        h.notifier.onAnswer?(ApprovalAlerts.noteId("gone"), "x", .allow)
        #expect(h.approved.isEmpty)
    }

    @Test func aCardAnsweredWhileMacOSIsAskingGetsNoNotification() async {
        let h = Harness(.notAsked, grant: true)
        h.waitingCards.insert("a")
        h.alerts.cardWaiting(blockId: "a", chatId: "c", request: ApprovalRequest(title: "Run this command in your folder?", detail: "ls"))
        h.answerInChat("a")
        await h.settle()
        #expect(h.notifier.posted.isEmpty)
    }

    @Test func withoutPermissionTheDockAndMenuBarSayIt() async {
        let h = Harness(.denied)
        await h.wait("a")
        #expect(h.notifier.posted.isEmpty)
        #expect(h.notifier.asked == 0)
        #expect(h.dock.bounces == 1)
        #expect(h.dock.count == 1)
        await h.wait("b")
        #expect(h.dock.count == 2)
        h.answerInChat("a")
        #expect(h.dock.count == 1)
        #expect(h.dock.stopped == [1])
        h.alerts.appBecameActive()
        #expect(h.dock.stopped.contains(2))
        #expect(h.dock.count == 1) // the mark stays while a card waits
        h.answerInChat("b")
        #expect(h.dock.count == 0)
    }

    @Test func askedAndRefusedFallsBackToo() async {
        let h = Harness(.notAsked, grant: false)
        await h.wait("a")
        #expect(h.notifier.asked == 1)
        #expect(h.notifier.posted.isEmpty)
        #expect(h.dock.count == 1)
    }

    @Test func grantedStopsTheFallback() async {
        let h = Harness(.notAsked, grant: true)
        await h.wait("a")
        #expect(h.note("a") != nil)
        #expect(h.dock.count == 0)
    }

    @Test func quietNotificationsAlsoGetTheFallback() async {
        let h = Harness(.quiet)
        await h.wait("a")
        #expect(h.note("a") != nil)
        #expect(h.dock.count == 1)
    }

    @Test func longCommandsAndReplacedFilesOfferOnlyShow() async throws {
        let h = Harness(.allowed)
        let command = (1...8).map { "echo line \($0)" }.joined(separator: "\n")
        await h.wait("cmd", ApprovalRequest(title: "Run this command in your folder?", detail: command))
        let n = try #require(h.note("cmd"))
        #expect(!n.canAllow)
        #expect(n.body.hasPrefix("echo line 1 …"))
        // An Allow can't reach a Show-only card (and if one did, it only shows).
        h.notifier.answer(n, .allow)
        #expect(h.approved.isEmpty)
        #expect(h.revealed == ["chat-cmd"])

        let content = String(repeating: "A long paragraph of the new file. ", count: 20)
        let replace = ApprovalAlerts.body(for: ApprovalRequest(title: "Replace report.md?", detail: content))
        #expect(!replace.complete)
        // A short command is shown whole, so it can be allowed from the notification.
        let short = ApprovalAlerts.body(for: ApprovalRequest(title: "Run this command in your folder?", detail: "mkdir Receipts"))
        #expect(short.complete && short.body == "mkdir Receipts")
    }

    @Test func everyCardKindKeepsItsTitle() {
        // The notification's title is the card's own title, which names the file or the action.
        for (title, detail) in [("Create notes.md?", "hi"), ("Edit todo.txt?", "Replace:\na\n\nWith:\nb"), ("Add to Calendar?", "Dentist\nTue 9 Dec, 10:00"),
                                ("Open example.com?", "https://example.com/x"), ("Let Linear run “create_issue”?", "{}")] {
            let b = ApprovalAlerts.body(for: ApprovalRequest(title: title, detail: detail))
            #expect(b.complete, "\(title)")
        }
        // A small edit fits once its blank separator line is left out; nothing else is dropped.
        #expect(ApprovalAlerts.body(for: ApprovalRequest(title: "Edit todo.txt?", detail: "Replace:\na\n\nWith:\nb")).body == "Replace:\na\nWith:\nb")
    }
}

@Suite("Find is switched off")
@MainActor
struct FindSwitchedOffTests {
    @Test func chatsAreNotOfferedFindFiles() throws {
        try #require(ProcessInfo.processInfo.environment["TARN_DATA_DIR"] != nil)
        let model = AppModel()
        model.settings = AppSettings()
        model.settings.watchedFolders = [FileManager.default.temporaryDirectory.path]
        var chat = Chat(id: newId(), title: "t", createdAt: Date(), updatedAt: Date())
        chat.folder = FileManager.default.temporaryDirectory.path
        let names = model.availableTools(chat).map(\.name)
        #expect(!names.contains("find_files"))
        // The shared folder's own tools stay: they are not search across the Mac.
        #expect(names.contains("write_file"))
    }

    @Test func startingTidyOpensNoIndexAndWatchesNothing() throws {
        try #require(ProcessInfo.processInfo.environment["TARN_DATA_DIR"] != nil)
        let model = AppModel()
        model.settings = AppSettings()
        // Settings saved by an earlier version, with folders and screenshot naming on.
        model.settings.watchedFolders = [FileManager.default.temporaryDirectory.path]
        model.settings.autoRename = true
        let index = FilesController.dir.appendingPathComponent("index.sqlite")
        let existed = FileManager.default.fileExists(atPath: index.path)
        let files = FilesController()
        files.start(model)
        #expect(FileManager.default.fileExists(atPath: index.path) == existed)
        // Nothing in the controller holds an index or a folder watcher.
        let kinds = Mirror(reflecting: files).children.map { String(describing: type(of: $0.value)) }
        #expect(!kinds.contains { $0.contains("FileIndex") || $0.contains("FolderWatcher") })
        #expect(!files.busyInBackground)
    }

    @Test func theMenuBarStillTidies() {
        var s = AppSettings()
        s.onboarded = true
        let titles = MenuBarMenu.entries(settings: s, paused: false).map(\.title)
        #expect(titles.contains("Tidy files…"))
        #expect(!titles.contains { $0.lowercased().contains("find") })
    }
}
