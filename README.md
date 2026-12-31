 <div align="center">

# MSTR

**Screen Time management for macOS, iPhone and iPad.**

A lightweight command-line utility for macOS, with configuration profile generation for supervised iOS and iPadOS devices.

[![Latest Release](https://img.shields.io/github/v/release/codeboy2012/MSTR?display_name=tag&style=for-the-badge)](https://github.com/codeboy2012/MSTR/releases)
[![License](https://img.shields.io/github/license/codeboy2012/MSTR?style=for-the-badge)](LICENSE)
[![Tests](https://img.shields.io/github/actions/workflow/status/codeboy2012/MSTR/tests.yml?branch=main&style=for-the-badge&label=tests)](https://github.com/codeboy2012/MSTR/actions/workflows/tests.yml)
[![GitHub Stars](https://img.shields.io/github/stars/codeboy2012/MSTR?style=for-the-badge)](https://github.com/codeboy2012/MSTR/stargazers)

[**Download**](https://github.com/codeboy2012/MSTR/releases/latest) · [**Documentation**](#what-mstr-does) · [**Report a Bug**](https://github.com/codeboy2012/MSTR/issues)

</div>

---

## What MSTR does

MSTR is a command-line utility that switches off Screen Time on macOS.

It also includes an iPhone and iPad configuration profile generator for supervised devices.

The project focuses on a straightforward experience: run the installer, choose what you want to do, and let MSTR handle the required operations.

### Features

- **macOS support** — Switch off Screen Time services using system-wide or per-account mode.
- **iPhone and iPad profiles** — Generate removable or locked configuration profiles for supervised devices.
- **Interactive installer** — Choose an operation directly from your terminal.
- **System detection** — Checks prerequisites, installation state and supported configurations.
- **Dry-run support** — Preview changes before applying them.
- **Status reporting** — Inspect MSTR's installation and service state.
- **Uninstaller** — Restore the services MSTR changed and remove its installed components.
- **Verified updates** — Update using a release tag and cryptographic verification.

## Important: understand what happens

MSTR clears Screen Time settings on both platforms, locally and in iCloud:

| Operation | Local Screen Time settings | iCloud Screen Time settings |
|---|---|---|
| macOS installation | Cleared | Cleared |
| iPhone/iPad profile on a supervised device | Cleared | Cleared |

> **macOS:** Using MSTR on your Mac clears Screen Time settings locally and in iCloud, even on a family-managed account. The old Screen Time settings and history are deleted and do not come back. MSTR does not patch other Macs or devices, but the Screen Time settings stored in iCloud are cleared for the signed-in Apple Account.

> **iPhone and iPad:** Applying MSTR's profile to a supervised device clears Screen Time settings and history locally and in iCloud, even on a family-managed account. Removing the profile later does not restore the deleted information.

### iPhone and iPad profile limitations

The profile switches Screen Time off. It cannot remove or bypass a Screen Time passcode.
Blocking Screen Time on an iPhone or iPad does not stop the device from being erased,
and does not stop any other action that asks for the Screen Time passcode: those come
from iCloud, and MSTR cannot stop them. It does not modify Apple's online services.

The profile requires a supervised device. On an unsupervised device, it can install but does not take effect.

---

## Quick start

### Install using one command

Open Terminal on your Mac and run:

```bash
curl -fsSL https://github.com/codeboy2012/MSTR/raw/main/install.sh | sudo bash
```

`install.sh` clones the repo to a temp dir, runs itself from that clone, performs prerequisite checks, applies the patch and removes the temp dir. When there is no terminal, the questions are skipped and the defaults are used.

Installer output is saved to:

```text
/tmp/mstr-install.log
```

**Prefer to inspect the installer first?** Clone the repository instead:

```bash
git clone https://github.com/codeboy2012/MSTR.git
cd MSTR
sudo bash install.sh
```

The interactive installer guides you through the available operations.

---

## macOS

### How it works

MSTR disables the relevant Screen Time services on your Mac.

It supports two installation modes:

| Mode | Behaviour | Reboot |
|---|---|---|
| System-wide | Applies the patch across local accounts | Required |
| Per-account | Applies the patch to the selected account | Not required |

By default, MSTR selects a mode based on the number of local accounts:

- One local account: system-wide mode.
- Two or more local accounts: per-account mode.

You can override the automatic selection with `--global` or `--per-user`.

**Per-account limitation:** Two shared system daemons remain enabled. Legacy Family Controls restrictions may therefore continue to apply. Run `--check` for details.

### Requirements

- macOS 11 or later.
- Main targets: macOS 15 Sequoia, macOS 26 Tahoe and macOS 27 Golden Gate.
- SIP filesystem protections disabled.
- System-wide mode additionally requires Authenticated Root and FileVault to be disabled.
- Git, for the one-line install and a manual clone. On a new Mac, run `xcode-select --install` first to install the Command Line Tools.
- MDM-enrolled Macs require the explicit `--allow-managed` option.

### Tested configurations

| macOS | Hardware | Status |
|---|---|---|
| macOS 26 | Intel Mac | Tested |
| macOS 27 | Apple Silicon M5 | Tested |
| macOS 27 | Other Apple Silicon | Untested |

> **macOS 27:** Testing has been limited to an Apple Silicon M5 MacBook. Other Apple Silicon models have not been verified.

### Installer commands

| Command | Description |
|---|---|
| `bash install.sh --check` | Read-only prerequisite and status report |
| `bash install.sh --dry-run` | Preview the proposed changes |
| `sudo bash install.sh --global` | Force system-wide mode |
| `sudo bash install.sh --per-user` | Force per-account mode |
| `sudo bash install.sh --user=502` | Target a specific user ID |
| `sudo bash install.sh --ask-mode` | Choose the installation mode interactively |
| `sudo bash install.sh --allow-managed` | Allow installation on an MDM-enrolled Mac |
| `bash install.sh --list` | List the 12 managed services |
| `bash install.sh --version` | Display the installer version |

Additional compatibility options:

- `--no-pull` is accepted for older scripts. The installer does not update itself.
- `--ref=<tag>` requires the repository to be checked out at the specified tag.

### macOS security requirements

MSTR changes macOS service configuration and, in system-wide mode, modifies the sealed System volume.

The installation requires reduced macOS security protections:

- SIP must be disabled.
- Authenticated Root must also be disabled for system-wide mode.
- FileVault must be off for system-wide mode.
- Apple Silicon requires Permissive Security for the applicable configuration.

These changes reduce system security while MSTR is installed. Understand the implications before proceeding. Restore the appropriate protections after uninstalling.

---

## iPhone and iPad

MSTR can generate an Apple configuration profile that switches Screen Time off on a supervised iPhone or iPad.

### Generate a profile

From an existing MSTR installation:

```bash
mstr ios
```

Or from the repository:

```bash
bash install.sh --ios
```

The default output location is:

```text
~/Desktop/MSTR-iPhone-iPad.mobileconfig
```

### Available options

| Command | Description |
|---|---|
| `bash install.sh --ios` | Generate a profile |
| `bash install.sh --ios --removable` | Generate a removable profile |
| `bash install.sh --ios --lock` | Generate a profile that cannot be removed directly in Settings |
| `bash install.sh --ios --out=FILE` | Choose an output location |
| `bash install.sh --ios --print` | Print the profile to standard output |

### What the profile changes

The profile contains Apple's Restrictions payload with:

```text
allowEnablingRestrictions = false
```

On iOS 12 and later, this disables Screen Time and greys out **Enable Screen Time** in Settings.

The Screen Time pane remains visible and displays:

*Screen Time has been restricted.*

That message indicates that the profile has taken effect.

### Important profile behaviour

- Supervision is required.
- An unsupervised device may accept the profile without applying its restrictions.
- The profile clears Screen Time settings locally and in iCloud, even on a family-managed account.
- Removing a removable profile switches Screen Time back on.
- Removing the profile does not restore previously deleted settings or history.
- A locked profile cannot be removed directly through the device's Settings interface.

**Choose the profile type carefully.** Locked profiles have additional recovery requirements. Consult the device-management documentation before using one.

---

## Updating MSTR

MSTR includes a verified updater.

To update to a specific release:

```bash
bash update.sh --tag=vX.Y.Z --sha256=<release-sha256>
```

The updater:

1. Retrieves the release information.
2. Verifies a signed tag against a trusted key, or checks the supplied tarball SHA-256.
3. Fast-forwards the local repository.
4. Runs the installer using `--no-pull`.

### Updater options

```bash
bash update.sh --check
bash update.sh --no-run
```

| Option | Description |
|---|---|
| `--check` | Verify the update without installing it |
| `--no-run` | Update the repository without running the installer |
| `--tag` | Select the release tag |
| `--sha256` | Supply the expected release tarball checksum |

The updater refuses to proceed when the local repository is ahead of the release or contains modified or untracked files.

---

## Uninstalling

To remove MSTR from your Mac:

```bash
sudo bash uninstall.sh
```

To preview the removal:

```bash
sudo bash uninstall.sh --dry-run
```

The uninstaller:

- Re-enables the Screen Time services changed by MSTR.
- Restores the previous service-disabled states recorded during installation.
- Removes the system daemon or per-account login agent.
- Removes installed scripts, records and the `mstr` command.
- Reports whether a reboot is required.

**Important:** Uninstalling MSTR does not restore Screen Time settings or history cleared by MSTR, locally or in iCloud.

After uninstalling, restore the macOS security protections that were disabled for installation.

---

## The 12 services

MSTR uses individual patch files stored in [`patches/`](patches/).

| # | Service | Purpose |
|---|---|---|
| 01 | `com.apple.ScreenTimeAgent` | Screen Time dashboard and usage totals |
| 02 | `com.apple.ScreenTimeSettingsAgent` | Screen Time settings |
| 03 | `com.apple.UsageTrackingAgent` | App and website usage tracking |
| 04 | `com.apple.FamilyControlsAgent` | Family Controls enforcement |
| 05 | `com.apple.familycontrols.useragent` | Parental-control prompts and interface |
| 06 | `com.apple.familynotificationd` | Time-limit and downtime notifications |
| 07 | `com.apple.ManagedSettingsAgent` | Managed restrictions |
| 08 | `com.apple.familycircled` | Family membership services |
| 09 | `com.apple.familycontrols` | Parental Controls daemon |
| 10 | `com.apple.RemoteManagementAgent` | Per-user management declarations |
| 11 | `com.apple.remotemanagementd` | System-wide management declarations |
| 12 | `com.apple.dmd` | Screen Time restrictions delivered to apps |

Each service has its own patch file. The installer, uninstaller and installed `mstr` command use the same service catalogue.

---

## Can MSTR hide only some apps from Screen Time?

No, not on a stock iPhone or iPad. Screen Time records every app that runs.
Hiding an app icon, renaming it or changing its icon does not hide it from
Screen Time: the app is still listed under Apps & Websites and in the usage
totals. A configuration profile can block an app from launching, but it cannot
keep the app out of Screen Time. On a Mac, MSTR either switches all of Screen
Time off or leaves it on. There is no option to hide or spoof one app.

---

## Testing

Run the complete automated test suite:

```bash
bash tests/run.sh
```

The test suite does not require root privileges, a reboot or network access.

It checks:

- Shell syntax.
- Service catalogue consistency.
- Installer prerequisite checks.
- Dry-run behaviour.
- iPhone/iPad profile generation.
- Setup Assistant handling.
- The patch engine in a simulated environment.
- Interactive installer flows.
- Update verification.
- Release consistency.
- ShellCheck, when installed.

### Real-device testing

Automated tests use simulated environments and cannot prove that a patch works on physical hardware.

They do not install profiles on real devices or modify a real macOS System volume.

See [`tests/REAL_DEVICES.md`](tests/REAL_DEVICES.md) for the manual testing checklist and recorded results.

The v2.0.0 and v2.1.0 real-device checklist entries have not been completed.

---

## Troubleshooting

### The installer says a prerequisite is missing

Run:

```bash
bash install.sh --check
```

Review the report before attempting installation again.

### Screen Time services are still active

Check the installation status:

```bash
mstr status
```

Per-account mode leaves two shared system daemons enabled, so some legacy Family Controls restrictions may remain.

### macOS updates changed the System volume

macOS updates can replace the System volume. MSTR's boot daemon or login agent reapplies the relevant patch.

If a service has been renamed by macOS, MSTR skips it and reports the issue through:

```bash
mstr status
```

### The iPhone/iPad profile installed but did not work

Confirm that the device is supervised. An unsupervised device can install the profile without applying its restrictions.

---

## Repository structure

The shared state and install paths are defined in `lib/mstr-paths.sh`.

```text
MSTR/
├── install.sh
├── update.sh
├── uninstall.sh
│
├── bin/
│   └── mstr
│
├── lib/
│   ├── mstr-paths.sh
│   ├── disable-screentime.sh
│   ├── disable-screentime-login.sh
│   ├── mstr-ios.sh
│   ├── com.disable-screentime.plist
│   └── com.disable-screentime.user.plist
│
├── patches/
│   └── 01–12 service patch files
│
├── tests/
│   ├── run.sh
│   ├── setup.sh
│   ├── patch_sandbox.sh
│   ├── dry_run.sh
│   ├── ask_mode.py
│   ├── one_line.py
│   ├── menu_ios.py
│   ├── update_sandbox.sh
│   ├── release_check.sh
│   ├── release_sandbox.sh
│   ├── shellcheck.sh
│   └── REAL_DEVICES.md
│
├── .github/
│   └── workflows/
│       ├── tests.yml
│       └── release-check.yml
│
├── CHANGELOG.md
├── LICENSE
└── README.md
```

---

## Release verification

MSTR includes a release consistency check:

```bash
bash tests/release_check.sh
```

The check verifies consistency between:

- The installer version.
- The top `CHANGELOG.md` heading.
- The Git tag.
- The tarball SHA-256 pinned in the top `CHANGELOG.md` section.
- The release tarball.

A release should not be published unless all required values agree and the check succeeds.

The manual `release-check` GitHub workflow runs this validation.

If a release tag is moved, a clone that already fetched the old tag must run `git fetch --tags --force` before the release check can see the new tag.

---

## Credits

MSTR is based on [Screentime-Remover](https://github.com/jasonzli-DEV/Screentime-Remover), created by [jasonzli-DEV](https://github.com/jasonzli-DEV).

Thank you to the original project for providing the foundation for MSTR.

---

<div align="center">

**MSTR**

*Simple commands. Clear behaviour. Transparent limitations.*

[GitHub Repository](https://github.com/codeboy2012/MSTR) · [Releases](https://github.com/codeboy2012/MSTR/releases) · [Issues](https://github.com/codeboy2012/MSTR/issues)

</div>
