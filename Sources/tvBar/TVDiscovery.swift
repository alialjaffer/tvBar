import Darwin
import Foundation
import Network
import Observation

struct DiscoveredTV: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let ip: String
    let macAddress: String?
    let model: String?
    let uuid: String?

    init(
        id: String? = nil,
        name: String,
        ip: String,
        macAddress: String? = nil,
        model: String? = nil,
        uuid: String? = nil
    ) {
        self.id = id ?? ip
        self.name = name
        self.ip = ip
        self.macAddress = macAddress
        self.model = model
        self.uuid = uuid
    }
}

struct DiscoveryCandidate: Equatable, Sendable {
    let ip: String
    let name: String?
    let location: URL?
    let macAddress: String?
    let model: String?
    let uuid: String?

    init(
        ip: String,
        name: String? = nil,
        location: URL? = nil,
        macAddress: String? = nil,
        model: String? = nil,
        uuid: String? = nil
    ) {
        self.uuid = uuid
        self.ip = ip
        self.name = name
        self.location = location
        self.macAddress = macAddress
        self.model = model
    }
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
        DiagnosticsLog.log("discovery", "Starting dual SSDP + mDNS scan")

        scanTask = Task { [weak self] in
            async let ssdpTask = Task.detached(priority: .utility) {
                Self.performSSDPSearch(timeoutSeconds: 2.5)
            }.value
            async let mdnsTask = Self.performMDNSSearch(timeoutSeconds: 2.5)

            let (ssdpCandidates, mdnsCandidates) = await (ssdpTask, mdnsTask)
            guard !Task.isCancelled, let self else { return }

            let localIPs = Self.localIPv4Addresses()
            let merged = Self.mergeCandidates(
                ssdp: ssdpCandidates,
                mdns: mdnsCandidates,
                localIPs: localIPs
            )

            DiagnosticsLog.log(
                "discovery",
                "Scan candidates: ssdp=\(ssdpCandidates.count) mdns=\(mdnsCandidates.count) merged=\(merged.count)"
            )

            // Populate immediately with best known names so the UI responds quickly.
            self.discovered = merged.map { candidate in
                DiscoveredTV(
                    id: candidate.ip,
                    name: candidate.name ?? "LG TV (\(candidate.ip))",
                    ip: candidate.ip,
                    macAddress: candidate.macAddress,
                    model: candidate.model,
                    uuid: candidate.uuid
                )
            }
            self.reconcileDHCP(with: self.discovered)

            // Enrich SSDP candidates with device XML <friendlyName>, and verify mDNS-only candidates on :3001/:3000.
            let ssdpIPs = Set(ssdpCandidates.map(\.ip))
            let resolved = await withTaskGroup(of: DiscoveredTV?.self) { group in
                for candidate in merged {
                    let isFromSSDP = ssdpIPs.contains(candidate.ip)
                    group.addTask {
                        if !isFromSSDP && !Self.isLikelyLGAirPlay(name: candidate.name ?? "", model: candidate.model) {
                            let reachable = await Self.probeWebOSPort(ip: candidate.ip)
                            guard reachable else { return nil }
                        }

                        var displayName = candidate.name
                        if let location = candidate.location,
                           let friendlyName = await Self.fetchFriendlyName(from: location) {
                            displayName = friendlyName
                        }
                        let finalName = displayName?.isEmpty == false ? displayName! : "LG TV (\(candidate.ip))"
                        return DiscoveredTV(
                            id: candidate.ip,
                            name: finalName,
                            ip: candidate.ip,
                            macAddress: candidate.macAddress,
                            model: candidate.model,
                            uuid: candidate.uuid
                        )
                    }
                }

                var items: [DiscoveredTV] = []
                for await tv in group {
                    if let tv {
                        items.append(tv)
                    }
                }
                return items
            }

            guard !Task.isCancelled else { return }

            self.discovered = resolved.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            self.reconcileDHCP(with: self.discovered)
            self.isScanning = false
            DiagnosticsLog.log("discovery", "Scan complete: \(self.discovered.count) TV(s)")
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

    // MARK: - Merging & Parsing Helpers

    nonisolated static func normalizeMAC(_ raw: String?) -> String? {
        guard let raw, let bytes = WakeOnLAN.parseMACBytes(raw) else { return nil }
        return bytes.map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    nonisolated static func parseAirPlayTXTRecord(_ txt: [String: String]) -> (model: String?, macAddress: String?) {
        let model = txt["model"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedModel = (model?.isEmpty == false) ? model : nil
        let rawDeviceID = txt["deviceid"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedMAC = normalizeMAC(rawDeviceID)
        return (normalizedModel, normalizedMAC)
    }

    nonisolated static func isLikelyLGAirPlay(name: String, model: String?) -> Bool {
        let combined = "\(name) \(model ?? "")".lowercased()
        let rejectMarkers = ["appletv", "apple tv", "homepod", "macbook", "imac", "mac mini", "mac studio", "mac pro"]
        if rejectMarkers.contains(where: { combined.contains($0) }) {
            return false
        }
        let lgMarkers = ["lg ", "[lg]", "webos", "oled", "qned", "nanocell", "uhd", "lge"]
        return lgMarkers.contains(where: { combined.contains($0) })
    }

    nonisolated static func mergeCandidates(
        ssdp: [DiscoveryCandidate],
        mdns: [DiscoveryCandidate],
        localIPs: Set<String>
    ) -> [DiscoveryCandidate] {
        var merged: [DiscoveryCandidate] = []

        for candidate in ssdp + mdns {
            let ip = candidate.ip.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ip.isEmpty, !localIPs.contains(ip) else { continue }

            let normMAC = normalizeMAC(candidate.macAddress)
            if let existingIndex = merged.firstIndex(where: { existing in
                existing.ip == ip || (normMAC != nil && existing.macAddress == normMAC)
            }) {
                let existing = merged[existingIndex]
                merged[existingIndex] = DiscoveryCandidate(
                    ip: existing.ip,
                    name: existing.name ?? candidate.name,
                    location: existing.location ?? candidate.location,
                    macAddress: existing.macAddress ?? normMAC,
                    model: existing.model ?? candidate.model,
                    uuid: existing.uuid ?? candidate.uuid
                )
            } else {
                merged.append(
                    DiscoveryCandidate(
                        ip: ip,
                        name: candidate.name,
                        location: candidate.location,
                        macAddress: normMAC,
                        model: candidate.model,
                        uuid: candidate.uuid
                    )
                )
            }
        }

        return merged.sorted { $0.ip < $1.ip }
    }

    nonisolated static func localIPv4Addresses() -> Set<String> {
        var ifaddrsPtr: UnsafeMutablePointer<ifaddrs>?
        guard Darwin.getifaddrs(&ifaddrsPtr) == 0, let firstAddr = ifaddrsPtr else {
            return []
        }
        defer { Darwin.freeifaddrs(firstAddr) }

        var ips: Set<String> = ["127.0.0.1"]
        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            guard let addrPtr = current.pointee.ifa_addr,
                  addrPtr.pointee.sa_family == sa_family_t(AF_INET) else {
                continue
            }
            var addr = addrPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                $0.pointee.sin_addr
            }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            if Darwin.inet_ntop(AF_INET, &addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil {
                let endIndex = buffer.firstIndex(of: 0) ?? buffer.endIndex
                let bytes = buffer[..<endIndex].map { UInt8(bitPattern: $0) }
                let ip = String(decoding: bytes, as: UTF8.self)
                if !ip.isEmpty {
                    ips.insert(ip)
                }
            }
        }
        return ips
    }

    // MARK: - mDNS / Bonjour (`NWBrowser`)

    private final class MDNSCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var results: [NWBrowser.Result] = []

        func update(_ newResults: Set<NWBrowser.Result>) {
            lock.lock()
            results = Array(newResults)
            lock.unlock()
        }

        func snapshot() -> [NWBrowser.Result] {
            lock.lock()
            defer { lock.unlock() }
            return results
        }
    }

    nonisolated private static func performMDNSSearch(timeoutSeconds: TimeInterval) async -> [DiscoveryCandidate] {
        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(type: "_airplay._tcp", domain: nil)
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = false
        let browser = NWBrowser(for: descriptor, using: parameters)
        let collector = MDNSCollector()
        let queue = DispatchQueue(label: "tvbar.mdns.browser")

        browser.browseResultsChangedHandler = { results, _ in
            collector.update(results)
        }
        browser.start(queue: queue)

        try? await Task.sleep(for: .seconds(timeoutSeconds))
        browser.cancel()

        let results = collector.snapshot()
        return await withTaskGroup(of: DiscoveryCandidate?.self) { group in
            for result in results {
                group.addTask {
                    guard case let .service(serviceName, _, _, _) = result.endpoint else {
                        return nil
                    }

                    var txtDict: [String: String] = [:]
                    if case let .bonjour(record) = result.metadata {
                        txtDict = record.dictionary
                    }
                    let parsed = parseAirPlayTXTRecord(txtDict)
                    // Fast reject obvious Apple devices before resolving IPs.
                    let lower = "\(serviceName) \(parsed.model ?? "")".lowercased()
                    if lower.contains("appletv") || lower.contains("apple tv") || lower.contains("homepod") {
                        return nil
                    }

                    guard let ip = await resolveIPv4(for: result.endpoint, timeoutSeconds: 1.0) else {
                        return nil
                    }
                    return DiscoveryCandidate(
                        ip: ip,
                        name: serviceName,
                        location: nil,
                        macAddress: parsed.macAddress,
                        model: parsed.model
                    )
                }
            }

            var candidates: [DiscoveryCandidate] = []
            for await candidate in group {
                if let candidate {
                    candidates.append(candidate)
                }
            }
            return candidates
        }
    }

    private final class OnceGate: @unchecked Sendable {
        private let lock = NSLock()
        private var finished = false

        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return false }
            finished = true
            return true
        }
    }

    nonisolated private static func resolveIPv4(for endpoint: NWEndpoint, timeoutSeconds: TimeInterval) async -> String? {
        let params = NWParameters.tcp
        let connection = NWConnection(to: endpoint, using: params)
        let queue = DispatchQueue(label: "tvbar.mdns.resolve")

        return await withCheckedContinuation { continuation in
            let gate = OnceGate()
            let finish: @Sendable (String?) -> Void = { value in
                guard gate.claim() else { return }
                connection.cancel()
                continuation.resume(returning: value)
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let remote = connection.currentPath?.remoteEndpoint,
                       case let .hostPort(host, _) = remote {
                        let raw = "\(host)".components(separatedBy: "%").first ?? "\(host)"
                        var addr = in_addr()
                        if Darwin.inet_pton(AF_INET, raw, &addr) == 1 {
                            finish(raw)
                            return
                        }
                    }
                    finish(nil)
                case .failed, .cancelled:
                    finish(nil)
                default:
                    break
                }
            }

            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                finish(nil)
            }
        }
    }

    nonisolated private static func probeWebOSPort(ip: String, timeoutSeconds: TimeInterval = 0.8) async -> Bool {
        for port in [UInt16(3001), UInt16(3000)] {
            if await canConnectTCP(ip: ip, port: port, timeoutSeconds: timeoutSeconds) {
                return true
            }
        }
        return false
    }

    nonisolated private static func canConnectTCP(ip: String, port: UInt16, timeoutSeconds: TimeInterval) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(ip), port: nwPort, using: .tcp)
        let queue = DispatchQueue(label: "tvbar.discovery.probe")

        return await withCheckedContinuation { continuation in
            let gate = OnceGate()
            let finish: @Sendable (Bool) -> Void = { ok in
                guard gate.claim() else { return }
                connection.cancel()
                continuation.resume(returning: ok)
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(true)
                case .failed, .cancelled:
                    finish(false)
                default:
                    break
                }
            }

            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                finish(false)
            }
        }
    }

    // MARK: - SSDP Search

    nonisolated private static func performSSDPSearch(timeoutSeconds: TimeInterval) -> [DiscoveryCandidate] {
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

        var candidatesByIP: [String: DiscoveryCandidate] = [:]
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
                candidatesByIP[ip] = DiscoveryCandidate(
                    ip: ip,
                    location: existing.location ?? locationURL,
                    uuid: existing.uuid ?? uuid
                )
            } else {
                candidatesByIP[ip] = DiscoveryCandidate(ip: ip, location: locationURL, uuid: uuid)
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

    nonisolated static func isLikelyLGWebOS(_ response: String) -> Bool {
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

    nonisolated static func parseUUID(fromUSN usn: String?) -> String? {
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

    nonisolated static func headerValue(named name: String, in response: String) -> String? {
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

    nonisolated static func parseFriendlyName(from data: Data) -> String? {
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
