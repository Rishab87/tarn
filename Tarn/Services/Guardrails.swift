import AppKit
import Foundation
import IOKit.ps

/// Keeps Tarn from being the reason a Mac runs out of memory, overheats or runs flat. Tarn runs in
/// the background (menu bar, ⌥⌘), so it watches what macOS reports and steps back by itself.
///
/// Every threshold here comes from a macOS signal (memory pressure, heat, power source, Low Power
/// Mode) or from time; none assumes a model size or an amount of memory, so the same rules hold
/// for a 2B on an 8 GB Mac and a large model on a 64 GB one.

enum MemoryLevel: Int, Comparable {
    case normal = 1, warning = 2, critical = 4
    static func < (a: MemoryLevel, b: MemoryLevel) -> Bool { a.rawValue < b.rawValue }
    /// macOS's kern.memorystatus_vm_pressure_level: 1 normal, 2 warning, 4 critical.
    init(sysctl value: Int) { self = value >= 4 ? .critical : value >= 2 ? .warning : .normal }
}

/// Why background machine work (naming files, reading files for the index) is waiting.
enum PauseReason: String, Equatable {
    case memory, hot, battery, lowPower

    /// For Settings → Files: "1,204 files indexed · paused while your Mac is hot".
    var short: String {
        switch self {
        case .memory: "paused while memory is low"
        case .hot: "paused while your Mac is hot"
        case .battery: "paused while the battery is low"
        case .lowPower: "paused in Low Power Mode"
        }
    }

    /// One plain line for the Files window.
    var line: String {
        switch self {
        case .memory: "Paused while your Mac is low on memory."
        case .hot: "Paused while your Mac is hot. Tarn carries on when it cools down."
        case .battery: "Paused while the battery is low. Tarn carries on when your Mac is plugged in."
        case .lowPower: "Paused in Low Power Mode."
        }
    }
}

struct GuardSignals: Equatable {
    var memory: MemoryLevel = .normal
    /// How long memory has been at this level.
    var memorySeconds: Double = 0
    var heat: ProcessInfo.ThermalState = .nominal
    var onBattery = false
    /// Charge of the internal battery, 0–100; nil without one.
    var batteryPercent: Int? = nil
    var lowPower = false
    /// An answer the person is waiting for is being written (a chat, the ⌥⌘ box, a rewrite).
    var answering = false
    /// Background machine work is running (naming files, reading files, titles and memory checks).
    var backgroundBusy = false
    /// Tarn has a window on screen (not minimised, not hidden).
    var windowVisible = true
    /// The model is in memory.
    var modelLoaded = false
    /// Seconds since the model last did anything.
    var idleSeconds: Double = 0
    /// Settings → "Free memory when Tarn isn't in use", in seconds; nil for Never.
    var idleLimitSeconds: Double? = nil
    /// Settings → "Warn me when my Mac is low on memory". The memory rules sit under it.
    var memoryGuard = true
    /// How long the loaded model took to load, in seconds; 0 when not measured. A model that is
    /// slow to bring back has to sit unused for longer before Tarn lets go of it by itself.
    var loadSeconds: Double = 0
}

struct GuardDecision: Equatable {
    enum Why: String, Equatable {
        /// Memory critical: tell the person once.
        case memoryCritical
        /// Memory is getting short and the model sat unused: give it back quietly.
        case memoryIdle
        /// No window and unused for 5 minutes: quietly.
        case noWindow
        /// Unused for as long as the idle setting says: quietly.
        case idle
    }

    enum Unload: Equatable {
        case none
        /// Let go of the model now (it loads again on next use).
        case now(Why)
        /// Let the answer being written finish, then let go of the model.
        case afterAnswer
    }

    /// Stop background machine work at once (memory critical).
    var cancelBackground = false
    /// Background machine work waits, and new work doesn't start, while this is set.
    var pause: PauseReason? = nil
    var unload: Unload = .none
    /// Show the existing low-memory alert (memory warning that lasts).
    var memoryAlert = false
    /// The Mac is very hot: say so where the person would look.
    var sayHot = false
}

enum Guardrails {
    /// Memory critical for this long: act. A short spike isn't worth losing the loaded model.
    static let criticalSeconds = 5.0
    /// Memory warning for this long: the alert, and background work waits. (As the alert always did.)
    static let warningSeconds = 45.0
    /// Under a memory warning, a model unused this long is given back at once.
    static let memoryIdleSeconds = 60.0
    /// With no window, the model leaves memory this long after its last use, whatever the idle setting.
    static let noWindowIdleSeconds = 300.0
    /// Below this charge on battery, background batch work waits.
    static let lowBatteryPercent = 15

    /// The two "unused for a while" rules scale with how long the model takes to load, because
    /// that is what a wrong guess costs the person. A 9B loads in about 2 seconds, so it keeps the
    /// plain 60 seconds and 5 minutes; a model near 100 GB takes about a minute (measured rate:
    /// about 2 GB a second), so it gets 10 and 30 minutes. Memory critical never waits for either.
    static func memoryIdleLimit(loadSeconds: Double) -> Double {
        min(max(memoryIdleSeconds, 10 * loadSeconds), 15 * 60)
    }

    static func noWindowIdleLimit(loadSeconds: Double) -> Double {
        min(max(noWindowIdleSeconds, 30 * loadSeconds), 60 * 60)
    }

    static func decide(_ s: GuardSignals) -> GuardDecision {
        var d = GuardDecision()
        if s.memoryGuard {
            if s.memory == .critical, s.memorySeconds >= criticalSeconds {
                d.cancelBackground = true
                d.pause = .memory
                if s.modelLoaded { d.unload = s.answering ? .afterAnswer : .now(.memoryCritical) }
            } else if s.memory >= .warning, s.modelLoaded, !s.answering, !s.backgroundBusy, s.idleSeconds >= memoryIdleLimit(loadSeconds: s.loadSeconds) {
                // Memory is getting short and the model isn't in use: give it back now, without an
                // alert. It loads again ahead of the next question (typing, ⌥⌘, the quick bar).
                d.unload = .now(.memoryIdle)
                if s.memorySeconds >= warningSeconds { d.pause = .memory }
            } else if s.memory >= .warning, s.memorySeconds >= warningSeconds {
                // The alert is for a model in use under pressure: used since the warning began.
                d.memoryAlert = s.modelLoaded && (s.answering || s.backgroundBusy || s.idleSeconds < s.memorySeconds)
                d.pause = .memory
            }
        }
        // Heat never cuts off an answer: macOS already slows the Mac down. Only background work waits.
        if s.heat == .serious || s.heat == .critical { d.pause = d.pause ?? .hot }
        if s.heat == .critical { d.sayHot = true }
        if s.onBattery, let p = s.batteryPercent, p < lowBatteryPercent { d.pause = d.pause ?? .battery }
        if s.lowPower { d.pause = d.pause ?? .lowPower }
        // Idle: the setting with a window; with none, 5 minutes at most whatever the setting says.
        // Tarn stops the AI's process rather than letting llama-server sleep inside it: measured,
        // the sleep left the model's wired memory in place.
        let noWindow = noWindowIdleLimit(loadSeconds: s.loadSeconds)
        let limit = s.windowVisible ? s.idleLimitSeconds : min(s.idleLimitSeconds ?? noWindow, noWindow)
        if d.unload == .none, let limit, s.modelLoaded, !s.answering, !s.backgroundBusy, s.idleSeconds >= limit {
            d.unload = .now(s.windowVisible ? .idle : .noWindow)
        }
        return d
    }

    /// Loading the model at launch, before anyone asked: only when nothing says to hold back.
    static func mayPreload(_ s: GuardSignals) -> Bool {
        !(s.memoryGuard && s.memory >= .warning) && s.heat != .serious && s.heat != .critical
            && !(s.onBattery && (s.batteryPercent ?? 100) < lowBatteryPercent) && !s.lowPower
    }

    static func heatName(_ t: ProcessInfo.ThermalState) -> String {
        switch t {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }
}

/// The power source and the internal battery's charge (IOKit power sources; no permission needed).
enum PowerSource {
    static func read() -> (onBattery: Bool, percent: Int?) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return (false, nil) }
        let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        var percent: Int?
        if let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for ps in list {
                guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                      d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                      let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
                percent = cur * 100 / max
            }
        }
        return (type == kIOPSBatteryPowerValue, percent)
    }
}

/// Reads the signals and asks `Guardrails.decide` what to do whenever one changes, and every
/// 20 seconds for the idle rule. Polls memory once a second only while it isn't normal.
@MainActor
final class GuardMonitor {
    /// What the app knows: answering, background work, windows, the model.
    var appSignals: () -> GuardSignals = { GuardSignals() }
    var onDecision: (GuardDecision, GuardSignals) -> Void = { _, _ in }

    private(set) var memory: MemoryLevel = .normal
    private var memorySince = Date()
    private var memoryPoll: Task<Void, Never>?
    private var tick: Timer?
    private var powerSource: CFRunLoopSource?
    private var observers: [NSObjectProtocol] = []

    /// Debug simulation (launch arguments); nil fields read the real signal.
    struct Simulation {
        var memory: MemoryLevel?
        var heat: ProcessInfo.ThermalState?
        var batteryPercent: Int?
        var lowPower: Bool?
        var noWindow = false
        var active: Bool { memory != nil || heat != nil || batteryPercent != nil || lowPower != nil || noWindow }
    }
    var simulation = Simulation()

    func start() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        })
        observers.append(nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        })
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let monitor = Unmanaged<GuardMonitor>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.evaluate() }
        }, ctx)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
            powerSource = src
        }
        let t = Timer(timeInterval: 20, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.evaluate() } }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        tick = t
        memoryChanged()
    }

    /// The memory pressure source fired, or a simulation changed: re-read the level and keep
    /// watching it until it is back to normal.
    func memoryChanged() {
        updateMemory()
        evaluate()
        guard memory != .normal, memoryPoll == nil else { return }
        memoryPoll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.updateMemory()
                self.evaluate()
                if self.memory == .normal { self.memoryPoll = nil; return }
            }
        }
    }

    private func updateMemory() {
        let level = simulation.memory ?? MemoryLevel(sysctl: MemoryWatcher.level())
        if level != memory { memory = level; memorySince = Date() }
    }

    func signals() -> GuardSignals {
        var s = appSignals()
        s.memory = memory
        s.memorySeconds = Date().timeIntervalSince(memorySince)
        s.heat = simulation.heat ?? ProcessInfo.processInfo.thermalState
        let power = PowerSource.read()
        if let p = simulation.batteryPercent { s.onBattery = true; s.batteryPercent = p } else { s.onBattery = power.onBattery; s.batteryPercent = power.percent }
        s.lowPower = simulation.lowPower ?? ProcessInfo.processInfo.isLowPowerModeEnabled
        if simulation.noWindow { s.windowVisible = false }
        return s
    }

    func evaluate() {
        let s = signals()
        onDecision(Guardrails.decide(s), s)
    }
}
