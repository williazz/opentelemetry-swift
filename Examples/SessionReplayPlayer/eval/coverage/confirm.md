# Confirmation plan

Written before the confirmation runs, from the screening aggregate (84 runs, builds 935f46ad,
3ff981ca and 45446ac9). Rule and method as in [thesis.md](thesis.md): each defect below is
confirmed when its example variant fails in at least 7 of 10 content-arm runs. Every tour runs
n = 10 per arm (content and private) on build 45446ac9 (source 645714b2), seed 50686.

Frame review of the screening crops before these runs flagged ranks 3 (`UIColor` text) and 13
(`UIContentSizeCategory` text) as likely OCR misses: the replay crop shows the same words. They
stay in the set; the audit reports them separately if they confirm.

| Rank | Component | Defect | Score | Screen | State | Region |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | `UIView.draw` | missing | 3.556 | `uikit.graphics.custom-drawing` | initial | `UIView.draw#gradient` |
| 2 | `stroke` | missing | 3.112 | `swiftui.graphics.shape-strokes` | initial | `stroke#line-join` |
| 3 | `UIColor` | text | 3.0 | `uikit.images.color` | initial | `UIColor#labels` |
| 4 | `UIView.draw` | text | 2.667 | `uikit.graphics.custom-drawing` | initial | `UIView.draw#text` |
| 5 | `UIView.transition` | text | 2.667 | `uikit.graphics.animation` | initial | `UIView.transition#flip` |
| 6 | `WKWebView` | placeholder | 2.667 | `uikit.media.web` | loaded | `WKWebView#article` |
| 7 | `WKWebView` | text | 2.667 | `uikit.media.web` | loaded | `WKWebView#article` |
| 8 | `minimumScaleFactor` | text | 2.667 | `swiftui.text.layout` | accessibility-type | `minimumScaleFactor#half` |
| 9 | `UIBezierPath` | missing | 2.4896 | `uikit.graphics.custom-drawing` | initial | `UIBezierPath#roundedRect-fill` |
| 10 | `CAGradientLayer` | missing | 2.3716 | `uikit.graphics.gradient` | initial | `CAGradientLayer#locations` |
| 11 | `CAShapeLayer` | text | 2.334 | `uikit.graphics.shape` | initial | `CAShapeLayer#curve` |
| 12 | `UIAlertAction` | text | 2.334 | `uikit.presentation.alert` | alert-stacked | `UIAlertAction#stacked-destructive` |
| 13 | `UIContentSizeCategory` | text | 2.334 | `uikit.traits.dynamic-type` | large-default | `UIContentSizeCategory#title` |
| 14 | `UIImageView` | text | 2.334 | `uikit.images.contentmode` | initial | `UIImageView#unclipped` |
| 15 | `glassEffect` | text | 2.334 | `swiftui.styles.glass` | morph | `glassEffect#clear` |
| 16 | `scaleEffect` | text | 2.334 | `swiftui.graphics.transforms` | initial | `scaleEffect#xy` |
| 17 | `transition` | text | 2.334 | `swiftui.animation.transitions` | shown | `transition#push` |
| 18 | `toolbar` | text | 2.286 | `swiftui.navigation.toolbar` | background | `toolbar#stack` |
| 19 | `CALayer.contents` | missing | 2.224 | `uikit.graphics.layer` | initial | `CALayer.contents#image` |
| 20 | `Gradient` | missing | 2.224 | `swiftui.graphics.gradients` | initial | `Gradient#stops` |

Tours:

- `cug`: uikit.graphics.custom-drawing, uikit.graphics.animation, uikit.graphics.gradient, uikit.graphics.shape, uikit.graphics.layer
- `cuo`: uikit.images.color, uikit.media.web, uikit.presentation.alert, uikit.traits.dynamic-type, uikit.images.contentmode
- `csw`: swiftui.graphics.shape-strokes, swiftui.text.layout, swiftui.styles.glass, swiftui.graphics.transforms, swiftui.animation.transitions, swiftui.navigation.toolbar, swiftui.graphics.gradients
