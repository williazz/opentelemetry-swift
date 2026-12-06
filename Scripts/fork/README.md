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

## Sync

```sh
git clone https://github.com/williazz/opentelemetry-swift cand
git -C cand remote add upstream https://github.com/open-telemetry/opentelemetry-swift
git -C cand fetch -q origin dev/fork-tools
git -C cand worktree add ../tools origin/dev/fork-tools
GH_TOKEN=<token> CAND=$PWD/cand tools/Scripts/fork/assemble.sh
```

`assemble.sh` resets `$CAND` to `upstream/main` and prints one `OK` line per commit, then `CLEAN <sha>`. It stops on a conflict that `resolve.py` doesn't know. Resolve that conflict by hand, add a mode to `resolve.py`, name it in `stack.tsv`, and rerun.

Then prove the candidate and promote it:

1. Push it to `dev/fork-main-candidate` with `--force-with-lease`.
2. Dispatch `BuildAndTest.yml` and `IntegrationTests.yml` on that branch. Both must pass in full, `required-status-checks` included.
3. Read `main`'s SHA, then run `git push --force-with-lease=main:<that sha> origin <candidate sha>:main`.
4. Confirm that the push-triggered Build and Test and Integration Tests runs on `main` pass.
