import AppKit
import Observation
import SwiftUI

struct Toast: Equatable, Identifiable {
    let id = UUID()
    var text: String
    var isError = false
}

@MainActor @Observable
final class AppModel {
    // MARK: State the UI reads

    var booted = false
    var settings = AppSettings()
    var hardware: Hardware?
    var picks = Picks(recommended: nil, lighter: nil, budgetBytes: 0)
    var installed: [InstalledModel] = []
    var download: DownloadState = .idle
    var engineState: EngineState = .stopped
    var updates: [ModelUpdate] = []
    var dismissedUpdates: Set<String> = []
    /// This Mac's faster-answers timings per model (AppModel+SpeedUp.swift).
    var speedChecks: [String: SpeedCheckResult] = [:]
    @ObservationIgnored var speedCheckTask: Task<Void, Never>?
    @ObservationIgnored var debugTimedOnce = false
    var summaries: [ChatSummary] = []
    /// Sidebar folders, sorted by name.
    var groups: [ChatGroup] = []
    var currentId: String?
    var current: Chat?
    var connectors: [ConnectorConfig] = []
    var connectorStatus: [String: ConnectorStatus] = [:]
    var skills: [Skill] = []
    var memories: [MemoryItem] = []
    var memoryAlert: MemoryAlert?
    /// The water counter's popover (the toolbar button opens it; the demo recording does too).
    var waterOpen = false
    var toast: Toast?
    var drafts: [String: String] = [:]
    /// Chats whose earlier messages are being summarized before the answer starts.
    var summarizing: Set<String> = []
    /// The engine's measured reading and writing speeds per model, from chat requests with
    /// enough tokens to be meaningful. Sizes how much one summarizing step may read.
    @ObservationIgnored private var engineSpeed: [String: Compaction.Speed] = [:]
    var searchOpen = false
    var onboardingStep = 0
    var settingsTab = "general"
    /// Bumped to ask the root view to open the Settings window.
    var openSettingsRequest = 0
    var sidebarVisible = NavigationSplitViewVisibility.all

    // MARK: Services

    @ObservationIgnored let store = ChatStore()
    @ObservationIgnored let engine = Engine()
    @ObservationIgnored let updater = Updater()
    @ObservationIgnored private let memory = MemoryWatcher()
    @ObservationIgnored private var downloader: ModelDownloader?
    @ObservationIgnored private var downloadTask: Task<Void, Never>?
    @ObservationIgnored private var connections: [String: MCPConnection] = [:]
    @ObservationIgnored private var runs: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var approvals: [String: (chatId: String, resume: CheckedContinuation<ApprovalDecision, Never>)] = [:]
    @ObservationIgnored private var allowedInChat: [String: Set<String>] = [:]
    /// Tells the person about a waiting card while Tarn is in the background (ApprovalAlerts).
    @ObservationIgnored private(set) var approvalAlerts: ApprovalAlerts?
    /// Cards waiting with no notification permission: the menu bar icon shows a mark.
    var cardsWaitingMark = 0
    /// Bumped to scroll the open chat down to its waiting card.
    var revealCardRequest = 0
    @ObservationIgnored private var memoryQuietUntil = Date.distantPast
    @ObservationIgnored private var saveTimers: [String: Date] = [:]
    /// Hold ⌥⌘ to ask about the screen (Settings → General). Created at boot.
    @ObservationIgnored private(set) var screenAsk: ScreenAskController?
    /// Tidy (Tarn/Services/Files). Find was switched off on 1 December 2026.
    @ObservationIgnored private(set) var files: FilesController?
    /// Calendar, Reminders and Notes on this Mac (Tarn/Services/LocalApps). Off until turned on.
    @ObservationIgnored let localApps = LocalApps(file: Paths.data.appendingPathComponent("local-apps.json"))
    /// "Pause ⌥⌘" in the menu bar: stops listening until "Resume ⌥⌘" or the next launch, without
    /// touching the saved switch.
    var screenAskPaused = false
    /// The one-time card for people who used Tarn before ⌥⌘ was on by default (ScreenAskIntro).
    var screenAskIntroOpen = false
    /// The one-time card for people who had Tarn before it could type and listen (TypeIntro).
    var typeIntroOpen = false
    /// The license key (Tarn/Services/Licensing.swift).
    let licensing = Licensing()
    /// The card that asks for a license key.
    var keyCardOpen = false
    /// Hold ⌃⌥ to talk (Tarn/App/TalkController.swift). Created at boot.
    @ObservationIgnored private(set) var talk: TalkController?
    /// The shelf for dragged files (Tarn/App/ShelfController.swift). Created at boot.
    @ObservationIgnored private(set) var shelf: ShelfController?
    /// SwiftUI's window actions, kept from the first window so the menu bar icon can bring the main
    /// window and Settings back after every window is closed (AppKit has no other way to open a
    /// SwiftUI scene).
    @ObservationIgnored var openWindowAction: OpenWindowAction?
    @ObservationIgnored var openSettingsAction: OpenSettingsAction?

    static let maxToolRounds = 24

    // MARK: Boot

    func boot() async {
        guard !booted else { return }
        settings = JSONFile.read(AppSettings.self, from: Paths.settings) ?? AppSettings()
        licensing.load(onboarded: settings.onboarded, setUp: Licensing.setUpDate(models: JSONFile.read([InstalledModel].self, from: Paths.modelsState) ?? []))
        if licensing.status == .needsKey { keyCardOpen = true }
        startApprovalAlerts()
        // Reads the switches and, for those on, what macOS already said. Never asks macOS.
        localApps.load(onboarded: settings.onboarded)
        let switchedOn = settings.turnScreenAskOnOnce()
        if switchedOn { saveSettings() }
        let access = ScreenRecordingAccess.shared
        access.saveAsked = { [weak self] v in self?.update { $0.screenRecordingAsked = v } }
        access.loadAsked = { [weak self] in self?.settings.screenRecordingAsked ?? false }
        access.refresh()
        if ScreenAskIntro.shows(switchedOnThisLaunch: switchedOn, onboarded: settings.onboarded, screenAsk: settings.screenAsk,
                                granted: access.granted, alreadyShown: settings.screenAskIntroShown) {
            screenAskIntroOpen = true
            settings.screenAskIntroShown = true
            saveSettings()
        }
        let typing = AccessibilityAccess.shared
        typing.saveAsked = { [weak self] v in self?.update { $0.accessibilityAsked = v } }
        typing.loadAsked = { [weak self] in self?.settings.accessibilityAsked ?? false }
        typing.refresh()
        MicrophoneAccess.shared.refresh()
        if TypeIntro.shows(onboarded: settings.onboarded, alreadyShown: settings.typeIntroShown,
                           accessibility: typing.granted, microphone: MicrophoneAccess.shared.granted) {
            typeIntroOpen = true
        }
        applyTheme()
        var hw = await HardwareInfo.detect()
        #if DEBUG
        // Test hook: -TarnTheme dark forces the appearance for screenshots.
        if let raw = UserDefaults.standard.string(forKey: "TarnTheme"), let theme = ThemeChoice(rawValue: raw) { update { $0.theme = theme } }
        // Test hook: -TarnSimulateRAMGB 8 makes model picks behave like a Mac with that much memory.
        // Test hook: -TarnScreenIntro YES shows the one-time Screen Recording card as someone
        // updating from an earlier version would see it (with an onboarded profile).
        if UserDefaults.standard.bool(forKey: "TarnScreenIntro") { screenAskIntroOpen = true }
        // Test hook: -TarnTypeIntro YES shows the one-time typing card; NO keeps it away.
        if UserDefaults.standard.object(forKey: "TarnTypeIntro") != nil { typeIntroOpen = UserDefaults.standard.bool(forKey: "TarnTypeIntro") }
        // Test hook: -TarnOnboardingStep 2 opens onboarding on that screen, for screenshots.
        if UserDefaults.standard.object(forKey: "TarnOnboardingStep") != nil { onboardingStep = UserDefaults.standard.integer(forKey: "TarnOnboardingStep") }
        let simGB = UserDefaults.standard.integer(forKey: "TarnSimulateRAMGB")
        if simGB > 0 {
            hw.ramBytes = Int64(simGB) << 30
            hw.gpuWorkingSetBytes = Int64(Double(hw.ramBytes) * 0.67)
        }
        #endif
        hardware = hw
        picks = ModelFit.picks(profile: hw.profile)
        let saved = JSONFile.read([InstalledModel].self, from: Paths.modelsState) ?? []
        installed = saved.filter { m in
            Catalog.model(m.id) != nil && m.fileNames.allSatisfy { FileManager.default.fileExists(atPath: Paths.models.appendingPathComponent($0).path) }
        }
        persistInstalled()
        speedChecks = SpeedCheckStore.load()
        summaries = store.summaries
        groups = store.groups
        skills = Skills.list()
        memories = MemoryStore.load()
        connectors = JSONFile.read([ConnectorConfig].self, from: Paths.connectors) ?? []
        engine.onChange = { [weak self] s in
            self?.engineState = s
        }
        memory.onPressure = { [weak self] _ in self?.guardMonitor.memoryChanged() }
        memory.start()
        booted = true
        let ask = ScreenAskController(model: self)
        screenAsk = ask
        if settings.onboarded {
            ask.apply(enabled: screenAskListening)
            ask.applyQuickBar(on: settings.quickBar, shortcut: settings.quickBarShortcut)
        }
        let filesController = FilesController()
        files = filesController
        filesController.start(self)
        let talkController = TalkController(model: self)
        talk = talkController
        let shelfController = ShelfController(model: self)
        shelf = shelfController
        if settings.onboarded {
            applyTalk()
            shelfController.apply(enabled: settings.shelf)
        }

        startGuardrails()
        startLicenseChecks()

        for c in connectors where c.enabled { connect(c) }
        if settings.onboarded {
            updater.start(autoUpdate: settings.autoUpdate)
            if !Self.offline { Task { await checkModelUpdates() } } else { updates = fasterOffers() }
            // Load the model in the background so the first answer doesn't wait for it, unless
            // the Mac is short of memory or low on battery: then it loads on first use. With
            // no window it leaves memory again 5 minutes after its last use (Guardrails).
            if activeModelId != nil, Guardrails.mayPreload(guardMonitor.signals()), !Self.debugNoPreload { Task { try? await ensureEngine() } }
            ensureVisionAddOn()
        }
        #if DEBUG
        debugAutomation()
        #endif
    }

    func saveSettings() {
        try? JSONFile.write(settings, to: Paths.settings)
    }

    func update(_ change: (inout AppSettings) -> Void) {
        let before = settings
        change(&settings)
        saveSettings()
        if before.theme != settings.theme { applyTheme() }
        if before.autoUpdate != settings.autoUpdate { updater.setAuto(settings.autoUpdate) }
        if before.idleUnloadMinutes != settings.idleUnloadMinutes { guardMonitor.evaluate() }
        if before.screenAsk != settings.screenAsk {
            // Turning the switch on again also ends a pause, so "on" always means listening.
            if settings.screenAsk { screenAskPaused = false }
            screenAsk?.apply(enabled: screenAskListening)
        }
        if before.quickBar != settings.quickBar || before.quickBarShortcut != settings.quickBarShortcut {
            screenAsk?.applyQuickBar(on: settings.quickBar, shortcut: settings.quickBarShortcut)
        }
        if before.talk != settings.talk { applyTalk() }
        if before.shelf != settings.shelf { shelf?.apply(enabled: settings.shelf && settings.onboarded) }
    }

    /// Matches the ⌃⌥ listener to Settings. Like ⌥⌘, listening needs no permission.
    func applyTalk() {
        guard let talk else { return }
        screenAsk?.applyTalk(enabled: settings.talk && settings.onboarded) { [weak talk] event in talk?.handle(event) }
    }

    /// Something had to be typed and macOS doesn't allow it yet: the card with the Allow button
    /// comes up over Tarn's window.
    func askToAllowTyping() {
        guard settings.onboarded, !TextDelivery.canType else { return }
        typeIntroOpen = true
        showMainWindow()
    }

    /// The typing card was shown (or onboarding asked): never again.
    func markTypeIntroShown() {
        typeIntroOpen = false
        if !settings.typeIntroShown { update { $0.typeIntroShown = true } }
    }

    /// True when what Tarn writes for another app is typed there: the switch, and macOS's permission.
    var typesForYou: Bool { settings.typeForMe && TextDelivery.canType }

    /// The intro card, while it still applies: never during onboarding or with the feature off.
    var showsScreenAskIntro: Bool { screenAskIntroOpen && settings.onboarded && settings.screenAsk }

    func dismissScreenAskIntro() {
        withAnimation(.smooth) { screenAskIntroOpen = false }
    }

    /// True while ⌥⌘ should be answered: switched on, past onboarding, and not paused.
    var screenAskListening: Bool { settings.screenAsk && settings.onboarded && !screenAskPaused }

    /// Pause ⌥⌘ / Resume ⌥⌘ from the menu bar. Resuming when the switch is off turns it on.
    func setScreenAskPaused(_ paused: Bool) {
        screenAskPaused = paused
        if !paused, !settings.screenAsk { update { $0.screenAsk = true } }
        screenAsk?.apply(enabled: screenAskListening)
    }

    /// Whether Tarn keeps running after its last window closes: ⌥⌘ and the quick bar shortcut
    /// only work while it runs. Never during onboarding, so closing that window still quits.
    var worksWithoutWindow: Bool { settings.onboarded && (settings.screenAsk || settings.quickBar || settings.talk || settings.shelf) }

    /// Debug runs with -TarnNoPreload YES don't load the model at launch (cold-start measurements).
    static var debugNoPreload: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "TarnNoPreload")
        #else
        false
        #endif
    }

    /// Debug runs with -TarnOffline YES skip the launch-time model update check (no network).
    static var offline: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "TarnOffline")
        #else
        false
        #endif
    }

    func applyTheme() {
        NSApp.appearance = switch settings.theme {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        // The pixel scene is drawn with dark-page colours at every hour, so its text is always light.
        case .dark, .pixel: NSAppearance(named: .darkAqua)
        }
    }

    /// Opens the Tidy window.
    func showFilesWindow() { files?.show() }

    func finishOnboarding() {
        // Once: a second press on the last screen's button must not start everything twice.
        guard !settings.onboarded else { return }
        update { $0.onboarded = true }
        // ⌥⌘ and the quick bar start working now, not only after the next launch.
        screenAsk?.apply(enabled: screenAskListening)
        screenAsk?.applyQuickBar(on: settings.quickBar, shortcut: settings.quickBarShortcut)
        applyTalk()
        shelf?.apply(enabled: settings.shelf)
        updater.start(autoUpdate: settings.autoUpdate)
        Task { await checkModelUpdates() }
        if activeModelId != nil { Task { try? await ensureEngine() } }
    }

    func showToast(_ text: String, error: Bool = false) {
        let t = Toast(text: text, isError: error)
        toast = t
        Task {
            try? await Task.sleep(for: .seconds(error ? 6 : 3.5))
            if toast?.id == t.id { toast = nil }
        }
    }

    // MARK: Models

    var activeModelId: String? {
        let tier = settings.activeTier
        if let id = picks.pick(tier)?.model.id, isInstalled(id) { return id }
        for other in [Tier.recommended, .lighter, .bigger] where other != tier {
            if let id = picks.pick(other)?.model.id, isInstalled(id) { return id }
        }
        return installed.first?.id
    }

    var activeTier: Tier { picks.tier(of: activeModelId) ?? settings.activeTier }

    func isInstalled(_ id: String?) -> Bool { installed.contains { $0.id == id } }

    func contextFor(_ id: String) -> Int {
        #if DEBUG
        // -TarnContextTokens 4096: a small memory, so scripted runs reach the summary quickly.
        let forced = UserDefaults.standard.integer(forKey: "TarnContextTokens")
        if forced > 0 { return forced }
        #endif
        return [picks.recommended, picks.lighter, picks.bigger].compactMap { $0 }.first { $0.model.id == id }?.contextTokens ?? 8192
    }

    /// The model in use is a small part of what this Mac can spare for the AI, so Tarn keeps it
    /// in memory instead of unloading it when idle (Guardrails.roomy). Big Macs, in practice.
    var keepsModelLoaded: Bool {
        guard let id = activeModelId,
              let p = [picks.recommended, picks.lighter, picks.bigger].compactMap({ $0 }).first(where: { $0.model.id == id }) else { return false }
        return Guardrails.roomy(footprintBytes: p.footprintBytes, budgetBytes: picks.budgetBytes)
    }

    /// Models larger than the memory budget let llama.cpp decide how many layers fit on the GPU.
    func needsFit(_ id: String) -> Bool {
        guard let p = [picks.recommended, picks.lighter, picks.bigger].compactMap({ $0 }).first(where: { $0.model.id == id }) else { return false }
        return p.footprintBytes > picks.budgetBytes
    }

    private func persistInstalled() {
        try? JSONFile.write(installed, to: Paths.modelsState)
    }

    @discardableResult
    func ensureEngine(needVision: Bool = false) async throws -> String {
        // The entry points ask `mayWork` first and explain; this covers everything else.
        guard licensing.status != .needsKey else { throw ToolFailure(License.needsKeyLine) }
        guard let id = activeModelId, let m = installed.first(where: { $0.id == id }) else {
            throw ToolFailure("Tarn is still setting up its AI. Chat unlocks when the download finishes.")
        }
        var vision: URL?
        if needVision {
            guard let file = m.visionFileName else { throw ToolFailure(visionMissingMessage(id)) }
            vision = Paths.models.appendingPathComponent(file)
        } else if let cur = engine.currentConfig, cur.modelId == id, cur.visionPath != nil {
            vision = cur.visionPath // already loaded: keep it rather than restarting
        }
        // The idle setting is applied by stopping the process (Guardrails), not by llama-server's
        // own sleep, which was measured to leave the model's wired memory in place.
        var idle = 0
        #if DEBUG
        if UserDefaults.standard.object(forKey: "TarnIdleSeconds") != nil { idle = UserDefaults.standard.integer(forKey: "TarnIdleSeconds") }
        #endif
        // Someone needs the model: a faster-answers timing in progress gives way at once.
        cancelSpeedCheck()
        try await engine.ensure(Engine.Config(modelId: id, modelPath: Paths.models.appendingPathComponent(m.fileName),
                                              contextTokens: contextFor(id), idleSeconds: idle, visionPath: vision,
                                              fitToDevice: needsFit(id), draftTokens: draftTokens(for: id)))
        return id
    }

    private func visionMissingMessage(_ id: String) -> String {
        if download.modelId == id, download.isVision, let p = download.progress {
            return "Tarn is still downloading its image add-on (\(Int(p.fraction * 100))%). Send the image again when it finishes."
        }
        startDownload(id, vision: true)
        return "Tarn needs a small add-on to see images. It’s downloading now; send the image again when it finishes."
    }

    /// Fetches the image add-on for the active model in the background, if it's missing.
    func ensureVisionAddOn() {
        guard let id = activeModelId, let m = installed.first(where: { $0.id == id }), m.visionFileName == nil,
              Catalog.model(id)?.vision != nil, download == .idle else { return }
        startDownload(id, vision: true)
    }

    func setTier(_ tier: Tier) {
        update { $0.activeTier = tier }
        if let id = picks.pick(tier)?.model.id, !isInstalled(id) { startDownload(id) }
        if activeModelId != nil { Task { try? await ensureEngine() } }
    }

    func startDownload(_ modelId: String, isUpdate: Bool = false, vision: Bool = false) {
        guard let model = Catalog.model(modelId) else { return }
        if download.modelId == modelId, download.isVision == vision, case .downloading = download { return }
        if case .downloading = download { pauseDownload() }
        // An update of an installed model (an improved file, or its faster build). "Resume" on an
        // installed model can only be resuming one, so it stays an update.
        let update = !vision && (isUpdate || isInstalled(modelId))
            ? updates.first { $0.modelId == modelId && ($0.kind == .file || $0.kind == .faster) } : nil
        if vision && model.vision == nil { return }
        // The files to fetch: the vision add-on, an improved copy of the model's file, or the
        // model itself (several numbered parts when it is over 50 GB).
        let files: [ModelDownloadItem]
        if vision {
            files = [ModelDownloadItem(url: model.visionURL!, fileName: "\(model.id).mmproj.gguf", size: model.vision!.size, sha256: model.vision!.sha256)]
        } else if let update {
            // The faster build is the catalog's pinned file; an improved file is the latest upstream.
            let url = update.kind == .faster ? model.downloadURL : model.latestURL
            files = [ModelDownloadItem(url: url, fileName: "\(model.id).update.gguf", size: update.sizeBytes, sha256: update.sha256 ?? model.file.sha256)]
        } else {
            files = model.downloadItems
        }
        let items = files.map { ModelDownloader.Item(url: Self.debugSource($0.url), dest: Paths.models.appendingPathComponent($0.fileName), size: $0.size, sha256: $0.sha256) }
        let size = files.reduce(0) { $0 + $1.size }
        let sha = files[0].sha256
        let fileName = files[0].fileName
        let have = ModelDownloader.bytesOnDisk(items)
        let free = Self.debugFreeDisk ?? HardwareInfo.freeDiskBytes()
        if let needed = DownloadSpace.shortfall(size: size, have: have, free: free) {
            // Not enough room: say how much is missing and, for a model, name a lighter one that fits.
            let other = vision || update != nil ? nil : smallerOption(than: model, free: free)
            download = .failed(modelId: modelId, message: DownloadSpace.message(needed: needed, free: free, smaller: other), isVision: vision)
            return
        }
        let base = DownloadProgress(modelId: modelId, received: have, total: size, bytesPerSec: 0, isUpdate: update != nil, isVision: vision)
        download = .downloading(base)
        let d = ModelDownloader(items: items, onProgress: { [weak self] p in
            Task { @MainActor in
                guard let self, case .downloading(var cur) = self.download, cur.modelId == modelId else { return }
                cur.received = p.received
                cur.bytesPerSec = p.bytesPerSec
                self.download = .downloading(cur)
            }
        }, onVerifying: { [weak self] in
            Task { @MainActor in
                guard let self, var cur = self.download.progress, cur.modelId == modelId else { return }
                cur.received = cur.total
                self.download = .verifying(cur)
            }
        })
        downloader = d
        // Keep the Mac awake while a multi-gigabyte download runs (the display may still sleep).
        let activity = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated], reason: "Downloading Tarn’s AI model")
        downloadTask = Task {
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                try await d.run()
                if vision {
                    if let i = installed.firstIndex(where: { $0.id == model.id }) {
                        installed[i].visionFileName = fileName
                        persistInstalled()
                    }
                    download = .idle
                } else if await finishInstall(model, fileName: fileName, sha: sha, size: size, isUpdate: update != nil,
                                              parts: files.count > 1 ? files.map(\.fileName) : nil) {
                    download = .idle
                    ensureVisionAddOn()
                }
            } catch let e as DownloadError where e.kind == .cancelled {
                if let p = download.progress, p.modelId == modelId {
                    download = .paused(DownloadProgress(modelId: modelId, received: p.received, total: p.total, bytesPerSec: 0, isUpdate: p.isUpdate, isVision: p.isVision))
                }
            } catch {
                download = .failed(modelId: modelId, message: error.localizedDescription, isVision: vision)
            }
            if downloader === d { downloader = nil }
        }
    }

    /// A lighter choice from the menu that fits the free space, or is already downloaded.
    private func smallerOption(than model: CatalogModel, free: Int64) -> DownloadSpace.Option? {
        for tier in [Tier.recommended, .lighter] {
            guard let p = picks.pick(tier), p.model.id != model.id, p.model.file.size < model.file.size else { continue }
            let here = isInstalled(p.model.id)
            if here || p.model.file.size + 500_000_000 <= free {
                return DownloadSpace.Option(label: Fmt.tierLabel(tier, p), sizeBytes: p.model.file.size, installed: here)
            }
        }
        return nil
    }

    /// False when an update's new file could not be put in place; the old one is kept and in use.
    @discardableResult
    private func finishInstall(_ model: CatalogModel, fileName: String, sha: String, size: Int64, isUpdate: Bool, parts: [String]? = nil) async -> Bool {
        var finalName = fileName
        let previous = installed.first { $0.id == model.id }
        if isUpdate {
            // The new file is downloaded and its hash checked. The engine lets go of the old one,
            // the new one takes its name, and only then is the old one gone (ModelSwap). An answer
            // being written finishes first.
            while answeringForeground { try? await Task.sleep(for: .milliseconds(500)) }
            if engineState.modelId == model.id { await engine.stop() }
            finalName = "\(model.id).gguf"
            do {
                try ModelSwap.replace(in: Paths.models, newName: fileName, finalName: finalName, oldName: previous?.fileName)
            } catch {
                download = .failed(modelId: model.id, message: "Tarn couldn’t put the new model file in place. Your current one still works.")
                if model.id == activeModelId { Task { try? await ensureEngine() } }
                return false
            }
            updates.removeAll { $0.modelId == model.id && ($0.kind == .file || $0.kind == .faster) }
        }
        installed.removeAll { $0.id == model.id }
        var record = InstalledModel(id: model.id, fileName: finalName, sha256: sha, size: size, installedAt: Date(), partFileNames: parts)
        // An updated file keeps the image add-on that is already here.
        if isUpdate { record.visionFileName = previous?.visionFileName }
        // Every file Tarn installs now for a model with heads has them: the catalog's file, its
        // faster build, or an improved copy from the same place.
        if model.mtp != nil { record.mtpHeads = true }
        installed.append(record)
        persistInstalled()
        // A replacement finished: remove the model it replaces (unless it's still the lighter pick).
        if let repl = updates.first(where: { $0.kind == .replacement && $0.replacementId == model.id }) {
            updates.removeAll { $0 == repl }
            if repl.modelId != picks.lighter?.model.id { removeModel(repl.modelId) }
        }
        if model.id == activeModelId { Task { try? await ensureEngine() } }
        return true
    }

    func pauseDownload() {
        downloader?.cancel()
    }

    func cancelDownload() {
        let id = download.modelId
        downloader?.cancel()
        downloader = nil
        download = .idle
        if let id {
            for suffix in [".gguf.part", ".update.gguf.part", ".mmproj.gguf.part"] {
                try? FileManager.default.removeItem(at: Paths.models.appendingPathComponent(id + suffix))
            }
            // A split model that never finished: its completed parts are of no use alone.
            if !isInstalled(id), let files = Catalog.model(id)?.downloadItems, files.count > 1 {
                for f in files {
                    let url = Paths.models.appendingPathComponent(f.fileName)
                    try? FileManager.default.removeItem(at: url)
                    try? FileManager.default.removeItem(at: url.appendingPathExtension("part"))
                }
            }
        }
    }

    func removeModel(_ id: String) {
        guard let m = installed.first(where: { $0.id == id }) else { return }
        if engineState.modelId == id { Task { await engine.stop() } }
        for f in m.fileNames { try? FileManager.default.removeItem(at: Paths.models.appendingPathComponent(f)) }
        if let v = m.visionFileName { try? FileManager.default.removeItem(at: Paths.models.appendingPathComponent(v)) }
        installed.removeAll { $0.id == id }
        persistInstalled()
    }

    /// Runs on every launch: asks Hugging Face whether each installed file was improved
    /// upstream (comparing SHA-256 from a HEAD request), and offers a replacement when an app
    /// update shipped a catalog that recommends a different model for this Mac. Never looks
    /// for brand-new models on its own.
    func checkModelUpdates() async {
        var found: [ModelUpdate] = []
        let session = URLSession(configuration: .ephemeral, delegate: RedirectBlocker(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        for m in installed {
            // A split model has no single file to compare; it changes only with a catalog update.
            // An older build without faster-answer heads gets the faster build's offer instead.
            guard let model = Catalog.model(m.id), model.file.parts == nil, !FasterBuild.isOlderBuild(m, model: model) else { continue }
            var req = URLRequest(url: model.latestURL, timeoutInterval: 10)
            req.httpMethod = "HEAD"
            guard let (_, res) = try? await session.data(for: req), let http = res as? HTTPURLResponse else { continue }
            let etag = (http.value(forHTTPHeaderField: "x-linked-etag") ?? "").replacingOccurrences(of: "\"", with: "").lowercased()
            let size = Int64(http.value(forHTTPHeaderField: "x-linked-size") ?? "") ?? 0
            if etag.count == 64, etag.allSatisfy(\.isHexDigit), etag != m.sha256, size > 0 {
                found.append(ModelUpdate(modelId: m.id, kind: .file, replacementId: nil, sizeBytes: size, sha256: etag))
            }
        }
        if let rec = picks.recommended?.model, !isInstalled(rec.id),
           let outdated = installed.first(where: { $0.id != picks.lighter?.model.id }) {
            found.append(ModelUpdate(modelId: outdated.id, kind: .replacement, replacementId: rec.id, sizeBytes: rec.file.size, sha256: nil))
        }
        updates = found + fasterOffers()
    }

    func applyUpdate(_ u: ModelUpdate) {
        if u.kind != .replacement { startDownload(u.modelId, isUpdate: true) } else if let r = u.replacementId { startDownload(r) }
    }

    // MARK: Memory

    // MARK: Guardrails

    /// Background machine work waits while this is set (the Files window and Settings say why).
    var backgroundPause: PauseReason?
    @ObservationIgnored let guardMonitor = GuardMonitor()
    @ObservationIgnored private var unloadAfterAnswer = false
    @ObservationIgnored private var unloading = false
    @ObservationIgnored private var foregroundAnswers = 0
    @ObservationIgnored private var memoryEpisodeTold = false

    /// An answer someone is waiting for is being written: a chat, the ⌥⌘ box, a rewrite.
    var answeringForeground: Bool { !runs.isEmpty || foregroundAnswers > 0 }
    func beginAnswer() { foregroundAnswers += 1 }
    func endAnswer() {
        foregroundAnswers = max(0, foregroundAnswers - 1)
        guardMonitor.evaluate()
    }

    @ObservationIgnored private var prewarming = false

    /// Loads the model ahead of a question, so giving memory back early isn't felt: on the first
    /// keystroke in a chat and when the quick bar opens (⌥⌘ has its own, with the image add-on).
    /// Cheap on every keystroke: nothing happens while the model is loaded, loading or being let go,
    /// so it never starts a second load. Never on a window opening alone.
    func prewarm() {
        guard settings.onboarded, !prewarming, !unloading, activeModelId != nil else { return }
        switch engineState {
        case .ready, .starting: return
        case .stopped, .failed: break
        }
        prewarming = true
        #if DEBUG
        if guardMonitor.simulation.active { guardLog("PREWARM") }
        #endif
        Task {
            defer { prewarming = false }
            try? await ensureEngine()
        }
    }

    /// A Tarn window is on screen: not minimised, not hidden. The ⌥⌘ box and notices don't count.
    var hasVisibleWindow: Bool {
        !NSApp.isHidden && NSApp.windows.contains { $0.isVisible && !$0.isMiniaturized && !($0 is NSPanel) && $0.styleMask.contains(.titled) }
    }

    private func startGuardrails() {
        guardMonitor.appSignals = { [weak self] in self?.guardSignals() ?? GuardSignals() }
        guardMonitor.onDecision = { [weak self] d, s in self?.applyGuard(d, s) }
        guardMonitor.start()
        #if DEBUG
        debugSimulateSignals()
        #endif
    }

    private func guardSignals() -> GuardSignals {
        var s = GuardSignals()
        s.answering = answeringForeground
        s.backgroundBusy = afterAnswerJobs > 0 || (files?.busyInBackground ?? false) || speedCheckTask != nil
        s.windowVisible = hasVisibleWindow
        if case .ready = engineState { s.modelLoaded = !unloading }
        s.idleSeconds = engine.idleSeconds
        s.loadSeconds = engine.lastLoadSeconds
        s.roomy = keepsModelLoaded
        s.idleLimitSeconds = Guardrails.idleLimit(minutes: settings.idleUnloadMinutes, roomy: s.roomy)
        s.memoryGuard = settings.memoryGuard
        return s
    }

    private func applyGuard(_ d: GuardDecision, _ s: GuardSignals) {
        #if DEBUG
        logGuard(d, s)
        #endif
        if s.memory == .normal { memoryEpisodeTold = false }
        if backgroundPause != d.pause {
            backgroundPause = d.pause
        }
        if d.cancelBackground { files?.stopBackgroundForMemory() }
        switch d.unload {
        case .now(let why): unloadModel(why)
        case .afterAnswer: unloadAfterAnswer = true
        // Memory came back while the answer was written: keep the model.
        case .none: if unloadAfterAnswer, !s.answering { unloadAfterAnswer = false }
        }
        if d.memoryAlert { showMemoryAlert(critical: s.memory == .critical) }
        maybeTimeSpeedUp(d, s)
    }

    /// Lets go of the model; it loads again on next use.
    private func unloadModel(_ why: GuardDecision.Why) {
        unloadAfterAnswer = false
        guard !unloading, case .ready = engineState else { return }
        unloading = true
        // The alert offers to free the AI's memory; that is done now.
        memoryAlert = nil
        #if DEBUG
        guardLog("UNLOAD reason=\(why.rawValue)")
        #endif
        Task {
            await engine.stop()
            unloading = false
            #if DEBUG
            guardLog("UNLOADED engine=\(engineState)")
            if guardMonitor.simulation.active, UserDefaults.standard.bool(forKey: "TarnSimPrewarm") {
                // Load ahead of use, called as often as keystrokes would: one load only.
                try? await Task.sleep(for: .seconds(2))
                guardMonitor.simulation.memory = .normal
                guardMonitor.memoryChanged()
                let t0 = Date()
                for _ in 0..<5 { prewarm() }
                _ = await waitUntil(120) { if case .ready = engineState { true } else { false } }
                guardLog(String(format: "PREWARMED in %.1fs engine=%@", Date().timeIntervalSince(t0), "\(engineState)"))
                for _ in 0..<5 { prewarm() }
                try? await Task.sleep(for: .seconds(2))
                guardLog("PREWARM-AGAIN-WHILE-LOADED done")
                NSApp.terminate(nil)
            } else if guardMonitor.simulation.active, UserDefaults.standard.bool(forKey: "TarnSimQuit"), UserDefaults.standard.string(forKey: "TarnSimThenAsk") == nil {
                try? await Task.sleep(for: .seconds(4))
                NSApp.terminate(nil)
            }
            #endif
        }
        if why == .memoryCritical, !memoryEpisodeTold {
            memoryEpisodeTold = true
            memoryAlert = nil
            tell(title: "Tarn freed memory", body: "Your Mac was low on memory, so Tarn put its AI away. It comes back when you ask something.")
        }
    }

    /// Once, quietly: in the app when it is in front, otherwise a notification. Then quiet for a while.
    private func tell(title: String, body: String) {
        guard Date() > memoryQuietUntil else { return }
        memoryQuietUntil = Date().addingTimeInterval(30 * 60)
        #if DEBUG
        // Simulated runs never put anything in front of whoever is using the Mac.
        if guardMonitor.simulation.active { guardLog("TELL \(body)"); return }
        #endif
        if NSApp.isActive, hasVisibleWindow { showToast(body) } else { MemoryWatcher.notify(title: title, body: body) }
    }

    /// The existing alert for memory that stays low: free the AI, or switch to the lighter model.
    private func showMemoryAlert(critical: Bool) {
        // Not during a scripted demo recording (-TarnDemo): the take would be ruined.
        guard case .ready(let id, _) = engineState, !engine.likelyAsleep, Date() > memoryQuietUntil, memoryAlert == nil,
              UserDefaults.standard.string(forKey: "TarnDemo") == nil else { return }
        let pick = [picks.recommended, picks.lighter].compactMap { $0 }.first { $0.model.id == id }
        memoryAlert = MemoryAlert(critical: critical, onLighter: picks.lighter == nil || picks.lighter?.model.id == id,
                                  engineGB: pick.map { (Double($0.footprintBytes) / 1e8).rounded() / 10 })
        #if DEBUG
        if guardMonitor.simulation.active { guardLog("ALERT memory"); return }
        #endif
        if !NSApp.isActive {
            MemoryWatcher.notify(title: "Your Mac is running low on memory",
                                 body: memoryAlert?.onLighter == true ? "Tarn’s AI is holding memory you may need. Open Tarn to free it."
                                     : "Switch Tarn to the lighter model to give memory back to your other apps.")
        }
    }

    func dismissMemoryAlert() {
        memoryAlert = nil
        memoryQuietUntil = Date().addingTimeInterval(30 * 60)
    }

    func freeMemory() {
        dismissMemoryAlert()
        Task { await engine.stop() }
    }

    // MARK: Chats

    func openChat(_ id: String?) {
        currentId = id
        current = id.flatMap { store.chats[$0] }
    }

    func newChat() {
        currentId = nil
        current = nil
    }

    private func mutate(_ chatId: String, persist: Bool = true, _ change: (inout Chat) -> Void) {
        guard var chat = store.chats[chatId] else { return }
        change(&chat)
        if persist { store.save(chat) } else { storeInMemory(chat) }
        if currentId == chatId { current = chat }
    }

    private func storeInMemory(_ chat: Chat) {
        // Keep the cache current without hitting the disk on every streamed word.
        store.save(chat, toDisk: false)
    }

    private func refreshSummaries() {
        summaries = store.summaries
        if groups != store.groups { groups = store.groups }
    }

    func renameChat(_ id: String, _ title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        mutate(id) { $0.title = String(t.prefix(200)) }
        refreshSummaries()
    }

    func togglePin(_ id: String) {
        mutate(id) { $0.pinned.toggle() }
        refreshSummaries()
    }

    func deleteChat(_ id: String) {
        stop(id)
        store.delete(id)
        if currentId == id { newChat() }
        refreshSummaries()
    }

    func deleteAllChats() {
        for id in runs.keys { stop(id) }
        store.deleteAll()
        newChat()
        refreshSummaries()
    }

    // MARK: Folders (ChatGroup)

    /// Creates a sidebar folder and, from a chat's menu, files that chat in it.
    func createGroup(_ name: String, moving chatId: String? = nil) {
        let clean = ChatGroup.cleanName(name)
        guard let group = store.createGroup(clean.isEmpty ? "New folder" : clean) else { return }
        if let chatId { store.move(chatId, to: group.id) }
        refreshFolders()
    }

    func renameGroup(_ id: String, _ name: String) {
        store.renameGroup(id, name)
        refreshFolders()
    }

    /// Deletes only the folder; its chats move back to the chat list.
    func deleteGroup(_ id: String) {
        store.deleteGroup(id)
        refreshFolders()
    }

    func setGroupCollapsed(_ id: String, _ collapsed: Bool) {
        store.setGroupCollapsed(id, collapsed)
        if groups != store.groups { groups = store.groups }
    }

    /// nil takes the chat out of its folder.
    func moveChat(_ chatId: String, to groupId: String?) {
        if store.move(chatId, to: groupId) { refreshFolders() }
    }

    /// Drop handler for chats dragged onto a folder. False when none of them could move.
    func moveChats(_ chatIds: [String], to groupId: String) -> Bool {
        var moved = false
        for id in chatIds where store.move(id, to: groupId) { moved = true }
        if moved { refreshFolders() }
        return moved
    }

    /// Folder changes edit chats in the store directly, so the open chat picks up its new folder too.
    /// Applied without animation: the sidebar animating a chat between "Today" and a folder while
    /// other rows change (a new chat, typing, a title) left ghost rows drawn over each other.
    private func refreshFolders() {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            refreshSummaries()
            if let id = currentId, let chat = store.chats[id], chat.groupId != current?.groupId { current = chat }
        }
    }

    func shareFolder() {
        let panel = NSOpenPanel()
        panel.title = "Share a folder with Tarn"
        panel.message = "Tarn can read files in this folder and, with your approval, change them and run commands in it."
        panel.prompt = "Share folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let id: String
        if let current = currentId {
            id = current
        } else {
            // Keep whatever was already typed into the new-chat box.
            id = createChat().id
            drafts[id] = drafts["new"]
            drafts["new"] = ""
        }
        mutate(id) { $0.folder = url.path }
    }

    func stopSharingFolder() {
        guard let id = currentId else { return }
        mutate(id) { $0.folder = nil }
    }

    @discardableResult
    private func createChat() -> Chat {
        let c = store.create()
        currentId = c.id
        current = c
        return c
    }

    func pickAttachments() -> [Attachment] {
        let panel = NSOpenPanel()
        panel.title = "Attach files"
        panel.prompt = "Attach"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return [] }
        return readAttachments(panel.urls)
    }

    func readAttachments(_ urls: [URL]) -> [Attachment] {
        var out: [Attachment] = []
        for u in urls.prefix(10) {
            do { out.append(try Attachments.read(u)) } catch { showToast(error.localizedDescription, error: true) }
        }
        return out
    }

    func send(_ text: String, attachments: [Attachment]) -> Bool {
        guard activeModelId != nil else {
            showToast("Tarn is still setting up its AI. Chat unlocks when the download finishes.", error: true)
            return false
        }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty || !attachments.isEmpty else { return false }
        guard mayWork() else { return false }
        let id = currentId ?? createChat().id
        guard runs[id] == nil else { return false }
        mutate(id) {
            $0.messages.append(Message(id: newId(), role: .user, createdAt: Date(), text: body.isEmpty ? "Please look at the attached file." : String(body.prefix(200_000)),
                                       attachments: attachments.isEmpty ? nil : attachments))
            $0.updatedAt = Date()
        }
        refreshSummaries()
        respond(id)
        return true
    }

    func retry(_ chatId: String) {
        guard runs[chatId] == nil, mayWork() else { return }
        mutate(chatId) { $0.dropTrailingAnswers() }
        respond(chatId)
    }

    func editAndResend(_ chatId: String, messageId: String, text: String) {
        guard runs[chatId] == nil, let i = store.chats[chatId]?.messages.firstIndex(where: { $0.id == messageId && $0.role == .user }), mayWork() else { return }
        mutate(chatId) { $0.edit(at: i, text: text) }
        respond(chatId)
    }

    func stop(_ chatId: String) {
        runs[chatId]?.cancel()
        for (blockId, a) in approvals where a.chatId == chatId {
            approvals[blockId] = nil
            a.resume.resume(returning: .deny)
        }
    }

    func isAnswering(_ chatId: String?) -> Bool { chatId.map { runs[$0] != nil } ?? false }

    /// Any chat is answering (the screen panel won't restart the engine under it).
    var anyAnswering: Bool { !runs.isEmpty }

    /// Adds a finished conversation from elsewhere (the screen panel) and opens it.
    func importChat(_ chat: Chat) {
        store.save(chat)
        refreshSummaries()
        openChat(chat.id)
    }

    /// One more answer served on this Mac (the water counter).
    func countAnswer() {
        update { $0.water.answers += 1; $0.water.ml += Water.mlPerAnswer }
    }

    func approve(_ blockId: String, _ decision: ApprovalDecision) {
        guard let a = approvals.removeValue(forKey: blockId) else { return }
        a.resume.resume(returning: decision)
    }

    /// A card is waiting for this answer (internal for tests and ApprovalAlerts).
    func isAwaitingApproval(_ blockId: String) -> Bool { approvals[blockId] != nil }

    // MARK: Cards while Tarn is in the background

    /// Tarn is the app in front and its chat window can be seen: a card needs no notification.
    var inFrontForCards: Bool {
        NSApp.isActive && !NSApp.isHidden
            && NSApp.windows.contains { Self.isMainWindow($0) && $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) }
    }

    /// Scripted runs and the test host use a fake notification centre that only logs: they never
    /// ask macOS for permission or show anything (ApprovalAlerts).
    static var fakeAlerts: Bool {
        #if DEBUG
        let d = UserDefaults.standard
        return d.bool(forKey: "TarnOffScreen") || d.string(forKey: "TarnFakeNotify") != nil
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        #else
        false
        #endif
    }

    private func startApprovalAlerts() {
        guard approvalAlerts == nil else { return }
        let notifier: ApprovalNotifier
        let attention: AttentionSignals
        var reveal: (String) -> Void = { [weak self] chatId in self?.revealCard(chatId) }
        #if DEBUG
        if Self.fakeAlerts {
            let fake = LoggingApprovalNotifier.fromLaunchArguments { [weak self] in self?.tourLog($0) }
            let dock = LoggingAttention { [weak self] in self?.tourLog($0) }
            debugNotifier = fake
            debugAttention = dock
            notifier = fake
            attention = dock
            // Never brings Tarn in front of whoever is using the Mac: opens the chat and logs.
            reveal = { [weak self] chatId in
                self?.openChat(chatId)
                self?.tourLog("REVEAL \(chatId)")
            }
        } else {
            notifier = SystemApprovalNotifier()
            attention = SystemAttention { [weak self] n in self?.cardsWaitingMark = n }
        }
        #else
        notifier = SystemApprovalNotifier()
        attention = SystemAttention { [weak self] n in self?.cardsWaitingMark = n }
        #endif
        let alerts = ApprovalAlerts(notifier: notifier, attention: attention,
                                    appInFront: { [weak self] in self?.inFrontForCards ?? false },
                                    isWaiting: { [weak self] id in self?.isAwaitingApproval(id) ?? false },
                                    approveOnce: { [weak self] id in self?.approve(id, .once) },
                                    reveal: reveal)
        #if DEBUG
        alerts.log = { [weak self] in self?.tourLog($0) }
        #endif
        alerts.start()
        approvalAlerts = alerts
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.approvalAlerts?.appBecameActive() }
        }
    }

    /// Show in a notification: Tarn comes forward at the chat, scrolled down to the card.
    func revealCard(_ chatId: String) {
        openChat(chatId)
        showMainWindow()
        revealCardRequest += 1
    }

    // MARK: Agent loop

    /// The person's names, kept out of web searches and addresses (WebPrivacy.knownNames).
    private var knownNames: [String] {
        WebPrivacy.knownNames(fullName: NSFullUserName(), shortName: NSUserName(), notes: [settings.aboutYou] + memories.map(\.text))
    }

    @ObservationIgnored private var memoryTermsCache: (key: [String], terms: WebPrivacy.PersonalTerms)?

    /// What Tarn remembers about the person, as words to keep out of searches (empty when
    /// Settings lets searches use it). Read again only when memories or "about you" change.
    private var memoryTerms: WebPrivacy.PersonalTerms {
        guard settings.keepMemoryOutOfSearches else { return WebPrivacy.PersonalTerms() }
        let notes = [settings.aboutYou] + (settings.memoryEnabled ? memories.map(\.text) : [])
        if let c = memoryTermsCache, c.key == notes { return c.terms }
        let terms = WebPrivacy.personalTerms(notes: notes)
        memoryTermsCache = (notes, terms)
        return terms
    }

    /// The tools a chat offers the model (internal for tests).
    func availableTools(_ chat: Chat) -> [Tool] {
        var tools: [Tool] = []
        if settings.webSearch { tools += [WebSearchTool(), FetchPageTool()] }
        if chat.folder != nil { tools += [ListFilesTool(), ReadFileTool(), SearchFilesTool(), WriteFileTool(), EditFileTool(), RunCommandTool()] }
        if !Skills.enabled().isEmpty { tools.append(UseSkillTool()) }
        if settings.memoryEnabled {
            tools.append(RememberTool(save: { [weak self] fact in await self?.rememberFact(fact) ?? "Memory is unavailable." }))
            tools.append(ForgetTool(forget: { [weak self] what in await self?.forgetFacts(what) ?? "Memory is unavailable." }))
            tools.append(SearchPastChatsTool(search: { [weak self] query, chatId in
                await MainActor.run {
                    guard let self else { return "Chat history is unavailable." }
                    return PastChats.search(query, in: Array(self.store.chats.values), excluding: chatId)
                }
            }))
        }
        tools += localApps.tools()
        for c in connectors where c.enabled {
            guard let conn = connections[c.id] else { continue }
            tools += conn.tools.map { ConnectorTool(connection: conn, toolName: $0.name, toolDescription: $0.description, toolSchema: $0.schema) }
        }
        return tools
    }

    private func setMessage(_ chatId: String, _ messageId: String, persist: Bool = false, _ change: (inout Message) -> Void) {
        mutate(chatId, persist: persist) { c in
            if let i = c.messages.firstIndex(where: { $0.id == messageId }) { change(&c.messages[i]) }
        }
    }

    private func respond(_ chatId: String) {
        let messageId = newId()
        mutate(chatId) { $0.messages.append(Message(id: messageId, role: .assistant, createdAt: Date(), status: .streaming)) }
        runs[chatId] = Task { await self.runAgent(chatId: chatId, messageId: messageId) }
    }

    private func runAgent(chatId: String, messageId: String) async {
        var tokens = 0
        var genMs = 0.0
        let started = Date()
        do {
            let needVision = Prompt.needsVision(store.chats[chatId]?.liveMessages ?? [])
            let modelId = try await ensureEngine(needVision: needVision)
            try Task.checkCancellation()
            setMessage(chatId, messageId) { $0.modelId = modelId }
            let model = Catalog.model(modelId)
            let ctx: Int = if case .ready(_, let c) = engineState { c } else { contextFor(modelId) }
            let thinking = model?.thinking == .always || (model?.thinking == .optional && settings.thinking)
            let sampling = (thinking ? model?.thinkingSampling : nil) ?? model?.sampling
            let (maxOutput, budget) = Prompt.budget(contextTokens: ctx)

            // Small models sometimes write the requested document into the chat and forget to save
            // it. When the user asked for a file and none was written, remind the model once.
            var remindedToSave = false, reminderPending = false
            let attachmentChars = Int(Double(ctx) * Prompt.charsPerToken * 0.45)
            for round in 0...Self.maxToolRounds {
                guard var chat = store.chats[chatId] else { return }
                let tools = round < Self.maxToolRounds ? availableTools(chat) : []
                let defs = tools.map(\.definition)
                let toolsLen = (try? JSONSerialization.data(withJSONObject: defs).count) ?? 0
                let toolNames = Set(tools.map(\.name))
                var system = Prompt.system(chat: chat, settings: settings, toolNames: toolNames, skills: Skills.enabled(), memories: memories)
                // Too long for the model's memory: summarize the older part rather than forget it.
                if try await compactIfNeeded(chatId: chatId, messageId: messageId, system: system, toolsLen: toolsLen,
                                             budget: budget, ctx: ctx, attachmentChars: attachmentChars),
                   let updated = store.chats[chatId] {
                    chat = updated
                    system = Prompt.system(chat: chat, settings: settings, toolNames: toolNames, skills: Skills.enabled(), memories: memories)
                }
                let past = chat.liveMessages.filter { !($0.id == messageId && $0.blocks.isEmpty) }
                let history = Prompt.history(past, keepFull: 2, attachmentChars: attachmentChars, timeNotes: true)
                // Last resort when the estimate was off: drop the oldest live turns.
                var messages = Prompt.fit(system: system, history: history, toolsJSONLength: toolsLen, budget: budget)
                if reminderPending {
                    messages.append(["role": "user", "content": "(Note from the app, not the user: you haven’t saved the file yet. Call write_file now with the complete content. Don’t repeat the text in the chat.)"])
                    reminderPending = false
                }

                var calls: [Int: (id: String, name: String, args: String)] = [:]
                var attempt = 0
                while true {
                    var body: [String: Any] = ["model": "tarn", "messages": messages, "stream": true, "max_tokens": maxOutput, "cache_prompt": true]
                    if !defs.isEmpty {
                        body["tools"] = defs
                        body["tool_choice"] = "auto"
                        body["parallel_tool_calls"] = false
                    }
                    if let s = sampling {
                        body["temperature"] = s.temperature
                        body["top_p"] = s.top_p
                        body["top_k"] = s.top_k
                        body["min_p"] = s.min_p
                        if let p = s.presence_penalty { body["presence_penalty"] = p }
                    }
                    if model?.thinking == .optional {
                        var kwargs: [String: Any] = ["enable_thinking": thinking]
                        if thinking, let effort = model?.reasoningEffort { kwargs["reasoning_effort"] = effort }
                        body["chat_template_kwargs"] = kwargs
                    }
                    engine.markActive()
                    #if DEBUG
                    if UserDefaults.standard.bool(forKey: "TarnDumpRequests"), let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys]) {
                        let dir = Paths.data.appendingPathComponent("requests")
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        try? data.write(to: dir.appendingPathComponent(String(format: "%.3f.json", Date().timeIntervalSince1970)))
                    }
                    #endif
                    do {
                        try await streamRound(chatId: chatId, messageId: messageId, body: body, calls: &calls, tokens: &tokens, genMs: &genMs)
                        break
                    } catch LLMError.contextOverflow where attempt == 0 {
                        // The estimate was off: retry once with half the history.
                        attempt += 1
                        var rest = Array(messages.dropFirst())
                        rest = Array(rest.suffix(max(1, rest.count / 2)))
                        while rest.count > 1, rest.first?["role"] as? String != "user" { rest.removeFirst() }
                        messages = [messages[0]] + rest
                    }
                }
                engine.markActive()
                if calls.isEmpty {
                    if !remindedToSave, round < Self.maxToolRounds - 1, let c = store.chats[chatId], Self.askedForFileButNoneSaved(c, messageId) {
                        remindedToSave = true
                        reminderPending = true
                        continue
                    }
                    break
                }
                for key in calls.keys.sorted() {
                    try Task.checkCancellation()
                    guard let call = calls[key] else { continue }
                    await runTool(chatId: chatId, messageId: messageId, tools: tools, call: call)
                    if let c = store.chats[chatId] { store.save(c) }
                }
                try Task.checkCancellation()
            }
            setMessage(chatId, messageId) { $0.status = .done }
            if store.chats[chatId]?.messages.first(where: { $0.id == messageId })?.visibleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                update { $0.water.answers += 1; $0.water.ml += Water.mlPerAnswer }
            }
        } catch {
            let cancelled = Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
            setMessage(chatId, messageId) { m in
                if cancelled {
                    m.status = .stopped
                    for i in m.blocks.indices {
                        if case .tool(var t) = m.blocks[i], t.status == .running || t.status == .awaitingApproval {
                            t.status = .denied
                            t.approval = nil
                            m.blocks[i] = .tool(t)
                        }
                    }
                } else {
                    m.status = .error
                    m.error = error.localizedDescription
                }
            }
        }
        setMessage(chatId, messageId, persist: true) { m in
            m.tokens = tokens
            m.ms = Int(genMs > 0 ? genMs : Date().timeIntervalSince(started) * 1000)
        }
        mutate(chatId) { $0.updatedAt = Date() }
        afterAnswerJobs += 1
        runs[chatId] = nil
        #if DEBUG
        if guardMonitor.simulation.active { guardLog("ANSWER-END status=\(store.chats[chatId]?.messages.last?.status?.rawValue ?? "?") tokens=\(tokens) engine=\(engineState)") }
        #endif
        guardMonitor.evaluate()
        refreshSummaries()
        if store.chats[chatId]?.title == "New chat", store.chats[chatId]?.messages.last?.status == .done { await nameChat(chatId) }
        if store.chats[chatId]?.messages.last?.status == .done { await extractMemories(chatId, messageId) }
        afterAnswerJobs -= 1
    }

    /// Summarizes the chat's older messages when the live part no longer fits. True when a new
    /// summary was stored. Shows "Summarizing earlier messages…" meanwhile. Stop ends it cleanly
    /// and stores nothing.
    private func compactIfNeeded(chatId: String, messageId: String, system: String, toolsLen: Int,
                                 budget: Int, ctx: Int, attachmentChars: Int) async throws -> Bool {
        guard let chat = store.chats[chatId] else { return false }
        let live = chat.liveMessages.filter { !($0.id == messageId && $0.blocks.isEmpty) }
        let fixed = Prompt.estimateTokens([["role": "system", "content": system]]) + Int((Double(toolsLen) / Prompt.charsPerToken).rounded(.up))
        let t0 = Date()
        defer { summarizing.remove(chatId) }
        let modelId = store.chats[chatId]?.messages.first(where: { $0.id == messageId })?.modelId ?? ""
        guard let new = try await Compaction.prepare(
            live: live, previous: chat.compaction, fixedTokens: fixed, budget: budget, contextTokens: ctx, attachmentChars: attachmentChars,
            speed: engineSpeed[modelId] ?? unmeasuredSpeed(modelId),
            willSummarize: { summarizing.insert(chatId) },
            summarize: { [weak self] text in try await self?.summarizeForChat(text) }
        ) else { return false }
        // The chat can't be edited while it answers, but check the cut still points at a message.
        guard store.chats[chatId]?.messages.contains(where: { $0.id == new.throughId }) == true else { return false }
        mutate(chatId) { $0.compaction = new }
        #if DEBUG
        tourLog(String(format: "COMPACT %.1fs through=%d of %d words=%d summary=%@", Date().timeIntervalSince(t0),
                       (store.chats[chatId]?.compactedThrough ?? -1) + 1, store.chats[chatId]?.messages.count ?? 0,
                       new.summary.split(whereSeparator: \.isWhitespace).count, new.summary.replacingOccurrences(of: "\n", with: " ")))
        #else
        _ = t0
        #endif
        return true
    }

    /// Before this model has answered anything long enough to measure: the default reading speed,
    /// and the writing speed estimated for this Mac when there is one.
    private func unmeasuredSpeed(_ modelId: String) -> Compaction.Speed {
        var s = Compaction.defaultSpeed
        let pick = [picks.recommended, picks.lighter, picks.bigger].compactMap { $0 }.first { $0.model.id == modelId }
        if let est = pick?.estTokensPerSec, est > 0 { s.writeTokensPerSecond = est }
        return s
    }

    /// Remembers how fast the engine read and wrote, from requests long enough to be a fair
    /// measure (short ones are dominated by fixed overhead and look slower than they are).
    private func noteSpeed(chatId: String, messageId: String, _ chunk: StreamChunk) {
        guard let modelId = store.chats[chatId]?.messages.first(where: { $0.id == messageId })?.modelId else { return }
        var s = engineSpeed[modelId] ?? unmeasuredSpeed(modelId)
        var changed = false
        if let r = chunk.promptPerSecond, r > 0, (chunk.promptTokens ?? 0) >= 256 { s.readTokensPerSecond = r; changed = true }
        if let w = chunk.predictedPerSecond, w > 0, (chunk.predictedTokens ?? 0) >= 32 { s.writeTokensPerSecond = w; changed = true }
        if changed { engineSpeed[modelId] = s }
    }

    /// One model call that writes the summary: thinking off, not counted by the water counter.
    private func summarizeForChat(_ text: String) async throws -> String? {
        #if DEBUG
        tourLog("SUMMARIZE input=\(text.count) chars leftOut=\(text.contains("[Earlier messages left out]"))")
        #endif
        var last = ""
        for try await all in oneShot(instruction: Compaction.instruction, text: text, maxTokens: Compaction.summaryTokens, counted: false) { last = all }
        try Task.checkCancellation()
        return last
    }

    /// Titles and memory checks still running after answers finished (scripts wait on these).
    private(set) var afterAnswerJobs = 0

    /// True when the user's message asks to save or create a file in the shared folder and this
    /// answer hasn't written one.
    nonisolated static func askedForFileButNoneSaved(_ chat: Chat, _ messageId: String) -> Bool {
        guard chat.folder != nil, let i = chat.messages.firstIndex(where: { $0.id == messageId }),
              let user = chat.messages[..<i].last(where: { $0.role == .user }) else { return false }
        let wrote = chat.messages[i].blocks.contains { if case .tool(let t) = $0 { (t.name == "write_file" || t.name == "edit_file") && t.status == .done } else { false } }
        return !wrote && wantsFile(user.text)
    }

    nonisolated static func wantsFile(_ text: String) -> Bool {
        let t = text.lowercased()
        if t.firstMatch(of: /\.(docx|md|txt|csv|rtf|json|html)\b/) != nil && t.firstMatch(of: /\b(save|create|write|make|export|put)\b/) != nil { return true }
        return t.firstMatch(of: /\b(save|create|write|make|export)\b[^.?!]{0,60}\b(file|doc|docx|document|word|note|notes|list|spreadsheet|csv)\b/) != nil
            && t.firstMatch(of: /\b(save|saving|create|export|file)\b/) != nil
    }

    /// After an answer, quietly saves lasting facts the user shared (like Claude and ChatGPT do).
    /// Skipped when memory is off, when the model already used `remember` this turn, or when the
    /// message has no personal cues.
    private func extractMemories(_ chatId: String, _ messageId: String) async {
        guard settings.memoryEnabled, case .ready(let id, _) = engineState,
              let chat = store.chats[chatId], let answer = chat.messages.first(where: { $0.id == messageId }),
              let user = chat.messages.last(where: { $0.role == .user }) else { return }
        let usedTool = answer.blocks.contains { if case .tool(let t) = $0 { t.name == "remember" } else { false } }
        // The 2B model saves too much noise (measured: 5 wrong saves in 21 test messages), so it only
        // saves facts when it calls `remember` itself.
        let quality = Catalog.model(id)?.quality ?? 0
        guard !usedTool, quality >= 40, MemoryExtraction.worthChecking(user.text) else { return }
        let reply: String?
        if quality >= MemoryExtraction.continuationQuality {
            // Facts saved earlier in this chat are left out of its system prompt (Prompt.savedInChat), so the check is told them here.
            let here = Prompt.savedInChat(chat)
            reply = await continueChat(chatId, instruction: MemoryExtraction.instruction(alreadySaved: memories.map(\.text).filter { here.contains($0) }),
                                       prefill: MemoryExtraction.prefill,
                                       maxTokens: 160, temperature: 0.1, label: "memory").map { MemoryExtraction.prefill + $0 }
        } else {
            reply = await ownPromptMemoryCheck(id: id, userText: user.text)
        }
        guard let reply else { return }
        var saved: [String] = []
        for fact in MemoryExtraction.parse(reply) {
            guard let clean = MemoryStore.normalize(fact) else { continue }
            let r = MemoryStore.adding(clean, to: memories)
            if r.added {
                memories = r.items
                saved.append(clean)
            }
        }
        guard !saved.isEmpty else { return }
        MemoryStore.save(memories)
        setMessage(chatId, messageId, persist: true) { $0.memorySaved = saved }
    }

    /// The memory check with a prompt of its own (models under MemoryExtraction.continuationQuality).
    /// It pushes the chat out of the engine's slot, so the next turn reads the chat again.
    private func ownPromptMemoryCheck(id: String, userText: String) async -> String? {
        var body: [String: Any] = ["model": "tarn", "max_tokens": 160, "temperature": 0.1, "stream": false,
                                   "messages": MemoryExtraction.prompt(userText: userText, known: memories)]
        if Catalog.model(id)?.thinking == .optional { body["chat_template_kwargs"] = ["enable_thinking": false] }
        return try? await LLM.complete(baseURL: engine.baseURL, apiKey: engine.apiKey, body: body)
    }

    /// Streams one model turn into the message, batching UI updates to ~16 per second.
    private func streamRound(chatId: String, messageId: String, body: [String: Any],
                             calls: inout [Int: (id: String, name: String, args: String)], tokens: inout Int, genMs: inout Double) async throws {
        var pendingText = ""
        var pendingThinking = ""
        var thinkingStart: Date?
        var lastFlush = Date()
        func flush() {
            guard !pendingText.isEmpty || !pendingThinking.isEmpty else { return }
            let t = pendingText, th = pendingThinking
            pendingText = ""
            pendingThinking = ""
            let elapsed = thinkingStart.map { Int(Date().timeIntervalSince($0) * 1000) } ?? 0
            setMessage(chatId, messageId) { m in
                if !th.isEmpty {
                    if case .thinking(let old, _) = m.blocks.last { m.blocks[m.blocks.count - 1] = .thinking(text: old + th, ms: elapsed) }
                    else { m.blocks.append(.thinking(text: th, ms: elapsed)) }
                }
                if !t.isEmpty {
                    let raw: String
                    if case .text(let old) = m.blocks.last { raw = old + t; m.blocks.removeLast() } else { raw = t }
                    let clean = Prompt.removeTimeNotes(raw)
                    m.blocks.append(.text(clean))
                    #if DEBUG
                    if clean != raw { tourLog("NOTE removed a copied time note") }
                    #endif
                }
            }
        }
        for try await chunk in LLM.stream(baseURL: engine.baseURL, apiKey: engine.apiKey, body: body) {
            try Task.checkCancellation()
            if let e = chunk.error { throw ToolFailure(e) }
            if let r = chunk.reasoning, !r.isEmpty {
                if thinkingStart == nil { thinkingStart = Date() }
                pendingThinking += r
            }
            if let c = chunk.content, !c.isEmpty {
                if !pendingThinking.isEmpty { flush() }
                pendingText += c
            }
            for d in chunk.toolCalls {
                var c = calls[d.index] ?? (id: "", name: "", args: "")
                if let id = d.id { c.id = id }
                if let n = d.name { c.name += n }
                if let a = d.arguments { c.args += a }
                calls[d.index] = c
            }
            if let n = chunk.predictedTokens { tokens += n; genMs += chunk.predictedMs ?? 0 }
            noteSpeed(chatId: chatId, messageId: messageId, chunk)
            #if DEBUG
            if let n = chunk.promptTokens {
                tourLog(String(format: "READ prompt=%d cached=%d %.2fs", n, chunk.cachedTokens ?? -1, (chunk.promptMs ?? 0) / 1000))
            }
            #endif
            if Date().timeIntervalSince(lastFlush) > 0.06 {
                flush()
                lastFlush = Date()
            }
        }
        flush()
    }

    private func runTool(chatId: String, messageId: String, tools: [Tool], call: (id: String, name: String, args: String)) async {
        let tool = tools.first { $0.name == call.name }
        let blockId = call.id.isEmpty ? "call_\(newId())" : call.id
        var args: [String: Any] = [:]
        var parseError = false
        let raw = call.args.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty {
            if let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] { args = obj } else { parseError = true }
        }
        let ctx = store.chats[chatId].map { ToolContext(chat: $0, names: knownNames, memory: memoryTerms, strictSearch: settings.keepMemoryOutOfSearches) }
        var block = ToolBlock(id: blockId, name: call.name, label: tool.map { t in ctx.map { t.label(args, $0) } ?? t.label(args) } ?? "Tried to use \(call.name)", args: call.args, status: .running)
        func save(_ b: ToolBlock) {
            setMessage(chatId, messageId) { m in
                if let i = m.blocks.lastIndex(where: { if case .tool(let t) = $0 { t.id == b.id } else { false } }) { m.blocks[i] = .tool(b) }
                else { m.blocks.append(.tool(b)) }
            }
        }
        save(block)
        guard let tool else {
            block.status = .error
            block.result = "There is no tool called \"\(call.name)\". Available tools: \(tools.map(\.name).joined(separator: ", "))."
            return save(block)
        }
        if parseError {
            block.status = .error
            block.result = "The arguments were not valid JSON. Call the tool again with a JSON object."
            return save(block)
        }
        guard let ctx else { return }
        // Calendar, Reminders and Notes work out exactly what they will write before the card.
        if let p = tool as? PreparingTool {
            do { args = try await p.prepare(args, ctx) } catch {
                block.status = .error
                block.result = (error as? ToolFailure)?.message ?? "The tool failed: \(error.localizedDescription)"
                #if DEBUG
                debugToolLog(call.name, call.args, nil, block.result)
                #endif
                return save(block)
            }
        }
        #if DEBUG
        debugToolLog(call.name, call.args, tool.approval(args, ctx), nil)
        #endif
        // A card that asks every time can't be waved through for the whole chat.
        if let request = tool.approval(args, ctx), request.mustAsk(allowedInChat: allowedInChat[chatId]?.contains(tool.name) ?? false) {
            block.status = .awaitingApproval
            block.approval = request
            save(block)
            #if DEBUG
            // Scripted test runs (-TarnAutoApprove YES) approve after a short pause so the card is visible.
            let auto = UserDefaults.standard.bool(forKey: "TarnAutoApprove")
            if auto { try? await Task.sleep(for: .seconds(1)) }
            #else
            let auto = false
            #endif
            let decision: ApprovalDecision = auto ? .once : await withCheckedContinuation { c in
                if Task.isCancelled { c.resume(returning: .deny) } else {
                    approvals[blockId] = (chatId, c)
                    // Tarn in the background: a notification (or the Dock) says the work waits.
                    approvalAlerts?.cardWaiting(blockId: blockId, chatId: chatId, request: request)
                }
            }
            approvalAlerts?.answered(blockId)
            block.approval = nil
            if decision == .deny {
                block.status = .denied
                block.result = "The user declined this action."
                return save(block)
            }
            if decision == .chat, request.remembersChat { allowedInChat[chatId, default: []].insert(tool.name) }
            block.status = .running
            save(block)
        }
        do {
            block.result = try await tool.run(args, ctx)
            block.status = .done
        } catch {
            block.status = .error
            block.result = (error as? ToolFailure)?.message ?? "The tool failed: \(error.localizedDescription)"
        }
        #if DEBUG
        debugToolLog(call.name, nil, nil, "\(block.status.rawValue): \(block.result ?? "")")
        #endif
        save(block)
    }

    /// The chat's request as its last turn sent it: the same system text, tools and history, so a
    /// request that adds one turn after it (the title; the memory check on the 9B and up) reads
    /// only that turn and leaves the chat in the engine's single slot. A request with a prompt of
    /// its own pushes the chat out, and the engine's in-memory copy of old prompts (`--cache-ram`)
    /// is too small to keep a chat's saved state (176 MiB for the 4B or 9B at 1,500 tokens), so
    /// the next turn would read the whole chat again. Nil when the engine isn't ready.
    private func continuation(_ chatId: String) -> (messages: [[String: Any]], tools: [[String: Any]])? {
        guard case .ready(_, let ctx) = engineState, let chat = store.chats[chatId] else { return nil }
        let tools = availableTools(chat)
        let defs = tools.map(\.definition)
        let toolsLen = (try? JSONSerialization.data(withJSONObject: defs).count) ?? 0
        let system = Prompt.system(chat: chat, settings: settings, toolNames: Set(tools.map(\.name)), skills: Skills.enabled(), memories: memories)
        let attachmentChars = Int(Double(ctx) * Prompt.charsPerToken * 0.45)
        let history = Prompt.history(chat.liveMessages, keepFull: 2, attachmentChars: attachmentChars, timeNotes: true)
        let budget = Prompt.budget(contextTokens: ctx).budget
        return (Prompt.fit(system: system, history: history, toolsJSONLength: toolsLen, budget: budget), defs)
    }

    /// One short request that continues the chat with an instruction from the app: thinking off,
    /// and the chat's tools listed (so its prompt stays the same) but never called.
    /// `prefill` starts the reply (llama-server continues an assistant message that comes last).
    private func continueChat(_ chatId: String, instruction: String, prefill: String? = nil, maxTokens: Int, temperature: Double, label: String) async -> String? {
        guard case .ready(let id, _) = engineState, let (messages, defs) = continuation(chatId) else { return nil }
        var turn: [[String: Any]] = [["role": "user", "content": instruction]]
        if let prefill { turn.append(["role": "assistant", "content": prefill]) }
        var body: [String: Any] = ["model": "tarn", "max_tokens": maxTokens, "temperature": temperature, "stream": false, "cache_prompt": true,
                                   "messages": messages + turn]
        if !defs.isEmpty {
            // Listed so the prompt stays the chat's own; "none" so the reply can't be a tool call
            // (llama-server keeps them in the prompt: measured, the read stays a few hundred tokens).
            body["tools"] = defs
            body["tool_choice"] = "none"
            body["parallel_tool_calls"] = false
        }
        if Catalog.model(id)?.thinking == .optional { body["chat_template_kwargs"] = ["enable_thinking": false] }
        engine.markActive()
        defer { engine.markActive() }
        #if DEBUG
        let log: (([String: Any]) -> Void)? = { [weak self] t in
            self?.tourLog(String(format: "READ %@ prompt=%d cached=%d %.2fs", label, t["prompt_n"] as? Int ?? -1, t["cache_n"] as? Int ?? -1, (t["prompt_ms"] as? Double ?? 0) / 1000))
        }
        #else
        let log: (([String: Any]) -> Void)? = nil
        #endif
        return try? await LLM.complete(baseURL: engine.baseURL, apiKey: engine.apiKey, body: body, timings: log)
    }

    private func nameChat(_ chatId: String) async {
        guard let first = store.chats[chatId]?.messages.first(where: { $0.role == .user }) else { return }
        var title = String(first.text.split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " ").prefix(60))
        guard case .ready(let id, _) = engineState else { return renameIfNew(chatId, title) }
        let reply: String?
        if (Catalog.model(id)?.quality ?? 0) >= ChatTitle.continuationQuality {
            reply = await continueChat(chatId, instruction: ChatTitle.instruction, maxTokens: 24, temperature: 0.3, label: "title")
        } else {
            var body: [String: Any] = ["model": "tarn", "max_tokens": 24, "temperature": 0.3, "stream": false, "messages": [
                ["role": "system", "content": ChatTitle.ownSystem],
                ["role": "user", "content": "Title for a conversation that starts with:\n\n\(first.text.prefix(1500))"],
            ]]
            if Catalog.model(id)?.thinking == .optional { body["chat_template_kwargs"] = ["enable_thinking": false] }
            reply = try? await LLM.complete(baseURL: engine.baseURL, apiKey: engine.apiKey, body: body)
        }
        if let reply, let clean = ChatTitle.clean(reply) { title = clean }
        renameIfNew(chatId, title)
    }

    private func renameIfNew(_ chatId: String, _ title: String) {
        if store.chats[chatId]?.title == "New chat" { renameChat(chatId, title.isEmpty ? "Untitled chat" : title) }
    }

    // MARK: Connectors

    private func persistConnectors() {
        try? JSONFile.write(connectors, to: Paths.connectors)
    }

    func connect(_ cfg: ConnectorConfig) {
        connections[cfg.id]?.close()
        connections[cfg.id] = nil
        guard cfg.enabled else {
            connectorStatus[cfg.id] = ConnectorStatus(state: .off)
            return
        }
        connectorStatus[cfg.id] = ConnectorStatus(state: .connecting)
        Task {
            do {
                let conn = try MCPConnection(config: cfg)
                try await conn.start()
                connections[cfg.id] = conn
                connectorStatus[cfg.id] = ConnectorStatus(state: .connected, tools: conn.tools.map(\.name))
            } catch {
                connectorStatus[cfg.id] = ConnectorStatus(state: .failed(friendlyConnectorError(error, cfg)))
            }
        }
    }

    func upsertConnector(_ cfg: ConnectorConfig) {
        if let i = connectors.firstIndex(where: { $0.id == cfg.id }) { connectors[i] = cfg } else { connectors.append(cfg) }
        persistConnectors()
        connect(cfg)
    }

    func removeConnector(_ id: String) {
        connections[id]?.close()
        connections[id] = nil
        connectors.removeAll { $0.id == id }
        connectorStatus[id] = nil
        persistConnectors()
    }

    /// Imports servers the user already set up in Claude Desktop.
    func importClaudeConnectors() {
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = json["mcpServers"] as? [String: [String: Any]] else {
            return showToast("Claude Desktop’s connector settings weren’t found on this Mac.", error: true)
        }
        var added = 0
        for (name, s) in servers.sorted(by: { $0.key < $1.key }) where !connectors.contains(where: { $0.name == name }) {
            if let cmd = s["command"] as? String {
                upsertConnector(ConnectorConfig(id: newId(), name: name, kind: .stdio, command: cmd, args: s["args"] as? [String] ?? [], env: s["env"] as? [String: String] ?? [:], enabled: true))
                added += 1
            } else if let url = s["url"] as? String {
                upsertConnector(ConnectorConfig(id: newId(), name: name, kind: .http, url: url, enabled: true))
                added += 1
            }
        }
        showToast(added > 0 ? "Added \(added) connector\(added == 1 ? "" : "s") from Claude Desktop." : "No new connectors found in Claude Desktop.")
    }

    // MARK: Memory

    func rememberFact(_ raw: String) -> String {
        guard settings.memoryEnabled else { return "Memory is switched off in Settings." }
        guard let fact = MemoryStore.normalize(raw) else { return "Not saved: memories can’t contain passwords, card numbers or other secrets." }
        let r = MemoryStore.adding(fact, to: memories)
        guard r.added else { return "Already remembered." }
        memories = r.items
        MemoryStore.save(memories)
        return "Saved to memory."
    }

    func forgetFacts(_ what: String) -> String {
        let r = MemoryStore.removing(matching: what, from: memories)
        guard r.removed > 0 else { return "No saved memory matched “\(what)”." }
        memories = r.items
        MemoryStore.save(memories)
        return "Forgot \(r.removed) memor\(r.removed == 1 ? "y" : "ies")."
    }

    func deleteMemory(_ id: String) {
        memories.removeAll { $0.id == id }
        MemoryStore.save(memories)
    }

    func clearMemories() {
        memories = []
        MemoryStore.save(memories)
    }

    // MARK: Skills

    func refreshSkills() { skills = Skills.list() }

    // MARK: Backup

    func exportBackup() {
        let panel = NSSavePanel()
        panel.title = "Back up Tarn"
        panel.prompt = "Save backup"
        panel.nameFieldStringValue = "Tarn Backup \(Date().formatted(.iso8601.year().month().day())).zip"
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let chats = Array(store.chats.values)
        do {
            try Backup.export(to: url, chats: chats, groups: store.groups, settings: settings, connectors: connectors, memories: memories,
                              ownedBefore: licensing.record.ownedBefore)
            showToast("Saved a backup of \(chats.filter { !$0.messages.isEmpty }.count) chats.")
        } catch {
            showToast("Couldn’t save the backup: \(error.localizedDescription)", error: true)
        }
    }

    /// replace: fresh install (onboarding). merge: from Settings; for chats in both, the newer one wins.
    @discardableResult
    func importBackup(replace: Bool) -> ImportResult? {
        let panel = NSOpenPanel()
        panel.title = "Restore from a Tarn backup"
        panel.prompt = "Restore"
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            let contents = try Backup.read(url)
            if contents.ownedBefore { licensing.noteOwnedBefore() }
            for id in runs.keys { stop(id) }
            if replace { store.deleteAll() }
            var result = ImportResult(skipped: contents.skipped)
            for chat in contents.chats {
                if !replace, let existing = store.chats[chat.id], existing.updatedAt >= chat.updatedAt { result.chats += 1; continue }
                store.save(chat)
                result.chats += 1
            }
            store.importGroups(contents.groups, replace: replace)
            if var s = contents.settings {
                s.onboarded = settings.onboarded
                s.activeTier = settings.activeTier
                if !replace {
                    s.theme = settings.theme
                    s.water = s.water.ml > settings.water.ml ? s.water : settings.water
                }
                settings = s
                saveSettings()
                applyTheme()
            }
            result.skills = Backup.restoreSkills(contents.skillFiles)
            var merged = replace ? [] : memories
            for m in contents.memories.reversed() { merged = MemoryStore.adding(m.text, to: merged).items }
            memories = merged
            MemoryStore.save(memories)
            for a in contents.attachmentFiles {
                try? a.data.write(to: Paths.attachments.appendingPathComponent(a.name))
            }
            // Connectors arrive switched off, so a crafted backup can't start programs on this Mac.
            for var c in contents.connectors where !connectors.contains(where: { $0.id == c.id || $0.name == c.name }) {
                c.enabled = false
                connectors.append(c)
                connectorStatus[c.id] = ConnectorStatus(state: .off)
                result.connectors += 1
            }
            persistConnectors()
            refreshSkills()
            refreshSummaries()
            newChat()
            showToast("Restored \(result.chats) chat\(result.chats == 1 ? "" : "s")\(result.skipped > 0 ? " (\(result.skipped) couldn’t be read)" : "").")
            return result
        } catch {
            showToast(error.localizedDescription, error: true)
            return nil
        }
    }

    // MARK: Quit

    func shutdown() {
        for id in runs.keys { stop(id) }
        engine.killNow()
        for c in connections.values { c.close() }
    }

    #if DEBUG
    /// Test hooks for scripted runs (Debug builds only):
    ///   -TarnAutoSend "question" [-TarnAutoFolder /path]  sends one message once the model is ready.
    ///   -TarnTour YES  walks every screen and asks scripts/dev/tour.sh to screenshot each one.
    ///   -TarnScript steps.json  plays chat steps (see ScriptStep), logging each answer, any
    ///     approval card, the engine's prompt timings (READ) and summaries (COMPACT) to tour.log.
    ///   -TarnOffScreen YES  parks every window off-screen (any Debug run).
    ///   -TarnContextTokens 4096  runs the model with a smaller memory (see contextFor).
    ///   -TarnLicenseFlow <key>  no key, a wrong key, the key, Settings, Remove: a few seconds each,
    ///     logging the license status and the window ids. Use with -TarnLicenseServer and -TarnLicenseProduct.
    ///   -TarnDumpRequests YES  saves each chat request body to <data>/requests.
    ///   -TarnRenderTranscript <dir>  draws a stored chat's summary divider and the summarizing
    ///     status line to PNGs (TranscriptRender), then quits. No model needed.
    private func debugAutomation() {
        let d = UserDefaults.standard
        if let folder = d.string(forKey: "TarnApprovalCheck") {
            Task { await runApprovalCheck(folder) }
            return
        }
        if d.bool(forKey: "TarnTour") {
            Task { await runTour() }
            return
        }
        // -TarnOffScreen YES parks the windows off-screen so a test run doesn't get in the way
        // of whoever is using the Mac (screenshots by window id still work).
        if d.bool(forKey: "TarnOffScreen") {
            NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { note in
                guard let w = note.object as? NSWindow, w.isVisible, w.frame.minX > -9000, !(w is NSPanel), !w.className.contains("StatusBar") else { return }
                w.setFrameOrigin(NSPoint(x: -12000, y: 200))
            }
        }
        if let dir = d.string(forKey: "TarnRenderTranscript") {
            Task {
                try? await Task.sleep(for: .seconds(1))
                if let chat = store.chats.values.first(where: { $0.compaction != nil }) {
                    TranscriptRender.render(model: self, chat: chat, to: dir, log: tourLog)
                } else {
                    tourLog("ERROR no chat with a summary")
                }
                tourLog("DONE")
                NSApp.terminate(nil)
            }
            return
        }
        if let mode = d.string(forKey: "TarnMeasure") {
            Task { await runMeasure(mode) }
            return
        }
        if let key = d.string(forKey: "TarnLicenseFlow") {
            Task { await runLicenseFlow(key) }
            return
        }
        // -TarnRealLocalTest YES: the real Calendar and Reminders, writing only into a "Tarn test"
        // calendar and list that are deleted before quitting (RealLocalTest).
        if RealLocalTest.active, let path = d.string(forKey: "TarnScript") {
            Task {
                guard await RealLocalTest.setUp(localApps, log: tourLog) else {
                    tourLog("DONE")
                    NSApp.terminate(nil)
                    return
                }
                debugBeforeQuit = { [weak self] in
                    guard let self else { return }
                    await RealLocalTest.cleanUp(self.localApps, log: self.tourLog)
                }
                await runScript(path)
            }
            return
        }
        if let mode = d.string(forKey: "TarnFasterFlow") {
            Task { await debugFasterFlow(mode) }
            return
        }
        if let path = d.string(forKey: "TarnScript") {
            Task { await runScript(path) }
            return
        }
        if let mode = d.string(forKey: "TarnDemo") {
            if mode == "screen", let ask = screenAsk {
                Task { await ask.runScreenDemo(model: self, log: { [weak self] in self?.tourLog($0) }, mark: { [weak self] in self?.mark($0) }) }
            } else if mode == "features", let ask = screenAsk {
                Task { await ask.runFeatureDemo(model: self, log: { [weak self] in self?.tourLog($0) }, mark: { [weak self] in self?.mark($0) }) }
            } else {
                Task { await runDemo(mode) }
            }
            return
        }
        if SmartDebug.accessCheck(log: tourLog) { return }
        if SmartDebug.typeCheck(model: self, log: tourLog) { return }
        if SmartDebug.composerProbe(log: tourLog) { return }
        if SmartDebug.fieldProbe(log: tourLog) { return }
        if let talk, talk.debugAutomation(model: self, log: tourLog) { return }
        if let shelf, shelf.debugAutomation(model: self, log: tourLog) { return }
        if let ask = screenAsk, ask.debugAutomation(log: tourLog) { return }
        if let files, files.debugAutomation(log: tourLog) { return }
        guard let text = d.string(forKey: "TarnAutoSend"), settings.onboarded else { return }
        Task {
            try? await Task.sleep(for: .seconds(1))
            if let folder = d.string(forKey: "TarnAutoFolder") {
                let c = createChat()
                mutate(c.id) { $0.folder = folder }
            }
            _ = send(text, attachments: [])
        }
    }

    /// Simulated signals for checking the guardrails in the running app without stressing the Mac:
    ///   -TarnSimMemory normal|warning|critical  -TarnSimFreePercent 4 (free-memory share, 0–100)
    ///   -TarnSimBattery 10 (on battery at 10%)  -TarnSimLowPower YES  -TarnSimNoWindow YES
    ///   -TarnSimAt 3        apply them this many seconds after the model is first ready (else at launch)
    ///   -TarnSimThenAsk "q" after the guardrails unload the model, ask this and log the time to the first word
    ///   -TarnSimQuit YES    quit once the model is unloaded (or the -TarnSimThenAsk answer is done)
    ///   -TarnSimPrewarm YES after the unload, call prewarm() repeatedly, log the reload, quit
    /// Each decision is logged to tour.log as a GUARD line; nothing is shown or notified.
    private func debugSimulateSignals() {
        let d = UserDefaults.standard
        var sim = GuardMonitor.Simulation()
        if let m = d.string(forKey: "TarnSimMemory") { sim.memory = ["normal": .normal, "warning": .warning, "critical": .critical][m] }
        if d.object(forKey: "TarnSimFreePercent") != nil { sim.freePercent = d.integer(forKey: "TarnSimFreePercent") }
        if d.object(forKey: "TarnSimBattery") != nil { sim.batteryPercent = d.integer(forKey: "TarnSimBattery") }
        if d.object(forKey: "TarnSimLowPower") != nil { sim.lowPower = d.bool(forKey: "TarnSimLowPower") }
        sim.noWindow = d.bool(forKey: "TarnSimNoWindow")
        guard sim.active else { return }
        let at = d.double(forKey: "TarnSimAt")
        let apply = { [weak self] in
            guard let self else { return }
            self.guardLog("SIM memory=\(sim.memory.map { "\($0)" } ?? "real") free=\(sim.freePercent.map { "\($0)%" } ?? "real") battery=\(sim.batteryPercent.map(String.init) ?? "real") lowPower=\(sim.lowPower.map(String.init) ?? "real") noWindow=\(sim.noWindow)")
            self.guardMonitor.simulation = sim
            self.guardMonitor.memoryChanged()
        }
        if at <= 0 { apply() } else {
            Task {
                _ = await waitUntil(300) { if case .ready = engineState { true } else { false } }
                guardLog("READY")
                try? await Task.sleep(for: .seconds(at))
                apply()
            }
        }
        if let question = d.string(forKey: "TarnSimThenAsk") {
            Task {
                _ = await waitUntil(300) { if case .ready = engineState { true } else { false } }
                _ = await waitUntil(300) { engineState == .stopped }
                try? await Task.sleep(for: .seconds(3))
                // The memory is fine again: the person asks something.
                guardMonitor.simulation.memory = .normal
                guardMonitor.memoryChanged()
                newChat()
                let t0 = Date()
                _ = send(question, attachments: [])
                guardLog("ASK \(question)")
                let ok = await waitUntil(300) { !(current?.messages.last?.visibleText.isEmpty ?? true) }
                guardLog(String(format: "FIRST-WORD %.1fs ok=%@ engine=%@", Date().timeIntervalSince(t0), ok.description, "\(engineState)"))
                _ = await waitUntil(300) { !isAnswering(currentId) }
                guardLog("ASK-DONE")
                if d.bool(forKey: "TarnSimQuit") {
                    try? await Task.sleep(for: .seconds(2))
                    NSApp.terminate(nil)
                }
            }
        }
    }

    /// -TarnMeasure warm|cold: memory given back and time to the first word (with scripts that
    /// answer each "MEASURE <name>" line by writing the name to tour.ack).
    ///   warm: load, answer, wait for llama-server's own idle sleep (-TarnIdleSeconds), measure,
    ///         ask again (first word after the sleep), stop the process, measure, ask again.
    ///   cold: with -TarnNoPreload, ask at once (first word from a stopped engine), measure.
    private func runMeasure(_ mode: String) async {
        func measure(_ name: String) async {
            guardLog("MEASURE \(name)")
            let ack = Paths.data.appendingPathComponent("tour.ack")
            _ = await waitUntil(60) { (try? String(contentsOf: ack, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) == name }
        }
        func ask(_ label: String) async {
            newChat()
            let t0 = Date()
            _ = send("Say hello in five words.", attachments: [])
            _ = await waitUntil(600) { !(current?.messages.last?.visibleText.isEmpty ?? true) }
            guardLog(String(format: "FIRST-WORD %@ %.2fs", label, Date().timeIntervalSince(t0)))
            _ = await waitUntil(300) { !isAnswering(currentId) }
        }
        if mode == "cold" {
            try? await Task.sleep(for: .seconds(2))
            await measure("before")
            await ask("cold-start")
            await measure("loaded")
        } else {
            _ = await waitUntil(300) { if case .ready = engineState { true } else { false } }
            await ask("first")
            await measure("loaded")
            let idle = Double(UserDefaults.standard.integer(forKey: "TarnIdleSeconds"))
            _ = await waitUntil(idle + 120) { engine.idleSeconds > idle + 10 }
            await measure("asleep")
            await ask("after-idle-sleep")
            await measure("loaded2")
            await engine.stop()
            try? await Task.sleep(for: .seconds(2))
            await measure("stopped")
            await ask("after-stop")
        }
        guardLog("MEASURE-DONE")
        try? await Task.sleep(for: .seconds(1))
        NSApp.terminate(nil)
    }

    private func guardLog(_ s: String) {
        tourLog(String(format: "%.2f ", Date().timeIntervalSince1970) + s)
    }

    @ObservationIgnored private var lastGuardLine = ""

    /// Logs a GUARD line whenever the signals or the decision change (not on every poll).
    private func logGuard(_ d: GuardDecision, _ s: GuardSignals) {
        guard guardMonitor.simulation.active || UserDefaults.standard.bool(forKey: "TarnGuardLog") else { return }
        let battery = s.onBattery ? "\(s.batteryPercent.map(String.init) ?? "?")%" : "plugged"
        let line = "GUARD memory=\(s.memory)\(s.memory == .normal ? "" : s.memorySeconds >= Guardrails.criticalSeconds ? "(held)" : "(new)") free=\(s.freeMemoryPercent.map { "\($0)%" } ?? "?") battery=\(battery) lowPower=\(s.lowPower) answering=\(s.answering) window=\(s.windowVisible) loaded=\(s.modelLoaded) -> pause=\(d.pause?.rawValue ?? "-") cancel=\(d.cancelBackground) unload=\(d.unload) alert=\(d.memoryAlert)"
        if line != lastGuardLine { lastGuardLine = line; guardLog(line) }
    }

    /// Scripted runs (-TarnScript): each tool call with its arguments, the card and the result.
    @ObservationIgnored private var debugBeforeQuit: (() async -> Void)?
    /// The fake notification centre and Dock of scripted runs (ApprovalAlerts).
    @ObservationIgnored var debugNotifier: LoggingApprovalNotifier?
    @ObservationIgnored var debugAttention: LoggingAttention?

    /// -TarnApprovalCheck <folder> (with -TarnOffScreen YES): cards waiting while Tarn is in the
    /// background, answered through the fake notification centre, through the real runTool path.
    /// With -TarnFakeNotify allowed: two cards, Allow on one, the same Allow again, Show, a card
    /// stopped and its old Allow, a long command. Without it (never asked, not granted): the Dock
    /// and menu bar fallback. Logs CHECK lines to tour.log, then quits.
    private func runApprovalCheck(_ folder: String) async {
        try? await Task.sleep(for: .seconds(1))
        guard let fake = debugNotifier, let dock = debugAttention else {
            tourLog("ERROR no fake notification centre")
            NSApp.terminate(nil)
            return
        }
        let c = createChat()
        mutate(c.id) { $0.folder = folder }
        let messageId = newId()
        mutate(c.id) { $0.messages.append(Message(id: messageId, role: .assistant, createdAt: Date(), status: .streaming)) }
        guard let chat = store.chats[c.id] else { return }
        let tools = availableTools(chat)
        tourLog("TOOLS \(tools.map(\.name).joined(separator: " "))")
        func call(_ id: String, _ name: String, _ args: [String: Any]) -> Task<Void, Never> {
            let json = (try? JSONSerialization.data(withJSONObject: args)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            return Task { await self.runTool(chatId: c.id, messageId: messageId, tools: tools, call: (id, name, json)) }
        }
        func status(_ id: String) -> String {
            store.chats[c.id]?.messages.last?.blocks.compactMap { b -> String? in
                if case .tool(let t) = b, t.id == id { return t.status.rawValue } else { return nil }
            }.first ?? "none"
        }
        func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: URL(fileURLWithPath: folder).appendingPathComponent(name).path) }
        tourLog("CHECK start active=\(NSApp.isActive) inFront=\(inFrontForCards) asked=\(fake.asked)")
        if fake.state != .allowed {
            let a = call("call_f", "write_file", ["path": "f.txt", "content": "fallback"])
            _ = await waitUntil(10) { dock.count == 1 }
            tourLog("CHECK fallback asked=\(fake.asked) posted=\(fake.posted.count) bounces=\(dock.bounces) waiting=\(dock.count) mark=\(cardsWaitingMark)")
            approve("call_f", .once)
            await a.value
            tourLog("CHECK fallback after allow in chat: f=\(status("call_f")) exists=\(exists("f.txt")) waiting=\(dock.count) stopped=\(dock.stopped)")
            tourLog("DONE")
            NSApp.terminate(nil)
            return
        }
        let a = call("call_a", "write_file", ["path": "a.txt", "content": "hello"])
        _ = await waitUntil(10) { fake.posted.count >= 1 }
        let b = call("call_b", "write_file", ["path": "b.txt", "content": "world"])
        _ = await waitUntil(10) { fake.posted.count >= 2 }
        guard fake.posted.count >= 2 else { tourLog("ERROR posted=\(fake.posted.count)"); NSApp.terminate(nil); return }
        let noteA = fake.posted[0], noteB = fake.posted[1]
        tourLog("CHECK posted=\(fake.posted.count) allowA=\(noteA.canAllow) a=\(status("call_a")) b=\(status("call_b"))")
        fake.answer(noteA, .allow)
        await a.value
        tourLog("CHECK after Allow on A: a=\(status("call_a")) aExists=\(exists("a.txt")) b=\(status("call_b")) bExists=\(exists("b.txt")) active=\(NSApp.isActive)")
        fake.answer(noteA, .allow)
        tourLog("CHECK after A's Allow again: b=\(status("call_b")) bExists=\(exists("b.txt"))")
        fake.answer(noteB, .show)
        tourLog("CHECK after Show on B: b=\(status("call_b")) open=\(currentId == c.id)")
        stop(c.id)
        await b.value
        fake.answer(noteB, .allow)
        try? await Task.sleep(for: .milliseconds(300))
        tourLog("CHECK after stop and B's old Allow: b=\(status("call_b")) bExists=\(exists("b.txt")) withdrawn=\(fake.withdrawn.joined(separator: ","))")
        let long = (1...8).map { "echo line \($0)" }.joined(separator: "\n")
        let r = call("call_c", "run_command", ["command": long])
        _ = await waitUntil(10) { fake.posted.count >= 3 }
        if fake.posted.count >= 3 {
            let noteC = fake.posted[2]
            tourLog("CHECK long command allow=\(noteC.canAllow) body=\(noteC.body.replacingOccurrences(of: "\n", with: " / "))")
            fake.answer(noteC, .allow)
            try? await Task.sleep(for: .milliseconds(300))
            tourLog("CHECK after Allow sent to a Show-only note: c=\(status("call_c"))")
        }
        approve("call_c", .deny)
        await r.value
        tourLog("CHECK end c=\(status("call_c")) active=\(NSApp.isActive)")
        tourLog("DONE")
        NSApp.terminate(nil)
    }

    private func debugToolLog(_ name: String, _ args: String?, _ card: ApprovalRequest?, _ result: String?) {
        guard UserDefaults.standard.string(forKey: "TarnScript") != nil else { return }
        if let args { tourLog("TOOL \(name) \(args.replacingOccurrences(of: "\n", with: " "))") }
        if let card { tourLog("CARDTEXT \(card.title) | \(card.detail.replacingOccurrences(of: "\n", with: " | ")) | onlyOnce=\(card.onlyOnce == true)") }
        // Real calendar data never goes into the log: the first line only ("Events for … (3):").
        if let result { tourLog("RESULT \((RealLocalTest.active ? String(result.prefix { $0 != "\n" }) : result.replacingOccurrences(of: "\n", with: " | ")).prefix(700))") }
    }

    private func runLicenseFlow(_ key: String) async {
        func note(_ step: String) async {
            try? await Task.sleep(for: .seconds(2))
            let windows = NSApp.windows.filter { $0.isVisible && !($0 is NSPanel) && $0.frame.height > 200 }
            tourLog("\(step) status=\(licensing.status) problem=\(licensing.problem ?? "none") may=\(licensing.status != .needsKey) windows=\(windows.map(\.windowNumber))")
            try? await Task.sleep(for: .seconds(3))
        }
        await note("START")
        let sent = send("Hello", attachments: [])
        tourLog("SEND accepted=\(sent)")
        await activateLicense("WRONG-KEY")
        await note("WRONG")
        showLicense()
        await note("SETTINGS-NONE")
        await activateLicense(key)
        await note("ACTIVATED")
        await licensing.remove()
        await note("REMOVED")
        tourLog("DONE")
        NSApp.terminate(nil)
    }

    private func tourLog(_ s: String) {
        let url = Paths.data.appendingPathComponent("tour.log")
        let line = Data("\(s)\n".utf8)
        if let h = try? FileHandle(forWritingTo: url) {
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: line)
            try? h.close()
        } else {
            try? line.write(to: url)
        }
    }

    /// Asks the harness for a screenshot and waits until it confirms.
    private func shot(_ name: String, window: String = "main", settle: Double = 1.5) async {
        try? await Task.sleep(for: .seconds(settle))
        tourLog("SHOT \(name) \(window)")
        let ack = Paths.data.appendingPathComponent("tour.ack")
        for _ in 0..<150 {
            if (try? String(contentsOf: ack, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) == name { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func waitUntil(_ timeout: Double, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(300))
        }
        return condition()
    }

    /// Waits for the current answer. A card that appears meanwhile (a web address the model made
    /// up) is logged, left on screen for a moment, then answered with `decision`.
    private func waitForAnswer(_ timeout: Double, decision: ApprovalDecision = .once) async {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end, isAnswering(currentId) {
            if !approvals.isEmpty {
                for m in current?.messages ?? [] {
                    for case .tool(let t) in m.blocks where t.status == .awaitingApproval { tourLog("CARD \(t.approval?.title ?? t.name)") }
                }
                try? await Task.sleep(for: .seconds(1.5))
                for k in approvals.keys { approve(k, decision) }
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    private func tourSend(_ text: String) async {
        let ok = send(text, attachments: [])
        tourLog("INFO sent=\(ok) \(text.prefix(48))")
        try? await Task.sleep(for: .seconds(0.5))
        await waitForAnswer(600)
        if let m = current?.messages.last {
            let tools = m.blocks.compactMap { if case .tool(let t) = $0 { "\(t.name):\(t.status.rawValue)" } else { nil } }
            tourLog("INFO answer status=\(m.status?.rawValue ?? "?") tokens=\(m.tokens ?? 0) ms=\(m.ms ?? 0) tools=\(tools) error=\(m.error ?? "-")")
        }
    }

    struct ScriptStep: Decodable {
        var text: String
        var setTier: String?
        var waitForInstall: Bool?
        var newChat: Bool?
        var attach: [String]?
        var folder: String?
        var thinking: Bool?
        var waitForVision: Bool?
        /// Seconds to keep the window as it is after the answer (for screenshots).
        var hold: Double?
        /// Put this chat in a sidebar folder with this name, creating the folder if needed.
        var intoFolder: String?
        /// Type the text into the message box at a human pace before sending, like the demo.
        var typed: Bool?
        /// Continue this stored chat (by id) instead of starting a new one.
        var openChat: String?
    }

    /// Plays chat steps from a JSON file, logging each answer, then quits (tests the quit path too).
    private func runScript(_ path: String) async {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let steps = try? JSONDecoder().decode([ScriptStep].self, from: data) else {
            tourLog("ERROR bad script"); NSApp.terminate(nil); return
        }
        if activeModelId != nil { _ = await waitUntil(180) { if case .ready = engineState { true } else { false } } }
        for (n, step) in steps.enumerated() {
            if let id = step.openChat { openChat(id) } else if step.newChat ?? true { newChat() }
            if let t = step.thinking { update { $0.thinking = t } }
            if let raw = step.setTier, let tier = Tier(rawValue: raw) {
                let target = picks.pick(tier)?.model.id
                tourLog("INFO tier \(raw) -> \(target ?? "none")")
                setTier(tier)
                if step.waitForInstall == true {
                    let t0 = Date()
                    let ok = await waitUntil(1800) { isInstalled(target) && download.modelId != target }
                    tourLog("INFO installed=\(ok) in \(Int(Date().timeIntervalSince(t0)))s state=\(download)")
                    _ = await waitUntil(240) { if case .ready(let id, _) = engineState { id == target } else { false } }
                    tourLog("INFO engine \(engineState) fit=\(engine.currentConfig?.fitToDevice ?? false)")
                }
            }
            if step.waitForVision == true {
                let ok = await waitUntil(900) { installed.first { $0.id == activeModelId }?.visionFileName != nil }
                tourLog("INFO vision add-on ready=\(ok)")
            }
            if let folder = step.folder {
                let c = createChat()
                mutate(c.id) { $0.folder = folder }
            }
            let files = (step.attach ?? []).compactMap { try? Attachments.read(URL(fileURLWithPath: $0)) }
            if step.typed == true {
                await demoType(step.text)
                drafts[currentId ?? "new"] = ""
            }
            tourLog("STEP \(n + 1): \(step.text.prefix(60))")
            _ = send(step.text, attachments: files)
            try? await Task.sleep(for: .seconds(0.5))
            await waitForAnswer(900, decision: .deny)
            let t0 = Date()
            _ = await waitUntil(120) { afterAnswerJobs == 0 }
            if let m = current?.messages.last {
                let tools = m.blocks.compactMap { if case .tool(let t) = $0 { "\(t.name):\(t.status.rawValue)" } else { nil } }
                let thought = m.blocks.contains { if case .thinking = $0 { true } else { false } }
                tourLog("ANSWER model=\(m.modelId ?? "-") status=\(m.status?.rawValue ?? "?") tools=\(tools) thinking=\(thought) ms=\(m.ms ?? -1) error=\(m.error ?? "-")")
                // Real calendar data never goes into the log: only how long the answer was.
                tourLog(RealLocalTest.active ? "TEXT [real data, \(m.visibleText.count) characters]" : "TEXT \(m.visibleText.replacingOccurrences(of: "\n", with: " ").prefix(500))")
                tourLog(String(format: "AFTER %.1fs saved=%@", Date().timeIntervalSince(t0), (m.memorySaved ?? []).description))
            }
            if let name = step.intoFolder, let id = currentId {
                if let g = groups.first(where: { $0.name == name }) { moveChat(id, to: g.id) } else { createGroup(name, moving: id) }
                tourLog("INFO folder \(name) <- \(current?.title ?? id)")
            }
            if let hold = step.hold {
                tourLog("HOLD \(hold)")
                try? await Task.sleep(for: .seconds(hold))
            }
        }
        tourLog("MEMORIES \(memories.map(\.text))")
        if let c = current { tourLog("CHAT messages=\(c.messages.count) summarizedThrough=\((c.compactedThrough ?? -1) + 1)") }
        await debugBeforeQuit?()
        tourLog("DONE")
        try? await Task.sleep(for: .seconds(1))
        NSApp.terminate(nil)
    }

    // MARK: Launch-video demo (Debug only)

    /// Scene marks use wall-clock time so the editor can line them up with the recording.
    private func mark(_ name: String) {
        tourLog(String(format: "MARK %.3f %@", Date().timeIntervalSince1970, name))
    }

    /// Pins the main window to a fixed frame above other windows so the screen recorder can
    /// capture a known rectangle, and reports that rectangle (top-left origin, points). The window
    /// sits centred between the menu bar and the Dock; `-TarnDemoWindow 1200x750` sets its size.
    private func pinWindowForRecording() {
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 700 }), let screen = w.screen ?? NSScreen.main else { return }
        let wanted = (UserDefaults.standard.string(forKey: "TarnDemoWindow") ?? "1280x800").split(separator: "x").compactMap { Double($0) }
        let size = wanted.count == 2 ? NSSize(width: wanted[0], height: wanted[1]) : NSSize(width: 1280, height: 800)
        let area = screen.visibleFrame
        let origin = NSPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
        w.setFrame(NSRect(origin: origin, size: size), display: true)
        w.level = .floating
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
        let topY = screen.frame.maxY - (origin.y + size.height)
        tourLog(String(format: "RECT %.0f,%.0f,%.0f,%.0f", origin.x - screen.frame.minX, topY, size.width, size.height))
    }

    /// Types text into the message box at a human pace, then sends it.
    private func demoType(_ text: String, cps: Double = 28) async {
        let key = currentId ?? "new"
        drafts[key] = ""
        for ch in text {
            drafts[key, default: ""].append(ch)
            try? await Task.sleep(for: .seconds(1 / cps))
        }
        try? await Task.sleep(for: .seconds(0.5))
    }

    private func demoAsk(_ text: String, attach: [Attachment] = [], scene: String) async {
        await demoType(text)
        mark("\(scene)-send")
        drafts[currentId ?? "new"] = ""
        _ = send(text, attachments: attach)
        try? await Task.sleep(for: .seconds(0.4))
        let before = settings.water.ml
        await waitForAnswer(600)
        mark("\(scene)-done")
        if Water.milestone(from: before, to: settings.water.ml) != nil { mark("levelup") }
        try? await Task.sleep(for: .seconds(2))
    }

    /// The feature video's chat scenes (ScreenAskController.runFeatureDemo), with the made-up
    /// Calendar and Reminders (-TarnFakeLocalApps YES): each request is typed into the box,
    /// sent, the real card is left on screen, then allowed once as a click on Allow once would.
    ///   calendar: "Add dentist next Thursday at 3", then "What's on tomorrow?"
    ///   reminders: "Remind me to call mum tomorrow at 6"
    ///   connectors: the one-time card offering Calendar, Reminders and Notes, for a few seconds
    func demoChatScene(_ scene: String, mark: @escaping (String) -> Void) async -> Bool {
        if scene == "connectors" {
            mark("card")
            localApps.introOpen = true
            try? await Task.sleep(for: .seconds(4.0))
            localApps.introOpen = false
            mark("card-closed")
            try? await Task.sleep(for: .seconds(1.0))
            return true
        }
        let steps = scene == "calendar" ? ["Add dentist next Thursday at 3", "What's on tomorrow?"] : ["Remind me to call mum tomorrow at 6"]
        for (i, text) in steps.enumerated() {
            let n = i + 1
            mark("type\(n)")
            await demoType(text)
            mark("send\(n)")
            drafts[currentId ?? "new"] = ""
            guard send(text, attachments: []) else { tourLog("ERROR SEND \(text)"); return false }
            try? await Task.sleep(for: .milliseconds(400))
            let end = Date().addingTimeInterval(240)
            var carded = false, first = false
            while Date() < end, isAnswering(currentId) {
                if !first, let last = current?.messages.last, last.role == .assistant, !last.visibleText.isEmpty { first = true; mark("first\(n)") }
                if !approvals.isEmpty, !carded {
                    carded = true
                    mark("card\(n)")
                    for m in current?.messages ?? [] {
                        for case .tool(let t) in m.blocks where t.status == .awaitingApproval {
                            tourLog("CARD \(t.approval?.title ?? t.name) | \(t.approval?.detail.replacingOccurrences(of: "\n", with: " / ") ?? "")")
                        }
                    }
                    try? await Task.sleep(for: .seconds(3.4))
                    mark("allow\(n)")
                    for k in approvals.keys { approve(k, .once) }
                }
                try? await Task.sleep(for: .milliseconds(120))
            }
            mark("done\(n)")
            if let last = current?.messages.last {
                for m in current?.messages.suffix(2) ?? [] {
                    for case .tool(let t) in m.blocks { tourLog("TOOL \(t.name) \(t.args.prefix(200)) -> \((t.result ?? "-").prefix(300).replacingOccurrences(of: "\n", with: " / "))") }
                }
                tourLog("TEXT chat\(n) \(last.visibleText.replacingOccurrences(of: "\n", with: " ⏎ "))")
            }
            try? await Task.sleep(for: .seconds(n == steps.count ? 3.5 : 1.5))
        }
        return true
    }

    private func runDemo(_ mode: String) async {
        update { $0.theme = .light }
        try? await Task.sleep(for: .seconds(1.5))
        pinWindowForRecording()
        NSCursor.hide()
        defer { NSCursor.unhide() }
        tourLog("WAIT-RECORDER")
        // The harness starts the screen recorder, then writes "go" to tour.ack.
        let ack = Paths.data.appendingPathComponent("tour.ack")
        _ = await waitUntil(30) { (try? String(contentsOf: ack, encoding: .utf8))?.contains("go") == true }
        try? await Task.sleep(for: .seconds(1))
        if mode == "onboarding" {
            mark("welcome"); try? await Task.sleep(for: .seconds(3.5))
            onboardingStep = 1; mark("origin"); try? await Task.sleep(for: .seconds(3))
            onboardingStep = 2; mark("setup")
            // -TarnDemoSetupSeconds N ends the take after N seconds of live download.
            let limit = UserDefaults.standard.double(forKey: "TarnDemoSetupSeconds")
            let ready = await waitUntil(limit > 0 ? limit : 900) { isInstalled(picks.recommended?.model.id) }
            if ready { mark("ready") }
            try? await Task.sleep(for: .seconds(4))
        } else {
            _ = await waitUntil(180) { if case .ready = engineState { true } else { false } }
            let d = UserDefaults.standard
            func attach(_ key: String) -> [Attachment] { d.string(forKey: key).flatMap { try? Attachments.read(URL(fileURLWithPath: $0)) }.map { [$0] } ?? [] }
            func fileIntoWork() {
                guard let id = currentId else { return }
                if let work = groups.first(where: { $0.name == "Work" }) { moveChat(id, to: work.id) } else { createGroup("Work", moving: id) }
            }
            newChat(); mark("empty"); try? await Task.sleep(for: .seconds(2.5))
            await demoAsk("I'm a product manager at a fintech startup, and I like short answers in bullet points. Remember that.", scene: "memory")
            if let folder = d.string(forKey: "TarnDemoFolder") {
                let prompt = "Turn my meeting notes into a clean summary with decisions and action items with owners, and save it as a Word doc."
                let c = createChat()
                mutate(c.id) { $0.folder = folder }
                try? await Task.sleep(for: .seconds(1))
                await demoType(prompt)
                mark("doc-send")
                drafts[c.id] = ""
                _ = send(prompt, attachments: [])
                _ = await waitUntil(400) { !approvals.isEmpty }
                mark("approval"); try? await Task.sleep(for: .seconds(3.5))
                for k in approvals.keys { approve(k, .once) }
                _ = await waitUntil(300) { !isAnswering(currentId) }
                mark("doc-done"); try? await Task.sleep(for: .seconds(2))
                fileIntoWork()
            }
            newChat()
            await demoAsk("Draft a reply: I'll send them by Thursday 5 pm, and Pune dipped because the store was being renovated in August.", attach: attach("TarnDemoImage"), scene: "email")
            fileIntoWork()
            newChat()
            await demoAsk("I'm about to sign this rental agreement. What should I watch out for? Keep it short.", attach: attach("TarnDemoPDF"), scene: "lease")
            newChat()
            await demoAsk("Find a good beginner 5K plan online and turn it into a simple 3-days-a-week schedule. Keep it short.", scene: "web")
            try? await Task.sleep(for: .seconds(1.5))
            mark("water"); waterOpen = true
            try? await Task.sleep(for: .seconds(7))
            waterOpen = false; mark("water-closed")
            try? await Task.sleep(for: .seconds(2))
        }
        mark("end")
        tourLog("DONE")
        try? await Task.sleep(for: .seconds(1.5))
        NSApp.terminate(nil)
    }

    private func runTour() async {
        update { $0.theme = .light }
        try? await Task.sleep(for: .seconds(1.5))
        if !settings.onboarded {
            await shot("01-welcome")
            onboardingStep = 1
            await shot("02-origin")
            onboardingStep = 2
            await shot("03-setup-start", settle: 5)
            _ = await waitUntil(3600) { (download.progress?.fraction ?? 0) >= 0.4 || isInstalled(picks.recommended?.model.id) }
            await shot("04-setup-downloading", settle: 0.3)
            let ok = await waitUntil(3600) { isInstalled(picks.recommended?.model.id) }
            tourLog("INFO download finished=\(ok) state=\(download)")
            await shot("05-setup-ready")
            finishOnboarding()
        }
        let ready = await waitUntil(180) { if case .ready = engineState { true } else { false } }
        tourLog("INFO engine ready=\(ready) \(engineState)")
        await shot("06-empty-light")
        await tourSend("Plan a relaxed 3-day trip to Jaipur for two people, with a rough budget in rupees.")
        await shot("07-chat-light")
        await tourSend("What's the weather forecast for Delhi this weekend? Search the web.")
        await shot("08-web-search")
        if let imageChat = store.chats.values.first(where: { $0.messages.contains { ($0.attachments ?? []).contains { $0.kind == .image } } }) {
            openChat(imageChat.id)
            await shot("08b-image-chat")
        }

        let folder = Paths.data.appendingPathComponent("demo-folder", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data("Trip: Jaipur, 3 days, 2 people, late November.\n".utf8).write(to: folder.appendingPathComponent("trip.txt"))
        newChat()
        let chat = createChat()
        mutate(chat.id) { $0.folder = folder.path }
        _ = send("Read trip.txt, then create a file called packing-list.md in this folder with a short packing list for that trip.", attachments: [])
        let asked = await waitUntil(300) { !approvals.isEmpty }
        tourLog("INFO approval shown=\(asked)")
        await shot("09-approval")
        for k in approvals.keys { approve(k, .once) }
        _ = await waitUntil(300) { !isAnswering(currentId) }
        tourLog("INFO packing-list written=\(FileManager.default.fileExists(atPath: folder.appendingPathComponent("packing-list.md").path))")
        await shot("10-after-approval")

        memoryAlert = MemoryAlert(critical: false, onLighter: false, engineGB: 6.8)
        await shot("11-memory-alert")
        memoryAlert = nil

        if let first = summaries.last?.id { openChat(first) }
        update { $0.theme = .dark }
        await shot("12-chat-dark")
        newChat()
        await shot("13-empty-dark")

        openSettingsRequest += 1
        settingsTab = "general"
        await shot("14-settings-general-dark", window: "settings")
        settingsTab = "model"
        await shot("15-settings-model-dark", window: "settings")
        settingsTab = "memory"
        await shot("15b-settings-memory-dark", window: "settings")
        update { $0.theme = .light }
        await shot("16-settings-model-light", window: "settings")
        update { $0.theme = .system }
        tourLog("DONE")
        try? await Task.sleep(for: .seconds(1))
        NSApp.terminate(nil)
    }
    #endif
}

/// Stops URLSession from following redirects (HF's resolve endpoint answers HEAD with a 302
/// that carries the file's hash).
final class RedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
