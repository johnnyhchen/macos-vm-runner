import AppKit
import ArgumentParser
import Foundation
import Virtualization
import VMRunnerCore

@main
struct VMViewerCLI: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "VMViewer",
        abstract: "Launch a VM GUI viewer for a run directory."
    )

    @Option(name: .long, help: "Run directory path.")
    var runDir: String

    mutating func run() throws {
        let runDirectory = URL(fileURLWithPath: runDir, isDirectory: true)
        let runtime = try ViewerRuntimeController(runDirectory: runDirectory)
        NSApplication.shared.delegate = runtime
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        NSApplication.shared.run()
    }
}

final class ViewerRuntimeController: NSObject, NSApplicationDelegate, NSWindowDelegate, VZVirtualMachineDelegate {
    private let runDirectory: URL
    private let runMetadata: RunMetadata
    private let runStateStore: RunStateStore
    private let pidFileURL: URL

    private var window: NSWindow?
    private var virtualMachine: VZVirtualMachine?
    private var vmView: VZVirtualMachineView?
    private var startupError: Error?

    init(runDirectory: URL) throws {
        self.runDirectory = runDirectory
        let runJSON = runDirectory.appendingPathComponent("run.json", isDirectory: false)
        let runStateJSON = runDirectory.appendingPathComponent("run-state.json", isDirectory: false)
        self.pidFileURL = runDirectory.appendingPathComponent("viewer.pid", isDirectory: false)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.runMetadata = try decoder.decode(RunMetadata.self, from: Data(contentsOf: runJSON))
        self.runStateStore = RunStateStore(fileURL: runStateJSON)

        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try persistPID()
            try setupWindow()
            try startVirtualMachine()
        } catch {
            startupError = error
            try? runStateStore.appendTransition(state: .failed, note: "viewer startup failed: \(error.localizedDescription)")
            NSApplication.shared.terminate(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        defer { try? FileManager.default.removeItem(at: pidFileURL) }
        if let startupError {
            fputs("VMViewer error: \(startupError.localizedDescription)\n", stderr)
            return
        }
        guard let current = try? runStateStore.read().currentState else {
            return
        }
        if current != .stopped && current != .failed {
            try? runStateStore.appendTransition(state: .stopping, note: "viewer terminated")
            try? runStateStore.appendTransition(state: .stopped, note: "vm viewer closed")
        }
    }

    func windowWillClose(_ notification: Notification) {
        NSApplication.shared.terminate(nil)
    }

    private func persistPID() throws {
        guard let data = String(ProcessInfo.processInfo.processIdentifier).data(using: .utf8) else {
            throw ValidationError("failed to serialize viewer pid")
        }
        try data.write(to: pidFileURL, options: .atomic)
    }

    private func setupWindow() throws {
        let width: CGFloat = 1280
        let height: CGFloat = 820
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "VM Viewer - \(runMetadata.runID)"
        window.delegate = self

        let container = NSStackView()
        container.orientation = .vertical
        container.spacing = 8
        container.translatesAutoresizingMaskIntoConstraints = false

        let vmView = VZVirtualMachineView()
        vmView.translatesAutoresizingMaskIntoConstraints = false
        vmView.capturesSystemKeys = true
        if #available(macOS 14.0, *) {
            vmView.automaticallyReconfiguresDisplay = true
        }
        vmView.heightAnchor.constraint(greaterThanOrEqualToConstant: 700).isActive = true

        let footer = NSTextField(labelWithString: "Run: \(runMetadata.runID)")
        footer.alignment = .left

        container.addArrangedSubview(vmView)
        container.addArrangedSubview(footer)

        let content = NSView()
        content.addSubview(container)
        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            container.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            container.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            container.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])

        window.contentView = content
        window.center()
        window.makeKeyAndOrderFront(nil)

        self.window = window
        self.vmView = vmView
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
        let vm = VZVirtualMachine(configuration: configuration)
        vm.delegate = self
        vmView?.virtualMachine = vm
        virtualMachine = vm

        let currentState = try? runStateStore.read().currentState
        if currentState == .created {
            try runStateStore.appendTransition(state: .booting, note: "vmviewer starting vm")
        }

        vm.start { [weak self] result in
            guard let self else { return }
            if case let .failure(error) = result {
                try? self.runStateStore.appendTransition(
                    state: .failed,
                    note: "vm start failed: \(error.localizedDescription)"
                )
                self.startupError = error
                NSApplication.shared.terminate(nil)
                return
            }
            try? self.runStateStore.appendTransition(state: .ready, note: "vm started")
            try? self.runStateStore.appendTransition(state: .runningJob, note: "interactive gui session")
        }
    }

    func guestDidStop(_ virtualMachine: VZVirtualMachine) {
        try? runStateStore.appendTransition(state: .stopping, note: "guest requested shutdown")
        try? runStateStore.appendTransition(state: .stopped, note: "guest stopped")
        NSApplication.shared.terminate(nil)
    }
}
