# Thesis: Points of Interest intervals from `SignPostIntegration` on iPhone

Written before the first measured device run. Gap 8 of the REVL-48008 eval: explicit-start spans began about 200 ms
late in Points of Interest, and overlapping spans paired with the wrong end. REVL-48947 fixed both (span ID as the
signpost ID; begin and end through `signpost.description:begin_time` and `end_time`) and proved it on the simulator.
The fix is on fork main as f0130617, in ce5b1300. This thesis is the device gate for it.

Scored by `score/score.py` and `score/poi.py`. Every gated rule must hold on each of the two iPhone 17s and for each
processor, or the gate fails.

## Arms

dev/instruments-points-of-interest-eval (fork main ce5b1300 plus the eval), Release:

- **legacy**: `SignPostIntegration` (the eval's default).
- **modern**: `OSSignposterIntegration`, launched with `EVAL_SIGNPOST=modern`.

## Truth

The `os_signpost` instrument's `OSSignpostIntervals` table: intervals of subsystem `OpenTelemetry`, name `Span`.
Times go on the wall clock through the `sync` signposts.

## Scenarios (n = 5 runs per phone, per processor, per scenario)

- `signpost`: spans of 50, 200 and 500 ms in sequence, a parent with a child, three overlapping spans.
- `hang`: eight main-thread blocks; `device.hang` spans start in the past (explicit start).
- `bgfg`: two background and foreground cycles; `app.resume` and first-draw spans start in the past.

Spans that began before the recording started are censored (Instruments clamps them to t = 0) and excluded.

## Rules (per phone, per processor)

1. **IDs.** Every `OpenTelemetry`/`Span` interval's signpost ID is its span's ID, and its message is the span name.
2. **Recall and precision.** At least 99 % of spans that ended inside the recording have an interval; no interval
   without a span.
3. **Sequential.** |duration error| p95 ≤ 1 ms.
4. **Overlapping.** For each of `eval.span.concurrent.0`, `.1` and `.2`: |begin error| and |end error| max ≤ 1 ms.
5. **Explicit start.** For spans that began inside the recording: |begin error| p95 ≤ 5 ms and |duration error|
   p95 ≤ 1 ms. (Simulator after the fix: p95 0.155 ms legacy, 0.130 ms modern. Before: −200 ms p50.)

## Overhead (per phone, `tour-noreplay`, n = 5, legacy)

6. CPU in `SignPost` frames (score.py's module attribution) p50 ≤ 0.03 s per run (0.002 cores over the 14 s tour),
   with Instruments attached, when signposts are enabled and cost the most.
7. No payload: signposts never reach an exporter.

## Expected

Rules 1–7 hold with errors well under 1 ms. The REV-7266 device run before the fix measured −75 ms begin error for
explicit-start spans on iPhone; after the fix it should match the simulator.
