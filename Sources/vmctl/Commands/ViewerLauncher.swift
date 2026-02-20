import Foundation
import Darwin

struct ViewerLaunchResult {
    let pid: Int32
    let alreadyRunning: Bool
}

enum ViewerLauncher {
    static func launch(runDir: URL) throws -> ViewerLaunchResult {
        let pidFile = runDir.appendingPathComponent("viewer.pid", isDirectory: false)
        if let existingPID = readPID(pidFile: pidFile), isProcessAlive(existingPID) {
            return ViewerLaunchResult(pid: existingPID, alreadyRunning: true)
        }

        if FileManager.default.fileExists(atPath: pidFile.path) {
            try? FileManager.default.removeItem(at: pidFile)
        }

        let process = Process()
        let localViewer = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent(".build", isDirectory: true)
            .appendingPathComponent("debug", isDirectory: true)
            .appendingPathComponent("VMViewer", isDirectory: false)

        if FileManager.default.isExecutableFile(atPath: localViewer.path) {
            process.executableURL = localViewer
            process.arguments = ["--run-dir", runDir.path]
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["swift", "run", "VMViewer", "--run-dir", runDir.path]
        }
        try process.run()
        let pid = process.processIdentifier
        try String(pid).data(using: .utf8)?.write(to: pidFile, options: .atomic)
        return ViewerLaunchResult(pid: pid, alreadyRunning: false)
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

