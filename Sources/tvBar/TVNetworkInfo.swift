import Foundation

struct TVNetworkInfo: Equatable, Sendable {
    let macAddress: String?
    let wakeOnWiFiDisabled: Bool

    static func parse(interfaces: [String: Any], status: [String: Any]) -> TVNetworkInfo {
        let wiredMAC = mac(in: interfaces["wiredInfo"])
        let wifiMAC = mac(in: interfaces["wifiInfo"])
        let wired = status["wired"] as? [String: Any]
        let wifi = status["wifi"] as? [String: Any]

        if wired?["state"] as? String == "connected" {
            return TVNetworkInfo(macAddress: wiredMAC ?? wifiMAC, wakeOnWiFiDisabled: false)
        }
        if wifi?["state"] as? String == "connected" {
            return TVNetworkInfo(
                macAddress: wifiMAC ?? wiredMAC,
                wakeOnWiFiDisabled: wifi?["isWakeOnWifiEnabled"] as? Bool == false
            )
        }
        return TVNetworkInfo(macAddress: wiredMAC ?? wifiMAC, wakeOnWiFiDisabled: false)
    }

    private static func mac(in interface: Any?) -> String? {
        TVDiscovery.normalizeMAC((interface as? [String: Any])?["macAddress"] as? String)
    }
}
