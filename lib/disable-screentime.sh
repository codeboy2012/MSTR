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
# Usage: disable-screentime.sh [--check]
#   --check  report state only: exit 0 = patched, 1 = patch still needed.
#            The installer uses this so both files share one rule for what
#            counts as patched; they cannot drift apart.
#
# Exit codes: 0 = done (patched now, or already patched), 1 = error.

set -uo pipefail

AGENT_DIR=/System/Library/LaunchAgents
PB=/usr/libexec/PlistBuddy

say() { echo "disable-screentime: $*"; }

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
if [[ -z "$present" ]]; then
    say "error: no Screen Time agents found in $AGENT_DIR" >&2
    exit 1
fi

todo=$(unpatched $present)

if [[ "${1:-}" == "--check" ]]; then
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
if [[ -z "$SYSTEM_DEV" ]]; then
    say "error: could not find the (System) volume in 'diskutil apfs list'" >&2
    exit 1
fi

MNT=$(mktemp -d) || { say "error: mktemp failed" >&2; exit 1; }

cleanup() {
    diskutil unmount "$MNT" >/dev/null 2>&1 || umount -f "$MNT" >/dev/null 2>&1 || true
    rmdir "$MNT" 2>/dev/null || true
}
trap cleanup EXIT

# Mount the underlying System volume read-write (the booted "/" is a read-only
# sealed snapshot and cannot be edited in place).
if ! mount -t apfs -o rw,nobrowse "$SYSTEM_DEV" "$MNT"; then
    say "error: could not mount $SYSTEM_DEV read-write" >&2
    say "       SIP filesystem protections or Authenticated Root are probably back on" >&2
    exit 1
fi

patched=0
for agent in $todo; do
    target="$MNT/System/Library/LaunchAgents/$agent.plist"
    # Guards against resolving a different volume than the booted one.
    if [[ ! -f "$target" ]]; then
        say "error: $agent.plist is in the live system but missing on $SYSTEM_DEV" >&2
        exit 1
    fi
    if ! { "$PB" -c "Add :Disabled bool true" "$target" 2>/dev/null \
           || "$PB" -c "Set :Disabled true" "$target"; }; then
        say "error: could not write Disabled=true to $agent.plist" >&2
        exit 1
    fi
    if [[ "$("$PB" -c "Print :Disabled" "$target" 2>/dev/null)" != "true" ]]; then
        say "error: $agent.plist did not accept Disabled=true" >&2
        exit 1
    fi
    patched=$((patched + 1))
done

sync

# Seal a new snapshot and set it as the boot snapshot. --mount is the form that
# works on both Intel and Apple Silicon (--folder is external-disk-only on Apple
# Silicon, so it is never used). --bootefi is harmless where it does not apply,
# but older Apple Silicon builds reject it, so retry with --setBoot.
if ! bless --mount "$MNT" --bootefi --create-snapshot; then
    say "bless --bootefi failed; retrying with --setBoot"
    if ! bless --mount "$MNT" --setBoot --create-snapshot; then
        say "error: could not seal a new snapshot -- Authenticated Root must be disabled" >&2
        exit 1
    fi
fi

say "patched $patched agent(s); new boot snapshot sealed -- reboot once to boot it"
