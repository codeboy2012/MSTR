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
# Usage: disable-screentime.sh [--check] [--enable] [--debug] [--list] [--status]
#                            [--restore-plan] [--audit] [--print-volume] [--gap]
#                            [--user=<uid>|--global]
#                            [--scope=all|screentime|family|signout|everything|custom]
#                            [--jobs=label,label]
#   --scope   what to act on. all = Screen Time + Family Controls (default),
#             screentime = Screen Time jobs only, family = Family Controls only,
#             signout = only the family-membership daemon, to unblock the Apple
#             Account Sign Out button without touching Screen Time,
#             everything = all of the above plus purchase approvals and the
#             device-management services that carry restrictions,
#             custom = exactly the labels saved in the manual-selection file.
#   --list    print every patch file (kind, label, scopes, title) and exit.
#             Read-only; no root needed.
#   --status  print one tab-separated row per service with this Mac's state
#             (used by the terminal app). Read-only; no root needed.
#   --gap     print the limits that can still apply in per-account mode because
#             the selected shared system daemons stay running. Read-only; used
#             by install.sh and mstr status. --jobs=label,label overrides the
#             saved manual pick for --scope=custom.
#   --enable  the reverse: delete Disabled so the jobs start again. Used by
#             uninstall.sh; --check then means "already enabled". A job that
#             was already Disabled before MSTR first ran is left alone, from
#             the values recorded in com.disable-screentime.orig.
#   --restore-plan  print "label<TAB>keep|enable" for the scope from that
#             record. Read-only; what --enable will do to each job.
#   --audit   list launchd jobs that run one of the binaries this catalogue
#             patches under a label it does not know: a macOS release that
#             renames a job would otherwise leave it running while --check said
#             the Mac was done. Read-only; "label<TAB>exec" per line, exit 1 if
#             any were found.
#   --print-volume  print the APFS System volume that would be patched and exit.
#             Read-only; used by tests/ and when a Mac has more than one macOS
#             install.
#   --user=<uid>  act only on that account, through launchd's per-user override
#             list (gui/<uid>): no System volume write, no snapshot, no reboot.
#             The two shared system daemons cannot be per-account and stay
#             running; the gap and the limits that can still apply are printed.
#             Without --user or --global the saved .mode is used.
#   --global  force the system-wide sealed patch.
#
# State kept in /Library/Preferences (MSTR_PREFS moves it, tests use a tmpdir):
#   .scope   the saved choice      .jobs   the manual pick
#   .orig    Disabled before MSTR  .state  pending=1 while a reboot is owed
#   .pause   epoch until jobs are deliberately left enabled (mstr pause)
#   .mode    global | user   .uid   the account per-account mode acts on
#   --check   report state only: exit 0 = patched, 1 = patch still needed.
#             The installer uses this so both files share one rule for what
#             counts as patched; they cannot drift apart.
#   --debug   print everything that decides each step: which jobs were found,
#             every plist value, the resolved System volume, the mount, the exact
#             bless invocation, and a shell trace (set -x). Goes to stderr.
#
# Exit codes: 0 = done (patched now, or already patched), 1 = error.

set -uo pipefail

# MSTR_SYSTEM_LIBRARY moves the launchd jobs for tests, so the patch can be run
# against a simulated Mac (tests/patch_sandbox.sh) instead of this one.
SYS_LIBRARY="${MSTR_SYSTEM_LIBRARY:-/System/Library}"
AGENT_DIR="$SYS_LIBRARY/LaunchAgents"
DAEMON_DIR="$SYS_LIBRARY/LaunchDaemons"
PREFS="${MSTR_PREFS:-/Library/Preferences}"
SCOPE_FILE="$PREFS/com.disable-screentime.scope"
JOBS_FILE="$PREFS/com.disable-screentime.jobs"
ORIG_FILE="$PREFS/com.disable-screentime.orig"
STATE_FILE="$PREFS/com.disable-screentime.state"
PAUSE_FILE="$PREFS/com.disable-screentime.pause"
MODE_FILE="$PREFS/com.disable-screentime.mode"
UID_FILE="$PREFS/com.disable-screentime.uid"
LOG_FILE=/var/log/disable-screentime.log
PB=/usr/libexec/PlistBuddy

# Every launchd job this tool can touch is one file in patches/: its label, its
# process path, its bundle id, the scopes that include it and what it does. No
# job list lives in this script, so the installer, the uninstaller and the
# terminal app cannot disagree about what a scope means.
#
# A patch file may also set PLIST=<file name without .plist> when the launchd
# job's file is not named after its label (com.apple.dmd lives in
# com.apple.dmd.agent.plist). Without it the file name is the label.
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
status=0
restore_plan=0
audit=0
print_volume=0
gap=0
cli_jobs=""
user_uid=""
force_global=0
scope=""
for arg in "$@"; do
    case "$arg" in
        --check) check=1 ;;
        --enable) enable=1 ;;
        --debug) debug_enabled=1 ;;
        --list) list=1 ;;
        --status) status=1 ;;
        --restore-plan) restore_plan=1 ;;
        --audit) audit=1 ;;
        --print-volume) print_volume=1 ;;
        --gap) gap=1 ;;
        --jobs=*) cli_jobs=${arg#--jobs=} ;;
        --user=*) user_uid=${arg#--user=} ;;
        --global) force_global=1 ;;
        --scope=*) scope=${arg#--scope=} ;;
        *)
            say "error: unknown option '$arg' (use --check, --enable, --debug, --list, --status, --gap, --restore-plan, --audit, --print-volume, --global, --user=<uid>, --scope=..., --jobs=...)" >&2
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

# Per-account mode when it was asked for, or when the installer saved it.
if [[ "$force_global" -eq 0 && -z "$user_uid" && -r "$MODE_FILE" ]] \
   && [[ "$(tr -d '[:space:]' < "$MODE_FILE" 2>/dev/null)" == user ]]; then
    user_uid=$(tr -dc '0-9' < "$UID_FILE" 2>/dev/null || true)
fi
if [[ -n "$user_uid" && ! "$user_uid" =~ ^[0-9]+$ ]]; then
    say "error: --user needs a numeric uid (got '$user_uid')" >&2
    exit 1
fi
user_mode=0
[[ -n "$user_uid" ]] && user_mode=1

# Load one patch file into LABEL/KIND/TITLE/BUNDLE/EXEC/SCOPES/SIMPLE/DETAIL,
# plus PLIST (the launchd file's name, which defaults to the label).
# The variables are cleared first so a short file cannot inherit the previous
# file's values, and a missing one is a hard error rather than a silent skip.
load_patch() {
    LABEL=""; KIND=""; TITLE=""; BUNDLE=""; EXEC=""; SCOPES=""; SIMPLE=""; DETAIL=""; PLIST=""
    # shellcheck disable=SC1090
    . "$1" >/dev/null 2>&1 || { say "error: cannot read $1" >&2; exit 1; }
    [[ -n "$LABEL" && -n "$KIND" && -n "$SCOPES" ]] \
        || { say "error: $1 is missing LABEL, KIND or SCOPES" >&2; exit 1; }
    PLIST="${PLIST:-$LABEL}"
}

# The catalogue read once, as "<label><TAB><launchd file name>" per patch, plus
# the binaries --audit looks for, so no lookup below has to read a file again.
CATALOGUE=""
CATALOGUE_EXECS=()
if [[ ${#PATCH_FILES[@]} -gt 0 ]]; then
    for f in "${PATCH_FILES[@]}"; do
        load_patch "$f"
        CATALOGUE+="$LABEL"$'\t'"$PLIST"$'\n'
        [[ -n "$EXEC" ]] && CATALOGUE_EXECS+=("$EXEC")
    done
fi

# A label and its launchd file name are the same for most jobs; com.apple.dmd
# lives in com.apple.dmd.agent.plist. A name the catalogue does not know comes
# back unchanged.
catalogue_name() {   # 1 = label->file, 2 = file->label; then the name
    local l f
    while IFS=$'\t' read -r l f; do
        [[ -n "$l" ]] || continue
        if [[ "$1" == 1 && "$l" == "$2" ]]; then printf '%s\n' "$f"; return 0; fi
        if [[ "$1" == 2 && "$f" == "$2" ]]; then printf '%s\n' "$l"; return 0; fi
    done <<<"$CATALOGUE"
    printf '%s\n' "$2"
}

plist_name_for()  { catalogue_name 1 "$1"; }   # label -> file name
label_for_plist() { catalogue_name 2 "$1"; }   # file name -> label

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
        if [[ -n "${cli_jobs:-}" ]]; then
            want=" $(printf '%s' "$cli_jobs" | tr ',' '\n' | sed '/^$/d' | tr '\n' ' ') "
        else
            [[ -r "$JOBS_FILE" ]] || {
                say "error: no manual selection saved in $JOBS_FILE" >&2
                exit 1
            }
            want=" $(tr -d '[:blank:]' < "$JOBS_FILE" | sed '/^$/d' | tr '\n' ' ') "
        fi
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

# --list: the whole catalogue, read-only, no root. What the terminal app and the
# README's patch table are both built from.
if [[ "$list" -eq 1 ]]; then
    [[ ${#PATCH_FILES[@]} -gt 0 ]] || no_patches
    for f in "${PATCH_FILES[@]}"; do
        load_patch "$f"
        printf '%s\t%s\t%s\t%s\n' "$KIND" "$LABEL" "$SCOPES" "$TITLE"
    done
    exit 0
fi

debug() { # magenta, stderr, always exits 0 so the caller's status is unaffected
    [[ "$debug_enabled" -eq 1 ]] && printf '\033[35m[debug]\033[0m %s\n' "$*" >&2
    return 0
}

# Every APFS volume that carries a role, as "device<TAB>role,role". The plist
# form is parsed because its keys and role names are not translated and do not
# move between macOS releases, unlike the printed columns. `plutil -p` sorts
# keys, so APFSVolumeUUID always starts a volume block and DeviceIdentifier and
# Roles follow it.
apfs_volumes() {   # path to `diskutil apfs list -plist` output
    /usr/bin/plutil -p "$1" 2>/dev/null | awk '
        /"APFSVolumeUUID" =>/ {
            if (uuid != "") print dev "\t" roles
            uuid = $0; dev = ""; roles = ""; next
        }
        uuid != "" && /"DeviceIdentifier" =>/ {
            s = $0; sub(/.*=> "/, "", s); sub(/".*/, "", s); dev = s; next
        }
        uuid != "" && /"Roles" => \[/ { inroles = 1; next }
        inroles && /\]/ { inroles = 0; next }
        inroles {
            s = $0; sub(/.*=> "/, "", s); sub(/".*/, "", s)
            if (s != "") roles = (roles == "" ? s : roles "," s)
            next
        }
        END { if (uuid != "") print dev "\t" roles }
    '
}

# The System volume this Mac booted from. "/" is a snapshot of exactly the
# volume that has to be resealed (/dev/disk3s1s1 boots from disk3s1), so its
# parent device is the answer even when a second macOS install or a bootable
# backup is listed first. If that cannot be established, stop: sealing another
# install would change which macOS this Mac boots.
resolve_system_volume() {
    local dir list info cands boot parent n cand
    dir=$(mktemp -d) || { say "error: mktemp failed" >&2; return 1; }
    list="$dir/apfs.plist"
    info="$dir/root.plist"
    if ! diskutil apfs list -plist > "$list" 2>/dev/null || [[ ! -s "$list" ]]; then
        rm -rf "$dir"
        say "error: could not read 'diskutil apfs list -plist'" >&2
        return 1
    fi
    diskutil info -plist / > "$info" 2>/dev/null || true
    boot=$("$PB" -c "Print :DeviceIdentifier" "$info" 2>/dev/null || true)
    boot=${boot#/dev/}
    cands=$(apfs_volumes "$list" | awk -F'\t' '{
        n = split($2, role, ",")
        for (i = 1; i <= n; i++) if (role[i] == "System") { print $1; next }
    }')
    rm -rf "$dir"
    debug "booted root device: '${boot:-<unknown>}'"
    debug "APFS System volumes: [${cands//$'\n'/ }]"
    if [[ -z "$cands" ]]; then
        say "error: no APFS volume on this Mac has the System role" >&2
        return 1
    fi
    n=$(printf '%s\n' "$cands" | grep -c .)
    parent=""
    case "$boot" in
        *s[0-9]*) parent="${boot%s[0-9]*}" ;;   # disk3s1s1 -> disk3s1
    esac
    if [[ -n "$boot" ]] && printf '%s\n' "$cands" | grep -qxF -- "$boot"; then
        printf '%s\n' "$boot"
    elif [[ -n "$parent" ]] && printf '%s\n' "$cands" | grep -qxF -- "$parent"; then
        printf '%s\n' "$parent"
    elif [[ "$n" -eq 1 ]]; then
        printf '%s\n' "$cands"
    else
        say "error: this Mac boots from '${boot:-an unknown device}', which is not one of its System volumes:" >&2
        while IFS= read -r cand; do
            printf '       %s\n' "$cand" >&2
        done <<<"$cands"
        say "       not guessing -- sealing the wrong one would change which macOS boots" >&2
        return 1
    fi
}

# --print-volume: the volume the patch would reseal, read-only and root-free.
if [[ "$print_volume" -eq 1 ]]; then
    chosen=$(resolve_system_volume) || exit 1
    printf '%s\n' "$chosen"
    exit 0
fi

# --audit: jobs that run one of this catalogue's binaries under another label.
# A macOS release can rename a job; without this, that job would be patched
# nowhere and --check would still call the Mac done. One grep over every launchd
# plist, then only the hits are read, so it stays fast.
if [[ "$audit" -eq 1 ]]; then
    [[ ${#CATALOGUE_EXECS[@]} -gt 0 ]] || exit 0
    grep_args=()
    for e in "${CATALOGUE_EXECS[@]}"; do grep_args+=(-e "$e"); done
    known=" $(printf '%s\n' "$CATALOGUE" | tr '\t\n' '  ') "
    found=0
    while IFS= read -r file; do
        [[ -n "$file" ]] || continue
        label=$(basename "$file" .plist)
        case "$known" in *" $label "*) continue ;; esac
        prog=$("$PB" -c "Print :Program" "$file" 2>/dev/null || true)
        [[ -n "$prog" ]] || prog=$("$PB" -c "Print :BundleProgram" "$file" 2>/dev/null || true)
        [[ -n "$prog" ]] || prog=$("$PB" -c "Print :ProgramArguments:0" "$file" 2>/dev/null || true)
        for e in "${CATALOGUE_EXECS[@]}"; do
            if [[ "$prog" == "$e" ]]; then
                printf '%s\t%s\n' "$label" "$e"
                found=$((found + 1))
                break
            fi
        done
    done < <(grep -laF "${grep_args[@]}" "$AGENT_DIR"/*.plist "$DAEMON_DIR"/*.plist 2>/dev/null || true)
    [[ "$found" -eq 0 ]] || exit 1
    exit 0
fi

# The daemon run (no --check, --enable, --user or other read-only mode) logs a
# warning when a macOS update runs one of the catalogue's binaries under a label
# MSTR does not know. Without it the daemon would re-apply the old list in
# silence while that job stayed live.
audit_unknown() {
    local label exe
    while IFS=$'\t' read -r label exe; do
        [[ -n "$label" ]] || continue
        say "warning: unknown Screen Time job $label ($exe) is still running; update MSTR" >&2
    done < <(bash "${BASH_SOURCE[0]}" --audit 2>/dev/null || true)
}
if [[ "$user_mode" -eq 0 && "$enable" -eq 0 && "$check" -eq 0 && "$status" -eq 0 && "$gap" -eq 0 && "$restore_plan" -eq 0 ]]; then
    audit_unknown
fi

JOB_PAIRS="$(job_pairs "$scope")"

# Per-account mode uses launchd's own override store: one "disabled" or
# "enabled" per label per GUI domain, independent of the plist. That is the only
# per-account lever macOS has. Daemons live in the system domain and are shared,
# so they are left alone here rather than switched off for every account.
user_override_state() {   # uid -> "label<TAB>disabled|enabled"
    launchctl print-disabled "gui/$1" 2>/dev/null | awk -F' => ' '
        /=>/ {
            l = $1; gsub(/^[ \t"]+|[ \t"]+$/, "", l)
            s = $2; gsub(/[ \t]+$/, "", s)
            if (l != "" && s != "") print l "\t" s
        }'
}
user_is_disabled() {   # uid label
    [[ "$(user_override_state "$1" | awk -F'\t' -v l="$2" '$1 == l { print $2; exit }')" == disabled ]]
}
user_agents() {   # per-session jobs in scope that this Mac actually has
    local kind label plist
    while read -r kind label; do
        [[ "$kind" == agent ]] || continue
        plist=$(plist_name_for "$label")
        [[ -f "$AGENT_DIR/$plist.plist" ]] && printf '%s\n' "$label"
    done <<<"$JOB_PAIRS"
}
# Per-account mode leaves the shared system daemons running. This is the one
# place that decides which limits stay reachable, from the selected patch
# entries. install.sh, mstr status and the patch script all read this output.
gap_lines() {
    local has_remote_agent=0 show_family=0 show_remote=0 family_note=""
    if printf '%s\n' "$JOB_PAIRS" | grep -qx 'agent com.apple.RemoteManagementAgent'; then
        has_remote_agent=1
    fi
    if printf '%s\n' "$JOB_PAIRS" | grep -qx 'daemon com.apple.familycontrols'; then
        show_family=1
    elif [[ "$scope" == screentime ]]; then
        # Screen Time Content & Privacy settings can be stored as legacy
        # com.apple.familycontrols.contentfilter managed preferences.
        show_family=1
        family_note=" (not in this scope)"
    fi
    if printf '%s\n' "$JOB_PAIRS" | grep -qx 'daemon com.apple.remotemanagementd'; then
        show_remote=1
    fi
    if [[ "$show_family" -eq 1 ]]; then
        printf 'com.apple.familycontrols%s: legacy Family Controls limits can still apply\n' "$family_note"
        printf '  (web content filters, app allow/deny lists, time allowances, curfews, App Store and media restrictions).\n'
    fi
    if [[ "$show_remote" -eq 1 ]]; then
        printf '%s\n' 'com.apple.remotemanagementd: declarations still sync and store.'
        if [[ "$has_remote_agent" -eq 1 ]]; then
            printf '%s\n' '  RemoteManagementAgent is off, so user-scope declarations do not apply.'
        else
            printf '%s\n' '  RemoteManagementAgent is not in this pick, so user-scope declarations can still apply.'
        fi
    fi
}

per_account_gap_report() {
    local gaps line
    [[ "${MSTR_NO_GAP:-0}" == 1 ]] && return 0
    gaps=$(gap_lines)
    [[ -n "$gaps" ]] || return 0
    say "       shared system daemons stay running: they cannot be per-account"
    while IFS= read -r line; do
        [[ -n "$line" ]] && say "gap: $line"
    done <<<"$gaps"
}
user_all_disabled() {
    local label
    while read -r label; do
        [[ -n "$label" ]] || continue
        user_is_disabled "$user_uid" "$label" || return 1
    done < <(user_agents)
    return 0
}
user_all_enabled() {
    local label
    while read -r label; do
        [[ -n "$label" ]] || continue
        user_is_disabled "$user_uid" "$label" && return 1
    done < <(user_agents)
    return 0
}

# What Disabled was before MSTR touched a job: unset (macOS default), false or
# true. Empty means "not recorded".
orig_for() {
    [[ -r "$ORIG_FILE" ]] || return 0
    awk -F'\t' -v l="$1" '$1 == l { print $2; exit }' "$ORIG_FILE" 2>/dev/null
}

record_orig() {   # label value -- first write wins, never overwrites
    local label="$1" value="$2"
    [[ -n "$(orig_for "$label")" ]] && return 0
    [[ "$(id -u)" -eq 0 ]] || return 0
    [[ -f "$ORIG_FILE" ]] || : > "$ORIG_FILE" 2>/dev/null || return 0
    printf '%s\t%s\n' "$label" "$value" >> "$ORIG_FILE" 2>/dev/null || true
    chmod 644 "$ORIG_FILE" 2>/dev/null || true
}

# Called once, before the first patch: the state every job in scope was in
# beforehand, so uninstall restores that and not something else. On a Mac where
# MSTR has clearly run before (a saved scope or state), a job that is already
# Disabled is assumed to be MSTR's own work, so uninstall can still turn it on.
snapshot_orig() {
    local job label value prior=0 have
    [[ "$(id -u)" -eq 0 ]] || return 0
    [[ -e "$ORIG_FILE" || -r "$SCOPE_FILE" || -r "$STATE_FILE" ]] && prior=1
    [[ -e "$ORIG_FILE" ]] || : > "$ORIG_FILE" 2>/dev/null || return 0
    # Incremental: a label added by the catalogue after the first run (or a
    # wider scope later) is recorded too, and an existing row is never changed.
    have=" $(awk -F'\t' '{print $1}' "$ORIG_FILE" 2>/dev/null | tr '\n' ' ') "
    for job in $(jobs); do
        label=$(label_for_plist "$(basename "$job" .plist)")
        case "$have" in *" $label "*) continue ;; esac
        value=$("$PB" -c "Print :Disabled" "$SYS_LIBRARY/$job.plist" 2>/dev/null || echo unset)
        case "$value" in true|false) ;; *) value="unset" ;; esac
        [[ "$value" == true && "$prior" -eq 1 ]] && value="unset"
        printf '%s\t%s\n' "$label" "$value" >> "$ORIG_FILE"
    done
    chmod 644 "$ORIG_FILE" 2>/dev/null || true
    debug "recorded original state for $(wc -l < "$ORIG_FILE" | tr -d ' ') job(s) in $ORIG_FILE"
}

pause_until() {
    [[ -r "$PAUSE_FILE" ]] || return 0
    tr -dc '0-9' < "$PAUSE_FILE" || true
}
paused_now()  { local u; u=$(pause_until); [[ -n "$u" ]] && [[ "$(date +%s)" -lt "$u" ]]; }

# pending=1 means a sealed snapshot is waiting for the next boot. Cleared only
# once the running snapshot is in the wanted state, which is the accurate answer
# to "did the reboot land?".
write_state() {
    local pending="$1"
    [[ "$(id -u)" -eq 0 ]] || return 0
    printf 'pending=%s\nsealed=%s\nscope=%s\n' "$pending" "$(date +%s)" "$scope" \
        > "$STATE_FILE.tmp" 2>/dev/null || return 0
    chmod 644 "$STATE_FILE.tmp" 2>/dev/null || true
    chown root:wheel "$STATE_FILE.tmp" 2>/dev/null || true
    mv "$STATE_FILE.tmp" "$STATE_FILE" 2>/dev/null || true
}

# The boot daemon appends to one file forever; roll it once past 256 KiB.
rotate_log() {
    [[ -f "$LOG_FILE" ]] || return 0
    [[ -w "$LOG_FILE" ]] || return 0
    [[ "$(stat -f '%z' "$LOG_FILE" 2>/dev/null || echo 0)" -gt 262144 ]] || return 0
    mv "$LOG_FILE" "$LOG_FILE.1" 2>/dev/null || true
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
    local kind name plist
    while read -r kind name; do
        [[ -n "$name" ]] || continue
        plist=$(plist_name_for "$name")
        case "$kind" in
            agent)  [[ -f "$AGENT_DIR/$plist.plist" ]] && echo "LaunchAgents/$plist" ;;
            daemon) [[ -f "$DAEMON_DIR/$plist.plist" ]] && echo "LaunchDaemons/$plist" ;;
        esac
    done <<<"$JOB_PAIRS"
}

# Jobs in a given root that still need work. root="" reads the running
# snapshot (/System); root="$MNT" reads the volume that is about to be sealed.
# The two can disagree -- macOS reseals on update and the booted snapshot can
# lag the volume -- so the seal is always decided from the volume itself, never
# only from what this session can see.
jobs_needing() {   # root mode(enable|patch) jobs (newline-separated)
    local root="$1" mode="$2" job label file value
    while IFS= read -r job; do
        [[ -n "$job" ]] || continue
        # root="" is this Mac's running tree, which MSTR_SYSTEM_LIBRARY can move
        # for tests; a mount root is a volume, whose path always starts at
        # /System/Library.
        if [[ -n "$root" ]]; then file="$root/System/Library/$job.plist"; else file="$SYS_LIBRARY/$job.plist"; fi
        [[ -f "$file" ]] || continue
        label=$(label_for_plist "$(basename "$job" .plist)")
        value=$("$PB" -c "Print :Disabled" "$file" 2>/dev/null || echo unset)
        if [[ "$mode" == enable ]]; then
            [[ "$value" == true && "$(orig_for "$label")" != true ]] && echo "$job"
        else
            [[ "$value" != true ]] && echo "$job"
        fi
    done <<<"$3"
}

# --gap: body lines for the limits that can still apply in per-account mode.
# Read-only and root-free; install.sh and mstr format these lines. It depends
# only on the catalogue and scope, not on which job files this Mac has.
if [[ "$gap" -eq 1 ]]; then
    gap_lines
    exit 0
fi

present=$(jobs)
debug "jobs present [$scope]: [${present//$'\n'/ }]"
if [[ -z "$present" ]]; then
    say "error: no jobs found for scope '$scope' in $SYS_LIBRARY" >&2
    exit 1
fi
for job in $present; do
    debug "$job -> Disabled=$("$PB" -c "Print :Disabled" "$SYS_LIBRARY/$job.plist" 2>/dev/null || echo '<unset>')"
done

# --restore-plan: what --enable would do to each job, from the recorded original
# state. Read-only and root-free, so it can be inspected (and tested) safely.
if [[ "$restore_plan" -eq 1 ]]; then
    if [[ "$user_mode" -eq 1 ]]; then
        while read -r label; do
            [[ -n "$label" ]] && printf '%s\tenable\n' "$label"
        done < <(user_agents)
        exit 0
    fi
    for job in $present; do
        label=$(label_for_plist "$(basename "$job" .plist)")
        if [[ "$(orig_for "$label")" == true ]]; then
            printf '%s\tkeep\n' "$label"
        else
            printf '%s\tenable\n' "$label"
        fi
    done
    exit 0
fi

# --status: one row per service, tab-separated, for the terminal app:
#   kind  label  title  bundle  exec  scopes  simple  detail  present  disabled  inPlan
# Read-only and root-free; it says nothing `--check` could not.
if [[ "$status" -eq 1 ]]; then
    plan_names=" $(printf '%s\n' "$JOB_PAIRS" | awk '{print $2}' | tr '\n' ' ') "
    for f in "${PATCH_FILES[@]}"; do
        load_patch "$f"
        plist="$AGENT_DIR/$PLIST.plist"
        [[ "$KIND" == daemon ]] && plist="$DAEMON_DIR/$PLIST.plist"
        p=1; [[ -f "$plist" ]] || p=0
        dis=0
        if [[ "$user_mode" -eq 1 ]]; then
            [[ "$KIND" == agent ]] && user_is_disabled "$user_uid" "$LABEL" && dis=1
        elif [[ "$("$PB" -c "Print :Disabled" "$plist" 2>/dev/null)" == "true" ]]; then
            dis=1
        fi
        inplan=0
        case " $plan_names " in *" $LABEL "*) inplan=1 ;; esac
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
            "$KIND" "$LABEL" "$TITLE" "$BUNDLE" "$EXEC" "$SCOPES" \
            "$SIMPLE" "$DETAIL" "$p" "$dis" "$inplan"
    done
    exit 0
fi

# Per-account mode: launchd overrides in gui/<uid>. Nothing on the System volume
# is touched, so there is no snapshot and no reboot. The shared daemons stay on.
# With SIP on, launchd drops those overrides at every boot, so a change here
# would look done now and be gone after a restart: refuse to make it.
sip_off_for_launchd() {
    local s
    s=$(csrutil status 2>/dev/null || true)
    grep -qi 'status:[[:space:]]*disabled' <<<"$s" \
        || grep -qi 'Filesystem Protections:[[:space:]]*disabled' <<<"$s"
}
if [[ "$user_mode" -eq 1 ]]; then
    user_labels=$(user_agents)
    if [[ -z "$user_labels" ]]; then
        say "error: no per-session services found for scope '$scope'" >&2
        exit 1
    fi
    user_count=$(printf '%s\n' "$user_labels" | grep -c .)
    # Applying needs SIP off; --enable (uninstall) must still work with SIP on.
    if [[ "$check" -eq 0 && "$enable" -eq 0 && "$(id -u)" -eq 0 ]] && ! sip_off_for_launchd; then
        say "error: SIP is on; launchd keeps per-account overrides only with SIP off" >&2
        say "       turn SIP off in Recovery (csrutil disable), then run again" >&2
        exit 1
    fi
    if [[ "$check" -eq 1 ]]; then
        # --enable --check asks "is there still something to re-enable?", the
        # same question the uninstaller asks of the global mode.
        if [[ "$enable" -eq 1 ]]; then
            user_all_enabled && exit 0
            exit 1
        fi
        user_all_disabled && exit 0
        exit 1
    fi
    if [[ "$enable" -eq 1 ]]; then
        while read -r label; do
            [[ -n "$label" ]] || continue
            launchctl enable "gui/$user_uid/$label" >/dev/null 2>&1 || true
            launchctl bootstrap "gui/$user_uid" "$AGENT_DIR/$(plist_name_for "$label").plist" >/dev/null 2>&1 || true
        done <<<"$user_labels"
        if user_all_enabled; then
            say "re-enabled $user_count per-session service(s) for gui/$user_uid [$scope]"
            write_state 0
            exit 0
        fi
        say "error: launchd still has services disabled for gui/$user_uid" >&2
        exit 1
    fi
    if paused_now; then
        say "paused until $(date -r "$(pause_until)" '+%Y-%m-%d %H:%M'); leaving them enabled for gui/$user_uid [$scope]"
        per_account_gap_report
        exit 0
    fi
    if user_all_disabled; then
        say "already off for gui/$user_uid [$scope]; nothing to do"
        per_account_gap_report
        write_state 0
        exit 0
    fi
    while read -r label; do
        [[ -n "$label" ]] || continue
        if ! launchctl disable "gui/$user_uid/$label" >/dev/null 2>&1; then
            say "error: launchd would not disable $label for gui/$user_uid" >&2
            exit 1
        fi
        launchctl bootout "gui/$user_uid/$label" >/dev/null 2>&1 || true
        if ! user_is_disabled "$user_uid" "$label"; then
            say "error: $label still reads enabled for gui/$user_uid" >&2
            exit 1
        fi
    done <<<"$user_labels"
    write_state 0
    say "switched off $user_count per-session service(s) for gui/$user_uid [$scope]"
    per_account_gap_report
    exit 0
fi

mode="patch"
[[ "$enable" -eq 1 ]] && mode="enable"
todo=$(jobs_needing "" "$mode" "$present")
debug "needs attention in the running snapshot: [${todo//$'\n'/ }]"

if [[ "$check" -eq 1 ]]; then
    [[ -z "$todo" ]] && exit 0
    exit 1
fi

# A pending seal means the volume still has to be checked even when this
# session looks fine: that is exactly the case a stale seal hides.
if [[ -z "$todo" ]] && ! grep -q '^pending=1' "$STATE_FILE" 2>/dev/null; then
    if [[ "$enable" -eq 1 ]]; then
        say "already enabled in the running snapshot; nothing to do [$scope] (no reboot needed)"
    else
        say "already patched in the running snapshot; nothing to do [$scope] (no reboot needed)"
    fi
    write_state 0
    exit 0
fi
live_todo="$todo"

# Paused on purpose: leave everything enabled until the stamp expires. The boot
# daemon checks this too, so a reboot in the middle of a pause does not undo it.
if [[ "$enable" -eq 0 ]] && paused_now; then
    say "paused until $(date -r "$(pause_until)" '+%Y-%m-%d %H:%M'); leaving the jobs enabled [$scope]"
    exit 0
fi

# One-time record of what this Mac looked like before the first patch.
[[ "$enable" -eq 0 ]] && snapshot_orig
rotate_log

# The volume that has to be resealed, matched to the booted root device. A
# fixed diskNsM shifts between boots, and the first (System) volume in the list
# can belong to another macOS install.
SYSTEM_DEV=$(resolve_system_volume) || exit 1
debug "resolved System volume: '$SYSTEM_DEV'"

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

# What the new snapshot must contain, read from the volume about to be sealed.
todo=$(jobs_needing "$MNT" "$mode" "$present")
debug "needs attention on $SYSTEM_DEV: [${todo//$'\n'/ }]"
if [[ -z "$todo" ]]; then
    if [[ -z "$live_todo" ]]; then
        write_state 0
        say "the volume already matches the plan; nothing to seal [$scope] (no reboot needed)"
    else
        write_state 1
        say "the volume is already patched; the running snapshot still needs the reboot [$scope]"
    fi
    exit 0
fi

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
        record_orig "$(label_for_plist "$(basename "$job" .plist)")" "$("$PB" -c "Print :Disabled" "$target" 2>/dev/null || echo unset)"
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
# but older Apple Silicon builds reject it, so retry with --setBoot; a plain
# --create-snapshot is the last resort, so a macOS that changes either flag still
# gets its snapshot.
snaps_before=$(diskutil apfs listSnapshots "$SYSTEM_DEV" 2>/dev/null | grep -c . || true)
seal_snapshot() {
    debug "bless --mount $MNT --bootefi --create-snapshot"
    bless --mount "$MNT" --bootefi --create-snapshot && return 0
    say "bless --bootefi failed; retrying with --setBoot"
    debug "bless --mount $MNT --setBoot --create-snapshot"
    bless --mount "$MNT" --setBoot --create-snapshot && return 0
    say "bless --setBoot failed; retrying with a plain --create-snapshot"
    debug "bless --mount $MNT --create-snapshot"
    bless --mount "$MNT" --create-snapshot && return 0
    return 1
}
if ! seal_snapshot; then
    say "error: could not seal a new snapshot -- Authenticated Root must be disabled" >&2
    exit 1
fi
snaps_after=$(diskutil apfs listSnapshots "$SYSTEM_DEV" 2>/dev/null | grep -c . || true)
if [[ "${snaps_before:-0}" -gt 0 && "${snaps_after:-0}" -gt 0 ]] \
   && [[ "$snaps_after" -le "$snaps_before" ]]; then
    say "warning: bless reported success but no new snapshot appeared on $SYSTEM_DEV" >&2
fi
debug "snapshots on $SYSTEM_DEV: $(diskutil apfs listSnapshots "$SYSTEM_DEV" 2>&1 | tr '\n' ';')"

write_state 1

if [[ "$enable" -eq 1 ]]; then
    say "re-enabled $changed job(s) [$scope]; new boot snapshot sealed -- reboot once to boot it"
else
    say "patched $changed job(s) [$scope]; new boot snapshot sealed -- reboot once to boot it"
fi
