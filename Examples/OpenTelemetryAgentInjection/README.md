# OpenTelemetryAgentInjection

**`OpenTelemetryAgentInjectable`** packages `OpenTelemetryAgent` and `OpenTelemetryAgentAutoStart` as one dynamic framework. A simulator app that was never built with the SDK loads it through `DYLD_INSERT_LIBRARIES` and is configured entirely by `OTEL_*` environment variables.

```mermaid
flowchart LR
  B["build.sh"]:::b --> F["OpenTelemetryAgentInjectable.framework"]:::y
  F -->|"SIMCTL_CHILD_DYLD_INSERT_LIBRARIES"| L["simctl launch"]:::b
  E["SIMCTL_CHILD_OTEL_*"]:::y --> L
  L --> A["unmodified app process"]:::p
  A -->|"constructor arms auto-start;<br/>didFinishLaunching starts the agent"| O["OTLP/HTTP collector"]:::b
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
  classDef p fill:#f4cccc,stroke:#000,color:#b45f06
```

The framework holds no code of its own. Its dependency on `OpenTelemetryAgentAutoStart` brings in that product's C constructor, which dyld runs when it loads the image. The constructor adds one observer for `UIApplication.didFinishLaunchingNotification`, and the agent starts there from the environment, as the agent's README describes under [Zero-code start](../../Sources/Agent/OpenTelemetryAgent/README.md#zero-code-start). The `CrashReporting` trait is on, so `crash` installs.

## Build

```bash
./build.sh <out dir>
```

This builds a Release framework for the iOS simulator (arm64 and x86_64), ad-hoc signs it, and prints the path of its binary.

## Inject

```bash
SIMCTL_CHILD_DYLD_INSERT_LIBRARIES=<out dir>/OpenTelemetryAgentInjectable.framework/OpenTelemetryAgentInjectable \
SIMCTL_CHILD_OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318 \
SIMCTL_CHILD_OTEL_SERVICE_NAME=wikipedia \
xcrun simctl launch <udid> <bundle id>
```

`simctl` passes each `SIMCTL_CHILD_` variable to the app without the prefix. Every variable in the agent README's [Environment variables](../../Sources/Agent/OpenTelemetryAgent/README.md#environment-variables) works, such as `OTEL_INSTRUMENTATION_SESSION_REPLAY_ENABLED=false` or `OTEL_LOG_LEVEL=debug`, which logs the start report under subsystem `io.opentelemetry.swift`.

A simulator app built with `CODE_SIGNING_ALLOWED=NO` has no entitlements. If it uses an app group, ad-hoc sign it with only its `com.apple.security.application-groups` entitlement first. Other entitlements, such as `aps-environment` or associated domains, make the simulator kill an ad-hoc signed app at launch.

## What works without a rebuild

Measured on Wikipedia iOS `releases/2026.12.02` (18391d6f) on an iOS 27.2 simulator; see the report for the runs.

| Section | Unmodified app | Why |
| --- | --- | --- |
| `app_launch` | Yes | `app.start` with its phase spans: auto-start hands launch instrumentation the time `didFinishLaunching` was posted. |
| `url_session`, `core_data`, `screen` (UIKit), `vitals`, `sessions`, `session_replay`, `app_hang`, `network`, `signpost` | Yes | They hook system classes and notifications, so they need nothing from the app. |
| `interaction` | Yes, by type path | Taps report `accessibilityIdentifier` when the app sets one, else a path of view types. `interactionWidget(id:)` marks need code. |
| `crash` | Yes, unless the app has its own crash reporter | Two signal and Mach-exception handlers in one process override each other. |
| `metric_kit`, `audio_session`, `core_ml` | Installed | MetricKit delivers nothing on a simulator; the others report only when the app uses those APIs. |
| SwiftUI screen names | Partly | `screen` reads hosting controllers' types, not the names an app passes to `.trackScreen`. |
| `users` | No user ids | Needs the app to call `UserManager`. |
| App-defined spans, logs and attributes | No | Need code. |

## Limits

- Simulator only. A device app can't take `DYLD_INSERT_LIBRARIES`: the variable is honoured only for processes with the `get-task-allow` entitlement, and inserting the framework into the bundle means re-signing it.
- An app that already embeds `opentelemetry-swift` gets two copies of every class. The agent then finds none of the app's own providers, and Objective-C prints duplicate-class warnings. Don't inject into such an app; link `OpenTelemetryAgentAutoStart` instead.
- An app extension is never started: auto-start runs only in a `.app` process.
