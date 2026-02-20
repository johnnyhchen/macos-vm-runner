import Foundation

public struct DoctorResult: Sendable {
    public let paths: AppPaths
    public let config: RunnerConfig
    public let preflight: PreflightResult

    public init(paths: AppPaths, config: RunnerConfig, preflight: PreflightResult) {
        self.paths = paths
        self.config = config
        self.preflight = preflight
    }

    public func lines() -> [String] {
        [
            "doctor ok",
            "base_data_dir: \(paths.baseDataDir.path)",
            "config_file: \(paths.configFile.path)",
            "templates_dir: \(paths.templatesDir.path)",
            "runs_dir: \(paths.runsDir.path)",
            "schema_version: \(config.schemaVersion)",
            "default_network_mode: \(config.defaultNetworkMode.rawValue)",
            "vm_cpu: \(config.vmCPU)",
            "vm_mem_gib: \(config.vmMemGiB)",
            "filesystem_type: \(preflight.filesystemType)",
            "clone_mode: \(preflight.cloneMode.rawValue)",
            "free_disk_gib: \(preflight.freeDiskGiB)",
        ]
    }
}

public enum DoctorService {
    public static func run(
        env: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) throws -> DoctorResult {
        let paths = AppPaths.resolve(env: env)
        let configStore = ConfigStore(fileManager: fileManager)
        let preflightService = PreflightService(fileManager: fileManager)

        try fileManager.createDirectory(at: paths.baseDataDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: paths.configDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: paths.templatesDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: paths.runsDir, withIntermediateDirectories: true)

        let config = try configStore.loadOrCreate(paths: paths)
        let preflight = try preflightService.run(paths: paths, config: config, allowFullCopy: false)
        return DoctorResult(paths: paths, config: config, preflight: preflight)
    }
}
