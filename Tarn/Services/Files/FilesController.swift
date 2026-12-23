import AppKit
import Observation
import SwiftUI

/// Tidy: the state the Tidy window shows, and the naming work behind it.
///
/// Find (the index of chosen folders, the folder watcher, the `find_files` chat tool) and naming
/// new screenshots in those folders were switched off on 1 December 2026: macOS's own search
/// covers finding files. Their source stays (FileIndex, FileFinder, FolderWatcher,
/// FindFilesTool) but nothing here opens the index, watches a folder or reads a file in the
/// background. Tidy only reads what the person drops on Tarn.
@MainActor @Observable
final class FilesController {
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored var openWindow: OpenWindowAction?

    // MARK: Tidy state
    var rows: [TidyRow] = []
    var tidyTitle = ""
    var tidyBusy = false
    var tidyNote: String?
    var tidyMessage: String?
    var canUndo = false
    /// Files dropped on a chat that look like a tidy job; the chat asks what to do.
    var tidyOffer: [URL]?
    @ObservationIgnored private var tidyTask: Task<Void, Never>?
    @ObservationIgnored let journal = TidyJournal(url: FilesController.dir.appendingPathComponent("tidy-log.json"))
    @ObservationIgnored private(set) var tidyStarted: Date?
    @ObservationIgnored private(set) var tidySeconds: Double = 0

    /// Everything Tidy keeps lives in Tarn's data folder, in "files" (the undo log). An index
    /// left there by an earlier version stays on disk, untouched and never opened.
    nonisolated static var dir: URL { Paths.data.appendingPathComponent("files", isDirectory: true) }

    func start(_ model: AppModel) {
        self.model = model
        canUndo = journal.lastUndoable != nil
    }

    // MARK: - Windows

    /// Scripted test runs open the window without bringing Tarn in front of the person.
    @ObservationIgnored var quietWindows = false

    func show() {
        if !quietWindows { NSApp.activate() }
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "files" }) {
            if quietWindows { w.orderFront(nil) } else { w.makeKeyAndOrderFront(nil) }
        } else {
            openWindow?(id: "files")
        }
    }

    // MARK: - Model access

    /// Asks the model for text. Nil when no model is installed: then Tarn names files
    /// without it.
    func textAsk() -> FileFinder.Ask? {
        guard let model, model.activeModelId != nil else { return nil }
        return { [weak model] instruction, text, maxTokens in
            guard let model else { throw ToolFailure("Tarn is closing.") }
            var all = ""
            for try await s in await model.oneShot(instruction: instruction, text: text, maxTokens: maxTokens, counted: false) { all = s }
            return all
        }
    }

    func imageAsk() -> TidyPlanner.AskImage? {
        guard let model, model.activeModelId != nil else { return nil }
        return { [weak model] instruction, jpeg, maxTokens in
            guard let model else { throw ToolFailure("Tarn is closing.") }
            var all = ""
            for try await s in await model.oneShot(instruction: instruction, image: jpeg, maxTokens: maxTokens, counted: false) { all = s }
            return all
        }
    }

    // MARK: - Tidy

    /// Files dropped on a chat: a folder or many files are more likely a tidy job than an attachment.
    static func looksLikeTidy(_ urls: [URL]) -> Bool {
        urls.count >= 6 || urls.contains { (try? $0.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]))
            .map { $0.isDirectory == true && $0.isPackage != true } ?? false }
    }

    func chooseAndTidy() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Tidy"
        panel.message = "Choose a folder or some files. Tarn suggests names and folders first; nothing changes until you apply."
        NSApp.activate()
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        planTidy(panel.urls)
    }

    /// Reads each file and proposes a name and folder. Nothing on disk changes here. `window`
    /// false: the drop shelf shows the plan itself, so the Tidy window stays closed.
    func planTidy(_ urls: [URL], window: Bool = true) {
        guard model?.mayWork() ?? true else { return }
        cancelTidy()
        let items = TidyPlanner.files(in: urls)
        tidyMessage = nil
        tidyNote = nil
        rows = items.map { TidyRow(source: $0.file, root: $0.root) }
        let roots = Set(items.map(\.root.path))
        tidyTitle = roots.count == 1 ? URL(fileURLWithPath: roots.first!).lastPathComponent : "\(roots.count) folders"
        if window { show() }
        guard !rows.isEmpty else {
            tidyMessage = "There’s nothing to tidy there: Tidy works on the files directly inside a folder, not on hidden files or apps."
            return
        }
        let ask = textAsk(), askImage = imageAsk()
        if ask == nil { tidyNote = "Tarn’s AI isn’t set up yet, so names come straight from the text in each file." }
        tidyBusy = true
        tidyStarted = Date()
        tidyTask = Task { await nameAll(ask: ask, askImage: askImage) }
    }

    private func nameAll(ask: FileFinder.Ask?, askImage: TidyPlanner.AskImage?) async {
        let urls = rows.map(\.source)
        var reads: [Int: Task<(FileFacts, Double), Never>] = [:]
        func startRead(_ i: Int) {
            guard i < urls.count, reads[i] == nil else { return }
            let url = urls[i]
            // Reading runs ahead of naming, so the next file's text is ready when the model is free.
            reads[i] = Task.detached(priority: .userInitiated) {
                let t0 = Date()
                let f = await FileReader.facts(url, maxChars: 2000, pdfPages: 2, priority: .interactive)
                return (f, Date().timeIntervalSince(t0))
            }
        }
        for i in 0..<min(3, urls.count) { startRead(i) }
        for i in urls.indices {
            // Low memory, a low battery or Low Power Mode: wait (the window says why).
            while model?.backgroundPause != nil, !Task.isCancelled { try? await Task.sleep(for: .seconds(2)) }
            if Task.isCancelled { break }
            startRead(i + 3)
            guard i < rows.count, rows[i].source == urls[i] else { break }
            // Each change to `rows` redraws the table, so a row is updated twice: when its
            // turn comes, and once with everything when it's named.
            rows[i].state = .naming
            guard let (facts, readTime) = await reads[i]?.value else { continue }
            if Task.isCancelled { break }
            let t1 = Date()
            let p = await TidyPlanner.propose(facts, ask: ask, askImage: askImage)
            guard i < rows.count, rows[i].source == urls[i] else { break }
            var r = rows[i]
            let url = URL(fileURLWithPath: p.name)
            r.kind = facts.kind
            r.readSeconds = readTime
            r.stem = url.deletingPathExtension().lastPathComponent
            r.ext = url.pathExtension
            r.folder = p.folder
            r.how = p.how
            r.nameSeconds = Date().timeIntervalSince(t1)
            r.state = .ready
            // A row starts ticked only if it changes something.
            r.include = p.name != facts.url.lastPathComponent || !p.folder.isEmpty
            rows[i] = r
        }
        for t in reads.values { t.cancel() }
        for i in rows.indices where rows[i].state != .ready { rows[i].state = .ready; rows[i].include = false }
        if ask != nil, rows.contains(where: { $0.how == .guess && $0.kind != .screenshot }) {
            tidyNote = "Tarn’s AI didn’t answer for some files, so their names come straight from their text."
        }
        tidySeconds = tidyStarted.map { Date().timeIntervalSince($0) } ?? 0
        tidyBusy = false
    }

    func cancelTidy() {
        tidyTask?.cancel()
        tidyTask = nil
        if tidyBusy {
            for i in rows.indices where rows[i].state != .ready { rows[i].state = .ready; rows[i].include = false }
        }
        tidyBusy = false
    }

    func closePlan() {
        cancelTidy()
        rows = []
    }

    var plannedChanges: Int { rows.filter(\.include).count }

    func destinations() -> [String: URL] { TidyPlanner.destinations(rows) }

    /// Renames and moves the ticked rows, recording each change for undo.
    @discardableResult
    func applyTidy() -> TidyOutcome {
        cancelTidy()
        let targets = destinations()
        let moves = rows.filter(\.include).compactMap { r in targets[r.id].map { (from: r.source, to: $0) } }.filter { $0.from.path != $0.to.path }
        let outcome = journal.apply(moves, kind: .tidy)
        var msg = "Tidied \(outcome.moved) file\(outcome.moved == 1 ? "" : "s")."
        if outcome.renamedOnClash > 0 { msg += " \(outcome.renamedOnClash) got a number because the name was taken." }
        if !outcome.failed.isEmpty { msg += " Couldn’t move \(outcome.failed.prefix(3).joined(separator: ", "))\(outcome.failed.count > 3 ? "…" : "")." }
        tidyMessage = msg
        rows = []
        canUndo = journal.lastUndoable != nil
        return outcome
    }

    @discardableResult
    func undoLastTidy() -> UndoOutcome? {
        let outcome = journal.undoLast()
        if let o = outcome { tidyMessage = Self.describe(o) }
        canUndo = journal.lastUndoable != nil
        return outcome
    }

    static func describe(_ o: UndoOutcome) -> String {
        var msg = "Put back \(o.restored) file\(o.restored == 1 ? "" : "s")."
        if o.restoredAsCopyName > 0 { msg += " \(o.restoredAsCopyName) got a number because something new has the old name." }
        if o.missing > 0 { msg += " \(o.missing) had moved since, so Tarn left \(o.missing == 1 ? "it" : "them") alone." }
        return msg
    }

    // MARK: - Guardrails

    /// Background machine work is running: naming files for a tidy.
    var busyInBackground: Bool { tidyBusy }

    /// Memory is critically low: stop machine work at once.
    func stopBackgroundForMemory() {
        if tidyBusy {
            cancelTidy()
            tidyNote = "Tarn stopped naming because your Mac ran low on memory. Start over to name the rest."
        }
    }
}
