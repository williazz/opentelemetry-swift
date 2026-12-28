# Fork CI runners

The fork's macOS CI jobs run on self-hosted GitHub Actions runners on Revyl Macs, because GitHub-hosted macOS runners stopped picking up the fork's jobs ("The job was not acquired by Runner of type hosted").

## Pool

The Revyl Benchmarks org has nine persistent computers, `otel-ci-mac-1` through `otel-ci-mac-9`, labelled `purpose=otel-swift-fork-ci`. `keep-alive.sh` manages only `otel-ci-mac-1` through `otel-ci-mac-N`, where `KEEP_ALIVE_POOL` sets N (1–9, default 3). Lowering N does not stop running Macs. Drain and stop excluded Macs one at a time, waiting for each save to become durable before stopping the next. Each Mac runs one job because two jobs could pick the same simulator. The remaining jobs queue.

Each Mac has:
- an M5 Pro host with 11 vCPU;
- macOS 26.6;
- `/Applications/Xcode_26.6.app`, the selected Xcode;
- Xcode 27.2, which the Mac came with, moved to `/Applications/.xcodes/Xcode_27.2.app` and linked back from `/Applications/Xcode_27.2.app`;
- iOS, tvOS, watchOS, visionOS and macOS SDKs, with simulator runtimes for iOS 18.5 to 27.2 and for tvOS, watchOS and visionOS 27.2.

The Macs build with Xcode 26.6 because branches other than main run the upstream workflow and Makefile. Those break on Xcode 27: the watchOS build passes `-fprofile-instr-generate` to the linker, which Xcode 27 rejects, and the macOS job exports coverage from a path Xcode 27's SwiftPM no longer writes. main and candidates carry the `xcode27fix` patch and pass on either Xcode. The workflows pick their Xcode with `maxim-lobanov/setup-xcode` and `latest-stable`, which takes the newest real `Xcode*.app` directory in `/Applications` and skips symlinks. `install-xcode.sh 26.6 <url file>` installs Xcode 26.6 from the `.xip` that Revyl keeps at `s3://revyl-simulator-runtimes/xcode/Xcode_26.6.xip`; pass it a file with a presigned URL. `select-xcode.sh 26.6` then moves every other Xcode to `/Applications/.xcodes`, links it back, and runs `xcode-select`. Drain the runner before `select-xcode.sh`, as below.

`pin-simulators.sh` makes the jobs run on 26.5 simulators, the newest on GitHub's `macos-26` image. It downloads the 26.5 runtimes (`xcodebuild -downloadPlatform`, no Apple ID needed), gives each runtime a device, and deletes every 27 device. Base code fails on the 27 runtimes, independent of the stack:
- iOS 27 rejects the integration suite's content-available-only push with "Notification has no user visible content" (UNErrorDomain 1401);
- visionOS 27's `CADisplayLink` never ticks in `DisplayLinkFirstFrameReaderTests`;
- the AppHang hang tests time out on iOS, tvOS and watchOS 27.

Rerun it or `select-xcode.sh` only while the runner is idle: remove the runner's `revyl-mac` and `macos-latest` labels, wait until GitHub reports it not busy, run the script, then add the labels back.

## Disk

Each Mac has a 204 GB data volume, and Xcode, the runtimes and the system take most of it. On 2026-12-08 a benchmark job left 21 GB in `_work/_temp` and 14 GB of DerivedData on `otel-ci-mac-9` and filled its disk. The next job there failed with ENOSPC.

Three guards keep the disk free:
- **Job hooks.** `install-guard.sh` installs `disk-guard.sh` as the runner's job-started and job-completed hooks (`ACTIONS_RUNNER_HOOK_JOB_STARTED`/`_COMPLETED` in `~/actions-runner/.env`). After every job it empties `_work/_temp`. Before and after every job, if the disk has under 20 GB free (`CLEAN_BELOW_GB`), it deletes DerivedData and the `.build`/`.derivedData` directories under `_work`. If the disk is still under 10 GB free (`FAIL_BELOW_GB`), the job fails before it runs, with an error naming the runner, instead of failing midway with ENOSPC.
- **Keep-alive.** Each hourly run reads every Mac's free space. An idle Mac under 20 GB loses its labels while `disk-guard.sh clean` runs, then gets them back.
- **Runtimes.** `prune-runtimes.sh` deletes the simulator runtimes nothing uses, which freed about 40 GB per Mac. It keeps every runtime the selected Xcode resolves (`xcrun simctl runtime match list`), every runtime with a device (what `pin-simulators.sh` set up for the jobs), and each platform's newest released runtime for going back to Xcode 27.2. It deletes nothing when it can't read the matches; `DRY_RUN=1` lists what it would delete.

After a Mac boots, CoreSimulator sometimes leaves a downloaded runtime unmounted: the runtime reads Ready, but its devices are unavailable ("runtime profile not found") and `resolve-simulator.sh` finds no simulator. Before every job `disk-guard.sh` checks that iOS, tvOS, watchOS and visionOS each have an available device, runs `xcrun simctl runtime scan-and-mount` if one doesn't, and fails the job before it runs if that doesn't help.

To clear a Mac by hand, drain it (see below), then run `~/actions-runner/disk-guard.sh clean` on it.

## Routing

Each runner has the labels `self-hosted`, `macOS`, `ARM64`, `revyl-mac` and `macos-latest`. Two things send jobs to them:
- **main and candidates.** The `fix(fork)` patch `runnerfix` changes `runs-on` in Build and Test, Integration Tests and CodeQL to `${{ vars.FORK_MACOS_RUNNER || 'macos-latest' }}`. The repository variable `FORK_MACOS_RUNNER` is `revyl-mac`, so those jobs only run on these Macs. To go back to GitHub-hosted runners, delete the variable.
- **Every other branch.** Items cut from upstream main still ask for `macos-latest`, and a self-hosted runner with that label picks those jobs up. While GitHub's own runners are starved, these jobs land here. GitHub sends a `macos-latest` job to its hosted pool as well, and cancels it with "not acquired by Runner of type hosted" when no hosted runner takes it, even if one of these Macs would have freed up later. That happens even while Macs sit idle: on 2026-12-08, run 48073497778 had Traits-macOS, watchOS and FormattingLint cancelled after 15 minutes while all nine Macs were idle. Each runner kept its labels; GitHub had queued those jobs for its own hosted pool, where macOS capacity was short. Only a label that GitHub-hosted runners don't have routes a job reliably. To run a branch without the fork patches on the Macs, use `Scripts/fork/ci-overlay.sh <branch>`. It commits runnerfix and xcode27fix on top of the branch, pushes the result to `dev/ci/<branch>`, and dispatches Build and Test and Integration Tests there.

## Security

The fork is public, and a runner with the `macos-latest` label would also pick up a pull request's jobs. The repository therefore sets "Require approval for fork pull request workflows" to **all external contributors** (`PUT /repos/williazz/opentelemetry-swift/actions/permissions/fork-pr-contributor-approval`, `approval_policy=all_external_contributors`). A pull request from anyone without write access runs nothing until williazz approves it. Push, `workflow_dispatch` and `schedule` runs come only from people with write access, which today is williazz alone. Before approving a fork pull request's workflows, read its diff: approved code runs on these Macs with the runner's access.

## Keeping them up

A Revyl persistent computer runs for at most 72 hours. Then it saves its disk and stops, and `revyl computer start` boots the same disk again. The runner is a launchd agent (`./svc.sh install`), so it reconnects to GitHub on its own about two minutes after the Mac boots.

When enabled, the Capy automation "otel-swift fork runner keep-alive" runs `keep-alive.sh` hourly. It starts stopped Macs in the configured pool, deferring a start while the Mac's save is still being copied off its Mac, since until then no other Mac can start it. A start Revyl accepted that then failed is reported on the next sweep. A run lasts at most 72 hours, so it stops an idle Mac before its run ends and starts it on a later sweep. It stops at most one Mac early per sweep, picking from the runs ending soonest, which spreads out runs that would otherwise end together. It also restarts the runner service where GitHub reports the runner offline.

Only one sweep changes the Macs at a time, wherever it runs. A sweep holds a lease: the fork's `dev/keep-alive-lease` branch points at a commit naming the holder and an expiry, and a sweep takes or extends it only by compare-and-swap (creating the branch, or fast-forwarding it). Before each change it checks it still holds the lease for longer than the change can take. A sweep that finds the lease held leaves the Macs alone. One whose change gets no answer in time keeps the lease for two hours, since that change may still be running at Revyl, and every sweep in that window exits 2 naming it. The branch holds only a `LEASE` file and no workflows, so moving it runs no CI. Never delete it; to clear a stuck lease, wait for its expiry.

By default, `keep-alive.sh` reports a Mac in `stopping` and leaves it alone. With `KEEP_ALIVE_REPLACE=1`, two consecutive sweeps must see the same name, computer ID and run ID in `stopping`. The lease release records their combined hash. A completed sweep without that observation or an ambiguous hold breaks the streak.

The script replaces at most one such Mac per sweep. It checks the Revyl Benchmarks org, Xcode access, setup scripts and runner archive metadata first. It rechecks the computer's pool label, name, run and state, and requires its matching GitHub runner to be offline and idle. **Deletion discards the old disk.** The new Mac uses the same name and SKU. Setup replaces only that name's registration and checks both custom labels online. If setup fails after deletion, inspect the named computer before following the manual steps below; do not assume a timed-out create failed.

Replacement requires the Capy `agent-read-only` AWS role, `aws` or `uvx`, and a 7,200-second sweep timeout. The script downloads the setup scripts from one `dev/fork-tools` commit and keeps the Xcode URL and registration token out of the lease.

## Add or re-register a Mac

Use the Revyl Benchmarks API key, and `gh` with admin access to the fork.

```sh
# 1. A new Mac (skip for an existing one; start it if it's stopped)
revyl computer create --persistent --name otel-ci-mac-N --label purpose=otel-swift-fork-ci \
  --timeout 72h --session-profile none --wait --wait-timeout 10m
ID=$(revyl computer list --persistent --label purpose=otel-swift-fork-ci --json |
  jq -r '.computers[] | select(.name == "otel-ci-mac-N") | .computer_id')

# 2. Build with Xcode 26.6 (see Pool), before the runner registers so no job lands on a half-set-up Mac.
#    On an existing Mac, drain the runner first.
aws s3 presign s3://revyl-simulator-runtimes/xcode/Xcode_26.6.xip --expires-in 3600 > xcode-url
revyl computer upload "$ID" xcode-url xcode-url && rm xcode-url
revyl computer upload "$ID" Scripts/fork/runner/install-xcode.sh install-xcode.sh
revyl computer upload "$ID" Scripts/fork/runner/select-xcode.sh select-xcode.sh
revyl computer exec "$ID" --timeout 40m -- bash -c 'bash ./install-xcode.sh 26.6 ./xcode-url && bash ./select-xcode.sh 26.6'

# 3. Register the runner and install it as a service. Rerunning replaces the old registration.
revyl computer upload "$ID" Scripts/fork/runner/setup-mac.sh setup-mac.sh
revyl computer upload "$ID" Scripts/fork/runner/pin-simulators.sh pin-simulators.sh
revyl computer upload "$ID" Scripts/fork/runner/install-guard.sh install-guard.sh
revyl computer upload "$ID" Scripts/fork/runner/disk-guard.sh disk-guard.sh
export RUNNER_TOKEN=$(gh api -X POST repos/williazz/opentelemetry-swift/actions/runners/registration-token --jq .token)
revyl computer exec "$ID" --timeout 20m --env RUNNER_TOKEN --env RUNNER_NAME=otel-ci-mac-N -- bash ./setup-mac.sh
revyl computer upload "$ID" Scripts/fork/runner/prune-runtimes.sh prune-runtimes.sh
revyl computer exec "$ID" --timeout 15m -- bash ./prune-runtimes.sh

# 4. Check that it's online
gh api repos/williazz/opentelemetry-swift/actions/runners --jq '.runners[] | [.name, .status, .busy] | @tsv'
```

To retire a Mac, run `./config.sh remove --token <removal token>` in `~/actions-runner` on it, or delete the runner under Settings → Actions → Runners, then `revyl computer delete otel-ci-mac-N`.
