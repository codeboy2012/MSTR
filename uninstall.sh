#!/bin/bash
#
# MSTR uninstaller -- the installer in reverse.
#
#     sudo bash uninstall.sh [--dry-run] [--help]
#
# Re-enables the Screen Time jobs on the sealed System volume by deleting the
# `Disabled` key the installer added, reseals the boot snapshot and then removes
# the daemon and the installed files. Everything is one run.
#
# If MSTR was installed in per-account mode it reads that from the saved state
# and only re-enables that account's launchd overrides: no System-volume write,
# no snapshot and no reboot.
#
# It never reboots your Mac: system-wide re-enabling only takes effect on the
# next boot, and it says so rather than restarting for you.
#
# --dry-run needs no root and changes nothing: it prints which jobs the recorded
# original state will bring back, which ones MSTR will leave alone, and which
# files a real run would remove. Use it to check the restore before committing.
#
# Like the installer it uses this clone as it is: it never pulls main or
# restarts itself on new code. To move the clone to a verified release first,
# run `bash update.sh --uninstall` (not with sudo).

set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCH_SRC="$SRC_DIR/lib/disable-screentime.sh"

SCRIPT_DEST="/Library/Scripts/disable-screentime.sh"
DAEMON_DEST="/Library/LaunchDaemons/com.disable-screentime.plist"
DAEMON_LABEL="com.disable-screentime"
MSTR_BIN="/usr/local/bin/mstr"
PREFS="${MSTR_PREFS:-/Library/Preferences}"
STATE_FILE="$PREFS/com.disable-screentime.state"
ORIG_FILE="$PREFS/com.disable-screentime.orig"
MODE_FILE="$PREFS/com.disable-screentime.mode"
# Files left by older versions: terminal app, pause helper, saved scope files.
TUI_DEST="/Library/Scripts/mstr-tui.sh"
RESUME_LABEL="com.disable-screentime.resume"
RESUME_PLIST="/Library/LaunchDaemons/$RESUME_LABEL.plist"
SCOPE_FILE="$PREFS/com.disable-screentime.scope"
JOBS_FILE="$PREFS/com.disable-screentime.jobs"
PAUSE_FILE="$PREFS/com.disable-screentime.pause"
UID_FILE="$PREFS/com.disable-screentime.uid"
USER_AGENT_DEST="/Library/LaunchAgents/com.disable-screentime.user.plist"
USER_AGENT_LABEL="com.disable-screentime.user"
LOGIN_SCRIPT_DEST="/Library/Scripts/disable-screentime-login.sh"
IOS_DEST="/Library/Scripts/mstr-ios.sh"
PATCHES_DEST="/Library/Scripts/patches"

red()   { printf '\033[31m%s\033[0m\n' "$1"; }
green() { printf '\033[32m%s\033[0m\n' "$1"; }
blue()  { printf '\033[34m%s\033[0m\n' "$1"; }
dim()   { printf '\033[2m%s\033[0m\n' "$1"; }

usage() {
    cat <<'EOF'
usage: sudo bash uninstall.sh [options]

  --dry-run       print the restore plan and files, change nothing; no root
  --no-pull       accepted for old scripts; uninstall.sh never pulls
  -h, --help      show this help, then exit
EOF
}

# ---------------------------------------------------------------------------
# 0. Options
# ---------------------------------------------------------------------------
dry=0
for arg in "$@"; do
    case "$arg" in
        -h|--help) usage; exit 0 ;;
        --no-pull) ;;   # old scripts pass this; MSTR never pulls in uninstall.sh
        --scope=all) ;;  # accepted for old scripts; Screen Time is the only scope
        --scope=*)
            red "Invalid scope: ${arg#--scope=} (Screen Time is the only scope now)"
            exit 1 ;;
        --dry-run) dry=1 ;;
        *)
            red "Unknown option: $arg"
            usage >&2
            exit 1
            ;;
    esac
done

# Which mode was installed. Per-account mode only reverses launchd overrides for
# one uid; it never reseals anything and never touches another account.
mode=global
if [[ -r "$MODE_FILE" ]]; then
    saved_mode=$(tr -d '[:space:]' < "$MODE_FILE" 2>/dev/null || true)
    case "$saved_mode" in user|global) mode=$saved_mode ;; esac
fi
target_uid=""
if [[ "$mode" == user ]]; then
    target_uid=""
    [[ -r "$UID_FILE" ]] && target_uid=$(tr -dc '0-9' < "$UID_FILE" 2>/dev/null || true)
    if [[ -z "$target_uid" ]]; then
        red "  [fail] per-account mode is recorded but no account uid is"
        exit 1
    fi
fi
mode_label() {
    if [[ "$mode" == user ]]; then echo "per-account (uid $target_uid)"; else echo "system-wide"; fi
}

COMMIT="$(git -c safe.directory="$SRC_DIR" -C "$SRC_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"

# ---------------------------------------------------------------------------
# 1. Root
# ---------------------------------------------------------------------------
# A dry run reads the records and the patch catalogue; it needs no root and
# must not be stopped by the check.
if [[ "$dry" -eq 0 && "$(id -u)" -ne 0 ]]; then
    red "Run as root: sudo bash $0"
    exit 1
fi

dim "MSTR uninstaller (commit $COMMIT)"

# ---------------------------------------------------------------------------
# 2. What to bring back
# ---------------------------------------------------------------------------
dim "  [..] Screen Time services (12)"
dim "  [..] mode: $(mode_label)"

if [[ ! -f "$PATCH_SRC" ]]; then
    red "  [fail] $PATCH_SRC is missing -- run this from a full clone of the repo"
    exit 1
fi

# ---------------------------------------------------------------------------
# 2b. --dry-run: the decisions, without the changes
# ---------------------------------------------------------------------------
if [[ "$dry" -eq 1 ]]; then
    blue "==> Dry run -- nothing will be changed"
    plan_args=(--restore-plan)
    if [[ "$mode" == user ]]; then plan_args+=(--user="$target_uid"); fi
    if ! plan=$(bash "$PATCH_SRC" "${plan_args[@]}"); then
        red "  [fail] could not read the restore plan from $PATCH_SRC"
        exit 1
    fi
    while IFS=$'\t' read -r label action; do
        [[ -n "$label" ]] || continue
        case "$action" in
            keep)   printf '  keep       %-34s was already disabled before MSTR\n' "$label" ;;
            enable) printf '  re-enable  %-34s\n' "$label" ;;
        esac
    done <<<"$plan"
    echo
    dim "  would remove:"
    found=0
    for f in "$DAEMON_DEST" "$SCRIPT_DEST" "$MSTR_BIN" \
             "$USER_AGENT_DEST" "$LOGIN_SCRIPT_DEST" "$IOS_DEST" \
             "$STATE_FILE" "$ORIG_FILE" "$MODE_FILE" "$UID_FILE" \
             "$TUI_DEST" "$RESUME_PLIST" "$SCOPE_FILE" "$JOBS_FILE" "$PAUSE_FILE"; do
        if [[ -e "$f" ]]; then
            printf '    %s\n' "$f"
            found=$((found + 1))
        fi
    done
    if [[ -d "$PATCHES_DEST" ]]; then
        printf '    %s (whole directory)\n' "$PATCHES_DEST"
        found=$((found + 1))
    fi
    [[ "$found" -eq 0 ]] && dim "    (nothing is installed on this Mac)"
    echo
    if [[ "$mode" == user ]]; then
        dim "  Per-account mode: a real run only re-enables this account's services."
        dim "  No System volume write, no snapshot, no reboot; other accounts were"
        dim "  never affected."
    else
        # --enable --check: exit 0 = nothing is off in this snapshot any more.
        if ! bash "$PATCH_SRC" --global --enable --check >/dev/null 2>&1; then
            dim "  Those jobs are still off in this running snapshot, so a real run"
            dim "  re-enables them on the System volume, reseals a snapshot and asks"
            dim "  for one reboot."
        elif grep -q '^pending=1' "$STATE_FILE" 2>/dev/null; then
            dim "  This running snapshot is clean, but an earlier change is still waiting"
            dim "  for its reboot. A real run checks the System volume first and may ask"
            dim "  for one more."
        else
            dim "  They are already on in this running snapshot and nothing is pending,"
            dim "  so a real run needs no reboot."
        fi
    fi
    echo
    dim "Nothing was changed. Drop --dry-run to do it."
    exit 0
fi

# ---------------------------------------------------------------------------
# 3. Re-enable those jobs (this is what needs the reboot)
# ---------------------------------------------------------------------------
blue "==> Re-enabling Screen Time services ($(mode_label))"
if [[ "$mode" == user ]]; then
    if ! bash "$PATCH_SRC" --user="$target_uid" --enable; then
        red "  [fail] could not re-enable this account's services -- nothing was removed"
        exit 1
    fi
    launchctl bootout "gui/$target_uid/$USER_AGENT_LABEL" >/dev/null 2>&1 || true
    reboot=0
else
    # --enable --check exits 0 when nothing is switched off any more, 1 when at
    # least one job still is. Test it the same way the patch library documents, so
    # the note and the reboot warning match what the run actually does.
    if ! bash "$PATCH_SRC" --global --enable --check >/dev/null 2>&1; then
        blue "  [..] jobs are still off in this snapshot; resealing one with them enabled"
    fi

    if ! bash "$PATCH_SRC" --global --enable; then
        red "  [fail] could not re-enable the jobs -- nothing was removed, so the daemon is still in place"
        exit 1
    fi

    # The library writes pending=1 when it sealed a new boot snapshot, and 0 when
    # the running snapshot already matched. That file is the actual answer to "does
    # this need a reboot?", so read it before it gets removed below.
    reboot=0
    grep -q '^pending=1' "$STATE_FILE" 2>/dev/null && reboot=1
fi

# ---------------------------------------------------------------------------
# 4. Remove the daemon and the installed files
# ---------------------------------------------------------------------------
blue "==> Removing daemon and installed files"
launchctl bootout "system/$DAEMON_LABEL" >/dev/null 2>&1 || true
launchctl bootout "system/$RESUME_LABEL" >/dev/null 2>&1 || true
launchctl bootout "gui/$target_uid/$USER_AGENT_LABEL" >/dev/null 2>&1 || true
dscl . -list /Users UniqueID 2>/dev/null \
    | awk '$2 >= 501 && $2 < 65534 { print $2 }' \
    | while read -r other_uid; do
        launchctl bootout "gui/$other_uid/$USER_AGENT_LABEL" >/dev/null 2>&1 || true
    done
rm -f "$DAEMON_DEST" "$SCRIPT_DEST" "$MSTR_BIN"
rm -f "$USER_AGENT_DEST" "$LOGIN_SCRIPT_DEST" "$IOS_DEST"
rm -f "$STATE_FILE" "$ORIG_FILE"
rm -f "$MODE_FILE" "$UID_FILE"
rm -f "$TUI_DEST" "$RESUME_PLIST" "$SCOPE_FILE" "$JOBS_FILE" "$PAUSE_FILE"
rm -rf "$PATCHES_DEST"
green "  [ok] installed files, mstr command and state removed"

# ---------------------------------------------------------------------------
# 5. Report
# ---------------------------------------------------------------------------
echo
if [[ "$mode" == user ]]; then
    green "Done. This account's Screen Time services are back on; no reboot needed."
    echo
    dim "Other accounts were never affected by per-account mode."
elif [[ "$reboot" -eq 1 ]]; then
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
if [[ "$mode" == user ]]; then
    dim "To restore your security posture: in Recovery run csrutil enable, then on"
    dim "Apple Silicon open Startup Security Utility and set Full Security back on"
    dim "(FileVault was not changed by per-account mode)."
else
    dim "To restore your security posture, in Recovery:"
    dim "  csrutil enable"
    dim "  csrutil authenticated-root enable"
    dim "then on Apple Silicon open Startup Security Utility and set Full Security"
    dim "back on, and turn FileVault back on afterwards."
fi
echo
dim "A profile MSTR wrote for an iPhone or iPad is untouched by this: remove it"
dim "on the device (Settings > General > VPN & Device Management)."
