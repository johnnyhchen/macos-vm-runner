import Foundation
import Darwin

struct HeadlessLaunchResult {
    let pid: Int32
    let alreadyRunning: Bool
}

enum HeadlessLauncher {
    static func launch(runDir: URL, restore: Bool = false) throws -> HeadlessLaunchResult {
        let pidFile = runDir.appendingPathComponent("headless.pid", isDirectory: false)
        if let existingPID = readPID(pidFile: pidFile), isProcessAlive(existingPID) {
            return HeadlessLaunchResult(pid: existingPID, alreadyRunning: true)
        }

        if FileManager.default.fileExists(atPath: pidFile.path) {
            try? FileManager.default.removeItem(at: pidFile)
        }

        let process = Process()
        let localRunner = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent(".build", isDirectory: true)
            .appendingPathComponent("debug", isDirectory: true)
            .appendingPathComponent("VMHeadlessRunner", isDirectory: false)

        if FileManager.default.isExecutableFile(atPath: localRunner.path) {
            process.executableURL = localRunner
            var args = ["--run-dir", runDir.path]
            if restore { args.append("--restore") }
            process.arguments = args
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            var args = ["swift", "run", "VMHeadlessRunner", "--run-dir", runDir.path]
            if restore { args.append("--restore") }
            process.arguments = args
        }
        try process.run()
        let pid = process.processIdentifier
        try String(pid).data(using: .utf8)?.write(to: pidFile, options: .atomic)
        return HeadlessLaunchResult(pid: pid, alreadyRunning: false)
    }

    static func isProcessAlive(_ pid: Int32) -> Bool {
        if kill(pid, 0) == 0 {
            return true
        }
        return errno == EPERM
    }

    private static func readPID(pidFile: URL) -> Int32? {
        guard let content = try? String(contentsOf: pidFile, encoding: .utf8) else {
            return nil
        }
        return Int32(content.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
