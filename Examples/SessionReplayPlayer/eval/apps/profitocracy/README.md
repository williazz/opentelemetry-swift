# Profitocracy

**Profitocracy** ([App Store](https://apps.apple.com/us/app/profitocracy/id6503658740), source [KrawMire/profitocracy](https://github.com/KrawMire/profitocracy) at tag `v2.0.0`, [GPL-3.0](https://github.com/KrawMire/profitocracy/blob/3bfb5595eaee0c95e0e0e5114b4c39be41d43991/LICENSE)) is a .NET MAUI budget app built on the 50/30/20 rule: a local profile, spending categories with monthly limits, transactions, and insights charts. All data stays on the device. It needs no account and no network. It is the eval's second .NET MAUI app, after [.NET Conf](../dotnetconf/), and the first one whose screens are built mostly from MAUI-drawn shapes: rounded `Border` cards and `Shapes.Path` icons. Its patch links the same Swift framework, `ReplayShim`, which starts `SessionReplay`, so `drive/run.py` can drive it unchanged.

```mermaid
flowchart LR
  P[pin.json + sdk.patch + ReplayShim/]:::y -->|apply.sh| C[app checkout]:::b
  C -->|revyl build, profile replay| B[simulator .app]:::b
  B -->|drive/run.py scenario-profitocracy.json| R[run dir]:::y
  R -->|score_run.py --screens screens-profitocracy.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository and commit (tag `v2.0.0`, the App Store version), the license, the SDK revision and base, and the .NET SDK and workload set the build installs.
- `ReplayShim/`
  - : The .NET Conf Swift package with service name `Profitocracy`. Its one dynamic library, `ReplayShim`, depends on `williazz/opentelemetry-swift` pinned by revision and exports `replay_start`, which runs `ReplayTelemetry.start()`. `build-ios.sh` is the runner's build script.
- `sdk.patch`
  - : `git diff` against the pinned commit. The iOS `AppDelegate` calls `replay_start` through `[DllImport("__Internal")]` in a new `WillFinishLaunching` override, and `Profitocracy.Mobile.csproj` references `replay-shim/ReplayShim.xcframework` as an iOS `NativeReference` of kind `Framework`.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Checks out the pinned commit in `<app-dir>`, applies the patch, copies `ReplayShim/` to `<app-dir>/replay-shim` and sets its package revision. Running it again resets the checkout to the same state; it keeps `.revyl/`.
- `revyl.yaml`
  - : The build profile for the checkout's `.revyl/config.yaml`.
- `scenario-profitocracy.json`, `screens-profitocracy.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Description

### Build

```bash
./apply.sh ~/profitocracy
# .revyl/config.yaml in ~/profitocracy: project id plus revyl.yaml's build block, app_id set
cd ~/profitocracy && revyl build --build-profile replay --platform ios --json
```

Revyl's iOS images have no .NET SDK. `global.json` pins SDK 10.0.402 with `rollForward: latestPatch` and no workload set, so `replay-shim/build-ios.sh` installs that band's latest, SDK 10.0.404, plus the `maui-ios` and `android` workloads at workload set `10.0.404`, under `~/.dotnet`, which the profile caches. It installs `android` only because restore evaluates every target framework in the csproj; nothing is built for Android. The workload set is Microsoft.iOS 27.2, which requires Xcode 27.2, so the profile pins `ios-macos-26-xcode-27.2`. The app has a `SceneDelegate`, so the Xcode 27 UIScene requirement holds. The script then builds `ReplayShim` as the .NET Conf one does and runs `dotnet build -c Release -f net10.0-ios -p:RuntimeIdentifier=iossimulator-arm64`. It fails if the framework is not embedded in the `.app`. A cold build takes about 4 minutes.

The runner's build shell cannot open `/tmp`, so the script sets `DOTNET_SANDBOX_APPLICATION_GROUP_ID` to move .NET's named-mutex files under `~/Library/Group Containers`, as .NET Conf does. Keep that ID short: with `profitocracy-replay-build` (25 characters), `dotnet` exits 137 with `Failed to create CoreCLR, HRESULT: 0x8007001F`, while `pft-build` starts fine.

### Scenario

`profitocracy-v1` has 30 steps and runs about 90 seconds on a fresh install, with no account and no network. A fresh install opens on the profile setup page, so the tour creates its own data and never depends on the date's live content:

1. Sets up a profile named "Home budget" with 2,500 USD.
2. Scrolls Home, then opens "Create a category" and adds "Groceries" with a 400 limit in the category sheet.
3. Opens the + transaction sheet and adds a 64.20 Groceries expense, "Weekly shop".
4. Returns Home and scrolls to Recent, then visits the Activity and Insights tabs and scrolls Insights (half-donut and day-by-day chart).
5. On the Settings tab, opens and dismisses the Budget split alert.
6. Opens Appearance and switches to the dark theme, then returns to Home and scrolls it in dark.

The number pad's ✓ (keyboard accessory) dismisses each keyboard at (396, 613). Amounts, "23 days to go" and the period title depend on the run date, so they are not anchors.

### Known gaps

Replay reads Profitocracy's text well. In three runs (`pft01`–`pft03`, seed 7319), median text recall and precision are 1.0 and screen agreement is 0.98. V1 pixel diff is 0.140 in motion and 0.067 still, about twice .NET Conf's still diff, because most of the app's look comes from MAUI drawing rather than UIKit views:

- Rounded `Border` fills are missing: the green balance card, the budget-split, category, recent and settings cards, the Expense/Income segment, the spending-type and category chips, and the progress tracks. MAUI draws a `Border`'s fill and stroke in its own `CALayer` (`MauiCALayer`), so Home and the transaction sheet replay as text on the bare page colour (pixel diff about 0.29 and 0.24 there).
- Icons drawn as MAUI `Shapes.Path` (`IconView`) are missing: disclosure and header chevrons, the check mark, the close ✕ and category tags. The tab bar icons are images and replay.
- In the dark theme, the Shell tab bar's system glass material replays as a light pill. Light theme is close.
- The Home header's "December 2026" wraps onto two lines in replay.
- The theme switch and the alert dismissal jump to their end state 0.2 to 0.4 seconds before the video does.
- The system keyboard is a placeholder by design, and its ✓ accessory button is not drawn.

No `inf` bounds appeared in the snapshots, and `trace_holes.py` found no SDK holes. One walk gap over a second per run is on the main thread.
