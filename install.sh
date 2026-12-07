#!/bin/bash
#
# MSTR installer -- one command, idempotent.
#
#     sudo bash install.sh [--debug] [--check] [--version] [--no-pull]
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
# On an interactive first run it asks what to disable -- Screen Time + Family
# Controls (default), Family Controls only, or Screen Time only -- and saves the
# answer so the boot daemon re-applies the same choice after updates. Later runs
# reuse the saved choice instead of asking again.
#
# Before doing anything it pulls the newest commit and restarts itself on that
# code, so a clone that is behind never installs an older version than the one on
# GitHub. The pull is best effort: offline, no credentials, local edits or a
# detached HEAD just mean "carry on with the code we have".
#
# Flags (all optional, none change what a plain run installs):
#   --no-pull  skip the update check; use the clone exactly as it is.
#   --scope=all|screentime|family|signout|everything   pick directly.
#   --check    read-only readiness report, no changes. Exit 0 = already
#              applied, 1 = can be applied, 2 = blocked by a prerequisite.
#              Works without root.
#   --version  print this clone's version and commit and exit. No root needed.
#   --debug    print everything that decides each step (raw csrutil, fdesetup,
#              diskutil output, plist values, file hashes, launchd state) plus a
#              shell trace of this script and the patch script. Goes to stderr.
#
# The version line on every run includes the git commit this clone is at, so a
# stale clone is visible instead of silently behaving like an older version.
#
# Exit codes: 0 = done (patched now or already patched), 1 = something failed.

set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

VERSION="1.3.0"
# safe.directory only for this one path: as root, git otherwise refuses a
# user-owned repo with "dubious ownership" and the stamp would read "unknown".
COMMIT="$(git -c safe.directory="$SRC_DIR" -C "$SRC_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"

SCRIPT_DEST="/Library/Scripts/disable-screentime.sh"
DAEMON_DEST="/Library/LaunchDaemons/com.disable-screentime.plist"
DAEMON_LABEL="com.disable-screentime"
SCOPE_FILE="/Library/Preferences/com.disable-screentime.scope"

red()   { printf '\033[31m%s\033[0m\n' "$1"; }
green() { printf '\033[32m%s\033[0m\n' "$1"; }
blue()  { printf '\033[34m%s\033[0m\n' "$1"; }
dim()   { printf '\033[2m%s\033[0m\n' "$1"; }
plain() { printf '%s\n' "$1"; }

# ---------------------------------------------------------------------------
# 0. Options
# ---------------------------------------------------------------------------
debug=0
check_only=0
show_version=0
pull=1
scope=""
for arg in "$@"; do
    case "$arg" in
        --debug)   debug=1 ;;
        --check)   check_only=1 ;;
        --version) show_version=1 ;;
        --no-pull) pull=0 ;;
        --scope=*) scope=${arg#--scope=} ;;
        *)
            red "Unknown option: $arg"
            echo "usage: sudo bash $0 [--debug] [--check] [--version] [--no-pull] [--scope=all|screentime|family|signout|everything]"
            exit 1
            ;;
    esac
done
case "$scope" in
    ""|all|screentime|family|signout|everything) ;;
    *) red "Invalid scope: $scope (use all, screentime, family, signout or everything)"; exit 1 ;;
esac

debug() { # magenta, stderr, always exits 0 so set -e never sees it
    [[ "$debug" -eq 1 ]] && printf '\033[35m[debug]\033[0m %s\n' "$*" >&2
    return 0
}

# --scope wins; otherwise start from the saved choice (or everything) and, with
# a terminal attached and $1 = 1, ask -- the current choice is preselected, so
# pressing Enter leaves it alone.
resolve_scope() {
    local answer saved def m1 m2 m3 m4 m5
    if [[ -n "$scope" ]]; then return; fi
    saved=""
    if [[ -r "$SCOPE_FILE" ]]; then
        saved=$(tr -d '[:space:]' < "$SCOPE_FILE" 2>/dev/null || true)
    fi
    case "$saved" in
        all|screentime|family|signout|everything) scope=$saved ;;
        *) scope=all ;;
    esac
    if [[ "$1" -ne 1 || ! -t 0 ]]; then return; fi
    case "$scope" in
        all)        def=1 ;;
        family)     def=2 ;;
        screentime) def=3 ;;
        signout)    def=4 ;;
        everything) def=5 ;;
    esac
    m1=""; m2=""; m3=""; m4=""; m5=""
    case "$def" in
        1) m1="   (current)" ;;
        2) m2="   (current)" ;;
        3) m3="   (current)" ;;
        4) m4="   (current)" ;;
        5) m5="   (current)" ;;
    esac
    echo
    echo "What should MSTR disable?"
    echo "  1) Screen Time + Family Controls$m1"
    echo "  2) Family Controls only$m2"
    echo "  3) Screen Time only$m3"
    echo "  4) Sign Out only (unblock Sign Out, keep Screen Time)$m4"
    echo "  5) Everything (all of the above + approvals)$m5"
    printf 'Choose 1-5 [%s]: ' "$def"
    read -r answer || answer=""
    case "${answer:-$def}" in
        1) scope=all ;;
        2) scope=family ;;
        3) scope=screentime ;;
        4) scope=signout ;;
        5) scope=everything ;;
        *) red "Unrecognised choice, keeping $(scope_label)." ;;
    esac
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

scope_label() {
    case "$scope" in
        all)        echo "Screen Time + Family Controls" ;;
        screentime) echo "Screen Time only" ;;
        family)     echo "Family Controls only" ;;
        signout)    echo "Sign Out only (Screen Time kept)" ;;
        everything) echo "Everything" ;;
    esac
}

# Family Circle keeps a cache of the family it last saw: this account's age
# category and a member marked is-me. It is the only local record of whether
# Apple treats this Apple Account as a child/teen a parent manages -- and Apple
# is what refuses Sign Out for a minor, so no patch here can change it.
# Prints "TYPE|AGE|FIRSTNAME" and returns 0 only for a CHILD/TEEN account that
# is not the organizer, otherwise prints nothing and returns 1.
family_minor() {
    local p="${1:-$HOME/Library/Caches/FamilyCircle/CircleCache.plist}"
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

# ---------------------------------------------------------------------------
# Self-update: pull the newest commit, then restart on it.
# Best effort only -- a failure here never stops an install. --check and
# --version stay offline and never touch the working tree.
# ---------------------------------------------------------------------------
pull_once() {
    ( export GIT_TERMINAL_PROMPT=0
      git -c safe.directory="$SRC_DIR" -C "$SRC_DIR" pull --ff-only --quiet </dev/null )
}

if [[ "$check_only" -eq 0 && "$pull" -eq 1 && -d "$SRC_DIR/.git" ]]; then
    owner="$(stat -f '%Su' "$SRC_DIR" 2>/dev/null || echo root)"
    group="$(stat -f '%Sg' "$SRC_DIR" 2>/dev/null || echo wheel)"
    pulled=0
    dim "  [..] checking for updates"
    if pull_once >/dev/null 2>&1; then
        pulled=1
    elif [[ "$owner" != "root" ]] && command -v sudo >/dev/null 2>&1; then
        # root cannot read the user's login keychain; the clone's owner can.
        if ( export GIT_TERMINAL_PROMPT=0
             sudo -n -u "$owner" -H git -c safe.directory="$SRC_DIR" -C "$SRC_DIR" \
                 pull --ff-only --quiet </dev/null ) >/dev/null 2>&1; then
            pulled=1
        fi
    fi
    if [[ "$pulled" -eq 1 ]]; then
        if [[ "$owner" != "root" ]]; then
            chown -R "$owner:$group" "$SRC_DIR" 2>/dev/null || true
        fi
        after="$(git -c safe.directory="$SRC_DIR" -C "$SRC_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
        if [[ "$after" != "$COMMIT" ]]; then
            green "  [ok] updated $COMMIT -> $after, restarting on the new version"
            exec /bin/bash "$0" "$@"
        fi
        dim "  [ok] already up to date (commit $COMMIT)"
    else
        dim "  [..] update check failed; continuing with commit $COMMIT"
    fi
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

# ---------------------------------------------------------------------------
# --check: read-only readiness report, no changes, no root needed
# ---------------------------------------------------------------------------
if [[ "$check_only" -eq 1 ]]; then
    result=1
    resolve_scope 0
    printf 'MSTR installer %s (commit %s)\n' "$VERSION" "$COMMIT"
    echo "  macOS $os_version ($(uname -m))"
    echo "  scope: $(scope_label)"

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
    fi

    # Ask this clone's patch script; it reads the live system and changes nothing.
    if bash "$SRC_DIR/lib/disable-screentime.sh" --check --scope="$scope" >/dev/null 2>&1; then
        patched=1
        green "  [ok] patch: applied in the running snapshot"
    else
        patched=0
        dim   "  [..] patch: not applied in the running snapshot"
    fi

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

    # A minor account stays unable to sign out because Apple decides that, so
    # point at the organizer -- and option 4 is not something to run at all.
    minor=0
    minor_notice && minor=1 || true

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
# 1. Root
# ---------------------------------------------------------------------------
if [[ "$(id -u)" -ne 0 ]]; then
    red "Run as root: sudo bash $0"
    exit 1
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

# Ask before anything is installed or patched.
resolve_scope 1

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

# Remember the choice: the daemon reads this to re-apply the same scope.
if [[ -r "$SCOPE_FILE" ]] && [[ "$(tr -d '[:space:]' < "$SCOPE_FILE")" == "$scope" ]]; then
    green "  [ok] scope remembered: $(scope_label)"
else
    printf '%s\n' "$scope" > "$SCOPE_FILE.tmp"
    chmod 644 "$SCOPE_FILE.tmp"
    chown root:wheel "$SCOPE_FILE.tmp"
    mv "$SCOPE_FILE.tmp" "$SCOPE_FILE"
    green "  [ok] scope saved: $(scope_label)"
fi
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
bash "$SCRIPT_DEST" --check --scope="$scope" >/dev/null 2>&1 || patched=0
debug "--check says patched=$patched"

# Forward the debug flag so the mount, the plist writes and bless are traced too.
patch_flag=""
[[ "$debug" -eq 1 ]] && patch_flag="--debug"
if ! bash "$SCRIPT_DEST" $patch_flag --scope="$scope"; then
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
