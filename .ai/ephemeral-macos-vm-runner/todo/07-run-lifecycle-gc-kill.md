# 07: `vmctl run` Lifecycle + `gc`/`kill`

## Goal

Turn the building blocks into a usable run lifecycle with cleanup guarantees.

## Changes (Single Commit)

- Implement `vmctl run`:
  - Creates run dir + writes `run.json`
  - Preflight checks (APFS clone + disk)
  - Clones disk (APFS clone or full copy with opt-in)
  - Starts VM, updates `run-state.json`
  - Waits for readiness (vsock/ready.json), then runs `jobspec` via SSH
  - Shutdown (vsock/SSH), updates terminal state
- Implement `vmctl kill <run-id>`:
  - Attempts graceful shutdown first, then force-stop
- Implement `vmctl gc`:
  - Deletes old runs by age and non-terminal state policy
- Add signal handling (`SIGINT`/`SIGTERM`) for graceful stop.

## Files

- `Sources/vmctl/Commands/Run.swift`
- `Sources/vmctl/Commands/Kill.swift`
- `Sources/vmctl/Commands/GC.swift`
- `Sources/VMRunnerCore/RunLifecycle/...`

## QA

- [ ] `swift build`
- [ ] Manual smoke: `swift run vmctl doctor`

