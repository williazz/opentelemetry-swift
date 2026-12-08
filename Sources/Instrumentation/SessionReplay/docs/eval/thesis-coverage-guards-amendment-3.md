# Amendment 3: screen labels and the stacked guard round g345 (REV-7480)

Written and committed before any run it governs (guard round g345). The gates of
`thesis-coverage-guards-amendment-2.md` stand unchanged. g3 (fix 3) and g4 (fix 4) failed under
amendment 2 and stay recorded as failures. They are not rescored with the labeller below.

## Why

g3 failed Swiftfin's per-screen pixel diff (+0.54 pp [−0.15, +1.54]) and Wikipedia's lag p50
(+23.0 ms [−71.3, +101.8]). g4 failed Swiftfin's lag p50 (−16.5 ms [−102.0, +127.3]). On
Swiftfin, connect-start and select-user drive the g3 pixel failure. Each run's value on those screens
falls in one of two clusters whose values are identical across arms. g4 shows the same shift on
connect-start, and fix 4 only changes text fitting. The high cluster is the connect sheet with the
keyboard up, labelled connect-start.

Two labelling defects cause it:

1. **Clock.** `guard_compare.py` matched each motion sample's `app_ms` (the app clock) against
   frames.csv `video_epoch_ms` (the video clock). The two clocks differ by the run's
   video-to-replay alignment offset, measured at −1,039 to −1,210 ms on g2 runs. So the first second
   of every screen took the previous screen's label. A run's median on a screen then depended on how
   much of its time on that screen fell in that second.
2. **Keyboard.** A screen with the software keyboard up keeps its text anchors, so it shares a label
   with the same screen without the keyboard. The replay draws the keyboard as a placeholder, so these
   frames differ by about a third of the screen in both arms. A run's median depends on how long the
   keyboard stayed up.

## Labelling rule

Scorer: `score_run.py` and `coverage/guard_compare.py` at 7829b26f on
`dev/session-replay-coverage-app`. The rule reads only the device recording. It applies to both arms
and every app in the same way.

- Each motion sample takes the video label of the nearest frames.csv sample within 250 ms, both on
  the recording's own clock (`pts_ms` against `video_pts_ms`). `unknown` is dropped, as before.
- A frames.csv sample shows a keyboard (`video_keyboard` = 1) when its OCR reads at least 8 distinct
  letter keycaps as single-letter words centred in the lower 45 % of the screen.
- A motion sample whose frames.csv sample shows a keyboard is labelled `<screen>+keyboard`. That
  label is a separate screen for the per-screen statistic.
- The launch-screen exclusion is unchanged. It counts the plain video labels.

## Round g345

One stacked round covers fixes 3, 4 and 5 together.

- **Base:** SDK c56841cc, the `dev/session-replay` head: fixes 1 and 2 at 71ae9c3f plus the
  data and privacy latency merge. Viewer 1acf9728 (`dev/session-replay-viewer`).
- **New:** SDK at this amendment's commit on `dev/session-replay-fix-label-background`. That is
  fixes 3, 4 and 5 merged with c56841cc, plus this file. Its source differs from the base only by
  fixes 3–5. Viewer 9d5064f9
  (`dev/session-replay-viewer-stack345`): 1acf9728 with the text-fit and label-fill viewer changes.
- **Apps:** Wikipedia, Swiftfin and Pocket Casts, 20 runs per arm, arms interleaved, seed 51695.
  Run names are fresh (`g345*`).
- **Gates (amendment 2):** for each app, per-screen pixel diff CI upper bound ≤ +0.5 pp and lag p50
  CI upper bound ≤ +100 ms. Main-thread ms per minute and bytes per minute are reported, not gated.
- **Swiftfin demo server:** a run is lost to the demo server when it fails, or is excluded, and its
  network log shows an HTTP 503 from the demo server. If losses exceed 20 % of one arm (more than
  4 runs), that arm is topped up with fresh interleaved runs until it has 20 runs not lost to 503s.
  Losses are reported per arm.

Coverage primaries and capture benchmarks for fixes 3–5 are not rerun. They passed on their own:
fix 3 −34.3 pp and 1.008, fix 4 −2.52 pp and 1.005, fix 5 −85.2 pp and 1.028.

## Decision

- **g345 passes:** fixes 3, 4 and 5 merge onto `dev/session-replay` in that order, each by CREW.md
  through `Scripts/fork/ci-overlay.sh`. Fix 5's viewer change merges onto `dev/session-replay-viewer`
  with it.
- **g345 fails:** the failing guard and screen are reported, and the stack is not split without the
  Captain's ruling.
