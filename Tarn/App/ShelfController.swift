import AppKit
import Observation
import SwiftUI

/// The drop shelf: start dragging files anywhere (Finder, the desktop) and a small shelf slides
/// out under the top of the screen. Drop them on it and choose: rename and organize them (Tidy,
/// with its Undo), summarize the batch, or pull a table out of them. Everything is read on this
/// Mac.
///
/// Noticing the drag needs no permission: macOS tells any app when the mouse is dragged, and the
/// drag clipboard says whether files are on it (never which app they came from or what else is
/// on screen). Tarn looks at that clipboard only at the start of a drag.
@MainActor @Observable
final class ShelfController {
    enum Phase: Equatable {
        case hidden
        /// Files are being dragged: the shelf is out and waits for them.
        case waiting
        /// Dropped: what should Tarn do with them?
        case choose
        /// Reading the files for a summary or a table.
        case reading(ShelfAction, done: Int, total: Int)
        /// The model is writing the summary or the table.
        case writing(ShelfAction)
        /// Tidy is reading and naming the files.
        case naming
        /// The names are ready: apply, or look closer.
        case plan
        /// Applied: what changed, and Undo.
        case tidied(String)
        /// A summary to read, or a table that was copied.
        case result(ShelfAction)
        case note(String)
    }

    private(set) var phase: Phase = .hidden
    private(set) var urls: [URL] = []
    /// The summary or the table's rows as they are written.
    private(set) var answer = ""
    /// Rows in the finished table (for "Copied 8 rows as CSV").
    private(set) var tableRows = 0
    /// A drag is over the shelf.
    var targeted = false
    var hovering = false
    /// Bumped each time the shelf slides out.
    private(set) var showCount = 0
    /// The notch's size when the shelf grows out of it: on a display with a notch that no other
    /// app is using. nil: the shelf is a small piece of glass under the menu bar.
    private(set) var notch: CGSize?
    /// Scripted recordings only: a screen recording doesn't show the Mac's notch (it is hardware),
    /// so the take keeps a notch-sized black shape there, as the screen looks to a person.
    private(set) var drawsNotch = false

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var panel: ShelfPanel?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var dragCount = 0
    @ObservationIgnored private var gestureStart: TimeInterval?
    @ObservationIgnored private var dragging = false
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var hide: Task<Void, Never>?
    /// Scripted runs keep the shelf behind the person's windows.
    @ObservationIgnored var quietWindows = false
    /// How long the last reading and writing took (Debug runs log it).
    @ObservationIgnored private(set) var lastSeconds: Double = 0

    var files: FilesController? { model?.files }

    init(model: AppModel) {
        self.model = model
    }

    /// Matches the drag watcher to Settings.
    func apply(enabled: Bool) {
        guard enabled else {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            if phase == .waiting { close() }
            return
        }
        guard monitor == nil else { return }
        #if DEBUG
        // Scripted runs must not react to what the person drags meanwhile.
        if ScreenAskController.automationRequested(.standard) || UserDefaults.standard.object(forKey: "TarnShelf") != nil { return }
        #endif
        dragCount = NSPasteboard(name: .drag).changeCount
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.mouse(event) }
        }
    }

    /// Every drag on the Mac passes through here, so it does almost nothing: for the first moment
    /// of a drag it asks whether the drag clipboard changed, and only then what is on it.
    private func mouse(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDragged:
            guard !dragging else { return }
            let start = gestureStart ?? event.timestamp
            gestureStart = start
            // A file drag puts its files on the drag clipboard as it begins.
            guard event.timestamp - start < 1.5 else { return }
            let board = NSPasteboard(name: .drag)
            let count = board.changeCount
            guard count != dragCount else { return }
            dragCount = count
            guard board.availableType(from: [.fileURL]) != nil else { return }
            dragging = true
            dragBegan()
        case .leftMouseUp:
            gestureStart = nil
            if dragging {
                dragging = false
                dragEnded()
            }
        default:
            break
        }
    }

    // MARK: The drag

    func dragBegan() {
        guard !busy else { return }
        // Every file drag on the Mac comes through here: without a license key the shelf stays away.
        guard model?.licensing.status != .needsKey else { return }
        hide?.cancel()
        keepInFront()
        // With a result still showing, the shelf simply takes the next drop.
        if phase == .hidden || isNote { phase = .waiting }
        show()
    }

    /// The drag ended. If it wasn't dropped here, the shelf goes back up.
    func dragEnded() {
        hide?.cancel()
        hide = Task { [weak self] in
            // A drop on the shelf reports itself a moment after the mouse comes up.
            try? await Task.sleep(for: .milliseconds(260))
            guard let self, !Task.isCancelled, self.phase == .waiting else { return }
            self.close()
        }
    }

    /// Files and folders were dropped on the shelf.
    func dropped(_ dropped: [URL]) {
        let files = dropped.filter(\.isFileURL)
        guard !files.isEmpty, !busy else { return }
        hide?.cancel()
        work?.cancel()
        // Files already waiting on the shelf with nothing done to them yet: the new ones join
        // them, so dropping one by one ends the same as dropping them all at once. After a
        // result, a drop starts afresh.
        urls = Shelf.taking(files, onto: urls, adding: phase == .choose)
        #if DEBUG
        Watch.note("SHELF dropped \(files.count), now holds \(urls.count): \(urls.map(\.lastPathComponent).joined(separator: ", "))")
        #endif
        answer = ""
        targeted = false
        droppedAt = Date()
        phase = .choose
        show()
    }

    /// macOS brings an app forward when a drag pauses over one of its windows, and again when it
    /// takes the drop. For the shelf that would throw Tarn's chat window over the Finder window
    /// the files are coming from. So the app that was in front when the drag began is put back in
    /// front if Tarn is activated during the drag or just after the drop.
    private func keepInFront() {
        let front = NSWorkspace.shared.frontmostApplication
        guard let front, front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        dragSource = front
        guard activation == nil else { return }
        activation = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let source = self.dragSource, !source.isTerminated else { return }
                // Only while the files are in the air or have just landed; later the person may
                // really be switching to Tarn.
                guard self.phase == .waiting || Date().timeIntervalSince(self.droppedAt) < 1.5 else { return }
                source.activate()
            }
        }
    }

    @ObservationIgnored private var dragSource: NSRunningApplication?
    @ObservationIgnored private var activation: NSObjectProtocol?
    @ObservationIgnored private var droppedAt = Date.distantPast

    // MARK: What to do with them

    func run(_ action: ShelfAction) {
        #if DEBUG
        Watch.note("SHELF chose \(action) for \(urls.count) files")
        #endif
        guard !busy, !urls.isEmpty else { return }
        guard model?.mayWork() ?? true else { close(); return }
        hide?.cancel()
        switch action {
        case .tidy: tidy()
        case .summarize, .table: read(action)
        }
    }

    /// One file's change, for the list after a tidy.
    struct Change: Identifiable, Equatable {
        var from: String
        var to: String
        var id: String { from }
    }
    /// What the last tidy did, shown with its Undo.
    private(set) var changes: [Change] = []

    /// Rename and organize: Tidy's own reading and naming, shown here instead of in its window.
    /// One click does it: when the names are ready they are applied, and the shelf shows what
    /// changed with one Undo that puts everything back (Tidy's journal, which survives a restart).
    private func tidy() {
        guard let files else { return }
        files.planTidy(urls, window: false)
        guard !files.rows.isEmpty else {
            phase = .note(files.tidyMessage ?? "There’s nothing to tidy there.")
            return
        }
        phase = .naming
        let t0 = Date()
        work = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            while files.tidyBusy, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(120)) }
            guard let self, !Task.isCancelled, self.phase == .naming else { return }
            self.lastSeconds = Date().timeIntervalSince(t0)
            guard files.plannedChanges > 0 else {
                self.phase = .note("These already have clear names. Nothing to change.")
                #if DEBUG
                Watch.note("SHELF: these already have clear names")
                #endif
                files.closePlan()
                return
            }
            self.changes = files.rows.filter(\.include).map {
                Change(from: $0.source.lastPathComponent, to: ($0.folder.isEmpty ? "" : $0.folder + "/") + $0.proposedName)
            }
            let outcome = files.applyTidy()
            self.phase = .tidied(files.tidyMessage ?? "Tidied \(outcome.moved) files.")
            #if DEBUG
            Watch.note("SHELF tidied: \(outcome.moved) moved")
            #endif
            self.closeSoon(after: 14)
        }
    }

    func applyTidy() {
        guard phase == .plan, let files else { return }
        let outcome = files.applyTidy()
        phase = .tidied(files.tidyMessage ?? "Tidied \(outcome.moved) files.")
        #if DEBUG
        Watch.note("SHELF tidied: \(outcome.moved) moved")
        #endif
        closeSoon(after: 9)
    }

    func undoTidy() {
        #if DEBUG
        Watch.note("SHELF undo")
        #endif
        guard let files, let outcome = files.undoLastTidy() else { return }
        phase = .note(FilesController.describe(outcome))
        closeSoon(after: 3.5)
    }

    /// The full table of names in the Tidy window, to edit them.
    func openTidyWindow() {
        files?.show()
        close(keepPlan: true)
    }

    /// Summarize or Extract table: reads each file (its text, or the words in a picture or a
    /// scanned PDF), then asks the model once for the whole batch.
    private func read(_ action: ShelfAction) {
        guard let model else { return }
        let items = Array(TidyPlanner.files(in: urls).map(\.file).prefix(Shelf.maxRead))
        guard !items.isEmpty else {
            phase = .note("There’s nothing to read there.")
            return
        }
        guard model.activeModelId != nil else {
            phase = .note("Tarn is still setting up its AI. This works once the download finishes.")
            return
        }
        answer = ""
        phase = .reading(action, done: 0, total: items.count)
        model.prewarm()
        let t0 = Date()
        let share = Shelf.charsPerFile(count: items.count)
        work = Task { [weak self] in
            var read: [(name: String, text: String)] = []
            for (i, url) in items.enumerated() {
                let facts = await FileReader.facts(url, maxChars: share, pdfPages: 2, priority: .interactive)
                if Task.isCancelled { return }
                read.append((url.lastPathComponent, facts.text))
                self?.phase = .reading(action, done: i + 1, total: items.count)
            }
            guard let self, !Task.isCancelled else { return }
            self.phase = .writing(action)
            do {
                let instruction = action == .table ? Shelf.tableInstruction : Shelf.summaryInstruction
                for try await part in model.oneShot(instruction: instruction, text: Shelf.describe(read), maxTokens: action == .table ? 1100 : 600) {
                    self.answer = part
                }
            } catch {
                if Task.isCancelled { return }
                self.phase = .note((error as? ToolFailure)?.message ?? error.localizedDescription)
                return
            }
            guard !Task.isCancelled else { return }
            self.lastSeconds = Date().timeIntervalSince(t0)
            if action == .table {
                let csv = CSV.fromTabbedAnswer(self.answer)
                self.answer = csv
                self.tableRows = CSV.rowCount(csv)
                self.copyAnswer()
            }
            self.phase = .result(action)
        }
    }

    /// The summary, or the table, to the clipboard.
    func copyAnswer() {
        guard !answer.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(answer, forType: .string)
    }

    /// Saves the table beside the files it came from and shows it in Finder.
    func saveTable() {
        guard case .result(.table) = phase, let first = urls.first else { return }
        let isFolder = (try? first.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        let dir = isFolder ? first : first.deletingLastPathComponent()
        let stamp = Date().formatted(.iso8601.year().month().day().dateSeparator(.dash))
        let name = TidyNaming.unique("Table \(stamp).csv") { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) }
        let url = dir.appendingPathComponent(name)
        do {
            try Data(answer.utf8).write(to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
            phase = .note("Saved “\(name)”.")
            closeSoon(after: 3)
        } catch {
            phase = .note("Tarn couldn’t save the table there. It is on your clipboard.")
        }
    }

    func stop() {
        work?.cancel()
        files?.cancelTidy()
        phase = urls.isEmpty ? .hidden : .choose
    }

    var busy: Bool {
        switch phase {
        case .reading, .writing, .naming: true
        default: false
        }
    }

    private var isNote: Bool {
        if case .note = phase { return true }
        return false
    }

    // MARK: The window

    private func show() {
        let p = panel ?? makePanel()
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        if let screen, !p.isVisible || phase == .waiting || drawsNotch { place(p, on: screen) }
        p.alphaValue = 1
        if quietWindows {
            p.level = .normal
            p.orderBack(nil)
        } else {
            p.orderFrontRegardless()
        }
        if !shownOnce || phase == .waiting { showCount += 1 }
        shownOnce = true
    }

    @ObservationIgnored private var shownOnce = false

    /// Out of the notch where the display has one and no other app is using it; otherwise under
    /// the menu bar.
    private func place(_ p: ShelfPanel, on screen: NSScreen) {
        let size = ShelfPanel.canvas
        if let n = Shelf.notch(screen: screen.frame, left: screen.auxiliaryTopLeftArea, right: screen.auxiliaryTopRightArea, safeTop: screen.safeAreaInsets.top) {
            let top = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
            let quartz = CGRect(x: n.minX, y: top - n.maxY, width: n.width, height: n.height)
            if !Shelf.notchTaken(Self.windowsOnScreen(), notch: quartz, ownPid: ProcessInfo.processInfo.processIdentifier) {
                notch = n.size
                // From the very top of the screen, centred on the notch, above the menu bar.
                p.setFrame(CGRect(x: n.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height), display: true)
                return
            }
        }
        notch = nil
        let safeTop = screen.frame.maxY - screen.visibleFrame.maxY
        p.setFrame(Shelf.frame(screen: screen.frame, safeTop: safeTop, size: size, gap: 0), display: true)
    }

    static func windowsOnScreen() -> [Shelf.ScreenWindow] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { w in
            guard let b = w[kCGWindowBounds as String] as? [String: Double], let rect = CGRect(dictionaryRepresentation: b as CFDictionary),
                  let pid = w[kCGWindowOwnerPID as String] as? Int32 else { return nil }
            return Shelf.ScreenWindow(owner: w[kCGWindowOwnerName as String] as? String ?? "", pid: pid, layer: w[kCGWindowLayer as String] as? Int ?? 0, bounds: rect)
        }
    }

    /// Scripted recordings: shows the notch itself for the length of the take (see `drawsNotch`).
    func showNotchForRecording(on screen: NSScreen) {
        drawsNotch = true
        let p = panel ?? makePanel()
        place(p, on: screen)
        p.alphaValue = 1
        p.orderFrontRegardless()
    }

    private func makePanel() -> ShelfPanel {
        let p = ShelfPanel()
        let host = NSHostingView(rootView: ShelfView().environment(self))
        host.sizingOptions = []
        p.contentView = host
        panel = p
        return p
    }

    private func closeSoon(after seconds: Double) {
        hide?.cancel()
        hide = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            while let self, !Task.isCancelled, self.hovering { try? await Task.sleep(for: .milliseconds(400)) }
            guard let self, !Task.isCancelled, !self.busy else { return }
            self.close()
        }
    }

    /// `keepPlan`: the Tidy window is taking the plan over, so it isn't thrown away.
    func close(keepPlan: Bool = false) {
        hide?.cancel()
        work?.cancel()
        if phase == .naming || (phase == .plan && !keepPlan) { files?.closePlan() }
        phase = .hidden
        targeted = false
        shownOnce = false
        // The view slides the shelf back up; the window follows once it is out of sight.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(420))
            guard let self, self.phase == .hidden else { return }
            if !self.drawsNotch { self.panel?.orderOut(nil) }
            self.urls = []
            self.answer = ""
        }
    }

    /// The shelf's window (Debug runs log its number for a screenshot).
    var windowNumber: Int? { panel?.windowNumber }
}

/// The shelf's window: a see-through canvas under the top of the screen. It never takes the
/// keyboard and never brings Tarn forward; drops and clicks land on the shelf itself, and the
/// empty part lets everything through.
final class ShelfPanel: NSPanel {
    static let canvas = CGSize(width: 640, height: 520)

    init() {
        super.init(contentRect: CGRect(origin: .zero, size: Self.canvas), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
