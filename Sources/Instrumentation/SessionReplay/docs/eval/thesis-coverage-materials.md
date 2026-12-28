# Thesis: materials, alerts and glass in replay (REV-7480, follow-up fix 1 of 2)

Written before the measured runs. Pilot runs (`pm1`–`pm5`, one run per arm) shaped the change and are
reported only; they don't decide.

## Defect and cause

The remeasure on 5e33d286 (n = 10, tour `rmat`) left alerts and blurs among the worst components:
UIAlertAction 0.927, UIAlertController 0.915, SwiftUI `alert` 0.839, UIVisualEffectView 0.928,
UIBlurEffect 0.310, and glass at 0.40–0.47. Layer trees dumped from the coverage app on iOS 27 show why:

- A `UIVisualEffectView` with a system material holds only a backdrop layer whose filters are
  `luminanceCurveMap`, `colorSaturate`, `colorBrightness` and `gaussianBlur`. Replay painted one light
  fill for every style, so dark styles came out light. Legacy styles (`regular`, `light`, `dark`, …)
  tint with a `_UIVisualEffectSubview` whose `compositingFilter` is `sourceOver`, which `drawShape`
  skipped as if it blended.
- An alert's container is Liquid Glass in a `_GlassGroupView` with a 34 pt radius. Replay drew it as
  a translucent grey circle (radius min/2). Its buttons are `_UIVisualEffectBackgroundView`s whose
  `vibrantColorMatrix` darkens what is under them by 0.12. Replay drew them near-white.
- Glass popovers and menus draw their content first and show it again above the glass through a
  portal layer. An opaque glass fill drawn in layer order would hide that content.

## Change

- **SDK** (`dev/session-replay-fix-materials`), all logs-only, no wire change:
  - A material backdrop is a shape whose `bg` comes from its own filters: the luminance curve's
    straight line through its ends, blended by `inputAmount` and offset by `colorBrightness`, is a
    grey laid over the content at alpha `amount × (1 − slope)`.
  - Layers composited `sourceOver` or `normalBlendMode` are drawn as plain layers.
  - A vibrant material view's fill is its colour matrix applied to the mean colour the already-captured
    wireframes make at a 3 × 3 grid of points across it, or to the system background of its appearance when they make none.
  - Glass is that mean colour under it lightened toward white by `0.2 + 0.5 × luminance` (fitted to pilot
    recordings over grey, colour and black; glass has no colour to read), or a light veil over an
    image. Several glass shapes merged into one backdrop each keep their own SDF element shape. Glass
    without a radius takes the nearest same-size ancestor's radius, else a system platter's 34 pt,
    else a capsule. Glass whose portal shows content walked before it is moved under that content.
  - `UIVisualEffectView` no longer paints a fixed fill of its own; vibrancy views draw nothing.
- **Viewer**: unchanged.

## Arms and runs

- `base` = the coverage app on `dev/session-replay` 96072e22 (branch `dev/session-replay-coverage-m6`);
  `new` = the same plus this change (`dev/session-replay-coverage-mat`). Builds: `base` c1c9dc3e (m6 at dc0954f2), `new` 5c606dea
  (fix 1 at adbec326; the commit adding this file changes no source). Both scored with viewer
  bundle v1cp (`dev/session-replay-viewer-clip-path` 85b4a745), which draws records without `cp` exactly
  as f2f99585 does.
- Tour `cm1`, 19 screens: uikit.presentation.alert, uikit.graphics.blur, uikit.graphics.vibrancy,
  uikit.graphics.glass, uikit.controls.button-glass, swiftui.presentation.alert,
  swiftui.presentation.confirmation-dialog, swiftui.styles.glass, swiftui.graphics.materials-glass,
  uikit.navigation.bars, uikit.navigation.tab-bar-controller, swiftui.navigation.toolbar,
  swiftui.navigation.tabview, uikit.presentation.sheet, swiftui.presentation.sheet,
  uikit.presentation.menu, swiftui.controls.menu, uikit.navigation.search-bar, uikit.presentation.popover.
- 10 runs per arm, interleaved, content arm, seed 51730, at most 2 concurrent Revyl sessions.
- Guard apps: amendment 7.

## Metrics

From `score_coverage.py` and `eval/coverage/compare_fix.py` at scorer eb101dc2.

- **Primary**: per run, the median region pixel diff over rows whose component is one of
  UIVisualEffectView, UIBlurEffect, UIVibrancyEffect, UIVisualEffect, UIGlassEffect,
  UIGlassContainerEffect, UIButton.Configuration, UIAlertController, UIAlertAction, alert,
  confirmationDialog, dialogIcon, dialogSuppressionToggle, GlassEffectContainer, Material,
  backgroundExtensionEffect, glassEffect, glassEffectID, glassEffectTransition, glassEffectUnion,
  interactive.
- **Guard, coverage app**: per run, the median region pixel diff over every other row in the tour
  (bars, tab bars, toolbars, sheets, menus, search, popovers).

## Decision rule

Effects are differences of per-arm medians (new minus base) with 95 % bootstrap CIs (10,000 resamples).
Merge if all hold:

1. Primary: CI upper bound below 0.
2. Coverage guard: CI upper bound ≤ +0.5 pp.
3. The guard apps and the same-Mac capture benchmark pass under amendment 7.

Bytes per minute are reported, not gated: the change sends colours and shapes the old fill already sent.

## Predictions

The primary falls by tens of points: alerts and blurs reach the low single digits, as in the pilots
(alerts 0.91 → 0.03, UIBlurEffect 0.31 → 0.01). Glass falls less, because blur and refraction stay
out of reach. The guard can rise on glass toolbars over saturated scrolled content, where the pilots
moved `toolbarBackground` up 2.8 pp (pm5, one run); if it rises past +0.5 pp, the change does not merge.
