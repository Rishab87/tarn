// Switched off since 1 December 2026: macOS's own search covers finding files, so nothing in Tarn
// starts this watcher. Kept so Find can come back.
import CoreServices
import Foundation

/// Watches folders with FSEvents, the same change feed Spotlight and Time Machine use. The
/// kernel batches changes and wakes Tarn only when something in those folders changes, so
/// watching costs nothing while nothing happens: no polling, no timers.
final class FolderWatcher {
    struct Change: Sendable {
        var path: String
        /// Created or renamed into place (as opposed to only modified or removed).
        var appeared: Bool
        /// The folder itself needs a fresh look (FSEvents dropped detail).
        var rescan: Bool
    }

    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "app.tarn.files.watch", qos: .utility)
    private let onChange: ([Change]) -> Void

    init(onChange: @escaping ([Change]) -> Void) {
        self.onChange = onChange
    }

    deinit { stop() }

    func start(_ paths: [String]) {
        stop()
        guard !paths.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, rawPaths, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let paths = unsafeBitCast(rawPaths, to: NSArray.self) as? [String] ?? []
            var changes: [Change] = []
            for i in 0..<min(count, paths.count) {
                let f = Int(flags[i])
                let appeared = f & (kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed) != 0
                let rescan = f & (kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged) != 0
                changes.append(Change(path: paths[i], appeared: appeared, rescan: rescan))
            }
            watcher.onChange(changes)
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot)
        guard let s = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, paths as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0, flags) else { return }
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        stream = s
    }

    func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }
}
