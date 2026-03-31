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

public struct PreparedRun: Sendable {
    public let runID: String
    public let runDirectory: URL
    public let cloneMode: CloneMode

    public init(runID: String, runDirectory: URL, cloneMode: CloneMode) {
        self.runID = runID
        self.runDirectory = runDirectory
        self.cloneMode = cloneMode
    }
}

public enum RunOrchestratorError: Error, Equatable {
    case missingTemplateArtifact(path: String)
}

extension RunOrchestratorError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .missingTemplateArtifact(path):
            return "missing template artifact: \(path)"
        }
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

    public func prepareRun(templateName: String, jobspecPath: String?, allowFullCopy: Bool) throws -> PreparedRun {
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

        let artifacts = try materializeTemplateArtifacts(
            templateName: templateName,
            paths: paths,
            cloneMode: preflight.cloneMode,
            runDirectory: runDirectory
        )

        let macAddress = generateLocallyAdministeredMAC()

        let runMetadata = RunMetadata(
            runID: runID,
            templateName: templateName,
            requestedServices: [.ssh, .vnc],
            cloneMode: preflight.cloneMode,
            diskImagePath: artifacts.diskImageURL.path,
            hardwareModelPath: artifacts.hardwareModelURL.path,
            machineIdentifierPath: artifacts.machineIdentifierURL.path,
            auxiliaryStoragePath: artifacts.auxiliaryStorageURL.path,
            vmCPU: config.vmCPU,
            vmMemGiB: config.vmMemGiB,
            macAddress: macAddress,
            jobspecPath: jobspecPath,
            createdAt: dateProvider()
        )
        try writeRunMetadata(runMetadata, to: runJSONFile)

        let runStateStore = RunStateStore(fileURL: runStateFile, fileManager: fileManager)
        try runStateStore.initialize(runID: runID, note: "run created")

        return PreparedRun(runID: runID, runDirectory: runDirectory, cloneMode: preflight.cloneMode)
    }

    public func execute(templateName: String, jobspecPath: String?, allowFullCopy: Bool) throws -> RunExecutionResult {
        let preparedRun = try prepareRun(templateName: templateName, jobspecPath: jobspecPath, allowFullCopy: allowFullCopy)
        let runID = preparedRun.runID
        let runDirectory = preparedRun.runDirectory
        let preflightCloneMode = preparedRun.cloneMode
        let sharedDirectory = runDirectory.appendingPathComponent("shared", isDirectory: true)
        let runStateFile = runDirectory.appendingPathComponent("run-state.json", isDirectory: false)

        let runStateStore = RunStateStore(fileURL: runStateFile, fileManager: fileManager)
        var stateMachine = RunStateMachine()

        do {
            if shouldStop() {
                try runStateStore.appendTransition(state: .stopping, note: "interrupted before boot")
                try runStateStore.appendTransition(state: .stopped, note: "run stopped on signal")
                return RunExecutionResult(runID: runID, runDirectory: runDirectory, finalState: .stopped)
            }
            try stateMachine.transition(to: .booting)
            try runStateStore.appendTransition(state: .booting, note: "boot sequence started (\(preflightCloneMode.rawValue))")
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

    private struct RunArtifactPaths {
        let diskImageURL: URL
        let hardwareModelURL: URL
        let machineIdentifierURL: URL
        let auxiliaryStorageURL: URL
    }

    private func materializeTemplateArtifacts(
        templateName: String,
        paths: AppPaths,
        cloneMode: CloneMode,
        runDirectory: URL
    ) throws -> RunArtifactPaths {
        let templateDirectory = resolveTemplateDirectory(templateName: templateName, paths: paths)
        let templateDisk = try resolveExistingArtifact(
            in: templateDirectory,
            candidates: ["disk.img", "Disk.img"],
            label: "disk image"
        )
        let templateHardwareModel = try resolveExistingArtifact(
            in: templateDirectory,
            candidates: ["hardware-model.bin", "HardwareModel"],
            label: "hardware model"
        )
        let templateMachineIdentifier = try resolveExistingArtifact(
            in: templateDirectory,
            candidates: ["machine-id.bin", "MachineIdentifier"],
            label: "machine identifier"
        )
        let templateAuxiliaryStorage = try resolveExistingArtifact(
            in: templateDirectory,
            candidates: ["aux.img", "AuxiliaryStorage"],
            label: "auxiliary storage"
        )

        let diskDestination = runDirectory.appendingPathComponent("disk.img", isDirectory: false)
        let hardwareModelDestination = runDirectory.appendingPathComponent("hardware-model.bin", isDirectory: false)
        let machineIdentifierDestination = runDirectory.appendingPathComponent("machine-id.bin", isDirectory: false)
        let auxiliaryStorageDestination = runDirectory.appendingPathComponent("aux.img", isDirectory: false)

        try cloneOrCopyFile(source: templateDisk, destination: diskDestination, cloneMode: cloneMode)
        try copyFile(source: templateHardwareModel, destination: hardwareModelDestination)
        try copyFile(source: templateMachineIdentifier, destination: machineIdentifierDestination)
        try cloneOrCopyFile(source: templateAuxiliaryStorage, destination: auxiliaryStorageDestination, cloneMode: cloneMode)

        return RunArtifactPaths(
            diskImageURL: diskDestination,
            hardwareModelURL: hardwareModelDestination,
            machineIdentifierURL: machineIdentifierDestination,
            auxiliaryStorageURL: auxiliaryStorageDestination
        )
    }

    private func resolveTemplateDirectory(templateName: String, paths: AppPaths) -> URL {
        if templateName.hasPrefix("/") || templateName.hasPrefix("~") {
            let expanded = NSString(string: templateName).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true)
        }
        return paths.templatesDir.appendingPathComponent(templateName, isDirectory: true)
    }

    private func resolveExistingArtifact(
        in directory: URL,
        candidates: [String],
        label: String
    ) throws -> URL {
        for candidate in candidates {
            let path = directory.appendingPathComponent(candidate, isDirectory: false)
            if fileManager.fileExists(atPath: path.path) {
                return path
            }
        }
        let expected = candidates
            .map { directory.appendingPathComponent($0, isDirectory: false).path }
            .joined(separator: " or ")
        throw RunOrchestratorError.missingTemplateArtifact(path: "\(label) expected at \(expected)")
    }

    private func copyFile(source: URL, destination: URL) throws {
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: source, to: destination)
    }

    private func cloneOrCopyFile(source: URL, destination: URL, cloneMode: CloneMode) throws {
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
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

    private func generateLocallyAdministeredMAC() -> String {
        let bytes = [0x02, Int.random(in: 0...255), Int.random(in: 0...255),
                     Int.random(in: 0...255), Int.random(in: 0...255), Int.random(in: 0...255)]
        return bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
    }

    private func writeRunMetadata(_ metadata: RunMetadata, to fileURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(metadata)
        try data.write(to: fileURL, options: .atomic)
    }
}
