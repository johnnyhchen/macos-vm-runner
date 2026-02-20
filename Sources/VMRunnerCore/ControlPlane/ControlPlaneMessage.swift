import Foundation

public enum ControlPlaneMessageType: String, Codable, Equatable, Sendable {
    case hello
    case ready
    case error
    case shutdownRequest = "shutdown-request"
    case shutdownAck = "shutdown-ack"
}

public enum ControlPlaneErrorCode: String, Codable, Equatable, Sendable {
    case bootstrapFailed = "bootstrap_failed"
    case unsupportedSchema = "unsupported_schema"
    case internalError = "internal_error"
}

public struct ControlPlaneMessage: Codable, Equatable, Sendable {
    public static let schemaVersion = 1

    public let schemaVersion: Int
    public let type: ControlPlaneMessageType
    public let bootID: String
    public let errorCode: ControlPlaneErrorCode?
    public let detail: String?
    public let timestamp: Date

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case type
        case bootID = "boot_id"
        case errorCode = "error_code"
        case detail
        case timestamp
    }

    public init(
        type: ControlPlaneMessageType,
        bootID: String,
        errorCode: ControlPlaneErrorCode? = nil,
        detail: String? = nil,
        timestamp: Date = Date()
    ) {
        self.schemaVersion = Self.schemaVersion
        self.type = type
        self.bootID = bootID
        self.errorCode = errorCode
        self.detail = detail
        self.timestamp = timestamp
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try container.decode(Int.self, forKey: .schemaVersion)
        guard decodedVersion == Self.schemaVersion else {
            throw SchemaError.versionMismatch(
                schema: "control-plane-message",
                expected: Self.schemaVersion,
                found: decodedVersion
            )
        }
        schemaVersion = decodedVersion
        type = try container.decode(ControlPlaneMessageType.self, forKey: .type)
        bootID = try container.decode(String.self, forKey: .bootID)
        errorCode = try container.decodeIfPresent(ControlPlaneErrorCode.self, forKey: .errorCode)
        detail = try container.decodeIfPresent(String.self, forKey: .detail)
        timestamp = try container.decode(Date.self, forKey: .timestamp)
    }
}

