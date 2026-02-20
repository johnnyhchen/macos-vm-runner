import Foundation
import XCTest
@testable import VMRunnerCore

private struct MockProbe: FileSystemProbe {
    let fsType: String
    let diskGiB: Int
    let cloneSupported: Bool

    func filesystemType(at path: String) throws -> String {
        fsType
    }

    func availableDiskGiB(at directory: URL) throws -> Int {
        diskGiB
    }

    func supportsClonefile(in directory: URL) throws -> Bool {
        cloneSupported
    }
}

final class PreflightTests: XCTestCase {
    private func makePaths() -> (URL, AppPaths) {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("vmrunner-tests-\(UUID().uuidString)", isDirectory: true)
        let paths = AppPaths.resolve(env: ["MACOS_VM_RUNNER_HOME": tempRoot.path], homeDirectory: tempRoot)
        return (tempRoot, paths)
    }

    func testNonAPFSWithoutOverrideFails() throws {
        let (tempRoot, paths) = makePaths()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let probe = MockProbe(fsType: "hfs", diskGiB: 500, cloneSupported: false)
        let service = PreflightService(probe: probe)
        let config = RunnerConfig.defaults(paths: paths)

        do {
            _ = try service.run(paths: paths, config: config, allowFullCopy: false)
            XCTFail("expected unsupported filesystem error")
        } catch let error as PreflightError {
            XCTAssertEqual(error, .unsupportedFilesystem(found: "hfs"))
        }
    }

    func testNonAPFSWithOverrideUsesFullCopy() throws {
        let (tempRoot, paths) = makePaths()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let probe = MockProbe(fsType: "hfs", diskGiB: 500, cloneSupported: false)
        let service = PreflightService(probe: probe)
        let config = RunnerConfig.defaults(paths: paths)

        let result = try service.run(paths: paths, config: config, allowFullCopy: true)
        XCTAssertEqual(result.cloneMode, .fullCopy)
    }

    func testInsufficientDiskFails() throws {
        let (tempRoot, paths) = makePaths()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let probe = MockProbe(fsType: "apfs", diskGiB: 1, cloneSupported: true)
        let service = PreflightService(probe: probe)
        let config = RunnerConfig.defaults(paths: paths)

        do {
            _ = try service.run(paths: paths, config: config, allowFullCopy: false)
            XCTFail("expected insufficient disk")
        } catch let error as PreflightError {
            switch error {
            case let .insufficientDisk(requiredGiB, availableGiB):
                XCTAssertGreaterThan(requiredGiB, availableGiB)
            default:
                XCTFail("unexpected error \(error)")
            }
        }
    }

    func testAPFSClonePreferredByDefault() throws {
        let (tempRoot, paths) = makePaths()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let probe = MockProbe(fsType: "apfs", diskGiB: 500, cloneSupported: true)
        let service = PreflightService(probe: probe)
        let config = RunnerConfig.defaults(paths: paths)

        let result = try service.run(paths: paths, config: config, allowFullCopy: false)
        XCTAssertEqual(result.cloneMode, .apfsCOW)
    }
}

