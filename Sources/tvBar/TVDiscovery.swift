import Darwin
import Foundation
import Observation

struct DiscoveredTV: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let ip: String
    let uuid: String?

    init(id: String, name: String, ip: String, uuid: String? = nil) {
        self.id = id
        self.name = name
        self.ip = ip
        self.uuid = uuid
    }
}

private struct SSDPCandidate: Sendable {
    let ip: String
    let location: URL?
    let uuid: String?
}

@MainActor
@Observable
final class TVDiscovery {
    private(set) var isScanning = false
    private(set) var discovered: [DiscoveredTV] = []

    @ObservationIgnored
    private var scanTask: Task<Void, Never>?

    @ObservationIgnored
    private weak var savedTVs: SavedTVStore?

    @ObservationIgnored
    private weak var client: WebOSClient?

    func attach(savedTVs: SavedTVStore, client: WebOSClient) {
        self.savedTVs = savedTVs
        self.client = client
    }

    func scan() {
        scanTask?.cancel()
        discovered = []
        isScanning = true

        scanTask = Task { [weak self] in
            let candidates = await Task.detached(priority: .utility) {
                Self.performSSDPSearch(timeoutSeconds: 2.5)
            }.value

            guard !Task.isCancelled, let self else { return }

            // Populate immediately with fallback names so the UI responds quickly.
            self.discovered = candidates.map { candidate in
                DiscoveredTV(
                    id: candidate.ip,
                    name: "LG TV (\(candidate.ip))",
                    ip: candidate.ip,
                    uuid: candidate.uuid
                )
            }
            self.reconcileDHCP(with: self.discovered)

            // Asynchronously enrich each TV with its device XML <friendlyName>.
            let resolved = await withTaskGroup(of: DiscoveredTV.self) { group in
                for candidate in candidates {
                    group.addTask {
                        let friendlyName = await Self.fetchFriendlyName(from: candidate.location)
                        let displayName = friendlyName ?? "LG TV (\(candidate.ip))"
                        return DiscoveredTV(
                            id: candidate.ip,
                            name: displayName,
                            ip: candidate.ip,
                            uuid: candidate.uuid
                        )
                    }
                }

                var items: [DiscoveredTV] = []
                for await tv in group {
                    items.append(tv)
                }
                return items
            }

            guard !Task.isCancelled else { return }

            self.discovered = resolved.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            self.reconcileDHCP(with: self.discovered)
            self.isScanning = false
        }
    }

    private func reconcileDHCP(with discoveredTVs: [DiscoveredTV]) {
        guard let savedTVs else { return }
        for tv in discoveredTVs {
            guard let uuid = tv.uuid, !uuid.isEmpty else { continue }
            if let resolution = savedTVs.resolveOrUpdateIP(uuid: uuid, newIP: tv.ip) {
                if resolution.updated, let client, client.ip == resolution.oldIP {
                    client.connect(to: tv.ip)
                }
            } else if savedTVs.savedTV(forIP: tv.ip) != nil {
                savedTVs.updateUUID(uuid, forIP: tv.ip)
            }
        }
    }

    nonisolated private static let ssdpAddress = "239.255.255.250"
    nonisolated private static let ssdpPort: UInt16 = 1900

    nonisolated private static func performSSDPSearch(timeoutSeconds: TimeInterval) -> [SSDPCandidate] {
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return [] }
        defer { Darwin.close(fd) }

        var receiveTimeout = timeval(tv_sec: 0, tv_usec: 300_000)
        _ = withUnsafePointer(to: &receiveTimeout) { ptr in
            Darwin.setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
        }

        var localAddr = sockaddr_in()
        localAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        localAddr.sin_family = sa_family_t(AF_INET)
        localAddr.sin_port = 0
        localAddr.sin_addr = in_addr(s_addr: INADDR_ANY.bigEndian)

        let bindResult = withUnsafePointer(to: &localAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.bind(fd, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else { return [] }

        var destAddr = sockaddr_in()
        destAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        destAddr.sin_family = sa_family_t(AF_INET)
        destAddr.sin_port = ssdpPort.bigEndian
        guard Darwin.inet_pton(AF_INET, ssdpAddress, &destAddr.sin_addr) == 1 else {
            return []
        }

        let searchTargets = [
            "urn:lge-com:service:webos-second-screen:1",
            "ssdp:all",
        ]

        let interfaces = activeMulticastIPv4Interfaces()
        if interfaces.isEmpty {
            sendMSearchQueries(fd: fd, destAddr: &destAddr, searchTargets: searchTargets)
        } else {
            var sentOnAnyInterface = false
            for ifaceAddr in interfaces {
                var addr = ifaceAddr
                let optResult = withUnsafePointer(to: &addr) { ptr in
                    Darwin.setsockopt(
                        fd,
                        IPPROTO_IP,
                        IP_MULTICAST_IF,
                        ptr,
                        socklen_t(MemoryLayout<in_addr>.size)
                    )
                }
                guard optResult == 0 else { continue }
                if sendMSearchQueries(fd: fd, destAddr: &destAddr, searchTargets: searchTargets) {
                    sentOnAnyInterface = true
                }
            }

            if !sentOnAnyInterface {
                sendMSearchQueries(fd: fd, destAddr: &destAddr, searchTargets: searchTargets)
            }
        }

        var candidatesByIP: [String: SSDPCandidate] = [:]
        var buffer = [UInt8](repeating: 0, count: 4096)
        let deadline = Date().addingTimeInterval(timeoutSeconds)

        while Date() < deadline {
            var senderAddr = sockaddr_in()
            var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let bytesRead = withUnsafeMutablePointer(to: &senderAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    Darwin.recvfrom(fd, &buffer, buffer.count, 0, saPtr, &senderLen)
                }
            }

            if bytesRead <= 0 {
                let err = errno
                if err == EAGAIN || err == EWOULDBLOCK || err == EINTR {
                    continue
                }
                break
            }

            let responseData = Data(buffer[0..<bytesRead])
            guard let responseText = String(data: responseData, encoding: .utf8) else {
                continue
            }

            guard isLikelyLGWebOS(responseText) else {
                continue
            }

            let locationString = headerValue(named: "location", in: responseText)
            let locationURL = locationString.flatMap { URL(string: $0) }
            let usn = headerValue(named: "usn", in: responseText)
            let uuid = parseUUID(fromUSN: usn)
            let ip = locationURL?.host ?? ipString(from: &senderAddr)

            guard let ip, !ip.isEmpty else { continue }

            if let existing = candidatesByIP[ip] {
                candidatesByIP[ip] = SSDPCandidate(
                    ip: ip,
                    location: existing.location ?? locationURL,
                    uuid: existing.uuid ?? uuid
                )
            } else {
                candidatesByIP[ip] = SSDPCandidate(ip: ip, location: locationURL, uuid: uuid)
            }
        }

        return candidatesByIP.values.sorted { $0.ip < $1.ip }
    }

    @discardableResult
    nonisolated private static func sendMSearchQueries(
        fd: Int32,
        destAddr: inout sockaddr_in,
        searchTargets: [String]
    ) -> Bool {
        var sentAny = false
        for target in searchTargets {
            let query = [
                "M-SEARCH * HTTP/1.1",
                "HOST: \(ssdpAddress):\(ssdpPort)",
                "MAN: \"ssdp:discover\"",
                "MX: 2",
                "ST: \(target)",
                "",
                "",
            ].joined(separator: "\r\n")

            if let data = query.data(using: .utf8) {
                let sent = data.withUnsafeBytes { rawBuffer -> Int in
                    guard let baseAddress = rawBuffer.baseAddress else { return -1 }
                    return withUnsafePointer(to: &destAddr) { ptr in
                        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                            Darwin.sendto(
                                fd,
                                baseAddress,
                                rawBuffer.count,
                                0,
                                saPtr,
                                socklen_t(MemoryLayout<sockaddr_in>.size)
                            )
                        }
                    }
                }
                if sent > 0 {
                    sentAny = true
                }
            }
        }
        return sentAny
    }

    nonisolated private static func activeMulticastIPv4Interfaces() -> [in_addr] {
        var ifaddrsPtr: UnsafeMutablePointer<ifaddrs>?
        guard Darwin.getifaddrs(&ifaddrsPtr) == 0, let firstAddr = ifaddrsPtr else {
            return []
        }
        defer { Darwin.freeifaddrs(firstAddr) }

        let skippedPrefixes = ["utun", "awdl", "llw", "bridge"]
        var enInterfaces: [in_addr] = []
        var otherInterfaces: [in_addr] = []
        var seenAddresses: Set<UInt32> = []

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }

            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_MULTICAST) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let addrPtr = current.pointee.ifa_addr,
                  addrPtr.pointee.sa_family == sa_family_t(AF_INET) else {
                continue
            }

            let addr = addrPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                $0.pointee.sin_addr
            }
            guard addr.s_addr != 0, seenAddresses.insert(addr.s_addr).inserted else {
                continue
            }

            let name = String(cString: current.pointee.ifa_name)
            if name.hasPrefix("en") {
                enInterfaces.append(addr)
            } else if !skippedPrefixes.contains(where: { name.hasPrefix($0) }) {
                otherInterfaces.append(addr)
            }
        }

        return enInterfaces.isEmpty ? otherInterfaces : enInterfaces
    }

    nonisolated private static func isLikelyLGWebOS(_ response: String) -> Bool {
        let lower = response.lowercased()
        let markers = [
            "urn:lge-com:service:webos-second-screen",
            "urn:lge-com:",
            "webos",
            "lge",
            "lg electronics",
            "lg-tv",
            "lg smart",
        ]
        return markers.contains { lower.contains($0) }
    }

    nonisolated private static func parseUUID(fromUSN usn: String?) -> String? {
        guard let usn else { return nil }
        let trimmed = usn.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        guard let range = lower.range(of: "uuid:") else { return nil }
        let remainder = lower[range.upperBound...]
        let token: Substring
        if let separator = remainder.range(of: "::") {
            token = remainder[..<separator.lowerBound]
        } else {
            token = remainder
        }
        let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    nonisolated private static func headerValue(named name: String, in response: String) -> String? {
        let targetPrefix = name.lowercased() + ":"
        for line in response.components(separatedBy: CharacterSet.newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased().hasPrefix(targetPrefix) {
                let value = trimmed.dropFirst(targetPrefix.count)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    nonisolated private static func ipString(from addr: inout sockaddr_in) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard Darwin.inet_ntop(AF_INET, &addr.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else {
            return nil
        }
        let endIndex = buffer.firstIndex(of: 0) ?? buffer.endIndex
        let bytes = buffer[..<endIndex].map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    nonisolated private static func fetchFriendlyName(from location: URL?) async -> String? {
        guard let location else { return nil }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.5
        config.timeoutIntervalForResource = 2.0
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        guard let (data, response) = try? await session.data(from: location),
              let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            return nil
        }

        return parseFriendlyName(from: data)
    }

    nonisolated private static func parseFriendlyName(from data: Data) -> String? {
        let delegate = FriendlyNameXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.friendlyName
    }
}

private final class FriendlyNameXMLParser: NSObject, XMLParserDelegate {
    private var insideFriendlyName = false
    private var currentText = ""
    private(set) var friendlyName: String?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if friendlyName == nil && elementName.lowercased() == "friendlyname" {
            insideFriendlyName = true
            currentText = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if insideFriendlyName {
            currentText.append(string)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if insideFriendlyName && elementName.lowercased() == "friendlyname" {
            insideFriendlyName = false
            let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                friendlyName = trimmed
                parser.abortParsing()
            }
        }
    }
}
