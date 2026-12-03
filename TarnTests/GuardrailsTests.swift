import Foundation
import Testing
@testable import Tarn

/// A Mac at rest with the model loaded and a window open.
private func calm(_ change: (inout GuardSignals) -> Void = { _ in }) -> GuardSignals {
    var s = GuardSignals(memory: .normal, memorySeconds: 600, freeMemoryPercent: 40, onBattery: false, batteryPercent: 80, lowPower: false,
                         answering: false, backgroundBusy: false, windowVisible: true, modelLoaded: true, idleSeconds: 10, memoryGuard: true)
    change(&s)
    return s
}

/// Memory critical, held `seconds`, with `free` percent of memory free.
private func critical(_ seconds: Double, free: Int?, _ change: (inout GuardSignals) -> Void = { _ in }) -> GuardSignals {
    calm { $0.memory = .critical; $0.memorySeconds = seconds; $0.freeMemoryPercent = free; change(&$0) }
}

@Suite("Guardrails: memory")
struct GuardMemoryTests {
    @Test func calmMacDoesNothing() {
        #expect(Guardrails.decide(calm()) == GuardDecision())
    }

    @Test func criticalWithAlmostNothingFreeForFifteenSecondsUnloads() {
        let d = Guardrails.decide(critical(15, free: 5) { $0.backgroundBusy = true })
        #expect(d.cancelBackground)
        #expect(d.pause == .memory)
        #expect(d.unload == .now(.memoryCritical))
        #expect(!d.memoryAlert)
        #expect(Guardrails.decide(critical(60, free: 0)).unload == .now(.memoryCritical))
    }

    @Test func criticalAloneNeverTakesTheModel() {
        // Critical, but more than 5% free: background work stops, the model stays.
        let d = Guardrails.decide(critical(600, free: 6))
        #expect(d.cancelBackground && d.pause == .memory)
        #expect(d.unload == .none)
        // Almost nothing free, but not yet for 15 seconds.
        #expect(Guardrails.decide(critical(14.9, free: 2)).unload == .none)
        // The share couldn't be read: never counts as low.
        #expect(Guardrails.decide(critical(600, free: nil)).unload == .none)
        // Almost nothing free but only a warning: the model stays.
        #expect(Guardrails.decide(calm { $0.memory = .warning; $0.memorySeconds = 600; $0.freeMemoryPercent = 1 }).unload == .none)
    }

    @Test func aShortCriticalSpikeIsIgnored() {
        #expect(Guardrails.decide(critical(4, free: 3)) == GuardDecision())
    }

    @Test func criticalStopsBackgroundWorkAfterFiveSeconds() {
        let d = Guardrails.decide(critical(5, free: 20))
        #expect(d.cancelBackground && d.pause == .memory && d.unload == .none)
    }

    @Test func criticalDuringAnAnswerLetsItFinishThenUnloads() {
        let during = Guardrails.decide(critical(20, free: 3) { $0.answering = true })
        #expect(during.unload == .afterAnswer)
        #expect(during.cancelBackground)
        let after = Guardrails.decide(critical(40, free: 3))
        #expect(after.unload == .now(.memoryCritical))
    }

    @Test func criticalWithNoModelLoadedStillStopsBackgroundWork() {
        let d = Guardrails.decide(critical(30, free: 2) { $0.modelLoaded = false })
        #expect(d.cancelBackground)
        #expect(d.unload == .none)
        #expect(!d.memoryAlert)
    }

    @Test func aLastingWarningShowsTheAlertAndPausesBackgroundWork() {
        #expect(Guardrails.decide(calm { $0.memory = .warning; $0.memorySeconds = 30 }) == GuardDecision())
        let d = Guardrails.decide(calm { $0.memory = .warning; $0.memorySeconds = 45 })
        #expect(d.memoryAlert)
        #expect(d.pause == .memory)
        #expect(d.unload == .none)
        #expect(!d.cancelBackground)
        // A lasting critical that isn't bad enough to take the model: the alert too.
        #expect(Guardrails.decide(critical(45, free: 12)).memoryAlert)
        // Nothing loaded: nothing to alert about.
        #expect(!Guardrails.decide(calm { $0.memory = .warning; $0.memorySeconds = 60; $0.modelLoaded = false }).memoryAlert)
    }

    @Test func aWarningNeverGivesBackTheModelEarly() {
        // The rule the owner asked to remove: an unused model under a warning stays loaded.
        for idle in [60.0, 600, 3600] {
            let d = Guardrails.decide(calm { $0.memory = .warning; $0.memorySeconds = 300; $0.idleSeconds = idle; $0.idleLimitSeconds = nil })
            #expect(d.unload == .none)
            #expect(d.memoryAlert)
        }
        // A critical spike under 15 s with an unused model: still nothing.
        #expect(Guardrails.decide(critical(2, free: 3) { $0.idleSeconds = 900 }).unload == .none)
    }

    @Test func pressureClears() {
        let d = Guardrails.decide(calm { $0.memory = .normal; $0.memorySeconds = 0 })
        #expect(d.pause == nil)
        #expect(!d.memoryAlert)
        #expect(d.unload == .none)
    }

    @Test func memoryRulesSitUnderTheSetting() {
        let d = Guardrails.decide(critical(60, free: 1) { $0.memoryGuard = false })
        #expect(!d.cancelBackground)
        #expect(d.unload == .none)
        #expect(!d.memoryAlert)
        #expect(d.pause == nil)
    }

    @Test func memoryLevelsFromMacOS() {
        #expect(MemoryLevel(sysctl: 1) == .normal)
        #expect(MemoryLevel(sysctl: 2) == .warning)
        #expect(MemoryLevel(sysctl: 4) == .critical)
        // The free share is read on this Mac and is a percentage.
        let free = MemoryWatcher.freePercent()
        #expect(free.map { (0...100).contains($0) } == true)
    }
}

@Suite("Guardrails: battery and Low Power Mode")
struct GuardPowerTests {
    @Test func lowBatteryPausesBackgroundWork() {
        #expect(Guardrails.decide(calm { $0.onBattery = true; $0.batteryPercent = 14 }).pause == .battery)
        #expect(Guardrails.decide(calm { $0.onBattery = true; $0.batteryPercent = 15 }).pause == nil)
    }

    @Test func pluggedBackIn() {
        #expect(Guardrails.decide(calm { $0.onBattery = false; $0.batteryPercent = 9 }).pause == nil)
    }

    @Test func noBatteryAtAll() {
        #expect(Guardrails.decide(calm { $0.onBattery = false; $0.batteryPercent = nil }).pause == nil)
    }

    @Test func lowPowerMode() {
        #expect(Guardrails.decide(calm { $0.lowPower = true }).pause == .lowPower)
        #expect(Guardrails.decide(calm { $0.lowPower = false }).pause == nil)
    }

    @Test func answersStillWork() {
        let d = Guardrails.decide(calm { $0.onBattery = true; $0.batteryPercent = 5; $0.lowPower = true; $0.answering = true })
        #expect(d.unload == .none)
        #expect(!d.cancelBackground)
    }

    @Test func memoryComesFirstThenBattery() {
        #expect(Guardrails.decide(calm { $0.memory = .warning; $0.memorySeconds = 60; $0.onBattery = true; $0.batteryPercent = 5 }).pause == .memory)
        #expect(Guardrails.decide(calm { $0.onBattery = true; $0.batteryPercent = 5; $0.lowPower = true }).pause == .battery)
    }

    @Test func heatIsNotWatched() {
        // No heat signal at all: nothing in the rules can pause, unload or skip the launch load on it.
        let labels = Mirror(reflecting: GuardSignals()).children.compactMap(\.label)
        #expect(!labels.contains { $0.lowercased().contains("heat") || $0.lowercased().contains("therm") })
        #expect(!Mirror(reflecting: GuardDecision()).children.compactMap(\.label).contains { $0.lowercased().contains("hot") })
    }

    @Test func linesSayWhyInPlainWords() {
        for r in [PauseReason.memory, .battery, .lowPower] {
            for text in [r.line, r.short] {
                #expect(!text.lowercased().contains("thermal"))
                #expect(!text.lowercased().contains("pressure"))
                #expect(!text.lowercased().contains("engine"))
            }
        }
        #expect(PauseReason.battery.line.contains("plugged in"))
    }
}

@Suite("Guardrails: no window")
struct GuardNoWindowTests {
    @Test func withAWindowTheIdleSettingStopsTheModel() {
        #expect(Guardrails.decide(calm { $0.idleLimitSeconds = 900; $0.idleSeconds = 899 }).unload == .none)
        #expect(Guardrails.decide(calm { $0.idleLimitSeconds = 900; $0.idleSeconds = 900 }).unload == .now(.idle))
        #expect(Guardrails.decide(calm { $0.idleLimitSeconds = nil; $0.idleSeconds = 86_400 }).unload == .none) // Never
        #expect(Guardrails.decide(calm { $0.idleLimitSeconds = 300; $0.idleSeconds = 900; $0.answering = true }).unload == .none)
    }

    @Test func withNoWindowFiveMinutesAtMost() {
        #expect(Guardrails.decide(calm { $0.windowVisible = false; $0.idleLimitSeconds = 3600; $0.idleSeconds = 300 }).unload == .now(.noWindow))
        #expect(Guardrails.decide(calm { $0.windowVisible = false; $0.idleLimitSeconds = nil; $0.idleSeconds = 300 }).unload == .now(.noWindow))
    }

    @Test func theEngineNeverSleepsInsideItsProcess() {
        let cfg = Engine.Config(modelId: "m", modelPath: URL(fileURLWithPath: "/tmp/m.gguf"), contextTokens: 8192, idleSeconds: 0)
        let args = Engine.arguments(cfg, port: 1, apiKey: "k")
        #expect(args[(args.firstIndex(of: "--sleep-idle-seconds") ?? 0) + 1] == "-1")
    }

    @Test func unloadsFiveMinutesAfterLastUse() {
        #expect(Guardrails.decide(calm { $0.windowVisible = false; $0.idleSeconds = 299 }).unload == .none)
        #expect(Guardrails.decide(calm { $0.windowVisible = false; $0.idleSeconds = 300 }).unload == .now(.noWindow))
    }

    @Test func withAWindowTheSettingGoverns() {
        #expect(Guardrails.decide(calm { $0.windowVisible = true; $0.idleSeconds = 3600 }).unload == .none)
    }

    @Test func notWhileWorking() {
        #expect(Guardrails.decide(calm { $0.windowVisible = false; $0.idleSeconds = 900; $0.answering = true }).unload == .none)
        #expect(Guardrails.decide(calm { $0.windowVisible = false; $0.idleSeconds = 900; $0.backgroundBusy = true }).unload == .none)
        #expect(Guardrails.decide(calm { $0.windowVisible = false; $0.idleSeconds = 900; $0.modelLoaded = false }).unload == .none)
    }

    @Test func theLaunchLoadFollowsTheSameRule() {
        // Started with no window (at login, or from the menu bar): the model may load...
        let start = calm { $0.windowVisible = false; $0.idleSeconds = 0 }
        #expect(Guardrails.mayPreload(start))
        // ...and leaves memory five minutes after it was loaded if nobody used it.
        #expect(Guardrails.decide(calm { $0.windowVisible = false; $0.idleSeconds = 301 }).unload == .now(.noWindow))
    }

    @Test func noLaunchLoadWhenTheMacIsStruggling() {
        #expect(!Guardrails.mayPreload(calm { $0.memory = .warning }))
        #expect(!Guardrails.mayPreload(calm { $0.memory = .critical; $0.memorySeconds = 0 }))
        #expect(Guardrails.mayPreload(calm { $0.memory = .warning; $0.memoryGuard = false }))
        #expect(!Guardrails.mayPreload(calm { $0.onBattery = true; $0.batteryPercent = 10 }))
        #expect(Guardrails.mayPreload(calm { $0.onBattery = true; $0.batteryPercent = 40 }))
        #expect(!Guardrails.mayPreload(calm { $0.lowPower = true }))
    }
}

@Suite("Guardrails: any Mac, any model")
struct GuardAnyMacTests {
    private func profile(_ gb: Int64) -> HardwareProfile {
        let ram = gb << 30
        let budget = ModelFit.budget(ramBytes: ram, gpuWorkingSetBytes: nil)
        return HardwareProfile(pools: [.init(kind: .unified, budgetBytes: budget, bytesPerSec: 120e9)], ramBytes: ram)
    }

    /// Nothing in the rules reads the Mac's memory or the model's size: an 8 GB Mac running the
    /// 2B and a 64 GB Mac running a large model get the same decisions from the same signals.
    @Test func sameRulesOnAnEightAndASixtyFourGBMac() throws {
        let small = try #require(ModelFit.picks(profile: profile(8)).recommended)
        let large = try #require(ModelFit.picks(profile: profile(64)).recommended)
        #expect(small.model.file.size < 3_000_000_000)
        #expect(large.model.file.size > 10_000_000_000)
        #expect(small.footprintBytes <= ModelFit.budget(ramBytes: 8 << 30, gpuWorkingSetBytes: nil))
        // The only numbers are times and a charge, read against macOS's own signals.
        #expect(Guardrails.criticalSeconds == 5 && Guardrails.unloadCriticalSeconds == 15 && Guardrails.warningSeconds == 45)
        // The one memory figure is a share of whatever the Mac has, not an amount.
        #expect(Guardrails.unloadFreePercent == 5)
        #expect(Guardrails.noWindowIdleSeconds == 300 && Guardrails.lowBatteryPercent == 15)
    }

    /// The figures given to the owner, from the catalog's estimates (not a measurement).
    @Test func figuresForSixteenGB() throws {
        #expect(ModelFit.contextSteps == [32768, 16384, 8192])
        let budget = ModelFit.budget(ramBytes: 16 << 30, gpuWorkingSetBytes: nil)
        #expect(abs(Double(budget) / 1e9 - 8.59) < 0.01)
        let nine = try #require(Catalog.model("qwen3.5-9b"))
        // 6.98 GB with the faster-answers build of the file (5.87 GB; the older one was 5.68 GB).
        #expect(abs(Double(ModelFit.footprint(nine, context: 32768)) / 1e9 - 6.98) < 0.01)
        #expect(abs(Double(nine.kvBytesPerToken * 32768) / 1e9 - 0.57) < 0.01)
    }
}

@Suite("Guardrails: models that are slow to load")
struct GuardLoadTimeTests {
    @Test func aQuickModelKeepsThePlainLimit() {
        // The 9B loads in about 2.4 s here; unmeasured counts as quick too.
        for load in [0.0, 1.0, 2.4, 6.0, 10.0] {
            #expect(Guardrails.noWindowIdleLimit(loadSeconds: load) == 300)
        }
    }

    @Test func aSlowModelWaitsLongerBeforeItIsLetGo() {
        // About a minute to load (a file near 100 GB): 30 minutes with no window.
        #expect(Guardrails.noWindowIdleLimit(loadSeconds: 60) == 1800)
        let hidden = calm { $0.windowVisible = false; $0.loadSeconds = 60; $0.idleSeconds = 1799 }
        #expect(Guardrails.decide(hidden).unload == .none)
        var hiddenLater = hidden; hiddenLater.idleSeconds = 1800
        #expect(Guardrails.decide(hiddenLater).unload == .now(.noWindow))
    }

    @Test func theLimitIsCapped() {
        #expect(Guardrails.noWindowIdleLimit(loadSeconds: 600) == 3600)
    }

    @Test func aShorterIdleSettingStillWinsWithNoWindow() {
        let d = Guardrails.decide(calm { $0.windowVisible = false; $0.loadSeconds = 60; $0.idleLimitSeconds = 300; $0.idleSeconds = 300 })
        #expect(d.unload == .now(.noWindow))
    }

    @Test func memoryCriticalNeverWaitsForASlowModel() {
        let d = Guardrails.decide(critical(15, free: 4) { $0.loadSeconds = 120; $0.idleSeconds = 1 })
        #expect(d.unload == .now(.memoryCritical))
    }
}

@Suite("Guardrails: a Mac with room keeps the model")
struct GuardRoomyTests {
    private let GiB: Int64 = 1 << 30
    private func picks(_ ram: Int64, _ share: Double, _ bandwidth: Double) -> Picks {
        ModelFit.picks(ramBytes: ram * GiB, gpuWorkingSetBytes: Int64(Double(ram * GiB) * share), bandwidthGBs: bandwidth)
    }
    private func roomy(_ pick: ModelPick?, _ p: Picks) -> Bool {
        Guardrails.roomy(footprintBytes: pick?.footprintBytes ?? 0, budgetBytes: p.budgetBytes)
    }

    @Test func whichMacsHaveRoom() {
        // The 27B on Macs with 64 GB or more: it takes a third of the budget or less.
        for (ram, bw) in [(Int64(64), 614.0), (96, 614), (128, 614), (256, 819)] {
            let p = picks(ram, 0.8, bw)
            #expect(p.recommended?.model.id == "qwen3.8-27b")
            #expect(roomy(p.recommended, p), "the 27B on \(ram) GB")
            #expect(roomy(p.lighter, p))
        }
        // A 16 GB Mac never: neither its 9B nor its lighter 4B.
        let small = picks(16, 0.74, 153)
        #expect(!roomy(small.recommended, small) && !roomy(small.lighter, small))
        // 24 GB with the 9B: over half the budget.
        let mid = picks(24, 0.74, 273)
        #expect(!roomy(mid.recommended, mid))
        // 32 and 36 GB: the 35B fills the budget; the lighter 9B does have room.
        for (ram, bw) in [(Int64(32), 150.0), (36, 307)] {
            let p = picks(ram, 0.78, bw)
            #expect(!roomy(p.recommended, p))
            #expect(roomy(p.lighter, p))
        }
        // The very large model someone chose on a 128 GB Mac is never roomy.
        let big = picks(128, 0.8, 614)
        #expect(big.bigger != nil && !roomy(big.bigger, big))
        // Nothing known: no.
        #expect(!Guardrails.roomy(footprintBytes: 0, budgetBytes: 100) && !Guardrails.roomy(footprintBytes: 10, budgetBytes: 0))
        #expect(Guardrails.roomy(footprintBytes: 40, budgetBytes: 100) && !Guardrails.roomy(footprintBytes: 41, budgetBytes: 100))
    }

    @Test func theDefaultSettingMeansKeepItOnlyWithRoom() {
        #expect(Guardrails.idleLimit(minutes: 15, roomy: false) == 900)
        #expect(Guardrails.idleLimit(minutes: 15, roomy: true) == nil)
        // A time the person picked is kept, room or not.
        #expect(Guardrails.idleLimit(minutes: 5, roomy: true) == 300)
        #expect(Guardrails.idleLimit(minutes: 60, roomy: true) == 3600)
        #expect(Guardrails.idleLimit(minutes: 0, roomy: false) == nil && Guardrails.idleLimit(minutes: 0, roomy: true) == nil)
        #expect(AppSettings().idleUnloadMinutes == AppSettings.defaultIdleUnloadMinutes)
    }

    @Test func aRoomyModelStaysWithNoWindow() {
        // A day unused, no window, the setting at its default (so no limit): it stays.
        let kept = calm { $0.roomy = true; $0.windowVisible = false; $0.idleLimitSeconds = nil; $0.idleSeconds = 86_400 }
        #expect(Guardrails.decide(kept) == GuardDecision())
        // The same Mac without room lets go after 5 minutes.
        let gone = calm { $0.windowVisible = false; $0.idleLimitSeconds = nil; $0.idleSeconds = 300 }
        #expect(Guardrails.decide(gone).unload == .now(.noWindow))
    }

    @Test func aChosenTimeStillAppliesWithRoom() {
        let hidden = calm { $0.roomy = true; $0.windowVisible = false; $0.idleLimitSeconds = 300; $0.idleSeconds = 300 }
        #expect(Guardrails.decide(hidden).unload == .now(.noWindow))
        let shown = calm { $0.roomy = true; $0.idleLimitSeconds = 300; $0.idleSeconds = 300 }
        #expect(Guardrails.decide(shown).unload == .now(.idle))
        // Not yet: the 5-minute cap without a window is gone, only the chosen hour counts.
        let hour = calm { $0.roomy = true; $0.windowVisible = false; $0.idleLimitSeconds = 3600; $0.idleSeconds = 3599 }
        #expect(Guardrails.decide(hour).unload == .none)
    }

    @Test func memoryCriticalStillTakesARoomyModel() {
        let d = Guardrails.decide(critical(15, free: 5) { $0.roomy = true; $0.idleLimitSeconds = nil })
        #expect(d.unload == .now(.memoryCritical))
    }
}
