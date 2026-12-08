# webview_probe

A one-screen Flutter app for the session replay web view eval: a Material `AppBar`, a `webview_flutter` `WebViewWidget` loading an inline page (heading, paragraph, 20-item list, text input, append button) and a `FloatingActionButton` over the web view, which makes the engine composite Flutter content over a platform view.

`otel_eval_telemetry` starts OpenTelemetry and native session replay when the engine registers plugins; `SESSION_REPLAY_WEB_VIEWS=on` turns on `capturesWebViews`. `main()` calls `ReplayEval.start()`, which starts Flutter capture, after `runApp`.

## Build

Both plugins' `Package.swift` files must pin the same `opentelemetry-swift` revision; the build profile rewrites them before `flutter pub get`. See `eval/apps/flutter-webview/revyl.yaml`.

```bash
# .revyl/config.yaml at the repository root: project id plus revyl.yaml's build block
revyl build --build-profile replay-eval --platform ios --json
```
