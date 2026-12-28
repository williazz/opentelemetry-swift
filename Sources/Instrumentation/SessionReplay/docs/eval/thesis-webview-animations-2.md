# Thesis: Web Animations in replayed web view pages, round 2 (Standard Notes)

Written 2026-12-08 before the first measured run. Nothing here changes after that run, except the
build id, which goes in its own commit before the first measured run.

## Why a second round

Round 1, [thesis-webview-animations.md](thesis-webview-animations.md) (`sanw`, SDK `600a036f`),
failed, and its result stands:
- **Primary passed:** paired `pixel_diff_motion` −0.0019 [−0.0027, −0.0007].
- **Bytes guard failed:** `otel.animate` came to 17.9 KB per minute of raw event JSON, against a
  limit of 5 KB/min.

The Captain ruled that the guard isn't redefined after the fact, and ordered this new round:
smaller events, and a bytes guard stated as a share of the session.

## Change

- **SDK**, `dev/session-replay-webview` at `29c494f6`, on top of round 1's `58486727`:
  - `711bfa19` drops default fields from each call: keyframe `offset` null, `easing` linear and
    `composite` auto; timing defaults; and `r` when it is 1.
  - `29c494f6` queues calls and cancels until the next animation frame, or for 100 ms when no
    frames run, then sends them as one `otel.animate` event, `{a: [...]}`. Each call is
    described when the event is sent, with `s`, how far it has played. An element that isn't in
    rrweb's mirror yet is tried again in up to two later batches.
- **Viewer**, `dev/session-replay-viewer-webview` at `e1a183db`: reads both a single call and
  `a` lists.

## Design

Round 1's design, unchanged except for:
- SDK `29c494f6` or later on this branch, with this thesis as the only added commit.
- The `after` embed is `e1a183db`. The `before` embed stays `cf55b486`.
- Seed 49815.
- Runs are named `sanw2-01`..`sanw2-10`, replaced from `sanw2-11` up to `sanw2-14`. Probes are named
  `sanw2p*` and are excluded.

## Metrics

Round 1's metrics are unchanged. Per-screen `pixel_diff_still` is computed as in round 1:
- Each still motion-score sample takes the screen label from `score_run`'s `frames.csv`, at the
  nearest video timestamp.
- A run's value for a screen is the median of its samples.
- The before/after difference is paired per run.

Bytes are measured by
[`animate_bytes.py`](../../../../../Examples/SessionReplayPlayer/eval/animate_bytes.py) on each
run's `logs.jsonl`:
- **Session bytes:** the UTF-8 bytes of every log record body.
- **Animate bytes:** the UTF-8 bytes of each `otel.animate` event, serialized compactly from the
  `ev` lists of `session.replay.web` bodies.
- **Share:** animate bytes ÷ (session bytes − animate bytes). This is what the events add to the
  session's raw bytes.
- Gzipped animate bytes are reported beside it.

## Decision rule

Merge the SDK and viewer branches per CREW.md if all of these hold:
- **Primary:** the paired `pixel_diff_motion` effect, after − before, has a CI upper bound below 0.
- **Bytes guard:** the median share over runs is at most **0.05**. The events add at most 5 % to
  the session's raw bytes per minute.
- **Other guards, as in round 1:**
  - No screen's paired per-screen `pixel_diff_still` effect has a CI lower bound above 0.
  - The paired `text_recall_web_still` effect has a CI lower bound of at least −0.02.
  - No web record contains `hunter2`, and at most 2 runs fail.
  - The WebKit page-behavior check passes on the merged head: `getAnimations()` is identical at
    start and end, `finished` timing is identical, and `Element.prototype.animate` keeps length 1
    and name `animate`.

If any line fails, report and stop.

## Expected answer

- The primary effect is about round 1's, −0.1 to −0.3 pp. Batching moves a call's event by at most
  one frame, and `s` covers that.
- The share falls from about 0.045 (round 1's events, by `animate_bytes.py`) to 0.01–0.02.
- Every guard holds.
