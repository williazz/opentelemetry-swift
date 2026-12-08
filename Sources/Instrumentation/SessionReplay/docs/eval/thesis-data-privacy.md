# Thesis: Wikipedia's Data & Privacy page in replay (REV-7472)

Written before the measured runs.

## Defects and causes, from wsi01 (new7, efc2a44d) against its recording

| t (s) | defect | cause | fix |
|---|---|---|---|
| 6.0–6.9 | page 1's "All the world's knowledge", body and blue "Learn more about Wikipedia" reappear over Data & Privacy | until a display list read completes, the host's previous runs stand in; once page 1's drawing layers are removed, those runs match no layer and fall back to opacity 1 | SDK: drop a text run no drawing layer draws when its host draws text into drawing layers, as image runs already are |
| 5.5–6.9 | Data & Privacy text missing; drawn bars hidden by the viewer | the page's first read takes 7 walks (dlPart 1/6 … dlDone 7/23) at the 6 ms per-walk budget | none: read cost, as ruled before |
| 7.0– | body, "Learn more…" and page 3's text drawn smaller and wrapped differently, page 3 title 8 px low | the viewer adds an 8 px top inset to top-aligned text, and its fit check then shrinks text whose lines fill the frame | viewer: no inset |
| 7.0– | "privacy policy" and "terms of use" drawn black, not as blue links | the SDK sends one colour per text run, from its first character | SDK: additive `sp` colour runs; viewer draws them |
| 5.5–6.9 | next button stays blue with a white chevron | stand-in runs (glass tint, chevron image) from page 1's read | none: read cost |
| 8.3– | divider under "your device:" missing; the rock animates in the recording only | display-list colour fills are not read; the GIF view is captured once | not in this change |

No text on these pages is masked: the eval build's replay profile turns text masking off, and every string in the
records matches the app's word for word. The differences are layout, colour and staleness, not wording.

## Arms and runs

One batch, prefix `wdp`, seed 50100: `new7` (81f40455, efc2a44d) against `new8` (efc2a44d + the two SDK commits,
trace build), 12 runs each. Viewers: `v1hd` (current) and `v1dp` (no top inset, colour runs).

## Rules

- **SDK:** new7 → new8 under `v1dp`: startup window pixel diff CI upper < 0; session median CI upper ≤ +0.5 pp;
  lag p50 CI upper ≤ +100 ms.
- **Viewer:** `v1hd` → `v1dp`, paired on the new8 runs: startup CI upper ≤ 0 and session CI upper ≤ +0.5 pp.

Effects are median differences with 95 % bootstrap CIs, as `startup_effects2.py` computes them.

## Result

| comparison | metric | effect, 95 % CI | rule |
|---|---|---|---|
| SDK new7 → new8 (`v1dp`) | startup pixel diff | +0.15 pp [−0.25, +0.54] | fails: upper not < 0 |
| SDK new7 → new8 (`v1dp`) | session pixel diff | −0.04 pp [−0.27, +0.26] | passes |
| SDK new7 → new8 (`v1dp`) | lag p50 | +18.75 ms [−97, +93] | passes |
| viewer `v1hd` → `v1dp`, new8 runs | startup pixel diff | −0.10 pp [−0.10, −0.09] | passes |
| viewer `v1hd` → `v1dp`, new8 runs | session pixel diff | ±0.00 | passes |

The SDK change failed its preregistered primary. The stale page-1 text is mostly white on a near-white page, so it
moves few pixels and the pixel diff can't see it.

**Post-hoc metric, not preregistered:** the time page 1's text stays in the replay after its layers are removed. It
was 771–4084 ms per new7 run (typically about 1160 ms) and 251–269 ms per new8 run, with one at 733 ms. Every new8
run carries colour runs. The SDK change merged on the Captain's ruling on this evidence, with its guards passing.
Later text-defect theses preregister a defect-specific primary like this one.
