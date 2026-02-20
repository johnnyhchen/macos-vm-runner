import Foundation

public struct ConfigStore {
    private let fileManager: FileManager
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    public init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    public func load(paths: AppPaths) throws -> RunnerConfig {
        let data = try Data(contentsOf: paths.configFile)
        let parsed = try decoder.decode(RunnerConfig.self, from: data)
        return try parsed.validated()
    }

    public func loadOrCreate(paths: AppPaths) throws -> RunnerConfig {
        try ensureDirectory(paths.configDir)
        if fileManager.fileExists(atPath: paths.configFile.path) {
            return try load(paths: paths)
        }

        let defaults = RunnerConfig.defaults(paths: paths)
        try save(config: defaults, paths: paths)
        return defaults
    }

    public func save(config: RunnerConfig, paths: AppPaths) throws {
        try ensureDirectory(paths.configDir)
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        try data.write(to: paths.configFile, options: .atomic)
    }

    private func ensureDirectory(_ directory: URL) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}

