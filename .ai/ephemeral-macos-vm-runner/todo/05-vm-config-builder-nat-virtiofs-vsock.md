# 05: VM Config Builder (NAT + VirtioFS + vsock)

## Goal

Introduce a single place that produces a validated `VZVirtualMachineConfiguration` matching the design defaults.

## Changes (Single Commit)

- Implement configuration builder:
  - Boot loader: `VZMacOSBootLoader`
  - Platform: macOS guest platform config (hardware model, aux storage, machine id) or a stub until the identity spike is complete
  - Storage: disk image attachment
  - Networking: NAT by default (`VZNATNetworkDeviceAttachment`)
  - File sharing: VirtioFS for `runs/<run-id>/shared`
  - Control plane: vsock device
- Add bridged mode as opt-in:
  - runtime gate, fail with clear message if not supported
- Call `validate()` and surface validation errors cleanly.

## Files

- `Sources/VMRunnerCore/Virtualization/VMConfigurationBuilder.swift`

## QA

- [ ] `swift build`

