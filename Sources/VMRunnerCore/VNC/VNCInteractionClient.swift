import Foundation

/// Describes how to connect to a guest VNC server.
public struct VNCConnectionInfo: Codable, Sendable {
    public let host: String
    public let port: UInt16
    public let password: String?

    public init(host: String, port: UInt16 = 5900, password: String? = nil) {
        self.host = host
        self.port = port
        self.password = password
    }
}

/// Resolves guest IP for a run, trying shared/guest-info.json first, then ARP lookup.
public struct GuestIPResolver {
    private let fileManager: FileManager

    public init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    public func resolve(runDirectory: URL, macAddress: String?) -> String? {
        // Try guest-info.json first
        let guestInfoFile = runDirectory
            .appendingPathComponent("shared", isDirectory: true)
            .appendingPathComponent("guest-info.json", isDirectory: false)

        if let data = try? Data(contentsOf: guestInfoFile),
           let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let ip = info["ip"] as? String {
            return ip
        }

        // Fallback to ARP lookup by MAC
        if let mac = macAddress {
            return arpLookup(mac: mac)
        }

        return nil
    }

    private func arpLookup(mac: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/arp")
        process.arguments = ["-a"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()

        guard let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) else {
            return nil
        }

        // Normalize to compare: ARP may show "2:ab:cd:ef:12:34" vs our "02:ab:cd:ef:12:34"
        let normalizedMAC = normalizeMACForARP(mac)

        for line in output.split(separator: "\n") {
            let lineStr = String(line)
            let lineMAC = extractMACFromARPLine(lineStr)
            if let lineMAC, normalizeMACForARP(lineMAC) == normalizedMAC {
                if let openParen = lineStr.firstIndex(of: "("),
                   let closeParen = lineStr.firstIndex(of: ")"),
                   openParen < closeParen {
                    let start = lineStr.index(after: openParen)
                    return String(lineStr[start..<closeParen])
                }
            }
        }
        return nil
    }

    /// ARP output drops leading zeros: "02:ab:..." becomes "2:ab:..."
    private func normalizeMACForARP(_ mac: String) -> String {
        mac.lowercased()
            .split(separator: ":")
            .map { component in
                // Drop leading zeros
                let trimmed = component.drop(while: { $0 == "0" })
                return trimmed.isEmpty ? "0" : String(trimmed)
            }
            .joined(separator: ":")
    }

    private func extractMACFromARPLine(_ line: String) -> String? {
        // Format: ? (192.168.64.2) at aa:bb:cc:dd:ee:ff on bridge100 ...
        let parts = line.split(separator: " ")
        if let atIndex = parts.firstIndex(of: "at"), atIndex + 1 < parts.endIndex {
            let mac = String(parts[atIndex + 1])
            if mac.contains(":") && mac.count >= 11 {
                return mac
            }
        }
        return nil
    }
}
