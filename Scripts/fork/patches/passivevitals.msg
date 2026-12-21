fix(fork): keep passive device samples from extending sessions

The device monitor emits thermal and power state after launch and
activity every minute. Counting those samples as application activity
can keep an idle session alive indefinitely. In integration run
50775872503 the first samples arrived 1.724 s before the probe for
the next session and reset the two-second inactivity deadline.

Read the active session without refreshing it for these three Vitals
events. Preserve attribution, normal rollover and other scopes' behavior.
