#!/bin/bash
#
# patch_sandbox.sh -- run lib/disable-screentime.sh against a simulated Mac.
#
# Nothing here touches this Mac's System volume, launchd or real preferences:
# diskutil, mount, bless, id, csrutil and launchctl are PATH stubs, the "Mac" is a temporary tree of
# launchd plists, and the APFS layout is a fixture. That is how the cases a
# single machine cannot show -- a second macOS install, a bootable backup, an
# Apple Silicon bless that rejects --bootefi -- get exercised here.
#
#     bash tests/patch_sandbox.sh
#
# Exit: 0 = every check passed.

set -uo pipefail

cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1
SH=/bin/bash
PB=/usr/libexec/PlistBuddy
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/tmp" "$TMP/bin"

pass=0
fail=0
ok()  { printf '  ok    %s\n' "$1"; pass=$((pass + 1)); }
bad() { printf '  FAIL  %s\n' "$1"; fail=$((fail + 1)); }

# ---------------------------------------------------------------------------
# A Mac: the running launchd tree, and the System volume it would reseal.
# Both are built from the real catalogue, so a new patch file is covered too.
# ---------------------------------------------------------------------------
make_device() {   # dir -- creates dir/System/Library/Launch{Agents,Daemons}
    local dir="$1" f
    mkdir -p "$dir/System/Library/LaunchAgents" "$dir/System/Library/LaunchDaemons"
    for f in patches/*.patch; do
        (
            PLIST=""
            # shellcheck disable=SC1090
            . "$f"
            if [[ "$KIND" == daemon ]]; then
                out="$dir/System/Library/LaunchDaemons/${PLIST:-$LABEL}.plist"
            else
                out="$dir/System/Library/LaunchAgents/${PLIST:-$LABEL}.plist"
            fi
            cat > "$out" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>Program</key><string>$EXEC</string>
</dict>
</plist>
PLIST
        )
    done
}

new_device() {   # name
    make_device "$TMP/$1"
    make_device "$TMP/$1-vol"
    mkdir -p "$TMP/prefs-$1" "$TMP/launch-$1"
}

# ---------------------------------------------------------------------------
# Stubs
# ---------------------------------------------------------------------------
cat > "$TMP/bin/diskutil" <<'STUB'
#!/bin/bash
case "${1:-} ${2:-}" in
    "info -plist") cat "$MSTR_TEST_ROOTINFO" ;;
    "apfs list")   cat "$MSTR_TEST_APFS" ;;
    "apfs listSnapshots")
        n=0
        [[ -f "$MSTR_TEST_SNAP_N" ]] && n=$(cat "$MSTR_TEST_SNAP_N")
        n=$((n + 1))
        printf '%s\n' "$n" > "$MSTR_TEST_SNAP_N"
        echo "Snapshots for $3:"
        i=0
        while ((i < n)); do echo "com.apple.bless.$i"; i=$((i + 1)); done
        ;;
    "unmount "*)
        # Put the patched volume back, so a second run sees the same Mac a
        # reboot would.
        cp -R "${2:-}/." "$MSTR_TEST_VOLUME"/ 2>/dev/null
        exit 0
        ;;
    *) exit 0 ;;
esac
STUB

cat > "$TMP/bin/mount" <<'STUB'
#!/bin/bash
# The patch script also runs a bare `mount` for its debug line; that one must
# see the real mount table, not this stub.
if [[ $# -eq 0 ]]; then exec /sbin/mount; fi
for a in "$@"; do last="$a"; done
cp -R "$MSTR_TEST_VOLUME"/. "$last"/ || exit 1
exit 0
STUB

cat > "$TMP/bin/launchctl" <<'STUB'
#!/bin/bash
DB="$MSTR_TEST_LAUNCHDB"
case "${1:-}" in
    print-disabled)
        echo "disabled services = {"
        for f in "$DB"/*; do
            [[ -f "$f" ]] || continue
            printf '\t"%s" => %s\n' "$(basename "$f")" "$(cat "$f")"
        done
        echo "}"
        ;;
    disable|enable)
        label=${2##*/}
        printf '%s\n' "$([[ "$1" == disable ]] && echo disabled || echo enabled)" > "$DB/$label"
        ;;
    bootout|bootstrap) printf '%s\n' "$*" >> "$MSTR_TEST_LAUNCHLOG" ;;
    *) exit 0 ;;
esac
exit 0
STUB

cat > "$TMP/bin/id" <<'STUB'
#!/bin/bash
if [[ "${1:-}" == "-u" ]]; then echo 0; else /usr/bin/id "$@"; fi
STUB

cat > "$TMP/bin/csrutil" <<'STUB'
#!/bin/bash
if [[ "${MSTR_TEST_SIP:-off}" == on ]]; then
    echo "System Integrity Protection status: enabled."
else
    echo "System Integrity Protection status: disabled."
fi
STUB

cat > "$TMP/bin/bless" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$MSTR_TEST_BLESS"
case " $* " in *" --bootefi "*) bootefi=1 ;; *) bootefi=0 ;; esac
case " $* " in *" --setBoot "*) setboot=1 ;; *) setboot=0 ;; esac
case "${MSTR_TEST_BLESS_FAIL:-}" in
    bootefi) [[ "$bootefi" == 1 ]] && exit 1 ;;
    setboot) [[ "$setboot" == 1 ]] && exit 1 ;;
    both)    [[ "$bootefi" == 1 || "$setboot" == 1 ]] && exit 1 ;;
    all)     exit 1 ;;
esac
exit 0
STUB

chmod +x "$TMP/bin"/*

# ---------------------------------------------------------------------------
# APFS fixtures: this Mac's `diskutil apfs list -plist`
# ---------------------------------------------------------------------------
cat > "$TMP/apfs-one.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Containers</key><array><dict>
  <key>ContainerReference</key><string>disk3</string>
  <key>Volumes</key><array>
    <dict><key>APFSVolumeUUID</key><string>3-1</string>
      <key>DeviceIdentifier</key><string>disk3s1</string>
      <key>Roles</key><array><string>System</string></array></dict>
  </array>
</dict></array></dict></plist>
PLIST

# Two installs: disk9's System volume is listed first, disk1 is the booted one.
cat > "$TMP/apfs-two.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Containers</key><array>
  <dict>
    <key>ContainerReference</key><string>disk9</string>
    <key>Volumes</key><array>
      <dict><key>APFSVolumeUUID</key><string>9-1</string>
        <key>DeviceIdentifier</key><string>disk9s1</string>
        <key>Roles</key><array><string>System</string></array></dict>
    </array>
  </dict>
  <dict>
    <key>ContainerReference</key><string>disk1</string>
    <key>Volumes</key><array>
      <dict><key>APFSVolumeUUID</key><string>1-1</string>
        <key>DeviceIdentifier</key><string>disk1s1</string>
        <key>Roles</key><array><string>Data</string></array></dict>
      <dict><key>APFSVolumeUUID</key><string>1-5</string>
        <key>DeviceIdentifier</key><string>disk1s5</string>
        <key>Roles</key><array><string>System</string></array></dict>
    </array>
  </dict>
</array></dict></plist>
PLIST

cat > "$TMP/apfs-none.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Containers</key><array><dict>
  <key>ContainerReference</key><string>disk3</string>
  <key>Volumes</key><array>
    <dict><key>APFSVolumeUUID</key><string>3-1</string>
      <key>DeviceIdentifier</key><string>disk3s1</string>
      <key>Roles</key><array><string>Data</string></array></dict>
  </array>
</dict></array></dict></plist>
PLIST

write_root() {   # device
    cat > "$TMP/root.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>DeviceIdentifier</key><string>$1</string></dict></plist>
PLIST
}

# ---------------------------------------------------------------------------
# Runners
# ---------------------------------------------------------------------------
print_volume() {   # apfs-fixture -> stdout
    PATH="$TMP/bin:$PATH" MSTR_TEST_APFS="$1" MSTR_TEST_ROOTINFO="$TMP/root.plist" \
    MSTR_TEST_VOLUME="$TMP/none" MSTR_TEST_SNAP_N="$TMP/snapn" \
        "$SH" lib/disable-screentime.sh --print-volume 2>"$TMP/err"
}

run_patch() {   # name apfs-fixture args...
    local name="$1" apfs="$2"
    shift 2
    PATH="$TMP/bin:$PATH" \
    MSTR_TEST_APFS="$apfs" MSTR_TEST_ROOTINFO="$TMP/root.plist" \
    MSTR_TEST_VOLUME="$TMP/$name-vol" MSTR_TEST_SNAP_N="$TMP/snapn-$name" \
    MSTR_TEST_BLESS="$TMP/bless-$name.log" \
    MSTR_TEST_LAUNCHDB="$TMP/launch-$name" MSTR_TEST_LAUNCHLOG="$TMP/launchlog-$name.log" \
    MSTR_SYSTEM_LIBRARY="$TMP/$name/System/Library" MSTR_PREFS="$TMP/prefs-$name" \
    TMPDIR="$TMP/tmp" \
        "$SH" lib/disable-screentime.sh "$@"
}

count_disabled() {   # device dir
    local f n=0
    for f in "$1"/System/Library/LaunchAgents/*.plist "$1"/System/Library/LaunchDaemons/*.plist; do
        [[ "$("$PB" -c 'Print :Disabled' "$f" 2>/dev/null)" == true ]] && n=$((n + 1))
    done
    printf '%s' "$n"
}

# ---------------------------------------------------------------------------
printf '\nvolume selection\n'
# ---------------------------------------------------------------------------
write_root disk3s1s1
out=$(print_volume "$TMP/apfs-one.plist"); rc=$?
[[ "$rc" -eq 0 && "$out" == disk3s1 ]] \
    && ok "booted snapshot selects its parent System volume" \
    || bad "one install: got '$out' (exit $rc), want disk3s1"

# The other install is listed first; the booted one must still win.
write_root disk1s5s1
out=$(print_volume "$TMP/apfs-two.plist"); rc=$?
[[ "$rc" -eq 0 && "$out" == disk1s5 ]] \
    && ok "a second install listed first is not chosen" \
    || bad "two installs: got '$out' (exit $rc), want disk1s5"

write_root disk1s5
out=$(print_volume "$TMP/apfs-two.plist"); rc=$?
[[ "$rc" -eq 0 && "$out" == disk1s5 ]] \
    && ok "a non-snapshot boot device is used as-is" \
    || bad "non-snapshot boot: got '$out' (exit $rc), want disk1s5"

write_root disk7s2s1
out=$(print_volume "$TMP/apfs-two.plist"); rc=$?
[[ "$rc" -eq 1 ]] && grep -q 'not guessing' "$TMP/err" \
    && ok "an unknown boot device with two installs is refused" \
    || bad "ambiguous boot device: exit $rc, stderr '$(head -1 "$TMP/err")'"

write_root disk3s1s1
out=$(print_volume "$TMP/apfs-none.plist"); rc=$?
[[ "$rc" -eq 1 ]] && grep -q 'System role' "$TMP/err" \
    && ok "a Mac with no System-role volume is refused" \
    || bad "no System volume: exit $rc"

# ---------------------------------------------------------------------------
printf '\npatch and seal\n'
# ---------------------------------------------------------------------------
new_device one
write_root disk1s5s1
out=$(run_patch one "$TMP/apfs-two.plist" --scope=all 2>&1); rc=$?
[[ "$rc" -eq 0 ]] && grep -q 'patched 12 job(s)' <<<"$out" \
    && ok "patch runs against the simulated volume" \
    || bad "patch failed (exit $rc): $(printf '%s' "$out" | tail -2 | tr '\n' ' ')"
[[ "$(count_disabled "$TMP/one-vol")" -eq 12 ]] \
    && ok "the 12 jobs in scope are disabled on the volume" \
    || bad "volume has $(count_disabled "$TMP/one-vol") disabled jobs, want 12"
[[ "$("$PB" -c 'Print :Disabled' "$TMP/one-vol/System/Library/LaunchDaemons/com.apple.remotemanagementd.plist" 2>/dev/null)" == true ]] \
    && ok "a daemon plist is patched as well as the agents" \
    || bad "daemon plist was not patched"
grep -q -- '--bootefi' "$TMP/bless-one.log" \
    && ok "the seal starts with --bootefi" \
    || bad "bless was not called with --bootefi"
grep -q '^pending=1' "$TMP/prefs-one/com.disable-screentime.state" \
    && ok "the seal is recorded as a pending reboot" \
    || bad "pending=1 was not written"
awk -F'\t' '$1 == "com.apple.dmd" { f = 1 } END { exit !f }' "$TMP/prefs-one/com.disable-screentime.orig" \
    && ok "the original state records com.apple.dmd by its label" \
    || bad "com.apple.dmd is missing from the recorded original state"
awk -F'\t' '$1 == "com.apple.dmd.agent" { f = 1 } END { exit !f }' "$TMP/prefs-one/com.disable-screentime.orig" \
    && bad "the original state used the plist file name com.apple.dmd.agent" \
    || ok "the original state does not use the plist file name"

# A reboot: the running snapshot becomes the patched volume.
rm -rf "$TMP/one"
cp -R "$TMP/one-vol" "$TMP/one"
: > "$TMP/bless-one.log"
out=$(run_patch one "$TMP/apfs-two.plist" --scope=all 2>&1); rc=$?
[[ "$rc" -eq 0 ]] && grep -qE 'already patched|volume already matches' <<<"$out" \
    && ok "a patched Mac is idempotent" \
    || bad "second run (exit $rc): $(printf '%s' "$out" | tail -2 | tr '\n' ' ')"
[[ ! -s "$TMP/bless-one.log" ]] \
    && ok "an already-patched Mac is not resealed" \
    || bad "second run called bless again"
grep -q '^pending=0' "$TMP/prefs-one/com.disable-screentime.state" \
    && ok "a landed reboot clears the pending flag" \
    || bad "pending was not cleared after the reboot"
chk=$(run_patch one "$TMP/apfs-two.plist" --scope=all --check --debug 2>&1); rc=$?
[[ "$rc" -eq 0 ]] \
    && ok "--check exits 0 on a patched Mac" \
    || bad "--check exited $rc: $(printf '%s' "$chk" | grep -E 'needs attention|present \[' | tr '\n' ' ')"

new_device fresh
out=$(run_patch fresh "$TMP/apfs-two.plist" --scope=all --check >/dev/null 2>&1; echo $?)
[[ "$out" -eq 1 ]] && ok "--check exits 1 before the patch" || bad "--check exited $out, want 1"

# ---------------------------------------------------------------------------
printf '\nrestore\n'
# ---------------------------------------------------------------------------
out=$(run_patch one "$TMP/apfs-two.plist" --scope=all --enable 2>&1); rc=$?
[[ "$rc" -eq 0 ]] && grep -q 're-enabled 12 job(s)' <<<"$out" \
    && ok "--enable runs against the simulated volume" \
    || bad "--enable failed (exit $rc): $(printf '%s' "$out" | tail -2 | tr '\n' ' ')"
[[ "$(count_disabled "$TMP/one-vol")" -eq 0 ]] \
    && ok "restore removes every Disabled key it added" \
    || bad "restore left $(count_disabled "$TMP/one-vol") disabled jobs"
grep -q '^pending=1' "$TMP/prefs-one/com.disable-screentime.state" \
    && ok "restore seals a snapshot and records the reboot" \
    || bad "restore did not record a pending reboot"

# ---------------------------------------------------------------------------
printf '\nseal across macOS builds\n'
# ---------------------------------------------------------------------------
new_device fb1
out=$(MSTR_TEST_BLESS_FAIL=bootefi run_patch fb1 "$TMP/apfs-one.plist" --scope=all 2>&1); rc=$?
[[ "$rc" -eq 0 ]] && grep -q 'retrying with --setBoot' <<<"$out" \
    && ok "a build that rejects --bootefi falls back to --setBoot" \
    || bad "bootefi fallback failed (exit $rc)"
[[ "$(grep -c . "$TMP/bless-fb1.log" 2>/dev/null)" -ge 2 ]] \
    && grep -q -- '--setBoot' "$TMP/bless-fb1.log" \
    && ok "the second bless form was actually tried" \
    || bad "setBoot was not tried"

new_device fb2
out=$(MSTR_TEST_BLESS_FAIL=both run_patch fb2 "$TMP/apfs-one.plist" --scope=all 2>&1); rc=$?
[[ "$rc" -eq 0 ]] && grep -q 'plain --create-snapshot' <<<"$out" \
    && ok "a build that rejects both flags falls back to a plain snapshot" \
    || bad "plain fallback failed (exit $rc)"

new_device fb3
out=$(MSTR_TEST_BLESS_FAIL=all run_patch fb3 "$TMP/apfs-one.plist" --scope=all 2>&1); rc=$?
[[ "$rc" -eq 1 ]] && grep -q 'could not seal' <<<"$out" \
    && ok "a Mac that cannot seal reports it and stops" \
    || bad "unsealable Mac exited $rc"
[[ ! -f "$TMP/prefs-fb3/com.disable-screentime.state" ]] \
    && ok "a failed seal is not recorded as pending" \
    || bad "a failed seal wrote state"

# ---------------------------------------------------------------------------
printf '\nper-account mode\n'
# ---------------------------------------------------------------------------
# With SIP on, launchd would drop the overrides at the next boot: refuse.
new_device umsip
out=$(MSTR_TEST_SIP=on run_patch umsip "$TMP/apfs-one.plist" --user=501 --scope=screentime 2>&1); rc=$?
[[ "$rc" -eq 1 ]] && grep -q 'SIP is on' <<<"$out" \
    && ok "per-account apply refuses while SIP is on" \
    || bad "per-account apply with SIP on exited $rc: $(printf '%s' "$out" | tail -2 | tr '\n' ' ')"
[[ -z "$(ls "$TMP/launch-umsip" 2>/dev/null)" ]] \
    && ok "the refused per-account apply writes no overrides" \
    || bad "the refused per-account apply wrote overrides"

new_device um
out=$(run_patch um "$TMP/apfs-one.plist" --user=501 --scope=screentime 2>&1); rc=$?
# screentime is 5 session services + 1 shared daemon: only the five are per-account.
[[ "$rc" -eq 0 ]] && grep -q 'switched off 5 per-session service(s) for gui/501' <<<"$out" \
    && ok "per-account mode disables the in-scope session services" \
    || bad "per-account apply (exit $rc): $(printf '%s' "$out" | tail -2 | tr '\n' ' ')"
[[ "$(ls "$TMP/launch-um" | wc -l | tr -d ' ')" -eq 5 ]] \
    && ok "exactly five per-account overrides recorded" \
    || bad "recorded $(ls "$TMP/launch-um" | wc -l | tr -d ' ') overrides, want 5"
[[ ! -e "$TMP/launch-um/com.apple.familycontrols" && ! -e "$TMP/launch-um/com.apple.remotemanagementd" ]] \
    && ok "the two shared daemons are left untouched" \
    || bad "per-account mode touched a shared daemon"
[[ ! -e "$TMP/launch-um/com.apple.familycircled" ]] \
    && ok "services outside the scope are untouched" \
    || bad "per-account mode touched an out-of-scope service"
grep -q 'gap: com.apple.remotemanagementd: declarations still sync and store.' <<<"$out" \
    && ok "per-account apply prints the Remote Management gap" \
    || bad "per-account apply Remote Management gap missing"
grep -q 'RemoteManagementAgent is off, so user-scope declarations do not apply' <<<"$out" \
    && ok "per-account apply says the Remote Management user agent is off" \
    || bad "per-account apply user agent gap missing"
grep -q 'gap: com.apple.familycontrols (not in this scope): legacy Family Controls limits can still apply' <<<"$out" \
    && ok "screentime apply shows the out-of-scope Family Controls gap" \
    || bad "screentime apply Family Controls gap missing"

new_device umall
out=$(run_patch umall "$TMP/apfs-one.plist" --user=501 --scope=all 2>&1); rc=$?
[[ "$rc" -eq 0 ]] && grep -q 'switched off 10 per-session service(s) for gui/501' <<<"$out" \
    && ok "per-account all disables its 10 session services" \
    || bad "per-account all apply (exit $rc): $(printf '%s' "$out" | tail -2 | tr '\n' ' ')"
grep -q 'gap: com.apple.familycontrols: legacy Family Controls limits can still apply' <<<"$out" \
    && ok "per-account apply prints the Family Controls gap" \
    || bad "per-account apply Family Controls gap missing"
grep -q 'App Store and media restrictions' <<<"$out" \
    && ok "per-account apply lists the legacy restriction types" \
    || bad "per-account apply restriction list missing"
grep -q 'gap: com.apple.remotemanagementd: declarations still sync and store.' <<<"$out" \
    && ok "per-account all prints the Remote Management gap" \
    || bad "per-account all Remote Management gap missing"
[[ ! -e "$TMP/launch-umall/com.apple.familycontrols" && ! -e "$TMP/launch-umall/com.apple.remotemanagementd" ]] \
    && ok "per-account all leaves both shared daemons untouched" \
    || bad "per-account all touched a shared daemon"

new_device umcustom
printf 'com.apple.ScreenTimeAgent\ncom.apple.remotemanagementd\n' > "$TMP/prefs-umcustom/com.disable-screentime.jobs"
out=$(run_patch umcustom "$TMP/apfs-one.plist" --user=501 --scope=custom 2>&1); rc=$?
[[ "$rc" -eq 0 ]] && grep -q 'switched off 1 per-session service(s) for gui/501' <<<"$out" \
    && ok "per-account custom disables only the picked agent" \
    || bad "per-account custom apply (exit $rc): $(printf '%s' "$out" | tail -2 | tr '\n' ' ')"
grep -q 'RemoteManagementAgent is not in this pick, so user-scope declarations can still apply' <<<"$out" \
    && ok "custom pick warns when the Remote Management user agent stays on" \
    || bad "custom pick Remote Management warning missing"

chk=$(run_patch um "$TMP/apfs-one.plist" --user=501 --scope=screentime --check >/dev/null 2>&1; echo $?)
[[ "$chk" -eq 0 ]] && ok "--check accepts the per-account state" || bad "--check exited $chk for per-account mode"
chk=$(MSTR_TEST_SIP=on run_patch um "$TMP/apfs-one.plist" --user=501 --scope=screentime --check >/dev/null 2>&1; echo $?)
[[ "$chk" -eq 0 ]] && ok "per-account --check still reads state with SIP on" || bad "--check with SIP on exited $chk for per-account mode"
chk=$(run_patch um "$TMP/apfs-one.plist" --user=501 --scope=all --check >/dev/null 2>&1; echo $?)
[[ "$chk" -eq 1 ]] && ok "--check still reports the rest of a wider scope" || bad "wider scope check exited $chk"

status=$(run_patch um "$TMP/apfs-one.plist" --user=501 --scope=all --status 2>/dev/null)
printf '%s\n' "$status" | awk -F'\t' '$2 == "com.apple.ScreenTimeAgent" && $10 == 1 { f = 1 } END { exit !f }' \
    && ok "--status reads the per-account override" || bad "--status missed the per-account state"
printf '%s\n' "$status" | awk -F'\t' '$2 == "com.apple.familycontrols" && $10 == 0 { f = 1 } END { exit !f }' \
    && ok "--status leaves the shared daemon out" || bad "--status marked the shared daemon disabled"

plan=$(run_patch um "$TMP/apfs-one.plist" --user=501 --scope=all --restore-plan 2>/dev/null)
[[ "$(printf '%s\n' "$plan" | grep -c .)" -eq 10 ]] \
    && ok "restore-plan covers the 10 per-session services in scope" \
    || bad "restore-plan printed $(printf '%s\n' "$plan" | grep -c .) rows, want 10"

out=$(run_patch um "$TMP/apfs-one.plist" --user=501 --scope=screentime --enable 2>&1); rc=$?
[[ "$rc" -eq 0 ]] && grep -q 're-enabled 5 per-session service(s)' <<<"$out" \
    && ok "per-account mode re-enables them" || bad "per-account enable (exit $rc)"
[[ "$(grep -l enabled "$TMP/launch-um"/* 2>/dev/null | wc -l | tr -d ' ')" -eq 5 ]] \
    && ok "re-enable flipped every override" || bad "not every override was re-enabled"
chk=$(run_patch um "$TMP/apfs-one.plist" --user=501 --scope=screentime --enable --check >/dev/null 2>&1; echo $?)
[[ "$chk" -eq 0 ]] && ok "--enable --check says nothing is left to enable" || bad "--enable --check exited $chk"

# Restoring the overrides works with SIP on: uninstall must not need SIP off.
new_device umsip2
run_patch umsip2 "$TMP/apfs-one.plist" --user=501 --scope=screentime >/dev/null 2>&1
out=$(MSTR_TEST_SIP=on run_patch umsip2 "$TMP/apfs-one.plist" --user=501 --scope=screentime --enable 2>&1); rc=$?
[[ "$rc" -eq 0 ]] && grep -q 're-enabled 5 per-session service(s)' <<<"$out" \
    && ok "per-account --enable works while SIP is on" \
    || bad "per-account --enable with SIP on exited $rc: $(printf '%s' "$out" | tail -2 | tr '\n' ' ')"

# ---------------------------------------------------------------------------
printf '\nrenamed jobs\n'
# ---------------------------------------------------------------------------
new_device aud
clean=$(run_patch aud "$TMP/apfs-one.plist" --audit 2>&1); rc=$?
[[ "$rc" -eq 0 && -z "$clean" ]] \
    && ok "audit stays silent when every job is known" \
    || bad "audit on a clean Mac exited $rc and said '$clean'"

cat > "$TMP/aud/System/Library/LaunchAgents/com.apple.ScreenTimeAgent.renamed.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.apple.ScreenTimeAgent.renamed</string>
  <key>Program</key><string>/System/Library/PrivateFrameworks/ScreenTimeCore.framework/Versions/A/ScreenTimeAgent</string>
</dict></plist>
PLIST
out=$(run_patch aud "$TMP/apfs-one.plist" --audit 2>&1); rc=$?
[[ "$rc" -eq 1 ]] && grep -q '^com.apple.ScreenTimeAgent.renamed' <<<"$out" \
    && ok "a job running a patched binary under a new label is reported" \
    || bad "audit missed a renamed job (exit $rc): $out"

# ---------------------------------------------------------------------------
printf '\n%s passed, %s failed\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
