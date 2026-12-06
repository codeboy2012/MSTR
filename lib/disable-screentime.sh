#!/bin/bash
#
# disable-screentime.sh
#
# Adds `Disabled=true` to the Screen Time LaunchAgents on the sealed System
# volume, then re-seals a new boot snapshot with `bless`. macOS boots from that
# snapshot, so the agents never launch.
#
# Installed to /Library/Scripts and run on every boot by the LaunchDaemon so
# the patch is re-applied after macOS updates (which ship a fresh, unpatched
# System volume).
#
# Requires: macOS 11+ (sealed System volume), SIP disabled and Authenticated
# Root disabled -- --create-snapshot needs both off.
#
# Usage: disable-screentime.sh [--check] [--debug]
#   --check  report state only: exit 0 = patched, 1 = patch still needed.
#            The installer uses this so both files share one rule for what
#            counts as patched; they cannot drift apart.
#   --debug  print everything that decides each step: which agents were found,
#            every plist value, the resolved System volume, the mount, the exact
#            bless invocation, and a shell trace (set -x). Goes to stderr.
#
# Exit codes: 0 = done (patched now, or already patched), 1 = error.

set -uo pipefail

AGENT_DIR=/System/Library/LaunchAgents
PB=/usr/libexec/PlistBuddy

say() { echo "disable-screentime: $*"; }

check=0
debug_enabled=0
for arg in "$@"; do
    case "$arg" in
        --check) check=1 ;;
        --debug) debug_enabled=1 ;;
        *)
            say "error: unknown option '$arg' (use --check or --debug)" >&2
            exit 1
            ;;
    esac
done

debug() { # magenta, stderr, always exits 0 so the caller's status is unaffected
    [[ "$debug_enabled" -eq 1 ]] && printf '\033[35m[debug]\033[0m %s\n' "$*" >&2
    return 0
}

if [[ "$debug_enabled" -eq 1 ]]; then
    PS4='+ ${BASH_SOURCE##*/}:${LINENO}: '
    set -x
fi
debug "args=[$*] shell=$BASH_VERSION uid=$(id -u)"

# Agent names this macOS ships. A release that drops or renames one is handled
# by skipping it -- no globbing for look-alike plists, so nothing Apple didn't
# mean gets disabled.
agents() {
    local name
    for name in com.apple.ScreenTimeAgent \
                com.apple.ScreenTimeSettingsAgent \
                com.apple.UsageTrackingAgent; do
        [[ -f "$AGENT_DIR/$name.plist" ]] && echo "$name"
    done
}

# Which of the given agents don't say Disabled=true yet.
unpatched() {
    local name
    for name in "$@"; do
        [[ "$("$PB" -c "Print :Disabled" "$AGENT_DIR/$name.plist" 2>/dev/null)" == "true" ]] || echo "$name"
    done
}

present=$(agents)
debug "agents present: [$(echo $present)]"
if [[ -z "$present" ]]; then
    say "error: no Screen Time agents found in $AGENT_DIR" >&2
    exit 1
fi
for name in $present; do
    debug "$name -> Disabled=$("$PB" -c "Print :Disabled" "$AGENT_DIR/$name.plist" 2>/dev/null || echo '<unset>') label=$("$PB" -c "Print :Label" "$AGENT_DIR/$name.plist" 2>/dev/null || echo '<none>')"
done

todo=$(unpatched $present)
debug "needs patching: [$(echo $todo)]"

if [[ "$check" -eq 1 ]]; then
    [[ -z "$todo" ]] && exit 0
    exit 1
fi

if [[ -z "$todo" ]]; then
    say "already patched in the running snapshot; nothing to do (no reboot needed)"
    exit 0
fi

# System volume by APFS role -- never a fixed diskNsM, which shifts between boots.
SYSTEM_DEV=$(diskutil apfs list 2>/dev/null | awk '
    /APFS Volume Disk \(Role\)/ && /\(System\)/ {
        for (i = 1; i <= NF; i++) if ($i ~ /^disk[0-9]+s[0-9]+$/) { print $i; exit }
    }')
debug "resolved System volume: '${SYSTEM_DEV:-<none>}'"
debug "role lines: $(diskutil apfs list 2>/dev/null | grep -E 'APFS Volume Disk \(Role\)' | tr '\n' ';')"
if [[ -z "$SYSTEM_DEV" ]]; then
    say "error: could not find the (System) volume in 'diskutil apfs list'" >&2
    exit 1
fi

MNT=$(mktemp -d) || { say "error: mktemp failed" >&2; exit 1; }
debug "mountpoint: $MNT"

cleanup() {
    debug "cleanup: unmounting $MNT"
    diskutil unmount "$MNT" >/dev/null 2>&1 || umount -f "$MNT" >/dev/null 2>&1 || true
    rmdir "$MNT" 2>/dev/null || true
}
trap cleanup EXIT

# Mount the underlying System volume read-write (the booted "/" is a read-only
# sealed snapshot and cannot be edited in place).
debug "mount -t apfs -o rw,nobrowse $SYSTEM_DEV $MNT"
if ! mount -t apfs -o rw,nobrowse "$SYSTEM_DEV" "$MNT"; then
    say "error: could not mount $SYSTEM_DEV read-write" >&2
    say "       SIP filesystem protections or Authenticated Root are probably back on" >&2
    exit 1
fi
debug "mounted: $(mount | awk -v m="$MNT" '$0 ~ m {print; exit}')"

patched=0
for agent in $todo; do
    target="$MNT/System/Library/LaunchAgents/$agent.plist"
    # Guards against resolving a different volume than the booted one.
    if [[ ! -f "$target" ]]; then
        say "error: $agent.plist is in the live system but missing on $SYSTEM_DEV" >&2
        exit 1
    fi
    debug "$agent: writing Disabled=true -> $target"
    if ! { "$PB" -c "Add :Disabled bool true" "$target" 2>/dev/null \
           || "$PB" -c "Set :Disabled true" "$target"; }; then
        say "error: could not write Disabled=true to $agent.plist" >&2
        exit 1
    fi
    if [[ "$("$PB" -c "Print :Disabled" "$target" 2>/dev/null)" != "true" ]]; then
        say "error: $agent.plist did not accept Disabled=true" >&2
        exit 1
    fi
    debug "$agent: read back Disabled=$("$PB" -c "Print :Disabled" "$target")"
    patched=$((patched + 1))
done

debug "sync"
sync

# Seal a new snapshot and set it as the boot snapshot. --mount is the form that
# works on both Intel and Apple Silicon (--folder is external-disk-only on Apple
# Silicon, so it is never used). --bootefi is harmless where it does not apply,
# but older Apple Silicon builds reject it, so retry with --setBoot.
debug "bless --mount $MNT --bootefi --create-snapshot"
if ! bless --mount "$MNT" --bootefi --create-snapshot; then
    say "bless --bootefi failed; retrying with --setBoot"
    debug "bless --mount $MNT --setBoot --create-snapshot"
    if ! bless --mount "$MNT" --setBoot --create-snapshot; then
        say "error: could not seal a new snapshot -- Authenticated Root must be disabled" >&2
        exit 1
    fi
fi
debug "snapshots on $SYSTEM_DEV: $(diskutil apfs listSnapshots "$SYSTEM_DEV" 2>&1 | tr '\n' ';')"

say "patched $patched agent(s); new boot snapshot sealed -- reboot once to boot it"
