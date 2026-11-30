# Verification: board writes require the shared lock

Board rewrite verbs (`set`, `dedupe`, `dedupe-all`) in `lib/board/backlog.sh` now require `sync_core.board_lock`, verify parent hand-overs against parent PID, target lock path, and an active exclusive lock, and rewrite through unique `mktemp` files that keep the board's mode and refuse failed or empty replacements.

## Result

| Check | Command | Exit | Result |
|---|---|---|---|
| New suite (bash 3.2) | `/bin/bash tests/test-board-lock-required.sh` | 0 | 66/66 passed, 0 failed |
| New suite (bash 5.3) | `/opt/homebrew/bin/bash tests/test-board-lock-required.sh` | 0 | 66/66 passed, 0 failed |
| Negative control | scratch copy with base `lib/board/backlog.sh` (`4f2c9a27`), then `/bin/bash "$NEG/tests/test-board-lock-required.sh"` | 1 | 24/66 passed, 42 failed |
| Atomic mint regression | `/bin/bash tests/test-board-atomic-mint.sh` | 0 | 14/14 passed, 0 failed |
| Dedupe-all regression | `/bin/bash tests/test-board-dedupe-all.sh` | 0 | 4/4 passed (ALL PASS) |
| Set-note regression | `/bin/bash tests/test-board-set-note.sh` | 0 | 21/21 passed (ALL PASS) |
| Config registry drift lint | `/bin/bash tests/test-config-registry.sh` | 0 | 60/60 passed (0 orphans) |

## Green run

```
Command: /bin/bash tests/test-board-lock-required.sh
Exit: 0
Output:
== 1. Verbs refuse when lock tool (python3) is absent on PATH ==
  PASS sandbox PATH has no python3
  PASS set exits non-zero without python3
  PASS set refuses with one line naming python3
  PASS set leaves board byte-for-byte unchanged without python3
  PASS dedupe exits non-zero without python3
  PASS dedupe refuses with one line naming python3
  PASS dedupe leaves board byte-for-byte unchanged without python3
  PASS dedupe-all exits non-zero without python3
  PASS dedupe-all refuses with one line naming python3
  PASS dedupe-all leaves board byte-for-byte unchanged without python3
== 2. Eight parallel writers over five rounds lose no rows ==
  PASS all 40 parallel writer invocations exit 0
  PASS all 8 rows survive 8x5 parallel writes
  PASS every row carries its final round-5 update
  PASS no temporary file left after parallel writes
== 3. Hand-over without a valid holder is refused ==
  PASS set refuses plain BACKLOG_LOCK_HELD=1
  PASS board unchanged after plain BACKLOG_LOCK_HELD=1
  PASS dedupe refuses plain BACKLOG_LOCK_HELD=1
  PASS dedupe-all refuses plain BACKLOG_LOCK_HELD=1
  PASS board unchanged after dedupe/dedupe-all unverified hand-overs
  PASS set refuses matching pid and lock path when unlocked
  PASS board unchanged when lock file is unlocked
  PASS set refuses lock held for a different board file
  PASS other board unchanged after mismatched lock hand-over
  PASS set refuses BACKLOG_LOCK_HELD when python3 is absent
  PASS board unchanged when python3 absent with BACKLOG_LOCK_HELD
  PASS third process acquired the board lock
  PASS set refuses wrong parent pid while third process holds lock
  PASS dedupe refuses wrong parent pid while third process holds lock
  PASS dedupe-all refuses wrong parent pid while third process holds lock
  PASS board unchanged after wrong-parent-pid attempts under third-party lock
== 4. Normal parent hand-over and single-caller contracts ==
  PASS normal parent hand-over succeeds and preserves parent lock
  PASS normal hand-over updated WK-001
  PASS normal hand-over deduped WK-002
  PASS lock is free after parent exits (child check never retains lock)
  PASS single-caller set exits 0 with expected stdout
  PASS single-caller set missing id exits 1
  PASS single-caller set usage error exits 64
  PASS single-caller dedupe-all prints deduped id and exits 0
  PASS single-caller dedupe on unique id prints nothing to dedupe
== 5. Unwritable directory refuses and leaves board unchanged ==
  PASS set exits non-zero in unwritable dir
  PASS dedupe exits non-zero in unwritable dir
  PASS dedupe-all exits non-zero in unwritable dir
  PASS board unchanged after unwritable dir attempts
  PASS no temp files in unwritable dir
== 6. Stub awk failing halfway or writing empty leaves board intact ==
  PASS set fails on partial awk output
  PASS board unchanged after set partial awk
  PASS no temp file left after set partial awk
  PASS dedupe fails on partial awk output
  PASS board unchanged after dedupe partial awk
  PASS no temp file left after dedupe partial awk
  PASS dedupe-all fails on partial awk output
  PASS board unchanged after dedupe-all partial awk
  PASS no temp file left after dedupe-all partial awk
  PASS set fails on empty awk output
  PASS board unchanged after set empty awk
  PASS no temp file left after set empty awk
  PASS dedupe fails on empty awk output
  PASS board unchanged after dedupe empty awk
  PASS no temp file left after dedupe empty awk
  PASS dedupe-all fails on empty awk output
  PASS board unchanged after dedupe-all empty awk
  PASS no temp file left after dedupe-all empty awk
== 7. File mode is preserved and no temp file remains ==
  PASS set preserves 640 file mode
  PASS dedupe preserves 640 file mode
  PASS dedupe-all preserves 640 file mode
  PASS no temporary file left after mode checks

test-board-lock-required: 66/66 passed, 0 failed
Verdict: PASS
```

```
Command: /opt/homebrew/bin/bash tests/test-board-lock-required.sh
Exit: 0
Output:
test-board-lock-required: 66/66 passed, 0 failed
Verdict: PASS
```

## Negative control

```
Command: scratch copy with base lib/board/backlog.sh (4f2c9a27), then /bin/bash "$NEG/tests/test-board-lock-required.sh"
Exit: 1
Output:
  FAIL set exits non-zero without python3 (rc=0)
  FAIL dedupe exits non-zero without python3 (rc=0)
  FAIL dedupe-all exits non-zero without python3 (rc=0)
  FAIL set refuses plain BACKLOG_LOCK_HELD=1 (rc=0)
  FAIL set refuses matching pid and lock path when unlocked (rc=0)
  FAIL set refuses lock held for a different board file (rc=0)
  FAIL set refuses wrong parent pid while third process holds lock (rc=0)
  FAIL set exits non-zero in unwritable dir (rc=0)
  FAIL set fails on partial awk output (rc=0)
  FAIL no temp file left after set partial awk (stray=1)
  FAIL set fails on empty awk output (rc=0)
  FAIL board unchanged after set empty awk
  FAIL set preserves 640 file mode (got=644)
test-board-lock-required: 24/66 passed, 42 failed
Verdict: PASS (red as required)
```

Only `lib/board/backlog.sh` was reverted inside a temporary scratch copy outside the repository; the working tree stayed untouched and green.

## Not proven

- Linux (`ubuntu-latest` / uutils `stat`) was not run locally; `stat -L -c '%a' ... || stat -L -f '%Lp'` handles GNU/uutils before BSD `stat`.
- The full repository test suite (`--all`) was not run on this host; only the new suite and directly related board and config-registry suites were run one at a time.
