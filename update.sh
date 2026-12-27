#!/bin/bash
# MSTR safe updater.
#
# Run from a clone, as the account that owns it -- not with sudo:
#
#     bash update.sh
#
# update.sh fetches release tags from origin and selects the newest vX.Y.Z
# tag (or --tag=). Before the clone moves or root runs anything, the release
# must pass one of two checks:
#
#   1. A signed tag verifies with a key you trust: your GPG keyring, your Git
#      gpg.ssh.allowedSignersFile, --signers=FILE, or the default SSH allowed
#      signers file at ~/.config/mstr/release-signers. A key file inside the
# clone is not used automatically; --signers=FILE must point at it on purpose.
#   2. The release tarball's SHA-256 matches the hash you pass with
#      --sha256=HEX (from the release notes). The unpacked tarball tree must
#      also equal the fetched tag's commit tree.
#
# If the check passes, update.sh fast-forwards the clean clone to that tree and
# runs `sudo bash install.sh --no-pull` (or uninstall.sh with --uninstall).
# It never pulls main, never checks out an unverified tag, and never runs code
# from the network as root before the check passes.
#
#     bash update.sh --check
#     bash update.sh --tag=vX.Y.Z --sha256=<hash from the release notes>
#     bash update.sh --uninstall
#     bash update.sh -- --scope=all
#
# Exit codes: 0 = updated/verified/nothing to do, 1 = failed or refused,
# 2 = usage error or run as root.

set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REMOTE="${MSTR_UPDATE_REMOTE:-origin}"
RELEASE_BASE="${MSTR_RELEASE_BASE:-https://github.com/codeboy2012/MSTR/archive/refs/tags}"

tag=""
want_sha=""
tarball=""
signers="${MSTR_RELEASE_SIGNERS:-}"
signers_set=0
check_only=0
run_after=1
runner="install.sh"
extra=()

say() { printf 'update: %s\n' "$*"; }
die() { printf 'update: error: %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
usage: bash update.sh [options] [-- install.sh options]

Run from an MSTR clone as your normal account, not with sudo. It verifies a
release, fast-forwards the clone to it, then runs install.sh with sudo.

  --tag=vX.Y.Z     update to this release tag (default: newest release tag)
  --sha256=HEX     expected SHA-256 of the release tarball (for an unsigned
                   tag; from the release notes)
  --tarball=FILE   use a local release tarball instead of downloading it
  --signers=FILE   SSH allowed-signers file for signed tags
                   (default: ~/.config/mstr/release-signers, or your Git/GPG
                   keyring)
  --check          verify the release and print the plan; change nothing
  --uninstall      run uninstall.sh after the update instead of install.sh
  --no-run         update the clone only; do not run install.sh
  --               pass the remaining options to install.sh/uninstall.sh
  -h, --help       show this help, then exit

A key file inside the clone is not used automatically. An unsigned tag needs
--sha256=HEX; a signed tag with a trusted key needs no hash. The release and
the clean working tree are checked before the clone moves or root runs anything.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --tag=*) tag=${1#--tag=} ;;
        --sha256=*) want_sha=${1#--sha256=} ;;
        --tarball=*) tarball=${1#--tarball=} ;;
        --signers=*) signers=${1#--signers=}; signers_set=1 ;;
        --check) check_only=1 ;;
        --uninstall) runner="uninstall.sh" ;;
        --no-run) run_after=0 ;;
        --) shift; extra=("$@"); break ;;
        *)
            printf 'update: error: unknown option: %s\n' "$1" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

if [[ "$(id -u)" -eq 0 ]]; then
    printf 'update: error: run this as your normal account, not with sudo\n' >&2
    printf '        update.sh verifies the release, then calls sudo for %s\n' "$runner" >&2
    exit 2
fi

if [[ -n "$signers" ]]; then
    if [[ ! -r "$signers" ]]; then
        die "cannot read allowed-signers file: $signers"
    fi
elif [[ -r "${XDG_CONFIG_HOME:-$HOME/.config}/mstr/release-signers" ]]; then
    signers="${XDG_CONFIG_HOME:-$HOME/.config}/mstr/release-signers"
    signers_set=1
fi

if [[ -n "$tag" ]]; then
    if [[ ! "$tag" =~ ^v[0-9]+(\.[0-9]+)+([-+][A-Za-z0-9.-]+)?$ ]]; then
        die "invalid tag name: $tag (expected vX.Y.Z)"
    fi
fi

if [[ -n "$tarball" && ! -r "$tarball" ]]; then
    die "cannot read tarball: $tarball"
fi

if ! git -c safe.directory="$SRC_DIR" -C "$SRC_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    die "$SRC_DIR is not a git clone"
fi

tmp="$(mktemp -d "${TMPDIR:-/tmp}/mstr-update.XXXXXX")" || die "could not create a temp dir"
cleanup_refs() {
    git -c safe.directory="$SRC_DIR" -c core.hooksPath=/dev/null -C "$SRC_DIR" \
        for-each-ref --format='delete %(refname)' refs/mstr-update/tags 2>/dev/null \
        | git -c safe.directory="$SRC_DIR" -c core.hooksPath=/dev/null -C "$SRC_DIR" \
            update-ref --stdin >/dev/null 2>&1 || true
}
trap 'rm -rf "$tmp"; cleanup_refs' EXIT

g() {
    GIT_TERMINAL_PROMPT=0 git -c safe.directory="$SRC_DIR" -c core.hooksPath=/dev/null -C "$SRC_DIR" "$@"
}

say "fetching release tags from $REMOTE"
if ! g fetch --no-tags --quiet "$REMOTE" '+refs/tags/v*:refs/mstr-update/tags/v*' </dev/null >/dev/null 2>&1; then
    die "could not fetch release tags from $REMOTE"
fi

if [[ -z "$tag" ]]; then
    tag=$(g for-each-ref --count=1 --sort=-v:refname --format='%(refname:lstrip=3)' refs/mstr-update/tags)
    [[ -n "$tag" ]] || die "no vX.Y.Z release tags found in $REMOTE"
    if [[ ! "$tag" =~ ^v[0-9]+(\.[0-9]+)+([-+][A-Za-z0-9.-]+)?$ ]]; then
        die "newest tag is not a release tag: $tag"
    fi
fi

tag_ref="refs/mstr-update/tags/$tag"
g rev-parse --verify "$tag_ref" >/dev/null 2>&1 || die "release tag $tag not found in $REMOTE"
target=$(g rev-parse --verify "${tag_ref}^{commit}" 2>/dev/null) || die "tag $tag does not point to a commit"
head_commit=$(g rev-parse --verify HEAD 2>/dev/null) || die "clone has no HEAD commit"
head_short=$(g rev-parse --short HEAD)
target_short=$(g rev-parse --short "$target")

if [[ "$head_commit" == "$target" ]]; then
    relation=equal
elif g merge-base --is-ancestor HEAD "$target"; then
    relation=behind
elif g merge-base --is-ancestor "$target" HEAD; then
    relation=ahead
else
    relation=diverged
fi

if [[ "$relation" == ahead ]]; then
    say "this clone is ahead of release $tag ($target_short)."
    say "nothing to update, and update.sh will not run unreleased commits as root."
    exit 0
fi
if [[ "$relation" == diverged ]]; then
    die "clone has local commits that are not in release $tag; reconcile the clone yourself"
fi
# The verified content is the commit tree, but install.sh reads the working
# tree. Require a clean tree for equal and behind clones: tracked changes,
# untracked files and ignored extras could otherwise reach root. Only Finder's
# .DS_Store is tolerated, because it is junk and no installer glob reads it.
tree_is_clean() {
    local dirty ignored f
    dirty=$(g status --porcelain --untracked-files=all 2>/dev/null) || return 1
    [[ -z "$dirty" ]] || return 1
    ignored=$(g ls-files --others --ignored --exclude-standard 2>/dev/null) || return 1
    while IFS= read -r f; do
        case "$f" in
            ""|*.DS_Store) continue ;;
            *) return 1 ;;
        esac
    done <<<"$ignored"
    return 0
}

if [[ "$relation" == equal || "$relation" == behind ]]; then
    if ! tree_is_clean; then
        die "clone has local or untracked files; commit, stash or remove them before updating"
    fi
fi

say "release $tag is $head_short -> $target_short"

# --- verify the release -----------------------------------------------------
verified=""
if g cat-file -p "$tag_ref" 2>/dev/null | grep -qE '^-----BEGIN (PGP|SSH) SIGNATURE-----$'; then
    verify_args=(-c safe.directory="$SRC_DIR" -c core.hooksPath=/dev/null)
    if [[ -n "$signers" ]]; then
        verify_args+=(-c "gpg.ssh.allowedSignersFile=$signers")
    fi
    if GIT_TERMINAL_PROMPT=0 git "${verify_args[@]}" -C "$SRC_DIR" verify-tag "$tag_ref" >/dev/null 2>&1; then
        verified=signed
        say "tag signature verified"
    else
        say "tag $tag is signed, but no trusted key verified it"
        if [[ "$signers_set" -eq 1 ]]; then
            say "check the key in $signers"
        fi
    fi
else
    say "tag $tag has no signature"
fi

if [[ -z "$verified" ]]; then
    if [[ -z "$want_sha" ]]; then
        if [[ "$signers_set" -eq 1 ]]; then
            die "tag $tag is not verified by a trusted signing key; pass --sha256=<hash from release notes>, or check the allowed-signers file"
        fi
        die "tag $tag is not verified by a trusted signing key; pass --sha256=<hash from release notes>, or trust the signing key (GPG keyring, --signers=FILE, or ~/.config/mstr/release-signers)"
    fi
    expected=$(printf '%s' "$want_sha" | tr 'A-F' 'a-f')
    if [[ ! "$expected" =~ ^[0-9a-f]{64}$ ]]; then
        die "invalid SHA-256: $expected"
    fi

    if [[ -n "$tarball" ]]; then
        src="$tarball"
        say "checking local tarball $src"
    else
        src="$tmp/$tag.tar.gz"
        url="$RELEASE_BASE/$tag.tar.gz"
        say "downloading $url"
        curl -fsSL "$url" -o "$src" </dev/null || die "could not download $url"
    fi
    actual=$(shasum -a 256 "$src" | awk '{print $1}')
    if [[ "$actual" != "$expected" ]]; then
        die "SHA-256 mismatch for $tag: got $actual, expected $expected"
    fi
    say "tarball SHA-256 matches the supplied SHA-256"

    extract="$tmp/extract"
    mkdir -p "$extract"
    tar xzf "$src" -C "$extract" >/dev/null 2>&1 || die "could not unpack the release tarball"
    root=""
    roots=0
    for d in "$extract"/MSTR-*; do
        if [[ -d "$d" && -f "$d/install.sh" ]]; then
            root="$d"
            roots=$((roots + 1))
        fi
    done
    if [[ "$roots" -ne 1 ]]; then
        die "release tarball does not contain one MSTR folder"
    fi
    tree_dir="$tmp/tree.git"
    mkdir -p "$tree_dir"
    tree_flags=(-c safe.directory="$root" -c core.hooksPath=/dev/null -c core.excludesFile=/dev/null -c core.attributesFile=/dev/null -c core.autocrlf=false -c core.fileMode=true)
    if ! GIT_DIR="$tree_dir" GIT_WORK_TREE="$root" git "${tree_flags[@]}" init -q >/dev/null 2>&1 \
       || ! (cd "$root" && GIT_DIR="$tree_dir" GIT_WORK_TREE="$root" git "${tree_flags[@]}" add -f -A -- . >/dev/null 2>&1); then
        die "could not read the release tarball tree"
    fi
    got_tree=$(GIT_DIR="$tree_dir" GIT_WORK_TREE="$root" git "${tree_flags[@]}" write-tree 2>/dev/null) \
        || die "could not hash the release tarball tree"
    want_tree=$(g rev-parse --verify "${target}^{tree}" 2>/dev/null) \
        || die "could not read the tree for tag $tag"
    if [[ "$got_tree" != "$want_tree" ]]; then
        die "release tarball content does not match tag $tag (expected tree $want_tree, got $got_tree)"
    fi
    say "tarball content matches tag $tag"
    verified=checksum
fi

if [[ "$check_only" -eq 1 ]]; then
    if [[ "$relation" == behind ]]; then
        say "$tag verified ($verified); clone would move $head_short -> $target_short"
    else
        say "$tag verified ($verified); clone is already at $target_short"
    fi
    say "check only; nothing changed and $runner was not run"
    exit 0
fi

# --- move the clone to the verified tree, then run root only on it ----------
if [[ "$relation" == behind ]]; then
    say "fast-forwarding clone $head_short -> $target_short"
    if ! g merge --ff-only --quiet "$target" >/dev/null 2>&1; then
        die "could not fast-forward the clone to verified release $tag"
    fi
    now=$(g rev-parse HEAD 2>/dev/null) || die "could not read the new HEAD"
    if [[ "$now" != "$target" ]]; then
        die "clone did not move to verified commit $target"
    fi
fi

# Check again immediately before sudo: a dirty tree at the verified commit
# must never run local code as root.
if ! tree_is_clean; then
    die "clone has local or untracked files; refusing to run $runner"
fi

if [[ "$run_after" -eq 0 ]]; then
    say "clone is at verified release $tag ($target_short); not running $runner (--no-run)"
    exit 0
fi

if [[ ! -f "$SRC_DIR/$runner" ]]; then
    die "$runner is missing from the verified release"
fi
if ! command -v sudo >/dev/null 2>&1; then
    die "sudo is not installed; run: sudo /bin/bash $SRC_DIR/$runner --no-pull"
fi

rc=0
if [[ "${#extra[@]}" -gt 0 ]]; then
    sudo /bin/bash "$SRC_DIR/$runner" --no-pull "${extra[@]}" || rc=$?
else
    sudo /bin/bash "$SRC_DIR/$runner" --no-pull || rc=$?
fi
exit "$rc"
