# Fork sync

The fork's `main` is a patch stack: upstream `main`, plus one squashed commit per open item, plus `fix(fork)` commits that make the items work together. Every sync rebuilds it from scratch with `assemble.sh` and force-pushes it with a lease.

## Items

[`stack.tsv`](stack.tsv) lists the stack from bottom to top. Each sync resolves it against GitHub:

| Kind | Source | Included when |
|---|---|---|
| `pr` | An upstream PR by williazz, squashed from its head branch on the fork | The PR is open and not a draft. A merged PR drops out because upstream `main` already has it. |
| `branch` | A fork-only branch | The branch exists on the fork |
| `fold` | A branch merged into another item before that item is squashed | The branch exists on the fork |
| `patch` | `patches/<name>.patch`, committed with `patches/<name>.msg` | Always. Delete it once its fix lands in its item. |

`items.py` also picks up williazz's open upstream PRs that aren't listed, placing them after the last `pr` line, and fork branches linked (`/tree/` or `/commits/`) from williazz's open upstream issues, placing them after the last `branch` line. Titles for those come from the PR or issue. Add a line to `stack.tsv` to give one a proper title or position.

Upstream PRs go first, so each one drops out cleanly when upstream merges it. Fork-only items sit on top and absorb the conflicts. Each commit body names its source and full head SHA, and lists the commits it squashes.

A `pr` line can pin the PR at an older SHA when its head breaks the stack. The comment above that line says why.

## Upstream flakes the fork suppresses

The `tsanfix` patch keeps the ThreadSanitizer job on, with two exceptions for upstream code. `ci-overlay.sh` applies it too, so the exceptions also hold on branches that don't carry the stack. Drop each one when its upstream fix lands.

| Case | What fails | Exception | Upstream |
|---|---|---|---|
| grpc-swift race in `withServerContextRPCCancellationHandle` (`ServerContext+RPCCancellationHandle.swift:117`), in the GrpcSwift2 exporter tests | TSan reports a race against `UnsafeContinuation.resume`: the Swift runtime continues an already-resumed task without telling TSan about the acquire | One entry, `race:withServerContextRPCCancellationHandle`, in `.github/fork-tsan-suppressions.txt`, which `TSAN_OPTIONS` names in the TSan job and `make test-tsan` | Runtime fix [swiftlang/swift#93975](https://github.com/swiftlang/swift/pull/93975). [open-telemetry/opentelemetry-swift#1341](https://github.com/open-telemetry/opentelemetry-swift/pull/1341) (open) suppresses the same report with `race:UnsafeContinuation.resume`. No open grpc-swift issue. |
| `KSCrashInstrumentationTests/testInstallUnderContentionWithSessionRollovers` | Under contention, the crash context's session ID and previous ID differ from the last session started | `--skip` of that one test in the TSan job only; no other job runs it, since it needs `OTEL_CONCURRENCY_TESTS` | No open issue upstream as of 2026-12-09. #1341 changes the test's assertions but not its race. |

## Sync

Session replay reaches `main` only through the eval. Its two items are `dev/session-replay-evaluated` and
`dev/session-replay-viewer-evaluated`, not `dev/session-replay` and `dev/session-replay-viewer`. The nightly
eval (`Examples/SessionReplayPlayer/eval/ci/run_eval.py --promote` on `dev/session-replay-eval-ci`) tours
the head of `dev/session-replay` with every app and scores it with the head of `dev/session-replay-viewer`.
When every app scored and nothing regressed against its baseline, it moves each `-evaluated` branch forward
to the exact commit it evaluated, and never backward. A replay or viewer commit therefore lands in `main` at
the first sync after a clean eval of it, and a commit that regresses waits on its development branch. Both
heads are read at the same moment, so the viewer commit only carries replay commits that the replay commit
also has. Don't push the `-evaluated` branches by hand.

```sh
git clone https://github.com/williazz/opentelemetry-swift cand
git -C cand remote add upstream https://github.com/open-telemetry/opentelemetry-swift
git -C cand fetch -q origin dev/fork-tools
git -C cand worktree add ../tools origin/dev/fork-tools
GH_TOKEN=<token> CAND=$PWD/cand tools/Scripts/fork/assemble.sh
```

`assemble.sh` resets `$CAND` to `upstream/main` and prints one `OK` line per commit, then `CLEAN <sha>`. It stops on a conflict that `resolve.py` doesn't know. Resolve that conflict by hand, add a mode to `resolve.py`, name it in `stack.tsv`, and rerun.

The fork's macOS jobs run on self-hosted Revyl Macs; [`runner/README.md`](runner/README.md) covers the pool and how to re-register a runner.

Then prove the candidate and promote it. Use `gh` with `-R github.com/williazz/opentelemetry-swift` and a token that can push to the fork.

1. Read the SHA of `dev/fork-main-candidate` and push the candidate to it with `--force-with-lease=dev/fork-main-candidate:<that sha>`. That branch is the only candidate branch: don't create others.
2. Dispatch these workflows on `dev/fork-main-candidate`. Each must pass in full:
   - `BuildAndTest.yml`, including `required-status-checks`;
   - `IntegrationTests.yml`;
   - `SessionReplayPlayer.yml` and `SessionReplayViewer.yml`.
3. When GitHub cancels a job because no runner picked it up (annotation "The job was not acquired by Runner"), check that the runners are online, then rerun it with `gh run rerun <id> --failed`. Rerun an Integration Tests failure once. If it fails again, read the test's error and the launch's artifacts before promoting. A failure the candidate's own change causes blocks the promotion.
4. Read `main`'s SHA, then run `git push --force-with-lease=main:<that sha> origin <candidate sha>:main`.
5. Confirm that `main`'s push-triggered runs pass: Build and Test, Integration Tests, CodeQL, OSSF Scorecard and Zizmor. FOSSA runs only on the upstream repository, so it shows as skipped.
