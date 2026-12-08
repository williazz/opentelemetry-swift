fix(fork): run macos jobs on the fork's self-hosted revyl macs

GitHub-hosted macOS runners stopped picking up the fork's jobs ("The job
was not acquired by Runner of type hosted"). Build and Test, Integration
Tests and CodeQL now read their macOS runner from the repository
variable FORK_MACOS_RUNNER, set to revyl-mac on the fork, and fall back
to macos-latest where it is unset. Scripts/fork/runner on dev/fork-tools
sets up the Macs.

Integration Tests' build caches now key on the runner environment too.
They hold absolute paths, and a cache saved on a GitHub-hosted runner
(/Users/runner/work) fails the build on a Revyl Mac
(/Users/computer/actions-runner/_work) when the Xcode versions match.
