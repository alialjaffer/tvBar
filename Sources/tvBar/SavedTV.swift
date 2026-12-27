import Foundation
import Observation
import TVBarStorage

struct SavedTV: Codable, Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var ip: String
    var macAddress: String?
    var lastConnected: Date?
    var macInputId: String?
    var uuid: String?
    var tlsCertFingerprint: String?
    var refusedFeatures: Set<TVFeature> = []

    init(
        id: String? = nil,
        name: String,
        ip: String,
        macAddress: String? = nil,
        lastConnected: Date? = nil,
        macInputId: String? = nil,
        uuid: String? = nil,
        tlsCertFingerprint: String? = nil
    ) {
        self.id = id ?? ip
        self.name = name
        self.ip = ip
        self.macAddress = macAddress
        self.lastConnected = lastConnected
        self.macInputId = macInputId
        self.uuid = uuid
        self.tlsCertFingerprint = tlsCertFingerprint
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let ip = try container.decode(String.self, forKey: .ip)
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? ip
        self.name = try container.decode(String.self, forKey: .name)
        self.ip = ip
        self.macAddress = try container.decodeIfPresent(String.self, forKey: .macAddress)
        self.lastConnected = try container.decodeIfPresent(Date.self, forKey: .lastConnected)
        self.macInputId = try container.decodeIfPresent(String.self, forKey: .macInputId)
        self.uuid = try container.decodeIfPresent(String.self, forKey: .uuid)
        self.tlsCertFingerprint = try container.decodeIfPresent(String.self, forKey: .tlsCertFingerprint)
        let refused = (try? container.decodeIfPresent([String].self, forKey: .refusedFeatures)) ?? []
        self.refusedFeatures = Set(refused.compactMap(TVFeature.init(rawValue:)))
    }
}

@MainActor
@Observable
final class SavedTVStore {
    static let storageKey = "tvbar.savedTVs"
    static let legacyIPKey = "tvbar.lastIP"

    private(set) var savedTVs: [SavedTV] = []

    @ObservationIgnored
    private let defaults: UserDefaults
    private let clientKeys: ClientKeyStore

    init(defaults: UserDefaults = .standard, clientKeys: ClientKeyStore = .shared) {
        self.clientKeys = clientKeys
        self.defaults = defaults
        load()
    }

    func upsert(name: String, ip: String, macAddress: String? = nil, uuid: String? = nil) {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIP.isEmpty else { return }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedMAC = macAddress?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedMAC = (trimmedMAC?.isEmpty == false) ? trimmedMAC : nil
        let trimmedUUID = uuid?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedUUID = (trimmedUUID?.isEmpty == false) ? trimmedUUID : nil

        if let index = savedTVs.firstIndex(where: { $0.ip == trimmedIP }) {
            if !trimmedName.isEmpty {
                savedTVs[index].name = trimmedName
            }
            if let normalizedMAC {
                savedTVs[index].macAddress = normalizedMAC
            }
            if let normalizedUUID {
                savedTVs[index].uuid = normalizedUUID
            }
        } else {
            let displayName = trimmedName.isEmpty ? "LG TV (\(trimmedIP))" : trimmedName
            savedTVs.append(
                SavedTV(
                    id: trimmedIP,
                    name: displayName,
                    ip: trimmedIP,
                    macAddress: normalizedMAC,
                    lastConnected: nil,
                    uuid: normalizedUUID
                )
            )
        }

        sortTVs()
        save()
    }

    func rename(id: String, to newName: String) {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty,
              let index = savedTVs.firstIndex(where: { $0.id == id }) else {
            return
        }
        guard savedTVs[index].name != trimmedName else { return }
        savedTVs[index].name = trimmedName
        sortTVs()
        save()
    }

    func updateUUID(_ uuid: String, forIP ip: String) {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedUUID = uuid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmedIP.isEmpty, !normalizedUUID.isEmpty else { return }
        guard let index = savedTVs.firstIndex(where: { $0.ip == trimmedIP }) else { return }
        guard savedTVs[index].uuid?.lowercased() != normalizedUUID else { return }
        savedTVs[index].uuid = normalizedUUID
        save()
    }

    @discardableResult
    func resolveOrUpdateIP(uuid: String, newIP: String) -> (oldIP: String, updated: Bool)? {
        let normalizedUUID = uuid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedNewIP = newIP.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedUUID.isEmpty, !trimmedNewIP.isEmpty else { return nil }

        guard let index = savedTVs.firstIndex(where: { $0.uuid?.lowercased() == normalizedUUID }) else {
            return nil
        }

        let oldIP = savedTVs[index].ip
        guard oldIP != trimmedNewIP else {
            return (oldIP: oldIP, updated: false)
        }

        savedTVs[index].ip = trimmedNewIP
        migrateClientKey(from: oldIP, to: trimmedNewIP)
        save()
        return (oldIP: oldIP, updated: true)
    }

    private func migrateClientKey(from oldIP: String, to newIP: String) {
        if let existingKey = clientKeys.key(forIP: oldIP), clientKeys.key(forIP: newIP) == nil {
            clientKeys.setKey(existingKey, forIP: newIP)
        }
    }

    func updateMAC(_ macAddress: String, forIP ip: String) {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedMAC = macAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIP.isEmpty, !trimmedMAC.isEmpty else { return }

        if let index = savedTVs.firstIndex(where: { $0.ip == trimmedIP }) {
            guard savedTVs[index].macAddress != trimmedMAC else { return }
            savedTVs[index].macAddress = trimmedMAC
        } else {
            savedTVs.append(
                SavedTV(
                    id: trimmedIP,
                    name: "LG TV (\(trimmedIP))",
                    ip: trimmedIP,
                    macAddress: trimmedMAC,
                    lastConnected: nil
                )
            )
        }

        save()
    }

    func updateFingerprint(forIP ip: String, fingerprint: String?) {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIP.isEmpty else { return }

        let trimmedFP = fingerprint?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedFP = (trimmedFP?.isEmpty == false) ? trimmedFP : nil

        if let index = savedTVs.firstIndex(where: { $0.ip == trimmedIP }) {
            guard savedTVs[index].tlsCertFingerprint != normalizedFP else { return }
            savedTVs[index].tlsCertFingerprint = normalizedFP
        } else if let normalizedFP {
            savedTVs.append(
                SavedTV(
                    id: trimmedIP,
                    name: "LG TV (\(trimmedIP))",
                    ip: trimmedIP,
                    tlsCertFingerprint: normalizedFP
                )
            )
        } else {
            return
        }

        save()
    }

    func savedTV(forIP ip: String) -> SavedTV? {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIP.isEmpty else { return nil }
        return savedTVs.first(where: { $0.ip == trimmedIP })
    }

    func updateMacInput(_ inputId: String?, forIP ip: String) {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIP.isEmpty else { return }

        let trimmedInput = inputId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedInput = (trimmedInput?.isEmpty == false) ? trimmedInput : nil

        if let index = savedTVs.firstIndex(where: { $0.ip == trimmedIP }) {
            guard savedTVs[index].macInputId != normalizedInput else { return }
            savedTVs[index].macInputId = normalizedInput
        } else {
            guard normalizedInput != nil else { return }
            savedTVs.append(
                SavedTV(
                    id: trimmedIP,
                    name: "LG TV (\(trimmedIP))",
                    ip: trimmedIP,
                    macAddress: nil,
                    lastConnected: nil,
                    macInputId: normalizedInput
                )
            )
        }

        save()
    }

    func clearIdentity(id: String, clearMAC: Bool = false) {
        guard let index = savedTVs.firstIndex(where: { $0.id == id }) else { return }
        savedTVs[index].tlsCertFingerprint = nil
        savedTVs[index].refusedFeatures = []
        if clearMAC {
            savedTVs[index].macAddress = nil
        }
        save()
    }

    func forget(id: String) {
        remove(id: id)
    }

    func remove(id: String) {
        let beforeCount = savedTVs.count
        savedTVs.removeAll { $0.id == id }
        if savedTVs.count != beforeCount {
            save()
        }
    }

    func updateRefusedFeatures(_ features: Set<TVFeature>, forIP ip: String) {
        guard let index = savedTVs.firstIndex(where: { $0.ip == ip }) else { return }
        savedTVs[index].refusedFeatures = features
        save()
    }

    func markConnected(ip: String) {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIP.isEmpty else { return }

        let now = Date()
        if let index = savedTVs.firstIndex(where: { $0.ip == trimmedIP }) {
            savedTVs[index].lastConnected = now
        } else {
            savedTVs.append(
                SavedTV(
                    id: trimmedIP,
                    name: "LG TV (\(trimmedIP))",
                    ip: trimmedIP,
                    macAddress: nil,
                    lastConnected: now
                )
            )
        }

        sortTVs()
        save()
    }

    func sortedActiveFirst(activeIP: String?) -> [SavedTV] {
        guard let activeIP = activeIP?.trimmingCharacters(in: .whitespacesAndNewlines),
              !activeIP.isEmpty else {
            return savedTVs
        }
        let active = savedTVs.filter { $0.ip == activeIP }
        let others = savedTVs.filter { $0.ip != activeIP }
        return active + others
    }

    private func load() {
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([SavedTV].self, from: data) {
            savedTVs = decoded
        }

        if savedTVs.isEmpty,
           let legacyIP = defaults.string(forKey: Self.legacyIPKey)?
               .trimmingCharacters(in: .whitespacesAndNewlines),
           !legacyIP.isEmpty {
            savedTVs = [
                SavedTV(
                    id: legacyIP,
                    name: "LG TV (\(legacyIP))",
                    ip: legacyIP,
                    macAddress: nil,
                    lastConnected: nil
                )
            ]
            save()
        } else {
            sortTVs()
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(savedTVs) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    private func sortTVs() {
        savedTVs.sort { lhs, rhs in
            let lhsDate = lhs.lastConnected ?? .distantPast
            let rhsDate = rhs.lastConnected ?? .distantPast
            if lhsDate != rhsDate {
                return lhsDate > rhsDate
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}
