# Thesis: web view pages in replay

Written 2026-12-08 before the first measured run, and committed with the change it tests. Nothing
here changes after the first measured run. The Voyager and Firefox build ids are added, each in its
own commit, before that app's first measured run; nothing else about those apps changes then.

Probe runs shaped the expectations below and are excluded from every result: `wvp*` (HackerNewsDemo
web lab), `wvp01g` (`wvp01` with its web records stripped), and any `vyp*` and `ffp*` probes on the
Voyager and Firefox builds, all kept out of the report's roots.

## Change

`dev/session-replay-webview`, on `dev/session-replay` (`83bc52c0`):
- [`b5adb651`](https://github.com/williazz/opentelemetry-swift/commit/b5adb651): with
  `SessionReplayConfig.capturesWebViews` on (default off), each `WKWebView` the walk meets gets a
  `WKUserScript` running `@rrweb/record` 2.4.0 in every frame and a script message handler; pages
  are sent as `session.replay.web` log records, `session.replay.format="rrweb"`, version 1, keyed
  by the web view's placeholder wireframe id, capped at `webViewBytesPerMinute` (1 MB) per view.
- [`fbc80e79`](https://github.com/williazz/opentelemetry-swift/commit/fbc80e79): inputs are
  recorded as they are typed, not only on `change`.

`dev/session-replay-viewer-webview` ([`3946fc21`](https://github.com/williazz/opentelemetry-swift/commit/3946fc21)):
`<otel-session-replay>` loads `otel-session-replay-web.js` when a session has web records and plays
each page with a stock `@rrweb/replay` 2.4.0 `Replayer`, paused at the element's clock, placed and
scaled over the placeholder's frame between the canvases below and above it.

## Question

With web view capture on, how much of a web view's page does the live player show that the
recording shows, against the grey placeholder it shows today, and at what cost on the wire and in
app CPU? Does capture keep a password out of every record?

## Arms

One build per app; the arms differ only in `SESSION_REPLAY_WEB_VIEWS`, read by the app into
`capturesWebViews`. Replay on with touches recorded, text and images unmasked.

| Arm | Launch setting | Replay shows the web view as |
| --- | --- | --- |
| `off` | `SESSION_REPLAY_WEB_VIEWS=off` | the grey placeholder |
| `on` | `SESSION_REPLAY_WEB_VIEWS=on` | the recorded page |

| App | Build | Scenario | Seed | Run ids |
| --- | --- | --- | --- | --- |
| HackerNewsDemo web lab | `aea704e1-3ebe-46d9-8a17-7a01dda4e8ab` (job `657b72a6`, [`b0340193`](https://github.com/williazz/opentelemetry-swift/commit/b0340193)) | `webview-v3` | 49683 | `wvh*` |
| Voyager (Capacitor, whole UI in one web view) | added before its first measured run | `scenario-voyager.json` | 49684 | `wvv*` |
| Firefox (`WKWebView` pages in a UIKit shell) | added before its first measured run | `scenario-firefox.json` (firefox-v1) | 49685 | `wvf*` |

Ten runs per arm and app, arms interleaved by `drive/batch.py`, two workers per app. A failed run
is retried once under a new id; both attempts stay in `batch.jsonl`.

The HackerNewsDemo web lab page has a banner whose colour flips every 500 ms, an inline SVG, rules
inserted through the CSSOM, a same-origin and a cross-origin (`example.com`) iframe, a name field,
a password field and a "Load more" button that appends stories. The scenario taps "Load more",
types "Ada Lovelace" into the name field, dismisses the keyboard, types "hunter2" into the
password field, dismisses the keyboard, scrolls to the iframes and back, and swipes back.

## Metrics

Every run is scored by `score_run.py` (alignment and cost) and by `motion_score.py --viewer frames`
on frames of the live `<otel-session-replay>` element that `eval/live_frames.mjs` renders in
headless Chromium on Linux at 30 fps, one per sample time.

- **Primary, text recall in the web view:** `text_recall_web_still`. Every 15th sample that
  follows 500 ms with no recording change, Tesseract reads the words inside the bounding box of the
  web view placeholders on screen in the recording and in the replay; recall is the share of the
  recording's words (three letters or more, fuzzy matched as in `fidelity.py`) the replay shows.
  The run's value is the median over those samples.
- **Secondary, pixel diff in the web view:** `pixel_diff_web_still` and `pixel_diff_web_motion`,
  the share of pixels pixelmatch (threshold 0.1) counts as different inside the placeholders.
  A light-grey placeholder over a light page stays under pixelmatch's threshold on most pixels, so
  this metric separates the arms less than text recall does; that is why it isn't primary.
- **Guardrail, the rest of the frame:** `pixel_diff_still` over the whole frame.
- **Guardrail, privacy:** no `session.replay.web` body of any run contains `hunter2`.
- **Cost:** `logs_wire_bytes_per_min` (OTLP `/v1/logs` bytes on the wire per minute, from
  `requests.jsonl`) and `app_cpu_percent_p50` (`perf.jsonl`). rrweb runs in the WebContent
  process, which `perf.jsonl` doesn't sample; the app's share covers the bridge, encoding and
  export.
- **Reported, not deciding:** `text_precision_web_still`, web records and raw web bytes per run,
  input events per run, whether the cross-origin iframe's text appears in the replay, the same
  scores on frames rendered in WebKit on a Revyl Mac for a subset of runs, and the time sync of the
  banner's colour flips (replay against recording).

Per arm: p50 with the order-statistic 95 % CI. The effect is `on` minus `off`, the difference of
medians with a 95 % percentile bootstrap CI (10,000 resamples, seed 47800). No means and no outlier
removal.

## Decision rule

Recommend merging the SDK and viewer branches into `dev/session-replay`, with capture off by
default, if all hold:
- **HackerNewsDemo:** the `text_recall_web_still` effect's CI lower bound is at least +0.50, and the
  `pixel_diff_web_still` effect's CI upper bound is below 0.
- **Voyager and Firefox:** the `text_recall_web_still` effect's CI lower bound is at least +0.30 on
  each, and `on` runs fail their scenario no more than `off`'s count plus one.
- **Rest of the frame:** on each app the `pixel_diff_still` effect's CI upper bound is at most
  +1.0 pp.
- **Privacy:** no web record of any run contains `hunter2`.
- **Cost:** on each app the `logs_wire_bytes_per_min` effect's CI upper bound is at most
  250,000 bytes per minute, and the `app_cpu_percent_p50` effect's CI upper bound is at most +5 pp.

## Expected answer

From the probes (`wvp01`, `wvp01g`):
1. **Text in the web view.** On HackerNewsDemo `text_recall_web_still` is 0.05–0.2 `off` (the
   placeholder's "web" label and the native title inside the box) and 0.85–1.0 `on`; an effect of
   +0.7 to +0.9. Voyager's and Firefox's effects are smaller, +0.4 to +0.8, as their pages carry
   remote images and fonts the replay loads from the live site or misses.
2. **Pixels in the web view.** `pixel_diff_web_still` falls from 0.11–0.14 to 0.08–0.10 on
   HackerNewsDemo. Linux fonts wrap and space lines differently from iOS's, so it doesn't reach 0.
3. **The rest holds.** `pixel_diff_still` falls or stays within ±0.5 pp.
4. **No password.** No web record contains `hunter2`; the password field replays as asterisks.
5. **Cost.** HackerNewsDemo's web records add 50–120 KB per minute raw and 15–40 KB per minute on
   the wire; Voyager's add the most, under 200 KB per minute on the wire. App CPU rises under 3 pp.
