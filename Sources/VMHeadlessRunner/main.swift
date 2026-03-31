import AppKit
import ArgumentParser
import Foundation
import Virtualization
import VMRunnerCore

@main
struct VMHeadlessRunnerCLI: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "VMHeadlessRunner",
        abstract: "Run a macOS VM headlessly (no window, no Dock icon, no focus steal)."
    )

    @Option(name: .long, help: "Run directory path.")
    var runDir: String

    @Flag(name: .long, help: "Restore from saved VM state instead of cold boot.")
    var restore = false

    mutating func run() throws {
        let runDirectory = URL(fileURLWithPath: runDir, isDirectory: true)
        let runtime = try HeadlessRuntimeController(runDirectory: runDirectory, restoreFromSave: restore)
        NSApplication.shared.delegate = runtime
        // .prohibited = no Dock icon, no menu bar, no focus steal
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.run()
    }
}

final class HeadlessRuntimeController: NSObject, NSApplicationDelegate, VZVirtualMachineDelegate {
    private let runDirectory: URL
    private let runMetadata: RunMetadata
    private let runStateStore: RunStateStore
    private let pidFileURL: URL
    private let saveFileURL: URL
    private let restoreFromSave: Bool

    private var virtualMachine: VZVirtualMachine?
    private var startupError: Error?
    private var suspendSignalSource: DispatchSourceSignal?

    init(runDirectory: URL, restoreFromSave: Bool) throws {
        self.runDirectory = runDirectory
        self.restoreFromSave = restoreFromSave
        let runJSON = runDirectory.appendingPathComponent("run.json", isDirectory: false)
        let runStateJSON = runDirectory.appendingPathComponent("run-state.json", isDirectory: false)
        self.pidFileURL = runDirectory.appendingPathComponent("headless.pid", isDirectory: false)
        self.saveFileURL = runDirectory.appendingPathComponent("vm-state.vzvmsave", isDirectory: false)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.runMetadata = try decoder.decode(RunMetadata.self, from: Data(contentsOf: runJSON))
        self.runStateStore = RunStateStore(fileURL: runStateJSON)

        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try persistPID()
            try startVirtualMachine()
            installSuspendHandler()
        } catch {
            startupError = error
            try? runStateStore.appendTransition(state: .failed, note: "headless startup failed: \(error.localizedDescription)")
            fputs("VMHeadlessRunner error: \(error.localizedDescription)\n", stderr)
            NSApplication.shared.terminate(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        defer { try? FileManager.default.removeItem(at: pidFileURL) }
        if let startupError {
            fputs("VMHeadlessRunner error: \(startupError.localizedDescription)\n", stderr)
            return
        }
        guard let current = try? runStateStore.read().currentState else {
            return
        }
        if current != .stopped && current != .failed && current != .suspended {
            try? runStateStore.appendTransition(state: .stopping, note: "headless runner terminated")
            try? runStateStore.appendTransition(state: .stopped, note: "headless runner closed")
        }
    }

    private func persistPID() throws {
        guard let data = String(ProcessInfo.processInfo.processIdentifier).data(using: .utf8) else {
            throw ValidationError("failed to serialize headless runner pid")
        }
        try data.write(to: pidFileURL, options: .atomic)
    }

    private func installSuspendHandler() {
        // Ignore default SIGUSR1 behavior
        signal(SIGUSR1, SIG_IGN)
        // Use DispatchSource for reliable signal handling (works with .prohibited activation policy)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            fputs("VMHeadlessRunner: received SIGUSR1, suspending...\n", stderr)
            self.suspendSignalSource?.cancel()
            self.suspendVM()
        }
        source.resume()
        self.suspendSignalSource = source
    }

    private func startVirtualMachine() throws {
        guard let diskImagePath = runMetadata.diskImagePath else {
            throw ValidationError("run metadata missing disk_image_path")
        }
        guard let hardwareModelPath = runMetadata.hardwareModelPath else {
            throw ValidationError("run metadata missing hardware_model_path")
        }
        guard let machineIdentifierPath = runMetadata.machineIdentifierPath else {
            throw ValidationError("run metadata missing machine_identifier_path")
        }
        guard let auxiliaryStoragePath = runMetadata.auxiliaryStoragePath else {
            throw ValidationError("run metadata missing auxiliary_storage_path")
        }

        let sharedDir = runDirectory.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: sharedDir, withIntermediateDirectories: true)

        let buildRequest = VMConfigurationBuildRequest(
            platform: .persisted(
                hardwareModelData: try Data(contentsOf: URL(fileURLWithPath: hardwareModelPath)),
                machineIdentifierData: try Data(contentsOf: URL(fileURLWithPath: machineIdentifierPath)),
                auxiliaryStorageURL: URL(fileURLWithPath: auxiliaryStoragePath)
            ),
            cpuCount: runMetadata.vmCPU ?? 2,
            memoryBytes: UInt64(runMetadata.vmMemGiB ?? 8) * 1_073_741_824,
            diskImageURL: URL(fileURLWithPath: diskImagePath),
            sharedDirectoryURL: sharedDir,
            network: .nat,
            bridgedAllowed: false,
            macAddress: runMetadata.macAddress
        )

        let configuration = try VMConfigurationBuilder().build(request: buildRequest)

        if #available(macOS 14.0, *) {
            do {
                try configuration.validateSaveRestoreSupport()
                fputs("VMHeadlessRunner: save/restore support validated\n", stderr)
            } catch {
                fputs("VMHeadlessRunner: save/restore not supported: \(error.localizedDescription)\n", stderr)
            }
        }

        let vm = VZVirtualMachine(configuration: configuration)
        vm.delegate = self
        virtualMachine = vm

        if restoreFromSave {
            try restoreVM(vm)
        } else {
            try coldBootVM(vm)
        }
    }

    private func coldBootVM(_ vm: VZVirtualMachine) throws {
        let currentState = try? runStateStore.read().currentState
        if currentState == .created {
            try runStateStore.appendTransition(state: .booting, note: "headless runner starting vm (cold boot)")
        }

        fputs("VMHeadlessRunner: starting VM (cold boot)...\n", stderr)
        vm.start { [weak self] result in
            guard let self else { return }
            if case let .failure(error) = result {
                try? self.runStateStore.appendTransition(
                    state: .failed,
                    note: "vm start failed: \(error.localizedDescription)"
                )
                self.startupError = error
                fputs("VMHeadlessRunner: start failed: \(error.localizedDescription)\n", stderr)
                NSApplication.shared.terminate(nil)
                return
            }
            fputs("VMHeadlessRunner: VM started successfully\n", stderr)
            try? self.runStateStore.appendTransition(state: .ready, note: "vm started (headless)")
            try? self.runStateStore.appendTransition(state: .runningJob, note: "headless session active")
        }
    }

    private func restoreVM(_ vm: VZVirtualMachine) throws {
        guard #available(macOS 14.0, *) else {
            throw ValidationError("VM state restore requires macOS 14.0+")
        }
        guard FileManager.default.fileExists(atPath: saveFileURL.path) else {
            throw ValidationError("no saved VM state at \(saveFileURL.path)")
        }

        fputs("VMHeadlessRunner: restoring VM from saved state...\n", stderr)
        try runStateStore.appendTransition(state: .booting, note: "headless runner restoring vm state")

        if #available(macOS 14.0, *) {
            vm.restoreMachineStateFrom(url: saveFileURL) { [weak self] error in
                guard let self else { return }
                if let error {
                    try? self.runStateStore.appendTransition(
                        state: .failed,
                        note: "vm restore failed: \(error.localizedDescription)"
                    )
                    fputs("VMHeadlessRunner: restore failed: \(error.localizedDescription)\n", stderr)
                    NSApplication.shared.terminate(nil)
                    return
                }
                fputs("VMHeadlessRunner: VM state restored, resuming...\n", stderr)
                vm.resume { [weak self] result in
                    guard let self else { return }
                    if case let .failure(error) = result {
                        try? self.runStateStore.appendTransition(
                            state: .failed,
                            note: "vm resume failed: \(error.localizedDescription)"
                        )
                        fputs("VMHeadlessRunner: resume failed: \(error.localizedDescription)\n", stderr)
                        NSApplication.shared.terminate(nil)
                        return
                    }
                    fputs("VMHeadlessRunner: VM resumed from saved state\n", stderr)
                    try? self.runStateStore.appendTransition(state: .ready, note: "vm resumed from saved state")
                    try? self.runStateStore.appendTransition(state: .runningJob, note: "headless session active (restored)")
                    // Clean up the save file after successful restore
                    try? FileManager.default.removeItem(at: self.saveFileURL)
                }
            }
        }
    }

    private func suspendVM() {
        guard let vm = virtualMachine else {
            fputs("VMHeadlessRunner: no VM to suspend\n", stderr)
            return
        }

        fputs("VMHeadlessRunner: suspending VM...\n", stderr)

        if #available(macOS 14.0, *) {
            vm.pause { [weak self] result in
                guard let self else { return }
                switch result {
                case .failure(let error):
                    fputs("VMHeadlessRunner: pause failed: \(error.localizedDescription), doing clean shutdown instead\n", stderr)
                    self.cleanShutdown()
                case .success:
                    fputs("VMHeadlessRunner: VM paused, saving state...\n", stderr)
                    vm.saveMachineStateTo(url: self.saveFileURL) { [weak self] error in
                        guard let self else { return }
                        if let error {
                            fputs("VMHeadlessRunner: save failed: \(error.localizedDescription), doing clean shutdown instead\n", stderr)
                            vm.resume { _ in
                                self.cleanShutdown()
                            }
                            return
                        }
                        fputs("VMHeadlessRunner: VM state saved to \(self.saveFileURL.path)\n", stderr)
                        try? self.runStateStore.appendTransition(state: .suspended, note: "vm state saved to disk")
                        NSApplication.shared.terminate(nil)
                    }
                }
            }
        } else {
            fputs("VMHeadlessRunner: save/restore requires macOS 14+, doing clean shutdown\n", stderr)
            cleanShutdown()
        }
    }

    private func cleanShutdown() {
        fputs("VMHeadlessRunner: performing clean shutdown\n", stderr)
        try? runStateStore.appendTransition(state: .stopping, note: "clean shutdown (suspend not available)")
        try? runStateStore.appendTransition(state: .stopped, note: "vm stopped cleanly")
        NSApplication.shared.terminate(nil)
    }

    // MARK: - VZVirtualMachineDelegate

    func guestDidStop(_ virtualMachine: VZVirtualMachine) {
        fputs("VMHeadlessRunner: guest stopped\n", stderr)
        try? runStateStore.appendTransition(state: .stopping, note: "guest requested shutdown")
        try? runStateStore.appendTransition(state: .stopped, note: "guest stopped")
        NSApplication.shared.terminate(nil)
    }
}
