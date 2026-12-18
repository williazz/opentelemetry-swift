# Match stylesheet coverage before comparing web privacy

**Prospective registration, December 18, 2026 UTC.** This is the last collection for [the masked candidate](https://github.com/williazz/opentelemetry-swift/commit/5b2b3d5c178cb3bc0da9992191c7408183f15b77) against [the reference](https://github.com/williazz/opentelemetry-swift/commit/26d68013c7109b63de6197b9d09927e0dbc82685). The preceding Firefox comparison failed. The reference lacked six late stylesheet updates and two fixed CSS matches occurred only on the candidate. Neither the stopped result nor older captures can contribute to this collection.

```mermaid
flowchart LR
  A[Fresh signed-out pair] --> B[Blind sheet inventory]
  B --> C[Film and document coverage]
  C --> D[Common OCR and frozen scanner]
  D --> E[Exact pairs and content roles]
  classDef inputs fill:#fff2cc,stroke:#000,color:#000
  classDef checks fill:#cfe2f3,stroke:#000,color:#000
  classDef result fill:#f4cccc,stroke:#000,color:#000
  class A inputs
  class B,C,D checks
  class E result
```

## Description

The [original tours](https://github.com/williazz/opentelemetry-swift/tree/b22be6c6494e3262bd0e227bc9a577cae09c961d/Examples/SessionReplayPlayer/eval/apps) retain the same actions, order, targets and privacy defaults. Both Firefox tours dwell for 12 seconds following each navigation tap at zero-based steps `5`, `6` and `10`. No extra navigation, reload, script or privacy override runs. The other tours retain their original waits.

Before scoring, the same function processes each stream without arm labels, OCR, URLs or CSS token inspection. Each web view starts a new inventory on a full snapshot and closes it at the next metadata event, full snapshot or end. Owners are `link` nodes in traversal and insertion order, deduplicated by node ID within that snapshot. A nonblank `_cssText` on the owner or a subsequent attribute mutation establishes recorded input coverage, not semantic style equivalence. A masked placeholder counts as an arrival. The deadline is 12 seconds from snapshot time, inclusive, or earlier closure. A later first arrival fails. Sheet updates never count across snapshots.

Every link-bearing inventory must match a profile below. Each listed profile must occur at least once in each stream. Repetitions need not have the same count, but each must qualify. Empty inventories cannot replace required profiles. Both arms need full snapshots and the original independent whole-interval film and complete target-document proof. The profiles come from previous signed-out fixture inventories, not from the new films. An owner index refers to a position among all links, not to a URL, tag attribute or keyword.

| Fixture | Link count | Recorded sheet indices, zero-based and inclusive |
| --- | ---: | --- |
| Firefox | 29 | `0`–`19` |
| Firefox | 26 | `0`–`16` |
| Kiwix | 4 | `1`–`2` |
| Kiwix | 13 | `2`–`12` |
| Wikipedia | 5 | `2` |
| NetNewsWire | 0 | None |

The comparator may recognize shared fixed syntax only in parsed, structurally proved positions. It must reject the same spellings in content positions. Fixed syntax includes standard CSS properties, descriptors, allowed keywords, conditions and pseudo-classes, the fixed prefix of opaque data selectors, and SVG stroke enums on SVG elements. Unknown roles, free strings, URLs, arbitrary attribute text and unproved identifiers remain charged. The release-v3 scanner does not change. No vocabulary exception is keyed to an app, capture, OCR result or measured word.

Both [release rules](https://github.com/williazz/opentelemetry-swift/blob/407a0e5c1bd2839b94a1d54cd535778778ec8696/Examples/SessionReplayPlayer/eval/ci/web-privacy-comparison.md#L26-L28) apply independently on each app:

1. Every exact case-sensitive candidate word/field-kind pair must exist on the reference, including grammar and report-only matches. No cross-app or historical pooling.
2. No candidate content-role match may remain, including unknown roles. Zero image bytes, touch samples and chunk errors are mandatory. The common vocabulary is the union of both fresh default films at 2 fps. No unmasked-film augmentation or pixel round runs.

All 406 original controls, 83 new paired controls and 15 readiness controls must pass before receiver preflight and collection. The additional pairs test accepted syntax against the same words in invalid contexts, identifiers, strings, URLs, variable operands and unproved SVG attributes. They also reject a new grammar pair even when the same word appears in another field on the reference. The runner verifies the frozen source manifest before each invocation. It builds fresh pairs and runs Firefox, Kiwix, Wikipedia and NetNewsWire in that order, one pair at a time. Each pair must clear before the next starts. DuckDuckGo stays excluded for empty capture, not passed.

Only an independently established infrastructure failure or blind target miss before measurement permits one replacement in its original slot. Missing sheet readiness, missing capture on a reached page, or a measured failure ends the experiment. No retry, alternate analysis, retrospective pass or further amendment can clear it. The [binding proof](https://github.com/williazz/opentelemetry-swift/blob/3f5c2a4a5665c159caa54ef6b9111e4e99751d76/Examples/SessionReplayPlayer/eval/ci/web-privacy-bindings.md) and native integration requirements remain in force.

## Specifications

| Input | SHA-256 |
| --- | --- |
| Previous stopped source manifest | `e357584fa5bb11ff488cf3c763432108ddb3be08c0c92ba2190d73761312b705` |
| Eight-slot schedule | `712186bc2550265021df3051fd44f781211918d229e16cccfc73fa50a446d7bb` |
| Release scanner entry point | `0ad124cc266b8a4515027cf1912ce7a29a45b1f42a196887f3849614ff07924a` |
| Collector | `bea5c183740ccd970dccc7ce348451c1db6a72d9208e5bfa116e01f08e685f0a` |
| Readiness check | `9b599115147ac455019b730d0d38144ce432c8d51e1bf7af6b880ce0fafe443d` |
| Readiness controls | `4f7cbad1a9b94538a5d70b801960d20a7075cc2f48f461a31901adbc972d75b9` |
| Pair driver | `c79f6459a790611b27cb2202261382f075000f4fcdce4853e6c644b1f39d1503` |
| Comparator | `fa615b94f225cf1284d31cd552acd994e7983c759b1fe869936bcaaa7ca643b4` |
| Paired controls | `d6dc28556f621b040a9af70d7582218b0e7e3dc87c28f5fb50912d2cfc1cb331` |
| CSSOM adapter | `c89276aa118d1dceab7a2eb2f776b957560b7dd7e17fd7f17928442c20f334a2` |
