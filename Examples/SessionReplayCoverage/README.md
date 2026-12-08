# Session replay coverage app

**`SessionReplayCoverage`**, an example app beside `HackerNewsDemo`, shows every public UIKit and SwiftUI component, style and rendering modifier on its own screen, one family at a time, so the eval can score session replay per component against the Revyl recording.

## Tour

The app plays the catalog in order. A tap on the **Next tab** (grey, left edge, `Tour.nextTabCenter`, x 9 pt and half the screen height) enters a screen's next state or the next screen. The tab sits in its own window above everything and passes every other touch through.

At launch the app emits one `coverage.catalog` event with the whole catalog as JSON. On each state it emits two `coverage.component` log events through the app's logger provider (`phase` `enter`, then `settled` 1.2 s later). Each carries the screen id, family, state, `ts` (epoch ms), the viewport and every visible region `{id, f: [x, y, w, h]}` in screen points. They are the scoring ground truth. They are app events, not `session.replay.*` records.

## Launch settings

Environment or launch arguments, as `drive/run.py --launch-env` passes them:

| Setting | Effect |
| --- | --- |
| `COVERAGE_TOUR` | Comma-separated family names or screen-id prefixes. Every screen when unset. |
| `COVERAGE_DUMP=1` | Prints `COVERAGE_CATALOG {json}` to stdout at launch, for the scenario generator. |
| `COVERAGE_DEBUG=1` | Outlines every region in orange. Never in measured runs. |
| `COVERAGE_AUTO=<s>` | Advances on a timer, for local checks without taps. |
| `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY*` | As in `HackerNewsDemo`. |

## Adding screens

Each family is one file in `SessionReplayCoverage/Families/`, listed once in `Catalog.families`. A family may split into more files named `<Family>+<Part>.swift`.

- **Screen ids** are `<framework>.<family>.<screen>`, lowercase, such as `uikit.controls.switch`.
- **Region ids** are `<component>#<variant>`. `<component>` is the inventory name in `Examples/SessionReplayPlayer/eval/coverage/inventory.csv`; for a modifier it is the name before the first parenthesis (`blur#r8` covers `blur(radius:opaque:)`).
- **Grids.** `SampleGridViewController` (UIKit) and `SampleGrid` with `hosting(_:)` (SwiftUI) lay samples out in two columns under a title and mark each sample's frame. Mark anything else with `view.coverage(id)`, `.coverage(id)` in SwiftUI, or `Coverage.mark(rect:_:)` for system UI such as the keyboard.
- **States** present, scroll or change traits in `enter`. Use a `gesture` only when there is no programmatic path, such as opening a menu; the scenario performs it after tapping Next.
- **Layout.** iPhone 18 Pro Max, 440 × 956 pt, portrait. Keep content clear of the Next tab (x below 24 pt between y 430 and 526) and of the home indicator.
- **Determinism.** No network, randomness or clock text. Images come from `Resources/` or SF Symbols; video from `Resources/sample-video.mp4`.
