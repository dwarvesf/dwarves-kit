# Verification: goal-state-kernel-lock

Serializes writing verbs in `lib/goal/attempt-state.sh` (per task via `<task>.lock`) and `lib/goal/goal-registry.sh claim` (per registry via `.claim.lock`) using one shared kernel `flock(2)` helper (`lib/goal/goal-lock.sh`, 30 lines) on fd 9 with time-bounded waits, `flock(1)` or `perl` locking, atomic temp-file publish in `goal-registry.sh`, signal-safe kernel release, non-piping `_legal` transition matching, and fail-closed `reg_get` on unreadable records.

## Store readers checked
Lock files stay in place, are never removed or replaced, and match no reader glob:

- `kit-attempts` (`<task>.lock` does not match `*.task`):
  - `lib/goal/attempt-state.sh`: `_load` reads `<task>.task`; `as_list` globs `"$dir"/*.task`; `as_release` removes `<task>.task` only.
  - `lib/mega/mega.sh`: checks `[ -f "$d/$id.task" ]` and invokes `attempt-state.sh status` and `commit-result`.
- `kit-goals` (`.claim.lock` and `.<slug>.tmp.<pid>` do not match `*.goal`):
  - `lib/goal/goal-registry.sh`: `_reg_first_collision` globs `"$dir"/*.goal`; `reg_list` globs `"$dir"/*.goal`; `reg_release` removes `<slug>.goal` and `<slug>.attempts` only.
  - `lib/board/work.sh`: `src_claims` invokes `goal-registry.sh list`.
  - `lib/goal/goal.sh`: forwards the `registry` verb to `goal-registry.sh`.
  - `lib/goal/wt.sh`: invokes `goal-registry.sh release`.

## Green run
```
Command: nice -n 10 /bin/bash tests/test-goal-lock.sh
Exit: 0
Output:
PASS mutual exclusion across 12 concurrent pairs (count=24, zero overlap, lock file kept)
PASS old plain lock file taken at once (116ms) with inode preserved
PASS live goal_lock holder refuses contender after bound (2923ms >= 1600ms, 1 error line)
PASS raw perl flock on exact lock file blocks goal_lock (2904ms)
PASS time bound holds under slow flock contention (3387ms, not a try count)
PASS flock(1) present (stub calling perl) is used and enforces exclusion
PASS flock(1) absent falls back to perl and enforces exclusion
PASS flock and perl both missing: refused with 1 line and nothing written
PASS unwritable folder refused with 1 line and nothing written
PASS lock path that is a folder refused with 1 line and directory intact
PASS TERM, INT, HUP and KILL on holder all release lock for next caller
PASS short child inheriting fd 9 holds lock after parent KILL (657ms wait)
PASS background child closing 9>&- does not hold lock after parent exits (117ms)
test-goal-lock: all cases passed
Verdict: PASS on /bin/bash 3.2.57

Command: nice -n 10 /opt/homebrew/bin/bash tests/test-goal-lock.sh
Exit: 0
Output:
PASS mutual exclusion across 12 concurrent pairs (count=24, zero overlap, lock file kept)
PASS old plain lock file taken at once (117ms) with inode preserved
PASS live goal_lock holder refuses contender after bound (3168ms >= 1600ms, 1 error line)
PASS raw perl flock on exact lock file blocks goal_lock (2844ms)
PASS time bound holds under slow flock contention (3130ms, not a try count)
PASS flock(1) present (stub calling perl) is used and enforces exclusion
PASS flock(1) absent falls back to perl and enforces exclusion
PASS flock and perl both missing: refused with 1 line and nothing written
PASS unwritable folder refused with 1 line and nothing written
PASS lock path that is a folder refused with 1 line and directory intact
PASS TERM, INT, HUP and KILL on holder all release lock for next caller
PASS short child inheriting fd 9 holds lock after parent KILL (649ms wait)
PASS background child closing 9>&- does not hold lock after parent exits (120ms)
test-goal-lock: all cases passed
Verdict: PASS on /opt/homebrew/bin/bash 5.3.20

Command: nice -n 10 /bin/bash tests/test-attempt-state-race.sh
Exit: 0
Output:
PASS commit-result vs mark-disconnected (0ms delay, 15 rounds): COMMITTED survived every round
PASS commit-result vs mark-disconnected (20ms delay, 15 rounds): COMMITTED survived every round
PASS commit-result vs mark-disconnected (50ms delay, 15 rounds): COMMITTED survived every round
PASS two concurrent dispatch calls (15 rounds): exactly one DISPATCHED each round
PASS live holder refused after bound (2783ms), store unchanged, reader unblocked
PASS old plain lock file taken at once (116ms) with inode preserved
PASS TERM, INT, HUP and KILL at 200 random moments: next caller entered and store stayed whole
PASS KILL of shell while stub mv runs: next caller waited (661ms) and saw ref-mv
PASS 1,000 legal moves across 4 concurrent processes: none refused
PASS directory at task lock path refuses dispatch and writes no task file
PASS sequential control: single-caller output, exit codes, and persistent lock file unchanged
test-attempt-state-race: all cases passed
Verdict: PASS on /bin/bash 3.2.57

Command: nice -n 10 /opt/homebrew/bin/bash tests/test-attempt-state-race.sh
Exit: 0
Output:
PASS commit-result vs mark-disconnected (0ms delay, 15 rounds): COMMITTED survived every round
PASS commit-result vs mark-disconnected (20ms delay, 15 rounds): COMMITTED survived every round
PASS commit-result vs mark-disconnected (50ms delay, 15 rounds): COMMITTED survived every round
PASS two concurrent dispatch calls (15 rounds): exactly one DISPATCHED each round
PASS live holder refused after bound (2567ms), store unchanged, reader unblocked
PASS old plain lock file taken at once (122ms) with inode preserved
PASS TERM, INT, HUP and KILL at 200 random moments: next caller entered and store stayed whole
PASS KILL of shell while stub mv runs: next caller waited (655ms) and saw ref-mv
PASS 1,000 legal moves across 4 concurrent processes: none refused
PASS directory at task lock path refuses dispatch and writes no task file
PASS sequential control: single-caller output, exit codes, and persistent lock file unchanged
test-attempt-state-race: all cases passed
Verdict: PASS on /opt/homebrew/bin/bash 5.3.20

Command: nice -n 10 /bin/bash tests/test-goal-registry-race.sh
Exit: 0
Output:
  PASS 25/25 overlapping pairs yield 1 CLAIMED, 1 REFUSED, persistent lock (25/25)
  PASS 10/10 disjoint pairs both succeed (10/10)
  PASS 5/5 three-way overlapping races yield 1 winner and 2 refusals (5/5)
  PASS 12/12 concurrent disjoint claims succeed with 40 records present (12/12, total=52)
  PASS 20/20 old-vs-new mixed races produce never two winners (bad=0)
  PASS live holder refuses claim after bound (2232ms >= 1600ms, 1 error line, no record)
  PASS directory unchanged during live hold and list stays unblocked
  PASS old plain .claim.lock taken at once (110ms) with inode preserved
  PASS non-regular directory .goal record refuses claim and writes nothing
  PASS unreadable (chmod 000) .goal record refuses claim and writes nothing
  PASS 200/200 TERM/INT/HUP/KILL at random moments leave whole store and unblocked lock (bad=0)
  PASS KILL of shell during stub mv: next overlapping claim waited (641ms) and refused
  PASS 5/5 release during claim preserves other records (5/5)
  PASS list ignores .claim.lock file when no goals exist
  PASS sequential disjoint claims succeed
  PASS sequential overlapping claim is refused with existing format
  PASS list, log, release, re-claim, and persistent .claim.lock behave as expected
test-goal-registry-race: all 17 passed
Verdict: PASS on /bin/bash 3.2.57

Command: nice -n 10 /opt/homebrew/bin/bash tests/test-goal-registry-race.sh
Exit: 0
Output:
test-goal-registry-race: all 17 passed
Verdict: PASS on /opt/homebrew/bin/bash 5.3.20

Command: nice -n 10 bash tests/test-attempt-state.sh (before and after)
Exit: 0
Output:
test-attempt-state: all cases passed (27 PASS, 0 failed; same count as before)
Verdict: PASS

Command: nice -n 10 bash tests/test-mega-tick.sh (before and after)
Exit: 0
Output:
test-mega-tick: 191 passed, 0 failed (same count as before)
Verdict: PASS

Command: nice -n 10 bash tests/test-meta-goal-ledger.sh (before and after)
Exit: 0
Output:
Passed: 40 / 40
All meta tests passed. (same count as before)
Verdict: PASS

Command: nice -n 10 bash tests/test-goal-dispatch.sh (before and after)
Exit: 0
Output:
TOTAL: 20   PASS: 20   FAIL: 0   SKIP: 0 (same count as before)
Verdict: PASS
```

## Negative control
In an isolated `mktemp` scratch copy (working tree untouched and green):

1. Full fix removed (reverted to `origin/master` `4f2c9a27`):
```
Command: KIT_DIR="$SCRATCH" /bin/bash "$SCRATCH/tests/test-goal-lock.sh"
Exit: 1
Output:
FAIL lib/goal/goal-lock.sh missing
test-goal-lock: 1 case(s) failed
Verdict: RED

Command: KIT_DIR="$SCRATCH" /bin/bash "$SCRATCH/tests/test-attempt-state-race.sh"
Exit: 10
Output:
FAIL commit-result vs mark-disconnected (0ms delay, 15 rounds): 15 round(s) lost COMMITTED or lock file
FAIL commit-result vs mark-disconnected (20ms delay, 15 rounds): 15 round(s) lost COMMITTED or lock file
FAIL commit-result vs mark-disconnected (50ms delay, 15 rounds): 15 round(s) lost COMMITTED or lock file
FAIL two concurrent dispatch calls (15 rounds): 15 round(s) failed mutual exclusion
FAIL live holder failed (rc=0 rrc=0 elapsed=130ms out=COMMITTED t-live attempt=a1 ref=ref-live)
FAIL signal stress at 200 random moments: 200/200 round(s) failed
FAIL stub mv KILL test failed (nrc=0 elapsed=132ms mv_done=no nout=COMMITTED t-mv attempt=a1 ref=ref-after)
FAIL 1,000 legal moves under 4-process load: 1 move(s) refused
FAIL directory at task lock path failed (rc=0 task=written)
FAIL sequential control failed
test-attempt-state-race: 10 case(s) failed
Verdict: RED

Command: KIT_DIR="$SCRATCH" /bin/bash "$SCRATCH/tests/test-goal-registry-race.sh"
Exit: 1
Output:
  FAIL 25/25 overlapping pairs yield 1 CLAIMED, 1 REFUSED, persistent lock (0/25)
  FAIL 10/10 disjoint pairs both succeed (0/10)
  FAIL 5/5 three-way overlapping races yield 1 winner and 2 refusals (1/5)
  FAIL live holder refuses claim after bound (228ms >= 1600ms, 1 error line, no record)
  FAIL directory unchanged during live hold and list stays unblocked
  FAIL non-regular directory .goal record refuses claim and writes nothing
  FAIL unreadable (chmod 000) .goal record refuses claim and writes nothing
  FAIL 200/200 TERM/INT/HUP/KILL at random moments leave whole store and unblocked lock (bad=200)
  FAIL KILL of shell while stub mv runs (stub mv never started)
  FAIL 5/5 release during claim preserves other records (4/5)
  FAIL list, log, release, re-claim, and persistent .claim.lock behave as expected
test-goal-registry-race: 6 passed, 11 FAILED of 17
Verdict: RED
```

2. Six planted faults (all RED in scratch copies, working tree unchanged):
```
Planted fault: lock not taken (goal_lock returns 0)
Command: KIT_DIR="$SCRATCH" /bin/bash "$SCRATCH/tests/test-goal-lock.sh"
Exit: 10
Output:
FAIL mutual exclusion failed (bad=12 count=9 lock=missing)
FAIL live goal_lock holder bound failed (rc=0 elapsed=123ms err_lines=0 err=)
FAIL raw perl flock contention failed (rc=0 elapsed=116ms out=ENTERED)
test-goal-lock: 10 case(s) failed
Verdict: RED

Planted fault: lock taken in shared mode (LOCK_SH / flock -sn 9)
Command: KIT_DIR="$SCRATCH" /bin/bash "$SCRATCH/tests/test-goal-lock.sh"
Exit: 4
Output:
FAIL mutual exclusion failed (bad=12 count=23 lock=present)
FAIL live goal_lock holder bound failed (rc=0 elapsed=119ms err_lines=0 err=)
FAIL flock(1) present path failed (rc=1 rc2=1 called=yes)
FAIL inherited fd 9 test failed (rc=0 elapsed=121ms)
test-goal-lock: 4 case(s) failed
Verdict: RED

Planted fault: lock taken on another file (${lf}.other)
Command: KIT_DIR="$SCRATCH" /bin/bash "$SCRATCH/tests/test-goal-lock.sh"
Exit: 4
Output:
FAIL mutual exclusion failed (bad=0 count=24 lock=missing)
FAIL raw perl flock contention failed (rc=0 elapsed=114ms out=ENTERED)
FAIL flock(1) present path failed (rc=0 rc2=0 called=yes)
FAIL flock(1) absent perl fallback failed (rc=0 rc2=0)
test-goal-lock: 4 case(s) failed
Verdict: RED

Planted fault: re-read dropped in goal-registry.sh
Command: KIT_DIR="$SCRATCH" /bin/bash "$SCRATCH/tests/test-goal-registry-race.sh"
Exit: 1
Output:
  FAIL 20/20 old-vs-new mixed races produce never two winners (bad=13)
test-goal-registry-race: 16 passed, 1 FAILED of 17
Verdict: RED

Planted fault: lock file removed at end of claim
Command: KIT_DIR="$SCRATCH" /bin/bash "$SCRATCH/tests/test-goal-registry-race.sh"
Exit: 1
Output:
  FAIL 25/25 overlapping pairs yield 1 CLAIMED, 1 REFUSED, persistent lock (0/25)
  FAIL 10/10 disjoint pairs both succeed (0/10)
  FAIL old plain .claim.lock taken at once (120ms) with inode preserved
  FAIL 200/200 TERM/INT/HUP/KILL at random moments leave whole store and unblocked lock (bad=200)
  FAIL list, log, release, re-claim, and persistent .claim.lock behave as expected
test-goal-registry-race: 12 passed, 5 FAILED of 17
Verdict: RED

Planted fault: count of tries in place of time
Command: KIT_DIR="$SCRATCH" /bin/bash "$SCRATCH/tests/test-goal-lock.sh"
Exit: 1
Output:
FAIL time bound under slow contention failed (rc=124 elapsed=8682ms)
test-goal-lock: 1 case(s) failed
Verdict: RED
```

The scratch directory was removed on exit; the working tree remained untouched and green.

## Not proven
- Linux / Ubuntu runtime with native util-linux `flock(1)` was not run locally (macOS host lacks `flock(1)`; native `flock(1)` was exercised through a `perl`-backed stub, and CI covers Linux).
- CI-only suites (`tests/test-wrap*.sh`, `tests/test-hooks.sh`, `tests/test-board.sh`, `tests/test-ship-gate*.sh`, `tests/test-lane*.sh`), `--all`, and the mutation runner were not run locally per slice rules.
- Cross-host shared filesystems (such as NFS where `flock(2)` semantics differ from local POSIX filesystems) are outside the single-host scope and were not tested.
- Concurrent races between every other pair of `attempt-state.sh` writing verbs (`resume`, `lose-attempt`, `abandon`, `release`) share `_lock_task` and were not each stress-tested pairwise.
