#!/bin/bash
#
# MSTR uninstaller -- the installer in reverse.
#
#     sudo bash uninstall.sh [--scope=all|screentime|family|signout|everything|custom] [--no-pull]
#
# Asks what to bring back (Screen Time + Family Controls, Family Controls only,
# or Screen Time only), re-enables those jobs on the sealed System volume by
# deleting the `Disabled` key the installer added, reseals the boot snapshot and
# then removes the daemon and the installed files. Everything is one run.
#
# It never reboots your Mac: re-enabling only takes effect on the next boot, and
# it says so rather than restarting for you.
#
# Jobs outside the scope you pick stay disabled. Turning them back on later means
# running this again with a wider --scope.
#
# Like the installer it pulls the newest commit first and restarts itself on that
# code, so an uninstall never runs against a stale clone. The pull is best
# effort: --no-pull skips it, and a failure just carries on with what it has.

set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCH_SRC="$SRC_DIR/lib/disable-screentime.sh"

SCRIPT_DEST="/Library/Scripts/disable-screentime.sh"
DAEMON_DEST="/Library/LaunchDaemons/com.disable-screentime.plist"
DAEMON_LABEL="com.disable-screentime"
TUI_DEST="/Library/Scripts/mstr-tui.sh"
MSTR_BIN="/usr/local/bin/mstr"
RESUME_LABEL="com.disable-screentime.resume"
RESUME_PLIST="/Library/LaunchDaemons/$RESUME_LABEL.plist"
PREFS="${MSTR_PREFS:-/Library/Preferences}"
SCOPE_FILE="$PREFS/com.disable-screentime.scope"
JOBS_FILE="$PREFS/com.disable-screentime.jobs"
STATE_FILE="$PREFS/com.disable-screentime.state"
ORIG_FILE="$PREFS/com.disable-screentime.orig"
PAUSE_FILE="$PREFS/com.disable-screentime.pause"
PATCHES_DEST="/Library/Scripts/patches"

red()   { printf '\033[31m%s\033[0m\n' "$1"; }
green() { printf '\033[32m%s\033[0m\n' "$1"; }
blue()  { printf '\033[34m%s\033[0m\n' "$1"; }
dim()   { printf '\033[2m%s\033[0m\n' "$1"; }

# ---------------------------------------------------------------------------
# 0. Options
# ---------------------------------------------------------------------------
scope=""
pull=1
for arg in "$@"; do
    case "$arg" in
        --scope=*) scope=${arg#--scope=} ;;
        --no-pull) pull=0 ;;
        *)
            red "Unknown option: $arg"
            echo "usage: sudo bash $0 [--scope=all|screentime|family|signout|everything|custom] [--no-pull]"
            exit 1
            ;;
    esac
done
case "$scope" in
    ""|all|screentime|family|signout|everything|custom) ;;
    *) red "Invalid scope: $scope (use all, screentime, family, signout, everything or custom)"; exit 1 ;;
esac

scope_label() {
    case "$scope" in
        all)        echo "Screen Time + Family Controls" ;;
        screentime) echo "Screen Time only" ;;
        family)     echo "Family Controls only" ;;
        signout)    echo "Sign Out only" ;;
        everything) echo "Everything" ;;
        custom)     echo "Manual ($(sed '/^$/d' "$JOBS_FILE" 2>/dev/null | wc -l | tr -d ' ') services)" ;;
    esac
}

# --scope wins; otherwise start from the saved choice (or everything) and, with
# a terminal attached, ask -- the current choice is preselected, so pressing
# Enter leaves it alone.
resolve_scope() {
    local answer saved def m1 m2 m3 m4 m5
    if [[ -n "$scope" ]]; then return; fi
    saved=""
    if [[ -r "$SCOPE_FILE" ]]; then
        saved=$(tr -d '[:space:]' < "$SCOPE_FILE" 2>/dev/null || true)
    fi
    case "$saved" in
        all|screentime|family|signout|everything|custom) scope=$saved ;;
        *) scope=all ;;
    esac
    if [[ "$1" -ne 1 || ! -t 0 ]]; then return; fi
    case "$scope" in
        all)        def=1 ;;
        family)     def=2 ;;
        screentime) def=3 ;;
        signout)    def=4 ;;
        everything) def=5 ;;
        custom)     def=6 ;;
    esac
    m1=""; m2=""; m3=""; m4=""; m5=""; m6=""
    case "$def" in
        1) m1="   (current)" ;;
        2) m2="   (current)" ;;
        3) m3="   (current)" ;;
        4) m4="   (current)" ;;
        5) m5="   (current)" ;;
        6) m6="   (current)" ;;
    esac
    echo
    echo "What should MSTR re-enable?"
    echo "  1) Screen Time + Family Controls$m1"
    echo "  2) Family Controls only$m2"
    echo "  3) Screen Time only$m3"
    echo "  4) Sign Out only$m4"
    echo "  5) Everything$m5"
    echo "  6) The manual selection saved on this Mac$m6"
    printf 'Choose 1-6 [%s]: ' "$def"
    read -r answer || answer=""
    case "${answer:-$def}" in
        1) scope=all ;;
        2) scope=family ;;
        3) scope=screentime ;;
        4) scope=signout ;;
        5) scope=everything ;;
        6) scope=custom ;;
        *) red "Unrecognised choice, keeping $(scope_label)." ;;
    esac
    echo
}

COMMIT="$(git -c safe.directory="$SRC_DIR" -C "$SRC_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"

# ---------------------------------------------------------------------------
# 0b. Self-update: pull the newest commit, then restart on it.
# Best effort only -- a failure here never stops an uninstall.
# ---------------------------------------------------------------------------
pull_once() {
    ( export GIT_TERMINAL_PROMPT=0
      git -c safe.directory="$SRC_DIR" -C "$SRC_DIR" pull --ff-only --quiet </dev/null )
}

if [[ "$pull" -eq 1 && -d "$SRC_DIR/.git" ]]; then
    owner="$(stat -f '%Su' "$SRC_DIR" 2>/dev/null || echo root)"
    group="$(stat -f '%Sg' "$SRC_DIR" 2>/dev/null || echo wheel)"
    pulled=0
    dim "  [..] checking for updates"
    if pull_once >/dev/null 2>&1; then
        pulled=1
    elif [[ "$owner" != "root" ]] && command -v sudo >/dev/null 2>&1; then
        # root cannot read the user's login keychain; the clone's owner can.
        if ( export GIT_TERMINAL_PROMPT=0
             sudo -n -u "$owner" -H git -c safe.directory="$SRC_DIR" -C "$SRC_DIR" \
                 pull --ff-only --quiet </dev/null ) >/dev/null 2>&1; then
            pulled=1
        fi
    fi
    if [[ "$pulled" -eq 1 ]]; then
        if [[ "$owner" != "root" ]]; then
            chown -R "$owner:$group" "$SRC_DIR" 2>/dev/null || true
        fi
        after="$(git -c safe.directory="$SRC_DIR" -C "$SRC_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
        if [[ "$after" != "$COMMIT" ]]; then
            green "  [ok] updated $COMMIT -> $after, restarting on the new version"
            exec /bin/bash "$0" "$@"
        fi
        dim "  [ok] already up to date (commit $COMMIT)"
    else
        dim "  [..] update check failed; continuing with commit $COMMIT"
    fi
fi

# ---------------------------------------------------------------------------
# 1. Root
# ---------------------------------------------------------------------------
if [[ "$(id -u)" -ne 0 ]]; then
    red "Run as root: sudo bash $0"
    exit 1
fi

dim "MSTR uninstaller (commit $COMMIT)"

# ---------------------------------------------------------------------------
# 2. Ask what to bring back
# ---------------------------------------------------------------------------
resolve_scope 1
dim "  [..] scope: $(scope_label)"
if [[ "$scope" == custom && ! -r "$JOBS_FILE" ]]; then
    red "  [fail] no manual selection is saved on this Mac ($JOBS_FILE is missing)"
    exit 1
fi

if [[ ! -f "$PATCH_SRC" ]]; then
    red "  [fail] $PATCH_SRC is missing -- run this from a full clone of the repo"
    exit 1
fi

# ---------------------------------------------------------------------------
# 3. Re-enable those jobs (this is what needs the reboot)
# ---------------------------------------------------------------------------
blue "==> Re-enabling $(scope_label)"
re_enabled=1
bash "$PATCH_SRC" --enable --check --scope="$scope" >/dev/null 2>&1 || re_enabled=0
if [[ "$re_enabled" -eq 1 ]]; then
    blue "  [..] jobs are still disabled; resealing a snapshot with them enabled"
fi

if ! bash "$PATCH_SRC" --enable --scope="$scope"; then
    red "  [fail] could not re-enable the jobs -- nothing was removed, so the daemon is still in place"
    exit 1
fi

# ---------------------------------------------------------------------------
# 4. Remove the daemon and the installed files
# ---------------------------------------------------------------------------
blue "==> Removing daemon and installed files"
launchctl bootout "system/$DAEMON_LABEL" >/dev/null 2>&1 || true
launchctl bootout "system/$RESUME_LABEL" >/dev/null 2>&1 || true
rm -f "$DAEMON_DEST" "$RESUME_PLIST" "$SCRIPT_DEST" "$TUI_DEST" "$MSTR_BIN"
rm -f "$SCOPE_FILE" "$JOBS_FILE" "$STATE_FILE" "$ORIG_FILE" "$PAUSE_FILE"
rm -rf "$PATCHES_DEST"
green "  [ok] $DAEMON_LABEL unloaded; installed files, mstr command and state removed"

# ---------------------------------------------------------------------------
# 5. Report
# ---------------------------------------------------------------------------
echo
if [[ "$re_enabled" -eq 1 ]]; then
    echo "  >>>>>>>>>>>>>>>>>>>>>  REBOOT REQUIRED  <<<<<<<<<<<<<<<<<<<<<"
    echo "  The re-enabled jobs start on the next boot. Until you restart, the"
    echo "  old snapshot is still running and they stay off. MSTR will not"
    echo "  reboot your Mac for you."
    echo
else
    green "Done. Those jobs were already enabled; nothing needs rebooting."
    echo
fi
echo "The patch will no longer be re-applied after macOS updates."
echo
dim "Still disabled after that? Run this again with a wider scope, e.g."
dim "  sudo bash $0 --scope=all"
echo
dim "To restore your security posture, in Recovery:"
dim "  csrutil enable"
dim "  csrutil authenticated-root enable"
dim "and turn FileVault back on afterwards."
