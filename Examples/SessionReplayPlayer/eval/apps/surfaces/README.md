# SessionReplaySurfaces

**`eval/apps/surfaces`**, part of the replay-fidelity eval, runs the
[`SessionReplaySurfaces`](../../../../SessionReplaySurfaces) fixture: one screen each for
`MKMapView`, SwiftUI `Map`, `AVPlayerLayer`, `AVPlayerViewController`, `MTKView`, SpriteKit,
SceneKit, OpenGL ES and a `draw(_:)` chart, each moving on its own, under a title and a Next button.

## Files

- `revyl.yaml`
  - : The `surfaces` build profile for `.revyl/config.yaml` at the repository root.
- `scenario-surfaces.json`, `screens-surfaces.json`
  - : The `drive/run.py` scenario (a 10 s launch wait, then Next every 7 s) and the `score_run.py`
    anchors (each screen's title).

## Build

```bash
revyl app create --name otel-replay-surfaces --platform ios --json
# write .revyl/config.yaml: `project: {id: <uuid>}` plus revyl.yaml with your app_id
revyl build --build-profile surfaces --platform ios --json
```

The fixture uses `ReplayPrivacy.maps`, `.video` and `.surfaces`, so it builds only against an SDK
that has them. It reads `SESSION_REPLAY_MAPS`, `SESSION_REPLAY_VIDEO`, `SESSION_REPLAY_SURFACES` and
`SESSION_REPLAY_SURFACE_INTERVAL` beside the usual `SESSION_REPLAY*` settings.
