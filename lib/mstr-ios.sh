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
# Usage: mstr-ios.sh [--out=FILE] [--print] [--lock|--removable] [--help]
#   --out=FILE  where to write the profile
#               (default: ~/Desktop/MSTR-iPhone-iPad.mobileconfig)
#   --print     write the profile to stdout instead, for piping or hosting.
#               Nothing else is printed on stdout, only the caveat on stderr.
#   --lock      write the profile so it cannot be removed on the device:
#               Settings has no Remove Profile for it. Taking it off then means
#               Apple Configurator from the Mac that holds the supervision
#               identity, or erasing the device.
#   --removable write a profile Settings will let anyone remove. This is the
#               default: the profile is a switch, not a cage. Removing it
#               turns Screen Time back on; old settings and history do not return.
#
# Read-only for this Mac: it creates one file and changes nothing else.
# Exit: 0 = written, 1 = could not write.

set -uo pipefail

usage() {
    cat <<'EOF'
usage: mstr-ios.sh [--out=FILE] [--print] [--lock|--removable]

  --out=FILE  where to write the profile
              (default: ~/Desktop/MSTR-iPhone-iPad.mobileconfig)
  --print     write the profile to stdout instead
  --lock      the profile cannot be removed on the device
  --removable the profile can be removed in Settings (default)
  --help      this text

Works only on a supervised iPhone or iPad. Changes nothing on this Mac.
Using it clears Screen Time settings on the device and in iCloud, even on a
family-managed account. Old settings and history do not come back.
It switches Screen Time off only: it does NOT stop erasing the device or any
action that asks for the Screen Time passcode (those come from iCloud).
EOF
}

out=""
print_only=0
lock=0
for arg in "$@"; do
    case "$arg" in
        -h|--help) usage; exit 0 ;;
        --out=*) out=${arg#--out=} ;;
        --print) print_only=1 ;;
        --lock)  lock=1 ;;
        --removable) lock=0 ;;
        *)
            echo "mstr-ios: unknown option '$arg'" >&2
            usage >&2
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
    local removal="false"
    [[ "$lock" -eq 1 ]] && removal="true"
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
	<$removal/>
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
    plain "  Using this profile clears Screen Time settings on the device and in"
    plain "  iCloud, even on a family-managed account. The old settings and history"
    plain "  do not come back."
    echo
    plain "  Apple applies this restriction only to a supervised iPhone or iPad."
    plain "  On an unsupervised one the profile installs and does nothing: Settings"
    plain "  > General > VPN & Device Management shows it, Screen Time stays on."
    if [[ "$lock" -eq 1 ]]; then
        plain "  Install this locked profile only once the device is supervised: on an"
        plain "  unsupervised one it does nothing and erasing would be the only way to"
        plain "  get rid of it."
    fi
    echo
    plain "  To supervise it without erasing anything, use Cowabunga Lite --"
    plain "  github.com/leminlimez/CowabungaLite. Nothing to set up on this Mac: open"
    plain "  it, plug the phone in, Setup Options > Enable Supervision and Skip Setup >"
    plain "  Apply. Turn on Skip Setup as well: supervision alone makes iOS look for the"
    plain "  remote MDM enrolment a hand-supervised device does not have, and setup"
    plain "  fails with \"unsupported_url\". Skip Setup marks setup finished, so that"
    plain "  request is never made."
    echo
    plain "  This profile only switches Screen Time off. It does NOT stop the"
    plain "  device from being erased, and it does not stop any other action that"
    plain "  asks for the Screen Time passcode. Those controls come from iCloud,"
    plain "  and MSTR cannot stop them."
    echo
    plain "  Works on a child/teen account a parent manages too: Screen Time stays"
    plain "  restricted there, even while Screen Time Sharing is on. With Screen"
    plain "  Time off on the Mac too, Sign Out works there as well. The old family"
    plain "  settings were cleared in iCloud, so removing the profile turns Screen"
    plain "  Time back on but does not restore them: the organizer must set them"
    plain "  again (and can still change them for that member later)."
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
plain "    3. Settings > Screen Time says \"Screen Time has been restricted.\", and"
plain "       Enable Screen Time is greyed out."
echo
if [[ "$lock" -eq 1 ]]; then
    plain "  This profile cannot be removed on the device: Settings has no Remove"
    plain "  Profile for it, so Screen Time cannot just be switched back on. To put it"
    plain "  back, remove it with Apple Configurator from the Mac that supervised the"
    plain "  device (when that Mac holds the supervision identity), or erase the device"
    plain "  and restore from a backup. The removal flag itself does not touch data,"
    plain "  but switching Screen Time off still clears its settings and history."
    dim   "  Want one Settings can remove? Run again with --removable."
else
    plain "  To put Screen Time back: same pane on the device > Remove Profile."
    dim   "  That works on any device, supervised or not: only a locked profile"
    dim   "  blocks removal in Settings, and this one is not locked."
    plain "  Switching Screen Time off clears its settings locally and in iCloud, even"
    plain "  on a family-managed account. Removing the profile turns Screen Time back"
    plain "  on, but the old settings and history do not come back; it starts from"
    plain "  zero."
fi
caveat
