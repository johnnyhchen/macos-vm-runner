import Foundation
import XCTest
@testable import VMRunnerCore

final class RunAdminTests: XCTestCase {
    func testKillTransitionsToStoppedByDefault() throws {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("vmrunner-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let runID = "run-kill-default"
        let runDir = tempRoot.appendingPathComponent("runs/\(runID)", isDirectory: true)
        try FileManager.default.createDirectory(at: runDir, withIntermediateDirectories: true)
        let store = RunStateStore(fileURL: runDir.appendingPathComponent("run-state.json"))
        try store.initialize(runID: runID, note: "created")
        try store.appendTransition(state: .booting, note: nil)
        try store.appendTransition(state: .ready, note: nil)

        let service = RunAdminService(env: ["MACOS_VM_RUNNER_HOME": tempRoot.path])
        let result = try service.kill(runID: runID, force: false)
        XCTAssertEqual(result.finalState, .stopped)
    }

    func testKillForceTransitionsToFailed() throws {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("vmrunner-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let runID = "run-kill-force"
        let runDir = tempRoot.appendingPathComponent("runs/\(runID)", isDirectory: true)
        try FileManager.default.createDirectory(at: runDir, withIntermediateDirectories: true)
        let store = RunStateStore(fileURL: runDir.appendingPathComponent("run-state.json"))
        try store.initialize(runID: runID, note: "created")
        try store.appendTransition(state: .booting, note: nil)

        let service = RunAdminService(env: ["MACOS_VM_RUNNER_HOME": tempRoot.path])
        let result = try service.kill(runID: runID, force: true)
        XCTAssertEqual(result.finalState, .failed)
    }

    func testGCRespectsNonTerminalPolicy() throws {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("vmrunner-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let terminalRun = tempRoot.appendingPathComponent("runs/run-terminal", isDirectory: true)
        let activeRun = tempRoot.appendingPathComponent("runs/run-active", isDirectory: true)
        try FileManager.default.createDirectory(at: terminalRun, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: activeRun, withIntermediateDirectories: true)

        let terminalStore = RunStateStore(fileURL: terminalRun.appendingPathComponent("run-state.json"))
        try terminalStore.initialize(runID: "run-terminal", note: nil)
        try terminalStore.appendTransition(state: .booting, note: nil)
        try terminalStore.appendTransition(state: .ready, note: nil)
        try terminalStore.appendTransition(state: .runningJob, note: nil)
        try terminalStore.appendTransition(state: .stopping, note: nil)
        try terminalStore.appendTransition(state: .stopped, note: nil)

        let activeStore = RunStateStore(fileURL: activeRun.appendingPathComponent("run-state.json"))
        try activeStore.initialize(runID: "run-active", note: nil)
        try activeStore.appendTransition(state: .booting, note: nil)

        let old = Date(timeIntervalSinceNow: -172_800)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: terminalRun.path)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: activeRun.path)

        let service = RunAdminService(env: ["MACOS_VM_RUNNER_HOME": tempRoot.path])
        let firstPass = try service.gc(olderThan: 3_600, includeNonTerminal: false)
        XCTAssertTrue(firstPass.removedRunIDs.contains("run-terminal"))
        XCTAssertTrue(firstPass.skippedRunIDs.contains("run-active"))

        let secondPass = try service.gc(olderThan: 3_600, includeNonTerminal: true)
        XCTAssertTrue(secondPass.removedRunIDs.contains("run-active"))
    }
}

