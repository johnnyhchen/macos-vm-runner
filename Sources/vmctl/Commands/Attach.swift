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

        try launchViewer(runDir: runDir.path)
        print("viewer launched for run_id: \(runID)")
    }

    private func isTerminal(_ state: RunLifecycleState) -> Bool {
        state == .stopped || state == .failed
    }

    private func launchViewer(runDir: String) throws {
        let process = Process()
        let localViewer = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent(".build", isDirectory: true)
            .appendingPathComponent("debug", isDirectory: true)
            .appendingPathComponent("VMViewer", isDirectory: false)

        if FileManager.default.isExecutableFile(atPath: localViewer.path) {
            process.executableURL = localViewer
            process.arguments = ["--run-dir", runDir]
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["swift", "run", "VMViewer", "--run-dir", runDir]
        }
        try process.run()
    }
}
