# Thesis: `CoreMLInstrumentation` against the Core ML instrument

Written before the first measured run. Scored by `score/coreml.py`. Every gated rule must hold on each of the two
iPhone 17s, or the branch fails.

## Signal

`CoreMLInstrumentation` (dev/instruments-coreml) wraps five public class methods of `MLModel` (load with and
without a configuration, asynchronous load, compile, asynchronous compile) and records one `ios.coreml.load` or
`ios.coreml.compile` span for the outermost call, with `ios.coreml.model.name`, `ios.coreml.compute_units` (when a
configuration is passed), `ios.coreml.async`, and `error.type` plus error status on failure. No OTel semantic
convention covers on-device model loading, so the names use the `ios.coreml.*` namespace.

Not covered, with reasons in the README: predictions (handed to private engine classes; a span per prediction would
cost more than many models' inference), the compute unit that actually ran (no public API), `MLModelAsset` loads.

## Arms

- **on**: dev/instruments-coreml-eval, Release, `CoreMLInstrumentation` installed (the default).
- **off**: the same build with `EVAL_COREML=off`, for overhead only.

## Truth

1. The calls the app made: `truth` signposts (`kind=coreml`) around each compile and load.
2. The Core ML instrument's `coreml-os-signpost` table: its load and compile intervals. The simulator records none
   (pilot: 0 rows, and no `com.apple.coreml` signposts), so this truth is device-only.

## Scenario `coreml` (20 s recording)

The app writes a 156-byte neural network (y = 2x over 4 values), compiles it, loads it synchronously with
`cpu_only`, `all` and `cpu_and_gpu`, loads it asynchronously, and fails one load on a missing file: 6 calls per run.
After each successful load it runs 20 predictions and marks any output other than 2x.

## Rules (per phone, n = 5 runs of `coreml` with `on`)

1. **Recall.** Every call (30 per phone) has one span of the right name starting within 5 ms of its `truth` signpost.
2. **No duplicates.** No span without a call. (The simulator pilot found two per asynchronous or unconfigured load
   before the outermost-call fix.)
3. **Attributes.** Every span has the right model name, compute units, `ios.coreml.async`, and `error.type` exactly
   on the failed load.
4. **Time.** Against the `truth` signposts, |start error| and |end error| p95 ≤ 2 ms.
5. **No behaviour change.** No `coreml prediction-mismatch` or `coreml missing-model-loaded` mark in any run, and no
   crash (the pilot caught one: an asynchronous completion passed on as non-escaping).
6. **Instrument.** Every load or compile interval the Core ML instrument records has a span within 50 ms, with
   |start error| p95 ≤ 5 ms and |duration error| p95 ≤ 5 ms. Reported only if the instrument records no load or
   compile interval on the phone.

## Overhead (per phone, `tour-noreplay`, n = 5 with `on` and 5 with `off`)

7. The tour loads no model, so the cost is the five method swaps at install: added CPU ≤ 0.01 cores, footprint
   ≤ +2 MB (medians), no added hangs, no added OTLP bytes.

## Expected

Rules 1–7 hold. Simulator pilot at dev/instruments-coreml@1118ebde (n = 2): recall 12/12, 0 extra spans, attributes
12/12, |start error| p95 0.17 ms, |end error| p95 0.02 ms, no marks. Loads of a model `compileModel` returned report
its name without the `_<UUID>` suffix Core ML adds to the temporary copy.
