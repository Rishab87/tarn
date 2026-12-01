import Foundation

// "Faster answers": multi-token prediction (MTP). Some model files carry extra heads that guess
// the next few words; llama-server checks the guesses in one pass and keeps the ones the model
// would have written anyway, so the text is the model's own. Whether that is faster depends on
// the chip and the model (on some Macs it is slower), so each Mac times it once before turning
// it on. See docs/MODELS.md, "Faster answers".

/// The catalog's per-model entry: this model's file carries MTP heads.
struct MTPSupport: Codable, Equatable {
    /// Words guessed ahead per step. Fixed when the engine starts (this llama.cpp build ignores a
    /// per-request value).
    let draftTokens: Int
    /// Memory the engine uses on top of the usual footprint with MTP on, per context step
    /// (keys are token counts, as strings for JSON). Measured with scripts/measure_model.py --mtp.
    let extraBytes: [String: Int64]

    /// The extra memory at this context: the measured step, or the next larger one measured (a
    /// smaller context never needs more). nil when nothing that large was measured.
    func extra(context: Int) -> Int64? {
        extraBytes.compactMap { k, v in Int(k).map { ($0, v) } }
            .filter { $0.0 >= context }
            .min { $0.0 < $1.0 }?.1
    }
}

extension ModelFit {
    /// Whether MTP may be switched on for this pick without costing anything else: the model must
    /// already sit inside the budget, and the extra memory must fit at the same context step.
    /// MTP never makes the context smaller: when it would not fit, it stays off (context wins).
    static func speedUpFits(_ p: ModelPick, profile: HardwareProfile) -> Bool {
        guard let mtp = p.model.mtp, let extra = mtp.extra(context: p.contextTokens) else { return false }
        guard placement(p.model, context: p.contextTokens, profile: profile) != nil else { return false }
        return placement(p.model, context: p.contextTokens, profile: profile, extraBytes: extra) != nil
    }
}

/// One Mac's timing of one model file with MTP off and on.
struct SpeedCheckResult: Codable, Equatable {
    var modelId: String
    /// The model file and the engine build that were timed. Either changing means time again.
    var fileSHA256: String
    var engineBuild: String
    var offTokensPerSec: [Double] = []
    var onTokensPerSec: [Double] = []
    /// nil until a clean timing decided; then whether MTP is on for this model on this Mac.
    var faster: Bool?
    /// Timings that ended without a clear answer (a busy Mac); after `SpeedCheck.maxAttempts` MTP stays off.
    var attempts = 0
    var lastAttempt: Date?
}

enum SpeedCheck {
    /// MTP goes on only when it made the ordinary answer at least this much faster.
    static let minGain = 1.08
    /// Timed answers per setting, alternated off, on, off, on…
    static let runsEach = 2
    /// Two timings of the same setting further apart than this share of their middle value mean
    /// something else was using the Mac; the result is thrown away and timed again later.
    static let maxSpread = 0.15
    static let maxAttempts = 3
    /// Between attempts that ended unclear.
    static let retryAfter: TimeInterval = 30 * 60
    /// The model unused for this long, and nobody at the keyboard or mouse for `userIdleSeconds`.
    static let appIdleSeconds = 120.0
    static let userIdleSeconds = 60.0

    /// The fixed ordinary-answer prompt that is timed.
    static let prompt = "Explain how a refrigerator keeps food cold, in three short paragraphs."
    static let maxTokens = 220

    enum Verdict: Equatable { case on, off, unclear }

    static func median(_ xs: [Double]) -> Double? {
        guard !xs.isEmpty else { return nil }
        let s = xs.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    static func spread(_ xs: [Double]) -> Double {
        guard let m = median(xs), m > 0, let lo = xs.min(), let hi = xs.max() else { return .infinity }
        return (hi - lo) / m
    }

    /// The pure rule. Too few timings, or timings of one setting that disagree, give `.unclear`.
    static func decide(off: [Double], on: [Double]) -> Verdict {
        guard off.count >= runsEach, on.count >= runsEach,
              off.allSatisfy({ $0 > 0 && $0.isFinite }), on.allSatisfy({ $0 > 0 && $0.isFinite }) else { return .unclear }
        guard spread(off) <= maxSpread, spread(on) <= maxSpread, let a = median(off), let b = median(on) else { return .unclear }
        return b >= minGain * a ? .on : .off
    }

    /// Times the prompt with MTP off and on, alternating, `runsEach` times each. `measure(true)`
    /// loads the engine with MTP on (if it isn't already), answers the prompt and returns tokens a
    /// second. Throws as soon as `measure` does (the person came back, the guardrails stepped in).
    static func run(measure: (Bool) async throws -> Double) async throws -> (off: [Double], on: [Double]) {
        var off: [Double] = [], on: [Double] = []
        for _ in 0..<runsEach {
            off.append(try await measure(false))
            on.append(try await measure(true))
        }
        return (off, on)
    }

    /// Folds one timing into the stored result for this file and engine.
    static func record(_ prior: SpeedCheckResult?, modelId: String, fileSHA256: String, engineBuild: String,
                       off: [Double], on: [Double], at now: Date) -> SpeedCheckResult {
        var r = prior.flatMap { $0.fileSHA256 == fileSHA256 && $0.engineBuild == engineBuild ? $0 : nil }
            ?? SpeedCheckResult(modelId: modelId, fileSHA256: fileSHA256, engineBuild: engineBuild)
        r.offTokensPerSec = off
        r.onTokensPerSec = on
        r.lastAttempt = now
        switch decide(off: off, on: on) {
        case .on: r.faster = true
        case .off: r.faster = false
        case .unclear:
            r.attempts += 1
            if r.attempts >= maxAttempts { r.faster = false }
        }
        return r
    }

    /// Whether this file on this engine still has to be timed.
    static func needsTiming(_ r: SpeedCheckResult?, fileSHA256: String, engineBuild: String, now: Date) -> Bool {
        guard let r, r.fileSHA256 == fileSHA256, r.engineBuild == engineBuild else { return true }
        if r.faster != nil { return false }
        if let last = r.lastAttempt, now.timeIntervalSince(last) < retryAfter { return false }
        return true
    }

    /// When a timing would not be felt: nobody waiting for an answer, no other background work, the
    /// guardrails allow background work, memory normal, the Mac cool, not in Low Power Mode, the
    /// model unused for a while and nobody at the keyboard or mouse.
    /// `cool` is one reading taken when a timing is about to start (not a watch on the Mac's heat):
    /// a Mac that is already very hot gives a timing that is a third too slow.
    static func quiet(_ s: GuardSignals, pause: PauseReason?, userIdleSeconds idle: Double, downloading: Bool, cool: Bool = true) -> Bool {
        !s.answering && !s.backgroundBusy && pause == nil && s.memory == .normal && cool && !s.lowPower
            && !downloading && s.idleSeconds >= appIdleSeconds && idle >= userIdleSeconds
    }

    /// Whether the engine starts with MTP for this model: the file has the heads, this Mac timed it
    /// faster for this file and engine, and the extra memory fits at the chosen context step.
    static func useMTP(model: CatalogModel, installed: InstalledModel, result: SpeedCheckResult?, engineBuild: String?, fits: Bool) -> Bool {
        guard model.mtp != nil, FasterBuild.hasHeads(installed, model: model), fits,
              let r = result, r.faster == true, r.fileSHA256 == installed.sha256, r.engineBuild == engineBuild else { return false }
        return true
    }
}

/// Persisted per model in <data>/speed-checks.json. Only this Mac's own timings.
enum SpeedCheckStore {
    static var url: URL { Paths.data.appendingPathComponent("speed-checks.json") }
    static func load(from url: URL = url) -> [String: SpeedCheckResult] {
        JSONFile.read([String: SpeedCheckResult].self, from: url) ?? [:]
    }
    static func save(_ results: [String: SpeedCheckResult], to url: URL = url) {
        try? JSONFile.write(results, to: url)
    }
}

/// People who installed a model before its catalog entry pointed at the build with MTP heads.
enum FasterBuild {
    /// Whether the installed file carries MTP heads. Recorded at install; a file installed before
    /// that existed has them only if it is byte for byte the catalog's file.
    static func hasHeads(_ m: InstalledModel, model: CatalogModel) -> Bool {
        guard model.mtp != nil else { return false }
        return m.mtpHeads ?? (m.sha256 == model.file.sha256)
    }

    /// The installed file is the older build without heads, and the catalog now has one with them.
    static func isOlderBuild(_ m: InstalledModel, model: CatalogModel) -> Bool {
        model.mtp != nil && model.file.parts == nil && m.partFileNames == nil && !hasHeads(m, model: model)
    }

    /// The banner offers the faster build once: until the person says yes or "Not now". It is not
    /// offered when the extra memory would not fit on this Mac, since it would then never be used.
    static func shouldOffer(_ m: InstalledModel, model: CatalogModel, declined: [String], fits: Bool) -> Bool {
        isOlderBuild(m, model: model) && fits && !declined.contains(model.id)
    }
}

/// Puts a downloaded, already verified model file in place of the old one.
enum ModelSwap {
    /// Renames `newName` over `finalName` in `folder` (one atomic step: the old file is gone only
    /// once the new one has its name), then deletes the old file if it had another name. Throws,
    /// leaving the old file untouched, when the new file is missing.
    static func replace(in folder: URL, newName: String, finalName: String, oldName: String?) throws {
        let new = folder.appendingPathComponent(newName)
        let final = folder.appendingPathComponent(finalName)
        guard FileManager.default.fileExists(atPath: new.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: new.path])
        }
        if rename(new.path, final.path) != 0 {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: final.path])
        }
        if let oldName, oldName != finalName, oldName != newName {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(oldName))
        }
    }
}
