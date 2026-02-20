import Foundation

public struct ReadySignal: Codable, Equatable, Sendable {
    public static let schemaVersion = 1

    public let schemaVersion: Int
    public let bootID: String
    public let phase: String
    public let ok: Bool
    public let errors: [String]
    public let updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case bootID = "boot_id"
        case phase
        case ok
        case errors
        case updatedAt = "updated_at"
    }

    public init(bootID: String, phase: String, ok: Bool, errors: [String], updatedAt: Date = Date()) {
        self.schemaVersion = Self.schemaVersion
        self.bootID = bootID
        self.phase = phase
        self.ok = ok
        self.errors = errors
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try container.decode(Int.self, forKey: .schemaVersion)
        guard decodedVersion == Self.schemaVersion else {
            throw SchemaError.versionMismatch(schema: "shared/ready.json", expected: Self.schemaVersion, found: decodedVersion)
        }
        schemaVersion = decodedVersion
        bootID = try container.decode(String.self, forKey: .bootID)
        phase = try container.decode(String.self, forKey: .phase)
        ok = try container.decode(Bool.self, forKey: .ok)
        errors = try container.decode([String].self, forKey: .errors)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }
}

