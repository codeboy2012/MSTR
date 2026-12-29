#!/bin/bash
#
# MSTR installer -- one command, idempotent.
#
#     sudo bash install.sh [--debug] [--check] [--dry-run] [--version]
#                          [--help] [--list]
#                          [--global|--per-user|--user=<uid>] [--ask-mode]
#                          [--ios [--out=FILE|--print] [--lock|--removable]]
#                          [--ref=<tag>] [--allow-managed]
#
# One line, no clone needed (install.sh clones the repo to a temp dir first):
#     curl -L github.com/codeboy2012/MSTR/raw/main/install.sh | sudo bash
#
# Using MSTR clears Screen Time settings on this Mac and in iCloud, even on a
# family-managed account. The old settings and history do not come back.
#
# Does everything it can in one run: checks the two macOS prerequisites,
# installs or refreshes the patch script and the boot daemon, applies the patch
# if the running snapshot doesn't have it yet, and loads the daemon.
#
# What it deliberately does NOT do: turn SIP or Authenticated Root off, or
# reboot. csrutil only accepts those switches from Recovery OS, so the installer
# detects what is still on, prints the exact steps, and exits. It never reboots
# your Mac -- it tells you when a reboot is needed instead. The one exception is
# Setup Assistant (no real account yet, console user _mbsetupuser): there, the
# installer reboots once the new snapshot is sealed, so it boots it.
#
# On an interactive run it asks what to do: remove Screen Time on this Mac, or
# write the iPhone/iPad profile (removable or locked).
#
# With two or more real local accounts (Guest excluded) the default is
# per-account mode: the per-session services are disabled only for the account
# that ran this, through launchd's gui/<uid> overrides. No System-volume write,
# no snapshot, no reboot, and other accounts keep Screen Time. The two shared
# system daemons cannot be per-account and stay running. --global forces the
# sealed system-wide patch even with several accounts; --per-user forces
# per-account mode on a single-account Mac.
#
# In a clone, install.sh uses that clone as it is: it never pulls main, never
# fetches an update and never restarts itself on new code. To update from a
# release, run `bash update.sh` in the clone (not with sudo). update.sh
# verifies a signed release tag or the release tarball SHA-256 first, moves
# the clone to that verified tree, then runs this installer as root.
#
# Run from the one-line command, no clone exists yet: install.sh clones
# https://github.com/codeboy2012/MSTR.git (MSTR_REPO overrides it) into a temp
# dir, then runs itself from that clone with --ask-mode, reading answers from
# the terminal (/dev/tty; /dev/null when there is none). The output is kept in
# /tmp/mstr-install.log (MSTR_LOG overrides it), and the temp dir is removed
# when the run ends.
#
# Flags (all optional, none change what a plain run installs):
#   --no-pull  accepted for old scripts; install.sh never pulls or updates.
#   --scope=all  accepted for old scripts; Screen Time is the only scope.
#   --ask-mode  ask whether to switch off every account (system-wide) or only
#              this account (per-account) before the checks. The automatic
#              choice is the default, and the question is skipped when no
#              account exists yet (Setup Assistant).
#   --user=<uid>  per-account mode for that account, not the one that ran this
#              installer. The uid is the one `dscl . -list /Users UniqueID` prints.
#   --ref=<tag>  install exactly this tag: no pull, and refuse to run if the
#              clone is not already on it, so a known-good release is repeatable.
#   --allow-managed  continue on an MDM-enrolled Mac. Without it the installer
#              refuses: a school/employer owns that policy, not this account.
#   --list     print every service MSTR switches off (kind, label, name)
#              and exit. Read-only, no root needed.
#   --ios      write the iPhone/iPad configuration profile that switches Screen
#              Time off there (or with --print, print it). No root, no changes to
#              this Mac: the file is for another device.
#   --out=FILE where --ios writes the profile
#              (default: ~/Desktop/MSTR-iPhone-iPad.mobileconfig).
#   --lock     with --ios: the profile cannot be removed on the device.
#   --removable with --ios: Settings can remove the profile (the default).
#   --check    read-only readiness report, no changes. Exit 0 = already
#              applied, 1 = can be applied, 2 = blocked by a prerequisite.
#              Works without root.
#   --dry-run  read-only preview: list every planned service, file, boot
#              snapshot and reboot step, then stop. No root needed and nothing
#              is changed.
#   --version  print this clone's version and commit and exit. No root needed.
#   --debug    print everything that decides each step (raw csrutil, fdesetup,
#              diskutil output, plist values, file hashes, launchd state) plus a
#              shell trace of this script and the patch script. Goes to stderr.
#
# The version line on every run includes the git commit this clone is at, so a
# stale clone is visible instead of silently behaving like an older version.
#
# Exit codes: 0 = done (patched now or already patched), 1 = something failed.
# --check uses: 0 = already applied, 1 = can be applied, 2 = blocked.

set -euo pipefail

# --- one-line install --------------------------------------------------------
# Piped from curl (`curl -L .../install.sh | sudo bash`), this script has no
# clone next to it. Clone the repo to a temp dir and run install.sh from the
# clone, as a manual `git clone` would. A run inside a clone skips this block.
# MSTR_REPO and MSTR_LOG override the clone URL and the log path.
SELF="${BASH_SOURCE[0]:-}"
SRC_DIR=""
if [[ -n "$SELF" ]]; then
    SRC_DIR="$(cd "$(dirname "$SELF")" 2>/dev/null && pwd)" || SRC_DIR=""
fi
if [[ -z "$SRC_DIR" || ! -r "$SRC_DIR/lib/mstr-paths.sh" ]]; then
    repo_url="${MSTR_REPO:-https://github.com/codeboy2012/MSTR.git}"
    log="${MSTR_LOG:-/tmp/mstr-install.log}"
    d="$(mktemp -d "${TMPDIR:-/tmp}/mstr.XXXXXX")" || {
        echo "MSTR: could not create a temp dir" >&2
        exit 1
    }
    trap 'rm -rf "$d"' EXIT
    if ! command -v git >/dev/null 2>&1; then
        echo "MSTR: git is needed to clone $repo_url (install it with: xcode-select --install)" >&2
        exit 1
    fi
    echo "MSTR: cloning $repo_url" >&2
    if ! GIT_TERMINAL_PROMPT=0 git -c core.hooksPath=/dev/null clone --quiet --depth 1 "$repo_url" "$d/repo" </dev/null >&2; then
        echo "MSTR: could not clone $repo_url (is Git installed? try: xcode-select --install)" >&2
        exit 1
    fi
    installer="$d/repo/install.sh"
    if [[ ! -f "$installer" ]]; then
        echo "MSTR: the clone of $repo_url has no install.sh" >&2
        exit 1
    fi
    # stdin is the pipe (curl | bash), so the questions read the terminal.
    # With no terminal at all (a cron job, a closed session) use /dev/null.
    if { : </dev/tty; } 2>/dev/null; then input=/dev/tty; else input=/dev/null; fi
    set +e
    bash "$installer" --ask-mode "$@" <"$input" 2>&1 | tee "$log"
    rc=${PIPESTATUS[0]}
    set -e
    if [[ "$rc" -ne 0 ]]; then
        echo "MSTR: the installer stopped (exit $rc). Log: $log" >&2
    fi
    exit "$rc"
fi
MSTR_PATHS_SRC="$SRC_DIR/lib/mstr-paths.sh"
# shellcheck source=lib/mstr-paths.sh
. "$MSTR_PATHS_SRC"

VERSION="2.1.0"
# safe.directory only for this one path: as root, git otherwise refuses a
# user-owned repo with "dubious ownership" and the stamp would read "unknown".
COMMIT="$(git -c safe.directory="$SRC_DIR" -C "$SRC_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"

# The Setup Assistant path reboots once the new snapshot is sealed. Tests move
# the command and drop the delay so the sandbox never reboots this Mac.
REBOOT_CMD="${MSTR_REBOOT:-/sbin/reboot}"
REBOOT_DELAY="${MSTR_REBOOT_DELAY:-5}"

red()   { printf '\033[31m%s\033[0m\n' "$1"; }
green() { printf '\033[32m%s\033[0m\n' "$1"; }
blue()  { printf '\033[34m%s\033[0m\n' "$1"; }
dim()   { printf '\033[2m%s\033[0m\n' "$1"; }
plain() { printf '%s\n' "$1"; }

usage() {
    cat <<'EOF'
usage: sudo bash install.sh [options]

One line, no clone needed (clones the repo to a temp dir first):
  curl -L github.com/codeboy2012/MSTR/raw/main/install.sh | sudo bash

  --check                 read-only readiness report, no changes, no root
                          (exit 0 = applied, 1 = can be applied, 2 = blocked)
  --dry-run               preview services, files, snapshot and reboot;
                          no root, no changes
  --global                force system-wide mode (sealed System volume patch)
  --per-user              force per-account mode (this account only)
  --user=<uid>            per-account mode for that account
  --ask-mode              ask system-wide or this account before the checks
  --allow-managed         continue on an MDM-enrolled Mac
  --list                  print every service MSTR switches off, then exit
  --ios [--out=FILE]      write the iPhone/iPad Screen Time-off profile
                          (--print: to stdout; default removable; --lock:
                          Settings cannot remove it)
  --ref=<tag>             install exactly this tag; refuse if the clone differs
                          (checks the checkout only; update.sh verifies releases)
  --no-pull               accepted for old scripts; install.sh never pulls
  --debug                 print each decision and a shell trace to stderr
  --version               print version and commit, then exit
  -h, --help              show this help, then exit

On a terminal, with no action flag, install.sh asks:
  1) Remove Screen Time on this Mac
  2) Make an iPhone/iPad profile (removable in Settings)
  3) Make an iPhone/iPad profile that cannot be removed on the device
     (asks you to confirm first)

--scope=all is accepted for old scripts (Screen Time is the only scope).

Important: using MSTR clears Screen Time settings on your device and in iCloud,
even on a family-managed account. The old settings and history do not come
back.

What the iPhone/iPad profile does NOT do: blocking Screen Time on an iPhone or
iPad does not stop the device from being erased, and does not stop any other
action that asks for the Screen Time passcode. Those come from iCloud; MSTR
cannot stop them.

Exit codes: 0 = done, 1 = failed (--check: can be applied), 2 = blocked.
EOF
}

# ---------------------------------------------------------------------------
# 0. Options
# ---------------------------------------------------------------------------
debug=0
check_only=0
dry_run=0
show_version=0
list=0
allow_managed=0
ref=""
mode_request=""
global_request=0
user_request=""
ask_mode=0
ios_profile=0
ios_out=""
ios_lock=""
for arg in "$@"; do
    case "$arg" in
        -h|--help) usage; exit 0 ;;
        --debug)   debug=1 ;;
        --check)   check_only=1 ;;
        --dry-run) dry_run=1 ;;
        --version) show_version=1 ;;
        --no-pull) ;;   # old scripts pass this; MSTR never pulls in install.sh
        --list)    list=1 ;;
        --ios)     ios_profile=1 ;;
        --print)   ios_out=print ;;
        --out=*)   ios_out=${arg#--out=} ;;
        --lock)    ios_lock=--lock ;;
        --removable) ios_lock=--removable ;;
        --global)  mode_request=global; global_request=1 ;;
        --per-user) mode_request=user ;;
        --user=*)  mode_request=user; user_request=${arg#--user=} ;;
        --ask-mode) ask_mode=1 ;;
        --allow-managed) allow_managed=1 ;;
        --ref=*)   ref=${arg#--ref=} ;;
        --scope=*) if [[ "${arg#--scope=}" != all ]]; then
                       red "Invalid scope: ${arg#--scope=} (Screen Time is the only scope now)"
                       exit 1
                   fi ;;
        --manual|--manual=*|--jobs=*|--ui)
            red "$arg was removed: MSTR now only removes Screen Time and writes the iPhone/iPad profile."
            exit 1 ;;
        *)
            red "Unknown option: $arg"
            usage >&2
            exit 1
            ;;
    esac
done
if [[ -n "$user_request" && ! "$user_request" =~ ^[0-9]+$ ]]; then
    red "Invalid --user value: $user_request (use the account's numeric uid)"
    exit 2
fi
# --global (every account) and --user=<uid> (one account) are opposites.
if [[ -n "$user_request" && "$global_request" -eq 1 ]]; then
    red "--global and --user=<uid> cannot be used together"
    exit 2
fi
# --ref pins a checkout, and refuses to run when the clone is somewhere else,
# so "the version that worked" can be reproduced. It does not verify the tag;
# update.sh does that before moving a clone to a release.
if [[ -n "$ref" ]]; then
    want=$(git -c safe.directory="$SRC_DIR" -C "$SRC_DIR" rev-parse --verify "${ref}^{commit}" 2>/dev/null || true)
    have=$(git -c safe.directory="$SRC_DIR" -C "$SRC_DIR" rev-parse HEAD 2>/dev/null || true)
    if [[ -z "$want" ]]; then
        red "  [fail] unknown ref: $ref"
        dim   "         tags in this clone: $(git -c safe.directory="$SRC_DIR" -C "$SRC_DIR" tag -l | tr '\n' ' ')"
        exit 1
    fi
        if [[ "$want" != "$have" ]]; then
        red "  [fail] this clone is at $COMMIT, not $ref"
        dim "         use a clone checked out at $ref, or verify and update with:"
        dim "         bash update.sh --tag=$ref"
        exit 1
    fi
    green "  [ok] pinned to $ref ($COMMIT)"
fi

debug() { # magenta, stderr, always exits 0 so set -e never sees it
    [[ "$debug" -eq 1 ]] && printf '\033[35m[debug]\033[0m %s\n' "$*" >&2
    return 0
}

# On a terminal with no action flag: ask what to do. Options 2 and 3 write the
# iPhone/iPad profile and exit; they need no root.
choose_action() {
    local answer
    echo
    echo "MSTR -- what do you want to do?"
    echo "  1) Remove Screen Time on this Mac"
    echo "  2) Make an iPhone/iPad profile (removable in Settings)"
    echo "  3) Make an iPhone/iPad profile that cannot be removed on the device"
    printf 'Choose 1-3 [1]: '
    read -r answer || answer=""
    case "${answer:-1}" in
        1) ;;
        2) ios_profile=1; ios_lock=--removable ;;
        3)
            echo
            echo "  A locked profile cannot be removed in Settings."
            echo "  To take it off you need Apple Configurator from the Mac that"
            echo "  supervised the device, or you must erase the device."
            printf 'Type yes to continue: '
            read -r answer || answer=""
            if [[ "$answer" != yes ]]; then
                red "Cancelled -- nothing was changed."
                exit 1
            fi
            ios_profile=1; ios_lock=--lock ;;
        *) red "Unrecognised choice, nothing was changed."; exit 1 ;;
    esac
    echo
}

# --ask-mode: lets you pick between the sealed system-wide patch and
# per-account mode (the one-line path passes this flag). The automatic choice
# is the default; with no real account yet (Setup Assistant) there is nothing
# per-account to patch, so the question is skipped.
choose_mode() {
    local def answer
    if [[ "$real_user_count" -eq 0 ]]; then return 0; fi
    if [[ "$mode" == user ]]; then def=2; else def=1; fi
    echo
    echo "Switch Screen Time off for:"
    printf '  1) Every account (system-wide)%s\n' "$( [[ "$def" == 1 ]] && printf '  (current)' )"
    printf '  2) This account only (your profile)%s\n' "$( [[ "$def" == 2 ]] && printf '  (current)' )"
    printf 'Choose 1-2 [%s]: ' "$def"
    read -r answer || answer=""
    case "${answer:-$def}" in
        1) mode=global ;;
        2) mode=user ;;
        *) red "Unrecognised choice, keeping $(mode_label)." ;;
    esac
    echo
    if [[ "$mode" == user && ( -z "$target_uid" || "$target_uid" -lt 501 ) ]]; then
        red "  [fail] per-account mode needs a real local account; choose 1 for system-wide"
        exit 2
    fi
}

# Shown before installing: using MSTR clears Screen Time settings locally and
# in iCloud. The key warning is bold + underlined so it can't be skimmed past,
# and nothing is installed until the user types yes.
acknowledge() {
    local answer
    echo
    printf '  !!  \033[1;4mUsing MSTR CLEARS Screen Time settings on your device and\033[0m\n'
    printf '  !!  \033[1;4min iCloud, even on a family-managed account. The old\033[0m\n'
    printf '  !!  \033[1;4mScreen Time settings and history do not come back.\033[0m\n'
    echo "  !!"
    echo "  !!  Nothing on this Mac will report to Screen Time or to iCloud family"
    echo "  !!  services any more: no usage, no reports."
    echo "  !!"
    echo "  !!  It is your Mac and your account, so it is your call -- but we are"
    echo "  !!  not responsible for what you or anyone else does with that account,"
    echo "  !!  a family group or a device afterwards. Continuing means you accept"
    echo "  !!  whatever may or may not happen as a result."
    echo
    if [[ ! -t 0 ]]; then
        dim "  [..] no terminal to ask on; continuing on your behalf"
        return 0
    fi
    printf 'Type yes to continue: '
    read -r answer || answer=""
    if [[ "$answer" != "yes" ]]; then
        red "Cancelled -- nothing was changed."
        exit 1
    fi
}

mode_label() {
    if [[ "$mode" == user ]]; then
        echo "per-account ($me only)"
    else
        echo "system-wide (every account)"
    fi
}

# Other real local accounts: the patch is system-wide, so a second person on
# this Mac loses Screen Time too. A warning, never a blocker.
other_users() {
    # Run through an elevation helper, the effective user is root and there may
    # be no SUDO_USER: the person who asked is whoever owns the console (or is
    # SUDO_USER). None of those, and no system account, is "another account".
    local me others
    me="${SUDO_USER:-$(stat -f '%Su' /dev/console 2>/dev/null || id -un)}"
    others="$(id -un) ${SUDO_USER:-} root daemon nobody"
    dscl . -list /Users UniqueID 2>/dev/null \
        | awk -v me="$me" -v others="$others" 'BEGIN { n = split(others, skip, " ") }
            $2 >= 501 && $2 < 65534 && $1 != me && $1 !~ /^_/ {
                for (i = 1; i <= n; i++) if ($1 == skip[i]) next
                print $1
            }'
}
# Every real interactive account. Guest is UID 201 and system accounts start
# with _, so neither is counted. Two or more means one person's install should
# not take Screen Time from the others.
real_users() {
    dscl . -list /Users UniqueID 2>/dev/null \
        | awk '$2 >= 501 && $2 < 65534 && $1 !~ /^_/ && $1 != "Guest" { print $1 }'
}
uid_for() { id -u "$1" 2>/dev/null || true; }

multiuser_notice() {
    local others
    if [[ "$mode" == user ]]; then
        dim "  [..] $real_user_count account$( [[ "$real_user_count" -ne 1 ]] && echo s ) on this Mac: per-account mode"
        if [[ "$real_user_count" -eq 1 ]]; then
            dim "       Only $me is affected; this Mac has no other real accounts."
        else
            dim "       Only $me is affected; other accounts keep Screen Time."
        fi
        dim "       Shared system daemons stay running: they cannot be per-account."
        return 0
    fi
    others=$(other_users | tr '\n' ' ' | sed 's/ *$//')
    [[ -n "$others" ]] || return 1
    dim "  [..] other accounts on this Mac: $others"
    dim "       The patch is system-wide: they lose Screen Time too."
    return 0
}

# Per-account mode leaves the shared system daemons running. The patch library
# owns the wording; this only formats its --gap output.
per_account_gap() {
    local gaps line
    [[ "$mode" == user ]] || return 0
    gaps=$(bash "$SRC_DIR/lib/disable-screentime.sh" --gap 2>/dev/null) || return 0
    [[ -n "$gaps" ]] || return 0
    plain "  Per-account gap: these shared system daemons stay running."
    while IFS= read -r line; do
        [[ -n "$line" ]] && plain "    $line"
    done <<<"$gaps"
    plain "    MSTR cannot switch these daemons off for one account."
}

# label -> "kind<TAB>plist name" from the catalogue, for the System-volume
# files a system-wide patch would edit. Own variables only.
catalogue_plist() {
    # shellcheck disable=SC2034 # the other values come from the sourced patch file
    local want="$1" f LABEL="" KIND="" TITLE="" BUNDLE="" EXEC="" SIMPLE="" DETAIL="" PLIST=""
    for f in "$SRC_DIR/patches"/*.patch; do
        [[ -f "$f" ]] || continue
        # shellcheck disable=SC1090
        . "$f" >/dev/null 2>&1 || continue
        if [[ "$LABEL" == "$want" ]]; then
            printf '%s\t%s\n' "$KIND" "${PLIST:-$LABEL}"
            return 0
        fi
    done
    return 1
}

print_system_plists() {   # labels...
    local labels="$1" label map kind pname
    while IFS= read -r label; do
        [[ -n "$label" ]] || continue
        if map=$(catalogue_plist "$label"); then
            kind=${map%%$'\t'*}
            pname=${map#*$'\t'}
            if [[ "$kind" == daemon ]]; then
                printf '    /System/Library/LaunchDaemons/%s.plist\n' "$pname"
            else
                printf '    /System/Library/LaunchAgents/%s.plist\n' "$pname"
            fi
        fi
    done <<<"$labels"
}

plan_file_action() {   # src dest -> install|update|unchanged
    if [[ -f "$2" ]]; then
        if cmp -s "$1" "$2"; then printf 'unchanged'; else printf 'update'; fi
    else
        printf 'install'
    fi
}

print_file_change() {   # action path [note]
    printf '  %-10s %s' "$1" "$2"
    [[ -n "${3:-}" ]] && printf ' (%s)' "$3"
    printf '\n'
}

# --dry-run: show the plan a real run would follow, without changing anything.
# Uses the same catalogue and live state as the real run, so it needs no root.
do_install_dry_run() {
    local status_args status_rows kind label title
    local present disabled action
    local selected_count=0 shared_count=0
    local present_ok=0 need=0 patched=0 pending=0
    local blocked=0 vol f dest want_plists="" all_plists="" uid u

    grep -q '^pending=1' "$STATE_FILE" 2>/dev/null && pending=1

    status_args=(--status --global)
    if [[ "$mode" == user ]]; then status_args=(--status --user="$target_uid"); fi
    if ! status_rows=$(bash "$SRC_DIR/lib/disable-screentime.sh" "${status_args[@]}" 2>/dev/null) \
       || [[ -z "$status_rows" ]]; then
        red "  [fail] could not read the service plan from $SRC_DIR/lib/disable-screentime.sh"
        exit 1
    fi

    while IFS=$'\t' read -r kind label title _ _ _ _ present disabled _; do
        [[ -n "$label" ]] || continue
        selected_count=$((selected_count + 1))
        if [[ "$present" == 1 && ( "$mode" == global || "$kind" == agent ) ]]; then
            present_ok=$((present_ok + 1))
            if [[ "$mode" == global ]]; then all_plists="$all_plists$label"$'\n'; fi
            if [[ "$disabled" != 1 ]]; then
                need=1
                if [[ "$mode" == global ]]; then want_plists="$want_plists$label"$'\n'; fi
            fi
        fi
    done <<<"$status_rows"
    if [[ "$selected_count" -eq 0 ]]; then
        red "  [fail] no Screen Time services found"
        exit 1
    fi
    [[ "$present_ok" -gt 0 && "$need" -eq 0 ]] && patched=1

    blue "==> Dry run -- nothing will be changed"
    echo
    printf 'MSTR installer %s (commit %s)\n' "$VERSION" "$COMMIT"
    printf '  macOS %s (%s)\n' "$os_version" "$(uname -m)"
    printf '  scope: Screen Time (12 services)\n'
    printf '  mode: %s\n\n' "$(mode_label)"

    printf 'Readiness\n'
    if [[ "$os_major" -ge 11 ]]; then
        green "  [ok] macOS version supported"
    else
        red "  [blocked] macOS $os_version is too old (needs 11 or later)"
        blocked=$((blocked + 1))
    fi
    if [[ "$sip_ok" -eq 1 ]]; then
        green "  [ok] SIP filesystem protections: disabled"
    else
        red "  [blocked] SIP filesystem protections are still on"
        blocked=$((blocked + 1))
    fi
    if [[ "$mode" == user ]]; then
        dim "  [ok] Authenticated Root and FileVault: not needed (no System volume write)"
    else
        if [[ "$arv_ok" -eq 1 ]]; then
            green "  [ok] Authenticated Root: disabled"
        else
            red "  [blocked] Authenticated Root is still enabled"
            blocked=$((blocked + 1))
        fi
        if [[ "$fv_off" -eq 1 ]]; then
            green "  [ok] FileVault: off"
        else
            red "  [blocked] FileVault: on"
            blocked=$((blocked + 1))
        fi
    fi
    if [[ "$managed" -eq 1 && "$allow_managed" -eq 0 ]]; then
        red "  [blocked] this Mac is enrolled with an MDM server (use --allow-managed to continue on purpose)"
        blocked=$((blocked + 1))
    elif [[ "$managed" -eq 1 ]]; then
        dim "  [ok] managed Mac: allowed because --allow-managed was given"
    else
        green "  [ok] not managed by an MDM server"
    fi
    if [[ "${dry_guard_blocked:-0}" -eq 1 ]]; then
        red "  [blocked] this Mac is already patched system-wide; per-account mode cannot undo that"
        blocked=$((blocked + 1))
    fi
    if [[ "$present_ok" -eq 0 ]]; then
        red "  [blocked] no selected Screen Time jobs found in the running snapshot"
        blocked=$((blocked + 1))
    fi
    if [[ "$blocked" -gt 0 ]]; then
        red "  Fix the blocked lines above before a real run."
        dim "  The plan below shows what a real run would do after you fix them."
    else
        green "  All checks passed."
    fi

    printf '\nServices (%s in plan)\n' "$selected_count"
    while IFS=$'\t' read -r kind label title _ _ _ _ present disabled _; do
        [[ -n "$label" ]] || continue
        if [[ "$present" != 1 ]]; then
            action="not present"
        elif [[ "$mode" == user && "$kind" == daemon ]]; then
            action="shared, stays on"
            shared_count=$((shared_count + 1))
        elif [[ "$disabled" == 1 ]]; then
            action="already off"
        else
            action="switch off"
        fi
        printf '  %-16s %-34s %s\n' "$action" "$label" "$title"
    done <<<"$status_rows"
    if [[ "$mode" == user && "$shared_count" -gt 0 ]]; then
        printf '\n'
        per_account_gap
    fi

    printf '\nFiles\n'
    print_file_change "$(plan_file_action "$SRC_DIR/lib/mstr-paths.sh" "$PATHS_DEST")" "$PATHS_DEST"
    print_file_change "$(plan_file_action "$SRC_DIR/lib/disable-screentime.sh" "$SCRIPT_DEST")" "$SCRIPT_DEST"
    if [[ "$mode" == user ]]; then
        print_file_change "$(plan_file_action "$SRC_DIR/lib/disable-screentime-login.sh" "$LOGIN_SCRIPT_DEST")" "$LOGIN_SCRIPT_DEST"
        print_file_change "$(plan_file_action "$SRC_DIR/lib/com.disable-screentime.user.plist" "$USER_AGENT_DEST")" "$USER_AGENT_DEST"
        [[ -e "$DAEMON_DEST" ]] && print_file_change remove "$DAEMON_DEST"
    else
        print_file_change "$(plan_file_action "$SRC_DIR/lib/com.disable-screentime.plist" "$DAEMON_DEST")" "$DAEMON_DEST"
        [[ -e "$USER_AGENT_DEST" ]] && print_file_change remove "$USER_AGENT_DEST"
        [[ -e "$LOGIN_SCRIPT_DEST" ]] && print_file_change remove "$LOGIN_SCRIPT_DEST"
    fi
    print_file_change "$(plan_file_action "$SRC_DIR/bin/mstr" "$MSTR_BIN")" "$MSTR_BIN"
    print_file_change "$(plan_file_action "$SRC_DIR/lib/mstr-ios.sh" "$IOS_DEST")" "$IOS_DEST"
    for f in "$SRC_DIR/patches"/*.patch; do
        [[ -f "$f" ]] || continue
        dest="$PATCHES_DEST/$(basename "$f")"
        print_file_change "$(plan_file_action "$f" "$dest")" "$dest"
    done
    for f in "$PATCHES_DEST"/*.patch; do
        [[ -f "$f" ]] || continue
        [[ -f "$SRC_DIR/patches/$(basename "$f")" ]] || print_file_change remove "$f"
    done
    if [[ "$(cat "$MODE_FILE" 2>/dev/null)" == "$mode" ]]; then
        print_file_change unchanged "$MODE_FILE"
    else
        print_file_change write "$MODE_FILE"
    fi
    if [[ "$mode" == user ]]; then
        if [[ "$(cat "$UID_FILE" 2>/dev/null)" == "$target_uid" ]]; then
            print_file_change unchanged "$UID_FILE"
        else
            print_file_change write "$UID_FILE"
        fi
    elif [[ -e "$UID_FILE" ]]; then
        print_file_change remove "$UID_FILE"
    fi
    if [[ "$present_ok" -eq 0 ]]; then
        printf '  %-10s %s\n' "none" "$ORIG_FILE and $STATE_FILE (a real run would stop before patching)"
    else
        if [[ "$mode" == global && ( "$need" -eq 1 || "$pending" -eq 1 ) ]]; then
            print_file_change write "$ORIG_FILE" "original Disabled values, if not recorded"
        fi
        if [[ "$mode" == user ]]; then
            print_file_change write "$STATE_FILE" "pending=0"
        elif [[ "$patched" -eq 1 && "$pending" -eq 0 ]]; then
            print_file_change write "$STATE_FILE" "pending=0"
        elif [[ "$need" -eq 1 ]]; then
            print_file_change write "$STATE_FILE" "pending=1"
        else
            print_file_change write "$STATE_FILE" "pending=0 or 1 after the volume check"
        fi
    fi
    if [[ "$mode" == global && "$present_ok" -gt 0 \
          && ( "$need" -eq 1 || "$pending" -eq 1 ) ]]; then
        print_file_change rotate "/var/log/disable-screentime.log" "only if over 256 KiB"
    fi

    printf '\nlaunchd\n'
    if [[ "$mode" == user ]]; then
        printf '  %-10s system/%s (if loaded)\n' "bootout" "$DAEMON_LABEL"
        printf '  %-10s gui/%s/%s\n' "enable" "$target_uid" "$USER_AGENT_LABEL"
        printf '  %-10s gui/%s %s\n' "bootstrap" "$target_uid" "$USER_AGENT_DEST"
    else
        if [[ "$old_mode" == user && -n "$old_uid" ]]; then
            printf '  %-10s gui/%s per-account overrides (previous install)\n' \
                "re-enable" "$old_uid"
        fi
        printf '  %-10s system/%s\n' "enable" "$DAEMON_LABEL"
        printf '  %-10s system/%s (if loaded)\n' "bootout" "$DAEMON_LABEL"
        printf '  %-10s system %s\n' "bootstrap" "$DAEMON_DEST"
        for u in $real_user_list; do
            uid=$(uid_for "$u")
            printf '  %-10s gui/%s/%s (if loaded)\n' "bootout" "$uid" "$USER_AGENT_LABEL"
        done
    fi

    printf '\nBoot snapshot\n'
    if [[ "$mode" == user ]]; then
        printf '  none: per-account mode writes no System volume files and seals no snapshot.\n'
    elif [[ "$present_ok" -eq 0 ]]; then
        printf '  none: a real run would stop because there are no selected jobs.\n'
    elif [[ "$patched" -eq 1 && "$pending" -eq 0 ]]; then
        printf '  none: the running snapshot already has the patch.\n'
    elif [[ "$patched" -eq 1 && "$pending" -eq 1 ]]; then
        printf '  check the System volume; if it already matches, clear the pending reboot.\n'
        printf '  If not, patch it and seal a new boot snapshot.\n'
        if [[ -n "$all_plists" ]]; then
            printf '  System volume files to check:\n'
            print_system_plists "$all_plists"
        fi
    elif [[ "$pending" -eq 1 ]]; then
        printf '  check the System volume; a sealed snapshot is already waiting for a reboot.\n'
        printf '  If the volume matches, no new snapshot is needed; if not, patch it and seal one.\n'
        if [[ -n "$all_plists" ]]; then
            printf '  System volume files to check:\n'
            print_system_plists "$all_plists"
        fi
    else
        if [[ -n "$want_plists" ]]; then
            printf '  System volume files to set Disabled=true:\n'
            print_system_plists "$want_plists"
        fi
        vol=$(bash "$SRC_DIR/lib/disable-screentime.sh" --print-volume 2>/dev/null || true)
        if [[ -n "$vol" ]]; then
            printf '  mount the System volume (%s) read-write, patch these files, then seal a new boot snapshot.\n' "$vol"
        else
            printf '  mount the booted System volume read-write, patch these files, then seal a new boot snapshot.\n'
        fi
    fi

    printf '\nReboot\n'
    if [[ "$mode" == user ]]; then
        printf '  none: per-account mode needs no reboot.\n'
    elif [[ "$present_ok" -eq 0 ]]; then
        printf '  none: the real run would stop before patching.\n'
    elif [[ "$patched" -eq 1 && "$pending" -eq 0 ]]; then
        printf '  none: the running snapshot is already patched.\n'
    elif [[ "$patched" -eq 1 && "$pending" -eq 1 ]]; then
        printf '  one reboot is already pending. A real run checks the System volume:\n'
        printf '  it clears the pending reboot if the volume matches, or seals one more snapshot.\n'
    elif [[ "$setup_session" -eq 1 ]]; then
        printf '  Setup Assistant: one automatic reboot after sealing the new snapshot.\n'
    else
        printf '  one reboot required after sealing the new snapshot. The installer will not reboot for you.\n'
    fi
    echo
    dim "Nothing was changed. Drop --dry-run to do it."
}

if [[ "$debug" -eq 1 ]]; then
    PS4='+ ${BASH_SOURCE##*/}:${LINENO}: '
    set -x
fi
debug "args=[$*] version=$VERSION commit=$COMMIT shell=$BASH_VERSION uid=$(id -u) src=$SRC_DIR"

if [[ "$show_version" -eq 1 ]]; then
    plain "MSTR installer $VERSION (commit $COMMIT)"
    plain "source: $SRC_DIR"
    exit 0
fi

# A plain interactive run with no action flag asks what to do.
if [[ "$ios_profile" -eq 0 && "$check_only" -eq 0 && "$dry_run" -eq 0 && "$list" -eq 0 \
      && -z "$mode_request" && -z "$ref" && -t 0 ]]; then
    choose_action
fi

# --ios: the profile is for an iPhone or iPad, not for this Mac, so this path
# never pulls, never asks for root and changes nothing here.
if [[ "$ios_profile" -eq 1 ]]; then
    ios_args=()
    case "$ios_out" in
        print) ios_args+=("--print") ;;
        "")    ;;
        *)     ios_args+=("--out=$ios_out") ;;
    esac
    [[ -n "$ios_lock" ]] && ios_args+=("$ios_lock")
    if [[ ${#ios_args[@]} -gt 0 ]]; then
        bash "$SRC_DIR/lib/mstr-ios.sh" "${ios_args[@]}"
    else
        bash "$SRC_DIR/lib/mstr-ios.sh"
    fi
    exit $?
fi

# ---------------------------------------------------------------------------
# State read once, no root needed (also used by --check)
# ---------------------------------------------------------------------------
os_version=$(sw_vers -productVersion)
os_major=${os_version%%.*}
debug "os=$(sw_vers -productName) $os_version build=$(sw_vers -buildVersion) arch=$(uname -m)"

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

fv_off=1
fdesetup status 2>/dev/null | grep -q 'FileVault is Off' || fv_off=0
debug "fdesetup status -> $(fdesetup status 2>&1 | tr '\n' ';')"
debug "boot volume: $(mount | awk '$3 == "/"')"

# A Mac enrolled by a school or employer is not this account's to re-configure:
# MSTR would be fighting the organization's policy and can break enrolment.
managed=0
enrollment="$(profiles status -type enrollment 2>/dev/null || true)"
grep -qi 'MDM enrollment:[[:space:]]*Yes' <<<"$enrollment" && managed=1
debug "profiles status: $(tr '\n' ';' <<<"$enrollment") | managed=$managed"

# --check is a report about what is installed: honour the recorded mode there
# rather than recomputing it from the current account count.
if [[ -z "$mode_request" && "$check_only" -eq 1 && -r "$MODE_FILE" ]]; then
    saved_mode=$(tr -d '[:space:]' < "$MODE_FILE" 2>/dev/null || true)
    case "$saved_mode" in user|global) mode_request=$saved_mode ;; esac
fi

# Which account ran this, and how many real ones exist. Two or more defaults to
# per-account mode: the sealed patch would otherwise take Screen Time from
# people who never asked for it. --global and --per-user override the default.
me="${SUDO_USER:-$(stat -f '%Su' /dev/console 2>/dev/null || id -un)}"
case "$me" in ""|root|loginwindow) me="$(id -un)" ;; esac
target_uid="$(uid_for "$me")"
# --user=<uid>: act on that account instead of the one that ran this installer.
if [[ -n "$user_request" ]]; then
    target_uid="$user_request"
    me="$(dscl . -list /Users UniqueID 2>/dev/null | awk -v u="$user_request" '$2 == u { print $1; exit }')"
    if [[ -z "$me" || "$target_uid" -lt 501 || "$target_uid" -ge 65534 || "$me" == Guest ]]; then
        red "  [fail] --user=$user_request is not a real local account"
        dim "         list uids with: dscl . -list /Users UniqueID"
        exit 2
    fi
fi
real_user_list="$(real_users | tr '\n' ' ' | sed 's/ *$//')"
real_user_count=$(real_users | grep -c . || true)
if [[ "$mode_request" == global ]]; then
    mode=global
elif [[ "$mode_request" == user ]]; then
    mode=user
elif [[ "$real_user_count" -ge 2 ]]; then
    mode=user
else
    mode=global
fi
if [[ "$mode" == user && ( -z "$target_uid" || "$target_uid" -lt 501 ) ]]; then
    red "  [fail] per-account mode needs the account that ran this, and '$me' is not one"
    dim "         use --global to patch every account instead"
    exit 2
fi

# The mode that was installed before this run, before anything is rewritten.
old_mode=""
[[ -r "$MODE_FILE" ]] && old_mode=$(tr -d '[:space:]' < "$MODE_FILE" 2>/dev/null || true)
old_uid=""
[[ -r "$UID_FILE" ]] && old_uid=$(tr -dc '0-9' < "$UID_FILE" 2>/dev/null || true)

# Switching from the sealed patch to per-account cannot be done by this run:
# the volume patch already affects every account until it is undone. It runs
# before and after choose_mode: the default can be system-wide and the prompt
# can then switch to per-account. A dry run reports it as a blocker instead.
dry_guard_blocked=0
system_wide_guard() {
    if [[ "$mode" == user ]] \
       && bash "$SRC_DIR/lib/disable-screentime.sh" --global --check >/dev/null 2>&1; then
        if [[ "$dry_run" -eq 1 ]]; then
            dry_guard_blocked=1
            return 0
        fi
        red "  [fail] this Mac is already patched system-wide, so other accounts are affected"
        dim "         Per-account mode cannot undo that. Run: sudo bash uninstall.sh"
        dim "         reboot, then run this installer again."
        exit 1
    fi
}
system_wide_guard

# Setup Assistant has no real local account yet and its Terminal runs as
# _mbsetupuser. That is the one place the installer reboots by itself, so the
# freshly sealed snapshot boots straight away.
setup_session=0
if [[ "$real_user_count" -eq 0 ]]; then
    if [[ "$(stat -f '%Su' /dev/console 2>/dev/null || true)" == "_mbsetupuser" ]] \
       || pgrep -qf "Setup Assistant.app"; then
        setup_session=1
    fi
fi
debug "accounts: [$real_user_list] count=$real_user_count me=$me uid=$target_uid mode=$mode setup_session=$setup_session"

# --list: the catalogue the patch files describe, one service per line. This is
# also what README's table shows.
if [[ "$list" -eq 1 ]]; then
    printf '%-7s %-34s %s\n' KIND LABEL "WHAT IT IS"
    bash "$SRC_DIR/lib/disable-screentime.sh" --list \
        | awk -F'\t' '{printf "%-7s %-34s %s\n", $1, $2, $3}'
    exit 0
fi

# ---------------------------------------------------------------------------
# --check: read-only readiness report, no changes, no root needed
# ---------------------------------------------------------------------------
if [[ "$check_only" -eq 1 ]]; then
    result=1
    printf 'MSTR installer %s (commit %s)\n' "$VERSION" "$COMMIT"
    echo "  macOS $os_version ($(uname -m))"
    echo "  scope: Screen Time (12 services)"
    echo "  mode: $(mode_label)"

    if [[ "$os_major" -ge 11 ]]; then
        green "  [ok] macOS version supported"
    else
        red "  [!!] macOS $os_version is too old (this needs 11 or later)"
        result=2
    fi
    if [[ "$sip_ok" -eq 1 ]]; then
        green "  [ok] SIP filesystem protections: disabled"
    else
        red "  [!!] SIP is still protecting the System volume"
        result=2
    fi
    if [[ "$mode" == user ]]; then
        dim "  [ok] Authenticated Root and FileVault: not needed (no volume write)"
    else
        if [[ "$arv_ok" -eq 1 ]]; then
            green "  [ok] Authenticated Root: disabled"
        else
            red "  [!!] Authenticated Root is still enabled"
            result=2
        fi
        if [[ "$fv_off" -eq 1 ]]; then
            green "  [ok] FileVault: off"
        else
            red "  [!!] FileVault: on -- Authenticated Root cannot be disabled until it is off"
            result=2
        fi
    fi
    if [[ "$managed" -eq 1 && "$allow_managed" -eq 0 ]]; then
        red "  [!!] this Mac is enrolled with an MDM server (school/employer policy)"
        dim "         MSTR refuses unless --allow-managed is passed on purpose."
        result=2
    elif [[ "$managed" -eq 1 ]]; then
        dim "  [ok] managed Mac: allowed because --allow-managed was given"
    else
        green "  [ok] not managed by an MDM server"
    fi
    multiuser_notice || true
    if [[ "$mode" == user ]]; then
        echo
        per_account_gap
    fi

    # Ask this clone's patch script; it reads the live system and changes nothing.
    if [[ "$mode" == user ]]; then
        if bash "$SRC_DIR/lib/disable-screentime.sh" --user="$target_uid" --check >/dev/null 2>&1; then
            patched=1
            green "  [ok] patch: off for $me"
        else
            patched=0
            dim   "  [..] patch: still on for $me"
        fi
    elif bash "$SRC_DIR/lib/disable-screentime.sh" --global --check >/dev/null 2>&1; then
        patched=1
        green "  [ok] patch: applied in the running snapshot"
    else
        patched=0
        dim   "  [..] patch: not applied in the running snapshot"
    fi

    if [[ "$mode" == global ]] && [[ -f "$STATE_FILE" ]] && grep -q '^pending=1' "$STATE_FILE" 2>/dev/null; then
        if [[ "$patched" -eq 1 ]]; then
            dim   "  [..] sealed snapshot is running now (the reboot landed)"
        else
            red   "  [..] a sealed snapshot is waiting for a reboot"
            dim   "         Until then this session still runs the old snapshot."
        fi
    fi

    if [[ "$mode" == user ]]; then
        if [[ -f "$SCRIPT_DEST" && -f "$LOGIN_SCRIPT_DEST" && -f "$USER_AGENT_DEST" && -f "$PATHS_DEST" ]] \
           && cmp -s "$SRC_DIR/lib/disable-screentime.sh" "$SCRIPT_DEST" \
           && cmp -s "$SRC_DIR/lib/mstr-paths.sh" "$PATHS_DEST" \
           && cmp -s "$SRC_DIR/lib/disable-screentime-login.sh" "$LOGIN_SCRIPT_DEST" \
           && cmp -s "$SRC_DIR/lib/com.disable-screentime.user.plist" "$USER_AGENT_DEST"; then
            files_ok=1
            green "  [ok] installed files: identical to this clone"
        else
            files_ok=0
            dim   "  [..] installed files: missing or older than this clone"
        fi
        if [[ -f "$USER_AGENT_DEST" ]]; then
            daemon_ok=1
            green "  [ok] login agent: installed"
        else
            daemon_ok=0
            dim   "  [..] login agent: not installed"
        fi
    else
        if [[ -f "$SCRIPT_DEST" && -f "$DAEMON_DEST" && -f "$PATHS_DEST" ]] \
           && cmp -s "$SRC_DIR/lib/disable-screentime.sh" "$SCRIPT_DEST" \
           && cmp -s "$SRC_DIR/lib/mstr-paths.sh" "$PATHS_DEST" \
           && cmp -s "$SRC_DIR/lib/com.disable-screentime.plist" "$DAEMON_DEST"; then
            files_ok=1
            green "  [ok] installed files: identical to this clone"
        else
            files_ok=0
            dim   "  [..] installed files: missing or older than this clone"
        fi
        if launchctl print "system/$DAEMON_LABEL" >/dev/null 2>&1; then
            daemon_ok=1
            green "  [ok] daemon: loaded ($(launchctl print "system/$DAEMON_LABEL" 2>/dev/null | awk -F' = ' '/last exit code/{print $2; exit}'))"
        else
            daemon_ok=0
            dim   "  [..] daemon: not loaded"
        fi
    fi

    echo
    if [[ "$result" -eq 2 ]]; then
        red "Not applicable yet: fix the [!!] lines above, then run: sudo bash $0"
        echo "(exit 2)"
    elif [[ "$patched" -eq 1 && "$files_ok" -eq 1 && "$daemon_ok" -eq 1 ]]; then
        green "Already applied -- nothing to do."
        echo "(exit 0)"
        result=0
    else
        green "Can be applied."
        echo "Run: sudo bash $0"
        echo "(exit 1)"
    fi
    exit "$result"
fi

# ---------------------------------------------------------------------------
# --dry-run: read-only preview, no root needed
# ---------------------------------------------------------------------------
if [[ "$dry_run" -eq 1 ]]; then
    if [[ "$ask_mode" -eq 1 && -z "$mode_request" && -t 0 ]]; then
        choose_mode
        system_wide_guard
    fi
    do_install_dry_run
    exit 0
fi

# ---------------------------------------------------------------------------
# 1. Root
# ---------------------------------------------------------------------------
if [[ "$(id -u)" -ne 0 ]]; then
    red "Run as root: sudo bash $0"
    exit 1
fi

if [[ "$ask_mode" -eq 1 && "$check_only" -eq 0 && -z "$mode_request" && -t 0 ]]; then
    choose_mode
    system_wide_guard
fi

# ---------------------------------------------------------------------------
# 2. Prerequisites
# ---------------------------------------------------------------------------
dim  "MSTR installer $VERSION (commit $COMMIT)"
blue "==> Checking prerequisites"

# The sealed System volume starts at Big Sur. Anything older is a different
# mechanism entirely, so refuse rather than fail halfway through.
if [[ "$os_major" -lt 11 ]]; then
    red "  [fail] macOS $os_version is too old: this patch reseals the sealed System"
    red "         volume, which starts at Big Sur (11). macOS 15, 26 and 27 are supported."
    exit 1
fi

if [[ "$mode" == user ]]; then
    if [[ "$sip_ok" -eq 0 ]]; then
        red "  [fail] SIP filesystem protections are still on."
        cat <<'EOF'

  Per-account mode does not touch the System volume, so it needs no reboot and
  no Authenticated Root or FileVault change -- but launchd keeps its per-user
  overrides only with SIP off. With SIP on, macOS drops them at every boot.

  Shut down, hold the power button, choose Options. On Apple Silicon open
  Utilities > Startup Security Utility > Reduced Security first, then Terminal:
      csrutil disable
  That downgrades an Apple Silicon Mac to Permissive Security, which is what
  MSTR needs. Reboot back into macOS, then run this installer again.
EOF
        exit 1
    fi
    green "  [ok] SIP filesystem protections: disabled"
    dim  "  [..] Authenticated Root and FileVault: not needed, no volume write"
else
    if [[ "$sip_ok" -eq 0 || "$arv_ok" -eq 0 ]]; then
        [[ "$sip_ok" -eq 1 ]] || red "  [fail] SIP is still protecting the System volume."
        [[ "$arv_ok" -eq 1 ]] || red "  [fail] Authenticated Root is still enabled."

        if [[ "$fv_off" -eq 0 ]]; then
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
       Utilities > Startup Security Utility > Reduced Security first. That is
       only the starting point: `csrutil disable` below downgrades the Mac to
       Permissive Security, which is what MSTR needs. In Terminal:
           csrutil disable
           csrutil authenticated-root disable
    3. Reboot back into macOS, then run this installer again.
EOF
        exit 1
    fi
    green "  [ok] SIP filesystem protections: disabled"
    green "  [ok] Authenticated Root: disabled"
fi
dim  "  [..] macOS $os_version ($(uname -m)) ($(mode_label))"

if [[ "$managed" -eq 1 && "$allow_managed" -eq 0 ]]; then
    red "  [fail] this Mac is enrolled with an MDM server."
    plain "         A school or employer sets that policy; MSTR would be turning off"
    plain "         controls the organization owns, which can break enrolment."
    plain "         If the Mac is really yours and you accept that, re-run with:"
    dim   "           sudo bash install.sh --allow-managed"
    exit 1
fi
[[ "$managed" -eq 1 ]] && dim "  [..] managed Mac: continuing because --allow-managed was given"
multiuser_notice || true

if [[ "$mode" == user ]]; then
    echo
    per_account_gap
fi

acknowledge
dim "  [..] scope: Screen Time (12 services)"

# ---------------------------------------------------------------------------
# 3. Install / refresh the patch script and the daemon
# ---------------------------------------------------------------------------
blue "==> Installing patch script"
install -d -m 755 "$SCRIPTS_DIR"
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

install_file "$SRC_DIR/lib/mstr-paths.sh" "$PATHS_DEST" 755
install_file "$SRC_DIR/lib/disable-screentime.sh" "$SCRIPT_DEST" 755

if [[ "$mode" == user ]]; then
    # Nothing on the System volume is patched in this mode, so there is no boot
    # daemon: a login agent runs in every session and acts only for the chosen
    # account. The overrides themselves belong to launchd, not to MSTR.
    dim "  [..] per-account mode: no boot daemon, a login agent instead"
    launchctl bootout "system/$DAEMON_LABEL" >/dev/null 2>&1 || true
    rm -f "$DAEMON_DEST"
    install -d -m 755 "$LAUNCH_AGENTS_DIR"
    install_file "$SRC_DIR/lib/disable-screentime-login.sh" "$LOGIN_SCRIPT_DEST" 755
    install_file "$SRC_DIR/lib/com.disable-screentime.user.plist" "$USER_AGENT_DEST" 644
    # /Library/LaunchAgents loads at the next login anyway; starting it now
    # means the agent is registered for this session too (it is idempotent).
    launchctl enable "gui/$target_uid/$USER_AGENT_LABEL" >/dev/null 2>&1 || true
    launchctl bootstrap "gui/$target_uid" "$USER_AGENT_DEST" >/dev/null 2>&1 || true
else
    install_file "$SRC_DIR/lib/com.disable-screentime.plist" "$DAEMON_DEST" 644
    # Coming back from per-account mode: clear that account's overrides, or they
    # would keep Screen Time off for it after the system-wide patch is removed.
    if [[ "$old_mode" == user && -n "$old_uid" ]]; then
        dim "  [..] clearing per-account overrides from the previous install"
        bash "$SRC_DIR/lib/disable-screentime.sh" --user="$old_uid" \
            --enable >/dev/null 2>&1 || true
    fi
    for u in $real_user_list; do
        launchctl bootout "gui/$(uid_for "$u")/$USER_AGENT_LABEL" >/dev/null 2>&1 || true
    done
    rm -f "$USER_AGENT_DEST" "$LOGIN_SCRIPT_DEST"
fi

# The mstr command is installed too: after this it keeps working without the
# clone.
install -d -m 755 "$(dirname "$MSTR_BIN")"
install_file "$SRC_DIR/bin/mstr"        "$MSTR_BIN" 755
# Older versions shipped a terminal app, a pause helper and saved scope files.
# They are no longer used, so clear them when an old install is refreshed.
launchctl bootout "system/$LEGACY_RESUME_LABEL" >/dev/null 2>&1 || true
rm -f "$LEGACY_TUI_DEST" "$LEGACY_RESUME_PLIST"
rm -f "$LEGACY_SCOPE_FILE" "$LEGACY_JOBS_FILE" "$LEGACY_PAUSE_FILE"
# Standalone, so `mstr ios` keeps working when the clone is gone (the profile
# it writes is the only job; it needs nothing else from this repo).
install_file "$SRC_DIR/lib/mstr-ios.sh"  "$IOS_DEST" 755

# The patch records next to the script: the boot daemon reads them on every
# boot.
install -d -m 755 "$PATCHES_DEST"
patch_changed=0
for f in "$SRC_DIR/patches"/*.patch; do
    dest="$PATCHES_DEST/$(basename "$f")"
    if ! cmp -s "$f" "$dest"; then
        install -m 644 -o root -g wheel "$f" "$dest"
        patch_changed=$((patch_changed + 1))
    fi
done
for f in "$PATCHES_DEST"/*.patch; do
    [[ -f "$f" ]] || continue
    [[ -f "$SRC_DIR/patches/$(basename "$f")" ]] || rm -f "$f"
done
green "  [ok] $PATCHES_DEST ($(find "$SRC_DIR/patches" -maxdepth 1 -name '*.patch' -type f | wc -l | tr -d ' ') records, $patch_changed updated)"

# The library, the login agent and mstr read these to know which mode is on.
if [[ "$(cat "$MODE_FILE" 2>/dev/null)" == "$mode" ]]; then
    green "  [ok] mode remembered: $(mode_label)"
else
    printf '%s\n' "$mode" > "$MODE_FILE.tmp"
    chmod 644 "$MODE_FILE.tmp"
    chown root:wheel "$MODE_FILE.tmp"
    mv "$MODE_FILE.tmp" "$MODE_FILE"
    green "  [ok] mode saved: $(mode_label)"
fi
if [[ "$mode" == user ]]; then
    if [[ "$(cat "$UID_FILE" 2>/dev/null)" == "$target_uid" ]]; then
        green "  [ok] account remembered: $me (uid $target_uid)"
    else
        printf '%s\n' "$target_uid" > "$UID_FILE.tmp"
        chmod 644 "$UID_FILE.tmp"
        chown root:wheel "$UID_FILE.tmp"
        mv "$UID_FILE.tmp" "$UID_FILE"
        green "  [ok] account saved: $me (uid $target_uid)"
    fi
else
    rm -f "$UID_FILE"
fi
debug "after:  $(shasum -a 256 "$SCRIPT_DEST" "$DAEMON_DEST" 2>/dev/null | tr '\n' ' ' || true)"
debug "source: $(shasum -a 256 "$SRC_DIR/lib/disable-screentime.sh" "$SRC_DIR/lib/com.disable-screentime.plist" | tr '\n' ' ')"

# ---------------------------------------------------------------------------
# 4. Apply the patch. The running snapshot is checked first so the last thing
#    printed is an accurate answer to "do I need to reboot?".
# ---------------------------------------------------------------------------
blue "==> Applying patch ($(mode_label))"
# Ask the patch script itself, so this file holds no copy of the agent list and
# the two can never disagree about what "patched" means.
patched=1
if [[ "$mode" == user ]]; then
    bash "$SCRIPT_DEST" --user="$target_uid" --check >/dev/null 2>&1 || patched=0
    patch_args=(--user="$target_uid")
else
    bash "$SCRIPT_DEST" --global --check >/dev/null 2>&1 || patched=0
    patch_args=(--global)
fi
debug "--check says patched=$patched"

# Forward the debug flag so the plist writes, mount and bless are traced too.
patch_flag=""
[[ "$debug" -eq 1 ]] && patch_flag="--debug"
if ! MSTR_NO_GAP=1 bash "$SCRIPT_DEST" $patch_flag "${patch_args[@]}"; then
    red "  [fail] patching failed -- see the messages above"
    exit 1
fi

# ---------------------------------------------------------------------------
# 5. Load the daemon (re-applies the patch after macOS updates)
# ---------------------------------------------------------------------------
if [[ "$mode" == global ]]; then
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
else
    blue "==> Per-account agent"
    green "  [ok] $USER_AGENT_LABEL installed; it reruns at each login for $me"
fi

# ---------------------------------------------------------------------------
# 6. Report
# ---------------------------------------------------------------------------
echo
if [[ "$mode" == user ]]; then
    green "Done. Screen Time is off for $me only; other accounts are untouched."
    echo
    echo "  No reboot, and the System volume was not changed."
    dim  "  Shared system daemons keep running for every account."
    dim  "  The login agent reapplies this account's services at each login."
else
    if [[ "$patched" -eq 1 ]]; then
        green "Done. Screen Time is off and nothing needs rebooting."
    elif [[ "$setup_session" -eq 1 ]]; then
        green "Done. The patch is sealed into a new boot snapshot."
        echo
        blue "  Setup Assistant: rebooting in 5 seconds to boot it (Control-C to stay)."
    else
        green "Done. The patch is sealed into a new boot snapshot."
        echo
        echo "  >>>>>>>>>>>>>>>>>>>>>  REBOOT REQUIRED  <<<<<<<<<<<<<<<<<<<<<"
        echo "  One reboot, and it is up to you: save your work and restart when"
        echo "  convenient. This session still runs the old snapshot, so Screen"
        echo "  Time is only off after the restart. The installer will not reboot"
        echo "  your Mac for you."
    fi
fi
echo
# A macOS release can add or rename a job. Then the patch covers less than what
# was asked for while --check still calls the Mac done, so name what is left.
unknown_jobs="$(bash "$SCRIPT_DEST" --audit 2>/dev/null || true)"
if [[ -n "$unknown_jobs" ]]; then
    red "  [..] this macOS runs Screen Time jobs MSTR has no record of:"
    while IFS=$'\t' read -r unknown_label _; do
        [[ -n "$unknown_label" ]] && dim "       $unknown_label"
    done <<<"$unknown_jobs"
    red "       They are still running. Update MSTR for this macOS version."
    echo
fi
if [[ "$mode" == user ]]; then
    echo
    per_account_gap
    echo
    dim "From any terminal: mstr status, sudo mstr apply, mstr ios"
    dim "Keep SIP disabled: launchd keeps the per-account overrides only with SIP"
    dim "off, and macOS updates clear them until the next login re-applies them."
else
    dim "From any terminal: mstr status, sudo mstr apply, mstr ios"
    dim "Keep SIP and Authenticated Root disabled: the daemon needs them to re-apply"
    dim "the patch after macOS updates. After an update, Screen Time may be live for"
    dim "exactly one boot while the daemon re-seals; the next boot is clean."
fi
red "Important: MSTR clears Screen Time settings on this Mac and in iCloud,"
red "even on a family-managed account. It does not patch other Macs or devices."
dim "iPhone/iPad: mstr ios writes a profile for a supervised device (AirDrop it there)."
debug "finished with status 0"

# Setup Assistant only: reboot so the new, sealed snapshot is the one that
# boots. A normal install never gets here with setup_session=1.
if [[ "$setup_session" -eq 1 && "$mode" == global && "$patched" -eq 0 ]]; then
    sleep "$REBOOT_DELAY"
    sync
    read -r -a reboot_argv <<<"$REBOOT_CMD"
    "${reboot_argv[@]}"
fi
