import AppKit
import ArgumentParser
import Virtualization

@main
struct VMViewerCLI: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "VMViewer",
        abstract: "Minimal GUI viewer host for a VM run."
    )

    @Option(name: .long, help: "Run directory path.")
    var runDir: String

    mutating func run() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)

        let width: CGFloat = 1200
        let height: CGFloat = 800
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "VM Viewer - \(runDir)"

        let container = NSStackView()
        container.orientation = .vertical
        container.spacing = 8
        container.translatesAutoresizingMaskIntoConstraints = false

        let vmView = VZVirtualMachineView()
        vmView.translatesAutoresizingMaskIntoConstraints = false
        vmView.heightAnchor.constraint(greaterThanOrEqualToConstant: 680).isActive = true

        let footer = NSTextField(labelWithString: "Viewer opened for run: \(runDir)")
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
        app.activate(ignoringOtherApps: true)
        app.run()
    }
}

