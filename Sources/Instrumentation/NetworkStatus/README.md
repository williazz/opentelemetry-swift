# NetworkStatus

Status: experimental. Names may change in any release.

The **`NetworkConnectivity`** class tracks the device's network connection, from `NWPathMonitor` and, on iOS, `CTTelephonyNetworkInfo`. Two processors stamp the connection on every span and log record, and **`NetworkChangeInstrumentation`** emits a `network.change` event when it changes, so a failed request can be told apart from a lost connection.

```mermaid
sequenceDiagram
  participant Path as NWPathMonitor
  participant Radio as CTTelephonyNetworkInfo
  participant C as NetworkConnectivity
  participant P as Span and log processors
  participant E as NetworkChangeInstrumentation
  Path->>C: path update (wifi, cell, wired, unavailable)
  Radio->>C: radio technology or carrier update (iOS)
  C->>C: new state? (first path is not a change)
  C-->>E: previous, current, time
  E->>E: token bucket: 5 at once, then 1 per 10 s
  E-->>E: network.change, or the latest state when its turn comes
  P->>C: current() at each span start and record
```

Register the processors ahead of the exporters, and install the event instrumentation once:

```swift
import NetworkStatus

let tracerProvider = TracerProviderBuilder()
  .add(spanProcessor: NetworkConnectivitySpanProcessor())
  .add(spanProcessor: BatchSpanProcessor(spanExporter: spanExporter))
  .build()
let loggerProvider = LoggerProviderBuilder()
  .with(processors: [
    NetworkConnectivityLogRecordProcessor(nextProcessor: BatchLogRecordProcessor(logRecordExporter: logExporter))
  ])
  .build()
NetworkChangeInstrumentation.install()
```

Nothing here runs until the app creates one of these: the module keeps its behaviour for apps that only use `NetworkStatusInjector` through the URLSession instrumentation.

## Attributes

Each is left off when unknown. A span or record that already carries one keeps its own value, and a span or record without room for all of them under its attribute limit gets none.

<dl>
<dt><code>network.connection.type</code></dt>
<dd>The interface the current path uses: <code>wifi</code>, <code>cell</code>, <code>wired</code>, <code>unknown</code> (another interface, such as a VPN's own), or <code>unavailable</code> when the path is unsatisfied. Absent before the first path arrives, a few milliseconds after <code>NetworkConnectivity</code> starts.</dd>
<dt><code>network.connection.subtype</code></dt>
<dd>On a cellular path, the data service's radio technology as a semantic-convention value: <code>gprs</code>, <code>edge</code>, <code>umts</code>, <code>hsdpa</code>, <code>hsupa</code>, <code>cdma2000_1xrtt</code>, <code>evdo_0</code>, <code>evdo_a</code>, <code>evdo_b</code>, <code>ehrpd</code>, <code>lte</code>, <code>nrnsa</code> or <code>nr</code>. Absent for a technology Apple adds later.</dd>
<dt><code>network.carrier.name</code>, <code>.icc</code>, <code>.mcc</code>, <code>.mnc</code></dt>
<dd>On a cellular path, the data service's carrier, from <code>CTCarrier</code>. Apple deprecated it in iOS 16 and returns <code>--</code> or <code>65535</code> from some releases on; those are left off.</dd>
</dl>

## Events

### `network.change`

Emitted by `NetworkChangeInstrumentation` under the scope `io.opentelemetry.network-status`, with the time the change was observed as its timestamp.

<dl>
<dt>Attributes</dt>
<dd>The new connection's attributes, above, plus <code>network.connection.previous.type</code> and <code>network.connection.previous.subtype</code>: the connection of the event before it, so a chain of events always joins.</dd>
<dt>When</dt>
<dd>When the type, subtype or carrier changes. The first path after start is not a change.</dd>
<dt>Rate</dt>
<dd>A token bucket, <code>NetworkChangeConfig(burst: 5, interval: 10)</code> by default: up to 5 changes are reported as they happen, then one more every 10 seconds. A change past the limit waits; when its turn comes, only the latest waiting change is reported, and only if it differs from the last report. Over any window of <var>T</var> seconds there are at most 5 + <var>T</var> / 10 events.</dd>
</dl>

## Description

The connection type comes from <code>NWPath.usesInterfaceType</code>, in the order Wi-Fi, cellular, wired. The simulator and a Mac report <code>wired</code> over Ethernet.

`NetworkStatusInjector`, which the URLSession instrumentation calls after a request span starts, keeps its own values (`cell` with uppercase subtypes such as `LTE`, and `unavailable` for a wired path) for compatibility. Once a `NetworkConnectivitySpanProcessor` exists, it leaves a span alone when the span already carries `network.connection.type`, so HTTP spans carry the processor's values.

Records about the past, such as a crash report sent on the next launch, carry the connection at the time they are emitted. Wrap the processors to skip those scopes if that matters.

## Specifications

- [`network.connection.*` and `network.carrier.*`](https://github.com/open-telemetry/semantic-conventions/blob/c5d086c70a51511cc290d562e1fb884a4cad9696/model/network/registry.yaml), OpenTelemetry semantic conventions.
- [`network.change`](https://github.com/open-telemetry/opentelemetry-android/blob/b134b2f34747438e026f5c5710fc9ad2d59f972e/semconv/model/android/events.yaml#L207-L209), OpenTelemetry Android's federated registry. `network.connection.previous.*` is proposed here.

## Compatibility

| Platform | Type | Subtype and carrier |
| --- | --- | --- |
| iOS | Yes | Yes |
| iPadOS, Mac Catalyst, macOS, tvOS, visionOS | Yes | No |
| watchOS | No | No |
