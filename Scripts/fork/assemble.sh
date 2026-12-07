#!/usr/bin/env bash
# usage: CAND=<fork clone> Scripts/fork/assemble.sh
# Resets $CAND to upstream main and rebuilds the fork's patch stack on it. See README.md.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
cd "${CAND:?set CAND to a fork clone whose remotes are origin (the fork) and upstream}"
git fetch -q --prune origin
git fetch -q upstream main
items=$(mktemp)
python3 "$HERE/items.py" "$HERE/stack.tsv" > "$items"
git reset -q --hard upstream/main
while IFS=$'\t' read -r kind a b c d; do
  case $kind in
    item) "$HERE/squash.sh" "$a" "$b" "$c" "$d" ;;
    patch)
      git apply --index "$HERE/patches/$a.patch"
      git commit -q -F "$HERE/patches/$a.msg"
      echo "OK $(git log -1 --format='%h %s')" ;;
  esac
done < "$items"
rm -f "$items"
test -z "$(git status --porcelain --untracked-files=no)"
if git grep -nE '^(<{7}|>{7})( |$)' HEAD; then
  echo "conflict markers left in the stack" >&2
  exit 1
fi
echo "CLEAN $(git rev-parse HEAD)"
