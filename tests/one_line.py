#!/usr/bin/env python3
"""Exercise the one-line install.sh clone path end to end in a pty.

Usage: one_line.py REPO
Runs install.sh with no clone next to it and stdin from a pipe, like
`curl -L .../install.sh | bash`. install.sh must clone a local fixture repo
(MSTR_REPO), reopen /dev/tty for the prompts, keep the output in MSTR_LOG and
remove its temp dir. Also checks argument pass-through (--version) and that a
failed clone prints the URL and exits 1. Nothing on this Mac is changed.
"""
import os
import pty
import re
import select
import shutil
import subprocess
import sys
import tempfile
import time

repo = sys.argv[1]
tmp = tempfile.mkdtemp(prefix="mstr-one-line-")
pass_count = 0
fail_count = 0


def ok(msg):
    global pass_count
    print("  ok    %s" % msg)
    pass_count += 1


def bad(msg):
    global fail_count
    print("  FAIL  %s" % msg)
    fail_count += 1


def write(path, body):
    with open(path, "w") as f:
        f.write(body)
    os.chmod(path, 0o755)


print("MSTR one-line install.sh pty -- /bin/bash")
print("\npiped stdin, clone from MSTR_REPO, answers on the terminal")

# Stub PATH: root, one account, and a patched system library that says "still
# to patch" so the run reaches the prompts. The warning is answered with no, so
# nothing is installed.
bin_dir = os.path.join(tmp, "bin")
os.makedirs(bin_dir)
user_name = subprocess.check_output(["/usr/bin/id", "-un"]).decode().strip()
write(os.path.join(bin_dir, "id"),
      '#!/bin/bash\nif [ "${1:-}" = "-u" ] && [ $# -eq 1 ]; then echo 0; '
      'else exec /usr/bin/id "$@"; fi\n')
write(os.path.join(bin_dir, "dscl"),
      '#!/bin/bash\nprintf "%s %s\\n" "' + user_name + '" "$(/usr/bin/id -u)"\n')
write(os.path.join(bin_dir, "csrutil"),
      '#!/bin/bash\ncase "$*" in '
      '*authenticated-root*) echo "Authenticated Root status: disabled" ;; '
      '*) echo "System Integrity Protection status: disabled." ;; esac\n')
write(os.path.join(bin_dir, "fdesetup"), '#!/bin/bash\necho "FileVault is Off."\n')
write(os.path.join(bin_dir, "profiles"), '#!/bin/bash\necho "MDM enrollment: No"\n')
write(os.path.join(bin_dir, "pgrep"), '#!/bin/bash\nexit 1\n')
write(os.path.join(bin_dir, "stat"),
      '#!/bin/bash\nif [ "${1:-}" = "-f" ] && [ "${3:-}" = "/dev/console" ]; then '
      'echo "' + user_name + '"; exit 0; fi\nexec /usr/bin/stat "$@"\n')

# A local git repo shaped like a clone of MSTR. install.sh clones it through
# MSTR_REPO, so the one-line path needs no network.
upstream = os.path.join(tmp, "upstream")
os.makedirs(os.path.join(upstream, "lib"))
shutil.copy(os.path.join(repo, "install.sh"), os.path.join(upstream, "install.sh"))
shutil.copy(os.path.join(repo, "lib", "mstr-paths.sh"),
            os.path.join(upstream, "lib", "mstr-paths.sh"))
shutil.copy(os.path.join(repo, "lib", "mstr-ios.sh"),
            os.path.join(upstream, "lib", "mstr-ios.sh"))
with open(os.path.join(upstream, "lib", "disable-screentime.sh"), "w") as f:
    f.write('#!/bin/bash\n'
            'case " $* " in\n'
            '  *" --list "*) printf "agent\\tcom.apple.test\\tTest service\\n"; exit 0 ;;\n'
            '  *" --check "*) exit 1 ;;\n'
            'esac\n'
            'exit 0\n')
for cmd in (["git", "init", "-q", upstream],
            ["git", "-C", upstream, "config", "user.name", "MSTR Test"],
            ["git", "-C", upstream, "config", "user.email", "test@example.com"],
            ["git", "-C", upstream, "config", "commit.gpgsign", "false"],
            ["git", "-C", upstream, "config", "tag.gpgsign", "false"],
            ["git", "-C", upstream, "add", "-A"],
            ["git", "-C", upstream, "commit", "-qm", "fixture"]):
    subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL)
repo_url = "file://" + upstream

# install.sh on its own, with no lib/ next to it: the state curl | bash leaves.
standalone_dir = os.path.join(tmp, "standalone")
os.makedirs(standalone_dir)
standalone = os.path.join(standalone_dir, "install.sh")
shutil.copy(os.path.join(repo, "install.sh"), standalone)
with open(standalone) as f:
    script_bytes = f.read().encode()
version = re.search(r'^VERSION="([^"]+)"', script_bytes.decode(), re.M).group(1)

run_dir = os.path.join(tmp, "run")
prefs = os.path.join(tmp, "prefs")
syslib = os.path.join(tmp, "syslib")
log = os.path.join(tmp, "mstr-install.log")
for d in (run_dir, prefs, os.path.join(syslib, "LaunchAgents"),
          os.path.join(syslib, "LaunchDaemons")):
    os.makedirs(d)


def base_env(url, tdir, log_path=None):
    env = dict(os.environ)
    env.update(PATH=bin_dir + ":" + env.get("PATH", ""),
               SUDO_USER=user_name, TMPDIR=tdir,
               MSTR_LOG=log_path or log, MSTR_REPO=url,
               MSTR_PREFS=prefs, MSTR_SYSTEM_LIBRARY=syslib, TERM="xterm")
    return env


def run_piped(args, env, input_data):
    p = subprocess.run(["/bin/bash", "-s", "--"] + args, input=input_data,
                       env=env, stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, timeout=30)
    return p.returncode, p.stdout.decode("utf-8", "replace")


# cat install.sh | bash: stdin is a pipe, so install.sh must reopen /dev/tty.
pid, fd = pty.fork()
if pid == 0:
    os.environ.update(base_env(repo_url, run_dir))
    os.execv("/bin/bash", ["/bin/bash", "-c", 'cat "$1" | /bin/bash', "x",
                           standalone])

data = b""
cursor = 0
steps = [("Choose 1-3", "1"), ("Choose 1-2", "1"), ("Type yes to continue", "n")]
sent = [False] * len(steps)
status = None
deadline = time.time() + 25
while time.time() < deadline:
    r, _, _ = select.select([fd], [], [], 0.2)
    if r:
        try:
            chunk = os.read(fd, 65536)
        except OSError:
            chunk = b""
        if chunk:
            data += chunk
    for idx, (prompt, answer) in enumerate(steps):
        if sent[idx]:
            continue
        at = data.find(prompt.encode(), cursor)
        if at >= 0:
            cursor = at + len(prompt.encode())
            try:
                os.write(fd, (answer + "\n").encode())
            except OSError:
                pass
            sent[idx] = True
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
time.sleep(0.2)
try:
    while True:
        chunk = os.read(fd, 65536)
        if not chunk:
            break
        data += chunk
except OSError:
    pass
out = data.decode("utf-8", "replace")
rc = os.waitstatus_to_exitcode(status)

if b"Choose 1-3" in data and b"Choose 1-2" in data:
    ok("menu and mode question reached through the cloned install.sh on the terminal")
else:
    bad("prompts did not both appear (exit %d)" % rc)
if rc == 1 and "Cancelled -- nothing was changed" in out:
    ok("declining the warning stops the install")
else:
    bad("expected cancel with exit 1, got exit %d" % rc)
if os.path.isfile(log) and "Cancelled -- nothing was changed" in open(log).read():
    ok("the log keeps the installer output")
else:
    bad("install log missing or empty")
leftover = os.listdir(run_dir)
if not leftover:
    ok("the temp clone is removed on exit")
else:
    bad("temp files left behind: %s" % " ".join(leftover))

# --- arguments and clone failures -------------------------------------------
print("\narguments and failures")

vdir = os.path.join(tmp, "run-version")
os.makedirs(vdir)
vlog = os.path.join(tmp, "version.log")
rc, out = run_piped(["--version"], base_env(repo_url, vdir, vlog), script_bytes)
if rc == 0 and ("MSTR installer %s" % version) in out:
    ok("arguments pass through to the cloned install.sh (--version)")
else:
    bad("--version through the one-line path failed (exit %d): %s"
        % (rc, out.strip()[:160]))
if not os.listdir(vdir):
    ok("the temp clone is removed after --version")
else:
    bad("temp files left behind after --version: %s" % " ".join(os.listdir(vdir)))

hdir = os.path.join(tmp, "run-help")
os.makedirs(hdir)
rc, out = run_piped(["--help"], base_env(repo_url, hdir), script_bytes)
if rc == 0 and "usage: sudo bash install.sh" in out:
    ok("--help passes through to the cloned install.sh")
else:
    bad("--help through the one-line path failed (exit %d): %s"
        % (rc, out.strip()[:160]))

idir = os.path.join(tmp, "run-ios")
os.makedirs(idir)
rc, out = run_piped(["--ios", "--print"], base_env(repo_url, idir), script_bytes)
if rc == 0 and "<?xml" in out and "allowEnablingRestrictions" in out:
    ok("--ios --print writes the profile through the one-line path")
else:
    bad("--ios --print through the one-line path failed (exit %d): %s"
        % (rc, out.strip()[:160]))

fdir = os.path.join(tmp, "run-fail")
os.makedirs(fdir)
flog = os.path.join(tmp, "fail.log")
missing_url = "file://" + os.path.join(tmp, "no-such-repo")
rc, out = run_piped([], base_env(missing_url, fdir, flog), script_bytes)
if rc == 1 and "could not clone" in out and missing_url in out:
    ok("a failed clone prints the repo URL and exits 1")
else:
    bad("failed clone output was wrong (exit %d): %s" % (rc, out.strip()[:160]))
if not os.listdir(fdir):
    ok("a failed clone leaves no temp dir behind")
else:
    bad("failed clone left temp files: %s" % " ".join(os.listdir(fdir)))

shutil.rmtree(tmp, ignore_errors=True)
print("\n%d passed, %d failed" % (pass_count, fail_count))
sys.exit(0 if fail_count == 0 else 1)
