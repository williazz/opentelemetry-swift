# Thesis: safe-area insets in replayed web view pages (REV-7523)

Written 2026-12-08 before the first measured run. Nothing here changes after that run, except the
build ids: each app's runner adds them in its own commit before that app's first measured run.

## Change

- **SDK**, `dev/session-replay-webview`, `a4c6cce2`: after each full snapshot and on resize, the
  page reads its `env(safe-area-inset-*)` values through a probe element. It sends them as an
  rrweb custom event, `otel.safe-area`, inside `session.replay.web`. There is no new wire field.
- **Viewer**, `dev/session-replay-viewer-webview`, `624d8424`: core's `withSafeAreaInsets` rewrites
  `env(safe-area-inset-*[, fallback])` in the events' style text to the latest reported values.
  Events before the first report take the first report's values.

## Question

On apps whose pages pad themselves with the safe area, does the rewrite put the replayed page where
the recording shows it, without losing page text?

REVL-49673 (n = 3) measured SDK 7d784cf5 against c614f6f2:
- The pages drew 62 pt too high at the top and 34 pt short at the bottom.
- Voyager's median motion shift went from 0.8 pt with capture off to 34.7 pt with it on.
- Live-frame motion pixel diff went from .103 to .176 on Voyager and from .120 to .165 on Standard
  Notes.

## Design

Two apps, each from one build of the SDK under test:
- **Voyager**: the scenario and device of [thesis-webview.md](thesis-webview.md).
- **Standard Notes 3.203.0**: REVL-49673's tour from `dev/session-replay-eval-standardnotes`.

Arms per app, interleaved by the batch scheduler, n = 10 each:
- `off`: `SESSION_REPLAY_WEB_VIEWS=off`.
- `on`: `SESSION_REPLAY_WEB_VIEWS=on`.

Each `on` run is scored twice from its own logs, by
[`score_two_viewers.sh`](../../../../../Examples/SessionReplayPlayer/eval/score_two_viewers.sh):
- `before`: the live-frames embed of `dev/session-replay-viewer` at `1acf9728`, without the rewrite.
- `after`: the embed at `624d8424`.

`off` runs are scored with the `after` embed. They have no web records, so both embeds draw them the
same.

The `before` scoring stands in for today's viewer. Its recordings carry the new custom event, which
`@rrweb/replay` ignores. The probe element is added and removed in one task, so rrweb records no
mutation for it; the WebKit harness confirms this.

Seeds: 49801 for Voyager and 49802 for Standard Notes. Runs are named `sav-NN` and `san-NN`. Probes
are named `savp*` and `sanp*` and are excluded.

## Metrics

All are from `motion_score.py --viewer frames` on Linux Chromium live frames at 30 fps:
- `pixel_diff_motion`: the share of differing pixels over the whole frame, in motion samples.
- `shift_pt_motion`: the edge-map shift between recording and replay, in points, in motion samples.
- `text_recall_web_still`: Tesseract text recall inside web view placeholders.

Reported only: `pixel_diff_still`, `pixel_diff_web_still`, `pixel_diff_native_still`,
`logs_wire_bytes_per_min`, `app_cpu_percent_p50`, and `otel.safe-area` events per run with their
values.

The paired effect is each `on` run's `after` minus `before`: the median of the 10 per-run
differences, with a 95 % percentile bootstrap CI (10,000 resamples of runs, seed 47800). The arm
effect is the difference of medians between two arms, bootstrapped the same way.

## Decision rule

Merge both branches if all of these hold on each app:
- **Primary:** the paired `pixel_diff_motion` effect, `after` minus `before`, has a CI upper bound
  below 0.
- **Position:** `shift_pt_motion` of `on` scored `after`, minus `off`, has a CI upper bound at most
  +2.0 pt.
- **Guard:** the paired `text_recall_web_still` effect has a CI lower bound at least −0.02.
- `on` scenario failures are at most `off`'s plus one, and no web record contains `hunter2`.

## Expected answer

- **Voyager:** `otel.safe-area` reports top 59–62 and bottom 34. The motion shift falls from about
  30 pt to within 2 pt of `off`. `pixel_diff_motion` falls by 3–7 pp.
- **Standard Notes:** a similar but smaller effect, because only its top bar and editor padding use
  the safe area.
- Text recall is unchanged, within ±0.01.
