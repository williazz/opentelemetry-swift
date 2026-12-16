# Thesis: `app.start.dyld.embedded_images` against dyld Activity

Written and committed before the first measured run. Scored by `score/score.py dyld`. Branch under test: `dev/instruments-dyld` at d12c8073.

## Signal

MincoreLaunchInstrumentation's static initializer counts the images dyld has loaded from the app's bundle, minus the main executable, using `_dyld_image_count`, `_dyld_get_image_header` and `_dyld_get_image_name` (all public in `<mach-o/dyld.h>`). `app.start` carries the count as `app.start.dyld.embedded_images`. dyld loads every library a launch links before it runs any initializer, so the count is the launch's whole set. These are the libraries dyld maps and binds one at a time, which is the dyld launch cost the app controls. The pre-main time itself is already `app.start.pre_init`.

## Truth

xctrace 27.2 `dyld Activity`, table `dyld-activity-interval`: distinct `Map Image` rows whose path is inside `IOProbe.app/`, within the launch's `Launch Executable` interval.

## Scenario `dyld`

IOProbe embeds three dynamic frameworks (`ProbeKitA`, `ProbeKitB` and `ProbeKitC`) and links them at launch. It is launched cold by `xctrace record --launch` and stays up 5 s.

## Rules (n = 5 launches per phone; each phone must pass on its own)

1. Every launch has one `app.start` span carrying `app.start.dyld.embedded_images`.
2. In every launch it equals the truth's count of distinct in-bundle Map Image paths (exact).

## Cost

One pass over the loaded images at initializer time, on a list the page sampler already walks. Its overhead is inside the shared tour comparison, and it adds one int attribute to one span per launch.

## Not covered

- Runtime `dlopen` latency (dyld Activity's `dlopen` intervals): n/a in prod. No public API times a `dlopen`. `_dyld_register_func_for_add_image` reports an image after it's mapped but before its initializers, which are most of the cost, and nothing reports the end.
- Per-image fixup and static-initializer time: n/a in prod, for the same reason.

## Builds and arms

- **Branch build**: `dev/instruments-io-eval`, which is `dev/instruments-io-eval-base` plus the merges of `dev/instruments-core-data`, `dev/instruments-network-connections` and `dev/instruments-dyld`. The three branches touch disjoint modules, so one build measures each.
- **Base build**: `dev/instruments-io-eval-base`, which is main ce5b1300 plus this probe, with no CoreDataInstrumentation product.
- Both are IOProbe, built Release for iphoneos. Each launch is a fresh process started by `xctrace record --launch`. The probe installs MincoreLaunchInstrumentation, URLSessionInstrumentation and, in the branch build only, CoreDataInstrumentation. A SimpleSpanProcessor writes spans to `Documents/spans.jsonl`.
- **Phones**: phone A and phone B, the two iPhone 17s (iPhone18,3, iOS 27.0), tagged separately. Each runs the full n.

## Clock

The app writes three `sync` signposts before its script and one after it, each carrying `Date()` in nanoseconds. The scorer maps trace time to wall time with the median offset.

## Overhead and payload (shared by the three branches)

- Scenario `tour`, 60 s. Every 5 s the probe runs one 50-row fetch on a main-queue context, one fetch and save on a background context, and one HTTPS GET.
- Branch build vs base build, n = 5 per phone per build, interleaved base, branch, base, and so on.
- The probe reports its own cost in `run.json`:
  - process CPU (`CLOCK_PROCESS_CPUTIME_ID`)
  - main-thread CPU (`thread_info`)
  - `phys_footprint`
  - the OTLP protobuf bytes of every exported span
- Hangs come from xctrace's Hangs instrument over the tour.
- `score/overhead.py` reports the difference of medians, branch minus base, with a 95 % percentile bootstrap (10,000 resamples, seed 1353). The plan's budgets apply to the difference:
  - main-thread share ≤ +0.2 pp
  - CPU ≤ +0.01 cores
  - footprint ≤ +2 MB
  - payload ≤ +20 KB/min
  - hangs: no more than base
- The difference covers all three branches together, so passing it passes each one.
