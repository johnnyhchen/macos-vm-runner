import Foundation

public enum NetworkMode: String, Codable, Equatable, Sendable {
    case nat
    case bridged
}

public struct SSHKeyConfig: Codable, Equatable, Sendable {
    public var privateKeyPath: String

    public init(privateKeyPath: String) {
        self.privateKeyPath = privateKeyPath
    }
}

public struct ConcurrencyPolicy: Codable, Equatable, Sendable {
    public var hostReserveGiB: Int
    public var userOverride: Int?

    public init(hostReserveGiB: Int, userOverride: Int?) {
        self.hostReserveGiB = hostReserveGiB
        self.userOverride = userOverride
    }
}

public struct DiskHeadroomPolicy: Codable, Equatable, Sendable {
    public var diskReserveGiB: Int
    public var expectedDirtyGiBPerRun: Int

    public init(diskReserveGiB: Int, expectedDirtyGiBPerRun: Int) {
        self.diskReserveGiB = diskReserveGiB
        self.expectedDirtyGiBPerRun = expectedDirtyGiBPerRun
    }
}

public struct RunnerConfig: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var defaultTemplateName: String?
    public var vmCPU: Int
    public var vmMemGiB: Int
    public var defaultNetworkMode: NetworkMode
    public var allowBridgedNetworking: Bool
    public var ssh: SSHKeyConfig
    public var concurrency: ConcurrencyPolicy
    public var diskHeadroom: DiskHeadroomPolicy

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case defaultTemplateName = "default_template_name"
        case vmCPU = "vm_cpu"
        case vmMemGiB = "vm_mem_gib"
        case defaultNetworkMode = "default_network_mode"
        case allowBridgedNetworking = "allow_bridged_networking"
        case ssh
        case concurrency
        case diskHeadroom = "disk_headroom"
    }

    public init(
        schemaVersion: Int,
        defaultTemplateName: String?,
        vmCPU: Int,
        vmMemGiB: Int,
        defaultNetworkMode: NetworkMode,
        allowBridgedNetworking: Bool,
        ssh: SSHKeyConfig,
        concurrency: ConcurrencyPolicy,
        diskHeadroom: DiskHeadroomPolicy
    ) {
        self.schemaVersion = schemaVersion
        self.defaultTemplateName = defaultTemplateName
        self.vmCPU = vmCPU
        self.vmMemGiB = vmMemGiB
        self.defaultNetworkMode = defaultNetworkMode
        self.allowBridgedNetworking = allowBridgedNetworking
        self.ssh = ssh
        self.concurrency = concurrency
        self.diskHeadroom = diskHeadroom
    }

    public static func defaults(paths: AppPaths) -> RunnerConfig {
        let keyPath = paths.baseDataDir
            .appendingPathComponent("keys", isDirectory: true)
            .appendingPathComponent("runner_ed25519", isDirectory: false)
            .path

        return RunnerConfig(
            schemaVersion: RunnerConfig.currentSchemaVersion,
            defaultTemplateName: nil,
            vmCPU: 2,
            vmMemGiB: 8,
            defaultNetworkMode: .nat,
            allowBridgedNetworking: false,
            ssh: SSHKeyConfig(privateKeyPath: keyPath),
            concurrency: ConcurrencyPolicy(hostReserveGiB: 8, userOverride: nil),
            diskHeadroom: DiskHeadroomPolicy(diskReserveGiB: 30, expectedDirtyGiBPerRun: 20)
        )
    }
}

public enum ConfigError: Error, Equatable {
    case schemaVersionMismatch(expected: Int, found: Int)
    case invalidValue(field: String, value: String)
}

extension ConfigError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .schemaVersionMismatch(expected, found):
            return "config schema version mismatch (expected \(expected), found \(found))"
        case let .invalidValue(field, value):
            return "invalid config value for \(field): \(value)"
        }
    }
}

extension RunnerConfig {
    public func validated() throws -> RunnerConfig {
        guard schemaVersion == RunnerConfig.currentSchemaVersion else {
            throw ConfigError.schemaVersionMismatch(expected: RunnerConfig.currentSchemaVersion, found: schemaVersion)
        }
        guard vmCPU > 0 else {
            throw ConfigError.invalidValue(field: "vm_cpu", value: "\(vmCPU)")
        }
        guard vmMemGiB > 0 else {
            throw ConfigError.invalidValue(field: "vm_mem_gib", value: "\(vmMemGiB)")
        }
        guard concurrency.hostReserveGiB >= 0 else {
            throw ConfigError.invalidValue(field: "concurrency.hostReserveGiB", value: "\(concurrency.hostReserveGiB)")
        }
        guard diskHeadroom.diskReserveGiB >= 0 else {
            throw ConfigError.invalidValue(field: "disk_headroom.diskReserveGiB", value: "\(diskHeadroom.diskReserveGiB)")
        }
        guard diskHeadroom.expectedDirtyGiBPerRun > 0 else {
            throw ConfigError.invalidValue(
                field: "disk_headroom.expectedDirtyGiBPerRun",
                value: "\(diskHeadroom.expectedDirtyGiBPerRun)"
            )
        }
        return self
    }
}

