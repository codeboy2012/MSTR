#!/bin/bash
#
# mstr-ios.sh -- build the iPhone/iPad profile that switches Screen Time off.
#
# On a Mac, MSTR edits launchd jobs. iOS and iPadOS do not expose Screen Time
# that way, so the only thing a Mac can hand an iPhone or iPad is a
# configuration profile -- this writes that one file.
#
# It holds Apple's Restrictions payload (com.apple.applicationaccess) with
# allowEnablingRestrictions = false. On iOS 12 and later that turns Screen Time
# off and greys out "Enable Screen Time" in Settings. Apple enforces that key
# only on a supervised device, so the profile says so when it is written.
#
# Usage: mstr-ios.sh [--out=FILE] [--print]
#   --out=FILE  where to write the profile
#               (default: ~/Desktop/MSTR-iPhone-iPad.mobileconfig)
#   --print     write the profile to stdout instead, for piping or hosting.
#               Nothing else is printed on stdout, only the caveat on stderr.
#
# Read-only for this Mac: it creates one file and changes nothing else.
# Exit: 0 = written, 1 = could not write.

set -uo pipefail

out=""
print_only=0
for arg in "$@"; do
    case "$arg" in
        --out=*) out=${arg#--out=} ;;
        --print) print_only=1 ;;
        *)
            echo "mstr-ios: unknown option '$arg'" >&2
            echo "usage: mstr-ios.sh [--out=FILE] [--print]" >&2
            exit 1
            ;;
    esac
done

green() { printf '\033[32m%s\033[0m\n' "$1"; }
red()   { printf '\033[31m%s\033[0m\n' "$1"; }
dim()   { printf '\033[2m%s\033[0m\n' "$1"; }
plain() { printf '%s\n' "$1"; }

# A UUID in the form plists want. uuidgen is on every macOS; the /dev/urandom
# fallback keeps this working on a stripped-down system (and under tests).
make_uuid() {
    local hex
    if command -v uuidgen >/dev/null 2>&1; then
        uuidgen | tr 'a-f' 'A-F'
        return
    fi
    hex=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
    printf '%s-%s-%s-%s-%s\n' "${hex:0:8}" "${hex:8:4}" "${hex:12:4}" \
        "${hex:16:4}" "${hex:20:12}" | tr 'a-f' 'A-F'
}

# The profile itself. Two fresh UUIDs per generation: installing a newly
# generated copy replaces the old one on the device instead of sitting next to
# it, because the PayloadIdentifier is the same.
profile() {
    cat <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>PayloadContent</key>
	<array>
		<dict>
			<key>PayloadDescription</key>
			<string>Switches Screen Time off and greys out Enable Screen Time in Settings.</string>
			<key>PayloadDisplayName</key>
			<string>Screen Time</string>
			<key>PayloadIdentifier</key>
			<string>com.mstr.screentime-off.restrictions</string>
			<key>PayloadType</key>
			<string>com.apple.applicationaccess</string>
			<key>PayloadUUID</key>
			<string>$(make_uuid)</string>
			<key>PayloadVersion</key>
			<integer>1</integer>
			<key>allowEnablingRestrictions</key>
			<false/>
		</dict>
	</array>
	<key>PayloadDescription</key>
	<string>MSTR: Screen Time off on this iPhone or iPad.</string>
	<key>PayloadDisplayName</key>
	<string>MSTR -- Screen Time off</string>
	<key>PayloadIdentifier</key>
	<string>com.mstr.screentime-off</string>
	<key>PayloadOrganization</key>
	<string>MSTR</string>
	<key>PayloadRemovalDisallowed</key>
	<false/>
	<key>PayloadScope</key>
	<string>System</string>
	<key>PayloadType</key>
	<string>Configuration</string>
	<key>PayloadUUID</key>
	<string>$(make_uuid)</string>
	<key>PayloadVersion</key>
	<integer>1</integer>
</dict>
</plist>
PLIST
}

caveat() {
    echo
    plain "  Apple applies this restriction only to a supervised iPhone or iPad."
    plain "  On an unsupervised one the profile installs and does nothing: Settings"
    plain "  > General > VPN & Device Management shows it, Screen Time stays on."
    echo
    plain "  To supervise without erasing, use a partial backup restore -- Cowabunga"
    plain "  Lite's Enable Supervision, with this Mac's name, or a school/company"
    plain "  manager. Turn on SUPERVISION ONLY: leave Skip Setup off. Supervision"
    plain "  with the setup skipped and no real MDM enrolment leaves iOS waiting for"
    plain "  an enrolment it cannot reach, fails with \"unsupported_url\", and the"
    plain "  phone does not get past setup. Let the setup screen run instead."
    echo
    plain "  Apple Configurator's Prepare also supervises, but it erases the device"
    plain "  first, so back it up before you start."
}

if [[ "$print_only" -eq 1 ]]; then
    profile
    caveat >&2
    exit 0
fi

if [[ -z "$out" ]]; then
    # sudo keeps the caller in SUDO_USER but moves $HOME to /var/root; the file
    # is for the person who asked, so it goes on their Desktop.
    who="${SUDO_USER:-$(id -un)}"
    home=$(dscl . -read "/Users/$who" NFSHomeDirectory 2>/dev/null | awk '{print $2}')
    [[ -n "$home" && -d "$home" ]] || home="$HOME"
    out="$home/Desktop/MSTR-iPhone-iPad.mobileconfig"
fi

dir=$(dirname "$out")
if [[ ! -d "$dir" ]]; then
    red "  [fail] no such directory: $dir"
    dim   "         pick somewhere else with --out=/path/to/profile.mobileconfig"
    exit 1
fi
if ! profile > "$out.tmp.$$" 2>/dev/null; then
    rm -f "$out.tmp.$$"
    red "  [fail] could not write in $dir"
    dim   "         pick somewhere else with --out=/path/to/profile.mobileconfig"
    exit 1
fi
mv -f "$out.tmp.$$" "$out" || { rm -f "$out.tmp.$$"; red "  [fail] could not write $out"; exit 1; }
chmod 644 "$out" 2>/dev/null || true

green "  [ok] profile written: $out"
echo
plain "  For one iPhone or iPad, or the same file for each of them:"
plain "    1. AirDrop it to the device (unlocked, AirDrop set to Contacts Only"
plain "       or Everyone). Mail or Files works too."
plain "    2. On the device: Settings > General > VPN & Device Management >"
plain "       MSTR -- Screen Time off > Install."
plain "    3. Settings > Screen Time is gone, and Enable Screen Time is greyed out."
echo
plain "  To put Screen Time back: same pane on the device > Remove Profile."
dim   "  (A supervised device that a school or employer manages may refuse both.)"
caveat
