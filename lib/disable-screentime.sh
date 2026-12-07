#!/bin/bash
#
# disable-screentime.sh
#
# Adds `Disabled=true` to the Screen Time and/or Family Controls launchd jobs on
# the sealed System volume, then re-seals a new boot snapshot with `bless`.
# macOS boots from that snapshot, so the jobs never launch.
#
# Installed to /Library/Scripts and run on every boot by the LaunchDaemon so
# the patch is re-applied after macOS updates (which ship a fresh, unpatched
# System volume). Without --scope it reads the scope the installer saved, so the
# daemon keeps re-applying the same choice.
#
# Requires: macOS 11+ (sealed System volume), SIP disabled and Authenticated
# Root disabled -- --create-snapshot needs both off.
#
# Usage: disable-screentime.sh [--check] [--enable] [--debug] [--scope=all|screentime|family|signout|everything]
#   --scope   what to act on. all = Screen Time + Family Controls (default),
#             screentime = Screen Time jobs only, family = Family Controls only,
#             signout = only the family-membership daemon, to unblock the Apple
#             Account Sign Out button without touching Screen Time,
#             everything = all of the above plus purchase approvals and the
#             device-management services that carry restrictions.
#   --enable  the reverse: delete Disabled so the jobs start again. Used by
#             uninstall.sh; --check then means "already enabled".
#   --check   report state only: exit 0 = patched, 1 = patch still needed.
#             The installer uses this so both files share one rule for what
#             counts as patched; they cannot drift apart.
#   --debug   print everything that decides each step: which jobs were found,
#             every plist value, the resolved System volume, the mount, the exact
#             bless invocation, and a shell trace (set -x). Goes to stderr.
#
# Exit codes: 0 = done (patched now, or already patched), 1 = error.

set -uo pipefail

AGENT_DIR=/System/Library/LaunchAgents
DAEMON_DIR=/System/Library/LaunchDaemons
SCOPE_FILE=/Library/Preferences/com.disable-screentime.scope
PB=/usr/libexec/PlistBuddy

# Screen Time: dashboard, enforcement, and the usage database writer.
SCREEN_AGENTS="com.apple.ScreenTimeAgent
com.apple.ScreenTimeSettingsAgent
com.apple.UsageTrackingAgent"

# Family Controls: parental controls, their UI agents, ask/approval
# notifications, the managed-settings enforcer and Family Circle. familycircled
# is what makes the Mac aware it is in a family, which is also what gates the
# Apple Account "Sign Out" button; it carries iCloud Family Sharing data too, so
# disabling it turns the Family pane off as well.
FAMILY_AGENTS="com.apple.FamilyControlsAgent
com.apple.familycontrols.useragent
com.apple.familynotificationd
com.apple.ManagedSettingsAgent
com.apple.familycircled"
FAMILY_DAEMONS="com.apple.familycontrols"

# On macOS 15+ restrictions (Screen Time limits, family controls) arrive as
# declarations through RemoteManagement, not only through the legacy agents
# above; disabling these stops the store being served and enforced. Needed by
# both scopes, since RemoteManagement carries Screen Time settings too.
MANAGED_AGENTS="com.apple.RemoteManagementAgent"
MANAGED_DAEMONS="com.apple.remotemanagementd"

# Sign Out scope: on a family Mac it is Family Circle that knows the Mac belongs
# to a family, and that knowledge is what hides the Apple Account Sign Out
# button. Disabling only this leaves Screen Time and its limits running.
SIGNOUT_AGENTS="com.apple.familycircled"

# Everything: the purchase-approval services on top of all of the above. Those
# are the remaining *blockers* -- a request that needs a yes before it proceeds.
# Deliberately not included, because they are not restriction brokers and would
# break unrelated things: com.apple.managedappdistributionagent/d (installs
# distributed apps), com.apple.managedcorespotlightd (indexes managed content),
# the legacy com.apple.ManagedClient* stack (managed preferences in general, not
# just restrictions) and devicemanagementclient.managedeventsd (event reporting).
EXTRA_AGENTS="com.apple.askpermissiond
com.apple.AskPermissionUI
com.apple.asktod"
EXTRA_DAEMONS=""

say() { echo "disable-screentime: $*"; }

check=0
enable=0
debug_enabled=0
scope=""
for arg in "$@"; do
    case "$arg" in
        --check) check=1 ;;
        --enable) enable=1 ;;
        --debug) debug_enabled=1 ;;
        --scope=*) scope=${arg#--scope=} ;;
        *)
            say "error: unknown option '$arg' (use --check, --enable, --debug, --scope=...)" >&2
            exit 1
            ;;
    esac
done

# No --scope: reuse the installer's saved choice, else everything.
if [[ -z "$scope" && -r "$SCOPE_FILE" ]]; then
    scope=$(tr -d '[:space:]' < "$SCOPE_FILE")
fi
case "$scope" in
    all|screentime|family|signout|everything) ;;
    *) scope=all ;;
esac

case "$scope" in
    all)        AGENT_JOBS="$SCREEN_AGENTS $FAMILY_AGENTS $MANAGED_AGENTS"
                DAEMON_JOBS="$FAMILY_DAEMONS $MANAGED_DAEMONS" ;;
    screentime) AGENT_JOBS="$SCREEN_AGENTS $MANAGED_AGENTS"
                DAEMON_JOBS="$MANAGED_DAEMONS" ;;
    family)     AGENT_JOBS="$FAMILY_AGENTS $MANAGED_AGENTS"
                DAEMON_JOBS="$FAMILY_DAEMONS $MANAGED_DAEMONS" ;;
    signout)    AGENT_JOBS="$SIGNOUT_AGENTS"
                DAEMON_JOBS="" ;;
    everything) AGENT_JOBS="$SCREEN_AGENTS $FAMILY_AGENTS $MANAGED_AGENTS $EXTRA_AGENTS"
                DAEMON_JOBS="$FAMILY_DAEMONS $MANAGED_DAEMONS $EXTRA_DAEMONS" ;;
esac

debug() { # magenta, stderr, always exits 0 so the caller's status is unaffected
    [[ "$debug_enabled" -eq 1 ]] && printf '\033[35m[debug]\033[0m %s\n' "$*" >&2
    return 0
}

if [[ "$debug_enabled" -eq 1 ]]; then
    PS4='+ ${BASH_SOURCE##*/}:${LINENO}: '
    set -x
fi
debug "args=[$*] scope=$scope shell=$BASH_VERSION uid=$(id -u)"

# Jobs this macOS actually ships, as "<dir>/<name>" relative to /System/Library.
# A release that drops or renames one is handled by skipping it -- no globbing
# for look-alike plists, so nothing Apple didn't mean gets disabled.
jobs() {
    local name
    for name in $AGENT_JOBS; do
        [[ -f "$AGENT_DIR/$name.plist" ]] && echo "LaunchAgents/$name"
    done
    for name in $DAEMON_JOBS; do
        [[ -f "$DAEMON_DIR/$name.plist" ]] && echo "LaunchDaemons/$name"
    done
}

# Jobs that still need the patch (Disabled != true).
unpatched() {
    local job
    for job in "$@"; do
        [[ "$("$PB" -c "Print :Disabled" "/System/Library/$job.plist" 2>/dev/null)" == "true" ]] || echo "$job"
    done
}

# Jobs that still need re-enabling (Disabled == true).
still_disabled() {
    local job
    for job in "$@"; do
        [[ "$("$PB" -c "Print :Disabled" "/System/Library/$job.plist" 2>/dev/null)" == "true" ]] && echo "$job"
    done
}

present=$(jobs)
debug "jobs present [$scope]: [$(echo $present)]"
if [[ -z "$present" ]]; then
    say "error: no jobs found for scope '$scope' in /System/Library" >&2
    exit 1
fi
for job in $present; do
    debug "$job -> Disabled=$("$PB" -c "Print :Disabled" "/System/Library/$job.plist" 2>/dev/null || echo '<unset>')"
done

if [[ "$enable" -eq 1 ]]; then
    todo=$(still_disabled $present)
    debug "needs re-enabling: [$(echo $todo)]"
else
    todo=$(unpatched $present)
    debug "needs patching: [$(echo $todo)]"
fi

if [[ "$check" -eq 1 ]]; then
    [[ -z "$todo" ]] && exit 0
    exit 1
fi

if [[ -z "$todo" ]]; then
    if [[ "$enable" -eq 1 ]]; then
        say "already enabled in the running snapshot; nothing to do [$scope] (no reboot needed)"
    else
        say "already patched in the running snapshot; nothing to do [$scope] (no reboot needed)"
    fi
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

changed=0
for job in $todo; do
    target="$MNT/System/Library/$job.plist"
    # Guards against resolving a different volume than the booted one.
    if [[ ! -f "$target" ]]; then
        say "error: $job.plist is in the live system but missing on $SYSTEM_DEV" >&2
        exit 1
    fi
    if [[ "$enable" -eq 1 ]]; then
        # Delete rather than set false: the key was added by the patch, so
        # removing it returns the plist to what macOS shipped.
        debug "$job: deleting Disabled -> $target"
        if ! "$PB" -c "Delete :Disabled" "$target" 2>/dev/null; then
            say "error: could not remove Disabled from $job.plist" >&2
            exit 1
        fi
        if [[ "$("$PB" -c "Print :Disabled" "$target" 2>/dev/null)" == "true" ]]; then
            say "error: $job.plist still reads Disabled=true" >&2
            exit 1
        fi
        debug "$job: Disabled key removed"
    else
        debug "$job: writing Disabled=true -> $target"
        if ! { "$PB" -c "Add :Disabled bool true" "$target" 2>/dev/null \
               || "$PB" -c "Set :Disabled true" "$target"; }; then
            say "error: could not write Disabled=true to $job.plist" >&2
            exit 1
        fi
        if [[ "$("$PB" -c "Print :Disabled" "$target" 2>/dev/null)" != "true" ]]; then
            say "error: $job.plist did not accept Disabled=true" >&2
            exit 1
        fi
        debug "$job: read back Disabled=$("$PB" -c "Print :Disabled" "$target")"
    fi
    changed=$((changed + 1))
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

if [[ "$enable" -eq 1 ]]; then
    say "re-enabled $changed job(s) [$scope]; new boot snapshot sealed -- reboot once to boot it"
else
    say "patched $changed job(s) [$scope]; new boot snapshot sealed -- reboot once to boot it"
fi
