#!/bin/bash
#
# Sandbox exercise of the pause/resume path -- no root, no launchd, no volume.
#
#     bash tests/pause_resume.sh        (tests/run.sh calls this)
#
# Everything the command touches is redirected into a temporary tree:
#   * an `id` shim answers "uid 0", so need_root passes without real root;
#   * a stub patch library records the calls it would have made and never
#     mounts or patches anything;
#   * launchctl is a shim that just logs;
#   * MSTR_PREFS and MSTR_LAUNCHDAEMONS point at the temporary tree.
#
# The last test then runs the ProgramArguments straight out of the generated
# resume job, which is what launchd would run at the expiry minute.

set -uo pipefail
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1
SH=/bin/bash
TMP="$(mktemp -d)"
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT

pass=0
fail=0
skipped=0
ok()   { printf '  ok    %s\n' "$1"; pass=$((pass + 1)); }
bad()  { printf '  FAIL  %s\n' "$1"; fail=$((fail + 1)); }
skip() { printf '  skip  %s\n' "$1"; skipped=$((skipped + 1)); }
section() { printf '\n%s\n' "$1"; }

printf 'MSTR pause/resume sandbox -- /bin/bash %s\n' "$("$SH" -c 'echo $BASH_VERSION')"

SB="$TMP/sandbox"
mkdir -p "$SB/sbin" "$SB/bin" "$SB/lib" "$SB/prefs" "$SB/daemons"
cp bin/mstr "$SB/bin/mstr"

# --- stubs -------------------------------------------------------------------
cat > "$SB/lib/disable-screentime.sh" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "${MSTR_TEST_CALLS:?}"
case " $* " in
    *" --list "*) printf 'daemon\tcom.apple.ScreenTimeAgent\tall\tScreen Time\n'
                  printf 'daemon\tcom.apple.familycircled\tfamily\tFamily\n' ;;
esac
exit "${MSTR_TEST_STATUS:-0}"
STUB

cat > "$SB/sbin/id" <<'STUB'
#!/bin/bash
if [[ "${1:-}" == "-u" ]]; then echo 0; exit 0; fi
exec /usr/bin/id "$@"
STUB
chmod +x "$SB/sbin/id"

cat > "$SB/sbin/launchctl" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "${MSTR_TEST_LAUNCHCTL:?}"
exit "${MSTR_TEST_LAUNCHCTL_STATUS:-0}"
STUB
chmod +x "$SB/sbin/launchctl"

export PATH="$SB/sbin:$PATH"
export MSTR_PREFS="$SB/prefs"
export MSTR_LAUNCHDAEMONS="$SB/daemons"
export MSTR_TEST_CALLS="$SB/calls"
export MSTR_TEST_LAUNCHCTL="$SB/launchctl.log"
: > "$MSTR_TEST_CALLS"
: > "$MSTR_TEST_LAUNCHCTL"

PAUSE_FILE="$SB/prefs/com.disable-screentime.pause"
RESUME_PLIST="$SB/daemons/com.disable-screentime.resume.plist"
MSTR="$SB/bin/mstr"

mstr() { "$SH" "$MSTR" "$@"; }
lib_calls() { grep -c . "$MSTR_TEST_CALLS" 2>/dev/null || echo 0; }
plist_arg() { /usr/libexec/PlistBuddy -c "Print :ProgramArguments:$1" "$RESUME_PLIST" 2>/dev/null; }

# Epoch of the minute the resume job is scheduled for.
scheduled_epoch() {
    local mon day hour min
    mon=$(/usr/libexec/PlistBuddy -c 'Print :StartCalendarInterval:Month' "$RESUME_PLIST" 2>/dev/null)
    day=$(/usr/libexec/PlistBuddy -c 'Print :StartCalendarInterval:Day' "$RESUME_PLIST" 2>/dev/null)
    hour=$(/usr/libexec/PlistBuddy -c 'Print :StartCalendarInterval:Hour' "$RESUME_PLIST" 2>/dev/null)
    min=$(/usr/libexec/PlistBuddy -c 'Print :StartCalendarInterval:Minute' "$RESUME_PLIST" 2>/dev/null)
    [[ -n "$mon" && -n "$day" && -n "$hour" && -n "$min" ]] || { echo 0; return; }
    date -j -f '%m-%d-%H-%M' "$mon-$day-$hour-$min" '+%s' 2>/dev/null || echo 0
}

reset_state() {
    rm -f "$SB"/prefs/* "$SB"/daemons/* "$MSTR_TEST_CALLS" "$MSTR_TEST_LAUNCHCTL"
    : > "$MSTR_TEST_CALLS"; : > "$MSTR_TEST_LAUNCHCTL"
    unset MSTR_TEST_STATUS MSTR_TEST_LAUNCHCTL_STATUS
}

# ---------------------------------------------------------------------------
section "pause: scheduling"
reset_state
now=$(date +%s)
out=$(mstr pause 90s 2>&1); rc=$?
[[ "$rc" -eq 0 ]] && ok "pause 90s succeeds" || bad "pause 90s exited $rc: $out"
[[ -f "$PAUSE_FILE" ]] && ok "pause stamp written" || bad "no pause stamp"
end=$(tr -dc '0-9' < "$PAUSE_FILE" 2>/dev/null)
[[ -n "$end" && "$end" -ge $((now + 90)) && "$end" -le $((now + 92)) ]] \
    && ok "stamp is 90s from now" || bad "stamp is '${end:-none}', want ~$((now + 90))"
grep -qx -- '--enable --scope=all' "$MSTR_TEST_CALLS" \
    && ok "pause re-enables the saved scope" || bad "pause did not call --enable --scope=all (got: $(tr '\n' ';' < "$MSTR_TEST_CALLS"))"
[[ -f "$RESUME_PLIST" ]] && ok "resume job written" || bad "no resume job at $RESUME_PLIST"
if [[ -f "$RESUME_PLIST" ]]; then
    if plutil -lint "$RESUME_PLIST" >/dev/null 2>&1; then ok "resume job is a valid plist"; else bad "resume job is not a valid plist"; fi
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :AbandonProcessGroup' "$RESUME_PLIST" 2>/dev/null)" == true ]] \
        && ok "resume job lets the rearm helper outlive it (AbandonProcessGroup)" \
        || bad "resume job is missing AbandonProcessGroup=true"
    [[ "$(plist_arg 0)" == "/bin/bash" ]] && ok "resume job runs /bin/bash" || bad "resume job shell is '$(plist_arg 0)'"
    [[ "$(plist_arg 1)" == "$MSTR" ]] && ok "resume job points at the mstr that scheduled it" \
        || bad "resume job points at '$(plist_arg 1)', want $MSTR"
    [[ "$(plist_arg 2) $(plist_arg 3)" == "resume --if-due" ]] \
        && ok "resume job runs resume --if-due" || bad "resume job arguments are '$(plist_arg 2) $(plist_arg 3)'"
    sched=$(scheduled_epoch)
    [[ "$sched" -gt "$end" ]] && ok "resume job fires at a minute after the expiry" \
        || bad "resume job fires at $sched, expiry is $end (launchd would fire early and never again)"
    grep -q "^bootout system/com.disable-screentime.resume$" "$MSTR_TEST_LAUNCHCTL" \
        && ok "the old expiry job is unloaded first" || bad "bootout of the expiry job is missing"
    grep -q "^bootstrap system $RESUME_PLIST$" "$MSTR_TEST_LAUNCHCTL" \
        && ok "the expiry job is loaded" || bad "bootstrap of the expiry job is missing"
else
    skip "resume job contents (job was not written)"
fi

# ---------------------------------------------------------------------------
section "pause: expiry that has not come yet"
calls_before=$(lib_calls)
plist_before=$(cat "$RESUME_PLIST" 2>/dev/null)
out=$(mstr resume --if-due 2>&1); rc=$?
[[ "$rc" -eq 0 ]] && ok "--if-due before the expiry is a no-op" || bad "--if-due exited $rc: $out"
[[ -f "$PAUSE_FILE" ]] && ok "--if-due keeps the pause stamp" || bad "--if-due removed a pause that is still running"
[[ "$(cat "$RESUME_PLIST" 2>/dev/null)" == "$plist_before" ]] \
    && ok "--if-due leaves the expiry job in place" || bad "--if-due changed the expiry job"
[[ "$(lib_calls)" -eq "$calls_before" ]] && ok "--if-due does not patch early" \
    || bad "--if-due patched before the expiry"

# ---------------------------------------------------------------------------
section "expiry: the job launchd would run"
printf '%s\n' "$(( $(date +%s) - 5 ))" > "$PAUSE_FILE"
# shellcheck disable=SC2207
plist_args=()
i=0
while arg=$(plist_arg "$i") && [[ -n "$arg" ]]; do plist_args+=("$arg"); i=$((i + 1)); done
if [[ ${#plist_args[@]} -ge 2 ]]; then
    bootouts_before=$(grep -c '^bootout system/com.disable-screentime.resume$' "$MSTR_TEST_LAUNCHCTL" || true)
    out=$("${plist_args[@]}" 2>&1); rc=$?
    [[ "$rc" -eq 0 ]] && ok "executing the expiry job succeeds" || bad "expiry job exited $rc: $out"
    [[ ! -f "$PAUSE_FILE" ]] && ok "expiry clears the pause stamp" || bad "expiry left the pause stamp"
    [[ ! -f "$RESUME_PLIST" ]] && ok "expiry removes its own job" || bad "expiry left the resume job"
    bootouts_after=$(grep -c '^bootout system/com.disable-screentime.resume$' "$MSTR_TEST_LAUNCHCTL" || true)
    [[ "$bootouts_after" -eq "$bootouts_before" ]] \
        && ok "expiry does not boot out its own job" || bad "expiry booted out its own job"
    grep -qx -- '--scope=all' "$MSTR_TEST_CALLS" \
        && ok "expiry re-applies the saved scope" || bad "expiry did not re-apply (calls: $(tr '\n' ';' < "$MSTR_TEST_CALLS"))"
else
    bad "could not read ProgramArguments from the resume job"
fi

# ---------------------------------------------------------------------------
section "pause: fired early by launchd"
reset_state
mstr pause 90s >/dev/null 2>&1
bootouts_before=$(grep -c '^bootout system/com.disable-screentime.resume$' "$MSTR_TEST_LAUNCHCTL" || true)
# The rearm helper waits one second before reloading the job. Stub sleep so it
# runs at once; the wait loop below waits for the reload to land.
printf '#!/bin/bash\nexit 0\n' > "$SB/sbin/sleep"
chmod +x "$SB/sbin/sleep"
out=$(XPC_SERVICE_NAME=com.disable-screentime.resume mstr resume --if-due 2>&1); rc=$?
rm -f "$SB/sbin/sleep"
[[ "$rc" -eq 0 ]] && ok "an early fire from the launchd job exits 0" || bad "early fire exited $rc: $out"
[[ -f "$PAUSE_FILE" ]] && ok "an early fire keeps the pause stamp" || bad "early fire removed the pause stamp"
tries=0
while [[ "$(grep -c '^bootout system/com.disable-screentime.resume$' "$MSTR_TEST_LAUNCHCTL" || true)" -le "$bootouts_before" && "$tries" -lt 60 ]]; do
    /bin/sleep 0.05
    tries=$((tries + 1))
done
if [[ "$(grep -c '^bootout system/com.disable-screentime.resume$' "$MSTR_TEST_LAUNCHCTL" || true)" -gt "$bootouts_before" ]] \
   && grep -q "^bootstrap system $RESUME_PLIST$" "$MSTR_TEST_LAUNCHCTL"; then
    ok "the rearm helper reloads the expiry job"
else
    bad "early fire did not reload the expiry job through __rearm"
fi

# ---------------------------------------------------------------------------
section "resume: ending a pause early"
reset_state
mstr pause 2h >/dev/null 2>&1
calls_before=$(lib_calls)
out=$(mstr resume 2>&1); rc=$?
[[ "$rc" -eq 0 ]] && ok "resume succeeds" || bad "resume exited $rc: $out"
[[ ! -f "$PAUSE_FILE" ]] && ok "resume clears the pause stamp" || bad "resume left the pause stamp"
[[ ! -f "$RESUME_PLIST" ]] && ok "resume removes the expiry job" || bad "resume left the expiry job"
grep -q "^bootout system/com.disable-screentime.resume$" "$MSTR_TEST_LAUNCHCTL" \
    && ok "resume unloads the expiry job" || bad "resume did not unload the expiry job"
[[ "$(lib_calls)" -gt "$calls_before" ]] && ok "resume applies the patch" || bad "resume did not apply"

# ---------------------------------------------------------------------------
section "pause: scope handling"
reset_state
printf 'custom\n' > "$SB/prefs/com.disable-screentime.scope"
printf 'com.apple.familycircled\n' > "$SB/prefs/com.disable-screentime.jobs"
mstr pause 1h >/dev/null 2>&1
grep -qx -- '--enable --scope=custom' "$MSTR_TEST_CALLS" \
    && ok "pause uses a saved custom scope" || bad "pause ignored the custom scope (calls: $(tr '\n' ';' < "$MSTR_TEST_CALLS"))"
reset_state
printf 'family\n' > "$SB/prefs/com.disable-screentime.scope"
mstr pause 1h >/dev/null 2>&1
grep -qx -- '--enable --scope=family' "$MSTR_TEST_CALLS" \
    && ok "pause uses another saved scope" || bad "pause ignored the saved scope"

# ---------------------------------------------------------------------------
section "pause: refusals and dry runs"
reset_state
out=$(mstr pause 2>&1); rc=$?
[[ "$rc" -eq 1 ]] && ok "pause without a duration fails" || bad "pause without a duration exited $rc"
grep -q 'usage: sudo mstr pause' <<<"$out" && ok "pause without a duration prints usage" \
    || bad "pause without a duration printed: $out"
out=$(mstr pause tomorrow 2>&1); rc=$?
[[ "$rc" -eq 1 ]] && ok "pause rejects an unknown duration" || bad "pause accepted 'tomorrow' (exit $rc)"
[[ ! -f "$PAUSE_FILE" && ! -f "$RESUME_PLIST" ]] && ok "a rejected duration writes nothing" \
    || bad "a rejected duration left state behind"

for form in "pause 2h --dry-run" "pause --dry-run 2h"; do
    reset_state
    before=$(ls -A "$SB/prefs" "$SB/daemons" | wc -l)
    out=$(mstr $form 2>&1); rc=$?
    after=$(ls -A "$SB/prefs" "$SB/daemons" | wc -l)
    [[ "$rc" -eq 0 ]] && ok "'$form' succeeds" || bad "'$form' exited $rc: $out"
    grep -q 'would pause until' <<<"$out" && ok "'$form' previews the pause" \
        || bad "'$form' printed: $out"
    [[ "$before" -eq "$after" && ! -s "$MSTR_TEST_LAUNCHCTL" ]] \
        && ok "'$form' changes nothing" || bad "'$form' wrote state or called launchctl"
done

# ---------------------------------------------------------------------------
section "pause: failures"
reset_state
MSTR_TEST_STATUS=1 mstr pause 2h >"$TMP/fail.out" 2>&1; rc=$?
[[ "$rc" -eq 1 ]] && ok "a failed re-enable is reported" || bad "failed re-enable exited $rc"
[[ ! -f "$PAUSE_FILE" ]] && ok "a failed re-enable leaves no pause stamp (the daemon can patch again)" \
    || bad "a failed re-enable left a pause stamp that never expires"
[[ ! -f "$RESUME_PLIST" ]] && ok "a failed re-enable schedules no expiry job" \
    || bad "a failed re-enable scheduled an expiry job"

reset_state
chmod 500 "$SB/daemons"
mstr pause 2h >"$TMP/nowrite.out" 2>&1; rc=$?
chmod 700 "$SB/daemons"
[[ "$rc" -eq 1 ]] && ok "an unwritable launchd directory fails instead of claiming success" \
    || bad "unwritable launchd directory exited $rc (silent success)"
grep -qi 'resume' "$TMP/nowrite.out" \
    && ok "the failure says how to end the pause by hand" || bad "failure message does not mention resume"
[[ -f "$PAUSE_FILE" ]] && ok "the pause is still on (the user asked for it)" || bad "the pause stamp was lost"

reset_state
MSTR_TEST_LAUNCHCTL_STATUS=1 mstr pause 2h >"$TMP/noboot.out" 2>&1; rc=$?
[[ "$rc" -eq 1 ]] && ok "a resume job that launchd refuses to load is an error" \
    || bad "launchctl bootstrap failure exited $rc (silent success)"
[[ -f "$PAUSE_FILE" ]] && ok "that pause stays on" || bad "that pause was lost"

# ---------------------------------------------------------------------------
section "boot daemon respects a pause"
reset_state
mkdir -p "$SB/syslib/LaunchAgents" "$SB/syslib/LaunchDaemons"
cat > "$SB/syslib/LaunchAgents/com.apple.ScreenTimeAgent.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.apple.ScreenTimeAgent</string>
  <key>Program</key><string>/System/Library/PrivateFrameworks/ScreenTimeCore.framework/Versions/A/ScreenTimeAgent</string>
</dict></plist>
PLIST
printf '%s\n' "$(( $(date +%s) + 600 ))" > "$PAUSE_FILE"
out=$(MSTR_PREFS="$SB/prefs" MSTR_SYSTEM_LIBRARY="$SB/syslib" \
    "$SH" lib/disable-screentime.sh --scope=all 2>&1); rc=$?
[[ "$rc" -eq 0 ]] && ok "the boot daemon exits cleanly while paused" || bad "daemon exited $rc: $out"
grep -q 'paused until' <<<"$out" && ok "the boot daemon says it is paused" \
    || bad "daemon did not report the pause: $out"

# ---------------------------------------------------------------------------
printf '\n%s passed, %s failed, %s skipped\n' "$pass" "$fail" "$skipped"
[[ "$fail" -eq 0 ]]
