import AVFoundation
import Foundation
import Speech

enum SpeechListenerError: LocalizedError {
    case unsupportedLanguage(String)
    case noMicrophone
    case unavailable

    var errorDescription: String? {
        switch self {
        case .unsupportedLanguage(let language): "Voice doesn't support \(language) on this Mac."
        case .noMicrophone: "No microphone input available."
        case .unavailable: "Speech recognition is unavailable on this Mac."
        }
    }
}

struct SpeechTranscript: Equatable, Sendable {
    private var settled = ""
    private var tentative = ""

    var text: String { (settled + tentative).trimmingCharacters(in: .whitespacesAndNewlines) }

    mutating func apply(_ text: String, isFinal: Bool) {
        if isFinal {
            settled += text
            tentative = ""
        } else {
            tentative = text
        }
    }
}

final class SpeechBufferConverter: @unchecked Sendable {
    private let converter: AVAudioConverter

    init?(from input: AVAudioFormat, to output: AVAudioFormat) {
        guard let converter = AVAudioConverter(from: input, to: output) else { return nil }
        converter.primeMethod = .none
        self.converter = converter
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else { return nil }
        nonisolated(unsafe) var pending: AVAudioPCMBuffer? = buffer
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            guard let next = pending else {
                status.pointee = .noDataNow
                return nil
            }
            pending = nil
            status.pointee = .haveData
            return next
        }
        return error == nil && output.frameLength > 0 ? output : nil
    }
}

struct SpeechRecognition: Sendable {
    let transcriber: DictationTranscriber
    let format: AVAudioFormat

    static func prepare(locale: Locale, onDownload: @MainActor @Sendable () -> Void) async throws -> SpeechRecognition {
        guard let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) else {
            throw SpeechListenerError.unsupportedLanguage(
                Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
            )
        }
        let transcriber = DictationTranscriber(locale: supported, preset: .progressiveShortDictation)
        if await AssetInventory.status(forModules: [transcriber]) != .installed,
           let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            await onDownload()
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SpeechListenerError.unavailable
        }
        return SpeechRecognition(transcriber: transcriber, format: format)
    }

    func run(_ audio: AsyncStream<AnalyzerInput>, onText: @escaping @MainActor @Sendable (String) -> Void) async throws {
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    var transcript = SpeechTranscript()
                    for try await result in transcriber.results {
                        transcript.apply(String(result.text.characters), isFinal: result.isFinal)
                        await onText(transcript.text)
                    }
                }
                group.addTask {
                    if let end = try await analyzer.analyzeSequence(audio) {
                        try await analyzer.finalizeAndFinish(through: end)
                    } else {
                        await analyzer.cancelAndFinishNow()
                    }
                }
                try await group.waitForAll()
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
}

@MainActor
final class MicrophoneCapture {
    private let engine = AVAudioEngine()
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?

    func start(format: AVAudioFormat) throws -> AsyncStream<AnalyzerInput> {
        let input = engine.inputNode
        let micFormat = input.outputFormat(forBus: 0)
        guard micFormat.sampleRate > 0, micFormat.channelCount > 0 else { throw SpeechListenerError.noMicrophone }
        guard let converter = SpeechBufferConverter(from: micFormat, to: format) else { throw SpeechListenerError.unavailable }
        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.continuation = continuation
        Self.installTap(on: input, format: micFormat, converter: converter, continuation: continuation)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            stop()
            throw error
        }
        return stream
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        continuation?.finish()
        continuation = nil
    }

    private nonisolated static func installTap(
        on input: AVAudioInputNode,
        format: AVAudioFormat,
        converter: SpeechBufferConverter,
        continuation: AsyncStream<AnalyzerInput>.Continuation
    ) {
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            if let converted = converter.convert(buffer) {
                continuation.yield(AnalyzerInput(buffer: converted))
            }
        }
    }
}
