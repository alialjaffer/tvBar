import Testing
@testable import tvBar

@Suite("VoiceController")
@MainActor
struct VoiceControllerTests {
    @Test func spokenVolumeCommandRunsAfterAPauseAndShowsTheResult() async throws {
        let client = WebOSClient()
        client.volume = 8
        let voice = VoiceController()
        voice.hear("Volume", client: client)
        voice.hear("Volume up.", client: client)
        #expect(client.volume == 8)

        try await Task.sleep(for: .seconds(2))
        #expect(client.volume == 13)
        #expect(voice.statusMessage == "Volume 13")
        #expect(voice.transcript.isEmpty)
    }

    @Test(arguments: [
        ("Volume 50", SpokenVolume.set(50)),
        ("Set the volume to 30%.", .set(30)),
        ("volume fifty", .set(50)),
        ("volume twenty five", .set(25)),
        ("Turn the volume down to 15", .set(15)),
        ("volume 250", .set(100)),
        ("Volume up by 10 pts", .adjust(10)),
        ("volume down 7", .adjust(-7)),
        ("decrease volume by ten points", .adjust(-10)),
        ("turn it up", .adjust(5)),
        ("Louder", .adjust(5)),
        ("Mute.", .mute(true)),
        ("mute the TV", .mute(true)),
        ("unmute", .mute(false)),
    ])
    func understandsVolumePhrases(phrase: String, expected: SpokenVolume) {
        #expect(SpokenVolume.parse(phrase) == expected)
    }

    @Test(arguments: ["volume", "sound of music", "up", "the 50", "turn up the heat", "raise 10", "open YouTube", "mute swan", "volume up down"])
    func leavesOtherSpeechAlone(phrase: String) {
        #expect(SpokenVolume.parse(phrase) == nil)
    }
}
