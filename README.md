# Screentime-Remover

Permanently disable Screen Time on macOS 26 / 27 (Tahoe), where Apple removed the
UI toggle that used to turn it off.

This does more than hide the dashboard. On modern macOS, "turning off" Screen
Time in the old UI **only hid the numbers** — the agents kept running, kept
writing usage to local databases, and kept syncing to iCloud. This tool stops
the agents from ever launching, so nothing is collected in the first place.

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

If the installer stops and tells you SIP or Authenticated Root is still on,
follow [Prerequisites](#prerequisites) first, then run it again.

---

## Prerequisites

Apple Silicon Macs boot from a cryptographically **sealed, read-only system
snapshot** (the Signed System Volume). To edit any system file and have the
change survive boot, you must:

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

Now run the [one-liner](#quick-start-one-liner). After it finishes, **reboot
twice** (see [Why two reboots](#why-two-reboots)).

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

### Why two reboots

`bless --create-snapshot` builds the new sealed snapshot, but you're still
running inside the *old* one until you reboot.

- **1st reboot** — boots the freshly sealed snapshot (the one with the patch).
- **2nd reboot** — the daemon has confirmed the patch is in place and Screen
  Time agents never launch.

If you ever see Screen Time alive for *one* boot right after an update, that's
expected: the daemon re-seals during that boot, and it's gone again on the next.

---

## Files

| File | Installed to | Purpose |
|------|--------------|---------|
| `install.sh` | — | Preflight checks (root / SIP / Authenticated Root) + installs everything |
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

Built and tested on macOS 27 (Tahoe) developer beta (build 26A5353q), Apple
Silicon. The role-based volume detection and snapshot reseal approach should
hold across point releases, but Apple can change sealing/boot behavior at any
time — this is unsupported and may break on future builds.
