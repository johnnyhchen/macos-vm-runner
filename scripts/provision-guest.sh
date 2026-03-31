#!/bin/bash
# provision-guest.sh — Run this INSIDE the macOS guest (via SSH) to prepare it
# as a golden template for headless VM operation.
#
# Prerequisites:
#   1. Boot the VM with: vmctl run ~/VM.bundle --gui --allow-full-copy
#   2. Complete Setup Assistant manually (create user: admin / admin)
#   3. In System Settings → General → Sharing → enable Remote Login (SSH)
#   4. SSH in: ssh admin@<guest-ip>
#   5. Copy this script to the guest and run it: bash provision-guest.sh
#   6. Shut down the guest: sudo shutdown -h now
#   7. The disk image in the run directory is now your golden template.
#
# What this script does:
#   - Enables Screen Sharing (VNC) for programmatic access
#   - Enables auto-login
#   - Disables sleep, screen saver, screen lock
#   - Sets passwordless sudo for admin user
#   - Installs a LaunchDaemon that writes guest info to the shared directory
set -euo pipefail

ADMIN_USER="${1:-admin}"
echo "=== Provisioning macOS guest for headless VM operation ==="
echo "User: $ADMIN_USER"

# ── Enable Screen Sharing (VNC) ──────────────────────────────────────────
echo "→ Enabling Screen Sharing..."

# Method 1: kickstart (works on older macOS, configure-only on 12.1+)
sudo /System/Library/CoreServices/RemoteManagement/ARDAgent.app/Contents/Resources/kickstart \
    -activate -configure -access -on \
    -clientopts -setvnclegacy -vnclegacy yes \
    -clientopts -setvncpw -vncpw vmrunner \
    -restart -agent -privs -all 2>/dev/null || true

# Method 2: launchctl (for Screen Sharing daemon directly)
sudo launchctl load -w /System/Library/LaunchDaemons/com.apple.screensharing.plist 2>/dev/null || true

# Method 3: defaults (enable in GUI preferences)
sudo defaults write /var/db/launchd.db/com.apple.launchd/overrides.plist \
    com.apple.screensharing -dict Disabled -bool false 2>/dev/null || true

echo "  VNC password set to: vmrunner"

# ── Enable Auto-Login ─────────────────────────────────────────────────────
echo "→ Enabling auto-login for $ADMIN_USER..."
sudo defaults write /Library/Preferences/com.apple.loginwindow autoLoginUser "$ADMIN_USER"

# Generate kcpassword (XOR-obfuscated password for auto-login)
# The magic XOR key used by macOS:
python3 -c "
import struct, os
password = b'admin'
key = bytes([0x7D, 0x89, 0x52, 0x23, 0xD2, 0xBC, 0xDD, 0xEA, 0xA3, 0xB9, 0x1F])
# Pad password to multiple of 12
padded = password + b'\x00' * (12 - len(password) % 12 if len(password) % 12 else 0)
result = bytes(p ^ key[i % len(key)] for i, p in enumerate(padded))
with open('/tmp/kcpassword', 'wb') as f:
    f.write(result)
"
sudo mv /tmp/kcpassword /etc/kcpassword
sudo chmod 600 /etc/kcpassword
sudo chown root:wheel /etc/kcpassword

# ── Disable Sleep, Screen Saver, Screen Lock ──────────────────────────────
echo "→ Disabling sleep and screen saver..."
sudo pmset -a sleep 0 disksleep 0 displaysleep 0 hibernatemode 0
sudo pmset -a autorestart 1

# Disable screen saver
defaults -currentHost write com.apple.screensaver idleTime -int 0

# Disable screen lock
defaults write com.apple.screensaver askForPassword -int 0
sysadminctl -screenLock off -password admin 2>/dev/null || true

# ── Passwordless sudo ─────────────────────────────────────────────────────
echo "→ Setting passwordless sudo for $ADMIN_USER..."
echo "$ADMIN_USER ALL=(ALL) NOPASSWD: ALL" | sudo tee /etc/sudoers.d/"$ADMIN_USER" > /dev/null
sudo chmod 440 /etc/sudoers.d/"$ADMIN_USER"

# ── Install Guest Info LaunchDaemon ───────────────────────────────────────
echo "→ Installing guest-info LaunchDaemon..."

# The LaunchDaemon script
sudo tee /usr/local/bin/vmrunner-guest-info.sh > /dev/null << 'SCRIPT'
#!/bin/bash
# Writes guest info to VirtioFS shared directory for host discovery.
# Runs at boot via LaunchDaemon.

SHARED_DIR=""

# Try common VirtioFS mount points
for candidate in "/Volumes/shared" "/Volumes/vm-shared"; do
    if [ -d "$candidate" ]; then
        SHARED_DIR="$candidate"
        break
    fi
done

if [ -z "$SHARED_DIR" ]; then
    echo "vmrunner-guest-info: no shared directory found" >&2
    exit 0
fi

# Wait for network (up to 30s)
for i in $(seq 1 30); do
    IP=$(ipconfig getifaddr en0 2>/dev/null)
    if [ -n "$IP" ]; then
        break
    fi
    sleep 1
done

HOSTNAME=$(hostname)
IP="${IP:-unknown}"

cat > "$SHARED_DIR/guest-info.json" << EOF
{
  "ip": "$IP",
  "hostname": "$HOSTNAME",
  "ssh_port": 22,
  "vnc_port": 5900,
  "user": "admin",
  "updated_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF

echo "vmrunner-guest-info: wrote $SHARED_DIR/guest-info.json (ip=$IP)" >&2
SCRIPT
sudo chmod 755 /usr/local/bin/vmrunner-guest-info.sh

# LaunchDaemon plist
sudo tee /Library/LaunchDaemons/com.vmrunner.guest-info.plist > /dev/null << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.vmrunner.guest-info</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/local/bin/vmrunner-guest-info.sh</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>StandardOutPath</key>
    <string>/var/log/vmrunner-guest-info.log</string>
    <key>StandardErrorPath</key>
    <string>/var/log/vmrunner-guest-info.log</string>
</dict>
</plist>
PLIST
sudo chmod 644 /Library/LaunchDaemons/com.vmrunner.guest-info.plist
sudo chown root:wheel /Library/LaunchDaemons/com.vmrunner.guest-info.plist

# Load the daemon immediately
sudo launchctl load /Library/LaunchDaemons/com.vmrunner.guest-info.plist 2>/dev/null || true

# ── Verify ────────────────────────────────────────────────────────────────
echo ""
echo "=== Provisioning complete ==="
echo "  Screen Sharing: enabled (password: vmrunner)"
echo "  SSH: should already be enabled"
echo "  Auto-login: $ADMIN_USER"
echo "  Sleep: disabled"
echo "  Sudo: passwordless for $ADMIN_USER"
echo "  Guest info daemon: installed"
echo ""
echo "Next steps:"
echo "  1. Verify Screen Sharing: System Settings → General → Sharing"
echo "  2. Shut down: sudo shutdown -h now"
echo "  3. Copy the run's disk.img back as your golden template"
echo "     Or use this run's template path directly for future VMs"
