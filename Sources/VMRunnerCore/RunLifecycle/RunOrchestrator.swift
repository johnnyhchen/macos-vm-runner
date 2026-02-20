import Foundation
import Darwin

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
    private let controlPlaneClient: any ControlPlaneClient
    private let readinessTimeout: TimeInterval
    private let pollInterval: TimeInterval
    private let simulateGuestSignals: Bool
    private let shouldStop: () -> Bool

    public init(
        fileManager: FileManager = .default,
        env: [String: String] = ProcessInfo.processInfo.environment,
        dateProvider: @escaping () -> Date = Date.init,
        preflightService: PreflightService = PreflightService(),
        controlPlaneClient: any ControlPlaneClient = FileBackedControlPlaneClient(),
        readinessTimeout: TimeInterval = 5,
        pollInterval: TimeInterval = 0.2,
        simulateGuestSignals: Bool = true,
        shouldStop: @escaping () -> Bool = { false }
    ) {
        self.fileManager = fileManager
        self.env = env
        self.dateProvider = dateProvider
        self.preflightService = preflightService
        self.controlPlaneClient = controlPlaneClient
        self.readinessTimeout = readinessTimeout
        self.pollInterval = pollInterval
        self.simulateGuestSignals = simulateGuestSignals
        self.shouldStop = shouldStop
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
        let diskImageFile = runDirectory.appendingPathComponent("disk.img", isDirectory: false)
        let runJSONFile = runDirectory.appendingPathComponent("run.json", isDirectory: false)
        let runStateFile = runDirectory.appendingPathComponent("run-state.json", isDirectory: false)

        try fileManager.createDirectory(at: sharedDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
        try cloneTemplateDisk(templateName: templateName, paths: paths, cloneMode: preflight.cloneMode, destination: diskImageFile)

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
            if shouldStop() {
                try runStateStore.appendTransition(state: .stopping, note: "interrupted before boot")
                try runStateStore.appendTransition(state: .stopped, note: "run stopped on signal")
                return RunExecutionResult(runID: runID, runDirectory: runDirectory, finalState: .stopped)
            }
            try stateMachine.transition(to: .booting)
            try runStateStore.appendTransition(state: .booting, note: "boot sequence started (\(preflight.cloneMode.rawValue))")
            if simulateGuestSignals {
                try emitSimulatedGuestReadySignals(sharedDirectory: sharedDirectory)
            }
            let readySignal = try controlPlaneClient.waitForReady(
                sharedDirectory: sharedDirectory,
                timeout: readinessTimeout,
                pollInterval: pollInterval
            )
            try stateMachine.transition(to: .ready)
            try runStateStore.appendTransition(state: .ready, note: "guest ready via control plane boot_id=\(readySignal.bootID)")
            try stateMachine.transition(to: .runningJob)
            try runStateStore.appendTransition(state: .runningJob, note: "job execution started")
            if shouldStop() {
                try stateMachine.transition(to: .stopping)
                try runStateStore.appendTransition(state: .stopping, note: "interrupt received; shutting down")
                try stateMachine.transition(to: .stopped)
                try runStateStore.appendTransition(state: .stopped, note: "graceful stop on signal")
                return RunExecutionResult(runID: runID, runDirectory: runDirectory, finalState: .stopped)
            }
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

    private func cloneTemplateDisk(
        templateName: String,
        paths: AppPaths,
        cloneMode: CloneMode,
        destination: URL
    ) throws {
        let source = paths.templatesDir
            .appendingPathComponent(templateName, isDirectory: true)
            .appendingPathComponent("disk.img", isDirectory: false)
        if !fileManager.fileExists(atPath: source.path) {
            let parent = source.deletingLastPathComponent()
            try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
            try Data("placeholder-template-disk".utf8).write(to: source, options: .atomic)
        }

        switch cloneMode {
        case .apfsCOW:
            if clonefile(source.path, destination.path, 0) != 0 {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        case .fullCopy:
            try fileManager.copyItem(at: source, to: destination)
        }
    }

    private func emitSimulatedGuestReadySignals(sharedDirectory: URL) throws {
        let bootID = "boot-\(UUID().uuidString.prefix(8))"
        let ready = ReadySignal(bootID: bootID, phase: "ready", ok: true, errors: [], updatedAt: dateProvider())
        let readyFile = sharedDirectory.appendingPathComponent("ready.json", isDirectory: false)
        let messageFile = sharedDirectory.appendingPathComponent("vsock-messages.jsonl", isDirectory: false)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let readyData = try encoder.encode(ready)
        try readyData.write(to: readyFile, options: .atomic)

        let messageEncoder = JSONEncoder()
        messageEncoder.dateEncodingStrategy = .iso8601
        let hello = ControlPlaneMessage(type: .hello, bootID: bootID, detail: "simulated guest bootstrap")
        let readyMessage = ControlPlaneMessage(type: .ready, bootID: bootID, detail: "simulated ready")
        let helloLine = try String(data: messageEncoder.encode(hello), encoding: .utf8)
        let readyLine = try String(data: messageEncoder.encode(readyMessage), encoding: .utf8)
        guard let helloLine, let readyLine else {
            throw ControlPlaneError.invalidReadySignal("failed to encode control-plane messages as UTF-8")
        }
        let content = "\(helloLine)\n\(readyLine)\n"
        guard let contentData = content.data(using: .utf8) else {
            throw ControlPlaneError.invalidReadySignal("failed to serialize vsock message log")
        }
        try contentData.write(to: messageFile, options: .atomic)
    }

    private func writeRunMetadata(_ metadata: RunMetadata, to fileURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(metadata)
        try data.write(to: fileURL, options: .atomic)
    }
}
