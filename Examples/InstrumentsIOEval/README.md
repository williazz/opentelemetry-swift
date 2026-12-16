# Instruments i/o eval: Core Data, network connections, dyld

IOProbe is a small iOS app that plays fixed scripts while `xctrace` records them, so each signal can be scored against the instrument that is its ground truth. The theses in `theses/` define the rules.

| Scenario | Truth instrument | Branch | Thesis |
| --- | --- | --- | --- |
| `coredata` | Data Fetches, Data Saves | `dev/instruments-core-data` | [theses/core-data.md](theses/core-data.md) |
| `net` (device only) | Network Connections | `dev/instruments-network-connections` | [theses/network-connections.md](theses/network-connections.md) |
| `dyld` | dyld Activity | `dev/instruments-dyld` | [theses/dyld.md](theses/dyld.md) |
| `tour` | Hangs, plus the app's own `run.json` | all three | the Overhead section of each thesis |

## Build

`project.yml` generates `IOProbe.xcodeproj` with [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`); the project references the repository root as a local package. Build it unsigned, then sign it the way the lab signs its other builds. Its bundle ID is `io.opentelemetry.IOProbe`; pass a different one to `run.sh` if signing changes it.

```sh
xcodegen generate
xcodebuild -project IOProbe.xcodeproj -scheme IOProbe -sdk iphoneos -configuration Release \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
```

Build `dev/instruments-io-eval` for the branch arm and `dev/instruments-io-eval-base` for the base arm.

## Run

```sh
mac/run.sh --device <udid> coredata out/A/coredata/1 [bundle id]
mac/run.sh --device <udid> net out/A/net/1
mac/run.sh --device <udid> dyld out/A/dyld/1
IOEVAL_SECONDS=60 mac/run.sh --device <udid> tour out/A/tour-branch/1
```

Each run directory gets `spans.jsonl` and `run.json` from the app's Documents (via `devicectl device copy from`) and the needed trace tables as JSON. The trace is deleted unless `KEEP_TRACE=1`.

## Score

```sh
python3 score/score.py coredata out/A/coredata/*
python3 score/score.py net out/A/net/*
python3 score/score.py dyld out/A/dyld/*
python3 score/overhead.py --base out/A/tour-base/* --branch out/A/tour-branch/*
```

The gate is n = 10 per scenario on one phone; `score.py` passes nothing below 10 runs.
