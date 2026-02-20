import Foundation
import ArgumentParser
import VMRunnerCore

struct GC: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "gc", abstract: "Garbage collect old VM runs.")

    @Option(name: .long, help: "Delete runs older than this many hours.")
    var olderThanHours: Int = 24

    @Flag(name: .long, help: "Allow deletion of non-terminal runs when old enough.")
    var includeNonTerminal = false

    mutating func run() throws {
        do {
            let seconds = TimeInterval(max(0, olderThanHours) * 3600)
            let result = try RunAdminService().gc(
                olderThan: seconds,
                includeNonTerminal: includeNonTerminal
            )
            print("removed_runs: \(result.removedRunIDs.count)")
            if !result.removedRunIDs.isEmpty {
                print(result.removedRunIDs.joined(separator: "\n"))
            }
            print("skipped_runs: \(result.skippedRunIDs.count)")
        } catch let error as LocalizedError {
            throw ValidationError(error.errorDescription ?? String(describing: error))
        }
    }
}

