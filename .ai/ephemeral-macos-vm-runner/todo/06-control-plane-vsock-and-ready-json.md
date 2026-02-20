# 06: Control Plane (vsock) + `ready.json`

## Goal

Make readiness and lifecycle robust without depending on “network up + SSH”.

## Changes (Single Commit)

- Define a small host/guest protocol over vsock:
  - `hello`, `ready`, `error`, `shutdown-request`, `shutdown-ack`
  - Include `boot_id`, `schema_version`, and error codes
- Host side:
  - Wait for readiness via vsock, fallback to watching `shared/ready.json`
  - Timeouts and clear diagnostics written to `run-state.json`
- Guest side (in this repo, only assets/spec):
  - Document what guest bootstrap must send and what it writes to `ready.json`

## Files

- `Sources/VMRunnerCore/ControlPlane/...`
- `macos-vm-runner/docs/...` (if protocol spec needs to be documented)
- `Tests/...` (protocol encode/decode)

## QA

- [ ] `swift test`

