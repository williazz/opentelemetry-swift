fix(fork): suppress two upstream thread sanitizer flakes

The ThreadSanitizer job kept failing replay merges and sync candidates
on two upstream issues:
- a race report in grpc-swift's withServerContextRPCCancellationHandle,
  a Swift runtime false positive fixed by swiftlang/swift#93975 and
  suppressed the same way in open-telemetry/opentelemetry-swift#1341;
- KSCrash testInstallUnderContentionWithSessionRollovers, whose session
  ids come out unequal under TSan's scheduling.

TSAN_OPTIONS now names .github/fork-tsan-suppressions.txt, with one
entry for the first, and the TSan job skips only the second test.
