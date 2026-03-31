# Golden Template Setup & Headless VM Quickstart

One-time setup to create a pre-configured macOS VM template, then use it for
headless (no-window) VM sessions with VNC and SSH access.

## Prerequisites

- Build and sign completed (see Step 1)
- `~/VM.bundle` exists with a fresh macOS install from Apple's sample installer

---

## Step 1: Build and sign

```bash
cd ~/macos-vm-runner
swift build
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

## Step 2: Boot GUI to complete Setup Assistant (one-time)

```bash
.build/arm64-apple-macosx/debug/vmctl run ~/VM.bundle --gui --allow-full-copy
```

A VM window will open. In the VM:

1. Complete Setup Assistant — select country, skip Apple ID, accept terms
2. **Create account**: username `admin`, password `admin`
3. Skip everything optional (Siri, Screen Time, analytics, etc.)
4. You'll land on the macOS desktop

## Step 3: Enable SSH in the guest

Still in the VM window:

1. Open **System Settings**
2. Go to **General → Sharing**
3. Toggle **Remote Login** ON

## Step 4: Get the guest IP

In a **host terminal** (not the VM):

```bash
.build/arm64-apple-macosx/debug/vmctl info <run-id>
```

Use the `run_id` printed when you launched in Step 2. Look for `guest_ip`.

## Step 5: Provision the guest

From the **host terminal**:

```bash
# Copy the provision script to the shared directory
cp scripts/provision-guest.sh "<run-dir>/shared/"

# SSH into the guest
ssh admin@<guest-ip>
# password: admin
```

Once inside the guest:

```bash
bash /Volumes/shared/provision-guest.sh
```

Then **also manually verify Screen Sharing is on** — go to System Settings →
General → Sharing → Screen Sharing should be ON. If `kickstart` didn't enable
it on this macOS version, toggle it on manually.

Then shut down the guest:

```bash
sudo shutdown -h now
```

## Step 6: Save as golden template

Back on the host, overwrite your template with the configured disk:

```bash
cp "<run-dir>/disk.img" ~/VM.bundle/Disk.img
cp "<run-dir>/aux.img" ~/VM.bundle/AuxiliaryStorage
```

---

## Using the Golden Template

Everything below is repeatable. No Setup Assistant, no manual config.

### Launch headless VM

```bash
# Clean up old runs first
.build/arm64-apple-macosx/debug/vmctl gc --older-than-hours 0 --include-non-terminal

# Launch (no window will appear)
.build/arm64-apple-macosx/debug/vmctl run ~/VM.bundle --headless --allow-full-copy

# Wait ~30s for boot, then check
.build/arm64-apple-macosx/debug/vmctl info <run-id>
```

You should see `guest_ip` and `state: running_job` with no windows visible.

### VNC interaction (programmatic, no host input devices touched)

```bash
# Screenshot
.build/arm64-apple-macosx/debug/vmctl vnc screenshot <run-id> --output /tmp/vm-screenshot.png
open /tmp/vm-screenshot.png

# Type text
.build/arm64-apple-macosx/debug/vmctl vnc type <run-id> "Hello from agent"

# Click at coordinates
.build/arm64-apple-macosx/debug/vmctl vnc click <run-id> 500 400
```

### SSH access

```bash
ssh admin@<guest-ip>
# password: admin
```

### Stop the VM

```bash
.build/arm64-apple-macosx/debug/vmctl kill <run-id>
```

### Suspend and resume

```bash
# Suspend (saves state if supported, otherwise clean shutdown)
.build/arm64-apple-macosx/debug/vmctl suspend <run-id>

# Resume from saved state
.build/arm64-apple-macosx/debug/vmctl resume <run-id>
```
