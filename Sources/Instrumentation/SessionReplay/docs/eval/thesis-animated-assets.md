# Thesis: animating linked GIFs closes the Data & Privacy pixel gap (REV-7472 g)

Preregistered 2026-12-08, before the batch it governs. Gates follow CREW.md and the Captain's ruling on the asset link: option 1, a content hash plus an eval-only asset store, with `u` for remote images.

## Defect

The Data & Privacy onboarding page shows `onboarding_data.gif`, 320 × 320 pt, 61 frames of 80 ms, looping. The SDK captures it as a still image whenever its frame changes between walks, so the replay shows a few frames at walk times while the recording plays it at 12.5 fps. Billy's ruling: leave GIF capture alone, but link the assets for offline fetching during replay.

## Change

- **SDK** (`dev/session-replay-animated-assets`): an image view whose image answers SDWebImage's `animatedImageFrameCount` (> 1) and `animatedImageData`, read by selector without linking SDWebImage, sends `ai` on its wireframe: `h`, the SHA-256 of the encoded bytes, hashed once per image on the capture queue; `u`, the http(s) URL it loaded from, without credentials; `mt`, the format; and `st`, the epoch millisecond a loop started, from `currentFrameIndex` and the frame delays. `ai` is sent only when image content is captured and is dropped under masking. It is additive: old viewers ignore it.
- **Viewer** (`dev/session-replay-viewer-animated-assets`): with an asset store (`--assets`, `OTEL_SESSION_REPLAY_ASSETS`, or the element's `assets` attribute), an image with `ai` draws the decoded GIF frame due at `now − st` instead of its recorded frame. Without the asset, the recorded frame stays.
- **Store:** `Examples/SessionReplayPlayer/eval/asset_store.py` copies the animated images in the Revyl build artifact into `<store>/<h>.gif`. Nothing is uploaded from the app.

## Arms and batch

`a0` is the control: `dev/session-replay` 34aca253, Wikipedia build fbc7ac8c. `a1` is the change, bab69830 on that base, build 4ad0619a. Each arm gets 12 runs, interleaved, seed 51600, `--workers 2`, scenario `scenario-wikipedia.json`, default SDK settings. Both arms are scored with one renderer, viewer core 61553381 (`v1ai`), with `OTEL_SESSION_REPLAY_ASSETS` set to a store built from build 4ad0619a's artifact. `a0` sends no `ai`, so the store doesn't touch it.

## Gates (all must pass to merge)

1. **Primary:** mean per-run pixel diff over motion samples whose recording frame is labelled `privacy` (the GIF screen), `a1` − `a0` median difference, 95 % bootstrap CI upper bound below 0.
2. **Bytes/min:** median ratio `a1` / `a0` at most +5 %.
3. **Same-Mac benchmark:** `WalkBenchmarkTests` with base 34aca253 against bab69830, 10 interleaved runs each. A rise in mean walk cost of more than 10 % with a CI excluding 1 blocks.
4. **Other screens:** the pixel diff over every other labelled screen, CI upper bound below +0.5 pp.
5. **Lag:** the replay's lag behind the recording, p50 difference, CI upper bound below +100 ms.
6. **Title loss:** runs that never show the Data & Privacy title before the next tap; `a1` may not exceed `a0` at Fisher one-sided α = 0.1.

## Reported, not gated

- Whether every `a1` run sends `ai.h` on the GIF, and whether it equals the SHA-256 of `onboarding_data.gif` in the artifact.
- The renderer's `animatedImages` origin per run.
- `b_ms`, `e_ms`, walks per run, walk p95, session and startup pixel diff.
- Which other eval apps show animated images, and whether each is bundled or remote.
