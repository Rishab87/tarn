import AppKit
import Foundation

/// Faster answers (MTP) in the app: when this Mac times a model, whether the engine starts with
/// it, and the one-time offer of the faster build to people who have the older file. The rules
/// themselves are pure and live in Tarn/Model/SpeedUp.swift.
extension AppModel {
    /// The pick this model is running as, if it is one of this Mac's picks.
    private func pick(for id: String) -> ModelPick? {
        [picks.recommended, picks.lighter, picks.bigger].compactMap { $0 }.first { $0.model.id == id }
    }

    /// The faster-answers memory fits next to this model at its context step on this Mac.
    func speedUpFits(_ id: String) -> Bool {
        guard let p = pick(for: id), let profile = hardware?.profile else { return false }
        #if DEBUG
        // -TarnContextTokens changes the context, so check that context instead.
        let forced = UserDefaults.standard.integer(forKey: "TarnContextTokens")
        if forced > 0 {
            let q = ModelPick(model: p.model, contextTokens: forced, footprintBytes: ModelFit.footprint(p.model, context: forced), estTokensPerSec: nil)
            return ModelFit.speedUpFits(q, profile: profile)
        }
        #endif
        return ModelFit.speedUpFits(p, profile: profile)
    }

    /// Words guessed ahead when the engine starts this model; nil when faster answers are off.
    func draftTokens(for id: String) -> Int? {
        guard let model = Catalog.model(id), let m = installed.first(where: { $0.id == id }), let mtp = model.mtp else { return nil }
        #if DEBUG
        // -TarnSpeedUp on|off skips this Mac's timing (scripted checks of tools, thinking, images).
        switch UserDefaults.standard.string(forKey: "TarnSpeedUp") {
        case "on": return FasterBuild.hasHeads(m, model: model) && speedUpFits(id) ? mtp.draftTokens : nil
        case "off": return nil
        default: break
        }
        #endif
        let on = SpeedCheck.useMTP(model: model, installed: m, result: speedChecks[id], engineBuild: engine.build, fits: speedUpFits(id))
        return on ? mtp.draftTokens : nil
    }

    /// The one plain line under the model in Settings, or nil for nothing.
    func speedUpLine(_ id: String) -> String? {
        draftTokens(for: id) != nil ? "Faster answers: on" : nil
    }

    /// The installed file is the older build and the faster one would be used on this Mac.
    func fasterBuildAvailable(_ id: String) -> Bool {
        guard let model = Catalog.model(id), let m = installed.first(where: { $0.id == id }) else { return false }
        return FasterBuild.isOlderBuild(m, model: model) && speedUpFits(id)
    }

    /// The banner's offers: each older build once, until "Not now" or yes.
    func fasterOffers() -> [ModelUpdate] {
        installed.compactMap { m in
            guard let model = Catalog.model(m.id),
                  FasterBuild.shouldOffer(m, model: model, declined: settings.fasterBuildDeclined, fits: speedUpFits(m.id)) else { return nil }
            return ModelUpdate(modelId: m.id, kind: .faster, replacementId: nil, sizeBytes: model.file.size, sha256: model.file.sha256)
        }
    }

    /// "Not now": never offered again; Settings keeps a way to get it.
    func declineFasterBuild(_ id: String) {
        update { if !$0.fasterBuildDeclined.contains(id) { $0.fasterBuildDeclined.append(id) } }
    }

    /// Yes, from the banner or Settings: download the faster build next to the old file, which
    /// keeps working until the new one is checked and in place.
    func getFasterBuild(_ id: String) {
        guard let model = Catalog.model(id), fasterBuildAvailable(id) else { return }
        if !updates.contains(where: { $0.modelId == id && $0.kind == .faster }) {
            updates.append(ModelUpdate(modelId: id, kind: .faster, replacementId: nil, sizeBytes: model.file.size, sha256: model.file.sha256))
        }
        startDownload(id, isUpdate: true)
    }

    // MARK: Timing

    func cancelSpeedCheck() {
        speedCheckTask?.cancel()
        speedCheckTask = nil
    }

    /// Seconds since the last keyboard or mouse event anywhere (no permission needed).
    private var userIdleSeconds: Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    private static var debugTimeNow: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "TarnSpeedCheckNow")
        #else
        false
        #endif
    }

    /// Called with every guardrail decision (at least every 20 seconds). Starts a timing of the
    /// active model when it has never been timed with this file and engine, and nothing would feel it.
    /// Read once, when a timing is about to start: not hot enough to spoil the numbers.
    static var coolEnoughToTime: Bool {
        let t = ProcessInfo.processInfo.thermalState
        return t == .nominal || t == .fair
    }

    func maybeTimeSpeedUp(_ d: GuardDecision, _ s: GuardSignals) {
        guard speedCheckTask == nil, settings.onboarded, licensing.status != .needsKey, let id = activeModelId,
              let model = Catalog.model(id), model.mtp != nil,
              let m = installed.first(where: { $0.id == id }), FasterBuild.hasHeads(m, model: model),
              speedUpFits(id), !needsFit(id), let build = engine.build else { return }
        #if DEBUG
        if UserDefaults.standard.string(forKey: "TarnSpeedUp") != nil { return }
        #endif
        let now = Date()
        let due = SpeedCheck.needsTiming(speedChecks[id], fileSHA256: m.sha256, engineBuild: build, now: now)
            || (Self.debugTimeNow && !debugTimedOnce)
        guard due else { return }
        var signals = s
        var userIdle = userIdleSeconds
        if Self.debugTimeNow {
            // Debug: don't wait for the person to step away; every other condition still holds.
            signals.idleSeconds = .infinity
            userIdle = .infinity
        }
        guard SpeedCheck.quiet(signals, pause: d.pause, userIdleSeconds: userIdle, downloading: download != .idle, cool: Self.coolEnoughToTime) else { return }
        debugTimedOnce = true
        let wasLoaded = engineState.modelId == id && { if case .ready = engineState { true } else { false } }()
        speedCheckTask = Task { [weak self] in
            await self?.timeSpeedUp(model: model, installed: m, build: build, restore: wasLoaded)
        }
    }

    private func timeSpeedUp(model: CatalogModel, installed m: InstalledModel, build: String, restore: Bool) async {
        guard let mtp = model.mtp else { return }
        let base = Engine.Config(modelId: model.id, modelPath: Paths.models.appendingPathComponent(m.fileName),
                                 contextTokens: contextFor(model.id), idleSeconds: 0)
        speedLog("START model=\(model.id) build=\(build) ctx=\(base.contextTokens)")
        let heat = ProcessInfo.processInfo.thermalState
        do {
            let (off, on) = try await SpeedCheck.run { on in
                try Task.checkCancellation()
                var cfg = base
                cfg.draftTokens = on ? mtp.draftTokens : nil
                try await engine.ensure(cfg)
                try Task.checkCancellation()
                _ = try await timedAnswer(model: model, prompt: "Say hi.", maxTokens: 8) // first run after a load warms up
                let tps = try await timedAnswer(model: model, prompt: SpeedCheck.prompt, maxTokens: SpeedCheck.maxTokens)
                speedLog(String(format: "RUN %@ %.1f tok/s", on ? "on " : "off", tps))
                return tps
            }
            try Task.checkCancellation()
            // The Mac warming up during the timing makes the later runs slower: not a clean result.
            let warmed = ProcessInfo.processInfo.thermalState != heat
            var r = SpeedCheck.record(speedChecks[model.id], modelId: model.id, fileSHA256: m.sha256, engineBuild: build,
                                      off: warmed ? [] : off, on: warmed ? [] : on, at: Date())
            if warmed { r.offTokensPerSec = off; r.onTokensPerSec = on }
            speedChecks[model.id] = r
            SpeedCheckStore.save(speedChecks)
            speedLog("RESULT model=\(model.id) off=\(off.map { String(format: "%.1f", $0) }) on=\(on.map { String(format: "%.1f", $0) }) verdict=\(SpeedCheck.decide(off: off, on: on)) faster=\(r.faster.map(String.init) ?? "undecided") warmed=\(warmed)")
        } catch {
            speedLog("STOPPED \(error)")
            // The person came back: nothing is stored, and it is timed again later.
            if Task.isCancelled { return }
            // Anything else (the engine wouldn't start, the guardrails stopped it) counts as an
            // unclear attempt, so a Mac where it keeps failing ends up with faster answers off.
            speedChecks[model.id] = SpeedCheck.record(speedChecks[model.id], modelId: model.id, fileSHA256: m.sha256,
                                                      engineBuild: build, off: [], on: [], at: Date())
            SpeedCheckStore.save(speedChecks)
        }
        guard !Task.isCancelled else { return }
        speedCheckTask = nil
        if restore { try? await ensureEngine() } else { await engine.stop() }
        speedLog("DONE engine=\(engineState)")
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "TarnSpeedCheckQuit") {
            try? await Task.sleep(for: .seconds(1))
            NSApp.terminate(nil)
        }
        #endif
    }

    /// One answer to `prompt` with the model's everyday settings and a fixed seed; returns the
    /// engine's own count of tokens written per second.
    private func timedAnswer(model: CatalogModel, prompt: String, maxTokens: Int) async throws -> Double {
        var req = URLRequest(url: engine.baseURL.appendingPathComponent("v1/chat/completions"), timeoutInterval: 120)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(engine.apiKey)", forHTTPHeaderField: "Authorization")
        let s = model.sampling
        var body: [String: Any] = [
            "messages": [["role": "user", "content": prompt]],
            "max_tokens": maxTokens, "stream": false, "seed": 7, "cache_prompt": false,
            "temperature": s.temperature, "top_p": s.top_p, "top_k": s.top_k, "min_p": s.min_p,
            "chat_template_kwargs": ["enable_thinking": false],
        ]
        if let p = s.presence_penalty { body["presence_penalty"] = p }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, res) = try await URLSession.shared.data(for: req)
        engine.markActive()
        guard (res as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let t = json["timings"] as? [String: Any], let tps = t["predicted_per_second"] as? Double,
              let n = t["predicted_n"] as? Int else { throw ToolFailure("The timing answer had no timings.") }
        if maxTokens > 8, n < 64 { throw ToolFailure("The timing answer was too short (\(n) tokens).") }
        return tps
    }

    private func speedLog(_ line: String) {
        #if DEBUG
        let url = Paths.data.appendingPathComponent("tour.log")
        let text = Data(String(format: "%.2f SPEED %@\n", Date().timeIntervalSince1970, line).utf8)
        if let h = try? FileHandle(forWritingTo: url) {
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: text)
            try? h.close()
        } else {
            try? text.write(to: url)
        }
        #endif
    }

    // MARK: Debug

    /// -TarnModelSource <folder>: downloads come from files of the same names in that folder
    /// instead of Hugging Face, to exercise the download, check and replace steps offline.
    nonisolated static func debugSource(_ url: URL) -> URL {
        #if DEBUG
        if let dir = UserDefaults.standard.string(forKey: "TarnModelSource") {
            return URL(fileURLWithPath: dir).appendingPathComponent(url.lastPathComponent)
        }
        #endif
        return url
    }

    /// -TarnFreeDiskGB 1: pretend the disk has this much free space.
    static var debugFreeDisk: Int64? {
        #if DEBUG
        let gb = UserDefaults.standard.double(forKey: "TarnFreeDiskGB")
        return gb > 0 ? Int64(gb * 1e9) : nil
        #else
        nil
        #endif
    }
}

#if DEBUG
extension AppModel {
    /// -TarnFasterFlow yes|notnow: plays the offer of the faster build against a throwaway profile
    /// (TARN_DATA_DIR, with -TarnModelSource for the file and -TarnOffline), logging each step to
    /// tour.log, then quits. "yes" loads the old file, accepts, asks a question while the download
    /// runs, and follows the check, the swap and the delete.
    func debugFasterFlow(_ mode: String) async {
        func log(_ s: String) { speedLog("FLOW " + s) }
        func files() -> String {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: Paths.models.path))?.sorted() ?? []
            return names.map { n in
                let a = try? FileManager.default.attributesOfItem(atPath: Paths.models.appendingPathComponent(n).path)
                return "\(n)(\((a?[.size] as? Int64) ?? -1))"
            }.joined(separator: " ")
        }
        func quit() async { try? await Task.sleep(for: .seconds(1)); NSApp.terminate(nil) }
        try? await Task.sleep(for: .seconds(1))
        log("installed=\(installed.map { "\($0.id) sha=\($0.sha256.prefix(12)) heads=\($0.mtpHeads.map(String.init) ?? "nil")" })")
        log("offers=\(updates.map { "\($0.modelId):\($0.kind.rawValue):\($0.sizeBytes)" }) settingsLine=\(installed.first.map { fasterBuildAvailable($0.id) } ?? false)")
        guard let u = updates.first(where: { $0.kind == .faster }) else { log("no offer"); await quit(); return }
        if mode == "notnow" {
            declineFasterBuild(u.modelId)
            let saved = JSONFile.read(AppSettings.self, from: Paths.settings)?.fasterBuildDeclined ?? []
            log("not now: saved=\(saved) offersNow=\(fasterOffers().count) settingsLine=\(fasterBuildAvailable(u.modelId))")
            await quit()
            return
        }
        do { try await ensureEngine() } catch { log("old file did not load: \(error)") }
        log("before: engine=\(engineState) file=\(engine.currentConfig?.modelPath.lastPathComponent ?? "-") draft=\(engine.currentConfig?.draftTokens.map(String.init) ?? "off") files=\(files())")
        applyUpdate(u)
        if case .failed(_, let msg, _) = download {
            log("refused: \(msg) files=\(files())")
            await quit()
            return
        }
        newChat()
        _ = send("Say hello in five words.", attachments: [])
        var last = ""
        var answered = false
        let t0 = Date()
        while Date().timeIntervalSince(t0) < 900 {
            let state: String
            switch download {
            case .idle: state = "idle"
            case .downloading: state = "downloading"
            case .paused: state = "paused"
            case .verifying: state = "verifying"
            case .failed(_, let m, _): state = "failed(\(m))"
            }
            let line = "download=\(state) engine=\(engineState) file=\(engine.currentConfig?.modelPath.lastPathComponent ?? "-") files=\(files())"
            if line != last { log(String(format: "t=%.1fs ", Date().timeIntervalSince(t0)) + line); last = line }
            if !answered, let m = current?.messages.last, m.role == .assistant, m.status == .done || m.status == .error {
                answered = true
                log("answer during download=\(state): \(m.status?.rawValue ?? "?") \(m.visibleText.prefix(80)) error=\(m.error ?? "-")")
            }
            if case .failed = download { break }
            if download == .idle, installed.first(where: { $0.id == u.modelId })?.sha256 == u.sha256, answered { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        let ready = await waitForReady(120)
        log("engine reloaded=\(ready) engine=\(engineState) file=\(engine.currentConfig?.modelPath.lastPathComponent ?? "-")")
        if let m = installed.first(where: { $0.id == u.modelId }) {
            let url = Paths.models.appendingPathComponent(m.fileName)
            let sha = (try? await Task.detached { try Downloader.sha256(of: url) }.value) ?? "?"
            log("after: record sha=\(m.sha256.prefix(12)) heads=\(m.mtpHeads.map(String.init) ?? "nil") vision=\(m.visionFileName ?? "-") file sha on disk=\(sha.prefix(12)) matchesCatalog=\(sha == Catalog.model(m.id)?.file.sha256)")
        }
        let saved = JSONFile.read([InstalledModel].self, from: Paths.modelsState)?.first { $0.id == u.modelId }
        log("models.json sha=\(saved?.sha256.prefix(12) ?? "-") heads=\(saved?.mtpHeads.map(String.init) ?? "nil") offersNow=\(updates.filter { $0.kind == .faster }.count) engine=\(engineState) draft=\(engine.currentConfig?.draftTokens.map(String.init) ?? "off") files=\(files())")
        await quit()
    }

    private func waitForReady(_ seconds: Double) async -> Bool {
        let t0 = Date()
        while Date().timeIntervalSince(t0) < seconds {
            if case .ready = engineState { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return false
    }
}
#endif
