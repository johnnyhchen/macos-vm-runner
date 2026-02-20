import Foundation

public struct AppPaths: Equatable, Sendable {
    public let baseDataDir: URL
    public let configDir: URL
    public let templatesDir: URL
    public let runsDir: URL
    public let configFile: URL

    public static func resolve(
        env: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    ) -> AppPaths {
        let configuredBaseDir: URL
        if let override = env["MACOS_VM_RUNNER_HOME"], !override.isEmpty {
            let expanded = NSString(string: override).expandingTildeInPath
            configuredBaseDir = URL(fileURLWithPath: expanded, isDirectory: true)
        } else {
            configuredBaseDir = homeDirectory
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Application Support", isDirectory: true)
                .appendingPathComponent("macos-vm-runner", isDirectory: true)
        }

        let configDir = homeDirectory
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Preferences", isDirectory: true)
            .appendingPathComponent("macos-vm-runner", isDirectory: true)

        return AppPaths(
            baseDataDir: configuredBaseDir,
            configDir: configDir,
            templatesDir: configuredBaseDir.appendingPathComponent("templates", isDirectory: true),
            runsDir: configuredBaseDir.appendingPathComponent("runs", isDirectory: true),
            configFile: configDir.appendingPathComponent("config.json", isDirectory: false)
        )
    }
}

