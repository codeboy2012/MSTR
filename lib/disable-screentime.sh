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
# Usage: disable-screentime.sh [--check] [--enable] [--debug] [--list] [--json]
#                            [--scope=all|screentime|family|signout|everything|custom]
#   --scope   what to act on. all = Screen Time + Family Controls (default),
#             screentime = Screen Time jobs only, family = Family Controls only,
#             signout = only the family-membership daemon, to unblock the Apple
#             Account Sign Out button without touching Screen Time,
#             everything = all of the above plus purchase approvals and the
#             device-management services that carry restrictions,
#             custom = exactly the labels saved in the manual-selection file.
#   --list    print every patch file (kind, label, scopes, title) and exit.
#             Read-only; no root needed.
#   --json    print this Mac's patch state as JSON (used by the status app).
#             Read-only; no root needed.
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
JOBS_FILE=/Library/Preferences/com.disable-screentime.jobs
PB=/usr/libexec/PlistBuddy

# Every launchd job this tool can touch is one file in patches/: its label, its
# process path, its bundle id, the scopes that include it and what it does. No
# job list lives in this script, so the installer, the uninstaller and the
# status app cannot disagree about what a scope means.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCHES_DIR=""
for d in ${MSTR_PATCHES:-} "$HERE/patches" "$HERE/../patches" /Library/Scripts/patches; do
    if [[ -d "$d" ]]; then PATCHES_DIR="$d"; break; fi
done
PATCH_FILES=()
for f in "$PATCHES_DIR"/*.patch; do
    [[ -f "$f" ]] && PATCH_FILES+=("$f")
done

say() { echo "disable-screentime: $*"; }

check=0
enable=0
debug_enabled=0
list=0
json=0
scope=""
for arg in "$@"; do
    case "$arg" in
        --check) check=1 ;;
        --enable) enable=1 ;;
        --debug) debug_enabled=1 ;;
        --list) list=1 ;;
        --json) json=1 ;;
        --scope=*) scope=${arg#--scope=} ;;
        *)
            say "error: unknown option '$arg' (use --check, --enable, --debug, --list, --json, --scope=...)" >&2
            exit 1
            ;;
    esac
done

# No --scope: reuse the installer's saved choice, else everything.
if [[ -z "$scope" && -r "$SCOPE_FILE" ]]; then
    scope=$(tr -d '[:space:]' < "$SCOPE_FILE")
fi
case "$scope" in
    all|screentime|family|signout|everything|custom) ;;
    *) scope=all ;;
esac

# Load one patch file into LABEL/KIND/TITLE/BUNDLE/EXEC/SCOPES/SIMPLE/DETAIL.
# The variables are cleared first so a short file cannot inherit the previous
# file's values, and a missing one is a hard error rather than a silent skip.
load_patch() {
    LABEL=""; KIND=""; TITLE=""; BUNDLE=""; EXEC=""; SCOPES=""; SIMPLE=""; DETAIL=""
    # shellcheck disable=SC1090
    . "$1" >/dev/null 2>&1 || { say "error: cannot read $1" >&2; exit 1; }
    [[ -n "$LABEL" && -n "$KIND" && -n "$SCOPES" ]] \
        || { say "error: $1 is missing LABEL, KIND or SCOPES" >&2; exit 1; }
}

no_patches() {
    say "error: no patch files found (expected $HERE/patches/*.patch)" >&2
    exit 1
}

# "<kind> <label>" for every patch in a scope, in file order. `custom` is the
# user's own pick, saved by the installer in JOBS_FILE.
job_pairs() {
    local f want=""
    [[ ${#PATCH_FILES[@]} -gt 0 ]] || no_patches
    if [[ "$1" == custom ]]; then
        [[ -r "$JOBS_FILE" ]] || {
            say "error: no manual selection saved in $JOBS_FILE" >&2
            exit 1
        }
        want=" $(tr -d '[:blank:]' < "$JOBS_FILE" | sed '/^$/d' | tr '\n' ' ') "
    fi
    for f in "${PATCH_FILES[@]}"; do
        load_patch "$f"
        if [[ "$1" == custom ]]; then
            case "$want" in *" $LABEL "*) printf '%s %s\n' "$KIND" "$LABEL" ;; esac
        else
            case " $SCOPES " in *" $1 "*) printf '%s %s\n' "$KIND" "$LABEL" ;; esac
        fi
    done
}

# --list: the whole catalogue, read-only, no root. What the status app and the
# README's patch table are both built from.
if [[ "$list" -eq 1 ]]; then
    [[ ${#PATCH_FILES[@]} -gt 0 ]] || no_patches
    for f in "${PATCH_FILES[@]}"; do
        load_patch "$f"
        printf '%s\t%s\t%s\t%s\n' "$KIND" "$LABEL" "$(echo $SCOPES)" "$TITLE"
    done
    exit 0
fi

JOB_PAIRS="$(job_pairs "$scope")"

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
    local kind name
    while read -r kind name; do
        [[ -n "$name" ]] || continue
        case "$kind" in
            agent)  [[ -f "$AGENT_DIR/$name.plist" ]] && echo "LaunchAgents/$name" ;;
            daemon) [[ -f "$DAEMON_DIR/$name.plist" ]] && echo "LaunchDaemons/$name" ;;
        esac
    done <<<"$JOB_PAIRS"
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

# --json: one snapshot of every patch and this Mac's state, for the status app.
# Read-only and root-free; the app never learns anything `--check` could not.
if [[ "$json" -eq 1 ]]; then
    json_escape() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr -d '\t\r\n'; }
    plan_names=" $(printf '%s\n' "$JOB_PAIRS" | awk '{print $2}' | tr '\n' ' ') "
    plan_json=""
    for name in $plan_names; do
        plan_json="$plan_json${plan_json:+,}\"$(json_escape "$name")\""
    done
    printf '{"version":1,"generated":"%s","scope":"%s","plan":[%s],"patches":[' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(json_escape "$scope")" "$plan_json"
    first=1
    for f in "${PATCH_FILES[@]}"; do
        load_patch "$f"
        plist="$AGENT_DIR/$LABEL.plist"
        [[ "$KIND" == daemon ]] && plist="$DAEMON_DIR/$LABEL.plist"
        p=1; [[ -f "$plist" ]] || p=0
        dis=0
        [[ "$("$PB" -c "Print :Disabled" "$plist" 2>/dev/null)" == "true" ]] && dis=1
        inplan=0
        case " $plan_names " in *" $LABEL "*) inplan=1 ;; esac
        [[ "$first" -eq 1 ]] || printf ','
        first=0
        printf '{"label":"%s","kind":"%s","title":"%s","bundle":"%s","exec":"%s","scopes":"%s","simple":"%s","detail":"%s","present":%s,"disabled":%s,"inPlan":%s}' \
            "$(json_escape "$LABEL")" "$(json_escape "$KIND")" "$(json_escape "$TITLE")" \
            "$(json_escape "$BUNDLE")" "$(json_escape "$EXEC")" "$(json_escape "$SCOPES")" \
            "$(json_escape "$SIMPLE")" "$(json_escape "$DETAIL")" "$p" "$dis" "$inplan"
    done
    printf ']}\n'
    exit 0
fi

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
