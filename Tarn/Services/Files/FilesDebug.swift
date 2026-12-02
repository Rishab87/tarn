#if DEBUG
import AppKit
import SwiftUI

/// Test hooks for driving Files without hands (Debug builds only). Steps run in this order,
/// each only when its argument is given; everything is logged to tour.log in the data folder.
///   -TarnFilesWindow tidy        open the Tidy window
///   -TarnEngineUp YES            load the model first (and log how long that took)
///   -TarnListTools YES           log the tools a new chat offers the model (Find's find_files is gone)
///   -TarnTidy /folder            plan a tidy of the folder, log every row and the timings
///   -TarnTidyApply YES           apply the plan
///   -TarnTidyUndo YES            undo the last tidy (works on its own after a restart)
///   -TarnFilesHold 30            keep running this many seconds (for watching or screenshots)
///   -TarnFilesShots YES          ask the harness for a screenshot at each step (SHOT name files)
///   -TarnTidyOffer /folder       show the chat's "Tidy these files?" question, as after a folder drop
///   -TarnNoticePreview YES       show the screenshot-renamed notice with sample text
///   -TarnFilesQuit YES           quit at the end
///   -TarnFilesOnScreen YES       keep the windows on screen (for recording a demo); otherwise the
///                                run parks them off-screen and never brings Tarn to the front, so
///                                test runs don't get in the way of whoever is using the Mac.
///                                Screenshots by window id work off-screen too.
extension FilesController {
    func debugAutomation(log: @escaping (String) -> Void) -> Bool {
        let d = UserDefaults.standard
        let keys = ["TarnTidyOffer", "TarnListTools", "TarnNoticePreview", "TarnFilesWindow", "TarnTidy", "TarnTidyUndo", "TarnFilesHold"]
        guard keys.contains(where: { d.object(forKey: $0) != nil }) else { return false }
        quietWindows = true
        let onScreen = d.bool(forKey: "TarnFilesOnScreen")
        TidyNotice.offScreen = !onScreen
        if !onScreen {
            // Park every Tarn window off-screen as it appears, and keep it there.
            NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { note in
                guard let w = note.object as? NSWindow, w.isVisible, w.frame.minX > -9000, !(w is NSPanel), !w.className.contains("StatusBar") else { return }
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
        try? await Task.sleep(for: .seconds(0.8))
        if d.string(forKey: "TarnFilesWindow") != nil {
            show()
            await shot("files-tidy")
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
        if d.bool(forKey: "TarnListTools"), let model {
            model.newChat()
            if let chat = model.current { log("TOOLS \(model.availableTools(chat).map(\.name).joined(separator: " "))") }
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
            show()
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
        let hold = d.double(forKey: "TarnFilesHold")
        if hold > 0 {
            log("HOLD \(hold)")
            try? await Task.sleep(for: .seconds(hold))
        }
        log("DONE")
        if d.bool(forKey: "TarnFilesQuit") {
            try? await Task.sleep(for: .seconds(0.5))
            NSApp.terminate(nil)
        }
    }
}
#endif
