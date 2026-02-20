import Foundation

public enum SchemaError: Error, Equatable {
    case versionMismatch(schema: String, expected: Int, found: Int)
}

extension SchemaError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .versionMismatch(schema, expected, found):
            return "\(schema) schema version mismatch (expected \(expected), found \(found))"
        }
    }
}

