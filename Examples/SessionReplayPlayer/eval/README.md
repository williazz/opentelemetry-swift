# Replay-fidelity eval

**`eval/score_run.py`**, part of the Session Replay player example, scores how faithfully the
wireframe replay rebuilt from OTLP logs reproduces the Revyl screen recording of the same run, per
sampled frame and per screen. **`eval/aggregate.py`** turns many scored runs into the
benchmark-report long format.

```mermaid
flowchart LR
  subgraph inputs[run directory]
    L[logs.jsonl]:::y
    V[recording.mp4]:::y
    R[run.json + revyl/timeline.json]:::y
  end
  L -->|wireframes.js --all| W[wireframes per record]:::b
  L -->|viewer render --no-touches| P[replay PNGs]:::b
  V -->|4 fps samples, change bursts| S[video samples]:::b
  S -->|tesseract| O[OCR words]:::b
  W & R -->|touch-downs vs action times| A["V0, then D = p10 touch→pixel − 1 frame"]:::p
  P & S --> I[image NCC curve ±3 s<br/>reported, fallback]:::p
  A --> M[per-frame metrics]:::p
  W & P & S & O --> M
  M --> F[eval/frames.csv]:::y
  M --> J[eval/summary.json<br/>+ side_by_side/*.png]:::y
  J & F -->|aggregate.py| C[runs.csv · phases.csv · master.csv]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
  classDef p fill:#f4cccc,stroke:#000,color:#b45f06
```

## Syntax

```bash
cd Examples/SessionReplayPlayer          # npm ci once, for @napi-rs/canvas
eval "$(eval/ci/setup.sh)"   # PY, and V1_BIN and WEB_EMBED: the viewer that lays out and draws the replay
$PY eval/score_run.py <run_dir> [--screens eval/screens.json] [--align auto|touch|image]
                     [--fps 4] [--search-ms 3000] [--step-ms 50] [--workers 4] [--session id] [--keep-cache]
$PY eval/aggregate.py <runs_root> [--out DIR]
node eval/wireframes.js logs.jsonl (--all | --at t1,t2,...) [--session id] [--out file.json]
```

### Parameters

- `run_dir`
  - : Directory with `logs.jsonl` (OTLP JSON, one `ExportLogsServiceRequest` per line),
    `recording.mp4` and `run.json`. Optional: `revyl/timeline.json` (Revyl actions with
    `video_timestamp_start`), `requests.jsonl` and `perf.jsonl` for the cost block.
- `--screens` Optional
  - : Screen anchors, [`screens.json`](screens.json) by default (see Description).
- `--align` Optional
  - : `auto` (default) maps app time to video time with the touch anchor V0 and the measured video
    latency D; `touch` uses V0 alone; `image` uses only the image-similarity search, from
    `video_start_epoch_ms`, else the first step time. `auto` falls back to `image` when fewer than
    two actions match a touch.
- `--fps`, `--search-ms`, `--step-ms` Optional
  - : Video sampling rate (4) and the image-similarity search half-width (3000 ms) and step (50 ms).
- `--keep-cache` Optional
  - : Keeps sampled video JPEGs and replay PNGs under `<run_dir>/eval/cache/`. OCR results and the
    wireframe dump are always cached there, so a rerun skips OCR.

### Return value

`score_run.py` writes to `<run_dir>/eval/`:

- `frames.csv`: one row per 4 fps video sample: video pts, the replay record shown, both screen
  labels, and every metric below. Samples before the first replay record have empty metrics.
- `summary.json`: alignment (V0, D, the touch pairs, the image curve and its sharpness),
  per-screen spread (n, p10, p50, p90, min, max, SD; no means), the screen confusion matrix, lag
  events, missing-frame counts, step checks and the cost block.
- `side_by_side/`: video | replay PNGs for the three worst and two median frames by layout IoU,
  or by grey SSIM when replay has no scored box (a Flutter app's single placeholder, for example);
  orange boxes are detected in the video, blue are scored replay boxes.

`aggregate.py` writes `runs.csv` (one row per run per metric per screen label), `phases.csv` and
`master.csv`. See [Aggregation](#aggregation).

## Description

### Alignment

Replay records carry device epoch times; the recording carries video pts. Three clocks meet:

1. **Touch anchor V0.** Replay records carry touch samples `tch: [[epoch_ms, phase, x, y], ...]`.
   Revyl's `revyl/timeline.json` gives each action's `video_timestamp_start`. The harness tries
   every touch-action pairing as an offset, keeps the one matching the most actions to a touch-down
   within ±30 ms, and takes V0 = median(touch epoch − action video time). On probe runs 19 of 20
   actions match with a 4 ms median residual; `type` actions may have no touch.
2. **Video latency D.** The recording's pixels lag that mapping. For each touch-down, mapped to
   video time `t − V0`, the harness finds the first decoded frame (all 60 fps, not the 4 fps
   samples) whose pixels changed. D = p10 of those delays minus one frame, ignoring delays below 0
   or above 1.5 s. It also skips a touch when the video changed in the 300 ms before it, because
   the first change after it would belong to an earlier animation and read as a near-zero delay,
   and drops a delay more than 250 ms below the median as stray: no response reaches the video
   before the pipeline delay, so that change wasn't the touch's (a cursor blink, a late load). One
   stray among six touches once set D to 673 ms instead of 1,076 ms, and the replay led its
   recording by 403 ms. `summary.json` lists dropped delays as `stray_lags_ms`.
3. **Scoring clock.** A video sample at pts `p` is compared with the replay frame shown at app
   time `V0 + p − D` (the same rule as `ReplayPlayer.frameAt`).

The image-similarity search is kept as a cross-check and fallback: over ±3 s in 50 ms steps it
maximizes the mean normalized cross-correlation between blurred Canny edge maps of the video
sample and the replay render, both at 1/4 of the viewport in points with the status bar cut. Every
sample counts at every offset (0 where no replay frame exists yet), so an offset cannot win by
pushing mismatched samples out of the replay's span. `summary.json` reports its offset relative to
the alignment base, the plateau of equal maxima (the centre is chosen), the prominence (peak minus
curve median), the width above half the prominence, and the best value farther than 500 ms away.

### Primary metrics

Pixel diff and time sync are both primary. A replay passes the eval only if it passes both: pixel
diff by the rule its thesis states, and time sync by the bar below. Either one failing fails it.

**Pixel diff** (`pixel_diff_motion`, `pixel_diff_still`) is the eval's primary metric, from
`motion_score.py`: the share of pixels that differ between the recording frame and the replay frame
shown at the same aligned time, by pixelmatch's test, at viewport points with the status bar left
out. Each run reports the median over its 30 fps samples, separately for motion and still windows;
lower is better. Every report leads with it, and every thesis states its decision rule on it. Edge
SSIM, text and box recall, and screen agreement are secondaries.

It is the whole-frame share rather than mean absolute error or the box-restricted forms, because:

- **It counts what a viewer sees as wrong.** pixelmatch's YIQ threshold and anti-aliasing test
  ignore video compression noise and sub-pixel font rendering, which mean absolute error adds up
  together with harmless tint shifts over large areas, such as Liquid Glass bars.
- **It counts what replay leaves out.** Content the replay never drew is wrong to a viewer, and
  only the whole frame sees it. The `_boxes` forms leave it out by construction; they diagnose
  whether replay drew a box wrong, not whether it drew everything.
- **It reads directly.** It is a share of the screen, from 0 to 1, comparable across apps.

**Time sync** is measured on live playback, in the pages people use, not in offline renders:
pixel diff scores `renderAt` at aligned times, so it can't see a player whose clock drifts from
its recording. [`e2e/live-sync.mjs`](../e2e/live-sync.mjs) plays a page in headless Chromium and
WebKit through Playwright at 1×, a seek, a change to 2×, a hidden-tab interval (Chromium) and a
forced media stall (Chromium: Playwright's WebKit downloads the whole video in one request before
it plays, so it can't be made to wait on the network mid-play). At each frame the video presents, it reads that frame's media time and pixels,
then, after the page has drawn, what the replay cell shows. Each run reports p50, p95 and max of:

- **Drift:** replay content time minus video time, both from the page's reported time (the time
  its scrubber says it drew) and from the pixels on screen: the record whose colour code the cell
  shows on the [sync fixture](../e2e/fixtures/sync/), or the nearest rendering of each timeline
  record on a real run. Samples within 250 ms after a disruption count toward recovery instead.
- **Event offset:** how far apart the replay and the recording show the same change, in media
  time. On the fixture each record changes the colour, so this is the player's own offset. On a
  real run a replay record's change is matched to the nearest change in the recording, so it also
  counts the SDK's capture latency and holes.
- **Recovery:** after each disruption, the time until replay and video are back within one frame
  and stay there until the next one.

The bar, gated in CI by [`e2e/sync.spec.mjs`](../e2e/sync.spec.mjs) on the fixture in both
browsers:

| Metric | Bar | Why |
| --- | --- | --- |
| \|drift\| p95, reported and on screen | ≤ 33.4 ms | One frame of a 30 fps recording. Within one frame, a viewer can't tell which side is late, and the same frame on both sides is the best a frame-based player can do. |
| \|event offset\| p95 | ≤ 100 ms | Audio-video sync studies put the threshold of noticing at about 45 ms lead and 125 ms lag ([ITU-R BT.1359-1](https://www.itu.int/rec/R-REC-BT.1359-1-199811-I/en)); 100 ms keeps a tap ring or screen change on the recording's response with margin. |
| recovery max | ≤ 250 ms | A seek or a stall should look like one hitch, not a desync a viewer has to wait out; 250 ms is under a typical reaction time. |

`requestVideoFrameCallback` gives the media time of the frame actually presented, so a page that
draws from it, as h2h.html and compare.html do, has zero drift by construction. Drawing in
`requestAnimationFrame` from `video.currentTime` runs about a frame ahead of the picture in
Chromium, and a second clock started beside the video drifts through every stall and hidden tab.

### Metrics

Video frames are scaled to the viewport in points (`vp` from the snapshot) per axis, by
`video_width / vp_w` and `video_height / vp_h`. The top `ignore_top_pt` points (status bar, 54 by
default) are left out of OCR, replay text, boxes, SSIM and alignment on both sides.

- **Layout IoU** (`mean_best_iou`, `recall_iou50`, `precision_iou50`)
  - : Detected video boxes are OCR lines (tesseract words grouped by baseline) plus two image
    detectors at 2 px/pt: Canny blobs dilated to join glyphs (shrunk back by the dilation), and flat
    regions enclosed by low-contrast edges (panels, cells, bars). Blobs mostly inside an OCR line are
    dropped, boxes under 4 pt or over 90 % of the screen are dropped, and near-duplicates (IoU 0.7)
    are merged. Scored replay boxes are painted wireframes with a visible rect of at least 4×4 pt,
    not a full-screen background (85 % of the screen), centred below the status band, and, for
    shapes, with an outline that shows in the replay's own render (same-colour containers no
    detector could see are left out). Per replay box: best IoU with any detected box. A **text
    wireframe** is scored by the glyph box replay actually draws (from `ReplayPlayer.render`'s own
    `fillText` calls), against the union of OCR word boxes centred inside the wireframe's visible
    rect, or any detected box if better, because label frames are wider than their glyphs while OCR
    boxes are tight. `text_label_frame_iou` reports that union against the label's whole frame for
    comparison. Wireframes with `lb: "drawn"` (SwiftUI bitmap text the SDK cannot read) count as text
    boxes scored by their frame and contribute no tokens. Recall@0.5 is the share of replay boxes
    matched at IoU ≥ 0.5; precision@0.5 is the share of detected boxes matching a scored replay box
    or one drawn text line at ≥ 0.5.
- **Text recall and precision** (`text_recall`, `text_precision`)
  - : Distinct tokens (lowercase alphanumeric runs of 3+ characters). Video tokens come from OCR words
    with confidence ≥ 50; replay tokens from drawn text lines at least half inside their clip and the
    screen. A token matches when `difflib` ratio ≥ 0.8. Recall: share of OCR tokens found in replay;
    precision: share of replay tokens found by OCR. Empty when a side has no tokens.
- **Screen identity** (`video_label`, `replay_label`, `label_agree`, `both_unknown`)
  - : Both frames are classified from their tokens with [`screens.json`](screens.json): each screen
    lists `[phrase, weight]` anchors (strings from `HackerNewsDemo.swift`, `SettingsView.swift` and
    `ReplayLab.swift`), a `min_score` and a `priority`. An anchor may add `{"literal": [token, ...]}`:
    those tokens must appear exactly, not fuzzily, as when Pocket Casts' feed text `expert` would
    otherwise match the Settings anchor `export`. Qualifying screens compete by priority, then
    score; a tie or none is `unknown`. Agreement leaves out frames unknown on both sides, counted
    separately. `screen_names` (the SDK's `scr`) are documentation only.
- **Pixel diff** (`motion_score.py`: `pixel_diff`, `mae_rgb`, `pixel_diff_boxes`, `mae_rgb_boxes`)
  - : Per 30 fps sample, in RGB at 1x points below the status bar: `pixel_diff` is the share of
    pixels whose YIQ distance exceeds 0.1 of the largest possible, leaving out pixels either image
    shows as an anti-aliased edge (`pixel_diff.py`, a port of pixelmatch 5); `mae_rgb` is the mean
    absolute RGB error, 0 to 255. The `_boxes` forms keep only the union of the visible rects of
    the latest record's wireframes at the sample time, leaving out those covering half the viewport
    or more (backgrounds), so drawing a box wrong separates from not drawing it. Each is reported as
    the median over motion samples and over still samples, like edge SSIM.
- **SSIM** (`ssim_gray`, `ssim_edges`)
  - : `skimage` SSIM at 1x points: plain grayscale, and a normalized wireframe form (Canny edges,
    dilated, Gaussian-blurred) that discounts colours, fonts and image content.
- **Time lag** (`summary.json` `lag`)
  - : For each change of the video's stable label (held for 2+ samples), the replay transition into
    the same label nearest in time within −3 s…+10 s. `lag_ms` is on the scoring clock (after D);
    `lag_declared_ms = lag_ms − D` is on the touch-anchor clock alone.
- **Frames missing** (`summary.json` `missing`)
  - : A video change burst is a run of decoded frames whose pixels changed (more than 0.2 % of a
    96 px-wide thumbnail by more than 24 levels), merged across gaps under 300 ms. A burst with no
    replay record that changes the render (wireframe hash) within ±500 ms is missing in replay; a
    render-changing record with no burst within ±500 ms is missing in video.
- **Cost** (`summary.json` `cost`)
  - : Per minute of the run window (first step to `run.json` `end_epoch_ms`): replay body bytes by
    event name and their gzip; `/v1/logs` and `/v1/traces` wire and raw bytes from `requests.jsonl`;
    main-thread ms per minute, per walk and as a share, from the last record's
    `st = [walks, main_thread_micros]` minus the first's; app CPU % p50 and p90 from `perf.jsonl`;
    `recording.mp4` bytes per minute of video.

### Aggregation

`runs.csv` follows the benchmark-report raw-data schema
(`skills/benchmark-report/references/data-capture.md`): one row per run per metric per screen
label, with `phase` = `<metric>.<label>` (`all` for every frame), `value_s` holding the value in the
metric's unit (seconds only for lags and the image offset), and appended columns `metric`,
`screen_label`, `unit`, `n_frames` and `arm`. A frame metric's per-run value is the p50 over that
run's frames whose **video** label is the screen. `study` defaults to `replay-fidelity-<arm>`;
`measured` comes from `run.json` (default 1); runs that did not score (`arm: off`, no replay records)
keep their rows with empty values, `ok = 0` and a failure reason. `master.csv` has, per study,
platform, vendor, env, app and phase over measured runs: n, failures, p50, p90 (type 7), min, max,
sample SD and the distribution-free p50 CI from order statistics (no CI below n = 6), plus a `Unit`
column. It never reports a mean. `runs.csv` also feeds the skill's `build_report.py` unchanged.

### Known biases

- **The detectors favour text.** OCR lines are tight and reliable; flat shapes are found only when
  their edges contrast, and Liquid Glass bars, shadows and blur in the recording make boxes replay
  does not draw, which lowers precision. Comments and keyboard screens have the lowest precision.
- **Glyph boxes depend on the renderer's fonts.** The replay text box is measured with the player's
  font stack on the scoring host, not SF Pro; widths differ by a few percent.
- **Status band.** `ignore_top_pt` is one value for every device; a nav title scrolled into it is
  ignored on both sides.
- **4 fps sampling.** Video labels change on a 250 ms grid, so per-event lag carries ±125 ms of
  quantization, and the image search has flat tops of up to one sample interval.
- **The change detector misses small motion** (a spinner) and counts compression shimmer as none,
  so `missing_in_video` includes replay records whose change is too small to see at 96 px.
- **D is a lower-tail estimate.** p10 assumes the fastest responses render within one frame of the
  touch; responses that animate first make D slightly long, which shifts `lag_ms` early.
- **Screen labels are text-only.** Screens whose replay has no readable text (SwiftUI `drawn`
  text, sheets not captured) read `unknown` or the screen beneath, which is the replay's real
  failure but also the classifier's limit.
- **Token sets, not counts.** Repeated words count once per frame.

### Privacy check

`privacy_check.py <run dir> --scenario ../drive/scenario-privacy.json` checks a run of the `privacy-v1` scenario, which opens the Replay Lab's UIKit and SwiftUI login screens, types on the system keyboard and taps beside a one-time-code field while it edits. It reads the scenario's `privacy` block and writes `eval/privacy.json`, exiting 1 on any failure:

- `never_sent`: passwords, one-time codes, a card number and the text of `.mask` and `.hide` views. None may appear in any record, whatever the masking.
- `sent_unmasked_when_masking_is_none`: the email addresses. They must appear when text masking is `none`, which shows the check would see a leak, and must not appear when it is `all` or the SDK's default (`drive/run.py --arm default`, which sets no privacy).
- `typed_by_keyboard_taps`: the field text the key taps produce. With text masking `none`, seeing it proves the taps reached the keyboard.
- `no_touches_during`: steps whose taps must leave no touch sample and no click: the key taps, which the out-of-process keyboard receives, and the tap while a sensitive field edits, which replay drops.

Control steps, such as opening a screen, must record touches, so a run with touches off fails rather than passing vacuously. At the SDK's default privacy touches are off, so there the run must record no touch sample at all.

### Leak check

**`privacy_leaks.py`** checks the run's exported records against text the device showed.

```mermaid
flowchart LR
  A[Recording and OCR caches] --> B[Screen words]
  C[Records and joined web batches] --> D[Strings and syntax spans]
  B --> E[Check every occurrence]
  D --> E
  E --> F[Privacy report]
  classDef input fill:#fff2cc,stroke:#000,color:#000
  classDef analysis fill:#cfe2f3,stroke:#000,color:#000
  classDef output fill:#f4cccc,stroke:#000,color:#000
  class A,C input
  class B,D,E analysis
  class F output
```

`privacy_leaks.py <run dir> [--screens <screens file>] [--ground-truth <run dir> ...]` samples the recording at 2 fps below `ignore_top_pt` and adds each `--ground-truth` run's OCR cache. It keeps Tesseract words at confidence 50 or more with at least four characters after stripping surrounding punctuation. Matches are case-sensitive, bounded by non-alphanumerics, in string values of resource attributes, record attributes and JSON bodies.

The report distinguishes fixed vocabulary (resource attributes, snapshot and mutation `scr`, wireframe `lb`, tag names, RDFa vocabulary and viewport metadata) from content. For web records the scanner also checks the exact position of each match:

- The HTML doctype, fixed DOM enumerations and verified asset metadata are structural. A URL's host qualifies only in a URL field with the current document's scheme, host and effective port. Paths, queries, fragments and off-origin hosts still count.
- The [`otel.safe-area` SDK label](https://github.com/williazz/opentelemetry-swift/blob/689b484d73e8de9945f7b536de39a7f9155b1035/Sources/Instrumentation/SessionReplay/WebKit/script/capture.js#L211-L221) qualifies only on a type-5 event with exactly four numeric insets. Other custom labels and any payload text still count.
- On SVG elements, `fill` and `stroke` must contain a single [paint keyword](https://www.w3.org/TR/SVG2/painting.html#SpecifyingPaint): `none`, `currentColor`, `context-fill` or `context-stroke`. In `fill="url(#none)"`, the fragment still counts. An `@media` value must match its own feature: `hover: none` qualifies, `orientation: none` does not.
- In a grammar-valid [`@font-face` source](https://www.w3.org/TR/css-fonts-4/#src-desc), only the `format()` and `local()` function names qualify. The scanner still checks the arguments and URL against the same content and asset rules. For example, `local("local")` still fails a `local` match.
- Chromium's CSSOM checks declaration names offline. `css-tree` parses selectors and matches values against each property's grammar, including grid tracks. Captured styles never run in the browser. In `grid: "auto" auto / auto`, the quoted area name still fails an `auto` match even though both track keywords are structural. IDs, classes, comments, free identifiers and arbitrary URLs remain in scope.
- A transition target must name a CSSOM property. A platform font must occupy a whole `font-family` list entry, not a substring or a custom `@font-face` declaration. In `::part()` and generated color variables, only the function name qualifies, not its arguments. The scanner checks the generated names against the [SDK's syntax](https://github.com/williazz/opentelemetry-swift/blob/689b484d73e8de9945f7b536de39a7f9155b1035/Sources/Instrumentation/SessionReplay/WebKit/script/private-css.js#L206-L221).

The scanner writes `eval/privacy-leaks.json` and exits `1` for any content match, exported image bytes (`session.replay.resource` `d`), touch samples (`tch`) or missing measurement. Clicks are reported only. A run needs a replay snapshot and recording. A web placeholder or web event also requires a full rrweb document with a populated `body`. An empty shell, metadata alone or an incomplete chunk batch cannot pass. A native-only tour needs no document.

After `eval/ci/setup.sh`, `"$PY" eval/privacy_controls.py` runs the synthetic positive and opposite controls without a device.

## Examples

### Self-test on the synthetic fixture

`fixtures/make_fixture.py` writes a hand-made `logs.jsonl` (two snapshots and two mutations,
viewport 390×844 at 3x, touches on three records), renders it with `render.js` at 20 fps, adds
Gaussian noise (σ 4), scales to 0.5x (584×1266), encodes a 30 fps H.264 MP4 whose first frame is
1350 ms after `run.json`'s declared start, and writes a `revyl/timeline.json` whose action times
place each touch 800 ms before its pixels (a synthetic video latency).

```bash
$PY eval/fixtures/make_fixture.py                 # rewrites eval/fixtures/synthetic (78 KB)
cp -r eval/fixtures/synthetic /tmp/fx
$PY eval/score_run.py /tmp/fx                     # touch anchor + latency
$PY eval/score_run.py /tmp/fx --align image       # image search from the declared start
```

Result: D = 800.0 ms (truth 800) and an aligned video start equal to the true start; with
`--align image`, offset 1300 ms (truth 1350). Layout p50 IoU 0.84, recall@0.5 0.96, precision@0.5
0.63; text recall 0.91, precision 0.90; SSIM 0.98; screen agreement 0.97; 0 of 4 changes missing
either way. Rendering the fixture at 4 fps instead (`--render-fps 4`) makes the recording itself up
to 250 ms stale, and the image search lands one render interval early (1100 ms).

### Unit tests

```bash
python3 -m pytest eval
$PY eval/test_eval.py
```

## Specifications

- Percentiles: Hyndman and Fan type 7, [doi:10.2307/2684934](https://doi.org/10.2307/2684934).
- Median CI from order statistics: Le Boudec, *Performance Evaluation of Computer and Communication
  Systems*, Theorem 2.1, [doi:10.1201/b16328](https://doi.org/10.1201/b16328).
- SSIM: Wang et al., 2004, [doi:10.1109/TIP.2003.819861](https://doi.org/10.1109/TIP.2003.819861).
- Pixel diff: pixelmatch 5.3.0, [`index.js`](https://github.com/mapbox/pixelmatch/blob/v5.3.0/index.js),
  with its YIQ distance from Kotsarenko and Ramos, "Measuring perceived color difference using YIQ
  NTSC transmission color space in mobile applications", 2010.
- Wireframe format: `../replay-player.js` (format `wireframe`, version 1).

## Compatibility

| Component | Version used |
| - | - |
| Python | 3.12 with [`requirements.txt`](requirements.txt) |
| Node | 24, with `@napi-rs/canvas` 0.1.65 from `../package.json` |
| tesseract | 5.3 |
| ffmpeg | 6.1 (fixture only) |

## Related

- [`../replay-player.js`](../replay-player.js) and [`../render.js`](../render.js)
- `Sources/Instrumentation/SessionReplay/docs/eval/thesis.md`, the expected answers
- Billy's `benchmark-report` skill, for the report built from `runs.csv`
