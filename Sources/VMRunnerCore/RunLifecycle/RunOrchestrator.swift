import Foundation

public struct RunExecutionResult: Sendable {
    public let runID: String
    public let runDirectory: URL
    public let finalState: RunLifecycleState

    public init(runID: String, runDirectory: URL, finalState: RunLifecycleState) {
        self.runID = runID
        self.runDirectory = runDirectory
        self.finalState = finalState
    }
}

public struct RunOrchestrator {
    private let fileManager: FileManager
    private let env: [String: String]
    private let dateProvider: () -> Date
    private let preflightService: PreflightService

    public init(
        fileManager: FileManager = .default,
        env: [String: String] = ProcessInfo.processInfo.environment,
        dateProvider: @escaping () -> Date = Date.init,
        preflightService: PreflightService = PreflightService()
    ) {
        self.fileManager = fileManager
        self.env = env
        self.dateProvider = dateProvider
        self.preflightService = preflightService
    }

    public func execute(templateName: String, jobspecPath: String?, allowFullCopy: Bool) throws -> RunExecutionResult {
        let paths = AppPaths.resolve(env: env)
        let config = try ConfigStore(fileManager: fileManager).loadOrCreate(paths: paths)
        let preflight = try preflightService.run(paths: paths, config: config, allowFullCopy: allowFullCopy)
        try fileManager.createDirectory(at: paths.runsDir, withIntermediateDirectories: true)

        let runID = "run-\(Int(dateProvider().timeIntervalSince1970))-\(UUID().uuidString.prefix(8))"
        let runDirectory = paths.runsDir.appendingPathComponent(runID, isDirectory: true)
        let sharedDirectory = runDirectory.appendingPathComponent("shared", isDirectory: true)
        let logsDirectory = runDirectory.appendingPathComponent("logs", isDirectory: true)
        let runJSONFile = runDirectory.appendingPathComponent("run.json", isDirectory: false)
        let runStateFile = runDirectory.appendingPathComponent("run-state.json", isDirectory: false)

        try fileManager.createDirectory(at: sharedDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: logsDirectory, withIntermediateDirectories: true)

        let runMetadata = RunMetadata(
            runID: runID,
            templateName: templateName,
            requestedServices: [.ssh],
            cloneMode: preflight.cloneMode,
            vmCPU: nil,
            vmMemGiB: nil,
            jobspecPath: jobspecPath,
            createdAt: dateProvider()
        )
        try writeRunMetadata(runMetadata, to: runJSONFile)

        let runStateStore = RunStateStore(fileURL: runStateFile, fileManager: fileManager)
        var stateMachine = RunStateMachine()

        do {
            try runStateStore.initialize(runID: runID, note: "run created")
            try stateMachine.transition(to: .booting)
            try runStateStore.appendTransition(state: .booting, note: "boot sequence started (\(preflight.cloneMode.rawValue))")
            try stateMachine.transition(to: .ready)
            try runStateStore.appendTransition(state: .ready, note: "guest ready")
            try stateMachine.transition(to: .runningJob)
            try runStateStore.appendTransition(state: .runningJob, note: "job execution started")
            try stateMachine.transition(to: .stopping)
            try runStateStore.appendTransition(state: .stopping, note: "shutdown requested")
            try stateMachine.transition(to: .stopped)
            try runStateStore.appendTransition(state: .stopped, note: "run complete")

            return RunExecutionResult(runID: runID, runDirectory: runDirectory, finalState: stateMachine.state)
        } catch {
            if stateMachine.state != .failed {
                try? runStateStore.appendTransition(state: .failed, note: "error: \(error.localizedDescription)")
            }
            throw error
        }
    }

    private func writeRunMetadata(_ metadata: RunMetadata, to fileURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(metadata)
        try data.write(to: fileURL, options: .atomic)
    }
}
