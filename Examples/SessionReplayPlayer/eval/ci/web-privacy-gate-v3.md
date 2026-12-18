# Web-field gate v3: omit outbound navigation destinations

**Prospective registration, 2026-12-18 UTC.** Rounds 1 and 2 failed. Do not reinterpret them or reuse their recordings, measurements or builds. This is the final scanner iteration. A failed or unmeasured gate stops release; report the remaining classes instead of revising the scanner again.

## Changes from round 2

The masked capture should retain the current page and same-origin navigation scheme, host, port and masked path shape. It should not disclose destinations on another origin. Compare the resolved address to the page, including custom schemes, not the document's base URL. Keep the asset route and unmasked behavior unchanged.

The only new report-only spans are existing allowlisted CSS pseudo tokens in selector arguments of parsed `:is()`, `:where()`, `:not()` and `:has()` functions. Do not exempt selector identities, operands, function names, other functions, recovered invalid branches, declarations or free strings. Mixed hits still gate. No additions to the [host inventory](https://github.com/williazz/opentelemetry-swift/blob/6eab1bfdbb6698545098c7382675419a87adf7b1/Examples/SessionReplayPlayer/eval/release-v2-hosts.json), schemes or ports. Retain the [v2 field classifications and coverage requirements](https://github.com/williazz/opentelemetry-swift/blob/ccac23619fc18be69ed862cf98fc86d0d2e4653d/Examples/SessionReplayPlayer/eval/ci/web-privacy-gate-v2.md).

## Source and control freeze

The candidate is parent `46b2dd8dc1438bfb8f2550535a9e5be321918ef3` plus the source patch below, Git tree `ae7799fe347fe97abfa215daafb70ca78dc50b73`. Check the tree again on the published candidate. These pins precede execution:

| Artifact | SHA-256 |
| --- | --- |
| SDK patch, including fixture and generated bundle | `263c404f703b93b7cf11fa5a6eb850bfc3421a8624d00557d926d4b3ca9ddbb0` |
| Navigation test delta | `52b47b8ca137a411486e257079aee9c425fa0d8c1fd5a6874eaf42936b9ec178` |
| Integrated Chromium control | `18bda65243f95b374f950680f0061a3a69a48eeff315df70da2789705dfbe0ab` |
| Native harness manifest | `95ce59cf9a55185a90a004b090c29dd416d7d3294d9f660a8796de5f8fc24b8f` |
| Coordinator, receiver, coverage, analysis, prior controls and order manifest | `42ff60b57ee982c5881a2ffc18b89bd32e5d5dda57d3feebe7940422b477d9a6` |
| Fresh queue | `bf0513cf28a4c01ef7904ece08d57db279f8fd5d38e61489e7fc491290e0164c` |

1. On invented fixture pages only, check different schemes, hosts and ports at snapshot and mutation time, including relative links with an external base, against same-origin positive controls. Confirm unmasked destinations, DOM/CSS relationships and asset playback. Run the iOS 27.2 native contract, shared-controller policy transitions, all-traits build and SessionReplay tests. Rerun the same-Mac alternating Release walk benchmark against `26d68013` with ten paired blocks, 320 walks per arm per block and the original stop bar. Distinguish evidence on the candidate from tests actually run on the prior revision.
2. Before running any scanner case, pilot or app build, seal a separate combined manifest with the published candidate SHA, renderer, exact scanner and all controls plus the above queue and tooling. Require the original 15 controls, all 118 v2 checks on the frozen v2 scanner, paired nested selector v3 cases and existing structural controls on v3, and authenticated write-only ingress. Keep the nightly defaults unchanged.
3. Use the [original five-app release contract](https://github.com/williazz/opentelemetry-swift/blob/2fcc8e453bf40f8bdf4cf67f91ab0c776e25f231/Sources/Instrumentation/SessionReplay/docs/eval/thesis-web-field-privacy.md) with v2's film-interval containment rule and fresh v3 queue. Require complete default coverage and zero gating words, image bytes and touches on all five. Add the ten corresponding fresh candidate films' OCR for final privacy adjudication. Measure ten interleaved A0/A1/C blocks per app on the actual reconstructed web interior. Keep the original guards, bootstrap, A/A calibration, blind retry policy and concurrency cap. An initial privacy failure stops further dispatch; a noisy primary cannot pass.
