# Thesis: web view text attributes and URLs under text masking (Kiwix, Voyager, Standard Notes)

Written 2026-12-09 before the first run of this round, probes included. Nothing here changes after
the first measured run, except the build ids and the eval SDK revision, which go in their own
commits before that run.

## Change

**SDK**, `dev/session-replay-webview-privacy` at `4dba489d` (on `dev/session-replay` `1b4acc4c`).
Under text masking (`.all`, or a `.mask` override), the page script rewrites each rrweb event
before it is posted:
- **Text attributes** are masked like text nodes, at the same length: `alt`, `title`,
  `placeholder`, `label`, `value`, `abbr`, `summary`, `download`, the ARIA text attributes, and
  `<meta content>` except `viewport`, `color-scheme`, `supported-color-schemes` and
  `theme-color`. rrweb's `headMetaDescKeywords` drops description and keywords `<meta>`.
- **URLs** lose their query and fragment in:
  - URL attributes and `srcset`;
  - `url()` in inline styles, style sheets, rules and declarations;
  - the Meta event's `href`;
  - the paths in `otel.asset` reports.

  `mailto:`, `tel:`, `sms:` and FaceTime URLs keep their scheme with the rest masked. `data:`
  and `blob:` URLs are kept, and so are same-page SVG references (`href="#icon"`, `url(#g)`).

Under every setting, `hidden` inputs join the masked input types.

Under `.none`, events are unchanged. No wire field is new or removed.

**Eval only:** `dev/session-replay-webview-privacy-eval` at `fdd0ca21` adds the launch setting
`SESSION_REPLAY_WEB_KEEP_WHOLE=on`. It skips the rewrite and the asset-path stripping, and keeps
description `<meta>`. Both arms therefore run one binary per app. That branch doesn't merge.

## Question

Does sending no text attribute or URL query cost replay fidelity, at the SDK's default privacy?
It shouldn't: page text is already masked, and images are blocked.

## Design

Each app runs its tour from its eval branch, on one build of the eval SDK revision:
- Kiwix: `kiwix-v2`.
- Voyager: its safe-area rerun scenario.
- Standard Notes: its animations round 2 scenario.

Both arms launch with `SESSION_REPLAY_WEB_VIEWS=on`, `SESSION_REPLAY_TEXT_MASKING=all` and
`SESSION_REPLAY_IMAGES=placeholder`:
- `whole` adds `SESSION_REPLAY_WEB_KEEP_WHOLE=on` and sends what `dev/session-replay` sends today.
- `hidden` is the change.

Runs:
- Each app has 10 measured runs, 5 per arm. Seed 49830 orders them with `drive/batch.py`, one Revyl
  session at a time.
- They are named `wvpk-01`..`10` (Kiwix), `wvpv-01`..`10` (Voyager) and `wvps-01`..`10`
  (Standard Notes).
- Probes `wvp?p*` are excluded.
- A failed run is replaced from `-11`, at most 3 per app.

Each run is scored by `score_run.py` and `motion_score.py --viewer frames`, on Linux Chromium live
frames at 30 fps. Both arms use the same embed, `dev/session-replay-viewer` at its head when the
first run starts; the build addendum names it.

## Metrics

- **Privacy:** `eval/web_privacy_check.py` per run. It counts every unmasked text attribute and
  every URL with a query or fragment in the web events. It reports these by kind and attribute
  name, never the values.
- **Fidelity:**
  - `pixel_diff_still` and `pixel_diff_motion`, over the whole frame;
  - `text_recall_web_still`.
- **Effect:** for each app, the median of `hidden` minus the median of `whole`. The 95 % CI is a
  percentile bootstrap: 10,000 resamples within each arm, seed 47830. The pooled effect is the
  mean of the three app effects, resampled within app and arm.
- **Reported only:** web bytes per minute by arm, and run failures.

## Decision rule

Merge per CREW.md if all of these hold. The Captain's brief, "Merge per CREW.md" at n = 5, is read as
ruling this change critical infrastructure: it gates turning web view capture on by default, and
by design it improves no primary.
- **Privacy:** every `hidden` run has a `web_privacy_check` total of 0. For each app, the `whole`
  arm's median total is above 0, which shows the check can see what the change removes.
- **Neutrality guards** (pooled):
  - the `pixel_diff_still` effect has a CI upper bound of at most +0.01;
  - the `pixel_diff_motion` effect has a CI upper bound of at most +0.01;
  - the `text_recall_web_still` effect has a CI lower bound of at least −0.02.
- **Harness:** the WebKit leak tests pass on the merged head
  (`ReplayWebPrivacyTests`, iOS simulator), and at most 3 runs per app fail.

## Expected answer

- **Privacy:** `whole` sends hundreds of unmasked `title`, `aria-label` and `alt` values, plus
  `href` and `src` URLs with queries. For example, Kiwix runs at `.none` carry about 1,000 text
  attributes and 600 URLs with a query. `hidden` sends none.
- **Fidelity:**
  - Pixel effects are within ±0.5 pp.
  - Input placeholders are masked. They draw as asterisks, as their neighbouring text already
    does.
  - Images are blocked, so a query lost from an image URL doesn't show.
  - Fonts and style sheets are inlined or served without a query in these apps.
- **Text recall** is near 0 in both arms, because page text is masked.

## Result (added 2026-12-09, after the data)

**Literal verdict: the decision rule fails.** Privacy passes: every `hidden` run has a
`web_privacy_check` total of 0. The `whole` arm sent a median of 181 items per run on Voyager,
1,678 on Kiwix (1,078 text attributes and 600 hrefs with a query) and 74 on Standard Notes. The
`pixel_diff_motion` and `text_recall_web_still` guards pass. Two criteria fail:

| Criterion | Result | Bar |
| - | - | - |
| Pooled `pixel_diff_still` effect | +0.0051 [−0.0241, **+0.0225**] | upper ≤ +0.01 |
| Pooled `pixel_diff_motion` effect | −0.0008 [−0.0118, +0.0014] | upper ≤ +0.01 |
| Pooled `text_recall_web_still` effect | 0 [0, 0] | lower ≥ −0.02 |
| Kiwix failed runs | **4** (all the empty-Library fault) | ≤ 3 |

The per-app `pixel_diff_still` effects are Voyager +0.0239 [−0.0538, +0.0548], Kiwix −0.0082
[−0.0406, +0.0334] (`hidden` n = 4) and Standard Notes −0.0003 [−0.0006, 0.0000]. Voyager's
per-run medians sit on two plateaus in both arms: `whole` 0.1744 ×2, 0.2292 ×2, 0.2051; `hidden`
0.1744, 0.1754, 0.2290, 0.2292 ×2. Raw web bytes per minute, `hidden` vs `whole`: Voyager 2.25 MB vs
2.24 MB, Kiwix 1.27 MB vs 1.35 MB, Standard Notes 378 KB vs 369 KB. Builds and run ids are in each
app's `thesis-webview-privacy-build.md` on `dev/session-replay-webview-privacy-eval-<app>`.

**Captain ruling (otel-swift-fork, 2026-12-09 12:00Z, made after the data): merge.** The pixel
gate exists for fidelity changes. This change fixes a live leak, so it merges on its leak tests and
the absence of a real fidelity regression, and both hold. The still-pixel miss comes from Voyager's
plateau split: 3/2 against 2/3 at n = 5. Standard Notes and Kiwix are flat or better, and motion
and bytes are flat. The extra Kiwix failures are its known empty-Library fault, which the SDK can't
cause.
