# Paired web privacy: CSSOM declaration names

**Prospective amendment, December 18, 2026 UTC.** The first [paired comparison](https://github.com/williazz/opentelemetry-swift/blob/407a0e5c1bd2839b94a1d54cd535778778ec8696/Examples/SessionReplayPlayer/eval/ci/web-privacy-comparison.md) stopped on shared syntax in Firefox. The explicit declaration registry covered longhands but not every shorthand that a browser serializes. That run remains stopped. A reference-only rescore cannot count toward release.

## Decision rule

Keep the frozen v3 scanner, [candidate](https://github.com/williazz/opentelemetry-swift/commit/5c8f1d64af597832ec946bd69e40fcf38a4e34af), baseline `26d68013c7109b63de6197b9d09927e0dbc82685`, app and viewer revisions, same-app vocabulary union, structural checks, retries, 160-slot schedule and rendering bars unchanged. Require every candidate word/field-kind pair on its baseline and no candidate content-class match. Unknowns are charged as content. Report shared grammar only after positive structural evidence.

Change only the comparator's test for a property name in a parsed declaration or corresponding structured CSSOM update. Require a simple, non-custom property name and verify recognition by the pinned browser using `CSS.supports` and `CSSStyleDeclaration.setProperty` with a synthetic initial value in an isolated offline page. Check font descriptors against a synthetic font-face CSSOM rule. No captured style values or whole sheets enter the browser. Do not extend the previous value grammar to arbitrary properties. No extension to strings, comments, unknown or custom properties, selector identities, URLs, ordinary attribute payloads or arbitrary occurrences of a word in another field.

## Freeze and execution

| Input | SHA-256 |
| --- | --- |
| Prior combined manifest | `1da0e64a0b9402474129981c920fd5e485c12ad25b356aaa90d01f5b64ad577d` |
| Chromium 159.0.8154.6 headless shell | `24eb0a14de64ab0c9c2e283a5512ca817db64af8fd853cdb4d818f19a8e23b9b` |
| CSSOM adapter | `79cf2cebfcf6404e34d36d4ce63c34accfb4dd9f0ebc6e7aee533bd858a3c7e0` |
| Comparator | `2f239c75e8be60c8ba226b592cb98c288bcd195e36cd1b6f0f3cf865a492377a` |
| Paired controls | `e4134ac33eb19c619d3d9405a1202e7f638eb210e3186dad80d505989e154400` |
| Default pair driver | `1259409b8329d4e604ff480b0d4e2346651eb4af89b815e2a1f0f3f6bec6a023` |
| Fresh schedule | `bf10213c4d1d64e51d89ad4dce4891e6c600048a4ac38af74f6f09c8ab0e362b` |

1. Verify the complete manifest before execution. Run all 321 original checks and all 85 paired checks, including serialization of three longhands to the standard `list-style` shorthand. Require both syntax positives and content negatives, then scoped write-only receiver preflight.
2. Run only the pre-existing Firefox pair in reference mode. Never add its films, OCR, results or builds to the new gate.
3. Start from a new root. Build and run fresh signed-out default pairs for Firefox, Kiwix, Wikipedia, NetNewsWire and DuckDuckGo in order. Require both arms' reached film and complete-document evidence with zero image bytes and touches. No later pair starts before the prior provisional comparison clears.
4. Only after all five provisional comparisons clear, measure the original ten interleaved unmasked A0/A1/C blocks on each app, then recheck the privacy pairs with the ten corresponding candidate films. Use the same native proof for the unchanged SDK. No release on missing, noisy or failed primary evidence. If proven common, non-content grammar is misclassified, preserve the stop, correct and refreeze the tool before a fresh experiment. Do not promote a rescore.
