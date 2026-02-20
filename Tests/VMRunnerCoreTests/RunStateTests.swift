import Foundation
import XCTest
@testable import VMRunnerCore

final class RunStateTests: XCTestCase {
    private struct TimeoutControlPlaneClient: ControlPlaneClient {
        func waitForReady(sharedDirectory: URL, timeout: TimeInterval, pollInterval: TimeInterval) throws -> ReadySignal {
            throw ControlPlaneError.readinessTimeout(seconds: timeout)
        }
    }

    func testRunStateMachineHappyPathTransitions() throws {
        var machine = RunStateMachine()
        try machine.transition(to: .booting)
        try machine.transition(to: .ready)
        try machine.transition(to: .runningJob)
        try machine.transition(to: .stopping)
        try machine.transition(to: .stopped)

        XCTAssertEqual(machine.state, .stopped)
    }

    func testRunOrchestratorWritesRunStateHistory() throws {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("vmrunner-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try seedTemplateArtifacts(root: tempRoot, templateName: "default")

        let orchestrator = RunOrchestrator(
            fileManager: .default,
            env: ["MACOS_VM_RUNNER_HOME": tempRoot.path]
        )
        let result = try orchestrator.execute(
            templateName: "default",
            jobspecPath: "/tmp/jobspec.sh",
            allowFullCopy: false
        )

        let stateFile = result.runDirectory.appendingPathComponent("run-state.json")
        let runJSONFile = result.runDirectory.appendingPathComponent("run.json")

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let state = try decoder.decode(RunStateFile.self, from: Data(contentsOf: stateFile))
        let runMetadata = try decoder.decode(RunMetadata.self, from: Data(contentsOf: runJSONFile))

        XCTAssertEqual(state.currentState, .stopped)
        XCTAssertEqual(state.history.map(\.state), [.created, .booting, .ready, .runningJob, .stopping, .stopped])
        XCTAssertEqual(runMetadata.runID, result.runID)
        XCTAssertEqual(runMetadata.templateName, "default")
        XCTAssertEqual(runMetadata.cloneMode, .apfsCOW)
        XCTAssertNotNil(runMetadata.diskImagePath)
        XCTAssertNotNil(runMetadata.hardwareModelPath)
        XCTAssertNotNil(runMetadata.machineIdentifierPath)
        XCTAssertNotNil(runMetadata.auxiliaryStoragePath)
    }

    func testRunOrchestratorWritesFailureDiagnosticOnReadinessTimeout() throws {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("vmrunner-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try seedTemplateArtifacts(root: tempRoot, templateName: "default")

        let orchestrator = RunOrchestrator(
            fileManager: .default,
            env: ["MACOS_VM_RUNNER_HOME": tempRoot.path],
            controlPlaneClient: TimeoutControlPlaneClient(),
            readinessTimeout: 1,
            simulateGuestSignals: false
        )

        XCTAssertThrowsError(
            try orchestrator.execute(templateName: "default", jobspecPath: nil, allowFullCopy: false)
        )

        let runsDir = tempRoot
            .appendingPathComponent("runs", isDirectory: true)
        let runDirectories = try FileManager.default.contentsOfDirectory(
            at: runsDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        XCTAssertEqual(runDirectories.count, 1)

        let stateFile = runDirectories[0].appendingPathComponent("run-state.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let state = try decoder.decode(RunStateFile.self, from: Data(contentsOf: stateFile))
        XCTAssertEqual(state.currentState, .failed)
        XCTAssertTrue(
            state.history.contains(where: {
                $0.state == .failed && ($0.note?.contains("readiness timeout") ?? false)
            })
        )
    }

    private func seedTemplateArtifacts(root: URL, templateName: String) throws {
        let templateDir = root.appendingPathComponent("templates/\(templateName)", isDirectory: true)
        try FileManager.default.createDirectory(at: templateDir, withIntermediateDirectories: true)
        try Data("disk".utf8).write(to: templateDir.appendingPathComponent("disk.img"))
        try Data("hardware-model".utf8).write(to: templateDir.appendingPathComponent("hardware-model.bin"))
        try Data("machine-id".utf8).write(to: templateDir.appendingPathComponent("machine-id.bin"))
        try Data("aux".utf8).write(to: templateDir.appendingPathComponent("aux.img"))
    }
}
