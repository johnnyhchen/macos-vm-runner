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
            Info.self,
            SSH.self,
            VNCGroup.self,
            Kill.self,
            Suspend.self,
            Resume.self,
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

struct SSH: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "ssh", abstract: "Connect to a VM over SSH.")

    mutating func run() throws {
        PlaceholderCommands.run("ssh")
    }
}

struct Migrate: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Migrate on-disk schemas.")

    mutating func run() throws {
        PlaceholderCommands.run("migrate")
    }
}

VMCTL.main()
