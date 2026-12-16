# OSLog instrumentation

`OSLogInstrumentation` exports the process's own unified log entries (`os_log`, `Logger`, `NSLog`, and what Apple's
frameworks log inside the app) as OpenTelemetry log records. It is the production counterpart of the `os_log`
instrument in Instruments.

```mermaid
flowchart LR
  app["os_log / Logger / NSLog<br/>(app and its frameworks)"] --> store["OSLogStore<br/>currentProcessIdentifier"]
  store -->|"every 10 s and on entering the background"| bridge["OSLogInstrumentation<br/>level filter, rate limit"]
  bridge --> logs["LoggerProvider<br/>scope io.opentelemetry.oslog"]
```

## Usage

```swift
import OSLogInstrumentation

OSLogInstrumentation.install()
```

Install it after registering the global `LoggerProvider`. The first read starts at the process's launch, so entries
logged before `install` are exported too. Later calls return the installed instance.

## Records

| Field | Value |
| --- | --- |
| Timestamp | the entry's own time |
| Observed timestamp | when the entry was read |
| Severity | fault `ERROR3`, error `ERROR`, default `INFO2`, info `INFO`, debug `DEBUG` |
| Body | the message, with every argument that is not public written as `<private>`, cut to 512 UTF-8 bytes |
| `ios.log.subsystem`, `ios.log.category` | the entry's subsystem and category, when set |
| `ios.log.sender` | the image that logged it, such as `UIKitCore` or the app |
| `thread.id` | the logging thread |
| `ios.log.dropped` | entries the rate limit dropped since the previous record, when any |

The body is rebuilt from the entry's format string. Numbers are written out unless marked `private` or
`sensitive`; strings, objects and data are written only when marked `public`, as in `Logger`'s
`\(value, privacy: .public)` or `os_log`'s `%{public}s`. Everything else is `<private>`, also in the simulator and on
devices with a logging profile, where the unified logging system itself would show it. Only what the developer marked
public leaves the device.

## Configuration

`OSLogBridgeConfig` sets the lowest level exported (default `.error`, which exports errors and faults) and a token
bucket (default 40 records, then one every 4 seconds). One subsystem gets at most half the burst, so a noisy framework
cannot crowd out the app's own entries. Entries below the level are never read. Entries over the limit are counted in
`ios.log.dropped` on the next record.

## Limits

- Debug and info entries are kept only in memory and only briefly, so they can be missed.
- Entries logged in the last seconds before the process is killed are lost.
- `OSLogStore` never returns signposts, so `os_signpost` intervals are not exported.
