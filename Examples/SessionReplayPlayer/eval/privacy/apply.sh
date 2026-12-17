#!/usr/bin/env bash
# Checks out the fork at <sdk-revision> into <app-dir> for the Replay Lab build: HackerNewsDemo
# references the SDK as the local package ../.., so the checkout builds the demo against the
# SDK at that commit. Safe to rerun: an existing checkout is reused.
#
#   ./apply.sh <app-dir> <sdk-revision>
set -euo pipefail

app_dir="${1:?usage: apply.sh <app-dir> <sdk-revision>}"
sdk_revision="${2:?usage: apply.sh <app-dir> <sdk-revision>}"
[[ "$sdk_revision" =~ ^[0-9a-f]{40}$ ]] || { echo "sdk revision must be a full 40-character SHA" >&2; exit 2; }

if [[ ! -d "$app_dir/.git" ]]; then
  git clone --filter=blob:none --no-checkout https://github.com/williazz/opentelemetry-swift.git "$app_dir"
fi
cd "$app_dir"
if [[ "$(git rev-parse HEAD 2>/dev/null)" != "$sdk_revision" ]]; then
  git fetch --quiet origin "$sdk_revision"
  git checkout --quiet --force --detach "$sdk_revision"
fi
test -f Examples/HackerNewsDemo/HackerNewsDemo/ReplayLab.swift || { echo "no Replay Lab at $sdk_revision" >&2; exit 1; }
echo "Replay Lab (HackerNewsDemo) with OpenTelemetry Swift $sdk_revision in $app_dir"
