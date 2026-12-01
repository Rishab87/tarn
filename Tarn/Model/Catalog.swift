import Foundation

/// The models Tarn knows about ship inside the app (Resources/catalog.json). New models arrive
/// with app updates, never by themselves. See docs/MODELS.md for how they were chosen.
enum Catalog {
    static let all: [CatalogModel] = {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              var models = try? JSONDecoder().decode([CatalogModel].self, from: data) else { return [] }
        #if DEBUG
        // -TarnCatalogMTP qwen3.5-2b: treat that model's file as one with faster-answer heads (using
        // the 4B's memory figures), so this Mac's timing can be run on a model the catalog leaves off.
        if let id = UserDefaults.standard.string(forKey: "TarnCatalogMTP"), let donor = models.first(where: { $0.mtp != nil })?.mtp,
           let i = models.firstIndex(where: { $0.id == id && $0.mtp == nil }) {
            models[i].mtp = donor
        }
        #endif
        return models
    }()

    static func model(_ id: String?) -> CatalogModel? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }
}

/// What the picker needs to know about a computer. Nothing in it is specific to Macs.
///
/// A computer is a list of memory pools, fastest first. An Apple Silicon Mac has one (unified
/// memory). A PC with a graphics card has two: the card's memory, then system RAM, which
/// llama.cpp fills with the layers that don't fit on the card. A PC without one has just RAM.
/// Each pool says how many bytes a model may occupy there and how fast it reads weights.
/// Whatever detects the hardware (HardwareInfo on a Mac) builds one of these; `ModelFit` reads
/// nothing else. See docs/MODELS.md, "Other systems".
struct HardwareProfile: Equatable {
    struct Pool: Equatable {
        enum Kind: String, Codable { case unified, gpu, system }
        var kind: Kind
        /// Bytes a model may occupy here, already net of what the system and other apps need.
        var budgetBytes: Int64
        /// Bytes of weights this pool reads per second while generating; nil when unknown.
        /// A Mac gets it from the chip table; other systems measure it (ModelFit.bytesPerSec).
        var bytesPerSec: Double?
    }

    var pools: [Pool]
    /// Installed memory, for warnings such as "this Mac has 16 GB".
    var ramBytes: Int64

    var budgetBytes: Int64 { pools.reduce(0) { $0 + $1.budgetBytes } }
}

enum ModelFit {
    static let GiB: Double = 1_073_741_824

    /// Context sizes tried, largest first. Agentic tasks need room for tool results.
    static let contextSteps = [32768, 16384, 8192]

    /// Below this generation speed answers feel sluggish, so a model won't be recommended.
    static let minTokensPerSec = 12.0

    /// Share of theoretical memory bandwidth llama.cpp reaches while generating on Apple
    /// Silicon. Measured on an M5 (153 GB/s): 2B ≈0.58, 4B 0.63, 9B 0.78. 0.62 sits at the low end
    /// so estimates for 4B-and-up models err on the slow side; see docs/MODELS.md.
    static let bandwidthEfficiency = 0.62

    /// Cap on llama-server's in-RAM cache of earlier prompts (it defaults to 8 GiB).
    static let promptCacheMiB = 256

    /// How much memory the AI may use on this Mac.
    ///
    /// The rest is kept free for macOS, a browser with a dozen tabs and everyday apps, so the
    /// Mac doesn't slow down while Tarn is loaded: half of RAM, at least 4.5 GiB and at most
    /// 12 GiB. The result also stays under what macOS lets the GPU keep resident.
    static func budget(ramBytes: Int64, gpuWorkingSetBytes: Int64?) -> Int64 {
        let ram = Double(ramBytes)
        let reserve = min(max(0.5 * ram, 4.5 * GiB), 12 * GiB)
        let gpu = Double(gpuWorkingSetBytes ?? Int64(ram * (ram > 36 * GiB ? 0.75 : 2.0 / 3.0))) - 0.5 * GiB
        return Int64(max(0, min(ram - reserve, gpu)))
    }

    static func footprint(_ m: CatalogModel, context: Int) -> Int64 {
        m.file.size + m.kvBytesPerToken * Int64(context) + m.overheadBytes + Int64(promptCacheMiB) * 1_048_576
    }

    /// Generation is memory-bound: every token reads the active weights once.
    static func bytesPerToken(_ m: CatalogModel) -> Double {
        Double(m.file.size) * (m.activeParamsB / m.totalParamsB)
    }

    /// Turns one timed run into a pool's speed: a computer that writes `measuredTokensPerSec` with
    /// `m` loaded reads this many bytes of weights a second. This is how a system without a chip
    /// table (a PC with any graphics card) fills in `HardwareProfile.Pool.bytesPerSec`: time a
    /// small model once, and every other model's speed follows from its size.
    static func bytesPerSec(measuredTokensPerSec: Double, model m: CatalogModel) -> Double {
        measuredTokensPerSec * bytesPerToken(m)
    }

    /// Where a model's weights land: the share in each pool, fastest pool first, or nil if the
    /// model doesn't fit. The KV cache and buffers must sit in the first pool, where the work
    /// happens; weights fill what is left of it and spill into the next pools.
    /// `extraBytes` is memory beyond the usual footprint that must also sit in the first pool
    /// (the faster-answers heads' buffers; see SpeedUp.swift).
    static func placement(_ m: CatalogModel, context: Int, profile: HardwareProfile, extraBytes: Int64 = 0) -> [Double]? {
        let extras = footprint(m, context: context) - m.file.size + extraBytes
        guard let first = profile.pools.first, extras <= first.budgetBytes else { return nil }
        var left = m.file.size
        var shares: [Double] = []
        for (i, pool) in profile.pools.enumerated() {
            let room = max(0, pool.budgetBytes - (i == 0 ? extras : 0))
            let take = min(left, room)
            shares.append(Double(take) / Double(m.file.size))
            left -= take
        }
        return left == 0 ? shares : nil
    }

    /// Speed with the weights split as `shares`: the time for one token is the sum of the time
    /// each pool needs to read its share. nil when a pool in use has no known speed.
    static func tokensPerSec(_ m: CatalogModel, shares: [Double], profile: HardwareProfile) -> Double? {
        let used = zip(shares, profile.pools).filter { $0.0 > 0 }
        // Everything in one pool: the plain division, so a Mac's estimate is exactly what it was
        // before pools existed.
        if used.count == 1 { return used[0].1.bytesPerSec.map { $0 / bytesPerToken(m) } }
        var seconds = 0.0
        for (share, pool) in used {
            guard let speed = pool.bytesPerSec else { return nil }
            seconds += share * bytesPerToken(m) / speed
        }
        return seconds > 0 ? 1 / seconds : nil
    }

    /// Largest context step that fits, or nil if the model doesn't fit at all.
    static func fit(_ m: CatalogModel, profile: HardwareProfile) -> ModelPick? {
        for ctx in contextSteps where ctx <= m.maxContext {
            if let shares = placement(m, context: ctx, profile: profile) {
                return ModelPick(model: m, contextTokens: ctx, footprintBytes: footprint(m, context: ctx),
                                 estTokensPerSec: tokensPerSec(m, shares: shares, profile: profile))
            }
        }
        return nil
    }

    /// Recommended: the highest-quality model that fits the budget and still writes at a
    /// comfortable reading speed. Lighter: the best model using at most 60% of the recommended
    /// one's memory, so switching frees a meaningful amount for heavy work.
    ///
    /// This is the whole rule, and it only reads the profile: nothing here knows about Macs.
    static func picks(profile: HardwareProfile, catalog: [CatalogModel] = Catalog.all) -> Picks {
        let budget = profile.budgetBytes
        // Untested models are never chosen for anyone; they can only be the "Most capable" offer.
        let fits = catalog.filter { !$0.isUntested }.compactMap { fit($0, profile: profile) }
        let fast = fits.filter { ($0.estTokensPerSec ?? .infinity) >= minTokensPerSec }
        let better: (ModelPick, ModelPick) -> Bool = {
            $0.model.quality != $1.model.quality ? $0.model.quality > $1.model.quality : $0.footprintBytes < $1.footprintBytes
        }
        // Nothing fast enough (very old or unknown chip): fall back to the smallest model that fits.
        let pool = fast.isEmpty ? Array(fits.sorted { $0.footprintBytes < $1.footprintBytes }.prefix(1)) : fast
        guard let rec = pool.sorted(by: better).first else { return Picks(recommended: nil, lighter: nil, budgetBytes: budget) }
        var lighter = fits
            .filter { $0.model.id != rec.model.id && Double($0.footprintBytes) <= 0.6 * Double(rec.footprintBytes) }
            .sorted(by: better).first
        if lighter == nil {
            lighter = fits
                .filter { $0.model.id != rec.model.id && $0.footprintBytes < rec.footprintBytes }
                .sorted { $0.footprintBytes < $1.footprintBytes }.first
        }
        let bigger = biggerPick(above: rec, catalog: catalog, profile: profile)
        return Picks(recommended: rec, lighter: lighter, bigger: bigger, budgetBytes: budget)
    }

    /// The same rule for an Apple Silicon Mac, from what macOS reports about it.
    static func picks(ramBytes: Int64, gpuWorkingSetBytes: Int64?, bandwidthGBs: Double?, catalog: [CatalogModel] = Catalog.all) -> Picks {
        picks(profile: .appleSilicon(ramBytes: ramBytes, gpuWorkingSetBytes: gpuWorkingSetBytes, bandwidthGBs: bandwidthGBs), catalog: catalog)
    }

    static let biggerContext = 8192

    /// An untested model's memory numbers are estimates, so it must fit in this share of the budget.
    static let untestedHeadroom = 0.95

    /// The "Most capable" option: a stronger model than the recommended one, offered with a
    /// warning. Prefers models that at least fit in RAM (fastest of those that meet the speed
    /// bar, else the quickest); when none fit, the mixture-of-experts model, which slows down
    /// least when the system has to page it from disk. None when the recommended model is the best.
    ///
    /// On big machines the best tested model is already recommended and the only stronger ones
    /// are untested. One of those is offered only when it fits the normal budget with room to
    /// spare and is fast enough: an untested model is never offered as a stretch.
    static func biggerPick(above rec: ModelPick, catalog: [CatalogModel], profile: HardwareProfile) -> ModelPick? {
        let stronger = catalog.filter { $0.quality > rec.model.quality }
        let better = stronger.filter { !$0.isUntested }
        guard !better.isEmpty else {
            var roomy = profile
            roomy.pools = profile.pools.map { pool in
                var pool = pool
                pool.budgetBytes = Int64(Double(pool.budgetBytes) * untestedHeadroom)
                return pool
            }
            return stronger.compactMap { fit($0, profile: roomy) }
                .filter { ($0.estTokensPerSec ?? 0) >= minTokensPerSec }
                .max { $0.model.quality != $1.model.quality ? $0.model.quality < $1.model.quality : $0.footprintBytes > $1.footprintBytes }
        }
        let ramBytes = profile.ramBytes
        // A stretch pick goes past the comfortable budget: the last pool takes whatever doesn't fit
        // (on a Mac that is its one pool; on a PC, system RAM behind the graphics card).
        var stretched = profile
        if !stretched.pools.isEmpty { stretched.pools[stretched.pools.count - 1].budgetBytes = .max / 4 }
        func make(_ m: CatalogModel) -> ModelPick {
            let shares = placement(m, context: biggerContext, profile: stretched)
            return ModelPick(model: m, contextTokens: biggerContext, footprintBytes: footprint(m, context: biggerContext),
                             estTokensPerSec: shares.flatMap { tokensPerSec(m, shares: $0, profile: stretched) })
        }
        let picks = better.map(make)
        let fitting = picks.filter { Double($0.footprintBytes) <= 0.9 * Double(ramBytes) }
        if !fitting.isEmpty {
            let fast = fitting.filter { ($0.estTokensPerSec ?? .infinity) >= minTokensPerSec }
            if !fast.isEmpty { return fast.max { $0.model.quality < $1.model.quality } }
            return fitting.max { ($0.estTokensPerSec ?? 0) < ($1.estTokensPerSec ?? 0) }
        }
        return picks.min { $0.model.activeParamsB != $1.model.activeParamsB ? $0.model.activeParamsB < $1.model.activeParamsB : $0.footprintBytes < $1.footprintBytes }
    }

    /// The yellow warning shown next to "Most capable".
    static func biggerWarning(_ p: ModelPick, ramBytes: Int64, budgetBytes: Int64) -> String {
        let need = Fmt.bytes(p.footprintBytes)
        let have = "\(Int((Double(ramBytes) / 1_073_741_824).rounded())) GB"
        if p.model.isUntested {
            return "Tarn hasn’t been tested with this model on a Mac like yours, so it may not start. It is a \(Fmt.bytes(p.model.file.size)) download and uses about \(need) of your \(have) of memory."
        }
        var text: String
        if Double(p.footprintBytes) > 0.9 * Double(ramBytes) {
            text = "Needs about \(need) of memory and this Mac has \(have). It may not start, or may make your Mac very slow."
        } else {
            text = "Uses about \(need) of your \(have) of memory. Other apps may slow down while it’s loaded."
        }
        if let tps = p.estTokensPerSec, tps < minTokensPerSec {
            text += " Expect about \(max(1, Int(tps * 0.75))) words a second."
        }
        return text
    }
}

// MARK: - Apple Silicon

extension HardwareProfile {
    /// An Apple Silicon Mac: one pool of unified memory, sized by `ModelFit.budget`, with the
    /// speed that follows from the chip's memory bandwidth.
    static func appleSilicon(ramBytes: Int64, gpuWorkingSetBytes: Int64?, bandwidthGBs: Double?) -> HardwareProfile {
        HardwareProfile(pools: [Pool(kind: .unified,
                                     budgetBytes: ModelFit.budget(ramBytes: ramBytes, gpuWorkingSetBytes: gpuWorkingSetBytes),
                                     bytesPerSec: bandwidthGBs.map { $0 * 1e9 * ModelFit.bandwidthEfficiency })],
                        ramBytes: ramBytes)
    }
}

/// Unified memory bandwidth (GB/s) from Apple's published specifications (support.apple.com
/// tech specs; M1 from AnandTech). Sources and caveats: docs/MODELS.md.
enum Chips {
    struct Entry {
        var base: Double?
        var pro: Double?
        /// Max chips come in two bandwidth bins, told apart by GPU core count.
        var max: (lowGpuCores: Int, low: Double, high: Double)?
        var maxSingle: Double?
        var ultra: Double?
    }

    static let table: [String: Entry] = [
        "M1": Entry(base: 68, pro: 200, maxSingle: 400, ultra: 800),
        "M2": Entry(base: 100, pro: 200, maxSingle: 400, ultra: 800),
        "M3": Entry(base: 100, pro: 150, max: (30, 300, 400), ultra: 819),
        "M4": Entry(base: 120, pro: 273, max: (32, 410, 546)),
        "M5": Entry(base: 153, pro: 307, max: (32, 460, 614), ultra: 1200),
        "M6": Entry(base: 153),
        // MacBook Neo (2026): iPhone-class chip, 8 GB.
        "A18": Entry(pro: 60),
    ]

    static func parse(_ chip: String) -> (family: String?, variant: ChipVariant?) {
        guard let m = chip.firstMatch(of: /\b([MA])(\d+)\s*(Pro|Max|Ultra)?\b/) else { return (nil, nil) }
        let variant: ChipVariant = switch m.3.map(String.init) {
        case "Pro": .pro
        case "Max": .max
        case "Ultra": .ultra
        default: .base
        }
        return ("\(m.1)\(m.2)", variant)
    }

    static func bandwidth(family: String?, variant: ChipVariant?, gpuCores: Int?) -> Double? {
        guard let family, let variant else { return nil }
        if let v = lookup(family, variant, gpuCores) { return v }
        // An M chip newer than this table: assume at least the newest known chip of that tier.
        guard family.hasPrefix("M"), let n = Int(family.dropFirst()) else { return nil }
        let gens = table.keys.compactMap { $0.hasPrefix("M") ? Int($0.dropFirst()) : nil }.sorted(by: >)
        for g in gens where g <= n {
            if let v = lookup("M\(g)", variant, gpuCores) { return v }
        }
        return nil
    }

    private static func lookup(_ family: String, _ variant: ChipVariant, _ gpuCores: Int?) -> Double? {
        guard let e = table[family] else { return nil }
        switch variant {
        case .base: return e.base
        case .pro: return e.pro
        case .ultra: return e.ultra
        case .max:
            if let single = e.maxSingle { return single }
            guard let bins = e.max else { return nil }
            guard let cores = gpuCores else { return bins.low }
            return cores <= bins.lowGpuCores ? bins.low : bins.high
        }
    }
}
