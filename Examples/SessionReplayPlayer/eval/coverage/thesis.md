# Thesis: UIKit and SwiftUI component coverage of session replay

REVL-49686 (REV-7480). Written before the first measured coverage run; the commit that adds this
file precedes it. Scored by `score_coverage.py` and `aggregate_coverage.py` at this commit.

## Question

For every public UIKit and SwiftUI component, style and rendering modifier on iOS 26/27, where is
`SessionReplay` (`dev/session-replay` at 83bc52c0, default capture settings) wrong or blind, measured
per component region against the Revyl recording, and which defects matter most by how often real
apps use the component?

## Design

- **App**: `Examples/SessionReplayCoverage`, one screen per component, tours per family.
- **Arms**: `content` (text unmasked, images captured: what replay can draw at best) and `private`
  (default privacy, text `.all`, images `.placeholder`: masking correctness only).
- **Devices**: Revyl iOS simulators, iPhone 18 Pro Max, iOS 27.0, a fresh session per run.
- **Screening**: n = 3 runs per arm per tour. **Confirmation**: the 20 highest-ranked defects at
  n = 3 rerun at n = 10 per arm, on tours limited to the screens that show them.
- **Viewer**: v1 `renderAt` from `dev/session-replay-viewer` 9df897b5 (`packages/core`), at the app-clock
  time each recording frame maps to (touch anchor + video latency, as `score_run.py`).
- **Window**: per tour state, from the app's `settled` event (1.2 s after entering) to 300 ms before
  the next state, sampled every 250 ms.

## Defect rules

Per region variant and run, on the medians over its samples:

| Defect | Severity | Fails when |
| --- | --- | --- |
| masking-leak | 5 | `private` arm: a text wireframe in the region carries plain text, or an image wireframe carries content. Either arm: a secure field's text is plain. |
| missing | 4 | Wireframes cover under 5 % of the region (backgrounds 4× its area excluded) and replay ink is under 25 % of the recording's. |
| placeholder | 3 | `p` placeholders cover at least half the region. |
| text | 3 | OCR text recall against the recording is below 0.8. |
| position | 2 | Foreground bounding-box centres differ by more than 4 pt. |
| size | 2 | Foreground bounding-box area ratio outside 0.67–1.5. |
| animation | 2 | The recording changes in at least 30 % of sample steps and replay in under half as many. |
| colour | 1 | Mean foreground Lab distance (CIE76) above 15. |
| appearance | 1 | Region pixel diff above 0.2. |

A variant has a defect when at least half its runs fail. Rank score = frequency share × severity ×
the share of the component's variants with the defect.

**Confirmation rule** (n = 10): a top-20 defect is confirmed when its example variant fails in at
least 7 of 10 runs; otherwise it is reported as not confirmed with its count.

## Predictions

1. Opaque content draws as placeholders: `WKWebView`/`WebView`, `AVPlayerViewController`/`VideoPlayer`,
   `SFSafariViewController`, out-of-process pickers (`PHPickerViewController`, `PhotosPicker`
   presented, document and activity pickers). Grade D.
2. `MKMapView` and SwiftUI `Map` are missing or wrong (tiles drawn by Metal), grade D.
3. Layer-only drawing is mostly lost: `CAGradientLayer`, `CAEmitterLayer`, `CAReplicatorLayer`
   copies, layer shadows and masks; SwiftUI gradients, `MeshGradient`, `shadow`, `mask`, `blur`,
   `blendMode` and the colour filters (`brightness`, `contrast`, `saturation`, `hueRotation`,
   `grayscale`, `colorInvert`, `colorMultiply`) fail colour or appearance. Shaders fail appearance.
4. Transforms (`rotationEffect`, `rotation3DEffect`, `projectionEffect`, `CATransform3D`) fail
   position or size, because wireframes are axis-aligned frames.
5. Continuous animations fail animation with the default `capturesAnimations` off: indeterminate
   `ProgressView`, `UIActivityIndicatorView`, `symbolEffect`, `phaseAnimator`, `TimelineView`.
6. Disabled controls fail colour (alpha not applied); the screening pilot showed a disabled
   `UISwitch` at pixel diff 0.79.
7. Plain UIKit and SwiftUI text, labels, buttons, switches, lists and forms grade A or B: text
   recall at least 0.9 and pixel diff under 0.1 on most variants.
8. Liquid Glass (`glassEffect`, `UIGlassEffect`, glass button styles, iOS 26 tab and navigation bars)
   draws as translucent grey: colour or appearance, never missing.
9. `Canvas` and Swift Charts draw no text replay can read: text fails where they show labels.
10. No masking leak in the `private` arm for UIKit or SwiftUI text views. At least one leak among
    text that apps draw as graphics (`CATextLayer`, `Canvas` text, chart labels) or in system
    presentations (alerts, menus).
