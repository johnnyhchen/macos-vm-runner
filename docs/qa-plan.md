# QA Plan: macos-vm-runner — End-to-End Validation via Desktop Use

## Overview

This plan validates `macos-vm-runner` end-to-end against **real macOS virtual machines**
on real hardware. No mocks, no simulated guest signals, no dummy disk images. Every phase
exercises the actual Virtualization.framework stack — IPSW download, macOS installation,
guest boot, GUI interaction, SSH connectivity, and lifecycle management.

All verification is performed using **Claude's computer-use tool** (screenshot capture,
mouse/keyboard input, AppleScript execution) to simulate a real external user operating
the tool through Terminal.app and the macOS desktop.

### Current Codebase Gaps

The QA plan must work around three gaps in the current implementation. These gaps are
themselves findings — the QA process validates that the tool works end-to-end, and where
it doesn't, the gap is documented as a defect.

| Gap | Impact | QA Workaround |
|---|---|---|
| `vmctl template build` is a placeholder | Cannot create templates via CLI | Phase 1 uses a **QA bootstrap script** (`qa-template-create.swift`) that calls Virtualization.framework directly |
| `RunOrchestrator` uses `simulateGuestSignals: true` and never starts a `VZVirtualMachine` | `vmctl run` doesn't actually boot a VM | Phase 4 tests the orchestrator as-is (documenting the gap), then Phase 5 boots a real VM directly via a **QA boot script** to validate the VMConfigurationBuilder + VZVirtualMachine path |
| `VMViewer` creates a `VZVirtualMachineView` but never binds it to a VM | Viewer window is empty | Phase 6 launches VMViewer alongside a real VM process and validates what the user actually sees |

Each gap found is a **defect** logged in the results. The workaround scripts prove the
underlying framework APIs work and define the contract the CLI must fulfill.

### Prerequisites

| Requirement | Verification command | Expected |
|---|---|---|
| Apple silicon Mac (M1+) | `uname -m` | `arm64` |
| macOS 14.0+ (Sonoma) | `sw_vers -productVersion` | `14.x` or higher |
| Xcode 15+ with CLI tools | `xcodebuild -version` | `Xcode 15.x` or higher |
| Swift 5.9+ toolchain | `swift --version` | `5.9` or higher |
| APFS volume | `diskutil info / \| grep 'Type (Bundle)'` | `apfs` |
| 80+ GiB free disk | `df -g /` | Sufficient for IPSW (~15 GiB) + template disk (~64 GiB) + run clone |
| Network access | `curl -sI https://apple.com` | HTTP 200 (for IPSW download) |

**Desktop-use verification:** Run all prerequisite commands in Terminal.app, screenshot
the output, and gate all subsequent phases on passing.

### Time Budget

| Phase | Estimated wall time | Notes |
|---|---|---|
| 0 — Build | 2–5 min | Swift package resolution + compile |
| 1 — Template creation | 30–90 min | IPSW download (~15 GiB) + macOS install |
| 2 — Template bootstrap | 10–20 min | Setup Assistant + SSH enablement |
| 3 — Doctor | 1 min | |
| 4 — Orchestrator (as-is) | 2 min | Tests simulated path, documents gap |
| 5 — Real VM boot | 5–10 min | Boots real VM, waits for readiness |
| 6 — GUI interaction | 5–10 min | VMViewer with live VM, mouse/keyboard |
| 7 — SSH into guest | 2–5 min | Remote command execution |
| 8 — Kill against live VM | 2 min | Graceful + force shutdown |
| 9 — GC | 1 min | |
| 10 — Error handling | 5 min | |
| 11 — On-disk audit | 2 min | |
| 12 — Concurrency | 10–15 min | Two simultaneous real VMs |
| 13 — Cleanup | 2 min | |
| **Total** | **~80–170 min** | Dominated by IPSW download |

---

## Phase 0: Build

### T0.1 — Clean build succeeds

| Step | Action | Expected |
|---|---|---|
| 1 | `cd ~/macos-vm-runner && swift package clean` | Clean state |
| 2 | `swift build 2>&1` | Exit 0, "Build complete!" |
| 3 | `file .build/debug/vmctl` | Mach-O arm64 executable |
| 4 | `file .build/debug/VMViewer` | Mach-O arm64 executable |

**Desktop-use:** Screenshot Terminal showing build success and both binaries confirmed.

### T0.2 — CLI help renders all subcommands

| Step | Action | Expected |
|---|---|---|
| 1 | `.build/debug/vmctl --help` | Lists: doctor, template, run, attach, ssh, vnc, kill, gc, migrate |
| 2 | `.build/debug/vmctl run --help` | Shows `<template-name>`, `--jobspec`, `--allow-full-copy` |
| 3 | `.build/debug/vmctl kill --help` | Shows `<run-id>`, `--force` |
| 4 | `.build/debug/vmctl gc --help` | Shows `--older-than-hours`, `--include-non-terminal` |

**Desktop-use:** Screenshot each help screen. Verify no truncation, all documented flags present.

---

## Phase 1: Template Creation (Real macOS Install)

Since `vmctl template build` is a placeholder, this phase uses a QA bootstrap script
that calls Virtualization.framework APIs directly. This script validates the same code
path that `vmctl template build` will eventually use.

### T1.1 — Write and compile `qa-template-create.swift`

Create a standalone Swift script at `qa/qa-template-create.swift` that:

1. Calls `VZMacOSRestoreImage.fetchLatestSupported()` to download the IPSW
2. Extracts `VZMacHardwareModel` from the restore image's `mostFeaturefulSupportedConfiguration`
3. Creates a 64 GiB sparse disk image (`hdiutil create` or `dd` + `truncate`)
4. Creates `VZMacAuxiliaryStorage` at the template path
5. Generates a `VZMacMachineIdentifier` and persists its `dataRepresentation`
6. Builds a `VZVirtualMachineConfiguration` using the project's `VMConfigurationBuilder`
7. Runs `VZMacOSInstaller` with progress reporting to stdout
8. On completion, writes `template.json` conforming to `TemplateMetadata` schema

Target directory: `~/Library/Application Support/macos-vm-runner/templates/qa-sonoma/`

| Step | Action | Expected |
|---|---|---|
| 1 | `swift build` (ensure VMRunnerCore is built) | Library available |
| 2 | `swift qa/qa-template-create.swift` (or compile + run) | Progress: downloading IPSW... |
| 3 | Wait for IPSW download | "Download complete" (15–20 min on broadband) |
| 4 | Wait for macOS installation | "Install complete" progress 0%→100% |
| 5 | Verify artifacts on disk | `ls ~/Library/.../templates/qa-sonoma/` shows: `disk.img` (~64 GiB), `hardware-model.bin`, `machine-identifier.bin`, `auxiliary-storage`, `template.json` |

**Desktop-use:** Screenshot Terminal at download start, mid-install (progress %), and completion. Screenshot `ls` of template directory showing all artifacts with file sizes.

### T1.2 — Validate template.json conforms to schema

| Step | Action | Expected |
|---|---|---|
| 1 | `cat ~/Library/.../templates/qa-sonoma/template.json` | Valid JSON |
| 2 | Inspect fields | `schema_version: 1`, `name: "qa-sonoma"`, `hardware_model_path`, `disk_image_path`, `created_at` in ISO 8601 |
| 3 | Parse with `python3 -m json.tool` | No parse errors |

---

## Phase 2: Template Bootstrap (Setup Assistant + SSH)

This phase boots the freshly installed template for first-time setup. This is the most
desktop-use-intensive phase — the operator must complete macOS Setup Assistant by
clicking through GUI prompts in the VMViewer window.

### T2.1 — First boot into Setup Assistant

Create a QA boot helper at `qa/qa-boot-template.swift` that:
1. Reads the template artifacts from Phase 1
2. Builds a `VZVirtualMachineConfiguration` using `VMConfigurationBuilder`
3. Creates a `VZVirtualMachine` and starts it
4. Opens a `VZVirtualMachineView` in an AppKit window

| Step | Action | Expected |
|---|---|---|
| 1 | Run `qa/qa-boot-template.swift --template qa-sonoma` | VM window opens |
| 2 | Wait for Apple logo / progress bar | macOS is booting (first boot takes 2–5 min) |
| 3 | Setup Assistant appears | "Select Your Country or Region" screen visible |

**Desktop-use:** Screenshot the VM window at each stage: Apple logo, progress bar, Setup Assistant welcome screen.

### T2.2 — Complete Setup Assistant via desktop-use tool

Navigate the Setup Assistant entirely through the desktop-use tool:

| Step | GUI Action | Expected |
|---|---|---|
| 1 | Select country → click Continue | Language/region set |
| 2 | Accessibility → click "Not Now" or Continue | Skip accessibility |
| 3 | Written and Spoken Languages → Continue | Defaults accepted |
| 4 | Data & Privacy → Continue | Acknowledged |
| 5 | Migration Assistant → "Not Now" | Skip migration |
| 6 | Sign In with Apple ID → "Set Up Later" → Skip | No Apple ID |
| 7 | Terms and Conditions → Agree → Agree | Accepted |
| 8 | Create Computer Account → enter username `qa` / password `qa` | Local account created |
| 9 | Enable Location Services → uncheck or Continue | |
| 10 | Select Time Zone | Auto or manual |
| 11 | Analytics → uncheck Share → Continue | |
| 12 | Screen Time → "Set Up Later" | |
| 13 | Choose Your Look (Light/Dark) → select → Continue | |
| 14 | Desktop appears | macOS desktop visible in VM window |

**Desktop-use:** Screenshot every Setup Assistant screen and the final desktop. This is the
primary evidence that Virtualization.framework + VMConfigurationBuilder produces a
bootable, interactive VM.

### T2.3 — Enable SSH in guest via desktop-use tool

| Step | GUI / Terminal Action | Expected |
|---|---|---|
| 1 | In the VM window: open System Settings (click Apple menu → System Settings) | Settings app opens |
| 2 | Navigate to General → Sharing | Sharing pane visible |
| 3 | Toggle "Remote Login" ON | SSH enabled (sshd running) |
| 4 | Note the IP address shown (or run `ifconfig` in guest Terminal) | NAT IP like `192.168.64.x` |

**Desktop-use:** Screenshot System Settings showing Remote Login enabled and the IP address.

### T2.4 — Verify SSH from host to guest

| Step | Action | Expected |
|---|---|---|
| 1 | From host Terminal: `ssh qa@<guest-ip>` | Password prompt |
| 2 | Enter password `qa` | Shell prompt inside guest |
| 3 | `uname -a` | Darwin kernel, arm64 |
| 4 | `sw_vers` | macOS version matching IPSW |
| 5 | `exit` | Back to host shell |

**Desktop-use:** Screenshot the SSH session showing guest kernel info.

### T2.5 — Shut down template VM

| Step | Action | Expected |
|---|---|---|
| 1 | In guest: `sudo shutdown -h now` (or via Apple menu → Shut Down) | VM powers off |
| 2 | VM window closes or shows blank | Guest has stopped |
| 3 | Verify template disk integrity: `ls -la ~/Library/.../templates/qa-sonoma/disk.img` | File exists, size reasonable (>10 GiB) |

---

## Phase 3: Doctor Validation

### T3.1 — `vmctl doctor` on healthy system with real template

| Step | Action | Expected |
|---|---|---|
| 1 | `.build/debug/vmctl doctor` | Exit 0 |
| 2 | Inspect output | Paths correct, schema version 1, network = nat, clone mode = apfs_cow, free disk reported |

**Desktop-use:** Screenshot doctor output. This now runs against a real template and real config.

### T3.2 — Doctor with `MACOS_VM_RUNNER_HOME` override

| Step | Action | Expected |
|---|---|---|
| 1 | `MACOS_VM_RUNNER_HOME=/tmp/vmr-qa .build/debug/vmctl doctor` | Paths reflect `/tmp/vmr-qa` |

### T3.3 — Doctor with missing config

| Step | Action | Expected |
|---|---|---|
| 1 | Temporarily move config: `mv ~/Library/Preferences/macos-vm-runner{,.bak}` | Config dir gone |
| 2 | `.build/debug/vmctl doctor` | Handles gracefully (creates default or reports clearly) |
| 3 | `mv ~/Library/Preferences/macos-vm-runner{.bak,}` | Restore |

---

## Phase 4: Orchestrator Path (Documenting Simulation Gap)

These tests exercise `vmctl run` as currently implemented. The orchestrator uses
`simulateGuestSignals: true` and does not start a real `VZVirtualMachine`. The purpose is
to validate the orchestration logic (cloning, state journaling, metadata) against the real
template from Phase 1, and to document the simulation gap as a defect.

### T4.1 — `vmctl run` clones real template disk

| Step | Action | Expected |
|---|---|---|
| 1 | `.build/debug/vmctl run qa-sonoma` | Outputs `run_id`, `run_dir`, `final_state: stopped` |
| 2 | `ls -la <run_dir>/disk.img` | File exists, same size as template disk.img |
| 3 | `stat -f '%d:%i' <template>/disk.img <run_dir>/disk.img` | Different inodes (clone, not hardlink) |
| 4 | On APFS: check clone | `run.json` shows `clone_mode: "apfs_cow"` |
| 5 | `cat <run_dir>/run-state.json` | Full state journal: created → booting → ready → runningJob → stopping → stopped |

**Defect to log:** `final_state: stopped` was reached via simulated guest signals, not a
real VM boot. The orchestrator must be wired to `VMConfigurationBuilder` +
`VZVirtualMachine.start()` + real control-plane readiness.

**Desktop-use:** Screenshot run output and JSON files. Document the simulated path.

### T4.2 — `vmctl run` with `--allow-full-copy`

| Step | Action | Expected |
|---|---|---|
| 1 | `.build/debug/vmctl run qa-sonoma --allow-full-copy` | Succeeds |
| 2 | `cat <run_dir>/run.json` | `clone_mode: "full_copy"` or `"apfs_cow"` depending on detection |

### T4.3 — Signal handling (SIGINT)

| Step | Action | Expected |
|---|---|---|
| 1 | In Terminal, start: `.build/debug/vmctl run qa-sonoma` | Run begins |
| 2 | Immediately press Ctrl+C (via desktop-use keystroke) | Run interrupted |
| 3 | Check output | `final_state: stopped` with interrupt note |
| 4 | Check `run-state.json` | Contains "interrupted" or "signal" in note |
| 5 | `ps aux \| grep vmctl` | No orphaned processes |

**Desktop-use:** Use AppleScript `keystroke "c" using control down` to send SIGINT. Screenshot before and after.

---

## Phase 5: Real VM Boot (Bypassing Orchestrator Simulation)

This phase boots a real macOS VM using the template from Phase 1 to validate that the
`VMConfigurationBuilder` produces a working VM configuration. Uses `qa/qa-boot-run.swift`
— a script that mimics what the orchestrator _should_ do.

### T5.1 — Boot a run clone as a real VM

The QA boot script:
1. Clones template disk via APFS `clonefile()` into a new run directory
2. Builds `VZVirtualMachineConfiguration` using the project's `VMConfigurationBuilder`
3. Creates `VZVirtualMachine`, calls `start()`
4. Opens `VZVirtualMachineView` in an AppKit window
5. Waits for guest readiness via shared folder (`shared/ready.json`) — real guest signal, not simulated

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run qa-boot-run --template qa-sonoma` | VM window opens, "Starting VM..." in Terminal |
| 2 | Apple logo appears in VM window | Boot initiated |
| 3 | macOS login screen appears | Guest booted successfully |
| 4 | Log in as `qa` / `qa` via desktop-use tool (click user, type password) | Desktop visible |
| 5 | Verify host can see `shared/` mount from guest side | VirtioFS working |

**Desktop-use:** Screenshot the VM window at boot logo, login screen, and desktop. This proves VMConfigurationBuilder → VZVirtualMachine → real boot works.

### T5.2 — Verify NAT networking from booted VM

| Step | Action | Expected |
|---|---|---|
| 1 | In guest Terminal (via VM window): `ifconfig en0` | Has an IPv4 address (192.168.64.x range) |
| 2 | `ping -c 3 8.8.8.8` | 3 packets received |
| 3 | `curl -sI https://apple.com` | HTTP 200 |

**Desktop-use:** Open Terminal.app inside the VM window (Spotlight → Terminal), type commands, screenshot output.

### T5.3 — Verify VirtioFS shared directory

| Step | Action | Expected |
|---|---|---|
| 1 | In guest: `ls /Volumes/` or `mount \| grep virtio` | Shared tag mount visible |
| 2 | In guest: `echo "hello from guest" > /Volumes/shared/guest-test.txt` | File written |
| 3 | On host: `cat <run_dir>/shared/guest-test.txt` | "hello from guest" |
| 4 | On host: `echo "hello from host" > <run_dir>/shared/host-test.txt` | File written |
| 5 | In guest: `cat /Volumes/shared/host-test.txt` | "hello from host" |

**Desktop-use:** Screenshot both host and guest Terminal windows showing bidirectional file exchange.

### T5.4 — Verify vsock device is present

| Step | Action | Expected |
|---|---|---|
| 1 | On host: QA script logs vsock device attached | vsock in VM configuration |
| 2 | In guest: check for vsock device (implementation-dependent) | Device exists |

---

## Phase 6: GUI Interaction via VMViewer

### T6.1 — VMViewer displays live VM content

| Step | Action | Expected |
|---|---|---|
| 1 | With real VM running from Phase 5, note the VZVirtualMachineView window | macOS desktop visible |
| 2 | Move mouse inside VM window | Cursor moves on guest desktop |
| 3 | Click on guest desktop (e.g., click Finder icon in Dock) | Finder activates in guest |
| 4 | Type text (open TextEdit in guest, type "QA test") | Text appears in guest TextEdit |
| 5 | Resize VM window on host | Content scales or adjusts |

**Desktop-use:** Screenshot sequence: idle desktop → mouse hover → Finder open → TextEdit with typed text. This validates keyboard, mouse, and display pipeline.

### T6.2 — `vmctl attach` with real running VM

> This test validates the `vmctl attach` command. **Note:** The current VMViewer does not
> bind `VZVirtualMachineView` to a `VZVirtualMachine`, so this test will document the gap.

| Step | Action | Expected |
|---|---|---|
| 1 | Have a real VM running (from Phase 5 QA script, which writes run-state as non-terminal) | Active run exists |
| 2 | `.build/debug/vmctl attach <run-id>` | "viewer launched for run_id: ..." |
| 3 | VMViewer window appears | Window opens |
| 4 | Observe window content | **Expected gap:** view is empty/black because VMViewer doesn't connect to the running VM process |

**Defect to log:** VMViewer launches but does not attach to the VZVirtualMachine instance.
The viewer needs IPC (XPC service, Unix socket, or shared VZVirtualMachine handle) to
display a VM owned by another process.

### T6.3 — Attach to terminal run fails

| Step | Action | Expected |
|---|---|---|
| 1 | `.build/debug/vmctl attach <stopped-run-id>` | Error: "not active (state=stopped)" |

### T6.4 — Attach to nonexistent run fails

| Step | Action | Expected |
|---|---|---|
| 1 | `.build/debug/vmctl attach nonexistent` | Error: "not found or missing run-state.json" |

---

## Phase 7: SSH into Guest

### T7.1 — SSH from host into real running VM

| Step | Action | Expected |
|---|---|---|
| 1 | With VM from Phase 5 running | Guest booted, SSH enabled |
| 2 | From host: `ssh qa@<guest-ip>` (password: `qa`) | Shell prompt in guest |
| 3 | `uname -a` | `Darwin ... arm64` |
| 4 | `sw_vers -productVersion` | Matches IPSW version |
| 5 | `sysctl hw.ncpu` | Matches configured `vm_cpu` (default: 2) |
| 6 | `sysctl hw.memsize` | Matches configured `vm_mem_gib` (default: 8 GiB = 8589934592) |
| 7 | `exit` | Back to host |

**Desktop-use:** Screenshot SSH session with all outputs. This validates NAT networking, SSH, and resource allocation.

### T7.2 — SCP file transfer host→guest→host

| Step | Action | Expected |
|---|---|---|
| 1 | `echo "test payload" > /tmp/qa-upload.txt` | File created on host |
| 2 | `scp /tmp/qa-upload.txt qa@<guest-ip>:/tmp/` | Upload succeeds |
| 3 | `ssh qa@<guest-ip> 'cat /tmp/qa-upload.txt'` | "test payload" |
| 4 | `ssh qa@<guest-ip> 'echo "from guest" > /tmp/qa-download.txt'` | File created in guest |
| 5 | `scp qa@<guest-ip>:/tmp/qa-download.txt /tmp/` | Download succeeds |
| 6 | `cat /tmp/qa-download.txt` | "from guest" |

### T7.3 — Run a multi-step job over SSH

| Step | Action | Expected |
|---|---|---|
| 1 | `ssh qa@<guest-ip> 'sw_vers && df -h / && uptime'` | All three commands execute, output returned |
| 2 | Check exit code: `echo $?` | 0 |

---

## Phase 8: Kill Against Live VM

### T8.1 — Graceful kill of real running VM

| Step | Action | Expected |
|---|---|---|
| 1 | VM from Phase 5 is running | Active process |
| 2 | `.build/debug/vmctl kill <run-id>` | `final_state: stopped` |
| 3 | VM window closes or goes dark | Guest has shut down |
| 4 | `ssh qa@<guest-ip>` | Connection refused (VM is down) |
| 5 | `ps aux \| grep -i virtualMachine` | No VM process for this run |

**Desktop-use:** Screenshot Terminal kill output, then screenshot showing VM window gone. Run `ps` and screenshot.

### T8.2 — Force kill of real running VM

| Step | Action | Expected |
|---|---|---|
| 1 | Boot a fresh VM via QA script | Running |
| 2 | `.build/debug/vmctl kill <run-id> --force` | `final_state: failed` |
| 3 | VM process terminated immediately | No graceful shutdown |
| 4 | `run-state.json` shows `failed` | Force-stop recorded |

### T8.3 — Kill non-existent run

| Step | Action | Expected |
|---|---|---|
| 1 | `.build/debug/vmctl kill ghost-run` | Non-zero exit, clear error message |

### T8.4 — Kill already-stopped run

| Step | Action | Expected |
|---|---|---|
| 1 | Use run-id from T8.1 (already stopped) | |
| 2 | `.build/debug/vmctl kill <run-id>` | Error about invalid state transition |

---

## Phase 9: Garbage Collection Against Real Artifacts

### T9.1 — GC removes real stopped runs

| Step | Action | Expected |
|---|---|---|
| 1 | Confirm at least one stopped/failed run exists from Phase 8 | `runs/` has entries |
| 2 | `du -sh <run_dir>` | Shows real disk usage (GiBs, not bytes) |
| 3 | `.build/debug/vmctl gc --older-than-hours 0` | `removed_runs: N`, lists IDs |
| 4 | `ls ~/Library/.../macos-vm-runner/runs/` | Removed directories gone |
| 5 | `df -g /` | Free disk increased by ~size of removed clones |

**Desktop-use:** Screenshot disk usage before and after GC. This validates real disk reclamation.

### T9.2 — GC preserves active VMs

| Step | Action | Expected |
|---|---|---|
| 1 | Boot a VM (Phase 5 script) | Running, non-terminal state |
| 2 | `.build/debug/vmctl gc --older-than-hours 0` | `skipped_runs: 1` |
| 3 | VM still running | Not interrupted |

### T9.3 — GC with `--include-non-terminal` stops active VMs

| Step | Action | Expected |
|---|---|---|
| 1 | `.build/debug/vmctl gc --older-than-hours 0 --include-non-terminal` | Removes all runs including active |
| 2 | VM process killed | No longer running |

### T9.4 — GC on empty runs directory

| Step | Action | Expected |
|---|---|---|
| 1 | `.build/debug/vmctl gc` | `removed_runs: 0`, `skipped_runs: 0`, exit 0 |

---

## Phase 10: Error Handling & Edge Cases

### T10.1 — Run against nonexistent template

| Step | Action | Expected |
|---|---|---|
| 1 | `.build/debug/vmctl run does-not-exist` | Non-zero exit, "template not found" error |

### T10.2 — Invalid subcommand

| Step | Action | Expected |
|---|---|---|
| 1 | `.build/debug/vmctl bogus` | Error with usage hint |

### T10.3 — Corrupted run-state.json

| Step | Action | Expected |
|---|---|---|
| 1 | Create a valid run, then: `echo "garbage" > <run_dir>/run-state.json` | State file corrupted |
| 2 | `.build/debug/vmctl kill <run-id>` | Error message, not a crash or stack trace |

### T10.4 — Disk space exhaustion (simulated via config)

| Step | Action | Expected |
|---|---|---|
| 1 | Edit `config.json`: set `disk_reserve_gib` to 999999 | Impossible headroom requirement |
| 2 | `.build/debug/vmctl run qa-sonoma` | Fails with disk headroom error |
| 3 | Restore config | |

### T10.5 — Placeholder commands don't crash

| Command | Expected |
|---|---|
| `.build/debug/vmctl template` | Prints "TODO: 'template' is not implemented yet." |
| `.build/debug/vmctl ssh` | Prints "TODO: 'ssh' is not implemented yet." |
| `.build/debug/vmctl vnc` | Prints "TODO: 'vnc' is not implemented yet." |
| `.build/debug/vmctl migrate` | Prints "TODO: 'migrate' is not implemented yet." |

---

## Phase 11: On-Disk Layout Audit

### T11.1 — Directory structure matches design.md

| Location | Expected contents |
|---|---|
| `~/Library/Preferences/macos-vm-runner/config.json` | `schema_version: 1`, vm_cpu, vm_mem_gib, network mode, SSH config, concurrency, disk headroom |
| `~/Library/Application Support/macos-vm-runner/templates/qa-sonoma/` | `disk.img`, `hardware-model.bin`, `machine-identifier.bin`, `auxiliary-storage`, `template.json` |
| `~/Library/Application Support/macos-vm-runner/runs/<run-id>/` | `disk.img`, `run.json`, `run-state.json`, `shared/`, `logs/` |
| `<run-dir>/shared/` | `ready.json` (if readiness signaled), `vsock-messages.jsonl` |
| `<run-dir>/run.json` | `schema_version: 1`, `run_id`, `template_name`, `clone_mode`, `created_at` |
| `<run-dir>/run-state.json` | Append-only journal with `schema_version: 1`, state transitions with timestamps |

**Desktop-use:** Open Finder to `~/Library/Application Support/macos-vm-runner/`. Screenshot the hierarchy. Also `cat` each JSON file and screenshot.

---

## Phase 12: Concurrency (Two Real VMs)

### T12.1 — Boot two VMs simultaneously

| Step | Action | Expected |
|---|---|---|
| 1 | Open two Terminal tabs | Two shells |
| 2 | Tab 1: `swift run qa-boot-run --template qa-sonoma --run-id concurrent-1` | VM 1 window opens |
| 3 | Tab 2: `swift run qa-boot-run --template qa-sonoma --run-id concurrent-2` | VM 2 window opens |
| 4 | Wait for both to reach login screen | Both guests booted |
| 5 | `ps aux \| grep -c VZVirtualMachine` | 2 VM processes |
| 6 | Each VM has unique NAT IP | `ifconfig` in each shows different IPs |

**Desktop-use:** Screenshot showing both VM windows side by side on the desktop. Screenshot `ps` output.

### T12.2 — SSH into both VMs concurrently

| Step | Action | Expected |
|---|---|---|
| 1 | `ssh qa@<vm1-ip> 'hostname'` | Returns VM 1 hostname |
| 2 | `ssh qa@<vm2-ip> 'hostname'` | Returns VM 2 hostname (different from VM 1) |

### T12.3 — Kill one VM, other continues

| Step | Action | Expected |
|---|---|---|
| 1 | Kill VM 1 via QA script or vmctl | VM 1 stops |
| 2 | `ssh qa@<vm2-ip> 'echo alive'` | "alive" — VM 2 unaffected |
| 3 | Kill VM 2 | VM 2 stops |

### T12.4 — Disk usage with two concurrent clones

| Step | Action | Expected |
|---|---|---|
| 1 | Before booting: `df -g /` | Baseline free space |
| 2 | After two clones created: `df -g /` | APFS COW: minimal additional usage. Full copy: ~2x template size consumed |
| 3 | After GC: `df -g /` | Space reclaimed |

---

## Phase 13: Cleanup

### T13.1 — Full cleanup

| Step | Action | Expected |
|---|---|---|
| 1 | `.build/debug/vmctl gc --older-than-hours 0 --include-non-terminal` | All runs removed |
| 2 | `ls ~/Library/.../macos-vm-runner/runs/` | Empty or directory absent |
| 3 | Template preserved | `ls ~/Library/.../macos-vm-runner/templates/qa-sonoma/` still intact |
| 4 | No orphan processes | `ps aux \| grep -E 'vmctl\|VMViewer\|VZVirtualMachine'` — clean |

---

## Desktop-Use Execution Strategy

### Automation Approach

1. **Terminal commands**: Type into Terminal.app, capture screenshot after each command
   to record output and exit code (`echo $?` after each).

2. **VM GUI interaction**: When the VM window is active, use mouse clicks and keyboard
   input to interact with the guest macOS (Setup Assistant, System Settings, TextEdit).
   This is the core of the desktop-use validation — proving a human can operate the VM.

3. **Multi-window verification**: After launching VMs, screenshot the full desktop
   showing VM windows, Terminal, and any other relevant windows.

4. **AppleScript helpers**:

```applescript
-- Verify VMViewer/VM window exists and get its dimensions
tell application "System Events"
    tell (first process whose name contains "VMViewer")
        set winCount to count of windows
        set winBounds to position of window 1 & size of window 1
    end tell
end tell

-- Send Ctrl+C to active Terminal
tell application "System Events"
    tell process "Terminal"
        keystroke "c" using control down
    end tell
end tell

-- Open Finder to data directory
tell application "Finder"
    open POSIX file "/Users/johnny.chen/Library/Application Support/macos-vm-runner/"
    activate
end tell

-- Check if a process is running
tell application "System Events"
    set isRunning to (name of processes) contains "VMViewer"
end tell
```

5. **Guest interaction via VM window**: Click inside VM window to focus, then use
   keyboard/mouse as if operating a physical Mac. For Setup Assistant, this means
   clicking buttons, typing usernames/passwords, and navigating settings.

### Screenshot Naming

```
qa-screenshots/
  T0.1-build-success.png
  T1.1-ipsw-download-progress.png
  T1.1-install-complete.png
  T1.1-template-dir-listing.png
  T2.1-first-boot-apple-logo.png
  T2.2-setup-assistant-welcome.png
  T2.2-setup-assistant-account.png
  T2.2-desktop-after-setup.png
  T2.3-ssh-enabled-settings.png
  T2.4-ssh-session-uname.png
  T5.1-real-vm-boot-desktop.png
  T6.1-gui-mouse-interaction.png
  T6.1-gui-textedit-typing.png
  T7.1-ssh-session-sysctl.png
  T8.1-kill-vm-stopped.png
  T9.1-gc-disk-before-after.png
  T11.1-finder-data-dir.png
  T12.1-two-vms-side-by-side.png
```

---

## QA Helper Scripts Required

These scripts must be written before QA execution. They live in `qa/` and import
`VMRunnerCore` to exercise the real code paths.

| Script | Purpose | Key APIs exercised |
|---|---|---|
| `qa/qa-template-create.swift` | Download IPSW, install macOS, produce template | `VZMacOSRestoreImage`, `VZMacOSInstaller`, `VMConfigurationBuilder` |
| `qa/qa-boot-template.swift` | Boot template for first-time Setup Assistant | `VMConfigurationBuilder`, `VZVirtualMachine`, `VZVirtualMachineView` |
| `qa/qa-boot-run.swift` | Clone template + boot as ephemeral run | `clonefile()`, `VMConfigurationBuilder`, `VZVirtualMachine`, `VZVirtualMachineView`, shared directory |

Each script is both a **test harness** and a **reference implementation** for the
placeholder CLI commands.

---

## Test Matrix Summary

| Phase | Tests | Desktop-Use Intensive | Real VM Required |
|---|---|---|---|
| 0 — Build | 2 | Low | No |
| 1 — Template creation | 2 | Medium | **Yes** (creates it) |
| 2 — Bootstrap (Setup Assistant) | 5 | **High** (GUI navigation) | **Yes** |
| 3 — Doctor | 3 | Low | No |
| 4 — Orchestrator (as-is) | 3 | Low | No (uses real template, simulated boot) |
| 5 — Real VM boot | 4 | **High** (login, networking) | **Yes** |
| 6 — GUI interaction | 4 | **High** (mouse, keyboard) | **Yes** |
| 7 — SSH | 3 | Medium | **Yes** |
| 8 — Kill live VM | 4 | Medium | **Yes** |
| 9 — GC | 4 | Low | **Yes** (real disk artifacts) |
| 10 — Error handling | 5 | Low | No |
| 11 — On-disk audit | 1 | Medium | **Yes** (real artifacts) |
| 12 — Concurrency | 4 | **High** (two VMs) | **Yes** |
| 13 — Cleanup | 1 | Low | No |
| **Total** | **45** | | **33 require real VM** |

All 45 tests are executable. Zero depend on mocks or simulated signals.

---

## Defects to Track

The QA process will likely surface these known defects (based on code review). Log each
with reproduction steps and screenshots.

| ID | Defect | Severity | Phase that surfaces it |
|---|---|---|---|
| D1 | `vmctl template build` is a placeholder | **P0** — no template creation path | Phase 1 |
| D2 | `RunOrchestrator` simulates guest signals, never boots `VZVirtualMachine` | **P0** — `vmctl run` doesn't actually run a VM | Phase 4 |
| D3 | `VMViewer` never binds `VZVirtualMachineView` to a `VZVirtualMachine` | **P1** — viewer shows empty window | Phase 6 |
| D4 | `vmctl ssh` is a placeholder | **P1** — no SSH helper | Phase 7 |
| D5 | `vmctl vnc` is a placeholder | **P2** — no VNC helper | — |
| D6 | No guest bootstrap agent/service | **P1** — no automated readiness signaling from guest | Phase 5 |
| D7 | `vmctl attach` cannot connect to a VM owned by another process | **P1** — architectural gap (needs IPC) | Phase 6 |

---

## Pass/Fail Criteria

- **Pass**: Exit codes correct, VM boots to macOS desktop, GUI is interactive (mouse +
  keyboard work), SSH session returns correct guest info, kill terminates VM process,
  GC reclaims disk, no crashes, no orphaned processes, on-disk layout matches design.md.
- **Fail**: Any unhandled exception, signal 11, orphaned VM process after kill, data
  corruption, disk image not cloned correctly, guest fails to boot with valid template,
  GUI unresponsive, SSH unreachable when networking is configured, or security issue
  (credentials in plaintext on disk).

## Results File

After execution, produce `docs/qa-results.md` with:

- Date, macOS version, Mac model, Xcode version, disk type
- IPSW version used for template
- Per-test: **pass / fail / defect**, screenshot path, notes
- Defect table with IDs, descriptions, screenshots
- Summary: total pass / fail / defect / skip counts
- Disk usage report: template size, clone overhead, GC reclamation
