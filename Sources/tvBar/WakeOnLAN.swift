import Darwin
import Foundation

enum WakeOnLAN {
    private static let broadcastPorts: [UInt16] = [9, 7]
    private static let magicPacketSize = 102

    static func magicPacket(for macAddress: String) -> [UInt8]? {
        guard let macBytes = parseMACBytes(macAddress), macBytes.count == 6 else {
            return nil
        }

        var packet = [UInt8](repeating: 0xFF, count: 6)
        packet.reserveCapacity(magicPacketSize)
        for _ in 0..<16 {
            packet.append(contentsOf: macBytes)
        }
        return packet
    }

    static func send(macAddress: String, ip: String? = nil) -> Bool {
        guard let packet = magicPacket(for: macAddress) else {
            return false
        }

        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else {
            return false
        }
        defer { Darwin.close(fd) }

        var broadcastEnabled: Int32 = 1
        let optionResult = Darwin.setsockopt(
            fd,
            SOL_SOCKET,
            SO_BROADCAST,
            &broadcastEnabled,
            socklen_t(MemoryLayout<Int32>.size)
        )
        guard optionResult == 0 else {
            return false
        }

        let targets = broadcastTargets(forIP: ip)
        var sentAny = false
        for targetAddr in targets {
            for port in broadcastPorts {
                var address = sockaddr_in()
                address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = port.bigEndian
                address.sin_addr = targetAddr

                let sent = packet.withUnsafeBytes { rawBuffer -> Int in
                    guard let baseAddress = rawBuffer.baseAddress else { return -1 }
                    return withUnsafePointer(to: &address) { addrPtr in
                        addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockAddrPtr in
                            Darwin.sendto(
                                fd,
                                baseAddress,
                                rawBuffer.count,
                                0,
                                sockAddrPtr,
                                socklen_t(MemoryLayout<sockaddr_in>.size)
                            )
                        }
                    }
                }

                if sent == magicPacketSize {
                    sentAny = true
                }
            }
        }

        return sentAny
    }

    private static func broadcastTargets(forIP ip: String?) -> [in_addr] {
        var targets: [in_addr] = [in_addr(s_addr: 0xFFFF_FFFF)]

        guard let ip = ip?.trimmingCharacters(in: .whitespacesAndNewlines),
              !ip.isEmpty else {
            return targets
        }

        var targetAddr = in_addr()
        guard Darwin.inet_pton(AF_INET, ip, &targetAddr) == 1 else {
            return targets
        }

        let targetHost = UInt32(bigEndian: targetAddr.s_addr)
        var directedBroadcast = matchingSubnetBroadcast(forTargetHost: targetHost)

        if directedBroadcast == nil {
            let fallbackHost = (targetHost & 0xFFFF_FF00) | 0x0000_00FF
            directedBroadcast = in_addr(s_addr: fallbackHost.bigEndian)
        }

        if let directedBroadcast,
           directedBroadcast.s_addr != 0,
           directedBroadcast.s_addr != 0xFFFF_FFFF {
            targets.append(directedBroadcast)
        }

        return targets
    }

    private static func matchingSubnetBroadcast(forTargetHost targetHost: UInt32) -> in_addr? {
        var ifaddrsPtr: UnsafeMutablePointer<ifaddrs>?
        guard Darwin.getifaddrs(&ifaddrsPtr) == 0, let firstAddr = ifaddrsPtr else {
            return nil
        }
        defer { Darwin.freeifaddrs(firstAddr) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }

            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let addrPtr = current.pointee.ifa_addr,
                  addrPtr.pointee.sa_family == sa_family_t(AF_INET),
                  let netmaskPtr = current.pointee.ifa_netmask,
                  netmaskPtr.pointee.sa_family == sa_family_t(AF_INET) else {
                continue
            }

            let ifaceIP = addrPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
            }
            let netmask = netmaskPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
            }

            guard netmask != 0, (targetHost & netmask) == (ifaceIP & netmask) else {
                continue
            }

            if (flags & IFF_BROADCAST) != 0,
               let dstPtr = current.pointee.ifa_dstaddr,
               dstPtr.pointee.sa_family == sa_family_t(AF_INET) {
                let dstAddr = dstPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    $0.pointee.sin_addr
                }
                if dstAddr.s_addr != 0 && dstAddr.s_addr != 0xFFFF_FFFF {
                    return dstAddr
                }
            }

            let computedHost = (ifaceIP & netmask) | ~netmask
            let computed = in_addr(s_addr: computedHost.bigEndian)
            if computed.s_addr != 0 && computed.s_addr != 0xFFFF_FFFF {
                return computed
            }
        }

        return nil
    }

    static func lookupMAC(forIP ip: String) async -> String? {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        var parsedAddr = in_addr()
        guard !trimmed.isEmpty, inet_pton(AF_INET, trimmed, &parsedAddr) == 1 else {
            return nil
        }

        return await Task.detached(priority: .utility) { () -> String? in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/arp")
            process.arguments = ["-n", trimmed]

            let stdoutPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = FileHandle.nullDevice

            do {
                try process.run()
            } catch {
                return nil
            }

            let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()

            guard process.terminationStatus == 0,
                  let output = String(data: data, encoding: .utf8) else {
                return nil
            }

            return parseARPMAC(from: output)
        }.value
    }

    static func parseARPMAC(from output: String) -> String? {
        let tokens = output.split(whereSeparator: { $0.isWhitespace })
        guard let atIndex = tokens.firstIndex(of: "at"),
              tokens.index(after: atIndex) < tokens.endIndex else {
            return nil
        }

        let candidate = String(tokens[tokens.index(after: atIndex)])
        guard candidate != "(incomplete)",
              let bytes = parseMACBytes(candidate) else {
            return nil
        }

        return bytes.map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    static func parseMACBytes(_ macAddress: String) -> [UInt8]? {
        let trimmed = macAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator: Character
        if trimmed.contains(":") && !trimmed.contains("-") {
            separator = ":"
        } else if trimmed.contains("-") && !trimmed.contains(":") {
            separator = "-"
        } else {
            return nil
        }

        let parts = trimmed.split(separator: separator, omittingEmptySubsequences: false)
        guard parts.count == 6 else { return nil }

        var bytes: [UInt8] = []
        bytes.reserveCapacity(6)
        for part in parts {
            guard (1...2).contains(part.count),
                  part.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                  let byte = UInt8(part, radix: 16) else {
                return nil
            }
            bytes.append(byte)
        }

        return bytes
    }
}
