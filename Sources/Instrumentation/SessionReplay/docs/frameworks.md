# Session replay UI framework support

**Session replay support by iOS UI framework**: which cross-platform frameworks the logs-based
replay draws, how it sees each one, and what is left. Each verdict comes from the screen
preregistered in [`eval/thesis-frameworks.md`](eval/thesis-frameworks.md), at n ≥ 3 per app on
Revyl iPhone 18 Pro Max simulators.

```mermaid
flowchart LR
  F[UI framework] --> V{Makes UIKit or<br/>SwiftUI views?}
  V -->|yes: MAUI, Xamarin,<br/>NativeScript, KMP native UI| W[View walk<br/>works]
  V -->|no: draws into a GPU surface| E{Engine-tree walker<br/>emits codec v1?}
  E -->|yes: Compose MP, Flutter| W
  E -->|no: Unity| B[Blind: one placeholder<br/>unsupported]
  V -->|web view: Cordova, Capacitor, Ionic| R[rrweb web capture<br/>opt-in]
```

## Matrix

Ranked by App Store apps that bundle each framework's SDK
([42matters, updated 1 Dec 2026](https://42matters.com/sdk-analysis/app-store/top-developer-frameworks-and-no-code-development-sdks);
Unity from its [game engines list](https://42matters.com/sdk-analysis/app-store/top-gaming-and-game-engines-sdks)).
React Native and Flutter rank above all of these and are covered by their own captures.

**Works** means median text recall ≥ 0.80 and screen agreement ≥ 0.80; **blind** means both ≤ 0.20;
**partial** is anything else.

| Framework | App Store apps | Support | Evidence (text recall / screen agreement) | Mechanism |
|---|---|---|---|---|
| Expo | 333.5k | as React Native | Ignite (React Native capture) | React Native views |
| Cordova | 216.8k | works with web capture (`capturesWebViews`, opt-in); blind without it | Outline 1.23.0: .91 / .85 on, 0 / 0 off | one `WKWebView`, recorded as rrweb |
| Unity | 143.7k | **unsupported (blind)** | not measured | see [Unity](#unity) |
| Capacitor | 129.8k | as Cordova | Voyager | one `WKWebView` |
| Xamarin | 39.9k | works by mechanism | not buildable with Xcode 26+ | Forms renderers wrap UIKit views, as MAUI handlers do |
| Ionic | 29.1k | as Cordova or Capacitor | Voyager | runs inside either |
| .NET MAUI | 20.1k | works | My FIRE Number 1.00 / .96; .NET Conf 1.0 / .98; Profitocracy 1.0 / .98 | handlers create UIKit views |
| Kotlin Multiplatform, native UI | 218 of the top 10,000 apps ([Appfigures](https://appfigures.com/resources/insights/20251219?f=4)) | works | BikeShareLive 1.00 / .92 | SwiftUI or UIKit over shared Kotlin |
| Compose Multiplatform | subset of KMP | works with `SessionReplayCompose` | KotlinConf .97 / .97 (0 / 0 without) | Kotlin walker over the layout and semantics tree, codec v1 into `ReplayEmbeddedContent` |
| NativeScript | unranked | partial | OSS Weather .52 / .94 | UIKit views; `drawRect:` canvases replay empty |

Gaps shared with plain UIKit, such as views drawn in `draw(_:)` or `drawInContext:` (MAUI `Border`,
SkiaSharp, NativeScript canvases) and icon fonts in private-use code points, are tracked by the
UIKit and SwiftUI coverage audit, not per framework.

## Unity

Unity is unsupported and replays as one placeholder over `UnityView`, whose layer is a
`CAMetalLayer`. uGUI and UI Toolkit create no views, so the view walk has nothing to read.

- **The SDK is logs-only.** It sends wireframes, never pixel snapshots, so the Metal surface can't
  be captured as an image.
- **An engine-tree walker would need a Unity license.** A C# walker over uGUI and UI Toolkit,
  encoding codec v1 into `ReplayEmbeddedContent` as the Flutter and Compose captures do, would be
  logs-based, but building and evaluating it needs an activated Unity license that the project
  won't get.
- **The accessibility tree is empty in practice.** Unity publishes accessibility nodes only while
  VoiceOver runs (`AssistiveSupport.activeHierarchy` applies only `if (isScreenReaderEnabled ||
  Application.isEditor)`), and shipped uGUI apps build no hierarchy.

## See also

- [`eval/thesis-frameworks.md`](eval/thesis-frameworks.md): the preregistered screen
- `eval/thesis-compose.md` on `dev/session-replay`: the Compose capture result
- `Examples/SessionReplayPlayer/eval/apps/<app>/` on `dev/session-replay-eval-<app>` branches: build
  recipes and tours
