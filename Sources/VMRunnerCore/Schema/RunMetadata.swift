import Foundation

public enum RunService: String, Codable, Equatable, Sendable {
    case ssh
    case vnc
}

public struct RunMetadata: Codable, Equatable, Sendable {
    public static let schemaVersion = 1

    public let schemaVersion: Int
    public let runID: String
    public let templateName: String
    public let requestedServices: [RunService]
    public let cloneMode: CloneMode?
    public let diskImagePath: String?
    public let hardwareModelPath: String?
    public let machineIdentifierPath: String?
    public let auxiliaryStoragePath: String?
    public let vmCPU: Int?
    public let vmMemGiB: Int?
    public let macAddress: String?
    public let jobspecPath: String?
    public let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case runID = "run_id"
        case templateName = "template_name"
        case requestedServices = "requested_services"
        case cloneMode = "clone_mode"
        case diskImagePath = "disk_image_path"
        case hardwareModelPath = "hardware_model_path"
        case machineIdentifierPath = "machine_identifier_path"
        case auxiliaryStoragePath = "auxiliary_storage_path"
        case vmCPU = "vm_cpu"
        case vmMemGiB = "vm_mem_gib"
        case macAddress = "mac_address"
        case jobspecPath = "jobspec_path"
        case createdAt = "created_at"
    }

    public init(
        runID: String,
        templateName: String,
        requestedServices: [RunService],
        cloneMode: CloneMode?,
        diskImagePath: String?,
        hardwareModelPath: String?,
        machineIdentifierPath: String?,
        auxiliaryStoragePath: String?,
        vmCPU: Int?,
        vmMemGiB: Int?,
        macAddress: String? = nil,
        jobspecPath: String?,
        createdAt: Date = Date()
    ) {
        self.schemaVersion = Self.schemaVersion
        self.runID = runID
        self.templateName = templateName
        self.requestedServices = requestedServices
        self.cloneMode = cloneMode
        self.diskImagePath = diskImagePath
        self.hardwareModelPath = hardwareModelPath
        self.machineIdentifierPath = machineIdentifierPath
        self.auxiliaryStoragePath = auxiliaryStoragePath
        self.vmCPU = vmCPU
        self.vmMemGiB = vmMemGiB
        self.macAddress = macAddress
        self.jobspecPath = jobspecPath
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try container.decode(Int.self, forKey: .schemaVersion)
        guard decodedVersion == Self.schemaVersion else {
            throw SchemaError.versionMismatch(schema: "run.json", expected: Self.schemaVersion, found: decodedVersion)
        }

        schemaVersion = decodedVersion
        runID = try container.decode(String.self, forKey: .runID)
        templateName = try container.decode(String.self, forKey: .templateName)
        requestedServices = try container.decode([RunService].self, forKey: .requestedServices)
        cloneMode = try container.decodeIfPresent(CloneMode.self, forKey: .cloneMode)
        diskImagePath = try container.decodeIfPresent(String.self, forKey: .diskImagePath)
        hardwareModelPath = try container.decodeIfPresent(String.self, forKey: .hardwareModelPath)
        machineIdentifierPath = try container.decodeIfPresent(String.self, forKey: .machineIdentifierPath)
        auxiliaryStoragePath = try container.decodeIfPresent(String.self, forKey: .auxiliaryStoragePath)
        vmCPU = try container.decodeIfPresent(Int.self, forKey: .vmCPU)
        vmMemGiB = try container.decodeIfPresent(Int.self, forKey: .vmMemGiB)
        macAddress = try container.decodeIfPresent(String.self, forKey: .macAddress)
        jobspecPath = try container.decodeIfPresent(String.self, forKey: .jobspecPath)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
    }
}
