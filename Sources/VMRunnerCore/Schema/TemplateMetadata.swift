import Foundation

public struct TemplateMetadata: Codable, Equatable, Sendable {
    public static let schemaVersion = 1

    public let schemaVersion: Int
    public let name: String
    public let hardwareModelPath: String
    public let diskImagePath: String
    public let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case name
        case hardwareModelPath = "hardware_model_path"
        case diskImagePath = "disk_image_path"
        case createdAt = "created_at"
    }

    public init(name: String, hardwareModelPath: String, diskImagePath: String, createdAt: Date = Date()) {
        self.schemaVersion = Self.schemaVersion
        self.name = name
        self.hardwareModelPath = hardwareModelPath
        self.diskImagePath = diskImagePath
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try container.decode(Int.self, forKey: .schemaVersion)
        guard decodedVersion == Self.schemaVersion else {
            throw SchemaError.versionMismatch(schema: "template.json", expected: Self.schemaVersion, found: decodedVersion)
        }
        schemaVersion = decodedVersion
        name = try container.decode(String.self, forKey: .name)
        hardwareModelPath = try container.decode(String.self, forKey: .hardwareModelPath)
        diskImagePath = try container.decode(String.self, forKey: .diskImagePath)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
    }
}

