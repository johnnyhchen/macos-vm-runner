import ArgumentParser
import Foundation
import VMRunnerCore

struct Suspend: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Suspend a running VM (save state to disk).")

    @Argument(help: "Run ID to suspend.")
    var runID: String

    mutating func run() throws {
        let paths = AppPaths.resolve(env: ProcessInfo.processInfo.environment)
        let runDir = paths.runsDir.appendingPathComponent(runID, isDirectory: true)
        let headlessPidFile = runDir.appendingPathComponent("headless.pid", isDirectory: false)

        guard let pidStr = try? String(contentsOf: headlessPidFile, encoding: .utf8),
              let pid = Int32(pidStr.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw ValidationError("no headless runner PID found for \(runID)")
        }

        guard HeadlessLauncher.isProcessAlive(pid) else {
            throw ValidationError("headless runner process \(pid) is not running")
        }

        // Send SIGUSR1 to trigger suspend
        let result = kill(pid, SIGUSR1)
        guard result == 0 else {
            throw ValidationError("failed to send suspend signal to pid \(pid): errno \(errno)")
        }

        print("suspend signal sent to pid \(pid)")
        print("run_id: \(runID)")

        // Wait for the process to exit (it exits after saving state)
        var waitCount = 0
        while HeadlessLauncher.isProcessAlive(pid) && waitCount < 60 {
            Thread.sleep(forTimeInterval: 0.5)
            waitCount += 1
        }

        if HeadlessLauncher.isProcessAlive(pid) {
            print("warning: process still running after 30s — save may still be in progress")
        } else {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let stateFile = runDir.appendingPathComponent("run-state.json", isDirectory: false)
            if let data = try? Data(contentsOf: stateFile),
               let state = try? decoder.decode(RunStateFile.self, from: data) {
                print("final_state: \(state.currentState.rawValue)")
            }
        }
    }
}
