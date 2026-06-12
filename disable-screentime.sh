#!/bin/bash
#
# disable-screentime.sh
#
# Adds `Disabled=true` to the three Screen Time LaunchAgents on the sealed
# System volume, then re-seals a new boot snapshot with `bless`. macOS boots
# from that snapshot, so the agents never launch.
#
# Installed to /Library/Scripts and run on every boot by the LaunchDaemon so
# the patch is re-applied after macOS updates (which ship a fresh, unpatched
# System volume).
#
# Requires: SIP disabled + Authenticated Root disabled (for --create-snapshot).

# Find the System volume by its APFS role. Disk numbers (diskNsM) shift between
# boots, so never hardcode them -- always resolve by role.
SYSTEM_DEV=$(diskutil apfs list | grep "(System)" | grep -oE 'disk[0-9]+s[0-9]+' | head -1)

PLISTS=(
    "System/Library/LaunchAgents/com.apple.ScreenTimeAgent.plist"
    "System/Library/LaunchAgents/com.apple.ScreenTimeSettingsAgent.plist"
    "System/Library/LaunchAgents/com.apple.UsageTrackingAgent.plist"
)

# Skip the (expensive) remount+reseal if the live system already has the patch.
NEEDS_FIX=0
for plist in "${PLISTS[@]}"; do
    val=$(/usr/libexec/PlistBuddy -c "Print :Disabled" "/$plist" 2>/dev/null)
    [[ "$val" != "true" ]] && NEEDS_FIX=1 && break
done

if [[ "$NEEDS_FIX" -eq 1 ]]; then
    MNT=$(mktemp -d)
    # Mount the underlying System volume read-write (the booted "/" is a
    # read-only sealed snapshot and cannot be edited in place).
    mount -t apfs -o rw,nobrowse "$SYSTEM_DEV" "$MNT"

    for plist in "${PLISTS[@]}"; do
        /usr/libexec/PlistBuddy -c "Add :Disabled bool true" "$MNT/$plist" 2>/dev/null \
        || /usr/libexec/PlistBuddy -c "Set :Disabled true" "$MNT/$plist"
    done

    # Seal a new snapshot and mark it as the boot snapshot. This is the step
    # that fails if Authenticated Root is still enabled.
    bless --mount "$MNT" --bootefi --create-snapshot

    diskutil unmount "$MNT"
    rmdir "$MNT"
fi
