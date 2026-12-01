import Foundation
import Testing
@testable import Tarn

/// A Mac at rest with the model loaded and a window open.
private func calm(_ change: (inout GuardSignals) -> Void = { _ in }) -> GuardSignals {
    var s = GuardSignals(memory: .normal, memorySeconds: 600, heat: .nominal, onBattery: false, batteryPercent: 80, lowPower: false,
                         answering: false, backgroundBusy: false, windowVisible: true, modelLoaded: true, idleSeconds: 10, memoryGuard: true)
    change(&s)
    return s
}

@Suite("Guardrails: memory")
struct GuardMemoryTests {
    @Test func calmMacDoesNothing() {
        #expect(Guardrails.decide(calm()) == GuardDecision())
    }

    @Test func criticalWhileIdleUnloadsAtOnce() {
        let d = Guardrails.decide(calm { $0.memory = .critical; $0.memorySeconds = 5; $0.backgroundBusy = true })
        #expect(d.cancelBackground)
        #expect(d.pause == .memory)
        #expect(d.unload == .now(.memoryCritical))
        #expect(!d.memoryAlert)
    }

    @Test func aShortCriticalSpikeIsIgnored() {
        let d = Guardrails.decide(calm { $0.memory = .critical; $0.memorySeconds = 4 })
        #expect(d == GuardDecision())
    }

    @Test func criticalDuringAnAnswerLetsItFinishThenUnloads() {
        let during = Guardrails.decide(calm { $0.memory = .critical; $0.memorySeconds = 8; $0.answering = true })
        #expect(during.unload == .afterAnswer)
        #expect(during.cancelBackground)
        let after = Guardrails.decide(calm { $0.memory = .critical; $0.memorySeconds = 30; $0.answering = false })
        #expect(after.unload == .now(.memoryCritical))
    }

    @Test func criticalWithNoModelLoadedStillStopsBackgroundWork() {
        let d = Guardrails.decide(calm { $0.memory = .critical; $0.memorySeconds = 10; $0.modelLoaded = false })
        #expect(d.cancelBackground)
        #expect(d.unload == .none)
    }

    @Test func aLastingWarningShowsTheAlertAndPausesBackgroundWork() {
        #expect(Guardrails.decide(calm { $0.memory = .warning; $0.memorySeconds = 30 }) == GuardDecision())
        let d = Guardrails.decide(calm { $0.memory = .warning; $0.memorySeconds = 45 })
        #expect(d.memoryAlert)
        #expect(d.pause == .memory)
        #expect(d.unload == .none)
        #expect(!d.cancelBackground)
    }

    @Test func aWarningGivesBackAnUnusedModelAtOnceWithoutAnAlert() {
        let d = Guardrails.decide(calm { $0.memory = .warning; $0.memorySeconds = 1; $0.idleSeconds = 60 })
        #expect(d.unload == .now(.memoryIdle))
        #expect(!d.memoryAlert)
        #expect(!d.cancelBackground)
        // Even a warning that lasts: an unused model goes, no alert.
        let lasting = Guardrails.decide(calm { $0.memory = .warning; $0.memorySeconds = 300; $0.idleSeconds = 120 })
        #expect(lasting.unload == .now(.memoryIdle))
        #expect(!lasting.memoryAlert)
        #expect(lasting.pause == .memory)
        // A critical spike not yet held 5 s: an unused model goes quietly too.
        #expect(Guardrails.decide(calm { $0.memory = .critical; $0.memorySeconds = 2; $0.idleSeconds = 90 }).unload == .now(.memoryIdle))
    }

    @Test func aWarningKeepsAModelThatIsInUse() {
        #expect(Guardrails.decide(calm { $0.memory = .warning; $0.memorySeconds = 1; $0.idleSeconds = 59 }).unload == .none)
        #expect(Guardrails.decide(calm { $0.memory = .warning; $0.idleSeconds = 600; $0.answering = true }).unload == .none)
        #expect(Guardrails.decide(calm { $0.memory = .warning; $0.idleSeconds = 600; $0.backgroundBusy = true }).unload == .none)
        #expect(Guardrails.decide(calm { $0.memory = .normal; $0.idleSeconds = 600 }).unload == .none)
        #expect(Guardrails.decide(calm { $0.memory = .warning; $0.idleSeconds = 600; $0.memoryGuard = false }).unload == .none)
        // In use under a lasting warning: the alert, as before.
        let d = Guardrails.decide(calm { $0.memory = .warning; $0.memorySeconds = 60; $0.idleSeconds = 20 })
        #expect(d.memoryAlert && d.unload == .none)
        // Not used since the warning began: no alert; it is given back quietly at 60 s idle.
        let unused = Guardrails.decide(calm { $0.memory = .warning; $0.memorySeconds = 45; $0.idleSeconds = 50 })
        #expect(!unused.memoryAlert && unused.unload == .none && unused.pause == .memory)
        // Nothing loaded: nothing to alert about.
        #expect(!Guardrails.decide(calm { $0.memory = .warning; $0.memorySeconds = 60; $0.modelLoaded = false }).memoryAlert)
    }

    @Test func pressureClears() {
        let d = Guardrails.decide(calm { $0.memory = .normal; $0.memorySeconds = 0 })
        #expect(d.pause == nil)
        #expect(!d.memoryAlert)
        #expect(d.unload == .none)
    }

    @Test func memoryRulesSitUnderTheSetting() {
        let d = Guardrails.decide(calm { $0.memory = .critical; $0.memorySeconds = 60; $0.memoryGuard = false; $0.heat = .serious })
        #expect(!d.cancelBackground)
        #expect(d.unload == .none)
        #expect(!d.memoryAlert)
        #expect(d.pause == .hot) // heat needs no setting
    }

    @Test func memoryLevelsFromMacOS() {
        #expect(MemoryLevel(sysctl: 1) == .normal)
        #expect(MemoryLevel(sysctl: 2) == .warning)
        #expect(MemoryLevel(sysctl: 4) == .critical)
    }
}

@Suite("Guardrails: heat")
struct GuardHeatTests {
    @Test func seriousPausesBackgroundWork() {
        let d = Guardrails.decide(calm { $0.heat = .serious })
        #expect(d.pause == .hot)
        #expect(!d.sayHot)
        #expect(d.unload == .none)
    }

    @Test func criticalAlsoSaysSo() {
        let d = Guardrails.decide(calm { $0.heat = .critical })
        #expect(d.pause == .hot)
        #expect(d.sayHot)
    }

    @Test func neverCutsOffAnAnswer() {
        let d = Guardrails.decide(calm { $0.heat = .critical; $0.answering = true })
        #expect(d.unload == .none)
        #expect(!d.cancelBackground)
    }

    @Test func coolsDownToFair() {
        #expect(Guardrails.decide(calm { $0.heat = .fair }) == GuardDecision())
        #expect(Guardrails.decide(calm { $0.heat = .nominal }) == GuardDecision())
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

    @Test func memoryComesFirstThenHeatThenBattery() {
        #expect(Guardrails.decide(calm { $0.memory = .warning; $0.memorySeconds = 60; $0.heat = .serious; $0.onBattery = true; $0.batteryPercent = 5 }).pause == .memory)
        #expect(Guardrails.decide(calm { $0.heat = .serious; $0.onBattery = true; $0.batteryPercent = 5; $0.lowPower = true }).pause == .hot)
        #expect(Guardrails.decide(calm { $0.onBattery = true; $0.batteryPercent = 5; $0.lowPower = true }).pause == .battery)
    }

    @Test func linesSayWhyInPlainWords() {
        for r in [PauseReason.memory, .hot, .battery, .lowPower] {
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
        #expect(!Guardrails.mayPreload(calm { $0.heat = .serious }))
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
        #expect(Guardrails.criticalSeconds == 5 && Guardrails.warningSeconds == 45 && Guardrails.memoryIdleSeconds == 60)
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
    @Test func aQuickModelKeepsThePlainLimits() {
        // The 9B loads in about 2.4 s here; unmeasured counts as quick too.
        for load in [0.0, 1.0, 2.4, 6.0] {
            #expect(Guardrails.memoryIdleLimit(loadSeconds: load) == 60)
            #expect(Guardrails.noWindowIdleLimit(loadSeconds: load) == 300)
        }
    }

    @Test func aSlowModelWaitsLongerBeforeItIsLetGo() {
        // About a minute to load (a file near 100 GB): 10 minutes under a memory warning, 30 with no window.
        #expect(Guardrails.memoryIdleLimit(loadSeconds: 60) == 600)
        #expect(Guardrails.noWindowIdleLimit(loadSeconds: 60) == 1800)
        let warned = calm { $0.memory = .warning; $0.memorySeconds = 20; $0.loadSeconds = 60; $0.idleSeconds = 599 }
        #expect(Guardrails.decide(warned).unload == .none)
        var later = warned; later.idleSeconds = 600
        #expect(Guardrails.decide(later).unload == .now(.memoryIdle))
        let hidden = calm { $0.windowVisible = false; $0.loadSeconds = 60; $0.idleSeconds = 1799 }
        #expect(Guardrails.decide(hidden).unload == .none)
        var hiddenLater = hidden; hiddenLater.idleSeconds = 1800
        #expect(Guardrails.decide(hiddenLater).unload == .now(.noWindow))
    }

    @Test func theLimitsAreCapped() {
        #expect(Guardrails.memoryIdleLimit(loadSeconds: 600) == 900)
        #expect(Guardrails.noWindowIdleLimit(loadSeconds: 600) == 3600)
    }

    @Test func aShorterIdleSettingStillWinsWithNoWindow() {
        let d = Guardrails.decide(calm { $0.windowVisible = false; $0.loadSeconds = 60; $0.idleLimitSeconds = 300; $0.idleSeconds = 300 })
        #expect(d.unload == .now(.noWindow))
    }

    @Test func memoryCriticalNeverWaitsForASlowModel() {
        let d = Guardrails.decide(calm { $0.memory = .critical; $0.memorySeconds = 5; $0.loadSeconds = 120; $0.idleSeconds = 1 })
        #expect(d.unload == .now(.memoryCritical))
    }
}
