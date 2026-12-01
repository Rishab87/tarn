#if DEBUG
import AppKit
import SwiftUI

/// Test hooks for driving Files without hands (Debug builds only). Steps run in this order,
/// each only when its argument is given; everything is logged to tour.log in the data folder.
///   -TarnFilesWindow find|tidy   open the Files window on that part
///   -TarnAutoRenameOn YES        switch on "Name new screenshots" (throwaway profiles only)
///   -TarnIndex /a,/b             add these folders as searchable and wait for the first index
///   -TarnEngineUp YES            load the model first (and log how long that took)
///   -TarnFind "q1|q2"            run each search, log the results
///   -TarnChatAsk "question"      ask it in a new chat (the model may call find_files); log the tool use
///   -TarnTidy /folder            plan a tidy of the folder, log every row and the timings
///   -TarnTidyApply YES           apply the plan
///   -TarnTidyUndo YES            undo the last tidy (works on its own after a restart)
///   -TarnFilesHold 30            keep running this many seconds (for watching or screenshots)
///   -TarnFilesShots YES          ask the harness for a screenshot at each step (SHOT name files)
///   -TarnTidyOffer /folder       show the chat's "Tidy these files?" question, as after a folder drop
///   -TarnNoticePreview YES       show the screenshot-renamed notice with sample text
///   -TarnFilesSettings YES       show Settings → Files (in a stand-in window) for a screenshot
///   -TarnFilesQuit YES           quit at the end
///   -TarnFilesOnScreen YES       keep the windows on screen (for recording a demo); otherwise the
///                                run parks them off-screen and never brings Tarn to the front, so
///                                test runs don't get in the way of whoever is using the Mac.
///                                Screenshots by window id work off-screen too.
extension FilesController {
    func debugAutomation(log: @escaping (String) -> Void) -> Bool {
        let d = UserDefaults.standard
        let keys = ["TarnTidyOffer", "TarnChatAsk", "TarnNoticePreview", "TarnFilesWindow", "TarnIndex", "TarnFind", "TarnTidy", "TarnTidyUndo", "TarnFilesHold", "TarnAutoRenameOn"]
        guard keys.contains(where: { d.object(forKey: $0) != nil }) else { return false }
        quietWindows = true
        let onScreen = d.bool(forKey: "TarnFilesOnScreen")
        onQueued = { path in log("QUEUED \(URL(fileURLWithPath: path).lastPathComponent) engineUp=\(self.engineIsUp)") }
        TidyNotice.offScreen = !onScreen
        if !onScreen {
            // Park every Tarn window off-screen as it appears, and keep it there.
            NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { note in
                guard let w = note.object as? NSWindow, w.isVisible, w.frame.minX > -9000, !(w is NSPanel) else { return }
                w.setFrameOrigin(NSPoint(x: -12000, y: 200))
            }
        }
        Task { await runDebug(d, log: log) }
        return true
    }

    private func runDebug(_ d: UserDefaults, log: @escaping (String) -> Void) async {
        let shots = d.bool(forKey: "TarnFilesShots")
        func shot(_ name: String, window: String = "files") async {
            guard shots else { return }
            try? await Task.sleep(for: .seconds(1.2))
            log("SHOT \(name) \(window)")
            let ack = Paths.data.appendingPathComponent("tour.ack")
            for _ in 0..<150 {
                if (try? String(contentsOf: ack, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) == name { return }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        onRenamed = { from, to in log("RENAMED \(from) -> \(to)") }
        try? await Task.sleep(for: .seconds(0.8))
        if let tab = d.string(forKey: "TarnFilesWindow") {
            show(tab)
            await shot("files-\(tab)")
        }
        if d.bool(forKey: "TarnAutoRenameOn") { model?.update { $0.autoRename = true } }
        var settingsWindow: NSWindow?
        if let raw = d.string(forKey: "TarnIndex") {
            let t0 = Date()
            for p in raw.split(separator: ",") {
                if let problem = addFolder(URL(fileURLWithPath: String(p))) { log("INFO add \(p): \(problem)") }
            }
            try? await Task.sleep(for: .seconds(1))
            while !indexIdle { try? await Task.sleep(for: .milliseconds(200)) }
            await refreshCounts()
            let size = Self.databaseBytes()
            log(String(format: "INDEX files=%d seconds=%.1f db=%d bytes", indexedCount, Date().timeIntervalSince(t0), size))
        }
        if d.bool(forKey: "TarnEngineUp"), let model {
            let t0 = Date()
            do {
                try await model.ensureEngine()
                log(String(format: "ENGINE ready in %.1fs", Date().timeIntervalSince(t0)))
            } catch {
                log("ENGINE failed: \(error.localizedDescription)")
            }
        }
        if let raw = d.string(forKey: "TarnFind") {
            show("find")
            for (n, q) in raw.split(separator: "|").enumerated() {
                let question = String(q)
                findText = question
                let t0 = Date()
                // The keyword answer alone, for the no-model comparison.
                let plain = await makeFinder(allowModel: false).keyword(question)
                log(String(format: "FIND-KEYWORD %@ -> %@ (%.2fs)", question, plain.hits.prefix(3).map(\.name).description, Date().timeIntervalSince(t0)))
                let t1 = Date()
                find(question)
                try? await Task.sleep(for: .milliseconds(100))
                while findBusy { try? await Task.sleep(for: .milliseconds(100)) }
                log(String(format: "FIND %@ model=%@ (%.2fs)", question, findUsedModel ? "yes" : "no", Date().timeIntervalSince(t1)))
                for h in results.prefix(4) { log("  HIT \(h.name) | \(h.why ?? "-") | \(h.snippet.prefix(80))") }
                await shot("find-\(n + 1)")
            }
        }
        if let question = d.string(forKey: "TarnChatAsk"), let model {
            // The find_files tool, end to end: a real chat question answered by the model.
            log("CHAT tools offered: find_files=\(hasIndex)")
            model.newChat()
            _ = model.send(question, attachments: [])
            try? await Task.sleep(for: .milliseconds(500))
            while model.isAnswering(model.currentId) { try? await Task.sleep(for: .milliseconds(300)) }
            if let m = model.current?.messages.last {
                for case .tool(let t) in m.blocks { log("CHAT TOOL \(t.name) \(t.args.prefix(160)) -> \((t.result ?? "-").prefix(300).replacingOccurrences(of: "\n", with: " / "))") }
                log("CHAT ANSWER \(m.visibleText.prefix(400).replacingOccurrences(of: "\n", with: " "))")
            }
        }
        if let folder = d.string(forKey: "TarnTidy") {
            planTidy([URL(fileURLWithPath: folder)])
            await shot("tidy-naming")
            while tidyBusy { try? await Task.sleep(for: .milliseconds(200)) }
            var read = 0.0, name = 0.0
            for r in rows {
                read += r.readSeconds
                name += r.nameSeconds
                log(String(format: "ROW %@ -> %@/%@ [%@] read=%.2fs name=%.2fs %@", r.source.lastPathComponent, r.folder.isEmpty ? "." : r.folder,
                           r.proposedName, r.how.rawValue, r.readSeconds, r.nameSeconds, r.include ? "" : "(unticked)"))
            }
            let n = Double(max(1, rows.count))
            log(String(format: "TIDY files=%d total=%.1fs perFile=%.2fs readSum=%.1fs nameSum=%.1fs changes=%d note=%@", rows.count, tidySeconds,
                       tidySeconds / n, read, name, plannedChanges, tidyNote ?? "-"))
            await shot("tidy-plan")
            if d.bool(forKey: "TarnTidyApply") {
                let o = applyTidy()
                log("APPLY moved=\(o.moved) clash=\(o.renamedOnClash) failed=\(o.failed) message=\(tidyMessage ?? "-")")
                await shot("tidy-applied")
            }
        }
        if d.bool(forKey: "TarnTidyUndo") {
            show("tidy")
            if let o = undoLastTidy() {
                log("UNDO restored=\(o.restored) asCopy=\(o.restoredAsCopyName) missing=\(o.missing)")
            } else {
                log("UNDO nothing to undo")
            }
            await shot("tidy-undone")
        }
        if let folder = d.string(forKey: "TarnTidyOffer") {
            // What a folder dropped on a chat does: the chat asks whether to tidy it.
            tidyOffer = [URL(fileURLWithPath: folder)]
            await shot("tidy-offer", window: "main")
            tidyOffer = nil
        }
        if d.bool(forKey: "TarnNoticePreview") {
            let w = TidyNotice.previewWindow(title: "Screenshot renamed", detail: "2026-12-01 Rental agreement checklist notes.png")
            w.setFrameOrigin(NSPoint(x: d.bool(forKey: "TarnFilesOnScreen") ? 200 : -12000, y: 300))
            w.orderFrontRegardless()
            await shot("notice-preview", window: "notice")
            w.orderOut(nil)
        }
        if d.bool(forKey: "TarnFilesSettings"), let model {
            // The real Settings window would come to the front; the same pane in a plain window doesn't.
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
            w.title = "Files Settings"
            w.contentView = NSHostingView(rootView: FilesPane().environment(model).frame(width: 640, height: 560))
            w.setFrameOrigin(NSPoint(x: d.bool(forKey: "TarnFilesOnScreen") ? 200 : -12000, y: 200))
            w.orderFrontRegardless()
            settingsWindow = w
            await shot("files-settings", window: "settings")
        }
        let hold = d.double(forKey: "TarnFilesHold")
        if hold > 0 {
            log("HOLD \(hold)")
            let before = eventBatches
            try? await Task.sleep(for: .seconds(hold))
            log("EVENTS \(eventBatches - before) change batches while holding; index idle=\(indexIdle)")
        }
        settingsWindow?.orderOut(nil)
        log("DONE")
        if d.bool(forKey: "TarnFilesQuit") {
            try? await Task.sleep(for: .seconds(0.5))
            NSApp.terminate(nil)
        }
    }

    static func databaseBytes() -> Int {
        ["", "-wal", "-shm"].reduce(0) { sum, suffix in
            sum + ((try? FileManager.default.attributesOfItem(atPath: indexURL.path + suffix)[.size] as? Int) ?? 0)
        }
    }
}
#endif
