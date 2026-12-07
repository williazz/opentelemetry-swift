#!/bin/bash
# usage: REVYL_API_KEY=... GH_TOKEN=... ./keep-alive.sh
# Keeps the fork's runner Macs (Revyl persistent computers labelled
# purpose=otel-swift-fork-ci) up. Run it at least hourly. For each Mac:
# - stopped: start it for another 72 hours, the longest a run may last;
# - running, runner idle and the run ends within RENEW_HOURS: restart it now, so it
#   doesn't stop in the middle of a job;
# - running, runner offline: restart the runner service.
set -euo pipefail
REPO=williazz/opentelemetry-swift
LABEL=purpose=otel-swift-fork-ci
RENEW_HOURS=${RENEW_HOURS:-3}

macs=$(revyl computer list --persistent --label "$LABEL" --json |
  jq -r '.computers[] | [.computer_id, .name, .state] | @tsv')
runners=$(gh api --hostname github.com "repos/$REPO/actions/runners?per_page=100" |
  jq -r '.runners[] | [.name, .status, .busy] | @tsv')
now=$(date -u +%s)

while IFS=$'\t' read -r -u 3 id name state; do
  [ -n "$id" ] || continue
  read -r status busy < <(awk -F'\t' -v n="$name" '$1 == n { print $2, $3 }' <<<"$runners") || true
  case $state in
    running)
      ends=$(revyl computer get "$id" --json | jq -r '.expires_at')
      left=$(( $(date -u -d "$ends" +%s) - now ))
      if [ "$status" = online ] && [ "$busy" = false ] && [ "$left" -lt $((RENEW_HOURS * 3600)) ]; then
        echo "$name: idle and its run ends in $((left / 60)) min; restarting it"
        revyl computer stop "$id" --wait >/dev/null &&
          revyl computer start "$id" --timeout 72h --wait >/dev/null || echo "$name: restart failed"
      elif [ "$status" != online ]; then
        echo "$name: running, runner ${status:-unregistered}; starting the runner service"
        revyl computer exec "$id" --timeout 2m -- /bin/bash -lc \
          'cd /Users/$(id -un)/actions-runner && ./svc.sh start' >/dev/null || echo "$name: service start failed"
      else
        echo "$name: running, runner online, busy=$busy, $((left / 3600)) h left"
      fi ;;
    stopped*)
      echo "$name: $state; starting"
      revyl computer start "$id" --timeout 72h >/dev/null || echo "$name: start failed; the next run retries" ;;
    *)
      echo "$name: $state" ;;
  esac
done 3<<<"$macs"
