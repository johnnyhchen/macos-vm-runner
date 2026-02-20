import ArgumentParser
import VMRunnerCore

struct Doctor: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Check local environment readiness.")

    mutating func run() throws {
        let result = try DoctorService.run()
        for line in result.lines() {
            print(line)
        }
    }
}

