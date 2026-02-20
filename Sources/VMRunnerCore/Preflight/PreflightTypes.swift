import Foundation

public enum CloneMode: String, Codable, Equatable, Sendable {
    case apfsCOW = "apfs_cow"
    case fullCopy = "full_copy"
}

public struct PreflightResult: Equatable, Sendable {
    public let filesystemType: String
    public let freeDiskGiB: Int
    public let cloneMode: CloneMode

    public init(filesystemType: String, freeDiskGiB: Int, cloneMode: CloneMode) {
        self.filesystemType = filesystemType
        self.freeDiskGiB = freeDiskGiB
        self.cloneMode = cloneMode
    }
}

public enum PreflightError: Error, Equatable {
    case unsupportedFilesystem(found: String)
    case cloneNotSupported(filesystem: String)
    case insufficientDisk(requiredGiB: Int, availableGiB: Int)
}

extension PreflightError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .unsupportedFilesystem(found):
            return "runs volume filesystem '\(found)' is not APFS. Move the workspace to APFS or pass --allow-full-copy."
        case let .cloneNotSupported(filesystem):
            return "APFS clone semantics unavailable on filesystem '\(filesystem)'. Use --allow-full-copy or relocate runs directory."
        case let .insufficientDisk(requiredGiB, availableGiB):
            return "insufficient disk headroom: need \(requiredGiB) GiB, have \(availableGiB) GiB."
        }
    }
}

