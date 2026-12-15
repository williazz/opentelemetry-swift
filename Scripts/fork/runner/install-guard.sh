#!/bin/bash
# usage: ./install-guard.sh
# Installs disk-guard.sh as the runner's job-started and job-completed hooks and restarts
# the runner service so it reads them. Drain the runner first.
set -euo pipefail
HOME=$(dscl . -read "/Users/$(id -un)" NFSHomeDirectory | awk '{print $2}')
export HOME
DIR="$HOME/actions-runner"
install -m 755 "$(dirname "$0")/disk-guard.sh" "$DIR/disk-guard.sh"
ln -sf disk-guard.sh "$DIR/job-started.sh"
ln -sf disk-guard.sh "$DIR/job-completed.sh"
cd "$DIR"
touch .env
grep -v '^ACTIONS_RUNNER_HOOK_JOB_' .env > .env.new || true
printf 'ACTIONS_RUNNER_HOOK_JOB_STARTED=%s\nACTIONS_RUNNER_HOOK_JOB_COMPLETED=%s\n' \
  "$DIR/job-started.sh" "$DIR/job-completed.sh" >> .env.new
mv .env.new .env
./svc.sh stop >/dev/null 2>&1 || true
s=$(./svc.sh start 2>&1)
grep -qE "^[0-9]+ " <<<"$s" || { echo "runner service not started: $s" >&2; exit 1; }
./disk-guard.sh clean
