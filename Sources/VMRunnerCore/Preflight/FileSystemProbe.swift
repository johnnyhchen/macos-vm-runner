import Foundation
import Darwin

public protocol FileSystemProbe {
    func filesystemType(at path: String) throws -> String
    func availableDiskGiB(at directory: URL) throws -> Int
    func supportsClonefile(in directory: URL) throws -> Bool
}

public struct SystemFileSystemProbe: FileSystemProbe {
    public init() {}

    public func filesystemType(at path: String) throws -> String {
        var info = statfs()
        guard statfs(path, &info) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return withUnsafePointer(to: &info.f_fstypename) { pointer -> String in
            pointer.withMemoryRebound(to: CChar.self, capacity: Int(MFSNAMELEN)) { ccharPointer in
                String(cString: ccharPointer)
            }
        }
    }

    public func availableDiskGiB(at directory: URL) throws -> Int {
        let values = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        let bytes = values.volumeAvailableCapacityForImportantUsage ?? 0
        return max(0, Int(bytes / 1_073_741_824))
    }

    public func supportsClonefile(in directory: URL) throws -> Bool {
        let source = directory.appendingPathComponent(".clone-source-\(UUID().uuidString)")
        let target = directory.appendingPathComponent(".clone-target-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: target)
        }

        guard let probeData = "probe".data(using: .utf8) else {
            throw POSIXError(.EIO)
        }
        try probeData.write(to: source)
        if clonefile(source.path, target.path, 0) == 0 {
            return true
        }
        let code = POSIXErrorCode(rawValue: errno)
        if code == .ENOTSUP || code == .EXDEV {
            return false
        }
        throw POSIXError(code ?? .EIO)
    }
}
