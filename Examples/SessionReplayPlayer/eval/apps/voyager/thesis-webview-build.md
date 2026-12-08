# Voyager build for the web view thesis

Addendum to `Sources/Instrumentation/SessionReplay/docs/eval/thesis-webview.md`
(`dev/session-replay-webview`), committed before Voyager's first measured run (`wvv*`). Nothing else
about the Voyager arm changes.

| Field | Value |
| --- | --- |
| Revyl app | `otel-replay-voyager` (`43d2aef1-5431-49b5-943a-9235d1f8a614`) |
| Build version id | `f3132445-35b2-463a-8067-c1aad81b9810` |
| Build job id | `773f6edf-f2ae-45b3-91bf-f793c413b9d9` |
| SDK revision | `1e5a54c280ffe32bf7287641ef0765e963f51a2e` |
| App eval branch | `dev/session-replay-webview-eval-voyager` (`sdk.patch` adds `capturesWebViews: setting("SESSION_REPLAY_WEB_VIEWS") == "on"`) |
| Probe run | `vyp02` (excluded) |

`vyp01`, on build `a9983462-3da7-4849-ac37-d626bdcd9dd5` (SDK `fbc80e79`), is also an excluded
probe: the 1 MB per minute cap ran out during the first page load and web capture stopped at
10.6 s of a 71 s run. `f2cecfc0` made the cap a continuously refilling token bucket; in `vyp02`
web records continue to 60.2 s with no drop.

Batch: `drive/batch.py --scenario eval/apps/voyager/scenario-voyager.json
--define off=f3132445-35b2-463a-8067-c1aad81b9810,replay,SESSION_REPLAY_WEB_VIEWS=off
--define on=f3132445-35b2-463a-8067-c1aad81b9810,replay,SESSION_REPLAY_WEB_VIEWS=on
--cell off=10 --cell on=10 --seed 49684 --workers 2 --prefix wvv`.

## Rerun

Addendum to `Sources/Instrumentation/SessionReplay/docs/eval/thesis-webview-rerun.md`
(`dev/session-replay-webview` at `f224fc1a`), committed before the rerun's first measured run
(`wvv2-*`). The `wvv` results above stand.

| Field | Value |
| --- | --- |
| Build version id | `3ef5df93-121f-403c-943b-60c036ea74d2` |
| Build job id | `3fbfbce7-2722-4f9c-9997-45ab381effbe` |
| SDK revision | `f224fc1aec0e9374745ffc03eb49ba25a040dd56` (default `webViewBytesPerMinute` 2,000,000) |
| Probe run | `vyp2a` (excluded): 46 web records to 61.2 s of 72.3 s, no drop notices |

Batch: same arms and scenario, `--seed 49783 --workers 2 --prefix wvv2-`.

## Safe area (REV-7523)

Addendum to `Sources/Instrumentation/SessionReplay/docs/eval/thesis-webview-safe-area.md`
(`dev/session-replay-webview` at `a164e4db`), committed before the first measured run (`sav-*`).

| Field | Value |
| --- | --- |
| Build version id | `bcf8368b-5d3f-48ce-bc5f-e73261347c7a` |
| Build job id | `920fb0b8-f19d-460b-9881-3f9359dc459d` |
| SDK revision | `a164e4db89026047dc84445ba7ec92028819671c` |
| Probe run | `savp1` (excluded): `otel.safe-area` top 62, bottom 34 (after one all-zero report) |

Batch: same arms and scenario, `--seed 49801 --workers 2 --prefix sav-`. `on` runs are scored by
`score_two_viewers.sh` with embeds from `1acf9728` (before) and `624d8424` (after); `off` runs with
the `after` embed.

## Safe-area rerun (REV-7523)

Addendum to `Sources/Instrumentation/SessionReplay/docs/eval/thesis-webview-safe-area-rerun.md`
(`dev/session-replay-webview` at `b69e97f6`), committed before the first measured run (`sav2-*`).
The `sav` results above stand.

| Field | Value |
| --- | --- |
| Build version id | `bb01f0a6-d7f9-4c5b-be93-fe5f861f4ce9` |
| Build job id | `d7a53199-f8ac-4110-a6fa-7cfb77fa35f9` |
| SDK revision | `b69e97f652c42f2077120d1de0aebc9155d940bb` |
| Probe run | `savp2` (excluded): `otel.safe-area` t0/b0 on `about:blank`, then top 62, bottom 34 |

Batch: same arms and scenario, `--seed 49811 --workers 1 --prefix sav2-` (crew cap: one Revyl
session at a time). `on` runs are scored by `score_two_viewers.sh` with embeds from `1acf9728`
(before) and `f020f81b` (after); `off` runs with the `after` embed.
