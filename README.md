# MSTR

Permanently remove Screen Time from macOS 15 (Sequoia), 26 (Tahoe) and 27 (Golden Gate).

Screen Time is not one setting — it is a set of background agents, and the same
machinery drives Family Controls. Turning Screen Time off in Settings (on
releases that still have the toggle) only hides the dashboard: the agents keep
launching, keep writing usage to `knowledgeC.db` and the `RMAdminStore`
databases, and keep syncing to iCloud. MSTR stops them from ever launching, so
nothing is collected and nothing is enforced.

The idea and the mechanism come from
**[jasonzli-DEV/Screentime-Remover](https://github.com/jasonzli-DEV/Screentime-Remover)**.
This is a private copy of that project with local changes — see
[Credit and license](#credit-and-license).

> **⚠️ This requires System Integrity Protection and Authenticated Root to be
> off.** Those are real security protections. Read [Risks](#risks) before running
> anything. This is for people who understand and accept that trade-off on their
> own machine.

---

## Quick start

```bash
git clone https://github.com/codeboy2012/MSTR /tmp/mstr && sudo bash /tmp/mstr/install.sh
```

The repository is **private**, so the clone needs credentials for an account with
access (on the Mac this was pushed from, the keychain already has them).

`install.sh` is the only command you run. One pass:

1. Checks the two prerequisites — SIP filesystem protections off, Authenticated
   Root off — and stops with exact Recovery instructions if either is back on.
2. Installs `lib/disable-screentime.sh` to `/Library/Scripts/` and
   `lib/com.disable-screentime.plist` to `/Library/LaunchDaemons/` (skipping any
   file that is already identical).
3. Applies the patch **only if the running snapshot doesn't already have it**.
4. Loads the boot daemon and confirms it registered.
5. Tells you whether a reboot is needed. It never reboots for you.

Re-running it is always safe: on a patched machine it changes nothing and says
so.

### Staying up to date

`install.sh` and `uninstall.sh` both pull the newest commit before they do
anything and restart themselves on that code, so a clone that is behind never
installs — or uninstalls — with an older job list than the one on GitHub. The
pull is best effort and never blocks either script: offline, a dirty tree, a
detached HEAD or no git credentials for this private repo all print
`update check failed` and carry on with the commit you have.

`--no-pull` skips the check in either script; `--check` and `--version` never
touch the network.

### Choosing what to disable

Every interactive run asks before touching anything, with your current choice
preselected so Enter changes nothing:

```
What should MSTR disable?
  1) Screen Time + Family Controls   (current)
  2) Family Controls only
  3) Screen Time only
Choose 1-3 [1]:
```

The answer is saved to `/Library/Preferences/com.disable-screentime.scope`, so
the boot daemon re-applies that same choice after macOS updates. Non-interactive
runs (`</dev/null`, CI) reuse the saved choice, or everything on a first run.
`--scope=all|screentime|family` answers the question on the command line, or
changes the choice later:

```bash
sudo bash install.sh --scope=family
```

One thing to be clear about: narrowing the scope later does **not** re-enable
what was already disabled. The patch only ever sets `Disabled=true`; turning a
job back on means reinstalling macOS (a fresh sealed System volume).

---

## Requirements

Modern Macs boot from a cryptographically **sealed, read-only system snapshot**
(the Signed System Volume). Editing a system file and having it survive boot
means turning off two protections first. Do this once:

1. **FileVault off** — `System Settings → Privacy & Security → FileVault → Turn
   Off`. Authenticated Root cannot be disabled while FileVault is on.
2. **Recovery** — shut down, hold the power button until *"Loading startup
   options"*, choose **Options → Continue → Utilities → Terminal**, then:

   ```bash
   csrutil disable
   csrutil authenticated-root disable
   ```

   On Apple Silicon, open **Utilities → Startup Security Utility** and set
   **Reduced Security** first: `csrutil` refuses to disable SIP otherwise,
   because turning SIP off puts an Apple Silicon Mac into Permissive Security and
   that downgrade has to be acknowledged from Recovery.

3. **Reboot** back into macOS and run the installer.

The installer cannot do steps 1–2 itself: `csrutil` only accepts those commands
from Recovery OS (`"Disable the protection on the machine. Only available in
Recovery OS."`). It detects what is still on, names the missing step (including
FileVault), prints the commands, and exits without touching anything.

Keep both protections off. The daemon needs them to re-apply the patch after
macOS updates.

---

## Reboots

`bless --create-snapshot` builds the new sealed snapshot, but macOS only switches
to it on the next boot, so **one reboot** completes the install. If the installer
prints `REBOOT REQUIRED`, that reboot is the last step — it says so rather than
restarting your Mac.

While you are still in the pre-patch session, agents that already launched keep
running until you reboot; sealing changes what boots next, it cannot kill a
running process.

**After a macOS update** the machine boots a fresh, unpatched System volume, so
Screen Time runs during that one boot. The daemon re-patches and re-seals; the
next reboot is clean again.

---

## Verify

```bash
# 1. Ask the patched system directly
for p in com.apple.ScreenTimeAgent com.apple.ScreenTimeSettingsAgent com.apple.UsageTrackingAgent; do
  printf '%s: ' "$p"
  /usr/libexec/PlistBuddy -c 'Print :Disabled' "/System/Library/LaunchAgents/$p.plist"
done

# 2. Nothing should be running
pgrep -fl 'ScreenTimeAgent|UsageTrackingAgent' || echo "no Screen Time agents running"

# 3. The daemon's own log (empty is normal: it skips when already patched)
tail -5 /var/log/disable-screentime.log
launchctl print system/com.disable-screentime | grep -E 'state|last exit'
```

The patch script also answers on its own: `bash /Library/Scripts/disable-screentime.sh --check`
exits `0` when the patch is in place, `1` when it is not.

Or ask the installer for a full readiness report — read-only, no root, changes
nothing:

```bash
bash install.sh --check      # 0 = already applied, 1 = can be applied, 2 = blocked
bash install.sh --version    # version and git commit of this clone
```

Every run also prints its version and commit, so a stale clone is visible
instead of silently behaving like an older version.

---

## Debugging

```bash
sudo bash install.sh --debug                               # installer, forwards to the patch
sudo bash /Library/Scripts/disable-screentime.sh --debug   # just the patch script
```

`--debug` prints everything that decides each step, to stderr, with a `[debug]`
prefix, on top of a `set -x` trace of the script itself:

- macOS build, architecture, uid and shell version;
- raw `csrutil status`, `csrutil authenticated-root status`, `fdesetup status`
  and the boot mount line;
- which agents were found, and each one's `Disabled` and `Label` values;
- the resolved System volume, the mount line, every plist write with its
  read-back value, and the snapshot list after `bless`;
- hashes of the installed files before/after, launchd state, and the tail of the
  daemon log.

Behaviour is unchanged: `--check` still exits `0` when patched and `1` when not,
and unknown options are rejected (`usage: sudo bash install.sh [--debug]
[--check] [--version] [--scope=all|screentime|family]`) rather than silently
ignored.

The daemon runs without `--debug`, because a trace every boot would bury the
log. To debug the boot path, add the flag to its arguments temporarily:

```bash
sudo /usr/libexec/PlistBuddy -c 'Add :ProgramArguments:2 string --debug' \
  /Library/LaunchDaemons/com.disable-screentime.plist
# undo with:
sudo /usr/libexec/PlistBuddy -c 'Delete :ProgramArguments:2' \
  /Library/LaunchDaemons/com.disable-screentime.plist
```

Its output lands in `/var/log/disable-screentime.log`, which the plist points
both stdout and stderr at.

---

## How it works

Eight launchd jobs drive Screen Time and Family Controls. All live on the
System volume:

| Job | Directory | What disabling it stops | In scope |
|-----|-----------|-------------------------|----------|
| `com.apple.ScreenTimeAgent` | LaunchAgents | Screen Time itself: the dashboard, activity collection, iCloud sync | Screen Time |
| `com.apple.ScreenTimeSettingsAgent` | LaunchAgents | Screen Time settings and enforcement | Screen Time |
| `com.apple.UsageTrackingAgent` | LaunchAgents | Writing app/web usage into `knowledgeC.db` and the `RMAdminStore` databases | Screen Time |
| `com.apple.familycontrols` | LaunchDaemons | `parentalcontrolsd`, the Family Controls daemon behind child accounts | Family Controls |
| `com.apple.FamilyControlsAgent` | LaunchAgents | The Family Controls agent: parental restrictions, approvals, request handling | Family Controls |
| `com.apple.familycontrols.useragent` | LaunchAgents | The per-user family agent, i.e. family Screen Time features in your session | Family Controls |
| `com.apple.familynotificationd` | LaunchAgents | "Ask for more time" / approval notifications | Family Controls |
| `com.apple.ManagedSettingsAgent` | LaunchAgents | Enforcement of managed settings: Screen Time limits and MDM restrictions | Family Controls |
| `com.apple.familycircled` | LaunchAgents | Family Circle: the Mac knowing it is in a family, which is what gates the Apple Account **Sign Out** button | Family Controls |
| `com.apple.remotemanagementd` | LaunchDaemons | Serves the declaration store that carries Screen Time and family restrictions on macOS 15+ | Both |
| `com.apple.RemoteManagementAgent` | LaunchAgents | Per-user side of that store; feeds `ManagedSettingsSubscriber`, which enforces it | Both |

On macOS 15 and later, restrictions are delivered as declarations through
`RemoteManagement`, not only through the legacy Screen Time and family agents,
so the patch disables that pair as well — that is what actually stops limits and
the sign-out block still being enforced after the old agents are gone.

`familycircled` also carries iCloud Family Sharing data (shared purchases,
shared subscriptions, the Family pane), so with Family Controls in scope those
stop working too — the account stays in the family, this Mac just stops
treating itself as a family device. Disabling `ManagedSettingsAgent` and the
RemoteManagement pair also stops managed-settings restrictions being enforced;
there are none here (no MDM, no configuration profiles).

macOS reads each plist at boot; `Disabled=true` means the agent never starts. But
those plists sit inside the sealed snapshot, so the patch script:

1. Finds the System APFS volume **by role** (`diskutil apfs list` → `(System)`);
   `diskNsM` numbers shift between boots, so they are never hardcoded.
2. Mounts it read-write at a temp mountpoint (the booted `/` is the snapshot and
   cannot be written).
3. Writes `Disabled=true` into each job plist that is present, in
   `/System/Library/LaunchAgents` and `/System/Library/LaunchDaemons`, and reads
   it back to confirm. With `--enable` it deletes that key instead, returning
   each plist to what macOS shipped.
4. Runs `bless --mount … --bootefi --create-snapshot` to seal a new boot snapshot
   and make it the one to boot.

The daemon (`com.disable-screentime`) runs the same script at every boot. It
checks first and does nothing when the patch is already in place, so it costs
nothing on a normal start and repairs the patch after an update.

### What does not work

- `launchctl disable` — ignored for these protected services.
- `launchctl bootout` / `kill -9` — kernel-protected; even root gets
  `Operation not permitted`.
- Editing `disabled.501.plist` — ignored while SIP is on.
- Deleting the databases — sandbox-protected and recreated.

---

## Repository layout

| Path | Installed to | Purpose |
|------|--------------|---------|
| `install.sh` | — | Entry point: preflight, install, patch if needed, load daemon |
| `uninstall.sh` | — | Reverse: re-enables the jobs you pick, then removes the daemon and files |
| `lib/disable-screentime.sh` | `/Library/Scripts/` | The patch itself (also supports `--check` and `--enable`) |
| `lib/com.disable-screentime.plist` | `/Library/LaunchDaemons/` | Runs the patch at every boot |
| `README.md` | — | This file |

---

## Uninstall

Run it from a clone of the repo — the reverse patch lives in `lib/`:

```bash
sudo bash /tmp/mstr/uninstall.sh
```

Like the installer, it pulls the newest commit first and restarts on it, so it
never runs a stale job list (best effort — see
[Staying up to date](#staying-up-to-date)). Then it asks what to bring back, the
same three choices in reverse, with your installed choice preselected:

```
What should MSTR re-enable?
  1) Screen Time + Family Controls   (current)
  2) Family Controls only
  3) Screen Time only
Choose 1-3 [1]:
```

Then, in one pass:

1. Deletes the `Disabled` key the installer added to the jobs in that scope, on
   the sealed System volume, and reseals a new boot snapshot.
2. Unloads `com.disable-screentime` and removes the daemon plist, the installed
   patch script and the saved scope.
3. Tells you to reboot — the jobs start again on the next boot.

The default is the scope you installed with, read from the saved scope file, so
a plain `uninstall.sh` reverses your install. `--scope=all|screentime|family`
answers on the command line; non-interactive runs default to everything.

Jobs outside the scope you pick stay disabled — run it again with a wider
`--scope` to bring back the rest. If nothing in scope was disabled, it skips the
reseal and says no reboot is needed.

The patch is no longer re-applied after macOS updates once this has run, and the
boot daemon is gone.

To get your security posture back afterwards, in Recovery:

```bash
csrutil enable
csrutil authenticated-root enable
```

and re-enable FileVault.

---

## Risks

- **SIP disabled** — system files and protected processes can be modified by any
  root process, including malware. SIP is a major macOS defense; off, you lose it.
- **Authenticated Root disabled** — the system volume is no longer
  cryptographically verified at boot, so tampering is not detected.
- **FileVault disabled** — the disk is not encrypted at rest. Anyone with
  physical access can read its contents.

For a machine that never leaves home, many people accept this. For a laptop that
holds sensitive data, think carefully. **You're trading platform security for
control over telemetry. Make that trade deliberately.**

---

## Compatibility

| macOS | Status |
|-------|--------|
| 26 (Tahoe) | Tested on Intel: macOS 26.7.3 (build 25G342). The Apple Silicon path is documented below; this repo hasn't been run on an M-series Mac. |
| 15 (Sequoia) | Supported by design: same sealed System volume, same three agent names. The old Screen Time toggle still exists on 15, so this is optional there. |
| 27 (Golden Gate) | Expected to work: nothing is keyed to a build number. Not tested — there is no release to test on. |
| 11–14 | Same mechanism, untested here. |
| 10.x and older | Not supported: no sealed System volume to reseal. The installer refuses up front. |

What makes that portable rather than a guess:

- **Agents are discovered at run time.** The three known names are used only if
  that macOS actually ships them, so a release that drops or adds one still works
  instead of failing on a hardcoded filename. If they were ever *renamed*, the
  script fails loudly ("no Screen Time agents found") rather than disabling a
  look-alike plist Apple didn't intend.
- **The System volume is found by APFS role**, never by a fixed `diskNsM`.
- **`bless --mount … --create-snapshot` is the cross-architecture form.**
  `--folder` only works for external disks on Apple Silicon, so it is never used;
  `--setBoot --create-snapshot` is the documented Apple Silicon variant and is
  retried automatically if `--bootefi` is rejected.
- **No architecture-specific code.** Same volume lookup, same mount, same mount
  options, same paths on Intel and Apple Silicon; the scripts never branch on
  `uname -m`. They are also plain `/bin/bash` 3.2 and BSD `awk`, which is what
  both architectures ship.
- **The installer holds no copy of the agent list** — it asks the patch script
  (`--check`), so the two files cannot drift apart on what "patched" means.

Point releases have changed sealing behaviour before, and Apple can do it again.
None of this is supported by Apple.

---

## Troubleshooting

| Symptom | Cause / fix |
|---------|-------------|
| `could not mount … read-write` | SIP filesystem protections or Authenticated Root are back on. `csrutil status`, then redo the Recovery steps. |
| `'bless --create-snapshot' failed` | Authenticated Root is enabled. Disable it in Recovery. |
| `no Screen Time agents found` | A macOS release renamed or moved the agents. Nothing is touched — open an issue. |
| `[fail] SIP is still protecting the System volume` | Prerequisites not met; the installer prints the exact Recovery commands. |
| Screen Time alive for one boot after an update | Expected. The daemon re-sealed during that boot; reboot once more. |
| Daemon appears to do nothing | Normal on a patched machine: it exits without remounting. `last exit code = 0` in `launchctl print`. |

Logs: `/var/log/disable-screentime.log` (both stdout and stderr of the daemon).

---

## Credit and license

The idea, the mechanism (edit the Screen Time LaunchAgents on the sealed System
volume, reseal a snapshot, re-apply from a LaunchDaemon) and the original
scripts come from
**[jasonzli-DEV/Screentime-Remover](https://github.com/jasonzli-DEV/Screentime-Remover)**.
This repository is a private copy of that project with local changes: the
one-command installer, version-portable agent discovery, the `--check` mode, the
new layout and these docs.

**License: none.** The upstream project ships no `LICENSE` file, and GitHub
reports no license for it, so the default applies — the original author keeps
all rights, and no permission is granted to copy, modify or redistribute the
code. Nothing here is MIT, GPL or public domain, and this repository does not add
a license of its own.

So treat it as what it is: a private working copy for my own machine, not a
release.

- It is private for that reason, not just for tidiness.
- It grants you no rights the original author didn't grant.
- If you want to use, fork or share this, go to the original project and ask its
author for terms first.

If upstream adds a license later, this copy should follow it, and this section
should be replaced with that license plus a matching `LICENSE` file.
