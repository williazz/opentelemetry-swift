# OpenTelemetryAgent

Experimental

**`OpenTelemetryAgent`**, a library in `opentelemetry-swift`, sets up OpenTelemetry for an app in one call. It builds the resource, the tracer, meter and logger providers with their processors and OTLP exporters, and installs every instrumentation the package ships, each on by default. Its configuration follows the OpenTelemetry declarative configuration schema and the `OTEL_*` environment variables.

```mermaid
flowchart LR
  E["OTEL_CONFIG_FILE"]:::y --> L
  F["opentelemetry-configuration<br/>.json / .yaml¹"]:::y --> L
  P["Info.plist<br/>OpenTelemetry"]:::y --> L
  V["OTEL_* variables²"]:::y -.->|no document| L
  L["AgentConfiguration.load()<br/>first document wins"]:::b --> C["AgentConfiguration"]:::b
  K["code"]:::p --> C
  C --> S["OpenTelemetryAgent.start(_:)"]:::b
  A["OpenTelemetryAgentAutoStart<br/>at didFinishLaunching"]:::p --> S
  S --> R["resource, propagators"]:::b
  S --> T["tracer, meter, logger providers<br/>stamping processors, OTLP/HTTP"]:::b
  S --> I["instrumentations<br/>app_hang … core_ml"]:::b
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
  classDef p fill:#f4cccc,stroke:#000,color:#b45f06
```

¹ `.yaml` and `.yml` only when the `OpenTelemetryAgentYAML` product is linked.
² The process environment, then launch arguments, then the Info.plist `OpenTelemetryEnvironment` dictionary. A document reads them only through `${NAME}` substitution.

## Methods

- [`OpenTelemetryAgent.start()`](#opentelemetryagentstart)
  - : Loads the configuration with `AgentConfiguration.load()` and starts the agent. Returns an `AgentStartReport`.
- [`OpenTelemetryAgent.start(_:)`](#opentelemetryagentstart_)
  - : Starts the agent with an `AgentConfiguration`. Returns an `AgentStartReport`.
- `OpenTelemetryAgent.forceFlush(timeout:)`
  - : Exports what the providers the agent set up hold now, waiting up to `timeout` seconds (default `5`) for each. Callable from any thread.
- `AgentConfiguration.load(bundle:)`
  - : Returns the configuration the app ships or its environment sets, as [Precedence](#precedence) describes. Throws `AgentConfigurationError`.

## Properties

- `OpenTelemetryAgent.startReport` Read only
  - : An `AgentStartReport?`: the report of the call that started the agent, or `nil` before one.

## OpenTelemetryAgent.start()

### Syntax

```swift
@MainActor @discardableResult
static func start() throws -> AgentStartReport
@MainActor @discardableResult
static func start(_ configuration: AgentConfiguration) throws -> AgentStartReport
```

### Parameters

- `configuration` Optional
  - : An `AgentConfiguration`. Without it, `AgentConfiguration.load()`.

### Return value

An `AgentStartReport`:

- `providers`
  - : `[String: Outcome]` keyed `traces`, `metrics`, `logs`.
- `instrumentations`
  - : `[String: Outcome]` keyed by section name, such as `app_hang`.

Each `Outcome` is one of:

- `installed`
  - : The agent set it up.
- `installedByHost`
  - : The app had already set it up, so the agent left it alone.
- `disabled`
  - : The configuration turned it off.
- `unavailable(reason)`
  - : It doesn't run on this platform or build, for example `crash` without the `CrashReporting` trait.

### Exceptions

- `AgentConfigurationError.unsupportedFileFormat`
  - : `file_format` isn't `1.x`.
- `AgentConfigurationError.invalid(path:reason:)`
  - : A key holds a value of the wrong type or range, or names an unsupported component, such as `otlp_grpc`.
- `AgentConfigurationError.unreadable(source:reason:)`
  - : A configuration file can't be read or parsed.

The agent sets up nothing when it throws.

## Description

### Lifecycle

Call `start` from `application(_:didFinishLaunchingWithOptions:)`, before the first screen appears and before the app first becomes active, so launch, screen and hang instrumentation see them. Only the first call takes effect; later calls return its report.

### Coexisting with manual installs

Every instrumentation's existing `install()`, `init(configuration:)` and `start()` keeps its behaviour. The agent checks each one before installing it and reports `installedByHost` for what the app set up itself:

- A provider the app registered (anything but the API's no-op default) is kept. The agent then adds no processors to it, so the Users and SignPost sections follow the app's tracer provider.
- A `SessionManager` or `VitalsManager` the app registered is kept.
- An instrumentation the app installed, or a running `SessionReplayInstrumentation`, `InteractionInstrumentation` or `MetricKitInstrumentation`, is skipped.

An app that installs a module by hand after the agent started gets the module's own once-per-process behaviour. For `SessionReplayInstrumentation`, `InteractionInstrumentation` and `MetricKitInstrumentation`, which have no process-wide guard, a second instance runs beside the agent's, exactly as a second manual instance does today. Set that section's `enabled` to `false` when the app starts its own.

### Pipeline

The agent builds what `Examples/HackerNewsDemo`'s `Telemetry.start()` builds by hand:

- **Tracer provider:** `SessionSpanProcessor`, `UserSpanProcessor`, `VitalsSpanProcessor`, `ScreenSpanProcessor`, `NetworkConnectivitySpanProcessor`, the configured processors, then `OSSignposterIntegration`.
- **Logger provider:** the configured processors behind `NetworkConnectivityLogRecordProcessor`, `VitalsLogRecordProcessor`, `ScreenLogRecordProcessor`, `UserLogRecordProcessor` and `SessionLogRecordProcessor`.

Vitals, screen and connectivity stamping skip the `io.opentelemetry.lifecycle` and `io.opentelemetry.kscrash` scopes, whose records describe an earlier time. Vitals also skips session replay records.

Requests to the configured exporter endpoints are never instrumented by `url_session`.

### Precedence

`AgentConfiguration.load()` uses one document, the first it finds:

1. the file `OTEL_CONFIG_FILE` names (or `OTEL_EXPERIMENTAL_CONFIG_FILE`), as an absolute path or one relative to the app bundle; `.json`, `.yaml`, `.yml` or `.plist`;
2. `opentelemetry-configuration.json` in the main bundle, then `.yaml` and `.yml` when `OpenTelemetryAgentYAML` is linked;
3. the `OpenTelemetry` dictionary in the main bundle's Info.plist.

As the declarative configuration specification requires, a document reads variables only through `${NAME}`, `${env:NAME}` and `${NAME:-default}` in its scalar values. `$$` writes a literal `$`. A variable resolves from the process environment, then the launch arguments (`-NAME value`), then the Info.plist `OpenTelemetryEnvironment` dictionary.

With no document, the configuration comes from the `OTEL_*` variables in [Environment variables](#environment-variables), read through the same three layers.

A configuration passed to `start(_:)` in code is used as given.

`OTEL_SDK_DISABLED=true` in the process environment always turns the agent off, even when a document says otherwise. This is a deliberate deviation from the specification, which ignores environment variables when a document is used. It gives operators a kill switch that no shipped file can override.

### Configuration

The document is the declarative configuration schema at `file_format` `1.x`. The agent reads this subset; it logs and ignores any other key, so an older SDK reads a newer document. A known key with a value it can't use throws.

| Key | Values |
| --- | --- |
| `file_format` | Required. `"1.0"` and later `1.x`. |
| `disabled` | `true` sets up nothing. |
| `log_level` | `info`, `debug` or `trace` turns on the SDK's internal debug logging (`OpenTelemetry.setDebugEnabled(true)`), which logs every level to the unified log under subsystem `io.opentelemetry.swift`. Default: errors only. |
| `resource.attributes[]` | `name`, `value`, optional `type` (`string`, `bool`, `int`, `double`, `*_array`). Merged over the SDK's default device, OS and app resource. |
| `resource.attributes_list` | `key=value,…`, percent-decoded. `attributes` wins on a conflict. |
| `resource.schema_url` | Read; not yet applied. |
| `propagator.composite[]`, `propagator.composite_list` | `tracecontext`, `baggage`, `b3`, `b3multi`, `jaeger`, `none`. Default `tracecontext`, `baggage`. |
| `attribute_limits` | `attribute_value_length_limit`, `attribute_count_limit`, for spans and logs. |
| `tracer_provider.sampler` | `always_on`, `always_off`, `trace_id_ratio_based.ratio`, `parent_based.root`. Default `parent_based` with root `always_on`. |
| `tracer_provider.processors[]`, `logger_provider.processors[]` | `batch` (`schedule_delay`, `export_timeout`, `max_queue_size`, `max_export_batch_size`, `exporter`) or `simple` (`exporter`). |
| `meter_provider.readers[]` | `periodic` (`interval`, `timeout`, `exporter`). |
| `exporter` | `otlp_http` (`endpoint`, `headers[]` of `name`/`value`, `headers_list`, `compression` `gzip`/`deflate`/`none`, `timeout`, `encoding` `json`/`protobuf`) or `console`. |
| `instrumentation/development.swift.common.default_enabled` | Whether a section without `enabled` is on. Default `true`. |
| `instrumentation/development.swift.<section>` | `enabled`, plus the options below. |

An omitted provider isn't set up, as in the schema. An omitted value takes the default the SDK component has today, which differs from the specification's in two places: the log `batch.schedule_delay` is 5000 ms, and `otlp_http.endpoint` defaults to `http://localhost:4318/v1/<signal>`. Durations are milliseconds everywhere, including the instrumentation options.

`otlp_http.encoding` and `OTEL_EXPORTER_OTLP_PROTOCOL` set `OtlpConfiguration.exportAsJson`. The SDK's OTLP/HTTP exporters send protobuf whatever it says, so the wire format is `http/protobuf` either way.

| Section | Instrumentation | Options (default = the module's default) |
| --- | --- | --- |
| `app_hang` | `AppHangInstrumentation`: hangs, ANRs, jitter, jank | `hang_threshold`, `stack_trace_threshold`, `anr_threshold`, `jitter_busy_rate`, `jitter_hitch_time_ratio`, `jitter_period`, `poll_interval`, `captures_stack_trace`, `max_frames`, `includes_symbol_names`, `records_hangs_while_traced` |
| `app_launch` | `MincoreLaunchInstrumentation` | `launch_types` (`cold`, `warm`, `resume`, `prewarmed`), `max_launch_duration`, `cold_page_in_ratio`, `first_frame` (`after_activation`, `first_commit`), `records_lifecycle_events` |
| `vitals` | `VitalsManager`: CPU, memory, battery and thread readings, `device.memory.pressure`, memory metrics | `cpu`, `memory`, `battery`, `thread`, `enables_battery_monitoring`, `cpu_expiration`, `memory_expiration`, `battery_expiration` |
| `screen` | `ScreenInstrumentation` | `records_navigation`, `records_time_to_first_draw`, `uikit`, `tracks_hosting_controllers` |
| `sessions` | `SessionManager`, `SessionEventInstrumentation` | `session_timeout`, `max_lifetime`, `restore_persisted_session`, `sample_rate` |
| `crash` | `KSCrashInstrumentation`; needs the `CrashReporting` trait | `max_stack_trace_bytes`, `crash_event_name` (`device.crash`, `app.crash`) |
| `url_session` | `URLSessionInstrumentation`, with connection detail | `semantic_convention` (`old`, `stable`, `dup`), `ignored_class_prefixes`, `max_recorded_payload_size`, `instruments_session_delegates_on_resume` |
| `session_replay` | `SessionReplayInstrumentation`, logs only; iOS | `sample_rate`, `text_masking` (`all`, `inputs`, `none`), `images` (`placeholder`, `content`), `maps` (`placeholder`, `camera`), `video` (`state`, `source`), `minimum_interval`, `maximum_interval`, `main_thread_budget`, `full_snapshot_interval`, `maximum_wireframes`, `maximum_image_dimension`, `records_touches`, `web_view_bytes_per_minute` |
| `interaction` | `InteractionInstrumentation`: taps as `app.widget.click`; iOS | `captures_widget_name`, `captures_coordinates`, `captures_screen_clicks`, `tap_slop` |
| `signpost` | `OSSignposterIntegration`: an `os_signpost` interval per span | none |
| `metric_kit` | `MetricKitInstrumentation` | `use_apple_stacktrace_format` |
| `network` | connectivity on every signal, `network.change` events | `burst`, `interval` |
| `core_data` | `CoreDataInstrumentation` | none |
| `audio_session` | `AudioSessionInstrumentation` | none |
| `core_ml` | `CoreMLInstrumentation` | none |
| `users` | `UserSpanProcessor`, `UserLogRecordProcessor` | none |

Privacy defaults are unchanged. `interaction` records no widget text or tap coordinates unless `captures_widget_name` or `captures_coordinates` is set. It identifies a tapped widget only by its `accessibilityIdentifier`, an `interactionWidget(id:)` mark, or a path of view types. `session_replay` masks all text and replaces images with placeholders by default.

In code, each section also has `configure`, a closure that receives the module's own configuration type after the file's options are applied. It covers options a file can't express, such as `URLSessionInstrumentationConfiguration.shouldInstrument`.

### Environment variables

Without a document, the agent reads the [SDK environment variables](https://github.com/open-telemetry/opentelemetry-specification/blob/v1.63.0/specification/configuration/sdk-environment-variables.md):

- `OTEL_SDK_DISABLED`, `OTEL_LOG_LEVEL`, `OTEL_SERVICE_NAME`, `OTEL_RESOURCE_ATTRIBUTES`, `OTEL_PROPAGATORS`
- `OTEL_TRACES_SAMPLER`, `OTEL_TRACES_SAMPLER_ARG`
- `OTEL_TRACES_EXPORTER`, `OTEL_METRICS_EXPORTER`, `OTEL_LOGS_EXPORTER` (`otlp`, `console`, `none`; default `otlp`)
- `OTEL_EXPORTER_OTLP_[TRACES_|METRICS_|LOGS_]ENDPOINT`, `…_HEADERS`, `…_COMPRESSION`, `…_TIMEOUT`, `…_PROTOCOL` (`http/protobuf`, `http/json`)
- `OTEL_BSP_*`, `OTEL_BLRP_*`, `OTEL_METRIC_EXPORT_INTERVAL`, `OTEL_METRIC_EXPORT_TIMEOUT`
- `OTEL_ATTRIBUTE_VALUE_LENGTH_LIMIT`, `OTEL_ATTRIBUTE_COUNT_LIMIT`

Sections follow the Java agent's naming: `OTEL_INSTRUMENTATION_COMMON_DEFAULT_ENABLED`, and `OTEL_INSTRUMENTATION_<SECTION>_<OPTION>` for every section and option above, upper-cased, such as `OTEL_INSTRUMENTATION_APP_HANG_ENABLED=false` or `OTEL_INSTRUMENTATION_SESSION_REPLAY_TEXT_MASKING=inputs`.

### Info.plist and Xcode

Xcode expands `${…}` and `$(…)` in Info.plist values at build time. Write a substitution the agent should read at launch as `$${NAME:-default}`, which Xcode turns into `${NAME:-default}`.

### Zero-code start

Linking `OpenTelemetryAgentAutoStart` starts the agent with no Swift call. A C constructor adds one observer for `UIApplication.didFinishLaunchingNotification` when the image loads, and nothing else. When that notification arrives, after the app delegate's `didFinishLaunching` returns, auto-start calls `start(AgentConfiguration.load())` only if all of these hold:

- The process is an app, not an app extension.
- Info.plist `OpenTelemetryAutoStart` isn't `NO`.
- `OTEL_SDK_DISABLED` isn't `true` in the process environment.
- A document exists, or an `OTEL_EXPORTER_OTLP_*ENDPOINT` variable is set.

Otherwise it does nothing: no provider, swizzle, thread, file or request. A configuration error is logged and never reaches the app. Because the app's own `didFinishLaunching` runs first, anything it installs by hand is found and kept.

### Injection into a simulator app

`Examples/OpenTelemetryAgentInjection` packages the agent and its auto-start as one dynamic framework. A simulator app that was never built with the SDK loads it through `DYLD_INSERT_LIBRARIES` and is configured by environment. See that directory's README for what does and doesn't work without a rebuild.

## Examples

### Start from code

```swift
import OpenTelemetryAgent

func application(_ application: UIApplication,
                 didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
  var configuration = AgentConfiguration.otlp(endpoint: URL(string: "https://otlp.example.com")!,
                                              serviceName: "Shop")
  configuration.instrumentation.sessionReplay.enabled = false
  configuration.instrumentation.urlSession.configure = { $0.shouldInstrument = { $0.url?.host != "ads.example.com" } }
  let report = try? OpenTelemetryAgent.start(configuration)
  print(report?.description ?? "not started")
  return true
}
```

Result: `providers: logs=installed, metrics=installed, traces=installed; instrumentations: app_hang=installed, … session_replay=disabled, …`

### Bundle a JSON file

`opentelemetry-configuration.json` in the app target:

```json
{
  "file_format": "1.0",
  "resource": { "attributes": [{ "name": "service.name", "value": "Shop" }] },
  "tracer_provider": { "processors": [{ "batch": { "exporter": { "otlp_http": {
    "endpoint": "${OTEL_EXPORTER_OTLP_ENDPOINT:-https://otlp.example.com}/v1/traces" } } } }] },
  "logger_provider": { "processors": [{ "batch": { "exporter": { "otlp_http": {
    "endpoint": "${OTEL_EXPORTER_OTLP_ENDPOINT:-https://otlp.example.com}/v1/logs" } } } }] },
  "meter_provider": { "readers": [{ "periodic": { "interval": 60000, "exporter": { "otlp_http": {
    "endpoint": "${OTEL_EXPORTER_OTLP_ENDPOINT:-https://otlp.example.com}/v1/metrics" } } } }] },
  "instrumentation/development": { "swift": {
    "app_hang": { "hang_threshold": 250, "includes_symbol_names": true },
    "session_replay": { "text_masking": "inputs" }
  } }
}
```

### Start with no code from Info.plist

Link `OpenTelemetryAgentAutoStart` and add:

```xml
<key>OpenTelemetryEnvironment</key>
<dict>
  <key>OTEL_SERVICE_NAME</key><string>Shop</string>
  <key>OTEL_EXPORTER_OTLP_ENDPOINT</key><string>https://otlp.example.com</string>
  <key>OTEL_INSTRUMENTATION_INTERACTION_ENABLED</key><string>false</string>
</dict>
```

## Specifications

- [opentelemetry-configuration schema](https://github.com/open-telemetry/opentelemetry-configuration/tree/d021dfe8f5c63afe9e1efb4f68f06032a757e375/schema), including the `instrumentation/development.swift` section ([instrumentation.yaml](https://github.com/open-telemetry/opentelemetry-configuration/blob/d021dfe8f5c63afe9e1efb4f68f06032a757e375/schema/instrumentation.yaml)).
- [SDK environment variables](https://github.com/open-telemetry/opentelemetry-specification/blob/v1.63.0/specification/configuration/sdk-environment-variables.md).
- [Declarative configuration data model, environment variable substitution](https://github.com/open-telemetry/opentelemetry-specification/blob/v1.63.0/specification/configuration/data-model.md#environment-variable-substitution).

## Compatibility

| Platform | Agent | Auto-start | Notes |
| --- | --- | --- | --- |
| iOS, iPadOS and Mac Catalyst 15+ | Yes | Yes | Every section. |
| visionOS | Yes | Yes | No `session_replay` or `interaction`. |
| tvOS | Yes | Yes | No `session_replay`, `interaction` or `metric_kit`. |
| macOS | Yes | No | No UIKit sections and no auto-start. |
| watchOS | Yes | No | No UIKit sections, `network` or auto-start. |

## Related

- `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`: the same pipeline wired by hand.
- `Examples/OpenTelemetryAgentInjection`: the injectable framework.
- Each instrumentation's own README under `Sources/Instrumentation/`.
