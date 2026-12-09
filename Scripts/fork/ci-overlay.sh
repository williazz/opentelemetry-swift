#!/usr/bin/env bash
# usage: GH_TOKEN=... ci-overlay.sh <source ref> [workflow file...]
# Runs fork CI for a branch that doesn't carry the fork's CI patches. It commits the
# runnerfix, xcode27fix and tsanfix patches on top of <source ref>, pushes the result to
# dev/ci/<source ref>, and dispatches the workflows there (default: Build and Test and
# Integration Tests). The source branch is left alone.
#
# Why: upstream's workflows ask for runs-on: macos-latest. GitHub can hand such a job to
# its hosted pool even while the fork's runner Macs sit idle, and cancels it after 15
# minutes ("not acquired by Runner of type hosted") when hosted macOS capacity runs out.
# runnerfix asks for revyl-mac, which only the runner Macs have.
# Run it from any clone of the fork. It fetches from and pushes to github.com directly with
# GH_TOKEN, never through origin, which in Capy clones is a proxy that can't push here.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
src=$1; shift
workflows=("$@"); [ ${#workflows[@]} -gt 0 ] || workflows=(BuildAndTest.yml IntegrationTests.yml)
: "${GH_TOKEN:?set GH_TOKEN to a token that can push to williazz/opentelemetry-swift}"
# The user name keeps Capy's url.<git.capy.ai>.insteadOf rewrite of https://github.com/ from matching.
URL=https://x-access-token@github.com/williazz/opentelemetry-swift.git
auth=$(printf 'x-access-token:%s' "$GH_TOKEN" | base64 | tr -d '\n')
export GIT_TERMINAL_PROMPT=0
gh_git() { git -c credential.helper= -c "http.https://github.com/.extraheader=AUTHORIZATION: basic $auth" "$@"; }
src=${src#origin/}
branch=dev/ci/$src
if gh_git fetch -q "$URL" "refs/heads/$src" 2>/dev/null; then
  base=$(git rev-parse --verify "FETCH_HEAD^{commit}")
else
  base=$(git rev-parse --verify "$src^{commit}" 2>/dev/null) ||
    { gh_git fetch -q "$URL" "$src" && base=$(git rev-parse --verify "FETCH_HEAD^{commit}"); }
fi
work=$(mktemp -d)
trap 'git worktree remove --force "$work" >/dev/null 2>&1; rm -rf "$work"' EXIT
git worktree add -q --detach "$work" "$base"
for patch in runnerfix xcode27fix tsanfix; do
  (cd "$work" && git apply --3way --index "$HERE/patches/$patch.patch" && git commit -q -F "$HERE/patches/$patch.msg")
done
sha=$(git -C "$work" rev-parse HEAD)
old=$(gh_git ls-remote "$URL" "refs/heads/$branch") ||
  { echo "can't reach williazz/opentelemetry-swift on github.com with GH_TOKEN; not dispatching CI" >&2; exit 1; }
old=$(cut -f1 <<<"$old")
if ! gh_git push -q --force-with-lease="refs/heads/$branch:$old" "$URL" "$sha:refs/heads/$branch"; then
  echo "push of $branch to github.com failed; not dispatching CI" >&2
  exit 1
fi
[ "$(gh_git ls-remote "$URL" "refs/heads/$branch" | cut -f1)" = "$sha" ] ||
  { echo "$branch on github.com is not $sha after the push; not dispatching CI" >&2; exit 1; }
for w in "${workflows[@]}"; do
  gh workflow run "$w" -R github.com/williazz/opentelemetry-swift --ref "$branch"
done
echo "$branch $sha (on ${base:0:8})"
