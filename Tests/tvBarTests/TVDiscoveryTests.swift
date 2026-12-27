import Foundation
import Testing
@testable import tvBar

@Suite("TVDiscovery")
struct TVDiscoveryTests {
    @Test func isLikelyLGWebOS() {
        let webOSResponse = """
        HTTP/1.1 200 OK\r
        CACHE-CONTROL: max-age=1800\r
        LOCATION: http://192.168.1.42:1234/\r
        ST: urn:lge-com:service:webos-second-screen:1\r
        SERVER: WebOS/8.3.0 UPnP/1.0\r
        \r
        """
        #expect(TVDiscovery.isLikelyLGWebOS(webOSResponse))
        #expect(TVDiscovery.isLikelyLGWebOS("SERVER: LG Electronics SmartTV"))

        let nonLGResponse = """
        HTTP/1.1 200 OK\r
        LOCATION: http://192.168.1.1:5000/rootDesc.xml\r
        ST: urn:schemas-upnp-org:device:InternetGatewayDevice:1\r
        SERVER: Linux/5.4 UPnP/1.0 MiniUPnPd\r
        \r
        """
        #expect(!TVDiscovery.isLikelyLGWebOS(nonLGResponse))
    }

    @Test func headerValueCaseInsensitive() {
        let response = """
        HTTP/1.1 200 OK\r
        Location:   http://192.168.1.42:1900/desc.xml  \r
        ST: urn:lge-com:service:webos-second-screen:1\r
        EMPTY:\r
        """
        #expect(
            TVDiscovery.headerValue(named: "location", in: response)
                == "http://192.168.1.42:1900/desc.xml"
        )
        #expect(
            TVDiscovery.headerValue(named: "ST", in: response)
                == "urn:lge-com:service:webos-second-screen:1"
        )
        #expect(TVDiscovery.headerValue(named: "empty", in: response) == nil)
        #expect(TVDiscovery.headerValue(named: "missing", in: response) == nil)
    }

    @Test func parseFriendlyNameFromXML() {
        let xml = """
        <?xml version="1.0"?>
        <root xmlns="urn:schemas-upnp-org:device-1-0">
          <device>
            <deviceType>urn:lge-com:device:tv:1</deviceType>
            <friendlyName>  [LG] webOS TV OLED55C3  </friendlyName>
          </device>
        </root>
        """
        #expect(
            TVDiscovery.parseFriendlyName(from: Data(xml.utf8))
                == "[LG] webOS TV OLED55C3"
        )

        let emptyXML = "<root><device><friendlyName>   </friendlyName></device></root>"
        #expect(TVDiscovery.parseFriendlyName(from: Data(emptyXML.utf8)) == nil)
        #expect(TVDiscovery.parseFriendlyName(from: Data("not xml".utf8)) == nil)
    }

    @Test func parseAirPlayTXTRecord() {
        let parsed = TVDiscovery.parseAirPlayTXTRecord([
            "model": "OLED55C3PUA",
            "deviceid": "aa:bb:cc:dd:ee:ff",
        ])
        #expect(parsed.model == "OLED55C3PUA")
        #expect(parsed.macAddress == "AA:BB:CC:DD:EE:FF")

        let invalid = TVDiscovery.parseAirPlayTXTRecord(["model": "   ", "deviceid": "bad"])
        #expect(invalid.model == nil)
        #expect(invalid.macAddress == nil)
    }

    @Test func isLikelyLGAirPlay() {
        #expect(TVDiscovery.isLikelyLGAirPlay(name: "Living Room", model: "OLED55C3PUA"))
        #expect(TVDiscovery.isLikelyLGAirPlay(name: "[LG] webOS TV", model: nil))
        #expect(!TVDiscovery.isLikelyLGAirPlay(name: "Apple TV 4K", model: "AppleTV14,1"))
        #expect(!TVDiscovery.isLikelyLGAirPlay(name: "Kitchen", model: "AudioAccessory5,1 HomePod"))
        #expect(!TVDiscovery.isLikelyLGAirPlay(name: "Ali's MacBook Pro", model: "Mac15,6"))
    }

    @Test func mergeCandidatesFiltersLocalIPsAndMergesByIPAndMAC() {
        let ssdp = [
            DiscoveryCandidate(
                ip: "192.168.1.20",
                name: nil,
                location: URL(string: "http://192.168.1.20:1234/"),
                macAddress: nil,
                model: nil
            ),
            DiscoveryCandidate(ip: "192.168.1.99", name: "Self"),
        ]
        let mdns = [
            DiscoveryCandidate(
                ip: "192.168.1.20",
                name: "Living Room OLED",
                location: nil,
                macAddress: "aa:bb:cc:dd:ee:ff",
                model: "OLED55C3"
            ),
            DiscoveryCandidate(
                ip: "192.168.1.21",
                name: "Duplicate By MAC",
                location: nil,
                macAddress: "AA:BB:CC:DD:EE:FF",
                model: "OLED55C3"
            ),
            DiscoveryCandidate(ip: "127.0.0.1", name: "Loopback"),
        ]

        let merged = TVDiscovery.mergeCandidates(
            ssdp: ssdp,
            mdns: mdns,
            localIPs: ["127.0.0.1", "192.168.1.99"]
        )
        #expect(merged.count == 1)
        #expect(merged[0].ip == "192.168.1.20")
        #expect(merged[0].name == "Living Room OLED")
        #expect(merged[0].macAddress == "AA:BB:CC:DD:EE:FF")
        #expect(merged[0].model == "OLED55C3")
        #expect(merged[0].location?.absoluteString == "http://192.168.1.20:1234/")
    }
}
