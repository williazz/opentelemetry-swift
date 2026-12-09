#!/bin/bash
# usage: REVYL_API_KEY=... GH_TOKEN=... ./keep-alive.sh
# Keeps the fork's runner Macs (Revyl persistent computers labelled
# purpose=otel-swift-fork-ci) up. Run it at least hourly. For each Mac:
# - stopped: start it for another 72 hours, the longest a run may last;
# - running, runner idle and the run ends within RENEW_HOURS: restart it now, so it
#   doesn't stop in the middle of a job;
# - running, runner offline: restart the runner service;
# - running, runner idle and under FLOOR_GB free: take its labels away, clear its build
#   output with disk-guard.sh, and give the labels back. disk-guard.sh also runs as the
#   runner's job hooks; this catches a disk that filled outside a job.
# A failure on one Mac is logged as "<name>: ... failed" and the sweep goes on to the next.
# It exits 1 after the sweep if any Mac is left without a running computer and an online
# runner, and 2 if it can't list the Macs or runners at all.
set -uo pipefail
REPO=williazz/opentelemetry-swift
LABEL=purpose=otel-swift-fork-ci
RENEW_HOURS=${RENEW_HOURS:-3}
FLOOR_GB=${FLOOR_GB:-20}

# Runs a revyl command, retrying refusals the Revyl API marks as temporary: the computer's
# owner or its evidence store isn't answering (owner_unavailable, evidence_unavailable,
# runtime_unavailable, authentication_unavailable). Other errors return at once.
revyl_retry() {
  local out rc attempt
  for attempt in 1 2 3; do
    out=$(revyl "$@" 2>&1); rc=$?
    if [ $rc -eq 0 ] || ! grep -qE 'owner_unavailable|evidence_unavailable|runtime_unavailable|authentication_unavailable' <<<"$out"; then
      printf '%s\n' "$out"; return $rc
    fi
    [ $attempt -lt 3 ] && sleep $((attempt * 10))
  done
  printf '%s\n' "$out"; return $rc
}
reason() { grep -oE 'refused: [a-z_]+|Error: .{0,120}' <<<"$1" | head -1; }

macs=$(revyl_retry computer list --persistent --label "$LABEL" --json) &&
  macs=$(jq -r '.computers[] | [.computer_id, .name, .state] | @tsv' <<<"$macs") ||
  { echo "listing the Macs failed: $(reason "$macs")"; exit 2; }
runners=$(gh api --hostname github.com "repos/$REPO/actions/runners?per_page=100" --jq '.runners[] | [.name, .status, .busy, .id] | @tsv') ||
  { echo "listing the runners failed"; exit 2; }
now=$(date -u +%s)
down=()

while IFS=$'\t' read -r -u 3 id name state; do
  [ -n "$id" ] || continue
  status= busy= rid=
  read -r status busy rid < <(awk -F'\t' -v n="$name" '$1 == n { print $2, $3, $4 }' <<<"$runners")
  case $state in
    running)
      if ! got=$(revyl_retry computer get "$id" --json) || ! ends=$(jq -er '.expires_at' <<<"$got"); then
        echo "$name: reading the computer failed ($(reason "$got")); skipping it"
        [ "$status" = online ] || down+=("$name")
        continue
      fi
      left=$(( $(date -u -d "$ends" +%s) - now ))
      if [ "$status" = online ] && [ "$busy" = false ] && [ "$left" -lt $((RENEW_HOURS * 3600)) ]; then
        echo "$name: idle and its run ends in $((left / 60)) min; restarting it"
        if ! out=$(revyl_retry computer stop "$id" --wait) || ! out=$(revyl_retry computer start "$id" --timeout 72h --wait); then
          echo "$name: restart failed ($(reason "$out"))"; down+=("$name")
        fi
      elif [ "$status" != online ]; then
        echo "$name: running, runner ${status:-unregistered}; starting the runner service"
        out=$(revyl_retry computer exec "$id" --timeout 2m -- /bin/bash -lc \
          'cd /Users/$(id -un)/actions-runner && ./svc.sh start') ||
          echo "$name: service start failed ($(reason "$out"))"
        down+=("$name")
      else
        free=$(revyl_retry computer exec "$id" --timeout 2m -- /bin/bash -lc \
          'df -g /System/Volumes/Data | awk "NR == 2 { print \$4 }"' | grep -E '^[0-9]+$' | tail -1)
        echo "$name: running, runner online, busy=$busy, $((left / 3600)) h left, ${free:-?} GB free"
        if [ "$busy" = false ] && [ -n "$free" ] && [ "$free" -lt "$FLOOR_GB" ]; then
          echo "$name: under $FLOOR_GB GB free; draining it and clearing build output"
          for l in revyl-mac macos-latest; do
            gh api --hostname github.com -X DELETE "repos/$REPO/actions/runners/$rid/labels/$l" >/dev/null 2>&1
          done
          if [ "$(gh api --hostname github.com "repos/$REPO/actions/runners/$rid" --jq .busy)" = false ]; then
            out=$(revyl_retry computer exec "$id" --timeout 10m -- /bin/bash -lc \
              '/Users/$(id -un)/actions-runner/disk-guard.sh clean')
            grep 'GB free' <<<"$out" || echo "$name: clean failed ($(reason "$out"))"
          fi
          gh api --hostname github.com -X POST "repos/$REPO/actions/runners/$rid/labels" \
            -f 'labels[]=revyl-mac' -f 'labels[]=macos-latest' >/dev/null || echo "$name: label restore failed"
        fi
      fi ;;
    stopped*)
      echo "$name: $state; starting"
      out=$(revyl_retry computer start "$id" --timeout 72h) ||
        echo "$name: start failed ($(reason "$out")); the next run retries"
      down+=("$name") ;;
    *)
      echo "$name: $state"
      down+=("$name") ;;
  esac
done 3<<<"$macs"

if [ ${#down[@]} -gt 0 ]; then
  echo "down after the sweep: ${down[*]}"
  exit 1
fi
echo "all $(grep -c . <<<"$macs") Macs running with runners online"
