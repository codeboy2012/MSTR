#!/bin/bash
# MSTR one-line installer.
#   Setup Assistant (as root):  curl -L github.com/codeboy2012/MSTR/raw/main/i | bash
#   On a Mac (admin account):   curl -L github.com/codeboy2012/MSTR/raw/main/i | sudo bash
# Downloads the repo to a temp dir, then runs install.sh with the mode question
# (system-wide or this account only) and the usual choices. stdin is moved back
# to the terminal so the questions can read your answers.
d=/tmp/mstr.$$
mkdir -p "$d" || exit 1
curl -Ls https://github.com/codeboy2012/MSTR/archive/refs/heads/main.tar.gz | tar xz -C "$d" || exit 1
exec bash "$d/MSTR-main/install.sh" --ask-mode </dev/tty
