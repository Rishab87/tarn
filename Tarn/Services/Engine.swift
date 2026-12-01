import Darwin
import Foundation

/// Runs llama.cpp's llama-server as a child process bound to 127.0.0.1 on a random port and
/// protected by a random API key, so other apps and web pages on this Mac can't use it.
@MainActor
final class Engine {
    struct Config: Equatable {
        var modelId: String
        var modelPath: URL
        var contextTokens: Int
        var idleSeconds: Int
        /// Vision projector (mmproj); loaded only when a chat contains images.
        var visionPath: URL? = nil
        /// For models bigger than the memory budget: let llama.cpp fit layers to GPU memory.
        var fitToDevice = false
        /// Faster answers (SpeedUp.swift): words guessed ahead with the model's MTP heads; nil is off.
        var draftTokens: Int? = nil
    }

    private(set) var state: EngineState = .stopped {
        didSet { onChange?(state) }
    }
    var onChange: ((EngineState) -> Void)?

    private var process: Process?
    private var config: Config?
    var currentConfig: Config? { config }
    private var starting: Task<Void, Error>?
    private(set) var port = 0
    private(set) var apiKey = ""
    private var lastActive = Date()
    private var stopping = false
    /// How long the last load took, from starting the engine to its first healthy answer; 0 before any load.
    private(set) var lastLoadSeconds: Double = 0

    var baseURL: URL { URL(string: "http://127.0.0.1:\(port)")! }

    func markActive() { lastActive = Date() }

    /// The bundled llama-server's build ("version: 0.8.0-dev (build 11960, …)"), read once. A
    /// different build means the faster-answers timing is done again.
    private(set) lazy var build: String? = Self.readBuild()

    private static func readBuild() -> String? {
        guard let bin = Paths.llamaServer, FileManager.default.isExecutableFile(atPath: bin.path) else { return nil }
        let p = Process()
        p.executableURL = bin
        p.arguments = ["--version"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        return text.split(separator: "\n").first { $0.hasPrefix("version:") }.map { String($0.dropFirst(8)).trimmingCharacters(in: .whitespaces) }
    }

    /// Seconds since the model last did anything.
    var idleSeconds: Double { Date().timeIntervalSince(lastActive) }

    /// llama-server unloads the model after `--sleep-idle-seconds`; this tells whether it probably did.
    /// Tarn leaves that sleep off (0) and stops the process instead (Guardrails); Debug measurements
    /// can still turn it on with -TarnIdleSeconds.
    var likelyAsleep: Bool {
        guard let idle = config?.idleSeconds, idle > 0 else { return false }
        return Date().timeIntervalSince(lastActive) > Double(idle) + 5
    }

    /// Starts the engine with this model, or does nothing if it's already running it.
    func ensure(_ cfg: Config) async throws {
        if let starting, config == cfg { return try await starting.value }
        if process?.isRunning == true, config == cfg, case .ready = state { return }
        await stop()
        config = cfg
        let task = Task { try await self.start(cfg) }
        starting = task
        defer { if config == cfg { starting = nil } }
        try await task.value
    }

    /// llama-server's arguments: bound to 127.0.0.1 with an API key, the model from a local file,
    /// nothing downloaded and no remote workers.
    nonisolated static func arguments(_ cfg: Config, port: Int, apiKey: String) -> [String] {
        var args: [String] = [
            "-m", cfg.modelPath.path,
            "--host", "127.0.0.1",
            "--port", String(port),
            "--api-key", apiKey,
            "-c", String(cfg.contextTokens),
            "-np", "1",
        ]
        // Models over the memory budget let llama.cpp decide how many layers fit on the GPU.
        args += cfg.fitToDevice ? ["--fit", "on"] : ["-ngl", "all", "--fit", "off"]
        args += [
            "-fa", "auto",
            "-ctk", "q8_0",
            "-ctv", "q8_0",
            "--jinja",
            "--reasoning-format", "deepseek",
            "--no-webui",
            // llama-server keeps earlier prompts in RAM for reuse (default up to 8 GiB). Cap it
            // so Tarn stays inside the memory budget it chose for this Mac.
            "--cache-ram", String(ModelFit.promptCacheMiB),
            "--sleep-idle-seconds", cfg.idleSeconds > 0 ? String(cfg.idleSeconds) : "-1",
        ]
        if let vision = cfg.visionPath { args += ["--mmproj", vision.path] }
        if let n = cfg.draftTokens, n > 0 { args += ["--spec-type", "draft-mtp", "--spec-draft-n-max", String(n)] }
        return args
    }

    private func start(_ cfg: Config) async throws {
        guard let bin = Paths.llamaServer, FileManager.default.isExecutableFile(atPath: bin.path) else {
            state = .failed(modelId: cfg.modelId, message: EngineError.missing.localizedDescription)
            throw EngineError.missing
        }
        Self.killStale(binary: bin)
        port = try Self.freePort()
        apiKey = Self.randomKey()
        state = .starting(modelId: cfg.modelId)
        let began = Date()

        let p = Process()
        // A small zsh watchdog runs llama-server and kills it within a second if Tarn goes away
        // for any reason (crash, force quit), so the model's memory is never left behind.
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        let args = Self.arguments(cfg, port: port, apiKey: apiKey)
        p.arguments = ["-f", "-c", Self.watchdog, "tarn-engine", bin.path] + args
        let logURL = Paths.logs.appendingPathComponent("engine.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let log = try FileHandle(forWritingTo: logURL)
        p.standardOutput = log
        p.standardError = log
        p.standardInput = FileHandle.nullDevice
        stopping = false
        p.terminationHandler = { [weak self] proc in
            let status = proc.terminationStatus
            let reason = proc.terminationReason
            Task { @MainActor in
                guard let self, self.process === proc else { return }
                self.process = nil
                try? FileManager.default.removeItem(at: Self.pidFile)
                if !self.stopping {
                    let msg = reason == .uncaughtSignal ? "macOS stopped the AI engine (signal \(status))." : "The AI engine stopped unexpectedly."
                    self.state = .failed(modelId: cfg.modelId, message: msg)
                }
            }
        }
        try p.run()
        process = p
        try? String(p.processIdentifier).write(to: Self.pidFile, atomically: true, encoding: .utf8)

        // Loading a model takes a few seconds; big ones on slow disks can take a minute.
        let deadline = Date().addingTimeInterval(180)
        while Date() < deadline {
            if !p.isRunning {
                let tail = (try? String(contentsOf: logURL, encoding: .utf8)).map { String($0.suffix(4000)) } ?? ""
                let reason = Self.friendlyStartError(tail)
                state = .failed(modelId: cfg.modelId, message: reason)
                throw EngineError.exited(reason)
            }
            if await healthy() {
                lastLoadSeconds = Date().timeIntervalSince(began)
                markActive()
                state = .ready(modelId: cfg.modelId, contextTokens: cfg.contextTokens)
                return
            }
            try await Task.sleep(for: .milliseconds(300))
        }
        await stop()
        state = .failed(modelId: cfg.modelId, message: EngineError.timeout.localizedDescription)
        throw EngineError.timeout
    }

    private func healthy() async -> Bool {
        var req = URLRequest(url: baseURL.appendingPathComponent("health"), timeoutInterval: 2)
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        guard let (_, res) = try? await URLSession.shared.data(for: req) else { return false }
        return (res as? HTTPURLResponse)?.statusCode == 200
    }

    func stop() async {
        starting?.cancel()
        starting = nil
        config = nil
        guard let p = process else {
            if case .failed = state {} else { state = .stopped }
            return
        }
        stopping = true
        let wrapper = p.processIdentifier
        let children = Self.childPIDs(of: wrapper)
        p.terminate() // the watchdog forwards SIGTERM to llama-server
        for _ in 0..<50 where p.isRunning || children.contains(where: { kill($0, 0) == 0 }) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        for c in children where kill(c, 0) == 0 { kill(c, SIGKILL) }
        if p.isRunning { kill(wrapper, SIGKILL) }
        process = nil
        try? FileManager.default.removeItem(at: Self.pidFile)
        state = .stopped
    }

    /// For app termination: must not block, and must not leave llama-server running.
    func killNow() {
        stopping = true
        if let p = process, p.isRunning {
            // Stop llama-server directly, then its watchdog. SIGKILL on the watchdog alone
            // would orphan the engine.
            for c in Self.childPIDs(of: p.processIdentifier) { kill(c, SIGTERM) }
            kill(p.processIdentifier, SIGTERM)
        }
        try? FileManager.default.removeItem(at: Self.pidFile)
    }

    static func childPIDs(of pid: pid_t) -> [pid_t] {
        var buffer = [pid_t](repeating: 0, count: 64)
        let n = proc_listchildpids(pid, &buffer, Int32(buffer.count * MemoryLayout<pid_t>.size))
        return n > 0 ? Array(buffer.prefix(min(Int(n), buffer.count))).filter { $0 > 0 } : []
    }

    /// What the chat shows when the engine can't answer, so each case reads as a sentence.
    enum EngineError: LocalizedError {
        case missing, exited(String), timeout, noPort

        var errorDescription: String? {
            switch self {
            case .missing:
                // Moving or deleting Tarn while it's open takes its engine with it.
                return FileManager.default.fileExists(atPath: Bundle.main.bundlePath)
                    ? "Tarn’s AI engine is missing. Download Tarn again from its website."
                    : "This copy of Tarn was moved or deleted while it was open. Quit Tarn and open it again."
            case .exited(let reason): return reason
            case .timeout: return "The AI took too long to start. Try again."
            case .noPort: return "Tarn couldn’t start its AI engine. Quit Tarn and open it again."
            }
        }
    }

    /// $@ is llama-server and its arguments. Exits with llama-server's status.
    static let watchdog = """
    "$@" &
    child=$!
    trap 'kill -TERM $child 2>/dev/null; wait $child; exit 143' TERM INT HUP
    while kill -0 $PPID 2>/dev/null && kill -0 $child 2>/dev/null; do sleep 1; done
    kill -TERM $child 2>/dev/null
    wait $child
    """

    private static var pidFile: URL { Paths.data.appendingPathComponent("engine.pid") }

    /// If Tarn crashed earlier, its llama-server may still be running and holding memory.
    private static func killStale(binary: URL) {
        defer { try? FileManager.default.removeItem(at: pidFile) }
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8), let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0 else { return }
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-p", String(pid), "-o", "command="]
        let out = Pipe()
        ps.standardOutput = out
        ps.standardError = FileHandle.nullDevice
        guard (try? ps.run()) != nil else { return }
        let cmd = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        ps.waitUntilExit()
        if cmd.contains(binary.path) { kill(pid, SIGTERM) }
    }

    static func freePort() throws -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw EngineError.noPort }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) == 0 && getsockname(fd, $0, &len) == 0 }
        }
        guard bound else { throw EngineError.noPort }
        return Int(UInt16(bigEndian: addr.sin_port))
    }

    static func randomKey() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func friendlyStartError(_ log: String) -> String {
        let l = log.lowercased()
        if l.contains("failed to allocate") || l.contains("out of memory") || l.contains("insufficient memory") {
            return "Your Mac didn’t have enough free memory to load the AI. Close some apps or switch to the lighter model."
        }
        if l.contains("failed to load model") || l.contains("invalid magic") {
            return "The AI model file looks damaged. Delete it in Settings → AI Model and download it again."
        }
        return "The AI engine couldn’t start. Quit Tarn, open it again, and try once more."
    }
}
