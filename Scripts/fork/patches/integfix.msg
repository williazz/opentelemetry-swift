fix(fork): leave framework-only hangs out of the hang baseline check

feat(apphang)'s testEveryOtherHangIsInTheBaseline fails on any hang that
isn't in its per-launch baseline. On CI's iOS simulator, launches added
by the other items hang in system frameworks alone: UIKit laying out a
pushed screen, CoreText and FontParser rasterizing variable-font glyphs
for up to 3.9 s. The hang's first app frame is then the app's entry
point, or there's none because the unwinder stopped in CoreText:

  static (extension in UIKit):__C.UIApplicationDelegate.main() -> ()
  no frame in the app

screen-navigation hit these in Integration Tests runs 47596023370,
47597370006, 47605788852 and 47625137426, and max-lifetime hit them in
47625133453.

Skip hangs with those first frames, in every launch. A hang whose first
app frame is app or SDK code still has to be in the baseline.
