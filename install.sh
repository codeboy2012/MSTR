#!/bin/bash
#
# MSTR installer -- one command, idempotent.
#
#     sudo bash install.sh [--debug]
#
# Does everything it can in one run: checks the two macOS prerequisites,
# installs or refreshes the patch script and the boot daemon, applies the patch
# if the running snapshot doesn't have it yet, and loads the daemon.
#
# What it deliberately does NOT do: turn SIP or Authenticated Root off, or
# reboot. csrutil only accepts those switches from Recovery OS, so the installer
# detects what is still on, prints the exact steps, and exits. It never reboots
# your Mac -- it tells you when a reboot is needed instead.
#
# --debug prints everything that decides each step: the raw csrutil, fdesetup,
# sw_vers and diskutil output, every agent plist value, hashes of the files it
# installed, launchd state, plus a shell trace (set -x) of this script and of the
# patch script it calls. Traces go to stderr; nothing is hidden or skipped.
#
# Exit codes: 0 = done (patched now or already patched), 1 = something failed.

set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

SCRIPT_DEST="/Library/Scripts/disable-screentime.sh"
DAEMON_DEST="/Library/LaunchDaemons/com.disable-screentime.plist"
DAEMON_LABEL="com.disable-screentime"

red()   { printf '\033[31m%s\033[0m\n' "$1"; }
green() { printf '\033[32m%s\033[0m\n' "$1"; }
blue()  { printf '\033[34m%s\033[0m\n' "$1"; }
dim()   { printf '\033[2m%s\033[0m\n' "$1"; }

# ---------------------------------------------------------------------------
# 0. Options
# ---------------------------------------------------------------------------
debug=0
for arg in "$@"; do
    case "$arg" in
        --debug) debug=1 ;;
        *)
            red "Unknown option: $arg"
            echo "usage: sudo bash $0 [--debug]"
            exit 1
            ;;
    esac
done

debug() { # magenta, stderr, always exits 0 so set -e never sees it
    [[ "$debug" -eq 1 ]] && printf '\033[35m[debug]\033[0m %s\n' "$*" >&2
    return 0
}

if [[ "$debug" -eq 1 ]]; then
    PS4='+ ${BASH_SOURCE##*/}:${LINENO}: '
    set -x
fi
debug "args=[$*] shell=$BASH_VERSION uid=$(id -u) src=$SRC_DIR"

# ---------------------------------------------------------------------------
# 1. Root
# ---------------------------------------------------------------------------
if [[ "$(id -u)" -ne 0 ]]; then
    red "Run as root: sudo bash $0"
    exit 1
fi

# ---------------------------------------------------------------------------
# 2. Prerequisites
# ---------------------------------------------------------------------------
blue "==> Checking prerequisites"

# The sealed System volume starts at Big Sur. Anything older is a different
# mechanism entirely, so refuse rather than fail halfway through.
os_version=$(sw_vers -productVersion)
os_major=${os_version%%.*}
debug "os=$(sw_vers -productName) $os_version build=$(sw_vers -buildVersion) arch=$(uname -m)"
if [[ "$os_major" -lt 11 ]]; then
    red "  [fail] macOS $os_version is too old: this patch reseals the sealed System"
    red "         volume, which starts at Big Sur (11). macOS 15, 26 and 27 are supported."
    exit 1
fi

sip_status="$(csrutil status 2>/dev/null || true)"
sip_ok=0
if grep -qi '^System Integrity Protection status:[[:space:]]*disabled' <<<"$sip_status"; then
    sip_ok=1
fi
# A custom configuration keeps SIP "on" as a whole while individual features
# are off; only the filesystem protection decides whether root may write to the
# System volume, so accept that too. Never grep for "enabled" anywhere: other
# features (DTrace, BaseSystem) stay enabled and are irrelevant here.
if grep -qi 'Filesystem Protections:[[:space:]]*disabled' <<<"$sip_status"; then
    sip_ok=1
fi
debug "csrutil status -> $(tr '\n' ';' <<<"$sip_status") | sip_ok=$sip_ok"

arv_status="$(csrutil authenticated-root status 2>/dev/null || true)"
arv_ok=0
if grep -qi 'Authenticated Root status:[[:space:]]*disabled' <<<"$arv_status"; then
    arv_ok=1
elif [[ -z "$arv_status" ]]; then
    arv_ok=1   # command not present on older macOS: nothing to disable
fi
debug "csrutil authenticated-root status -> $(tr '\n' ';' <<<"$arv_status") | arv_ok=$arv_ok"
debug "fdesetup status -> $(fdesetup status 2>&1 | tr '\n' ';')"
debug "boot volume: $(mount | awk '$3 == "/"')"

if [[ "$sip_ok" -eq 0 || "$arv_ok" -eq 0 ]]; then
    [[ "$sip_ok" -eq 1 ]] || red "  [fail] SIP is still protecting the System volume."
    [[ "$arv_ok" -eq 1 ]] || red "  [fail] Authenticated Root is still enabled."

    if ! fdesetup status 2>/dev/null | grep -q 'FileVault is Off'; then
        red "  [fail] FileVault is on. Authenticated Root cannot be disabled until it is off."
    fi

    cat <<'EOF'

  This patch edits files on the sealed System volume and re-seals a new boot
  snapshot. macOS only allows that with both protections off -- there is no
  version of this tweak that works with them on.

  The installer cannot flip these two itself: csrutil only accepts those
  commands from Recovery OS. It also will not reboot your Mac for you, so it
  stops here. Do this once, then run it again:

    1. System Settings > Privacy & Security > FileVault > Turn Off
       (Authenticated Root cannot be disabled while FileVault is on)
    2. Shut down, hold the power button, choose Options. On Apple Silicon open
       Utilities > Startup Security Utility > Reduced Security first, then
       Terminal:
           csrutil disable
           csrutil authenticated-root disable
    3. Reboot back into macOS, then run this installer again.
EOF
    exit 1
fi
green "  [ok] SIP filesystem protections: disabled"
green "  [ok] Authenticated Root: disabled"
dim  "  [..] macOS $os_version ($(uname -m))"

# ---------------------------------------------------------------------------
# 3. Install / refresh the patch script and the daemon
# ---------------------------------------------------------------------------
blue "==> Installing patch script and daemon"
install -d -m 755 /Library/Scripts
debug "before: $(shasum -a 256 "$SCRIPT_DEST" "$DAEMON_DEST" 2>/dev/null | tr '\n' ' ' || true)"

install_file() {   # src dest mode
    if [[ -f "$2" ]] && cmp -s "$1" "$2"; then
        green "  [ok] $2 unchanged"
        debug "$2 identical to $1"
    else
        debug "$2 differs from $1 -- installing $1 as $3"
        install -m "$3" -o root -g wheel "$1" "$2"
        green "  [ok] $2 installed"
    fi
}

install_file "$SRC_DIR/lib/disable-screentime.sh"        "$SCRIPT_DEST" 755
install_file "$SRC_DIR/lib/com.disable-screentime.plist" "$DAEMON_DEST" 644
debug "after:  $(shasum -a 256 "$SCRIPT_DEST" "$DAEMON_DEST" 2>/dev/null | tr '\n' ' ' || true)"
debug "source: $(shasum -a 256 "$SRC_DIR/lib/disable-screentime.sh" "$SRC_DIR/lib/com.disable-screentime.plist" | tr '\n' ' ')"

# ---------------------------------------------------------------------------
# 4. Apply the patch. The running snapshot is checked first so the last thing
#    printed is an accurate answer to "do I need to reboot?".
# ---------------------------------------------------------------------------
blue "==> Applying patch to the System volume"
# Ask the patch script itself, so this file holds no copy of the agent list and
# the two can never disagree about what "patched" means.
patched=1
bash "$SCRIPT_DEST" --check >/dev/null 2>&1 || patched=0
debug "--check says patched=$patched"

# Forward the debug flag so the mount, the plist writes and bless are traced too.
patch_flag=""
[[ "$debug" -eq 1 ]] && patch_flag="--debug"
if ! bash "$SCRIPT_DEST" $patch_flag; then
    red "  [fail] patching failed -- see the messages above"
    exit 1
fi

# ---------------------------------------------------------------------------
# 5. Load the daemon (re-applies the patch after macOS updates)
# ---------------------------------------------------------------------------
blue "==> Loading boot daemon"
launchctl enable "system/$DAEMON_LABEL" >/dev/null 2>&1 || true
launchctl bootout "system/$DAEMON_LABEL" >/dev/null 2>&1 || true
launchctl bootstrap system "$DAEMON_DEST"

if ! launchctl print "system/$DAEMON_LABEL" >/dev/null 2>&1; then
    red "  [fail] daemon did not register"
    debug "launchctl print output: $(launchctl print "system/$DAEMON_LABEL" 2>&1 | tr '\n' ';')"
    exit 1
fi
green "  [ok] $DAEMON_LABEL registered"
debug "daemon: $(launchctl print "system/$DAEMON_LABEL" 2>&1 | grep -E 'state =|last exit code|runs =' | tr '\n' ';')"
debug "log: $(tail -3 /var/log/disable-screentime.log 2>/dev/null | tr '\n' ';' || echo '<none>')"

# ---------------------------------------------------------------------------
# 6. Report
# ---------------------------------------------------------------------------
echo
if [[ "$patched" -eq 1 ]]; then
    green "Done. Screen Time is off and nothing needs rebooting."
else
    green "Done. The patch is sealed into a new boot snapshot."
    echo
    echo "  >>>>>>>>>>>>>>>>>>>>>  REBOOT REQUIRED  <<<<<<<<<<<<<<<<<<<<<"
    echo "  One reboot, and it is up to you: save your work and restart when"
    echo "  convenient. This session still runs the old snapshot, so Screen"
    echo "  Time is only off after the restart. The installer will not reboot"
    echo "  your Mac for you."
fi
echo
dim "Keep SIP and Authenticated Root disabled: the daemon needs them to re-apply"
dim "the patch after macOS updates. After an update, Screen Time may be live for"
dim "exactly one boot while the daemon re-seals; the next boot is clean."
debug "finished with status 0"
