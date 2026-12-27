import Darwin
import Foundation

enum WakeOnLAN {
    private static let broadcastPorts: [UInt16] = [9, 7]
    private static let magicPacketSize = 102

    static func send(macAddress: String) -> Bool {
        guard let macBytes = parseMACBytes(macAddress), macBytes.count == 6 else {
            return false
        }

        var packet = [UInt8](repeating: 0xFF, count: 6)
        packet.reserveCapacity(magicPacketSize)
        for _ in 0..<16 {
            packet.append(contentsOf: macBytes)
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

        var sentAny = false
        for port in broadcastPorts {
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            address.sin_addr = in_addr(s_addr: 0xFFFF_FFFF)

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

        return sentAny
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

    private static func parseARPMAC(from output: String) -> String? {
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

    private static func parseMACBytes(_ macAddress: String) -> [UInt8]? {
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
