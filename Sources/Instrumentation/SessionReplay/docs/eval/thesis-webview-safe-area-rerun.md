# Thesis addendum: safe-area rerun (REV-7523)

Written 2026-12-08 before the rerun's first measured run. Nothing here changes after that run,
except each app's build id, added in its own commit before that app's first measured run.

## Why

The preregistered batch in [thesis-webview-safe-area.md](thesis-webview-safe-area.md) failed on
Voyager. Standard Notes passed. Both results stand and are reported as measured:
- **Voyager** (`sav`): `before` and `after` drew every `on` run identically. The paired
  `pixel_diff_motion` effect was +0.0000, and the shift was +34.0 pt against `off`. There were two
  causes:
  - The viewer applied the first report in the stream, which was the `about:blank` page's zeros,
    to the next page's snapshot.
  - In 3 of 10 runs, the Capacitor page read zero insets right after its snapshot and never
    resized.
- **Standard Notes** (`san`): paired `pixel_diff_motion` −0.0110 [−0.0120, −0.0105]. The shift
  went from 28.5 to 1.4 pt paired. Text recall rose by +0.039.

## Change under test

- **SDK** `499c5fa5`: after each full snapshot, the page checks its safe area again at 250 ms, 1 s
  and 3 s, and reports it when it has changed.
- **Viewer** `f020f81b`: each page, from one Meta event to the next, takes the last report it
  sent. A page with no report keeps an earlier page's last report.

## Runs

Both apps are rerun on new builds of SDK `499c5fa5` or later. The rerun keeps the original's
design, arms, scenarios, devices, metrics and rule, with these changes:
- The `after` embed is `f020f81b`; the `before` embed stays `1acf9728`.
- Seeds are 49811 (Voyager) and 49812 (Standard Notes).
- Runs are named `sav2-NN` and `san2-NN`; probes are named `savp2*` and `sanp2*` and are excluded.
- The crew's Revyl cap allows one session at a time per app.

## Decision rule

The original rule applies on each app, unchanged. Standard Notes' `off` arm shows a
full-screen placeholder, so it has no meaningful shift. Its position line is therefore also read
from the paired shift (`after` minus `before`), and the report shows both.
