# Changelog

Tags match `install.sh --version` (installer version and commit). `install.sh --ref=vX.Y.Z`
refuses to run unless the clone is already checked out at that tag, so a
known-good release stays reproducible. `tests/release_check.sh` fails unless
`VERSION`, the top changelog heading, the git tag, and the tarball SHA-256
pinned in the top changelog section agree with the release tarball.

## v2.1.0 — 2026-12-29

Release tarball `v2.1.0.tar.gz` SHA-256:
`9a90d3d1335c14af03560f702ae09ae72b88e18a103bcda77353152ae0424abd`

### Added

- `install.sh` is now the one-line installer. Piped from curl with no clone
  next to it, it clones https://github.com/codeboy2012/MSTR.git into a temp
  dir, runs itself from that clone with `--ask-mode`, reads answers from the
  terminal (`/dev/tty`, or `/dev/null` when there is none), keeps the output
  in `/tmp/mstr-install.log`, removes the temp dir on exit and returns the
  installer exit code. `MSTR_REPO` and `MSTR_LOG` override the clone URL and
  the log path. Git is required; a missing or failed clone prints how to
  install the Command Line Tools (`xcode-select --install`). A run inside a
  clone behaves as before.
- `tests/one_line.py`: pty tests for the one-line path (piped stdin, clone
  through `MSTR_REPO`, `/dev/tty` prompts, cancel, log, temp-dir cleanup,
  `--version`, `--help`, `--ios --print` and a failed clone). `tests/run.sh`
  checks the README one-liner and that `i` is gone.
- README rewritten with badges, feature and platform tables, installer and
  updater option tables, testing, troubleshooting, repository structure and
  release verification sections. It keeps the clearing warning, the
  passcode/erase caveats and the app-hiding FAQ.

### Changed

- The separate one-line installer `i` and `tests/i_flow.py` are removed. The
  README install command is now
  `curl -L github.com/codeboy2012/MSTR/raw/main/install.sh | sudo bash`.
  README Requirements lists Git (`xcode-select --install` on a new Mac).
- `tests/release_check.sh` and `tests/release_sandbox.sh` read the release
  tarball SHA-256 pin from the top `CHANGELOG.md` section instead of `i`, and
  no longer check an `i` file. `CHANGELOG.md`, the ShellCheck list and the CI
  workflows drop `i`; the release-check workflow step is renamed.
- README Release notes say that a clone which already fetched a moved release
  tag must run `git fetch --tags --force` before the release check can see the
  new tag.

### Fixed

- The README clearing warning now says using MSTR clears Screen Time settings
  locally and in iCloud, even on a family-managed account, for both the Mac
  and a supervised iPhone/iPad. The v2.0.0 notes say `uninstall.sh` warns that
  cleared settings and history are not restored.

## v2.0.0 — 2026-12-29

Release tarball `v2.0.0.tar.gz` SHA-256:
`befd881590aa614feb68ba322bc99f80f01493bbc82ac6f8f8ac436171cc75ae`

### Added

- `lib/mstr-paths.sh`: one shared file for every preference/state path, every
  installed file path and the old-version cleanup paths. `install.sh`,
  `uninstall.sh`, `mstr`, `disable-screentime.sh` and
  `disable-screentime-login.sh` source it; `install.sh` installs it to
  `/Library/Scripts/mstr-paths.sh`, `--check` compares it, and `uninstall.sh`
  removes it.
- README FAQ on hiding or spoofing apps from Screen Time: not possible on a
  stock iPhone or iPad. Screen Time records every running app, and hiding an
  icon or changing an app's identity does not remove it from Screen Time.
- `install.sh` menu option 3 (locked iPhone/iPad profile) now says the profile
  cannot be removed in Settings and asks `Type yes to continue` before it
  writes the file. Anything else cancels.
- `tests/menu_ios.py`: pty tests for menu options 2 and 3 (remove, cancel and
  confirm) against a fake home folder. `tests/setup.sh` checks that install
  removes old `mstr-tui.sh`, resume plist, scope, jobs and pause files, and
  `tests/run.sh` checks that uninstall --dry-run lists the old scope and pause
  files.
- `tests/REAL_DEVICES.md`: manual checklist for a real Mac and supervised
  iPhone/iPad, with a result log. No physical device was available for
  v2.0.0; the automated suite uses sandboxes only.

### Changed

- MSTR is now only a Screen Time remover. The Mac patch switches off the 12
  Screen Time services. The scope choices (Family Controls only, Screen Time
  only, Sign Out only, Everything, Manual) and the Ask to Buy patches are
  removed, along with the terminal app (`--ui`), `mstr pause`/`resume`/
  `diagnose`/`--log`, `--manual` and `--jobs`. `--scope=all` is still accepted
  for old scripts.
- `install.sh` on a terminal now asks what to do: remove Screen Time on this
  Mac, make a removable iPhone/iPad profile, or make a locked one. `--ios`
  keeps the same profile options (`--out`, `--print`, `--lock`, `--removable`).
- The iPhone/iPad profile, the README and the installer help now say plainly
  that blocking Screen Time on an iPhone or iPad does not stop the device from
  being erased or any other action that asks for the Screen Time passcode:
  those come from iCloud and MSTR cannot stop them. The profile also keeps
  Screen Time off on a supervised child/teen device even while Screen Time
  Sharing is on, and Sign Out works on the Mac once Screen Time is off.
- MSTR now warns that using it clears Screen Time settings locally and in
  iCloud, even on a family-managed account, and that the old settings and
  Screen Time history do not come back. The old claims that iCloud and other
  devices are untouched, and that organizer settings come back from iCloud
  within minutes, are removed from the README, installer, `mstr` and
  iPhone/iPad profile. `uninstall.sh` now says uninstalling does not restore
  cleared settings or history, and the tests check the warning text.

## v1.11.0 — 2026-12-27

Release tarball `v1.11.0.tar.gz` SHA-256:
`ba692fa089c6f86223529a9fad53962cf8f08f851b0518e6c0f33bdf36b5fe5b`

### Added

- `tests/release_check.sh` and `tests/release_sandbox.sh`: a release gate that
  fails when `install.sh` VERSION, the top CHANGELOG release heading, the git
  tag `vX.Y.Z` (including its VERSION, changelog and `i` tag), or `i`'s pinned
  tag and SHA-256 disagree, or when the release tarball content does not match
  the tag tree. It accepts a local `--tarball=FILE` or downloads the GitHub tag
  archive. The manual `release-check` GitHub workflow runs it, and README has
  the release steps, including the gap before `i` gets its SHA-256 pin.
- `update.sh`: one verified update command for a clone, `bash update.sh`, run
  as the clone owner (not with `sudo`). It fetches release tags, checks a signed
  tag against a trusted keyring or allowed-signers file, or checks the release
  tarball SHA-256 passed with `--sha256=HEX` (from the release notes) for an
  unsigned tag; the unpacked tree must also equal the tag commit tree. Only
  then does it fast-forward the clean clone and run `install.sh --no-pull` (or
  `uninstall.sh --no-pull` with `--uninstall`) through `sudo`. `--check`
  verifies only, `--no-run` updates only the clone, and a clone that is ahead
  of the newest release or has local or untracked files is refused (checked
  again before sudo, because install.sh reads the working tree).
- `tests/update_sandbox.sh`: local upstream tests for unsigned, signed,
  untrusted-signer, bad-checksum and mismatched-tree releases, root refusal,
  dirty and ahead clones, sudo handoff, and temporary ref/dir cleanup.
- Per-account gap reporting in `install.sh --check`, `--dry-run`, the install
  summary, `mstr status`, `mstr apply --dry-run` and the patch script. It names
  the shared daemons left running for the chosen scope or manual pick:
  `com.apple.familycontrols` can still enforce legacy Family Controls limits
  (web content filters, app allow/deny lists, time allowances and curfews),
  and `com.apple.remotemanagementd` still syncs and stores declarations while
  `RemoteManagementAgent` is off, so user-scope declarations do not apply.
  A manual pick that includes `com.apple.remotemanagementd` but not
  `com.apple.RemoteManagementAgent` warns that user-scope declarations can
  still apply.
- `tests/run.sh`, `tests/dry_run.sh` and `tests/patch_sandbox.sh` check the gap
  text, scope filtering and the manual-pick case.
- `install.sh --dry-run` and `mstr apply --dry-run`: read-only previews that
  need no root and change nothing. They never update the clone and skip the
  `yes` prompt, show readiness blockers and any active pause, and list every service,
  file, boot snapshot and reboot step. `mstr apply --dry-run` also accepts
  `--jobs=` and `--scope=`, checks them, and writes no preference files.
- `tests/dry_run.sh`: sandbox checks for both previews, including manual picks,
  pause, already-patched and pending-reboot state, per-account mode, blockers
  and that no files change.
- `mstr diagnose`: a read-only report for bug reports showing the macOS version
  and build, Mac model, security state (SIP filesystem protections,
  Authenticated Root, FileVault), mode, scope, unknown Screen Time jobs and
  recent log lines. Account names, home paths, the Mac's name and the
  per-account uid are hidden before it prints; the boot log is used in
  system-wide mode and the unified log in per-account mode.
- Per-account login output now reaches the unified log: the login helper sends
  each patch line through `logger` under the tag `disable-screentime-login`.
  `mstr --log` and `mstr diagnose` read it with the same query.
- `--help` on `install.sh`, `uninstall.sh`, `lib/mstr-tui.sh` and
  `lib/mstr-ios.sh`; an unknown option now prints the full usage.
- `--check` exits `2` when FileVault is on (system-wide mode), and `--check
  --allow-managed` reports the managed Mac as allowed instead of blocked.
- `--global` together with `--user=<uid>` is rejected (exit `2`), in either
  order.
- README tables "Supported Macs and macOS versions" and "What MSTR changes —
  and does not". They state the macOS 27 Apple Silicon limit, and what happens
  on other accounts, on a supervised iPhone or iPad, on other devices and in
  iCloud.
- `tests/run.sh` checks for SIP-on and FileVault-on `--check`, `--allow-managed`,
  `--global` + `--user`, `--ios --out` with spaces, `--help`, and the README and
  `docs/tui.svg` facts.

### Changed

- `install.sh` and `uninstall.sh` no longer pull `main` or restart themselves
  on new code. They use the clone as it is, so root runs only code already in
  the clone. `--no-pull` is still accepted as a no-op for old scripts. README
  now gives one safe update command: `bash update.sh`.
- Per-account gap facts and wording now come from one read-only
  `lib/disable-screentime.sh --gap` query, driven by the selected patch entries.
  `install.sh`, `mstr status` and previews format that output, so scope rules
  cannot drift. The install summary no longer prints the gap three times. The
  Screen Time only scope notes that `com.apple.familycontrols` is outside the
  scope, and every gap output also names App Store and media restrictions.
- README now states the per-account gap exactly: which shared daemon can still
  enforce legacy limits, why it cannot be per-account, and that Remote
  Management user declarations need `RemoteManagementAgent`. Risks and FAQ
  wording are updated to match.
- Recovery steps now say Reduced Security is only the starting point on Apple
  Silicon: `csrutil disable` then downgrades the Mac to Permissive Security,
  which MSTR needs. The per-account refusal says the same.
- Per-account mode refuses to apply while SIP is on, instead of writing launchd
  overrides macOS drops at the next boot. `--enable` (uninstall) still works
  with SIP on.
- The original-state record (`com.disable-screentime.orig`) is written
  incrementally: labels added by the catalogue later are recorded too, and
  `record_orig` maps a plist file name to its label (so `com.apple.dmd.agent`
  is recorded as `com.apple.dmd`).
- `mstr resume --if-due` fired early by launchd keeps the pause and reloads its
  job through a detached helper (`__rearm`, kept alive by
  `AbandonProcessGroup`) instead of booting itself out. At the expiry it removes
  its own plist without a `bootout`.
- `i` reattaches to `/dev/tty` and falls back to `/dev/null` when none exists.
- The installer's closing report says it changes this Mac only (iCloud and other
  devices are untouched) and that the iPhone/iPad profile is for a supervised
  device.
- `patches/15-com.apple.dmd.patch` says "macOS 26 and later".
- `i` pins one release tag and checks its tarball SHA-256. It refuses a
  network download when the SHA-256 pin is empty instead of running an
  unverified tarball. The v1.10.0 pin was added in commit `6b1772c` after the
  v1.10.0 tag; v1.11.0 pins its tag now and gets its SHA-256 after the tag is
  published. Users pass the same SHA-256 to `update.sh --sha256=HEX` for an
  unsigned tag, or trust a signed tag.
- `docs/tui.svg` shows all 15 services (adds `com.apple.dmd`) and has valid
  width and height.
- README: macOS 27 wording (Apple Silicon only; no Intel Mac runs it), merged
  the duplicate Undo section, fixed the install reboot wording and the Screen
  Time passcode wording, and listed the docs files in the layout.
- `tests/run.sh` refuses to run as root, fails when a script in the syntax list
  is missing, and counts skipped checks inside the sub-sandboxes.
- `tests/pause_resume.sh` uses a fixture System library instead of this Mac's,
  and checks the launchd early-fire rearm and the expiry `bootout` rule.
- `tests/patch_sandbox.sh` stubs `csrutil`, checks the recorded label for
  `com.apple.dmd`, and checks the per-account SIP-on refusal.
- `tests/shellcheck.sh` also checks `lib/mstr-ios.sh` and
  `lib/disable-screentime-login.sh`.

## v1.10.0 — 2026-12-22

### Added

- `mstr status`: one screen with the mode, scope, patch state, reboot owed,
  active pause and any unknown Screen Time jobs.
- `install.sh --user=<uid>`: per-account mode for another real account instead
  of the one that ran the installer.
- The boot daemon logs `warning: unknown Screen Time job ...` when a macOS
  update runs a Screen Time job under a label MSTR does not know.
- `tests/setup.sh`: runs `install.sh` in a sandbox as Setup Assistant (no
  account, `_mbsetupuser` or `Setup Assistant.app`, stubbed reboot command) and
  checks that only Setup Assistant reboots. `MSTR_REBOOT` and
  `MSTR_REBOOT_DELAY` move that command and its delay for tests.
- `tests/i_flow.py`: drives `i` through a pty (unpack, `</dev/tty` reattach,
  both questions, log, temp cleanup, download and checksum errors).
- `tests/ask_mode.py --no-users`: checks that the mode question is skipped on a
  terminal when no account exists yet.
- CI: `.github/workflows/tests.yml` runs `bash -n`, ShellCheck and
  `tests/run.sh` on a macOS runner for each push and pull request.
- Tags v1.9.0 to v1.9.3 and v1.10.0, matching the versions in `install.sh`.

### Changed

- `i` downloads a release tarball, unpacks it to a temp dir, removes its temp
  dir on exit, keeps the output in `/tmp/mstr-install.log`, and accepts a local
  tarball for downloads without network (`bash i /path/to/v1.10.0.tar.gz`).

### Fixed

- `i` no longer leaves `/tmp/mstr.<pid>` behind.

## v1.9.3 — 2026-12-22

### Fixed

- `install.sh --ask-mode`: choosing "This account only" (2) now re-runs the
  "already patched system-wide" guard after the prompt. Before, the guard ran
  only with the automatic choice, so on a one-account Mac already patched
  system-wide the per-account choice skipped it.
- The one-line installer `i` prints a short error with the download URL when
  the download or unpack fails, instead of exiting silently.

## v1.9.2 — 2026-12-22

### Added

- The one-line installer `i`: `curl -L github.com/codeboy2012/MSTR/raw/main/i | bash`
  (as root in Setup Assistant) or `| sudo bash` on a Mac. It downloads the repo
  to a temp dir, runs the checks, asks system-wide or this account only (the
  automatic choice is the default; with no account yet it is system-wide and
  the question is skipped), asks the same choice 1-6 as before, applies it,
  and in Setup Assistant reboots once the new snapshot is sealed.
- `install.sh --ask-mode`: ask every account (system-wide) or this account only
  (your profile) before the checks.

### Changed

- A Setup Assistant session (no real account, `_mbsetupuser` console) reboots
  after sealing a snapshot, so the new boot snapshot starts straight away. A
  normal install still never reboots on its own.
- The repo is public, so the `curl` links work on a new Mac.

## v1.9.1 — 2026-12-22

### Added

- A new Mac guide in the README: run MSTR before signing in to an Apple Account
  that has Screen Time set by your family, so the Mac does not join the family
  with Screen Time already on. Family Screen Time is forced from iCloud, so the
  guide never signs in first. Two routes: open Terminal in Setup Assistant
  (Control + Option + Command + T) and install the system-wide patch when the
  Mac is yours only, or skip the Apple Account in Setup Assistant and use a
  local account.

### Fixed

- The per-account `install.sh --check` tests no longer read this Mac's real
  launchd jobs (or saved mode), so `bash tests/run.sh` passes on a Mac where the
  system-wide patch is already applied in the running snapshot.
- The pause/resume and dry-run checks use here-strings instead of a pipe into
  `grep -q`, which raced with `set -o pipefail` and failed at random.

## v1.9.0 — 2026-12-14

### Added

- `com.apple.dmd` joins the catalogue: 15 services, and 12 in the default
  choice. On macOS 26 the Screen Time app limit is no longer carried by the
  agents alone — `dmd` is what hands the Time Limit window its policy. With every
  agent off the limit still blocked apps, and the ignore / ask-for-more-time
  button failed, because the agent that answers it was part of the same patch.
  Switching `dmd` off as well leaves apps usable with Screen Time off.
- A patch file can name the launchd file when it does not match the label
  (`PLIST=com.apple.dmd.agent`). The catalogue, the recorded original state,
  `--status`, per-account mode, `--restore-plan` and `--audit` all follow it.

## v1.8.3 — 2026-12-08

### Fixed

- The parent-managed note said the profile loses to iCloud on a child/teen
  account. It does not: supervision and the profile hold there like anywhere
  else, and Screen Time stays off. What the family group changes is removal —
  without the profile the organizer's settings come back from iCloud within
  minutes, so only the organizer can turn Screen Time off for that member.

## v1.8.2 — 2026-12-08

### Changed

- The profile is removable by default: `PayloadRemovalDisallowed` is false, so
  Settings > General > VPN & Device Management > Remove Profile puts Screen Time
  back, on any device, supervised or not. `mstr ios --lock` writes a profile
  Settings will not remove; taking that off means Apple Configurator from the
  Mac that holds the supervision identity, or an erase plus a restore from a
  backup. `install.sh --ios` passes `--lock`/`--removable` through.
- The instructions say what success looks like — *Screen Time has been
  restricted.* in Settings, with the pane inert — instead of claiming the pane
  disappears.

### Notes

- Screen Time history does not survive being switched off, and that is Apple's
  behaviour, not the profile's: disabling it is the same path as Settings >
  Turn Off App & Website Activity, which deletes the stored record. Removing
  the profile switches Screen Time back on with an empty slate, so nothing MSTR
  writes can both turn Screen Time off and keep its history. To keep the
  history, leave Screen Time on and turn the limits off instead.

## v1.8.1 — 2026-12-08

### Fixed

- The Skip Setup instruction was backwards. Enable Supervision *and* Skip Setup
  together: supervision alone writes `CloudConfigurationDetails.plist`, iOS
  then looks for the MDM/DEP enrolment a hand-supervised device does not have,
  and setup fails with `unsupported_url` and does not get past it. Skip Setup
  writes `ManagedPreferencesDomain/mobile/com.apple.purplebuddy.plist`
  (`SetupDone`, `SetupFinishedAllSteps`), so setup is treated as finished and
  that request is never made.
- Corrected in the README section, in the text `mstr ios` prints, and in the
  v1.8.0 note below, which had said to leave Skip Setup off. The v1.8.0 commit
  and tag still carry the old wording; this release is the one to follow.

## v1.8.0 — 2026-12-08

### Added

- `mstr ios` (or `bash install.sh --ios`) writes a configuration profile for an
  iPhone or iPad that switches Screen Time off there. It holds Apple's
  Restrictions payload with `allowEnablingRestrictions = false`, which on iOS 12
  and later turns Screen Time off and greys out *Enable Screen Time*. The file
  goes to `~/Desktop/MSTR-iPhone-iPad.mobileconfig`, ready to AirDrop; `--print`
  puts it on stdout and `--out=FILE` writes it anywhere. No root, and nothing on
  this Mac changes.
- The installer puts the generator in `/Library/Scripts/mstr-ios.sh`, so
  `mstr ios` works after the clone is gone; `uninstall.sh` removes it and says
  that a profile already installed on a device has to be removed there.

### Notes

- Apple applies `allowEnablingRestrictions` only to a supervised device. On an
  unsupervised iPhone or iPad the profile installs but the restriction is not
  enforced, so Screen Time keeps running. This is stated in the command's output
  and in the README rather than hidden.
- Supervision itself is not performed by MSTR, with either method: Apple
  Configurator's Prepare erases the device, and the no-erase partial backup
  restore (Cowabunga Lite's Enable Supervision and Skip Setup) needs
  libimobiledevice's `idevicebackup2`, which a stock Mac does not have. The
  README says which tool to use for which, instead of implying a wipe is the
  only option.
- Supervision needs Skip Setup **on** as well. Enabling supervision alone
  writes `CloudConfigurationDetails.plist`, and iOS then looks for the remote
  MDM/DEP enrolment a hand-supervised device does not have: setup fails with
  `unsupported_url` and the phone does not get past it. Cowabunga's Skip Setup
  writes `com.apple.purplebuddy.plist` (`SetupDone`,
  `SetupFinishedAllSteps`), marking setup finished so that request is never
  made. The README and the `mstr ios` output say both switches go on together.
- The profile stays removable (`PayloadRemovalDisallowed` is false): putting
  Screen Time back is Settings > General > VPN & Device Management > Remove
  Profile on the device.

## v1.7.0 — 2026-12-08

### Added

- Per-account mode, chosen automatically when the Mac has two or more real local
  accounts (Guest and system accounts do not count). Only the account that ran
  the installer is affected: the 12 per-session services are disabled in that
  account's launchd override list (`gui/<uid>`), with no System-volume write, no
  snapshot and no reboot. Other accounts are untouched, and a login agent
  reapplies it for the chosen account at each login.
- `--global` and `--per-user` select the mode explicitly. `--per-user` also works
  on a single-account Mac.
- `--check`, `mstr apply/pause/resume`, the app and `uninstall.sh --dry-run`
  understand both modes; the app shows "this account only".

### Notes

- The two shared system daemons (`com.apple.familycontrols`,
  `com.apple.remotemanagementd`) live in the system domain and cannot be
  per-account, so per-account mode leaves them running. Enforcement that goes
  through them may survive for the chosen account.
- Switching from system-wide to per-account needs `uninstall.sh` first; switching
  back clears the per-account overrides so Screen Time is not left off for that
  account.

## v1.6.1 — 2026-12-08

### Fixed

- The patch could reseal another macOS install. It took the first APFS volume
  with the System role from `diskutil apfs list`; on a Mac with a second install
  or a bootable backup that can be a different volume, and blessing it changes
  which system the Mac boots. It now uses the parent of `/`'s boot snapshot,
  refuses when that cannot be established, and never guesses.
- Sealing only tried `--bootefi` and then `--setBoot`. A build that rejects both
  now falls back to a plain `--create-snapshot`, and a seal that leaves the
  snapshot count unchanged is reported instead of silently claiming success.

### Added

- `--audit`: launchd jobs that run one of the patched binaries under a label
  MSTR has no record of, so a macOS release that renames a job is visible rather
  than silently unprotected. The installer prints what it finds.
- `--print-volume`: the System volume that would be patched. Read-only.
- `tests/patch_sandbox.sh`: patch, seal, `--check` and `--enable` against a
  simulated Mac — temporary volume, stub `diskutil`/`mount`/`bless`/`id` and a
  fake launchd override store — covering one and two installs, all three seal
  forms and per-account mode. The suite runs it.

### Changed

- `MSTR_SYSTEM_LIBRARY` moves the launchd tree, so the patch library can be run
  against a simulated Mac instead of this one.

## v1.6.0 — 2026-12-07

### Fixed

- A pause could outlive its own timer: the expiry job was scheduled for the
  minute the expiry fell in, so it fired while `resume --if-due` still said "not
  yet", and a `StartCalendarInterval` job does not fire twice. It is now set for
  the first minute after the expiry; if it ever fires early it re-aims itself.
- `mstr pause` wrote the resume job without checking that it was written or
  loaded, so a failure there looked like a working pause that never ends. Both
  are checked now, and the command says the pause is on but manual when the job
  cannot be scheduled.
- A failed re-enable left the pause stamp in place, which made the boot daemon
  skip patching on every later run. A pause that never started is no longer
  recorded; the daemon patches again.
- The resume job called `/usr/local/bin/mstr` even when the pause was started
  from a clone where that file does not exist; it now calls the command that
  scheduled it.
- `mstr pause` with no duration died on an unbound `$1` instead of printing the
  usage.
- `MSTR_LAUNCHDAEMONS` moves the expiry job, so the pause path can be run
  against a temporary tree.
- `uninstall.sh` read `--enable --check` backwards, so on a Mac whose sealed
  snapshot was still patched it resealed and then said "nothing needs
  rebooting", leaving the patch active. The note and the final warning now
  follow the library's exit codes, and the reboot warning comes from the
  `pending=1` the patch writes when it seals a snapshot.

### Added

- `sudo bash uninstall.sh --dry-run`: needs no root, changes nothing, and prints
  the per-service restore decision (`keep`/`re-enable`), the files a real run
  would remove, and whether it would ask for a reboot.
- `tests/pause_resume.sh`: the pause/resume path end to end with a fake-root
  `id`, a stub patch library, a fake `launchctl`, and temporary preferences. It
  executes the expiry job's own `ProgramArguments`; the suite runs it.

## v1.5.3 — 2026-12-07

### Fixed

- The second-account notice still named the person who started the run when the
  elevation helper sets no `SUDO_USER`; it now also excludes the console owner,
  and never counts root/daemon/nobody.

### Added

- Tests: small-terminal layout (20x70), `mstr pause --dry-run`, bad-duration
  handling, and the console-owner exclusion. 43 checks.

## v1.5.2 — 2026-12-07

### Fixed

- The patch decided what to write from the **running snapshot** but sealed the
  **volume**, so after a divergence (macOS reseals on update) a new snapshot could
  be missing jobs the session already showed as off — found by reading the sealed
  snapshot after an install: `familycircled` was patched, `ScreenTimeAgent` was
  not. The seal now re-reads every job on the mounted volume and patches what the
  volume is actually missing; if the volume already matches, it says so and seals
  nothing. `--check` still reports the running snapshot, which is what a reboot
  changes.

## v1.5.1 — 2026-12-07

### Fixed

- The second-account notice counted the person who started the root run as
  "another account". It now excludes `SUDO_USER` and system accounts, and a test
  covers it (39 checks).

## v1.5.0 — 2026-12-07

### Added

- **`mstr` command** in `/usr/local/bin`, installed next to the app: open the
  terminal app, `apply`, `pause` / `resume`, `--log`, `--list-jobs`. It reads
  the installed copy under `/Library`, so deleting the clone no longer breaks it.
- **`mstr pause 2h` / `mstr resume`**: re-enable everything now, re-apply
  automatically at the expiry through a one-shot LaunchDaemon. The boot daemon
  respects the pause, so a reboot mid-pause does not cancel it. `--dry-run`
  shows the plan without changing anything.
- **`mstr --log`**: daemon log tail, last exit code, pending reboot, live pause.
  The log now rolls over to `.1` at 256 KiB instead of growing forever.
- **Reboot-pending state** (`com.disable-screentime.state`): written when a
  snapshot is sealed, cleared when the running snapshot is in the wanted state.
  `--check` prints "a sealed snapshot is waiting for a reboot", and the terminal
  app header shows **reboot pending**.
- **Original-state record** (`com.disable-screentime.orig`): `Disabled` as it was
  before the first patch, per job. Uninstall restores that, so a job that was
  already disabled for another reason is no longer switched back on. Inspect it
  with `lib/disable-screentime.sh --restore-plan` (`keep` / `enable`).
- **MDM detection**: `install.sh` and `--check` refuse on a Mac enrolled with an
  MDM server; `--allow-managed` overrides on purpose.
- **Second-account notice**: the installer names other local accounts before the
  confirmation, because the patch is system-wide.
- **`--ref=<tag>`**: pin an install to a tag; refuse when the clone is elsewhere.
- **`tests/run.sh`**: 38 headless checks — script syntax, fractional-timeout
  guard, catalogue and scope counts, `--status` shape, restore plan, MDM refusal,
  multi-user notice, and the terminal app's keys driven through a pty under
  `/bin/bash` 3.2.
- Terminal app: `/` filter by name, bundle id or scope; the apply hint uses
  `mstr` when it is installed.
- `docs/demo.cast` and `docs/tui.svg`: a real session and a rendered frame.

### Changed

- `uninstall.sh` also removes `mstr`, the installed app, the resume job and all
  state files.
- `--check` reports MDM enrolment, other accounts and a pending reboot.
- Installer version is `1.5.0`.

### Fixed

- Arrow keys quit the terminal app under `/bin/bash` 3.2: `read -t 0.05` is
  rejected ("invalid timeout specification"), so every arrow read an empty
  sequence. Whole-second timeout, CSI and SS3 arrows accepted, other sequences
  ignored instead of quitting.
- The installer no longer lists the account that started the root run as
  "another account on this Mac": it excludes SUDO_USER and system accounts.

## v1.4.0 — 2026-12-07

- One patch file per service in `patches/`; installer, uninstaller and app read
  them, so their lists cannot drift.
- Manual mode (option 6, `--manual`, `--jobs=`), saved in
  `com.disable-screentime.jobs`.
- `--list` catalogue and `--status` tab-separated state for the app.
- Terminal app replaces the earlier HTML status page.
- Option 4 refused on a parent-managed child/teen account, with the organizer
  steps instead of a failure.

## v1.3.0 and earlier

- One-command install with scope choice, acknowledgement gate, boot daemon that
  re-applies after macOS updates, `--check` readiness report, uninstaller, and
  the sealed-snapshot (`bless`) patch itself.
