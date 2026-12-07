# MSTR

**MSTR permanently turns off Screen Time and Family Controls on your Mac** — the
limits, the downtime, the app blocks, the parental controls and the reporting,
not just the switches in System Settings.

Built for macOS 15 (Sequoia), 26 (Tahoe) and 27 (Golden Gate), on Apple Silicon
and Intel. Tested on 26 (Intel) and by the original author on 27 (Apple Silicon);
15 uses the same mechanism. You run one command, answer one question, and
restart once.

> **Read this before you start.** MSTR needs two of macOS's security protections
> switched off (System Integrity Protection and Authenticated Root). That is a
> real trade-off, not a formality — read [Risks](#risks). Use this on a Mac you
> own and understand.

---

## What you lose, and what you keep

### You lose this, on this Mac only

| | What happens |
|---|---|
| **Screen Time** | Dashboard, app and web usage, limits, downtime, app limits, always-allowed lists — all stop |
| **Family Controls** | Parental restrictions, approvals, "ask for more time" — no longer enforced |
| **Family Screen Time reports** | A parent can no longer see or change this Mac's Screen Time from here |
| **The Family pane in Settings** | Can't be used from this Mac |
| **"Ask to Buy"** | Permission requests stop working: something that needs a parent's yes — even a free app on a child account — fails instead of asking (it is *not* approved silently) |
| **App Store → Purchased → Family** | The family purchase list may be empty or go stale (your own purchases are fine) |
| **Managed settings / MDM restrictions** | Not enforced (a personal Mac has none) |

The **Sign Out** button in your Apple Account pane usually comes *back*: on a
family Mac with Screen Time on, macOS hides it so a child can't slip out of the
account. That is usually the clearest sign the patch worked.

**One case no local patch can fix:** if this Apple Account is a **child or teen
account that a parent manages**, Apple itself refuses the sign-out, and the
button stays grey however much is stopped on this Mac — there is simply nothing
left here to switch off. You can tell: open the Family pane; if this account is
not the `Organizer` (a minor account is marked as a child/teen), the block is
Apple's, in the cloud. Either the parent turns off Screen Time for this person
(Family Sharing → the member → Screen Time → Turn Off Screen Time), or you
remove this Mac from the account — appleid.apple.com → Sign-In & Security →
Devices → this Mac → **Remove from Account** — which signs it out remotely
without using the greyed button.

If that button is the **only** thing you want back, choose option 4,
*Sign Out only* — Screen Time keeps working and just the Mac's family awareness
goes. See [Only want the Sign Out button back?](#only-want-the-sign-out-button-back).

### You keep this

- your Apple Account, iCloud, Mail, Photos, Messages, backups;
- **everything you own or are entitled to in the App Store** — purchases are
  checked by Apple's servers, not by this Mac, so they still download, including
  apps bought by family members with purchase sharing on. It's the tidy family
  *list* that may stop filling in;
- **Apple Music**, including a Family subscription someone else pays for — that
  access belongs to the account and Music verifies it online;
- your place in the family. MSTR doesn't remove you; it just stops this Mac
  acting like a family device.

Two honest caveats:

1. The App Store's family list and the Family pane depend on parts of macOS that
   MSTR switches off, so those are the things that look broken afterwards.
2. If your Screen Time was set by a parent through iCloud, the restriction itself
   lives on Apple's servers. Turning it off locally stops this Mac obeying it;
   only the family organizer can delete it from the account.

**Nothing outside this Mac changes.** No server is touched, no account is
altered, and the same command can put things back ([Turn it back on](#turn-it-back-on)).

---

## What's actually going on (plain English)

Screen Time isn't one switch. It is about a dozen background programs that macOS
starts at boot, and on macOS 15 and later even the restrictions travel through a
system service called RemoteManagement. Turn Screen Time "off" in Settings and
those programs keep running: they keep recording how the Mac is used and keep
enforcing family rules.

They live inside a sealed, read-only copy of the system — the snapshot that macOS
boots from — so you can't simply delete them on a running Mac. MSTR:

1. marks each of those programs as disabled inside that sealed copy,
2. asks macOS to seal a fresh snapshot and boot that instead,
3. installs a small guardian that re-applies the mark after a macOS update,
   because updates hand you a clean, re-enabled system.

That's why the change needs one restart, and why it survives reboots.

---

## Before you start: two switches to flip

MSTR can only edit the sealed system if these two are off. Both are changed in
**Recovery**, not from normal macOS:

1. Restart and hold **⌘R** (Apple Silicon: hold the power button until
   "Loading startup options" appears, then click **Options**).
2. Open **Utilities → Terminal** in the Recovery menu.
3. Type:

   ```bash
   csrutil disable
   csrutil authenticated-root disable
   ```

4. Restart normally.

**Apple Silicon only:** also open **Startup Security Utility** in Recovery and set
the startup disk to **Reduced Security**. Without that, `csrutil` refuses.

**FileVault has to be off** before Authenticated Root can be disabled. If it's
on, turn it off in System Settings → Privacy & Security → FileVault first, and
wait for decryption to finish.

The installer checks all of this and stops with these same instructions if
anything is still on — it never changes security settings for you.

---

## Run it

Open **Terminal** (press ⌘Space, type `Terminal`, press Return) and paste one
line:

```bash
git clone https://github.com/codeboy2012/MSTR /tmp/mstr && sudo bash /tmp/mstr/install.sh
```

The repository is private, so the clone needs an account with access to it. If
you don't have one, ask the owner for an invitation.

You'll be asked what to disable, then asked for your password:

```
What should MSTR disable?
  1) Screen Time + Family Controls   (current)
  2) Family Controls only
  3) Screen Time only
  4) Sign Out only (unblock Sign Out, keep Screen Time)
  5) Everything (all of the above + approvals)
Choose 1-5 [1]:
```

Press Return to accept the default, or type a number. The choice is remembered,
so the guardian keeps re-applying the same scope after updates, and the next run
preselects it. To answer without being asked:

```bash
sudo bash /tmp/mstr/install.sh --scope=family   # or screentime, all, signout, everything
```

**Whatever you choose**, the next thing it prints is this — with the middle
sentence in **bold and underlined** on screen — and nothing is installed until
you type `yes`:

```
  !!  Nothing on this Mac will report to Screen Time or to iCloud
  !!  family services any more: no usage, no reports, no approvals.
  !!
  !!  It is your Mac and your account, so it is your call -- but we are
  !!  not responsible for what you or anyone else does with that account,
  !!  a family group or a device afterwards. Continuing means you accept
  !!  whatever may or may not happen as a result.

Type yes to continue:
```

Type anything else and it exits having changed nothing. Non-interactive runs
print the same text and carry on for you.

### Only want the Sign Out button back?

Option 4 targets just the part of macOS that hides **Sign Out** on a family Mac:
the Family Circle daemon. Screen Time itself keeps working, limits and all — the
Mac simply stops believing it belongs to a family.

Choosing it adds one header above the notice every option shows:

```
  !!  Sign Out only -- read this first
  !!
  !!  This turns off Family Circle, the part of macOS that makes this
  !!  Mac aware it belongs to a family.
```

That is deliberate: its effects reach past the Screen Time settings on this Mac,
so it should never be flipped by accident.

It removes the **local** reason the button is grey. Apple lists two of those on
the device, and both stop being enforced once the services above are off: a
**Screen Time passcode**, and **Content & Privacy Restrictions → Allow Changes to
Settings → Accounts** set to *Don't Allow*. Its third case — *a child in a Family
Sharing group* — is the one below: a child's passcode and limits must be changed
on the organizer's device, so nothing on this Mac can move that button.

On such an account MSTR **refuses option 4** instead of running it (and `--check`
reports it as not applicable, exit `2`): turning off Family Circle cannot move
that button, so it would only switch off family features that still work. Option
5 is still available — the Screen Time, Family Controls and approval services it
turns off are the ones that actually do affect this Mac.

### Everything

Option 5 is the widest: everything in options 1–4 **plus** the three
purchase-approval services, which are the last things that make a request stop
and wait for a yes:

- `com.apple.askpermissiond` — asks for permission and brokers the answer;
- `com.apple.AskPermissionUI` — the prompt you'd otherwise have to answer;
- `com.apple.asktod` — Ask to Buy for purchases.

14 jobs in total. Its side effect is that approval flows stop rather than
prompting, and it is worth being precise about what that does and does not mean:

- **Ask to Buy is not bypassed.** Apple's store servers decide whether a purchase
  needs approval; these three services only raise the request and draw the
  prompt. With them gone, an item that needs a yes **fails** — it is not approved
  automatically, and nothing is charged to the organizer without their consent.
- **Free apps follow the same rule.** If this account needs approval for free
  downloads (child accounts do), those downloads fail too; if it doesn't, they
  install normally. The App Store itself is untouched — no app-install service
  is in any scope.
- **In-app purchases are not a way around it either,** for the same reason: the
  server still wants permission, this Mac just can't present the request. What
  you can buy without approval is exactly what you could buy before; who pays
  doesn't change.

So the risk is the dull one: purchases that needed a yes stop working rather than
being charged. If you want the App Store to keep working normally, have the
family organizer turn Ask to Buy off for this account before choosing
Everything (or anything that includes the approval services).

**What it deliberately leaves alone**, because they aren't blockers and
disabling them would break unrelated things:

- `managedappdistributionagent` / `managedappdistributiond` — installs apps
  distributed by an organisation;
- `managedcorespotlightd` — indexes managed content for Spotlight;
- the legacy `com.apple.ManagedClient*` jobs — managed preferences in general,
  not only restrictions;
- `devicemanagementclient.managedeventsd` — reports management events.

MSTR's job is to remove blockers, not unrelated machinery. Use option 5 when you
want every local mechanism that can restrict or ask permission gone, not just the
Screen Time ones.

Then the important part:

```
  >>>>>>>>>>>>>>>>>>>>>  REBOOT REQUIRED  <<<<<<<<<<<<<<<<<<<<<
```

**MSTR never restarts your Mac for you.** Save your work and restart when you
want. The change takes effect on that next boot; before it, Screen Time is still
running in the current session.

Re-running the installer is harmless: if the patch is already in place it says so
and changes nothing.

---

## Did it work?

```bash
sudo bash /tmp/mstr/install.sh --check
```

That's read-only (no password prompt on most setups): it reports whether the
patch is applied, whether the installed files match the clone, and whether the
guardian is loaded. Exit `0` = already applied, `1` = still to do, `2` = blocked
by a prerequisite.

Signs it worked, after the restart:

- **System Settings → Screen Time** has nothing to show, and limits/downtime are
  gone;
- **System Settings → your name → Sign Out** is available again — unless this
  is a parent-managed child/teen account, where Apple keeps it grey (see
  *You lose this* at the top);
- `ps aux | grep parentalcontrol` prints nothing but the `grep` itself.

---

## Turn it back on

```bash
sudo bash /tmp/mstr/uninstall.sh
```

It asks the mirror question — what should MSTR **re-enable** (both, Family
Controls only, or Screen Time only) — puts those programs back in the sealed
system, unloads the guardian, removes what it installed, and tells you to
restart. Jobs outside the scope you choose stay disabled; run it again with
`--scope=all` to bring back the rest.

Once you've done that, if you want your security posture back, repeat the
Recovery steps with `enable` instead of `disable`, and turn FileVault on again.

---

## Staying up to date

Both scripts pull the newest version from GitHub before they do anything, and
restart themselves on it — a stale copy can't install (or remove) an older job
list than the one on GitHub. The pull is best effort: offline, a dirty copy or no
credentials print `update check failed` and carry on with the version you have.
`--no-pull` skips it; `--check` and `--version` never touch the network.

Every run also prints its version and git commit, so you can always see exactly
which copy you're running.

---

## For the curious: what gets disabled

Eleven launchd jobs in the standard options — fourteen with *Everything* — all
inside the sealed System volume:

| Job | Folder | What disabling it stops | Scope |
|-----|--------|-------------------------|-------|
| `com.apple.ScreenTimeAgent` | LaunchAgents | Screen Time: dashboard, activity collection, iCloud sync | Screen Time |
| `com.apple.ScreenTimeSettingsAgent` | LaunchAgents | Screen Time settings and enforcement | Screen Time |
| `com.apple.UsageTrackingAgent` | LaunchAgents | Writing app/web usage into `knowledgeC.db` and the `RMAdminStore` databases | Screen Time |
| `com.apple.familycontrols` | LaunchDaemons | `parentalcontrolsd`, the parental-controls daemon | Family Controls |
| `com.apple.FamilyControlsAgent` | LaunchAgents | Parental restrictions, approvals, request handling | Family Controls |
| `com.apple.familycontrols.useragent` | LaunchAgents | The per-user family agent, i.e. family Screen Time features in your session | Family Controls |
| `com.apple.familynotificationd` | LaunchAgents | "Ask for more time" / approval notifications | Family Controls |
| `com.apple.ManagedSettingsAgent` | LaunchAgents | Enforcement of managed settings: limits and restrictions | Family Controls |
| `com.apple.familycircled` | LaunchAgents | Family Circle — the Mac knowing it's in a family, which also gates Sign Out | Family Controls, Sign Out |
| `com.apple.remotemanagementd` | LaunchDaemons | The declaration store that carries restrictions on macOS 15+ | Both |
| `com.apple.RemoteManagementAgent` | LaunchAgents | Per-user side of that store, feeding `ManagedSettingsSubscriber` | Both |

`familycircled` also carries iCloud Family Sharing data, which is why the Family
pane and the App Store's family list are the casualties described above. The
RemoteManagement pair is needed by both scopes because that store carries Screen
Time settings too.

Mechanically, for each job in scope the patch:

1. finds the System APFS volume **by role** (`diskutil apfs list` → `(System)`);
   disk numbers shift between boots, so none are hardcoded;
2. mounts it read-write at a temp mountpoint (the booted `/` is the snapshot);
3. writes `Disabled=true`, or removes the key when re-enabling, and reads it back;
4. runs `bless --mount … --bootefi --create-snapshot` to seal and select the new
   boot snapshot.

### What does not work

- `launchctl disable` — ignored for these protected services.
- `launchctl bootout` / `kill -9` — kernel-protected; even root gets
  `Operation not permitted`.
- Editing `disabled.501.plist` — ignored while SIP is on.
- Deleting the databases — sandboxed and recreated.

---

## Compatibility

| macOS | Release | Status |
|-------|---------|--------|
| 26 | Tahoe | Tested on this project's Mac (Intel) |
| 27 | Golden Gate | Tested by the original author (Apple Silicon, beta build) |
| 15 | Sequoia | Same mechanism; not tested here |

Apple Silicon and Intel both work; the mount/`bless` path is the one that behaves
on both. If a release renames or drops a job, the patch skips the ones that
aren't there and fails loudly if none of them exist — it never guesses at
look-alike files.

---

## Troubleshooting

| What you see | Why, and what to do |
|---|---|
| `SIP is still protecting the System volume` | Repeat the Recovery steps; SIP came back (a macOS update can do this) |
| `Authenticated Root is still enabled` | Same Recovery steps — and FileVault must be off first |
| `could not seal a new snapshot` | Authenticated Root is back on; re-disable it in Recovery |
| `no jobs found for scope …` | macOS changed the job names; update the clone (`git pull`) and report it |
| `update check failed` | Offline, or no git credentials; harmless — it runs the version you have |
| Patch applied, still enforced | Restart happened? `--check` says "not applied in the running snapshot" until then |
| Log of the guardian | `/var/log/disable-screentime.log` |

If the guardian itself misbehaves, run the patch by hand and watch it:

```bash
sudo bash /Library/Scripts/disable-screentime.sh --debug
```

`--debug` prints every decision (resolved volume, mount, each plist write with
its read-back, the `bless` call) plus a shell trace.

---

## Risks

Be honest with yourself about this one:

- **SIP off** means any process running as root can modify the system, and macOS
  can no longer vouch for what's there. Malware that reaches root no longer has a
  wall in front of it.
- **Authenticated Root off** means the system snapshot isn't cryptographically
  verified at boot. That's the whole mechanism MSTR uses — and the reason it
  works.
- **No FileVault** while patched. If the Mac is stolen, the disk is readable.
- A future macOS update may change these jobs; the guardian is designed to
  re-apply, but nothing here is guaranteed by Apple, and Apple may close the door
  entirely.

If any of that is not acceptable, don't run it. If you do, undo it when you no
longer need it.

---

## Repository layout

| Path | Installed to | Purpose |
|------|--------------|---------|
| `install.sh` | — | Entry point: asks what to disable, installs, patches, loads the guardian |
| `uninstall.sh` | — | Asks what to re-enable, restores it, removes the guardian |
| `lib/disable-screentime.sh` | `/Library/Scripts/` | The patch itself (`--check`, `--enable`, `--scope`, `--debug`) |
| `lib/com.disable-screentime.plist` | `/Library/LaunchDaemons/` | Runs the patch at every boot |
| `README.md` | — | This file |

---

## Credit and license

The idea and the mechanism come from
**[jasonzli-DEV/Screentime-Remover](https://github.com/jasonzli-DEV/Screentime-Remover)**.
This is a private copy of that project with local changes: Family Controls and
RemoteManagement added, scope selection, `--check`/`--debug`, a self-updating
installer and a real uninstaller.

**License: none.** The original repository carries no license, so this copy
carries none either: all rights reserved by the original author. Don't
redistribute it.
