fix(fork): run macos jobs on the fork's self-hosted revyl macs

GitHub-hosted macOS runners stopped picking up the fork's jobs ("The job
was not acquired by Runner of type hosted"). Build and Test, Integration
Tests and CodeQL now read their macOS runner from the repository
variable FORK_MACOS_RUNNER, set to revyl-mac on the fork, and fall back
to macos-latest where it is unset. Scripts/fork/runner on dev/fork-tools
sets up the Macs.
