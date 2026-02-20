import ArgumentParser
import VMRunnerCore

struct Run: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Start a VM run from a template.")

    @Argument(help: "Template name to run.")
    var templateName: String

    @Option(name: .long, help: "Optional jobspec file path.")
    var jobspec: String?

    mutating func run() throws {
        let result = try RunOrchestrator().execute(templateName: templateName, jobspecPath: jobspec)
        print("run_id: \(result.runID)")
        print("run_dir: \(result.runDirectory.path)")
        print("final_state: \(result.finalState.rawValue)")
    }
}

