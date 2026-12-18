# Kiwix

**Kiwix**, the offline-reference app in the replay gap eval, reads Wikipedia and other wikis
offline from ZIM archives ([kiwix/kiwix-apple](https://github.com/kiwix/kiwix-apple), GPL-3.0,
[App Store](https://apps.apple.com/us/app/kiwix/id997079563)). It is a SwiftUI app: the library
is a sheet with a floating tab bar (Explore, Downloads, Library, Hotspot), lists, `searchable`
fields and a download-progress list. Articles are ZIM HTML served to a `WKWebView` through a
custom URL scheme, with a SwiftUI toolbar, table of contents sheet and find-in-ZIM search over it.
libkiwix and libzim come as the C++ `CoreKiwix.xcframework`. The evaluation uses Kiwix's
[bundled-archive mode](https://github.com/kiwix/kiwix-apple/blob/b778384a781b3e636ee633b0e4d9d62d40d61729/Model/Brand.swift#L19-L45).
No account, live catalog or device download is needed.

```mermaid
flowchart LR
  P[pin.json]:::y -->|apply.sh| C[Kiwix checkout + sdk.patch]:::b
  Z[Public ZIM]:::y -->|verify SHA-256 at build time| B
  C -->|revyl build: xcframework, XcodeGen, xcodebuild| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-kiwix.json| R[run dir]:::y
  R -->|score_run.py --screens screens-kiwix.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Description

### Files

- `pin.json`
  - : The app repository, release tag (`3.19.0`, the App Store version) and commit, the
    architecture, the App Store URL, the license, and the SDK revision and its base.
- `sdk.patch`
  - : `git diff` against the pinned commit. Kiwix keeps no Xcode project in git, so the patch edits
    `project.yml` (XcodeGen): it adds the fork as a package pinned by revision and links
    `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`, `Sessions` and
    `SessionReplay` to the `Kiwix` target for iOS only. It adds `App/SessionReplayTelemetry.swift`
    (inside `#if os(iOS)`, picked up by the `App` source folder) and calls it first in the
    `Kiwix` app's `init()`. The file reads `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`,
    `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` from the
    environment, then from launch-argument `UserDefaults`, like the other apps' patches, so
    `drive/run.py` works unchanged.
- `apply.sh <app-dir> [sdk-revision]`
  - : Clones the app at the pin, resets its tracked files, applies the patch and sets the SDK
    revision in `project.yml`, the only place it lives. Rerunning it is safe.
- `revyl.yaml`
  - : The build profile for the checkout's `.revyl/config.yaml`.
- `scenario-kiwix.json`, `screens-kiwix.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

### Build

```bash
eval/apps/kiwix/apply.sh ~/.capy/work/apps/kiwix
revyl app create --name otel-replay-kiwix --platform ios --json
# copy revyl.yaml to ~/.capy/work/apps/kiwix/.revyl/config.yaml and fill in project.id and app_id
revyl -C ~/.capy/work/apps/kiwix build --build-profile replay --platform ios --json
```

`revyl build` uploads tracked files only, and Kiwix's project file and C++ framework are ignored
files that its Brewfile's `at_exit` hook makes. The profile's `setup_commands` do the same on the
runner: install XcodeGen if it is missing, download the `CoreKiwix.xcframework` release the
Brewfile pins (`libkiwix_xcframework-14.2.1-2`), copy `Support/CoreKiwix.modulemap` into each
slice, generate the localization enum with `localizations.py` and run `xcodegen`. The app uses
the `ios-macos-26-xcode-27.1` image (upstream CI builds 3.19.0 on Xcode 27), builds with
`-destination 'generic/platform=iOS Simulator'` and no `-sdk`, and is left unsigned
(`CODE_SIGNING_ALLOWED=NO`): Kiwix keeps nothing in the keychain. The Release build takes about
three minutes. The build downloads the [October 2026 maxi archive](https://download.kiwix.org/zim/wikipedia/wikipedia_en_ray-charles_maxi_2026-10.zim),
checks its SHA-256 against `revyl.yaml`, sets `BRANDED_ZIM_FILE` to `ReplayArchive` and copies
`ReplayArchive.zim` into the unsigned simulator app. Neither the archive nor the app belongs
in Git. Kiwix [opens the bundled file](https://github.com/kiwix/kiwix-apple/blob/b778384a781b3e636ee633b0e4d9d62d40d61729/App/App_iOS.swift#L92-L112)
with its normal `LibraryOperations.open` and web reader. This mode omits the Library button.

### Scenario

`kiwix-v4` has 19 steps on an iPhone 18 Pro Max (440 × 956 pt). Bounded screen checks
wait for the main-page grid and first article body.

1. Launch directly into the bundled `wikipedia_en_ray-charles` archive.
2. Scroll the main page's image grid down and back, then pull down to show the search bar.
3. Open Hank Crawford, open the table of contents and jump to Career, which scrolls the page,
   then follow the in-text Ray Charles link. Scroll that article down and up, and go back.
4. Scroll back to the top, pull down to show the search bar, search the ZIM for `georgia` and
   open Georgia On My Mind.
5. Open Settings, scroll it and close it.

The ZIM is versioned content, so articles are the same every run. Two pull-downs pin the layout:
the SwiftUI search bar shows or hides depending on scroll history, which moves the web content
about 50 pt; pulling down at the top always shows it. The in-text link is tapped after a
table-of-contents jump, which lands at the same offset every time, not after a fling.

The driver checks the main-page grid and the first article's screen and body text.
If a required check times out or cannot read
the screen, the driver stops the tour, marks it broken and exits 3 after collection.
Do not score it.

### Known gaps in the earlier catalog scenario

Ranked by screen time times pixel difference over runs `kwx01` to `kwx03` (v1 viewer):

1. **Web content.** The ZIM's pages are a `WKWebView`, which replay draws as a `web`
   placeholder: the main page's image grid, every article and the page behind the table of
   contents. That is about 50 s of each run, at a median pixel difference up to 0.73 on the
   image-heavy main page, and why text recall is low (about 0.2).
2. **Toolbar glyphs.** The browser's floating toolbar loses its table-of-contents and More
   buttons, and the sheets' glass Done button loses its label.
3. **Search and sheet transitions.** Presenting the Explore sheet and starting the find-in-ZIM
   search cross-fade unrelated content for about half a second: a doubled search field, and a
   stale "Ray Charles" row with a switch from the details page.
4. **System UI.** The keyboard is a grey placeholder and the notification prompt is missing;
   both are other processes' windows.

The SwiftUI lists, the download progress bar and Settings replay closely (pixel difference
about 0.02 to 0.07).

## Compatibility

| Component | Version used |
| - | - |
| Kiwix | `3.19.0`, `b778384a` (App Store 3.19.0) |
| CoreKiwix | `libkiwix_xcframework-14.2.1-2` |
| Xcode | 27.1 (Revyl image `ios-macos-26-xcode-27.1`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |

## Related

- [`../../README.md`](../../README.md), the eval harness
- [`../../../drive/run.py`](../../../drive/run.py)
