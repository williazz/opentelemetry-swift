# Two-anchor validation of unsupported masked fills (REV-8161)

This is a new experiment, not a rescore or continuation of tm1. It is registered before opening
a tm2 session. The tm1 one-anchor result is diagnostic only. Its 13 failed F starts are retained
in the delivery record, not replaced with successful starts.

## Fixed inputs and tour

Use the same build-version IDs, explicit `device start` path, launch options, iPhone 18 Pro Max
(iOS 27.0), app fixture `eb101dc2`, viewer `fb2ca01e` and **unmodified** scorer `eb101dc2` as tm1:

- A: SDK `26d68013`, build `cfebfef6-0f98-45ab-80e6-c1b83b324d11`.
- F: SDK `a31971f8`, build `2305f674-0f97-40f3-b54d-c2e6b334927a`.

Only run `swiftui.graphics.shadow-blur-mask`. Wait 8 seconds, tap the inert gutter at (154,370)
between the masked image and masked text, wait 3 seconds, then tap the existing Next control
at (9,478) and wait 2 seconds. Keep the original 10-second flush. Neither the first tap nor a
driver-generated wait may be substituted for a recorded second touch. Do not change the app,
scorer, viewer or coordinates after seeing a measurement. The result sought is **omission of
an unsupported gradient fill**, not rendering glyphs.

## Matched pilot, not part of confirmation

First compare the archived build inputs, install paths and prelaunch histories offline. Then
open at most four sessions, serially: A-content, F-content, A-private, F-private. No replacement
attempts. Require all four to start, reach the fixture, and score. On each run verify:

1. Both distinct touch-downs match both timeline taps in chronological order under the pinned
   scorer's existing 60 ms alignment tolerance. Keep the pair residuals.
2. The settled fixture has the original three region IDs and bounds; the gutter tap does not
   change the fixture before Next. Check recorded frames or region evidence, not the replay
   alone. Confirm the pinned scorer returns values for all three regions.
3. The private recordings are evaluated against the private policy, independently of the pixel
   effect. The SDK must not emit private text, recoverable glyph outlines, mask imagery or new
   identifying payloads for the masked fill.

Record the four pilot outcomes separately. At the first prelaunch failure, stop: do not
continue spending attempts to complete a matched pair. In particular a candidate-only recurrence
requires isolation of the build/start path, not an infra retry. A missing alignment or fixture
also stops qualification. Do not proceed automatically from clean pilots while the original
candidate-only failure skew remains unexplained.

## Confirmation and decision

Only after the pilot qualifies and the startup asymmetry is accounted for, run **at most 40 new
attempts**: ten blocks of four, exactly one A-content, F-content, A-private and F-private in
each, shuffled within each block with seed 8163. Single slot. No retries, substitutions or
make-up runs. Stop at the first prelaunch failure, host-app crash or invalid run: ten valid
observations per cell are then impossible within budget. Preserve every attempt with its
disposition and launch evidence; include no pilot data in the effect estimate.

The [tm1 region gates](thesis-unsupported-gradient-mask.md) and privacy checks are unchanged.
Per-run `mask#text` content pixel difference F − A must have 95% bootstrap upper < 0
(10,000 independent run resamples, seed 8161); F median must be ≤ 18.12%. Independently
gate `mask#gradient` and `clipShape#even-odd` at upper ≤ +0.5 pp each. Require zero private
leaks across complete arms and preserve the even-odd path data/rule and separate image policy.
Report bytes/min and all other screen regions. No unmasked-gradient control is claimed if none
is present. Neither omission nor an unavailable private observation is a successful glyph render.

Keep all 90 ordinary app guards on hold unless confirmation passes, the full privacy proof
is complete and the start skew is resolved. A scored subset cannot qualify the change. Park
if a delivery failure remains unexplained. No fork-main push.

## Result: pilot stopped; candidate parked

Two of four pilot attempts ran. A-content reached the fixture and the pinned scorer matched
both distinct markers, each with a 21.5 ms residual. All 15 regions settled. `mask#text`,
`mask#gradient` and `clipShape#even-odd` retained their bounds and had differences of 82.42%,
84.30% and 4.00%, respectively. F-content did not reach install or launch. Neither private
pilot was attempted. There are no confirmation scores, no complete privacy proof and no
ordinary app-guard results. No failed attempt was replaced.

The failed pilot was routed to the same worker as all 13 tm1 prelaunch failures. The backend
resolved and dispatched the candidate's explicit build version; the worker found its artifact
in local cache, then entered cleanup 157 ms after beginning WebSocket setup, before any
install/launch evidence. It advertised readiness again. The base pilot reached ready on a
different worker which had previously started both SDK versions. This isolates the recurrence
to the prelaunch transport path, not to execution of the SDK. The underlying cancellation
cause and worker recovery are not verified. These placement findings do not waive the stop
rule or establish that the candidate passes. No promotion.
