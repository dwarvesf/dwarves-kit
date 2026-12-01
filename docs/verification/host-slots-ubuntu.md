# Verification: host-slots-ubuntu

Headless shell library fix (`fix/host-slots-ubuntu`, off `origin/master`): no visible surface.

Fixes consecutive Ubuntu 26.04 CI failures of `tests/test-host-slots.sh` on `ubuntu-latest` shard 2/5 (master runs `46580901330` at `57439b11`: `FAIL max concurrency is exactly 2 (saw 3)` in 10s, and `46590232086` at `93198119`: `FAIL max concurrency is exactly 2 (saw 4)` in 9s).

## Root cause and baseline reproduction

`ubuntu-latest` runs Ubuntu 26.04 LTS with `mkdir (uutils coreutils) 0.10.0`. In that version, non-recursive `mkdir` has a confirmed TOCTOU bug (`uutils/coreutils#16344`): when another process creates the directory between uutils `mkdir`'s initial `statx` (returning `ENOENT`) and its `mkdir(2)` call (returning `EEXIST`), uutils stats again, sees `S_IFDIR`, and exits `0`.

In `tests/lib/host-slots.sh`, both `host_slot_acquire` (`mkdir "$dir/slot-$i"`) and `_hs_reclaim` (`mkdir "$lock"`) assumed non-recursive `mkdir` exits non-zero on `EEXIST`. When 5 holders start simultaneously in `tests/test-host-slots.sh` Case 1 (`KIT_TEST_HOST_SLOTS=2`), 3 or 4 contenders receive exit `0` from racing `mkdir "$dir/slot-0"` / `mkdir "$dir/slot-1"` calls and enter wave 1 together (cutting total suite wall time from 10-11s to 9-10s while the last writer to `slot-<i>/pid` still cleans up the slot on exit, so all 11 other assertions pass).

Baseline checks on `origin/master` (`93198119`):

1. Order-dependence ruled out: `tests/test-host-slots.sh` uses a private `mktemp -d` directory, unsets `KIT_TEST_HOST_SLOT_HELD`, `KIT_TEST_HOST_SLOTS`, and `KIT_TEST_SLOT_DIR`, and skips the macOS `DARWIN_USER_TEMP_DIR` probe on Linux. Running the suite alone 20 times under GNU coreutils first on `PATH` passed `20/20`, and running it right after its shard-2 schedule neighbors (`test-wrap-land-gate`, `test-watchdog-token-capture`, `lib/stats/tests/test-mega-durations`, `test-test-affected`) passed `4/4` before the new regression case was added.
2. Reproducer on unfixed `tests/lib/host-slots.sh` with a `mkdir` wrapper on `PATH` matching `uutils/coreutils#16344` (`stat -> ENOENT`, `mkdir(2) -> EEXIST`, `[ -d ] -> exit 0`, while non-racing existing paths still fail with exit 1): reproduced the exact failure signature (`12/13 passed, 1 failed` on macOS, matching `11/12 passed, 1 failed` on Ubuntu where the macOS case skips).

```text
Command: PATH="/opt/homebrew/opt/coreutils/libexec/gnubin:/opt/homebrew/bin:$PATH" bash -c 'fails=0; for i in $(seq 1 20); do bash tests/test-host-slots.sh >/dev/null 2>&1 || fails=$((fails+1)); done; echo "ALONE_20: $fails/20 failed"'
Exit: 0
Output:
ALONE_20: 0/20 failed
Verdict: PASS (GNU mkdir is atomic; does not trigger uutils bug)
```

```text
Command: PATH="$UUTILS_MKDIR_STUB:$PATH" bash tests/test-host-slots.sh
Exit: 1
Output:
=== never more holders than slots ===
  PASS all 5 holders finished (enter 5, leave 5)
  FAIL max concurrency is exactly 2 (saw 5)
  PASS every slot released afterwards (left: 0)
...
=== 12/13 passed, 1 failed ===
Verdict: RED (reproduced on unfixed host-slots.sh)
```

```text
Command: bash tests/test-host-slots.sh  # with new Case 8 regression test, before fixing tests/lib/host-slots.sh
Exit: 1
Output:
=== a racing non-recursive mkdir EEXIST exit 0 (uutils 0.10.0) still caps concurrency ===
  PASS all 5 holders finished under racing mkdir (enter 5, leave 5)
  FAIL max concurrency stays exactly 2 under racing mkdir (saw 5)
  PASS every slot released after racing mkdir (left: 0)

=== 15/16 passed, 1 failed ===
Verdict: RED (regression test red before fix)
```

## Fix

1. `tests/lib/host-slots.sh`: add `_hs_claim_file`, which uses bash `set -C` (`noclobber`, issuing `open(O_WRONLY|O_CREAT|O_EXCL)` directly in the shell without relying on external `mkdir(1)`).
   - `host_slot_acquire` now requires `mkdir "$dir/slot-$i" 2>/dev/null && _hs_claim_file "$dir/slot-$i/pid" "$$"`, so even when uutils `mkdir` returns `0` to multiple racing contenders, at most one caller atomically creates `slot-$i/pid` and enters the slot.
   - `_hs_reclaim` now takes its per-slot reclaim lock with `_hs_claim_file "$lock" "$$"`, cleans stale file or legacy directory locks over 1 minute old, and releases `$lock` only when it still names `$$`.
2. `tests/test-host-slots.sh`: add Case 8 reproducing the uutils 0.10.0 non-recursive `mkdir` `EEXIST -> exit 0` race while keeping the strict `"exactly 2"` concurrency assertion unchanged.

## Green runs

### 1. Shellcheck, bash 5.3, and macOS bash 3.2

```text
Command: shellcheck -S warning tests/lib/host-slots.sh tests/test-host-slots.sh && bash tests/test-host-slots.sh && /bin/bash tests/test-host-slots.sh
Exit: 0
Output:
=== a racing non-recursive mkdir EEXIST exit 0 (uutils 0.10.0) still caps concurrency ===
  PASS all 5 holders finished under racing mkdir (enter 5, leave 5)
  PASS max concurrency stays exactly 2 under racing mkdir (saw 2)
  PASS every slot released after racing mkdir (left: 0)

=== 16/16 passed, 0 failed ===
Verdict: PASS
```

### 2. Repeated runs under GNU coreutils PATH (10/10, including Case 8)

```text
Command: PATH="/opt/homebrew/opt/coreutils/libexec/gnubin:/opt/homebrew/bin:$PATH" bash -c 'fails=0; for i in $(seq 1 10); do timeout -k 5 30 bash tests/test-host-slots.sh >/dev/null 2>&1 || fails=$((fails+1)); done; echo "GNU_PATH_10: $fails/10 failed"'
Exit: 0
Output:
GNU_PATH_10: 0/10 failed
Verdict: PASS
```

### 3. Diff-scoped suites, consumers, and repo lints

```text
Command: bash tests/run-all.sh --changed --time
Exit: 0
Output:
test-board-registry-env                        ok (1s)
test-board-states                              ok (4s)
test-boundary-lint                             ok (3s)
test-config-registry                           ok (16s)
test-host-slots                                ok (14s)
test-kit-contract                              ok (4s)
test-meta-hard-claims                          ok (3s)
test-no-personal-paths                         ok (1s)
test-no-scattered-ids                          ok (2s)
test-operator-pin                              ok (5s)

run-all: all 10 suites passed, 0 skipped for missing tooling
Verdict: PASS
```

```text
Command: bash tests/test-test-affected-parallel.sh && bash tests/test-test-affected.sh && bash tests/test-run-lock.sh && bash scripts/check-owners.sh && bash scripts/secret-scan.sh
Exit: 0
Output:
test-affected-parallel: 41 passed, 0 failed
test-test-affected: 74 passed, 0 failed
test-run-lock: all 29 passed
owners: 14 paths, all have a row
secret-scan: 2315 tracked files, no secret found
Verdict: PASS
```

## Negative control

### 1. Slot lock removed (`host_slot_acquire` returns 0 immediately)

```text
Command: bash scripts/negctl.sh "bash tests/test-host-slots.sh" "perl -i -pe 's/^host_slot_acquire\(\) \{$/host_slot_acquire() { return 0;/' tests/lib/host-slots.sh"
Exit: 1
Output:
=== a racing mkdir -p failure still returns an existing slot dir ===
  FAIL a racing mkdir -p does not skip the gate
=== a racing non-recursive mkdir EEXIST exit 0 (uutils 0.10.0) still caps concurrency ===
  PASS all 5 holders finished under racing mkdir (enter 5, leave 5)
  FAIL max concurrency stays exactly 2 under racing mkdir (saw 5)
  PASS every slot released after racing mkdir (left: 0)

=== 9/16 passed, 7 failed ===
Verdict: RED, as expected
```

Restored automatically by `scripts/negctl.sh` via `git checkout`; tree clean and post-restore check exited `0`.

### 2. Noclobber exclusive claim removed (`set -C` commented out in `_hs_claim_file`)

```text
Command: bash scripts/negctl.sh "bash tests/test-host-slots.sh" "perl -i -pe 's/set -C/# set -C removed/' tests/lib/host-slots.sh"
Exit: 1
Output:
=== a racing non-recursive mkdir EEXIST exit 0 (uutils 0.10.0) still caps concurrency ===
  PASS all 5 holders finished under racing mkdir (enter 5, leave 5)
  FAIL max concurrency stays exactly 2 under racing mkdir (saw 5)
  PASS every slot released after racing mkdir (left: 0)

=== 15/16 passed, 1 failed ===
Verdict: RED, as expected
```

Restored automatically by `scripts/negctl.sh` via `git checkout`; tree clean and post-restore check exited `0`.

## Not proven locally

- Native Ubuntu 26.04 (`uutils coreutils 0.10.0`) host: Docker/Colima has no running instance on this Mac Mini and `consolelabs/devkit` has no reachable self-hosted Linux runner pool (`actions/runners` returned `total_count: 0`). The exact uutils `mkdir` `EEXIST -> exit 0` race was reproduced locally via a `PATH` wrapper and verified red before and green after; final confirmation on Ubuntu 26.04 comes from the PR's GitHub Actions `ubuntu-latest` run.

## Rollback

Revert the branch or merge commit (restoring `tests/lib/host-slots.sh` and `tests/test-host-slots.sh` to `93198119`):

```bash
git revert <merge-sha>
```

Slot directories keep the same `<dir>/slot-<i>` + `<dir>/slot-<i>/pid` layout, and `_hs_reclaim` cleans both stale file locks and legacy directory locks, so reverting leaves no incompatible on-disk state.
