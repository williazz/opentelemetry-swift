# Thesis: renderer colours for GPU placeholders (REV-7491)

This was written before any run. It follows the Captain's pick of 2026-12-08 20:00Z: rank 1 of the structured-description list.

## Change

`dev/session-replay-surface-colours` ec2eef4e, built on the round-3 default path (568ed109). A GPU placeholder's `bg` is the colour its renderer clears to, when the SDK can read it, before the existing chain (the layer's background, the view's, the nearest enclosing view's):

- `SKView`: its scene's `backgroundColor`.
- `SCNView`: its scene's `background.contents` when that is a `UIColor` or `CGColor`.
- `MTKView`: its `clearColor` when the app changed it from opaque black.

No wire change: `bg` already exists.

**Organic Maps isn't measured.** Its map is a plain `UIView` (`EAGLView`) backed by a `CAMetalLayer`, and its clear colour is set inside drape's C++ render pass ([`metal_base_context.mm:197-201`](https://github.com/organicmaps/organicmaps/blob/master/libs/drape/metal/metal_base_context.mm#L197-L201)). No UIKit, MetalKit or Metal API exposes a render pass's clear colour, so the change can't reach that surface and Organic Maps' records are identical by construction. `testAMetalLayerIsALabelledPlaceholderWithItsBackgroundAndNothingInside` covers that shape.

## Arms (fixture, SessionReplaySurfaces)

| Arm | Build | Launch settings |
| --- | --- | --- |
| D3 | 568ed109 | eval profile |
| K | ec2eef4e | eval profile |

- **Runs:** n = 10 valid runs per arm on Revyl iPhone 18 Pro Max simulators, scenario `surfaces-v1`, interleaved by `drive/batch.py` with seed 49780. Top-ups use seeds from 49781 on.
- **Concurrency:** at most 2 Revyl sessions or builds at once, counting the Mac.
- **Metrics:** as in round 2, scored with viewer 1efac3c7 (on `dev/session-replay-viewer` as cef7e4b8).
- **Validity:** round 2's rule, with its unchecked screens.

Of the fixture's GPU screens, only `sprite` has a renderer colour that differs from today's `bg`: its scene is teal over an `SKView` with no background. `scene` sets its colour on the view, which is already read; `metal` blits without clearing; `opengl`'s clear colour lives in GL state, which this change doesn't read.

## Decision rule

Passes when all hold, K − D3:

- **Primary:** the `sprite` per-screen CI upper bound is < 0.
- **Guards:**
  - the other-screen per-screen CI upper bound (every other fixture screen) is ≤ +0.5 pp;
  - the all-frames CI upper bound is ≤ +0.5 pp;
  - the lag CI upper bound is ≤ +100 ms;
  - K's median bytes per minute is ≤ 1.10× D3's.
- **Same-Mac benchmark:** the fixture built from 568ed109 (base) and ec2eef4e (fix) on one Revyl Mac and one iPhone 18 Pro Max simulator, `SURFACES_TOUR=metal,sprite,scene,opengl`, `SURFACES_AUTO=6`, eval profile, reinstalled before each run, ABAB, 10 runs per arm, 40 s each. The measure is main-thread share, the last record's `st[1]` over the record span. Fix − base above +0.5 pp, with a 95 % CI that excludes 0, blocks.
- Cloud main-thread share is reported, not gated. Title loss isn't measured by this scenario and isn't gated, as in rounds 1–3.

When it passes, ec2eef4e merges onto `dev/session-replay` per CREW.md, after the default path it is built on.

## Predictions

- **`sprite`:** about −60 pp. Round 2's D arm scored 82 % on it; the scene's teal covers most of the screen.
- **Other screens and all frames:** within ±0.5 pp.
- **Same-Mac cost:** below +0.1 pp; it adds two or three Key-Value Coding reads per GPU surface per walk.

## Amendment 1: fixture lag A/A (Captain's ruling after the data, 2026-12-08 22:02Z)

Written after the K − D3 round failed only its lag guard (−51 ms [−232, +124]), and before any A/A run. CREW.md calibrates lag guards with an A/A round before the guard round, and the fixture had none.

- **Arms:** A1 and A2, both the D3 fixture build b6bfb5ea (568ed109), eval profile, n = 10 valid runs each, scenario `surfaces-v1`, interleaved by `drive/batch.py` with seed 49790. Top-ups use seeds from 49791 on.
- **Measure:** lag A2 − A1, as in round 2, with the same bootstrap.
- **Rule:**
  - If the A/A lag CI upper bound is above +100 ms, the lag guard can't resolve on the fixture. Lag is reported, not gated, and rank 1 (ec2eef4e) merges per CREW.md, since its primary and every other guard passed.
  - Otherwise the guard stands and rank 1 fails.
