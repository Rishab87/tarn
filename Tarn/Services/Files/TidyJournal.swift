import Darwin
import Foundation

/// One file moved or renamed by Tidy or by naming a new screenshot.
struct TidyMove: Codable, Equatable, Sendable {
    var from: String
    var to: String
}

/// Everything one Apply (or one automatic rename) changed, in order.
struct TidyBatch: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case tidy, autoRename }
    var id: String
    var date: Date
    var kind: Kind
    var moves: [TidyMove] = []
    /// Folders this batch made; undo removes them again if they are empty.
    var createdFolders: [String] = []
    var undone = false
}

struct TidyOutcome: Equatable, Sendable {
    var moved = 0
    var renamedOnClash = 0
    var failed: [String] = []
    var batchId: String?
}

struct UndoOutcome: Equatable, Sendable {
    var restored = 0
    /// Put back under a numbered name because something new now has the original one.
    var restoredAsCopyName = 0
    /// No longer where Tidy put it (moved or deleted since); left alone.
    var missing = 0
}

/// The record of every change Tidy makes, kept in Tarn's data folder so "Undo last tidy" can
/// put each file back exactly, also after Tarn restarts. Each move is written to the log the
/// moment it happens, so even a crash halfway through an Apply leaves an exact record.
///
/// Tidy only ever renames and moves. It never deletes a file and never replaces one: a move
/// whose destination exists gets a number instead ("Invoice 2.pdf"), and the move itself uses
/// the kernel's exclusive rename, so a file that appears at the last instant is not replaced.
final class TidyJournal {
    static let keep = 50
    let url: URL
    private(set) var batches: [TidyBatch]

    init(url: URL) {
        self.url = url
        batches = JSONFile.read([TidyBatch].self, from: url) ?? []
    }

    /// The most recent change that can still be undone.
    var lastUndoable: TidyBatch? { batches.last { !$0.undone && !$0.moves.isEmpty } }

    /// Performs `moves` in order. Destination folders are created as needed.
    func apply(_ moves: [(from: URL, to: URL)], kind: TidyBatch.Kind) -> TidyOutcome {
        var batch = TidyBatch(id: UUID().uuidString, date: Date(), kind: kind)
        batches.append(batch)
        var outcome = TidyOutcome(batchId: batch.id)
        let fm = FileManager.default
        for move in moves {
            let dir = move.to.deletingLastPathComponent()
            if !fm.fileExists(atPath: dir.path) {
                do {
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    batch.createdFolders.append(dir.path)
                } catch {
                    outcome.failed.append(move.from.lastPathComponent)
                    continue
                }
            }
            var target = move.to
            if Self.occupied(target, by: move.from) {
                target = dir.appendingPathComponent(TidyNaming.unique(target.lastPathComponent) { Self.occupied(dir.appendingPathComponent($0), by: move.from) })
                outcome.renamedOnClash += 1
            }
            if Self.move(move.from, to: target) {
                batch.moves.append(TidyMove(from: move.from.path, to: target.path))
                outcome.moved += 1
                save(batch)
            } else {
                outcome.failed.append(move.from.lastPathComponent)
            }
        }
        if batch.moves.isEmpty {
            // Nothing happened: leave no empty entry behind (the folders made, if any, are empty).
            for folder in batch.createdFolders.reversed() { rmdir(folder) }
            batches.removeAll { $0.id == batch.id }
            try? JSONFile.write(batches, to: url)
            outcome.batchId = nil
        } else {
            save(batch)
        }
        return outcome
    }

    /// Undoes the most recent batch that can be undone.
    func undoLast() -> UndoOutcome? {
        guard let b = lastUndoable else { return nil }
        return undo(b.id)
    }

    /// Puts every file of one batch back where it was, newest move first.
    func undo(_ id: String) -> UndoOutcome? {
        guard var batch = batches.first(where: { $0.id == id }), !batch.undone else { return nil }
        var outcome = UndoOutcome()
        let fm = FileManager.default
        for move in batch.moves.reversed() {
            let now = URL(fileURLWithPath: move.to)
            var back = URL(fileURLWithPath: move.from)
            guard fm.fileExists(atPath: now.path) else {
                outcome.missing += 1
                continue
            }
            let dir = back.deletingLastPathComponent()
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if Self.occupied(back, by: now) {
                back = dir.appendingPathComponent(TidyNaming.unique(back.lastPathComponent) { Self.occupied(dir.appendingPathComponent($0), by: now) })
                outcome.restoredAsCopyName += 1
            }
            if Self.move(now, to: back) { outcome.restored += 1 } else { outcome.missing += 1 }
        }
        // Folders the tidy made go away only if they are empty again: rmdir never removes a file.
        for folder in batch.createdFolders.reversed() { rmdir(folder) }
        batch.undone = true
        save(batch)
        return outcome
    }

    // MARK: Disk

    /// True when `url` names an existing item other than `mover` itself. (On the Mac's usual
    /// disks "invoice.pdf" and "Invoice.pdf" are the same file, so renaming only the case of a
    /// name finds the file itself at the destination; that is not a clash.)
    static func occupied(_ url: URL, by mover: URL) -> Bool {
        var a = stat(), b = stat()
        guard lstat(url.path, &a) == 0 else { return false }
        guard lstat(mover.path, &b) == 0 else { return true }
        return !(a.st_dev == b.st_dev && a.st_ino == b.st_ino)
    }

    /// Renames without ever replacing: RENAME_EXCL fails if the destination exists. Across
    /// disks (not something Tidy itself proposes) it falls back to Foundation's move, which
    /// also refuses to replace.
    static func move(_ from: URL, to: URL) -> Bool {
        if from.path == to.path { return true }
        let sameFile = !occupied(to, by: from) && FileManager.default.fileExists(atPath: to.path)
        let flags: UInt32 = sameFile ? 0 : UInt32(RENAME_EXCL)
        if renamex_np(from.path, to.path, flags) == 0 { return true }
        if errno == EXDEV { return (try? FileManager.default.moveItem(at: from, to: to)) != nil }
        return false
    }

    private func save(_ batch: TidyBatch) {
        if let i = batches.firstIndex(where: { $0.id == batch.id }) { batches[i] = batch } else { batches.append(batch) }
        if batches.count > Self.keep { batches.removeFirst(batches.count - Self.keep) }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONFile.write(batches, to: url)
    }
}
