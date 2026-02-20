# 02: Persistent Config + Base Directories

## Goal

Add a persistent runner config and base-directory resolution consistent with `docs/design.md`.

## Changes (Single Commit)

- Implement base dir resolution:
  - Env override: `MACOS_VM_RUNNER_HOME`
  - Default: `~/Library/Application Support/macos-vm-runner/`
- Add a runner config file (JSON or plist) with `schema_version`:
  - default template name
  - default `vmCPU`, `vmMemGiB`
  - default net mode (`nat`), bridged opt-in
  - SSH key settings (per-host key location)
  - concurrency and disk headroom policy
- Add `vmctl doctor` checks:
  - create/read base dirs
  - config parse errors and schema mismatch

## Files

- `Sources/VMRunnerCore/Config/...`
- `Sources/vmctl/Commands/Doctor.swift`

## QA

- [ ] `swift test`
- [ ] `swift run vmctl doctor`

