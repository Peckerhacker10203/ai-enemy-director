#!/usr/bin/env bash
# Downloads the files listed in downloads/NAME.txt into a new directory and checks each one against its SHA-256.
# usage: download.sh NAME DIRECTORY
set -euo pipefail

fail() { echo "download.sh: $*" >&2; exit 1; }

here=$(cd "$(dirname "$0")" && pwd)
list="$here/downloads/${1:?usage: download.sh NAME DIRECTORY}.txt"
dest=${2:?usage: download.sh NAME DIRECTORY}
[ -f "$list" ] || fail "there is no $list."
[ ! -e "$dest" ] || fail "$dest exists already."
mkdir -p "$dest"
cd "$dest"

while read -r sha256 url; do
    case $sha256 in ''|'#'*) continue ;; esac
    file=${url##*/}
    curl -sSfL --proto =https --proto-redir =https --retry 3 -o "$file" "$url"
    echo "$sha256  $file" | sha256sum -c -
done < "$list"
