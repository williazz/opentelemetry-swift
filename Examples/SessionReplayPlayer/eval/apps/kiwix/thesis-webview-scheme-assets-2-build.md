# Kiwix build for the scheme-asset thesis, round 2

Addendum to `Sources/Instrumentation/SessionReplay/docs/eval/thesis-webview-scheme-assets-2.md`
(`dev/session-replay-webview-assets` at `0a664241`), committed before the first measured run
(`kwa2-01`). Nothing else about the design changes.

| Field | Value |
| --- | --- |
| Revyl app | `otel-replay-kiwix` (`0003ab0c-3ceb-455d-ae91-8c0bbde33b1c`) |
| Build version id | `a98968f5-135c-4cf0-84da-c9afc84682f6` |
| Build job id | `85e2ecb8-bec5-437c-82d0-739721b9250e` |
| SDK revision | `0a664241d34cefbce74a12c2f253add9ce120ea4` (`fc259618` plus the round 2 thesis) |
| Viewer embed | `web/session-replay/embed/` at `0439adfa`, both arms |
| Asset store | as in round 1: 627 entries, `asset_store.py --zim` at `5d135883` |
| Scenario | `kiwix-v2`, `eval/apps/kiwix/scenario-kiwix.json` at `c6a15923` |
| Probes (excluded) | `kwa2p1`..`kwa2p4` (fault diagnosis, v1 timing plus a Library revisit), `kwa2p5`..`kwa2p8` (`kiwix-v2`) |

**`kiwix-v2` fix:** wait 14 s on the notification prompt so the download finishes and registers
behind it, then decline (the Downloads wait drops from 20 s to 8 s, so the run length is
unchanged).

Diagnosis: in round 1 the download always completed, but in 7 of 14 runs the ZIM was never added to
the library: the catalog page reverts to "Download" and the Library says "No ZIM files found",
and revisiting the Library does not recover it (`kwa2p2`). In `kiwix-v1` the download always
finishes a few seconds after the prompt is declined, as the app returns to the foreground; about
half those registrations are lost (the mechanism inside Kiwix is not established). With `kiwix-v2`
the download finishes while the prompt is up: 4 of 4 probes (`kwa2p5`..`kwa2p8`) showed "Open Main
Page" before the decline and a populated Library.

Probe `kwa2p5` checks: `otel.asset` events carry `{o, a}` (4 events), 145 hashed URLs with no URL
reported twice, all 145 hashes in the store, and the store-backed replay shows the main page grid
and the infobox photo where the storeless replay shows broken tiles.

Batch: `kwa2-01`..`kwa2-10`, seed 49822, `SESSION_REPLAY_WEB_VIEWS=on`, `SESSION_REPLAY_IMAGES=content`,
one Revyl session at a time; failures are replaced from `kwa2-11`, up to `kwa2-14`.
