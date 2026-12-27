import Foundation
import Observation

struct SavedTV: Codable, Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var ip: String
    var macAddress: String?
    var lastConnected: Date?
    var macInputId: String?
    var uuid: String?

    init(
        id: String? = nil,
        name: String,
        ip: String,
        macAddress: String? = nil,
        lastConnected: Date? = nil,
        macInputId: String? = nil,
        uuid: String? = nil
    ) {
        self.id = id ?? ip
        self.name = name
        self.ip = ip
        self.macAddress = macAddress
        self.lastConnected = lastConnected
        self.macInputId = macInputId
        self.uuid = uuid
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

    init(defaults: UserDefaults = .standard) {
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
        var dict = defaults.dictionary(forKey: "tvbar.clientKeys") as? [String: String] ?? [:]
        if let existingKey = dict[oldIP], dict[newIP] == nil {
            dict[newIP] = existingKey
            defaults.set(dict, forKey: "tvbar.clientKeys")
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

    func remove(id: String) {
        let beforeCount = savedTVs.count
        savedTVs.removeAll { $0.id == id }
        if savedTVs.count != beforeCount {
            save()
        }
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
