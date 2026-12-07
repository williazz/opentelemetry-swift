fix(fork): build watchos and export coverage under xcode 27

The fork's runners have Xcode 27.2, where two Build and Test steps break
before any test fails:
- watchOS: the linker driver rejects -fprofile-instr-generate ("unknown
  argument"), and the build links without it. Pass the flag only to
  Xcode 26 and older.
- macOS: SwiftPM builds one test bundle per test target and writes
  coverage under .build/out, so llvm-cov finds no
  opentelemetry-swiftPackageTests binary. Ask swift test for the
  coverage path and export every test bundle.
