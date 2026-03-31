import ArgumentParser
import Foundation
import VMRunnerCore

struct Info: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show info about a VM run (state, PIDs, guest IP).")

    @Argument(help: "Run ID.")
    var runID: String

    mutating func run() throws {
        let paths = AppPaths.resolve(env: ProcessInfo.processInfo.environment)
        let runDir = paths.runsDir.appendingPathComponent(runID, isDirectory: true)
        let runStateFile = runDir.appendingPathComponent("run-state.json", isDirectory: false)
        let runJSONFile = runDir.appendingPathComponent("run.json", isDirectory: false)
        let headlessPidFile = runDir.appendingPathComponent("headless.pid", isDirectory: false)
        let viewerPidFile = runDir.appendingPathComponent("viewer.pid", isDirectory: false)
        let guestInfoFile = runDir.appendingPathComponent("shared", isDirectory: true)
            .appendingPathComponent("guest-info.json", isDirectory: false)
        let saveFile = runDir.appendingPathComponent("vm-state.vzvmsave", isDirectory: false)

        guard FileManager.default.fileExists(atPath: runStateFile.path) else {
            throw ValidationError("run not found: \(runID)")
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let state = try decoder.decode(RunStateFile.self, from: Data(contentsOf: runStateFile))
        print("run_id: \(state.runID)")
        print("state: \(state.currentState.rawValue)")

        if let runData = try? Data(contentsOf: runJSONFile),
           let meta = try? decoder.decode(RunMetadata.self, from: runData) {
            print("template: \(meta.templateName)")
            if let mac = meta.macAddress {
                print("mac_address: \(mac)")
            }
        }

        if let pidStr = try? String(contentsOf: headlessPidFile, encoding: .utf8),
           let pid = Int32(pidStr.trimmingCharacters(in: .whitespacesAndNewlines)) {
            let alive = HeadlessLauncher.isProcessAlive(pid)
            print("headless_pid: \(pid) (\(alive ? "running" : "dead"))")
        }

        if let pidStr = try? String(contentsOf: viewerPidFile, encoding: .utf8),
           let pid = Int32(pidStr.trimmingCharacters(in: .whitespacesAndNewlines)) {
            let alive = ViewerLauncher.isProcessAlive(pid)
            print("viewer_pid: \(pid) (\(alive ? "running" : "dead"))")
        }

        if let guestData = try? Data(contentsOf: guestInfoFile),
           let guestInfo = try? JSONSerialization.jsonObject(with: guestData) as? [String: Any] {
            if let ip = guestInfo["ip"] as? String {
                print("guest_ip: \(ip)")
                print("vnc: vnc://\(ip):5900")
                print("ssh: ssh admin@\(ip)")
            }
        } else {
            // Try ARP-based discovery if we have a MAC address
            if let runData = try? Data(contentsOf: runJSONFile),
               let meta = try? decoder.decode(RunMetadata.self, from: runData),
               let mac = meta.macAddress {
                if let ip = lookupIPByMAC(mac: mac) {
                    print("guest_ip: \(ip) (via arp)")
                    print("vnc: vnc://\(ip):5900")
                    print("ssh: ssh admin@\(ip)")
                } else {
                    print("guest_ip: (not yet available — VM may still be booting)")
                }
            } else {
                print("guest_ip: (unknown — no guest-info.json or MAC address)")
            }
        }

        let hasSaveFile = FileManager.default.fileExists(atPath: saveFile.path)
        if hasSaveFile {
            print("save_file: \(saveFile.path)")
        }
    }

    private func lookupIPByMAC(mac: String) -> String? {
        let resolver = GuestIPResolver()
        let paths = AppPaths.resolve(env: ProcessInfo.processInfo.environment)
        let runDir = paths.runsDir.appendingPathComponent(runID, isDirectory: true)
        return resolver.resolve(runDirectory: runDir, macAddress: mac)
    }
}
