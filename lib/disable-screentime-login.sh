#!/bin/bash
#
# disable-screentime-login.sh
#
# Runs from /Library/LaunchAgents in every account's GUI session. It does
# nothing unless this account is the one per-account mode was installed for.
#
# Per-account mode writes only launchd overrides (gui/<uid>), never the sealed
# System volume, so this runs as the user: no root, no reboot, no snapshot.
# Other accounts exit at the uid check and are left alone.
#
# Installed by install.sh; removed by uninstall.sh.

set -uo pipefail

PREFS="${MSTR_PREFS:-/Library/Preferences}"
MODE_FILE="$PREFS/com.disable-screentime.mode"
UID_FILE="$PREFS/com.disable-screentime.uid"
LIB=/Library/Scripts/disable-screentime.sh

[[ -r "$MODE_FILE" ]] || exit 0
[[ "$(tr -d '[:space:]' < "$MODE_FILE" 2>/dev/null)" == user ]] || exit 0

saved="$(tr -dc '0-9' < "$UID_FILE" 2>/dev/null || true)"
[[ -n "$saved" && "$saved" == "$(id -u)" ]] || exit 0

[[ -f "$LIB" ]] || exit 0
exec /bin/bash "$LIB" --user="$saved"
