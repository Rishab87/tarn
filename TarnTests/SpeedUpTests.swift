import CryptoKit
import Foundation
import Testing
@testable import Tarn

private let GiB: Int64 = 1 << 30

/// A catalog entry as JSON, with or without the faster-answers entry.
private func entryJSON(mtp: String?) -> Data {
    let extra = mtp.map { #", "mtp": \#($0)"# } ?? ""
    return Data("""
    {"id": "m", "name": "M", "params": "9B", "totalParamsB": 9, "activeParamsB": 9, "quality": 60,
     "file": {"repo": "a/b", "path": "m.gguf", "revision": "r", "size": 5868826976, "sha256": "\(String(repeating: "e", count: 64))"},
     "kvBytesPerToken": 17408, "overheadBytes": 272870932, "maxContext": 262144, "thinking": "optional",
     "license": "Apache 2.0", "licenseUrl": "https://example.com",
     "sampling": {"temperature": 0.7, "top_p": 0.8, "top_k": 20, "min_p": 0},
     "thinkingSampling": null, "reasoningEffort": null, "vision": null\(extra)}
    """.utf8)
}

@Suite("Faster answers: catalog and engine")
struct SpeedUpCatalogTests {
    @Test func decodesWithAndWithoutTheEntry() throws {
        let plain = try JSONDecoder().decode(CatalogModel.self, from: entryJSON(mtp: nil))
        #expect(plain.mtp == nil)
        let mtp = try JSONDecoder().decode(CatalogModel.self, from: entryJSON(mtp: #"{"draftTokens": 3, "extraBytes": {"8192": 100, "32768": 300}}"#))
        #expect(mtp.mtp?.draftTokens == 3)
        #expect(mtp.mtp?.extra(context: 8192) == 100)
        // A step that wasn't measured uses the next larger one; nothing larger means unknown.
        #expect(mtp.mtp?.extra(context: 4096) == 100)
        #expect(mtp.mtp?.extra(context: 16384) == 300)
        #expect(mtp.mtp?.extra(context: 65536) == nil)
    }

    @Test func onlyThe4BAnd9BCarryHeads() {
        #expect(Catalog.model("qwen3.5-9b")?.mtp?.draftTokens == 3)
        #expect(Catalog.model("qwen3.5-4b")?.mtp?.draftTokens == 3)
        #expect(Catalog.model("qwen3.5-9b")?.file.repo == "unsloth/Qwen3.5-9B-MTP-GGUF")
        #expect(Catalog.model("qwen3.5-4b")?.file.repo == "unsloth/Qwen3.5-4B-MTP-GGUF")
        for id in ["qwen3.5-2b", "qwen3.6-35b-a3b", "qwen3.6-35b-a3b-compact", "qwen3.8-27b", "qwen3.8-flash-next", "glm-5.3-flash"] {
            #expect(Catalog.model(id) != nil && Catalog.model(id)?.mtp == nil, "\(id)")
        }
        // Every context step is measured for both, and the image add-on is the one people already have.
        for id in ["qwen3.5-4b", "qwen3.5-9b"] {
            let m = Catalog.model(id)!
            #expect(ModelFit.contextSteps.allSatisfy { m.mtp?.extra(context: $0) != nil })
            #expect(m.vision?.repo == "unsloth/Qwen3.5-\(m.params)-GGUF")
        }
        // The ids stay the same, so installed models keep their records.
        #expect(Catalog.model("qwen3.5-9b")?.downloadItems.map(\.fileName) == ["qwen3.5-9b.gguf"])
    }

    @Test func engineArgumentsOnAndOff() {
        var cfg = Engine.Config(modelId: "m", modelPath: URL(fileURLWithPath: "/tmp/m.gguf"), contextTokens: 32768, idleSeconds: 0)
        let off = Engine.arguments(cfg, port: 1, apiKey: "k")
        #expect(!off.contains("--spec-type"))
        #expect(!off.contains("--spec-draft-n-max"))
        cfg.draftTokens = 3
        let on = Engine.arguments(cfg, port: 1, apiKey: "k")
        #expect(on[(on.firstIndex(of: "--spec-type") ?? 0) + 1] == "draft-mtp")
        #expect(on[(on.firstIndex(of: "--spec-draft-n-max") ?? 0) + 1] == "3")
        // Everything else is unchanged.
        #expect(Array(on.dropLast(4)) == off)
        cfg.draftTokens = 0
        #expect(!Engine.arguments(cfg, port: 1, apiKey: "k").contains("--spec-type"))
        // A different setting is a different engine (it is fixed when the engine starts).
        var other = cfg
        other.draftTokens = 3
        #expect(cfg != other)
    }
}

@Suite("Faster answers: memory")
struct SpeedUpFitTests {
    func mac(_ ram: Int64, ws: Double = 0.74, bw: Double = 153) -> HardwareProfile {
        .appleSilicon(ramBytes: ram * GiB, gpuWorkingSetBytes: Int64(Double(ram * GiB) * ws), bandwidthGBs: bw)
    }

    @Test func sixteenGigFitsBoth() {
        let profile = mac(16)
        let p = ModelFit.picks(profile: profile)
        #expect(p.recommended?.model.id == "qwen3.5-9b" && p.recommended?.contextTokens == 32768)
        #expect(ModelFit.speedUpFits(p.recommended!, profile: profile))
        #expect(ModelFit.speedUpFits(p.lighter!, profile: profile))
    }

    @Test func contextWinsOnAnEightGigMac() {
        // The 4B fits at 16K on an 8 GB Mac; with the extra memory it would need the 8K step.
        let profile = mac(8, ws: 0.67, bw: 68)
        let p = ModelFit.picks(profile: profile)
        let rec = p.recommended!
        #expect(rec.model.id == "qwen3.5-4b" && rec.contextTokens == 16384)
        #expect(!ModelFit.speedUpFits(rec, profile: profile))
        // And the pick keeps its 16K: faster answers never make the context smaller.
        #expect(ModelFit.fit(rec.model, profile: profile)?.contextTokens == 16384)
    }

    @Test func justUnderTheBudgetStaysOff() {
        let nine = Catalog.model("qwen3.5-9b")!
        let need = ModelFit.footprint(nine, context: 32768)
        let extra = nine.mtp!.extra(context: 32768)!
        let pick = ModelPick(model: nine, contextTokens: 32768, footprintBytes: need, estTokensPerSec: nil)
        func profile(_ budget: Int64) -> HardwareProfile {
            HardwareProfile(pools: [.init(kind: .unified, budgetBytes: budget, bytesPerSec: 95e9)], ramBytes: 16 * GiB)
        }
        #expect(ModelFit.speedUpFits(pick, profile: profile(need + extra)))
        #expect(!ModelFit.speedUpFits(pick, profile: profile(need + extra - 1)))
        // The pick itself is still at 32K there: the context step doesn't move for MTP.
        #expect(ModelFit.fit(nine, profile: profile(need + extra - 1))?.contextTokens == 32768)
        // A model already over the budget (fitted to the GPU) never gets it.
        #expect(!ModelFit.speedUpFits(pick, profile: profile(need - 1)))
        // A model without heads never gets it.
        let two = Catalog.model("qwen3.5-2b")!
        #expect(!ModelFit.speedUpFits(ModelPick(model: two, contextTokens: 32768, footprintBytes: 0, estTokensPerSec: nil), profile: profile(64 * GiB)))
    }

    @Test func extraMemoryGrowsWithContext() {
        for id in ["qwen3.5-4b", "qwen3.5-9b"] {
            let mtp = Catalog.model(id)!.mtp!
            let steps = ModelFit.contextSteps.sorted().map { mtp.extra(context: $0)! }
            #expect(steps == steps.sorted() && steps[0] > 300_000_000 && steps.last! < 1_000_000_000, "\(id)")
        }
    }
}

@Suite("Faster answers: this Mac's timing")
struct SpeedCheckTests {
    @Test func thresholds() {
        #expect(SpeedCheck.decide(off: [20, 20], on: [21.6, 21.6]) == .on)     // exactly 8% faster
        #expect(SpeedCheck.decide(off: [20, 20], on: [21.5, 21.5]) == .off)    // 7.5%: not enough
        #expect(SpeedCheck.decide(off: [21.6, 21.6], on: [26.2, 26.2]) == .on) // the 9B here
        #expect(SpeedCheck.decide(off: [81.3, 80], on: [63.8, 64]) == .off)    // the 2B here: slower
        // Too few runs, or runs of one setting that disagree (a busy Mac), decide nothing.
        #expect(SpeedCheck.decide(off: [20], on: [30]) == .unclear)
        #expect(SpeedCheck.decide(off: [], on: []) == .unclear)
        #expect(SpeedCheck.decide(off: [20, 14], on: [30, 30]) == .unclear)
        #expect(SpeedCheck.decide(off: [20, 20], on: [30, 20]) == .unclear)
        #expect(SpeedCheck.decide(off: [20, 0], on: [30, 30]) == .unclear)
        #expect(SpeedCheck.decide(off: [20, .nan], on: [30, 30]) == .unclear)
    }

    /// A pretend Mac: `measure` returns these speeds and records the order it was asked in.
    final class FakeMac {
        var order: [Bool] = []
        let off: Double, on: Double
        init(off: Double, on: Double) { self.off = off; self.on = on }
        func measure(_ mtp: Bool) async throws -> Double { order.append(mtp); return mtp ? on : off }
    }

    @Test func alternatesOffAndOnTwiceEach() async throws {
        let mac = FakeMac(off: 20, on: 30)
        let (off, on) = try await SpeedCheck.run(measure: mac.measure)
        #expect(mac.order == [false, true, false, true])
        #expect(off == [20, 20] && on == [30, 30])
    }

    @Test func aMacWhereItIsSlowerEndsUpOff() async throws {
        let mac = FakeMac(off: 21.6, on: 17) // like the M1 Max reports
        let (off, on) = try await SpeedCheck.run(measure: mac.measure)
        let r = SpeedCheck.record(nil, modelId: "qwen3.5-9b", fileSHA256: "a", engineBuild: "b", off: off, on: on, at: Date())
        #expect(r.faster == false)
        #expect(!SpeedCheck.needsTiming(r, fileSHA256: "a", engineBuild: "b", now: Date()))
        #expect(!useMTP(r))
    }

    @Test func aMacWhereItIsFasterEndsUpOn() async throws {
        let mac = FakeMac(off: 38.6, on: 44.4) // the 4B here
        let (off, on) = try await SpeedCheck.run(measure: mac.measure)
        let r = SpeedCheck.record(nil, modelId: "qwen3.5-9b", fileSHA256: "a", engineBuild: "b", off: off, on: on, at: Date())
        #expect(r.faster == true)
        #expect(useMTP(r))
    }

    @Test func stopsWhenThePersonComesBack() async {
        struct Back: Error {}
        final class Counter { var calls = 0 }
        let c = Counter()
        await #expect(throws: Back.self) {
            _ = try await SpeedCheck.run { _ in
                c.calls += 1
                if c.calls == 3 { throw Back() }
                return 20
            }
        }
        #expect(c.calls == 3)
    }

    @Test func aBusyMacTriesThreeTimesThenStaysOff() {
        var r: SpeedCheckResult?
        let t0 = Date()
        for i in 0..<3 {
            #expect(SpeedCheck.needsTiming(r, fileSHA256: "a", engineBuild: "b", now: t0.addingTimeInterval(Double(i) * 3600)))
            r = SpeedCheck.record(r, modelId: "m", fileSHA256: "a", engineBuild: "b", off: [20, 13], on: [30, 31], at: t0.addingTimeInterval(Double(i) * 3600))
            if i < 2 {
                #expect(r?.faster == nil)
                // Not again straight away.
                #expect(!SpeedCheck.needsTiming(r, fileSHA256: "a", engineBuild: "b", now: t0.addingTimeInterval(Double(i) * 3600 + 60)))
            }
        }
        #expect(r?.faster == false && r?.attempts == 3)
        #expect(!SpeedCheck.needsTiming(r, fileSHA256: "a", engineBuild: "b", now: t0.addingTimeInterval(86400)))
    }

    @Test func timedAgainOnlyWhenTheFileOrEngineChanges() {
        let r = SpeedCheck.record(nil, modelId: "m", fileSHA256: "a", engineBuild: "b11960", off: [20, 20], on: [30, 30], at: Date())
        #expect(!SpeedCheck.needsTiming(r, fileSHA256: "a", engineBuild: "b11960", now: Date().addingTimeInterval(1e7)))
        #expect(SpeedCheck.needsTiming(r, fileSHA256: "other", engineBuild: "b11960", now: Date()))
        #expect(SpeedCheck.needsTiming(r, fileSHA256: "a", engineBuild: "b12000", now: Date()))
        #expect(SpeedCheck.needsTiming(nil, fileSHA256: "a", engineBuild: "b", now: Date()))
        // A new file starts a fresh result rather than inheriting the old attempts.
        let again = SpeedCheck.record(r, modelId: "m", fileSHA256: "other", engineBuild: "b11960", off: [20, 20], on: [19, 19], at: Date())
        #expect(again.fileSHA256 == "other" && again.faster == false && again.attempts == 0)
    }

    @Test func offUntilAResultExists() {
        let model = Catalog.model("qwen3.5-9b")!
        let m = InstalledModel(id: model.id, fileName: "qwen3.5-9b.gguf", sha256: model.file.sha256, size: model.file.size, installedAt: Date(), mtpHeads: true)
        #expect(!SpeedCheck.useMTP(model: model, installed: m, result: nil, engineBuild: "b", fits: true))
        let faster = SpeedCheck.record(nil, modelId: model.id, fileSHA256: model.file.sha256, engineBuild: "b", off: [20, 20], on: [30, 30], at: Date())
        #expect(SpeedCheck.useMTP(model: model, installed: m, result: faster, engineBuild: "b", fits: true))
        // Not when it doesn't fit, the engine changed, or the result is for another file.
        #expect(!SpeedCheck.useMTP(model: model, installed: m, result: faster, engineBuild: "b", fits: false))
        #expect(!SpeedCheck.useMTP(model: model, installed: m, result: faster, engineBuild: "c", fits: true))
        #expect(!SpeedCheck.useMTP(model: model, installed: m, result: faster, engineBuild: nil, fits: true))
        var old = m
        old.sha256 = "03b74727a860a56338e042c4420bb3f04b2fec5734175f4cb9fa853daf52b7e8"
        old.mtpHeads = nil
        #expect(!SpeedCheck.useMTP(model: model, installed: old, result: faster, engineBuild: "b", fits: true))
    }

    @Test func onlyWhenItWontBeFelt() {
        var s = GuardSignals()
        s.idleSeconds = 600
        #expect(SpeedCheck.quiet(s, pause: nil, userIdleSeconds: 120, downloading: false))
        #expect(!SpeedCheck.quiet(s, pause: nil, userIdleSeconds: 5, downloading: false))       // someone at the keyboard
        #expect(!SpeedCheck.quiet(s, pause: .battery, userIdleSeconds: 120, downloading: false)) // guardrails hold back
        #expect(!SpeedCheck.quiet(s, pause: nil, userIdleSeconds: 120, downloading: true))
        var busy = s; busy.answering = true
        #expect(!SpeedCheck.quiet(busy, pause: nil, userIdleSeconds: 120, downloading: false))
        busy = s; busy.backgroundBusy = true
        #expect(!SpeedCheck.quiet(busy, pause: nil, userIdleSeconds: 120, downloading: false))
        busy = s; busy.idleSeconds = 30
        #expect(!SpeedCheck.quiet(busy, pause: nil, userIdleSeconds: 120, downloading: false))
        busy = s; busy.heat = .fair
        #expect(!SpeedCheck.quiet(busy, pause: nil, userIdleSeconds: 120, downloading: false))
        busy = s; busy.memory = .warning
        #expect(!SpeedCheck.quiet(busy, pause: nil, userIdleSeconds: 120, downloading: false))
        busy = s; busy.lowPower = true
        #expect(!SpeedCheck.quiet(busy, pause: nil, userIdleSeconds: 120, downloading: false))
    }

    @Test func resultsSurviveARestart() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("speed-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let r = SpeedCheck.record(nil, modelId: "m", fileSHA256: "a", engineBuild: "b", off: [20, 20], on: [30, 30], at: Date())
        SpeedCheckStore.save(["m": r], to: url)
        #expect(SpeedCheckStore.load(from: url)["m"]?.faster == true)
    }

    private func useMTP(_ r: SpeedCheckResult) -> Bool {
        let model = Catalog.model("qwen3.5-9b")!
        let m = InstalledModel(id: model.id, fileName: "qwen3.5-9b.gguf", sha256: "a", size: 1, installedAt: Date(), mtpHeads: true)
        return SpeedCheck.useMTP(model: model, installed: m, result: r, engineBuild: "b", fits: true)
    }
}

@Suite("Faster answers: the faster build for people with the old file")
struct FasterBuildTests {
    let nine = Catalog.model("qwen3.5-9b")!
    let oldSHA = "03b74727a860a56338e042c4420bb3f04b2fec5734175f4cb9fa853daf52b7e8"

    /// A models.json record written by Tarn 0.2.1, before the faster build existed.
    func oldRecord() throws -> InstalledModel {
        let json = #"{"fileName": "qwen3.5-9b.gguf", "id": "qwen3.5-9b", "installedAt": "2026-11-03T15:04:58Z", "sha256": "\#(oldSHA)", "size": 5680522464, "visionFileName": "qwen3.5-9b.mmproj.gguf"}"#
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try d.decode(InstalledModel.self, from: Data(json.utf8))
    }

    @Test func offeredOnceToTheOldFile() throws {
        let old = try oldRecord()
        #expect(old.mtpHeads == nil)
        #expect(FasterBuild.isOlderBuild(old, model: nine))
        #expect(FasterBuild.shouldOffer(old, model: nine, declined: [], fits: true))
        // "Not now": never offered again.
        #expect(!FasterBuild.shouldOffer(old, model: nine, declined: ["qwen3.5-9b"], fits: true))
        // Not offered when the extra memory wouldn't fit on this Mac (it would never be used).
        #expect(!FasterBuild.shouldOffer(old, model: nine, declined: [], fits: false))
    }

    @Test func notOfferedToTheNewFileOrModelsWithoutHeads() throws {
        var new = try oldRecord()
        new.sha256 = nine.file.sha256
        #expect(FasterBuild.hasHeads(new, model: nine))
        #expect(!FasterBuild.shouldOffer(new, model: nine, declined: [], fits: true))
        var updated = try oldRecord()
        updated.sha256 = String(repeating: "f", count: 64) // an improved copy from the MTP repo
        updated.mtpHeads = true
        #expect(!FasterBuild.isOlderBuild(updated, model: nine))
        let two = Catalog.model("qwen3.5-2b")!
        let twoRecord = InstalledModel(id: two.id, fileName: "qwen3.5-2b.gguf", sha256: two.file.sha256, size: two.file.size, installedAt: Date())
        #expect(!FasterBuild.isOlderBuild(twoRecord, model: two))
        #expect(!FasterBuild.hasHeads(twoRecord, model: two))
    }

    @Test func notNowIsRemembered() throws {
        var s = AppSettings()
        s.fasterBuildDeclined = ["qwen3.5-9b"]
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.fasterBuildDeclined == ["qwen3.5-9b"])
        // Settings files from before have none.
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).fasterBuildDeclined.isEmpty)
    }

    @Test func notEnoughSpaceForBoth() {
        // The old 5.68 GB file stays during the download, and free space is measured with it there.
        let size = nine.file.size
        let needed = DownloadSpace.shortfall(size: size, have: 0, free: 6_000_000_000)
        #expect(needed == size + DownloadSpace.margin)
        let text = DownloadSpace.message(needed: needed!, free: 6_000_000_000, smaller: nil)
        #expect(text == "This download needs 6.4 GB of free space and this Mac has 6.0 GB. Free up some space and try again.")
        #expect(DownloadSpace.shortfall(size: size, have: 0, free: size + DownloadSpace.margin) == nil)
        // A paused download counts what it already has.
        #expect(DownloadSpace.shortfall(size: size, have: 5_000_000_000, free: 2_000_000_000) == nil)
    }
}

@Suite("Faster answers: replacing the file")
struct ModelSwapTests {
    func folder() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func read(_ u: URL) -> String? { (try? Data(contentsOf: u)).flatMap { String(data: $0, encoding: .utf8) } }

    @Test func newFileTakesTheOldOnesName() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("old".utf8).write(to: dir.appendingPathComponent("m.gguf"))
        try Data("new".utf8).write(to: dir.appendingPathComponent("m.update.gguf"))
        try ModelSwap.replace(in: dir, newName: "m.update.gguf", finalName: "m.gguf", oldName: "m.gguf")
        #expect(read(dir.appendingPathComponent("m.gguf")) == "new")
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("m.update.gguf").path))
    }

    @Test func missingNewFileKeepsTheOldOne() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("old".utf8).write(to: dir.appendingPathComponent("m.gguf"))
        #expect(throws: (any Error).self) { try ModelSwap.replace(in: dir, newName: "m.update.gguf", finalName: "m.gguf", oldName: "m.gguf") }
        #expect(read(dir.appendingPathComponent("m.gguf")) == "old")
    }

    @Test func anOldFileWithAnotherNameGoesAfterTheSwap() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("old".utf8).write(to: dir.appendingPathComponent("legacy.gguf"))
        try Data("new".utf8).write(to: dir.appendingPathComponent("m.update.gguf"))
        try ModelSwap.replace(in: dir, newName: "m.update.gguf", finalName: "m.gguf", oldName: "legacy.gguf")
        #expect(read(dir.appendingPathComponent("m.gguf")) == "new")
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("legacy.gguf").path))
    }

    /// The real downloader, fed from a local file: a damaged download never touches the old file,
    /// and a good one replaces it only after its hash matched.
    @Test func oldFileDeletedOnlyAfterTheNewOneIsVerified() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("source.gguf")
        let payload = Data((0..<300_000).map { UInt8($0 % 251) })
        try payload.write(to: source)
        let good = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let old = dir.appendingPathComponent("m.gguf")
        try Data("old".utf8).write(to: old)
        let dest = dir.appendingPathComponent("m.update.gguf")

        let bad = Downloader(url: source, dest: dest, expectedSize: Int64(payload.count), expectedSHA256: String(repeating: "0", count: 64),
                             onProgress: { _ in }, onVerifying: {})
        await #expect(throws: DownloadError.self) { try await bad.run(maxRetries: 0) }
        #expect(read(old) == "old")
        #expect(!FileManager.default.fileExists(atPath: dest.path))
        #expect(throws: (any Error).self) { try ModelSwap.replace(in: dir, newName: "m.update.gguf", finalName: "m.gguf", oldName: "m.gguf") }
        #expect(read(old) == "old")

        let ok = Downloader(url: source, dest: dest, expectedSize: Int64(payload.count), expectedSHA256: good, onProgress: { _ in }, onVerifying: {})
        try await ok.run(maxRetries: 0)
        #expect(read(old) == "old") // still there until the swap
        try ModelSwap.replace(in: dir, newName: "m.update.gguf", finalName: "m.gguf", oldName: "m.gguf")
        #expect(try Data(contentsOf: old) == payload)
    }
}
