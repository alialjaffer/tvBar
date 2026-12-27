import Foundation

@MainActor
final class TVIdentityCoordinator {
    private let client: WebOSClient
    private let savedTVs: SavedTVStore

    init(client: WebOSClient, savedTVs: SavedTVStore) {
        self.client = client
        self.savedTVs = savedTVs

        client.expectedFingerprintForIP = { [savedTVs] ip in
            savedTVs.savedTV(forIP: ip)?.tlsCertFingerprint
        }
        client.onFingerprintObserved = { [savedTVs] ip, fingerprint in
            savedTVs.updateFingerprint(forIP: ip, fingerprint: fingerprint)
        }
        client.onForgetIdentity = { [savedTVs] ip in
            if let tv = savedTVs.savedTV(forIP: ip) {
                savedTVs.clearIdentity(id: tv.id)
            }
        }
        client.onAvailabilityChanged = { [savedTVs] ip, unavailable in
            savedTVs.updateRefusedFeatures(unavailable, forIP: ip)
        }
        client.onConnected = { [weak self] ip in
            self?.recordConnection(ip: ip)
        }
    }

    private func recordConnection(ip: String) {
        savedTVs.markConnected(ip: ip)
        client.features.restore(savedTVs.savedTV(forIP: ip)?.refusedFeatures ?? [])
        client.fetchNetworkInfo { [weak self] info in
            guard let self else { return }
            if let mac = info.macAddress {
                self.savedTVs.updateMAC(mac, forIP: ip)
                return
            }
            Task {
                if let mac = await WakeOnLAN.lookupMAC(forIP: ip) {
                    self.savedTVs.updateMAC(mac, forIP: ip)
                }
            }
        }
    }
}
