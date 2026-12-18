# Paired default privacy and unmasked rendering

**Prospective registration, 2026-12-18 UTC.** The release criterion is now comparative. Previous absolute rounds 1–3 remain failed. This is a new experiment, not a rescore or another revision to the [frozen release-v3 scanner](https://github.com/williazz/opentelemetry-swift/tree/12fb022b9abfbf18b9b5fc9b0ff1130116098323/Examples/SessionReplayPlayer/eval).

## Hypothesis

Restricting navigation attributes to supported elements should remove non-navigation metadata without changing the unmasked rendering. The candidate must introduce **no new word and field-kind pair** and leave **no content-class match**. Shared CSS grammar is reported, not evidence of a content disclosure. These are observations about the designated signed-out public fixtures, not a claim that private sites are safe.

## Pins

The reference for both legs is `26d68013c7109b63de6197b9d09927e0dbc82685`. The SDK candidate is `1da5f60d8a3bbf19eaff67326984e9a4ac0017b3` plus the following source patch, Git tree `4ea957a2c7448ee8d90545a3f97434f97a37e142`. Verify the published tree. Before app builds, comparative controls or tours, seal the published SHA, offline comparison code and controls, receiver, driver, scanner, host inventory, coverage, scoring and schedule in one more immutable manifest.

| Artifact | SHA-256 |
| --- | --- |
| Source patch including navigation checks, generated bundle and documentation | `07111f4fc2bb0f443b074e1cf3f66d0426e5e2e8c24aabcf8c594eaba0adf2eb` |
| Test-only delta | `1da78ec0202c83f2244e4b0dcb1508d1f9f2a9743b957dc36e91a8a2db8f4f5a` |
| Synthetic Chromium control | `7fc236abc11104140edd93e0ab69bb7294d7ba30969bac2cb41b64894c3df9ea` |
| Native harness manifest | `95ce59cf9a55185a90a004b090c29dd416d7d3294d9f660a8796de5f8fc24b8f` |
| Schedule generator | `f7fd3460236d6168fd0f77a041a3cc46d324e3095c743afcad8542a161363f0b` |
| 160 scheduled slots | `bf10213c4d1d64e51d89ad4dce4891e6c600048a4ac38af74f6f09c8ab0e362b` |
| Original v3 tooling manifest | `560376050fde54a8825bcc48c52399337f81a24272eff6ecf982922b31377998` |

## Procedure

1. Check invented inert and real element types in snapshots and mutations. Keep valid same-origin links, forms, citations, SVG references, assets, and unmasked behavior. Verify the all-traits build, iOS 27.2 SessionReplay suite and the same-Mac release benchmark with the prior guard. Verify v1 (15), v2 (118), v3 (188) and paired comparison controls plus scoped write-only HTTPS preflight.
2. Compare **both** SDKs at their ordinary privacy defaults, with no overrides, only on the same original signed-out public fixture scenarios at `cf1b096e26b778edb4a393e0012eddd75ed8b373`. This supersedes the single-candidate privacy design; it does not authorize personal accounts or private data. Use new builds, new independent sessions, and one matched pair at a time: Firefox, Kiwix, Wikipedia, NetNewsWire, DuckDuckGo. Require film and complete web document evidence on both arms under [the whole-interval rule](https://github.com/williazz/opentelemetry-swift/blob/ccac23619fc18be69ed862cf98fc86d0d2e4653d/Examples/SessionReplayPlayer/eval/ci/web-privacy-gate-v2.md). No incomplete chunk sets, image bytes or touches. Limit concurrency to two builds or sessions; stop sessions immediately. Observe the original blind infrastructure or misnavigation retry rule (one, same slot) and five-minute minimum rate-limit backoff. A reached page without valid capture is not a retry.
3. Use the union of eligible words from both 2-fps films as common ground truth. For final adjudication add the ten fresh same-app unmasked candidate film OCR caches equally to both arms. Do not compare unmasked exports for privacy. Run the identical v3 scanner and inventory on both arms, no known-defect exemptions. Compare the full set of exact case-sensitive `(word, field kind)` pairs, including report-only hits; a new pair fails even when the word exists in a different kind. Report raw and gating counts separately, not as the verdict. No cross-app pooling.
4. Independently inspect matched occurrences, not the scanner's truncated examples or a URL-looking whitespace token. Content includes path, query, fragment, off-origin host (relative to the actual page scheme and authority), ID/class/data identities and values, structured payloads, attribute text, user selector identities, free CSS strings and URLs, and prose. Require every baseline content match gone from content slots and no candidate content match. The same word in fixed syntax does not excuse a content occurrence or count as surviving content. Common grammar, page-origin host, fixed element and SDK vocabulary must still satisfy the pair subset. An unverified role cannot pass. Process recordings and field values only in restricted scratch, with offline analysis and count-only output.
5. Stop on failure. If initial comparisons pass for all five, run ten fresh blocks per app of A0/A1 (same reference binary, independent sessions) and C (candidate), under the ordinary unmasked profile. Preserve the [original release bars](https://github.com/williazz/opentelemetry-swift/blob/2fcc8e453bf40f8bdf4cf67f91ab0c776e25f231/Sources/Instrumentation/SessionReplay/docs/eval/thesis-web-field-privacy.md), viewer `fb2ca01e6b6693ce0497e1daa1dd8066adb3fecd`, actual web interior rendering, reached-only screens, both A/A directions, +0.50 pp upper bounds, ten thousand whole-block bootstrap draws and all guardrails. An unmeasured primary cannot pass. No threshold changes or extra arms. Only a passing final comparison and fidelity gate authorize integration verification.
