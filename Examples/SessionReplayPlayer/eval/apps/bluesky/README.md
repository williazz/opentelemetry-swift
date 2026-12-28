# Bluesky social-app (not used for runs)

**Bluesky social-app** ([bluesky-social/social-app](https://github.com/bluesky-social/social-app)) is
a production React Native app on Expo with the New Architecture. It was the gap experiment's
primary React Native app; the pilot found that it can't run the scenario without an account, so the
experiment uses the [Ignite demo](../ignite/README.md) instead. The integration is kept because it
builds and shows the SDK patch for an Expo app with app extensions.

## Why it isn't used

On iOS every route of a logged-out user renders the sign-in screen, so only the splash, sign-in and
sign-up forms are reachable without an account: no feed, thread or tab bar.
[`createNativeStackNavigatorWithAuth.tsx`](https://github.com/bluesky-social/social-app/blob/2d795887199711e0497721a37940d51ea6976952/src/view/shell/createNativeStackNavigatorWithAuth.tsx#L124-L126)
at the pin:

> `if (!hasSession && (activeRouteRequiresAuth || IS_NATIVE)) { return <LoggedOut /> }`

## Build

```bash
./apply.sh ~/bluesky                       # clone at pin.json's commit, apply sdk.patch
# put revyl.yaml's profile, with your app id, in ~/bluesky/.revyl/config.yaml
cd ~/bluesky && revyl build --build-profile replay --platform ios --json
```

`sdk.patch` adds an Expo config plugin, `plugins/sessionReplay/`, registered in `app.config.js` with
the SDK revision (its only copy). On `expo prebuild` the plugin adds the fork as a Swift package
pinned by revision, links OpenTelemetryApi, OpenTelemetrySdk, OpenTelemetryProtocolExporterHTTP,
Sessions and SessionReplay to the app target, copies `SessionReplayTelemetry.swift` into it and
calls `SessionReplayTelemetry.start()` first in `didFinishLaunchingWithOptions`. That file reads
`OTEL_EXPORTER_OTLP_ENDPOINT` and the `SESSION_REPLAY*` settings from the environment or launch
arguments, as `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift` does.

The pilot's build on Revyl's cloud runner (default Xcode 27 image) took 8 min 9 s. Use
`pnpm exec expo prebuild`, not `npx`: the runner's Node 24.21.0 is older than the app's
`devEngines.runtime` (`^24.22.1`), which npx rejects and pnpm downloads.
