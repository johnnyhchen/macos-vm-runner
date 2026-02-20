# 08: GUI Viewer Target + `vmctl attach`

## Goal

Provide a reliable GUI entry path that does not depend on networking or VNC.

## Changes (Single Commit)

- Add a viewer target (AppKit) that hosts `VZVirtualMachineView`.
- Implement `vmctl attach <run-id>`:
  - Finds the running VM and opens the viewer window
  - If the VM is not running, show a clear error and hint
- Keep VNC as optional debug (no changes needed unless requested).

## Files

- `Package.swift` (viewer target)
- `Sources/VMViewer/...`
- `Sources/vmctl/Commands/Attach.swift`

## QA

- [x] `swift build`
- [x] Attach command smoke-checked via non-running run error path (`swift run vmctl attach run-does-not-exist`)
