# Default web-field privacy: release gate

Registered 2026-12-18 UTC before any five-app build or tour. The source change should prevent screen-dependent words from leaving the device in masked web metadata without changing the rendered result under the ordinary unmasked eval profile. This is a leak-fix gate, not a claim about arbitrary sites.

- **Apps and inputs:** use the original signed-out Wikipedia, Firefox, DuckDuckGo, NetNewsWire and Kiwix scenarios at eval `cf1b096e26b778edb4a393e0012eddd75ed8b373`. Only the designated public pages and fresh eval sessions. Do not publish app content, logs, recordings, assets or builds to this repository.
- **Default privacy:** one usable candidate tour per app with no text, image or touch overrides. Confirm a real web document and its target page on film. Run the pinned scanner with its film and the same-app unmasked film ground truth. Require zero gating leaks, zero image bytes and zero touches; require the synthetic planted URL, selector, attribute, CSS, chunked event and other positive controls to fail. Missing capture, missing film or a dead page is not a pass.
- **Unmasked rendering:** ten interleaved blocks per app, each including two independent controls from the same `26d68013c7109b63de6197b9d09927e0dbc82685` build and the candidate. Freeze the candidate and all tool digests before execution. Use viewer `fb2ca01e6b6693ce0497e1daa1dd8066adb3fecd` with actual reconstructed web content (not an empty canvas). At 2 fps, compare pixels on independently reached web page regions against film with the pinned mismatch metric. Within each run, aggregate state medians, then compare run medians. Include missing replay on a filmed page as a rendering failure.
- **Bars:** 10,000 block-bootstrap resamples, seed `477681218`. Both A/A directions must have 95% upper bound ≤ +0.50 percentage points to measure the app; the candidate-minus-pooled-control upper bound must be ≤ +0.50 pp on each measurable app. A noisy app primary cannot clear the release. Use the same bar for reached per-screen guards, retain the registered title/lag, bytes/min and same-Mac walk guards, and report A/A noise before looking at candidate results.
- **Failures:** retain every attempt; one retry in the same slot for independent infra or tour failure. No new threshold, page substitution, post-hoc arm extension or metric change. Stop for an observed leak; do not promote a failed or unmeasured candidate.

The full protocol, eligibility, guard definitions and sealed order are retained with the investigation, identified by SHA-256:

| Artifact | SHA-256 |
| --- | --- |
| Protocol | `8ffc6beb5504536776b2b3d3dd5d7e029d1207f2a2904856588efe21c80e885f` |
| Tour order (CSV) | `8333152826570364d1d52b03ea19d7ecdb144fa4d51381f689ba882a7237d5b5` |
| Schedule generator | `0ba71ca4727a51e3647e93a4020fd4ab5b3526fc9e5436f720459b9a18be0d00` |

## Merge exception, December 18, 2026

The default metadata fix [5b2b3d5c](https://github.com/williazz/opentelemetry-swift/commit/5b2b3d5c178cb3bc0da9992191c7408183f15b77) received explicit approval to merge with an exception. The four-app privacy gate did **not** pass. This decision does not change the registered thresholds or convert earlier failures into passes.

The [last comparison](https://github.com/williazz/opentelemetry-swift/blob/6a2b0219719d3fdfdf24e18c545577c42f05861b/Examples/SessionReplayPlayer/eval/ci/web-privacy-readiness.md) matched all 57 Firefox stylesheet arrivals per arm. All 44 candidate word and field-kind pairs appeared among the reference's 228 pairs. The comparator charged one of 229 reference content pairs on the candidate, at three occurrences. It recognized the grid longhands but not the browser's `grid-template` shorthand. All three occurrences were in a fixed column-sizing keyword after the slash, outside the quoted area names. A synthetic browser check expanded the keyword into `grid-template-columns` and rejected an arbitrary identifier there. Neither arm sent image bytes or touches.

Collection stopped at Firefox. Kiwix, Wikipedia and NetNewsWire were unmeasured on this build at approval. Their previous results apply to a different build. The exception requires fresh default scans on the merged head and immediate reversion if they show page content escaping. DuckDuckGo captured only an empty document in both arms and is excluded, not passed.

The pixel trial was inconclusive because control-to-control variation exceeded its resolution. The replacement [deterministic checks](https://github.com/williazz/opentelemetry-swift/blob/3f5c2a4a5665c159caa54ef6b9111e4e99751d76/Examples/SessionReplayPlayer/eval/ci/web-privacy-bindings.md) passed all ten unmasked record pairs, fifteen masked renders and seven corruption controls.
