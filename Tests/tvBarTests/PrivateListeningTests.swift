import Foundation
import Testing
@testable import tvBar

@Suite("PrivateListening")
struct PrivateListeningTests {
    @Test func decodesBigEndianStereo() {
        let data = Data([0x40, 0x00, 0xC0, 0x00, 0x00, 0x01, 0x7F, 0xFF])
        var left = [Float](repeating: 0, count: 2)
        var right = [Float](repeating: 0, count: 2)
        PCMStreamPipeline.decode(data, frameCount: 2, left: &left, right: &right)
        #expect(left == [0.5, 1.0 / 32_768.0])
        #expect(right == [-0.5, 32_767.0 / 32_768.0])
    }

    @Test func findsTheLocalAddress() {
        #expect(LocalAddress.ipv4(toward: "127.0.0.1") == "127.0.0.1")
        #expect(LocalAddress.ipv4(toward: "not an address") == nil)
    }

    @Test func forgetsTheRefusalSavedByVersion071() throws {
        let json = #"{"id":"a","name":"TV","ip":"192.0.2.10","refusedFeatures":["settings","privateListening"]}"#
        let tv = try JSONDecoder().decode(SavedTV.self, from: Data(json.utf8))
        #expect(tv.refusedFeatures == [.settings])
    }

    @Test func keepsTheTVWhenRefusalsAreDamaged() throws {
        let json = #"{"id":"a","name":"TV","ip":"192.0.2.10","refusedFeatures":"settings"}"#
        let tv = try JSONDecoder().decode(SavedTV.self, from: Data(json.utf8))
        #expect(tv.refusedFeatures.isEmpty)
    }
}
