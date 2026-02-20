# Design Doc Review: Ephemeral macOS VM Runner

## Overall Impression

The document reads as a solid first draft — it covers the happy path well and makes reasonable technology choices. But it has significant gaps around failure handling, operational reality, and several design choices that will bite you in production.

---

## Structural Issues

### 1. No versioning or migration story for on-disk layout

You define `config.json`, `run.json`, `hardware-model.bin`, etc. but say nothing about what happens when these formats change. If you ship v1 templates and then change the schema, every existing template is bricked with no upgrade path. This needs a version field at minimum, and ideally a migration strategy.

### 2. `~/macos-vm-runner/` as base directory is a poor default

Hardcoding into `$HOME` pollutes the user's home directory. Disk images can be massive (50+ GiB per template). This should default to something like `~/.local/share/macos-vm-runner/` or be configurable via env var / config file. The doc doesn't mention configurability of the base path at all.

### 3. No configuration file for the runner itself

CLI flags are mentioned but there's no persistent config. Where does the user set default VM sizing, default network mode, the SSH key path, the base directory, concurrency overrides? Every flag becomes a thing users have to remember or wrap in shell aliases.

---

## Networking — The Biggest Risk

### 4. Bridged networking as default is the wrong call

The doc recommends `VZBridgedNetworkDeviceAttachment` as default. This is problematic:

- Bridged mode requires the `com.apple.vm.networking` entitlement, which is **only available to apps distributed through the App Store or Developer ID**. A local dev tool / CLI won't have this. You'll hit a runtime crash or silent failure.
- Even if you get the entitlement, bridged mode on Wi-Fi is flaky on macOS — many enterprise Wi-Fi networks block or misbehave with multiple MACs on one association.
- The doc acknowledges NAT is "more secure" but dismisses it as "more complex." In practice, `VZNATNetworkDeviceAttachment` works out of the box with zero entitlements and zero configuration. NAT should be the default; bridged should be opt-in.

### 5. mDNS discovery (`vm-<run-id>.local`) is fragile

mDNS resolution depends on Bonjour, which is unreliable across network boundaries and can take 5+ seconds to resolve. If you're running multiple VMs, mDNS name collisions and cache staleness are real problems. The doc doesn't address how you discover the VM's IP under NAT at all — there's no DHCP lease inspection, no guest-agent IP reporting, nothing.

### 6. No mention of `VZVirtioSocketDeviceConfiguration` (vsock)

This is the standard way to do host-guest communication in Virtualization.framework without any networking dependency. It's more reliable than SSH-over-network for control plane traffic, works under NAT with no port forwarding, and avoids the entire "wait for network to come up" problem. The doc should evaluate vsock as the primary control channel and SSH as a secondary/user-facing channel.

---

## Provisioning and Template Management

### 7. Template build is under-specified

Step 4 says "Boot template once to bake in automation prerequisites" but doesn't explain *how*. How do you run commands inside the guest during template creation? You need SSH already working to SSH in — it's a chicken-and-egg problem. You presumably need to either:

- Use the GUI to manually configure the first boot, or
- Mount the disk image on the host and inject files, or
- Use a seed configuration mechanism

None of this is addressed. This is arguably the hardest part of the entire system and it gets one bullet point.

### 8. No template integrity checking

After cloning a template disk hundreds of times, how do you know it's still good? No checksums, no validation. A corrupted template silently produces broken VMs.

### 9. APFS clone assumption is fragile

`cp -c` only works on APFS volumes. The doc states this as a constraint but doesn't handle the failure case. If the runs directory is on a different filesystem (external drive, NFS mount, network volume), the clone silently falls back to a full copy — which can take minutes and fill the disk. You need to detect this and fail fast with a clear error.

---

## Guest Bootstrap

### 10. The `launchd` agent approach has a race condition

The agent reads `run.json` from VirtioFS at boot. But VirtioFS mounts happen asynchronously — there's no guarantee the mount is available when `launchd` fires the agent. The doc doesn't specify the `launchd` plist configuration (what `WatchPaths` or `StartInterval` to use), and a naive `RunAtLoad=true` will race with the mount.

### 11. `ready.txt` as a readiness signal is too simplistic

What's in the file? A timestamp? A status code? What if the guest bootstrap *partially* fails (SSH works but hostname wasn't set)? There's no schema for the readiness signal, no way to communicate partial failure, and no way for the host to distinguish "hasn't started yet" from "started and crashed."

---

## Resource Management

### 12. The concurrency formula has bugs

```
maxByCPU = floor(totalCores / 4)
```

But VMs are configured with 2 vCPUs (line 205). Why divide by 4? This means on an M1 Pro (10 cores) you get `floor(10/4) = 2` concurrent VMs using only 4 of 10 cores. The formula should use the actual per-VM CPU count, not a hardcoded 4. Also, `vmMemGiB` in the memory formula isn't defined — is it 6 or 8? The doc says "6 to 8 GiB" which is not a spec.

### 13. No disk space accounting

Memory and CPU are budgeted but disk is ignored. COW clones grow as the guest writes — a macOS VM running Xcode tests can easily dirty 20-30 GiB. Running 4 VMs in parallel could consume 100+ GiB of *additional* disk on top of the template. There's no pre-flight disk space check, no monitoring, and the GC section is one bullet point.

---

## Security

### 14. SSH key management is hand-waved

"Install a runner SSH public key for non-interactive access" — where is the private key stored? Who generates it? Is it per-template, per-host, or per-run? The security section mentions "per-run ephemeral keys injected via `shared/`" as a "consider" item, but this should be a firm decision. A long-lived SSH key baked into every template is a lateral-movement risk if any run is compromised.

### 15. No network isolation between VMs

Under bridged networking, all VMs are on the same L2 segment as the host and each other. A compromised VM can ARP-spoof the host or other VMs. Even under NAT, the doc doesn't mention whether VMs can communicate with each other. For ephemeral CI-style workloads, VMs should be network-isolated from each other.

---

## Missing Sections

### 16. No error recovery or retry semantics

What happens when a VM boot fails partway through? Is the run directory cleaned up? Can a run be retried? The "Failure Modes" section lists scenarios but doesn't define the runner's actual behavior beyond vague actions like "attempt graceful shutdown."

### 17. No resource cleanup guarantees

If the runner process crashes or is killed, orphaned VMs keep running and orphaned run directories accumulate. There's no PID file, no lock file, no cleanup-on-start logic, no way to detect and kill orphaned VMs.

### 18. No testing strategy

How do you test the runner itself? Integration testing a hypervisor is hard. The doc should at least acknowledge this and sketch an approach (mock VM objects, a known-good template for CI, etc.).

### 19. No consideration of macOS version compatibility

Virtualization.framework APIs differ across macOS versions. `VZMacAuxiliaryStorage` init signatures changed between Ventura and Sonoma. `VZNATNetworkDeviceAttachment` was only added in macOS 13. The doc doesn't specify a minimum macOS version or how to handle API availability.

### 20. No update/upgrade story for templates

When a new Xcode ships, how do you update a template? Rebuild from scratch? Boot the existing template, install, and re-snapshot? The doc only describes initial creation, not maintenance.

---

## Minor Issues

- The `maxByCPU` comment says "conservative default for mixed GUI + build/test" — this reads like a TODO note, not a design decision.
- The CLI surface has no `vmctl template delete` command.
- No mention of signal handling (`SIGTERM`, `SIGINT`) for graceful VM shutdown when the CLI is interrupted.
- `config.json` and `run.json` are both mentioned but the relationship between them is unclear — who writes which, what's in each.
- "Viewer app (optional)" is listed as a component but the doc never specifies whether it's a separate binary, a mode of `vmctl`, or an XPC service.

---

## Summary

The doc does a good job of identifying the right components and laying out the happy path. The core insight — APFS COW clones + per-run identity + VirtioFS control plane — is sound. But the design falls short on:

1. **Networking** — the default (bridged) likely won't work without entitlements; vsock is ignored entirely
2. **Template creation** — the hardest part of the system is barely specified
3. **Operational robustness** — orphan cleanup, disk accounting, crash recovery, and migration are all missing
4. **Concrete specifications** — too many "optionally" and "consider" items that need to be firm decisions

Recommended next steps: make NAT the default, specify the template bootstrap mechanism in detail, add vsock as the control channel, and define concrete behavior for every failure mode listed.
