#!/usr/bin/env python3
"""Exercise the one-line installer `i` end to end in a pty.

Usage: i_flow.py REPO
Runs a copy of i with a local tarball (the unpack + installer + </dev/tty
reattach path, fed through a pipe like `curl | bash`), then checks that a curl
failure and a checksum mismatch print an error with the URL. Nothing on this Mac
is changed.
"""
import os
import pty
import re
import select
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time

repo = sys.argv[1]
tmp = tempfile.mkdtemp(prefix="mstr-i-flow-")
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


print("MSTR one-line installer pty -- /bin/bash")
print("\nlocal tarball, stdin from a pipe, answers on the terminal")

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

# A tarball shaped like the GitHub archive: MSTR-main/install.sh.
pkg = os.path.join(tmp, "pkg", "MSTR-main")
os.makedirs(os.path.join(pkg, "lib"))
shutil.copy(os.path.join(repo, "install.sh"), os.path.join(pkg, "install.sh"))
shutil.copy(os.path.join(repo, "lib", "mstr-paths.sh"),
            os.path.join(pkg, "lib", "mstr-paths.sh"))
with open(os.path.join(pkg, "lib", "disable-screentime.sh"), "w") as f:
    f.write('#!/bin/bash\n'
            'case " $* " in\n'
            '  *" --list "*) printf "agent\\tcom.apple.test\\tTest service\\n"; exit 0 ;;\n'
            '  *" --check "*) exit 1 ;;\n'
            'esac\n'
            'exit 0\n')
i_copy = os.path.join(tmp, "i")
shutil.copy(os.path.join(repo, "i"), i_copy)
with open(i_copy) as f:
    i_tag = re.search(r'^tag=(\S+)$', f.read(), re.M).group(1)
tarball = os.path.join(tmp, i_tag + ".tar.gz")
with tarfile.open(tarball, "w:gz") as tf:
    tf.add(os.path.join(tmp, "pkg", "MSTR-main"), arcname="MSTR-main")

run_dir = os.path.join(tmp, "run")
prefs = os.path.join(tmp, "prefs")
syslib = os.path.join(tmp, "syslib")
log = os.path.join(tmp, "mstr-install.log")
for d in (run_dir, prefs, os.path.join(syslib, "LaunchAgents"),
          os.path.join(syslib, "LaunchDaemons")):
    os.makedirs(d)


def base_env():
    env = dict(os.environ)
    env.update(PATH=bin_dir + ":" + env.get("PATH", ""),
               SUDO_USER=user_name, TMPDIR=run_dir, MSTR_LOG=log,
               MSTR_PREFS=prefs, MSTR_SYSTEM_LIBRARY=syslib, TERM="xterm")
    return env


# cat i | bash i tarball: i's stdin is a pipe, so install.sh must reopen /dev/tty.
pid, fd = pty.fork()
if pid == 0:
    os.environ.update(base_env())
    os.execv("/bin/bash", ["/bin/bash", "-c",
                           'cat "$1" | /bin/bash "$1" "$2"', "x",
                           i_copy, tarball])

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
    ok("menu and mode question reached through the reattached terminal")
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
    ok("the temp dir is removed on exit")
else:
    bad("temp files left behind: %s" % " ".join(leftover))

# --- download and checksum failures ------------------------------------------
print("\ndownload failures")


def run_i_with_curl(curl_body, script=None):
    failbin = os.path.join(tmp, "failbin")
    os.makedirs(failbin, exist_ok=True)
    write(os.path.join(failbin, "curl"), curl_body)
    env = base_env()
    env["PATH"] = failbin + ":" + env["PATH"]
    finally_dir = tempfile.mkdtemp(prefix="run-", dir=run_dir)
    env["TMPDIR"] = finally_dir
    p = subprocess.run(["/bin/bash", script or i_copy], env=env,
                       stdin=subprocess.DEVNULL,
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    return (p.returncode, p.stdout.decode() + p.stderr.decode(), finally_dir)


def curl_writes_junk():
    return ('#!/bin/bash\nwhile [ $# -gt 0 ]; do '
            'if [ "$1" = "-o" ]; then echo junk > "$2"; fi; shift; done\nexit 0\n')


rc, out, rdir = run_i_with_curl('#!/bin/bash\nexit 7\n')
if (rc == 1 and "could not download" in out
        and ("github.com/codeboy2012/MSTR/archive/refs/tags/%s.tar.gz" % i_tag) in out):
    ok("a failed download prints the URL and exits 1")
else:
    bad("failed download output was wrong (exit %d): %s" % (rc, out.strip()[:120]))

i_unpinned = os.path.join(tmp, "i-unpinned")
with open(i_copy) as f:
    unpinned_body = re.sub(r'^sha="[^"]*"$', 'sha=""',
                           f.read(), count=1, flags=re.M)
with open(i_unpinned, "w") as f:
    f.write(unpinned_body)
os.chmod(i_unpinned, 0o755)
rc, out, rdir_empty = run_i_with_curl(curl_writes_junk(), i_unpinned)
if rc == 1 and "no SHA-256 pin" in out and (i_tag + ".tar.gz") in out:
    ok("an empty SHA-256 pin refuses a network download")
else:
    bad("empty pin output was wrong (exit %d): %s" % (rc, out.strip()[:120]))

i_pinned = os.path.join(tmp, "i-pinned")
with open(i_copy) as f:
    pinned_body = re.sub(r'^sha="[^"]*"$', 'sha="' + ('0' * 64) + '"',
                         f.read(), count=1, flags=re.M)
with open(i_pinned, "w") as f:
    f.write(pinned_body)
os.chmod(i_pinned, 0o755)
rc, out, rdir2 = run_i_with_curl(curl_writes_junk(), i_pinned)
if rc == 1 and "SHA-256" in out and (i_tag + ".tar.gz") in out:
    ok("a checksum mismatch prints the URL and exits 1")
else:
    bad("checksum mismatch output was wrong (exit %d): %s" % (rc, out.strip()[:120]))

if not os.listdir(rdir) and not os.listdir(rdir_empty) and not os.listdir(rdir2):
    ok("failed runs leave no temp dir behind")
else:
    bad("failed runs left temp files")

shutil.rmtree(tmp, ignore_errors=True)
print("\n%d passed, %d failed" % (pass_count, fail_count))
sys.exit(0 if fail_count == 0 else 1)
