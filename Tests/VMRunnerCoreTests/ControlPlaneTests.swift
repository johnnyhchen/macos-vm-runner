import Foundation
import XCTest
@testable import VMRunnerCore

final class ControlPlaneTests: XCTestCase {
    func testControlPlaneMessageRoundTrip() throws {
        let message = ControlPlaneMessage(
            type: .ready,
            bootID: "boot-abc",
            errorCode: nil,
            detail: "ok",
            timestamp: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(message)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(ControlPlaneMessage.self, from: data)

        XCTAssertEqual(decoded.type, .ready)
        XCTAssertEqual(decoded.bootID, "boot-abc")
        XCTAssertEqual(decoded.schemaVersion, ControlPlaneMessage.schemaVersion)
    }

    func testWaitForReadyUsesVsockFirst() throws {
        let sharedDir = makeTempSharedDir()
        defer { try? FileManager.default.removeItem(at: sharedDir.deletingLastPathComponent()) }

        let messageFile = sharedDir.appendingPathComponent("vsock-messages.jsonl")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let hello = try String(data: encoder.encode(ControlPlaneMessage(type: .hello, bootID: "boot-1")), encoding: .utf8)
        let ready = try String(data: encoder.encode(ControlPlaneMessage(type: .ready, bootID: "boot-1")), encoding: .utf8)
        let content = "\(try XCTUnwrap(hello))\n\(try XCTUnwrap(ready))\n"
        try XCTUnwrap(content.data(using: .utf8)).write(to: messageFile)

        let client = FileBackedControlPlaneClient(sleepImpl: { _ in })
        let signal = try client.waitForReady(sharedDirectory: sharedDir, timeout: 1, pollInterval: 0)
        XCTAssertEqual(signal.bootID, "boot-1")
        XCTAssertTrue(signal.ok)
    }

    func testWaitForReadyFallsBackToReadyJSON() throws {
        let sharedDir = makeTempSharedDir()
        defer { try? FileManager.default.removeItem(at: sharedDir.deletingLastPathComponent()) }

        let readyFile = sharedDir.appendingPathComponent("ready.json")
        let readySignal = ReadySignal(bootID: "boot-fallback", phase: "ready", ok: true, errors: [])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(readySignal).write(to: readyFile)

        let client = FileBackedControlPlaneClient(sleepImpl: { _ in })
        let signal = try client.waitForReady(sharedDirectory: sharedDir, timeout: 1, pollInterval: 0)
        XCTAssertEqual(signal.bootID, "boot-fallback")
    }

    private func makeTempSharedDir() -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("vmrunner-tests-\(UUID().uuidString)", isDirectory: true)
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try? FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        return shared
    }
}
