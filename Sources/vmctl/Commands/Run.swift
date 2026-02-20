import Foundation
import Darwin
import ArgumentParser
import VMRunnerCore

private var runInterrupted = false

private func runSignalHandler(_ signal: Int32) {
    runInterrupted = true
}

struct Run: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Start a VM run from a template.")

    @Argument(help: "Template name to run.")
    var templateName: String

    @Option(name: .long, help: "Optional jobspec file path.")
    var jobspec: String?

    @Flag(name: .long, help: "Allow full-copy fallback when APFS clone semantics are unavailable.")
    var allowFullCopy = false

    mutating func run() throws {
        runInterrupted = false
        let previousINT = signal(SIGINT, runSignalHandler)
        let previousTERM = signal(SIGTERM, runSignalHandler)
        defer {
            signal(SIGINT, previousINT)
            signal(SIGTERM, previousTERM)
        }

        do {
            let orchestrator = RunOrchestrator(shouldStop: { runInterrupted })
            let result = try orchestrator.execute(
                templateName: templateName,
                jobspecPath: jobspec,
                allowFullCopy: allowFullCopy
            )
            print("run_id: \(result.runID)")
            print("run_dir: \(result.runDirectory.path)")
            print("final_state: \(result.finalState.rawValue)")
        } catch let error as LocalizedError {
            throw ValidationError(error.errorDescription ?? String(describing: error))
        }
    }
}
