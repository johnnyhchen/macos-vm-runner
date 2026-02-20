# Ephemeral macOS VM Runner (GUI + SSH) Implementation Plan

This folder breaks `docs/design.md` into commit-sized tasks with explicit QA for each step.

## Scope

- Build a local-only VM runner on Apple silicon using `Virtualization.framework`.
- Default NAT networking, bridged is opt-in and entitlement-gated.
- vsock as the control plane (readiness + commands), SSH for job execution/debug.
- APFS COW clone preflight + disk headroom budgeting.
- Versioned on-disk schemas + `doctor`/`migrate` story.
- Durable run journaling + orphan cleanup.
- GUI access via `VZVirtualMachineView` viewer; VNC is debug-only and opt-in.

## Success Criteria

- `vmctl doctor` reports actionable readiness (paths, APFS clone support, disk headroom, API availability).
- `vmctl run ... --gui` starts a VM with VirtioFS + vsock + NAT and produces `runs/<run-id>/run-state.json`.
- `vmctl attach <run-id>` shows the GUI for an already-running VM.
- `vmctl kill <run-id>` stops a run and updates state.
- `vmctl gc` cleans old runs deterministically.

## Task Table (Commit-by-Commit)

| # | Commit | Status | QA |
|---|--------|--------|----|
| 01 | Swift package + CLI skeleton | DONE | `swift build`, `vmctl --help` |
| 02 | Persistent config + base dirs | DONE | `swift test`, `vmctl doctor` |
| 03 | Versioned schemas + run journal | DONE | `swift test` (fixtures) |
| 04 | APFS clone + disk preflight | DONE | `swift test`, `vmctl doctor` |
| 05 | VM config builder (NAT+VirtioFS+vsock) | DONE | `swift build` |
| 06 | Control plane protocol (vsock) + ready.json | DONE | `swift test` |
| 07 | `vmctl run` lifecycle + gc/kill | DONE | `swift build` (manual smoke) |
| 08 | GUI viewer target + `vmctl attach` | DONE | `swift build`; attach error-path smoke |

## Notes

- Each task file in `todo/` is written as a single commit.
- After each task is implemented, move the task file to `done/` with `git mv` and update this table.
