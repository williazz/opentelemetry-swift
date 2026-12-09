# Thesis: Web Animations in replayed web view pages (Standard Notes)

Written 2026-12-08 before the first measured run. Nothing here changes after that run, except the
build id, which goes in its own commit before the first measured run.

## Change

- **SDK**, `dev/session-replay-webview` at `58486727` (on `dae02dc2`):
  - In the top frame, the page wraps `Element.prototype.animate`. The wrapper returns the page's
    own `Animation`, unchanged.
  - Each call is sent as an rrweb custom event, `otel.animate`, with these fields: `{n, id, kf, t,
    r}` (number, rrweb id, keyframes, timing, playback rate). A cancel is sent as `{n, c: 1}`.
  - A call on an element rrweb hasn't recorded yet is retried at 0, 16 and 100 ms.
  - After each full snapshot, every `Animation` still running or filling is sent again with
    `s`, how far it has played. That covers animations started before the script, and checkouts.
  - No wire field is new.
- **Viewer**, `dev/session-replay-viewer-webview` at `e15800b3`: the overlay starts each recorded
  animation on its element, paused, and sets its `currentTime` to `s` plus the time since the
  event. A Meta event ends a page's animations.

Probe sanp3 (SDK `dae02dc2`, viewer `fd4e7963`) found two gaps, and this change closes both:
- The Account sheet's backdrop dims with a `fill: forwards` animation that started before the
  script ran.
- The Quick settings backdrop is animated in the same task that inserts it.

Both backdrops replayed clear, so the two viewers differed in only 32 of 2,617 frames.

## Question

When web animations are replayed, how much closer do Standard Notes' sheets and panes replay to
the recording?

## Design

Standard Notes 3.203.0 runs REVL-49673's tour from `dev/session-replay-eval-standardnotes`, built
on the SDK under test with `SESSION_REPLAY_WEB_VIEWS=on`. There are ten measured runs,
`sanw-01`..`sanw-10`, with seed 49814. Probes are named `sanwp*` and are excluded. A failed run
stays in the batch and is replaced from `sanw-11`, adding no more than 4 runs.

Each run is scored twice from its own logs with `score_two_viewers.sh`:
- `before`: the embed of `dev/session-replay-viewer` at `cf55b486`, which ignores `otel.animate`.
- `after`: the embed at `e15800b3`.

The recordings are identical across arms, so lag, title loss and bytes are equal by construction.

## Metrics

All are from `motion_score.py --viewer frames` on Linux Chromium live frames at 30 fps:
- `pixel_diff_motion` and `pixel_diff_still`, over the whole frame.
- Per-screen `pixel_diff_still` for each screen in `screens-standardnotes.json`.
- `text_recall_web_still`.

The paired effect is the median of the 10 per-run differences, `after` minus `before`, with a 95 %
percentile bootstrap CI (10,000 resamples, seed 47800).

Reported only:
- `otel.animate` events per run and their bytes per minute.
- `logs_wire_bytes_per_min`.
- `app_cpu_percent_p50`.

## Decision rule

Merge the SDK and viewer branches if all of these hold:
- **Primary:** the paired `pixel_diff_motion` effect has a CI upper bound below 0.
- **Guards:**
  - No screen's paired per-screen `pixel_diff_still` effect has a CI lower bound above 0.
  - The paired `text_recall_web_still` effect has a CI lower bound of at least −0.02.
  - `otel.animate` adds at most 5 KB per minute (median over runs).
  - No web record contains `hunter2`, and at most 2 runs fail.
  - The WebKit page-behavior check passes on the merged head: `getAnimations()` is identical with
    and without the wrapper at start and end, `finished` timing is identical, and
    `Element.prototype.animate` keeps length 1 and name `animate`.

## Expected answer

- The Account sheet is open from launch to about 18 s, and Quick settings for about 3 s. In those
  frames the backdrop now dims to 0.6, as recorded.
- `pixel_diff_motion` falls by 2–5 pp.
- The pane slides at about 29, 52 and 77 s also match.
- Text recall falls slightly under the dim but stays within the guard, because it measures text
  inside web view placeholders against the recording, which is dimmed too.
- `otel.animate` comes to under 2 KB per minute.
