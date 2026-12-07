#!/bin/bash
# usage: RUNNER_TOKEN=<registration token> RUNNER_NAME=<mac name> ./setup-mac.sh
# Runs on a Revyl Mac. Registers it as a self-hosted GitHub Actions runner for the
# fork and starts the runner as a launchd service, so it comes back after a restart.
# Safe to rerun: it re-registers the runner under the same name.
set -euo pipefail
: "${RUNNER_TOKEN:?set RUNNER_TOKEN to a registration token}" "${RUNNER_NAME:?set RUNNER_NAME}"
# `revyl computer exec` sets HOME to the workspace; launchd only loads agents from the real home.
HOME=$(dscl . -read "/Users/$(id -un)" NFSHomeDirectory | awk '{print $2}')
export HOME
REPO_URL=https://github.com/williazz/opentelemetry-swift
# revyl-mac is what main's fix(fork) runner patch asks for. macos-latest lets branches
# without that patch, such as items cut from upstream main, run here too.
LABELS=${RUNNER_LABELS:-revyl-mac,macos-latest}
DIR="$HOME/actions-runner"

# The workflows pick the first device of the newest runtime that has devices. GitHub's
# macos-26 image tops out at iOS 26.5; iOS 27 rejects the integration suite's
# content-available-only push ("Notification has no user visible content",
# UNErrorDomain 1401). Deleting the iOS 27 devices makes iOS 26.5 the newest.
xcrun simctl shutdown all >/dev/null 2>&1 || true
for runtime in $(xcrun simctl list runtimes -j | jq -r '.runtimes[] | select(.platform == "iOS" and (.version | startswith("27"))) | .identifier'); do
  for udid in $(xcrun simctl list devices -j | jq -r --arg rt "$runtime" '.devices[$rt][]?.udid'); do
    xcrun simctl delete "$udid"
  done
done

brew list xcbeautify >/dev/null 2>&1 || brew install xcbeautify

mkdir -p "$DIR"
cd "$DIR"
if [ ! -x ./config.sh ]; then
  version=$(curl -fsSL https://api.github.com/repos/actions/runner/releases/latest | jq -r .tag_name | sed 's/^v//')
  curl -fsSL -o runner.tgz "https://github.com/actions/runner/releases/download/v$version/actions-runner-osx-arm64-$version.tar.gz"
  tar xzf runner.tgz
  rm runner.tgz
fi
if [ -f .runner ]; then
  ./svc.sh stop >/dev/null 2>&1 || true
  ./svc.sh uninstall >/dev/null 2>&1 || true
  ./config.sh remove --token "$RUNNER_TOKEN" || rm -f .runner .credentials .credentials_rsaparams
fi
./config.sh --unattended --replace --url "$REPO_URL" --token "$RUNNER_TOKEN" \
  --name "$RUNNER_NAME" --labels "$LABELS" --work _work
./svc.sh install
./svc.sh start
./svc.sh status | tail -3
