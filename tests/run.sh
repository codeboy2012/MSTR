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
for f in install.sh uninstall.sh lib/*.sh bin/mstr tests/run.sh tests/shellcheck.sh; do
    [[ -f "$f" ]] || continue
    if "$SH" -n "$f" 2>"$TMP/err"; then ok "bash -n $f"; else bad "bash -n $f: $(head -1 "$TMP/err")"; fi
done
if command -v python3 >/dev/null 2>&1; then
    python3 -m py_compile tests/tui_keys.py >/dev/null 2>&1 && ok "py_compile tests/tui_keys.py" \
        || bad "py_compile tests/tui_keys.py"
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
[[ "$n" -eq 14 ]] && ok "--list has 14 services" || bad "--list has $n services, want 14"
badcols=$(printf '%s\n' "$rows" | awk -F'\t' 'NF != 4 { c++ } END { print c + 0 }')
[[ "$badcols" -eq 0 ]] && ok "--list rows have 4 fields" || bad "--list has $badcols rows with wrong field count"

count_scope() {
    "$SH" lib/disable-screentime.sh --list \
        | awk -F'\t' -v s="$1" '{ n = split($3, a, " "); for (i = 1; i <= n; i++) if (a[i] == s) c++ } END { print c + 0 }'
}
for want in "screentime 5" "family 8" "signout 1" "all 11" "everything 14"; do
    set -- $want
    got=$(count_scope "$1")
    [[ "$got" -eq "$2" ]] && ok "scope $1 = $2 services" || bad "scope $1 = $got services, want $2"
done

# ---------------------------------------------------------------------------
section "status"
status=$("$SH" lib/disable-screentime.sh --status)
rows=$(printf '%s\n' "$status" | grep -c .)
[[ "$rows" -eq 14 ]] && ok "--status has 14 rows" || bad "--status has $rows rows, want 14"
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
[[ "$n" -eq 11 ]] && ok "restore-plan covers the whole scope" || bad "restore-plan printed $n rows, want 11"

MSTR_PREFS="$TMP/prefs-empty" "$SH" install.sh --no-pull --check --scope=custom >/dev/null 2>&1
[[ $? -eq 2 ]] && ok "install --check exits 2 for custom without a pick" \
    || bad "install --check custom exit code was not 2"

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
PATH="$TMP/bin-users:$PATH" "$SH" install.sh --no-pull --check --scope=all >"$TMP/users.out" 2>&1
grep -q 'other accounts on this Mac: alex' "$TMP/users.out" \
    && ok "second account is reported" || bad "second account was not reported"

mkdir -p "$TMP/bin-users1"
printf '#!/bin/bash\nprintf "%%s 501\\n" "$(id -un)"\nprintf "root 0\\n"\n' > "$TMP/bin-users1/dscl"
chmod +x "$TMP/bin-users1/dscl"
PATH="$TMP/bin-users1:$PATH" SUDO_USER="$(id -un)" \
    "$SH" install.sh --no-pull --check --scope=all >"$TMP/users1.out" 2>&1
grep -q 'other accounts on this Mac' "$TMP/users1.out" \
    && bad "elevated user was reported as another account" || ok "elevated user is not reported as another account"

mkdir -p "$TMP/bin-users2"
printf '#!/bin/bash\nprintf "%%s 501\\n" "$(id -un)"\nprintf "root 0\\n"\n' > "$TMP/bin-users2/dscl"
chmod +x "$TMP/bin-users2/dscl"
PATH="$TMP/bin-users2:$PATH" "$SH" install.sh --no-pull --check --scope=all >"$TMP/users2.out" 2>&1
grep -q 'other accounts on this Mac' "$TMP/users2.out" \
    && bad "console user reported as another account without SUDO_USER" || ok "console user is not reported when no SUDO_USER is set"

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
[[ "$n" -eq 14 ]] && ok "mstr --list-jobs lists 14 services" || bad "mstr --list-jobs listed $n"
bash bin/mstr --help | grep -q 'mstr pause' && ok "mstr --help mentions pause" || bad "mstr --help incomplete"
bash bin/mstr pause 2h >/dev/null 2>&1
[[ $? -eq 1 ]] && ok "mstr pause refuses without root" || bad "mstr pause should refuse without root"
out=$(bash bin/mstr pause 2h --dry-run 2>&1)
rc=$?
[[ "$rc" -eq 0 ]] && printf '%s' "$out" | grep -q 'would pause until' \
    && ok "mstr pause --dry-run previews without root" || bad "mstr pause --dry-run failed: $out"
bash bin/mstr pause nonsense --dry-run >/dev/null 2>&1
[[ $? -eq 1 ]] && ok "mstr pause rejects a bad duration" || bad "mstr pause accepted a bad duration"

# ---------------------------------------------------------------------------
section "shellcheck"
if [[ -x tests/shellcheck.sh ]]; then
    out=$(tests/shellcheck.sh 2>&1)
    rc=$?
    if printf '%s' "$out" | grep -q '^SKIP'; then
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
