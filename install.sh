#!/bin/bash
#
# MSTR installer -- one command, idempotent.
#
#     sudo bash install.sh [--debug] [--check] [--dry-run] [--version]
#                          [--help] [--scope=...] [--manual] [--jobs=...] [--list] [--ui]
#                          [--global|--per-user|--user=<uid>] [--ask-mode]
#                          [--ios [--out=FILE|--print] [--lock|--removable]]
#                          [--ref=<tag>] [--allow-managed]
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
# one-line installer reboots once the new snapshot is sealed, so it boots it.
#
# On an interactive run it asks what to disable -- Screen Time + Family
# Controls (default), Family Controls only, Screen Time only, Sign Out only,
# Everything, or Manual (one service at a time) -- and saves the answer, plus a
# manual selection, so the boot daemon re-applies the same choice after updates.
# Later runs reuse the saved choice instead of asking again.
#
# With two or more real local accounts (Guest excluded) the default is
# per-account mode: the per-session services are disabled only for the account
# that ran this, through launchd's gui/<uid> overrides. No System-volume write,
# no snapshot, no reboot, and other accounts keep Screen Time. The two shared
# system daemons cannot be per-account and stay running. --global forces the
# sealed system-wide patch even with several accounts; --per-user forces
# per-account mode on a single-account Mac.
#
# It uses this clone as it is: it never pulls main, never fetches an update and
# never restarts itself on new code. To update from a release, run
# `bash update.sh` in the clone (not with sudo). update.sh verifies a signed
# release tag or the release tarball SHA-256 first, moves the clone to that
# verified tree, then runs this installer as root.
#
# Flags (all optional, none change what a plain run installs):
#   --no-pull  accepted for old scripts; install.sh never pulls or updates.
#   --scope=all|screentime|family|signout|everything|custom   pick directly.
#   --manual   choose individual services interactively (same as option 6).
#   --jobs=label,label   the manual selection, for scripts; implies
#              --scope=custom.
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
#   --list     print every service MSTR can touch (kind, label, scopes, name)
#              and exit. Read-only, no root needed.
#   --ios      write the iPhone/iPad configuration profile that switches Screen
#              Time off there (or with --print, print it). No root, no changes to
#              this Mac: the file is for another device.
#   --out=FILE where --ios writes the profile
#              (default: ~/Desktop/MSTR-iPhone-iPad.mobileconfig).
#   --lock     with --ios: the profile cannot be removed on the device.
#   --removable with --ios: Settings can remove the profile (the default).
#   --ui       open the terminal app: browse every service, pick a plan, press
#              Enter to apply as root (or print the command as a normal user).
#              It is a terminal screen, not an HTML status page. No root needed
#              to look; nothing changes until you press Enter as root.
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

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

VERSION="1.11.0"
# safe.directory only for this one path: as root, git otherwise refuses a
# user-owned repo with "dubious ownership" and the stamp would read "unknown".
COMMIT="$(git -c safe.directory="$SRC_DIR" -C "$SRC_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"

# The Setup Assistant path reboots once the new snapshot is sealed. Tests move
# the command and drop the delay so the sandbox never reboots this Mac.
REBOOT_CMD="${MSTR_REBOOT:-/sbin/reboot}"
REBOOT_DELAY="${MSTR_REBOOT_DELAY:-5}"

SCRIPT_DEST="/Library/Scripts/disable-screentime.sh"
DAEMON_DEST="/Library/LaunchDaemons/com.disable-screentime.plist"
DAEMON_LABEL="com.disable-screentime"
TUI_DEST="/Library/Scripts/mstr-tui.sh"
MSTR_BIN="/usr/local/bin/mstr"
USER_AGENT_DEST="/Library/LaunchAgents/com.disable-screentime.user.plist"
USER_AGENT_LABEL="com.disable-screentime.user"
LOGIN_SCRIPT_DEST="/Library/Scripts/disable-screentime-login.sh"
IOS_DEST="/Library/Scripts/mstr-ios.sh"
PREFS="${MSTR_PREFS:-/Library/Preferences}"
SCOPE_FILE="$PREFS/com.disable-screentime.scope"
JOBS_FILE="$PREFS/com.disable-screentime.jobs"
STATE_FILE="$PREFS/com.disable-screentime.state"
ORIG_FILE="$PREFS/com.disable-screentime.orig"
PAUSE_FILE="$PREFS/com.disable-screentime.pause"
MODE_FILE="$PREFS/com.disable-screentime.mode"
UID_FILE="$PREFS/com.disable-screentime.uid"
PATCHES_DEST="/Library/Scripts/patches"

red()   { printf '\033[31m%s\033[0m\n' "$1"; }
green() { printf '\033[32m%s\033[0m\n' "$1"; }
blue()  { printf '\033[34m%s\033[0m\n' "$1"; }
dim()   { printf '\033[2m%s\033[0m\n' "$1"; }
plain() { printf '%s\n' "$1"; }

usage() {
    cat <<'EOF'
usage: sudo bash install.sh [options]

  --check                 read-only readiness report, no changes, no root
                          (exit 0 = applied, 1 = can be applied, 2 = blocked)
  --dry-run               preview services, files, snapshot and reboot;
                          no root, no changes
  --scope=SCOPE           all, screentime, family, signout, everything, custom
  --manual                pick services one at a time (same as scope 6)
  --jobs=label,label      manual selection for scripts (implies --scope=custom)
  --global                force system-wide mode (sealed System volume patch)
  --per-user              force per-account mode (this account only)
  --user=<uid>            per-account mode for that account
  --ask-mode              ask system-wide or this account before the checks
  --allow-managed         continue on an MDM-enrolled Mac
  --ui                    open the terminal app (Enter applies as root)
  --list                  print every service MSTR can touch, then exit
  --ios [--out=FILE]      write the iPhone/iPad profile (--print: to stdout;
                          default removable; --lock: Settings cannot remove it)
  --ref=<tag>             install exactly this tag; refuse if the clone differs
                          (checks the checkout only; update.sh verifies releases)
  --no-pull               accepted for old scripts; install.sh never pulls
  --debug                 print each decision and a shell trace to stderr
  --version               print version and commit, then exit
  -h, --help              show this help, then exit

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
ui=0
list=0
scope=""
manual_jobs=""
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
        --ui)      ui=1 ;;
        --list)    list=1 ;;
        --manual)  scope=custom ;;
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
        --scope=*) scope=${arg#--scope=} ;;
        --jobs=*)  manual_jobs=${arg#--jobs=} ;;
        *)
            red "Unknown option: $arg"
            usage >&2
            exit 1
            ;;
    esac
done
case "$scope" in
    ""|all|screentime|family|signout|everything|custom) ;;
    *) red "Invalid scope: $scope (use all, screentime, family, signout, everything or custom)"; exit 1 ;;
esac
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

MANUAL_JOBS=""
if [[ -n "$manual_jobs" ]]; then
    MANUAL_JOBS=$(printf '%s' "$manual_jobs" | tr ',' '\n' | sed '/^$/d')
    scope=custom
fi

debug() { # magenta, stderr, always exits 0 so set -e never sees it
    [[ "$debug" -eq 1 ]] && printf '\033[35m[debug]\033[0m %s\n' "$*" >&2
    return 0
}

# --scope wins; otherwise start from the saved choice (or everything) and, with
# a terminal attached and $1 = 1, ask -- the current choice is preselected, so
# pressing Enter leaves it alone.
resolve_scope() {
    local answer saved def m1 m2 m3 m4 m5 m6
    if [[ -n "$scope" ]]; then return; fi
    saved=""
    if [[ -r "$SCOPE_FILE" ]]; then
        saved=$(tr -d '[:space:]' < "$SCOPE_FILE" 2>/dev/null || true)
    fi
    case "$saved" in
        all|screentime|family|signout|everything) scope=$saved ;;
        custom) scope=custom ;;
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
    echo "What should MSTR disable?"
    echo "  1) Screen Time + Family Controls$m1"
    echo "  2) Family Controls only$m2"
    echo "  3) Screen Time only$m3"
    echo "  4) Sign Out only (unblock Sign Out, keep Screen Time)$m4"
    echo "  5) Everything (all of the above + approvals)$m5"
    echo "  6) Manual -- pick each service yourself$m6"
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

# --ask-mode: the one-line installer lets you pick between the sealed
# system-wide patch and per-account mode. The automatic choice is the default;
# with no real account yet (Setup Assistant) there is nothing per-account to
# patch, so the question is skipped.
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

# The catalogue, as the patch files have it: kind, label, scopes, title.
patch_rows() { bash "$SRC_DIR/lib/disable-screentime.sh" --list; }

# "1,3,7-9" (or all/none) -> one number per line. Junk entries are ignored.
expand_choice() {
    local part a b i
    for part in $(printf '%s' "$1" | tr ',' ' '); do
        case "$part" in
            all)  seq 1 "$2" ;;
            none|"") ;;
            *-*)  a=${part%-*}; b=${part#*-}
                  if [[ "$a" =~ ^[0-9]+$ && "$b" =~ ^[0-9]+$ ]]; then
                      for ((i = a; i <= b; i++)); do echo "$i"; done
                  fi ;;
            *)    if [[ "$part" =~ ^[0-9]+$ ]]; then echo "$part"; fi ;;
        esac
    done
}

# Manual mode: the whole catalogue with its bundle ids, so the choice is made
# per service rather than per bundle of services. Nothing outside the pick is
# touched, and the pick is remembered like any other scope.
manual_choose() {
    local rows n answer cur num label chosen
    rows="$(patch_rows)" || { red "  [fail] could not read the patch list"; exit 1; }
    n=$(printf '%s\n' "$rows" | wc -l | tr -d ' ')
    cur=""
    if [[ -r "$JOBS_FILE" ]]; then
        cur=$(sed '/^$/d' "$JOBS_FILE" | tr '\n' ',' | sed 's/,$//')
    fi
    echo
    echo "Manual -- choose what to switch off. Everything else is left running."
    echo
    printf '%s\n' "$rows" | awk -F'\t' '{printf "  %2d) %-30s %-38s %s\n", NR, $4, $2, $1}'
    echo
    echo "  1,3,7-9   |   all   |   none"
    printf 'Numbers [%s]: ' "${cur:-none}"
    read -r answer || answer=""
    answer=${answer:-${cur:-none}}
    chosen=""
    for num in $(expand_choice "$answer" "$n" | sort -n -u); do
        label=$(printf '%s\n' "$rows" | sed -n "${num}p" | cut -f2)
        [[ -n "$label" ]] && chosen="$chosen$label\n"
    done
    MANUAL_JOBS=$(printf '%b' "$chosen" | sed '/^$/d')
    if [[ -z "$MANUAL_JOBS" ]]; then
        red "  [fail] no services chosen -- nothing to do."
        exit 1
    fi
    scope=custom
    echo
    green "  [ok] $(printf '%s\n' "$MANUAL_JOBS" | wc -l | tr -d ' ') services selected"
    if printf '%s\n' "$MANUAL_JOBS" | grep -qx 'com.apple.familycircled' \
       && family_minor >/dev/null 2>&1; then
        dim "  [..] Family Circle is in the pick: on this account Sign Out still"
        dim "       stays grey, because Apple refuses it for a minor either way."
    fi
    echo
}

# Shown for every scope, not just the wide ones: whichever option you pick, this
# Mac stops reporting to Screen Time and iCloud family services. The key sentence
# is bold + underlined so it can't be skimmed past, and nothing is installed
# until the user types yes.
acknowledge() {
    local answer
    echo
    if [[ "$scope" == "signout" ]]; then
        echo "  !!  Sign Out only -- read this first"
        echo "  !!"
        echo "  !!  This turns off Family Circle, the part of macOS that makes this"
        echo "  !!  Mac aware it belongs to a family."
        echo "  !!"
        echo "  !!  It only clears the local reason Sign Out is grey: a child/teen"
        echo "  !!  account a parent manages stays blocked by Apple, in the cloud."
        echo "  !!"
    elif [[ "$scope" == "everything" ]]; then
        echo "  !!  Everything -- read this first"
        echo "  !!"
        echo "  !!  This turns off Screen Time, Family Controls, Family Circle"
        echo "  !!  (which gates Sign Out), purchase approvals and the device-"
        echo "  !!  management services that carry restrictions."
        echo "  !!"
        echo "  !!  If this is a child/teen account a parent manages, Apple still"
        echo "  !!  decides Sign Out and Screen Time for it: expect it to stay grey."
        echo "  !!"
    fi
    printf '  !!  \033[1;4mNothing on this Mac will report to Screen Time or to\033[0m\n'
    printf '  !!  \033[1;4miCloud family services any more: no usage, no reports,\033[0m\n'
    printf '  !!  \033[1;4mno approvals.\033[0m\n'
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

scope_label() {
    case "$scope" in
        all)        echo "Screen Time + Family Controls" ;;
        screentime) echo "Screen Time only" ;;
        family)     echo "Family Controls only" ;;
        signout)    echo "Sign Out only (Screen Time kept)" ;;
        everything) echo "Everything" ;;
        custom)
            if [[ -n "${MANUAL_JOBS:-}" ]]; then
                echo "Manual ($(printf '%s\n' "$MANUAL_JOBS" | grep -c .) services)"
            elif [[ -r "$JOBS_FILE" ]]; then
                echo "Manual ($(sed '/^$/d' "$JOBS_FILE" | wc -l | tr -d ' ') services)"
            else
                echo "Manual"
            fi ;;
    esac
}

# Family Circle keeps a cache of the family it last saw: this account's age
# category and a member marked is-me. It is the only local record of whether
# Apple treats this Apple Account as a child/teen a parent manages -- and Apple
# is what refuses Sign Out for a minor, so no patch here can change it.
# Prints "TYPE|AGE|FIRSTNAME" and returns 0 only for a CHILD/TEEN account that
# is not the organizer, otherwise prints nothing and returns 1.
family_minor() {
    local p="$HOME/Library/Caches/FamilyCircle/CircleCache.plist"
    [[ -r "$p" ]] || return 1
    plutil -p "$p" 2>/dev/null | awk '
        /"age-category" =>/              { sub(/^.*=> /, ""); gsub(/"/, ""); cat = $0 }
        /"is-me" => (1|true)/            { self = 1 }
        self && /"member-is-organizer" => (1|true)/ { org = 1 }
        self && /"member-age" =>/        { sub(/^.*=> /, ""); age = $0 }
        self && /"member-first-name" =>/ { sub(/^.*=> "/, ""); sub(/"$/, ""); name = $0; exit }
        END {
            if (!self || org || (cat != "CHILD" && cat != "TEEN")) exit 1
            printf "%s|%s|%s\n", cat, age, name
        }'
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
# owns the scope rules and wording; this only formats its --gap output.
per_account_gap() {
    local gaps line args=(--gap --scope="$scope")
    [[ "$mode" == user ]] || return 0
    if [[ "$scope" == custom && -n "${MANUAL_JOBS:-}" ]]; then
        args+=("--jobs=$(printf '%s' "$MANUAL_JOBS" | tr '\n' ',')")
    fi
    gaps=$(bash "$SRC_DIR/lib/disable-screentime.sh" "${args[@]}" 2>/dev/null) || return 0
    [[ -n "$gaps" ]] || return 0
    plain "  Per-account gap: these shared system daemons stay running."
    while IFS= read -r line; do
        [[ -n "$line" ]] && plain "    $line"
    done <<<"$gaps"
    plain "    MSTR cannot switch these daemons off for one account."
}

# The one explanation both --check and a refused option 4 need. Prints nothing
# and returns 1 when the account is not a minor.
minor_notice() {
    local info type rest age who
    info="$(family_minor 2>/dev/null || true)"
    [[ -n "$info" ]] || return 1
    type="$(printf '%s' "${info%%|*}" | tr '[:upper:]' '[:lower:]')"
    rest="${info#*|}"
    age="${rest%%|*}"
    who="${rest#*|}"
    echo
    dim   "  [..] Apple Account: $type account${who:+, $who}${age:+, age $age}, managed by a parent"
    plain "       Sign Out stays grey here whatever MSTR disables: Apple decides"
    plain "       that in the cloud for a child/teen account. Only the family"
    plain "       organizer can change it -- Family Sharing -> this account ->"
    plain "       Screen Time -> Turn Off Screen Time -- or remove this Mac from"
    plain "       the account at appleid.apple.com."
    return 0
}

# Manual: the picker, --jobs=..., or the selection already saved on this Mac.
# Sets MANUAL_JOBS and fails before anything is done when no valid pick exists.
resolve_manual_plan() {
    local label
    [[ "$scope" == custom ]] || return 0
    if [[ -z "$MANUAL_JOBS" && -t 0 ]]; then
        manual_choose
    fi
    if [[ -z "$MANUAL_JOBS" && -r "$JOBS_FILE" ]]; then
        MANUAL_JOBS=$(sed '/^$/d' "$JOBS_FILE")
    fi
    if [[ -z "$MANUAL_JOBS" ]]; then
        red "  [fail] manual mode needs a terminal, or --jobs=label,label (see --list)"
        exit 1
    fi
    while read -r label; do
        [[ -n "$label" ]] || continue
        if ! patch_rows | cut -f2 | grep -qx "$label"; then
            red "  [fail] unknown service: $label (see --list)"
            exit 1
        fi
    done <<<"$MANUAL_JOBS"
}

# label -> "kind<TAB>plist name" from the catalogue, for the System-volume
# files a system-wide patch would edit. Own variables only.
catalogue_plist() {
    # shellcheck disable=SC2034 # the other values come from the sourced patch file
    local want="$1" f LABEL="" KIND="" TITLE="" BUNDLE="" EXEC="" SCOPES="" SIMPLE="" DETAIL="" PLIST=""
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
    local status_args status_rows kind label title scopes
    local present disabled action
    local selected_count=0 shared_count=0
    local present_ok=0 need=0 patched=0 pending=0 pause_until=0 pause_active=0 paused_block=0
    local blocked=0 vol f dest manual_list want_plists="" all_plists="" uid u

    resolve_scope 1
    resolve_manual_plan
    if [[ "$scope" == custom ]]; then
        manual_list=" $(printf '%s\n' "$MANUAL_JOBS" | tr '\n' ' ') "
    fi

    if [[ -r "$PAUSE_FILE" ]]; then
        pause_until=$(tr -dc '0-9' < "$PAUSE_FILE" 2>/dev/null || true)
        if [[ -n "$pause_until" && "$(date +%s)" -lt "$pause_until" ]]; then pause_active=1; fi
    fi
    grep -q '^pending=1' "$STATE_FILE" 2>/dev/null && pending=1

    status_args=(--status --scope=all)
    if [[ "$mode" == user ]]; then
        status_args+=(--user="$target_uid")
    else
        status_args+=(--global)
    fi
    if ! status_rows=$(bash "$SRC_DIR/lib/disable-screentime.sh" "${status_args[@]}" 2>/dev/null) \
       || [[ -z "$status_rows" ]]; then
        red "  [fail] could not read the service plan from $SRC_DIR/lib/disable-screentime.sh"
        exit 1
    fi

    while IFS=$'\t' read -r kind label title _ _ scopes _ _ present disabled _; do
        [[ -n "$label" ]] || continue
        if [[ "$scope" == custom ]]; then
            case "$manual_list" in *" $label "*) ;; *) continue ;; esac
        else
            case " $scopes " in *" $scope "*) ;; *) continue ;; esac
        fi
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
        red "  [fail] no services found for scope '$scope'"
        exit 1
    fi
    [[ "$present_ok" -gt 0 && "$need" -eq 0 ]] && patched=1
    if [[ "$pause_active" -eq 1 ]]; then
        if [[ "$mode" == user ]] || ! [[ "$patched" -eq 1 && "$pending" -eq 0 ]]; then
            paused_block=1
        fi
    fi

    blue "==> Dry run -- nothing will be changed"
    echo
    printf 'MSTR installer %s (commit %s)\n' "$VERSION" "$COMMIT"
    printf '  macOS %s (%s)\n' "$os_version" "$(uname -m)"
    printf '  scope: %s\n' "$(scope_label)"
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
    if [[ "$scope" == signout ]] && family_minor >/dev/null 2>&1; then
        red "  [blocked] Sign Out only cannot work on a child/teen account a parent manages"
        blocked=$((blocked + 1))
    fi
    if [[ "$present_ok" -eq 0 ]]; then
        red "  [blocked] no selected Screen Time jobs found in the running snapshot"
        blocked=$((blocked + 1))
    fi
    if [[ "$paused_block" -eq 1 ]]; then
        dim "  [paused] MSTR is paused until $(date -r "$pause_until" '+%Y-%m-%d %H:%M'); a real run leaves the services on"
    fi
    if [[ "$blocked" -gt 0 ]]; then
        red "  Fix the blocked lines above before a real run."
        dim "  The plan below shows what a real run would do after you fix them."
    else
        green "  All checks passed."
    fi

    printf '\nServices (%s in plan)\n' "$selected_count"
    while IFS=$'\t' read -r kind label title _ _ scopes _ _ present disabled _; do
        [[ -n "$label" ]] || continue
        if [[ "$scope" == custom ]]; then
            case "$manual_list" in *" $label "*) ;; *) continue ;; esac
        else
            case " $scopes " in *" $scope "*) ;; *) continue ;; esac
        fi
        if [[ "$present" != 1 ]]; then
            action="not present"
        elif [[ "$mode" == user && "$kind" == daemon ]]; then
            action="shared, stays on"
            shared_count=$((shared_count + 1))
        elif [[ "$disabled" == 1 ]]; then
            action="already off"
        elif [[ "$paused_block" -eq 1 ]]; then
            action="paused, stays on"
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
    print_file_change "$(plan_file_action "$SRC_DIR/lib/mstr-tui.sh" "$TUI_DEST")" "$TUI_DEST"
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
    if [[ -r "$SCOPE_FILE" ]] && [[ "$(tr -d '[:space:]' < "$SCOPE_FILE" 2>/dev/null)" == "$scope" ]]; then
        print_file_change unchanged "$SCOPE_FILE"
    else
        print_file_change write "$SCOPE_FILE"
    fi
    if [[ "$scope" == custom ]]; then
        if printf '%s\n' "$MANUAL_JOBS" | cmp -s - "$JOBS_FILE"; then
            print_file_change unchanged "$JOBS_FILE"
        else
            print_file_change write "$JOBS_FILE"
        fi
    fi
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
    elif [[ "$paused_block" -eq 0 ]]; then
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
    else
        printf '  %-10s %s\n' "none" "$ORIG_FILE and $STATE_FILE (paused; a real run leaves them unchanged)"
    fi
    if [[ "$mode" == global && "$present_ok" -gt 0 && "$paused_block" -eq 0 \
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
            printf '  %-10s gui/%s per-account overrides for scope everything (previous install)\n' \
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
    elif [[ "$paused_block" -eq 1 ]]; then
        printf '  none while paused: a real run leaves the services on until %s.\n' \
            "$(date -r "$pause_until" '+%Y-%m-%d %H:%M')"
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
    elif [[ "$paused_block" -eq 1 ]]; then
        printf '  none while paused: a real run stops before patching.\n'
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
       && bash "$SRC_DIR/lib/disable-screentime.sh" --global --check --scope="$scope" >/dev/null 2>&1; then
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
# also what README's table and the terminal app show.
if [[ "$list" -eq 1 ]]; then
    printf '%-7s %-34s %-30s %s\n' KIND LABEL SCOPES "WHAT IT IS"
    bash "$SRC_DIR/lib/disable-screentime.sh" --list \
        | awk -F'\t' '{printf "%-7s %-34s %-30s %s\n", $1, $2, $3, $4}'
    exit 0
fi

# ---------------------------------------------------------------------------
# --check: read-only readiness report, no changes, no root needed
# ---------------------------------------------------------------------------
if [[ "$check_only" -eq 1 ]]; then
    result=1
    resolve_scope 0
    printf 'MSTR installer %s (commit %s)\n' "$VERSION" "$COMMIT"
    echo "  macOS $os_version ($(uname -m))"
    echo "  scope: $(scope_label)"
    echo "  mode: $(mode_label)"
    if [[ "$scope" == custom && ! -r "$JOBS_FILE" ]]; then
        echo
        red "  [!!] no manual selection is saved on this Mac"
        echo
        red "Not applicable yet: pick services with: sudo bash $0 --manual"
        echo "(exit 2)"
        exit 2
    fi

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
        if bash "$SRC_DIR/lib/disable-screentime.sh" --user="$target_uid" --check --scope="$scope" >/dev/null 2>&1; then
            patched=1
            green "  [ok] patch: off for $me"
        else
            patched=0
            dim   "  [..] patch: still on for $me"
        fi
    elif bash "$SRC_DIR/lib/disable-screentime.sh" --global --check --scope="$scope" >/dev/null 2>&1; then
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
        if [[ -f "$SCRIPT_DEST" && -f "$LOGIN_SCRIPT_DEST" && -f "$USER_AGENT_DEST" ]] \
           && cmp -s "$SRC_DIR/lib/disable-screentime.sh" "$SCRIPT_DEST" \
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
        if [[ -f "$SCRIPT_DEST" && -f "$DAEMON_DEST" ]] \
           && cmp -s "$SRC_DIR/lib/disable-screentime.sh" "$SCRIPT_DEST" \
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

    # A minor account stays unable to sign out because Apple decides that, so
    # point at the organizer -- and option 4 is not something to run at all.
    minor=0
    if minor_notice; then
        minor=1
    fi

    echo
    if [[ "$result" -eq 2 ]]; then
        red "Not applicable yet: fix the [!!] lines above, then run: sudo bash $0"
        echo "(exit 2)"
    elif [[ "$minor" -eq 1 && "$scope" == "signout" ]]; then
        red "Not applicable on this account: option 4 cannot move Sign Out, so it"
        red "is not offered here. Option 5 still removes the restriction carriers."
        echo "(exit 2)"
        result=2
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
# --ui: the terminal app. Browse every service, pick a plan, then Enter applies
# it as root (through the normal warning and patch path) or prints the command
# as a normal user. Read-only until Enter.
# ---------------------------------------------------------------------------
if [[ "$ui" -eq 1 ]]; then
    tui_out="$(mktemp)"
    tui_args=(--out="$tui_out")
    if [[ -n "$scope" ]]; then tui_args+=("--scope=$scope"); fi
    if [[ "$mode" == user ]]; then tui_args+=("--user=$target_uid"); fi
    set +e
    bash "$SRC_DIR/lib/mstr-tui.sh" "${tui_args[@]}"
    tui_rc=$?
    set -e
    if [[ "$tui_rc" -ne 0 ]]; then
        rm -f "$tui_out"
        exit 0
    fi
    MANUAL_JOBS=$(sed '/^$/d' "$tui_out")
    rm -f "$tui_out"
    scope=custom
    if [[ -z "$MANUAL_JOBS" ]]; then
        red "Nothing selected -- nothing was changed."
        exit 1
    fi
    if [[ "$(id -u)" -ne 0 ]]; then
        exit 0
    fi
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

# Ask before anything is installed or patched.
resolve_scope 1
resolve_manual_plan
if [[ "$mode" == user ]]; then
    echo
    per_account_gap
fi

# Sign Out is Apple's call for a child/teen account: turning off Family Circle
# cannot move that button, so option 4 would only switch off family features
# that still work. Refuse it before the warning, so nothing is offered or done.
if [[ "$scope" == "signout" ]] && minor_notice; then
    echo
    red "Option 4 cannot work on this Apple Account -- nothing was changed."
    dim "Sign Out is refused by Apple for a minor account; only the organizer can"
    dim "change that. Option 5 still removes Screen Time, Family Controls and the"
    dim "other carriers, which do affect this Mac."
    echo "(exit 2)"
    exit 2
fi

acknowledge
dim "  [..] scope: $(scope_label)"

# ---------------------------------------------------------------------------
# 3. Install / refresh the patch script and the daemon
# ---------------------------------------------------------------------------
blue "==> Installing patch script"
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

install_file "$SRC_DIR/lib/disable-screentime.sh" "$SCRIPT_DEST" 755

if [[ "$mode" == user ]]; then
    # Nothing on the System volume is patched in this mode, so there is no boot
    # daemon: a login agent runs in every session and acts only for the chosen
    # account. The overrides themselves belong to launchd, not to MSTR.
    dim "  [..] per-account mode: no boot daemon, a login agent instead"
    launchctl bootout "system/$DAEMON_LABEL" >/dev/null 2>&1 || true
    rm -f "$DAEMON_DEST"
    install -d -m 755 /Library/LaunchAgents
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
            --enable --scope=everything >/dev/null 2>&1 || true
    fi
    for u in $real_user_list; do
        launchctl bootout "gui/$(uid_for "$u")/$USER_AGENT_LABEL" >/dev/null 2>&1 || true
    done
    rm -f "$USER_AGENT_DEST" "$LOGIN_SCRIPT_DEST"
fi

# The terminal app and the mstr command are installed too: `install.sh --ui`
# uses the clone, but after this they keep working without it.
install -d -m 755 /usr/local/bin
install_file "$SRC_DIR/lib/mstr-tui.sh" "$TUI_DEST" 755
install_file "$SRC_DIR/bin/mstr"        "$MSTR_BIN" 755
# Standalone, so `mstr ios` keeps working when the clone is gone (the profile
# it writes is the only job; it needs nothing else from this repo).
install_file "$SRC_DIR/lib/mstr-ios.sh"  "$IOS_DEST" 755

# The patch records next to the script: the daemon reads them on every boot to
# know what its saved scope means, so they are installed, not copied ad hoc.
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

# Remember the choice: the daemon reads this to re-apply the same scope.
if [[ "$scope" == custom ]]; then
    if printf '%s\n' "$MANUAL_JOBS" | cmp -s - "$JOBS_FILE"; then
        green "  [ok] manual selection remembered: $(scope_label)"
    else
        printf '%s\n' "$MANUAL_JOBS" > "$JOBS_FILE.tmp"
        chmod 644 "$JOBS_FILE.tmp"
        chown root:wheel "$JOBS_FILE.tmp"
        mv "$JOBS_FILE.tmp" "$JOBS_FILE"
        green "  [ok] manual selection saved: $(scope_label)"
    fi
fi
if [[ -r "$SCOPE_FILE" ]] && [[ "$(tr -d '[:space:]' < "$SCOPE_FILE")" == "$scope" ]]; then
    green "  [ok] scope remembered: $(scope_label)"
else
    printf '%s\n' "$scope" > "$SCOPE_FILE.tmp"
    chmod 644 "$SCOPE_FILE.tmp"
    chown root:wheel "$SCOPE_FILE.tmp"
    mv "$SCOPE_FILE.tmp" "$SCOPE_FILE"
    green "  [ok] scope saved: $(scope_label)"
fi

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
    bash "$SCRIPT_DEST" --user="$target_uid" --check --scope="$scope" >/dev/null 2>&1 || patched=0
    patch_args=(--user="$target_uid")
else
    bash "$SCRIPT_DEST" --global --check --scope="$scope" >/dev/null 2>&1 || patched=0
    patch_args=(--global)
fi
debug "--check says patched=$patched"

# Forward the debug flag so the plist writes, mount and bless are traced too.
patch_flag=""
[[ "$debug" -eq 1 ]] && patch_flag="--debug"
if ! MSTR_NO_GAP=1 bash "$SCRIPT_DEST" $patch_flag "${patch_args[@]}" --scope="$scope"; then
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
    dim "From any terminal: mstr (the app), mstr --log, sudo mstr pause 2h"
    dim "Keep SIP disabled: launchd keeps the per-account overrides only with SIP"
    dim "off, and macOS updates clear them until the next login re-applies them."
else
    dim "From any terminal: mstr (the app), mstr --log (daemon log), sudo mstr pause 2h"
    dim "Keep SIP and Authenticated Root disabled: the daemon needs them to re-apply"
    dim "the patch after macOS updates. After an update, Screen Time may be live for"
    dim "exactly one boot while the daemon re-seals; the next boot is clean."
fi
dim "This installer changes this Mac only; iCloud and other devices are untouched."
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
