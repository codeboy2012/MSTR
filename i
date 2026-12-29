#!/bin/bash
# MSTR one-line installer.
#   Setup Assistant (as root):  curl -L github.com/codeboy2012/MSTR/raw/main/i | bash
#   On a Mac (admin account):   curl -L github.com/codeboy2012/MSTR/raw/main/i | sudo bash
# Downloads one fixed release tarball, checks its SHA-256, unpacks it to a temp
# dir, then runs install.sh with the menu (Mac or iPhone/iPad profile) and the
# mode question (system-wide or this account only). stdin is moved back to the
# terminal so the questions can read your answers. The temp dir is removed on
# exit; the output is kept in /tmp/mstr-install.log (open it with Console).
#
# No network in Setup Assistant? Download the tarball on another Mac, copy it
# over on a USB stick, then run:
#   bash i /path/to/v1.11.0.tar.gz
tag=v1.11.0
url="https://github.com/codeboy2012/MSTR/archive/refs/tags/$tag.tar.gz"
sha="ba692fa089c6f86223529a9fad53962cf8f08f851b0518e6c0f33bdf36b5fe5b"
log="${MSTR_LOG:-/tmp/mstr-install.log}"

local_src=""
d=$(mktemp -d "${TMPDIR:-/tmp}/mstr.XXXXXX") || {
    echo "MSTR: could not create a temp dir" >&2
    exit 1
}
trap 'rm -rf "$d"' EXIT

fail() {
    echo "MSTR: $1" >&2
    if [[ -n "$local_src" ]]; then
        echo "MSTR: file: $local_src" >&2
    else
        echo "MSTR: download URL: $url" >&2
        echo "MSTR: with no network, download that file on another Mac, copy it over," >&2
        echo "MSTR: and run: bash i /path/to/$tag.tar.gz" >&2
    fi
    exit 1
}

if [[ -n "${1:-}" && -f "${1:-}" ]]; then
    local_src="$1"
    shift
    src="$local_src"
else
    src="$d/$tag.tar.gz"
    curl -fsSL "$url" -o "$src" || fail "could not download the installer"
    [[ -n "$sha" ]] || fail "this i has no SHA-256 pin for $tag; use a pinned release or pass a local tarball"
    actual=$(shasum -a 256 "$src" | awk '{print $1}')
    [[ "$actual" == "$sha" ]] || fail "downloaded file does not match the expected SHA-256"
fi
tar xzf "$src" -C "$d" || fail "could not unpack the installer"
installer=""
for f in "$d"/MSTR-*/install.sh; do
    if [[ -f "$f" ]]; then installer="$f"; break; fi
done
[[ -n "$installer" ]] || fail "the archive has no MSTR install.sh"

set -o pipefail
# stdin is the pipe (curl | bash), so the questions read the terminal. With no
# terminal at all (a cron job, a closed session) fall back to /dev/null so the
# installer takes its non-interactive path instead of failing to open the tty.
if { : </dev/tty; } 2>/dev/null; then input=/dev/tty; else input=/dev/null; fi
bash "$installer" --ask-mode "$@" <"$input" 2>&1 | tee "$log"
rc=${PIPESTATUS[0]}
if [[ "$rc" -ne 0 ]]; then
    echo "MSTR: the installer stopped (exit $rc). Log: $log" >&2
fi
exit "$rc"
