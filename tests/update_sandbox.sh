#!/bin/bash
#
# Verified-update sandbox -- no root, no network, no real clone changed.
#
# Builds a local upstream repo with an unsigned release, a signed release and
# a newer unsigned release, then drives update.sh against fresh clones.

set -uo pipefail

SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0
ok()  { printf '  ok    %s\n' "$1"; pass=$((pass + 1)); }
bad() { printf '  FAIL  %s\n' "$1"; fail=$((fail + 1)); }

RUN_TMP="$TMP/run"
mkdir -p "$RUN_TMP" "$TMP/home"
export TMPDIR="$RUN_TMP"

UP="$TMP/upstream"
git init -q "$UP"
git -C "$UP" config user.name "MSTR Test"
git -C "$UP" config user.email "release@example.com"
git -C "$UP" config commit.gpgsign false
git -C "$UP" config tag.gpgsign false
mkdir -p "$UP/lib"
cp "$SRC/update.sh" "$UP/update.sh"
chmod +x "$UP/update.sh"
printf '#!/bin/bash\nexit 0\n' > "$UP/install.sh"
printf '#!/bin/bash\nexit 0\n' > "$UP/uninstall.sh"
printf '.DS_Store\n' > "$UP/.gitignore"
printf 'base\n' > "$UP/release.txt"
ssh-keygen -q -t ed25519 -N '' -C mstr-test -f "$TMP/release_key"
printf 'release@example.com %s\n' "$(cat "$TMP/release_key.pub")" > "$TMP/allowed"
# A tracked signers file in the clone must not be used automatically.
cp "$TMP/allowed" "$UP/release-signers"
git -C "$UP" add -A
git -C "$UP" commit -qm "v1.0.0"
git -C "$UP" tag -a v1.0.0 -m "v1.0.0"

# v1.1.0: signed with the SSH key (no GPG needed).
printf 'signed\n' > "$UP/release.txt"
printf 'signed\n' > "$UP/lib/signed.txt"
git -C "$UP" add -A
git -C "$UP" commit -qm "v1.1.0"
git -C "$UP" -c gpg.format=ssh -c user.signingkey="$TMP/release_key" \
    tag -s v1.1.0 -m "v1.1.0"

# v1.2.0: unsigned, so it needs an explicit checksum.
printf 'newer\n' > "$UP/lib/newer.txt"
printf 'newer\n' > "$UP/release.txt"
git -C "$UP" add -A
git -C "$UP" commit -qm "v1.2.0"
git -C "$UP" tag -a v1.2.0 -m "v1.2.0"

TARS="$TMP/tar"
mkdir -p "$TARS"
git -C "$UP" archive --format=tar.gz --prefix=MSTR-1.2.0/ v1.2.0 -o "$TARS/v1.2.0.tar.gz"
SHA120=$(shasum -a 256 "$TARS/v1.2.0.tar.gz" | awk '{print $1}')

# A tarball that has the right SHA-256 for its own content but different tree
# contents from the tag it claims to be.
mkdir -p "$TMP/bad"
tar xzf "$TARS/v1.2.0.tar.gz" -C "$TMP/bad"
printf 'extra\n' > "$TMP/bad/MSTR-1.2.0/extra.txt"
tar czf "$TARS/bad.tar.gz" -C "$TMP/bad" MSTR-1.2.0
SHA_BAD=$(shasum -a 256 "$TARS/bad.tar.gz" | awk '{print $1}')

BASE=$(git -C "$UP" rev-parse 'v1.0.0^{commit}')
SIGNED=$(git -C "$UP" rev-parse 'v1.1.0^{commit}')
NEWER=$(git -C "$UP" rev-parse 'v1.2.0^{commit}')

new_clone() {   # name
    local d="$TMP/clone-$1"
    rm -rf "$d"
    git clone -q --no-checkout "$UP" "$d"
    git -C "$d" checkout -q -B main v1.0.0
    printf '%s\n' "$d"
}

RC=0
OUT=""
run_update() {   # clone args...
    local d="$1"
    shift
    env -u MSTR_RELEASE_SIGNERS HOME="$TMP/home" \
        /bin/bash "$d/update.sh" "$@" >"$TMP/out" 2>&1
    RC=$?
    OUT=$(cat "$TMP/out")
}

refs_clean() {
    [[ -z "$(git -C "$1" for-each-ref refs/mstr-update 2>/dev/null)" ]]
}

# --- basics -----------------------------------------------------------------
bash "$SRC/update.sh" --help >"$TMP/help" 2>&1
if [[ $? -eq 0 ]] && grep -q 'usage: bash update.sh' "$TMP/help" \
   && grep -q -- '--sha256=HEX' "$TMP/help" && grep -q -- '--signers=FILE' "$TMP/help"; then
    ok "update.sh --help prints usage and trust options"
else
    bad "update.sh --help failed"
fi

if grep -qE 'git[^#]*\bpull\b|pull_once|checking for updates' "$SRC/install.sh" "$SRC/uninstall.sh"; then
    bad "install.sh or uninstall.sh still pulls or checks for updates"
else
    ok "install.sh and uninstall.sh never pull or check for updates"
fi
if grep -q 'bash update.sh --tag=' "$SRC/install.sh" \
   && ! grep -q 'git -C .*fetch --tags && git -C' "$SRC/install.sh"; then
    ok "install.sh --ref points to verified update.sh, not manual fetch/checkout"
else
    bad "install.sh --ref still suggests an unverified fetch/checkout"
fi
if ! grep -q 'pinned_sha' "$SRC/update.sh"; then
    ok "update.sh has no built-in checksum table that a tag cannot carry"
else
    bad "update.sh still has a built-in checksum table"
fi

mkdir -p "$TMP/rootbin"
cat > "$TMP/rootbin/id" <<'STUB'
#!/bin/bash
if [[ "${1:-}" == "-u" ]]; then echo 0; else exec /usr/bin/id "$@"; fi
STUB
chmod +x "$TMP/rootbin/id"
out=$(env PATH="$TMP/rootbin:$PATH" HOME="$TMP/home" /bin/bash "$SRC/update.sh" --check 2>&1)
rc=$?
if [[ "$rc" -eq 2 ]] && grep -q 'not with sudo' <<<"$out"; then
    ok "update.sh refuses to run as root"
else
    bad "update.sh root refusal failed (exit $rc): $out"
fi

# --- unsigned newer tag: no checksum -> refuse ------------------------------
d=$(new_clone default)
run_update "$d" --no-run
if [[ "$RC" -eq 1 ]] && grep -q 'v1.2.0' <<<"$OUT" \
   && grep -q 'not verified by a trusted signing key' <<<"$OUT" \
   && grep -q -- '--sha256=<hash from release notes>' <<<"$OUT"; then
    ok "newest unsigned tag without a checksum is refused"
else
    bad "unsigned tag refusal wrong (exit $RC): $OUT"
fi
[[ "$(git -C "$d" rev-parse HEAD)" == "$BASE" ]] && ok "refused update leaves HEAD alone" \
    || bad "refused update moved HEAD"
refs_clean "$d" && ok "temporary update refs are removed after failure" \
    || bad "temporary update refs left behind"

# --- wrong checksum ---------------------------------------------------------
d=$(new_clone badsha)
run_update "$d" --tag=v1.2.0 --sha256=0000000000000000000000000000000000000000000000000000000000000000 \
    --tarball="$TARS/v1.2.0.tar.gz" --no-run
if [[ "$RC" -eq 1 ]] && grep -q 'SHA-256 mismatch' <<<"$OUT"; then
    ok "wrong checksum is refused"
else
    bad "wrong checksum not refused (exit $RC): $OUT"
fi
[[ "$(git -C "$d" rev-parse HEAD)" == "$BASE" ]] && ok "checksum failure leaves HEAD alone" \
    || bad "checksum failure moved HEAD"

# --- right checksum, wrong tree --------------------------------------------
d=$(new_clone badtree)
run_update "$d" --tag=v1.2.0 --sha256="$SHA_BAD" --tarball="$TARS/bad.tar.gz" --no-run
if [[ "$RC" -eq 1 ]] && grep -q 'does not match tag v1.2.0' <<<"$OUT"; then
    ok "checksummed tarball with a different tree is refused"
else
    bad "tree mismatch not refused (exit $RC): $OUT"
fi
[[ "$(git -C "$d" rev-parse HEAD)" == "$BASE" ]] && ok "tree mismatch leaves HEAD alone" \
    || bad "tree mismatch moved HEAD"

# --- checksum success and --check -------------------------------------------
d=$(new_clone checksum)
run_update "$d" --tag=v1.2.0 --sha256="$SHA120" --tarball="$TARS/v1.2.0.tar.gz" --no-run
if [[ "$RC" -eq 0 ]] && grep -q 'SHA-256 matches' <<<"$OUT" \
   && grep -q 'tarball content matches tag v1.2.0' <<<"$OUT" \
   && grep -q 'not running install.sh' <<<"$OUT"; then
    ok "matching checksum and tree updates the clone"
else
    bad "checksum update failed (exit $RC): $OUT"
fi
[[ "$(git -C "$d" rev-parse HEAD)" == "$NEWER" ]] && ok "clone fast-forwards to the verified tag" \
    || bad "clone did not move to the verified tag"
[[ -f "$d/lib/newer.txt" ]] && ok "verified release files are checked out" \
    || bad "verified release files missing"
refs_clean "$d" && ok "temporary update refs are removed after success" \
    || bad "temporary update refs left after success"

# The newest unsigned tag verifies with --sha256 and no --tag.
d=$(new_clone newestsha)
run_update "$d" --sha256="$SHA120" --tarball="$TARS/v1.2.0.tar.gz" --no-run
if [[ "$RC" -eq 0 ]] && grep -q 'SHA-256 matches' <<<"$OUT" \
   && grep -q 'tarball content matches tag v1.2.0' <<<"$OUT" \
   && [[ "$(git -C "$d" rev-parse HEAD)" == "$NEWER" ]]; then
    ok "newest unsigned tag verifies with --sha256 from the release notes"
else
    bad "newest unsigned tag with --sha256 failed (exit $RC): $OUT"
fi

# The download path (curl) with a local file:// release URL.
d=$(new_clone download)
env -u MSTR_RELEASE_SIGNERS HOME="$TMP/home" MSTR_RELEASE_BASE="file://$TARS" \
    /bin/bash "$d/update.sh" --tag=v1.2.0 --sha256="$SHA120" --no-run >"$TMP/out" 2>&1
RC=$?
OUT=$(cat "$TMP/out")
if [[ "$RC" -eq 0 ]] && grep -q 'downloading file://' <<<"$OUT" \
   && [[ "$(git -C "$d" rev-parse HEAD)" == "$NEWER" ]]; then
    ok "checksum download path verifies and updates"
else
    bad "download path failed (exit $RC): $OUT"
fi

d=$(new_clone downloadbad)
env -u MSTR_RELEASE_SIGNERS HOME="$TMP/home" MSTR_RELEASE_BASE="file://$TMP/missing" \
    /bin/bash "$d/update.sh" --tag=v1.2.0 --sha256="$SHA120" --no-run >"$TMP/out" 2>&1
RC=$?
OUT=$(cat "$TMP/out")
if [[ "$RC" -eq 1 ]] && grep -q 'could not download' <<<"$OUT" \
   && [[ "$(git -C "$d" rev-parse HEAD)" == "$BASE" ]]; then
    ok "failed download is refused before any change"
else
    bad "failed download handling wrong (exit $RC): $OUT"
fi

d=$(new_clone check)
run_update "$d" --tag=v1.2.0 --sha256="$SHA120" --tarball="$TARS/v1.2.0.tar.gz" --check
if [[ "$RC" -eq 0 ]] && grep -q 'would move' <<<"$OUT" \
   && grep -q 'nothing changed' <<<"$OUT"; then
    ok "update.sh --check verifies without changing the clone"
else
    bad "--check failed (exit $RC): $OUT"
fi
[[ "$(git -C "$d" rev-parse HEAD)" == "$BASE" && ! -f "$d/lib/newer.txt" ]] \
    && ok "--check left HEAD and files alone" || bad "--check changed the clone"

# --- signed tag, trusted and untrusted --------------------------------------
d=$(new_clone signed)
run_update "$d" --tag=v1.1.0 --signers="$TMP/allowed" --no-run
if [[ "$RC" -eq 0 ]] && grep -q 'tag signature verified' <<<"$OUT" \
   && [[ "$(git -C "$d" rev-parse HEAD)" == "$SIGNED" ]]; then
    ok "signed tag with a trusted allowed-signers file updates"
else
    bad "trusted signed tag failed (exit $RC): $OUT"
fi

mkdir -p "$TMP/home/.config/mstr"
cp "$TMP/allowed" "$TMP/home/.config/mstr/release-signers"
d=$(new_clone homesigners)
run_update "$d" --tag=v1.1.0 --no-run
if [[ "$RC" -eq 0 ]] && grep -q 'tag signature verified' <<<"$OUT" \
   && [[ "$(git -C "$d" rev-parse HEAD)" == "$SIGNED" ]]; then
    ok "signed tag with ~/.config/mstr/release-signers updates"
else
    bad "default allowed-signers path failed (exit $RC): $OUT"
fi
rm -f "$TMP/home/.config/mstr/release-signers"

d=$(new_clone untrusted)
run_update "$d" --tag=v1.1.0 --no-run
if [[ "$RC" -eq 1 ]] && grep -q 'no trusted key verified it' <<<"$OUT" \
   && [[ "$(git -C "$d" rev-parse HEAD)" == "$BASE" ]]; then
    ok "signed tag without a trusted key is refused"
else
    bad "untrusted signed tag not refused (exit $RC): $OUT"
fi
if grep -q 'no trusted key verified it' <<<"$OUT" \
   && [[ "$(git -C "$d" rev-parse HEAD)" == "$BASE" ]]; then
    ok "a tracked signers file inside the clone is not used automatically"
else
    bad "clone-local signers file was used automatically"
fi

mkdir -p "$TMP/fakebin"
cat > "$TMP/fakebin/sudo" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "${MSTR_TEST_SUDO_LOG:?}"
exit 0
STUB
chmod +x "$TMP/fakebin/sudo"

# --- local, untracked and ignored files --------------------------------------
d=$(new_clone dirty)
printf 'mine\n' >> "$d/release.txt"
run_update "$d" --tag=v1.2.0 --sha256="$SHA120" --tarball="$TARS/v1.2.0.tar.gz" --no-run
if [[ "$RC" -eq 1 ]] && grep -q 'local or untracked files' <<<"$OUT" \
   && [[ "$(git -C "$d" rev-parse HEAD)" == "$BASE" ]] \
   && grep -q 'mine' "$d/release.txt"; then
    ok "dirty clone is refused before any change"
else
    bad "dirty clone handling wrong (exit $RC): $OUT"
fi

d=$(new_clone dirty-equal)
git -C "$d" checkout -q -B main v1.2.0
printf '#!/bin/bash\nprintf ran > "%s/marker"\n' "$TMP" > "$d/install.sh"
: > "$TMP/sudo.log"
env -u MSTR_RELEASE_SIGNERS HOME="$TMP/home" PATH="$TMP/fakebin:$PATH" \
    MSTR_TEST_SUDO_LOG="$TMP/sudo.log" \
    /bin/bash "$d/update.sh" --tag=v1.2.0 --sha256="$SHA120" \
        --tarball="$TARS/v1.2.0.tar.gz" >"$TMP/out" 2>&1
rc=$?
if [[ "$rc" -eq 1 ]] && grep -q 'local or untracked files' <<<"$(cat "$TMP/out")" \
   && [[ ! -e "$TMP/marker" && ! -s "$TMP/sudo.log" ]]; then
    ok "dirty clone already at the verified tag cannot run modified code"
else
    bad "dirty equal clone ran local code or was not refused (exit $rc): $(cat "$TMP/out")"
fi

d=$(new_clone untracked)
mkdir -p "$d/patches"
printf 'evil\n' > "$d/patches/99-evil.patch"
run_update "$d" --tag=v1.2.0 --sha256="$SHA120" --tarball="$TARS/v1.2.0.tar.gz" --no-run
if [[ "$RC" -eq 1 ]] && grep -q 'local or untracked files' <<<"$OUT" \
   && [[ "$(git -C "$d" rev-parse HEAD)" == "$BASE" ]] \
   && [[ -f "$d/patches/99-evil.patch" ]]; then
    ok "untracked patch file blocks the update"
else
    bad "untracked patch handling wrong (exit $RC): $OUT"
fi

d=$(new_clone ignored)
mkdir -p "$d/patches" "$d/.git/info"
printf 'patches/99-ignored.patch\n' >> "$d/.git/info/exclude"
printf 'evil\n' > "$d/patches/99-ignored.patch"
run_update "$d" --tag=v1.2.0 --sha256="$SHA120" --tarball="$TARS/v1.2.0.tar.gz" --no-run
if [[ "$RC" -eq 1 ]] && grep -q 'local or untracked files' <<<"$OUT" \
   && [[ "$(git -C "$d" rev-parse HEAD)" == "$BASE" ]]; then
    ok "ignored extra file blocks the update"
else
    bad "ignored extra file handling wrong (exit $RC): $OUT"
fi

d=$(new_clone dsstore)
printf 'junk\n' > "$d/.DS_Store"
run_update "$d" --tag=v1.2.0 --sha256="$SHA120" --tarball="$TARS/v1.2.0.tar.gz" --no-run
if [[ "$RC" -eq 0 ]] && [[ "$(git -C "$d" rev-parse HEAD)" == "$NEWER" ]]; then
    ok "Finder .DS_Store does not block a clean update"
else
    bad ".DS_Store blocked an update (exit $RC): $OUT"
fi

# --- clone ahead of the newest tag ------------------------------------------
d=$(new_clone ahead)
git -C "$d" checkout -q -B main v1.2.0
printf 'local\n' > "$d/local.txt"
git -C "$d" add local.txt
git -C "$d" commit -qm "local commit"
AHEAD=$(git -C "$d" rev-parse HEAD)
run_update "$d" --no-run
if [[ "$RC" -eq 0 ]] && grep -q 'ahead of release v1.2.0' <<<"$OUT" \
   && grep -q 'will not run unreleased commits as root' <<<"$OUT"; then
    ok "clone ahead of the newest release is not downgraded or run"
else
    bad "ahead clone handling wrong (exit $RC): $OUT"
fi
[[ "$(git -C "$d" rev-parse HEAD)" == "$AHEAD" ]] && ok "ahead clone keeps its commit" \
    || bad "ahead clone HEAD changed"

# --- after verification: run installer or uninstaller as sudo ---------------
d=$(new_clone runinstall)
: > "$TMP/sudo.log"
env -u MSTR_RELEASE_SIGNERS HOME="$TMP/home" PATH="$TMP/fakebin:$PATH" \
    MSTR_TEST_SUDO_LOG="$TMP/sudo.log" \
    /bin/bash "$d/update.sh" --tag=v1.2.0 --sha256="$SHA120" \
        --tarball="$TARS/v1.2.0.tar.gz" -- --scope=all >"$TMP/out" 2>&1
rc=$?
if [[ "$rc" -eq 0 ]] && grep -q "/install.sh --no-pull --scope=all" "$TMP/sudo.log" \
   && [[ "$(git -C "$d" rev-parse HEAD)" == "$NEWER" ]]; then
    ok "verified update runs install.sh with sudo and passes --no-pull and options"
else
    bad "installer handoff failed (exit $rc): $(cat "$TMP/out") sudo=$(cat "$TMP/sudo.log" 2>/dev/null)"
fi

d=$(new_clone rununinstall)
: > "$TMP/sudo.log"
env -u MSTR_RELEASE_SIGNERS HOME="$TMP/home" PATH="$TMP/fakebin:$PATH" \
    MSTR_TEST_SUDO_LOG="$TMP/sudo.log" \
    /bin/bash "$d/update.sh" --uninstall --tag=v1.2.0 --sha256="$SHA120" \
        --tarball="$TARS/v1.2.0.tar.gz" >"$TMP/out" 2>&1
rc=$?
if [[ "$rc" -eq 0 ]] && grep -q "/uninstall.sh --no-pull" "$TMP/sudo.log" \
   && [[ "$(git -C "$d" rev-parse HEAD)" == "$NEWER" ]]; then
    ok "verified update can run uninstall.sh with sudo"
else
    bad "uninstaller handoff failed (exit $rc): $(cat "$TMP/out") sudo=$(cat "$TMP/sudo.log" 2>/dev/null)"
fi

# --- cleanup ----------------------------------------------------------------
leftover=$(ls -A "$RUN_TMP" 2>/dev/null | tr '\n' ' ')
if [[ -z "$leftover" ]]; then
    ok "no temporary updater files are left behind"
else
    bad "temporary updater files left behind: $leftover"
fi

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
