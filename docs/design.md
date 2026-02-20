# Ephemeral macOS VM Runner (GUI + SSH) Design

## Goals

- Launch ephemeral macOS VMs locally on Apple silicon.
- Provide GUI access for humans and SSH for automation.
- Support running multiple VMs in parallel with predictable resource limits.
- Keep provisioning fast via APFS copy-on-write cloning.

## Non-Goals

- Running macOS guests on Intel hosts.
- Cross-host scheduling (Kubernetes-style) or remote hypervisor management.
- A general-purpose VM manager UI (keep surfaces small and scriptable).
- Snapshot trees / branching disk histories (stick to clone-per-run).

## Constraints / Assumptions

- Host is an Apple silicon Mac and can use `Virtualization.framework`.
- macOS guest installation uses an Apple restore image (IPSW).
- Default networking uses `VZNATNetworkDeviceAttachment` (no special entitlements); bridged networking is opt-in and may require the `com.apple.vm.networking` entitlement.
- Host macOS version must support the chosen AVF APIs; the runner uses runtime availability checks and documents a minimum supported macOS version.

## Configuration

The runner has a persistent config (not just CLI flags) so users don’t have to remember defaults.

- Runner config file contains: base data dir, default template, default VM sizing, default network mode, SSH key config, concurrency limits, and disk headroom policy.
- All persisted JSON files include a `schema_version` field; incompatible versions are detected with a clear error and a migration/doctor path.

## High-Level Architecture

Components:

- **Runner daemon/library (Swift)**: owns VM lifecycle, creates configs, starts/stops VMs, monitors readiness, runs jobs over SSH.
- **CLI (`vmctl`)**: human/script entrypoint; creates templates, starts runs, attaches GUI, opens SSH/VNC helpers.
- **Viewer app (optional)**: minimal AppKit window that displays a VM via `VZVirtualMachineView`.

Data model:

- **Template**: a pre-installed macOS VM image with tooling baked in (plus metadata describing how to run it).
- **Run**: a per-job directory containing a cloned image, run metadata, logs, and a shared folder.
- **Control plane**: vsock is the primary host-guest channel for readiness and commands; SSH is secondary for job execution and debugging.

## On-Disk Layout

Default locations:

- Data: `~/Library/Application Support/macos-vm-runner/`
- Config: `~/Library/Preferences/macos-vm-runner/` (or a single config file under the data dir)

Overrides:

- Env var: `MACOS_VM_RUNNER_HOME` (sets the base data dir)
- Runner config file overrides defaults (sizing, networking, concurrency, etc.)

Under the base data dir:

- `templates/<template-name>/`
- `templates/<template-name>/template.json` (includes `schema_version`)
- `templates/<template-name>/hardware-model.bin`
- `templates/<template-name>/disk.img`
- `templates/<template-name>/bootstrap/` (bootstrap assets used during template creation and updates)

- `runs/<run-id>/`
- `runs/<run-id>/run.json` (includes `schema_version`)
- `runs/<run-id>/run-state.json` (durable lifecycle journal)
- `runs/<run-id>/disk.img` (APFS COW clone of template disk)
- `runs/<run-id>/shared/` (host directory shared into guest via VirtioFS)
- `runs/<run-id>/logs/`

Files written by the guest into `shared/`:

- `shared/ready.json` (structured readiness; includes `schema_version`)
- `shared/net.json` (optional: guest network info for SSH)

Rationale:

- Default paths are macOS-idiomatic and avoid filling `$HOME` with large disk images.
- Per-run `shared/` provides a resilient “out-of-band” exchange for artifacts and debugging.
- vsock removes dependency on network readiness for lifecycle control.

## VM Identity and macOS Platform Configuration

Design note:

- Whether a cloned installed macOS `disk.img` can reliably boot with a fresh `VZMacMachineIdentifier` is treated as an assumption to validate early with a spike.
- If it is not supported, parallelism uses a pool of pre-created base VM identities (distinct installed VMs), and each run leases a slot.

Notes:

- Treat `hardware-model.bin` as immutable per template; only change it by rebuilding the template.

## Provisioning Flow

### Template Build (one-time per template)

1. Fetch a supported macOS restore IPSW and pick a supported config (hardware model).
2. Create template `disk.img` and a one-time template identity (machine id + aux) for installation.
3. Run `VZMacOSInstaller` to install macOS onto `disk.img`.
4. Boot template for an explicit first-boot bootstrap (GUI):
   - Open a local viewer (`VZVirtualMachineView`) and complete Setup Assistant manually.
   - Mount a VirtioFS share containing `bootstrap/` assets.
   - Run a single bootstrap script from the shared folder to:
     - Enable SSH (Remote Login).
     - Install the guest-side bootstrap agent/service (launchd + vsock endpoint).
     - Configure any required dependencies and harden defaults.
5. Shut down and store the template artifacts plus `template.json` (with `schema_version`).

### Run Creation (per job)

1. Create `runs/<run-id>/` and write `run.json` + `run-state.json` (`created`).
2. Preflight:
   - Verify sufficient free disk headroom for expected COW growth.
   - Verify APFS COW cloning is available for the run directory; otherwise fail fast unless `--allow-full-copy`.
3. Clone template disk:
   - APFS clone (preferred): `cp -c templates/<name>/disk.img runs/<run-id>/disk.img`.
4. Create `runs/<run-id>/shared/` and write run metadata, including:
   - requested services (`ssh`, optional `vnc`)
   - per-run SSH authorized key material to install
5. Start the VM (default NAT networking, VirtioFS attached, vsock attached).
6. Readiness:
   - Primary: wait for guest bootstrap to report readiness over vsock and/or write `shared/ready.json`.
   - Secondary: once the guest reports an IP, verify SSH connectivity.
7. Execute job steps over SSH; stream logs to `runs/<run-id>/logs/`.
8. Shutdown:
   - Ask guest to shut down via vsock/SSH; force-stop is a last resort.
9. Cleanup:
   - Delete run directory unless `--keep`.

## Guest Bootstrap (Template)

Install a guest bootstrap service that runs at boot and:

- Waits for the VirtioFS shared mount to be present (mount race handling with timeouts).
- Reads run metadata from the shared mount (e.g. `shared/run.json`).
- Applies per-run settings:
  - Installs the per-run SSH authorized key into `authorized_keys`.
  - Optionally enables Screen Sharing/VNC only if requested in `run.json`.
- Signals readiness by:
  - Writing `shared/ready.json` with a structured status (`schema_version`, `phase`, `ok`, `errors[]`, timestamps), and
  - Reporting the same over vsock (when available).

Why:

- Avoid hardcoding per-run config into the template.
- Provide a reliable host/guest control plane even before guest networking is stable.

## GUI Access Options

### Option A: Native on-host GUI (recommended default)

- Provide `vmctl attach <run-id>` that opens a local viewer window using `VZVirtualMachineView`.

Pros:

- Best responsiveness and lowest complexity.
- No guest configuration required.
- Works even if guest networking is broken.

Cons:

- Only accessible on the host machine (not remote clients).

### Option B: VNC / Screen Sharing (optional)

- Enable Screen Sharing / Remote Management in the template, but keep it disabled by default.
- Allow `run.json` to opt-in for VNC on specific runs (debug sessions).
- `vmctl vnc <run-id>` resolves the VM address and launches a VNC client (or prints connection info).

Pros:

- Standard client support, can hand access to another machine/user.

Cons:

- Expands network attack surface; relies on guest networking and correct service configuration.
- More failure modes (service not enabled, firewall, auth).

Recommendation:

- Make VNC opt-in and prefer native attach for routine use.

## Networking

### Default: NAT networking

Use `VZNATNetworkDeviceAttachment` for guest network access without entitlements.

Why:

- Works out of the box without special entitlements or network assumptions.
- Pairs well with vsock for control plane traffic.

Per run:

- Generate a unique `VZMACAddress`.
- Prefer DHCP; do not rely on mDNS for automation.

### Optional: Bridged networking (opt-in, entitlement-gated)

Enable bridged mode only when the user opts in and the runner can confirm bridged networking is supported in the current signing/entitlement context.

## Readiness and Control Plane

Primary control plane:

- vsock: guest bootstrap reports readiness, errors, and network info.

Secondary readiness:

- Shared-folder readiness: guest writes `shared/ready.json` into VirtioFS share.

SSH usage:

- SSH is the default for job execution and debugging, but it is not the only readiness gate.

Job execution:

- Copy or reference job scripts via shared folder, then execute over SSH.
- Stream stdout/stderr to `runs/<run-id>/logs/`.

## Parallelism and Resource Sizing

Default VM sizing for GUI test environments:

- CPUs: 2 vCPUs
- Memory: 8 GiB

Concurrency limit computed at runtime:

- `maxByMem = floor((hostMemGiB - hostReserveGiB) / vmMemGiB)`
- `maxByCPU = floor(hostLogicalCores / vmCPU)`
- `maxByDisk = floor((freeDiskGiB - diskReserveGiB) / expectedDirtyGiBPerRun)`
- `maxConcurrent = min(maxByMem, maxByCPU, maxByDisk, userOverride)`

Runner behavior:

- Maintain a queue; start up to `maxConcurrent` VMs.
- If a run requests interactive GUI, optionally reserve one “interactive slot” (lower concurrency) to keep the host usable.

## CLI Surface (Proposed)

Commands:

- `vmctl template build <name> [--ipsw <path>] [--disk <size>]`
- `vmctl template list`
- `vmctl template delete <name>`
- `vmctl run <template> --jobspec <path> [--gui] [--keep] [--net nat|bridged] [--allow-full-copy]`
- `vmctl ls` (list runs and state)
- `vmctl attach <run-id>` (native GUI window)
- `vmctl ssh <run-id> [-- <cmd...>]`
- `vmctl vnc <run-id>` (if enabled for that run)
- `vmctl kill <run-id>`
- `vmctl gc [--older-than <dur>]` (delete old runs)
- `vmctl doctor` (preflight checks: disk/APFS, API availability, config sanity)
- `vmctl migrate` (best-effort schema migrations)

Exit codes:

- Non-zero if a job fails, if the VM fails to boot, or if readiness times out.

## Security Notes

- Prefer SSH keys; avoid password auth.
- Keep VNC disabled unless needed; when enabled, restrict via firewall and strong credentials.
- Treat `runs/` as sensitive (may contain logs, build artifacts, credentials if tests are sloppy).
- Do not bake long-lived SSH keys into templates; inject per-run authorized keys via the shared folder.

## Observability

Host-side logs:

- `runs/<run-id>/logs/runner.log` (lifecycle events, timeouts, resource usage).
- Captured SSH command output as `runs/<run-id>/logs/job.log`.
- `runs/<run-id>/run-state.json` (durable lifecycle journal).

Guest-side logs:

- Optionally export `/var/log/system.log` snippets or your agent logs into `shared/out/`.

## Failure Modes and Handling

- Boot timeout:
  - Attempt graceful shutdown; if stuck, force stop.
- SSH unreachable:
  - Dump VM state summary, attempt to attach GUI for debugging.
- Disk growth:
  - Enforce `runs/` GC by age/size.
- Host resource starvation:
  - Reduce concurrency; downgrade per-VM memory; detect swap pressure and pause queue.
- Runner crash / kill:
  - On next start, sweep runs in non-terminal states; provide `vmctl kill` and `vmctl gc` to recover.
- Interrupt handling:
  - Handle `SIGINT`/`SIGTERM` to request guest shutdown and write terminal state to `run-state.json`.

## Implementation Notes (Swift)

Key AVF objects:

- `VZVirtualMachineConfiguration`
- `VZMacPlatformConfiguration`, `VZMacOSBootLoader`
- `VZMacAuxiliaryStorage`, `VZMacMachineIdentifier`, `VZMacHardwareModel`
- `VZDiskImageStorageDeviceAttachment`
- `VZVirtioNetworkDeviceConfiguration` + bridged/NAT attachments
- `VZVirtioSocketDeviceConfiguration` (vsock control plane)
- `VZVirtioFileSystemDeviceConfiguration` (VirtioFS share)
- `VZVirtualMachine` + delegate callbacks for lifecycle

Viewer:

- AppKit window containing `VZVirtualMachineView` bound to the `VZVirtualMachine`.

## Open Decisions

- Minimum supported host macOS version (driven by required AVF APIs like NAT and vsock usage patterns).
- Whether to add a VM “pool” of pre-created base identities if per-run identity is not viable for cloned installed disks.
- Whether to support suspend/resume (save/restore) for faster “warm starts”.
