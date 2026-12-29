#!/usr/bin/env python3
"""Drive install.sh --ask-mode through a pty.

Usage: ask_mode.py [--patched] [--no-users] REPO [PROMPT=ANSWER ...]
Builds a throwaway repo with faked root, one real account and a stub
disable-screentime.sh, runs install.sh --no-pull --ask-mode in a pty, and sends
each ANSWER when PROMPT shows up in the output (in order). With --patched the
stub's --global --check says the Mac is already patched system-wide. With
--no-users there is no real account and _mbsetupuser is on the console, like
Setup Assistant. Prints the installer output and exits with its exit code.
Nothing on this Mac is changed.
"""
import os
import pty
import select
import shutil
import sys
import tempfile
import time

args = sys.argv[1:]
patched = bool(args) and args[0] == "--patched"
if patched:
    args = args[1:]
no_users = bool(args) and args[0] == "--no-users"
if no_users:
    args = args[1:]
repo, steps = args[0], args[1:]
pending = []
for step in steps:
    if "=" not in step:
        sys.exit("ask_mode.py: expected PROMPT=ANSWER, got %r" % step)
    prompt, answer = step.split("=", 1)
    pending.append((prompt, answer, False))

tmp = tempfile.mkdtemp(prefix="mstr-askmode-")
fake = os.path.join(tmp, "repo")
fakebin = os.path.join(tmp, "bin")
prefs = os.path.join(tmp, "prefs")
syslib = os.path.join(tmp, "syslib")
os.makedirs(os.path.join(fake, "lib"))
os.makedirs(fakebin)
os.makedirs(prefs)
os.makedirs(os.path.join(syslib, "LaunchAgents"))
os.makedirs(os.path.join(syslib, "LaunchDaemons"))
shutil.copy(os.path.join(repo, "install.sh"), os.path.join(fake, "install.sh"))
shutil.copy(os.path.join(repo, "lib", "mstr-paths.sh"),
            os.path.join(fake, "lib", "mstr-paths.sh"))

with open(os.path.join(fake, "lib", "disable-screentime.sh"), "w") as f:
    f.write('#!/bin/bash\n'
            'case " $* " in\n'
            '  *" --list "*) printf "agent\\tcom.apple.test\\tTest service\\n"; exit 0 ;;\n'
            '  *" --check "*) exit %d ;;\n'
            'esac\n'
            'exit 1\n' % (0 if patched else 1))

stubs = {
    # Root for the installer, real answers for everything else.
    "id": '#!/bin/bash\n'
          'if [ "${1:-}" = "-u" ] && [ $# -eq 1 ]; then echo 0; '
          'else exec /usr/bin/id "$@"; fi\n',
    # One real account, no matter what this Mac really has; none with --no-users.
    "dscl": ('#!/bin/bash\nprintf "_mbsetupuser 248\\nroot 0\\n"\n' if no_users else
             '#!/bin/bash\nprintf "%s %s\\n" "$(/usr/bin/id -un)" "$(/usr/bin/id -u)"\n'),
    "stat": '#!/bin/bash\n'
            'if [ "${1:-}" = "-f" ] && [ "${3:-}" = "/dev/console" ]; then '
            'echo "${MSTR_TEST_CONSOLE:-$(/usr/bin/id -un)}"; exit 0; fi\n'
            'exec /usr/bin/stat "$@"\n',
    "pgrep": '#!/bin/bash\nexit 1\n',
    "csrutil": '#!/bin/bash\n'
               'case "$*" in\n'
               '  *authenticated-root*) echo "Authenticated Root status: disabled" ;;\n'
               '  *) echo "System Integrity Protection status: disabled." ;;\n'
               'esac\n',
    "fdesetup": '#!/bin/bash\necho "FileVault is Off."\n',
    "profiles": '#!/bin/bash\necho "MDM enrollment: No"\n',
}
for name, body in stubs.items():
    p = os.path.join(fakebin, name)
    with open(p, "w") as f:
        f.write(body)
    os.chmod(p, 0o755)

pid, fd = pty.fork()
if pid == 0:
    os.environ["PATH"] = fakebin + ":" + os.environ.get("PATH", "")
    os.environ["SUDO_USER"] = os.popen("/usr/bin/id -un").read().strip()
    os.environ["MSTR_PREFS"] = prefs
    os.environ["MSTR_SYSTEM_LIBRARY"] = syslib
    os.environ["TERM"] = "xterm"
    if no_users:
        os.environ["MSTR_TEST_CONSOLE"] = "_mbsetupuser"
    os.chdir(fake)
    os.execv("/bin/bash", ["/bin/bash", os.path.join(fake, "install.sh"),
                           "--no-pull", "--ask-mode"])

data = b""
cursor = 0
status = None
deadline = time.time() + 20


def answer_prompts():
    global cursor
    for i, (prompt, answer, sent) in enumerate(pending):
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
        pending[i] = (prompt, answer, True)


def pump(settle, hard):
    global data
    t0 = time.time()
    while time.time() - t0 < hard:
        r, _, _ = select.select([fd], [], [], settle)
        if not r:
            if data:
                break
            continue
        try:
            chunk = os.read(fd, 65536)
        except OSError:
            return
        if not chunk:
            return
        data += chunk
        answer_prompts()


while time.time() < deadline:
    pump(0.2, 1.0)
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
pump(0.05, 0.5)
sys.stdout.write(data.decode("utf-8", "replace"))
shutil.rmtree(tmp, ignore_errors=True)
sys.exit(os.waitstatus_to_exitcode(status))
