#!/bin/bash
#
# MSTR release consistency check.
#
# Fails when any of these disagree:
#   - VERSION in install.sh
#   - the top release heading in CHANGELOG.md
#   - the git tag vX.Y.Z (it must exist, be in HEAD history, and contain the
#     same VERSION, CHANGELOG heading and i tag, with no Unreleased section)
#   - i's pinned tag and SHA-256
#   - the release tarball SHA-256 and its tree compared with the tag commit
#
# The tarball is --tarball=FILE if given, or downloaded from GitHub for the tag.
# Read-only: nothing in the repo is changed.
#
# Exit codes: 0 = all agree, 1 = mismatch or unverifiable, 2 = usage error.

set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tarball="${MSTR_RELEASE_TARBALL:-}"
tarball_set=0
release_base="${MSTR_RELEASE_BASE:-https://github.com/codeboy2012/MSTR/archive/refs/tags}"

usage() {
    cat <<'EOF'
usage: bash tests/release_check.sh [--repo=DIR] [--tarball=FILE]

Checks that VERSION, the top CHANGELOG release heading, the git tag vX.Y.Z,
i's pinned tag and SHA-256, and the release tarball agree.

  --repo=DIR      repository to check (default: this clone)
  --tarball=FILE  local release tarball; without it, download the GitHub archive
                  for the tag (MSTR_RELEASE_BASE overrides the URL base)
  -h, --help      show this help, then exit
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --repo=*) REPO=${1#--repo=} ;;
        --tarball=*) tarball=${1#--tarball=}; tarball_set=1 ;;
        *)
            printf 'release check: unknown option: %s\n' "$1" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

if [[ "$tarball_set" -eq 1 && -z "$tarball" ]]; then
    printf 'release check: --tarball needs a file path\n' >&2
    exit 2
fi
if [[ ! -d "$REPO" ]]; then
    printf 'release check: repo not found: %s\n' "$REPO" >&2
    exit 2
fi
REPO="$(cd "$REPO" && pwd)"

TMP=""
cleanup() {
    if [[ -n "$TMP" ]]; then
        rm -rf "$TMP"
    fi
}
trap cleanup EXIT

bad=0
ok()   { printf '  ok    %s\n' "$1"; }
fail() { printf '  FAIL  %s\n' "$1"; bad=$((bad + 1)); }

for f in install.sh CHANGELOG.md i; do
    [[ -f "$REPO/$f" ]] || fail "missing $f"
done

version=""
if [[ -f "$REPO/install.sh" ]]; then
    # Read the last top-level assignment, as Bash does.
    version=$(awk -F'"' '/^VERSION="/ { v=$2 } END { print v }' "$REPO/install.sh")
fi
if [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    ok "install.sh VERSION is $version"
else
    fail "install.sh VERSION is '${version:-<missing>}' (expected X.Y.Z)"
fi
tag="v$version"

if [[ -f "$REPO/CHANGELOG.md" ]]; then
    heading=$(awk '/^## / { print; exit }' "$REPO/CHANGELOG.md")
    prefix="## $tag — "
    date_part="${heading#"$prefix"}"
    if [[ "$heading" == "$prefix"* && "$date_part" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
        ok "CHANGELOG top release is $tag ($date_part)"
    else
        fail "CHANGELOG top release is '$heading'; expected '## $tag — YYYY-MM-DD'"
    fi
    if grep -q '^## Unreleased$' "$REPO/CHANGELOG.md"; then
        fail "CHANGELOG still has an Unreleased section"
    else
        ok "CHANGELOG has no Unreleased section"
    fi
fi

i_tag=""
i_sha=""
if [[ -f "$REPO/i" ]]; then
    # Read the last assignment, as Bash does. Skip comments and handle quotes.
    i_tag=$(awk '
        /^[[:space:]]*#/ { next }
        /^[[:space:]]*tag=/ {
            v=$0; sub(/^[[:space:]]*tag=/, "", v)
            if (match(v, /^"[^"]*"/)) v=substr(v, 2, RLENGTH - 2)
            else sub(/[[:space:]].*$/, "", v)
            last=v
        }
        END { print last }
    ' "$REPO/i")
    i_sha=$(awk '
        /^[[:space:]]*#/ { next }
        /^[[:space:]]*sha=/ {
            v=$0; sub(/^[[:space:]]*sha=/, "", v)
            if (match(v, /^"[^"]*"/)) v=substr(v, 2, RLENGTH - 2)
            else sub(/[[:space:]].*$/, "", v)
            last=v
        }
        END { print last }
    ' "$REPO/i")
    if [[ "$i_tag" == "$tag" ]]; then
        ok "i pins tag $i_tag"
    else
        fail "i pins tag '${i_tag:-<missing>}', expected $tag"
    fi
    if [[ "$i_sha" =~ ^[0-9a-f]{64}$ ]]; then
        ok "i has a 64-hex SHA-256 pin"
    else
        fail "i pinned SHA-256 is '${i_sha:-<empty>}' (expected 64 lowercase hex)"
    fi
fi

have_tag=0
tag_commit=""
if command -v git >/dev/null 2>&1 \
   && git -c safe.directory="$REPO" -C "$REPO" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    if [[ -n "$version" ]] \
       && tag_commit=$(git -c safe.directory="$REPO" -C "$REPO" \
            rev-parse --verify "refs/tags/$tag^{commit}" 2>/dev/null); then
        have_tag=1
        ok "git tag $tag exists"
        if git -c safe.directory="$REPO" -C "$REPO" \
               merge-base --is-ancestor "$tag_commit" HEAD >/dev/null 2>&1; then
            ok "git tag $tag is in HEAD history"
        else
            fail "git tag $tag is not an ancestor of HEAD"
        fi
        tag_version=$(git -c safe.directory="$REPO" -C "$REPO" \
            show "$tag_commit:install.sh" 2>/dev/null \
            | awk -F'"' '/^VERSION="/ { v=$2 } END { print v }' \
            || true)
        if [[ "$tag_version" == "$version" ]]; then
            ok "tag commit VERSION is $version"
        else
            fail "tag $tag commit VERSION is '${tag_version:-<missing>}', expected $version"
        fi
        tag_changelog=$(git -c safe.directory="$REPO" -C "$REPO" \
            show "$tag_commit:CHANGELOG.md" 2>/dev/null || true)
        tag_heading=$(printf '%s\n' "$tag_changelog" \
            | awk '/^## / { if (!h) h=$0 } END { print h }')
        tag_prefix="## $tag — "
        tag_date="${tag_heading#"$tag_prefix"}"
        if [[ "$tag_heading" == "$tag_prefix"* && "$tag_date" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
            ok "tag commit CHANGELOG top is $tag"
        else
            fail "tag $tag commit CHANGELOG top is '${tag_heading:-<missing>}'"
        fi
        if printf '%s\n' "$tag_changelog" | grep -q '^## Unreleased$'; then
            fail "tag $tag commit CHANGELOG still has an Unreleased section"
        else
            ok "tag commit CHANGELOG has no Unreleased section"
        fi
        tag_i_tag=$(git -c safe.directory="$REPO" -C "$REPO" \
            show "$tag_commit:i" 2>/dev/null \
            | awk '
                /^[[:space:]]*#/ { next }
                /^[[:space:]]*tag=/ {
                    v=$0; sub(/^[[:space:]]*tag=/, "", v)
                    if (match(v, /^"[^"]*"/)) v=substr(v, 2, RLENGTH - 2)
                    else sub(/[[:space:]].*$/, "", v)
                    last=v
                }
                END { print last }
            ' || true)
        if [[ "$tag_i_tag" == "$tag" ]]; then
            ok "tag commit i pins tag $tag"
        else
            fail "tag $tag commit i pins tag '${tag_i_tag:-<missing>}', expected $tag"
        fi
    else
        fail "git tag $tag does not exist"
    fi
else
    fail "$REPO is not a git repository"
fi

if [[ "$have_tag" -eq 1 ]]; then
    src=""
    if [[ -n "$tarball" ]]; then
        if [[ -r "$tarball" ]]; then
            src="$tarball"
        else
            fail "cannot read tarball: $tarball"
        fi
    else
        TMP=$(mktemp -d "${TMPDIR:-/tmp}/mstr-release-check.XXXXXX") \
            || { fail "could not create a temp dir"; TMP=""; }
        if [[ -n "$TMP" ]]; then
            src="$TMP/$tag.tar.gz"
            url="$release_base/$tag.tar.gz"
            if ! curl -fsSL "$url" -o "$src" </dev/null 2>/dev/null; then
                fail "could not download $url (pass --tarball=FILE)"
                src=""
            fi
        fi
    fi
    if [[ -n "$src" ]]; then
        if [[ -z "$TMP" ]]; then
            TMP=$(mktemp -d "${TMPDIR:-/tmp}/mstr-release-check.XXXXXX") \
                || { fail "could not create a temp dir"; TMP=""; }
        fi
        if [[ -n "$TMP" ]]; then
            actual=$(shasum -a 256 "$src" | awk '{ print $1 }')
            if [[ "$actual" == "$i_sha" ]]; then
                ok "release tarball SHA-256 matches i pin"
            else
                fail "release tarball SHA-256 $actual does not match i pin '${i_sha:-<empty>}'"
            fi
            extract="$TMP/extract"
            mkdir -p "$extract"
            if ! tar xzf "$src" -C "$extract" >/dev/null 2>&1; then
                fail "could not unpack release tarball"
            else
                root=""
                roots=0
                for d in "$extract"/MSTR-*; do
                    if [[ -d "$d" && -f "$d/install.sh" ]]; then
                        root="$d"
                        roots=$((roots + 1))
                    fi
                done
                if [[ "$roots" -ne 1 ]]; then
                    fail "release tarball does not contain one MSTR folder"
                else
                    tree_dir="$TMP/tree.git"
                    mkdir -p "$tree_dir"
                    tree_flags=(-c safe.directory="$root" -c core.hooksPath=/dev/null \
                        -c core.excludesFile=/dev/null -c core.attributesFile=/dev/null \
                        -c core.autocrlf=false -c core.fileMode=true)
                    got_tree=""
                    if GIT_DIR="$tree_dir" GIT_WORK_TREE="$root" \
                           git "${tree_flags[@]}" init -q >/dev/null 2>&1 \
                       && (cd "$root" && GIT_DIR="$tree_dir" GIT_WORK_TREE="$root" \
                           git "${tree_flags[@]}" add -f -A -- . >/dev/null 2>&1); then
                        got_tree=$(GIT_DIR="$tree_dir" GIT_WORK_TREE="$root" \
                            git "${tree_flags[@]}" write-tree 2>/dev/null)
                    fi
                    want_tree=$(git -c safe.directory="$REPO" -C "$REPO" \
                        rev-parse --verify "${tag_commit}^{tree}" 2>/dev/null)
                    if [[ -n "$got_tree" && "$got_tree" == "$want_tree" ]]; then
                        ok "release tarball content matches tag $tag tree"
                    else
                        fail "release tarball content does not match tag $tag tree"
                    fi
                fi
            fi
        fi
    fi
else
    printf '  ..    release tarball check skipped: git tag %s is missing\n' "$tag"
fi

if [[ "$bad" -eq 0 ]]; then
    printf '\nrelease check passed for %s\n' "$tag"
    exit 0
fi
printf '\nrelease check failed for %s (%d problem(s))\n' "$tag" "$bad"
exit 1
