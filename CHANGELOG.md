# Changelog

Tags match `install.sh --version` (installer version and commit). `install.sh --ref=vX.Y.Z`
refuses to run unless the clone is already checked out at that tag, so a
known-good release stays reproducible.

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
