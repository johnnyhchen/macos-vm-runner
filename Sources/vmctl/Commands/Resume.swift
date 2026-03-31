import ArgumentParser
import Foundation
import VMRunnerCore

struct Resume: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Resume a suspended VM from saved state.")

    @Argument(help: "Run ID to resume.")
    var runID: String

    mutating func run() throws {
        let paths = AppPaths.resolve(env: ProcessInfo.processInfo.environment)
        let runDir = paths.runsDir.appendingPathComponent(runID, isDirectory: true)
        let stateFile = runDir.appendingPathComponent("run-state.json", isDirectory: false)
        let saveFile = runDir.appendingPathComponent("vm-state.vzvmsave", isDirectory: false)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        guard FileManager.default.fileExists(atPath: stateFile.path) else {
            throw ValidationError("run not found: \(runID)")
        }

        let state = try decoder.decode(RunStateFile.self, from: Data(contentsOf: stateFile))
        guard state.currentState == .suspended else {
            throw ValidationError("run is not suspended (current state: \(state.currentState.rawValue))")
        }

        guard FileManager.default.fileExists(atPath: saveFile.path) else {
            throw ValidationError("no saved VM state found at \(saveFile.path)")
        }

        let launch = try HeadlessLauncher.launch(runDir: runDir, restore: true)
        print("run_id: \(runID)")
        if launch.alreadyRunning {
            print("headless_status: already_running pid=\(launch.pid)")
        } else {
            print("headless_status: resumed pid=\(launch.pid)")
        }
    }
}
