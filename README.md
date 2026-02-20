# macos-vm-runner

Local ephemeral macOS VM runner (Apple silicon) for GUI + SSH-oriented test environments, built on `Virtualization.framework`.

- Design doc: `docs/design.md`

## Current Status

Implemented today:

- `vmctl doctor`
- `vmctl run <template> [--gui] [--allow-full-copy]`
- `vmctl attach <run-id>`
- `vmctl kill <run-id> [--force]`
- `vmctl gc [--older-than-hours N] [--include-non-terminal]`

Placeholders (not implemented yet):

- `vmctl template`
- `vmctl ssh`
- `vmctl vnc`
- `vmctl migrate`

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

The easiest way to generate this is Apple’s sample installer from:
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
cd /Users/johnny.chen/macos-vm-runner
swift run vmctl run ~/VM.bundle --gui --allow-full-copy
```

Example output:

```text
run_id: run-...
run_dir: /Users/<you>/Library/Application Support/macos-vm-runner/runs/run-...
clone_mode: apfs_cow
viewer_status: launched pid=...
```

This launches `VMViewer` and opens a macOS VM window.

## Common Operations

```bash
# Check environment and paths
swift run vmctl doctor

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

- `run.json` (run metadata)
- `run-state.json` (lifecycle transitions)
- `disk.img`, `hardware-model.bin`, `machine-id.bin`, `aux.img`
- `shared/`, `logs/`

## Troubleshooting

If you see:

```text
Invalid virtual machine configuration. The process doesn’t have the “com.apple.security.virtualization” entitlement.
```

sign `vmctl` and `VMViewer` binaries with virtualization entitlement:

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
```
