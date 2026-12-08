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
set -euo pipefail
REPO=williazz/opentelemetry-swift
LABEL=purpose=otel-swift-fork-ci
RENEW_HOURS=${RENEW_HOURS:-3}
FLOOR_GB=${FLOOR_GB:-20}

macs=$(revyl computer list --persistent --label "$LABEL" --json |
  jq -r '.computers[] | [.computer_id, .name, .state] | @tsv')
runners=$(gh api --hostname github.com "repos/$REPO/actions/runners?per_page=100" |
  jq -r '.runners[] | [.name, .status, .busy, .id] | @tsv')
now=$(date -u +%s)

while IFS=$'\t' read -r -u 3 id name state; do
  [ -n "$id" ] || continue
  read -r status busy rid < <(awk -F'\t' -v n="$name" '$1 == n { print $2, $3, $4 }' <<<"$runners") || true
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
        free=$(revyl computer exec "$id" --timeout 2m -- /bin/bash -lc \
          'df -g /System/Volumes/Data | awk "NR == 2 { print \$4 }"' 2>/dev/null | grep -E '^[0-9]+$' | tail -1) || true
        echo "$name: running, runner online, busy=$busy, $((left / 3600)) h left, ${free:-?} GB free"
        if [ "$busy" = false ] && [ -n "$free" ] && [ "$free" -lt "$FLOOR_GB" ]; then
          echo "$name: under $FLOOR_GB GB free; draining it and clearing build output"
          for l in revyl-mac macos-latest; do
            gh api --hostname github.com -X DELETE "repos/$REPO/actions/runners/$rid/labels/$l" >/dev/null || true
          done
          if [ "$(gh api --hostname github.com "repos/$REPO/actions/runners/$rid" --jq .busy)" = false ]; then
            revyl computer exec "$id" --timeout 10m -- /bin/bash -lc \
              '/Users/$(id -un)/actions-runner/disk-guard.sh clean' | grep 'GB free' || echo "$name: clean failed"
          fi
          gh api --hostname github.com -X POST "repos/$REPO/actions/runners/$rid/labels" \
            -f 'labels[]=revyl-mac' -f 'labels[]=macos-latest' >/dev/null || echo "$name: label restore failed"
        fi
      fi ;;
    stopped*)
      echo "$name: $state; starting"
      revyl computer start "$id" --timeout 72h >/dev/null || echo "$name: start failed; the next run retries" ;;
    *)
      echo "$name: $state" ;;
  esac
done 3<<<"$macs"
