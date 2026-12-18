# Deterministic web-record and masked-rendering checks

**Prospective registration, December 18, 2026 UTC.** The [pixel comparison](https://github.com/williazz/opentelemetry-swift/blob/73c04ae6f82a79eb4752920456678355b6b0dafe/Examples/SessionReplayPlayer/eval/ci/web-fidelity-kiwix-local.md) is inconclusive, not a pass. All four control pairs exceeded the calibration bar. No additional pixel rounds. The privacy decision on four apps stands; DuckDuckGo remains excluded.

## Inputs

Compare `26d68013c7109b63de6197b9d09927e0dbc82685` with `5c8f1d64af597832ec946bd69e40fcf38a4e34af` using the built-in capture bundle from each SDK, not a rebuilt or instrumented sanitizer. Capture in Playwright WebKit 27.2, 440 × 956 CSS px, with a fixed virtual clock, no external network and the native bridge's first-attachment settings. Collect the posted event stream at the JavaScript-to-native boundary. This does not test app lifecycle, native transport or iOS font installation.

Use [Replay Lab's scripted page](https://github.com/williazz/opentelemetry-swift/blob/26d68013c7109b63de6197b9d09927e0dbc82685/Examples/HackerNewsDemo/HackerNewsDemo/ReplayLab.swift#L150-L191), including both frames (a fixed local HTML response at the cross-origin URL), the half-second ticks, a name and password input at 750 ms, and Load more at 1,250 ms. For each public app reconstruct the largest nonempty unmasked full snapshot from its first block A0 session in the local-archive round. Preserve DOM order, shadow roots, inline styles and recorded stylesheet bodies. Make script and network content inert, inline recorded linked sheets as style elements and never fetch a third-party resource. Keep the snapshots and records in private scratch only.

| Input | SHA-256 |
| --- | --- |
| Replay Lab HTML | `f6dc9959513133c71f5453858cf5acb421ed851fa680788ea1737291eac63bf6` |
| Wikipedia, 4,421 body elements | `224f5ad9f44a9220163f90e67a35551a687bc7665fe2e16f543ada706dafe58a` |
| Firefox, 5,196 | `6dc03114ad709df06a176a1f7798bbbb07d1085c79d37f6bc2b2014871691e43` |
| Kiwix, 5,720 | `4bdb8218962f8203103c316ad56a5662ee7d2aeb91db50a305fa047855948142` |
| NetNewsWire, 32 | `4bb392b56318f332b1d54566bab8546dc27b51f6465d6ab2e1abc7b0834a15af` |
| Reference capture bundle | `9af60c5a5b6c05443d74121c53c66afe1e7c9b7851f72280315d57e92cb1ee98` |
| Candidate capture bundle | `b2d1f7ae1c2e4cd789b744bc9ee29eb94c4971998463fee2336a048ebc0a71ef` |
| [Viewer web module](https://github.com/williazz/opentelemetry-swift/blob/3a19393d187343a99f5b3f0d59207127b1f34ec6/web/session-replay/packages/web/src/overlay.ts) | `66cde40d9c26a4d4f146a7889b82327b15c8c2965a70104aa6da4ab09b4d358f` |

## Checks

1. **Unmasked record equality.** For each page, compare `.none` with content images, and `.unmask` under default settings (protect inputs and use placeholder images). Compare every ordered rrweb event, mutation, custom payload and asset entry through 2,500 ms, flushing at the end. Ignore only transport batching, clocks and generated identity values. Canonicalize numeric rrweb node references consistently; preserve all DOM attributes including `id` and class, text, CSS, URLs and event order. An absent full document, dropped batch, incomplete action or unequal stream fails. Control: clone the reference `.none` stream, change one DOM attribute on the Replay Lab banner only, and require that the previously equal self-pair now fails.
2. **Default rendering.** Replay both default `.all` / placeholder records in the same viewer's `WebViewOverlay` on Chromium 159.0.8154.6. Pause at +250, +1,100 and +2,250 ms from attachment. Match every element by tree path, including accessible frames and open shadow roots. Require identical element coverage, display and visibility, positioning, box dimensions and coordinates, colour and background, borders, opacity, transforms, SVG paint and font properties. Compare resolved CSS and geometry exactly, not text glyphs. For each opaque selector emitted in a stylesheet, pair by sheet and nested rule index with its original selector and require the same matched element paths, checking selector lists by branch. A missing pair, inaccessible sheet, missing render or any discrepancy fails. Control: replay two copies of the candidate's masked Lab stream, then break only the mapping of the banner class on the element in one copy. The initial self-pair must match; both the selector and computed-style checks must reject the corruption.

Require both negative controls and all page checks. No post-hoc page removal, masking exception, style tolerance, ignored missing render, or exemption for an unsupported rule that changes the result. On a failure stop before integration, preserve the evidence and report it separately from the privacy finding.
