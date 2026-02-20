# 04: APFS Clone + Disk Preflight

## Goal

Prevent “silent full copy” and disk exhaustion by adding explicit preflight checks.

## Changes (Single Commit)

- Implement preflight checks used by `doctor` and `run`:
  - Verify run directory is on APFS.
  - Verify APFS clone semantics are available.
  - Verify free disk headroom:
    - reserve `diskReserveGiB`
    - require `expectedDirtyGiBPerRun` per concurrent run
- Implement `--allow-full-copy` override (records `clone_mode` in run metadata).
- Emit actionable errors (what to change, how to override safely).

## Files

- `Sources/VMRunnerCore/Preflight/...`
- `Sources/vmctl/Commands/Doctor.swift`
- `Sources/vmctl/Commands/Run.swift`

## QA

- [ ] `swift test` (unit tests with injected FS probes)
- [ ] `swift run vmctl doctor`

