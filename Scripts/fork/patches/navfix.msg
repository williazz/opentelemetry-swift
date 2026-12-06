fix(fork): run each screen-navigation step after the previous one

The screen-navigation launch from feat(screen) schedules all 22 steps up
front, 1.5 s apart. When the main thread stalls past 1.5 s, the overdue
steps run back to back and SwiftUI folds two path changes into one
navigation. In the candidate, the other items' launches stall the main
thread for 2.3 to 3.9 s while the simulator rasterizes glyphs, and
ScreenNavigationTests failed that way in Integration Tests runs
47619955035 (a pop_to went missing after a 2.28 s hang), 47625133453
and 47625137426.

Schedule each step 1.5 s after the one before it ran, and complete two
intervals after the last step, as before. A stall now delays the steps
after it instead of running two in one update.
