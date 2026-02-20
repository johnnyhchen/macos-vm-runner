# Design Critique: Pareto Fixes (From `docs/design-review.md`)

This doc distills an adversarial review of `docs/design.md` into the smallest set of changes that materially improve correctness, reliability, and day-2 operability, without turning the project into a full VM platform.

The intent is not to “answer every critique”, but to adopt the handful of design decisions that prevent obvious dead-ends.

## Pareto Fixes (Apply These)

### 1) Make NAT the Default; Gate Bridged Behind Entitlement + Opt-In

Issue:

- `VZBridgedNetworkDeviceAttachment` as default is likely to fail for a local CLI/tool because bridged networking commonly requires the `com.apple.vm.networking` entitlement.
- Wi-Fi bridging is also operationally flaky in many real networks (multiple MACs, enterprise restrictions).

Change:

- Default networking mode is **NAT**.
- Bridged is **opt-in** and enabled only if the binary is entitled and the user requests it.

Follow-on decision:

- Set a minimum host macOS version that supports NAT in Virtualization.framework (or provide an explicit fallback strategy and document it).

### 2) Add vsock for Control Plane; Keep SSH as Data Plane

Issue:

- Relying on “network up + DHCP + mDNS + SSH” for the *control plane* makes boot and readiness fragile, especially under NAT.

Change:

- Use `VZVirtioSocketDeviceConfiguration` (vsock) as the primary host-guest control channel:
  - Guest sends readiness + IP info + error codes over vsock.
  - Host can send commands or “please shut down” over vsock even when networking is not ready.
- Keep SSH for user-facing workflows and job execution (it is still useful and familiar), but it is no longer the only gate.

### 3) Specify a Real Template Bootstrap Mechanism (No Hand-Waving)

Issue:

- “Boot once and bake prerequisites” is underspecified and can be a chicken-and-egg problem if SSH is the only assumed entry path.

Change (pragmatic and shippable):

- Template build explicitly includes **one guided interactive first boot**:
  - User completes Setup Assistant via GUI (viewer window).
  - Runner mounts a VirtioFS share with `bootstrap/` assets.
  - User runs a single `bootstrap.command` from the share to:
    - Enable SSH.
    - Install a persistent guest bootstrap agent (launchd + vsock service).
    - Configure firewall / services required for automation.
- After that, subsequent template updates can be automated via vsock/SSH.

Optional later:

- Disk image injection / unattended bootstrap, but do not block v1 on it.

### 4) Version All On-Disk Schemas + Document Migration

Issue:

- `config.json`, `run.json`, and other metadata formats will change. Without versioning, old templates/runs become unusable.

Change:

- Every persisted JSON/TOML file includes `schema_version`.
- Add a `vmctl migrate` (or `vmctl doctor`) story:
  - Detect incompatible versions.
  - Provide clear error messages.
  - Best-effort migration when safe, otherwise instruct rebuild.

### 5) Move Data Out of `$HOME`; Make Base Paths Configurable

Issue:

- `~/macos-vm-runner/` is a bad default for large disk images and is not configurable in the design.

Change:

- Default to macOS-idiomatic locations:
  - Data: `~/Library/Application Support/macos-vm-runner/`
  - Config: `~/Library/Preferences/macos-vm-runner/` (or a single config file in `~/Library/Application Support/...`)
- Allow override via:
  - Env var (e.g. `MACOS_VM_RUNNER_HOME`), and/or
  - `vmctl` config file.

### 6) Make APFS Cloning a Hard Preflight Check (No Silent Full Copies)

Issue:

- `cp -c` only provides fast COW cloning on APFS. On other filesystems it can degrade into an enormous copy and destroy performance/disk.

Change:

- Preflight check:
  - Verify target volume is APFS and supports clone semantics.
  - If not, fail fast unless the user explicitly allows full copy (e.g. `--allow-full-copy`).
- Record clone mode in run metadata (`clone_mode: apfs_cow | full_copy`) for debugging.

### 7) Fix Readiness Signaling and the VirtioFS/launchd Race

Issue:

- A naive `launchd` `RunAtLoad` agent that reads `run.json` from VirtioFS will race the mount.
- `ready.txt` is too underspecified to support partial failure or debugging.

Change:

- Replace `ready.txt` with `ready.json`:
  - `schema_version`, `boot_id`, `phase`, `ok`, `errors[]`, `guest_build`, `ip[]`, `timestamps`.
- Ensure guest bootstrap waits for the share in a deterministic way:
  - Use `WatchPaths` on the mount point, or
  - Use a small loop with a timeout and explicit error reporting to `ready.json` and vsock.

### 8) Make Concurrency and Disk Accounting Concrete

Issue:

- CPU formula should reference the configured per-VM CPU count, not a hardcoded divisor.
- Disk growth is ignored; COW clones can grow tens of GiB per run.

Change:

- Define fixed defaults (not “6 to 8 GiB”):
  - e.g. GUI run: `cpu=2`, `mem=8GiB` unless overridden.
- Compute:
  - `maxByCPU = floor(hostLogicalCores / vmCPU)`
  - `maxByMem = floor((hostMemGiB - hostReserveGiB) / vmMemGiB)`
  - `maxByDisk = floor((freeDiskGiB - diskReserveGiB) / expectedDirtyGiBPerRun)`
- Add preflight checks and refuse to start new runs when disk headroom is unsafe.

### 9) Decide SSH Key Handling (Do Not Bake Long-Lived Keys Into Templates)

Issue:

- A long-lived SSH key baked into every template increases blast radius.

Change:

- Runner generates (or uses) a per-host key stored in the runner config directory.
- For each run:
  - Runner writes an allowed public key into the shared folder.
  - Guest bootstrap installs it into `authorized_keys` on boot.
  - Optionally removes it on shutdown (best-effort).

### 10) Define Crash/Orphan Cleanup Guarantees

Issue:

- Runner crashes leave stale run directories and ambiguous state.

Change:

- Every run has a small journal file (`run-state.json`) updated durably:
  - `created`, `booting`, `ready`, `running_job`, `stopping`, `stopped`, `failed`.
- On `vmctl` start (or daemon startup):
  - Sweep old runs in non-terminal states.
  - Provide `vmctl gc` + `vmctl kill <run-id>` for manual recovery.

## Notes on “Per-Run Identity”

The review explicitly likes the “APFS COW clones + per-run identity + VirtioFS control plane” direction, but does not spell out how macOS guest identity interacts with an already-installed disk image.

Action item:

- Treat the “can I boot a cloned installed disk with a fresh `VZMacMachineIdentifier`?” question as an *assumption to validate early* with a spike.
- If it fails, pivot to a **pool of distinct installed base VMs** for parallelism (each with its own persisted identity), and lease one per run.

## Concrete Deltas to `docs/design.md`

- Make NAT the default; bridged opt-in and entitlement-gated.
- Add vsock as the control plane; SSH becomes secondary.
- Specify template bootstrap steps (explicit interactive first boot + bootstrap share).
- Add `schema_version` to all metadata + a migration/doctor story.
- Move default base dirs to macOS-idiomatic locations + make them configurable.
- Add APFS clone preflight and explicit full-copy opt-in.
- Replace `ready.txt` with structured `ready.json` + mount race handling.
- Fix concurrency math and add disk headroom checks.
- Make SSH key injection per run (no baked-in long-lived key).
- Add run journaling + startup sweep + kill/gc commands.
