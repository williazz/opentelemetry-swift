# AppLaunch accuracy: preregistered rule (REVL-48943)

Written before any run of the after build. Harness: `dev/applaunch-eval` (this commit), scenarios
`launch-cold`, `launch-warm` and `bgfg` from `scenarios.json`, unchanged. Truth: Apple's
`com.apple.app_launch_measurement` signposts, `ApplicationFirstFramePresentation` for launches and
`ApplicationActivationFirstFramePresentation` for resumes, as in REVL-48008.

## Arms

| Arm | App | Settings |
| --- | --- | --- |
| `before` | `dev/applaunch-eval` (AppLaunch as on `dev/fork-main-candidate`) | none |
| `after-default` | `dev/applaunch-eval-after` (this branch plus the AppLaunch commits) | none |
| `after-optin` | same app as `after-default` | `APPLAUNCH_FIRST_FRAME=firstCommit`, `APPLAUNCH_LIFECYCLE_EVENTS=on` |

Each arm runs 10 rounds of the three scenarios (n = 10 runs per scenario per arm; 20 launches
and 20 resumes per arm from `bgfg`, 30 launches with `launch-cold` and `launch-warm`), rounds
interleaved across arms and split over two Macs.

## Expected answer and rule

A fix holds only if every line of its rule holds.

1. **`app.resume` (fix 1).** In `after-optin`, `end_err_ms` p50 within ±5 ms of 0 and its 95 % CI
   inside ±10 ms; 20 of 20 resumes paired (no FN, no FP). Duration error p50 equals the start
   error p50 within ±5 ms with the opposite sign, because the start (`willEnterForeground`,
   about 34 ms after SpringBoard's request) is unchanged. `before` reproduces REVL-48008
   (end about +450 ms).
2. **`app.start` (fix 2).** In `after-optin`, `end_err_ms` p50 within ±5 ms of 0, 95 % CI inside
   ±10 ms, for cold, warm and `bgfg` launches separately; start error within 1 ms of `before`;
   `app.start.type` agreement unchanged (cold after reinstall, warm after prime).
3. **Compatibility.** `after-default` matches `before`: for each of launch and resume, the p50
   end error differs by at most 5 ms and the 95 % CIs overlap; same pair counts; zero
   `device.app.lifecycle` events in `before` and `after-default`.
4. **`device.app.lifecycle` (feature).** In `after-optin`, each of the 20 backgroundings yields
   `inactive` then `background` within 1.5 s, and each of the 20 foregroundings `foreground`
   then `active`; `foreground` within 1 ms of the `app.resume` start it belongs to.
