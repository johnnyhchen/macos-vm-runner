import Foundation
import ArgumentParser
import VMRunnerCore

struct Attach: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Attach GUI viewer to a running VM.")

    @Argument(help: "Run identifier (runs/<run-id>).")
    var runID: String

    mutating func run() throws {
        let runsDir = AppPaths.resolve().runsDir
        let runDir = runsDir.appendingPathComponent(runID, isDirectory: true)
        let runStateFile = runDir.appendingPathComponent("run-state.json", isDirectory: false)

        guard FileManager.default.fileExists(atPath: runStateFile.path) else {
            throw ValidationError("run '\(runID)' not found or missing run-state.json")
        }

        let runState = try RunStateStore(fileURL: runStateFile).read()
        guard !isTerminal(runState.currentState) else {
            throw ValidationError("run '\(runID)' is not active (state=\(runState.currentState.rawValue)).")
        }

        let launch = try ViewerLauncher.launch(runDir: runDir)
        if launch.alreadyRunning {
            print("viewer already running for run_id: \(runID) (pid=\(launch.pid))")
        } else {
            print("viewer launched for run_id: \(runID) (pid=\(launch.pid))")
        }
    }

    private func isTerminal(_ state: RunLifecycleState) -> Bool {
        state == .stopped || state == .failed
    }
}
