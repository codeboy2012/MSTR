# Real-device checks

`tests/run.sh` uses sandboxes and fakes, not the System volume and not an
iPhone or iPad. Run this list by hand on real hardware before publishing a
release, then add a row to the results table.

## Mac

- [ ] `bash install.sh --check` on a fresh Mac reports the expected mode and
      prerequisites.
- [ ] System-wide install on a one-account Mac applies, reboots once, and
      Screen Time stays off after the reboot (`mstr status`).
- [ ] Per-account install on a two-account Mac leaves the other account's
      Screen Time alone.
- [ ] `mstr apply` after a macOS update re-applies the patch.
- [ ] `uninstall.sh` restores the 12 services, removes the files and needs
      no second reboot beyond the one it reports.
- [ ] The old-version cleanup removes `mstr-tui.sh`, the resume plist, scope,
      jobs and pause files on an upgraded install.
- [ ] Using MSTR clears Screen Time settings locally and in iCloud, even on a
      family-managed account; old settings and history do not come back.

## iPhone / iPad (supervised)

- [ ] The removable profile installs through Settings and shows *Screen Time
      has been restricted.*; Remove Profile turns Screen Time back on.
- [ ] `--lock` writes a profile with no Remove Profile button; Apple
      Configurator from the supervising Mac removes it.
- [ ] On an unsupervised device the profile installs, Screen Time stays on,
      and the caveat text matches what the device shows.
- [ ] On a child/teen account in a Family group Screen Time stays restricted
      while Screen Time Sharing is on or off.
- [ ] Erase All Content and Settings and other actions that ask for the
      Screen Time passcode are not blocked by the profile (known limit).

## Results

| Date | Device and OS | Check | Result |
|---|---|---|---|
| 2026-12-29 | — | all checks above | Not run: no physical test device was available for v2.0.0 |
| 2026-12-29 | — | all checks above | Not run: no physical test device was available for v2.1.0 |
