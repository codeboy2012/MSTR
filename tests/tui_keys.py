#!/usr/bin/env python3
"""Drive lib/mstr-tui.sh through a pty so the real key handling is exercised.

Usage: tui_keys.py REPO OUTFILE "n,down,down,space,enter"
The helper fakes `id -u` = 0 so Enter writes the selection to OUTFILE, and
exits with the app's exit code.
"""
import os
import pty
import select
import sys
import tempfile
import time

repo, outfile = sys.argv[1], sys.argv[2]
tokens = [t for t in (sys.argv[3].split(",") if len(sys.argv) > 3 else []) if t]

fakebin = tempfile.mkdtemp(prefix="mstr-fakebin-")
with open(os.path.join(fakebin, "id"), "w") as f:
    f.write('#!/bin/bash\nif [ "${1:-}" = "-u" ]; then echo 0; else /usr/bin/id "$@"; fi\n')
os.chmod(os.path.join(fakebin, "id"), 0o755)

KEYS = {
    "up": b"\x1b[A",
    "down": b"\x1b[B",
    "right": b"\x1b[C",
    "space": b" ",
    "enter": b"\r",
    "esc": b"\x1b",
    "q": b"q",
    "j": b"j",
    "k": b"k",
    "a": b"a",
    "n": b"n",
    "/": b"/",
}

pid, fd = pty.fork()
if pid == 0:
    os.environ["PATH"] = fakebin + ":" + os.environ.get("PATH", "")
    os.environ.update(TERM="xterm",
                      LINES=os.environ.get("TUI_LINES", "24"),
                      COLUMNS=os.environ.get("TUI_COLS", "100"))
    os.chdir(repo)
    os.execv("/bin/bash", ["/bin/bash", "lib/mstr-tui.sh",
                           "--scope=screentime", "--out=" + outfile])


def drain(settle=0.2, hard=2.0):
    data = b""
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
            break
        if not chunk:
            break
        data += chunk
    return data


drain(0.2, 1.5)
for tok in tokens:
    if tok.startswith("text="):
        os.write(fd, tok[5:].encode())
    elif tok == "wait":
        pass
    elif tok in KEYS:
        os.write(fd, KEYS[tok])
    else:
        sys.stderr.write("unknown token: %s\n" % tok)
        os._exit(2)
    time.sleep(0.45)
    drain(0.15, 0.6)

status = None
deadline = time.time() + 6
while time.time() < deadline:
    wpid, st = os.waitpid(pid, os.WNOHANG)
    if wpid == pid:
        status = st
        break
    drain(0.05, 0.2)
if status is None:
    try:
        os.write(fd, b"q")
        time.sleep(0.4)
    except OSError:
        pass
    try:
        _, status = os.waitpid(pid, 0)
    except OSError:
        status = 1
        sys.exit(1)
sys.exit(os.waitstatus_to_exitcode(status))
