# SessionReplayBootstrap

**`eval/bootstrap`**, part of the replay-fidelity eval, packages OpenTelemetry session replay as
one dynamic framework with a C entry point, for iOS apps whose code isn't Swift and can't take a
Swift package: .NET MAUI, NativeScript, Unity and the like. It statically links the fork's
`OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`, `Sessions` and
`SessionReplay` at one pinned revision, and configures them as the SDK's HackerNewsDemo
`Telemetry.swift` does, so `drive/run.py` drives any app that calls it unchanged.

```mermaid
flowchart LR
  P[Package.swift<br/>fork @ revision] --> B[build-xcframework.sh<br/>xcodebuild, macOS]
  S[Sources/SessionReplayBootstrap] --> B
  B --> X[SessionReplayBootstrap.xcframework]
  X -->|NativeReference Kind=Framework| M[.NET MAUI app]
  X -->|linked framework| O[NativeScript, Unity, ...]
  M -->|DllImport __Internal<br/>session_replay_bootstrap_start| R[replay records over OTLP/HTTP]
```

## Syntax

```bash
eval/bootstrap/build-xcframework.sh <out-dir>
SDK_REVISION=<40-char sha> PLATFORMS="simulator device" SIMULATOR_ARCHS=arm64 eval/bootstrap/build-xcframework.sh <out-dir>
```

### Parameters

- `out-dir`
  - : Where `SessionReplayBootstrap.xcframework` goes. Replaced if present.
- `SDK_REVISION` Optional
  - : A full SHA of williazz/opentelemetry-swift that replaces `Package.swift`'s pin in a temporary
    copy.
- `PLATFORMS` Optional
  - : `simulator`, `device` or both (default both).
- `SIMULATOR_ARCHS` Optional
  - : The simulator slice's architectures, `arm64` by default.

### Return value

The xcframework, with a `SessionReplayBootstrap.framework` per platform. Each binary exports
`session_replay_bootstrap_start` (checked with `nm`) and the Objective-C class
`SessionReplayBootstrap` with `+start`. Swift package resource bundles of the dependencies (Swift
Protobuf's privacy manifest) are copied into the framework, where their `Bundle.module` accessors
look.

## Description

Call the entry point once, on the main thread, first in
`application(_:didFinishLaunchingWithOptions:)`. A second call does nothing. It:

1. Reads each setting from the environment, then from launch-argument `UserDefaults`:
   `OTEL_EXPORTER_OTLP_ENDPOINT` (default `http://localhost:4318`), `OTEL_EXPORTER_OTLP_HEADERS`,
   `OTEL_SERVICE_NAME` (default the bundle name), `SESSION_REPLAY` (`off` disables),
   `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES`, `SESSION_REPLAY_TOUCHES`,
   `SESSION_REPLAY_MIN_INTERVAL`, `SESSION_REPLAY_ON_CHANGE`, `SESSION_REPLAY_ANIMATIONS` and
   `SESSION_REPLAY_SCROLL`. Unset settings keep the SDK's defaults: text masked, images as
   placeholders, touches off. `SESSION_REPLAY_TRACE` is read by the SDK itself.
2. Registers a session manager (5 minute timeout), an OTLP/HTTP log exporter behind
   `SessionLogRecordProcessor` and a batch processor, and `SessionEventInstrumentation`.
3. Starts `SessionReplayInstrumentation`.

`SESSION_REPLAY_VIEW_HISTOGRAM=on` is a debug aid: every 5 s for 3 minutes it counts the classes of
every view in the app's windows and of every layer no view owns, maps each class to its nearest
system superclass (the first one outside the app bundle), and emits the histogram as a
`session_replay.view_histogram` log record (scope `session-replay-bootstrap`) and to `NSLog` when it
changed. It shows what UIKit types a framework's views are, and which layers draw outside them.

The framework is dynamic, so its copy of the SDK is the only one in the process; an app that also
links the SDK as a Swift package would load two copies of every class.

## Examples

.NET MAUI, as in [`../apps/myfire`](../apps/myfire/README.md):

```xml
<ItemGroup Condition="$([MSBuild]::GetTargetPlatformIdentifier('$(TargetFramework)')) == 'ios'">
  <NativeReference Include="path/to/SessionReplayBootstrap.xcframework">
    <Kind>Framework</Kind>
    <SmartLink>False</SmartLink>
  </NativeReference>
</ItemGroup>
```

```csharp
static class SessionReplayBootstrap
{
    [DllImport("__Internal", EntryPoint = "session_replay_bootstrap_start")]
    public static extern void Start();
}

// AppDelegate : MauiUIApplicationDelegate
public override bool FinishedLaunching(UIApplication application, NSDictionary? launchOptions)
{
    SessionReplayBootstrap.Start();
    return base.FinishedLaunching(application, launchOptions);
}
```

Objective-C: `[NSClassFromString(@"SessionReplayBootstrap") performSelector:@selector(start)];`

## Compatibility

| Component | Version used |
| - | - |
| SDK | williazz/opentelemetry-swift `6d1f1fa0` |
| Xcode | 27.2 (Revyl image `ios-macos-26-xcode-27.2`); Package.swift needs Swift tools 6.2 |
| Deployment target | iOS 15 |

## Related

- [`../apps/myfire/README.md`](../apps/myfire/README.md), the .NET MAUI app that uses it
- `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`, the configuration it mirrors
