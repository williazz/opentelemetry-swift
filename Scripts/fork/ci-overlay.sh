#!/usr/bin/env bash
# usage: GH_TOKEN=... ci-overlay.sh <source ref> [workflow file...]
# Runs fork CI for a branch that doesn't carry the fork's CI patches. It commits the
# runnerfix and xcode27fix patches on top of <source ref>, pushes the result to
# dev/ci/<source ref>, and dispatches the workflows there (default: Build and Test and
# Integration Tests). The source branch is left alone.
#
# Why: upstream's workflows ask for runs-on: macos-latest. GitHub can hand such a job to
# its hosted pool even while the fork's runner Macs sit idle, and cancels it after 15
# minutes ("not acquired by Runner of type hosted") when hosted macOS capacity runs out.
# runnerfix asks for revyl-mac, which only the runner Macs have.
# Run it from a clone of the fork whose origin is williazz/opentelemetry-swift.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
src=$1; shift
workflows=("$@"); [ ${#workflows[@]} -gt 0 ] || workflows=(BuildAndTest.yml IntegrationTests.yml)
branch=dev/ci/${src#origin/}
git fetch -q origin
base=$(git rev-parse --verify "origin/${src#origin/}^{commit}" 2>/dev/null || git rev-parse --verify "$src^{commit}")
work=$(mktemp -d)
trap 'git worktree remove --force "$work" >/dev/null 2>&1; rm -rf "$work"' EXIT
git worktree add -q --detach "$work" "$base"
for patch in runnerfix xcode27fix; do
  (cd "$work" && git apply --3way --index "$HERE/patches/$patch.patch" && git commit -q -F "$HERE/patches/$patch.msg")
done
sha=$(git -C "$work" rev-parse HEAD)
old=$(git ls-remote origin "refs/heads/$branch" | cut -f1)
git push -q --force-with-lease="$branch:$old" origin "$sha:refs/heads/$branch"
for w in "${workflows[@]}"; do
  gh workflow run "$w" -R github.com/williazz/opentelemetry-swift --ref "$branch"
done
echo "$branch $sha (on ${base:0:8})"
