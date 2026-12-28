# Amendment 8: fix 1 re-armed after round g12, and the stacked round g13 (REV-7480)

Written and committed before any run it governs: rounds `g13`, `cm1b` and `cm2`, and the capture benchmarks.
Amendment 7's gates and its g12a addendum (reported-only screens and lag) stand except where this file
replaces them.

## Why

Round g12 failed fix 1 on one gated screen, Swiftfin `connect` (+0.31 pp [+0.25, +2.79]), and fix 2 on
all three apps. Frames of the failing runs show two fix-1 defects, both fixed in 0a805b28 with tests:

1. Glass was fitted to the light appearance only. Swiftfin is dark; its glass buttons replayed at grey
   86 where the recording shows 58 (over 27). Dark glass now lightens by `0.08 + 0.5 × luminance`.
2. A shapeless glass backdrop spanning the window's width at its bottom edge, a tab bar's edge effect,
   was drawn as an opaque platter over the content under it. Such glass now draws nothing.

A one-build pilot (`p13`, Swiftfin, n = 2, reported only) put `connect` at 34.45 and 34.54 % (A1 34.23–34.42,
F1 34.59–38.05). Swiftfin `item` stayed at F1's level, +4.3 pp over A1, but the frames show why: the
Jellyfin demo server's content had changed between g12a (A1, about 05:00Z) and g12f (16:00Z). The play
button read "40m [Colourized]" in A1 and "Play" or "1h 4m" in F1, and the item screen held a different
state for a different share of the run. On a matched frame the pilot's replay is closer to its recording
than A1's (pixels off 34.8 % against 36.0 %). Amendment 7 compared F arms with base runs taken hours
earlier; g13 interleaves its base arm instead.

## Round g13

| Arm | SDK | App builds |
|---|---|---|
| A3 | 96072e22 (base) | g12a's: Wikipedia 6670fa2d, Swiftfin 820fd05d, Pocket Casts e9625d61 |
| F1b | `dev/session-replay-fix-materials` at this amendment's commit: base + fix 1 | built from that commit |
| F12b | `dev/session-replay-fix-masks` at its merge of this commit: base + fixes 1 and 2 | built from that commit |

- Wikipedia, Swiftfin and Pocket Casts; 10 runs per arm per app; the three arms interleaved within each
  app; seed 51735; fresh run names `g13*`; viewer bundle v1cp; runner, scenarios and scorer as in g12.
- One Revyl session or build at a time for the thread (the Captain's hold).
- Gates, per app: **fix 1** is F1b vs A3, **fix 2** is F12b vs F1b. App median CI upper ≤ +0.5 pp; each
  gated screen CI upper ≤ +0.5 pp; lag p50 CI upper ≤ +100 ms. The g12a reported-only screens and
  Wikipedia lag stay reported only. Launch-screen exclusions, the Swiftfin 503 top-up and the 20 %
  scenario-failure rule apply.

## Coverage rounds

- `cm1b` replaces `cm1` for fix 1: tour, seed (51736) and metrics of `thesis-coverage-materials.md`, base
  build c1c9dc3e against the coverage app built from this commit.
- `cm2` as `thesis-coverage-masks.md`, its base the coverage app on F1b and its new arm on F12b.
- `cm1`'s result (−17.85 pp primary, −0.20 pp guard) is reported, not used.

## Capture benchmark

Amendment 7's same-Mac benchmark, F1b against A3 and F12b against F1b.

## Decision

As amendment 7: fix 1 merges if its coverage and app gates and benchmark pass; fix 2 merges after it on
the same terms, with the viewer change. A failure is reported with its screen and frames.
