import AVFoundation
import Observation
import Speech

// Voice input for the dream editor (3 December 2026): speech becomes text on the phone with the iOS 26 SpeechAnalyzer, so no audio
// is kept or sent and the dream is saved as ordinary text that `organize` reads as it reads typed text. The backend's voice
// source, audio columns and `transcribe` task stay unused; they belong to the wiki's server transcription, which was not chosen.
@Observable
final class Dictation {
    enum Phase { case idle, preparing, listening }
    private(set) var phase = Phase.idle
    var error: String?
    private var base = ""
    private var finalized = ""
    private var show: (String) -> Void = { _ in }
    private let engine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<Void, Never>?

    // `show` receives the text box's whole text: the text before listening began followed by what has been heard so far.
    func start(after text: String, show: @escaping (String) -> Void) async {
        guard phase == .idle else { return }
        phase = .preparing; error = nil
        base = text; finalized = ""; self.show = show
        guard await AVAudioApplication.requestRecordPermission() else { return fail("Microphone access is off. Turn it on for DreamLog in iOS Settings.") }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else { return fail("Voice input is not available in this phone's language.") }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
        var started: SpeechAnalyzer?
        do {
            // The speech model for the language is downloaded once by the system, then shared by every app.
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) { try await request.downloadAndInstall() }
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { return fail("Voice input is not available in this phone's language.") }
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let (stream, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
            results = Task { await self.receive(transcriber) }
            try await analyzer.start(inputSequence: stream)
            started = analyzer
            // Leaving the editor while the model downloads ends preparation; nothing may start listening after that.
            guard phase == .preparing else { input.finish(); await analyzer.cancelAndFinishNow(); return }
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true)
            let microphone = engine.inputNode.outputFormat(forBus: 0)
            engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: microphone, block: Self.feeder(input, from: microphone, to: format))
            self.analyzer = analyzer; self.input = input
            engine.prepare()
            try engine.start()
            phase = .listening
        } catch {
            self.analyzer = nil
            stopAudio()
            if let started { await started.cancelAndFinishNow() }
            results?.cancel()
            fail("Voice input could not start. Try again or type your dream.")
        }
    }

    // Confirm and Keyboard: the words still being recognized are finished and kept.
    func finish() async {
        guard let analyzer else { phase = .idle; return }
        self.analyzer = nil
        stopAudio()
        _ = try? await analyzer.finalizeAndFinishThroughEndOfInput()
        await results?.value
        phase = .idle
    }

    // Cancel: the text box returns to what it held before listening began.
    func cancel() async {
        guard let analyzer else { phase = .idle; return }
        self.analyzer = nil
        stopAudio()
        await analyzer.cancelAndFinishNow()
        results?.cancel()
        await results?.value
        show(base)
        phase = .idle
    }

    private func receive(_ transcriber: SpeechTranscriber) async {
        var volatile = ""
        do {
            for try await result in transcriber.results {
                let text = String(result.text.characters)
                if result.isFinal { finalized += text; volatile = "" } else { volatile = text }
                guard !Task.isCancelled else { return }
                show(joined(finalized + volatile))
            }
        } catch where !Task.isCancelled && phase == .listening {
            analyzer = nil
            stopAudio()
            phase = .idle
            self.error = "Voice input stopped. What was heard is kept."
        } catch {}
    }

    private func joined(_ heard: String) -> String {
        let heard = heard.drop(while: \.isWhitespace)
        return heard.isEmpty || base.last?.isWhitespace ?? true ? base + heard : base + " " + heard
    }

    private func stopAudio() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        input?.finish(); input = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func fail(_ message: String) { error = message; phase = .idle }

    // The tap runs on the audio thread, so its block is made outside the main actor: under the project's default MainActor
    // isolation a block written in a method of this class would assert the main thread and stop the app on the first buffer.
    // The microphone's rate and layout rarely match what the speech model takes, so each buffer is converted first.
    nonisolated private static func feeder(_ input: AsyncStream<AnalyzerInput>.Continuation, from microphone: AVAudioFormat, to model: AVAudioFormat) -> AVAudioNodeTapBlock {
        nonisolated(unsafe) let converter = AVAudioConverter(from: microphone, to: model)
        return { buffer, _ in
            guard let converter, let converted = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: AVAudioFrameCount((Double(buffer.frameLength) * converter.outputFormat.sampleRate / converter.inputFormat.sampleRate).rounded(.up))) else { return }
            nonisolated(unsafe) let buffer = buffer
            nonisolated(unsafe) var supplied = false
            let status = converter.convert(to: converted, error: nil) { _, state in
                if supplied { state.pointee = .noDataNow; return nil }
                supplied = true; state.pointee = .haveData
                return buffer
            }
            if status != .error { input.yield(AnalyzerInput(buffer: converted)) }
        }
    }
}
