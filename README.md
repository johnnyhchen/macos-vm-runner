# macos-vm-runner

Local ephemeral macOS VM runner (Apple silicon) for GUI + SSH-oriented test environments, built on `Virtualization.framework`.

- Design doc: `docs/design.md`
- Headless VM plan: `docs/headless-vm-plan.md`

## Current Status

Implemented:

- `vmctl doctor`
- `vmctl run <template> [--gui] [--headless] [--allow-full-copy]`
- `vmctl attach <run-id>`
- `vmctl info <run-id>` — show state, PIDs, guest IP, VNC/SSH URLs
- `vmctl vnc screenshot <run-id>` — capture guest screen via VNC
- `vmctl vnc type <run-id> <text>` — send keystrokes via VNC
- `vmctl vnc click <run-id> <x> <y>` — send mouse click via VNC
- `vmctl suspend <run-id>` — suspend a running VM
- `vmctl resume <run-id>` — resume a suspended VM
- `vmctl kill <run-id> [--force]`
- `vmctl gc [--older-than-hours N] [--include-non-terminal]`

Placeholders (not implemented yet):

- `vmctl template`
- `vmctl ssh`
- `vmctl migrate`

Remaining headless/VNC work (see `docs/headless-vm-plan.md` for details):

- Golden template creation (one-time manual Setup Assistant completion)
- VNC screenshot validation (requires golden template with Screen Sharing)
- True VM state save/restore (investigate macOS 26 compatibility)
- Concurrent headless VM queue (Apple Silicon limits to 2 macOS VMs)

## Requirements

- Apple silicon Mac
- macOS 13+
- Xcode command line tools
- APFS disk (preferred for COW clones)

## Build

```bash
cd /Users/johnny.chen/macos-vm-runner
swift build
```

## Prepare A Template (`VM.bundle`)

`vmctl run` expects a template directory containing:

- `Disk.img` or `disk.img`
- `HardwareModel` or `hardware-model.bin`
- `MachineIdentifier` or `machine-id.bin`
- `AuxiliaryStorage` or `aux.img`

The easiest way to generate this is Apple's sample installer from:
<https://developer.apple.com/documentation/virtualization/running-macos-in-a-virtual-machine-on-apple-silicon>

Example flow:

```bash
# 1) Unzip Apple's sample
unzip -o ~/Downloads/RunningMacOSInAVirtualMachineOnAppleSilicon.zip -d ~/Downloads/applevm-sample

# 2) Build InstallationTool-Swift
xcodebuild \
  -project ~/Downloads/applevm-sample/macOSVirtualMachineSampleApp.xcodeproj \
  -scheme InstallationTool-Swift \
  -configuration Release \
  -derivedDataPath ~/Downloads/applevm-build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build

# 3) Add virtualization entitlement
codesign --force --sign - \
  --entitlements ~/Downloads/applevm-sample/InstallationTool.entitlements \
  ~/Downloads/applevm-build/Build/Products/Release/InstallationTool-Swift

# 4) Install latest restore image and create ~/VM.bundle
~/Downloads/applevm-build/Build/Products/Release/InstallationTool-Swift
```

## Quick Start (GUI VM)

```bash
swift run vmctl run ~/VM.bundle --gui --allow-full-copy
```

## Quick Start (Headless VM — No Window, No Focus Steal)

```bash
# Launch VM in background (no window, no Dock icon)
swift run vmctl run ~/VM.bundle --headless --allow-full-copy

# Check status and get guest IP
swift run vmctl info <run-id>

# Take a VNC screenshot (requires Screen Sharing enabled in guest)
swift run vmctl vnc screenshot <run-id> --output screenshot.png

# Send keystrokes via VNC
swift run vmctl vnc type <run-id> "hello world"

# Click at coordinates via VNC
swift run vmctl vnc click <run-id> 500 300

# Suspend (saves state if supported, otherwise clean shutdown)
swift run vmctl suspend <run-id>

# Resume from saved state
swift run vmctl resume <run-id>
```

## Golden Template Setup

For headless operation with VNC/SSH, you need a pre-configured template:

1. **First boot** — complete Setup Assistant manually:
   ```bash
   swift run vmctl run ~/VM.bundle --gui --allow-full-copy
   ```
   Create user `admin` with password `admin`.

2. **Enable SSH** — in the VM: System Settings → General → Sharing → Remote Login

3. **Provision** — SSH into the VM and run:
   ```bash
   ssh admin@<guest-ip>   # password: admin
   bash /Volumes/shared/provision-guest.sh
   sudo shutdown -h now
   ```
   (Copy `scripts/provision-guest.sh` to the shared directory first)

4. **Save as template** — copy the run's disk image back to your template:
   ```bash
   cp <run-dir>/disk.img ~/VM.bundle/Disk.img
   ```

The provisioning script enables Screen Sharing (VNC), auto-login, disables sleep,
and installs a LaunchDaemon that writes the guest IP to the shared directory.

## Common Operations

```bash
# Check environment and paths
swift run vmctl doctor

# Show run info (state, IPs, PIDs)
swift run vmctl info <run-id>

# Re-attach GUI to an active run
swift run vmctl attach <run-id>

# Stop a run
swift run vmctl kill <run-id>

# Garbage collect stale runs (default: older than 24h)
swift run vmctl gc
swift run vmctl gc --older-than-hours 4
```

## Data Paths

By default:

- Base data dir: `~/Library/Application Support/macos-vm-runner`
- Config file: `~/Library/Preferences/macos-vm-runner/config.json`
- Templates dir: `~/Library/Application Support/macos-vm-runner/templates`
- Runs dir: `~/Library/Application Support/macos-vm-runner/runs`

Each run has:

- `run.json` (run metadata including MAC address)
- `run-state.json` (lifecycle transitions)
- `disk.img`, `hardware-model.bin`, `machine-id.bin`, `aux.img`
- `shared/` (host↔guest directory via VirtioFS), `logs/`
- `headless.pid` or `viewer.pid` (process tracking)

## Troubleshooting

If you see:

```text
Invalid virtual machine configuration. The process doesn't have the "com.apple.security.virtualization" entitlement.
```

sign all binaries with the virtualization entitlement:

```bash
cd /Users/johnny.chen/macos-vm-runner
cat > .build/virtualization.entitlements <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.virtualization</key>
  <true/>
</dict>
</plist>
EOF

codesign --force --sign - --entitlements .build/virtualization.entitlements .build/arm64-apple-macosx/debug/vmctl
codesign --force --sign - --entitlements .build/virtualization.entitlements .build/arm64-apple-macosx/debug/VMViewer
codesign --force --sign - --entitlements .build/virtualization.entitlements .build/arm64-apple-macosx/debug/VMHeadlessRunner
```
