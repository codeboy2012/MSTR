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

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MSTR_PATHS="$HERE/mstr-paths.sh"
[[ -r "$MSTR_PATHS" ]] || exit 0
# shellcheck source=mstr-paths.sh
. "$MSTR_PATHS"
# MSTR_LIB moves the patch library, so tests/ can run this helper without /Library.
LIB="${MSTR_LIB:-$SCRIPT_DEST}"

[[ -r "$MODE_FILE" ]] || exit 0
[[ "$(tr -d '[:space:]' < "$MODE_FILE" 2>/dev/null)" == user ]] || exit 0

saved="$(tr -dc '0-9' < "$UID_FILE" 2>/dev/null || true)"
[[ -n "$saved" && "$saved" == "$(id -u)" ]] || exit 0

[[ -f "$LIB" ]] || exit 0

out=$(/bin/bash "$LIB" --user="$saved" 2>&1)
rc=$?
# launchd discards this agent's output, so send each line to the unified log.
# Read it with: log show --predicate 'eventMessage CONTAINS "disable-screentime"'
if [[ -n "$out" ]]; then
    while IFS= read -r line; do
        logger -t disable-screentime-login -- "disable-screentime-login: $line" 2>/dev/null || true
    done <<<"$out"
fi
exit "$rc"
