# Audio session instrumentation

`AudioSessionInstrumentation` emits an event when the app's audio is interrupted, when its audio route changes and
when the media services are lost or reset. It is the production counterpart of the session-level events in
Instruments' Audio Client instrument; the per-cycle I/O load and overloads that instrument shows have no public API
on iOS.

```mermaid
flowchart LR
  session["AVAudioSession<br/>notifications"] --> instrumentation["AudioSessionInstrumentation"]
  instrumentation --> logs["LoggerProvider<br/>scope io.opentelemetry.audio-session"]
```

## Usage

```swift
import AudioSessionInstrumentation

AudioSessionInstrumentation.install()
```

It only listens: it never creates, configures or activates the audio session. The system posts these notifications
only to an app that uses audio, so an app that plays none gets no events. Not available on macOS.

## Events

| Event | When | Attributes |
| --- | --- | --- |
| `ios.audio.interruption` | an interruption begins or ends | `ios.audio.interruption.phase` (`begin`, `end`), `ios.audio.interruption.reason` (begin; not on tvOS), `ios.audio.interruption.should_resume` (end) |
| `ios.audio.route_change` | the audio route changes | `ios.audio.route_change.reason`, `ios.audio.output.previous_port` |
| `ios.audio.media_services.lost` | the media server stopped | none |
| `ios.audio.media_services.reset` | the media server restarted | none |

Interruption and route change events also carry the session as it is then: `ios.audio.session.category`,
`ios.audio.output.port` and `ios.audio.input.port` (`AVAudioSession.Port` raw values such as `Speaker` or
`BluetoothA2DPOutput`), `ios.audio.sample_rate` (Hz), `ios.audio.io_buffer_duration` and `ios.audio.output_latency`
(seconds).

Reasons are snake case: `new_device_available`, `old_device_unavailable`, `category_change`, `override`,
`wake_from_sleep`, `no_suitable_route_for_category`, `route_configuration_change`, `unknown`; for interruptions
`default`, `app_was_suspended`, `built_in_mic_muted`, `scene_was_backgrounded`, `route_disconnected`,
`device_unauthenticated`, `unknown`.
