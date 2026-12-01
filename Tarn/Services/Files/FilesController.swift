import AppKit
import Observation
import SwiftUI

/// Tidy, Find and the watched folders: the state the Files window and Settings → Files show,
/// and the background work behind them.
///
/// Nothing here reads a folder the person didn't hand to Tarn. The index and the watcher only
/// start once a folder has been added in Settings → Files, and Tidy only touches what was dropped.
@MainActor @Observable
final class FilesController {
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored var openWindow: OpenWindowAction?

    var tab = "find"

    // MARK: Find state
    var findText = ""
    var results: [FileHit] = []
    var findBusy = false
    var findUsedModel = false
    var findDone = false
    @ObservationIgnored private var findTask: Task<Void, Never>?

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

    // MARK: Index state
    var indexedCount = 0
    var folderCounts: [String: Int] = [:]
    var lastUpdate: Date?
    /// The file being read right now; nil when the index is idle.
    var indexing: String?
    var queuedCount = 0
    /// Why reading files for the index is waiting (Low Power Mode, heat, battery, memory).
    var pausedReason: PauseReason?
    @ObservationIgnored private(set) var index: FileIndex?
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var queue: [String] = []
    @ObservationIgnored private var queued: Set<String> = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var pending: [String: Bool] = [:]
    @ObservationIgnored private var quiet: Task<Void, Never>?
    @ObservationIgnored private var renameQueue: [String] = []
    @ObservationIgnored private var scans = 0
    @ObservationIgnored private var renaming = false
    @ObservationIgnored private var renameTask: Task<Void, Never>?
    @ObservationIgnored private var recentlyRenamed: Set<String> = []
    @ObservationIgnored var onIndexIdle: (() -> Void)?
    /// Debug runs log each automatic rename.
    @ObservationIgnored var onRenamed: ((_ from: String, _ to: String) -> Void)?
    @ObservationIgnored var onQueued: ((_ path: String) -> Void)?

    /// Everything this feature keeps lives in Tarn's data folder, in "files".
    nonisolated static var dir: URL { Paths.data.appendingPathComponent("files", isDirectory: true) }
    nonisolated static var indexURL: URL { dir.appendingPathComponent("index.sqlite") }
    nonisolated static var renameQueueURL: URL { dir.appendingPathComponent("rename-queue.json") }
    static let quietSeconds: Double = 3
    /// A watched folder can be big; past this many files the rest is not indexed.
    nonisolated static let maxFilesPerFolder = 20_000

    var watched: [String] { model?.settings.watchedFolders ?? [] }
    var hasIndex: Bool { !watched.isEmpty && indexedCount > 0 }

    func start(_ model: AppModel) {
        self.model = model
        canUndo = journal.lastUndoable != nil
        renameQueue = JSONFile.read([String].self, from: Self.renameQueueURL) ?? []
        guard !watched.isEmpty else { return }
        openIndex()
        startWatching()
        for root in watched { scan(root) }
    }

    // MARK: - Windows

    /// Scripted test runs open the window without bringing Tarn in front of the person.
    @ObservationIgnored var quietWindows = false
    /// FSEvents batches received, for checking that idle really is idle (Debug runs log it).
    @ObservationIgnored private(set) var eventBatches = 0

    func show(_ tab: String? = nil) {
        if let tab { self.tab = tab }
        if !quietWindows { NSApp.activate() }
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "files" }) {
            if quietWindows { w.orderFront(nil) } else { w.makeKeyAndOrderFront(nil) }
        } else {
            openWindow?(id: "files")
        }
    }

    // MARK: - Find

    func find(_ question: String) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        findTask?.cancel()
        guard !q.isEmpty else { results = []; findDone = false; return }
        guard !watched.isEmpty else { results = []; findDone = true; return }
        openIndex()
        findBusy = true
        findDone = false
        let finder = makeFinder(allowModel: true)
        findTask = Task {
            // Keyword results show at once; the model's reading replaces them when it's done.
            let quick = await finder.keyword(q)
            guard !Task.isCancelled else { return }
            results = quick.hits
            findUsedModel = false
            if finder.ask != nil {
                let full = await finder.find(q)
                guard !Task.isCancelled else { return }
                results = full.hits
                findUsedModel = full.usedModel
            }
            findBusy = false
            findDone = true
        }
    }

    func makeFinder(allowModel: Bool) -> FileFinder {
        let index = self.index
        return FileFinder(search: { q, limit in await index?.search(q, limit: limit) ?? [] }, ask: allowModel ? textAsk() : nil)
    }

    /// For the chat tool: search the index with words and filters the chat model already chose.
    func search(_ q: FileQuery, limit: Int) async -> [FileHit] {
        openIndex()
        return await index?.search(q, limit: limit) ?? []
    }

    // MARK: - Model access

    /// Asks the model for text. Nil when no model is installed: then Tarn names and finds files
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

    /// The engine is loaded and awake. Automatic renaming waits for this rather than load a
    /// 6 GB model just to name a screenshot.
    var engineIsUp: Bool {
        guard let model, case .ready = model.engineState else { return false }
        return !model.engine.likelyAsleep
    }

    /// Called when the engine's state changes: names screenshots that waited for it.
    func engineChanged(_ state: EngineState) {
        if case .ready = state, !renameQueue.isEmpty { drainRenames() }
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

    /// Reads each file and proposes a name and folder. Nothing on disk changes here.
    func planTidy(_ urls: [URL]) {
        cancelTidy()
        let items = TidyPlanner.files(in: urls)
        tidyMessage = nil
        tidyNote = nil
        rows = items.map { TidyRow(source: $0.file, root: $0.root) }
        let roots = Set(items.map(\.root.path))
        tidyTitle = roots.count == 1 ? URL(fileURLWithPath: roots.first!).lastPathComponent : "\(roots.count) folders"
        show("tidy")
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
            // Low memory, heat, a low battery or Low Power Mode: wait (the window says why).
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

    // MARK: - Watched folders

    func addFolderWithPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Keep Searchable"
        panel.message = "Choose a folder. Tarn reads the files in it on this Mac so you can find them in plain words."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let problem = addFolder(url) { model?.showToast(problem, error: true) }
    }

    /// Adds a folder to keep searchable. Returns why not, when it can't be.
    @discardableResult
    func addFolder(_ url: URL) -> String? {
        // The real path (as FSEvents reports it: /private/tmp, not /tmp).
        let path = realpath(url.path, nil).map { p in defer { free(p) }; return String(cString: p) } ?? url.standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == "/" || path == home || path.hasPrefix(home + "/Library") || path.hasPrefix("/System") || path.hasPrefix("/Library") {
            return "Choose a folder of your own files, like Documents or Downloads, rather than \(path == home ? "your whole home folder" : "a system folder")."
        }
        if watched.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return "That folder is already searchable." }
        // A parent replaces the folders inside it.
        let inside = watched.filter { $0.hasPrefix(path + "/") }
        model?.update { $0.watchedFolders = $0.watchedFolders.filter { !inside.contains($0) } + [path] }
        openIndex()
        Task {
            for p in inside { await index?.removeRoot(p) }
            await refreshCounts()
        }
        startWatching()
        scan(path)
        return nil
    }

    /// Stops watching a folder and deletes everything the index holds about it.
    func forgetFolder(_ path: String) {
        model?.update { $0.watchedFolders.removeAll { $0 == path } }
        queue.removeAll { $0.hasPrefix(path + "/") }
        queued = Set(queue)
        startWatching()
        Task {
            await index?.removeRoot(path)
            await index?.compact()
            await refreshCounts()
            if watched.isEmpty { closeIndexIfUnused() }
        }
    }

    /// Reads every watched folder again from scratch.
    func rebuildIndex() {
        queue = []
        queued = []
        Task {
            openIndex()
            await index?.removeAll()
            await refreshCounts()
            for root in watched { scan(root) }
        }
    }

    private func closeIndexIfUnused() {
        guard watched.isEmpty else { return }
        watcher?.stop()
        watcher = nil
    }

    /// Settings opens the index only when there is something in it to show.
    func openIndexIfWatching() { if !watched.isEmpty { openIndex() } }

    func openIndex() {
        guard index == nil else { return }
        index = try? FileIndex(url: Self.indexURL)
        Task { await refreshCounts() }
    }

    func refreshCounts() async {
        guard let index else { return }
        indexedCount = await index.count()
        var counts: [String: Int] = [:]
        for root in watched { counts[root] = await index.count(root: root) }
        folderCounts = counts
        lastUpdate = await index.lastUpdate
    }

    private func startWatching() {
        watcher?.stop()
        guard !watched.isEmpty else { watcher = nil; return }
        let w = watcher ?? FolderWatcher { [weak self] changes in
            Task { @MainActor in self?.received(changes) }
        }
        w.start(watched)
        watcher = w
    }

    private func root(for path: String) -> String? {
        watched.first { path == $0 || path.hasPrefix($0 + "/") }
    }

    /// Changes arrive in bursts (a download writes many times, a screenshot is written and then
    /// renamed into place). Collect them and act once the folder has been quiet for a moment.
    private func received(_ changes: [FolderWatcher.Change]) {
        eventBatches += 1
        for c in changes {
            guard let root = root(for: c.path) else { continue }
            if c.rescan { scan(root); continue }
            let rel = c.path.dropFirst(root.count)
            if rel.split(separator: "/").contains(where: { $0.hasPrefix(".") || FolderAccess.skipDirs.contains(String($0)) }) { continue }
            pending[c.path] = (pending[c.path] ?? false) || c.appeared
        }
        guard !pending.isEmpty else { return }
        quiet?.cancel()
        quiet = Task {
            try? await Task.sleep(for: .seconds(Self.quietSeconds))
            guard !Task.isCancelled else { return }
            flushPending()
        }
    }

    private func flushPending() {
        let batch = pending
        pending = [:]
        for (path, appeared) in batch {
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
            if exists, isDir.boolValue {
                // A folder moved in or changed: compare it with the index.
                if let root = root(for: path) { scan(root) }
                continue
            }
            enqueue([path])
            if appeared, exists, model?.settings.autoRename == true { considerRename(path) }
        }
    }

    /// Walks a watched folder (a stat per file, no reading) and queues what is new or changed;
    /// removes what is gone.
    func scan(_ root: String) {
        openIndex()
        guard let index else { return }
        scans += 1
        Task.detached(priority: .background) { [weak self] in
            let known = await index.stamps(root: root)
            let found = Self.walk(root)
            var changed: [String] = []
            for (path, stamp) in found where known[path] != stamp { changed.append(path) }
            for path in known.keys where found[path] == nil { await index.remove(path: path) }
            await self?.scanned(changed.sorted())
        }
    }

    nonisolated static func walk(_ root: String) -> [String: FileStamp] {
        var out: [String: FileStamp] = [:]
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey]
        guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: root, isDirectory: true), includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return out }
        for case let url as URL in e {
            if FolderAccess.skipDirs.contains(url.lastPathComponent) { e.skipDescendants(); continue }
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true, v.isSymbolicLink != true else { continue }
            out[url.path] = FileStamp(size: Int64(v.fileSize ?? 0), modified: v.contentModificationDate?.timeIntervalSince1970 ?? 0)
            if out.count >= maxFilesPerFolder { break }
        }
        return out
    }

    private func scanned(_ changed: [String]) async {
        scans -= 1
        enqueue(changed)
        await refreshCounts()
        if indexIdle { onIndexIdle?() }
    }

    func enqueue(_ paths: [String]) {
        for p in paths where !queued.contains(p) {
            queued.insert(p)
            queue.append(p)
        }
        queuedCount = queue.count
        if worker == nil, !queue.isEmpty { startWorker() }
    }

    private func nextJob() -> (path: String, root: String)? {
        while !queue.isEmpty {
            let p = queue.removeFirst()
            queued.remove(p)
            queuedCount = queue.count
            if let root = root(for: p) { return (p, root) }
        }
        return nil
    }

    /// One file at a time, at background priority (efficiency cores, behind anything the person
    /// is doing), and not while the guardrails pause background work (AppModel.backgroundPause).
    private func startWorker() {
        guard let index else { return }
        worker = Task.detached(priority: .background) { [weak self] in
            var sinceRefresh = 0
            while let job = await self?.nextJob() {
                while let reason = await self?.model?.backgroundPause {
                    await self?.setPaused(reason)
                    try? await Task.sleep(for: .seconds(10))
                }
                await self?.setPaused(nil)
                await self?.setIndexing(URL(fileURLWithPath: job.path).lastPathComponent)
                await Self.indexOne(job.path, root: job.root, index: index) { await self?.watched.contains(job.root) ?? false }
                sinceRefresh += 1
                if sinceRefresh >= 25 { sinceRefresh = 0; await self?.refreshCounts() }
            }
            await self?.workerFinished()
        }
    }

    /// `stillWanted` is asked again after the (slow) read: a folder forgotten meanwhile must not
    /// get a row back.
    nonisolated static func indexOne(_ path: String, root: String, index: FileIndex, stillWanted: () async -> Bool) async {
        let url = URL(fileURLWithPath: path)
        guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]), v.isRegularFile == true else {
            await index.remove(path: path)
            return
        }
        let stamp = FileStamp(size: Int64(v.fileSize ?? 0), modified: v.contentModificationDate?.timeIntervalSince1970 ?? 0)
        if await index.stamp(path: path) == stamp { return }
        let facts = await FileReader.facts(url, maxChars: FileIndex.maxText, pdfPages: 8, priority: .background)
        guard await stillWanted() else { return }
        await index.upsert(facts, root: root)
    }

    private func setPaused(_ v: PauseReason?) { if pausedReason != v { pausedReason = v } }
    private func setIndexing(_ name: String?) { indexing = name }

    private func workerFinished() async {
        worker = nil
        indexing = nil
        await index?.checkpoint()
        await refreshCounts()
        if !queue.isEmpty { startWorker() } else { onIndexIdle?() }
    }

    var indexIdle: Bool { worker == nil && queue.isEmpty && scans == 0 }

    // MARK: - Guardrails

    /// Background machine work is running: naming files, or reading them for the index.
    var busyInBackground: Bool { tidyBusy || renaming || worker != nil }

    /// Memory is critically low: stop machine work at once. Screenshots waiting for a name stay
    /// queued and are named once the model is loaded again for something else.
    func stopBackgroundForMemory() {
        renameTask?.cancel()
        if tidyBusy {
            cancelTidy()
            tidyNote = "Tarn stopped naming because your Mac ran low on memory. Start over to name the rest."
        }
    }

    /// The pause is over: carry on with what waited.
    func resumeBackground() {
        if engineIsUp { drainRenames() }
    }

    /// The Mac is very hot. Say so where the person would look: the Files window shows the pause
    /// line, and screenshots waiting for a name get the notice that job already shows.
    func sayHot() {
        guard !renameQueue.isEmpty, model?.settings.autoRename == true else { return }
        TidyNotice.show(title: "Your Mac is hot", detail: "Tarn will name new screenshots when it cools down.")
    }

    // MARK: - Naming new screenshots

    /// A new file in a watched folder that macOS named as a screenshot or screen recording.
    private func considerRename(_ path: String) {
        let url = URL(fileURLWithPath: path)
        guard !recentlyRenamed.contains(path), Screenshots.isScreenshot(url) else { return }
        // Only new ones: a screenshot from last year that was just moved here keeps its name.
        if let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate, Date().timeIntervalSince(created) > 600 { return }
        if !renameQueue.contains(path) { renameQueue.append(path) }
        saveRenameQueue()
        onQueued?(path)
        if engineIsUp { drainRenames() }
    }

    private func saveRenameQueue() {
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        try? JSONFile.write(renameQueue, to: Self.renameQueueURL)
    }

    /// Names the screenshots that are waiting, one at a time, while the engine is up and no
    /// chat is answering.
    func drainRenames() {
        guard !renaming, !renameQueue.isEmpty, model?.backgroundPause == nil else { return }
        renaming = true
        renameTask = Task {
            defer { renaming = false; renameTask = nil }
            while let path = renameQueue.first {
                guard !Task.isCancelled, engineIsUp, model?.anyAnswering == false, model?.backgroundPause == nil,
                      model?.settings.autoRename == true else { return }
                await renameScreenshot(path)
                renameQueue.removeAll { $0 == path }
                saveRenameQueue()
            }
        }
    }

    private func renameScreenshot(_ path: String) async {
        let url = URL(fileURLWithPath: path)
        // The person may have renamed or moved it in the meantime: then it's theirs.
        guard FileManager.default.fileExists(atPath: path), Screenshots.isSystemScreenshotName(url.lastPathComponent) || Screenshots.isScreenshot(url),
              let model else { return }
        let facts = await FileReader.facts(url, maxChars: 2000, pdfPages: 1, priority: .background)
        // Only use the picture if the vision add-on is already loaded: never restart the engine for this.
        let visionLoaded = model.engine.currentConfig?.visionPath != nil
        let p = await TidyPlanner.propose(facts, ask: textAsk(), askImage: visionLoaded ? imageAsk() : nil)
        guard p.how != .kept, p.name != url.lastPathComponent else { return }
        let dir = url.deletingLastPathComponent()
        let name = TidyNaming.unique(p.name) { c in
            let u = dir.appendingPathComponent(c)
            return FileManager.default.fileExists(atPath: u.path) && TidyJournal.occupied(u, by: url)
        }
        let outcome = journal.apply([(from: url, to: dir.appendingPathComponent(name))], kind: .autoRename)
        guard outcome.moved == 1, let id = outcome.batchId else { return }
        recentlyRenamed.insert(dir.appendingPathComponent(name).path)
        canUndo = true
        onRenamed?(url.lastPathComponent, name)
        TidyNotice.show(title: "Screenshot renamed", detail: name) { [weak self] in
            guard let self, let o = self.journal.undo(id) else { return }
            self.canUndo = self.journal.lastUndoable != nil
            if o.restored == 1 { self.recentlyRenamed.insert(path) }
        }
    }
}
