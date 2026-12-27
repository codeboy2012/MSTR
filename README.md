# MSTR

**MSTR permanently switches off Screen Time and Family Controls on a Mac you
own** — the limits, the downtime, the app blocks, the parental controls and the
reporting, not just the switches in System Settings.

One command, one question, one reboot. Built for macOS 15 (Sequoia), 26 (Tahoe)
and 27 (Golden Gate). macOS 27 runs on Apple Silicon only; macOS 26 was the last
release for Intel Macs. Tested on macOS 26 (Intel) and on macOS 27 (Apple
Silicon M5). On a Mac with more than one account it switches Screen Time off
only for the account that runs it, with no reboot; legacy limits enforced by the
shared Family Controls daemon can still apply (see [Managed Macs, and other
accounts](#managed-macs-and-other-accounts)). MSTR changes this Mac only:
other devices and iCloud stay as they are. For an iPhone or iPad it writes the
profile that switches Screen Time off there — on a **supervised** device only;
see [iPhone and iPad](#iphone-and-ipad).

<a id="macos-27-notice"></a>

> **Important notice for macOS 27 (Golden Gate).** MSTR has only been tested on
> macOS 27 on an Apple Silicon M5 MacBook. Other Apple Silicon models on macOS
> 27 are **not tested**. No Intel Mac runs macOS 27: macOS 26 was the last Intel
> release. On an untested Mac, Screen Time jobs may have different names or
> behaviour, so the patch may not apply fully or at all. Check the output of
> `bash install.sh --check` and `mstr status` after you install, and turn MSTR
> off with `uninstall.sh` if anything looks wrong.

> **Read this before you start.** MSTR needs two of macOS's security protections
> switched off: System Integrity Protection and Authenticated Root. That is a
> real trade-off, not a formality — see [Risks](#risks). Use it on a Mac you own
> and understand.

## Supported Macs and macOS versions

| macOS | Release | Macs | MSTR status |
|---|---|---|---|
| **27** | Golden Gate | Apple Silicon only (Intel Macs cannot run it) | Tested on an Apple Silicon M5 MacBook. Other Apple Silicon models are untested. |
| **26** | Tahoe | Apple Silicon and Intel (the last Intel release) | Tested on an Intel Mac. |
| **15** | Sequoia | Apple Silicon and Intel | Supported target; not tested for this release. |
| **11–14** | Big Sur to Sonoma | Apple Silicon and Intel | The installer accepts them (same sealed-volume mechanism); not tested. |

macOS 10.15 and older are **not** supported. The installer checks this and stops.

**iPhone and iPad:** `mstr ios` writes a configuration profile for iOS 12 and
later. Apple applies it only on a **supervised** iPhone or iPad (see [iPhone and
iPad](#iphone-and-ipad)). Apple Watch, Apple TV and other devices are not
supported by MSTR.

---

## What you get, and what you give up

### You stop having this, on this Mac

| | What happens |
|---|---|
| **Screen Time** | Dashboard, app and web usage, limits, downtime, app limits, always-allowed lists — all stop |
| **Family Controls** | Parental restrictions, approvals, "ask for more time" — no longer enforced |
| **Family Screen Time reports** | A parent can no longer see or change this Mac's Screen Time from here |
| **The Family pane in Settings** | Can't be used from this Mac |
| **"Ask to Buy"** | Permission requests stop working: something that needs a parent's yes — even a free app on a child account — fails instead of asking. It is *not* approved silently |
| **App Store → Purchased → Family** | The family purchase list may be empty or go stale (your own purchases are fine) |
| **Managed settings / MDM restrictions** | Not enforced in system-wide mode (a personal Mac has none). In per-account mode, legacy Family Controls limits can still apply |

**Per-account gap:** the shared `com.apple.familycontrols` daemon stays on, so
legacy Family Controls limits (web content filters, app allow/deny lists, time
allowances and curfews) can still apply. See [Managed Macs, and other
accounts](#managed-macs-and-other-accounts).

### You keep everything else

Your files, apps, accounts, iCloud data, App Store purchases, updates and
security updates are untouched. In system-wide mode MSTR edits launchd job
definitions on the sealed System volume and re-seals a boot snapshot; in
per-account mode it writes nothing there and only changes that account's launchd
overrides. Neither touches your data, your Apple Account, or anything online.

The **Sign Out** button in your Apple Account pane usually comes *back*: on a
family Mac with Screen Time on, macOS hides it so a child can't slip out of the
account. That is usually the clearest sign the patch worked.

**Age does not take choices away.** A child or teen account can still choose
*Everything* and remove Family Controls and Screen Time from this Mac exactly
like an adult account can. What no local patch can do is change what Apple
decides **in the cloud** — see [Sign Out and the cloud](#sign-out-and-the-cloud).

## What MSTR changes — and does not

| Where | What MSTR does |
|---|---|
| **This Mac** | Switches off the chosen Screen Time services: for every account in system-wide mode, or for one account in per-account mode. |
| **Other accounts on this Mac** | Untouched in per-account mode. System-wide mode affects every account. |
| **A supervised iPhone or iPad** | `mstr ios` writes a profile. When you install it on that device, Screen Time is off there too. On an unsupervised device the profile is installed but has no effect. |
| **Any other device** (another Mac, iPhone, iPad, Apple Watch) | Untouched. MSTR changes no other device. |
| **iCloud and Apple's servers** | Untouched. A family organizer can still change Screen Time for the Apple Account. MSTR only stops this Mac from enforcing it. |

---

## Read this first: two security switches

In system-wide mode MSTR edits files on the sealed System volume and re-seals a
new boot snapshot. macOS only allows that with both protections off, and the
installer cannot flip them itself: `csrutil` only accepts those commands from
Recovery. It also will not reboot your Mac for you, so it stops and tells you
what to do:

1. **System Settings → Privacy & Security → FileVault → Turn Off.**
   Authenticated Root cannot be disabled while FileVault is on.
2. Shut down, hold the power button, choose **Options**. On Apple Silicon open
   **Utilities → Startup Security Utility → Reduced Security** first: Startup
   Security Utility does not offer Permissive Security until SIP is turned off.
   Then, in Terminal: `csrutil disable` and `csrutil authenticated-root disable`.
   That downgrades the Mac to **Permissive Security**, which is what MSTR needs
   on Apple Silicon: Full Security and Reduced Security keep SIP on.
3. Reboot into macOS and run the installer again.

On Apple Silicon the Mac is now in **Permissive Security**: Startup Security
Utility shows that policy, and `system_profiler SPiBridgeDataType` prints
`Secure Boot: Permissive Security`. That is expected while MSTR is installed.
`--check` reports whether the protections are still on, and refuses to pretend
the patch can be applied while they are. Per-account mode needs only SIP off: it
writes no System-volume files, so Authenticated Root and FileVault can stay as
they are. Turning SIP off still puts an Apple Silicon Mac in Permissive
Security. The [FAQ](#faq) explains why SIP cannot stay on with either mode.

---

## Install

```bash
git clone https://github.com/codeboy2012/MSTR.git
cd MSTR
sudo bash install.sh
```

Or, in one line:

```bash
curl -L github.com/codeboy2012/MSTR/raw/main/i | sudo bash
```

It downloads one fixed release tarball (tag `v1.11.0`), checks its SHA-256,
unpacks it to a temp dir, runs the checks, asks system-wide or this account
only, asks the same questions, applies the patch, reboots for you only in Setup
Assistant, and removes the temp dir when it is done. The output is kept in
`/tmp/mstr-install.log` for Console.

No network, or a download failure? On another Mac download
`https://github.com/codeboy2012/MSTR/archive/refs/tags/v1.11.0.tar.gz` and copy
it, plus this `i` file, over on a USB stick. Then run:

```bash
sudo bash /Volumes/USB/i /Volumes/USB/v1.11.0.tar.gz
```

In Setup Assistant (root shell): `bash /Volumes/USB/i /Volumes/USB/v1.11.0.tar.gz`.

The installer uses the clone as it is: it does not pull `main` or run new code
as root. It checks the prerequisites, asks what to switch off, shows one
warning you must answer with `yes`, installs the patch script and the boot daemon (or, with several accounts, the
per-account login agent), applies the patch and tells you whether a reboot is
needed. It never reboots your Mac on its own, with one exception: in Setup
Assistant it reboots once to boot the sealed patch (see [A new
Mac](#a-new-mac-patch-it-before-you-sign-in)).

The choice is remembered in `/Library/Preferences/com.disable-screentime.scope`,
and a boot daemon re-applies it after macOS updates (which ship a fresh,
unpatched System volume). In per-account mode a login agent re-applies it for
that account at each login instead.

```bash
sudo bash install.sh --check              # read-only report, no changes, no root
bash install.sh --dry-run                 # preview services, files, snapshot and reboot; no root
sudo bash install.sh --scope=everything   # answer without being asked
sudo bash install.sh --list               # every service MSTR can touch
sudo bash install.sh --ui                 # open the terminal app and apply
sudo bash install.sh --per-user           # this account only, even with one account
sudo bash install.sh --user=502           # per-account mode for the account with uid 502
sudo bash install.sh --global             # force system-wide with several accounts
sudo bash install.sh --ask-mode           # ask system-wide or this account first
bash install.sh --ios                     # iPhone/iPad profile, no root, no reboot
sudo bash install.sh --version
```

`--dry-run` needs no root and changes nothing. It never updates the clone and
skips the `yes` prompt, shows readiness blockers and any active pause, and lists
every service, file, boot snapshot and reboot step. `mstr apply --dry-run`
does the same for applying a scope or a manual pick.

Exit codes: `0` applied, `1` still to do, `2` blocked by a prerequisite.

---

## Update

Run one command in the clone, as your normal account (not with `sudo`). For an
unsigned release, pass the SHA-256 from the release notes:

```bash
bash update.sh --tag=vX.Y.Z --sha256=<hash from release notes>
```

A signed tag with a trusted key needs no hash: `bash update.sh`.

`update.sh` fetches the release tags and selects the newest `vX.Y.Z` tag (or
`--tag=`). Before the clone moves or root runs anything, it verifies one of
these:

- a signed tag, using a key you trust: your GPG keyring, your Git
  `gpg.ssh.allowedSignersFile`, `--signers=FILE`, or
  `~/.config/mstr/release-signers` (a key file inside the clone is not used
  automatically); or
- the release tarball SHA-256, against the hash you pass with `--sha256=HEX`
  (from the release notes). The unpacked tree must also match the tag commit
  tree.

After the check passes, `update.sh` fast-forwards the clean clone to that
release and runs `sudo bash install.sh --no-pull` (or `uninstall.sh` with
`--uninstall`). It never pulls `main`. It refuses a clone that is ahead of the
newest release or has local changes, including untracked files. `install.sh` and
`uninstall.sh` never pull or update themselves.

The one-line `i` installer pins the release tag and its SHA-256. `update.sh`
takes the hash with `--sha256=HEX` instead of keeping its own pin. Use
`bash update.sh --check` to verify without changing anything,
`bash update.sh --no-run` to update only the clone, and
`bash update.sh -- --scope=all` to pass options to the installer.

Installed with the one-line `i`? There is no clone on the Mac. Clone the repo,
check out the release tag you want, then run `bash update.sh --sha256=<hash>` in
that clone (or `bash update.sh` if the tag is signed with a key you trust); it
verifies the tag or checksum before the installer runs as root.

---

## Release

A release is ready when all of these agree: `VERSION` in `install.sh`, the top
release heading in `CHANGELOG.md`, the git tag `vX.Y.Z`, `i`'s pinned tag and
SHA-256, and the release tarball. `tests/release_check.sh` checks them and exits
non-zero if any disagree. To publish a release:

1. Move the `Unreleased` entries in `CHANGELOG.md` under
   `## vX.Y.Z — YYYY-MM-DD`, set `VERSION` in `install.sh`, set `i`'s `tag` to
   `vX.Y.Z`, and leave `i`'s `sha` empty until the tag exists. Commit the prep
   and run `bash tests/run.sh`.
2. Create an annotated git tag `vX.Y.Z` on that commit and push the commit and
   tag.
3. Download
   `https://github.com/codeboy2012/MSTR/archive/refs/tags/vX.Y.Z.tar.gz` and
   run `shasum -a 256` on it. Put that hash in `i`'s `sha`, commit, and push
   that pin. Add the same SHA-256 to the release notes so users can pass it to
   `update.sh --sha256=HEX` (a signed tag with a trusted key needs no hash).
4. Run `bash tests/release_check.sh` (or the manual `release-check` GitHub
   workflow) and confirm it passes.

`i` refuses a network install between step 2 and step 3 because its SHA-256 is
empty. Pass `--tarball=FILE` to `tests/release_check.sh` to check a local copy
of the archive instead of downloading it.

---

## A new Mac: patch it before you sign in

If the Apple Account you use has Screen Time set by your family, patch the Mac
**before** that Apple Account is signed in. A new Mac starts with a local
account and no Apple Account, so Screen Time is not on yet. MSTR seals itself
into the boot snapshot; when you sign in afterwards, the Screen Time services
are already off and the family's limits never apply.

Do not sign in to the family Apple Account first. Family Screen Time comes
from iCloud and is forced onto the Mac as soon as that account signs in. The
**Skip** button on Setup Assistant's Screen Time pane does not stop it.

There are two ways to get MSTR installed without signing in to the Apple
Account.

### Option 1 — In the setup process (Terminal in Setup Assistant)

Best when the Mac is yours only. No account exists yet, so MSTR installs the
system-wide patch without asking: Screen Time goes off for every account on
this Mac.

1. Shut down, hold the power button, choose **Options**, open **Utilities ->
   Terminal**, and run:

   ```bash
   csrutil disable
   csrutil authenticated-root disable
   dscl -f /Volumes/Data/private/var/db/dslocal/nodes/Default localhost -passwd /Local/Default/Users/root
   reboot
   ```

   On Apple Silicon, first open **Utilities -> Startup Security Utility**, select
   **Reduced Security** (Permissive Security is not offered until SIP is off),
   then run the `csrutil` lines: they downgrade the Mac to **Permissive
   Security**, which is what MSTR needs (more under [Read this first](#read-this-first-two-security-switches)).
   On an Intel Mac the data volume is `/Volumes/Macintosh HD - Data`; use that
   path in quotes in the `dscl` line (`ls /Volumes` shows the name). The `dscl`
   line sets a root password, which you need in step 3. On a new Mac FileVault
   is not on yet.
2. Boot into Setup Assistant. Press **Control + Option + Command + T** to open
   Terminal (**Control + Option + Command + C** opens Console). It runs as
   `_mbsetupuser`: type `whoami`, and if that is the answer, type `su -` and
   enter the root password from step 1. Do not sign in to an Apple Account.
3. In that root shell, run the one-line installer:

   ```bash
   curl -L github.com/codeboy2012/MSTR/raw/main/i | bash
   ```

   It downloads MSTR, checks the prerequisites, asks the same choice 1-6 as
   the normal installer, applies it, and reboots the Mac for you. If it stops,
   open Console (**Control + Option + Command + C**) and read
   `/tmp/mstr-install.log`. If Setup Assistant has no network, use the USB
   route under [Install](#install): copy the `v1.11.0.tar.gz` file and `i` from
   another Mac, then run `bash /Volumes/USB/i /Volumes/USB/v1.11.0.tar.gz`.
4. After the reboot, finish Setup Assistant. Skip the Apple Account when it
   asks, and create the computer account as a local account. Then sign in to
   your Apple Account in System Settings.

   When you are done, disable root again from Terminal:
   `sudo dscl . -create /Users/root UserShell /usr/bin/false`.

### Option 2 — Local account

For a new Mac set up without the Apple Account first, or a Mac that already has
a local account with no Apple Account signed in. You install MSTR from that
account, and sign in to Apple later.

1. In Setup Assistant, at **Sign In to Your Apple Account**, click **Other
   Sign-In Options** -> **Sign in Later in Settings** (macOS 26; older macOS:
   **Set Up Later**). Do not sign in to an Apple Account. On a Mac that already
   has a local account, just sign in to it.
2. Finish Setup Assistant and create the computer account. It is a local
   account, not an Apple Account.
3. Do not turn FileVault on yet. Turn off SIP and Authenticated Root in
   Recovery (the steps under [Read this first](#read-this-first-two-security-switches)),
   then run:

   ```bash
   git clone https://github.com/codeboy2012/MSTR.git
   cd MSTR
   sudo bash install.sh
   ```

   Or, in one line: `curl -L github.com/codeboy2012/MSTR/raw/main/i | sudo bash`.

4. Reboot once so the sealed snapshot boots. **Sign in to your Apple Account
   only after that reboot.** Then open System Settings -> Apple Account and
   sign in as usual.

If the family Apple Account is already signed in, the Mac is already in Screen
Time. Install MSTR and reboot; the limits stop applying on this Mac after that
reboot, but the time before it is already counted.

In both options, `bash install.sh --check` then prints `[ok] patch: applied in
the running snapshot`.

Two things to know on a new Mac:

- **Install before you add a second account.** With one local account, or none
  yet as in Option 1, MSTR installs the sealed system-wide patch, which is
  what you want here. With two or more accounts the installer uses per-account
  mode, where the shared daemons stay running and legacy limits can still
  apply. Install first, or pass `--global`.
- **The cloud is not patched.** After sign-in, the family organizer can still
  change Screen Time for the Apple Account from their own device. MSTR stops
  this Mac from enforcing it — see [Sign Out and the cloud](#sign-out-and-the-cloud).

---

## The six choices

| | Choice | Services | What it is for |
|---|---|---|---|
| 1 | **Screen Time + Family Controls** | 12 | The default: Screen Time, Family Controls and the management channel that carries modern restrictions |
| 2 | **Family Controls only** | 8 | Leave the Screen Time dashboard alone, remove parental controls |
| 3 | **Screen Time only** | 6 | Remove Screen Time, leave Family Controls |
| 4 | **Sign Out only** | 1 | Just Family Circle, to try to unblock Sign Out. Not offered on a child/teen account a parent manages — see below |
| 5 | **Everything** | 15 | All of the above plus the three Ask to Buy services |
| 6 | **Manual** | your pick | Choose individual services by number |

With several accounts, per-account mode acts on the per-session services in that
choice; the shared system daemons in it stay running, because they cannot be
per-account.

Option 3 (**Screen Time only**) leaves Family Controls on, including the shared
`com.apple.familycontrols` daemon. In per-account mode that daemon stays running
in every choice and can still enforce legacy Family Controls limits, including
Screen Time Content & Privacy settings that macOS stores as legacy managed
preferences. `mstr status` marks the daemon `(not in this scope)` when option 3
is selected.

Whichever you pick, the same sentence is shown in bold and underlined, and
nothing is installed until you type `yes`. Anything else cancels with nothing
changed. A non-interactive run prints the same text and carries on.

Option 4 is the one with a refusal: on a parent-managed child/teen account,
Family Circle is not what keeps Sign Out grey, so MSTR declines to switch it off
for nothing and exits `2` without touching anything.

### Manual mode

Option 6 lists every service with its bundle id, so the choice is made one
service at a time instead of one bundle at a time:

```
Manual -- choose what to switch off. Everything else is left running.

   1) Screen Time dashboard          com.apple.ScreenTimeAgent              agent
   2) Screen Time settings           com.apple.ScreenTimeSettingsAgent      agent
   3) Usage tracking                 com.apple.UsageTrackingAgent           agent
   4) Family Controls enforcement (user) com.apple.FamilyControlsAgent      agent
   ...
  14) Ask to Buy service             com.apple.asktod                       agent
  15) Screen Time limit policy       com.apple.dmd                         agent

  1,3,7-9   |   all   |   none
Numbers [none]: 1,4,8
```

Ranges, `all` and `none` work. The pick is saved like any other scope, so the
daemon keeps re-applying exactly that list, and the next run offers it as the
current choice. For scripts:

```bash
sudo bash install.sh --scope=custom --jobs=com.apple.ScreenTimeAgent,com.apple.familycircled
```

---

## Every service, one file each

Each service MSTR can switch off is one file in [`patches/`](patches/). The file
holds its label, its kind (launch agent or daemon), its bundle id, the exact
process path, which choices include it, and two descriptions: one sentence, and
a paragraph. The installer, the uninstaller and the terminal app all read those
files, so there is no second list to drift.

| # | Service | What it is |
|---|---|---|
| 1 | [`com.apple.ScreenTimeAgent`](patches/01-com.apple.ScreenTimeAgent.patch) | Draws the Screen Time dashboard and keeps its totals |
| 2 | [`com.apple.ScreenTimeSettingsAgent`](patches/02-com.apple.ScreenTimeSettingsAgent.patch) | Reads and writes the Screen Time settings themselves |
| 3 | [`com.apple.UsageTrackingAgent`](patches/03-com.apple.UsageTrackingAgent.patch) | Records which apps and websites you use |
| 4 | [`com.apple.FamilyControlsAgent`](patches/04-com.apple.FamilyControlsAgent.patch) | Enforces parental controls for the signed-in user |
| 5 | [`com.apple.familycontrols.useragent`](patches/05-com.apple.familycontrols.useragent.patch) | Parental-control prompts and pane (ParentalControls.app) |
| 6 | [`com.apple.familynotificationd`](patches/06-com.apple.familynotificationd.patch) | Time-limit and downtime notifications |
| 7 | [`com.apple.ManagedSettingsAgent`](patches/07-com.apple.ManagedSettingsAgent.patch) | Pushes managed restrictions into apps |
| 8 | [`com.apple.familycircled`](patches/08-com.apple.familycircled.patch) | Family membership; also what gates Sign Out |
| 9 | [`com.apple.familycontrols`](patches/09-com.apple.familycontrols.patch) | Parental Controls daemon (`parentalcontrolsd`) |
| 10 | [`com.apple.RemoteManagementAgent`](patches/10-com.apple.RemoteManagementAgent.patch) | Serves management declarations to this user |
| 11 | [`com.apple.remotemanagementd`](patches/11-com.apple.remotemanagementd.patch) | Delivers the same declarations system-wide |
| 12 | [`com.apple.askpermissiond`](patches/12-com.apple.askpermissiond.patch) | Queues purchases that need a parent's approval |
| 13 | [`com.apple.AskPermissionUI`](patches/13-com.apple.AskPermissionUI.patch) | The approval dialog itself |
| 14 | [`com.apple.asktod`](patches/14-com.apple.asktod.patch) | The helper that carries the request |
| 15 | [`com.apple.dmd`](patches/15-com.apple.dmd.patch) | Delivers the Screen Time limits that block apps |

`bash install.sh --list` prints the same catalogue in a terminal, and
`bash lib/disable-screentime.sh --list` prints it as tab-separated data.

Deliberately not included, because they are not restriction brokers and would
break unrelated things: `managedappdistributionagent`/`d` (installs distributed
apps), `managedcorespotlightd` (indexes managed content), the legacy
`ManagedClient*` stack (managed preferences in general, not restrictions) and
`devicemanagementclient.managedeventsd` (event reporting).

---

## The terminal app

![The MSTR terminal app](docs/tui.svg)

`--ui` opens a full-screen, keyboard-driven view of every service:

```bash
bash install.sh --ui          # look, no root needed
sudo bash install.sh --ui     # look and apply
```

It shows the Mac (macOS and model, SIP, Authenticated Root, FileVault), how many
services are in the plan and how many are already off, then one row per service
with its state. Under the list sits the highlighted service: bundle id, process
path, the choices it belongs to, and a plain description.

```
 MSTR  ·  macOS 26.7.3 (x86_64)  ·  MacPro7,1
 SIP off  ·  Authenticated Root off  ·  FileVault off
 Plan: 12 of 15 services  ·  10 already off  ·  scope: all

 [x] Screen Time dashboard       com.apple.ScreenTimeAgent        off
 [x] Screen Time settings        com.apple.ScreenTimeSettings…    off
 [ ] Ask to Buy dialog           com.apple.AskPermissionUI        off

   Screen Time settings  agent
   bundle id  com.apple.ScreenTimeSettingsAgent
   process    /System/Library/PrivateFrameworks/ScreenTimeSettingsFoundation…
   used by    screentime all everything
```

Keys: `↑`/`↓` or `k`/`j` move, `space` toggles, `/` filters by name, bundle id
or scope, `a` selects all, `n` clears all, `enter` applies, `q` quits. As root,
Enter saves the pick and continues into the installer's normal warning and patch
path; as a normal user it prints the one `sudo` command that would apply it.
Quitting changes nothing.

The header says **reboot pending** while a sealed snapshot is still waiting for
the next boot, so a patch that has been applied but not booted is never reported
as already working.

A real session, recorded: [`docs/demo.cast`](docs/demo.cast) — play it with
`asciinema play docs/demo.cast` (or `cat` it; it is JSON lines). The recording
was made before `com.apple.dmd` was added, so it shows 14 services; the
generator, `mstr-tui.sh`, now lists all 15.

---

## The `mstr` command

The installer also puts `mstr` in `/usr/local/bin`, so the app and every state
file keep working if the clone is moved or deleted:

| Command | What it does |
|---|---|
| `mstr` | open the terminal app |
| `sudo mstr apply` | apply the saved choice now |
| `sudo mstr apply --jobs=a,b` | apply exactly those services |
| `mstr apply --dry-run` | preview services, files, boot snapshot and reboot; no root, no changes |
| `sudo mstr pause 2h` | re-enable everything for 2h, then re-apply itself |
| `mstr pause 2h --dry-run` | show what that would do, change nothing |
| `sudo mstr resume` | end a pause early |
| `mstr ios` | write the iPhone/iPad profile to `~/Desktop` |
| `mstr status` | one screen: mode, scope, per-account gap, patch state, reboot owed, pause, and unknown Screen Time jobs |
| `mstr diagnose` | report for sharing: macOS version and build, Mac model, security state, mode, scope, unknown jobs and recent log lines, with personal data hidden |
| `mstr --log` | daemon log tail, last exit code, pending reboot, active pause (per-account: unified log tail) |
| `mstr --list-jobs` | the catalogue, with scopes |

**Pause** is the deliberate version of what people used to run `uninstall.sh`
for: it re-enables the jobs now, records the expiry, schedules a one-shot
LaunchDaemon for that minute, and the boot daemon (or, per-account, the login
agent) skips patching while the pause is live. When the time is up MSTR re-applies the saved scope by itself. A reboot
during the pause does not cancel it. The expiry job is set for the first minute
after the time you asked for, and if launchd ever runs it early it re-aims itself
instead of ending the pause. If re-enabling fails, no pause is recorded, so the
daemon simply patches again.

`mstr --log` is the quickest answer to "did the daemon run after the update?":
it shows the last 25 lines of `/var/log/disable-screentime.log`, the daemon's
last exit code, whether a reboot is still owed and until when a pause runs. The
log rolls over to `.1` at 256 KiB.

`mstr status` needs no root and prints the answers in one screen. If a macOS
update adds or renames a Screen Time job, the boot daemon writes a
`warning: unknown Screen Time job ...` line to its log on every run, and
`mstr status` lists those jobs under `audit`. `--audit` (used by the installer
and the daemon) finds them by looking for the catalogue's binaries under a
label MSTR does not know.

`mstr diagnose` needs no root and prints a report to put in a bug report. It
shows the macOS version and build, Mac model, SIP, Authenticated Root, FileVault,
mode, scope, unknown Screen Time jobs and recent log lines (the boot daemon log,
or the unified log in per-account mode). It hides account names, home paths,
the Mac's name and the per-account uid before printing. Read the report once
more before you share it.

---

## iPhone and iPad

iPhone and iPad Screen Time is not a set of launchd jobs, so there is nothing to
patch there: Apple's only supported switch is a configuration profile. MSTR
writes that profile for you, and it changes nothing on the Mac.

```bash
mstr ios                  # -> ~/Desktop/MSTR-iPhone-iPad.mobileconfig
bash install.sh --ios     # same thing straight from the clone
```

The profile holds Apple's Restrictions payload with
`allowEnablingRestrictions = false`: on iOS 12 and later that turns Screen Time
off and greys out **Enable Screen Time** in Settings. The pane stays, inert —
it reads *Screen Time has been restricted.* — so that line is the confirmation
that the profile took effect.

> **It only bites on a supervised iPhone or iPad.** Apple treats that key as a
> supervised-only restriction, so on an unsupervised device the profile installs
> and is simply not applied — Settings → General → VPN & Device Management shows
> it, Screen Time keeps running.

**Supervise it with [Cowabunga Lite](https://github.com/leminlimez/CowabungaLite)**
(its releases are [here](https://github.com/leminlimez/CowabungaLite/releases/latest)).
It manages the device through partial backup restores, so supervision, setup
skipping or theming all happen without wiping it, and nothing has to be
installed or set up on the Mac: download the release, open the app, plug the
phone in.

1. Unlock the iPhone or iPad and tap **Trust** when the Mac asks.
2. Pick the device in Cowabunga Lite's sidebar, then open **Setup Options**.
3. Tick **Enable Supervision** and **Skip Setup**. Leave the organization name
   alone — it is the Mac's own name.
4. **Apply**, wait for the phone to restore and reboot, and keep its data.

If the phone ever shows *iPhone Partially Set Up*, tap **Continue with Partial
Setup** — never the erase button.

> **Skip Setup has to be on too.** Enabling supervision writes
> `CloudConfigurationDetails.plist`, which makes iOS look for the remote
> MDM/DEP enrolment a hand-supervised device does not have; if setup then
> runs, it fails with `unsupported_url` and the phone does not get past it —
> the remote-MDM brick. Cowabunga's *Skip Setup* is what prevents that: it also
> writes `ManagedPreferencesDomain/mobile/com.apple.purplebuddy.plist`
> (`SetupDone`, `SetupFinishedAllSteps`), so iOS treats setup as finished and
> never makes the request. Turn **Enable Supervision and Skip Setup on
> together**. A device already stuck there needs an erase/restore; no profile
> undoes it.

MSTR writes the profile only: it does not perform that restore, because it would
need a device library (`libimobiledevice`'s `idevicebackup2`) that a stock Mac
does not have, and a home-made backup can leave a phone on the "partially set
up" screen. So the order is: **Enable Supervision and Skip Setup** in
Cowabunga Lite, let it restore and reboot, then install this profile. On an
unsupervised device no profile switches Screen Time off: only supervision does.
A Screen Time passcode set on the device locks the Screen Time settings; it
does not block Screen Time.

Install it by AirDropping the file to the device (unlocked), then **Settings →
General → VPN & Device Management → MSTR — Screen Time off → Install**. One
profile per device; the same file works for each.

**The profile is removable by default** (`PayloadRemovalDisallowed` is false):
Settings → General → VPN & Device Management → **Remove Profile** puts Screen
Time back, on any device, supervised or not. Only a lock blocks that;
supervision by itself never does. `mstr ios --lock` writes the other kind, one
Settings will not remove — taking that off means Apple Configurator from the Mac
that holds the supervision identity, or an erase plus a restore from backup —
and it is worth doing only once the device is supervised.

**The history does not come back with Screen Time.** Switching Screen Time off
is Apple's delete path: the restriction disables it exactly like *Turn Off App &
Website Activity*, and iOS clears the stored usage record when it does. Removing
the profile turns Screen Time on again, but the old report is gone — that wipe
happened when Screen Time was switched off, not when the profile was removed. No
profile can keep the history while Screen Time is off, because the wipe is part
of turning it off. If the history matters more than the limits, leave Screen
Time on and turn the limits themselves off (App Limits, Downtime, the Screen
Time passcode) from Settings or the family organizer's device.

### If a parent manages this account

It works there too. Supervision and the profile hold on a **child/teen account
in a Family group** just as on any other account, and Screen Time stays off
once the profile is installed.

What does not hold is taking the profile off and expecting the phone to stay off
Screen Time: the organizer's settings live in iCloud, so iOS re-applies them
within a couple of minutes and the limits come back. To have it off without the
profile, the organizer does it for that member — Family Sharing → member →
Screen Time → Turn Off Screen Time — or the device leaves the account. That is
the same cloud enforcement as [Sign Out and the
cloud](#sign-out-and-the-cloud).

### If iOS says the Screen Time passcode is wrong

After removing the profile, iOS can refuse the passcode you know is right. Clear
it on the device: **Settings → Screen Time → Change Screen Time Passcode → Turn
Off Screen Time Passcode**. Setting a new one afterwards works normally.

`mstr ios --print` puts the profile on stdout if you would rather host or sign it
yourself.

## Managed Macs, and other accounts

A Mac enrolled with an MDM server (school, employer) is not this account's to
reconfigure: MSTR would be switching off controls the organization owns, and can
break enrolment. `install.sh` and `--check` detect it (`profiles status -type
enrollment`) and refuse; `--allow-managed` continues anyway when you really do
own the machine.

The patch is **system-wide** when the Mac has one real local account: every
service is switched off for everyone, which is the same person. With two or
more, the installer uses **per-account mode** instead: only the account that ran
it loses Screen Time, through launchd's per-user override list (`gui/<uid>`).
Nothing on the System volume is written, so no snapshot is sealed and no reboot
is needed, and a login agent reapplies it for that account at each login. Guest
and system accounts are never counted as users.

Per-account mode cannot reach the two shared system daemons
(`com.apple.familycontrols`, `com.apple.remotemanagementd`): they live in the
system domain, so switching them off would affect every account. They stay
running:

- **`com.apple.familycontrols` (`parentalcontrolsd`)** can still enforce legacy
  Parental Controls and Family Controls limits for this account: web content
  filters, app allow/deny lists, daily time allowances and curfews, and App
  Store/media restrictions. This includes restrictions that macOS stores in
  `/Library/Managed Preferences/<user>/com.apple.familycontrols.*` (for example,
  Content & Privacy web-filter settings). Other legacy Parental Controls rules
  can also remain. The daemon can enforce them even when the per-user Family
  Controls agents are off. There is no per-account way to stop this daemon: it
  stays on for all accounts or none.
- **`com.apple.remotemanagementd`** still syncs and stores Remote Management
  declarations at the system level. In the standard choices, per-account mode
  also disables its user half, `com.apple.RemoteManagementAgent`, so user-scope
  declarations (including Screen Time policy declarations) are not applied for
  this account. If a manual pick selects the daemon but not the user agent,
  user-scope declarations can still apply.

`install.sh --check`, `--dry-run`, the install summary, `mstr status` and
`mstr apply --dry-run` print this gap for the chosen scope and manual pick.

`--global` and `--per-user` choose the mode explicitly. `--user=<uid>` targets
another real account in per-account mode (`dscl . -list /Users UniqueID` prints
the uid). Moving between the two needs `uninstall.sh` first, because the sealed
patch affects every account until it is undone.

---

## Tests

```bash
tests/run.sh
```

No root, no reboots, no network: `bash -n` on every script, the patch catalogue
and its scope counts (6/8/1/12/15), `--status` shape, the custom-scope guard,
the recorded-original restore plan, the MDM refusal, the second-account notice,
the iPhone/iPad profile (written to a temp file and linted as a plist), and
every key the terminal app understands — driven through a real pty under
`/bin/bash` 3.2 at two terminal sizes, where the arrow-key regression lived.

`tests/pause_resume.sh` runs pause/resume in a fake-root tree.
`tests/patch_sandbox.sh` runs the patch itself against a simulated Mac: stub
`diskutil`, `mount`, `bless`, `id` and `launchctl`, a temporary volume and a
fixture APFS layout, so a second install, a non-snapshot boot, every seal form,
per-account overrides and the renamed-job audit are exercised without touching
this Mac. `tests/setup.sh` runs a copy of `install.sh` as Setup Assistant would:
no real account, `_mbsetupuser` on the console or `Setup Assistant.app`
running, a stubbed reboot command, and the check that only Setup Assistant
reboots. `tests/ask_mode.py` and `tests/i_flow.py` drive `--ask-mode` and the
one-line installer through a pty. `tests/dry_run.sh` checks both previews and
the per-account gap output. `tests/update_sandbox.sh` drives `update.sh`
against a local upstream repo with unsigned, signed, bad-checksum and
mismatched-tree releases. `tests/release_check.sh` checks that `VERSION`, the
changelog release heading, the git tag, `i`'s pin and the release tarball
agree; `tests/release_sandbox.sh` tests that check against passing and
mismatched fixtures. `tests/shellcheck.sh` runs ShellCheck when it
is installed and reports SKIP when it is not.

`.github/workflows/tests.yml` runs `bash -n`, ShellCheck and `tests/run.sh`
(the suite and every sandbox) on a macOS runner for each push and pull request.

---

## Sign Out and the cloud

Apple's own support page gives two on-device reasons for a grey Sign Out, and
both are enforced by services MSTR switches off:

- a **Screen Time passcode**, and
- **Content & Privacy Restrictions → Allow Changes to Settings → Accounts** set
  to *Don't Allow*.

Its third case is not on the device: **a child in a Family Sharing group**. Apple
refuses the sign-out in the cloud, and the page says so itself — a child's
passcode and limits must be changed on the family organizer's or guardian's
device.

So on a parent-managed child/teen account:

- every choice except 4 stays available, including *Everything*;
- option 4 is refused, because turning off Family Circle cannot move that
  button and would only switch off family features that still work;
- `--check` says the same thing and exits `2` for that scope instead of
  reporting a failure;
- the fix is either the organizer turning off Screen Time for this person
  (Family Sharing → the member → Screen Time → Turn Off Screen Time), or
  removing this Mac from the account at
  [appleid.apple.com](https://appleid.apple.com) → Sign-In & Security → Devices →
  this Mac → **Remove from Account**, which signs it out remotely.

**Online services can't be patched.** Everything MSTR does is local to this
Mac's boot snapshot. A parent can still change Screen Time or the family from
their own device, and Apple can still refuse account-level actions in the
cloud. MSTR removes the local blockers; it does not win a fight with iCloud.

---

## Ask to Buy

Ask to Buy is decided on Apple's servers: the store asks, the family answers,
the store proceeds. MSTR's *Everything* choice removes the three local services
that carry that request, so a purchase that needs approval **fails** — it does
not get approved silently, and nothing is charged. Free apps on a child account
need approval too, so they fail the same way.

If you want purchases to work and approvals gone, that is a family setting
(Ask to Buy off for the member), not something a Mac patch can fake.

---

## Undo

```bash
sudo bash uninstall.sh
```

It asks what to bring back, deletes the `Disabled` key MSTR added, re-seals a
snapshot, removes the daemon, the patch script, the patch records and the saved
scope, and says when a reboot is needed. It never reboots for you. `--scope=` and
the manual selection work the same way as in the installer.

To see what the restore will do before committing to it:

```bash
sudo bash uninstall.sh --dry-run
```

It needs no root and changes nothing. For each service it prints `keep` (it was
already disabled before MSTR, so it stays that way) or `re-enable` (MSTR disabled
it, so it comes back), then the files a real run would remove, and whether that
run would need a reboot.

Undo restores what was there, not just "on": before the first patch MSTR records
each job's `Disabled` value in `/Library/Preferences/com.disable-screentime.orig`.
A job MSTR disabled goes back to unset (or `false`); a job that was already
disabled for some other reason stays disabled instead of being turned on by
surprise. `bash lib/disable-screentime.sh --restore-plan` prints the plan
without touching anything.

Re-enabling only takes effect on the next boot. To restore the security
protections afterwards, in Recovery: `csrutil enable` and
`csrutil authenticated-root enable`. On Apple Silicon, then open **Utilities →
Startup Security Utility** and set the policy back to **Full Security**:
Permissive Security stays until you do. After the reboot, turn FileVault back
on. Full Security needs Apple's signed System volume: if it is not offered, or
the Mac will not start with it, install the latest macOS update (or reinstall
macOS) to get a clean System volume back.

---

## Risks

- **SIP and Authenticated Root are off while MSTR is installed.** On Apple
  Silicon that puts the Mac in **Permissive Security**. That is what lets this
  patch exist at all, and it also means other software could modify the System
  volume. Turn them back on when you are done.
- **FileVault is off.** Read the trade-off before doing that on a laptop that
  leaves the house.
- **Apple updates replace the System volume.** The daemon re-applies the patch
  at boot; if an update changes a job's name, that job is skipped rather than
  guessed at.
- **In system-wide mode every local account is affected.** The sealed patch is
  not per-account. With two or more real accounts the installer uses per-account
  mode instead. That leaves the other accounts alone, but it cannot switch off
  the shared daemons: `com.apple.familycontrols` can still enforce legacy Family
  Controls limits (web content filters, app allow/deny lists, time allowances
  and curfews), and `com.apple.remotemanagementd` still syncs and stores
  declarations. See [Managed Macs, and other accounts](#managed-macs-and-other-accounts).
- **This is not an App Store app and is not notarised.** It is a shell script
  you can read, running as root, changing system files. Read it first.

---

## FAQ

### Why does MSTR need SIP off?

Because the only reliable way to switch Screen Time off is to stop its launchd
jobs from starting, and macOS only allows that with SIP off.

- **System-wide mode edits the sealed System volume.** It sets `Disabled=true`
  in the Screen Time job files under `/System/Library/LaunchAgents` and
  `/System/Library/LaunchDaemons`, then seals a new boot snapshot. Those files
  sit on Apple's signed, read-only volume, and macOS lets root write there only
  with SIP and Authenticated Root off.
- **With SIP on, launchd drops per-user overrides.** Per-account mode uses
  `launchctl disable` on your login session (`gui/<uid>`). With SIP on, launchd
  throws those overrides away at every boot and logs `Ignoring enabled state
  due to rootless restrictions`. On macOS 27 it ignores `launchctl disable` for
  Screen Time's protected jobs at once. `launchctl bootout` fails with `150:
  Operation not permitted while System Integrity Protection is engaged`, and
  editing `disabled.<uid>.plist` by hand makes no difference.
- **Killing the processes does not work.** On macOS 27 these jobs are protected:
  `kill -9` gets `Operation not permitted`, even as root. If a kill does land,
  launchd starts the job again within seconds: the Screen Time jobs are started
  on demand through Mach services, so any app or part of macOS that asks for
  one brings it back. Killing them in your login session also leaves the shared
  system daemons running: `com.apple.familycontrols` can still enforce legacy
  Family Controls limits, and `com.apple.remotemanagementd` still syncs and
  stores declarations (see [Managed Macs, and other accounts](#managed-macs-and-other-accounts)).

A configuration profile cannot do it either: `allowEnablingRestrictions`, the
Apple profile key that turns Screen Time off on a supervised iPhone and iPad,
is not available on macOS.

Sources: [Screentime-Remover](https://github.com/jasonzli-DEV/Screentime-Remover) ·
[mac-os-debloat](https://github.com/OleksandrKrupko/mac-os-debloat) and its
[issue #8](https://github.com/OleksandrKrupko/mac-os-debloat/issues/8) ·
[Apple: Restrictions payload](https://developer.apple.com/documentation/devicemanagement/restrictions)

### Does MSTR need an admin account?

Yes. Turning SIP off in Recovery needs an admin account, and the installer
writes to `/Library`. Per-account mode is the smallest change: SIP off only,
with Authenticated Root, FileVault and a reboot not needed for the patch.

## Requirements

- macOS 11 or later (main targets: 15, 26 and 27). Tested on macOS 26 (Intel)
  and macOS 27 (Apple Silicon M5). See [Supported Macs and macOS
  versions](#supported-macs-and-macos-versions) and the [important notice for
  macOS 27](#macos-27-notice)
- Apple Silicon or Intel on macOS 11 to 26; Apple Silicon only on macOS 27. The
  System volume is found from the booted snapshot, not from a fixed disk number,
  so a second macOS install or a bootable backup is never the one that gets
  sealed
- SIP filesystem protections off (**Permissive Security** on Apple Silicon).
  Authenticated Root and FileVault off only for system-wide mode: per-account
  mode writes no System-volume files
- No MDM enrolment, unless `--allow-managed` is given on purpose: a managed Mac
  is refused, because a school or employer owns that policy and can re-manage it
  remotely

## Repository layout

```
install.sh                     installer: choices, patch records, daemon, --ui app
update.sh                      verified update: signed tag or SHA-256, then install
uninstall.sh                   the same in reverse
i                              one-line installer (curl -L .../i | bash or sudo bash)
lib/disable-screentime.sh      the patch itself; reads patches/ and applies a scope
lib/com.disable-screentime.plist  the boot daemon (system-wide mode)
lib/disable-screentime-login.sh  per-account login helper (chosen account only)
lib/com.disable-screentime.user.plist  the per-account login agent
patches/NN-<label>.patch       one file per launchd job: ids, scopes, descriptions
lib/mstr-tui.sh                the terminal app (`install.sh --ui`, installed as mstr)
lib/mstr-ios.sh                the iPhone/iPad profile generator (`mstr ios`)
bin/mstr                       the installed command: app, apply, pause/resume, ios, diagnose, --log
tests/run.sh                   the regression suite (no root)
tests/pause_resume.sh          the pause/resume path in a fake-root sandbox
tests/patch_sandbox.sh         the patch itself against a simulated Mac
tests/setup.sh                 the Setup Assistant path in a sandbox (fake reboot)
tests/tui_keys.py              pty driver for the terminal-app checks
tests/ask_mode.py              pty driver for install.sh --ask-mode
tests/i_flow.py                pty driver for the one-line installer i
tests/update_sandbox.sh        verified updater against a local upstream repo
tests/release_check.sh         release version/tag/i/tarball consistency gate
tests/release_sandbox.sh       tests for release_check.sh against fixtures
tests/shellcheck.sh            ShellCheck, skipped when not installed
.github/workflows/tests.yml    CI: bash -n, ShellCheck and tests/run.sh on macOS
docs/tui.svg                   picture of the terminal app shown in this README
docs/demo.cast                 asciinema recording of a real session (14 services; before com.apple.dmd)
CHANGELOG.md                   what changed in each release, with tags
```

## Credits

Based on [jasonzli-DEV/Screentime-Rover](https://github.com/jasonzli-DEV/Screentime-Rover).
