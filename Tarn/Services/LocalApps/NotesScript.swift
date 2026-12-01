import AppKit
import CoreServices
import Foundation

/// Notes on this Mac, through the scripting Notes offers (there is no public Notes framework).
/// The script is fixed: what the model asks for travels as arguments (`on run argv`), never
/// as script text, so a note title can't turn into a command. It runs in `osascript`, off the
/// main thread, with a time limit. macOS asks once whether Tarn may control Notes.
final class ScriptNotesStore: NotesStore, @unchecked Sendable {
    static let bundleId = "com.apple.Notes"

    func access() -> LocalAccess { Self.permission(ask: false) }

    func requestAccess() async -> LocalAccess {
        // macOS can only answer while Notes is running: open it in the background first.
        if NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleId).isEmpty,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleId) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.hides = true
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: config)
            try? await Task.sleep(for: .seconds(1))
        }
        return await Task.detached { Self.permission(ask: true) }.value
    }

    /// Reads (or, with `ask`, asks for) permission to send Notes Apple Events.
    static func permission(ask: Bool) -> LocalAccess {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleId)
        guard let desc = target.aeDesc else { return .notAsked }
        let status = AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, ask)
        switch status {
        case noErr: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        default: return .notAsked // procNotFound: Notes isn't running, so macOS can't say yet.
        }
    }

    func find(_ word: String) async throws -> [NoteRef] {
        let out = try await Self.run(["find", word])
        return out.split(separator: Self.rs, omittingEmptySubsequences: true).compactMap { row in
            let f = row.split(separator: Self.us, omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 4 else { return nil }
            return NoteRef(id: f[0], title: f[1], folder: f[2], modified: Double(f[3]).map { Date().addingTimeInterval(-$0) })
        }
    }

    func read(id: String) async throws -> (ref: NoteRef, text: String) {
        let out = try await Self.run(["read", id])
        let f = out.split(separator: Self.us, maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
        guard f.count == 5 else { throw ToolFailure("Notes didn’t return that note.") }
        return (NoteRef(id: f[0], title: f[1], folder: f[2], modified: Double(f[3]).map { Date().addingTimeInterval(-$0) }), f[4])
    }

    func defaultFolderName() async throws -> String {
        try await Self.run(["folder"]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func add(title: String, text: String) async throws {
        _ = try await Self.run(["add", Self.html(title: title, text: text)])
    }

    /// The note's body as Notes stores it: HTML whose first line is the title.
    static func html(title: String, text: String) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        let lines = text.components(separatedBy: "\n").map { $0.isEmpty ? "<div><br></div>" : "<div>\(esc($0))</div>" }
        return "<div><h1>\(esc(title))</h1></div>" + lines.joined()
    }

    private static let rs: Character = "\u{1E}"
    private static let us: Character = "\u{1F}"

    static let script = """
    on run argv
        set cmd to item 1 of argv
        set RS to character id 30
        set US to character id 31
        tell application "Notes"
            if cmd is "find" then
                set w to item 2 of argv
                set out to ""
                set k to 0
                repeat with n in (every note whose name contains w or plaintext contains w)
                    if k is greater than or equal to 25 then exit repeat
                    try
                        if not (password protected of n) then
                            set fname to name of (container of n)
                            if fname is not "Recently Deleted" then
                                set age to ((current date) - (modification date of n)) as integer
                                set out to out & (id of n) & US & (name of n) & US & fname & US & age & RS
                                set k to k + 1
                            end if
                        end if
                    end try
                end repeat
                return out
            else if cmd is "read" then
                set n to note id (item 2 of argv)
                if password protected of n then error "This note is locked." number 1001
                set age to ((current date) - (modification date of n)) as integer
                return (id of n) & US & (name of n) & US & (name of (container of n)) & US & age & US & (plaintext of n)
            else if cmd is "folder" then
                return name of default folder of default account
            else if cmd is "add" then
                make new note at default folder of default account with properties {body:(item 2 of argv)}
                return "ok"
            end if
        end tell
    end run
    """

    /// Runs the fixed script with arguments; gives up after 20 seconds.
    static func run(_ args: [String]) async throws -> String {
        try await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-"] + args
            let input = Pipe(), output = Pipe(), errors = Pipe()
            p.standardInput = input
            p.standardOutput = output
            p.standardError = errors
            try p.run()
            input.fileHandleForWriting.write(Data(script.utf8))
            try? input.fileHandleForWriting.close()
            let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: timer)
            let data = output.fileHandleForReading.readDataToEndOfFile()
            let err = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            timer.cancel()
            guard p.terminationStatus == 0 else {
                if err.contains("-1743") { throw ToolFailure(LocalApp.notes.refusedForModel) }
                if err.contains("1001") { throw ToolFailure("That note is locked, so Tarn can’t read it.") }
                if err.contains("-1728") { throw ToolFailure("That note is no longer there.") }
                if p.terminationReason == .uncaughtSignal { throw ToolFailure("Notes took too long to answer.") }
                throw ToolFailure("Notes couldn’t do that.")
            }
            var s = String(decoding: data, as: UTF8.self)
            if s.hasSuffix("\n") { s.removeLast() }
            return s
        }.value
    }
}
