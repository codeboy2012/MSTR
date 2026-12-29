# MSTR

**MSTR removes Screen Time on a Mac. It also writes the profile that removes
Screen Time on a supervised iPhone or iPad.**

One command and one reboot on a Mac; on a terminal it asks what to do. Built
for macOS 15 (Sequoia), 26 (Tahoe) and 27 (Golden Gate). Tested on macOS 26
(Intel) and on macOS 27 (Apple Silicon M5).

> **Important: MSTR clears Screen Time settings.** Using MSTR clears Screen Time
> settings on your device and in iCloud, even on a family-managed account. The
> old settings and Screen Time history are deleted and do not come back.

> **Important: what the iPhone/iPad profile does not do.** Blocking Screen Time
> on an iPad or iPhone does not stop the device from being erased, and does not
> stop any other action that asks for the Screen Time passcode. Those controls
> come from iCloud, and MSTR cannot stop them. The profile only switches Screen
> Time off. It cannot remove or bypass a Screen Time passcode.

## What MSTR does

| Where | What happens |
|---|---|
| **This Mac** | Switches off Screen Time: the dashboard, usage tracking, limits, downtime, Family Controls and the services that carry Screen Time policy. Also clears Screen Time settings locally and in iCloud, even on a family-managed account. |
| **An iPhone or iPad** | `mstr ios` writes a configuration profile. On a supervised device it switches Screen Time off and clears its Screen Time settings locally and in iCloud, even on a family-managed account. On an unsupervised device it installs but does nothing. |
| **Other Macs and devices** | MSTR does not patch them, but Screen Time settings stored in iCloud are cleared for the signed-in Apple Account (even a family-managed one). |

With one real local account the Mac patch is **system-wide** (sealed System
volume patch, one reboot). With two or more accounts it uses **per-account
mode** for the account that ran it, with no reboot. `--global` and `--per-user`
choose the mode. In per-account mode the two shared system daemons stay on, so
legacy Family Controls limits can still apply; `--check` prints the details.

**Sign Out on a child account:** with Screen Time off, Sign Out works on a
parent-managed child/teen account too. On the iPhone or iPad the profile keeps
Screen Time off even while Screen Time Sharing is on or off.

## Requirements

- macOS 11 or later (main targets: 15, 26 and 27). macOS 27 runs on Apple
  Silicon only; macOS 26 was the last Intel release.
- SIP filesystem protections off (**Permissive Security** on Apple Silicon).
- For system-wide mode: Authenticated Root and FileVault off too. Per-account
  mode writes no System-volume files, so it needs only SIP off.
- No MDM enrolment, unless `--allow-managed` is given on purpose.

> **macOS 27 notice:** MSTR is tested on macOS 27 only on an Apple Silicon M5
> MacBook. Other Apple Silicon models are untested. Run `bash install.sh
> --check` and `mstr status` after installing, and turn MSTR off with
> `uninstall.sh` if anything looks wrong.

## Install on a Mac

```bash
git clone https://github.com/codeboy2012/MSTR.git
cd MSTR
sudo bash install.sh
```

Or, in one line:

```bash
curl -L github.com/codeboy2012/MSTR/raw/main/i | sudo bash
```

The one-line installer downloads one fixed release tarball (tag `v2.0.0`),
checks its SHA-256, unpacks it to a temp dir, runs the checks, applies the patch
and removes the temp dir. It keeps the output in `/tmp/mstr-install.log`.

On a terminal, `install.sh` asks what to do:

1. Remove Screen Time on this Mac
2. Make an iPhone/iPad profile (removable in Settings)
3. Make an iPhone/iPad profile that cannot be removed on the device
   (explains the limits and asks you to confirm first)

Options 2 and 3 write the profile and exit; they need no root.

Options for the Mac install:

```bash
bash install.sh --check              # read-only report, no root
bash install.sh --dry-run             # preview services, files and reboot
sudo bash install.sh --global         # system-wide even with several accounts
sudo bash install.sh --per-user       # this account only, even with one account
sudo bash install.sh --user=502       # per-account for that uid
sudo bash install.sh --ask-mode       # ask system-wide or this account first
sudo bash install.sh --allow-managed  # continue on an MDM-enrolled Mac
sudo bash install.sh --list           # the 12 services
bash install.sh --version
```

`--no-pull` is accepted for old scripts; `install.sh` never pulls or updates
itself. `--ref=<tag>` makes it refuse to run unless the clone is at that tag.

Exit codes: `0` applied or already applied, `1` still to do or failed, `2`
blocked by a prerequisite (`--check`: `0` applied, `1` can be applied).

### Read this first: two security switches

In system-wide mode MSTR edits files on the sealed System volume and re-seals a
new boot snapshot. Do this once, then run the installer again:

1. **System Settings → Privacy & Security → FileVault → Turn Off.**
2. Shut down, hold the power button, choose **Options**.
3. On Apple Silicon open **Utilities → Startup Security Utility → Reduced
   Security** first. Then in Terminal run `csrutil disable` and
   `csrutil authenticated-root disable`.
4. Reboot into macOS and run the installer again.

On Apple Silicon the Mac is then in **Permissive Security**, which is what MSTR
needs. Turning SIP off puts an Apple Silicon Mac in Permissive Security even in
per-account mode. Turn the protections back on when you uninstall.

### A new Mac with family Screen Time

Install MSTR **before** signing in to the family Apple Account. A new Mac starts
with a local account and no Apple Account, so Screen Time is not on yet. Patch
it first; when you sign in afterwards, the Screen Time services are already off.
Using MSTR clears Screen Time settings locally and in iCloud, even on a
family-managed account.

In Setup Assistant, Terminal is **Control + Option + Command + T**. The
one-line installer works there (run as root via `su -`, set a root password
first) and reboots once. **Do not** sign in to the family Apple Account first:
family Screen Time comes from iCloud and is forced on as soon as that account
signs in. The **Skip** button on Setup Assistant's Screen Time pane does not
stop it. After the reboot, skip the Apple Account, create a local account, and
sign in to Apple later.

## Mobile devices: iPhone and iPad

```bash
mstr ios                            # -> ~/Desktop/MSTR-iPhone-iPad.mobileconfig
bash install.sh --ios               # same thing straight from the clone
bash install.sh --ios --lock        # profile cannot be removed on the device
bash install.sh --ios --removable   # removable in Settings (default)
bash install.sh --ios --out=FILE    # write the profile somewhere else
bash install.sh --ios --print       # write the profile to stdout
```

The profile holds Apple's Restrictions payload with
`allowEnablingRestrictions = false`. On iOS 12 and later that turns Screen Time
off and greys out **Enable Screen Time** in Settings. The pane stays and reads
*Screen Time has been restricted.* — that line confirms the profile took effect.

> **The profile only works on a supervised iPhone or iPad.** On an unsupervised
> device the profile installs and is not applied; Screen Time keeps running.

**What it does not do:** the profile only switches Screen Time off. It does not
stop the device from being erased, and it cannot remove or bypass the Screen
Time passcode. Actions that ask for the Screen Time passcode — including Erase
All Content and Settings — come from iCloud, and MSTR cannot stop them.

**It clears Screen Time settings.** On a supervised device the profile clears
Screen Time settings on the device and in iCloud, even on a family-managed
account. The old settings and history do not come back.

**Supervise it without erasing** with [Cowabunga
Lite](https://github.com/leminlimez/CowabungaLite/releases/latest). Open the
app, plug the phone in, trust the Mac, open **Setup Options**, tick **Enable
Supervision** and **Skip Setup**, and press **Apply**. Turn **Skip Setup** on
together with supervision: supervision alone makes iOS look for a remote MDM
enrolment the device does not have, and setup fails with `unsupported_url`;
Skip Setup marks setup finished so that request is never made. If the phone
shows *iPhone Partially Set Up*, tap **Continue with Partial Setup**, never
erase.

Then AirDrop the `.mobileconfig` file to the unlocked device and install it:
**Settings → General → VPN & Device Management → MSTR — Screen Time off →
Install**. One profile per device; the same file works for each.

**The profile is removable by default.** **Remove Profile** puts Screen Time
back on any device. `--lock` writes a profile Settings will not remove; taking
it off then means Apple Configurator from the Mac that holds the supervision
identity, or an erase plus a restore from backup. Removing the profile turns
Screen Time on again, but the old settings and usage history do not come back:
switching Screen Time off clears its settings locally and in iCloud, even on a
family-managed account, and deletes the history.

### If a parent manages this account

It works there too. Supervision and the profile hold on a **child/teen account
in a Family group**, and Screen Time stays off. Settings shows *Screen Time has
been restricted.*, even while Screen Time Sharing is on for the family. With
Screen Time off on the Mac too, signing out of the child/teen account works.

**Using MSTR clears Screen Time settings for that family-managed account in
iCloud as well as on the device.** The organizer's old limits and downtime are
deleted. If you remove the profile, Screen Time turns back on, but the old
settings do not come back from iCloud: the organizer must set them again
(Family Sharing → member → Screen Time). The organizer can still change Screen
Time for the Apple Account later. **Online services cannot be patched.**

## Can MSTR hide only some apps from Screen Time?

No, not on a stock iPhone or iPad. Screen Time records every app that runs.
Hiding an app icon, renaming it or changing its icon does not hide it from
Screen Time: the app is still listed under Apps & Websites and in the usage
totals. A configuration profile can block an app from launching, but it cannot
keep the app out of Screen Time. On a Mac, MSTR either switches all of Screen
Time off or leaves it on. There is no option to hide or spoof one app.

## Update

```bash
bash update.sh --tag=vX.Y.Z --sha256=<hash from release notes>
```

`update.sh` fetches the release tags, verifies a signed tag against a trusted
key or the tarball SHA-256 you pass, then fast-forwards the clean clone and runs
`install.sh --no-pull`. `--check` verifies only, `--no-run` updates only the
clone. A clone ahead of the newest release or with local or untracked files is
refused. The one-line `i` installer pins the release tag and its SHA-256.

## Release

A release is ready when `VERSION` in `install.sh`, the top `CHANGELOG.md`
heading, the git tag `vX.Y.Z`, `i`'s pinned tag and SHA-256, and the release
tarball agree. `tests/release_check.sh` checks them and exits non-zero on any
mismatch; the manual `release-check` GitHub workflow runs it. Move the
`Unreleased` entries in `CHANGELOG.md` under `## vX.Y.Z — YYYY-MM-DD`, set
`VERSION` and `i`'s tag, commit and tag `vX.Y.Z`, add the tarball SHA-256 to
`i` and the release notes, then run `tests/release_check.sh`. If a release tag
is moved, a clone that already fetched the old tag must run
`git fetch --tags --force` before the release check can see the new one.

## Uninstall

```bash
sudo bash uninstall.sh
sudo bash uninstall.sh --dry-run
```

`uninstall.sh` re-enables the Screen Time jobs, re-seals a snapshot, removes the
daemon or login agent, the scripts, the records and the `mstr` command, and
says when a reboot is needed. It restores each job to the `Disabled` value MSTR
found before its first patch. Uninstalling does not restore Screen Time
settings or history cleared by MSTR, locally or in iCloud; set them up again by
hand. Afterwards turn SIP and Authenticated Root back on in Recovery, set Full
Security on Apple Silicon, and turn FileVault back on.

## The 12 services

Each service MSTR switches off is one file in [`patches/`](patches/). The
installer, uninstaller and `mstr` all read those files.

| # | Service | What it is |
|---|---|---|
| 1 | [`com.apple.ScreenTimeAgent`](patches/01-com.apple.ScreenTimeAgent.patch) | Draws the Screen Time dashboard and keeps its totals |
| 2 | [`com.apple.ScreenTimeSettingsAgent`](patches/02-com.apple.ScreenTimeSettingsAgent.patch) | Reads and writes the Screen Time settings |
| 3 | [`com.apple.UsageTrackingAgent`](patches/03-com.apple.UsageTrackingAgent.patch) | Records which apps and websites you use |
| 4 | [`com.apple.FamilyControlsAgent`](patches/04-com.apple.FamilyControlsAgent.patch) | Enforces parental controls for the signed-in user |
| 5 | [`com.apple.familycontrols.useragent`](patches/05-com.apple.familycontrols.useragent.patch) | Parental-control prompts and pane |
| 6 | [`com.apple.familynotificationd`](patches/06-com.apple.familynotificationd.patch) | Time-limit and downtime notifications |
| 7 | [`com.apple.ManagedSettingsAgent`](patches/07-com.apple.ManagedSettingsAgent.patch) | Pushes managed restrictions into apps |
| 8 | [`com.apple.familycircled`](patches/08-com.apple.familycircled.patch) | Family membership; feeds the Family pane |
| 9 | [`com.apple.familycontrols`](patches/09-com.apple.familycontrols.patch) | Parental Controls daemon (`parentalcontrolsd`) |
| 10 | [`com.apple.RemoteManagementAgent`](patches/10-com.apple.RemoteManagementAgent.patch) | Serves management declarations to this user |
| 11 | [`com.apple.remotemanagementd`](patches/11-com.apple.remotemanagementd.patch) | Delivers the same declarations system-wide |
| 12 | [`com.apple.dmd`](patches/12-com.apple.dmd.patch) | Delivers the Screen Time limits that block apps |

## Risks

- **SIP and Authenticated Root are off while MSTR is installed.** On Apple
  Silicon that puts the Mac in **Permissive Security**. Turn them back on when
  you are done.
- **FileVault is off** in system-wide mode.
- **Screen Time settings are cleared locally and in iCloud.** Using MSTR clears
  Screen Time settings on the device and in iCloud for the Apple Account, even
  on a family-managed account. The old settings and history do not come back
  when you uninstall or remove the profile.
- **Apple updates replace the System volume.** The daemon re-applies the patch
  at boot; the login agent re-applies it per account at login. A job renamed by
  macOS is skipped and reported by `mstr status`.
- **In system-wide mode every local account is affected.** With two or more
  accounts the installer uses per-account mode. There, the shared daemons stay
  on: `com.apple.familycontrols` can still enforce legacy Family Controls
  limits (web content filters, app allow/deny lists, time allowances and
  curfews), and `com.apple.remotemanagementd` still syncs declarations.
- **MSTR is a shell script that runs as root** and changes system files. Read it
  first.

## Tests

```bash
bash tests/run.sh
```

No root, no reboots, no network. The suite checks `bash -n`, the catalogue,
`--check` and `--dry-run`, the iPhone/iPad profile (including the passcode and
erase note), the Setup Assistant path, the patch engine against a simulated
Mac, the updater, the release gate and ShellCheck. `.github/workflows/tests.yml`
runs it on a macOS runner for each push and pull request.

The suite uses sandboxes and fakes: it cannot install a profile on a real
device or patch a real System volume. `tests/REAL_DEVICES.md` is the manual
checklist for a real Mac and iPhone/iPad, with the result log. Its v2.0.0
rows were not run on physical hardware.

## Repository layout

```
install.sh                     installer, --check/--dry-run, iPhone/iPad profile
update.sh                      verified update: signed tag or SHA-256, then install
uninstall.sh                   the same in reverse
i                              one-line installer (curl -L .../i | bash or sudo bash)
lib/mstr-paths.sh              shared state and install paths for all scripts
lib/disable-screentime.sh      the patch itself; reads patches/ and applies it
lib/com.disable-screentime.plist  the boot daemon (system-wide mode)
lib/disable-screentime-login.sh  per-account login helper (chosen account only)
lib/com.disable-screentime.user.plist  the per-account login agent
lib/mstr-ios.sh                the iPhone/iPad profile generator (`mstr ios`)
patches/NN-<label>.patch       one file per service
bin/mstr                       the installed command: status, apply, ios
tests/run.sh                   the regression suite (no root)
tests/setup.sh                 the Setup Assistant path in a sandbox
tests/patch_sandbox.sh         the patch itself against a simulated Mac
tests/dry_run.sh               the --dry-run previews in a sandbox
tests/ask_mode.py              pty driver for install.sh --ask-mode
tests/i_flow.py                pty driver for the one-line installer i
tests/menu_ios.py              pty driver for the iPhone/iPad menu options 2 and 3
tests/REAL_DEVICES.md          manual real-Mac and real-device checklist and results
tests/update_sandbox.sh        verified updater against a local upstream repo
tests/release_check.sh         release version/tag/i/tarball consistency gate
tests/release_sandbox.sh       tests for release_check.sh against fixtures
tests/shellcheck.sh            ShellCheck, skipped when it is not installed
.github/workflows/tests.yml    CI: bash -n, ShellCheck and tests/run.sh
CHANGELOG.md                   what changed in each release
```

## Credits

Based on [jasonzli-DEV/Screentime-Rover](https://github.com/jasonzli-DEV/Screentime-Rover).
