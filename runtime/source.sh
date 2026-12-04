#!/usr/bin/env bash
# Fetches the pinned llama.cpp source into a new directory, applies the patches of this folder and checks the result.
# usage: source.sh DIRECTORY
set -euo pipefail

fail() { echo "source.sh: $*" >&2; exit 1; }

here=$(cd "$(dirname "$0")" && pwd)
. "$here/source.env"

dest=${1:?usage: source.sh DIRECTORY}
[ ! -e "$dest" ] || fail "$dest exists already."

# Nothing of the user's Git configuration may change the result.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_COMMITTER_NAME="Enemy Director runtime" GIT_COMMITTER_EMAIL="runtime@localhost"

git init -q --template= "$dest"
git -C "$dest" config core.autocrlf false
git -C "$dest" config core.longpaths true
git -C "$dest" fetch -q --depth 1 "$LLAMA_REPOSITORY" "$LLAMA_COMMIT"
[ "$(git -C "$dest" rev-parse FETCH_HEAD)" = "$LLAMA_COMMIT" ] || fail "the server sent another commit than $LLAMA_COMMIT."
git -C "$dest" checkout -q --detach FETCH_HEAD
git -C "$dest" am -q --committer-date-is-author-date "$here"/patches/*.patch

tree=$(git -C "$dest" rev-parse 'HEAD^{tree}')
[ "$tree" = "$PATCHED_TREE" ] || fail "the patched source is $tree, expected $PATCHED_TREE."
[ -z "$(git -C "$dest" status --porcelain)" ] || fail "the files on the disk are not the patched source."
echo "llama.cpp $LLAMA_TAG with $(git -C "$dest" rev-list --count "$LLAMA_COMMIT"..HEAD) patches, tree $tree"
