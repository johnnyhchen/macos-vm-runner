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

    @Flag(name: .long, help: "Launch VM in a GUI viewer process and keep it running.")
    var gui = false

    @Flag(name: .long, help: "Launch VM headlessly (no window, no Dock icon, no focus steal).")
    var headless = false

    mutating func validate() throws {
        if gui && headless {
            throw ValidationError("--gui and --headless are mutually exclusive.")
        }
    }

    mutating func run() throws {
        do {
            if gui {
                let prepared = try RunOrchestrator().prepareRun(
                    templateName: templateName,
                    jobspecPath: jobspec,
                    allowFullCopy: allowFullCopy
                )
                let launch = try ViewerLauncher.launch(runDir: prepared.runDirectory)
                print("run_id: \(prepared.runID)")
                print("run_dir: \(prepared.runDirectory.path)")
                print("clone_mode: \(prepared.cloneMode.rawValue)")
                if launch.alreadyRunning {
                    print("viewer_status: already_running pid=\(launch.pid)")
                } else {
                    print("viewer_status: launched pid=\(launch.pid)")
                }
                return
            }

            if headless {
                let prepared = try RunOrchestrator().prepareRun(
                    templateName: templateName,
                    jobspecPath: jobspec,
                    allowFullCopy: allowFullCopy
                )
                let launch = try HeadlessLauncher.launch(runDir: prepared.runDirectory)
                print("run_id: \(prepared.runID)")
                print("run_dir: \(prepared.runDirectory.path)")
                print("clone_mode: \(prepared.cloneMode.rawValue)")
                if launch.alreadyRunning {
                    print("headless_status: already_running pid=\(launch.pid)")
                } else {
                    print("headless_status: launched pid=\(launch.pid)")
                }
                return
            }

            runInterrupted = false
            let previousINT = signal(SIGINT, runSignalHandler)
            let previousTERM = signal(SIGTERM, runSignalHandler)
            defer {
                signal(SIGINT, previousINT)
                signal(SIGTERM, previousTERM)
            }

            let result = try RunOrchestrator(shouldStop: { runInterrupted }).execute(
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
