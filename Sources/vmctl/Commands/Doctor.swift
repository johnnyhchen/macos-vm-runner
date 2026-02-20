import Foundation
import ArgumentParser
import VMRunnerCore

struct Doctor: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Check local environment readiness.")

    mutating func run() throws {
        do {
            let result = try DoctorService.run()
            for line in result.lines() {
                print(line)
            }
        } catch let error as LocalizedError {
            throw ValidationError(error.errorDescription ?? String(describing: error))
        }
    }
}
