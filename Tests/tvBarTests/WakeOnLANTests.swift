import Testing
@testable import tvBar

@Suite("WakeOnLAN")
struct WakeOnLANTests {
    @Test func magicPacketStructure() throws {
        let packet = try #require(WakeOnLAN.magicPacket(for: "aa:bb:cc:dd:ee:ff"))
        #expect(packet.count == 102)
        #expect(Array(packet[0..<6]) == [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])

        let expectedMAC: [UInt8] = [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]
        for repetition in 0..<16 {
            let start = 6 + repetition * 6
            #expect(Array(packet[start..<(start + 6)]) == expectedMAC)
        }
    }

    @Test func magicPacketAcceptsHyphensAndRejectsInvalidMAC() {
        let hyphenPacket = WakeOnLAN.magicPacket(for: "01-23-45-67-89-ab")
        let colonPacket = WakeOnLAN.magicPacket(for: "01:23:45:67:89:AB")
        #expect(hyphenPacket == colonPacket)

        #expect(WakeOnLAN.magicPacket(for: "01:23:45:67:89") == nil)
        #expect(WakeOnLAN.magicPacket(for: "01:23-45:67:89:AB") == nil)
        #expect(WakeOnLAN.magicPacket(for: "ZZ:23:45:67:89:AB") == nil)
        #expect(WakeOnLAN.magicPacket(for: "") == nil)
    }

    @Test func parseARPMAC() {
        let found = "? (192.168.1.42) at a:b:cc:dd:ee:ff on en0 ifscope [ethernet]"
        #expect(WakeOnLAN.parseARPMAC(from: found) == "0A:0B:CC:DD:EE:FF")

        let incomplete = "? (192.168.1.42) at (incomplete) on en0 ifscope [ethernet]"
        #expect(WakeOnLAN.parseARPMAC(from: incomplete) == nil)
        #expect(WakeOnLAN.parseARPMAC(from: "no entry") == nil)
    }
}
