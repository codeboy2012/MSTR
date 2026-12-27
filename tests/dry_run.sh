#!/bin/bash
#
# dry_run.sh -- install.sh --dry-run and mstr apply --dry-run in a sandbox.
#
#     bash tests/dry_run.sh        (tests/run.sh calls this)
#
# The sandbox copies install.sh and rewrites /Library and /usr/local into a
# temp tree, uses a small stub for the patch library, and runs as a normal
# account. Previews must list services, files, snapshot and reboot, and must
# leave both the temp root and the preference directory untouched.

set -uo pipefail

cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1
SH=/bin/bash
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0
ok()  { printf '  ok    %s\n' "$1"; pass=$((pass + 1)); }
bad() { printf '  FAIL  %s\n' "$1"; fail=$((fail + 1)); }
section() { printf '\n%s\n' "$1"; }

printf 'MSTR dry-run sandbox -- /bin/bash %s\n' "$("$SH" -c 'echo $BASH_VERSION')"

SRC="$TMP/src"
ROOT="$TMP/root"
BIN="$TMP/bin"
ME="$(id -un)"
mkdir -p "$SRC/lib" "$SRC/bin" "$SRC/patches" "$ROOT" "$BIN"
cp install.sh "$SRC/install.sh"
cp bin/mstr "$SRC/bin/mstr"
cp lib/*.sh lib/*.plist "$SRC/lib/"
cp patches/*.patch "$SRC/patches/"
mv "$SRC/lib/disable-screentime.sh" "$SRC/lib/real-disable-screentime.sh"

# Move every real write path out of /Library and /usr/local.
sed -e "s#/System/Library#@@SYSLIB@@#g" \
    -e "s#/Library#$ROOT/Library#g" -e "s#/usr/local#$ROOT/usr/local#g" \
    -e "s#@@SYSLIB@@#/System/Library#g" \
    "$SRC/install.sh" > "$SRC/install.sh.new"
mv "$SRC/install.sh.new" "$SRC/install.sh"

# The stub keeps --list real (it reads the copied patch files) and supplies
# controlled --status, --print-volume and --global --check answers.
cat > "$SRC/lib/disable-screentime.sh" <<'STUB'
#!/bin/bash
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
args=" $* "
case "$args" in
    *" --list "*)
        exec /bin/bash "$here/real-disable-screentime.sh" "$@"
        ;;
    *" --gap "*)
        exec /bin/bash "$here/real-disable-screentime.sh" "$@"
        ;;
    *" --status "*)
        /bin/bash "$here/real-disable-screentime.sh" --list \
            | while IFS=$'\t' read -r kind label scopes title; do
                present="${MSTR_TEST_PRESENT:-1}"
                disabled=0
                case " ${MSTR_TEST_DISABLED:-} " in *" $label "*) disabled=1 ;; esac
                printf '%s\t%s\t%s\tb\tx\t%s\ts\td\t%s\t%s\t0\n' \
                    "$kind" "$label" "$title" "$scopes" "$present" "$disabled"
            done
        exit 0
        ;;
    *" --print-volume "*)
        printf '%s\n' "${MSTR_TEST_VOLUME:-/dev/disk9s1s1}"
        exit 0
        ;;
    *" --check "*)
        exit "${MSTR_TEST_GLOBAL_CHECK_RC:-1}"
        ;;
esac
exit 0
STUB
chmod +x "$SRC/lib/disable-screentime.sh"

# PATH stubs for the security state and macOS version.
cat > "$BIN/csrutil" <<'STUB'
#!/bin/bash
sip="${MSTR_TEST_SIP:-disabled}"
arv="${MSTR_TEST_ARV:-disabled}"
[[ "$sip" == on ]] && sip=enabled
[[ "$arv" == on ]] && arv=enabled
case "$*" in
    *authenticated-root*) echo "Authenticated Root status: $arv" ;;
    *) echo "System Integrity Protection status: $sip." ;;
esac
STUB
cat > "$BIN/fdesetup" <<'STUB'
#!/bin/bash
if [[ "${MSTR_TEST_FV:-off}" == on ]]; then echo "FileVault is On."; else echo "FileVault is Off."; fi
STUB
cat > "$BIN/profiles" <<'STUB'
#!/bin/bash
echo "MDM enrollment: ${MSTR_TEST_MDM:-No}"
STUB
cat > "$BIN/sw_vers" <<'STUB'
#!/bin/bash
case "${1:-}" in
    -productVersion) echo "27.3.1" ;;
    -buildVersion)   echo "26C91" ;;
    *) echo "macOS" ;;
esac
STUB
chmod +x "$BIN"/*

# Seed the temp root: two files match the clone (unchanged), two are stale
# (update / remove), the rest are missing (install).
mkdir -p "$ROOT/Library/Scripts" "$ROOT/Library/LaunchDaemons" \
    "$ROOT/Library/LaunchAgents" "$ROOT/usr/local/bin"
cp "$SRC/lib/mstr-tui.sh" "$ROOT/Library/Scripts/mstr-tui.sh"
cp "$SRC/bin/mstr" "$ROOT/usr/local/bin/mstr"
printf 'stale daemon\n' > "$ROOT/Library/LaunchDaemons/com.disable-screentime.plist"
printf 'stale agent\n' > "$ROOT/Library/LaunchAgents/com.disable-screentime.user.plist"
cp -R "$ROOT" "$TMP/root-before"

has()    { grep -qF -- "$3" <<<"$2"; }
hasnot() { ! grep -qF -- "$3" <<<"$2"; }
file_has() {   # out action path
    local line
    line="  $(printf '%-10s' "$2") $3"
    grep -qF -- "$line" <<<"$1"
}
like() { grep -qE -- "$2" <<<"$1"; }

snap_prefs() { cp -R "$1" "$TMP/before-$(basename "$1")"; }
same_prefs() {   # label prefs
    if diff -r "$TMP/before-$(basename "$2")" "$2" >/dev/null 2>&1; then
        ok "$1"
    else
        bad "$1 (preferences changed)"
    fi
}
empty_prefs() {   # label prefs
    if [[ -z "$(ls -A "$2" 2>/dev/null)" ]]; then ok "$1"; else bad "$1 (preferences written)"; fi
}

run_install() {   # prefs args...
    local prefs="$1"; shift
    env PATH="$BIN:$PATH" MSTR_PREFS="$prefs" SUDO_USER="$ME" \
        "$SH" "$SRC/install.sh" "$@" 2>&1
}
run_apply() {   # prefs args...
    local prefs="$1"; shift
    env PATH="$BIN:$PATH" MSTR_PREFS="$prefs" SUDO_USER="$ME" \
        MSTR_LAUNCHDAEMONS="$TMP/launchd" \
        "$SH" "$SRC/bin/mstr" apply "$@" 2>&1
}

ST_LABELS="com.apple.ScreenTimeAgent com.apple.ScreenTimeSettingsAgent com.apple.UsageTrackingAgent com.apple.RemoteManagementAgent com.apple.remotemanagementd com.apple.dmd"

# ---------------------------------------------------------------------------
section "install --dry-run: global plan"
P="$TMP/prefs-ig"
mkdir -p "$P"
out=$(run_install "$P" --dry-run --scope=screentime --global)
rc=$?
[[ "$rc" -eq 0 ]] && ok "exits 0 without root" || bad "install preview exited $rc: $(tail -2 <<<"$out" | tr '\n' ' ')"
has "$out" "$out" "Dry run -- nothing will be changed" && ok "prints the dry-run banner" || bad "dry-run banner missing"
has "$out" "$out" "scope: Screen Time only" && ok "honours --scope=screentime" || bad "scope line missing"
has "$out" "$out" "mode: system-wide (every account)" && ok "honours --global" || bad "mode line missing"
hasnot "$out" "$out" "Run as root" && ok "does not ask for root" || bad "preview demanded root"
hasnot "$out" "$out" "Type yes to continue" && ok "skips the yes acknowledgement" || bad "preview asked for yes"
hasnot "$out" "$out" "checking for updates" && ok "preview does not update the clone" || bad "preview tried to update"
has "$out" "$out" "Services (6 in plan)" && ok "lists the 6 screentime services" || bad "service count missing"
n=$(grep -c '^  switch off' <<<"$out" || true)
[[ "$n" -eq 6 ]] && ok "all 6 services would be switched off" || bad "$n services switch off, want 6"
file_has "$out" install "$ROOT/Library/Scripts/disable-screentime.sh" \
    && ok "lists the patch script as install" || bad "patch script install line missing"
file_has "$out" unchanged "$ROOT/Library/Scripts/mstr-tui.sh" \
    && ok "lists an identical file as unchanged" || bad "unchanged file line missing"
file_has "$out" update "$ROOT/Library/LaunchDaemons/com.disable-screentime.plist" \
    && ok "lists a changed daemon plist as update" || bad "daemon update line missing"
file_has "$out" remove "$ROOT/Library/LaunchAgents/com.disable-screentime.user.plist" \
    && ok "lists the old login agent as remove" || bad "login agent remove line missing"
file_has "$out" install "$ROOT/Library/Scripts/patches/01-com.apple.ScreenTimeAgent.patch" \
    && ok "lists every patch record" || bad "patch record line missing"
file_has "$out" write "$P/com.disable-screentime.scope" \
    && ok "lists the scope file as write" || bad "scope write line missing"
file_has "$out" write "$P/com.disable-screentime.state" \
    && ok "lists the state file as write" || bad "state write line missing"
has "$out" "$out" "$P/com.disable-screentime.state (pending=1)" \
    && ok "state records a pending reboot" || bad "state pending=1 missing"
file_has "$out" write "$P/com.disable-screentime.orig" \
    && ok "lists the original-value record" || bad "orig write line missing"
like "$out" "rotate +/var/log/disable-screentime\\.log \\(only if over 256 KiB\\)" \
    && ok "lists the optional log rotation" || bad "log rotation line missing"
like "$out" "enable +system/com\\.disable-screentime" \
    && ok "lists the boot daemon enable step" || bad "daemon enable step missing"
like "$out" "bootstrap +system .*com\\.disable-screentime\\.plist" \
    && ok "lists the boot daemon bootstrap step" || bad "daemon bootstrap step missing"
has "$out" "$out" "/System/Library/LaunchAgents/com.apple.dmd.agent.plist" \
    && ok "uses the real plist name for com.apple.dmd" || bad "dmd.agent.plist missing from snapshot list"
has "$out" "$out" "/System/Library/LaunchDaemons/com.apple.remotemanagementd.plist" \
    && ok "lists the shared daemon plist" || bad "daemon plist missing"
has "$out" "$out" "mount the System volume (/dev/disk9s1s1) read-write" \
    && ok "names the System volume to mount" || bad "volume mount line missing"
has "$out" "$out" "seal a new boot snapshot" \
    && ok "lists the snapshot seal step" || bad "snapshot seal line missing"
has "$out" "$out" "one reboot required after sealing the new snapshot" \
    && ok "lists the one reboot step" || bad "reboot line missing"
has "$out" "$out" "Nothing was changed. Drop --dry-run to do it." \
    && ok "says nothing was changed" || bad "closing line missing"
empty_prefs "leaves the preference directory empty" "$P"

# ---------------------------------------------------------------------------
section "install --dry-run: manual pick and invalid options"
P="$TMP/prefs-ij"
mkdir -p "$P"
out=$(run_install "$P" --dry-run --jobs=com.apple.ScreenTimeAgent,com.apple.familycircled --global)
rc=$?
[[ "$rc" -eq 0 ]] && ok "--jobs preview exits 0" || bad "--jobs preview exited $rc"
has "$out" "$out" "scope: Manual (2 services)" && ok "shows the manual scope" || bad "manual scope label missing"
has "$out" "$out" "Services (2 in plan)" && ok "lists exactly the picked services" || bad "manual service count missing"
n=$(grep -c '^  switch off' <<<"$out" || true)
[[ "$n" -eq 2 ]] && ok "both picked services would be switched off" || bad "$n manual services switch off, want 2"
file_has "$out" write "$P/com.disable-screentime.jobs" \
    && ok "lists the manual jobs file as write" || bad "jobs write line missing"
empty_prefs "manual preview writes no files" "$P"

P="$TMP/prefs-ic"
mkdir -p "$P"
out=$(run_install "$P" --dry-run --scope=custom --global </dev/null)
rc=$?
[[ "$rc" -eq 1 ]] && has "$out" "$out" "manual mode needs a terminal, or --jobs" \
    && ok "custom without a saved pick fails" || bad "custom without a pick should fail (exit $rc)"
empty_prefs "failed custom preview writes nothing" "$P"

printf 'com.apple.ScreenTimeAgent\n' > "$P/com.disable-screentime.jobs"
printf 'custom\n' > "$P/com.disable-screentime.scope"
snap_prefs "$P"
out=$(run_install "$P" --dry-run --scope=custom --global </dev/null)
rc=$?
[[ "$rc" -eq 0 ]] && has "$out" "$out" "Services (1 in plan)" \
    && ok "custom reads the saved manual pick" || bad "saved custom pick failed (exit $rc)"
file_has "$out" unchanged "$P/com.disable-screentime.jobs" \
    && ok "saved pick is reported unchanged" || bad "saved pick should be unchanged"
same_prefs "saved custom preview leaves preferences alone" "$P"

out=$(run_install "$TMP/prefs-ig" --dry-run --scope=bogus --global)
rc=$?
[[ "$rc" -eq 1 ]] && has "$out" "$out" "Invalid scope: bogus" \
    && ok "invalid scope is rejected" || bad "invalid scope was not rejected (exit $rc)"
out=$(run_install "$TMP/prefs-ig" --dry-run --user=nobody --global)
rc=$?
[[ "$rc" -eq 2 ]] && ok "--user must be numeric" || bad "--user=nobody exited $rc, want 2"
out=$(run_install "$TMP/prefs-ig" --dry-run --global --user=501)
rc=$?
[[ "$rc" -eq 2 ]] && ok "--global and --user are rejected together" || bad "conflicting modes exited $rc, want 2"

# ---------------------------------------------------------------------------
section "install --dry-run: pause, patched and pending state"
P="$TMP/prefs-ip"
mkdir -p "$P"
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$P/com.disable-screentime.pause"
snap_prefs "$P"
out=$(run_install "$P" --dry-run --scope=screentime --global)
n=$(grep -c '^  paused, stays on' <<<"$out" || true)
[[ "$n" -eq 6 ]] && ok "paused preview leaves all 6 services on" || bad "$n paused services, want 6"
has "$out" "$out" "[paused]" && ok "reports the active pause" || bad "pause readiness line missing"
if file_has "$out" write "$P/com.disable-screentime.state"; then bad "paused preview plans a state write"; else ok "paused preview plans no state write"; fi
if file_has "$out" write "$P/com.disable-screentime.orig"; then bad "paused preview plans an orig write"; else ok "paused preview plans no orig write"; fi
has "$out" "$out" "none while paused" && ok "paused preview has no snapshot or reboot" || bad "paused snapshot line missing"
same_prefs "paused preview leaves preferences alone" "$P"

P="$TMP/prefs-ia"
mkdir -p "$P"
printf 'global\n' > "$P/com.disable-screentime.mode"
printf 'screentime\n' > "$P/com.disable-screentime.scope"
printf 'pending=0\n' > "$P/com.disable-screentime.state"
snap_prefs "$P"
out=$(env MSTR_TEST_DISABLED="$ST_LABELS" PATH="$BIN:$PATH" MSTR_PREFS="$P" SUDO_USER="$ME" \
    "$SH" "$SRC/install.sh" --dry-run --scope=screentime --global 2>&1)
n=$(grep -c '^  already off' <<<"$out" || true)
[[ "$n" -eq 6 ]] && ok "already-patched preview reports 6 services off" || bad "$n already-off services, want 6"
has "$out" "$out" "none: the running snapshot already has the patch." \
    && ok "already-patched preview needs no snapshot" || bad "already-patched snapshot line missing"
has "$out" "$out" "none: the running snapshot is already patched." \
    && ok "already-patched preview needs no reboot" || bad "already-patched reboot line missing"
if file_has "$out" write "$P/com.disable-screentime.orig"; then bad "already patched plans an orig write"; else ok "already patched plans no orig write"; fi
file_has "$out" write "$P/com.disable-screentime.state" \
    && ok "already-patched preview clears pending state" || bad "pending=0 write line missing"
same_prefs "already-patched preview leaves preferences alone" "$P"

printf 'pending=1\n' > "$P/com.disable-screentime.state"
cp "$P/com.disable-screentime.state" "$TMP/before-pending-state"
cp -R "$P" "$TMP/before-prefs-iap"
out=$(env MSTR_TEST_DISABLED="$ST_LABELS" PATH="$BIN:$PATH" MSTR_PREFS="$P" SUDO_USER="$ME" \
    "$SH" "$SRC/install.sh" --dry-run --scope=screentime --global 2>&1)
has "$out" "$out" "check the System volume" \
    && ok "pending preview checks the System volume" || bad "pending volume-check line missing"
has "$out" "$out" "System volume files to check:" \
    && ok "pending preview lists files to check" || bad "pending file-check list missing"
has "$out" "$out" "/System/Library/LaunchAgents/com.apple.dmd.agent.plist" \
    && ok "pending file list uses the real plist name" || bad "pending dmd plist missing"
has "$out" "$out" "one reboot is already pending" \
    && ok "pending preview reports the pending reboot" || bad "pending reboot line missing"
has "$out" "$out" "(pending=0 or 1 after the volume check)" \
    && ok "pending preview says the volume check decides" || bad "pending state line missing"
if diff -r "$TMP/before-prefs-iap" "$P" >/dev/null 2>&1; then ok "pending preview leaves preferences alone"; else bad "pending preview changed preferences"; fi

# Pending seal with an unpatched running snapshot: the volume may already be
# patched, so the preview must not promise a new snapshot.
P="$TMP/prefs-iup"
mkdir -p "$P"
printf 'pending=1\n' > "$P/com.disable-screentime.state"
snap_prefs "$P"
out=$(run_install "$P" --dry-run --scope=screentime --global)
has "$out" "$out" "check the System volume; a sealed snapshot is already waiting for a reboot." \
    && ok "unpatched pending preview checks the volume first" || bad "unpatched pending volume line missing"
has "$out" "$out" "If the volume matches, no new snapshot is needed; if not, patch it and seal one." \
    && ok "unpatched pending preview allows for no new snapshot" || bad "unpatched pending snapshot wording missing"
hasnot "$out" "$out" "mount the System volume" \
    && ok "unpatched pending preview does not promise a mount" || bad "unpatched pending preview promised a mount"
same_prefs "unpatched pending preview leaves preferences alone" "$P"

# Coming from per-account mode, the real installer clears the old overrides.
P="$TMP/prefs-iold"
mkdir -p "$P"
printf 'user\n' > "$P/com.disable-screentime.mode"
printf '502\n' > "$P/com.disable-screentime.uid"
printf 'screentime\n' > "$P/com.disable-screentime.scope"
snap_prefs "$P"
out=$(run_install "$P" --dry-run --scope=screentime --global)
like "$out" "re-enable +gui/502 per-account overrides for scope everything \\(previous install\\)" \
    && ok "lists clearing old per-account overrides" || bad "old override cleanup line missing"
file_has "$out" remove "$P/com.disable-screentime.uid" \
    && ok "lists removing the old per-account uid file" || bad "old uid remove line missing"
same_prefs "old per-account preview leaves preferences alone" "$P"

# ---------------------------------------------------------------------------
section "install --dry-run: blockers and per-account mode"
P="$TMP/prefs-ib"
mkdir -p "$P"
out=$(env MSTR_TEST_SIP=on PATH="$BIN:$PATH" MSTR_PREFS="$P" SUDO_USER="$ME" \
    "$SH" "$SRC/install.sh" --dry-run --scope=screentime --global 2>&1)
rc=$?
[[ "$rc" -eq 0 ]] && has "$out" "$out" "[blocked] SIP filesystem protections are still on" \
    && has "$out" "$out" "Fix the blocked lines above before a real run." \
    && has "$out" "$out" "The plan below shows what a real run would do after you fix them." \
    && ok "SIP on is shown as a blocker" || bad "SIP blocker missing (exit $rc)"
empty_prefs "blocked preview writes nothing" "$P"

P="$TMP/prefs-nojobs"
mkdir -p "$P"
out=$(env MSTR_TEST_PRESENT=0 PATH="$BIN:$PATH" MSTR_PREFS="$P" SUDO_USER="$ME" \
    "$SH" "$SRC/install.sh" --dry-run --scope=screentime --global 2>&1)
has "$out" "$out" "[blocked] no selected Screen Time jobs found" \
    && ok "missing jobs are shown as a blocker" || bad "missing-jobs blocker absent"
has "$out" "$out" "none: a real run would stop because there are no selected jobs." \
    && ok "missing jobs means no snapshot" || bad "missing-jobs snapshot line absent"
has "$out" "$out" "none: the real run would stop before patching." \
    && ok "missing jobs means no reboot" || bad "missing-jobs reboot line absent"
empty_prefs "missing-jobs preview writes nothing" "$P"

P="$TMP/prefs-iu"
mkdir -p "$P"
out=$(run_install "$P" --dry-run --scope=screentime --per-user)
rc=$?
[[ "$rc" -eq 0 ]] && like "$out" "mode: per-account \\($ME only\\)" \
    && ok "per-account preview runs without root" || bad "per-account preview failed (exit $rc)"
n=$(grep -c '^  switch off' <<<"$out" || true)
[[ "$n" -eq 5 ]] && ok "per-account switches off 5 agents" || bad "$n per-account agents switch off, want 5"
like "$out" "shared, stays on +com\\.apple\\.remotemanagementd" \
    && ok "shared daemon is listed as staying on" || bad "shared daemon line missing"
has "$out" "$out" "Per-account gap: these shared system daemons stay running." \
    && ok "per-account preview shows the gap heading" || bad "per-account gap heading missing"
has "$out" "$out" "com.apple.remotemanagementd: declarations still sync and store." \
    && ok "per-account preview names the Remote Management gap" || bad "per-account remote gap missing"
has "$out" "$out" "RemoteManagementAgent is off, so user-scope declarations do not apply." \
    && ok "per-account preview says the Remote Management user agent is off" || bad "per-account remote agent gap missing"
has "$out" "$out" "com.apple.familycontrols (not in this scope): legacy Family Controls limits can still apply" \
    && ok "screentime preview notes the out-of-scope Family Controls gap" || bad "screentime preview missed the Family Controls gap"
has "$out" "$out" "App Store and media restrictions" \
    && ok "per-account gap lists the legacy restriction types" || bad "per-account gap restriction list missing"
file_has "$out" install "$ROOT/Library/Scripts/disable-screentime-login.sh" \
    && ok "lists the login agent script as install" || bad "login script line missing"
file_has "$out" update "$ROOT/Library/LaunchAgents/com.disable-screentime.user.plist" \
    && ok "lists the login agent plist as update" || bad "user agent update line missing"
file_has "$out" remove "$ROOT/Library/LaunchDaemons/com.disable-screentime.plist" \
    && ok "lists the boot daemon as remove" || bad "daemon remove line missing"
file_has "$out" write "$P/com.disable-screentime.uid" \
    && ok "lists the account uid file" || bad "uid write line missing"
like "$out" "bootout +system/com\\.disable-screentime \\(if loaded\\)" \
    && ok "lists unloading the boot daemon" || bad "daemon bootout step missing"
like "$out" "enable +gui/[0-9]+/com\\.disable-screentime\\.user" \
    && ok "lists enabling the login agent" || bad "login agent enable step missing"
like "$out" "bootstrap +gui/[0-9]+ .*com\\.disable-screentime\\.user\\.plist" \
    && ok "lists bootstrapping the login agent" || bad "login agent bootstrap step missing"
has "$out" "$out" "none: per-account mode writes no System volume files and seals no snapshot." \
    && ok "per-account preview has no snapshot" || bad "per-account snapshot line missing"
has "$out" "$out" "none: per-account mode needs no reboot." \
    && ok "per-account preview has no reboot" || bad "per-account reboot line missing"
hasnot "$out" "$out" "REBOOT REQUIRED" && ok "per-account preview never asks for a reboot" || bad "per-account preview asked for a reboot"
empty_prefs "per-account preview writes nothing" "$P"

P="$TMP/prefs-iuall"
mkdir -p "$P"
out=$(run_install "$P" --dry-run --scope=all --per-user)
rc=$?
[[ "$rc" -eq 0 ]] && has "$out" "$out" "Services (12 in plan)" \
    && ok "per-account all preview lists 12 services" || bad "per-account all preview failed (exit $rc)"
n=$(grep -c '^  shared, stays on' <<<"$out" || true)
[[ "$n" -eq 2 ]] && ok "per-account all preview leaves both shared daemons on" || bad "$n shared daemons listed, want 2"
has "$out" "$out" "com.apple.familycontrols: legacy Family Controls limits can still apply" \
    && ok "per-account all preview names the Family Controls gap" || bad "Family Controls gap missing"
has "$out" "$out" "com.apple.remotemanagementd: declarations still sync and store." \
    && ok "per-account all preview names the Remote Management gap" || bad "Remote Management gap missing"
has "$out" "$out" "RemoteManagementAgent is off, so user-scope declarations do not apply." \
    && ok "per-account all preview says the user agent is off" || bad "user agent gap missing"
empty_prefs "per-account all preview writes nothing" "$P"

out=$(env MSTR_TEST_GLOBAL_CHECK_RC=0 PATH="$BIN:$PATH" MSTR_PREFS="$P" SUDO_USER="$ME" \
    "$SH" "$SRC/install.sh" --dry-run --scope=screentime --per-user 2>&1)
rc=$?
[[ "$rc" -eq 0 ]] && has "$out" "$out" "[blocked] this Mac is already patched system-wide" \
    && ok "system-wide patch blocks a per-account preview" || bad "system-wide guard blocker missing (exit $rc)"

# ---------------------------------------------------------------------------
section "mstr apply --dry-run: global plan"
P="$TMP/prefs-mg"
mkdir -p "$P"
out=$(run_apply "$P" --dry-run --scope=screentime)
rc=$?
[[ "$rc" -eq 0 ]] && ok "apply preview exits 0 without root" || bad "apply preview exited $rc: $(tail -2 <<<"$out" | tr '\n' ' ')"
has "$out" "$out" "Dry run -- nothing will be changed" && ok "apply preview prints the banner" || bad "apply banner missing"
has "$out" "$out" "Services (6 in plan)" && ok "apply preview lists 6 screentime services" || bad "apply service count missing"
n=$(grep -c '^  switch off' <<<"$out" || true)
[[ "$n" -eq 6 ]] && ok "apply preview switches off 6 services" || bad "$n apply services switch off, want 6"
file_has "$out" write "$P/com.disable-screentime.state" \
    && ok "apply preview lists the state file" || bad "apply state write missing"
has "$out" "$out" "$P/com.disable-screentime.state (pending=1)" \
    && ok "apply state records a pending reboot" || bad "apply pending=1 missing"
file_has "$out" write "$P/com.disable-screentime.orig" \
    && ok "apply preview lists the original-value record" || bad "apply orig write missing"
has "$out" "$out" "/System/Library/LaunchAgents/com.apple.dmd.agent.plist" \
    && ok "apply snapshot uses the real dmd plist name" || bad "apply dmd plist missing"
has "$out" "$out" "mount the System volume (/dev/disk9s1s1) read-write" \
    && ok "apply preview names the System volume" || bad "apply volume line missing"
has "$out" "$out" "seal a new boot snapshot" \
    && ok "apply preview lists the snapshot seal" || bad "apply snapshot seal missing"
has "$out" "$out" "one reboot required after sealing the new snapshot" \
    && ok "apply preview lists the reboot step" || bad "apply reboot line missing"
like "$out" "rotate +/var/log/disable-screentime\\.log \\(only if over 256 KiB\\)" \
    && ok "apply preview lists the optional log rotation" || bad "apply log rotation line missing"
has "$out" "$out" "none: mstr apply does not load or unload launchd jobs." \
    && ok "apply preview says it changes no launchd jobs" || bad "apply launchd none line missing"
has "$out" "$out" "Nothing was changed. Drop --dry-run to do it." \
    && ok "apply preview says nothing changed" || bad "apply closing line missing"
empty_prefs "apply preview leaves preferences empty" "$P"

P="$TMP/prefs-mj"
mkdir -p "$P"
out=$(run_apply "$P" --dry-run --jobs=com.apple.ScreenTimeAgent,com.apple.familycircled)
rc=$?
[[ "$rc" -eq 0 ]] && has "$out" "$out" "scope: custom" \
    && has "$out" "$out" "Services (2 in plan)" \
    && ok "apply --jobs previews exactly the picked services" || bad "apply --jobs preview failed (exit $rc)"
file_has "$out" write "$P/com.disable-screentime.jobs" \
    && ok "apply --jobs preview lists the jobs file" || bad "apply jobs write line missing"
file_has "$out" write "$P/com.disable-screentime.scope" \
    && ok "apply --jobs preview lists the scope file" || bad "apply scope write line missing"
empty_prefs "apply --jobs preview writes no files" "$P"

out=$(run_apply "$TMP/prefs-mg" --dry-run --jobs=bogus)
rc=$?
[[ "$rc" -eq 1 ]] && has "$out" "$out" "unknown service: bogus" \
    && ok "apply rejects an unknown service" || bad "apply accepted an unknown service (exit $rc)"
out=$(run_apply "$TMP/prefs-mg" --dry-run --scope=bogus)
rc=$?
[[ "$rc" -eq 1 ]] && has "$out" "$out" "invalid scope for apply: bogus" \
    && ok "apply rejects an invalid scope" || bad "apply accepted an invalid scope (exit $rc)"

P="$TMP/prefs-mc"
mkdir -p "$P"
out=$(run_apply "$P" --dry-run --scope=custom)
rc=$?
[[ "$rc" -eq 1 ]] && has "$out" "$out" "no manual selection is saved on this Mac" \
    && ok "apply custom fails without a saved pick" || bad "apply custom without pick failed (exit $rc)"
empty_prefs "failed apply custom writes nothing" "$P"

printf 'com.apple.ScreenTimeAgent\n' > "$P/com.disable-screentime.jobs"
printf 'custom\n' > "$P/com.disable-screentime.scope"
snap_prefs "$P"
out=$(run_apply "$P" --dry-run)
rc=$?
[[ "$rc" -eq 0 ]] && has "$out" "$out" "Services (1 in plan)" \
    && ok "apply reads the saved manual pick" || bad "apply saved custom pick failed (exit $rc)"
hasnot "$out" "$out" "$P/com.disable-screentime.jobs" \
    && ok "apply saved custom preview does not rewrite jobs" || bad "apply listed a jobs write"
same_prefs "apply saved custom preview leaves preferences alone" "$P"

P="$TMP/prefs-mr"
mkdir -p "$P"
snap_prefs "$P"
out=$(run_apply "$P" --scope=screentime)
rc=$?
[[ "$rc" -eq 1 ]] && has "$out" "$out" "This needs root: sudo mstr apply" \
    && ok "real mstr apply still requires root" || bad "real mstr apply root check failed (exit $rc)"
empty_prefs "refused real apply writes nothing" "$P"

# ---------------------------------------------------------------------------
section "mstr apply --dry-run: pause, patched and pending state"
P="$TMP/prefs-mp"
mkdir -p "$P"
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$P/com.disable-screentime.pause"
snap_prefs "$P"
out=$(run_apply "$P" --dry-run --scope=screentime)
n=$(grep -c '^  paused, stays on' <<<"$out" || true)
[[ "$n" -eq 6 ]] && ok "paused apply preview leaves 6 services on" || bad "$n paused apply services, want 6"
has "$out" "$out" "none while paused" && ok "paused apply preview has no snapshot or reboot" || bad "paused apply snapshot line missing"
has "$out" "$out" "paused; a real run leaves them unchanged" \
    && ok "paused apply preview lists no file writes" || bad "paused apply files line missing"
if file_has "$out" write "$P/com.disable-screentime.state"; then bad "paused apply preview plans a state write"; else ok "paused apply preview plans no state write"; fi
same_prefs "paused apply preview leaves preferences alone" "$P"

P="$TMP/prefs-ma"
mkdir -p "$P"
printf 'global\n' > "$P/com.disable-screentime.mode"
printf 'screentime\n' > "$P/com.disable-screentime.scope"
printf 'pending=0\n' > "$P/com.disable-screentime.state"
snap_prefs "$P"
out=$(env MSTR_TEST_DISABLED="$ST_LABELS" PATH="$BIN:$PATH" MSTR_PREFS="$P" SUDO_USER="$ME" \
    MSTR_LAUNCHDAEMONS="$TMP/launchd" "$SH" "$SRC/bin/mstr" apply --dry-run --scope=screentime 2>&1)
n=$(grep -c '^  already off' <<<"$out" || true)
[[ "$n" -eq 6 ]] && ok "already-patched apply reports 6 services off" || bad "$n already-off apply services, want 6"
has "$out" "$out" "none: the running snapshot already has the patch." \
    && ok "already-patched apply needs no snapshot" || bad "already-patched apply snapshot missing"
has "$out" "$out" "none: the running snapshot is already patched." \
    && ok "already-patched apply needs no reboot" || bad "already-patched apply reboot missing"
if file_has "$out" write "$P/com.disable-screentime.orig"; then bad "already-patched apply plans an orig write"; else ok "already-patched apply plans no orig write"; fi
same_prefs "already-patched apply preview leaves preferences alone" "$P"

printf 'pending=1\n' > "$P/com.disable-screentime.state"
cp -R "$P" "$TMP/before-prefs-map"
out=$(env MSTR_TEST_DISABLED="$ST_LABELS" PATH="$BIN:$PATH" MSTR_PREFS="$P" SUDO_USER="$ME" \
    MSTR_LAUNCHDAEMONS="$TMP/launchd" "$SH" "$SRC/bin/mstr" apply --dry-run --scope=screentime 2>&1)
has "$out" "$out" "check the System volume" \
    && ok "pending apply checks the System volume" || bad "pending apply volume-check line missing"
has "$out" "$out" "one reboot is already pending" \
    && ok "pending apply reports the pending reboot" || bad "pending apply reboot line missing"
has "$out" "$out" "(pending=0 or 1 after the volume check)" \
    && ok "pending apply says the volume check decides" || bad "pending apply state line missing"
if diff -r "$TMP/before-prefs-map" "$P" >/dev/null 2>&1; then ok "pending apply preview leaves preferences alone"; else bad "pending apply changed preferences"; fi

# ---------------------------------------------------------------------------
section "mstr apply --dry-run: per-account and blockers"
P="$TMP/prefs-mu"
mkdir -p "$P"
printf 'user\n' > "$P/com.disable-screentime.mode"
printf '502\n' > "$P/com.disable-screentime.uid"
printf 'screentime\n' > "$P/com.disable-screentime.scope"
snap_prefs "$P"
out=$(run_apply "$P" --dry-run --scope=screentime)
rc=$?
[[ "$rc" -eq 0 ]] && has "$out" "$out" "mode: per-account (uid 502)" \
    && ok "apply preview reads per-account mode" || bad "apply per-account preview failed (exit $rc)"
like "$out" "shared, stays on +com\\.apple\\.remotemanagementd" \
    && ok "apply per-account keeps the shared daemon on" || bad "apply shared daemon line missing"
has "$out" "$out" "Per-account gap" \
    && ok "apply per-account preview shows the gap" || bad "apply per-account gap missing"
has "$out" "$out" "com.apple.remotemanagementd: declarations still sync and store." \
    && ok "apply per-account preview names the Remote Management gap" || bad "apply remote gap missing"
has "$out" "$out" "RemoteManagementAgent is off, so user-scope declarations do not apply." \
    && ok "apply per-account preview says the user agent is off" || bad "apply remote agent gap missing"
has "$out" "$out" "com.apple.familycontrols (not in this scope): legacy Family Controls limits can still apply" \
    && ok "apply per-account screentime preview notes the Family Controls gap" || bad "apply Family Controls gap missing"
n=$(grep -c '^  switch off' <<<"$out" || true)
[[ "$n" -eq 5 ]] && ok "apply per-account switches off 5 agents" || bad "$n apply per-account agents, want 5"
file_has "$out" write "$P/com.disable-screentime.state" \
    && ok "apply per-account lists the state file" || bad "apply per-account state missing"
has "$out" "$out" "(pending=0)" && ok "apply per-account writes pending=0" || bad "apply per-account pending=0 missing"
if file_has "$out" write "$P/com.disable-screentime.orig"; then bad "apply per-account plans an orig write"; else ok "apply per-account plans no orig write"; fi
has "$out" "$out" "gui/502" && ok "apply per-account names the gui domain" || bad "apply gui domain line missing"
like "$out" "per-account overrides in gui/502:" \
    && ok "apply per-account lists its launchd section" || bad "apply launchd header missing"
like "$out" "launchctl disable gui/502/com\\.apple\\.ScreenTimeAgent; launchctl bootout gui/502/com\\.apple\\.ScreenTimeAgent" \
    && ok "apply per-account lists each launchctl change" || bad "apply launchctl line missing"
has "$out" "$out" "none: per-account mode writes no System volume files and seals no snapshot." \
    && ok "apply per-account has no snapshot" || bad "apply per-account snapshot line missing"
has "$out" "$out" "none: per-account mode needs no reboot." \
    && ok "apply per-account has no reboot" || bad "apply per-account reboot line missing"
same_prefs "apply per-account preview leaves preferences alone" "$P"

out=$(run_apply "$P" --dry-run --scope=all)
rc=$?
[[ "$rc" -eq 0 ]] && has "$out" "$out" "Services (12 in plan)" \
    && ok "apply per-account all preview lists 12 services" || bad "apply per-account all preview failed (exit $rc)"
has "$out" "$out" "com.apple.familycontrols: legacy Family Controls limits can still apply" \
    && ok "apply per-account all preview names the Family Controls gap" || bad "apply Family Controls gap missing"
has "$out" "$out" "com.apple.remotemanagementd: declarations still sync and store." \
    && ok "apply per-account all preview names the Remote Management gap" || bad "apply Remote Management gap missing"
same_prefs "apply per-account all preview leaves preferences alone" "$P"

P="$TMP/prefs-mn"
mkdir -p "$P"
out=$(env MSTR_TEST_PRESENT=0 PATH="$BIN:$PATH" MSTR_PREFS="$P" SUDO_USER="$ME" \
    MSTR_LAUNCHDAEMONS="$TMP/launchd" "$SH" "$SRC/bin/mstr" apply --dry-run --scope=screentime 2>&1)
has "$out" "$out" "[blocked] no selected Screen Time jobs found" \
    && ok "apply shows missing jobs as a blocker" || bad "apply missing-jobs blocker absent"
has "$out" "$out" "none: a real run would stop because there are no selected jobs." \
    && ok "apply missing jobs means no snapshot" || bad "apply missing-jobs snapshot absent"
has "$out" "$out" "none: the real run would stop before patching." \
    && ok "apply missing jobs means no reboot" || bad "apply missing-jobs reboot absent"
empty_prefs "apply missing-jobs preview writes nothing" "$P"

P="$TMP/prefs-mb"
mkdir -p "$P"
out=$(env MSTR_TEST_SIP=on PATH="$BIN:$PATH" MSTR_PREFS="$P" SUDO_USER="$ME" \
    MSTR_LAUNCHDAEMONS="$TMP/launchd" "$SH" "$SRC/bin/mstr" apply --dry-run --scope=screentime 2>&1)
rc=$?
[[ "$rc" -eq 0 ]] && has "$out" "$out" "[blocked] SIP filesystem protections are still on" \
    && has "$out" "$out" "The plan below shows what a real run would do after you fix them." \
    && ok "apply shows SIP on as a blocker" || bad "apply SIP blocker missing (exit $rc)"
empty_prefs "blocked apply preview writes nothing" "$P"

# ---------------------------------------------------------------------------
section "no files changed"
if diff -r "$TMP/root-before" "$ROOT" >/dev/null 2>&1; then
    ok "every preview left the install tree untouched"
else
    bad "a preview changed files in the install tree"
fi

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
