# Cashew

**`eval/apps/cashew`**, part of the replay-fidelity eval, pins Cashew and adds the `SessionReplay`
SDK to its native iOS Runner, so `drive/run.py` and `score_run.py` can score replay on a published
Flutter finance app: animated budget progress bars, pie and line charts, bottom sheets, an in-app
amount keypad and a month pager, all drawn by Flutter into one Metal layer.

```mermaid
flowchart LR
  P[pin.json]:::y -->|apply.sh| C[Cashew checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml: flutter pub get, pod install, flutter build ios| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-cashew.json| R[run dir]:::y
  R -->|score_run.py --screens screens-cashew.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

The app is [Cashew—Expense Budget Tracker](https://apps.apple.com/us/app/cashew-expense-budget-tracker/id6463662930)
on the App Store (5.10), built from [jameskokoska/Cashew](https://github.com/jameskokoska/Cashew)
at `main` (`9cfbe50c`, pubspec `5.4.3+416`): the repository has no tag for the store's 5.10, and
`main` is the newest public source. It is licensed under the GNU GPL v3
([`LICENSE`](https://github.com/jameskokoska/Cashew/blob/9cfbe50c16d95429891d44faf5f2c77a3abdb93b/LICENSE)),
SPDX `GPL-3.0`.

## Files

- `pin.json`
  - : The app repository and commit, its pubspec version, the architecture, App Store URL,
    license, the Flutter version, and the SDK revision and its base.
- `sdk.patch`
  - : `git diff` against the pinned commit, under `budget/ios/`. It adds the fork as a Swift
    package pinned by revision (products `OpenTelemetryApi`, `OpenTelemetrySdk`,
    `OpenTelemetryProtocolExporterHTTP`, `Sessions`, `SessionReplay`) to the `Runner` target,
    adds `Runner/Telemetry.swift` (the `Telemetry` of `../wonderous/sdk.patch`, service name
    `Cashew`) and calls `Telemetry.start()` first in `AppDelegate`'s
    `didFinishLaunchingWithOptions`. It raises the deployment target from 12.0/13.0 to 15.0, the
    SDK's minimum, in the project, `AppFrameworkInfo.plist` and the `Podfile` (which also sets it
    on every pod), and adds `-Wno-missing-template-arg-list-after-template-kw` to the gRPC pods:
    `gRPC-Core` 1.62.5 (from Firebase 10.28) does not compile under Xcode 26's clang without it.
    The settings `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`,
    `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` come from the environment, then
    launch-argument `UserDefaults`, so `drive/run.py` works unchanged.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Checks out the pinned commit in `<app-dir>`, applies the patch, copies `revylignore` to
    `.revylignore` and sets the SDK revision in `project.pbxproj`, the only place it lives.
    Rerunning it is safe; it keeps `.revyl/`.
- `revylignore`
  - : Leaves the Android, web, promotional and test trees out of the `revyl build` upload.
- `revyl.yaml`
  - : The `replay` build profile to copy into the checkout's `.revyl/config.yaml`.
- `scenario-cashew.json`
  - : `cashew-v1` for `drive/run.py`: 33 steps, a 12 s launch wait then 66 s of waits (about
    90 s on a device with command latency), 31 touch steps and one typed title.
- `screens-cashew.json`
  - : Screen anchors for `score_run.py`, from the app's English strings and the Preview Demo's
    fixed names, without amounts or dates.

## Description

### Build

```bash
eval/apps/cashew/apply.sh ~/cashew
revyl app create --name otel-replay-cashew --platform ios --json
# copy revyl.yaml to ~/cashew/.revyl/config.yaml, add `project: {id: <uuid>}` at the top, set app_id
revyl -C ~/cashew build --build-profile replay --platform ios --json
```

Revyl's images have no Flutter SDK, so setup clones Flutter 3.19.6 and caches it: its SDK
packages (`meta` 1.11.0, `material_color_utilities` 0.8.0, `leak_tracker` 10.0.0) match
`budget/pubspec.lock`, and the upstream README names no version. `flutter precache --ios` must
run before `pod install`, whose `post_install` reads `Flutter.xcframework`; the first attempt
failed without it. The runner then runs `flutter pub get`, `pod install` (Firebase 10.28 with
gRPC and BoringSSL) and `flutter build ios --debug --simulator` on `ios-macos-26-xcode-26.6`: the
Runner has a plain `FlutterAppDelegate` and no scene delegate, which Xcode 27 builds would require.
The third attempt built in 9 min 48 s (build version `3f82068a`); the build log prints the
resolved `Package.resolved`.

The committed `firebase_options.dart` is the app's public client configuration; nothing signs in.

### Scenario

`cashew-v1` on the iPhone 18 Pro Max (440 × 956 pt), each session a fresh install with no account.
Cashew stores everything locally (drift over SQLite). On iOS its onboarding offers no sign-in,
and Google sign-in and Drive backup stay optional, untouched here.

1. Wait 12 s for the cold launch, swipe the onboarding pager to "Create a budget" and back.
2. Tap Preview Demo and Activate: the app generates local sample data (accounts, budgets,
   goals, about 250 transactions with random amounts around today) and opens Home. Deny the
   notification permission alert.
3. Add a transaction: tap +, type the title "Coffee", pick Dining, enter 4.5 on the app's own
   keypad, save.
4. Open Budgets, then Monthly Spending: tap a pie slice (the category's line chart and list
   appear), scroll, clear the selection and go back.
5. Open Transactions, scroll, and swipe to the previous month.
6. Open More Actions, Categories, Groceries; scroll its colour row; go back.
7. Open Settings, scroll it, go back, and return Home.

Preview Demo's amounts are random and its dates follow the run's date, so screens differ in
numbers between runs; the pie slice at the tapped point varies with them. Under three parallel
sessions the keypad can lag a tap behind its screenshot, but the saved amount is $4.50 in every
run.

### Known gaps

From the `cashew-v1` n = 3 run (seed 955924, SDK `c614f6f2`, viewer `9df897b5`):

- Replay draws no app content. Flutter renders every screen into one `CAMetalLayer`, so each
  snapshot is a single full-screen placeholder (`k: "p"`, `lb: "metal"`) under the
  `FlutterViewController` screen name, and mutations carry only touches. Text recall, screen
  agreement and box precision are 0; `missing` counts 36 of 39 video changes as missing in
  replay.
- Pixel diff is low (v1 motion median 0.086) only because Cashew is mostly white and the
  placeholder is light grey. It peaks on dark or dimmed screens: the Preview Demo dialog's scrim
  (0.78), the Add Transaction sheet (0.4 to 0.58), and the home and budget charts (about 0.2).
- The notification permission alert and the keyboard are out of process: the alert is absent
  (0.85 under it) and the keyboard draws as a `keyboard` placeholder.
- Video latency D is about 1.08 s on this debug build, like Wonderous; check it per app before
  comparing lag across apps.

## Compatibility

| Component | Version used |
| - | - |
| Cashew | `main` at `9cfbe50c` (pubspec 5.4.3+416; App Store 5.10) |
| Flutter | 3.19.6 |
| Xcode | 26.6 (Revyl image `ios-macos-26-xcode-26.6`) |
