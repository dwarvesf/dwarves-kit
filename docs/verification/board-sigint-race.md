# Verification: board-sigint-race

Headless, no visible surface (shell library `lib/board/backlog.sh` and test suite `tests/test-board-lock-required.sh`).

## Root cause

Three interacting defects produced the intermittent macOS CI failure `temp file beside board removed on SIGINT (stray=1)`:

1. **`lib/board/backlog.sh` (`_board_locked`)**: the Python lock wrapper ran the inner `backlog.sh` via `subprocess.call()`. On `SIGINT`, Python's default handler raised `KeyboardInterrupt`, and CPython's `subprocess.call()` exception handler called `p.kill()` (`SIGKILL`) on the inner bash process before its `INT` cleanup trap could unlink `$_BOARD_TMP`. Only `SIGINT` was affected because Python does not convert `SIGTERM` or `SIGHUP` into `KeyboardInterrupt`.
2. **`lib/board/backlog.sh` (`_mk_tmp`)**: `mktemp "$1.tmp.XXXXXX"` created the temp file before the `EXIT`/`TERM`/`INT`/`HUP` cleanup traps were registered, leaving a window where an early `SIGINT` orphaned the newly created file.
3. **`tests/test-board-lock-required.sh` (`PAUSE_AWK_BIN/awk` and section 10)**: the stub `awk` looped on `sleep 0.05` with default `SIGINT`. When `os.killpg(..., SIGINT)` landed near a `sleep 0.05` exit boundary, Bash's wait-and-cooperative-exit (WCE) rule discarded `SIGINT` in the stub `awk`, holding the inner bash open long enough for `subprocess.call()` to `SIGKILL` it (and longer than section 10's 5s poll loop). Section 10 also exited 0 silently if `inner_pid` remained alive after polling.

Review round finding (B1): installing a permanent no-op `SIGINT` handler (`lambda *_: None`) in `_board_locked` swallowed subsequent Ctrl-C signals if a child ignored `SIGINT` or failed to exit. Making the handler one-shot (`lambda *_: signal.signal(signal.SIGINT, signal.SIG_DFL)`) lets the first `SIGINT` wait for the child's cleanup trap while a second `SIGINT` exits the wrapper promptly.

## Fix

- `lib/board/backlog.sh` (`_mk_tmp`): initialize `_BOARD_TMP=""` and register the `EXIT`, `TERM`, `INT`, and `HUP` cleanup traps before invoking `mktemp "$1.tmp.XXXXXX"`.
- `lib/board/backlog.sh` (`_board_locked`): replace `subprocess.call()` with `subprocess.Popen(...).wait()` under a one-shot `SIGINT` handler (`lambda *_: signal.signal(signal.SIGINT, signal.SIG_DFL)` when not `SIG_IGN`, so the child still inherits `SIG_DFL` on `execve`). The first `SIGINT` waits for the inner verb's `INT` cleanup trap; a second `SIGINT` terminates the wrapper promptly via `SIG_DFL`. When the child exits on `SIGINT`, re-raise `SIGINT` with `SIG_DFL` (or exit `128 - rc` for other signals).
- `tests/test-board-lock-required.sh`: trap `INT` inside `PAUSE_AWK_BIN/awk` so WCE never discards `SIGINT`, write `$PAUSE_READY_FILE` atomically via temp+`mv`, fail loudly if `inner_pid` fails to exit, clean up process groups in `finally`, and add deterministic cases for slow-exiting `awk` under `SIGINT`, a child ignoring `SIGINT` receiving two `SIGINT`s 0.5s apart, and `SIGINT` landing during `mktemp`.

## Failure rate before and after

Bounded phase-sweep loop (uniform 0-54ms arrival phase across the 50ms sleep boundary, per-run timeout and process-group `SIGKILL` cleanup):

- **Before fix (`origin/master` 73420d47)**:
  - Bash 5 (`/opt/homebrew/bin/bash`): `7/100` failed (`7.0%`, all 7 `stray=1` with `inner_pid` already killed by `SIGKILL` and stub `awk` orphaned to PID 1).
  - Bash 3.2 (`/bin/bash`): `5/100` failed (`5.0%`, all 5 `stray=1` with `inner_pid` already killed).
- **After fix (`edcdaa76`)**:
  - Bash 5 (`/opt/homebrew/bin/bash`): `0/200` failed (`0.0%`).
  - Bash 3.2 (`/bin/bash`): `0/200` failed (`0.0%`).

## Recorded runs

### 1. Second-SIGINT regression case red before fix

Command: `/opt/homebrew/bin/bash tests/test-board-lock-required.sh` (with permanent `lambda *_: None` handler before one-line fix)
Exit: 1
Output:
```text
wrapper stayed blocked after second SIGINT
  FAIL second SIGINT ends lock wrapper promptly when child ignores SIGINT (rc=1)
  PASS board unchanged after second SIGINT on SIGINT-ignoring child
  FAIL temp file removed when SIGINT-ignoring child finishes (stray=1)
test-board-lock-required: 115/117 passed, 2 failed
```

### 2. Full suite on system bash 3.2 and bash 5 after fix

Command: `/bin/bash tests/test-board-lock-required.sh && /opt/homebrew/bin/bash tests/test-board-lock-required.sh`
Exit: 0
Output:
```text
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
  PASS verb exits non-zero on SIGINT during slow child wind-down
  PASS board unchanged after SIGINT during slow child wind-down
  PASS temp file beside board removed on SIGINT during slow child wind-down
  PASS second SIGINT ends lock wrapper promptly when child ignores SIGINT
  PASS board unchanged after second SIGINT on SIGINT-ignoring child
  PASS temp file removed when SIGINT-ignoring child finishes
  PASS verb exits non-zero when SIGINT lands during mktemp
  PASS board unchanged when SIGINT lands during mktemp
  PASS temp file removed when SIGINT lands right after mktemp creates it
== 11. No-op python3 exiting 0 without running reports failure ==
  PASS set fails when python3 exits 0 without running
  PASS dedupe fails when python3 exits 0 without running
  PASS dedupe-all fails when python3 exits 0 without running
  PASS child set fails when python3 exits 0 without running
  PASS board unchanged after no-op python3 attempts

test-board-lock-required: 117/117 passed, 0 failed
```

### 3. Bounded 200-run SIGINT loop after fix (bash 5 and bash 3.2)

Command: `python3` bounded 200-iteration SIGINT phase-sweep loop (0-54ms phase, 10s wait cap, process-group `SIGKILL` in `finally`) against `lib/board/backlog.sh` on `/opt/homebrew/bin/bash` and `/bin/bash`
Exit: 0
Output:
```text
POST-FIX-R2 (uniform 0-54ms phase) /opt/homebrew/bin/bash: 0/200 failed (0.0%)
POST-FIX-R2 (uniform 0-54ms phase) /bin/bash: 0/200 failed (0.0%)
```

### 4. Template guard, registry, and changed suites

Command: `bash tests/test-mktemp-template-guard.sh`
Exit: 0
Output:
```text
=== G1: the live tree has no bare mktemp and no unguarded test use ===
  PASS scanned 865 files
  PASS no violations
=== 11 passed, 0 failed ===
```

Command: `bash lib/registry/feature-registry.sh check && bash tests/run-all.sh --changed --time`
Exit: 0
Output:
```text
feature-registry: docs/reference/FEATURES.md is fresh
run-all: --changed against 73420d47: 2 changed files -> 44 suites (37 named, the rest always-on)
run-all: 44 suites, 4 at a time, 0 serial
test-board-lock-required                       ok (16s)
run-all: all 44 suites passed, 0 skipped for missing tooling
```

## Negative control (negctl)

### Control A: planted fault sets trap after temp file in `_mk_tmp`

Command: bash tests/test-board-lock-required.sh
Exit: 0 (green before mutation)
Output:
```text
    PASS board unchanged when SIGINT lands during mktemp
    PASS temp file removed when SIGINT lands right after mktemp creates it
  test-board-lock-required: 114/114 passed, 0 failed
```

Mutation: restore pre-fix `_mk_tmp` in `lib/board/backlog.sh` (trap installed after `mktemp "$1.tmp.XXXXXX"`)
Changed: lib/board/backlog.sh
Exit: 1 (under mutation, RED expected)
Output:
```text
    PASS board unchanged when SIGINT lands during mktemp
    FAIL temp file removed when SIGINT lands right after mktemp creates it (stray=1)
  test-board-lock-required: 113/114 passed, 1 failed
```

Restore: git checkout HEAD -- lib/board/backlog.sh
Exit: 0 (green after restore)
Verdict: PASS

### Control B: planted fault reverts `_board_locked` to `subprocess.call`

Command: bash tests/test-board-lock-required.sh
Exit: 0 (green before mutation)
Output:
```text
    PASS verb exits non-zero on SIGINT during slow child wind-down
    PASS board unchanged after SIGINT during slow child wind-down
    PASS temp file beside board removed on SIGINT during slow child wind-down
  test-board-lock-required: 114/114 passed, 0 failed
```

Mutation: revert `_board_locked` in `lib/board/backlog.sh` from `subprocess.Popen(...).wait()` back to `subprocess.call(...)`
Changed: lib/board/backlog.sh
Exit: 1 (under mutation, RED expected)
Output:
```text
    FAIL temp file beside board removed on SIGINT during slow child wind-down (stray=1)
  test-board-lock-required: 113/114 passed, 1 failed
```

Restore: git checkout HEAD -- lib/board/backlog.sh
Exit: 0 (green after restore)
Verdict: PASS

### Control C: planted fault swallows repeated SIGINT (`lambda *_: None`)

Command: bash tests/test-board-lock-required.sh
Exit: 0 (green before mutation)
Output:
```text
    PASS board unchanged when SIGINT lands during mktemp
    PASS temp file removed when SIGINT lands right after mktemp creates it
  == 11. No-op python3 exiting 0 without running reports failure ==
    PASS set fails when python3 exits 0 without running
    PASS dedupe fails when python3 exits 0 without running
    PASS dedupe-all fails when python3 exits 0 without running
    PASS child set fails when python3 exits 0 without running
    PASS board unchanged after no-op python3 attempts

  test-board-lock-required: 117/117 passed, 0 failed
```

Mutation: replace one-shot re-arm handler `lambda *_: signal.signal(signal.SIGINT, signal.SIG_DFL)` in `lib/board/backlog.sh` with permanent no-op `lambda *_: None`
Changed: lib/board/backlog.sh
Exit: 1 (under mutation, RED expected)
Output:
```text
    PASS board unchanged when SIGINT lands during mktemp
    PASS temp file removed when SIGINT lands right after mktemp creates it
  == 11. No-op python3 exiting 0 without running reports failure ==
    PASS set fails when python3 exits 0 without running
    PASS dedupe fails when python3 exits 0 without running
    PASS dedupe-all fails when python3 exits 0 without running
    PASS child set fails when python3 exits 0 without running
    PASS board unchanged after no-op python3 attempts

  test-board-lock-required: 115/117 passed, 2 failed
```

Restore: git checkout HEAD -- lib/board/backlog.sh
Exit: 0 (green after restore)
Verdict: PASS

## Rollback

Revert the commits on `fix/board-sigint-race` (`git revert <head-sha>`) to restore the previous `_mk_tmp`, `_board_locked`, and `tests/test-board-lock-required.sh`. No persistent state, lock-file format, or board schema changed.
