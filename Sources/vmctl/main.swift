import ArgumentParser
import VMRunnerCore

struct VMCTL: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "vmctl",
        abstract: "CLI for local ephemeral macOS VM runs.",
        subcommands: [
            Doctor.self,
            Template.self,
            Run.self,
            Attach.self,
            SSH.self,
            VNC.self,
            Kill.self,
            GC.self,
            Migrate.self,
        ]
    )
}

struct Template: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Manage templates.")

    mutating func run() throws {
        PlaceholderCommands.run("template")
    }
}

struct Attach: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Attach GUI viewer to a running VM.")

    mutating func run() throws {
        PlaceholderCommands.run("attach")
    }
}

struct SSH: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "ssh", abstract: "Connect to a VM over SSH.")

    mutating func run() throws {
        PlaceholderCommands.run("ssh")
    }
}

struct VNC: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "vnc", abstract: "Connect to VM screen sharing.")

    mutating func run() throws {
        PlaceholderCommands.run("vnc")
    }
}

struct Migrate: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Migrate on-disk schemas.")

    mutating func run() throws {
        PlaceholderCommands.run("migrate")
    }
}

VMCTL.main()
