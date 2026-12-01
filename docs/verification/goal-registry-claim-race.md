# Verification: goal-registry-claim-race

Headless shell library fix (`fix/goal-registry-claim-race`, off `origin/master`): no visible surface.

Fixes intermittent timeout failure of `tests/test-goal-registry-race.sh` section 4 (`12/12 concurrent disjoint claims succeed with 40 records present`) on macOS CI runners (`macos-latest` shard 5, run `46579138819`: `11/12, total=51`).

## Root cause and baseline reproduction

On macOS (where `flock(1)` is absent and `lib/goal/goal-lock.sh` falls back to `perl`), two factors combined under CPU load to exhaust the 20s `GOAL_LOCK_TIMEOUT`:

1. `lib/goal/goal-lock.sh` polled `perl -MFcntl=:flock` with `LOCK_EX|LOCK_NB` every 0.1s per waiting process (up to 110 Perl spawns/sec across 11 waiters), starving the active lock holder on shared cores.
2. `lib/goal/goal-registry.sh` held `.claim.lock` while running `git rev-parse` twice, calling `reg_get` in two subshells per `.goal` record across two full scans, and re-running `gate_normalize_glob` (which forks `grep`) on the caller's own globs for every existing record and again on the post-write re-read.

Baseline measurements on `origin/master` (`e640d96f`):

- Single claim with 40 records (idle): `829 ms`; 12 concurrent claims wall time (idle): `9,479 ms` (12th claim finished at `9,446 ms`).
- Unloaded stress (`parallel=4`, `load=0`, 20 runs, 180s cap with process-group kill): `20/20` passed (`58.2s` to `62.3s` per run).
- Loaded stress matching CI macOS wall time (`load=14` CPU burners at `nice -n 15`, suite at `nice -n 15`, 180s to 240s cap with process-group kill):
  - Single loaded copy (`131s`): `0/1` passed, `FAIL 12/12 concurrent disjoint claims succeed with 40 records present (9/12, total=49)`.
  - 4 concurrent loaded copies (`115.6s` to `116.8s`): `0/4` passed, all 4 failed `FAIL 12/12 concurrent disjoint claims succeed with 40 records present (5/12, total=45)`.
  - Combined loaded baseline: `0/5` passed (`5/5` failed, `100%` failure rate on section 4).
- Instrumented section-4 probe under CPU load captured the exact losing-claim stderr right at the 20s lock bound: `REFUSED: goal-lock: could not lock '<dir>/.claim.lock' (rc=1)` (`20406ms` to `20432ms`).

## Fix

1. `lib/goal/goal-lock.sh`: on the `perl` path, block in kernel `flock($f, LOCK_EX)` with `POSIX::sigaction(SIGALRM, ...)` (`_exit(1)`) and `EINTR` retry instead of polling `LOCK_NB` every 0.1s (`limit <= 0` stays `LOCK_EX|LOCK_NB`). Keeps the `flock -n 9` loop unchanged when `flock(1)` is present.
2. `lib/goal/goal-registry.sh`: compute `branch`, `worktree`, and normalized caller globs via `gate_normalize_glob` before acquiring `.claim.lock`; read `slug` and `touches` in one in-process pass (`_reg_read_record`) with identical unreadable-record refusal and an explicit `if [ "$got_s" -eq 1 ] && [ "$got_t" -eq 1 ]; then break; fi` exit so legacy records missing `slug=` or `touches=` keep exit 0; skip re-normalizing records already verified disjoint in pass 1 during the post-write re-read (`_reg_scan_collision`) while still checking any new or changed record.
3. `tests/test-goal-registry-race.sh`: add a legacy-record test in section 8 (temp registry with records missing `slug=` or `touches=`) so missing-key records stay pinned.

## Green runs

### 1. Shellcheck and section-4 latency (after fix)

```text
Command: shellcheck -S warning lib/goal/goal-lock.sh lib/goal/goal-registry.sh tests/test-goal-registry-race.sh
Exit: 0
Output:
(no warnings or errors)
Verdict: PASS
```

```text
Command: bash -c 'REG="$(pwd)/lib/goal/goal-registry.sh"; ... # 40 pre-existing records + solo and 12 concurrent disjoint claims'
Exit: 0
Output:
single claim with 40 records (AFTER): 233 ms
12 concurrent claims wall time (AFTER): 2863 ms
batch-01 rc=0 dur=304ms err=
batch-09 rc=0 dur=2590ms err=
batch-11 rc=0 dur=2820ms err=
Verdict: PASS
```

Single-claim latency dropped from `829 ms` to `233 ms` (3.56x faster), and 12-claim wall time dropped from `9,479 ms` to `2,863 ms` (3.31x faster).

### 2. Loaded and unloaded 20-run stress of test-goal-registry-race.sh

Each run ran in its own process group (`POSIX::setsid`) under a hard wall-time cap with `kill -9 -$pid` cleanup.

```text
Command: perl stress-race.pl 20 4 240 after-loaded-20 14
Exit: 0
Output:
run 17: PASS (76.3s)
run 19: PASS (76.1s)
run 18: PASS (76.9s)
run 20: PASS (77.1s)

SUMMARY: 20/20 passed, 0 failed (0 timed out), parallel=4, load=14, cap=240s
Verdict: PASS
```

```text
Command: perl stress-race.pl 20 4 180 after-p4-20 0
Exit: 0
Output:
run 18: PASS (48.3s)
run 17: PASS (49.5s)
run 19: PASS (49.1s)
run 20: PASS (49.1s)

SUMMARY: 20/20 passed, 0 failed (0 timed out), parallel=4, load=0, cap=180s
Verdict: PASS
```

### 3. Goal, contract, lint, and meta suites

```text
Command: bash tests/test-goal-lock.sh && bash tests/test-goal-dispatch.sh && bash tests/test-meta-goal-ledger.sh && bash tests/test-attempt-state-race.sh
Exit: 0
Output:
test-goal-lock: all cases passed
  TOTAL: 20   PASS: 20   FAIL: 0   SKIP: 0
Passed: 40 / 40
All meta tests passed.
test-attempt-state-race: all cases passed
Verdict: PASS
```

```text
Command: bash lib/goal/tests/test-megagoals.sh && bash tests/test-board-work.sh && bash tests/test-boundary-lint.sh && bash tests/test-kit-contract.sh && bash tests/test-meta.sh
Exit: 0
Output:
smoke: all 15 passed
=== kit-contract: 33 passed, 0 failed ===
Passed: 945 / 945
All meta tests passed.
Verdict: PASS
```

```text
Command: bash scripts/check-owners.sh && bash scripts/secret-scan.sh && bash tests/test-no-scattered-ids.sh && bash tests/test-no-personal-paths.sh
Exit: 0
Output:
owners: 14 paths, all have a row
secret-scan: 2314 tracked files, no secret found
test-no-scattered-ids: all 9 passed
Passed: 3 / 3
All no-personal-paths tests passed.
Verdict: PASS
```

### 4. Legacy-record regression fix (red before fix, green loaded after fix)

Before replacing `[ "$got_s" -eq 1 ] && [ "$got_t" -eq 1 ] && break` with `if [ "$got_s" -eq 1 ] && [ "$got_t" -eq 1 ]; then break; fi`, the new section 8 legacy-record test failed as expected:

```text
Command: bash tests/test-goal-registry-race.sh
Exit: 1
Output:
=== 8. unreadable existing record refuses claim ===
  PASS non-regular directory .goal record refuses claim and writes nothing
  PASS unreadable (chmod 000) .goal record refuses claim and writes nothing
  FAIL legacy .goal records missing slug= or touches= do not block disjoint claims
test-goal-registry-race: 17 passed, 1 FAILED of 18
Verdict: RED, as expected
```

After applying the `_reg_read_record` fix, `test-goal-lock.sh`, `test-goal-dispatch.sh`, and a bounded loaded run of `tests/test-goal-registry-race.sh` all pass:

```text
Command: bash tests/test-goal-lock.sh && bash tests/test-goal-dispatch.sh && perl stress-race.pl 1 1 240 after-fix-loaded-1 14
Exit: 0
Output:
test-goal-lock: all cases passed
  TOTAL: 20   PASS: 20   FAIL: 0   SKIP: 0
run 01: PASS (86.8s)
SUMMARY: 1/1 passed, 0 failed (0 timed out), parallel=1, load=14, cap=240s
  PASS legacy .goal records missing slug= or touches= do not block disjoint claims
test-goal-registry-race: all 18 passed
Verdict: PASS
```

## Negative control

Removing the `goal_lock` call from `lib/goal/goal-registry.sh` disables kernel lock serialization for registry claims; `tests/test-goal-registry-race.sh` turns RED (`9 passed, 8 FAILED of 17`) and returns GREEN after restore.

```text
Command: bash tests/test-goal-registry-race.sh
Exit: 1
Output:
  FAIL 200/200 TERM/INT/HUP/KILL at random moments leave whole store and unblocked lock (bad=200)

=== 10. KILL of shell only while stub mv publishes a claim ===
  FAIL KILL of shell during stub mv: next overlapping claim waited (116ms) and refused

=== 11. release during claim and lock visibility ===
  PASS 5/5 release during claim preserves other records (5/5)
  PASS list ignores .claim.lock file when no goals exist

=== 12. sequential control ===
  PASS sequential disjoint claims succeed
  PASS sequential overlapping claim is refused with existing format
  FAIL list, log, release, re-claim, and persistent .claim.lock behave as expected

test-goal-registry-race: 9 passed, 8 FAILED of 17
Verdict: RED, as expected
```

Broke via `bash scripts/negctl.sh "bash tests/test-goal-registry-race.sh" "perl -i -ne 'print unless /goal_lock /' lib/goal/goal-registry.sh"` (changed: `lib/goal/goal-registry.sh`). Restored with `git checkout`; the tree is clean and the test is green again (exit 0).

## Rollback

Revert the branch or merge commit (restoring `lib/goal/goal-lock.sh`, `lib/goal/goal-registry.sh`, and `tests/test-goal-registry-race.sh` to `57439b11`):

```bash
git revert <merge-sha>
```

No external state, lock file format, or `.goal` record schema changes.
