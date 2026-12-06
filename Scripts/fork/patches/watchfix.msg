fix(fork): assert that apphang captures no stack trace on watchos

The AppHang README says "On watchOS no capture succeeds, because KSCrash
suspends no thread there, so a hang carries its timing alone", but nine
tests expected a capture on every platform. Fork CI's watchOS job failed
them on the candidate (run 47600932090) and on feat/hangs alone (run
47600936447), with 55 identical failures.

On watchOS, the capture tests now assert that the reader returns nil and
then skip the frame checks. The end-to-end hang and ANR tests assert the
documented "No stack trace captured" in place of the frames. Every other
platform runs the same assertions as before.
