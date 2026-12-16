# OSLog instrumentation

`OSLogInstrumentation` exports the process's own unified log entries (`os_log`, `Logger`, `NSLog`, and what Apple's
frameworks log inside the app) as OpenTelemetry log records. It is the production counterpart of the `os_log`
instrument in Instruments.

```mermaid
flowchart LR
  app["os_log / Logger / NSLog<br/>(app and its frameworks)"] --> store["OSLogStore<br/>currentProcessIdentifier"]
  store -->|"every 10 s and on leaving the foreground"| bridge["OSLogInstrumentation<br/>level filter, rate limit"]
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
| Body | the composed message, cut to 512 UTF-8 bytes |
| `ios.log.subsystem`, `ios.log.category` | the entry's subsystem and category, when set |
| `ios.log.sender` | the image that logged it, such as `UIKitCore` or the app |
| `thread.id` | the logging thread |
| `ios.log.dropped` | entries the rate limit dropped since the previous record, when any |

The unified logging system redacts every private argument to `<private>` before the process can read its own
entries, and in Swift's `Logger` every dynamic string is private unless marked `.public`. Only what the developer
marked public leaves the device.

## Configuration

`OSLogBridgeConfig` sets the lowest level exported (default `.error`, which exports errors and faults) and a token
bucket (default 20 records, then one every 4 seconds). Entries below the level are never read. Entries over the limit
are counted in `ios.log.dropped` on the next record.

## Limits

- Debug and info entries are kept only in memory and only briefly, so they can be missed.
- Entries logged in the last seconds before the process is killed are lost.
- `OSLogStore` never returns signposts, so `os_signpost` intervals are not exported.
