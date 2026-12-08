fix(fork): import the shared first-frame reader in firstcommitreader

feat(screen) moves FirstFrameReader and FirstFrameRead into
InstrumentationCommon for the screen and launch instrumentations to
share. fix(applaunch)'s new FirstCommitReader conforms to them from
AppLaunch's own module, so on the stack it no longer finds them. Import
InstrumentationCommon there.
