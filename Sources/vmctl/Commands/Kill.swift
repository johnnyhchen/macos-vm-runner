import Foundation
import ArgumentParser
import VMRunnerCore

struct Kill: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Stop a VM run.")

    @Argument(help: "Run identifier (runs/<run-id>).")
    var runID: String

    @Flag(name: .long, help: "Force stop and mark the run as failed.")
    var force = false

    mutating func run() throws {
        do {
            let result = try RunAdminService().kill(runID: runID, force: force)
            print("run_id: \(result.runID)")
            print("final_state: \(result.finalState.rawValue)")
        } catch let error as LocalizedError {
            throw ValidationError(error.errorDescription ?? String(describing: error))
        }
    }
}

