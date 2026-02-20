import Foundation

public struct KillResult: Sendable {
    public let runID: String
    public let finalState: RunLifecycleState
}

public struct GCResult: Sendable {
    public let removedRunIDs: [String]
    public let skippedRunIDs: [String]
}

public enum RunAdminError: Error, Equatable {
    case runNotFound(String)
    case missingRunState(String)
}

extension RunAdminError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .runNotFound(runID):
            return "run '\(runID)' not found"
        case let .missingRunState(runID):
            return "run '\(runID)' is missing run-state.json"
        }
    }
}

public struct RunAdminService {
    private let fileManager: FileManager
    private let env: [String: String]

    public init(
        fileManager: FileManager = .default,
        env: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.fileManager = fileManager
        self.env = env
    }

    public func kill(runID: String, force: Bool) throws -> KillResult {
        let runsDir = AppPaths.resolve(env: env).runsDir
        let runDir = runsDir.appendingPathComponent(runID, isDirectory: true)
        guard fileManager.fileExists(atPath: runDir.path) else {
            throw RunAdminError.runNotFound(runID)
        }

        let stateFile = runDir.appendingPathComponent("run-state.json", isDirectory: false)
        guard fileManager.fileExists(atPath: stateFile.path) else {
            throw RunAdminError.missingRunState(runID)
        }

        let store = RunStateStore(fileURL: stateFile, fileManager: fileManager)
        let current = try store.read().currentState
        if isTerminal(current) {
            return KillResult(runID: runID, finalState: current)
        }

        if force {
            try store.appendTransition(state: .failed, note: "force stop requested by vmctl kill --force")
            return KillResult(runID: runID, finalState: .failed)
        }

        try store.appendTransition(state: .stopping, note: "graceful shutdown requested by vmctl kill")
        try store.appendTransition(state: .stopped, note: "run stopped by vmctl kill")
        return KillResult(runID: runID, finalState: .stopped)
    }

    public func gc(olderThan: TimeInterval, includeNonTerminal: Bool) throws -> GCResult {
        let runsDir = AppPaths.resolve(env: env).runsDir
        guard fileManager.fileExists(atPath: runsDir.path) else {
            return GCResult(removedRunIDs: [], skippedRunIDs: [])
        }
        let now = Date()
        let entries = try fileManager.contentsOfDirectory(
            at: runsDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        var removed: [String] = []
        var skipped: [String] = []

        for entry in entries {
            let values = try entry.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            guard values.isDirectory == true else {
                continue
            }
            let runID = entry.lastPathComponent
            let modifiedAt = values.contentModificationDate ?? .distantFuture
            if now.timeIntervalSince(modifiedAt) < olderThan {
                skipped.append(runID)
                continue
            }

            let stateFile = entry.appendingPathComponent("run-state.json", isDirectory: false)
            let state: RunLifecycleState?
            if fileManager.fileExists(atPath: stateFile.path) {
                state = try? RunStateStore(fileURL: stateFile, fileManager: fileManager).read().currentState
            } else {
                state = nil
            }

            if includeNonTerminal || state == nil || isTerminal(state!) {
                try fileManager.removeItem(at: entry)
                removed.append(runID)
            } else {
                skipped.append(runID)
            }
        }

        return GCResult(removedRunIDs: removed.sorted(), skippedRunIDs: skipped.sorted())
    }

    public func listRuns() throws -> [String] {
        let runsDir = AppPaths.resolve(env: env).runsDir
        guard fileManager.fileExists(atPath: runsDir.path) else {
            return []
        }
        return try fileManager
            .contentsOfDirectory(atPath: runsDir.path)
            .sorted()
    }

    private func isTerminal(_ state: RunLifecycleState) -> Bool {
        state == .stopped || state == .failed
    }
}

