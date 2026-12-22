#!/bin/bash
#
# MSTR regression suite -- no root, no reboots, no network.
#
#     bash tests/run.sh
#
# Covers what has actually broken or could break silently: the patch catalogue
# and its scope counts, --status columns, the custom-scope guard, the recorded
# original state, the MDM refusal, the multi-user notice, and every key the
# terminal app understands (driven through a pty under /bin/bash 3.2, which is
# where the fractional read-timeout bug lived).

set -uo pipefail

cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1
SH=/bin/bash
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0
skipped=0
ok()     { printf '  ok    %s\n' "$1"; pass=$((pass + 1)); }
bad()    { printf '  FAIL  %s\n' "$1"; fail=$((fail + 1)); }
skip()   { printf '  skip  %s\n' "$1"; skipped=$((skipped + 1)); }
section() { printf '\n%s\n' "$1"; }

printf 'MSTR tests -- /bin/bash %s\n' "$(/bin/bash -c 'echo $BASH_VERSION')"

# ---------------------------------------------------------------------------
section "syntax"
for f in install.sh uninstall.sh i lib/*.sh bin/mstr tests/run.sh tests/pause_resume.sh tests/patch_sandbox.sh tests/setup.sh tests/shellcheck.sh; do
    [[ -f "$f" ]] || continue
    if "$SH" -n "$f" 2>"$TMP/err"; then ok "bash -n $f"; else bad "bash -n $f: $(head -1 "$TMP/err")"; fi
done
for p in lib/*.plist; do
    [[ -f "$p" ]] || continue
    if plutil -lint "$p" >/dev/null 2>&1; then ok "plutil -lint $p"; else bad "plutil -lint $p"; fi
done
if command -v python3 >/dev/null 2>&1; then
    python3 -m py_compile tests/tui_keys.py tests/ask_mode.py tests/i_flow.py >/dev/null 2>&1 && ok "py_compile tests/ask_mode.py tests/i_flow.py tests/tui_keys.py" \
        || bad "py_compile tests/ask_mode.py tests/i_flow.py tests/tui_keys.py"
else
    skip "python3 not installed (pty key tests skipped)"
fi

if grep -rnE 'read [^|]*-t[[:space:]]+[0-9]+\.[0-9]+' install.sh uninstall.sh lib bin 2>/dev/null | grep -q .; then
    bad "fractional read timeout (bash 3.2 rejects it)"
else
    ok "no fractional read timeouts"
fi

# ---------------------------------------------------------------------------
section "catalogue"
rows=$("$SH" lib/disable-screentime.sh --list)
n=$(printf '%s\n' "$rows" | grep -c .)
[[ "$n" -eq 15 ]] && ok "--list has 15 services" || bad "--list has $n services, want 15"
badcols=$(printf '%s\n' "$rows" | awk -F'\t' 'NF != 4 { c++ } END { print c + 0 }')
[[ "$badcols" -eq 0 ]] && ok "--list rows have 4 fields" || bad "--list has $badcols rows with wrong field count"

count_scope() {
    "$SH" lib/disable-screentime.sh --list \
        | awk -F'\t' -v s="$1" '{ n = split($3, a, " "); for (i = 1; i <= n; i++) if (a[i] == s) c++ } END { print c + 0 }'
}
for want in "screentime 6" "family 8" "signout 1" "all 12" "everything 15"; do
    set -- $want
    got=$(count_scope "$1")
    [[ "$got" -eq "$2" ]] && ok "scope $1 = $2 services" || bad "scope $1 = $got services, want $2"
done

# ---------------------------------------------------------------------------
section "status"
status=$("$SH" lib/disable-screentime.sh --status)
rows=$(printf '%s\n' "$status" | grep -c .)
[[ "$rows" -eq 15 ]] && ok "--status has 15 rows" || bad "--status has $rows rows, want 15"
badcols=$(printf '%s\n' "$status" | awk -F'\t' 'NF != 11 { c++ } END { print c + 0 }')
[[ "$badcols" -eq 0 ]] && ok "--status rows have 11 fields" || bad "--status has $badcols rows with wrong field count"
printf '%s\n' "$status" | awk -F'\t' '$2 == "com.apple.familycircled" && $10 ~ /^[01]$/ { found = 1 } END { exit !found }' \
    && ok "--status reports familycircled state" || bad "--status missing familycircled"

# ---------------------------------------------------------------------------
section "state"
MSTR_PREFS="$TMP/prefs-empty" "$SH" lib/disable-screentime.sh --scope=custom >/dev/null 2>&1
[[ $? -eq 1 ]] && ok "custom scope without a saved pick fails" || bad "custom scope without a saved pick should fail"

mkdir -p "$TMP/prefs-orig"
printf 'com.apple.ScreenTimeAgent\ttrue\ncom.apple.ScreenTimeSettingsAgent\tunset\n' \
    > "$TMP/prefs-orig/com.disable-screentime.orig"
plan=$(MSTR_PREFS="$TMP/prefs-orig" "$SH" lib/disable-screentime.sh --scope=all --restore-plan)
printf '%s\n' "$plan" | grep -Fqx 'com.apple.ScreenTimeAgent	keep' \
    && ok "restore-plan keeps a job that was disabled before MSTR" \
    || bad "restore-plan did not keep a pre-disabled job"
printf '%s\n' "$plan" | grep -Fqx 'com.apple.ScreenTimeSettingsAgent	enable' \
    && ok "restore-plan re-enables a job MSTR patched" \
    || bad "restore-plan did not mark a patched job for re-enable"
n=$(printf '%s\n' "$plan" | grep -c .)
[[ "$n" -eq 12 ]] && ok "restore-plan covers the whole scope" || bad "restore-plan printed $n rows, want 12"

MSTR_PREFS="$TMP/prefs-empty" "$SH" install.sh --no-pull --check --scope=custom >/dev/null 2>&1
[[ $? -eq 2 ]] && ok "install --check exits 2 for custom without a pick" \
    || bad "install --check custom exit code was not 2"

"$SH" install.sh --no-pull --check --scope=all --ask-mode >"$TMP/ask.out" 2>&1 || true
grep -q 'Unknown option' "$TMP/ask.out" && bad "--ask-mode was rejected" \
    || ok "--ask-mode is accepted"

# ---------------------------------------------------------------------------
section "uninstall --dry-run"
mkdir -p "$TMP/prefs-un"
printf 'com.apple.ScreenTimeAgent\ttrue\ncom.apple.ScreenTimeSettingsAgent\tunset\n' \
    > "$TMP/prefs-un/com.disable-screentime.orig"
printf 'all\n' > "$TMP/prefs-un/com.disable-screentime.scope"
# A launchctl that would fail loudly if a dry run ever unloaded anything.
mkdir -p "$TMP/bin-nolaunch"
printf '#!/bin/bash\nexit 99\n' > "$TMP/bin-nolaunch/launchctl"
chmod +x "$TMP/bin-nolaunch/launchctl"
cp -R "$TMP/prefs-un" "$TMP/prefs-un.before"
out=$(PATH="$TMP/bin-nolaunch:$PATH" MSTR_PREFS="$TMP/prefs-un" \
    "$SH" uninstall.sh --no-pull --dry-run --scope=all 2>&1)
rc=$?
[[ "$rc" -eq 0 ]] && ok "uninstall --dry-run runs without root" \
    || bad "uninstall --dry-run exited $rc: $(printf '%s' "$out" | tail -2 | tr '\n' ' ')"
grep -q 'Dry run' <<<"$out" && ok "dry run says it is a dry run" \
    || bad "dry run banner missing"
grep -qE 'keep +com\.apple\.ScreenTimeAgent' <<<"$out" \
    && ok "dry run keeps a job that was disabled before MSTR" \
    || bad "dry run did not keep a pre-disabled job"
grep -qE 're-enable +com\.apple\.ScreenTimeSettingsAgent' <<<"$out" \
    && ok "dry run re-enables a job MSTR patched" \
    || bad "dry run did not re-enable a patched job"
grep -q 'Nothing was changed' <<<"$out" && ok "dry run says nothing changed" \
    || bad "dry run closing line missing"
if diff -r "$TMP/prefs-un.before" "$TMP/prefs-un" >/dev/null 2>&1; then
    ok "dry run leaves the recorded state alone"
else
    bad "dry run changed the recorded state"
fi
grep -q "$TMP/prefs-un/com.disable-screentime.orig" <<<"$out" \
    && ok "dry run lists the records it would remove" \
    || bad "dry run did not list the records"

# ---------------------------------------------------------------------------
section "per-account uninstall --dry-run"
mkdir -p "$TMP/prefs-um"
printf 'user\n' > "$TMP/prefs-um/com.disable-screentime.mode"
printf '501\n' > "$TMP/prefs-um/com.disable-screentime.uid"
printf 'all\n' > "$TMP/prefs-um/com.disable-screentime.scope"
printf 'com.apple.ScreenTimeAgent\ttrue\n' > "$TMP/prefs-um/com.disable-screentime.orig"
out=$(MSTR_PREFS="$TMP/prefs-um" "$SH" uninstall.sh --no-pull --dry-run --scope=all 2>&1)
rc=$?
[[ "$rc" -eq 0 ]] && ok "per-account uninstall --dry-run runs" \
    || bad "per-account uninstall --dry-run exited $rc: $(printf '%s' "$out" | tail -2 | tr '\n' ' ')"
grep -q 'mode: per-account (uid 501)' <<<"$out" \
    && ok "it reads the installed per-account mode" \
    || bad "per-account mode line missing"
grep -q 'No System volume write, no snapshot, no reboot' <<<"$out" \
    && ok "it promises no volume write and no reboot" \
    || bad "per-account dry-run promised the wrong thing"
grep -q 'REBOOT REQUIRED' <<<"$out" \
    && bad "per-account dry-run asked for a reboot" \
    || ok "per-account dry-run needs no reboot"
grep -qE 're-enable +com\.apple\.ScreenTimeAgent' <<<"$out" \
    && ok "it plans to re-enable the account's services" \
    || bad "per-account restore plan missing"
[[ -f "$TMP/prefs-um/com.disable-screentime.mode" && -f "$TMP/prefs-um/com.disable-screentime.uid" ]] \
    && ok "dry run keeps the mode records" \
    || bad "dry run removed the mode records"

# ---------------------------------------------------------------------------
section "managed Mac"
mkdir -p "$TMP/bin-mdm"
printf '#!/bin/bash\necho "Enrolled via DEP: No"\necho "MDM enrollment: Yes"\n' > "$TMP/bin-mdm/profiles"
chmod +x "$TMP/bin-mdm/profiles"
PATH="$TMP/bin-mdm:$PATH" "$SH" install.sh --no-pull --check --scope=all >"$TMP/mdm.out" 2>&1
rc=$?
[[ "$rc" -eq 2 ]] && ok "install --check flags an MDM-enrolled Mac (exit 2)" \
    || bad "managed Mac check exited $rc, want 2"
grep -q 'MDM' "$TMP/mdm.out" && ok "managed Mac message is printed" || bad "managed Mac message missing"

# ---------------------------------------------------------------------------
section "multi-user notice"
mkdir -p "$TMP/bin-users"
printf '#!/bin/bash\nprintf "%%s 501\\n" "$(id -un)"\nprintf "alex 502\\n"\n' > "$TMP/bin-users/dscl"
chmod +x "$TMP/bin-users/dscl"
PATH="$TMP/bin-users:$PATH" "$SH" install.sh --no-pull --check --scope=all --global >"$TMP/users.out" 2>&1
grep -q 'other accounts on this Mac: alex' "$TMP/users.out" \
    && ok "second account is reported" || bad "second account was not reported"

mkdir -p "$TMP/bin-users1"
printf '#!/bin/bash\nprintf "%%s 501\\n" "$(id -un)"\nprintf "root 0\\n"\n' > "$TMP/bin-users1/dscl"
chmod +x "$TMP/bin-users1/dscl"
PATH="$TMP/bin-users1:$PATH" SUDO_USER="$(id -un)" \
    "$SH" install.sh --no-pull --check --scope=all --global >"$TMP/users1.out" 2>&1
grep -q 'other accounts on this Mac' "$TMP/users1.out" \
    && bad "elevated user was reported as another account" || ok "elevated user is not reported as another account"

mkdir -p "$TMP/bin-users2"
printf '#!/bin/bash\nprintf "%%s 501\\n" "$(id -un)"\nprintf "root 0\\n"\n' > "$TMP/bin-users2/dscl"
chmod +x "$TMP/bin-users2/dscl"
PATH="$TMP/bin-users2:$PATH" "$SH" install.sh --no-pull --check --scope=all --global >"$TMP/users2.out" 2>&1
grep -q 'other accounts on this Mac' "$TMP/users2.out" \
    && bad "console user reported as another account without SUDO_USER" || ok "console user is not reported when no SUDO_USER is set"

# ---------------------------------------------------------------------------
section "per-account mode"
# An empty state dir. On a Mac where MSTR is already installed, the recorded
# mode answers `--check` for the tests and hides the default they check.
PU_PREFS="$TMP/prefs-peraccount"
mkdir -p "$PU_PREFS"
# An empty launchd tree. On a Mac where the system-wide patch is already in the
# running snapshot, the real jobs answer the "already patched system-wide"
# guard and hide the per-account default too.
PU_SYSLIB="$TMP/syslib-peraccount"
mkdir -p "$PU_SYSLIB/LaunchAgents" "$PU_SYSLIB/LaunchDaemons"
# Two real accounts: the default becomes per-account instead of the sealed patch.
PATH="$TMP/bin-users:$PATH" MSTR_PREFS="$PU_PREFS" MSTR_SYSTEM_LIBRARY="$PU_SYSLIB" \
    "$SH" install.sh --no-pull --check --scope=all >"$TMP/peruser.out" 2>&1 || true
grep -q 'mode: per-account (.* only)' "$TMP/peruser.out" \
    && ok "two real accounts default to per-account mode" \
    || bad "two accounts did not default to per-account mode"
grep -q 'Only .* is affected; other accounts keep Screen Time' "$TMP/peruser.out" \
    && ok "per-account mode says other accounts are untouched" \
    || bad "per-account notice missing"
grep -q 'Authenticated Root and FileVault: not needed' "$TMP/peruser.out" \
    && ok "per-account mode does not require Authenticated Root or FileVault" \
    || bad "per-account prerequisites were wrong"

# Guest and system accounts do not count.
mkdir -p "$TMP/bin-guest"
printf '#!/bin/bash\nprintf "%%s 501\\n" "%s"\nprintf "Guest 201\\n"\nprintf "_mds 202\\n"\n' "$(id -un)" \
    > "$TMP/bin-guest/dscl"
chmod +x "$TMP/bin-guest/dscl"
PATH="$TMP/bin-guest:$PATH" MSTR_PREFS="$PU_PREFS" MSTR_SYSTEM_LIBRARY="$PU_SYSLIB" \
    "$SH" install.sh --no-pull --check --scope=all >"$TMP/guest.out" 2>&1 || true
grep -q 'mode: system-wide' "$TMP/guest.out" \
    && ok "Guest and system accounts are not counted as users" \
    || bad "Guest was counted as a second user"

# --per-user forces it even with one account.
MSTR_PREFS="$PU_PREFS" MSTR_SYSTEM_LIBRARY="$PU_SYSLIB" \
    "$SH" install.sh --no-pull --check --scope=all --per-user >"$TMP/forced.out" 2>&1 || true
grep -q 'mode: per-account' "$TMP/forced.out" \
    && ok "--per-user forces per-account mode" \
    || bad "--per-user did not take effect"

# --user=<uid> targets another real account in per-account mode.
PATH="$TMP/bin-users:$PATH" MSTR_PREFS="$PU_PREFS" MSTR_SYSTEM_LIBRARY="$PU_SYSLIB" \
    "$SH" install.sh --no-pull --check --scope=all --user=502 >"$TMP/useropt.out" 2>&1 || true
grep -q 'mode: per-account (alex only)' "$TMP/useropt.out" \
    && ok "--user=<uid> targets that account" \
    || bad "--user=<uid> did not target alex"
"$SH" install.sh --no-pull --check --scope=all --user=nobody >"$TMP/userbad.out" 2>&1
[[ $? -eq 2 ]] && ok "--user with a non-numeric uid exits 2" \
    || bad "--user=nobody was not rejected"

# --ask-mode: picking "This account only" on a Mac already patched system-wide
# must hit the guard after the prompt. The first guard runs with the default,
# which is system-wide on this one-account fake Mac, so only the second guard
# can stop it.
if command -v python3 >/dev/null 2>&1; then
    out=$(python3 tests/ask_mode.py --patched "$PWD" "Choose 1-2=2" 2>&1)
    rc=$?
    if [[ "$rc" -eq 1 ]] && grep -q 'Choose 1-2' <<<"$out" \
       && grep -q 'already patched system-wide' <<<"$out"; then
        ok "--ask-mode: this-account choice hits the system-wide guard after the prompt"
    else
        bad "--ask-mode: this-account choice did not hit the guard (exit $rc)"
    fi

    # The one-liner flow: mode question, then the 1-6 scope question. Answering
    # no at the warning stops before anything is installed or changed.
    out=$(python3 tests/ask_mode.py "$PWD" "Choose 1-2=1" "Choose 1-6=3" \
        "Type yes to continue=n" 2>&1)
    rc=$?
    if [[ "$rc" -eq 1 ]] && grep -q '2) This account only' <<<"$out" \
       && grep -q 'What should MSTR disable?' <<<"$out" \
       && grep -q '3) Screen Time only' <<<"$out" \
       && grep -q 'Cancelled -- nothing was changed' <<<"$out"; then
        ok "--ask-mode: system-wide, then scope 3, then no at the warning cancels"
    else
        bad "--ask-mode: system-wide / 1-6 flow failed (exit $rc)"
    fi

    # This-account mode reaches the 1-6 question too; option 6 opens the manual
    # picker, and no at the warning cancels before any change.
    out=$(python3 tests/ask_mode.py "$PWD" "Choose 1-2=2" "Choose 1-6=6" \
        "Numbers [=1" "Type yes to continue=n" 2>&1)
    rc=$?
    if [[ "$rc" -eq 1 ]] && grep -q 'per-account mode' <<<"$out" \
       && grep -q 'Manual -- choose what to switch off' <<<"$out" \
       && grep -q '1 services selected' <<<"$out" \
       && grep -q 'Cancelled -- nothing was changed' <<<"$out"; then
        ok "--ask-mode: this-account, then manual scope 6, then no cancels"
    else
        bad "--ask-mode: this-account / manual 1-6 flow failed (exit $rc)"
    fi

    # Setup Assistant: no account, so the mode question is skipped even on a
    # terminal and the scope question comes first.
    out=$(python3 tests/ask_mode.py --no-users "$PWD" "Choose 1-6=3" \
        "Type yes to continue=n" 2>&1)
    rc=$?
    if [[ "$rc" -eq 1 ]] && ! grep -q 'Choose 1-2' <<<"$out" \
       && grep -q 'What should MSTR disable?' <<<"$out" \
       && grep -q 'system-wide (every account)' <<<"$out" \
       && grep -q 'Cancelled -- nothing was changed' <<<"$out"; then
        ok "--ask-mode: no account skips the mode question on a terminal"
    else
        bad "--ask-mode: no-account flow failed (exit $rc)"
    fi

    # The one-line installer i itself: unpack, </dev/tty reattach, prompts, log,
    # temp cleanup, and the download/checksum error messages.
    out=$(python3 tests/i_flow.py "$PWD" 2>&1)
    rc=$?
    n=$(printf '%s\n' "$out" | grep -c '^  ok')
    if [[ "$rc" -eq 0 ]]; then
        ok "one-line installer pty ($n checks)"
    else
        bad "one-line installer pty ($n checks passed)"
        printf '%s\n' "$out" | grep -E '^  (FAIL|skip)' | sed 's/^/        /'
    fi
else
    skip "ask-mode and one-line pty tests (python3 missing)"
fi

# ---------------------------------------------------------------------------
section "iPhone/iPad profile"
out="$TMP/ios.mobileconfig"
bash lib/mstr-ios.sh --out="$out" >"$TMP/ios.out" 2>&1
rc=$?
[[ "$rc" -eq 0 && -s "$out" ]] && ok "mstr-ios writes a profile" \
    || bad "mstr-ios exited $rc: $(tail -2 "$TMP/ios.out" | tr '\n' ' ')"
plutil -lint "$out" >/dev/null 2>&1 && ok "the profile is a valid plist" \
    || bad "the profile is not a valid plist"
grep -q 'com.apple.applicationaccess' "$out" && ok "it uses the Restrictions payload" \
    || bad "the Restrictions payload is missing"
grep -A1 '<key>allowEnablingRestrictions</key>' "$out" | grep -q '<false/>' \
    && ok "allowEnablingRestrictions is false (Screen Time off)" \
    || bad "allowEnablingRestrictions is not false"
grep -A1 '<key>PayloadRemovalDisallowed</key>' "$out" | grep -q '<false/>' \
    && ok "the profile is removable by default" \
    || bad "the profile is locked by default"
bash lib/mstr-ios.sh --lock --out="$TMP/ios-locked.mobileconfig" >"$TMP/ios-lock.out" 2>&1
grep -A1 '<key>PayloadRemovalDisallowed</key>' "$TMP/ios-locked.mobileconfig" | grep -q '<true/>' \
    && ok "--lock writes a profile Settings will not remove" \
    || bad "--lock did not set PayloadRemovalDisallowed"
grep -q 'Apple Configurator' "$TMP/ios-lock.out" \
    && ok "it says how a locked profile comes off" \
    || bad "locked-profile removal instructions missing"
[[ "$(stat -f '%Lp' "$out")" == 644 ]] && ok "the profile is world-readable" \
    || bad "the profile has the wrong mode"
grep -qi 'supervised' "$TMP/ios.out" && ok "it says supervision is required" \
    || bad "supervision requirement not mentioned"

# --print is the machine-readable form: XML on stdout, the caveat on stderr.
bash lib/mstr-ios.sh --print >"$TMP/ios.print" 2>"$TMP/ios.err"
rc=$?
[[ "$rc" -eq 0 ]] && head -1 "$TMP/ios.print" | grep -q '<?xml' \
    && ok "--print writes the profile to stdout" || bad "--print did not print the profile"
grep -qi 'supervised' "$TMP/ios.err" && ok "--print keeps the caveat off stdout" \
    || bad "--print printed the caveat on stdout"

# No root, and it is the path docs tell people to use.
bash install.sh --no-pull --ios --out="$TMP/ios-install.mobileconfig" >"$TMP/ios2.out" 2>&1
rc=$?
[[ "$rc" -eq 0 && -s "$TMP/ios-install.mobileconfig" ]] \
    && ok "install.sh --ios writes the profile without root" \
    || bad "install.sh --ios exited $rc: $(tail -2 "$TMP/ios2.out" | tr '\n' ' ')"
bash bin/mstr ios --out="$TMP/ios-mstr.mobileconfig" >"$TMP/ios3.out" 2>&1
[[ $? -eq 0 && -s "$TMP/ios-mstr.mobileconfig" ]] && ok "mstr ios writes the profile" \
    || bad "mstr ios failed: $(tail -2 "$TMP/ios3.out" | tr '\n' ' ')"
bash bin/mstr --help | grep -q 'mstr ios' && ok "mstr --help mentions ios" \
    || bad "mstr --help does not mention ios"

# ---------------------------------------------------------------------------
section "terminal app"
run_tui() {   # description keys wanted-exit wanted-file
    local desc="$1" keys="$2" want="$3" wantfile="${4:-}" got rc
    rm -f "$TMP/out"
    python3 tests/tui_keys.py "$PWD" "$TMP/out" "$keys" >/dev/null 2>&1
    rc=$?
    if [[ "$rc" -ne "$want" ]]; then
        bad "$desc (exit $rc, want $want)"
        return
    fi
    if [[ -n "$wantfile" ]]; then
        got=$(cat "$TMP/out" 2>/dev/null)
        [[ "$got" == "$wantfile" ]] && ok "$desc" || bad "$desc (selected '$got', want '$wantfile')"
    else
        ok "$desc"
    fi
}
if command -v python3 >/dev/null 2>&1; then
    run_tui "down arrow x2 selects the third service" "n,down,down,space,enter" 0 com.apple.UsageTrackingAgent
    run_tui "j selects the second service" "n,j,space,enter" 0 com.apple.ScreenTimeSettingsAgent
    run_tui "k at the top stays put" "n,k,space,enter" 0 com.apple.ScreenTimeAgent
    run_tui "/ filter picks the matching row" "n,/,text=usage,enter,space,enter" 0 com.apple.UsageTrackingAgent
    run_tui "right arrow does not quit" "n,right,space,enter" 0 com.apple.ScreenTimeAgent
    run_tui "q quits" "q" 1
    run_tui "bare ESC quits" "esc" 1
    TUI_LINES=20 TUI_COLS=70 run_tui "small terminal: down space enter" "n,down,space,enter" 0 com.apple.ScreenTimeSettingsAgent
    "$SH" lib/mstr-tui.sh </dev/null >/dev/null 2>&1
    [[ $? -eq 1 ]] && ok "refuses to run without a terminal" || bad "should refuse without a terminal"
else
    skip "terminal app (python3 missing)"
fi

# ---------------------------------------------------------------------------
section "mstr command"
n=$(bash bin/mstr --list-jobs | tail -n +2 | grep -c .)
[[ "$n" -eq 15 ]] && ok "mstr --list-jobs lists 15 services" || bad "mstr --list-jobs listed $n"
bash bin/mstr --help | grep -q 'mstr pause' && ok "mstr --help mentions pause" || bad "mstr --help incomplete"
bash bin/mstr pause 2h >/dev/null 2>&1
[[ $? -eq 1 ]] && ok "mstr pause refuses without root" || bad "mstr pause should refuse without root"
out=$(bash bin/mstr pause 2h --dry-run 2>&1)
rc=$?
[[ "$rc" -eq 0 ]] && grep -q 'would pause until' <<<"$out" \
    && ok "mstr pause --dry-run previews without root" || bad "mstr pause --dry-run failed: $out"
bash bin/mstr pause nonsense --dry-run >/dev/null 2>&1
[[ $? -eq 1 ]] && ok "mstr pause rejects a bad duration" || bad "mstr pause accepted a bad duration"

# ---------------------------------------------------------------------------
section "setup assistant sandbox"
out=$("$SH" tests/setup.sh 2>&1)
rc=$?
n=$(printf '%s\n' "$out" | grep -c '^  ok')
if [[ "$rc" -eq 0 ]]; then
    ok "setup assistant sandbox ($n checks)"
else
    bad "setup assistant sandbox ($n checks passed)"
    printf '%s\n' "$out" | grep -E '^  FAIL' | sed 's/^/        /'
fi

# ---------------------------------------------------------------------------
section "mstr status"
mkdir -p "$TMP/status/bin" "$TMP/status/lib" "$TMP/status/prefs" "$TMP/status/daemons"
cp bin/mstr "$TMP/status/bin/mstr"
cat > "$TMP/status/lib/disable-screentime.sh" <<'STUB'
#!/bin/bash
case " $* " in
    *" --check "*) exit "${MSTR_TEST_CHECK_RC:-0}" ;;
    *" --audit "*)
        if [[ "${MSTR_TEST_AUDIT:-1}" == 1 ]]; then
            printf 'com.apple.newthing\t/usr/libexec/newthingd\n'
            exit 1
        fi
        exit 0 ;;
esac
exit 0
STUB
printf 'global\n' > "$TMP/status/prefs/com.disable-screentime.mode"
printf 'all\n' > "$TMP/status/prefs/com.disable-screentime.scope"
printf 'pending=1\n' > "$TMP/status/prefs/com.disable-screentime.state"
ST="PATH=/usr/bin:/bin:/usr/sbin:/sbin MSTR_PREFS=$TMP/status/prefs MSTR_LAUNCHDAEMONS=$TMP/status/daemons"
out=$(env $ST bash "$TMP/status/bin/mstr" status 2>&1)
rc=$?
[[ "$rc" -eq 0 ]] && ok "mstr status runs without root" || bad "mstr status exited $rc"
grep -q 'mode:    system-wide' <<<"$out" && ok "status shows system-wide mode" || bad "status mode line missing"
grep -q 'scope:   all' <<<"$out" && ok "status shows the saved scope" || bad "status scope line missing"
grep -q 'patch:   applied in the running snapshot' <<<"$out" && ok "status shows the patch state" || bad "status patch line missing"
grep -q 'reboot:  pending' <<<"$out" && ok "status shows a pending reboot" || bad "status reboot line missing"
grep -q 'com.apple.newthing' <<<"$out" && ok "status lists unknown Screen Time jobs" || bad "status did not list the unknown job"
printf 'user\n' > "$TMP/status/prefs/com.disable-screentime.mode"
printf '502\n' > "$TMP/status/prefs/com.disable-screentime.uid"
printf 'pending=0\n' > "$TMP/status/prefs/com.disable-screentime.state"
out=$(env $ST MSTR_TEST_CHECK_RC=1 MSTR_TEST_AUDIT=0 bash "$TMP/status/bin/mstr" status 2>&1)
grep -q 'mode:    per-account (uid 502)' <<<"$out" && ok "status shows per-account mode and uid" || bad "status per-account mode line missing"
grep -q 'patch:   not applied for this account' <<<"$out" && ok "status says the account is not patched" || bad "status per-account patch line missing"
grep -q 'audit:   no unknown Screen Time jobs' <<<"$out" && ok "status reports a clean audit" || bad "status clean audit line missing"

# ---------------------------------------------------------------------------
section "pause/resume sandbox"
out=$("$SH" tests/pause_resume.sh 2>&1)
rc=$?
n=$(printf '%s\n' "$out" | grep -c '^  ok')
if [[ "$rc" -eq 0 ]]; then
    ok "pause/resume sandbox ($n checks)"
else
    bad "pause/resume sandbox ($n checks passed)"
    printf '%s\n' "$out" | grep -E '^  (FAIL|skip)' | sed 's/^/        /'
fi

# ---------------------------------------------------------------------------
section "patch sandbox"
out=$("$SH" tests/patch_sandbox.sh 2>&1)
rc=$?
n=$(printf '%s\n' "$out" | grep -c '^  ok')
if [[ "$rc" -eq 0 ]]; then
    ok "patch sandbox ($n checks)"
else
    bad "patch sandbox ($n checks passed)"
    printf '%s\n' "$out" | grep -E '^  FAIL' | sed 's/^/        /'
fi

# ---------------------------------------------------------------------------
section "shellcheck"
if [[ -x tests/shellcheck.sh ]]; then
    out=$(tests/shellcheck.sh 2>&1)
    rc=$?
    if grep -q '^SKIP' <<<"$out"; then
        skip "$out"
    elif [[ "$rc" -eq 0 ]]; then
        ok "shellcheck clean"
    else
        bad "shellcheck: $(printf '%s\n' "$out" | head -3 | tr '\n' ' ')"
    fi
fi

# ---------------------------------------------------------------------------
printf '\n%s passed, %s failed, %s skipped\n' "$pass" "$fail" "$skipped"
[[ "$fail" -eq 0 ]]
