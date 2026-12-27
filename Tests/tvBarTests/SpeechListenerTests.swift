import AVFoundation
import Testing
@testable import tvBar

@Suite("SpeechListener")
struct SpeechListenerTests {
    @Test func finalTextReplacesTentativeText() {
        var transcript = SpeechTranscript()
        transcript.apply("vol", isFinal: false)
        transcript.apply("volume", isFinal: false)
        #expect(transcript.text == "volume")
        transcript.apply("Volume up", isFinal: true)
        #expect(transcript.text == "Volume up")
        transcript.apply(" please", isFinal: false)
        #expect(transcript.text == "Volume up please")
    }

    @Test func convertsMicrophoneBuffersWithoutLosingAudio() throws {
        let mic = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let speech = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))
        let converter = try #require(SpeechBufferConverter(from: mic, to: speech))
        var frames: AVAudioFrameCount = 0
        for _ in 0..<20 {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: mic, frameCapacity: 4_800))
            buffer.frameLength = 4_800
            frames += converter.convert(buffer)?.frameLength ?? 0
        }
        #expect(abs(Int(frames) - 32_000) < 200)
    }
}
