# Verify identifier bindings, not disclosed names

**Prospective amendment, December 18, 2026 UTC.** The [safe-style check](https://github.com/williazz/opentelemetry-swift/blob/9ab00ba90b89cd03fe3a1a4b5457bfec9db5a902/Examples/SessionReplayPlayer/eval/ci/web-privacy-safe-styles.md) failed literal comparisons of renamed identifiers on Firefox. That result stands. A private name cannot equal its original spelling. This check requires the same resolved relationship, not a wildcard or a missing value.

## Checks and controls

Use the original five inputs, same viewer and browser versions, actions and clocks, three render offsets and all earlier gates, including the two original corruption controls. Keep the reference at `26d68013c7109b63de6197b9d09927e0dbc82685`. The next bundle tested is SHA-256 `77bd31ce8acbe18c401c75e5bfe21feb8a648d3ad29836260cce9dfb383fb2b6`. Re-run capture and replay from scratch. A future source correction must identify its new bundle before testing.

1. For a changed local SVG paint reference, require an opaque fragment, exactly one matching ID in each tree scope, and the same element path, SVG namespace and tag for both targets. Reject a candidate pointing to another element, even when the new target exists.
2. For a changed `styleset()` name, resolve both sides through their `@font-feature-values` source. Require a unique declaration, the same stylesheet owner and nested rule, the same font family and exact ordered feature indices. Confirm the consuming element's font family matches between arms and uses the declared family. Keep unrelated font properties exact. Reject independently a changed feature index and a different source family or stylesheet.
3. For custom HTML elements require a consistent, injective mapping from original custom tag names to opaque custom names at all corresponding paths, in both directions. Standard tags and namespaces must not change. Reject a merged pair of previously distinct tag names and a split mapping of repeated occurrences.

Each corruption starts from a passing pair. Require the corresponding binding check itself to fail, regardless of other effects. A missing or ambiguous target, short comparison, or unexercised control is a failure. Compare every other property and every element's geometry exactly. Keep the [four-app comparative privacy check](https://github.com/williazz/opentelemetry-swift/blob/9ab00ba90b89cd03fe3a1a4b5457bfec9db5a902/Examples/SessionReplayPlayer/eval/ci/web-privacy-safe-styles.md) and native integration requirements unchanged. Do not reopen pixel trials.

## Inherited names

Before the next run: `font-variant-alternates` inherits independently of `font-family`. The first implementation required every element inheriting a name to use the defining family, which rejected 1,035 monospace elements on Firefox even though neither arm used the defining family there. Keep that run recorded as failed. Resolve the source, family and indices exactly as above. Additionally require identical computed family lists and the same active or inactive status for every inherited use. Report both counts and require active use. The name must still resolve to the same source and feature index even where it is inactive. Corrupting the family or index must fail in both groups.
