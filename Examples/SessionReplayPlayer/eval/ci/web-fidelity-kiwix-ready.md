# Four-app fidelity with verified archive readiness

**Prospective registration, December 18, 2026 UTC.** The [previous four-app experiment](https://github.com/williazz/opentelemetry-swift/blob/2014409fc2838f9f97b0603f07d2aa7081fb5086/Examples/SessionReplayPlayer/eval/ci/web-fidelity-four-apps.md) stopped unmeasured. Its block-two Kiwix attempts are void, not scores. No prior tour, measurement or validation film enters this round.

## Change

The [Kiwix fixture](https://github.com/williazz/opentelemetry-swift/blob/7efb81326c50aaaf488cac06c14ee1379aa86d1b/Examples/SessionReplayPlayer/eval/apps/kiwix/scenario-kiwix.json) now waits for nine screen checks, including the chosen archive's detail screen, download readiness, the Library entry, Open Main Page, the loaded grid and an article body. A failed or unreadable required check stops the run as broken before scoring. Three separate throwaway tours completed the 29 steps, all nine checks and five nonempty documents each. The binary inputs, gestures, screen anchors and scorer math are unchanged.

## Method

Run 120 new unmasked tours of Firefox, Kiwix, Wikipedia and NetNewsWire, ten interleaved A0/A1/C blocks each. Use the verified public build IDs (same binary for A0 and A1, `26d68013c7109b63de6197b9d09927e0dbc82685`; candidate `5c8f1d64af597832ec946bd69e40fcf38a4e34af`) and the pinned viewer `fb2ca01e6b6693ce0497e1daa1dd8066adb3fecd`. DuckDuckGo is excluded, not passed. Keep the final privacy decision and native walk measurement for this exact SDK.

Order the apps and each trio by the prior SHA-256 ranking method, seed `47768-fidelity-kiwix-ready-20261218`. Seal the complete tools and queue before any measured run. Use fresh sessions and a fresh private result root. Replace an independent infrastructure or target miss once, in its own slot, never a bad measured result; stop if its replacement also fails. Retain all attempt counts. No more than two sessions or builds at once, and at least five minutes backoff on a rate limit.

Preserve all [original definitions and bars](https://github.com/williazz/opentelemetry-swift/blob/2fcc8e453bf40f8bdf4cf67f91ab0c776e25f231/Sources/Instrumentation/SessionReplay/docs/eval/thesis-web-field-privacy.md). Use real mounted web content at 2 fps and the fixed film ROI; charge missing playback 100%. Aggregate reached state medians per run. Resample ten complete blocks jointly 10,000 times, seed 477681218. Evaluate both A/A directions before candidate contrasts. A primary A/A upper bound above +0.50 pp blocks release as unmeasured; require each candidate-minus-pooled-control 95% upper bound at most +0.50 pp. Keep the state, native, lag, title, bytes/minute and native walk guards. No after-the-fact thresholds, exclusions or additional arms.

| Artifact | SHA-256 |
| --- | --- |
| Scheduler | `1a803b68e7ee7f2af2ee7638aa470000f7060a923498ae9ada796da9c1ac60ec` |
| Ordered CSV | `897dd1fa89cc7f32556fe77d933d7a7ef350ca1ebf04d8253397d5efd693f1ae` |
| Web scorer, fixture pin and document-helper import updated | `3b339ad7722063d7786783e73fdd5e968dd48a97d04be18cdc911101009b4f91` |
| Mounted viewer probe | `7aed3d8f32624c8e28fe52c6a9c459205ab9075bd1b3475adb712d005d4bedea` |
| Native, title, lag and volume measurements | `972cf52997e87c89760c5d101495b93486f96ab1948acd700f20be51198afab6` |
| Block analysis | `1012fb4f25a12719024f693af30304190d3ec51cafb9af1bf2f6bd429ac34a3d` |
