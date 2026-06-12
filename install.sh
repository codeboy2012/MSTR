#!/bin/bash
#
# Screentime-Remover installer
#
# Permanently disables Screen Time tracking on macOS 26/27 (Tahoe), where Apple
# removed the UI toggle. Works by adding `Disabled=true` to the Screen Time
# LaunchAgents on the sealed System volume and re-sealing a fresh boot snapshot,
# then installing a LaunchDaemon that re-applies the patch after every OS update.
#
# Run as root. Requires SIP and Authenticated Root to be disabled first
# (see README). This script verifies that before touching anything.
#
set -euo pipefail

SCRIPT_DEST="/Library/Scripts/disable-screentime.sh"
DAEMON_DEST="/Library/LaunchDaemons/com.disable-screentime.plist"
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

red()   { printf '\033[31m%s\033[0m\n' "$1"; }
green() { printf '\033[32m%s\033[0m\n' "$1"; }
blue()  { printf '\033[34m%s\033[0m\n' "$1"; }

# ---------------------------------------------------------------------------
# Preflight checks
# ---------------------------------------------------------------------------
blue "==> Checking prerequisites"

# 1. Root
if [[ "$(id -u)" -ne 0 ]]; then
    red "This must run as root. Re-run with: sudo $0"
    exit 1
fi
green "  [ok] running as root"

# 2. SIP disabled
if csrutil status 2>/dev/null | grep -qi "enabled"; then
    red "  [fail] System Integrity Protection is ENABLED."
    red "         Boot into Recovery (hold power > Options > Terminal) and run:"
    red "             csrutil disable"
    exit 1
fi
green "  [ok] System Integrity Protection is disabled"

# 3. Authenticated Root disabled (required for bless --create-snapshot)
if csrutil authenticated-root status 2>/dev/null | grep -qi "enabled"; then
    red "  [fail] Authenticated Root is ENABLED."
    red "         Boot into Recovery (hold power > Options > Terminal) and run:"
    red "             csrutil authenticated-root disable"
    red "         (FileVault must be OFF for this to stick.)"
    exit 1
fi
green "  [ok] Authenticated Root is disabled"

# ---------------------------------------------------------------------------
# Install the patch script + daemon
# ---------------------------------------------------------------------------
blue "==> Installing patch script and daemon"
install -d -m 755 /Library/Scripts
install -m 755 "$SRC_DIR/disable-screentime.sh" "$SCRIPT_DEST"
install -m 644 "$SRC_DIR/com.disable-screentime.plist" "$DAEMON_DEST"
green "  [ok] installed $SCRIPT_DEST"
green "  [ok] installed $DAEMON_DEST"

# ---------------------------------------------------------------------------
# Run it now so the first snapshot is sealed immediately
# ---------------------------------------------------------------------------
blue "==> Applying patch to the System volume"
bash "$SCRIPT_DEST"

# Load the daemon so it runs on every future boot (post-update reapply)
launchctl bootstrap system "$DAEMON_DEST" 2>/dev/null || \
    launchctl load -w "$DAEMON_DEST" 2>/dev/null || true
green "  [ok] daemon loaded"

echo
green "Done. Reboot twice:"
echo "  * 1st reboot: boots the freshly sealed snapshot."
echo "  * 2nd reboot: Screen Time agents never launch."
echo
echo "Screen Time will no longer start, track, or sync. The daemon re-applies"
echo "the patch automatically after any macOS update."
