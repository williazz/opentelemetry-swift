# Thesis: custom-scheme images in replayed web pages, round 2 (Kiwix)

Written 2026-12-08 before the first run of this round, probes included. Nothing here changes
after the first measured run. The exceptions are the build id and the scenario revision, which
go in their own commit before that run.

## Why a second round

Round 1, [thesis-webview-scheme-assets.md](thesis-webview-scheme-assets.md) (`kwa`, SDK
`28e0418a`), failed, and its result stands.

- **Both primaries passed:** paired `pixel_diff_still` −0.52 pp [−1.03, −0.06] and
  `pixel_diff_motion` −3.48 pp [−3.84, −2.27], at n = 6.
- **Two guards failed:**
  - 8 runs failed against a limit of 2. Seven of them showed an empty Library after the
    download, and one hit a Revyl 503.
  - `otel.asset` came to about 50 KB/min against 5 KB/min.
- **Why the bytes ran high:** each page hashed Kiwix's ~120 SVG icons again, so the run sent 384
  events for 145 images, at about 300 B each.

The Captain approved this round with three changes:
- events sent once per web view and batched,
- a bytes guard stated as a share of the session,
- the Library fault fixed in the tour, not tolerated.

## Change

- **SDK**, `dev/session-replay-webview-assets` at `fc259618`, on round 1's `26097c84`. It merges
  `dev/session-replay-webview` at `807ba12f` (the Web Animations hook, round 2), and changes
  `otel.asset`:
  - The page posts the assets it hashed beside its events as `[path, sha-256, media type]`, with
    the path relative to its origin, `o`. The byte count is dropped.
  - The Swift bridge drops URLs that web view has already reported this session. It appends the
    rest to the batch as one custom event, `otel.asset {o, a}`.
  - A checkout, at session start or on return to the foreground, clears both records.
- **Viewer**, `dev/session-replay-viewer-webview-assets` at `0439adfa`: reads both `{u, h, mt}`
  and `{o, a}`. It merges `dev/session-replay-viewer-webview` at `e1a183db`.

## Design

Round 1's design applies, with these changes:
- The SDK is `fc259618` or later on this branch, adding only this thesis.
- The embed for both arms is `0439adfa`. `before` has no store; `after` uses
  `AFTER_ARGS="--assets <store>"`. The store is as in round 1: 627 entries, from
  `asset_store.py --zim` at `5d135883`.
- **Scenario `kiwix-v2`:** `kiwix-v1` with the Library fault fixed.
  - Only steps before the first `main-page` step may change. The tour from the main page on stays
    the same.
  - Its file, commit and a one-line description of the fix go in the build addendum before
    `kwa2-01`.
  - Probes `kwa2p*` may be used to find and check the fix, and are excluded.
- Seed 49822. Runs are named `kwa2-01`..`kwa2-10`. A failed run is replaced from `kwa2-11`, up to
  `kwa2-14`.

## Metrics

Round 1's metrics apply. Bytes are measured by
[`animate_bytes.py`](../../../../../Examples/SessionReplayPlayer/eval/animate_bytes.py)
`--tag otel.asset` on each run's `logs.jsonl`:
- **Session bytes:** the UTF-8 bytes of every log record body.
- **Asset bytes:** the UTF-8 bytes of each `otel.asset` event, serialized compactly from the web
  bodies' `ev` lists or their joined `ep` chunks.
- **Share:** asset bytes ÷ (session bytes − asset bytes).
- Gzipped asset bytes are reported beside it.

By this measure, round 1's events had a share of about 0.035 (kwa-02, kwa-03).

Also reported: the hashed URLs per run, how many of them the store holds, and the hashed URLs
that come up again on later pages (they should be 0).

## Decision rule

Merge per CREW.md if all of these hold:
- **Primary:** the paired `pixel_diff_still` effect has a CI upper bound below 0, and so does the
  paired `pixel_diff_motion` effect.
- **Guards:**
  - The paired `text_recall_web_still` effect has a CI lower bound of at least −0.02.
  - The median share is at most **0.05**.
  - No web record contains `hunter2`.
  - At most 2 runs fail.

If any line fails, report and stop.

Merging the SDK branch also merges the Web Animations hook. That merge waits until the hook's own
round passes and is merged, or the hook is removed from this branch first.

## Expected answer

- The primaries match round 1: still −0.3 to −1 pp, motion −2 to −4 pp.
- Each run sends each of its ~145 URLs once, and the share falls to about 0.01.
- No run shows an empty Library.
