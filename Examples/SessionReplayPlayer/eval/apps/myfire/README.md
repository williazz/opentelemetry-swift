# My FIRE Number (.NET MAUI)

**`eval/apps/myfire`**, part of the replay-fidelity eval, pins My FIRE Number, a published App
Store financial-independence planner ([App Store](https://apps.apple.com/us/app/my-fire-number/id6799772608),
[jamesmontemagno/app-fire-calculator](https://github.com/jamesmontemagno/app-fire-calculator), MIT),
and adds the `SessionReplay` SDK to it. It is a .NET MAUI 10 app: Shell tabs and pushes, XAML pages
of `Label`, `Border`, `Entry`, `Slider`, `Switch` and `CollectionView`, LiveCharts 2 charts drawn by
SkiaSharp, and Font Awesome glyphs as icons. It tests replay of a UI that .NET MAUI's handlers map
to UIKit views. It runs offline on its own defaults, so it needs no account and every run sees the
same data.

```mermaid
flowchart LR
  P[pin.json] --> A[apply.sh]
  S[sdk.patch] --> A
  BS[eval/bootstrap] --> A
  A --> C[app checkout + session-replay-bootstrap/]
  C -->|revyl build: dotnet-install, workloads,<br/>build-xcframework.sh, dotnet build| B[simulator .app]
  B -->|drive/run.py + scenario-myfire.json| R[run dir]
  R -->|score_run.py + screens-myfire.json| E[eval/summary.json]
```

## Files

- `pin.json`
  - : The app repository and commit (`main` at b6121f2c, 2026-10-24; the repo has no release tags),
    the architecture, the license with a permalink, the SDK revision, and the .NET SDK, workload set
    and Xcode the build pins.
- `sdk.patch`
  - : `git diff` against the pinned commit. The SDK is a Swift package, which a .NET project
    can't reference, so the app links [`SessionReplayBootstrap`](../../bootstrap/README.md), a
    dynamic framework built from this fork that starts replay and exports a C entry point:
    - `MyFireNumber.csproj`: for `net10.0-ios` only, and only when
      `session-replay-bootstrap/out/SessionReplayBootstrap.xcframework` exists, a
      `NativeReference` (`Kind` `Framework`, `SmartLink` off) to it and the `SESSION_REPLAY`
      define. Without the framework the app builds as before.
    - `Platforms/iOS/SessionReplayBootstrap.cs`: `[DllImport("__Internal")]` of
      `session_replay_bootstrap_start`.
    - `Platforms/iOS/AppDelegate.cs`: calls it first in `FinishedLaunching`, before
      `MauiUIApplicationDelegate` builds the app.
- `apply.sh <app-dir> [sdk-revision]`
  - : Clones the app at the pin, resets its tracked files, applies the patch, and copies
    `eval/bootstrap` to `<app-dir>/session-replay-bootstrap/` with its SDK revision set. Ignored
    files and `.revyl/` are kept. Rerunning it is safe.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-myfire.json`, `screens-myfire.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/myfire/apply.sh ~/myfire
revyl app create --name otel-replay-myfire --platform ios --json
# copy revyl.yaml to ~/myfire/.revyl/config.yaml; fill in project.id (any UUID) and app_id
revyl -C ~/myfire build --build-profile replay --platform ios --json
```

Revyl's build images have Xcode but no .NET, so the profile's `setup_commands` install it:

1. `dotnet-install.sh --version 10.0.404` into `$HOME/.dotnet`.
2. `dotnet workload install ios maui-ios android maccatalyst --version 10.0.404`. The workload set
   10.0.404 carries Microsoft.iOS 27.2.10000, whose `Versions.plist` names
   `RecommendedXcodeVersion` 27.2, so the profile pins `ios-macos-26-xcode-27.2`. (The 10.0.3xx
   bands carry Microsoft.iOS 26.5 for Xcode 26.5.) The csproj lists `net10.0-android` and
   `net10.0-maccatalyst` too, and `dotnet build -f net10.0-ios` still evaluates every target
   framework at restore, so all four workloads must be installed; overriding `TargetFrameworks`
   instead breaks the referenced class libraries' restore.
3. `PLATFORMS=simulator session-replay-bootstrap/build-xcframework.sh session-replay-bootstrap/out`,
   which resolves the fork as a Swift package and builds the framework with `xcodebuild`.

Then `dotnet build app/MyFireNumber/MyFireNumber.csproj -c Release -f net10.0-ios
-p:RuntimeIdentifier=iossimulator-arm64`, and the artifact is
`app/MyFireNumber/bin/Release/net10.0-ios/iossimulator-arm64/MyFireNumber.app`. The .NET build signs
the simulator app ad hoc and embeds `SessionReplayBootstrap.framework` under `Frameworks/`. A cold
build took 4 min 48 s, most of it the workload install.

The app adopted the UIKit scene life cycle (`SceneDelegate : MauiUISceneDelegate`) before the pin,
so an Xcode 27 build launches on iOS 27.

## Scenario

`myfire-v1`, 25 steps over about 87 s on an iPhone 18 Pro Max (440 × 956 pt): an 11 s launch
wait, 21 taps, 3 swipes and one typed name. A fresh install opens on onboarding.

1. Welcome: Get started.
2. About you (a form): type `Alex` in the name `Entry`, close the keyboard, Continue.
3. Your timeline (a `Slider`), Continue; Withdrawal rate, Skip; Choose your starting point,
   Explore on my own: the Home tab.
4. Calculators tab: scroll the list down and back, open Standard FIRE, pick Standalone snapshot
   in the action sheet: a Shell push.
5. On Standard FIRE: switch amounts to Monthly, scroll to the LiveCharts portfolio projection,
   tap it to pin a value, scroll to Save to Plans and save.
6. Plans tab, Profile tab, Settings (a push), toggle Reduce chart motion, back.
7. Accounts tab, Home tab.

## Results

Build `40f4295f`, SDK 6d1f1fa0, seed 49750, n = 3 measured runs plus one with
`SESSION_REPLAY_TRACE=on`. Text recall is the p50 over still frames; pixel diff is the V1 viewer's
(`dev/session-replay-viewer` 2f430817).

| Run | Revyl session | Text recall | Screen agreement | Pixel diff motion / still | Main-thread share | Lag p50 |
| - | - | - | - | - | - | - |
| m01 | 1adb9312 | 1.00 | 0.959 | 0.072 / 0.058 | 0.95 % | 27 ms |
| m03 | d70c6786 | 1.00 | 0.952 | 0.072 / 0.058 | 0.98 % | 14 ms |
| m04 | c31c14a4 | 1.00 | 0.961 | 0.070 / 0.060 | 1.28 % | 30 ms |
| m02 (trace) | c81681f6 | 1.00 | 0.961 | 0.072 / 0.061 | 1.05 % | −28 ms |

All 24 scripted touches matched in three runs (23 of 24 in m04), and video latency D was 1054 to
1067 ms. The trace run walked 225 times with 0 SDK holes, a longest SDK gap of 886 ms (the 0.8 s
`maximumInterval`), and one gap over 1 s held by the app's main thread.

By the frameworks thesis (works: median text recall ≥ 0.80 and screen agreement ≥ 0.80), .NET MAUI
**works**: 1.00 and 0.959.

## Known gaps

What the walk sees, from the `SESSION_REPLAY_VIEW_HISTOGRAM` dump of the running app: MAUI's
handlers make UIKit views. Labels are `MauiLabel` (a `UILabel`), entries `MauiTextField`
(`UITextField`), lists `MauiCollectionView` (`UICollectionView`) with `TemplatedCell2` cells,
buttons `UIButton`, sliders `UISlider`, switches `UISwitch`, layouts `LayoutView` and `ContentView`
(plain `UIView`s), and Shell's tabs and navigation bar are UIKit's own. Text, layout, lists and
navigation replay as in a native UIKit app. What replay misses is drawn into layer bitmaps:

- **`Border` fills and strokes are missing.** A `Border` is a `ContentView` whose background and
  stroke are drawn by a `MauiCALayer` sublayer in `DrawInContext`, with the view's own background
  cleared ([StrokeExtensions.cs](https://github.com/dotnet/maui/blob/8e2547a4707f745a27a7791495b240e756926980/src/Core/src/Platform/iOS/StrokeExtensions.cs#L104-L123),
  [MauiCALayer.cs](https://github.com/dotnet/maui/blob/8e2547a4707f745a27a7791495b240e756926980/src/Core/src/Platform/iOS/MauiCALayer.cs#L85-L98)).
  The walk reads a layer's `backgroundColor`, border and shape path, not its drawn contents, so
  every card, tinted panel and icon circle is gone, while the text on them stays. This app has
  190 `Border`s; the dump counts up to 28 `MauiCALayer`s on one screen.
- **LiveCharts charts are blank.** `SKCanvasView` is a `UIView` that renders a Skia surface in
  `Draw(CGRect)` ([SKCanvasView.cs](https://github.com/mono/SkiaSharp/blob/f568ac94dd768ef9a2f593537cfde2dd0d348ef5/source/SkiaSharp.Views/SkiaSharp.Views/Platform/iOS/SKCanvasView.cs#L79-L114)),
  so its pixels exist only in the layer's backing store. The portfolio projection draws as empty
  space.
- **Icon-font glyphs draw as narrow bars.** The app's icons are Font Awesome code points in
  `Label`s. The SDK sends the text and size but not the font family, so the player draws a
  private-use code point with its fallback font.
- **Liquid Glass platters are see-through**: the action sheet's platter and the tab bar's selected
  pill, as in native apps on iOS 27.
- **Switch thumbs draw as squares.** VLC's switches are also wrong.

Frames are in `~/.capy/work/export/myfire/defects/` on the machine that ran the eval.

## Xamarin

Xamarin isn't built. Xamarin.iOS ended support on 1 May 2024, and its last supported release
pairs with Xcode 15 ([support policy](https://dotnet.microsoft.com/en-us/platform/support/policy/xamarin):
"Xamarin.iOS 16 (compatible with Xcode 15)"); the last package, 16.4.0.23, shipped on 2023-11-14
([DOWNLOADS.md](https://github.com/xamarin/xamarin-macios/blob/main/DOWNLOADS.md)). Revyl's
oldest build image has Xcode 26.2. By mechanism Xamarin.Forms replays like MAUI: its iOS
renderers wrap UIKit views, `LabelRenderer : ViewRenderer<Label, UILabel>`,
`ButtonRenderer : ViewRenderer<Button, UIButton>`, `EntryRenderer` over `UITextField` and
`ListViewRenderer : ViewRenderer<ListView, UITableView>`
([Xamarin.Forms.Platform.iOS](https://github.com/xamarin/Xamarin.Forms/tree/2f8f4864a4d289dc89a6228e2ca9d6a49993e365/Xamarin.Forms.Platform.iOS/Renderers)).
`BoxRenderer` draws its fill in `Draw(RectangleF)`, the same bitmap path as MAUI's `Border`.
Xamarin.iOS apps without Forms are plain UIKit.

## Compatibility

| Component | Version used |
| - | - |
| My FIRE Number | `main` at `b6121f2c` |
| .NET | SDK 10.0.404, workload set 10.0.404 (Microsoft.iOS 27.2.10000, MAUI 10.0.110 workload; the app pins Microsoft.Maui.Controls 10.0.90) |
| Xcode | 27.2 (Revyl image `ios-macos-26-xcode-27.2`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |

## Related

- [`../../bootstrap/README.md`](../../bootstrap/README.md), the framework the app links
- [`../../README.md`](../../README.md), the eval harness
- [`../../../drive/run.py`](../../../drive/run.py)
