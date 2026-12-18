# Configuration and masking gate

The simulator gate checks `AgentConfiguration.load()` and `OpenTelemetryAgent.start(_:)` in a fresh app process on main `44637e1937c523ecda62619d84e108aef9dbf0fa`. It predicts all eight cells pass. No device performance inference.

```mermaid
flowchart LR
  A["Document or environment"] --> B["Load and start"] --> C["Check report and replay logs"]
  style A fill:#fff2cc,color:#000,stroke:#000
  style B fill:#cfe2f3,color:#000,stroke:#000
  style C fill:#f4cccc,color:#000,stroke:#000
```

## Description

One unmeasured smoke pass per cell, then 10 launches per cell in `simulator.py` order. Every launch must return the exact service name, all 16 installation outcomes, text and image policies and canary visibility within 12 s. Missing receipts are invalid. No replacements. The app displays a label, an ordinary input and a secure input. At 1.5 s the host inspects all captured replay bodies in memory. Positive capture and masked text are required, except under the process kill switch, which requires no replay. A visible secure canary always fails. Image policy checks configuration only.

| Winner among conflicting sources | Service | Text | Visible canaries |
|---|---|---|---|
| Explicit YAML over bundled JSON; process substitution over arguments | `yaml-process` | `inputs` | label |
| Bundled JSON over YAML | `json` | default `all` | none |
| Bundled YAML over plist; substitution from plist environment | `yaml-plist` | `inputs` | label |
| Plist document over process service variable | `plist` | default `all` | none |
| Plist environment | `plist-env` | `none` | label, ordinary input |
| Arguments over plist environment | `argument` | `inputs` | label |
| Process over arguments | `process` | `all` | none |
| Process kill over bundled YAML | `yaml-plist` | disabled | none |

## Examples

```sh
bash build.sh
python3 simulator.py "$SIMULATOR_UDID" --pilot
python3 simulator.py "$SIMULATOR_UDID"
```

## Specifications

[Agent precedence](https://github.com/williazz/opentelemetry-swift/blob/44637e1937c523ecda62619d84e108aef9dbf0fa/Sources/Agent/OpenTelemetryAgent/README.md#precedence): “uses one document, the first it finds”. [Replay privacy](https://github.com/williazz/opentelemetry-swift/blob/44637e1937c523ecda62619d84e108aef9dbf0fa/Sources/Instrumentation/SessionReplay/Core/SessionReplayConfig.swift#L22-L30): “secure text entry, which is always masked.”
