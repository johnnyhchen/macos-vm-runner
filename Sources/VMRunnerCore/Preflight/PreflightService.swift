import Foundation

public struct PreflightService {
    private let probe: FileSystemProbe
    private let fileManager: FileManager

    public init(probe: FileSystemProbe = SystemFileSystemProbe(), fileManager: FileManager = .default) {
        self.probe = probe
        self.fileManager = fileManager
    }

    public func run(paths: AppPaths, config: RunnerConfig, allowFullCopy: Bool) throws -> PreflightResult {
        try fileManager.createDirectory(at: paths.runsDir, withIntermediateDirectories: true)

        let filesystemType = try probe.filesystemType(at: paths.runsDir.path)
        let normalized = filesystemType.lowercased()
        let availableGiB = try probe.availableDiskGiB(at: paths.runsDir)
        let runCount = countExistingRuns(in: paths.runsDir)
        let requiredGiB = config.diskHeadroom.diskReserveGiB
            + (config.diskHeadroom.expectedDirtyGiBPerRun * max(1, runCount + 1))

        guard availableGiB >= requiredGiB else {
            throw PreflightError.insufficientDisk(requiredGiB: requiredGiB, availableGiB: availableGiB)
        }

        if normalized != "apfs" {
            guard allowFullCopy else {
                throw PreflightError.unsupportedFilesystem(found: filesystemType)
            }
            return PreflightResult(filesystemType: filesystemType, freeDiskGiB: availableGiB, cloneMode: .fullCopy)
        }

        let cloneSupported = try probe.supportsClonefile(in: paths.runsDir)
        if cloneSupported {
            return PreflightResult(filesystemType: filesystemType, freeDiskGiB: availableGiB, cloneMode: .apfsCOW)
        }

        guard allowFullCopy else {
            throw PreflightError.cloneNotSupported(filesystem: filesystemType)
        }
        return PreflightResult(filesystemType: filesystemType, freeDiskGiB: availableGiB, cloneMode: .fullCopy)
    }

    private func countExistingRuns(in runsDir: URL) -> Int {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: runsDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        return contents.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }.count
    }
}

