#!/usr/bin/env bash
# usage: squash.sh <title> <source> <resolver|-> <ref>[^<base ref>][,<fold ref>:<resolver|->...]
# Squashes the refs onto HEAD as one commit. Run from the fork clone.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
title=$1 source=$2 resolver=$3
IFS=, read -r -a refs <<< "$4"

ref=${refs[0]%%^*} onto=
[[ ${refs[0]} == *^* ]] && onto=${refs[0]#*^}
if [ ${#refs[@]} -gt 1 ]; then
  start=$(git rev-parse HEAD)
  git checkout -q --detach "$ref"
  for extra in "${refs[@]:1}"; do
    fold=${extra%%:*} fold_resolver=${extra#*:}
    if ! git merge -q --no-ff --no-edit "$fold" > /dev/null 2>&1; then
      [ "$fold_resolver" != "$extra" ] && [ "$fold_resolver" != - ] || { echo "conflict folding $fold, with no resolver" >&2; exit 1; }
      fold_note=$(python3 "$HERE/resolve.py" "$fold_resolver")
      git add -u
      [ -z "$(git diff --name-only --diff-filter=U)" ] || { echo "resolver $fold_resolver left conflicts" >&2; exit 1; }
      git commit -q --no-edit
    fi
  done
  ref=$(git rev-parse HEAD)
  git checkout -q --detach "$start"
fi

if [ -n "$onto" ]; then base=$(git merge-base "$onto" "$ref"); else base=$(git merge-base upstream/main "$ref"); fi
msg=$(mktemp)
{
  echo "$title"; echo
  echo "Source: $source."; echo
  echo "Squashes:"
  git log --reverse --no-merges --format='- %h %s' "$base..$ref"
  if [ -n "${fold_note:-}" ]; then echo; echo "$fold_note"; fi
} > "$msg"

if [ -n "$onto" ]; then
  squashed() { git diff --binary "$base" "$ref" | git apply --3way --index > /dev/null 2>&1; }
else
  squashed() { git merge -q --squash --no-commit "$ref" > /dev/null 2>&1; }
fi
if ! squashed; then
  if [ "$resolver" = - ]; then
    echo "conflict squashing $title, with no resolver:" >&2
    git diff --name-only --diff-filter=U >&2
    exit 1
  fi
  { echo; python3 "$HERE/resolve.py" "$resolver"; } >> "$msg"
  git add -u
  if [ -n "$(git diff --name-only --diff-filter=U)" ]; then
    echo "resolver $resolver left conflicts:" >&2
    git diff --name-only --diff-filter=U >&2
    exit 1
  fi
fi
git commit -q -F "$msg"
rm -f "$msg"
echo "OK $(git log -1 --format='%h %s')"
