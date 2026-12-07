import AVFoundation
import Observation
import Speech
import SwiftUI

// Voice input for the dream editor (3 December 2026): speech becomes text on the phone with the iOS 26 SpeechAnalyzer, so no audio
// is kept or sent and the dream is saved as ordinary text that `organize` reads as it reads typed text. The wiki's server
// transcription (audio upload, `transcribe` task) was not chosen; its columns left the backend with schema version 15.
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

    private typealias Ready = (transcriber: SpeechTranscriber, analyzer: SpeechAnalyzer, format: AVAudioFormat)
    private var ready: Ready?
    private var preparing: Task<Void, Never>?

    // Loading the speech model is the slow part of starting, so a page with a microphone loads it when it appears and again after
    // each use; the press then only opens the microphone (6 December 2026, after a visible lag between press and listening).
    // The permission prompt is left to the first press.
    func prewarm() {
        guard ready == nil, preparing == nil, AVAudioApplication.shared.recordPermission == .granted else { return }
        preparing = Task { ready = try? await Self.prepare().get(); preparing = nil }
    }

    // The failure names its cause: an unsupported language and a refused model download or audio session are different advice.
    private struct Unavailable: Error { let message: String }
    private static func prepare() async -> Result<Ready, Unavailable> {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else { return .failure(Unavailable(message: "Voice input is not available in this phone's language.")) }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
        do {
            // The speech model for the language is downloaded once by the system, then shared by every app.
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) { try await request.downloadAndInstall() }
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { return .failure(Unavailable(message: "Voice input is not available in this phone's language.")) }
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            // Loading the model ahead of the press is only a head start; a refusal here is no reason not to listen.
            try? await analyzer.prepareToAnalyze(in: format)
            try AVAudioSession.sharedInstance().setCategory(.record, mode: .measurement, options: .duckOthers)
            return .success((transcriber, analyzer, format))
        } catch { return .failure(Unavailable(message: "Voice input could not start (\(error.localizedDescription)). Try again or type your dream.")) }
    }

    // `show` receives the text box's whole text: the text before listening began followed by what has been heard so far.
    func start(after text: String, show: @escaping (String) -> Void) async {
        guard phase == .idle else { return }
        phase = .preparing; error = nil
        base = text; finalized = ""; self.show = show
        guard await AVAudioApplication.requestRecordPermission() else { return fail("Microphone access is off. Turn it on for DreamLog in iOS Settings.") }
        await preparing?.value
        if ready == nil {
            switch await Self.prepare() {
            case let .success(prepared): ready = prepared
            case let .failure(reason): return fail(reason.message)
            }
        }
        guard let (transcriber, analyzer, format) = ready else { return fail("Voice input could not start. Try again or type your dream.") }
        ready = nil
        // Leaving the editor while the model downloads ends preparation; nothing may start listening after that.
        guard phase == .preparing else { await analyzer.cancelAndFinishNow(); return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            let (stream, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
            let microphone = engine.inputNode.outputFormat(forBus: 0)
            engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: microphone, block: Self.feeder(input, from: microphone, to: format))
            engine.prepare()
            try engine.start()
            self.analyzer = analyzer; self.input = input
            results = Task { await self.receive(transcriber) }
            // The microphone runs before the analyzer does: the stream keeps the first buffers, so nothing said right after
            // the press is lost, and the page shows listening as soon as sound is being taken in.
            phase = .listening
            try await analyzer.start(inputSequence: stream)
        } catch {
            self.analyzer = nil
            stopAudio()
            await analyzer.cancelAndFinishNow()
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
        prewarm()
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
        prewarm()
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
            self.error = "Voice input stopped (\(error.localizedDescription)). What was heard is kept."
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

// Hold to talk, as in WeChat, shared by Home's microphone and the editor's dock (6 December 2026): pressing starts listening,
// letting go keeps the words, sliding onto the Cancel pill (`cancelZone`) and letting go drops them. A DragGesture from zero
// distance sees the press itself; it takes priority so the page does not scroll under a held finger.
// The finger, the microphone's frame and the overlay's drawing all use the page's own `recordingSpace`: a window-based space
// put the pill lower than its hit zone inside a sheet, whose top sits below the window's (6 December 2026).
let recordingSpace = "recording"

struct HoldToTalk: ViewModifier {
    @Binding var cancelling: Bool
    let cancelZone: CGRect
    let begin: () async -> Void
    let end: (_ cancelled: Bool) async -> Void
    @State private var starting: Task<Void, Never>?
    func body(content: Content) -> some View {
        content.highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(recordingSpace))
            .onChanged { value in
                if starting == nil { starting = Task { await begin() } }
                cancelling = cancelZone.contains(value.location)
            }
            .onEnded { value in
                let cancelled = cancelZone.contains(value.location), started = starting
                starting = nil; cancelling = false
                // The finger may leave while the recognizer is still starting (the permission prompt, for one): the end waits for it.
                Task { await started?.value; await end(cancelled) }
            })
    }
}

extension View {
    func holdToTalk(cancelling: Binding<Bool>, cancelZone: CGRect, begin: @escaping () async -> Void, end: @escaping (_ cancelled: Bool) async -> Void) -> some View {
        modifier(HoldToTalk(cancelling: cancelling, cancelZone: cancelZone, begin: begin, end: end))
    }
}

// The Cancel pill sits a thumb's reach above the held microphone (`frame` in `recordingSpace`).
func cancelZone(above frame: CGRect) -> CGRect { CGRect(x: frame.midX - 80, y: frame.minY - 150, width: 160, height: 56) }

// What is seen while a finger holds a microphone: the page dims, a bubble shows what is being heard (or a waveform where the
// words go straight into a text box), and the Cancel pill waits where the finger can slide; over it the bubble turns red and
// the hint says what letting go does. It is laid over the view that names `recordingSpace`, so its points are that space's;
// only the dim layer spills into the safe areas. The ZStack is the one place the course rules allow one: a dim layer with
// two elements placed over it at given points.
struct RecordingOverlay: View {
    let zone: CGRect
    let cancelling: Bool
    let text: String?
    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 14) {
                Group {
                    if let text, !text.isEmpty { Text(text).font(.callout).lineLimit(4).multilineTextAlignment(.center) }
                    else { Image(systemName: "waveform").font(.system(size: 28)) }
                }
                .foregroundStyle(.white).padding(.horizontal, 20).padding(.vertical, 16).frame(minWidth: 160, maxWidth: 280)
                .background(cancelling ? Color.danger : Color.sage, in: RoundedRectangle(cornerRadius: 22))
                Text(cancelling ? "Release to cancel" : "Release to keep · slide up to cancel").font(.callout).foregroundStyle(.white)
            }
            .position(x: zone.midX, y: zone.minY - 120)
            Text("Cancel").font(.callout.weight(.semibold))
                .foregroundStyle(cancelling ? Color.ink : .white)
                .frame(width: zone.width, height: zone.height)
                .background(cancelling ? Color.paper : Color.white.opacity(0.25), in: Capsule())
                .position(x: zone.midX, y: zone.midY)
        }
        .allowsHitTesting(false)
        .animation(.snappy, value: cancelling)
    }
}
