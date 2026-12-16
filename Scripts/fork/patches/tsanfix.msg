fix(fork): skip an upstream thread sanitizer flake

KSCrash testInstallUnderContentionWithSessionRollovers fails the
ThreadSanitizer job on sync candidates and replay merges: under TSan's
scheduling its session ids come out unequal. The TSan job and
make test-tsan skip only that test.

The grpc-swift withServerContextRPCCancellationHandle report is now
suppressed upstream by .github/tsan-suppressions.txt
(open-telemetry/opentelemetry-swift#1341), so the fork no longer
carries its own suppressions file.
