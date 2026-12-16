# Thesis: `AudioSessionInstrumentation` against the Audio Client instrument

Written before the first measured run. Scored by `score/audio.py`. Every gated rule must hold on each of the two
iPhone 17s, or the branch fails.

## Signal

`AudioSessionInstrumentation` (dev/instruments-audio) listens to `AVAudioSession`'s notifications and emits
`ios.audio.interruption`, `ios.audio.route_change`, `ios.audio.media_services.lost` and
`ios.audio.media_services.reset` events under the scope `io.opentelemetry.audio-session`. Interruption and route
change events carry the session then: category, output and input port, sample rate, I/O buffer duration and output
latency. No OTel semantic convention covers audio sessions, so the names use the `ios.audio.*` namespace.

The Audio Client instrument records the HAL's side of the same session: I/O thread starts (with the device's sample
rate), stops and overloads. Overloads and per-cycle load have no public API on iOS, so they have no counterpart.

## Arms

- **on**: dev/instruments-audio-eval, Release, `AudioSessionInstrumentation` installed (the default).
- **off**: the same build with `EVAL_AUDIO=off`, for overhead only.

## Truth

1. The injected session changes: `truth` signposts (`kind=audio`, `expect=<reason>`) around each change.
2. The Audio Client instrument's `audio-hal-client-poi` and `audio-hal-poi` tables: the sample rate of the latest HAL
   I/O thread start.

## Scenario `audio` (26 s recording)

The app plays silence through `AVAudioEngine` with category `playback`, then sets category `playAndRecord`
(expects `category_change`), overrides the output to the speaker (expects `override`), sets category `ambient`
(expects `category_change`), and deactivates the session, 3 s apart. Interruptions and media service resets cannot be
injected, so they are not scored.

The simulator's audio session posts no route change notifications (pilot: 0 from either the bridge or the app's own
observer), so this scenario only means something on a device.

## Rules (per phone, n = 5 runs of `audio` with `on`)

1. **Recall.** Every expected change (3 per run, 15 per phone) has an `ios.audio.route_change` event with the
   expected reason, from the change's start to 1 s after its end.
2. **Precision.** At most one event per run falls outside the expected changes (the system may post one route change
   when the session first activates); none in at least 4 of 5 runs.
3. **Attributes.** Every route change event carries reason, category, output port, sample rate and I/O buffer
   duration.
4. **Sample rate.** Where the Audio Client recorded an I/O thread start with a sample rate before the event, the
   event's `ios.audio.sample_rate` equals it within 1 Hz in at least 95 % of events. Reported only if the instrument
   records no sample rate on the phone.

Reported, not gated: delay from the change to its event.

## Overhead (per phone, `tour-noreplay`, n = 5 with `on` and 5 with `off`)

5. The tour plays no audio, so the bridge only registers four observers: added CPU and footprint within the budgets
   (≤ 0.01 cores, ≤ +2 MB, medians), no added hangs, no added OTLP bytes (0 events).

## Expected

Rules 1–5 hold; events arrive within 50 ms of each change.
