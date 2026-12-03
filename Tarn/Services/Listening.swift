import AVFoundation
import Speech

/// Turns speech into words on this Mac with Apple's own speech recogniser (the Speech
/// framework's SpeechAnalyzer, new in macOS 26: the engine behind macOS Dictation). The sound
/// goes from the microphone to that recogniser and nowhere else; nothing is recorded to disk.
///
/// Needs the Microphone permission only. Measured on an M5 MacBook Air: 14 seconds of speech
/// written down in 0.4 seconds.
///
/// The microphone is the Mac's chosen input, except when that is a Bluetooth headset and the Mac
/// has a microphone of its own: opening a headset's microphone drops its sound to call quality
/// and takes over a second (measured: the first sound arrived 78 ms after opening the Mac's own
/// microphone), so the Mac's own is used instead.
final class SpeechListener: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    /// The words so far (settled ones and the still-changing end), and the loudness right now
    /// (0…1). Called on the main actor.
    var onText: (@MainActor (String) -> Void)?
    var onLevel: (@MainActor (Float) -> Void)?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.tarn.listening", qos: .userInteractive)
    private var analyzer: SpeechAnalyzer?
    private var feed: AsyncStream<AnalyzerInput>.Continuation?
    private var reading: Task<Void, Never>?
    private let lock = NSLock()
    private var settled = ""
    private var changing = ""
    private var running = false
    /// What the recogniser wants, and the converter from whatever the microphone gives.
    private var wanted: AVAudioFormat?
    private var converter: AVAudioConverter?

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

    /// The microphone to listen with (see the note above about Bluetooth headsets).
    static func microphone() -> AVCaptureDevice? {
        let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
        let chosen = AVCaptureDevice.default(for: .audio)
        // Core Audio's transport codes: 'blue' and 'blea' are Bluetooth, 'bltn' is built in.
        let bluetooth: Set<Int32> = [0x626C_7565, 0x626C_6561]
        if let chosen, bluetooth.contains(chosen.transportType), let own = all.first(where: { $0.transportType == 0x626C_746E }) { return own }
        return chosen ?? all.first
    }

    /// Opens the microphone and starts writing down what is said.
    func start() async throws {
        wanted = try await prepare()
        guard let device = Self.microphone(), let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            throw Problem.noMicrophone
        }
        session.addInput(input)
        let output = AVCaptureAudioDataOutput()
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { throw Problem.noMicrophone }
        session.addOutput(output)
        running = true
        // Starting the session waits for the hardware; not on the main thread.
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async {
                self.session.startRunning()
                done.resume()
            }
        }
    }

    /// Sound from the microphone, on the listening queue.
    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = Self.pcm(sample) else { return }
        take(buffer)
    }

    /// One buffer from the microphone (or a file): its loudness to the bars, its sound to the recogniser.
    private func take(_ buffer: AVAudioPCMBuffer) {
        let level = Self.level(buffer)
        Task { @MainActor [weak self] in self?.onLevel?(level) }
        guard let wanted else { return }
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: wanted)
            converter?.primeMethod = .none
        }
        guard let converter, let out = Self.convert(buffer, with: converter, to: wanted) else { return }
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
        guard running else { return }
        running = false
        // The last buffers are already on their way to the recogniser when this returns.
        queue.sync { session.stopRunning() }
    }

    /// Scripted runs and tests: a sound file in place of the microphone, fed at the speed it would
    /// be spoken (so the words and the bars move as they would live), through the same recogniser.
    func play(file url: URL, realTime: Bool = true) async throws {
        wanted = try await prepare()
        let file = try AVAudioFile(forReading: url)
        let native = file.processingFormat
        let chunk: AVAudioFrameCount = 2048
        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: native, frameCapacity: chunk) else { break }
            try file.read(into: buffer, frameCount: chunk)
            if buffer.frameLength == 0 { break }
            queue.sync { take(buffer) }
            if realTime { try? await Task.sleep(for: .seconds(Double(buffer.frameLength) / native.sampleRate)) }
            if Task.isCancelled { break }
        }
    }

    // MARK: Sound

    /// The microphone's sample buffer as an audio buffer.
    static func pcm(_ sample: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = CMSampleBufferGetFormatDescription(sample),
              let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              let format = AVAudioFormat(streamDescription: stream) else { return nil }
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList) == noErr else { return nil }
        return buffer
    }

    /// Loudness of one buffer as 0…1: quiet room near 0, ordinary speech around the middle.
    static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        var sum: Float = 0
        if let data = buffer.floatChannelData?[0] {
            for i in 0..<n { sum += data[i] * data[i] }
        } else if let data = buffer.int16ChannelData?[0] {
            for i in 0..<n { let v = Float(data[i]) / 32768; sum += v * v }
        } else if let data = buffer.int32ChannelData?[0] {
            for i in 0..<n { let v = Float(data[i]) / 2_147_483_648; sum += v * v }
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
