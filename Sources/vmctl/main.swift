import ArgumentParser
import VMRunnerCore

@main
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

struct Doctor: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Check local environment readiness.")

    mutating func run() throws {
        PlaceholderCommands.run("doctor")
    }
}

struct Template: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Manage templates.")

    mutating func run() throws {
        PlaceholderCommands.run("template")
    }
}

struct Run: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Start a VM run from a template.")

    mutating func run() throws {
        PlaceholderCommands.run("run")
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

struct Kill: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Stop a VM run.")

    mutating func run() throws {
        PlaceholderCommands.run("kill")
    }
}

struct GC: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "gc", abstract: "Garbage collect old VM runs.")

    mutating func run() throws {
        PlaceholderCommands.run("gc")
    }
}

struct Migrate: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Migrate on-disk schemas.")

    mutating func run() throws {
        PlaceholderCommands.run("migrate")
    }
}

