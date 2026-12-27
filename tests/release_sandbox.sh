#!/bin/bash
#
# Release-check sandbox -- builds a tiny tagged repo with a known tarball, then
# checks that release_check.sh passes and fails on each disagreement.

set -uo pipefail

SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
CHECK="$SRC/tests/release_check.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0
ok()  { printf '  ok    %s\n' "$1"; pass=$((pass + 1)); }
bad() { printf '  FAIL  %s\n' "$1"; fail=$((fail + 1)); }

VERSION=9.9.9
TAG="v$VERSION"

REL="$TMP/repo"
git init -q "$REL"
MAIN_BRANCH=$(git -C "$REL" symbolic-ref --short HEAD)
git -C "$REL" config user.name "MSTR Test"
git -C "$REL" config user.email "release@example.com"
git -C "$REL" config commit.gpgsign false
git -C "$REL" config tag.gpgsign false

printf '#!/bin/bash\nVERSION="%s"\n' "$VERSION" > "$REL/install.sh"
printf '# Changelog\n\n## %s — 2026-12-27\n\n### Added\n\n- test\n' "$TAG" > "$REL/CHANGELOG.md"
printf 'tag=%s\nsha=""\n' "$TAG" > "$REL/i"
printf '#!/bin/bash\n' > "$REL/update.sh"
git -C "$REL" add -A
git -C "$REL" commit -qm "release $TAG"
git -C "$REL" tag -a "$TAG" -m "$TAG"

TARBALL="$TMP/$TAG.tar.gz"
git -C "$REL" archive --format=tar.gz --prefix="MSTR-${VERSION}/" "$TAG" -o "$TARBALL"
SHA=$(shasum -a 256 "$TARBALL" | awk '{ print $1 }')

# The checksum pin lands after the tag, as in the real release flow.
printf 'tag=%s\nsha="%s"\n' "$TAG" "$SHA" > "$REL/i"
git -C "$REL" add -A
git -C "$REL" commit -qm "pin $TAG tarball"

RC=0
OUT=""
run_check() {   # repo [args...]
    local repo="$1"
    shift
    /bin/bash "$CHECK" --repo="$repo" --tarball="$TARBALL" "$@" >"$TMP/out" 2>&1
    RC=$?
    OUT=$(cat "$TMP/out")
}

copy_repo() {   # name
    local d="$TMP/$1"
    rm -rf "$d"
    cp -R "$REL" "$d"
    printf '%s\n' "$d"
}

run_check "$REL"
if [[ "$RC" -eq 0 ]] && grep -q "release check passed for $TAG" <<<"$OUT" \
   && grep -q 'i has a 64-hex SHA-256 pin' <<<"$OUT" \
   && grep -q 'release tarball SHA-256 matches i pin' <<<"$OUT" \
   && grep -q "release tarball content matches tag $TAG tree" <<<"$OUT"; then
    ok "consistent release metadata and tarball pass"
else
    bad "consistent fixture failed (exit $RC): $OUT"
fi

d=$(copy_repo version)
sed "s/^VERSION=.*/VERSION=\"9.9.10\"/" "$REL/install.sh" > "$d/install.sh"
run_check "$d"
if [[ "$RC" -eq 1 ]] && grep -q 'CHANGELOG top release' <<<"$OUT" \
   && grep -q "git tag v9.9.10 does not exist" <<<"$OUT"; then
    ok "VERSION / changelog / tag disagreement fails"
else
    bad "VERSION mismatch was not caught (exit $RC): $OUT"
fi

d=$(copy_repo changelog)
sed "s/^## $TAG /## v9.9.8 /" "$REL/CHANGELOG.md" > "$d/CHANGELOG.md"
run_check "$d"
if [[ "$RC" -eq 1 ]] && grep -q 'CHANGELOG top release' <<<"$OUT"; then
    ok "CHANGELOG heading disagreement fails"
else
    bad "CHANGELOG mismatch was not caught (exit $RC): $OUT"
fi

d=$(copy_repo unreleased)
printf '# Changelog\n\n## Unreleased\n\n## %s — 2026-12-27\n' "$TAG" > "$d/CHANGELOG.md"
run_check "$d"
if [[ "$RC" -eq 1 ]] && grep -q 'Unreleased' <<<"$OUT"; then
    ok "leftover Unreleased section fails"
else
    bad "Unreleased section was not caught (exit $RC): $OUT"
fi

d=$(copy_repo notag)
git -C "$d" tag -d "$TAG" >/dev/null
run_check "$d"
if [[ "$RC" -eq 1 ]] && grep -q "git tag $TAG does not exist" <<<"$OUT"; then
    ok "missing git tag fails"
else
    bad "missing tag was not caught (exit $RC): $OUT"
fi

d=$(copy_repo itag)
sed "s/^tag=.*/tag=v9.9.8/" "$REL/i" > "$d/i"
run_check "$d"
if [[ "$RC" -eq 1 ]] && grep -q "i pins tag 'v9.9.8', expected $TAG" <<<"$OUT"; then
    ok "i pinned tag disagreement fails"
else
    bad "i tag mismatch was not caught (exit $RC): $OUT"
fi

d=$(copy_repo isha)
sed "s/$SHA/0000000000000000000000000000000000000000000000000000000000000000/" \
    "$REL/i" > "$d/i"
run_check "$d"
if [[ "$RC" -eq 1 ]] && grep -q 'does not match i pin' <<<"$OUT"; then
    ok "i SHA-256 disagreement with the tarball fails"
else
    bad "i SHA mismatch was not caught (exit $RC): $OUT"
fi

TREE_TAR="$TMP/bad-tree.tar.gz"
mkdir -p "$TMP/badtree"
tar xzf "$TARBALL" -C "$TMP/badtree"
printf 'extra\n' > "$TMP/badtree/MSTR-$VERSION/extra.txt"
tar czf "$TREE_TAR" -C "$TMP/badtree" "MSTR-$VERSION"
TREE_SHA=$(shasum -a 256 "$TREE_TAR" | awk '{ print $1 }')
d=$(copy_repo tree)
sed "s/$SHA/$TREE_SHA/" "$REL/i" > "$d/i"
sed "s/$SHA/$TREE_SHA/" "$REL/update.sh" > "$d/update.sh"
run_check "$d" --tarball="$TREE_TAR"
if [[ "$RC" -eq 1 ]] && grep -q "does not match tag $TAG tree" <<<"$OUT"; then
    ok "tarball SHA-256 match with a different tree fails"
else
    bad "tree mismatch was not caught (exit $RC): $OUT"
fi

mkdir -p "$TMP/dl"
cp "$TARBALL" "$TMP/dl/$TAG.tar.gz"
/bin/bash "$CHECK" --repo="$REL" --tarball="" >"$TMP/out" 2>&1
rc=$?
if [[ "$rc" -eq 2 ]] && grep -q 'needs a file path' "$TMP/out"; then
    ok "empty --tarball is rejected"
else
    bad "empty --tarball returned $rc: $(cat "$TMP/out")"
fi
env MSTR_RELEASE_BASE="file://$TMP/dl" /bin/bash "$CHECK" --repo="$REL" >"$TMP/out" 2>&1
rc=$?
if [[ "$rc" -eq 0 ]]; then
    ok "download path with MSTR_RELEASE_BASE passes"
else
    bad "download path failed (exit $rc): $(cat "$TMP/out")"
fi
env MSTR_RELEASE_BASE="file://$TMP/missing" /bin/bash "$CHECK" --repo="$REL" >"$TMP/out" 2>&1
rc=$?
if [[ "$rc" -eq 1 ]] && grep -q 'could not download' "$TMP/out"; then
    ok "failed tarball download fails the check"
else
    bad "failed download was not caught (exit $rc): $(cat "$TMP/out")"
fi

d=$(copy_repo emptypin)
printf 'tag=%s\nsha=""\n' "$TAG" > "$d/i"
run_check "$d"
if [[ "$RC" -eq 1 ]] && grep -q "i pinned SHA-256 is '<empty>'" <<<"$OUT"; then
    ok "empty i SHA-256 pin fails"
else
    bad "empty i pin was not caught (exit $RC): $OUT"
fi

d=$(copy_repo duptag)
printf 'tag=v9.9.8\n' >> "$d/i"
run_check "$d"
if [[ "$RC" -eq 1 ]] && grep -q "i pins tag 'v9.9.8', expected $TAG" <<<"$OUT"; then
    ok "a later duplicate tag= line fails, as Bash uses the last one"
else
    bad "duplicate tag= was not caught (exit $RC): $OUT"
fi

d=$(copy_repo dupsha)
printf 'sha="%s"\n' "$(printf '0%.0s' $(seq 1 64))" >> "$d/i"
run_check "$d"
if [[ "$RC" -eq 1 ]] && grep -q 'does not match i pin' <<<"$OUT"; then
    ok "a later duplicate sha= line fails, as Bash uses the last one"
else
    bad "duplicate sha= was not caught (exit $RC): $OUT"
fi

d=$(copy_repo badversion)
sed 's/^VERSION=.*/VERSION="9.9"/' "$REL/install.sh" > "$d/install.sh"
run_check "$d"
if [[ "$RC" -eq 1 ]] && grep -q "install.sh VERSION is '9.9'" <<<"$OUT"; then
    ok "malformed VERSION fails"
else
    bad "malformed VERSION was not caught (exit $RC): $OUT"
fi

d=$(copy_repo tagversion)
git -C "$d" tag -d "$TAG" >/dev/null
printf '#!/bin/bash\nVERSION="9.9.8"\n' > "$d/install.sh"
git -C "$d" add install.sh
git -C "$d" commit -qm "tag points at wrong VERSION"
git -C "$d" tag -a "$TAG" -m "$TAG"
printf '#!/bin/bash\nVERSION="%s"\n' "$VERSION" > "$d/install.sh"
run_check "$d"
if [[ "$RC" -eq 1 ]] && grep -q "tag $TAG commit VERSION is '9.9.8'" <<<"$OUT"; then
    ok "tag commit with a different VERSION fails"
else
    bad "tag VERSION mismatch was not caught (exit $RC): $OUT"
fi

d=$(copy_repo notancestor)
git -C "$d" tag -d "$TAG" >/dev/null
git -C "$d" checkout -q --orphan otherbranch
git -C "$d" add -A
git -C "$d" commit -qm "unrelated history"
git -C "$d" tag -a "$TAG" -m "$TAG"
git -C "$d" checkout -q "$MAIN_BRANCH"
run_check "$d"
if [[ "$RC" -eq 1 ]] && grep -q "not an ancestor of HEAD" <<<"$OUT"; then
    ok "tag outside HEAD history fails"
else
    bad "tag outside HEAD history was not caught (exit $RC): $OUT"
fi

d=$(copy_repo tagitag)
git -C "$d" tag -d "$TAG" >/dev/null
printf 'tag=v9.9.8\nsha="%s"\n' "$SHA" > "$d/i"
git -C "$d" add i
git -C "$d" commit -qm "tag points at a different i tag"
git -C "$d" tag -a "$TAG" -m "$TAG"
cp "$REL/i" "$d/i"
run_check "$d"
if [[ "$RC" -eq 1 ]] && grep -q "tag $TAG commit i pins tag 'v9.9.8'" <<<"$OUT"; then
    ok "tag commit with a different i tag fails"
else
    bad "tag i tag mismatch was not caught (exit $RC): $OUT"
fi

d=$(copy_repo tagunreleased)
git -C "$d" tag -d "$TAG" >/dev/null
printf '\n## Unreleased\n' >> "$d/CHANGELOG.md"
git -C "$d" add CHANGELOG.md
git -C "$d" commit -qm "tag points at a changelog with Unreleased"
git -C "$d" tag -a "$TAG" -m "$TAG"
cp "$REL/CHANGELOG.md" "$d/CHANGELOG.md"
run_check "$d"
if [[ "$RC" -eq 1 ]] && grep -q "tag $TAG commit CHANGELOG still has an Unreleased section" <<<"$OUT"; then
    ok "tag commit with a lower Unreleased heading fails"
else
    bad "tag commit Unreleased heading was not caught (exit $RC): $OUT"
fi

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
