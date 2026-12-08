# Thesis: React Native text and layer order

Written before the measured runs.

## Question

React Native's New Architecture (Fabric) draws `<Text>` in `RCTParagraphComponentView`, which the
walker doesn't read, so replay of a React Native app has no text. A probe of the Ignite demo on
83bc52c0 (rnp01) also shows cards drawn over their own content: when React Native can't draw a
view's borders with Core Animation (a border on a view that doesn't clip), it puts the background
in a sublayer at `zPosition` -1024, after the children in the sublayer array. The walker paints in
array order, so the card's background covers its thumbnails, buttons and icons. Does reading the
paragraph's `attributedText` (and the legacy `RCTTextView`'s `_textStorage`), and walking
sublayers in Core Animation's order, bring React Native replays closer to the recording, without
moving a UIKit app, the timing or the main-thread cost?

## Arms

iPhone 18 Pro Max iOS 27.0 simulators on Revyl, images `content`, text unmasked,
`SESSION_REPLAY_TRACE=on` in every arm (the trace builds keep the first export, REV-7389).
**before**: SDK c614f6f2 (83bc52c0 plus the env-gated scheduler trace). **after**: SDK d493991c
(c614f6f2 plus 2e634491, this change). Interleaved by `drive/batch.py`, 10 runs per arm and app:

| App | Architecture | Scenario | Seed | Prefix |
| --- | --- | --- | --- | --- |
| Ignite demo (`eval/apps/ignite`) | React Native 0.83, Fabric, Expo 55 | `scenario-ignite.json` | 49700 | `rni` |
| BlueWallet (`eval/apps/bluewallet`, REVL-49673) | React Native 0.88, Fabric, bridgeless | `scenario-bluewallet.json` | 49710 | `rnb` |
| Wikipedia (`eval/apps/wikipedia`) | UIKit and SwiftUI | `scenario-wikipedia.json` | 49720 | `rnw` |

Wikipedia is the guard: it has no React Native views, so only the layer order can move it.

## Metrics

- Primary, per run: the mean `pixel_diff` of `motion_score.py` samples at 30 fps over the whole
  session, rendered by the v1 viewer at 9df897b5 (`dev/session-replay-viewer`), label `v1hd`.
- Text recall, screen agreement and lag p50 from `score_run.py` with the app's screens file.
- Main-thread share: the sum of the records' `st` main-thread microseconds over the session's
  duration, and microseconds per walk.

## Decision rule

Medians over runs with 95 % bootstrap CIs (seed 49701, 10,000 resamples), after minus before.
Adopt the change if all of these hold:

1. On Ignite and on BlueWallet, the pixel diff effect's CI upper bound is below 0.
2. On Ignite and on BlueWallet, after-arm text recall has a median above 0.5.
3. On Wikipedia, the pixel diff effect's CI upper bound is at most +0.5 pp.
4. On every app, the lag p50 effect's CI upper bound is at most +100 ms.
5. On every app, the main-thread share effect's CI upper bound is at most +0.5 pp.

## Expected answer

- Ignite: text recall from 0 to about 0.85; pixel diff falls by 1.5 to 3 pp, half from text and
  half from the cards, buttons and icons the layer order uncovers. Screen agreement rises from 0,
  since the replay side gains text anchors.
- BlueWallet: text recall from 0 to about 0.7 (its balances and addresses are long, small text);
  pixel diff falls by 1 to 2 pp.
- Wikipedia: pixel diff moves by less than 0.1 pp either way; few of its layers set `zPosition`.
- Lag: unchanged. Main thread: each visible paragraph converts its C++ attributed string once per
  walk, about 10 to 30 µs, so React Native share rises by 0.1 to 0.3 pp; Wikipedia's is unchanged.
- The worst after run on each React Native app stays within 1 pp of the arm median.

## Amendment, before the second batch and before any first-batch fidelity score

The first batch's main-thread cost had been read from its records; none of its fidelity scores had.

A probe of the first `after` build (rnp02) showed the replay with React Native text, but its line
breaks and line heights differ from the app's: React Native sets each paragraph's line height and
the player wraps in its own font, so lines drift down a paragraph. Commit e9ab3ed8 sends one text
wireframe per line, laid out with TextKit as React Native lays it out, and sends template images
(React Native images with a `tintColor`) in their tint. Commit c17e310c adds
`UIView.sessionReplayPrivacyValue`, which the optional package
(`react-native/session-replay`, d83750b4) sets from its `<ReplayPrivacy>` component.

Second batch, same metrics and rule 1–5, **after2** in place of **after**: SDK 07ad1924
(trace branch: d493991c plus e9ab3ed8 and c17e310c).

| App | before | after2 | Seed | Prefix |
| --- | --- | --- | --- | --- |
| Ignite demo | 8703289b | bb0ef01d | 49800 | `rnj` |
| BlueWallet | 5523989b | 40cc56a2 | 49810 | `rnc` |
| Wikipedia | d0b73054 | 7f2e9de5 | 49820 | `rnx` |

Ignite adds a third arm, **package** (Revyl build 7c06604b): after2 plus the package through
`apply-rn-package.sh`, which names screens with `trackNavigation` and wraps the welcome screen's
subheading in `<ReplayPrivacy mode="hide">` and its postscript in `mode="mask"`. 10 runs per arm.
The package passes if, in every package run:

6. Every snapshot and mutation after the first one that carries `app.screen.name` names a route of
   the app, and the run's names include `Login`, `Welcome`, `DemoShowroom`, `DemoCommunity`,
   `DemoPodcastList` and `DemoDebug`.
7. No wireframe sends the postscript's text, and the subheading arrives only as a `hidden`
   placeholder, with text masking `none`.

Expected answer: per-line text lowers Ignite's pixel diff below the first batch's `after` arm on
text-heavy screens (login, community), but the player's font still differs from Space Grotesk, so
the whole-session effect against `before` is small, −1 to +0.5 pp, and its CI may cross 0. Rules 6
and 7 hold in every run. BlueWallet and Wikipedia as before.
