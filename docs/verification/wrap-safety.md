# Verification: wrap-safety

Headless shell library fix (`l312-wrap`, off `origin/master` `e75b5b2d`): no visible surface.

Closes three wrap safety gaps:
1. Busy check without switch and leased post-merge branch delete (`lib/wrap/wrap-apply.sh`, `lib/wrap/wrap-common.sh`, `lib/wrap/wrap-land.sh`, `lib/wrap/wrap.sh`, `lib/config/module-registry.md`, `docs/reference/wrap.md`, `tests/test-wrap-apply.sh`, `tests/test-wrap-sweep.sh`, `tests/test-wrap-apply-ignored.sh`).
2. Sweep per-repo lock hardening against recycled PIDs and two-reclaimer live-holder eviction (`lib/wrap/wrap-sweep.sh`).
3. Sweep JSON `deleted_tip` SHA on removed rows (`lib/wrap/wrap-apply.sh`, `docs/reference/wrap.md`).

## Root cause and baseline reproduction

On `origin/master` (`e75b5b2d`):
1. `_wt_busy` and `_apply_archive_worktrees` honored an environment switch that disabled the live-process worktree check; `_apply_worktrees`, `_apply_branches`, and `wrap-land.sh` deleted merged branches with unleased `git branch -D`, losing commits added in the window between proof and delete.
2. `_sweep_one_repo` treated any live PID in `<lock>/pid` as the original holder even when the process started after lock creation (recycled PID), and two reclaimers hitting a stale lock both passed the staleness check and ran `mv` + `mkdir`, allowing the second reclaimer to evict the first live holder.
3. `_emit_sweep_row` omitted the deleted branch tip SHA from `wrap-sweep/1` rows.

Baseline red runs on unmodified `origin/master` (`e75b5b2d`):

```text
Command: bash tests/test-wrap-busy-no-switch.sh
Exit: 1
Output:
=== 1. D13 busy check works even when KIT_WRAP_SKIP_BUSY_CHECK=1 is set ===
  FAIL busy dry-run with switch=1 still reports busy SKIP
  FAIL busy dry-run with switch=1 does not emit WOULD remove
  FAIL busy apply --worktrees with switch=1 still skips
  FAIL busy apply --worktrees with switch=1 kept worktree
  FAIL busy apply --worktrees with switch=1 kept branch
  FAIL busy apply --own with switch=1 still skips
  FAIL busy apply --own with switch=1 kept worktree
  FAIL busy sweep with switch=1 keeps row with busy reason and holder pid
  FAIL busy sweep with switch=1 kept worktree
=== 2. D13 archive-worktrees ignores KIT_WRAP_SKIP_BUSY_CHECK=1 ===
  FAIL archive-worktrees does not treat switch=1 as busy check unavailable
  FAIL archive-worktrees still previews archiving stale idle worktree with switch=1
=== 3. D13 R1: leased branch delete in _apply_worktrees refuses moved branch ===
  FAIL leased worktree delete: exits 2 when branch moved in window
  FAIL leased worktree delete: branch still exists
  FAIL leased worktree delete: branch still points at new commit
=== 4. D13 R1: leased branch delete in _apply_branches refuses moved branch ===
  FAIL leased branch delete: sweep exits 2 when branch moved in window
  FAIL leased branch delete: branch still exists
  FAIL leased branch delete: branch still points at new commit
  FAIL leased branch delete: sweep JSON marks row error and deleted_tip null
test-wrap-busy-no-switch: 8 passed, 18 FAILED of 26
Verdict: RED (reproduced on origin/master before fix)
```

```text
Command: bash tests/test-wrap-sweep-lock.sh
Exit: 1
Output:
=== 1. S1: recycled PID (process started after lock creation) is reclaimed ===
  FAIL recycled pid (dir+pid backdated): sweep reclaims and exits 0
  FAIL recycled pid (dir+pid backdated): skipped is null
  FAIL recycled pid (dir+pid backdated): stderr notes reclaimed recycled pid
  FAIL recycled pid (dir-only backdated): sweep reclaims and exits 0
  FAIL recycled pid (dir-only backdated): skipped is null
  FAIL recycled pid (mismatched start stamp, fresh mtime): sweep reclaims and exits 0
  FAIL recycled pid (mismatched start stamp, fresh mtime): skipped is null
=== 3. S1: deterministic two-reclaimer race never evicts live holder ===
  FAIL two reclaimers: max concurrent holders is 1 (saw 2)
  FAIL two reclaimers: exactly 1 won and 1 got skipped=locked (won=2 locked=0)
  FAIL two reclaimers: one exited 0 and one exited 3 (rc1=0 rc2=0)
=== 5. S2: sweep JSON rows carry deleted_tip sha on removed rows and null otherwise ===
  FAIL S2 dry-run: all rows have deleted_tip == null
  FAIL S2 apply: removed worktree row carries exact WT_TIP
  FAIL S2 apply: removed branch row carries exact BR_TIP
  FAIL S2 apply: removed origin_branch row carries exact OR_TIP
  FAIL S2 apply: kept branch row carries deleted_tip == null
test-wrap-sweep-lock: 6 passed, 15 FAILED of 21
Verdict: RED (reproduced on origin/master before fix)
```

## Fix

1. Removed the busy-check disable branch from `_wt_busy` and `_apply_archive_worktrees`, removed its registry row from `lib/config/module-registry.md`, updated `lib/wrap/wrap.sh`, `docs/reference/wrap.md`, and the wrap test suites (`tests/test-wrap-apply.sh`, `tests/test-wrap-sweep.sh`, `tests/test-wrap-apply-ignored.sh`).
2. Added `_delete_branch_leased` in `lib/wrap/wrap-apply.sh` (checking symbolic-ref, HEAD, and worktree attachment, then running `git update-ref --no-deref -d refs/heads/<branch> <expected-tip>` and removing `branch.<branch>` config) and wired `_apply_worktrees`, `_apply_branches`, and `lib/wrap/wrap-land.sh` to it, with `_RUN_LAST_RC` in `lib/wrap/wrap-common.sh` so failed leased deletes mark sweep rows `error`.
3. Hardened `lib/wrap/wrap-sweep.sh` per-repo locking with a short-lived kernel `flock(2)` handshake gate (`.gate`, `flock(1)` or `perl` blocking `LOCK_EX` with `SIGALRM`) around acquire/reclaim/metadata write, recycled-PID detection comparing `ps -o lstart=` (against `<lock>/start`) and `ps -o etime=` against lock age, and token-verified lock release.
4. Added `deleted_tip` to `_emit_sweep_row` in `lib/wrap/wrap-apply.sh` (40-char SHA on removed `worktree`, `branch`, and `origin_branch` rows; `null` otherwise).

## Green runs

### 1. Shellcheck, bash 5.x, macOS bash 3.2, and `test-wrap-apply-ignored.sh`

```text
Command: shellcheck --norc -S warning lib/wrap/wrap.sh tests/test-wrap-busy-no-switch.sh tests/test-wrap-sweep-lock.sh tests/test-wrap-apply.sh tests/test-wrap-sweep.sh tests/test-wrap-apply-ignored.sh
Exit: 0
Output:
SHELLCHECK_CLEAN
Verdict: PASS
```

```text
Command: bash tests/test-wrap-busy-no-switch.sh && /bin/bash tests/test-wrap-busy-no-switch.sh && bash tests/test-wrap-sweep-lock.sh && /bin/bash tests/test-wrap-sweep-lock.sh && bash tests/test-wrap-apply-ignored.sh
Exit: 0
Output:
test-wrap-busy-no-switch: all 29 passed
test-wrap-busy-no-switch: all 29 passed
test-wrap-sweep-lock: all 21 passed
test-wrap-sweep-lock: all 21 passed
test-wrap-apply-ignored: all 211 passed
Verdict: PASS
```

### 2. Full diff-scoped suite run (`tests/run-all.sh --changed --time`)

```text
Command: bash tests/run-all.sh --changed --time
Exit: 0
Output:
run-all: --changed against e75b5b2d: 12 changed files -> 52 suites (44 named, the rest always-on)
test-config-registry                           ok (19s)
test-kit-contract                              ok (3s)
test-no-personal-paths                         ok (1s)
test-no-scattered-ids                          ok (2s)
test-wrap-apply-ignored                        ok (69s)
test-wrap-apply                                ok (219s)
test-wrap-busy-no-switch                       ok (15s)
test-wrap-land                                 ok (200s)
test-wrap-sweep-lock                           ok (22s)
test-wrap-sweep                                ok (53s)
run-all: all 52 suites passed, 0 skipped for missing tooling
Verdict: PASS
```

## Negative control

All five planted faults were run via `scripts/negctl.sh` (green -> mutate -> red -> git restore -> green):

### 1. Busy switch re-injected in `_wt_busy`

```text
Command: bash scripts/negctl.sh "bash tests/test-wrap-busy-no-switch.sh" 'perl -i -pe '\''s|^  BUSY_PID=""$|  BUSY_PID=""; [ "\${KIT_WRAP_SKIP_BUSY_CHECK:-0}" = 1 ] && return 1|'\'' lib/wrap/wrap-apply.sh'
Exit: 1
Output:
test-wrap-busy-no-switch: 17 passed, 9 FAILED of 26
Verdict: RED, as expected
```

### 2. Expected-tip lease dropped from `_delete_branch_leased`

```text
Command: bash scripts/negctl.sh "bash tests/test-wrap-busy-no-switch.sh" 'perl -i -pe '\''s|update-ref --no-deref -d "refs/heads/\$\{b\}" "\$expected"|update-ref --no-deref -d "refs/heads/\${b}"|'\'' lib/wrap/wrap-apply.sh'
Exit: 1
Output:
=== 3. D13 R1: leased branch delete in _apply_worktrees refuses moved branch ===
  FAIL leased worktree delete: exits 2 when branch moved in window
  FAIL leased worktree delete: branch still exists
  FAIL leased worktree delete: branch still points at new commit
=== 4. D13 R1: leased branch delete in _apply_branches refuses moved branch ===
  FAIL leased branch delete: sweep exits 2 when branch moved in window
  FAIL leased branch delete: branch still exists
  FAIL leased branch delete: branch still points at new commit
  FAIL leased branch delete: sweep JSON marks row error and deleted_tip null
test-wrap-busy-no-switch: 22 passed, 7 FAILED of 29
Verdict: RED, as expected
```

### 3. Recycled-PID check disabled in `_sweep_lock_pid_recycled`

```text
Command: bash scripts/negctl.sh "bash tests/test-wrap-sweep-lock.sh" 'perl -i -pe '\''s|^_sweep_lock_pid_recycled\(\) \{$|_sweep_lock_pid_recycled() { return 1;|'\'' lib/wrap/wrap-sweep.sh'
Exit: 1
Output:
test-wrap-sweep-lock: 14 passed, 7 FAILED of 21
Verdict: RED, as expected
```

### 4. Reclaim gate `flock(2)` bypassed in `_sweep_lock_gate_enter`

```text
Command: bash scripts/negctl.sh "bash tests/test-wrap-sweep-lock.sh" 'perl -i -pe '\''s|^_sweep_lock_gate_enter\(\) \{$|_sweep_lock_gate_enter() { _SWEEP_IN_GATE=0; return 0;|'\'' lib/wrap/wrap-sweep.sh'
Exit: 1
Output:
  FAIL two reclaimers: exactly 1 won and 1 got skipped=locked (won=2 locked=0)
  FAIL two reclaimers: one exited 0 and one exited 3 (rc1=0 rc2=0)
=== 4. S1: real concurrent burst of 4 reclaimers over 3 rounds ===
  FAIL burst 4 reclaimers x 3 rounds: max_conc=1, 1 winner, 3 locked, clean lock
test-wrap-sweep-lock: 17 passed, 4 FAILED of 21
Verdict: RED, as expected
```

### 5. `deleted_tip` forced `null` in `_emit_sweep_row`

```text
Command: bash scripts/negctl.sh "bash tests/test-wrap-sweep-lock.sh" 'perl -i -pe '\''s|deleted_tip: \(if.*end\)|deleted_tip: null|'\'' lib/wrap/wrap-apply.sh'
Exit: 1
Output:
  FAIL S2 apply: removed worktree row carries exact WT_TIP
  FAIL S2 apply: removed branch row carries exact BR_TIP
  FAIL S2 apply: removed origin_branch row carries exact OR_TIP
test-wrap-sweep-lock: 18 passed, 3 FAILED of 21
Verdict: RED, as expected
```

## Not proven locally

- Native Ubuntu 26.04 run (`flock(1)` branch of `_sweep_lock_gate_enter` and procps `ps -o etime=,lstart=`): verified locally on macOS (`perl` `flock(2)` branch and BSD `ps`); Ubuntu verification runs on CI.

## Rollback

Revert the branch or merge commit cleanly:

```bash
git revert <merge-sha>
```

The sweep lock keeps the existing `<state>/wrap/locks/<sha1>` directory layout (with additive `start`, `token`, and `.gate` files ignored by older code), and `deleted_tip` is an additive field on `wrap-sweep/1` rows, so reverting leaves no incompatible on-disk state.
