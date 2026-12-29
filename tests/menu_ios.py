#!/usr/bin/env python3
"""Drive install.sh's menu options 2 and 3 in a pty, in a temp fake home.

Option 2 writes a removable iPhone/iPad profile. Option 3 warns that a locked
profile cannot be removed in Settings, cancels on anything but "yes", and
writes a locked profile on "yes". Nothing here touches a real Desktop or device.
"""
import os
import pty
import select
import shutil
import stat
import sys
import tempfile
import time

repo = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else "tests/..")

passed = 0
failed = 0


def ok(msg):
    global passed
    passed += 1
    print("  ok   %s" % msg)


def bad(msg):
    global failed
    failed += 1
    print("  FAIL %s" % msg)


def write(path, data):
    with open(path, "w") as f:
        f.write(data)


def make_fake():
    tmp = tempfile.mkdtemp(prefix="mstr-menuios-")
    rdir = os.path.join(tmp, "repo")
    os.makedirs(os.path.join(rdir, "lib"))
    shutil.copy(os.path.join(repo, "install.sh"),
                os.path.join(rdir, "install.sh"))
    shutil.copy(os.path.join(repo, "lib", "mstr-paths.sh"),
                os.path.join(rdir, "lib", "mstr-paths.sh"))
    shutil.copy(os.path.join(repo, "lib", "mstr-ios.sh"),
                os.path.join(rdir, "lib", "mstr-ios.sh"))
    home = os.path.join(tmp, "home")
    os.makedirs(os.path.join(home, "Desktop"))
    prefs = os.path.join(tmp, "prefs")
    os.makedirs(prefs)
    bindir = os.path.join(tmp, "bin")
    os.makedirs(bindir)
    dscl = os.path.join(bindir, "dscl")
    write(dscl, "#!/bin/bash\nexit 1\n")
    os.chmod(dscl, 0o755)
    profile = os.path.join(home, "Desktop", "MSTR-iPhone-iPad.mobileconfig")
    return tmp, rdir, home, prefs, bindir, profile


def run_menu(answers):
    """Run install.sh with no action flag; answers is [(prompt, reply), ...]."""
    tmp, rdir, home, prefs, bindir, profile = make_fake()
    pending = [[p, a, False] for p, a in answers]
    data = b""
    cursor = 0
    pid, fd = pty.fork()
    if pid == 0:
        env = dict(os.environ)
        for key in ("SUDO_USER", "MSTR_TEST_CONSOLE", "MSTR_PREFS"):
            env.pop(key, None)
        env["HOME"] = home
        env["MSTR_PREFS"] = prefs
        env["PATH"] = bindir + ":" + env.get("PATH", "/usr/bin:/bin:/usr/sbin:/sbin")
        env["TERM"] = "xterm"
        os.chdir(rdir)
        os.execve("/bin/bash",
                  ["/bin/bash", os.path.join(rdir, "install.sh"), "--no-pull"],
                  env)
    deadline = time.time() + 20
    status = None

    def answer_prompts():
        nonlocal cursor
        for item in pending:
            prompt, answer, sent = item
            if sent:
                continue
            at = data.find(prompt.encode(), cursor)
            if at < 0:
                break
            cursor = at + len(prompt.encode())
            try:
                os.write(fd, (answer + "\n").encode())
            except OSError:
                return
            item[2] = True

    while time.time() < deadline:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try:
                chunk = os.read(fd, 65536)
            except OSError:
                chunk = b""
            if chunk:
                data += chunk
                answer_prompts()
        wpid, st = os.waitpid(pid, os.WNOHANG)
        if wpid == pid:
            status = st
            break
    if status is None:
        try:
            os.kill(pid, 9)
        except OSError:
            pass
        _, status = os.waitpid(pid, 0)
    for _ in range(10):
        r, _, _ = select.select([fd], [], [], 0.05)
        if not r:
            break
        try:
            chunk = os.read(fd, 65536)
        except OSError:
            break
        if not chunk:
            break
        data += chunk
    try:
        os.close(fd)
    except OSError:
        pass
    rc = os.waitstatus_to_exitcode(status)
    text = data.decode("utf-8", "replace")
    profile_text = ""
    if os.path.exists(profile):
        with open(profile) as f:
            profile_text = f.read()
    shutil.rmtree(tmp, ignore_errors=True)
    return rc, text, profile_text


# --- Menu 2: removable profile --------------------------------------------
rc, text, profile = run_menu([("Choose 1-3", "2")])
if rc == 0:
    ok("menu 2 exits 0")
else:
    bad("menu 2 exited %d: %s" % (rc, text.strip()[-160:]))
if profile:
    ok("menu 2 writes Desktop/MSTR-iPhone-iPad.mobileconfig")
else:
    bad("menu 2 wrote no profile")
if "<key>PayloadRemovalDisallowed</key>\n\t<false/>" in profile:
    ok("menu 2 profile is removable")
else:
    bad("menu 2 profile is not removable")
if "Type yes to continue" not in text:
    ok("menu 2 asks no lock confirmation")
else:
    bad("menu 2 asked the lock confirmation")
if ("does NOT stop the" in text and "asks for the Screen Time passcode" in text
        and "come from iCloud" in text and "family-managed account" in text):
    ok("menu 2 prints the passcode/erase and clearing caveat")
else:
    bad("menu 2 caveat is missing")

# --- Menu 3: locked profile, answer no -------------------------------------
rc, text, profile = run_menu([("Choose 1-3", "3"),
                              ("Type yes to continue", "n")])
if rc == 1:
    ok("menu 3 cancel exits 1")
else:
    bad("menu 3 cancel exited %d, want 1" % rc)
if "A locked profile cannot be removed in Settings." in text:
    ok("menu 3 warns that a locked profile cannot be removed")
else:
    bad("menu 3 lock warning is missing")
if "Cancelled -- nothing was changed." in text:
    ok("menu 3 cancel says nothing changed")
else:
    bad("menu 3 cancel message is missing")
if not profile:
    ok("menu 3 cancel writes no profile")
else:
    bad("menu 3 cancel still wrote a profile")

# --- Menu 3: locked profile, answer yes ------------------------------------
rc, text, profile = run_menu([("Choose 1-3", "3"),
                              ("Type yes to continue", "yes")])
if rc == 0:
    ok("menu 3 confirm exits 0")
else:
    bad("menu 3 confirm exited %d: %s" % (rc, text.strip()[-160:]))
if profile:
    ok("menu 3 confirm writes the profile")
else:
    bad("menu 3 confirm wrote no profile")
if "<key>PayloadRemovalDisallowed</key>\n\t<true/>" in profile:
    ok("menu 3 profile is locked")
else:
    bad("menu 3 profile is not locked")
if ("This profile cannot be removed on the device" in text
        and "does NOT stop the" in text
        and "asks for the Screen Time passcode" in text
        and "family-managed account" in text):
    ok("menu 3 prints removal, passcode/erase and clearing notes")
else:
    bad("menu 3 notes are missing")

print("\n%d passed, %d failed" % (passed, failed))
sys.exit(0 if failed == 0 else 1)
