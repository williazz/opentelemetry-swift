#!/bin/bash
# usage: REVYL_API_KEY=... GH_TOKEN=... ./keep-alive.sh
# Keeps the fork's runner Macs (Revyl persistent computers labelled
# purpose=otel-swift-fork-ci) up. Run it every CADENCE_MIN minutes. It never waits on a
# start and never deletes a Mac, so a sweep ends in minutes and the next one picks up.
# 0. One sweep changes the Macs at a time, wherever it runs: it holds a lease, a commit on
#    the fork's LEASE_REF naming its holder and expiry, taken and extended only by
#    compare-and-swap (creating the ref, or fast-forwarding it). Before each change it
#    checks it still holds the lease for longer than that change can take. A sweep that
#    finds the lease held exits at once; one that ends hands it back. A change that times
#    out without an answer may still be running at Revyl, past the lease, so the sweep
#    fails closed: it makes no more changes and keeps the lease for AMBIGUOUS_HOLD_MIN,
#    and every sweep until then exits 2 naming that change.
# 1. Stopped Macs start first. A Mac whose save is still only on its Mac (durable=false)
#    can't start anywhere else until the save is copied off, so its start is deferred to a
#    later sweep; it is reported failed only once the copy has taken UPLOAD_ALERT_HOURS.
#    A Mac whose last start after its save failed (Revyl accepted it, then the boot or
#    restore failed) is reported failed and started again.
# 2. Running Macs: a runner GitHub reports offline gets its service restarted; an idle Mac
#    under FLOOR_GB free loses its labels while disk-guard.sh clears its build output.
# 3. Renewals. A run lasts at most 72 hours, so each Mac is stopped while idle before its
#    run ends and started by a later sweep. A Mac whose run ends before the next sweep is
#    stopped now. Otherwise at most one Mac is stopped early: the one ending soonest among
#    the runs that can't each get a sweep of their own RENEW_SLACK_HOURS before they end,
#    so expiries that cluster spread out a sweep apart. It waits while a Mac was stopped
#    within the last sweep interval or MAX_DOWN Macs are out of service. A Mac picked
#    while busy loses its labels instead, so no new job lands on it before the next
#    sweep; it gets them back once it is running with more than RENEW_SLACK_HOURS left.
# A failure on one Mac is logged as "<name>: ... failed" and the sweep goes on to the next.
# It exits 1 after the sweep if any Mac is down for a reason other than a planned renewal
# or a save still being copied, and 2 if it can't list the Macs or runners, or take or keep the lease.
set -uo pipefail
REPO=williazz/opentelemetry-swift
LABEL=purpose=otel-swift-fork-ci
LEASE_REF=${LEASE_REF:-heads/dev/keep-alive-lease}
LEASE_MIN=${LEASE_MIN:-30}
CLOCK_SKEW_S=${CLOCK_SKEW_S:-120}
AMBIGUOUS_HOLD_MIN=${AMBIGUOUS_HOLD_MIN:-120}
CADENCE_MIN=${CADENCE_MIN:-60}
RENEW_SLACK_HOURS=${RENEW_SLACK_HOURS:-3}
MAX_DOWN=${MAX_DOWN:-2}
UPLOAD_ALERT_HOURS=${UPLOAD_ALERT_HOURS:-3}
FLOOR_GB=${FLOOR_GB:-20}

gha() { timeout 60 gh api --hostname github.com "$@"; }
epoch() { date -u -d "$1" +%s; }
reason() { grep -oE 'refused: [a-z_]+|Error: .{0,120}' <<<"$1" | head -1 | grep . || echo "no answer"; }

# The lease: LEASE_REF points at a commit whose message reads "... until <epoch> ...".
holder="$(hostname)-$$-$RANDOM" lease_sha='' lease_until=0
lease_commit() { # parent-sha-or-empty until-epoch what; prints the new commit's sha
  local tree
  tree=$(jq -n --arg c "$holder $2 $3" '{tree: [{path: "LEASE", mode: "100644", type: "blob", content: $c}]}' |
    gha -X POST "repos/$REPO/git/trees" --input - --jq .sha) || return 1
  jq -n --arg m "keep-alive lease: $holder until $2 ($3)" --arg t "$tree" --arg p "$1" \
    '{message: $m, tree: $t, parents: (if $p == "" then [] else [$p] end)}' |
    gha -X POST "repos/$REPO/git/commits" --input - --jq .sha
}
lease_move() { # from-sha until what: fast-forwards LEASE_REF from from-sha, or fails if it moved
  local new
  new=$(lease_commit "$1" "$2" "$3") &&
    jq -n --arg s "$new" '{sha: $s, force: false}' |
    gha -X PATCH "repos/$REPO/git/refs/$LEASE_REF" --input - >/dev/null 2>&1 &&
    lease_sha=$new lease_until=$2
}
lease_take() { # 0 taken, 3 held by another sweep, 1 error
  local cur out until
  until=$(( $(date -u +%s) + LEASE_MIN * 60 ))
  if ! out=$(gha "repos/$REPO/git/ref/$LEASE_REF" --jq .object.sha 2>&1); then
    grep -q 'Not Found' <<<"$out" || return 1
    cur=$(lease_commit "" "$until" take) || return 1
    jq -n --arg r "refs/$LEASE_REF" --arg s "$cur" '{ref: $r, sha: $s}' |
      gha -X POST "repos/$REPO/git/refs" --input - >/dev/null 2>&1 || return 3
    lease_sha=$cur lease_until=$until; return 0
  fi
  cur=$out
  msg=$(gha "repos/$REPO/git/commits/$cur" --jq .message) || return 1
  held=$(sed -nE 's/.* until ([0-9]+) .*/\1/p' <<<"$msg")
  if [ -n "$held" ] && [ "$held" -gt $(( $(date -u +%s) - CLOCK_SKEW_S )) ]; then
    grep -q '(ambiguous: ' <<<"$msg" && return 4
    return 3
  fi
  lease_move "$cur" "$until" take || return 3
}
# Before a change that can take up to $1 seconds: hold the lease for longer than that.
fence() {
  local cur
  if [ $(( lease_until - $(date -u +%s) )) -lt $(( $1 + CLOCK_SKEW_S )) ]; then
    lease_move "$lease_sha" $(( $(date -u +%s) + LEASE_MIN * 60 )) extend ||
      { echo "the sweep failed to finish: it lost the keep-alive lease; the next sweep picks up"; exit 2; }
  fi
  cur=$(gha "repos/$REPO/git/ref/$LEASE_REF" --jq .object.sha) && [ "$cur" = "$lease_sha" ] ||
    { echo "the sweep failed to finish: it lost the keep-alive lease; the next sweep picks up"; exit 2; }
}
lease_give_back() { [ -n "$lease_sha" ] && lease_move "$lease_sha" "$(date -u +%s)" release; }
hold_after_ambiguous() { # verb computer-id
  local until=$(( $(date -u +%s) + AMBIGUOUS_HOLD_MIN * 60 ))
  trap - EXIT
  lease_move "$lease_sha" "$until" "ambiguous: $1" ||
    echo "keeping the keep-alive lease failed; the next sweep may act before the $1 settles"
  echo "the sweep failed closed: $1 got no answer in time and may still be running at Revyl; no more changes until $(date -u -d "@$until" +%FT%TZ)"
  exit 2
}

lease_take; case $? in
  0) trap lease_give_back EXIT ;;
  3) echo "another keep-alive sweep holds the lease; leaving the Macs to it"; exit 0 ;;
  4) echo "keep-alive is held until $(date -u -d "@$held" +%FT%TZ): a change failed to get an answer ($(sed -nE 's/.*\(ambiguous: (.*)\)$/\1/p' <<<"$msg")) and may still be running at Revyl"; exit 2 ;;
  *) echo "taking the keep-alive lease failed"; exit 2 ;;
esac

# Runs a revyl command for at most its first argument's seconds, retrying refusals the Revyl
# API marks as temporary: the computer's owner or its evidence store isn't answering
# (owner_unavailable, evidence_unavailable, runtime_unavailable, authentication_unavailable).
# Other errors return at once.
temporary() { grep -qE 'owner_unavailable|evidence_unavailable|runtime_unavailable|authentication_unavailable' <<<"$1"; }
revyl_retry() {
  local limit=$1 out rc attempt; shift
  for attempt in 1 2 3; do
    out=$(timeout "$limit" revyl "$@" 2>&1); rc=$?
    if [ $rc -eq 0 ] || ! temporary "$out"; then printf '%s\n' "$out"; return $rc; fi
    [ $attempt -lt 3 ] && sleep $((attempt * 10))
  done
  printf '%s\n' "$out"; return $rc
}
# revyl_retry for a command that changes a Mac, leaving its output in $out. Each attempt
# first checks the lease is held for longer than the attempt can take.
revyl_change() {
  local limit=$1 rc attempt; shift
  for attempt in 1 2 3; do
    fence "$limit"
    out=$(timeout "$limit" revyl "$@" 2>&1); rc=$?
    [ $rc -eq 124 ] && hold_after_ambiguous "$2 $3"
    if [ $rc -eq 0 ] || ! temporary "$out"; then return $rc; fi
    [ $attempt -lt 3 ] && sleep $((attempt * 10))
  done
  return $rc
}
# `revyl computer exec` sets HOME to the workspace, where svc.sh finds no launch agent and
# still exits 0, so the restart runs from the real home and fails unless the agent is running.
service_restart='export HOME=/Users/$(id -un); cd "$HOME/actions-runner" || exit 1
./svc.sh stop >/dev/null 2>&1; s=$(./svc.sh start 2>&1); echo "$s"
grep -qE "^[0-9]+ " <<<"$s" || { echo "Error: runner service not started: $(grep -m1 -iE "not installed|error" <<<"$s")"; exit 1; }'
unlabel() {
  fence 60
  for l in revyl-mac macos-latest; do
    gha -X DELETE "repos/$REPO/actions/runners/$1/labels/$l" >/dev/null 2>&1
  done
}
label() {
  fence 60
  gha -X POST "repos/$REPO/actions/runners/$1/labels" -f 'labels[]=revyl-mac' -f 'labels[]=macos-latest' >/dev/null
}

macs=$(revyl_retry 120 computer list --persistent --label "$LABEL" --json) &&
  macs=$(jq -r '.computers[] | [.computer_id, .name, .state, (.durable // false), (.saved_at // "-")] | @tsv' <<<"$macs") ||
  { echo "listing the Macs failed: $(reason "$macs")"; exit 2; }
runners=$(gha "repos/$REPO/actions/runners?per_page=100" --jq '.runners[] | [.name, .status, .busy, .id, any(.labels[]; .name == "macos-latest")] | @tsv') ||
  { echo "listing the runners failed"; exit 2; }
now=$(date -u +%s)
cadence=$((CADENCE_MIN * 60))
down=() queue=() out_of_service=0 last_save=0

# 1. Stopped Macs.
while IFS=$'\t' read -r -u 3 id name state durable saved; do
  [ -n "$id" ] || continue
  s=0
  if [ "$saved" != - ]; then
    s=$(epoch "$saved"); [ "$s" -gt "$last_save" ] && last_save=$s
  fi
  [ "$state" = running ] && continue
  out_of_service=$((out_of_service + 1))
  case $state in
    stopped*)
      if [ "$saved" != - ] && [ "$durable" != true ]; then
        age=$(( (now - s) / 60 ))
        if [ "$age" -ge $((UPLOAD_ALERT_HOURS * 60)) ]; then
          echo "$name: start deferred; copying its save off its Mac failed to finish in $age min (the disk is kept)"
          down+=("$name")
        else
          echo "$name: start deferred; its save of $age min ago is still being copied off its Mac"
        fi
        continue
      fi
      last=$(revyl_retry 120 computer get "$id" --json) &&
        last=$(jq -r 'select(.state == "failed") | [.created_at, (.failure_reason // "no reason given")] | @tsv' <<<"$last")
      if [ -n "$last" ] && [ "$(epoch "${last%%$'\t'*}")" -gt "$s" ]; then
        echo "$name: its start at ${last%%$'\t'*} failed (${last#*$'\t'}); starting it again"
        down+=("$name")
      else
        echo "$name: $state; starting"
      fi
      revyl_change 180 computer start "$id" --timeout 72h ||
        { echo "$name: start failed ($(reason "$out")); the next sweep retries"; down+=("$name"); } ;;
    *)
      echo "$name: $state"
      down+=("$name") ;;
  esac
done 3<<<"$macs"

# 2. Running Macs.
while IFS=$'\t' read -r -u 3 id name state durable saved; do
  [ "$state" = running ] || continue
  status='' busy='' rid='' labelled=''
  read -r status busy rid labelled < <(awk -F'\t' -v n="$name" '$1 == n { print $2, $3, $4, $5 }' <<<"$runners")
  if ! got=$(revyl_retry 120 computer get "$id" --json) || ! ends=$(jq -er '.expires_at' <<<"$got"); then
    echo "$name: reading the computer failed ($(reason "$got")); skipping it"
    [ "$status" = online ] || { down+=("$name"); out_of_service=$((out_of_service + 1)); }
    continue
  fi
  left=$(( $(epoch "$ends") - now ))
  if [ "$status" != online ]; then
    echo "$name: running, runner ${status:-unregistered}; starting the runner service"
    revyl_change 180 computer exec "$id" --timeout 2m -- /bin/bash -c "$service_restart" ||
      echo "$name: service start failed ($(reason "$out"))"
    down+=("$name"); out_of_service=$((out_of_service + 1))
    queue+=("$left $id $name busy $rid")
    continue
  fi
  queue+=("$left $id $name $([ "$busy" = false ] && echo idle || echo busy) $rid")
  if [ "$labelled" = false ] && [ "$left" -gt $((RENEW_SLACK_HOURS * 3600)) ]; then
    echo "$name: renewed; giving its labels back"
    label "$rid" || echo "$name: label restore failed"
  fi
  free=$(revyl_retry 180 computer exec "$id" --timeout 2m -- /bin/bash -lc \
    'df -g /System/Volumes/Data | awk "NR == 2 { print \$4 }"' | grep -E '^[0-9]+$' | tail -1)
  echo "$name: running, runner online, busy=$busy, $((left / 3600)) h left, ${free:-?} GB free"
  if [ "$busy" = false ] && [ -n "$free" ] && [ "$free" -lt "$FLOOR_GB" ]; then
    echo "$name: under $FLOOR_GB GB free; draining it and clearing build output"
    unlabel "$rid"
    if [ "$(gha "repos/$REPO/actions/runners/$rid" --jq .busy)" = false ]; then
      revyl_change 660 computer exec "$id" --timeout 10m -- /bin/bash -lc \
        '/Users/$(id -un)/actions-runner/disk-guard.sh clean'
      grep 'GB free' <<<"$out" || echo "$name: clean failed ($(reason "$out"))"
    fi
    label "$rid" || echo "$name: label restore failed"
  fi
done 3<<<"$macs"

# 3. Renewals, in the order the runs end.
renew() { # id name seconds-left why
  echo "$2: idle and its run ends in $(($3 / 60)) min; $4, so stopping it to renew; a later sweep starts it"
  if ! revyl_change 720 computer stop "$1" --wait; then
    echo "$2: renewal stop failed ($(reason "$out"))"; down+=("$2"); return
  fi
  out_of_service=$((out_of_service + 1)); last_save=$now
}
drain() { # runner-id name why
  echo "$2: busy, and $3; taking its labels away so it is idle for the next sweep"
  unlabel "$1"
}
[ ${#queue[@]} -gt 0 ] && mapfile -t queue < <(printf '%s\n' "${queue[@]}" | sort -n)
due=-1 early=''
for i in "${!queue[@]}"; do
  read -r left _ <<<"${queue[$i]}"
  [ "$left" -lt $(( (i + 1) * cadence + RENEW_SLACK_HOURS * 3600 )) ] && due=$i
done
for i in "${!queue[@]}"; do
  read -r left id name use rid <<<"${queue[$i]}"
  if [ "$left" -lt $((cadence + 900)) ]; then
    if [ "$use" = idle ]; then renew "$id" "$name" "$left" "it ends before the next sweep"
    else drain "$rid" "$name" "its run ends in $((left / 60)) min"; fi
  elif [ "$i" -le "$due" ] && [ -z "$early" ]; then
    early=1
    if [ $((now - last_save)) -lt $((cadence - 300)) ]; then
      echo "$name: renewal waits; a Mac was stopped $(( (now - last_save) / 60 )) min ago"
    elif [ "$out_of_service" -ge "$MAX_DOWN" ]; then
      echo "$name: renewal waits; $out_of_service Macs are out of service"
    elif [ "$use" = idle ]; then
      renew "$id" "$name" "$left" "the runs ending soonest need a sweep each"
    else
      drain "$rid" "$name" "it is next to renew"
    fi
  fi
done

total=$(grep -c . <<<"$macs")
if [ ${#down[@]} -gt 0 ]; then
  echo "down after the sweep: ${down[*]}"
  exit 1
fi
echo "$total Macs: $((total - out_of_service)) serving, $out_of_service starting or renewing"
