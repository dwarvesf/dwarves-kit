# Verification: spec-number-stays-spent

Headless shell library fix (`l312-spec`, off `origin/master` `e75b5b2d`): no UI surface.

Fixes two defects in `lib/spec/spec-next.sh`:

1. **Realized spec numbers stay spent permanently**: `_prune_reservations` previously dropped a `RESERVE` line once its number appeared in `docs/specs/`, branches, or recent commits; deleting the spec file or branch later let `next` and `check` treat the number as free again. A realized reservation for the calling repo is now promoted once in place to `<iso> | SPENT | spec=<NNN> repo=<REPO>` in the same reservations ledger, counted by `_spent` / `_numbers` / `check` with no TTL and anchored `repo=` scoping.
2. **Kernel flock replaces mkdir-as-lock (Ubuntu 26.04 uutils fix)**: `reserve` previously serialized via a home-made `mkdir "$RES_LOCK"` + owner-file mutex, which deadlocked `tests/test-spec-reserve.sh` T20 on Ubuntu 26.04 (`uutils coreutils 0.10.0`, `uutils/coreutils#16344`: racing non-recursive `mkdir` exits 0 on `EEXIST`, allowing concurrent entry and self-deadlock on the owner PID). `reserve` now serializes via `lib/goal/goal-lock.sh` (`flock(2)` on fd 9, with `9>&-` closed in subshells), eliminating `mkdir`-as-lock, owner files, and PID/TTL reclaim races.

## Readers audited

All readers of `spec-reservations.log` / `SPEC_RESERVE_FILE` in `lib/`, `bin/`, `hooks/`, and `tests/` were searched (`rg -n "spec-reservations|SPEC_RESERVE|RESERVE" lib/ bin/ hooks/ tests/`):

- `lib/spec/spec-next.sh`: filters `RESERVE` lines by `*"| RESERVE |"*` and reads `SPENT` lines via anchored `_spent`.
- `tests/test-spec-reserve.sh`: T6 checks `count 'num=006'` (0, unaffected by `spec=006`); T11 checks expired foreign pruning for nonexistent `repo=some-other-repo` (passes because `[ ! -d "$r" ]`); T9/T14/T15/T16/T17/T18/T25 updated to verify kernel `flock(2)` semantics via `lib/goal/goal-lock.sh`.
- `tests/test-spec-find.sh` and `tests/test-spec-next-pr-scan.sh`: call `spec-next.sh` CLI only; no direct ledger parsing.
- `commands/mega.md`: updated lines 539-544 to document kernel flock, permanent `SPENT` records, and line deletion for reclaiming a burnt number.

## Root cause and RED baseline on `origin/master` (`e75b5b2d`)

### 1. Reproducing the Ubuntu 26.04 T20 failure locally (uutils `mkdir` TOCTOU)

Using a `mkdir` wrapper matching `uutils/coreutils#16344` (non-recursive `mkdir` returns 0 on racing `EEXIST` after initial `stat` sees `ENOENT`), two worktrees reserving concurrently on `origin/master` reproduced the exact Ubuntu CI failure (`round 1: total=1 distinct=1`, one worktree retrying `next()` twice and the other failing with `could not acquire lock`):

```text
Command: bash -c '<T20 5-round probe under uutils mkdir stub against origin/master lib/spec/spec-next.sh>'
Exit: 0
Output:
round 1: total=1 distinct=1 lock=free
  wa err: spec-next: open PR heads not scanned (SPEC_NEXT_NO_PR_SCAN=1) spec-next: open PR heads not scanned (SPEC_NEXT_NO_PR_SCAN=1)
  wb err: spec-next: open PR heads not scanned (SPEC_NEXT_NO_PR_SCAN=1) spec-next reserve: could not acquire lock after 20 tries (<tmp>/repo/res-1.log.lock)
```

### 2. Full new suite RED baseline on `origin/master` (`e75b5b2d`)

```text
Command: bash tests/test-spec-next-spent.sh
Exit: 1
Output:
=== T1: realized file deleted -- number stays spent ===
  FAIL T1 check 006 stays TAKEN after file deletion (missing 'TAKEN' in: ... SPEC-006 is free rc=0)
  FAIL T1 next does not reissue deleted 006 after 007 expires (want '007' got '006')
=== T16: T20 worktree reserves under uutils mkdir EEXIST exit 0 (5 rounds) ===
=== T17: kernel flock exclusion and immediate SIGKILL release ===
  FAIL T17 reserve succeeds immediately after holder SIGKILL (006) (want '006' got '')
=== Results ===
Passed: 49 / 100
51 assertions failed.
```

## Green runs

### 1. Shellcheck and bash 5.3.20

```text
Command: shellcheck -S warning lib/spec/spec-next.sh tests/test-spec-reserve.sh tests/test-spec-next-spent.sh && bash tests/test-spec-next-spent.sh && bash tests/test-spec-reserve.sh && bash tests/test-spec-next-pr-scan.sh
Exit: 0
Output:
SHELLCHECK OK
Passed: 100 / 100
spec-next-spent green.
Passed: 70 / 70
spec-reserve green.
Passed: 8 / 8
spec-next-pr-scan green.
```

### 2. macOS `/bin/bash` 3.2.57

```text
Command: timeout -k 5 180 /bin/bash -c '/bin/bash tests/test-spec-next-spent.sh | tail -n 5; /bin/bash tests/test-spec-reserve.sh | tail -n 5; /bin/bash tests/test-spec-next-pr-scan.sh | tail -n 5'
Exit: 0
Output:
  PASS T17 lock is unheld after reserve completes
Passed: 100 / 100
spec-next-spent green.
Passed: 70 / 70
spec-reserve green.
Passed: 8 / 8
spec-next-pr-scan green.
```

### 3. GNU tools first on `PATH` (coreutils, gawk, gnu-sed) on both bash 5.3 and bash 3.2

```text
Command: PATH="<gnubin>:$PATH" timeout -k 5 180 bash -c 'bash tests/test-spec-next-spent.sh | tail -n 5; bash tests/test-spec-reserve.sh | tail -n 5; bash tests/test-spec-next-pr-scan.sh | tail -n 5'
Exit: 0
Output:
Passed: 100 / 100
spec-next-spent green.
Passed: 70 / 70
spec-reserve green.
Passed: 8 / 8
spec-next-pr-scan green.
```

```text
Command: PATH="<gnubin>:$PATH" timeout -k 5 180 /bin/bash -c '/bin/bash tests/test-spec-next-spent.sh | tail -n 5; /bin/bash tests/test-spec-reserve.sh | tail -n 5; /bin/bash tests/test-spec-next-pr-scan.sh | tail -n 5'
Exit: 0
Output:
Passed: 100 / 100
spec-next-spent green.
Passed: 70 / 70
spec-reserve green.
Passed: 8 / 8
spec-next-pr-scan green.
```

### 4. Simulated Linux `flock(1)` shim + GNU tools first on `PATH`, plus related contract suites

```text
Command: PATH="<flock-shim>:<gnubin>:$PATH" timeout -k 5 180 bash -c 'bash tests/test-spec-reserve.sh 2>/dev/null | tail -n 3; bash tests/test-spec-next-spent.sh 2>/dev/null | tail -n 3' && bash tests/test-kri-wiring.sh 2>/dev/null | tail -n 3 && bash tests/test-mega-reconcile.sh 2>/dev/null | tail -n 3 && bash tests/test-advisor.sh 2>/dev/null | tail -n 3
Exit: 0
Output:
Passed: 70 / 70
spec-reserve green.
Passed: 100 / 100
spec-next-spent green.
=== 31/31 passed ===
=== 35/35 passed, 0 failed ===
=== 42/42 passed, 0 failed ===
```

## Negative control and planted faults (isolated scratch copy)

All negative control probes ran in a temporary scratch copy without mutating the workspace, each capped by `timeout -k 5 90`:

```text
Command: bash -c '<9 planted-fault negative control probes in isolated scratch copy>'
Exit: 1
Output:
Mutant [M0-origin-master] (test-spec-next-spent.sh): Exit=124 (baseline direct run: Exit=1, Passed: 49 / 100, 51 assertions failed)
Mutant [M1-no-goal-lock] (test-spec-reserve.sh): Exit=1 | Passed: 58 / 70 12 assertions failed.
Mutant [M2-drop-spent-from-numbers] (test-spec-next-spent.sh): Exit=1 | Passed: 69 / 100 31 assertions failed.
Mutant [M3-drop-foreign-dir-guard] (test-spec-next-spent.sh): Exit=1 | Passed: 98 / 100 2 assertions failed.
Mutant [M4-no-promo-dedupe] (test-spec-next-spent.sh): Exit=1 | Passed: 99 / 100 1 assertions failed.
Mutant [M5-unanchored-promo-dedupe] (test-spec-next-spent.sh): Exit=1 | Passed: 99 / 100 1 assertions failed.
Mutant [M6-no-x-number-anchor] (test-spec-next-spent.sh): Exit=1 | Passed: 98 / 100 2 assertions failed.
Mutant [M7-no-unterminated-read] (test-spec-next-spent.sh): Exit=1 | Passed: 98 / 100 2 assertions failed.
Mutant [M8-piped-check] (test-spec-next-spent.sh): Exit=1 | Passed: 99 / 100 1 assertions failed.
Verdict: RED
```

## Rollback

Revert the commit(s) on this branch (`git revert <sha>`). Existing `| SPENT |` lines in `spec-reservations.log` are harmlessly ignored by older `spec-next.sh` (which only parses `| RESERVE |` lines); any regular lock file at `spec-reservations.log.lock` can be removed (`rm -f <kit-log-dir>/spec-reservations.log.lock`) if rolling back to the old `mkdir`-lock implementation. To reclaim an individual burnt number without rolling back, delete its exact `| SPENT | spec=<NNN> repo=<REPO>` line from `spec-reservations.log`.

## Not proven

- Native Ubuntu 26.04 kernel/uutils runner execution (reproduced locally via the `uutils/coreutils#16344` `mkdir` stub, GNU coreutils/gawk/gnu-sed first on `PATH`, and a `flock(1)` shim; full Ubuntu matrix runs in CI).
- Live GitHub open-PR scanning (`SPEC_NEXT_NO_PR_SCAN=0`).
- Spec numbers created without `reserve` (never present in the ledger) or deleted before any later `reserve` observes realization are not recorded as `SPENT`.
