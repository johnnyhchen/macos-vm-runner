# 01: Swift Package + CLI Skeleton

## Goal

Create a buildable Swift package with a `vmctl` CLI entrypoint and a minimal command router.

## Changes (Single Commit)

- Add `Package.swift` with:
  - `vmctl` executable target.
  - Shared library target for core runner logic (e.g. `VMRunnerCore`).
- Add a CLI parser (prefer Swift Argument Parser).
- Implement `vmctl --help` and placeholder subcommands:
  - `doctor`, `template`, `run`, `attach`, `ssh`, `vnc`, `kill`, `gc`, `migrate`.

## Files

- `Package.swift`
- `Sources/vmctl/main.swift`
- `Sources/VMRunnerCore/...`

## QA

- [x] `swift build`
- [x] `swift run vmctl --help`
