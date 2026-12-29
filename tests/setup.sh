#!/bin/bash
#
# setup.sh -- run install.sh as Setup Assistant would, in a sandbox.
#
#     bash tests/setup.sh        (tests/run.sh calls this)
#
# A copy of install.sh has its /Library and /usr/local paths moved into a temp
# tree, and PATH stubs supply root, no real accounts, _mbsetupuser on the
# console, "Setup Assistant.app" running, launchd, install and the reboot
# command. Nothing on this Mac is read or changed, and the Mac is never rebooted.
# It checks the Setup Assistant detection, the skipped mode question, the
# automatic reboot only in Setup Assistant, and that a normal Mac still gets
# "REBOOT REQUIRED" with no reboot.

set -uo pipefail

cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1
SH=/bin/bash
TMP="$(mktemp -d)"
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT

pass=0
fail=0
ok()  { printf '  ok    %s\n' "$1"; pass=$((pass + 1)); }
bad() { printf '  FAIL  %s\n' "$1"; fail=$((fail + 1)); }
section() { printf '\n%s\n' "$1"; }

printf 'MSTR Setup Assistant sandbox -- /bin/bash %s\n' "$("$SH" -c 'echo $BASH_VERSION')"

SRC="$TMP/src"
ROOT="$TMP/root"
BIN="$TMP/bin"
PREFS="$TMP/prefs"
mkdir -p "$SRC/lib" "$SRC/bin" "$SRC/patches" "$ROOT" "$BIN" "$PREFS"
cp install.sh "$SRC/install.sh"
cp bin/mstr "$SRC/bin/mstr"
cp lib/mstr-ios.sh lib/disable-screentime-login.sh lib/mstr-paths.sh \
   lib/com.disable-screentime.plist lib/com.disable-screentime.user.plist "$SRC/lib/"
cp patches/*.patch "$SRC/patches/"

# The patch script is replaced by a stub: --check says the patch is still to do
# (so Setup Assistant seals a snapshot and reboots), apply and --audit succeed.
cat > "$SRC/lib/disable-screentime.sh" <<'STUB'
#!/bin/bash
case " $* " in
    *" --check "*) exit 1 ;;
esac
exit 0
STUB
chmod +x "$SRC/lib/disable-screentime.sh"

# Move every write out of /Library and /usr/local into the temp tree.
for f in "$SRC/install.sh" "$SRC/lib/mstr-paths.sh"; do
    sed -i '' -e "s#/Library#$ROOT/Library#g" -e "s#/usr/local#$ROOT/usr/local#g" "$f"
done

# --- PATH stubs ---------------------------------------------------------------
cat > "$BIN/id" <<'STUB'
#!/bin/bash
if [[ "${1:-}" == "-u" && $# -eq 1 ]]; then echo 0; exit 0; fi
exec /usr/bin/id "$@"
STUB
cat > "$BIN/dscl" <<'STUB'
#!/bin/bash
printf '%s\n' "${MSTR_TEST_USERS:?}"
STUB
cat > "$BIN/csrutil" <<'STUB'
#!/bin/bash
case "$*" in
    *authenticated-root*) echo "Authenticated Root status: disabled" ;;
    *) echo "System Integrity Protection status: disabled." ;;
esac
STUB
cat > "$BIN/fdesetup" <<'STUB'
#!/bin/bash
echo "FileVault is Off."
STUB
cat > "$BIN/profiles" <<'STUB'
#!/bin/bash
echo "MDM enrollment: No"
STUB
cat > "$BIN/pgrep" <<'STUB'
#!/bin/bash
exit "${MSTR_TEST_PGREP_RC:-1}"
STUB
cat > "$BIN/stat" <<'STUB'
#!/bin/bash
if [[ "${1:-}" == "-f" && "${2:-}" == "%Su" && "${3:-}" == "/dev/console" ]]; then
    printf '%s\n' "${MSTR_TEST_CONSOLE:?}"
    exit 0
fi
exec /usr/bin/stat "$@"
STUB
cat > "$BIN/launchctl" <<'STUB'
#!/bin/bash
exit 0
STUB
cat > "$BIN/chown" <<'STUB'
#!/bin/bash
exit 0
STUB
# `install -o root -g wheel` needs real root; drop the owner flags.
cat > "$BIN/install" <<'STUB'
#!/bin/bash
args=()
skip=0
for a in "$@"; do
    if [[ "$skip" -eq 1 ]]; then skip=0; continue; fi
    case "$a" in
        -o|-g) skip=1 ;;
        *) args+=("$a") ;;
    esac
done
exec /usr/bin/install "${args[@]}"
STUB
cat > "$BIN/fake-reboot" <<'STUB'
#!/bin/bash
printf 'reboot\n' >> "${MSTR_TEST_REBOOT_LOG:?}"
STUB
chmod +x "$BIN"/*

run_case() {   # name users console pgrep_rc [legacy]
    local name="$1" users="$2" console="$3" pgrep_rc="$4" legacy="${5:-0}"
    rm -rf "$ROOT" "$PREFS"
    mkdir -p "$PREFS" "$ROOT/Library/Scripts" "$ROOT/Library/LaunchDaemons" \
        "$ROOT/Library/LaunchAgents" "$ROOT/Library/Preferences" \
        "$ROOT/usr/local/bin"
    if [[ "$legacy" -eq 1 ]]; then
        : > "$ROOT/Library/Scripts/mstr-tui.sh"
        : > "$ROOT/Library/LaunchDaemons/com.disable-screentime.resume.plist"
        printf 'all\n' > "$PREFS/com.disable-screentime.scope"
        printf 'x\n' > "$PREFS/com.disable-screentime.jobs"
        printf 'x\n' > "$PREFS/com.disable-screentime.pause"
    fi
    local log="$TMP/reboot-$name.log"
    : > "$log"
    env PATH="$BIN:$PATH" \
        MSTR_PREFS="$PREFS" \
        MSTR_TEST_USERS="$users" \
        MSTR_TEST_CONSOLE="$console" \
        MSTR_TEST_PGREP_RC="$pgrep_rc" \
        MSTR_REBOOT="$BIN/fake-reboot" \
        MSTR_REBOOT_DELAY=0 \
        MSTR_TEST_REBOOT_LOG="$log" \
        SUDO_USER="$console" \
        "$SH" "$SRC/install.sh" --no-pull --ask-mode </dev/null >"$TMP/out" 2>&1
    RC=$?
    OUT=$(cat "$TMP/out")
    REBOOTS=$(grep -c . "$log" || true)
}

# ---------------------------------------------------------------------------
section "Setup Assistant: no account, _mbsetupuser on the console"
run_case setup $'_mbsetupuser 248\nroot 0' _mbsetupuser 1
[[ "$RC" -eq 0 ]] && ok "installer exits 0" \
    || bad "installer exited $RC: $(printf '%s\n' "$OUT" | tail -3 | tr '\n' ' ')"
[[ "$REBOOTS" -eq 1 ]] && ok "the Mac is rebooted once after sealing" \
    || bad "reboot ran $REBOOTS time(s), want 1"
echo "$OUT" | grep -q 'Setup Assistant: rebooting' \
    && ok "the report says Setup Assistant will reboot" \
    || bad "Setup Assistant reboot line missing"
echo "$OUT" | grep -q 'Choose 1-2' \
    && bad "the mode question was asked with no account" \
    || ok "the mode question is skipped with no account"
echo "$OUT" | grep -q 'system-wide (every account)' \
    && ok "mode is system-wide with no account" \
    || bad "mode with no account was not system-wide"

# ---------------------------------------------------------------------------
section "Setup Assistant: detected by the running Setup Assistant.app"
run_case pgrep $'_mbsetupuser 248\nroot 0' "$(/usr/bin/id -un)" 0
[[ "$RC" -eq 0 && "$REBOOTS" -eq 1 ]] && ok "pgrep match still reboots once" \
    || bad "pgrep match: rc=$RC reboots=$REBOOTS"

# ---------------------------------------------------------------------------
section "Normal Mac: one real account"
run_case normal "$(/usr/bin/id -un) $(/usr/bin/id -u)" "$(/usr/bin/id -un)" 0
[[ "$RC" -eq 0 ]] && ok "installer exits 0" || bad "installer exited $RC"
[[ "$REBOOTS" -eq 0 ]] && ok "a normal install never reboots" \
    || bad "a normal install rebooted $REBOOTS time(s)"
echo "$OUT" | grep -q 'Setup Assistant: rebooting' \
    && bad "normal install printed the Setup Assistant reboot line" \
    || ok "no Setup Assistant line on a normal Mac"
echo "$OUT" | grep -q 'REBOOT REQUIRED' \
    && ok "normal install asks for the reboot" \
    || bad "REBOOT REQUIRED missing on a normal Mac"

# ---------------------------------------------------------------------------
section "No account yet, but not Setup Assistant"
run_case nouser $'_mbsetupuser 248\nroot 0' "$(/usr/bin/id -un)" 1
[[ "$REBOOTS" -eq 0 ]] && ok "no reboot without the Setup Assistant user or app" \
    || bad "rebooted $REBOOTS time(s) outside Setup Assistant"

# ---------------------------------------------------------------------------
section "Old files from earlier versions"
run_case legacy "$(/usr/bin/id -un) $(/usr/bin/id -u)" "$(/usr/bin/id -un)" 0 1
[[ "$RC" -eq 0 ]] && ok "installer exits 0" \
    || bad "installer exited $RC: $(printf '%s\n' "$OUT" | tail -3 | tr '\n' ' ')"
missing=0
for f in "$ROOT/Library/Scripts/mstr-tui.sh" \
         "$ROOT/Library/LaunchDaemons/com.disable-screentime.resume.plist" \
         "$PREFS/com.disable-screentime.scope" \
         "$PREFS/com.disable-screentime.jobs" \
         "$PREFS/com.disable-screentime.pause"; do
    [[ -e "$f" ]] && missing=1
done
[[ "$missing" -eq 0 ]] && ok "installer removes old TUI, resume job, scope, jobs and pause files" \
    || bad "an old file is still present after install"
[[ -f "$ROOT/Library/Scripts/mstr-paths.sh" ]] && ok "installer installs mstr-paths.sh" \
    || bad "mstr-paths.sh was not installed"

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
