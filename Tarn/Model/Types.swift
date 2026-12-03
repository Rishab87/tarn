import Foundation

// MARK: - Settings

enum Tier: String, Codable, CaseIterable, Identifiable {
    case recommended, lighter, bigger
    var id: String { rawValue }
    var name: String {
        switch self {
        case .recommended: "Recommended"
        case .lighter: "Lighter"
        case .bigger: "Most capable"
        }
    }
    var blurb: String {
        switch self {
        case .recommended: "The best fit for your Mac. Smart, and fast enough to use while you browse."
        case .lighter: "Quicker and lighter on memory. Good for days with heavy apps open."
        case .bigger: "Smarter, but asks more of your Mac than is comfortable. Best with nothing else open."
        }
    }
}

enum ThemeChoice: String, Codable, CaseIterable, Identifiable {
    /// `pixel` is the "Pixel sky" look: dark, with the website's lake scene behind the chat, lit
    /// for the time of day.
    case system, light, dark, pixel
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        case .pixel: "Pixel sky"
        }
    }
}

struct WaterStats: Codable, Equatable {
    var answers: Int = 0
    var ml: Double = 0
}

struct AppSettings: Codable, Equatable {
    var onboarded = false
    var theme: ThemeChoice = .system
    /// Download app updates in the background and install them on the next restart.
    var autoUpdate = true
    var activeTier: Tier = .recommended
    /// "What should Tarn know about you?" Read before every chat.
    var aboutYou = ""
    var webSearch = true
    /// Searches and addresses leave out what Tarn remembers about the person (memories and
    /// "about you") unless they typed it in that chat; places stay in (WebPrivacy.withoutMemory).
    var keepMemoryOutOfSearches = true
    /// Let the model think step by step before answering.
    var thinking = false
    /// Unload the model after this many idle minutes. 0 = never. Left at the default, a Mac
    /// with room for the model keeps it loaded instead (Guardrails.roomy).
    var idleUnloadMinutes = AppSettings.defaultIdleUnloadMinutes
    static let defaultIdleUnloadMinutes = 15
    var memoryGuard = true
    /// Remember facts about the user across chats (stored only on this Mac).
    var memoryEnabled = true
    /// Hold ⌥⌘ anywhere to circle part of the screen and ask about it. On by default: watching
    /// for ⌥⌘ needs no permission, and macOS's one Screen Recording question is asked only after
    /// the person does something (the onboarding practice step, this switch, or their first ⌥⌘),
    /// never by Tarn at launch.
    var screenAsk = true
    /// Set once `turnScreenAskOnOnce` has run. Versions up to 0.2.1 saved `"screenAsk": false` for
    /// everyone who never touched the switch, so the new default alone would reach nobody who
    /// already had Tarn. After the one-time switch-on the saved value is respected.
    var screenAskDefaultApplied = false
    /// Tarn has asked macOS for Screen Recording. macOS shows its dialog only the first time, so
    /// after this "Allow" opens System Settings instead (ScreenRecordingAccess).
    var screenRecordingAsked = false
    /// The one-time "New: ask about anything on your screen" card was shown (ScreenAskIntro).
    var screenAskIntroShown = false
    /// "Paste for me" up to 0.3.0, saved as false for everyone who never touched it. Replaced by
    /// `typeForMe`; kept so older settings files still read.
    var pasteForMe = false
    /// After Tarn writes something for another app, put it there itself: at the cursor, or over
    /// the person's own text when it rewrote that (TextDelivery). It needs macOS's Accessibility
    /// permission and does nothing without it, so the switch is on and the permission decides.
    var typeForMe = true
    /// Tarn has asked macOS for Accessibility. macOS shows its dialog only the first time, so
    /// after this "Allow" opens System Settings instead (AccessibilityAccess).
    var accessibilityAsked = false
    /// The one-time "New: Tarn types and listens" card was shown, or onboarding asked (TypeIntro).
    var typeIntroShown = false
    /// Hold ⌃⌥ in any app and talk: what is said is cleaned up and typed there (TalkController).
    var talk = true
    /// Clean what was said with the AI before typing it (filler words, grammar). Off: typed as said.
    var talkClean = true
    /// The shelf that slides out under the top of the screen while files are dragged (ShelfController).
    var shelf = true
    /// A shortcut that opens Tarn's quick bar from any app. `quickBarShortcut` is modifiers and a
    /// key joined by "+", for example "option+space".
    var quickBar = true
    var quickBarShortcut = "option+space"
    /// A small icon in the menu bar while Tarn is running.
    var menuBarIcon = true
    /// Folders Tarn kept searchable, as paths. Unused since Find was switched off (1 Dec 2026);
    /// kept so settings saved by earlier versions still read.
    var watchedFolders: [String] = []
    /// Rename new screenshots in the watched folders by what is in them. Unused since Find was
    /// switched off (1 Dec 2026): it ran only in Find's watched folders.
    var autoRename = false
    var water = WaterStats()
    /// Models whose faster build the person turned down ("Not now"). Not offered again; Settings
    /// still shows it under the model.
    var fasterBuildDeclined: [String] = []

    init() {}

    // Every field is optional on disk so older or hand-edited files still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        onboarded = (try? c.decode(Bool.self, forKey: .onboarded)) ?? d.onboarded
        theme = (try? c.decode(ThemeChoice.self, forKey: .theme)) ?? d.theme
        autoUpdate = (try? c.decode(Bool.self, forKey: .autoUpdate)) ?? d.autoUpdate
        activeTier = (try? c.decode(Tier.self, forKey: .activeTier)) ?? d.activeTier
        aboutYou = String(((try? c.decode(String.self, forKey: .aboutYou)) ?? d.aboutYou).prefix(4000))
        webSearch = (try? c.decode(Bool.self, forKey: .webSearch)) ?? d.webSearch
        keepMemoryOutOfSearches = (try? c.decode(Bool.self, forKey: .keepMemoryOutOfSearches)) ?? d.keepMemoryOutOfSearches
        thinking = (try? c.decode(Bool.self, forKey: .thinking)) ?? d.thinking
        let idle = (try? c.decode(Int.self, forKey: .idleUnloadMinutes)) ?? d.idleUnloadMinutes
        idleUnloadMinutes = [0, 5, 15, 30, 60].contains(idle) ? idle : d.idleUnloadMinutes
        memoryGuard = (try? c.decode(Bool.self, forKey: .memoryGuard)) ?? d.memoryGuard
        memoryEnabled = (try? c.decode(Bool.self, forKey: .memoryEnabled)) ?? d.memoryEnabled
        screenAsk = (try? c.decode(Bool.self, forKey: .screenAsk)) ?? d.screenAsk
        screenAskDefaultApplied = (try? c.decode(Bool.self, forKey: .screenAskDefaultApplied)) ?? d.screenAskDefaultApplied
        screenRecordingAsked = (try? c.decode(Bool.self, forKey: .screenRecordingAsked)) ?? d.screenRecordingAsked
        screenAskIntroShown = (try? c.decode(Bool.self, forKey: .screenAskIntroShown)) ?? d.screenAskIntroShown
        pasteForMe = (try? c.decode(Bool.self, forKey: .pasteForMe)) ?? d.pasteForMe
        typeForMe = (try? c.decode(Bool.self, forKey: .typeForMe)) ?? d.typeForMe
        accessibilityAsked = (try? c.decode(Bool.self, forKey: .accessibilityAsked)) ?? d.accessibilityAsked
        typeIntroShown = (try? c.decode(Bool.self, forKey: .typeIntroShown)) ?? d.typeIntroShown
        talk = (try? c.decode(Bool.self, forKey: .talk)) ?? d.talk
        talkClean = (try? c.decode(Bool.self, forKey: .talkClean)) ?? d.talkClean
        shelf = (try? c.decode(Bool.self, forKey: .shelf)) ?? d.shelf
        quickBar = (try? c.decode(Bool.self, forKey: .quickBar)) ?? d.quickBar
        quickBarShortcut = (try? c.decode(String.self, forKey: .quickBarShortcut)) ?? d.quickBarShortcut
        menuBarIcon = (try? c.decode(Bool.self, forKey: .menuBarIcon)) ?? d.menuBarIcon
        watchedFolders = (try? c.decode([String].self, forKey: .watchedFolders)) ?? d.watchedFolders
        autoRename = (try? c.decode(Bool.self, forKey: .autoRename)) ?? d.autoRename
        var w = (try? c.decode(WaterStats.self, forKey: .water)) ?? d.water
        if w.answers < 0 || !w.ml.isFinite || w.ml < 0 { w = WaterStats() }
        water = w
        fasterBuildDeclined = (try? c.decode([String].self, forKey: .fasterBuildDeclined)) ?? d.fasterBuildDeclined
    }

    /// The one-time step that brings "Ask about your screen" to people who installed Tarn when it
    /// was off by default: turns it on and marks that it did, so a later "off" stays off. Returns
    /// true when it changed something that needs saving.
    @discardableResult
    mutating func turnScreenAskOnOnce() -> Bool {
        guard !screenAskDefaultApplied else { return false }
        screenAskDefaultApplied = true
        screenAsk = true
        return true
    }
}

// MARK: - Hardware

struct Hardware: Equatable {
    var machineName: String
    var chip: String
    var chipFamily: String?
    var chipVariant: ChipVariant?
    var ramBytes: Int64
    var gpuCores: Int?
    /// What macOS lets the GPU keep resident (Metal's recommendedMaxWorkingSetSize).
    var gpuWorkingSetBytes: Int64?
    var freeDiskBytes: Int64
    var appleSilicon: Bool
    /// Unified memory bandwidth in GB/s from Apple's specs; nil for unknown chips.
    var bandwidthGBs: Double?

    /// This Mac as the model picker sees it: the one place Mac hardware becomes memory pools.
    var profile: HardwareProfile {
        .appleSilicon(ramBytes: ramBytes, gpuWorkingSetBytes: gpuWorkingSetBytes, bandwidthGBs: bandwidthGBs)
    }

    var ramGB: Int { Int((Double(ramBytes) / 1_073_741_824).rounded()) }
    var chipShort: String { chip.replacingOccurrences(of: "Apple ", with: "") }
}

enum ChipVariant: String { case base, pro = "Pro", max = "Max", ultra = "Ultra" }

// MARK: - Models

enum ThinkingMode: String, Codable { case none, optional, always }

struct Sampling: Codable, Equatable {
    var temperature: Double
    var top_p: Double
    var top_k: Int
    var min_p: Double
    var presence_penalty: Double?
}

struct ModelFile: Codable, Equatable {
    let repo: String
    let path: String
    let revision: String
    let size: Int64
    let sha256: String
    /// Hugging Face caps a file at 50 GB, so bigger models come as several numbered files. When
    /// set, `path` is the first part, `size` the total of all parts and `sha256` the first part's.
    var parts: [FilePart]? = nil
}

struct FilePart: Codable, Equatable {
    let path: String
    let size: Int64
    let sha256: String
}

/// One file to fetch for a model, with the name it gets in Tarn's models folder.
struct ModelDownloadItem: Equatable {
    let url: URL
    let fileName: String
    let size: Int64
    let sha256: String
}

struct CatalogModel: Codable, Equatable, Identifiable {
    let id: String
    /// Real model name; shown only under "Details".
    let name: String
    /// Shown in brackets in the picker, e.g. "9B".
    let params: String
    let totalParamsB: Double
    let activeParamsB: Double
    /// Relative quality rank inside the catalog (higher is better).
    let quality: Int
    let file: ModelFile
    /// KV-cache bytes per token of context with q8_0 caches (measured with llama.cpp).
    let kvBytesPerToken: Int64
    /// Fixed runtime buffers beyond weights and KV cache (measured).
    let overheadBytes: Int64
    let maxContext: Int
    let thinking: ThinkingMode
    let license: String
    let licenseUrl: String
    let sampling: Sampling
    let thinkingSampling: Sampling?
    /// Sent with thinking on, for models whose template supports it (Qwen3.8 defaults to "xhigh").
    let reasoningEffort: String?
    /// Vision projector (mmproj) that lets the model read images. Downloaded after the model.
    let vision: ModelFile?
    /// Nobody has run this model with Tarn on real hardware: its memory numbers are estimates.
    /// Never recommended; only offered as "Most capable", and every place that offers it says so.
    var untested: Bool? = nil
    /// The file carries multi-token-prediction heads ("Faster answers", SpeedUp.swift).
    var mtp: MTPSupport? = nil

    var isUntested: Bool { untested ?? false }

    /// The model's files in download order. One for most models; several for split ones, named
    /// the way llama.cpp expects so that loading the first part finds the rest.
    var downloadItems: [ModelDownloadItem] {
        guard let parts = file.parts, parts.count > 1 else {
            return [ModelDownloadItem(url: downloadURL, fileName: "\(id).gguf", size: file.size, sha256: file.sha256)]
        }
        return parts.enumerated().map { i, p in
            ModelDownloadItem(url: URL(string: "https://huggingface.co/\(file.repo)/resolve/\(file.revision)/\(p.path)")!,
                              fileName: String(format: "%@-%05d-of-%05d.gguf", id, i + 1, parts.count), size: p.size, sha256: p.sha256)
        }
    }

    var visionURL: URL? { vision.map { URL(string: "https://huggingface.co/\($0.repo)/resolve/\($0.revision)/\($0.path)")! } }

    var downloadURL: URL { URL(string: "https://huggingface.co/\(file.repo)/resolve/\(file.revision)/\(file.path)")! }
    /// Moving URL used to notice upstream fixes to the same file.
    var latestURL: URL { URL(string: "https://huggingface.co/\(file.repo)/resolve/main/\(file.path)")! }
    var pageURL: URL { URL(string: "https://huggingface.co/\(file.repo)")! }
}

struct ModelPick: Equatable {
    let model: CatalogModel
    let contextTokens: Int
    let footprintBytes: Int64
    let estTokensPerSec: Double?
}

struct Picks: Equatable {
    var recommended: ModelPick?
    var lighter: ModelPick?
    /// A stronger model than this Mac comfortably runs, offered at the user's own risk.
    var bigger: ModelPick? = nil
    var budgetBytes: Int64

    func pick(_ tier: Tier) -> ModelPick? {
        switch tier {
        case .recommended: recommended
        case .lighter: lighter
        case .bigger: bigger
        }
    }
    func tier(of modelId: String?) -> Tier? {
        guard let modelId else { return nil }
        if recommended?.model.id == modelId { return .recommended }
        if lighter?.model.id == modelId { return .lighter }
        if bigger?.model.id == modelId { return .bigger }
        return nil
    }
}

struct InstalledModel: Codable, Equatable {
    let id: String
    var fileName: String
    var sha256: String
    var size: Int64
    var installedAt: Date
    var visionFileName: String? = nil
    /// Every file of a split model, `fileName` first. nil for the usual single-file model.
    var partFileNames: [String]? = nil
    /// The file has multi-token-prediction heads (FasterBuild). nil for files installed before
    /// Tarn recorded it.
    var mtpHeads: Bool? = nil

    /// All model files on disk (without the vision add-on).
    var fileNames: [String] { partFileNames ?? [fileName] }
}

struct DownloadProgress: Equatable {
    let modelId: String
    var received: Int64
    var total: Int64
    var bytesPerSec: Double
    var isUpdate: Bool
    /// The image add-on (vision projector) rather than the model itself.
    var isVision = false
    var fraction: Double { total > 0 ? min(1, Double(received) / Double(total)) : 0 }
}

enum DownloadState: Equatable {
    case idle
    case downloading(DownloadProgress)
    case paused(DownloadProgress)
    case verifying(DownloadProgress)
    case failed(modelId: String, message: String, isVision: Bool = false)

    var modelId: String? {
        switch self {
        case .idle: nil
        case .downloading(let p), .paused(let p), .verifying(let p): p.modelId
        case .failed(let id, _, _): id
        }
    }
    /// True for the image add-on download, which runs in the background after the model.
    var isVision: Bool {
        switch self {
        case .idle: false
        case .downloading(let p), .paused(let p), .verifying(let p): p.isVision
        case .failed(_, _, let v): v
        }
    }
    var progress: DownloadProgress? {
        switch self {
        case .downloading(let p), .paused(let p), .verifying(let p): p
        default: nil
        }
    }
}

struct ModelUpdate: Equatable, Identifiable {
    /// `faster`: the catalog's build of the same model with faster-answer heads (FasterBuild).
    enum Kind: String { case file, replacement, faster }
    let modelId: String
    let kind: Kind
    /// For .replacement: the model the new catalog recommends instead.
    let replacementId: String?
    let sizeBytes: Int64
    let sha256: String?
    var id: String { modelId + kind.rawValue }
}

enum EngineState: Equatable {
    case stopped
    case starting(modelId: String)
    case ready(modelId: String, contextTokens: Int)
    case failed(modelId: String?, message: String)

    var modelId: String? {
        switch self {
        case .stopped: nil
        case .starting(let id), .ready(let id, _): id
        case .failed(let id, _): id
        }
    }
}

// MARK: - Chats

struct Attachment: Codable, Equatable, Identifiable, Hashable {
    enum Kind: String, Codable { case text, pdf, image }
    var id: String
    var name: String
    var kind: Kind
    var size: Int64
    /// Extracted text the model reads (empty for images).
    var text: String
    var truncated: Bool = false
    /// For images: file name inside the attachments folder (a downscaled JPEG).
    var file: String? = nil
}

struct MemoryItem: Codable, Equatable, Identifiable {
    var id: String
    var text: String
    var createdAt: Date
}

enum ToolStatus: String, Codable { case running, awaitingApproval = "awaiting-approval", done, error, denied }

enum ApprovalDecision { case deny, once, chat }

struct ApprovalRequest: Codable, Equatable {
    var title: String
    /// Exactly what will happen: the command, the file and its new contents, the connector call.
    var detail: String
    /// The detail is a document (a Word or Markdown file): show it formatted, not as raw Markdown.
    var rendered: Bool? = nil
    /// Ask every time: no "Allow for this chat" (opening a web address nobody gave Tarn).
    var onlyOnce: Bool? = nil

    /// Whether the card is shown although the person chose "Allow for this chat" for this tool.
    func mustAsk(allowedInChat: Bool) -> Bool { onlyOnce == true || !allowedInChat }
    /// Whether "Allow for this chat" switches the card off for the rest of the chat.
    var remembersChat: Bool { onlyOnce != true }
}

struct ToolBlock: Codable, Equatable {
    var id: String
    var name: String
    /// Past-tense label for the transcript: "Searched the web for …"
    var label: String
    var args: String
    var status: ToolStatus
    var result: String?
    var approval: ApprovalRequest?
}

enum Block: Codable, Equatable {
    case text(String)
    case thinking(text: String, ms: Int)
    case tool(ToolBlock)

    private enum CodingKeys: String, CodingKey { case type, text, ms, tool }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "text": self = .text(try c.decode(String.self, forKey: .text))
        case "thinking": self = .thinking(text: try c.decode(String.self, forKey: .text), ms: (try? c.decode(Int.self, forKey: .ms)) ?? 0)
        case "tool": self = .tool(try c.decode(ToolBlock.self, forKey: .tool))
        default: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown block type")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let t):
            try c.encode("text", forKey: .type)
            try c.encode(t, forKey: .text)
        case .thinking(let t, let ms):
            try c.encode("thinking", forKey: .type)
            try c.encode(t, forKey: .text)
            try c.encode(ms, forKey: .ms)
        case .tool(let b):
            try c.encode("tool", forKey: .type)
            try c.encode(b, forKey: .tool)
        }
    }
}

enum Role: String, Codable { case user, assistant }
enum MessageStatus: String, Codable { case streaming, done, stopped, error }

struct Message: Codable, Equatable, Identifiable {
    var id: String
    var role: Role
    var createdAt: Date
    // user
    var text: String = ""
    var attachments: [Attachment]? = nil
    // assistant
    var blocks: [Block] = []
    var status: MessageStatus? = nil
    var error: String? = nil
    var modelId: String? = nil
    var tokens: Int? = nil
    var ms: Int? = nil
    /// Facts saved to memory after this answer (shown as "Memory updated").
    var memorySaved: [String]? = nil

    var visibleText: String {
        role == .user ? text : blocks.compactMap { if case .text(let t) = $0 { t } else { nil } }.joined(separator: "\n\n")
    }
}

struct Chat: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var pinned: Bool = false
    /// Folder the user shared with Tarn for this chat.
    var folder: String? = nil
    /// The sidebar folder (`ChatGroup`) this chat is filed in. Unrelated to `folder`.
    var groupId: String? = nil
    var messages: [Message] = []
    /// Earlier messages the model now gets as a summary instead of word for word. Every message
    /// stays stored and visible; only what the model is sent changes. Absent in older files.
    var compaction: ChatCompaction? = nil

    var isAnswering: Bool { messages.contains { $0.role == .assistant && $0.status == .streaming } }

    /// Index of the last message the summary covers, or nil when there is none (or it no longer
    /// points at a message).
    var compactedThrough: Int? {
        guard let id = compaction?.throughId else { return nil }
        return messages.firstIndex { $0.id == id }
    }

    /// The messages the model reads word for word: everything after the summarized part.
    var liveMessages: [Message] {
        guard let k = compactedThrough else { return messages }
        return Array(messages[(k + 1)...])
    }

    /// Call before a message at `index` is changed or removed (an edit, a regenerated answer):
    /// if the summary covers it, the summary no longer matches the chat and is dropped.
    mutating func touchMessage(at index: Int) {
        guard compaction != nil else { return }
        guard let k = compactedThrough else { compaction = nil; return }
        if index <= k { compaction = nil }
    }

    /// Removes the answers after the last user message (Try again).
    mutating func dropTrailingAnswers() {
        while messages.last?.role == .assistant {
            touchMessage(at: messages.count - 1)
            messages.removeLast()
        }
    }

    /// Changes a user message and drops everything after it (Edit, then Send).
    mutating func edit(at index: Int, text: String) {
        touchMessage(at: index)
        messages[index].text = text
        messages = Array(messages.prefix(index + 1))
    }

    var preview: String {
        for m in messages.reversed() {
            let t = m.visibleText.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !t.isEmpty { return String(t.prefix(140)) }
        }
        return ""
    }
}

/// A summary of a chat's earlier messages, sent to the model in their place so a long chat keeps
/// what was said without outgrowing the model's memory.
struct ChatCompaction: Codable, Equatable {
    /// The summary text. Empty when the summary could not be written; the cut still moves.
    var summary: String
    /// The id of the last message the summary covers.
    var throughId: String
    var createdAt: Date
}

struct ChatSummary: Equatable, Identifiable {
    var id: String
    var title: String
    var updatedAt: Date
    var pinned: Bool
    var preview: String
    var groupId: String?

    init(_ c: Chat) {
        id = c.id
        title = c.title
        updatedAt = c.updatedAt
        pinned = c.pinned
        preview = c.preview
        groupId = c.groupId
    }
}

/// A sidebar folder that organises chats ("Folders" in the UI). Not to be confused with
/// `Chat.folder`, a folder on disk that the user shares with one chat.
struct ChatGroup: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var createdAt: Date
    /// Folded up in the sidebar; remembered between launches.
    var collapsed = false

    static let maxName = 100

    init(id: String, name: String, createdAt: Date, collapsed: Bool = false) {
        self.id = id; self.name = name; self.createdAt = createdAt; self.collapsed = collapsed
    }

    /// One trimmed line, capped. Empty when nothing usable is left.
    static func cleanName(_ raw: String) -> String {
        let line = raw.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return String(line.prefix(maxName)).trimmingCharacters(in: .whitespaces)
    }

    // Only id and name are required, so older or hand-edited files still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = Self.cleanName(try c.decode(String.self, forKey: .name))
        guard ChatStore.validId(id), !name.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "A folder needs a valid id and a name")
        }
        createdAt = (try? c.decode(Date.self, forKey: .createdAt)) ?? .distantPast
        collapsed = (try? c.decode(Bool.self, forKey: .collapsed)) ?? false
    }
}

// MARK: - Connectors, skills, alerts

struct ConnectorConfig: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case stdio, http }
    var id: String
    var name: String
    var kind: Kind
    var command: String = ""
    var args: [String] = []
    var env: [String: String] = [:]
    var url: String = ""
    var headers: [String: String] = [:]
    var enabled: Bool

    init(id: String, name: String, kind: Kind, command: String = "", args: [String] = [], env: [String: String] = [:],
         url: String = "", headers: [String: String] = [:], enabled: Bool) {
        self.id = id; self.name = name; self.kind = kind; self.command = command; self.args = args
        self.env = env; self.url = url; self.headers = headers; self.enabled = enabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(Kind.self, forKey: .kind)
        command = try c.decodeIfPresent(String.self, forKey: .command) ?? ""
        args = try c.decodeIfPresent([String].self, forKey: .args) ?? []
        env = try c.decodeIfPresent([String: String].self, forKey: .env) ?? [:]
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        headers = try c.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
    }
}

struct ConnectorStatus: Equatable {
    enum State: Equatable { case off, connecting, connected, failed(String) }
    var state: State
    var tools: [String] = []
}

struct Skill: Equatable, Identifiable {
    var name: String
    var description: String
    var builtIn: Bool
    var enabled: Bool
    var dir: URL
    var id: String { name }
}

struct MemoryAlert: Equatable {
    var critical: Bool
    var onLighter: Bool
    var engineGB: Double?
}

struct ImportResult {
    var chats = 0
    var skipped = 0
    var skills = 0
    var connectors = 0
}

func newId() -> String {
    let t = String(Int(Date().timeIntervalSince1970 * 1000), radix: 36)
    var bytes = [UInt8](repeating: 0, count: 6)
    _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
    return t + bytes.map { String(format: "%02x", $0) }.joined()
}
