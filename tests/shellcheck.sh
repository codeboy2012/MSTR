#!/bin/bash
#
# ShellCheck for every script MSTR ships, against bash (macOS /bin/bash is 3.2,
# which is what the scripts run under). Skips -- exit 0 -- when ShellCheck is
# not installed; tests/run.sh reports that as skipped, not passed.
#
#     brew install shellcheck && tests/shellcheck.sh

set -uo pipefail

cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1

if ! command -v shellcheck >/dev/null 2>&1; then
    echo "SKIP shellcheck is not installed (brew install shellcheck)"
    exit 0
fi

shellcheck -s bash -S warning \
    install.sh uninstall.sh update.sh i lib/mstr-paths.sh lib/disable-screentime.sh \
    lib/disable-screentime-login.sh lib/mstr-ios.sh bin/mstr \
    tests/release_check.sh tests/release_sandbox.sh
