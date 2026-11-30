# Verification: board writes require the shared lock

Board rewrite verbs (`set`, `dedupe`, `dedupe-all`) in `lib/board/backlog.sh` require `sync_core.board_lock`, pass the open lock handle descriptor (`pass_fds`) and its number in `BACKLOG_LOCK_HELD`, verify that the inherited descriptor matches the target lock path by inode and device and holds an exclusive `flock` without opening or truncating the lock path, resolve a real `bash` interpreter when `$BASH` is not executable bash, report failure if `python3` exits 0 without running, and remove temporary rewrite files on `EXIT`, `TERM`, `INT`, and `HUP` while preserving mode (following symlinks) and refusing failed or empty rewrites of non-empty boards.

## Result

| Check | Command | Exit | Result |
|---|---|---|---|
| New suite (bash 3.2) | `/bin/bash tests/test-board-lock-required.sh` | 0 | 109/109 passed, 0 failed |
| New suite (bash 5.3) | `/opt/homebrew/bin/bash tests/test-board-lock-required.sh` | 0 | 109/109 passed, 0 failed |
| Negative control vs prior round (`90176fb8`) | scratch copy reverting `backlog.sh` and `sync_core.py` to `90176fb8` | 1 | 82/109 passed, 27 failed |
| Negative control vs base (`4f2c9a27`) | scratch copy reverting `backlog.sh` and `sync_core.py` to `4f2c9a27` | 1 | 38/109 passed, 71 failed |
| Planted faults (7/7) | scratch copy planting each fault singly | 1 | 7/7 red |
| Config registry drift lint | `/bin/bash tests/test-config-registry.sh` | 0 | 60/60 passed (0 orphans) |
| Atomic mint regression | `/bin/bash tests/test-board-atomic-mint.sh` | 0 | 14/14 passed, 0 failed |
| Dedupe-all regression | `/bin/bash tests/test-board-dedupe-all.sh` | 0 | 4/4 passed (ALL PASS) |
| Set-note regression | `/bin/bash tests/test-board-set-note.sh` | 0 | 21/21 passed (ALL PASS) |
| Sync core regression | `/bin/bash tests/test-sync.sh` | 0 | 418 passed in 3.84s |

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
== 3. Hand-over without a valid inherited lock descriptor is refused ==
  PASS set refuses plain BACKLOG_LOCK_HELD=1
  PASS board unchanged after plain BACKLOG_LOCK_HELD=1
  PASS dedupe refuses plain BACKLOG_LOCK_HELD=1
  PASS dedupe-all refuses plain BACKLOG_LOCK_HELD=1
  PASS board unchanged after dedupe/dedupe-all unverified hand-overs
  PASS set refuses pid:path string when unlocked
  PASS board unchanged when lock file is unlocked
  PASS set refuses lock descriptor held for a different board file
  PASS other board unchanged after mismatched lock descriptor
  PASS set refuses unlinked missing lock path
  PASS board unchanged when lock path is missing
  PASS set refuses BACKLOG_LOCK_HELD when python3 is absent
  PASS board unchanged when python3 absent with BACKLOG_LOCK_HELD
  PASS third process acquired the board lock
  PASS set refuses caller pid string while another process holds lock
  PASS dedupe refuses caller pid string while another process holds lock
  PASS dedupe-all refuses caller pid string while another process holds lock
  PASS set refuses separate open descriptor while another process holds lock
  PASS board unchanged while third process holds lock
== 4. Descriptor hand-over, wrappers, dedupe-all target, and board_lock readers ==
  PASS descriptor hand-over succeeds without opening or truncating lock path
  PASS descriptor hand-over updated WK-001
  PASS descriptor hand-over deduped WK-002
  PASS lock is free after holder exits
  PASS timeout binary available for wrapper test
  PASS holder hand-over succeeds through time, staying shell, env, nice, and gtimeout
  PASS wrapper hand-overs applied final state to WK-001
  PASS dedupe-all <file> refuses lock held for default BACKLOG_FILE
  PASS dedupe-all target unchanged after default-board lock mismatch
  PASS dedupe-all <file> succeeds with lock held for target file
  PASS dedupe-all <file> deduped target board
  PASS board_lock readers in lib stay compatible with yielded handle
  PASS dedupe-all accepts legitimately empty board
  PASS _replace_board accepts empty rewrite of legitimately empty board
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
== 7. File mode (including symlinks) and unique temp names are preserved ==
  PASS set preserves 640 file mode
  PASS set uses unique temp name and leaves pre-existing .tmp intact
  PASS dedupe preserves 640 file mode
  PASS dedupe uses unique temp name and leaves pre-existing .tmp intact
  PASS dedupe-all preserves 640 file mode
  PASS dedupe-all uses unique temp name and leaves pre-existing .tmp intact
  PASS no temporary file left after mode checks
  PASS set reads mode by following symlink target (640)
== 8. Lock stays held if holder exits on TERM or KILL while verb runs ==
  PASS holder-TERM test captured inner and holder pids
  PASS concurrent add waits while verb runs after holder TERM
  PASS concurrent add completes after verb exits (holder TERM)
  PASS verb update survives holder TERM
  PASS row added after holder TERM is not lost
  PASS holder-KILL test captured inner and holder pids
  PASS concurrent add waits while verb runs after holder KILL
  PASS concurrent add completes after verb exits (holder KILL)
  PASS verb update survives holder KILL
  PASS row added after holder KILL is not lost
== 9. Child starts when caller gives bash another process name ==
  PASS set succeeds when exec -a sets nonexistent path in BASH
  PASS set succeeds when exec -a sets bare name in argv0
== 10. Temp file beside board is removed on TERM, INT, and HUP ==
  PASS verb exits non-zero on SIGTERM
  PASS board unchanged after SIGTERM
  PASS temp file beside board removed on SIGTERM
  PASS verb exits non-zero on SIGINT
  PASS board unchanged after SIGINT
  PASS temp file beside board removed on SIGINT
  PASS verb exits non-zero on SIGHUP
  PASS board unchanged after SIGHUP
  PASS temp file beside board removed on SIGHUP
== 11. No-op python3 exiting 0 without running reports failure ==
  PASS set fails when python3 exits 0 without running
  PASS dedupe fails when python3 exits 0 without running
  PASS dedupe-all fails when python3 exits 0 without running
  PASS child set fails when python3 exits 0 without running
  PASS board unchanged after no-op python3 attempts

test-board-lock-required: 109/109 passed, 0 failed
Verdict: PASS
```

```
Command: /opt/homebrew/bin/bash tests/test-board-lock-required.sh
Exit: 0
Output:
test-board-lock-required: 109/109 passed, 0 failed
Verdict: PASS
```

## Negative control and planted faults

```
Command: scratch copy reverting lib/board/backlog.sh and lib/sync/sync_core.py to 90176fb8
Exit: 1
Output:
test-board-lock-required: 82/109 passed, 27 failed
Verdict: PASS (red as required)
```

```
Command: scratch copy reverting lib/board/backlog.sh and lib/sync/sync_core.py to 4f2c9a27
Exit: 1
Output:
test-board-lock-required: 38/109 passed, 71 failed
Verdict: PASS (red as required)
```

| Planted fault | Exit | Result |
|---|---|---|
| Lock path not compared | 1 | 103/109 passed, 6 failed |
| Missing lock file accepted | 1 | 103/109 passed, 6 failed |
| Fixed temp name | 1 | 106/109 passed, 3 failed |
| `dedupe-all <file>` locks default board | 1 | 106/109 passed, 3 failed |
| Check opens lock by path | 1 | 106/109 passed, 3 failed |
| Legitimately empty board counts as failure | 1 | 108/109 passed, 1 failed |
| Mode read without following symlink | 1 | 108/109 passed, 1 failed (`got=755`) |

## Not proven

- Linux (`ubuntu-latest` / uutils `stat`) was not run locally; `stat -L -c '%a' ... || stat -L -f '%Lp'` handles GNU/uutils before BSD `stat`.
- CI-only suites (`tests/test-wrap*.sh`, `tests/test-hooks.sh`, `tests/test-board.sh`, `tests/test-board-writeback.sh`, `tests/test-board-publish.sh`, `tests/test-board-sweep-mirror.sh`, `tests/test-ship-gate*.sh`, `tests/test-lane*.sh`) and `--all` were not started on this host.
