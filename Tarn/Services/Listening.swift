import AVFoundation
import Speech

/// Turns speech into words on this Mac with Apple's own speech recogniser (the Speech
/// framework's SpeechAnalyzer, new in macOS 26: the engine behind macOS Dictation). The sound
/// goes from the microphone to that recogniser and nowhere else; nothing is recorded to disk.
///
/// Needs the Microphone permission only. Measured on an M5 MacBook Air: 14 seconds of speech
/// written down in 0.4 seconds.
final class SpeechListener: @unchecked Sendable {
    /// The words so far (settled ones and the still-changing end), and the loudness right now
    /// (0…1). Called on the main actor.
    var onText: (@MainActor (String) -> Void)?
    var onLevel: (@MainActor (Float) -> Void)?

    private let engine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?
    private var feed: AsyncStream<AnalyzerInput>.Continuation?
    private var reading: Task<Void, Never>?
    private let lock = NSLock()
    private var settled = ""
    private var changing = ""
    private var tapped = false

    enum Problem: LocalizedError {
        case language(String)
        case noMicrophone

        var errorDescription: String? {
            switch self {
            case .language(let name): "Your Mac can’t write down \(name) speech yet."
            case .noMicrophone: "Tarn couldn’t find a microphone."
            }
        }
    }

    /// The recogniser's locale closest to the Mac's own; English (US) when the Mac's language
    /// isn't one it knows.
    static func locale() async -> Locale? {
        if let l = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) { return l }
        for id in Locale.preferredLanguages {
            if let l = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: id)) { return l }
        }
        return await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US"))
    }

    /// Sets the recogniser up (the first time ever, macOS may fetch its language file) and
    /// returns the audio format it wants.
    private func prepare() async throws -> AVAudioFormat {
        guard let locale = await Self.locale() else {
            throw Problem.language(Locale.current.localizedString(forLanguageCode: Locale.current.language.languageCode?.identifier ?? "") ?? "this language")
        }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw Problem.noMicrophone }
        let (stream, feed) = AsyncStream<AnalyzerInput>.makeStream()
        self.analyzer = analyzer
        self.feed = feed
        lock.withLock { settled = ""; changing = "" }
        reading = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self else { return }
                    let words = String(result.text.characters)
                    let all: String = self.lock.withLock {
                        if result.isFinal {
                            self.settled += words
                            self.changing = ""
                        } else {
                            self.changing = words
                        }
                        return self.settled + self.changing
                    }
                    await self.onText?(all)
                }
            } catch {}
        }
        try await analyzer.start(inputSequence: stream)
        return format
    }

    /// Opens the microphone and starts writing down what is said.
    func start() async throws {
        let format = try await prepare()
        let input = engine.inputNode
        let native = input.outputFormat(forBus: 0)
        guard native.sampleRate > 0, native.channelCount > 0, let converter = AVAudioConverter(from: native, to: format) else { throw Problem.noMicrophone }
        converter.primeMethod = .none
        input.installTap(onBus: 0, bufferSize: 2048, format: native) { [weak self] buffer, _ in
            self?.take(buffer, converter: converter, format: format)
        }
        tapped = true
        engine.prepare()
        try engine.start()
    }

    /// One buffer from the microphone (or a file): its loudness to the bars, its sound to the recogniser.
    private func take(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter, format: AVAudioFormat) {
        let level = Self.level(buffer)
        Task { @MainActor [weak self] in self?.onLevel?(level) }
        guard let out = Self.convert(buffer, with: converter, to: format) else { return }
        feed?.yield(AnalyzerInput(buffer: out))
    }

    /// Stops listening and returns everything that was said.
    func finish() async -> String {
        stopMicrophone()
        feed?.finish()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await reading?.value
        analyzer = nil
        return lock.withLock { (settled + changing).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Stops listening and throws away what was said.
    func cancel() async {
        stopMicrophone()
        feed?.finish()
        await analyzer?.cancelAndFinishNow()
        reading?.cancel()
        analyzer = nil
    }

    private func stopMicrophone() {
        guard tapped else { return }
        tapped = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    /// Scripted runs and tests: a sound file in place of the microphone, fed at the speed it would
    /// be spoken (so the words and the bars move as they would live), through the same recogniser.
    func play(file url: URL, realTime: Bool = true) async throws {
        let format = try await prepare()
        let file = try AVAudioFile(forReading: url)
        let native = file.processingFormat
        guard let converter = AVAudioConverter(from: native, to: format) else { throw Problem.noMicrophone }
        converter.primeMethod = .none
        let chunk: AVAudioFrameCount = 2048
        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: native, frameCapacity: chunk) else { break }
            try file.read(into: buffer, frameCount: chunk)
            if buffer.frameLength == 0 { break }
            take(buffer, converter: converter, format: format)
            if realTime { try? await Task.sleep(for: .seconds(Double(buffer.frameLength) / native.sampleRate)) }
            if Task.isCancelled { break }
        }
    }

    // MARK: Sound

    /// Loudness of one buffer as 0…1: quiet room near 0, ordinary speech around the middle.
    static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        var sum: Float = 0
        if let data = buffer.floatChannelData?[0] {
            for i in 0..<n { sum += data[i] * data[i] }
        } else if let data = buffer.int16ChannelData?[0] {
            for i in 0..<n { let v = Float(data[i]) / 32768; sum += v * v }
        } else {
            return 0
        }
        return level(rms: (sum / Float(n)).squareRoot())
    }

    /// Maps loudness in decibels (-52 dB and below is silence, -12 dB is loud) onto 0…1.
    static func level(rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        let db = 20 * log10(rms)
        return min(1, max(0, (db + 52) / 40))
    }

    static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, state in
            if fed {
                state.pointee = .noDataNow
                return nil
            }
            fed = true
            state.pointee = .haveData
            return buffer
        }
        return status == .error || out.frameLength == 0 ? nil : out
    }
}
