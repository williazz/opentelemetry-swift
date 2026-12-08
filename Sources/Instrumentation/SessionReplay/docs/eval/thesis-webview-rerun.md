# Thesis addendum: Voyager and Firefox rerun

Written 2026-12-08 before the rerun's first measured run. Nothing here changes after that run,
except the build ids, which each app's runner adds in its own commit before that app's first
measured run.

## Why

The preregistered rule in [thesis-webview.md](thesis-webview.md) failed. HackerNewsDemo passed
everything. Voyager (`wvv`, SDK `1e5a54c2`) and Firefox (`wvf`, SDK `fbc80e79`) passed the primary
but failed the rest-of-frame guard: the `pixel_diff_still` effect was +28 pp [+19.7, +28.6] on
Voyager and +4.2 pp [+4.18, +4.36] on Firefox, against a limit of +1.0 pp. Those results stand
and are reported as measured.

The two failures had two causes:
- **SDK bugs.**
  - On Voyager, the byte cap refused the post page's 999 KB full snapshot and then waited a full
    minute to resume, so replay froze from 26 s to 66 s.
  - On Firefox, a page restored from the back-forward cache sent no new snapshot.
  - `6e48a826` (cap) and `1767ed55` (back-forward cache) fix them.
- **The metric.** The guard is meant to cover the rest of the frame, but `pixel_diff_still` is
  measured over the whole frame, web view included. On a light page, the `off` arm's grey
  placeholder stays under pixelmatch's threshold. The replayed page's text, drawn in Linux fonts,
  doesn't. So the guard penalises the change it guards. On Firefox round-2 runs with both fixes
  (excluded probes), `pixel_diff_still` was 0.093 against `off`'s 0.070.

## Change under test

`dev/session-replay-webview` at `6e48a826` or later, holding every commit through `6e48a826`.

## Runs

Same apps, scenarios, devices and arms as the original. `off` and `on` are interleaved by the
same scheduler, with 10 per arm on each app. One build per app comes from the SDK under test. The
seeds are 49783 (Voyager) and 49784 (Firefox). Runs are named `wvv2-NN` and `wvf2-NN`. Probes on
the new builds are named `vyp2*` and `ffp2*` and are excluded.

## Metrics

All metrics are as in the original, plus one declared here:
- **`pixel_diff_native_still`**: the share of differing pixels outside the web view placeholders
  on screen. A frame with no web view counts whole. Its run value is the median over still
  samples.

## Decision rule

The original rule, unchanged, decides the merge under the standing go. On each app:
- the `text_recall_web_still` effect's CI lower bound is at least +0.30;
- `on` scenario failures are at most `off`'s plus one;
- the `pixel_diff_still` effect's CI upper bound is at most +1.0 pp;
- `logs_wire_bytes_per_min` is at most 250,000 and `app_cpu_percent_p50` at most +5 pp (CI upper
  bounds);
- no web record contains `hunter2`.

**Declared alternative guard:** the `pixel_diff_native_still` effect's CI upper bound is at most
+1.0 pp on each app. If everything passes except `pixel_diff_still`, the alternative guard holds,
and the merge goes to Billy. It is not merged under the standing go.

## Expected answer

- **Voyager:** recall 0.8–0.95 `on`, with no drop notices at the 2 MB default. `pixel_diff_still`
  is uncertain: the live feed changes between recording and replay.
- **Firefox:** recall 0.9–1.0 `on`, with three full snapshots per run. `pixel_diff_still` fails
  again, at about +2 pp, for the font reason above. `pixel_diff_native_still` stays within
  ±0.5 pp.
- **Cost:** wire under 250 KB/min on both. Voyager rises to about 200 KB/min because nothing is
  dropped.
