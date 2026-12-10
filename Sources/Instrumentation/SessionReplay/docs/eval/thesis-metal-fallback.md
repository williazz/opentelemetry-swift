# Thesis: a grey fill for Metal surfaces with no known colour

This thesis was written before any run, following the Captain's ruling of 2026-12-10 13:54Z.

## Defect

REVL-49673's re-baseline found that Flutter apps without the replay plugin replay as solid black. Their pixel diff went from 0.086 to 0.968 on cashew and to about 0.93 on wonderous.

- Before 0fa80478, the native walk drew a `CAMetalLayer` as a placeholder filled `e6e6e6`.
- 0fa80478 replaced that fill with `surfaceBackground`, which returns nothing when no API exposes a colour. f386f53c merged that path onto `dev/session-replay`.
- A Flutter view is a plain view over a `CAMetalLayer`. Neither the view nor its ancestors has a colour, so its placeholder carries no `bg` and the viewer leaves it unpainted.

## Change

`dev/session-replay-metal-fallback` 3f633cdb on `dev/session-replay` dd479d29.

- A surface labelled `metal` whose colour no API exposes gets `e6e6e6` again.
- Video, map and every other surface, and any surface with a readable colour, are unchanged.
- No wire change.

A better fallback than grey, such as the window's background, is out of scope. It can come later as its own gated change.

## Arms

All runs use Revyl iPhone 18 Pro Max simulators and the eval profile, scored with viewer 7c2a14d4, with at most 1 Revyl session at a time.

| Arm | SDK |
| --- | --- |
| B, A1, A2 | dd479d29 (`dev/session-replay`) |
| F | 3f633cdb |

**Primary: cashew and wonderous.**

- Each app has a base and a fix build, made and toured with `eval/ci/run_eval.py` from `dev/session-replay-eval-ci` with `--apps cashew,wonderous --n 3 --sessions 1`. That gives n = 3 runs per arm.
- Measure: all-frames pixel diff, each run's mean `pixel_diff` from `motion_score.py --viewer v1`.
- Effect: the F − B difference of medians, with a 95 % bootstrap CI over runs (10,000 resamples, seed 49820).
- Passes when the upper bound is < 0 on both apps.

The Captain set n = 3 because the expected effect, about −85 pp, is about 10× the noise.

**Guards: Organic Maps and the fixture.**

- Arms A1, A2 and F, n = 10 valid runs each, interleaved by `drive/batch.py`.
  - Organic Maps uses scenario `scenario-organicmaps.json` with seed 49821. All its screens show the map surface.
  - The fixture uses `surfaces-v1` with seed 49822. Its surface screen is `metal`.
- Analysis: `analyze_capped.py`, which scores only each step's scripted window, so a frame counts under a screen only when the run reached that step.
- Validity follows round 2's rule. A tour broken by the app's server is found by a rule applied blind to arm, and is re-run in its own arm.

The bars for F − A1 are:

- surface per-screen CI upper ≤ +0.5 pp;
- other-screen per-screen CI upper ≤ +0.5 pp (fixture only);
- all-frames CI upper ≤ +0.5 pp;
- lag CI upper ≤ +100 ms;
- F's median bytes per minute ≤ 1.10× A1's.

The interleaved A/A pair (A2 − A1) calibrates each guard. A guard whose A/A CI upper exceeds its bar is reported, not gated, and is listed in the results.

**Same-Mac benchmark.**

- The fixture is built from dd479d29 (base) and 3f633cdb (fix) and run on one Revyl Mac and one iPhone 18 Pro Max simulator.
- Settings: `SURFACES_TOUR=metal,sprite,scene,opengl`, `SURFACES_AUTO=6`, eval profile, reinstalled before each run, alternating base and fix (ABAB), 10 runs per arm, 40 s each.
- Measure: main-thread share.
- It blocks if fix − base is above +0.5 pp with a 95 % CI that excludes 0.

## Rule

When the primary and every gated guard pass, 3f633cdb merges onto `dev/session-replay` per CREW.md.

## Predictions

- **cashew and wonderous:** about −85 pp, back to the c614f6f2 baselines.
- **Organic Maps:** within ±0.5 pp. Round 2's A arm drew its map grey and its D arm drew it transparent, and the two were within the bar.
- **Fixture `metal`:** unchanged, because its `MTKView` sits in a view with a background colour.
- **Same-Mac cost:** about 0, since this is one comparison per surface.
