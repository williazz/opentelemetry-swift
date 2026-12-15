# Amperfy: do not merge the tab glass candidate

The [preregistered album-detail primary](https://github.com/williazz/opentelemetry-swift/blob/b976efb4/Sources/Instrumentation/SessionReplay/docs/eval/thesis-tab-glass-bounds.md) failed. Changing the tab groups to their visible element bounds did not measurably improve the whole screen or its bottom region on independent tours.

| Measure | Reference median | Candidate median | Change [95% CI] |
|---|---:|---:|---:|
| Album detail, whole screen vs integrated head | 8.251% | 8.280% | +0.030 pp [−0.632, +0.337] |
| Bottom 139 pt of album detail vs integrated head (diagnostic) | 6.617% | 7.059% | +0.443 pp [−0.227, +0.810] |
| Motion pixel diff vs last-known-good | 13.20% | 12.54% | −0.66 pp [−1.63, +0.625] |
| Artist screen vs last-known-good | 6.821% | 8.856% | +2.035 pp [+1.803, +2.347] |
| Login screen vs last-known-good | 10.095% | 14.605% | +4.511 pp [+4.107, +4.823] |

The primary required an upper bound **below zero**. Motion, artist and login each exceeded their binding +0.50 pp guard. The latter are comparisons to last-known-good, not proof that the candidate introduced the entire difference from that build. Bytes/min (×0.990), lag (+30.5 ms, upper +94.75), title retention (0/10 lost on each side) and same-Mac walk cost (×0.883 [0.746, 1.029]) passed.

All four arms had ten valid tours. Three login-only tours (two G1, one G2) and one interrupted head tour were replaced in their original slots. The candidate changed the captured shapes: for full wire records with tab-sized geometry near the bottom of the screen, full-width 132/139 pt boxes fell from a median 16.5 records/tour on H to 9.5 on N; smaller control-sized boxes rose from 15 to 35.5. These are post-hoc counts, not a substitute for the primary.

The remaining Cashew, dotnetconf and `cm1` guard tours were not run because the complete target comparison could not pass. No SDK merge, promotion, revised threshold or additional trial.
