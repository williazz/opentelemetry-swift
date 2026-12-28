# Thesis: custom-scheme images in replayed web pages (Kiwix)

Written 2026-12-08 before the first measured run. Nothing here changes after that run, except the
build id, which goes in its own commit before the first measured run.

## Change

- **SDK** on `dev/session-replay-webview-assets` at `26097c84`: unless images are blocked, a page
  finds each image that loads through a scheme other than http(s), data, blob or about. That covers
  `img` `src` and `srcset`, `source` `srcset`, SVG `image`, icon links and CSS `url()`. The page
  fetches each one once, hashes it with SHA-256, and sends `{u, h, mt, b}` (URL, hash, MIME type,
  bytes) as an rrweb custom event, `otel.asset`. No image bytes leave the device, and no wire field
  is new.
- **Viewer** on `dev/session-replay-viewer-webview-assets` at `4483b30a`: given an asset store in
  the element's `assets` attribute (`{h}`), the overlay rewrites each hashed URL in the page's
  events to `{h}.<ext>`.
- **Eval:**
  - `asset_store.py --zim` on `dev/session-replay-webview-asset-store` at `bd82c354` fills the
    store from the ZIM the tour downloads: `wikipedia_en_ray-charles_maxi_2026-10.zim`, uuid
    f215c060. It is REVL-47768's store, pending its review.
  - `live_frames.mjs --assets` serves the store beside the page.

## Question

When the viewer has the store, how much closer do Kiwix's ZIM pages replay to the recording?
Today, without the store, the images in those pages show as black or broken tiles.

## Design

Kiwix 3.19.0 runs REVL-49673's tour (`eval/apps/kiwix`, scenario `kiwix-v1`), built on the SDK
under test with `capturesWebViews` and images shown (`SESSION_REPLAY_IMAGES=content`). Ten
measured runs, `kwa-01`..`kwa-10`, use seed 49821. Probes are named `kwap*` and are excluded.

Each run is scored twice from its own logs with `score_two_viewers.sh`, using the same embed at
`4483b30a`:
- `before`: no store.
- `after`: `AFTER_ARGS="--assets <store>"`.

A run whose scenario fails or whose ZIM never reaches the Library stays in the batch and counts as
a failure. It is replaced by the next run, `kwa-11` and on, until 10 runs complete. No more than 4
runs are added.

## Metrics

All are from `motion_score.py --viewer frames` on Linux Chromium live frames at 30 fps:
- `pixel_diff_motion` and `pixel_diff_still`, over the whole frame.
- `text_recall_web_still`.

The paired effect is the median of the 10 per-run differences, `after` minus `before`, with a 95 %
percentile bootstrap CI (10,000 resamples, seed 47800).

Reported only:
- `pixel_diff_web_still` and `pixel_diff_web_motion`.
- `otel.asset` events and their bytes per minute, counted from the logs: what the change adds to
  the wire.
- `logs_wire_bytes_per_min` and `app_cpu_percent_p50`.
- How many of each run's hashed URLs the store holds.

## Decision rule

Merge the SDK and viewer branches if all of these hold:
- **Primary:** the paired `pixel_diff_still` effect has a CI upper bound below 0, and so does the
  paired `pixel_diff_motion` effect.
- **Guard:** the paired `text_recall_web_still` effect has a CI lower bound of at least −0.02.
- **Guard:** `otel.asset` bytes add at most 5 KB per minute (median over runs). No web record
  contains `hunter2`. Failed runs number at most 2.

## Expected answer

- Each run hashes 20–60 images, at under 1 KB per minute of events.
- The store holds every hashed URL.
- `pixel_diff_still` falls by 1–3 pp. Article frames carry the infobox photos and album covers;
  the rest of the tour is native.
- `pixel_diff_motion` falls by less.
- Text recall is unchanged.
