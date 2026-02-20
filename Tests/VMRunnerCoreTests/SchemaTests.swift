import Foundation
import XCTest
@testable import VMRunnerCore

final class SchemaTests: XCTestCase {
    func testRunMetadataSchemaMismatchThrows() throws {
        let payload = """
        {
          "schema_version": 9,
          "run_id": "run-1",
          "template_name": "default",
          "requested_services": ["ssh"],
          "vm_cpu": 2,
          "vm_mem_gib": 8,
          "jobspec_path": null,
          "created_at": "2026-02-19T00:00:00Z"
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        do {
            _ = try decoder.decode(RunMetadata.self, from: try XCTUnwrap(payload.data(using: .utf8)))
            XCTFail("expected schema mismatch")
        } catch let error as SchemaError {
            switch error {
            case let .versionMismatch(schema, expected, found):
                XCTAssertEqual(schema, "run.json")
                XCTAssertEqual(expected, RunMetadata.schemaVersion)
                XCTAssertEqual(found, 9)
            }
        }
    }

    func testReadySignalEncodesAndDecodes() throws {
        let signal = ReadySignal(bootID: "boot-123", phase: "ready", ok: true, errors: [])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(signal)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(ReadySignal.self, from: data)

        XCTAssertEqual(decoded.schemaVersion, ReadySignal.schemaVersion)
        XCTAssertEqual(decoded.bootID, "boot-123")
        XCTAssertTrue(decoded.ok)
    }
}

