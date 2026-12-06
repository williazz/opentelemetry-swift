fix(fork): baseline the screen-navigation launch's first swiftui push

The screen-navigation launch from feat(screen) pushes onto a SwiftUI
NavigationStack. On CI's simulator, UIKit's first such push reads a
feature flag from disk (pread under _os_feature_enabled_load, inside a
dispatch_once in +[UIView _interruptibleParallaxTransitionsEnabled...])
and holds the main thread for about 0.4 s. The first app frame on that
stack is the screen instrumentation's push hook, which only calls
through to UIKit, so feat(apphang)'s framework-only filter keeps it.

main's Integration Tests run 47643766630 failed on it twice, and the
earlier candidate runs 47616832579 and 47616834641 did too. Add it to
the hang baseline for that launch.
