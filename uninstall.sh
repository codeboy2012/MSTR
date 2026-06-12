#!/bin/bash
#
# Screentime-Remover uninstaller
#
# Stops the patch from being re-applied: boots out the LaunchDaemon and removes
# both installed files. Run as root.
#
# Note: this does NOT bring Screen Time back by itself. The currently booted
# snapshot already has the agents disabled. To fully restore Screen Time,
# reinstall/update macOS (ships a fresh sealed System volume), and if you want
# your security posture back, re-enable SIP / Authenticated Root in Recovery and
# turn FileVault on again. See the README.
#
set -euo pipefail

SCRIPT_DEST="/Library/Scripts/disable-screentime.sh"
DAEMON_DEST="/Library/LaunchDaemons/com.disable-screentime.plist"

red()   { printf '\033[31m%s\033[0m\n' "$1"; }
green() { printf '\033[32m%s\033[0m\n' "$1"; }
blue()  { printf '\033[34m%s\033[0m\n' "$1"; }

if [[ "$(id -u)" -ne 0 ]]; then
    red "This must run as root. Re-run with: sudo $0"
    exit 1
fi

blue "==> Removing Screentime-Remover"
launchctl bootout system "$DAEMON_DEST" 2>/dev/null || true
rm -f "$DAEMON_DEST" "$SCRIPT_DEST"
green "  [ok] daemon unloaded and files removed"

echo
echo "The patch will no longer be re-applied on boot. To fully restore Screen"
echo "Time, reinstall/update macOS (ships a fresh sealed System volume)."
