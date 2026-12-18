# Unattended replay eval

**`eval/ci/run_eval.py`** builds every app under `eval/apps/` against one SDK ref and tours each app
n times on Revyl. It scores the runs with the eval's own scorers, compares each app's medians with
`baseline.json`, and writes a ranked table of regressions and improvements.

```mermaid
flowchart LR
  R[--sdk-ref]:::y --> B["apply.sh + revyl build<br/>per app, in parallel"]:::b
  B --> T["drive/batch.py n runs<br/>SESSION_REPLAY_TRACE=on"]:::b
  T --> S["score_run.py · motion_score.py v1<br/>trace_holes.py"]:::p
  S --> Y["live-sync.mjs per app once scored,<br/>while later apps tour<br/>Chromium + WebKit"]:::p
  Y --> C["medians vs baseline.json"]:::p
  C --> O[report.md · results.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
  classDef p fill:#f4cccc,stroke:#000,color:#b45f06
```

## Syntax

```bash
cd Examples/SessionReplayPlayer
python3 eval/ci/run_eval.py --sdk-ref <branch|tag|sha> --out <dir> [--apps all|a,b] [--n 2]
    [--baseline eval/ci/baseline.json] [--write-baseline <file>] [--sessions 2]
    [--score-workers N] [--sync-workers 2] [--v1-bin <viewer>/packages/core/bin/otel-session-replay.mjs] [--fail-on-regression] [--promote]
    [--privacy]
python3 eval/ci/run_eval.py --rescore <earlier out> --out <dir> [options]
```

### Parameters

- `--sdk-ref`
  - : A branch, tag or 40-hex commit on williazz/opentelemetry-swift. A name resolves to exactly
    `refs/heads/<name>`, else `refs/tags/<name>`; `git ls-remote` also lists refs that merely end in the
    name (such as `refs/heads/dev/ci/<name>`), which are never used. If neither exists the run writes the
    reason to `report.md` and exits 4. The report header names the resolved ref and commit. Every app's
    `apply.sh` pins its Swift package to the traced commit (see `--no-trace`).
- `--out`
  - : The run directory. `state.json` there records the resolved SDK commit, the viewer and finished
    builds and tours, so rerunning the same command resumes instead of rebuilding, with the same SDK
    commit even if the branch moved. A resume with another `--sdk-ref` stops, and one whose viewer differs
    exits 5.
- `--apps` Optional
  - : `all` (default) means every `eval/apps/<app>/` with `apply.sh`, `revyl.yaml`,
    `scenario-<app>.json` and `screens-<app>.json`. An app tours at most 3 runs at once, or
    `tour_workers` from its `pin.json` when a public demo server can't take three sessions
    (Amperfy: 1).
- `--n` Optional
  - : Runs per app (2). Baselines are n = 3; a regression still has to leave the baseline's run
    range. Each app's runs are scored as soon as its tour ends, while later apps tour.
- `--sessions`, `--score-workers` Optional
  - : Revyl simulator sessions and cloud builds at once, never exceeded (2). A build holds one slot
    and a tour one per parallel run, so one app can build while another tours; each app's runs go to
    scoring as soon as its tour ends. `--builds` is accepted and ignored. `--score-workers` is the number of runs scored
    at once (one less than the CPUs). Scoring is CPU-bound and runs at the lowest priority, so time
    sync keeps its timing: on 8 CPUs, 16 runs scored in 80 min with 7 workers and 94 min with 4.
    Each run’s scoring takes about 40 CPU-minutes, 2 GB of memory (Amperfy's replay render
    peaks at 8.6 GB) and 1 GB of cache, which is deleted afterwards. The nightly's 68 runs take
    about 5.7 h of scoring on 8 CPUs, so it runs on 16.
- `--sync-workers` Optional
  - : Apps whose time sync is measured at once (2). An app's sync starts when all its runs are scored,
    while later apps still tour, and each app gets its own page under `sync-site/<app>/`.
- `--no-trace` Optional
  - : Builds `--sdk-ref` as is. By default the runner adds the eval's scheduler trace
    (`SESSION_REPLAY_TRACE`, which walk gaps and the trace metrics need) with `eval/ci/trace/inject.py`,
    commits it on top of the resolved commit and pushes that as `dev/session-replay-eval-traced-<sha12>`
    on the fork, since apps fetch the SDK from GitHub; it reuses that branch if it exists, and needs
    `GH_TOKEN` (or `WILLIAZZ_GITHUB_TOKEN`) with push access the first time. A commit that already has
    `ReplayTrace.swift` is built as is. The trace lives only in eval builds, never in the SDK. If an
    anchor line moved, the run stops before building, writes the reason to `report.md` and exits 4.
- `--rescore` Optional
  - : An earlier run's `--out`. Scores that run's tours again with this viewer, with no build, Revyl
    session or tunnel: `state.json` takes the earlier SDK, builds and runs, each run's recording and
    logs are hard-linked (scoring writes only under the new run's `eval/`) and its OCR cache copied.
    `--sdk-ref` is then optional and must name the same SDK. Use it before re-pinning the baseline's
    viewer, so old and new viewers are compared on identical inputs. Refuses `--promote`.
- `--resync` Optional
  - : With `--rescore`: keeps the earlier run's frame and motion scores, which need the same viewer, and
    measures only time sync again.
- `--write-baseline` Optional
  - : Also writes this run's medians, and the viewer commit that scored them, as a baseline file.
    The viewer check is skipped.
- `--fail-on-regression` Optional
  - : Exits 3 if any gated regression is found.
- `--promote` Optional
  - : Needs `--sdk-ref dev/session-replay --apps all`. Records the night's gated regressions on
    `dev/session-replay-eval-history` (see [Promotion](#promotion)). When the promotion gate passes, moves
    `dev/session-replay-evaluated` to the `dev/session-replay` commit the run toured and
    `dev/session-replay-viewer-evaluated` to the viewer commit that scored it. Each moves only forward
    (the new commit must contain the old one and be on its source branch), with a lease. The fork's sync
    (`Scripts/fork/stack.tsv` on `dev/fork-tools`) builds main's replay and viewer items from these two
    branches, so only evaluated commits reach main. The outcome is the `promoted` field of
    `results.json` and the Promotion section of `report.md`; the gate's decision is `gate` and the
    Promotion gate section. Turns on `--privacy`.
- `--privacy` Optional
  - : Also runs the [privacy leg](#privacy): the Replay Lab's `privacy-v1` tours and one tour of each
    rotation app at the SDK's default privacy. On with `--promote`, where any privacy failure holds
    promotion; refused with `--rescore`.

### Return value

The script writes to `<out>`:
- `report.md`: the promotion gate, regressions and improvements ranked by severity, reported-only
  changes, known defects, main-queue stalls, tours that left the app, time-sync bar failures, a per-app
  table and failed apps.
- `results.json`: the same data, with per-run values.
- `runs/<app>/<run>/`: each run, in the layout `score_run.py` reads.
- `privacy/<app>/<run>/`: with `--privacy`, each privacy tour, with `eval/privacy-leaks.json` and, for
  the Replay Lab, `eval/privacy.json`. The `privacy` field of `results.json` and the Privacy section of
  `report.md` hold each tour's outcome.

It exits 0 when every app scored, 2 when any app failed to build, tour or score or a privacy tour failed, 3 for
`--fail-on-regression`, 4 when the scheduler trace doesn't apply to the SDK (an infra failure), 5
when the viewer differs from the baseline's (see Prerequisites), and 6 when a `--promote` push failed
or the gate history could not be read or written.

A tour the app or its server broke is infra, not a result. `drive/run.py` marks a run broken when a step's
`expect` stayed unmet after its retries, or when the screen shows one of the scenario's `error_words`;
`drive/batch.py` then tours that run once more under the run id with an `r` suffix, and only the new
attempt is scored. Both attempts stay in the app's `batch.jsonl`.

A tour that left the app is broken too: when no replay snapshot or mutation arrives for more than 10 s
after the last step started, the runner tours it once more under the run id with an `x` suffix and never
scores it. Every usable tour of the 2026-12-14 and 12-15 nightlies and the references stayed within
3.3 s; a Bitwarden Authenticator tour that ended in another app reached 72 s. The `left_app` field of
`results.json` lists such runs.

## Prerequisites

- A Linux x86_64 machine (Ubuntu 24.04) with Python 3.12, Node 24, pnpm, git and sudo for apt.
- The `revyl` CLI (`curl -fsSL https://revyl.com/install.sh | sh && export PATH="$HOME/.revyl/bin:$PATH"`), authenticated by `REVYL_API_KEY`. The script finds or creates each Revyl app
  `otel-replay-<app>`, and builds land on the Revyl branch `replay-eval-ci`.
- Outbound HTTPS to github.com, Revyl and trycloudflare.com. The apps export to a local
  `otlp_receiver.py` through a quick tunnel.
- Everything else comes from `eval/ci/setup.sh`:
  - tesseract, ffmpeg and cloudflared;
  - a venv with `eval/requirements.txt`;
  - `npm ci` and Playwright's Chromium and WebKit;
  - the viewer, built from the head of `dev/session-replay-viewer` (or `VIEWER_REF`) and rebuilt
    whenever that head moves: its `@otel-session-replay/core` renderer (`V1_BIN`) draws the replay
    frames and lays out native text, and its embed (`WEB_EMBED`) lays out web view pages, so the
    scorer reads text where the live player draws it.

  The script prints the `PY`, `V1_BIN`, `WEB_EMBED` and `VIEWER_SHA` exports. `run_eval.py` stops
  with exit 5 before touring when that viewer isn't the commit `baseline.json` was scored with (its
  `viewer` field), since metrics would then move with the viewer, not the SDK: re-baseline with
  `--write-baseline`, or set `VIEWER_REF` to the baseline's viewer.

```bash
git clone --branch dev/session-replay-eval-ci https://github.com/williazz/opentelemetry-swift.git
cd opentelemetry-swift/Examples/SessionReplayPlayer
eval "$(eval/ci/setup.sh)"
$PY eval/ci/run_eval.py --sdk-ref dev/session-replay --out ~/eval/$(date +%F) --v1-bin $V1_BIN
```

## Description

### Metrics

For each app, every metric is the median over its runs, with the run range [min, max]:

- **Replay coverage** (`summary.json` `samples.scored / samples.total`): the share of video samples
  with a replay frame to compare against. Pixel diff, text recall and SSIM cover only those samples, so
  a replay that is blank for half the run scores well on them. Read coverage first.
- **Pixel diff, motion and still** (`motion-v1.json`): the primary metric. The share of pixels
  pixelmatch counts as different between the recording and the V1 viewer's frame; lower is better.
- **Non-text pixel diff, motion and still** (`motion-v1.json` `pixel_diff_nontext_*`): the same
  pixel diff with the recording's text masked out of both frames. The mask is every word
  `score_run.py`'s OCR reads at 50 % confidence or more, padded by 3 pt. OCR runs at 4 fps, so a
  motion sample takes the words of the nearest OCR samples, moved by the translation from that
  sample's frame to this one. Text regions are scored by text recall instead: replay text that
  differs from the recording by a pixel or two scores worse in raw pixel diff than no text at all,
  so a text-capture change can't pass raw pixel diff. Raw pixel diff stays in every report.
- **Text recall** (`summary.json` `per_screen.all.text_recall.p50`) and **screen agreement**
  (`per_screen.all.screen_agreement.rate`). Read them beside pixel diff, because pixel diff
  rewards blank replays on white screens. Replay text is every native text line at least half
  visible as the viewer's renderer lays it out (`eval/wireframes.js` records its `drawWireframe`
  calls; visible means inside the clip it draws in and the viewport, not painted over), plus the words of recorded web view pages: `eval/web_text.mjs` seeks the live viewer
  element (`WEB_EMBED`, built by `setup.sh` from `dev/session-replay-viewer`) to
  each sample and reads each word's box from the page's DOM, inside the page's clips; native
  wireframes painted over the web view cover it by the same rule as native text. **Native text
  recall** (`text_recall_native`) leaves web view words out, as text recall did before they
  counted.
- **Matched text recall** (`summary.json` `text_recall_matched.mean`): text recall that doesn't depend
  on dwell. Each recording sample gets a state, its screen label plus a scroll bucket of half a
  viewport. The scroll offset is the accumulated median shift of OCR words shared with the screen's
  previous sample. The value is the mean over states of each state's mean frame recall, so a run
  that lingers on one screen weighs it no more than a run that passes through. Unknown frames are
  left out. Reported, not gated, until it has baselines and an A/A bar.
- **Walk gaps** (`trace_holes.json`): `sdk_holes` counts SDK gaps of 1 s or more, and
  `sdk_gap_ms_max` is the longest SDK gap. A gap of 1 s or more is a **main-queue stall** instead when
  the gap minus the longest main-queue ping lateness answered inside it is under 1 s: the app's own
  main queue held capture. Stalls are counted in `main_queue_stalls`, left out of both SDK metrics, and
  reported per app, not gated.
- **Time sync** (`live-sync.mjs --kind h2h --decode match`): each run is played as the h2h page's C0
  cell, in Chromium and in WebKit. Drift and recovery come from a short scripted play with a seek, a
  speed change, a hidden interval and a stall, once (`sync-<browser>.json`). A second pass agreed with
  the first within 0.1 ms of drift p95 and 0 ms of recovery on all 134 runs of the 2026-12-14 and 12-15
  nightlies, and cost a nightly about 45 s per run.
  Event offsets come from one play of the whole tour at 1x with no disruption (`--mode tour`,
  `sync-tour-<browser>.json`), which samples every scenario step. A pass's value is the worse of the
  two browsers, and a run's value is the median of its passes; `per_run` keeps each pass's value in
  `sync_passes`. live-sync decodes which replay frame the canvas shows by comparing it
  with each frame rendered at the canvas's own pixel size; a reference rasterized at another scale
  made WebKit read a correctly drawn frame as its neighbour and report a false recovery.

### Event offset on real apps

On the sync fixture, event offset measures only the player: the bar there is p95 ≤ 100 ms
(`eval/README.md`). On a real app `eval/event_offset.py` computes it from live-sync's whole-tour samples
(`sync-tour-<browser>.samples.json`) and writes every onset's pairing to `sync-event-offset.json`.
Each onset of a visible change in the recording (mean grey change over 4 after a quiet frame) is
paired with the replay frame that makes the same change, judged on pixels rather than on timing:

- The recording frames before the onset and after it settles (the next quiet frame, within 1500 ms)
  give the cells of an 8 pt grid that changed; the region is those of them the replay doesn't show
  yet, in the frame it shows 250 ms before the onset.
- Each replay frame from then until 1500 ms after the recording settles is rendered on its own by the
  viewer. The pair is the first frame that brings the replay a quarter of the way or more toward the
  recording's settled state over that region. A later frame that only refines the same region never
  pairs, and a frame pairs with the first onset of its transition only.
- The offset is the time from the recording's change to the live sample that first shows that frame:
  0 when the replay shows it while the recording is still changing, otherwise the time before the
  onset or after the recording settles. Every pair stays within one stretch of playback, never
  across one of live-sync's seeks, speed changes, hidden intervals or stalls.

The offset includes the SDK's capture latency, the time from a change on screen to the walk that
records it. An onset is left out, with its reason in `sync-event-offset.json`, when the recording
doesn't settle within 1500 ms, when the replay already showed the change, or when no replay frame in
the window makes it, which covers replays that draw the region as a placeholder. Pairing by timing
alone paired a loader opening with the later populated screen on Swiftfin, which read as 1.5 s of lag.

Each pair is named by its transition: the scenario step it falls in (`<index> <step name>`, the last
step started before the onset). Two tours of a scenario still differ in which transitions the replay
makes visibly and in time, so a run comparison scores both sides again over the transitions matched on
both: each run's and each baseline run's p50 and p95 count only pairs of those transitions (a samples
file with fewer than 3 such pairs has none), and `baseline.json` keeps every baseline run's pairs in
`event_offset_pairs` for this. A transition matched on one side only is missing; `results.json` lists
each app's in `event_offset_missing`. When any run of
either side matched fewer than 3 shared transitions, the app's event offset is inconclusive: the report
names it at the top, and it is neither a regression, an improvement nor a bar failure.

Playback schedules records by their app timestamps, so export batching (about 2.6 s p50 and 5.1 s
p95 from record to receiver on real apps) and tunnel transit don't enter the offset.

live-sync's own `eventOffsetMs` pairs each replay change with its nearest onset instead. That
suits the fixture, where every change is a visible step, but on real apps it counts the later walks
of one sustained motion from the motion's start, and replay changes too small to cross the video
threshold at up to 1500 ms. On Kiwix, Bitwarden Authenticator, .NET Conf and Pixy those two cases
were every value over 1000 ms. The runner doesn't use it.

The SDK walks within a frame or two of a touch or layer change. When nothing signals, its idle
backoff stretches walks to the 0.8 s `maximumInterval`. A change that lands just after an idle walk
therefore reaches replay up to about 0.8 s later, plus one capture-queue turn and a frame. So the
bars for real apps are:

| Metric | Bar | Why |
| --- | --- | --- |
| event offset p50 | ≤ 250 ms | A typical change should appear within a quarter second, which is under a viewer's reaction time. |
| event offset p95 | ≤ 1000 ms | The 0.8 s `maximumInterval`, one capture-queue turn and a frame. Anything later is a capture hole or a stale record, not scheduling. |
| drift p95 | ≤ 33.4 ms | Unchanged: the player's own clock. |
| recovery max | ≤ 250 ms | Unchanged. |

On the 2026-12-08 baseline, VLC, BlueWallet and Organic Maps pass p95; Firefox (911 ms) passes only
narrowly; and Pocket Casts (1279 ms) and Swiftfin (1177 ms) fail. Every app's p50 is 68–473 ms.
Apps whose replay never changes (a whole-screen placeholder) have no events to match and report no
value.

### Comparison

A metric is a **regression** when its median, and each run's value taken alone, gets worse by more
than its threshold *and* lands outside the baseline's run range. It is an **improvement** in the
opposite direction under the same conditions. At n = 3 the run range is the only noise estimate
available, and at n = 2 one outlier run moves a median by itself. An event offset moves only if each
sync pass alone moves it the same way, unless a regression takes the median from within its bar to
over it. On the 2026-12-14 and 12-15 nightlies of one SDK compared with each other, the median rule
alone flagged about 7 % of cells; requiring every run cut that by half, and every planted event delay
still flagged. Most of the rest moved with the whole night, which the promotion gate handles.

Apps whose content is live (Mlem and Voyager show live feeds) are reported, never gated: an A/A pair of
one SDK moves them past their thresholds. An app whose entry in
`baseline.json` has `reference_sdk` is compared against tours of that SDK instead of the file's `sdk`:
the last-known-good build when the baseline SDK's own replay of the app is broken (a blank or
one-colour replay is no reference), or the current `dev/session-replay-evaluated` commit when that
already carries the app's regression, so a later candidate is judged on what it changes. Such an entry
may have `known_defect`: the baseline SDK's medians of the metrics the reference regressed, which the
report's Known defects section compares with tonight, not gated. `--write-baseline` writes neither
field; carry them over by hand. The report header names each such app. Severity is the change divided
by the threshold, and the table is ranked by it.

| Metric | Threshold |
| --- | --- |
| replay coverage | 0.05 |
| pixel diff motion, still | 0.01 (1 pp) |
| non-text pixel diff motion, still | 0.01 (1 pp) |
| text recall, screen agreement | 0.05 |
| SDK holes | any new hole |
| max SDK gap | 200 ms |
| drift p95 | 10 ms |
| event offset p50 / p95 | 100 / 250 ms |
| recovery max | 100 ms |

### Promotion

Each `--promote` night appends its gated regressions, and every gated cell it compared, to
`history.json` on `dev/session-replay-eval-history`. A candidate is one SDK commit with one viewer
commit, and its nights are those since the candidate last changed: a new candidate starts at night 1.

- A night with any gated regression, failed app or [privacy](#privacy) failure doesn't promote.
- Each earlier night's regression is settled by the next night of the same candidate that compared its
  cell: **confirmed** if it regressed again, cleared if not. A confirmed regression holds the
  candidate for good and is reported as such.
- A regression no later night compared yet holds the candidate until one does, so a clean night never
  promotes past an open flag.
- A confirmed regression gets a **reference check** on the next nightly: the app is also built on the
  current `dev/session-replay-evaluated` commit and toured n times, in the same run. If those tours
  regress the same metric against `baseline.json` by the same rule, the app's content moved, not the
  SDK: the app is re-baselined from them, recorded as content drift, and the flag cleared. Otherwise the
  flag stands as a regression and isn't checked again for that candidate. Re-baselined entries are kept
  under `baselines` in `history.json` and replace the file's entries for as long as the file's `sdk`
  and `viewer` are the ones they were measured against. A check costs one build and n tours of each
  flagged app, scored and synced like the candidate's, in the same nightly.
- Each night also records each app's **inputs**: a digest of its `eval/apps/<app>/` files other than
  docs (build patch, pin, scenario, screens). When an app's inputs change, its cells start again at
  night 1 for the same candidate: a flag, confirmed or not, measured with the old scenario or screens
  doesn't stand. Reference checks and re-baselined entries carry the inputs too and lapse with them.
  A change to shared scoring code in `eval/` doesn't reset any app, so one that moves scores ships
  with a new `baseline.json`.

On the 2026-12-14 and 12-15 nightlies of one SDK, a day-level shift moved several apps' runs together
on one night only; a real regression recurs every night.

### Privacy

With `--privacy` (on with `--promote`), each night also checks what the SDK sends at its default
privacy. Each check fails the night's privacy leg, and the leg's failures are the `privacy_failed` field
of the night in `history.json`:

- **Replay Lab.** `eval/privacy/` builds the fork's HackerNewsDemo at the traced SDK commit
  (`apply.sh` checks out the fork; the demo links the SDK as a local package) as the Revyl app
  `otel-replay-replaylab`, and tours `drive/scenario-privacy.json` twice: with no privacy setting
  (`drive/run.py --arm default`) and with text masking `none`. `eval/privacy_check.py` checks both
  (see [`eval/README.md`](../README.md#privacy-check)); the default tour also goes through the leak check.
- **Rotation.** Four apps a night, consecutive in sorted order from an offset that advances by four
  each UTC day, so every app comes round within nine nights. Each is toured once more, right after its
  candidate tours, on its candidate build with no privacy setting: text `.all`, images
  `.placeholder` and touches off, the SDK's defaults, since every app's patch falls back to them when
  the eval's launch settings are absent. `eval/privacy_leaks.py` checks the tour against the app's own
  text: every OCR word of 4 or more characters in that tour's recording or the app's scored candidate
  tours that appears verbatim in any record is a leak, and fails the night unless it was found only in
  a field the screen doesn't fill (resource attributes, controller types in snapshot and mutation
  `scr`, SDK labels, web tag names, RDFa vocabulary
  attributes and the viewport `<meta>` content). Image bytes sent
  and touch samples recorded must be zero; clicks are reported.
- **Known defects.** `KNOWN_PRIVACY_DEFECTS` in `run_eval.py` lists, per app, leak kinds the SDK is known
  to send at default privacy. A leak found only in those kinds (and the kinds above) is reported in the
  Privacy section as a known defect and doesn't fail the night; any other kind, or a known kind on an
  app not listed, still fails. Wikipedia is listed for web URL paths, `id`, `class` and `data-*` values
  and style text, which the SDK sends unmasked under `.all` (its README, Web views): its article web
  view sends the article's path, section-heading anchors and Parsoid `data-mw` markup. The entry goes
  when the SDK masks those fields.

A privacy tour that fails or leaves the app is toured once more with an `x` suffix; a tour that stays
broken leaves the check unmeasured, which fails like a leak. The leg adds one Replay Lab build and six
tours to the nightly's Revyl slots, and each rotation tour's OCR at 2 fps.

## Examples

Nightly, against the replay branch:

```bash
python3 eval/ci/run_eval.py --sdk-ref dev/session-replay --out ~/eval/$(date +%F) --fail-on-regression
```

Write a new baseline after an accepted change:

```bash
python3 eval/ci/run_eval.py --sdk-ref <sha> --out ~/eval/base --write-baseline eval/ci/baseline.json
```

Score the baseline's recordings with a new viewer, for comparison before re-pinning:

```bash
VIEWER_REF=<viewer sha> eval/ci/setup.sh ~/.cache/replay-eval-new
python3 eval/ci/run_eval.py --rescore ~/eval/base --out ~/eval/rescore --baseline eval/ci/baseline.json \
    --write-baseline ~/eval/rescore/baseline.json
```

## See also

- [`eval/README.md`](../README.md): what each scorer measures.
- [`eval/apps/`](../apps/): one directory per app, each with its pin, patch, build profile and tour.
