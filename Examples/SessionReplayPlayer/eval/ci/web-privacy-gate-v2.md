# Web-field gate v2: classify occurrences, not words

**Preregistration, December 18, 2026.** The release candidate stays `46b2dd8dc1438bfb8f2550535a9e5be321918ef3`. Round 1 remains failed. None of its recordings count as round 2 measurements. No SDK change, integration merge, historical rewrite or change to the nightly's existing defaults is authorized by this protocol.

## Change from round 1

Use field kinds and the OCR/OTLP matching contract from eval-ci `31c3063d9dd8af3f7996a44c5260567a91f2f674`, including its distinction between metadata, vocabulary, ID references, and URL-bearing fields. Preserve the existing source-independent resource metadata, fixed SDK labels and literal tag classifications. Never pass `--known-defect-kind` to clear this gate.

Classify **every occurrence** of a matched word separately. Finding the same word anywhere outside the exempt spans fails, including within the very same string. A parser failure or missing context cannot earn an exemption.

| Occurrence | Round 2 handling | Difference from `31c3063d` |
| --- | --- | --- |
| Exact approved public host in the authority's parsed hostname slot in a real navigation URL field | Report only for that fixture app. No suffix match. User information, unapproved host or port, paths, queries and fragments do not gain this exemption. | Nightly labels URL hits but does not distinguish these host occurrences. |
| Fixed CSS grammar in a supported, parsed syntax position | Report only for the frozen vocabulary. Never exempt a user class/ID, selector value, free string, CSS URL path, or unsupported syntax. Only the fixed namespace part of an exactly recognized opaque `data-*` selector is grammar, not its name/value payload. | Nightly labels style and selector fields without identifying individual safe syntax occurrences. |
| Recognized directive of a real viewport meta tag | Report only for the frozen literal directive vocabulary and supported typed values, not arbitrary content appended to a viewport entry. | Nightly marks `content[viewport]` as web vocabulary. Strict mode narrows the exempt span. |
| RDFa, other attributes and text | Use nightly field kinds for reporting; no blanket exception for a value that could be free content. | Nightly groups `property`, `typeof`, `rel`, `rev`, `vocab` and `prefix` under web vocabulary. A field-kind match alone does not excuse arbitrary values here. |

## Clearance

Exact host inventory (the empty set for any other app):

| App | Hosts | Source |
| --- | --- | --- |
| Wikipedia | `en.wikipedia.org`, `commons.wikimedia.org`, `upload.wikimedia.org`, `thumb.wikimedia.org` | [Pinned Wikimedia configuration](https://github.com/wikimedia/wikipedia-ios/blob/18391d6f/WMF%20Framework/Configuration.swift) |
| Firefox, DuckDuckGo | `developer.mozilla.org` | The fixed URL in each app's original `scenario-*.json` at eval `cf1b096e` |
| NetNewsWire | `daringfireball.net` | [Default public feed](https://github.com/Ranchero-Software/NetNewsWire/blob/e4a01acf/Shared/Importers/DefaultFeeds.opml#L8) |
| Kiwix | `opds.library.kiwix.org`, `download.kiwix.org` | [Pinned catalog and archive origins](https://github.com/williazz/opentelemetry-swift/blob/cf1b096e/Examples/SessionReplayPlayer/eval/apps/kiwix/README.md#L10-L11) |

Freeze the exact per-app host inventory and source evidence, grammar table, scanner source, all control cases, fixture/driver/scorer pins and tour schedule in a second immutable manifest **before running any v2 control, pilot or measured tour**. Do not infer hosts or grammar from display words. Positives must gate; negatives must be recognized solely in their specified syntax slots. Pair the same benign marker in allowed and disallowed positions, including mixed occurrences. All 15 original controls must still pass their original expectation.

For the privacy leg, infer recording time from independently logged action request/completion intervals and matched film-timeline actions. Require at least two film samples at least 0.5 seconds apart with the uncertainty interval wholly within the intended reached step **and** the captured visible web-view lifetime. Require on-page landmarks and a complete reconstructed HTML body. Do not count empty records or replace a missing clock with a fitted replay-pixel correlation. This interval-containment test replaces round 1's separate 500 ms maximum clock width. No other outcome-dependent retries or altered film samples.

Run five independent candidate-default privacy tours with non-vacuous filmed target and reconstructed document coverage. Collect the unmasked, actual web-rendered five-app comparison with ten interleaved blocks per app (A0/A1 from the same `26d68013` binary, C from the candidate). Keep the original baseline, comparator, +0.50 percentage-point bar, A/A checks, seeded block bootstrap, guardrails, blinded replacement policy, authenticated collector, and two simultaneous build/session cap from [the original registration](https://github.com/williazz/opentelemetry-swift/blob/2fcc8e453bf40f8bdf4cf67f91ab0c776e25f231/Sources/Instrumentation/SessionReplay/docs/eval/thesis-web-field-privacy.md). Preserve the original pass/fail results separately. One verified remaining content match stops the release; a zero-match record with no reached page cannot pass. Only a passing privacy gate **and** a passing unmasked fidelity round clear the SDK for merged-head verification.
