# App Hang Instrumentation

Status: experimental. Names may change in any release. `device.hang`, `device.anr`, `device.anr.recovered`, `device.jitter` and the `ios.*` attributes on `app.jank` are at `development` stability in the federated registry, in [`hang-spans.yaml`](../SemanticConventions/model/swift/hang-spans.yaml), [`anr-events.yaml`](../SemanticConventions/model/swift/anr-events.yaml) and [`jitter-events.yaml`](../SemanticConventions/model/swift/jitter-events.yaml).

The **`AppHangInstrumentation`** class reports when the app's main thread stops answering, with that thread's stack trace taken while it is still blocked. A hang the main thread recovers from is a [`device.hang`](#devicehang) span. A hang that lasts 5 s is reported while it is still going on, as a [`device.anr`](#deviceanr) event, and again by the next launch if the app is killed first; if the main thread recovers, a [`device.anr.recovered`](#deviceanrrecovered) event gives its whole duration. Frames the main thread made late are reported every 5 s they occur, as OpenTelemetry's [`app.jank`](#appjank) event. Optionally, many short stalls, or many late frames, that add up to a set share of a period are a [`device.jitter`](#devicejitter) event.

![Three passes of the main run loop that start alike at afterWaiting. The stack trace is captured at 0.17 s, two thirds of hangThreshold, and the pass becomes a hang at 0.25 s. A pass that ends at 1 s is one device.hang span. A pass still running at anrThreshold, 5 s, emits a device.anr event and stores it on disk; if the main thread recovers at 6 s, the file is deleted and no span is recorded. If the app is killed at 8 s, the file is kept and the next launch emits the same event, with the same log.record.uid.](img/hang-timeline.svg)

Install it from the main thread, as early as possible, after the `TracerProvider` and `LoggerProvider` are registered:

```swift
import AppHang

AppHangInstrumentation.install()
```

> [!NOTE]
> The live stack trace needs the `CrashReporting` package trait, which brings in KSCrash. Without it, hangs and ANRs are still reported, with their timing only. See [Compatibility](#compatibility).

The design is ported from the hang detection in [ADOT Swift](https://github.com/aws-observability/aws-otel-swift/pull/53): the run loop observer, the 250 ms threshold, the watchdog thread that captures the stack before the hang ends, and the `device.hang` span. The capture uses KSCrash instead of PLCrashReporter; see [The live stack trace](#the-live-stack-trace).

## Concepts

### Hangs

A hang is a pass of the main run loop that takes longer than `hangThreshold`, 250 ms by default. For that long the app answered neither a touch nor a frame, and 250 ms is the point from which Apple's Hangs instrument counts a microhang.

A `CFRunLoopObserver` on the main run loop reports `afterWaiting` when the loop wakes and `beforeWaiting` when it goes back to sleep. The span runs between the two. A thread sitting in `beforeWaiting` is idle rather than hung, so a quiet app records nothing. The observer watches `commonModes`, which includes the tracking mode a scroll or a menu runs in, so a hang during a gesture is seen too.

The main thread does two things per pass: one `NSLock` acquisition and one comparison. With [jitter](#jitter) on, it also adds the pass to a ring of ten buckets, under the same lock. Counting [hitches](#hitches) adds a display link callback per frame. Reporting the hang, formatting its stack trace and building the span all happen on the watchdog thread, so an app that has just recovered from a hang is handed no work on account of it.

A hang is measured in wall-clock time, so a pass the scheduler suspends counts even though the app itself did little. That is on purpose: the user waited either way, and Apple's Hangs instrument, MetricKit's hang rate and OpenTelemetry Android's ANR detection measure the same thing. A `device.hang` means the main thread did not answer for that long, not that the app's code was at fault. The instrumentation cannot invent one:

<dl>
<dt>An idle app</dt>
<dd>Records nothing, however loaded the device is. The run loop is parked in <code>beforeWaiting</code>, and only the stretch between a wake and the next sleep is measured.</dd>
<dt>A starved watchdog</dt>
<dd>Delays the stack trace, and loses it if the hang ends first, but cannot stretch a hang or report one that did not happen. Both timestamps come from the main thread's own run loop callbacks.</dd>
<dt>A sleeping device</dt>
<dd>Inflates nothing. The duration is read from the monotonic clock, which does not advance while the system sleeps.</dd>
</dl>

On an 11-core cloud Mac under load averages of 39.8, 94.2 and 52.8, a deliberate one-second block of the main thread was recorded as a hang of 1.003 s, with its stack trace. A loaded machine delays the capture; it does not stretch the measurement.

| Not a hang | Why |
| --- | --- |
| The app has not become active yet | A launch is not a hang: until the first `didBecomeActive`, the main thread is busy bringing the app up, and every launch would otherwise report one. Recording starts at that activation, whether the app launched into the foreground or returned from the background. |
| The app is in the background | The system suspends a backgrounded app mid-pass, and the next `beforeWaiting` would otherwise report everything from the suspension to the next activation as one hang. The hang in progress is dropped at `didEnterBackgroundNotification`, and recording resumes at `willEnterForegroundNotification` or `didBecomeActiveNotification`, whichever arrives first. |
| A debugger has the process traced | A breakpoint stops the main thread, so every resume would be a hang. The `P_TRACED` flag is read per hang, as Apple's Technical Note TN2151 describes, because a debugger can attach at any time. Set `recordsHangsWhileTraced` to record them anyway. |
| The wall clock stepped during the hang | Durations are measured on the monotonic clock, so a clock adjustment cannot produce a span that ends before it starts. The span's start is still a wall clock time, so it lines up with the rest of the app's telemetry. |

### ANRs

A hang that lasts `anrThreshold`, 5 s by default, is an ANR, an app not responding. It is reported from the watchdog thread at that moment, as a log event, because a hang that long often ends with the user or the system killing the app, and a span that waits for the hang to end would then never be recorded. Five seconds is the point at which Android declares one, per [Android's ANR guide](https://developer.android.com/topic/performance/vitals/anr#:~:text=within%205%20seconds):

> Input dispatching timed out: If your app has not responded to an input event (such as a key press or screen touch) within 5 seconds.

Each hang is reported once. A hang reported as an ANR is not reported again as a `device.hang` if the main thread recovers. Its recovery is a [`device.anr.recovered`](#deviceanrrecovered) event instead, which names the ANR and adds how long the hang lasted in all.

The ANR is written to disk before it is emitted, and kept until the main thread recovers or the next launch reports it:

| Step | How | Source |
| --- | --- | --- |
| Where | `Library/Application Support/<bundle identifier>/io.opentelemetry.apphang/anr-<uid>.json` | The bundle identifier keeps unsandboxed macOS apps, which share one Application Support directory, from reporting each other's ANRs |
| Write | To a temporary file, `FileHandle.synchronize()`, then a rename, so a kill leaves the whole record or none | [`synchronize()`](https://developer.apple.com/documentation/foundation/filehandle/synchronize()): "Causes all in-memory data and attributes of the file represented by the file handle to write to permanent storage" |
| Not `UserDefaults` | It writes in the background, and a kill can lose what it has not written | [`UserDefaults`](https://developer.apple.com/documentation/foundation/userdefaults): "updates its in-memory version", then "writes the value to disk asynchronously" |
| Recovery | The file is deleted, and `device.anr.recovered` emitted, at the watchdog's next poll after the hung pass ends | This module |
| Kill | The file stays. The next `install` emits it unchanged, then deletes it | This module |
| Unreadable file | Deleted, such as a temporary file left by a kill mid-write | This module |

<dl>
<dt>Duplicates</dt>
<dd>If the live record was exported before the kill, the same ANR arrives twice, with the same <code>log.record.uid</code>, and a backend should drop the copy. If it was not, as when the kill came before the next batch export, the stored copy is the only one.</dd>
<dt>Sessions</dt>
<dd>The session is read when the ANR is reported, with <code>peekSession()</code>, which neither extends the session nor waits for it, and stored with the record. <code>SessionLogRecordProcessor</code> leaves a record that already carries <code>session.id</code> as it is, so a replayed ANR stays in the session it happened in rather than joining the session of the launch that reports it.</dd>
<dt>Opting out</dt>
<dd>Set <code>anrThreshold</code> to <code>nil</code>. A hang of any length is then a <code>device.hang</code>, recorded only if it ends.</dd>
</dl>

### Jitter

Jitter is many short stalls in a row, none long enough to be a hang: the stutter of a scroll that drops a frame every tenth of a second. It is off by default. Set `jitterBusyRate` to turn it on:

```swift
var configuration = AppHangInstrumentationConfiguration()
configuration.jitterBusyRate = 0.5 // half of each 1 s jitterPeriod
AppHangInstrumentation.install(configuration: configuration)
```

Each pass shorter than `hangThreshold` then adds its length to a rolling window of `jitterPeriod`. Once the window holds `jitterBusyRate` × `jitterPeriod` of busy time, the watchdog thread emits a [`device.jitter`](#devicejitter) event at its next poll, and the window is emptied. At most one event is emitted per period, so sustained load reports once per period.

![Twelve passes of the main run loop, each 60 ms, one every 100 ms. Busy time in the window climbs by 60 ms per pass. At the end of the ninth pass, 0.86 s, it reaches 0.54 s, past the 0.5 s threshold, so a device.jitter event is emitted with busy_time 0.54 and pass_count 9, and the window is emptied. Passes after that start a new window.](img/jitter-window.svg)

<dl>
<dt>Busy time</dt>
<dd>The wall-clock length of each pass, <code>afterWaiting</code> to <code>beforeWaiting</code>, as for a hang. The whole pass counts, not its excess over a budget as in web.dev's <a href="https://web.dev/articles/tbt#:~:text=The%20blocking%20time%20of%20a%20given%20long%20task">Total Blocking Time</a>: "The blocking time of a given long task is its duration in excess of 50 milliseconds."</dd>
<dt>Hangs</dt>
<dd>A pass of <code>hangThreshold</code> or longer is a <code>device.hang</code> and adds nothing, so one long hang never also reads as jitter.</dd>
<dt>The window</dt>
<dd>Ten buckets, each a tenth of <code>jitterPeriod</code>, allocated at install. A pass is split across the buckets it spans, and buckets that age out are emptied. The window is the current bucket and the nine before it, so it covers between nine and ten tenths of the period. An exact window would keep every pass, hundreds a second while scrolling.</dd>
<dt>When nothing is counted</dt>
<dd>As for hangs: before the app first becomes active, in the background and, unless <code>recordsHangsWhileTraced</code> is set, while a debugger is attached. The window is emptied when the app leaves the foreground and when it returns.</dd>
<dt>Frames</dt>
<dd>A busy pass need not drop a frame, and a frame can be dropped by passes that never add up to the busy rate: 12 ms of work every 20 ms drops a frame in almost every pass at 43 % busy. Counting <a href="#hitches">hitches</a> covers those. OpenTelemetry's <code>app.jank</code> event counts slow frames, <a href="https://github.com/open-telemetry/semantic-conventions/blob/74f630629fbde60838dfd19aebe55bcfdd84dcad/docs/app/app-events.md#L163-L192">"substandard UI rendering performance"</a>, per period. <code>device.jitter</code> borrows its period, and is Swift-only while <code>app.jank</code> moves to the client-side conventions repository.</dd>
</dl>

### Hitches

A hitch is a frame that reached the display late. Set `jitterHitchTimeRatio` to count them toward jitter, alone or beside `jitterBusyRate`:

```swift
var configuration = AppHangInstrumentationConfiguration()
configuration.jitterHitchTimeRatio = 0.01 // 10 ms of hitches per second
AppHangInstrumentation.install(configuration: configuration)
```

A `CADisplayLink` on the main run loop then times every frame. A callback that arrives more than one and a half frame intervals after the one before missed at least one refresh; its hitch time is the delay past one interval, and it goes into the same window as the busy time. Once the window holds `jitterHitchTimeRatio` × `jitterPeriod` of hitch time, a `device.jitter` event is emitted, with `device.jitter.hitch_time` and `device.jitter.hitch_count`. The measure is Apple's hitch time ratio, from [Explore UI animation hitches and the render loop](https://developer.apple.com/videos/play/tech-talks/10855/):

> Hitch time ratio is the total hitch time in an interval divided by its duration. … anything under five hitch milliseconds per second is considered good and mostly unnoticeable by a user. Between five and ten hitch milliseconds per second, the user is going to notice some interruptions, and these should be investigated. Over ten hitch milliseconds per second, hitches are greatly impacting the user experience

<dl>
<dt>What it sees</dt>
<dd>Frames the main thread delays, the commit hitches of that talk. A render hitch, in the render server, is outside the app's process and is not seen.</dd>
<dt>Hangs</dt>
<dd>A frame as late as <code>hangThreshold</code> belongs to a hang and adds nothing, as a pass that long adds nothing to busy time.</dd>
<dt>Cost</dt>
<dd>The display link wakes the main thread once per frame, so the app's run loop no longer sleeps between frames while it is in the foreground. That is why hitches are counted only when asked. A display link doesn't fire in the background, and the frame before the app left is forgotten when it leaves and when it returns, so the gap is no hitch.</dd>
<dt>Platforms</dt>
<dd>Platforms with UIKit and <code>CADisplayLink</code>: iOS, iPadOS, tvOS, visionOS and Mac Catalyst. Not macOS or watchOS.</dd>
</dl>

### Jank

Frames the app made late are reported by default as OpenTelemetry's [`app.jank`](#appjank) event, on iOS and tvOS 18 and visionOS 2 and later. Nothing needs setting.

A `UIUpdateLink` on each window scene is called at the start of every UI update UIKit runs and around its Core Animation commit. Each update is for one display refresh, its model time, and the next is due one frame interval later. An update whose model time is more than one and a half intervals after the previous one came late, the same rule Apple's Hitches template reads from UIKit's update sequence. Its hitch time is the delay past one interval. The interval is UIKit's completion deadline less the model time, but never shorter than a 60 Hz frame: on a ProMotion iPhone the deadline is one 120 Hz refresh away even for an app held to 60 Hz, which is every app without `CADisableMinimumFrameDurationOnPhone`. An app drawing at 120 Hz has its lateness counted in 60 Hz frames, as OpenTelemetry Android counts a slow render past 16 ms.

UIKit runs an update only when something asks for one, so a gap can also mean nothing changed. The hang detector's run loop observer also records when the main thread sleeps, and a gap counts only if the main thread was busy at every display refresh in it: a frame that was due runs at the first refresh that finds the main thread free.

The late frames, their hitch time and the commit time are added up from the first late frame over the next 5 s, then reported once, so a janky screen reports every 5 s and a smooth one never.

<dl>
<dt>Cost</dt>
<dd>The links leave <code>requiresContinuousUpdates</code> off, so they never ask for a frame: they ride the updates the app makes anyway. An idle screen gets no callbacks and keeps the low refresh rate a ProMotion display drops to, unlike a <code>CADisplayLink</code>. Each update adds three closure calls, three clock reads and two uncontended locks to the main thread; each sleep of the run loop adds two clock reads to the hang detector's observer.</dd>
<dt>What it sees</dt>
<dd>Frames held back by the main thread: by other work, or by the update's own layout, drawing and commit, which is counted as a commit hitch when that commit finished more than one frame interval after the update's model time and the update took more than half a frame. A render hitch, in the render server, is outside the app's process and is not seen.</dd>
<dt>What it doesn't</dt>
<dd>A change made at the end of work on a static screen is drawn at the next refresh, so it is not late by this rule even if the work kept the user waiting; a long one is a <a href="#hangs">hang</a>. Animations Core Animation runs in the render server, such as <code>UIView.animate</code>, need no update per frame and can't be held back by the main thread.</dd>
<dt>When nothing is counted</dt>
<dd>As for hangs: before the app first becomes active, in the background and, unless <code>recordsHangsWhileTraced</code> is set, while a debugger is attached. Leaving the foreground reports the open window early, with its shorter <code>app.jank.period</code>.</dd>
<dt><code>device.jitter</code></dt>
<dd>Unchanged and still off by default. <code>jitterHitchTimeRatio</code> keeps its own <code>CADisplayLink</code>.</dd>
</dl>

### The live stack trace

A stack trace is only worth having while the main thread is still stuck: once the run loop reports the hang, the thread has moved on and the frames that caused it are gone. So the watchdog thread polls every `pollInterval`, 100 ms, and captures the trace as soon as the current pass has run for `stackTraceThreshold`, two thirds of `hangThreshold` by default. A hang that turns out shorter than `hangThreshold` goes unreported, and its trace is thrown away. An ANR captures the main thread again when it is reported, and falls back to the earlier trace if that capture fails.

The capture is KSCrash's `ksbt_captureBacktraceFromMachThread`, which suspends the thread, reads its registers, walks its frames with compact unwind, DWARF and the frame pointer, and resumes it. Between the suspend and the resume it allocates nothing and takes no mutex: its only lock is an atomic flag that makes a second capture return no frames instead of waiting. That matters because a suspended main thread may hold the allocator's lock, and a capture that allocated would deadlock the app it is measuring. For the same reason the frame buffer is allocated once, at install, and the images and symbols are resolved afterwards, with the main thread free again, through KSCrash's cached `ksdl_dladdr` rather than `dlopen`'s. A capture that returns no frames, which is what a concurrent capture elsewhere in the process looks like, is retried on the next poll.

[The ADOT implementation](https://github.com/aws-observability/aws-otel-swift/pull/53) takes a dependency on PLCrashReporter for `generateLiveReport()`. This repository already depends on KSCrash for crash reporting, and `KSCrashRecordingCore` exposes the same capability as a C function. Using it adds no second crash reporter, and it is cheaper where the cost is paid: `generateLiveReport()` builds and encodes a whole crash report for every thread, while this captures one thread's return addresses into a buffer that already exists.

KSCrash watches for hangs too. Its `KSCrashMonitorTypeWatchdog` is in the default monitor set, so [`Crash`](../Crash/README.md) installs it, for a different purpose: a hang the system ends by killing the app. For every hang it suspends every thread, records them all and writes a crash report to disk, which it deletes when the hang ends unless `enableHangReporting` is set. Its threshold is fixed at 250 ms, and its hang observer passes on timestamps but no stack. This instrumentation reports the hangs an app survives, and the ANRs it may not, with thresholds the app chooses. With `enableHangReporting` on, a hang the app survives arrives twice, once here and once through `Crash`.

`exception.stacktrace` holds Apple's unsymbolicated frame format, so a hang reads like the crash report `Crash` sends and the same backend symbolication applies:

```
Hang on the main thread for 1.000 seconds.

Thread 0 name:  main
Thread 0:
0   libsystem_kernel.dylib        0x00000001024d7e5c 0x1024d4000 + 15964
1   libsystem_c.dylib             0x0000000180178b8c 0x180108000 + 461708
2   Foundation                    0x0000000181153890 0x180840000 + 9517200
3   HackerNewsDemo.debug.dylib    0x0000000103b45048 0x103ae4000 + 397384
...
12  CoreFoundation                0x000000018041c904 0x18038f000 + 579844
13  GraphicsServices              0x00000001933599c0 0x193357000 + 10688
14  UIKitCore                     0x00000001864a54cc 0x185289000 + 18990284

Binary Images:
0x1024d4000 - 0x10250ffff libsystem_kernel.dylib arm64 <2144ef5784393be288a37d67766bcb03> /usr/lib/system/libsystem_kernel.dylib
0x180840000 - 0x1815f8ddf Foundation arm64 <2cc9fce008f93a0d8a2f6db229462de5> .../Foundation.framework/Foundation
0x103ae4000 - 0x104283fff HackerNewsDemo.debug.dylib arm64 <2f0a22a0c23e39f28fe8dbfabd102dd0> .../HackerNewsDemo.app/HackerNewsDemo.debug.dylib
```

Those frames are a real hang: the demo app slept one second on the main thread, and the capture caught it in `nanosleep`, under `+[NSThread sleepForTimeInterval:]`, inside the main queue's drain of the run loop. Only the images on the stack are listed, with their UUIDs, which keeps a hang's report a few lines long where a crash report's full image list is most of its size. The trace is bounded by `maxFrames` rather than by a byte count, so a deep stack is cut at the bottom, furthest from where the thread is stuck.

### Not reported

<dl>
<dt>Kills before the ANR threshold</dt>
<dd>A hang that ends in a kill before <code>anrThreshold</code> reports nothing here: the span ends when the main thread recovers, and it never does. KSCrash's watchdog monitor reports those on the next launch, through <code>Crash</code>.</dd>
<dt>Other threads</dt>
<dd>Only the main thread is watched. A hang caused by waiting on another thread shows the wait, not what that thread was doing, and a deadlock between background threads is reported as neither a hang nor an ANR. The <a href="../../../Tests/IntegrationTests/README.md">integration suite</a> catches one only when a launch times out waiting for its completion marker.</dd>
<dt>A hang metric</dt>
<dd>Nothing counts hangs or sums the time lost to them. The spans carry enough for a backend to do both.</dd>
</dl>

## Static properties

<dl>
<dt><code>instrumentationScope</code> <em>Read only</em></dt>
<dd><code>io.opentelemetry.apphang</code>, the scope of every <code>device.hang</code> span and <code>device.anr</code>, <code>device.anr.recovered</code> and <code>device.jitter</code> event.</dd>
<dt><code>isInstalled</code> <em>Read only</em></dt>
<dd>Whether the main thread is being watched.</dd>
</dl>

## Static methods

<dl>
<dt><code>install(configuration:)</code></dt>
<dd>Starts watching the main thread, and emits the ANRs an earlier launch stored. Idempotent and thread-safe: only the first call takes effect. A call from off the main thread adds the run loop observer on the next pass of the main run loop, so hangs before that are not recorded. <code>init(configuration:)</code> does the same.</dd>
</dl>

## Instance properties

### `AppHangInstrumentationConfiguration`

<dl>
<dt><code>hangThreshold</code></dt>
<dd>How long the main thread must be busy for the hang to be recorded. Default 0.25 s.</dd>
<dt><code>anrThreshold</code></dt>
<dd>How long a hang must last to be reported as an ANR, or <code>nil</code> for no ANRs. Default 5 s. A value not above <code>hangThreshold</code> turns ANRs off.</dd>
<dt><code>stackTraceThreshold</code></dt>
<dd>When the stack trace is captured, which must be before the hang is known to be one. Default <code>nil</code>, two thirds of <code>hangThreshold</code>. A value above <code>hangThreshold</code> is lowered to it.</dd>
<dt><code>jitterBusyRate</code></dt>
<dd>The share of <code>jitterPeriod</code> the main thread must spend in passes shorter than <code>hangThreshold</code> for a <code>device.jitter</code> event, above 0 and at most 1. Default <code>nil</code>, no jitter. A value outside that range turns jitter off.</dd>
<dt><code>jitterHitchTimeRatio</code></dt>
<dd>The share of <code>jitterPeriod</code> frames may reach the display late, summed over every late frame, for a <code>device.jitter</code> event, above 0 and at most 1: 0.01 is 10 ms per second. Default <code>nil</code>, no hitches counted. A value outside that range stops hitches being counted.</dd>
<dt><code>jitterPeriod</code></dt>
<dd>The rolling window <code>jitterBusyRate</code> and <code>jitterHitchTimeRatio</code> are measured over, and the shortest gap between two <code>device.jitter</code> events. Default 1 s. A value not above 0 is replaced with the default.</dd>
<dt><code>pollInterval</code></dt>
<dd>How often the watchdog thread looks for an ongoing hang. Default 0.1 s.</dd>
<dt><code>capturesStackTrace</code></dt>
<dd>Whether hangs and ANRs carry the main thread's stack trace. Default <code>true</code>.</dd>
<dt><code>maxFrames</code></dt>
<dd>Frames recorded, and the size of the buffer allocated at install. Default 128.</dd>
<dt><code>includesSymbolNames</code></dt>
<dd>Whether each frame also names the demangled symbol it falls in, as KSCrash's <code>symbolicatedSideBySide</code> style does. Default <code>false</code>, so a backend symbolicates from the app's dSYMs, as <code>Crash</code> does by default.</dd>
<dt><code>recordsHangsWhileTraced</code></dt>
<dd>Whether hangs, ANRs and jitter are recorded while a debugger is attached. Default <code>false</code>.</dd>
</dl>

A value that would stop the instrumentation reporting anything, such as a threshold of zero, is replaced with the default, and each replacement is reported through `OpenTelemetry.instance.feedbackHandler`.

## Events

### `device.anr`

One log record per hang that lasts `anrThreshold`, emitted while the main thread is still blocked, and emitted again by the next launch if the app was killed first.

#### Event properties

<dl>
<dt>Event name</dt>
<dd><code>device.anr</code>.</dd>
<dt>Instrumentation scope</dt>
<dd><code>io.opentelemetry.apphang</code>.</dd>
<dt>Timestamp</dt>
<dd>When the main thread started the work it hung in, at <code>afterWaiting</code>.</dd>
<dt>Observed timestamp</dt>
<dd>When the hang was reported as an ANR. A replayed record keeps it.</dd>
</dl>

#### Attributes

<dl>
<dt><code>exception.type</code> <em>Required</em></dt>
<dd><code>anr</code>.</dd>
<dt><code>exception.message</code> <em>Required</em></dt>
<dd>Where the main thread was, as for a <a href="#devicehang"><code>device.hang</code></a>.</dd>
<dt><code>exception.stacktrace</code> <em>Conditionally required</em></dt>
<dd>The main thread's frames when the ANR was reported, or the hang's earlier capture if that one failed. <code>No stack trace captured</code> when there is neither.</dd>
<dt><code>log.record.uid</code> <em>Required</em></dt>
<dd>A UUID, the same on the live record and its replay.</dd>
<dt><code>session.id</code>, <code>session.previous_id</code> <em>Conditionally required</em></dt>
<dd>The session the hang happened in, if there was one, also on a replay.</dd>
</dl>

### `device.anr.recovered`

One log record when the main thread recovers from a hang already reported as a [`device.anr`](#deviceanr), within one watchdog poll, 100 ms by default. It is not another hang or ANR: count ANRs by `device.anr`, and join this record to it by uid for the duration. An app killed before it recovers emits none.

#### Event properties

<dl>
<dt>Event name</dt>
<dd><code>device.anr.recovered</code>.</dd>
<dt>Instrumentation scope</dt>
<dd><code>io.opentelemetry.apphang</code>.</dd>
<dt>Timestamp</dt>
<dd>When the main thread started the work it hung in, as on the <code>device.anr</code>.</dd>
<dt>Observed timestamp</dt>
<dd>When the watchdog saw the recovery.</dd>
</dl>

#### Attributes

<dl>
<dt><code>device.anr.record_uid</code> <em>Required</em></dt>
<dd>The <code>log.record.uid</code> of the <code>device.anr</code> it recovered from.</dd>
<dt><code>device.anr.duration</code> <em>Required</em></dt>
<dd>Seconds the hang lasted in all, from <code>afterWaiting</code> to <code>beforeWaiting</code>.</dd>
</dl>

### `device.jitter`

One log record each time the window reaches `jitterBusyRate` × `jitterPeriod` of busy time or `jitterHitchTimeRatio` × `jitterPeriod` of hitch time, at most one per `jitterPeriod`, emitted on the watchdog thread. Only with either set.

#### Event properties

<dl>
<dt>Event name</dt>
<dd><code>device.jitter</code>.</dd>
<dt>Instrumentation scope</dt>
<dd><code>io.opentelemetry.apphang</code>.</dd>
<dt>Timestamp</dt>
<dd>When the pass that reached the threshold ended, at <code>beforeWaiting</code>.</dd>
</dl>

#### Attributes

<dl>
<dt><code>device.jitter.busy_time</code> <em>Required</em></dt>
<dd>Seconds of busy time in the window, a double. At least the threshold.</dd>
<dt><code>device.jitter.pass_count</code> <em>Required</em></dt>
<dd>The passes that busy time was spent in, an int.</dd>
<dt><code>device.jitter.busy_rate_threshold</code> <em>Conditionally required</em></dt>
<dd><code>jitterBusyRate</code>, a double, when it is set.</dd>
<dt><code>device.jitter.hitch_time</code> <em>Conditionally required</em></dt>
<dd>Seconds frames reached the display late in the window, a double, when hitches are counted.</dd>
<dt><code>device.jitter.hitch_count</code> <em>Conditionally required</em></dt>
<dd>The late frames that hitch time was spent in, an int, when hitches are counted.</dd>
<dt><code>device.jitter.hitch_time_ratio_threshold</code> <em>Conditionally required</em></dt>
<dd><code>jitterHitchTimeRatio</code>, a double, when it is set.</dd>
<dt><code>device.jitter.period</code> <em>Required</em></dt>
<dd><code>jitterPeriod</code> in seconds, a double.</dd>
<dt><code>session.id</code>, <code>session.previous_id</code></dt>
<dd>Added by <code>SessionLogRecordProcessor</code> when the app uses <a href="../Sessions/README.md"><code>Sessions</code></a>, as on any other log record.</dd>
</dl>

### `app.jank`

OpenTelemetry's event for substandard UI rendering, at most two per 5 s window that opened at a late frame, emitted on the watchdog thread: one for slow frames and, if any frame took 0.7 s or longer, one for frozen frames, as [OpenTelemetry Android](https://github.com/open-telemetry/opentelemetry-android) reports its two thresholds. On by default where `UIUpdateLink` exists.

#### Event properties

<dl>
<dt>Event name</dt>
<dd><code>app.jank</code>.</dd>
<dt>Instrumentation scope</dt>
<dd><code>io.opentelemetry.apphang</code>.</dd>
<dt>Timestamp</dt>
<dd>When the window closed: within one <code>pollInterval</code> of 5 s after its first late frame, or when the app left the foreground.</dd>
</dl>

#### Attributes

<dl>
<dt><code>app.jank.frame_count</code></dt>
<dd>Late frames, an int: those under 0.7 s on the slow event, the rest on the frozen one.</dd>
<dt><code>app.jank.threshold</code></dt>
<dd>The shortest frame counted, in seconds, a double: one and a half frame intervals on the slow event, 0.025 at 60 Hz; 0.7 on the frozen one.</dd>
<dt><code>app.jank.period</code></dt>
<dd>The window, in seconds, a double: 5, or less when the app left the foreground first.</dd>
<dt><code>ios.jank.hitch_time</code>, <code>ios.jank.max_hitch_time</code></dt>
<dd>Seconds the late frames came late, summed and the longest, doubles. Over <code>app.jank.period</code>, the sum is Apple's hitch time ratio. Slow event only, as are the rest.</dd>
<dt><code>ios.jank.missed_frame_count</code></dt>
<dd>Display refreshes the late frames held back, an int.</dd>
<dt><code>ios.jank.commit_hitch_count</code></dt>
<dd>Late frames after an update that took more than half a frame and whose Core Animation commit finished more than one frame interval after its model time, an int.</dd>
<dt><code>ios.ui_update.count</code></dt>
<dd>UI updates in the window, an int. Over <code>app.jank.period</code> while the app animates, the frame rate Core Animation FPS reports.</dd>
<dt><code>ios.ui_update.commit_time</code></dt>
<dd>Seconds the main thread spent in those updates' Core Animation commits, a double: layout, drawing and encoding, which Core Animation Commits times.</dd>
<dt><code>ios.display.refresh_rate</code></dt>
<dd>The fastest the display has refreshed the app, in hertz, a double: one over the shortest gap between its updates.</dd>
<dt><code>session.id</code>, <code>session.previous_id</code>, <code>app.screen.name</code></dt>
<dd>Added by <code>SessionLogRecordProcessor</code> and <code>ScreenLogRecordProcessor</code> when the app uses them, as on any other log record.</dd>
</dl>

## Spans

### `device.hang`

One root span per hang the main thread recovers from, recorded on the watchdog thread once it has. A hang already reported as an ANR records none.

#### Span properties

<dl>
<dt>Name</dt>
<dd><code>device.hang</code>, named to pair with the <code>device.crash</code> event <a href="../Crash/README.md"><code>Crash</code></a> reports.</dd>
<dt>Kind</dt>
<dd><code>INTERNAL</code>.</dd>
<dt>Instrumentation scope</dt>
<dd><code>io.opentelemetry.apphang</code>.</dd>
<dt>Parent</dt>
<dd>None: a hang belongs to no operation, so it starts its own trace.</dd>
<dt>Start time</dt>
<dd><code>afterWaiting</code>, when the run loop woke.</dd>
<dt>End time</dt>
<dd><code>beforeWaiting</code>, when it went back to sleep.</dd>
</dl>

A hang is a span, not a log record, because it has a start, an end and a duration, and a span shows what else the app was doing meanwhile. An ANR and a crash are log records for the opposite reason: each is reported at one moment, possibly by the next launch. ADOT splits hangs and crashes the same way.

#### Attributes

<dl>
<dt><code>exception.type</code> <em>Required</em></dt>
<dd><code>hang</code>.</dd>
<dt><code>exception.message</code> <em>Required</em></dt>
<dd>The first frame in the app's own binaries, as module and offset, such as <code>Hang detected at HackerNewsDemo.debug.dylib + 397384</code>, frame 3 <a href="#the-live-stack-trace">above</a>. The app's code says more about the cause than the system call the thread is parked in, the same choice <a href="../Crash/CrashSummary.swift"><code>CrashSummary</code></a> makes for a crash. Module and offset rather than a symbol, so a hang groups the same whether or not symbols were resolved on the device. <code>Hang detected at unknown location</code> without a trace.</dd>
<dt><code>exception.stacktrace</code> <em>Conditionally required</em></dt>
<dd>The main thread's frames and their images, captured during the hang. <code>No stack trace captured</code> without one.</dd>
<dt><code>session.id</code>, <code>session.previous_id</code></dt>
<dd>Added by <code>SessionSpanProcessor</code> when the app uses <a href="../Sessions/README.md"><code>Sessions</code></a>, as on any other span.</dd>
</dl>

## Specifications

OpenTelemetry has no convention for a hang, an ANR or jitter, so the span, both events and the `device.jitter.*` attributes are defined in this repository's [federated registry](../SemanticConventions/README.md). Every other attribute is an upstream convention. The span name and the `device.jitter.*` attribute names are generated constants; the event names are not generated, as for `device.crash`.

| Name | Kind | Specification |
| --- | --- | --- |
| `device.hang` | Span | [`hang-spans.yaml`](../SemanticConventions/model/swift/hang-spans.yaml), from ADOT Swift |
| `device.anr` | Event | [`anr-events.yaml`](../SemanticConventions/model/swift/anr-events.yaml), Swift only |
| `device.anr.recovered`, `device.anr.record_uid`, `device.anr.duration` | Event, attribute | [`anr-events.yaml`](../SemanticConventions/model/swift/anr-events.yaml), [`registry.yaml`](../SemanticConventions/model/swift/registry.yaml), Swift only |
| `device.jitter` | Event | [`jitter-events.yaml`](../SemanticConventions/model/swift/jitter-events.yaml), Swift only |
| `app.jank`, `app.jank.frame_count`, `app.jank.threshold`, `app.jank.period` | Event, attribute | [OpenTelemetry semantic conventions](https://github.com/open-telemetry/semantic-conventions/blob/v1.38.0/model/app/events.yaml), moving to the client-side repository |
| `ios.jank.hitch_time`, `ios.jank.max_hitch_time`, `ios.jank.missed_frame_count`, `ios.jank.commit_hitch_count`, `ios.ui_update.count`, `ios.ui_update.commit_time`, `ios.display.refresh_rate` | Attribute | [`registry.yaml`](../SemanticConventions/model/swift/registry.yaml), Swift only |
| `device.jitter.busy_time`, `device.jitter.pass_count`, `device.jitter.busy_rate_threshold`, `device.jitter.hitch_time`, `device.jitter.hitch_count`, `device.jitter.hitch_time_ratio_threshold`, `device.jitter.period` | Attribute | [`registry.yaml`](../SemanticConventions/model/swift/registry.yaml), Swift only |
| `exception.type`, `exception.message`, `exception.stacktrace` | Attribute | [OpenTelemetry semantic conventions](https://opentelemetry.io/docs/specs/semconv/registry/attributes/exception/) |
| `log.record.uid` | Attribute | [OpenTelemetry semantic conventions](https://opentelemetry.io/docs/specs/semconv/registry/attributes/log/) |
| `session.id`, `session.previous_id` | Attribute | [OpenTelemetry semantic conventions](https://opentelemetry.io/docs/specs/semconv/registry/attributes/session/) |

[OpenTelemetry Android](https://github.com/open-telemetry/opentelemetry-android) reports an ANR as a span with `exception.stacktrace`, in its `io.opentelemetry.anr` scope.

## Compatibility

`AppHangInstrumentation` builds on Apple platforms. The stack trace needs the `CrashReporting` package trait:

```swift
.package(url: "https://github.com/open-telemetry/opentelemetry-swift.git", from: "3.0.0", traits: ["CrashReporting"])
```

Without it, `exception.message` is `Hang detected at unknown location`, `exception.stacktrace` is `No stack trace captured`, and the instrumentation says so once, through `OpenTelemetry.instance.feedbackHandler`.

| Platform | Minimum | Hangs and ANRs | Stack trace | Waits for activation | `app.jank` | Tested on |
| --- | --- | :-: | :-: | :-: | :-: | --- |
| iOS, iPadOS | 15 | ✓ | ✓ | ✓ | 18 | iPhone simulator, iOS 26.5: integration suite. Unit tests under macOS |
| macOS | 12 | ✓ | ✓ | — | — | Unit tests, macOS 26.6 |
| Mac Catalyst | 15 | ✓ | ✓ | ✓ | — | Not tested |
| tvOS | 15 | ✓ | ✓ | ✓ | 18 | Not tested |
| visionOS | 1 | ✓ | ✓ | ✓ | 2 | Not tested |
| watchOS | 8 | ✓ | — | — | — | Not tested |
| Linux | — | — | — | — | — | Not built |

Without UIKit's application state, on macOS and watchOS, recording starts at install. On watchOS no capture succeeds, because KSCrash suspends no thread there, so a hang carries its timing alone.

## See also

- [`Crash`](../Crash/README.md): `device.crash`, and KSCrash's watchdog monitor for hangs that end in a kill
- [Sessions](../Sessions/README.md): the processors that stamp `session.id`, and why they don't wait for the session lock
- [Integration tests](../../../Tests/IntegrationTests/README.md): the `hang`, `anr`, `anr-report` and `jitter` launches, and the hang baseline
- [ADOT Swift hang detection](https://github.com/aws-observability/aws-otel-swift/pull/53): the design this module started from
- [Explore UI animation hitches and the render loop](https://developer.apple.com/videos/play/tech-talks/10855/): hitch time and the hitch time ratio thresholds
- [Android ANRs](https://developer.android.com/topic/performance/vitals/anr): where the 5 s threshold comes from
- [OpenTelemetry Android slow rendering](https://github.com/open-telemetry/opentelemetry-android/blob/fa9e0f157ef49583e4fe96111200d566cff228f0/instrumentation/slowrendering/src/main/java/io/opentelemetry/android/instrumentation/slowrendering/EventJankReporter.kt#L20-L48): `app.jank`, one event per period, the frame-based counterpart of `device.jitter`
