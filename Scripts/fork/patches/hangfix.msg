fix(fork): expect the reset's new session on hangs during its save

feat/hangs predates upstream #1338, which moved session persistence out
of the session lock. A reset now makes its new session current before it
saves, so a hang or ANR recorded while that save blocks carries the new
session, not the one the reset ends. SessionAttributionTests still
asserted the old session and failed on macOS and under ThreadSanitizer.

Assert instead that the reset made a new session current and that both
signals carry it, and that recording still finishes without waiting.
