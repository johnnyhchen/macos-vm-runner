import Foundation
import XCTest
@testable import VMRunnerCore

final class ConfigTests: XCTestCase {
    func testResolvePathsUsesOverrideEnvironment() {
        let home = URL(fileURLWithPath: "/Users/test-user", isDirectory: true)
        let paths = AppPaths.resolve(
            env: ["MACOS_VM_RUNNER_HOME": "/tmp/custom-vm-runner"],
            homeDirectory: home
        )

        XCTAssertEqual(paths.baseDataDir.path, "/tmp/custom-vm-runner")
        XCTAssertEqual(paths.configDir.path, "/Users/test-user/Library/Preferences/macos-vm-runner")
    }

    func testResolvePathsUsesDefaultsWhenNoOverride() {
        let home = URL(fileURLWithPath: "/Users/test-user", isDirectory: true)
        let paths = AppPaths.resolve(env: [:], homeDirectory: home)

        XCTAssertEqual(paths.baseDataDir.path, "/Users/test-user/Library/Application Support/macos-vm-runner")
        XCTAssertEqual(paths.templatesDir.path, "/Users/test-user/Library/Application Support/macos-vm-runner/templates")
        XCTAssertEqual(paths.runsDir.path, "/Users/test-user/Library/Application Support/macos-vm-runner/runs")
    }

    func testLoadOrCreateWritesDefaultConfig() throws {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("vmrunner-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let paths = AppPaths.resolve(env: ["MACOS_VM_RUNNER_HOME": tempRoot.path], homeDirectory: tempRoot)
        let store = ConfigStore()

        let config = try store.loadOrCreate(paths: paths)
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.configFile.path))
        XCTAssertEqual(config.schemaVersion, RunnerConfig.currentSchemaVersion)
        XCTAssertEqual(config.defaultNetworkMode, .nat)
    }

    func testSchemaMismatchThrowsHelpfulError() throws {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("vmrunner-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let paths = AppPaths.resolve(env: ["MACOS_VM_RUNNER_HOME": tempRoot.path], homeDirectory: tempRoot)
        try FileManager.default.createDirectory(at: paths.configDir, withIntermediateDirectories: true)
        let badConfig = """
        {
          "schema_version" : 999,
          "default_template_name" : null,
          "vm_cpu" : 2,
          "vm_mem_gib" : 8,
          "default_network_mode" : "nat",
          "allow_bridged_networking" : false,
          "ssh" : { "privateKeyPath" : "/tmp/key" },
          "concurrency" : { "hostReserveGiB" : 8, "userOverride" : null },
          "disk_headroom" : { "diskReserveGiB" : 30, "expectedDirtyGiBPerRun" : 20 }
        }
        """
        try XCTUnwrap(badConfig.data(using: .utf8)).write(to: paths.configFile)

        let store = ConfigStore()
        do {
            _ = try store.load(paths: paths)
            XCTFail("expected schema mismatch error")
        } catch let error as ConfigError {
            switch error {
            case let .schemaVersionMismatch(expected, found):
                XCTAssertEqual(expected, RunnerConfig.currentSchemaVersion)
                XCTAssertEqual(found, 999)
            default:
                XCTFail("wrong config error: \(error)")
            }
        }
    }
}

