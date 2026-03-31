# QA Plan: macos-vm-runner — End-to-End Validation via Desktop Use

## Overview

This plan validates `macos-vm-runner` end-to-end against **real macOS virtual machines**
on real hardware. No mocks, no simulated guest signals, no dummy disk images. Every phase
exercises the actual Virtualization.framework stack — IPSW-based template creation, real
VM boot via `vmctl run --gui`, GUI interaction through VMViewer, SSH connectivity, and
full lifecycle management.

All verification is performed using **Claude's computer-use tool** (screenshot capture,
mouse/keyboard input, AppleScript execution) to simulate a real external user operating
the tool through Terminal.app and the macOS desktop.

### How the Tool Works (Current Implementation)

```
Template Preparation (one-time):
  Apple sample InstallationTool-Swift → ~/VM.bundle/
    ├── Disk.img, HardwareModel, MachineIdentifier, AuxiliaryStorage

GUI VM Launch:
  vmctl run ~/VM.bundle --gui --allow-full-copy
    │
    ├─ RunOrchestrator.prepareRun()
    │    ├─ Preflight (APFS detection, disk headroom)
    │    ├─ Create runs/<run-id>/
    │    ├─ Clone/copy disk.img + hardware-model.bin + machine-id.bin + aux.img
    │    └─ Write run.json + run-state.json (state: created)
    │
    └─ ViewerLauncher.launch()
         └─ Spawns VMViewer process (writes viewer.pid)
              ├─ Reads run.json → loads artifact paths
              ├─ VMConfigurationBuilder.build() → VZVirtualMachineConfiguration
              ├─ VZVirtualMachine.start() → real macOS boot
              ├─ VZVirtualMachineView bound to VM → GUI window
              └─ State transitions: created → booting → ready → runningJob

Headless Launch (vmctl run without --gui):
  RunOrchestrator.execute() → prepareRun() + simulated guest signals
  (Does NOT boot a real VM — documented gap)
```

### Current Codebase Gaps

| Gap | Severity | Impact on QA |
|---|---|---|
| `vmctl template build` is a placeholder | **P0** | Template creation uses Apple's sample installer (external tool) |
| Headless `vmctl run` (no `--gui`) simulates guest signals | **P1** | Headless path never boots a real VM; all real-VM tests use `--gui` |
| `vmctl ssh` is a placeholder | **P1** | SSH tested directly via `ssh` command from host |
| `vmctl vnc` is a placeholder | **P2** | Not tested |
| No guest bootstrap agent | **P1** | `shared/ready.json` not written by guest automatically; readiness tracked by VMViewer delegate callbacks instead |

### Prerequisites

| Requirement | Verification | Expected |
|---|---|---|
| Apple silicon Mac (M1+) | `uname -m` | `arm64` |
| macOS 13.0+ (14+ preferred) | `sw_vers -productVersion` | `13.x` or higher |
| Xcode 15+ with CLI tools | `xcodebuild -version` | `Xcode 15.x+` |
| Swift 5.9+ | `swift --version` | `5.9+` |
| APFS volume | `diskutil info / \| grep 'Type (Bundle)'` | `apfs` |
| 80+ GiB free disk | `df -g /` | IPSW ~15 GiB + template ~64 GiB + run clones |
| Network access | `curl -sI https://developer.apple.com` | HTTP 200 (IPSW download) |

### Time Budget

| Phase | Estimated | Notes |
|---|---|---|
| 0 — Build & sign | 5 min | Compile + entitlement signing |
| 1 — Template creation | 30–90 min | Apple sample build + IPSW download + macOS install |
| 2 — First boot & Setup Assistant | 10–20 min | GUI interaction via desktop-use tool |
| 3 — Doctor | 1 min | |
| 4 — GUI VM launch (`--gui`) | 5–10 min | Real boot, verify window |
| 5 — GUI interaction | 5–10 min | Mouse, keyboard, display in VMViewer |
| 6 — SSH from host | 5 min | |
| 7 — Attach / reattach | 3 min | |
| 8 — Kill live VM | 3 min | |
| 9 — GC | 2 min | |
| 10 — Headless run (gap test) | 2 min | Documents simulation gap |
| 11 — Error handling | 5 min | |
| 12 — On-disk audit | 3 min | |
| 13 — Concurrency | 15 min | Two real VMs |
| 14 — Cleanup | 2 min | |
| **Total** | **~95–175 min** | Dominated by IPSW download |

---

## Phase 0: Build & Entitlement Signing

### T0.1 — Clean build

| Step | Action | Expected |
|---|---|---|
| 1 | `cd ~/macos-vm-runner && swift package clean` | Clean state |
| 2 | `swift build 2>&1` | Exit 0, "Build complete!" |
| 3 | `file .build/arm64-apple-macosx/debug/vmctl` | Mach-O arm64 executable |
| 4 | `file .build/arm64-apple-macosx/debug/VMViewer` | Mach-O arm64 executable |

**Desktop-use:** Screenshot Terminal showing build success and both binaries.

### T0.2 — Sign with virtualization entitlement

| Step | Action | Expected |
|---|---|---|
| 1 | Create entitlements plist (per README troubleshooting section) | `.build/virtualization.entitlements` created |
| 2 | `codesign --force --sign - --entitlements .build/virtualization.entitlements .build/arm64-apple-macosx/debug/vmctl` | Signed |
| 3 | `codesign --force --sign - --entitlements .build/virtualization.entitlements .build/arm64-apple-macosx/debug/VMViewer` | Signed |
| 4 | `codesign -d --entitlements - .build/arm64-apple-macosx/debug/vmctl 2>&1` | Shows `com.apple.security.virtualization` = true |

**Desktop-use:** Screenshot codesign verification output.

### T0.3 — CLI help renders all subcommands

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run vmctl --help` | Lists: doctor, template, run, attach, ssh, vnc, kill, gc, migrate |
| 2 | `swift run vmctl run --help` | Shows `<template-name>`, `--gui`, `--jobspec`, `--allow-full-copy` |
| 3 | `swift run vmctl kill --help` | Shows `<run-id>`, `--force` |
| 4 | `swift run vmctl gc --help` | Shows `--older-than-hours`, `--include-non-terminal` |

---

## Phase 1: Template Creation (Apple Sample Installer)

Uses Apple's Virtualization sample project to create a real `VM.bundle` with an installed
macOS guest. This is the documented template preparation path from the README.

### T1.1 — Build Apple's InstallationTool-Swift

| Step | Action | Expected |
|---|---|---|
| 1 | Download `RunningMacOSInAVirtualMachineOnAppleSilicon.zip` from Apple Developer docs | ZIP file in `~/Downloads/` |
| 2 | `unzip -o ~/Downloads/RunningMacOSInAVirtualMachineOnAppleSilicon.zip -d ~/Downloads/applevm-sample` | Sample project extracted |
| 3 | Build InstallationTool-Swift (per README): `xcodebuild -project ... -scheme InstallationTool-Swift ...` | Build succeeds |
| 4 | Sign with entitlement: `codesign --force --sign - --entitlements .../InstallationTool.entitlements .../InstallationTool-Swift` | Signed |
| 5 | `file ~/Downloads/applevm-build/Build/Products/Release/InstallationTool-Swift` | Mach-O arm64 executable |

**Desktop-use:** Screenshot build output. Confirm executable exists.

### T1.2 — Run installer to create `~/VM.bundle`

| Step | Action | Expected |
|---|---|---|
| 1 | `~/Downloads/applevm-build/Build/Products/Release/InstallationTool-Swift` | Installer starts |
| 2 | Wait for IPSW download | Progress reported to stdout (may take 15–60 min) |
| 3 | Wait for macOS installation | Progress 0%→100% |
| 4 | Verify artifacts: `ls -la ~/VM.bundle/` | Contains: `Disk.img` (~64+ GiB), `HardwareModel`, `MachineIdentifier`, `AuxiliaryStorage` |

**Desktop-use:** Screenshot Terminal at download start, mid-install, and completion.
Screenshot `ls -la` of `~/VM.bundle/` showing all artifacts with sizes.

### T1.3 — Validate template artifact integrity

| Step | Action | Expected |
|---|---|---|
| 1 | `file ~/VM.bundle/Disk.img` | Disk image or data file |
| 2 | `wc -c < ~/VM.bundle/HardwareModel` | Non-zero bytes (platform identity) |
| 3 | `wc -c < ~/VM.bundle/MachineIdentifier` | Non-zero bytes |
| 4 | `ls -la ~/VM.bundle/AuxiliaryStorage` | Non-zero size |

---

## Phase 2: First Boot & Setup Assistant

The first `vmctl run --gui` boots the freshly installed template. macOS Setup Assistant
will appear. This phase completes setup entirely through the desktop-use tool interacting
with the VMViewer window.

### T2.1 — Launch first boot via `vmctl run --gui`

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run vmctl run ~/VM.bundle --gui --allow-full-copy` | Output: `run_id: run-...`, `run_dir: ...`, `clone_mode: ...`, `viewer_status: launched pid=...` |
| 2 | VMViewer window appears on desktop | Window titled "VM Viewer - run-..." |
| 3 | Apple logo / progress bar in VM window | macOS booting (first boot: 2–5 min) |
| 4 | Setup Assistant welcome screen appears | "Select Your Country or Region" |

**Desktop-use:** Screenshot Terminal output, then screenshot VMViewer window at each stage: Apple logo, progress bar, Setup Assistant.

### T2.2 — Complete Setup Assistant via desktop-use tool

Navigate Setup Assistant entirely through the VMViewer window using desktop-use:

| Step | GUI Action | Expected |
|---|---|---|
| 1 | Select country → Continue | Language set |
| 2 | Accessibility → Not Now / Continue | Skipped |
| 3 | Written and Spoken Languages → Continue | Defaults |
| 4 | Data & Privacy → Continue | Acknowledged |
| 5 | Migration Assistant → Not Now | Skipped |
| 6 | Sign In with Apple ID → Set Up Later → Skip | No Apple ID |
| 7 | Terms and Conditions → Agree → Agree | Accepted |
| 8 | Create Computer Account: username `qa`, password `qa` | Account created |
| 9 | Enable Location Services → Continue (or uncheck) | |
| 10 | Analytics → uncheck Share → Continue | |
| 11 | Screen Time → Set Up Later | |
| 12 | Choose Your Look → select → Continue | |
| 13 | Desktop appears in VM window | macOS desktop visible |

**Desktop-use:** Screenshot every Setup Assistant screen and the final desktop. This is
the primary proof that `vmctl run --gui` → `VMViewer` → `VMConfigurationBuilder` →
`VZVirtualMachine.start()` produces a bootable, interactive VM.

### T2.3 — Enable SSH in guest

| Step | Action | Expected |
|---|---|---|
| 1 | In VM window: Apple menu → System Settings | Settings opens in guest |
| 2 | General → Sharing → toggle Remote Login ON | SSH enabled |
| 3 | Note guest IP (shown in Sharing, or open guest Terminal: `ifconfig en0`) | NAT IP like `192.168.64.x` |

**Desktop-use:** Screenshot System Settings showing Remote Login enabled with IP.

### T2.4 — Verify SSH connectivity from host

| Step | Action | Expected |
|---|---|---|
| 1 | In host Terminal: `ssh qa@<guest-ip>` | Password prompt |
| 2 | Enter password `qa` | Guest shell |
| 3 | `uname -a` | `Darwin ... arm64` |
| 4 | `sw_vers` | macOS version matching IPSW |
| 5 | `exit` | Back to host |

**Desktop-use:** Screenshot SSH session.

### T2.5 — Shut down guest and preserve template

| Step | Action | Expected |
|---|---|---|
| 1 | In guest (via VM window or SSH): `sudo shutdown -h now` | VM powers off |
| 2 | VMViewer window closes (or goes black) | `guestDidStop()` delegate fired |
| 3 | `cat <run_dir>/run-state.json` | Terminal state `stopped` recorded with timestamps |

**Desktop-use:** Screenshot the state journal showing full lifecycle.

### T2.6 — Record run-id from first boot for later phases

Save the `run_dir` path — this run's disk image now contains a fully configured macOS
with SSH enabled. It can be used as a "golden template" for subsequent phases.

---

## Phase 3: Doctor

### T3.1 — `vmctl doctor` on healthy system

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run vmctl doctor` | Exit 0 |
| 2 | Inspect output | Paths resolved, schema version 1, network = nat, clone = apfs_cow, free disk reported |

**Desktop-use:** Screenshot doctor output.

### T3.2 — Doctor with `MACOS_VM_RUNNER_HOME` override

| Step | Action | Expected |
|---|---|---|
| 1 | `MACOS_VM_RUNNER_HOME=/tmp/vmr-qa swift run vmctl doctor` | Paths reflect `/tmp/vmr-qa` |

### T3.3 — Doctor with missing config

| Step | Action | Expected |
|---|---|---|
| 1 | `mv ~/Library/Preferences/macos-vm-runner{,.bak}` | Config dir gone |
| 2 | `swift run vmctl doctor` | Handles gracefully (creates default or clear message) |
| 3 | `mv ~/Library/Preferences/macos-vm-runner{.bak,}` | Restore |

---

## Phase 4: GUI VM Launch (Happy Path)

Uses `~/VM.bundle` (or the configured golden template) to launch a fresh ephemeral VM.

### T4.1 — `vmctl run --gui` boots real VM

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run vmctl run ~/VM.bundle --gui --allow-full-copy` | Outputs `run_id`, `run_dir`, `clone_mode`, `viewer_status: launched pid=<N>` |
| 2 | VMViewer window appears | Titled "VM Viewer - run-..." |
| 3 | macOS boots in window | Apple logo → login screen (or desktop if auto-login) |
| 4 | `ps aux \| grep VMViewer` | VMViewer process running with reported PID |
| 5 | `cat <run_dir>/viewer.pid` | Matches PID from output |
| 6 | `cat <run_dir>/run-state.json` | Transitions: created → booting → ready → runningJob |

**Desktop-use:** Screenshot Terminal output, VMViewer at boot, and login/desktop screen.

### T4.2 — Run directory contains all artifacts

| Step | Action | Expected |
|---|---|---|
| 1 | `ls -la <run_dir>/` | `disk.img`, `hardware-model.bin`, `machine-id.bin`, `aux.img`, `run.json`, `run-state.json`, `shared/`, `logs/`, `viewer.pid` |
| 2 | `cat <run_dir>/run.json \| python3 -m json.tool` | Valid JSON: `schema_version: 1`, `template_name`, `clone_mode`, `disk_image_path`, `hardware_model_path`, `machine_identifier_path`, `auxiliary_storage_path` |
| 3 | `wc -c < <run_dir>/hardware-model.bin` | Non-zero (copied from template) |
| 4 | APFS clone check: `stat -f '%d:%i' ~/VM.bundle/Disk.img <run_dir>/disk.img` | Same device, different inodes |

**Desktop-use:** Screenshot `ls` and JSON output.

### T4.3 — APFS COW clone (no `--allow-full-copy`)

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run vmctl run ~/VM.bundle --gui` (no `--allow-full-copy`) | On APFS: succeeds with `clone_mode: apfs_cow`. On non-APFS: fails with clear error |
| 2 | `df -g /` | Minimal additional disk usage (COW = near-instant, near-zero space) |

---

## Phase 5: GUI Interaction

With a real VM running from Phase 4, validate that the VMViewer window is fully interactive.

### T5.1 — Mouse interaction

| Step | Action | Expected |
|---|---|---|
| 1 | Move mouse cursor into VMViewer window | Cursor appears on guest desktop |
| 2 | Click Finder icon in guest Dock | Finder window opens in guest |
| 3 | Right-click on guest desktop | Context menu appears |
| 4 | Click Apple menu in guest menu bar | Apple menu drops down |

**Desktop-use:** Screenshot sequence showing mouse interactions in guest.

### T5.2 — Keyboard interaction

| Step | Action | Expected |
|---|---|---|
| 1 | In guest: open Spotlight (Cmd+Space) | Spotlight search bar appears |
| 2 | Type "TextEdit" → press Enter | TextEdit opens in guest |
| 3 | Type "Hello from QA test" | Text appears in TextEdit document |
| 4 | Cmd+A to select all | Text highlighted |

**Desktop-use:** Screenshot TextEdit with typed text. Validates keyboard pipeline and
`capturesSystemKeys = true`.

### T5.3 — Window management

| Step | Action | Expected |
|---|---|---|
| 1 | Resize VMViewer window by dragging corner | Content adjusts (auto-reconfigure display) |
| 2 | Minimize VMViewer to Dock | Window minimizes |
| 3 | Click VMViewer in Dock to restore | Window restores with VM still running |
| 4 | Check window title bar | Shows run ID |

### T5.4 — Verify NAT networking from inside guest

| Step | Action | Expected |
|---|---|---|
| 1 | Open Terminal in guest (via Spotlight or Applications) | Guest Terminal |
| 2 | `ifconfig en0` | IPv4 address in `192.168.64.x` range |
| 3 | `ping -c 3 8.8.8.8` | 3 packets received |
| 4 | `curl -sI https://apple.com` | HTTP 200 |

**Desktop-use:** Type commands in guest Terminal via VMViewer, screenshot output.

### T5.5 — Verify VirtioFS shared directory

| Step | Action | Expected |
|---|---|---|
| 1 | In guest Terminal: `ls /Volumes/` or `mount \| grep virtio` | Shared mount visible |
| 2 | In guest: `echo "hello from guest" > /Volumes/shared/guest-test.txt` | File written |
| 3 | On host: `cat <run_dir>/shared/guest-test.txt` | "hello from guest" |
| 4 | On host: `echo "hello from host" > <run_dir>/shared/host-test.txt` | File written |
| 5 | In guest: `cat /Volumes/shared/host-test.txt` | "hello from host" |

**Desktop-use:** Screenshot both host and guest terminals showing bidirectional file exchange.

---

## Phase 6: SSH from Host

### T6.1 — SSH into running VM

| Step | Action | Expected |
|---|---|---|
| 1 | VM from Phase 4 still running | SSH enabled from Phase 2 |
| 2 | From host: `ssh qa@<guest-ip>` (password: `qa`) | Guest shell |
| 3 | `uname -a` | `Darwin ... arm64` |
| 4 | `sw_vers -productVersion` | Matches IPSW macOS version |
| 5 | `sysctl hw.ncpu` | Matches `vm_cpu` (default: 2) |
| 6 | `sysctl hw.memsize` | 8589934592 (8 GiB default) |
| 7 | `exit` | Back to host |

**Desktop-use:** Screenshot SSH session with all outputs.

### T6.2 — SCP file transfer

| Step | Action | Expected |
|---|---|---|
| 1 | `echo "test payload" > /tmp/qa-upload.txt` | File on host |
| 2 | `scp /tmp/qa-upload.txt qa@<guest-ip>:/tmp/` | Upload succeeds |
| 3 | `ssh qa@<guest-ip> 'cat /tmp/qa-upload.txt'` | "test payload" |
| 4 | `ssh qa@<guest-ip> 'echo "from guest" > /tmp/qa-download.txt'` | File in guest |
| 5 | `scp qa@<guest-ip>:/tmp/qa-download.txt /tmp/` | Download succeeds |
| 6 | `cat /tmp/qa-download.txt` | "from guest" |

### T6.3 — Run multi-command job over SSH

| Step | Action | Expected |
|---|---|---|
| 1 | `ssh qa@<guest-ip> 'sw_vers && df -h / && uptime'` | All three execute, output returned |
| 2 | `echo $?` | 0 |

---

## Phase 7: Attach / Reattach

### T7.1 — `vmctl attach` to active run (viewer already running)

| Step | Action | Expected |
|---|---|---|
| 1 | VM still running from Phase 4 with viewer open | `viewer.pid` exists |
| 2 | `swift run vmctl attach <run-id>` | Output: "viewer already running for run_id: ..." |
| 3 | No duplicate VMViewer window | Only one VM window on desktop |

**Desktop-use:** Screenshot showing single VM window after attach attempt.

### T7.2 — Kill viewer process, then reattach

| Step | Action | Expected |
|---|---|---|
| 1 | `kill $(cat <run_dir>/viewer.pid)` | VMViewer process killed, window closes |
| 2 | `swift run vmctl attach <run-id>` | "viewer launched for run_id: ..." with new PID |
| 3 | New VMViewer window appears | VM reboots or reconnects (new VZVirtualMachine from same disk) |

**Desktop-use:** Screenshot desktop after viewer kill (window gone), then after reattach (window back).

**Note:** Reattach creates a new `VZVirtualMachine` from the run's artifacts. The guest
will reboot since the previous VM process was killed. This is expected behavior — the
viewer owns the VM lifecycle.

### T7.3 — Attach to terminal run fails

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run vmctl attach <stopped-run-id>` | Error: "not active (state=stopped)" |

### T7.4 — Attach to nonexistent run fails

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run vmctl attach nonexistent-id` | Error: "not found or missing run-state.json" |

---

## Phase 8: Kill Against Live VM

### T8.1 — Graceful kill

| Step | Action | Expected |
|---|---|---|
| 1 | VM running from Phase 7 reattach | Active, viewer open |
| 2 | `swift run vmctl kill <run-id>` | `run_id: ...`, `final_state: stopped` |
| 3 | `cat <run_dir>/run-state.json` | Final entry: `stopped` |
| 4 | VMViewer window: closes or shows stopped state | Viewer detects state change |
| 5 | `ssh qa@<guest-ip>` | Connection refused (VM down) |
| 6 | `ps aux \| grep VMViewer` | No VMViewer process for this run |

**Desktop-use:** Screenshot kill output, then desktop showing VM window gone. Run `ps` and screenshot.

### T8.2 — Force kill

| Step | Action | Expected |
|---|---|---|
| 1 | Launch fresh VM: `swift run vmctl run ~/VM.bundle --gui --allow-full-copy` | Running |
| 2 | `swift run vmctl kill <run-id> --force` | `final_state: failed` |
| 3 | `cat <run_dir>/run-state.json` | Final entry: `failed` |

### T8.3 — Kill nonexistent run

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run vmctl kill ghost-run` | Non-zero exit, clear error |

### T8.4 — Kill already-stopped run

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run vmctl kill <run-id-from-T8.1>` | Error: already terminal / invalid transition |

---

## Phase 9: Garbage Collection

### T9.1 — GC removes stopped runs with real disk reclamation

| Step | Action | Expected |
|---|---|---|
| 1 | `df -g /` | Note free space before |
| 2 | `du -sh <run_dir>` from Phase 8 | Shows real disk usage (multi-GiB) |
| 3 | `swift run vmctl gc --older-than-hours 0` | `removed_runs: N`, lists IDs |
| 4 | `ls ~/Library/Application\ Support/macos-vm-runner/runs/` | Removed dirs gone |
| 5 | `df -g /` | Free space increased |

**Desktop-use:** Screenshot disk before/after GC showing real reclamation.

### T9.2 — GC preserves active VMs

| Step | Action | Expected |
|---|---|---|
| 1 | Launch a VM: `swift run vmctl run ~/VM.bundle --gui --allow-full-copy` | Running |
| 2 | `swift run vmctl gc --older-than-hours 0` | `skipped_runs: 1` |
| 3 | VM still running, window still open | Not interrupted |

### T9.3 — GC with `--include-non-terminal`

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run vmctl gc --older-than-hours 0 --include-non-terminal` | Removes all including active |

### T9.4 — GC on empty runs directory

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run vmctl gc` | `removed_runs: 0`, `skipped_runs: 0`, exit 0 |

---

## Phase 10: Headless Run (Documenting Simulation Gap)

The headless path (`vmctl run` without `--gui`) uses `RunOrchestrator.execute()` which
simulates guest signals and never starts a `VZVirtualMachine`. This phase documents the
gap and validates the orchestration logic against the real template.

### T10.1 — Headless run with real template

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run vmctl run ~/VM.bundle --allow-full-copy` (no `--gui`) | `run_id`, `run_dir`, `final_state: stopped` |
| 2 | No VMViewer window appears | Correct — headless mode |
| 3 | `cat <run_dir>/run-state.json` | Full journal: created → booting → ready → runningJob → stopping → stopped |
| 4 | `cat <run_dir>/shared/ready.json` | Simulated readiness signal (not from real guest) |

**Defect to log:** `final_state: stopped` reached via simulated signals. The headless path
must be wired to `VZVirtualMachine.start()` for real VM boot without GUI.

### T10.2 — SIGINT during headless run

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run vmctl run ~/VM.bundle --allow-full-copy` | Run starts |
| 2 | Press Ctrl+C immediately | SIGINT caught |
| 3 | Output shows `final_state: stopped` with interrupt note | Graceful |
| 4 | `ps aux \| grep vmctl` | No orphaned process |

**Desktop-use:** Use AppleScript `keystroke "c" using control down` to send SIGINT. Screenshot.

---

## Phase 11: Error Handling & Edge Cases

### T11.1 — Run against nonexistent template

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run vmctl run /nonexistent/path --gui` | Non-zero exit, clear error about missing template artifacts |

### T11.2 — Run without entitlement signing

| Step | Action | Expected |
|---|---|---|
| 1 | Rebuild: `swift build` | Fresh unsigned binaries |
| 2 | `swift run vmctl run ~/VM.bundle --gui --allow-full-copy` | Error: "doesn't have the com.apple.security.virtualization entitlement" |

**Desktop-use:** Screenshot the entitlement error. This validates the troubleshooting
section of the README.

### T11.3 — Invalid subcommand

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run vmctl bogus` | Error with usage hint |

### T11.4 — Corrupted run-state.json

| Step | Action | Expected |
|---|---|---|
| 1 | Create a valid run, then: `echo "garbage" > <run_dir>/run-state.json` | Corrupted |
| 2 | `swift run vmctl kill <run-id>` | Error message, not crash |

### T11.5 — Disk headroom exceeded (simulated via config)

| Step | Action | Expected |
|---|---|---|
| 1 | Edit `~/Library/Preferences/macos-vm-runner/config.json`: set `disk_reserve_gib: 999999` | Impossible requirement |
| 2 | `swift run vmctl run ~/VM.bundle --gui` | Fails with disk headroom error |
| 3 | Restore config | |

### T11.6 — Placeholder commands

| Command | Expected |
|---|---|
| `swift run vmctl template` | "TODO: 'template' is not implemented yet." |
| `swift run vmctl ssh` | "TODO: 'ssh' is not implemented yet." |
| `swift run vmctl vnc` | "TODO: 'vnc' is not implemented yet." |
| `swift run vmctl migrate` | "TODO: 'migrate' is not implemented yet." |

---

## Phase 12: On-Disk Audit

### T12.1 — Directory structure matches README and design.md

| Location | Expected |
|---|---|
| `~/Library/Preferences/macos-vm-runner/config.json` | `schema_version: 1`, vm_cpu, vm_mem_gib, network, SSH, concurrency, disk headroom |
| `~/Library/Application Support/macos-vm-runner/templates/` | Empty (templates referenced by absolute path to `~/VM.bundle`) |
| `~/Library/Application Support/macos-vm-runner/runs/<run-id>/` | Per README: `run.json`, `run-state.json`, `disk.img`, `hardware-model.bin`, `machine-id.bin`, `aux.img`, `shared/`, `logs/` |
| `<run_dir>/viewer.pid` | Present when VMViewer is running, cleaned up on exit |
| `<run_dir>/run.json` | `schema_version: 1`, `run_id`, `template_name`, `clone_mode`, `disk_image_path`, `hardware_model_path`, `machine_identifier_path`, `auxiliary_storage_path`, `created_at` |
| `<run_dir>/run-state.json` | `schema_version: 1`, append-only journal with state + timestamp + note per entry |

**Desktop-use:** Open Finder to `~/Library/Application Support/macos-vm-runner/`.
Screenshot the hierarchy. Also `cat` each JSON and screenshot.

---

## Phase 13: Concurrency (Two Real VMs)

### T13.1 — Launch two VMs simultaneously

| Step | Action | Expected |
|---|---|---|
| 1 | Tab 1: `swift run vmctl run ~/VM.bundle --gui --allow-full-copy` | VM 1 window appears |
| 2 | Tab 2: `swift run vmctl run ~/VM.bundle --gui --allow-full-copy` | VM 2 window appears |
| 3 | Both VMs boot to login/desktop | Two macOS instances running |
| 4 | `ps aux \| grep VMViewer \| grep -v grep` | Two VMViewer processes |
| 5 | Each VM has unique run-id | Different `run_dir` paths |

**Desktop-use:** Screenshot desktop with both VM windows side by side.

### T13.2 — Both VMs have independent networking

| Step | Action | Expected |
|---|---|---|
| 1 | In VM 1 guest: `ifconfig en0` | IP A (e.g., `192.168.64.2`) |
| 2 | In VM 2 guest: `ifconfig en0` | IP B (e.g., `192.168.64.3`), different from A |
| 3 | `ssh qa@<IP_A> 'hostname'` | VM 1 hostname |
| 4 | `ssh qa@<IP_B> 'hostname'` | VM 2 hostname (different) |

### T13.3 — Kill one, other continues

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run vmctl kill <run-id-1>` | VM 1 stops |
| 2 | VM 1 window closes | |
| 3 | `ssh qa@<IP_B> 'echo alive'` | "alive" — VM 2 unaffected |
| 4 | `swift run vmctl kill <run-id-2>` | VM 2 stops |

### T13.4 — Disk usage with concurrent COW clones

| Step | Action | Expected |
|---|---|---|
| 1 | `df -g /` before launching | Baseline |
| 2 | `df -g /` after two clones running | APFS COW: minimal additional usage vs template size |
| 3 | `df -g /` after GC | Space reclaimed |

---

## Phase 14: Cleanup

### T14.1 — Full cleanup

| Step | Action | Expected |
|---|---|---|
| 1 | `swift run vmctl gc --older-than-hours 0 --include-non-terminal` | All runs removed |
| 2 | `ls ~/Library/Application\ Support/macos-vm-runner/runs/` | Empty |
| 3 | `~/VM.bundle/` preserved | Template untouched |
| 4 | `ps aux \| grep -E 'vmctl\|VMViewer'` | No orphan processes |

---

## Desktop-Use Execution Strategy

### Interaction Patterns

| Context | Method |
|---|---|
| Terminal commands | Type into Terminal.app, screenshot after each command |
| Guest GUI (Setup Assistant, Settings) | Click/type inside VMViewer window |
| Guest Terminal (networking checks) | Open Terminal.app inside guest via Spotlight |
| Process verification | `ps aux \| grep` in host Terminal |
| File inspection | `cat`, `ls -la` in host Terminal |
| Window verification | AppleScript to check window existence/dimensions |

### AppleScript Helpers

```applescript
-- Check if VMViewer is running
tell application "System Events"
    set isRunning to (name of processes) contains "VMViewer"
end tell
return isRunning

-- Count VMViewer windows (concurrency test)
tell application "System Events"
    tell process "VMViewer"
        return count of windows
    end tell
end tell

-- Send Ctrl+C to Terminal (SIGINT test)
tell application "System Events"
    tell process "Terminal"
        keystroke "c" using control down
    end tell
end tell

-- Open Finder to data directory (on-disk audit)
do shell script "open ~/Library/Application\\ Support/macos-vm-runner/"
```

### Screenshot Naming

```
qa-screenshots/
  T0.1-build-success.png
  T0.2-entitlement-signed.png
  T1.2-ipsw-download.png
  T1.2-install-complete.png
  T1.2-vm-bundle-listing.png
  T2.1-first-boot-apple-logo.png
  T2.2-setup-welcome.png
  T2.2-setup-account.png
  T2.2-setup-desktop.png
  T2.3-ssh-enabled.png
  T2.4-ssh-session.png
  T4.1-gui-launch-output.png
  T4.1-vmviewer-boot.png
  T4.1-vmviewer-desktop.png
  T4.2-run-dir-listing.png
  T5.1-mouse-finder.png
  T5.2-keyboard-textedit.png
  T5.5-virtfs-bidirectional.png
  T6.1-ssh-sysctl.png
  T8.1-kill-output.png
  T9.1-gc-disk-reclaim.png
  T11.2-entitlement-error.png
  T12.1-finder-data-dir.png
  T13.1-two-vms-side-by-side.png
```

---

## Test Matrix Summary

| Phase | Tests | Desktop-Use Intensity | Real VM |
|---|---|---|---|
| 0 — Build & sign | 3 | Low | No |
| 1 — Template creation | 3 | Medium | Creates it |
| 2 — First boot & setup | 6 | **High** (Setup Assistant) | **Yes** |
| 3 — Doctor | 3 | Low | No |
| 4 — GUI VM launch | 3 | Medium | **Yes** |
| 5 — GUI interaction | 5 | **High** (mouse, keyboard, VirtioFS) | **Yes** |
| 6 — SSH | 3 | Medium | **Yes** |
| 7 — Attach / reattach | 4 | Medium | **Yes** |
| 8 — Kill live VM | 4 | Medium | **Yes** |
| 9 — GC | 4 | Low | **Yes** (real artifacts) |
| 10 — Headless (gap) | 2 | Low | No (simulated) |
| 11 — Error handling | 6 | Low | Partial |
| 12 — On-disk audit | 1 | Medium | **Yes** |
| 13 — Concurrency | 4 | **High** (two VMs) | **Yes** |
| 14 — Cleanup | 1 | Low | No |
| **Total** | **52** | | **35 require real VM** |

All 52 tests are executable. Zero depend on mocks.

---

## Known Defects to Track

| ID | Description | Severity | Surfaced in |
|---|---|---|---|
| D1 | `vmctl template build` is a placeholder; template creation requires external Apple sample tool | P0 | Phase 1 |
| D2 | Headless `vmctl run` (no `--gui`) simulates guest signals, never boots real VM | P1 | Phase 10 |
| D3 | `vmctl ssh` placeholder — no SSH helper | P1 | Phase 6 |
| D4 | `vmctl vnc` placeholder — no VNC helper | P2 | — |
| D5 | No guest bootstrap agent; guest doesn't auto-signal readiness via `shared/ready.json` | P1 | Phase 5 |
| D6 | `vmctl attach` reattach reboots guest (new VZVirtualMachine from same disk) rather than reconnecting | P2 | Phase 7 |

---

## Pass/Fail Criteria

- **Pass**: `vmctl run --gui` boots a real macOS VM visible in VMViewer; mouse and
  keyboard work in guest; SSH returns correct guest info; kill terminates VM process and
  records state; GC reclaims disk; no crashes; no orphaned processes; on-disk layout
  matches README.
- **Fail**: Any unhandled exception or signal 11; VM fails to boot with valid template;
  VMViewer window empty/black with `--gui` path; GUI unresponsive; SSH unreachable when
  guest networking is up; orphaned VMViewer/VM processes after kill; disk not reclaimed
  by GC; entitlement error not caught; credentials in plaintext on disk.

## Results File

After execution, produce `docs/qa-results.md` with:

- Date, macOS version, Mac model, Xcode version
- IPSW version, template disk size
- Per-test: **pass / fail / defect**, screenshot path, notes
- Defect table with IDs, reproduction steps, screenshots
- Summary: total pass / fail / defect counts
- Disk usage report: template size, clone overhead per run, GC reclamation
