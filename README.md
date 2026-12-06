# Screentime-Remover

Permanently disable Screen Time on macOS 15 (Sequoia), 26 (Tahoe) and 27. On 26
and 27 Apple removed the UI toggle that used to turn it off; on 15 the toggle is
still there, but it **only hides the numbers**. See
[Compatibility](#compatibility).

On every supported release the agents keep running, keep writing usage to local
databases, and keep syncing to iCloud even when the dashboard says Screen Time
is off. This tool stops the agents from ever launching, so nothing is collected
in the first place.

> ⚠️ **This disables System Integrity Protection and Authenticated Root.** Those
> are real security protections. Read the [Risks](#risks) section before running
> anything. This is for people who understand and accept that trade-off on their
> own machine.

---

## Quick start (one-liner)

This clones the repo and runs the installer. The installer **refuses to do
anything** unless it's running as root with SIP and Authenticated Root already
disabled — it checks all three before touching your system.

```bash
git clone https://github.com/jasonzli-DEV/Screentime-Remover /tmp/screentime-remover && sudo bash /tmp/screentime-remover/install.sh
```

One command does every step: it checks the prerequisites, installs the patch
script and the boot daemon, applies the patch **only if the running snapshot
doesn't already have it**, then loads the daemon. Re-running it is safe -- on an
already-patched machine it just re-syncs the installed files and reports that
nothing changed.

If the installer stops and tells you SIP or Authenticated Root is still on,
follow [Prerequisites](#prerequisites) first, then run it again.

---

## Prerequisites

Modern Macs boot from a cryptographically **sealed, read-only system snapshot**
(the Signed System Volume). To edit any system file and have the change survive
boot, you must:

1. **Disable FileVault** (Authenticated Root can't be turned off while FileVault
   is on).
   `System Settings → Privacy & Security → FileVault → Turn Off`

2. **Boot into Recovery** — shut down, then hold the power button until you see
   *"Loading startup options"* → **Options** → **Continue** → **Utilities →
   Terminal**, and run:

   ```bash
   csrutil disable
   csrutil authenticated-root disable
   ```

3. **Reboot** back into macOS normally.

> The installer cannot do steps 1–2 for you: `csrutil` only accepts `disable`
> and `authenticated-root disable` from Recovery OS. It will not reboot your
> Mac either — when it can't finish, it names the missing step, prints the
> Recovery commands, and exits. When the patch is applied but only a restart is
> left, it says REBOOT REQUIRED in the output rather than restarting.

Now run the [one-liner](#quick-start-one-liner). After it finishes, **reboot
once** (see [Why a reboot](#why-a-reboot)).

You can leave SIP and Authenticated Root disabled (required, because the daemon
needs them to re-apply after updates), or accept that updates will re-enable
Screen Time if you turn them back on.

---

## How it works

Three pieces of macOS drive Screen Time. All three are LaunchAgents on the
system volume:

| Agent | Job |
|-------|-----|
| `com.apple.ScreenTimeAgent` | Core Screen Time engine + iCloud sync |
| `com.apple.ScreenTimeSettingsAgent` | Settings / enforcement |
| `com.apple.UsageTrackingAgent` | Writes app & web usage to local DBs |

### What *doesn't* work on macOS 27

A lot of the "obvious" approaches are dead ends on current macOS:

- **`launchctl disable`** — silently ignored for these protected services.
- **`launchctl bootout` / `kill -9`** — the agents are kernel-protected; even
  root gets `Operation not permitted`.
- **Editing `disabled.501.plist`** — ignored for protected services while SIP is
  on, and locking it with `schg` has no effect.
- **Deleting the local databases** — they live in app-sandboxed containers under
  `~/Library/Containers`, protected from root, and are simply recreated.
- **The old Settings toggle** — removed entirely in the Tahoe beta.

The data also keeps flowing even when the dashboard says it's off: usage is
written to `knowledgeC.db` and `RMAdminStore-*.sqlite`, and synced to Apple via
the Alloy/IDS framework through `imagent`. Hiding the UI doesn't stop any of it.

### What actually works

The only reliable lever is to stop the agents from **launching at all**. macOS
reads each agent's plist on boot; if the plist has `Disabled=true`, the agent
never starts.

But those plists live in `/System/Library/LaunchAgents`, on the **sealed,
read-only system snapshot**. You can't just edit them. So the script:

1. Resolves the **System APFS volume by role** (`diskutil apfs list` →
   `(System)`). Disk numbers like `disk3s1` shift between boots, so resolving by
   role is what makes this survive reboots.
2. Mounts that underlying volume read-write at a temp mountpoint (the booted
   `/` is the snapshot and can't be written).
3. Adds `Disabled=true` to all three plists with `PlistBuddy`.
4. Runs `bless --mount … --bootefi --create-snapshot` to **seal a brand-new boot
   snapshot** from the edited volume and mark it as the one to boot from.

On the next boot, macOS boots that new snapshot, sees `Disabled=true`, and never
launches the Screen Time agents. Nothing tracks, nothing stores, nothing syncs.

### Surviving macOS updates

Every macOS update ships a **fresh, unpatched System volume** — so an update
would bring Screen Time back. To handle that, the installer also drops a
**LaunchDaemon** (`com.disable-screentime`) that runs the patch script on every
boot. It cheaply checks whether the live plists already say `Disabled=true`; if
they do, it does nothing, and if an update reverted them, it re-patches and
re-seals automatically.

### Why a reboot

`bless --create-snapshot` builds the new sealed snapshot, but macOS only switches
to it on the next boot — you keep running the *old* snapshot until then. So the
patch is one reboot away, and **one reboot is enough in both cases**:

- **Installing:** the installer patches the volume and seals the snapshot in the
  same run, so the very next boot is already the patched one. Screen Time agents
  never launch in it.
- **After a macOS update:** the update boots a fresh, unpatched System volume, so
  that one boot is the exception where Screen Time runs. The daemon patches and
  re-seals during that boot; the next reboot boots the patched snapshot.

There is no second reboot to do. On a booted patched system the daemon reads
`Disabled=true`, skips the remount entirely, and seals nothing new.

Two things that are true while you are *still* in the pre-patch session:

- Agents that already launched keep running until you reboot — sealing only
  changes which snapshot boots next, it can't stop a running process.
- Nothing new needs to be installed or re-run before rebooting.

---

## Files

| File | Installed to | Purpose |
|------|--------------|---------|
| `install.sh` | — | One-command installer: preflight checks (root / SIP / Authenticated Root), installs both files, patches only if needed, loads the daemon |
| `uninstall.sh` | — | Unloads the daemon and removes the installed files |
| `disable-screentime.sh` | `/Library/Scripts/` | The patch: edit plists on the System volume, reseal snapshot |
| `com.disable-screentime.plist` | `/Library/LaunchDaemons/` | Runs the patch on every boot (post-update reapply) |

---

## Uninstall

Same as the installer — clone and run:

```bash
git clone https://github.com/jasonzli-DEV/Screentime-Remover /tmp/screentime-remover && sudo bash /tmp/screentime-remover/uninstall.sh
```

That stops the patch from being re-applied. To bring Screen Time back fully,
also re-seal a clean snapshot — the simplest path is to reinstall/update macOS,
which ships a fresh sealed System volume. Then, if you want your security
posture back:

```bash
# in Recovery
csrutil enable
csrutil authenticated-root enable
```

and re-enable FileVault.

---

## Risks

This is the honest part. Disabling these protections weakens your Mac:

- **SIP disabled** — system files and protected processes can be modified by any
  root process, including malware. SIP is a major macOS defense; off, you lose it.
- **Authenticated Root disabled** — the system volume is no longer
  cryptographically verified at boot. Tampering with system files won't be
  detected.
- **FileVault disabled** — your disk is not encrypted at rest. Anyone with
  physical access to the machine can read its contents. (Apple Silicon still has
  hardware-backed protections, but it's not the same as FileVault.)

For a desktop or a laptop that never leaves home, many people accept this. For a
machine you carry around or that holds sensitive data, think carefully. **You're
trading platform security for control over telemetry. Make that trade
deliberately.**

---

## Compatibility

| macOS | Status |
|-------|--------|
| 26 (Tahoe) | Tested here: macOS 26.7.3 (build 25G342). |
| 15 (Sequoia) | Supported by design: same sealed System volume, same three agent names. The old Screen Time toggle still exists on 15, so this is optional there. |
| 27 | Expected to work: nothing is keyed to a build number. Not tested — there is no release to test on. |
| 11–14 | Same mechanism, untested here. |
| 10.x and older | Not supported: there is no sealed System volume to reseal, so the installer refuses up front. |

What makes that portable rather than a guess:

- **Agents are discovered at run time.** The three known names are used only if
  that macOS actually ships them, so a release that drops or adds one still
  works instead of failing on a hardcoded filename. If they were ever *renamed*,
  the script fails loudly ("no Screen Time agents found") rather than disabling
  a look-alike plist Apple didn't intend.
- **The System volume is found by APFS role** (`diskutil apfs list` → `(System)`),
  never by a fixed `diskNsM`, which shifts between boots.
- **The installer holds no copy of the agent list.** It asks the patch script
  (`--check`) whether anything is left to do, so the two files cannot drift
  apart on which agents count or what "patched" means.

Point releases have changed sealing behaviour before, and Apple can do it again.
None of this is supported by Apple, and a future release could break it in ways
that no filename discovery can paper over.
