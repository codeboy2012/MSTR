#!/bin/bash
# MSTR one-line installer.
#   Setup Assistant (as root):  curl -L github.com/codeboy2012/MSTR/raw/main/i | bash
#   On a Mac (admin account):   curl -L github.com/codeboy2012/MSTR/raw/main/i | sudo bash
# Downloads the repo to a temp dir, then runs install.sh with the mode question
# (system-wide or this account only) and the usual choices. stdin is moved back
# to the terminal so the questions can read your answers.
url=https://github.com/codeboy2012/MSTR/archive/refs/heads/main.tar.gz
d=/tmp/mstr.$$
fail() {
    echo "MSTR: could not download or unpack the installer from $url" >&2
    echo "MSTR: check the network connection, then run the command again." >&2
    exit 1
}
mkdir -p "$d" || fail
set -o pipefail
curl -Ls "$url" | tar xz -C "$d" || fail
[[ -f "$d/MSTR-main/install.sh" ]] || fail
exec bash "$d/MSTR-main/install.sh" --ask-mode </dev/tty
