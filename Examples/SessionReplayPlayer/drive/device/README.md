# Real-device tours

**`drive/device/`** runs `drive/run.py`'s scenarios on USB-attached physical iPhones, with no Revyl
session, and writes the same run directory layout, so `eval/score_run.py` and
`eval/ci/run_eval.py --rescore` score the tours like a nightly's.

```mermaid
flowchart LR
  B[build-device.sh<br/>iphoneos, unsigned]:::b --> S[resign.sh<br/>team wildcard profile]:::b
  S --> T[tour.sh / phone_run.py<br/>devicectl + WebDriverAgent]:::b
  T --> R[run dir: run.json, logs.jsonl,<br/>recording.mp4, perf.jsonl]:::y
  R -->|make_earlier.py| E[run_eval.py --rescore]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `build-device.sh <work-dir> wiki kc bw`
  - : Applies each app's `apply.sh` at `$SDK` and builds Release for `generic/platform=iOS`, unsigned.
    Wikipedia also gets `wikipedia-container-fallback.patch` and a new app-group name, because an
    automatic-signing profile made from the command line carries no app group.
- `resign.sh <in.app> <bundle-id> <out-dir>`
  - : Strips extensions, sets the bundle ID and signs with the Mac's Apple Development identity and the
    team's wildcard development profile (made by any `-allowProvisioningUpdates` build, such as
    WebDriverAgent's).
- `phone_run.py`
  - : One tour: install, launch with the scenario's environment (and the same `-KEY value` launch
    arguments, for `UserDefaults`), drive by WebDriverAgent, record its MJPEG stream (`mjpeg_rec.py`,
    each frame's arrival time kept), sample app CPU with xctrace's Activity Monitor
    (`perf_sampler.py`, `perf_export.py`) and OCR `expect` checks with Apple Vision (`ocr.swift`).
    Scenario points (iPhone 18 Pro Max, 440×956) map to the phone: top and bottom 160 pt bands keep
    their distance to their edge, the middle scales. Steps listed for the app in
    `device-anchors.json` keep their distance to the top or bottom edge instead, as rows of a list
    scrolled to its top or its end do, and their swipes travel the simulator's distance. An edge
    swipe (a right swipe from x ≤ 4) becomes a tap on the navigation bar's back button: on a
    phone, neither a W3C pointer swipe nor WebDriverAgent's drag reliably starts the interactive
    pop once a list has scrolled.
- `tour.sh <A|B> <app> <run-id>`
  - : `phone_run.py` with one phone's identifiers from an uncommitted `phones.env`. `EXTRA=--no-record`
    skips the MJPEG recording, for a cost-only control.
- `make_earlier.py <flat-runs> <earlier-out> <run-id>...`
  - : Lays tours out as an earlier `run_eval.py` output for `--rescore`.
- `recorder.swift`
  - : AVFoundation USB screen capture. Unused: the host process needs Camera permission first.

## Known limits

- The scenarios carry no `expect` checks, so a tour that goes off-script still exits 0. Check
  `steps_not_reached` in each scored `summary.json` before comparing a tour with the simulator.

- The MJPEG stream lags the screen by about 300 ms. `score_run.py`'s touch-latency fit corrects the
  alignment; time-sync metrics may still carry its jitter.
- No Revyl session, so no session links or Revyl recordings.
- The phone screenshots for the MJPEG stream in the WebDriverAgent process while the app runs.
