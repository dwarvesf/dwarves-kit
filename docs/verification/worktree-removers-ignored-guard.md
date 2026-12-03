# Verification: worktree-removers-ignored-guard

Headless shell library fix (off `origin/master`): no visible UI surface.

Closes the remaining user-worktree removal paths outside `lib/wrap/wrap-apply.sh` that still called `git worktree remove --force` / `-f -f` without checking for unique ignored files, hidden index edits, initialized submodules, or uncommitted work:

- `lib/goal/wt.sh` (`close`)
- `lib/queue/orchestrate.sh` (`_wave_worktree`)

`lib/adapters/hermes/board-writeback.sh` stays identical to `origin/master` by design: writeback creates and owns its throwaway scratch worktree on the fixed `chore/board-sync` branch for only its own staged edit, and refusing removal there wedges later writeback runs on `chore/board-sync`.

## Root cause and fix

1. Extracted the worktree safety helpers (`_san`, `_ignored_match`, `_ARCHIVE_IGNORED_REGENERABLE`, `_wt_status_raw`, `_wt_status`, `_wt_hidden_edits`, `_wt_init_submodule`, `_wt_synced_copy`, `_wt_ignored_blockers`, `_wt_ignored_guard`) out of `lib/wrap/wrap-common.sh` and `lib/wrap/wrap-apply.sh` into one shared file: `lib/wrap/wt-guard.sh`, safe under both `set -uo pipefail` and `set -euo pipefail` and bash 3.2+. Added `_wt_main_checkout` and `_wt_remove_guard` (two-pass status check with `cmp -s` stability verification right before `git worktree remove`).
2. `lib/wrap/wrap-common.sh` and `lib/wrap/wrap-apply.sh` source `lib/wrap/wt-guard.sh` instead of keeping duplicate definitions.
3. `lib/goal/wt.sh`: sources `lib/wrap/wt-guard.sh`, runs `_wt_remove_guard` before removing `$wt`, checks `git worktree remove -f -f "$wt"` exit status, and releases the registry claim (`goal-registry.sh release`) only after the worktree removal succeeds. Any guard or remove failure exits 1 with the reason on stderr and leaves the registry claim, worktree, local branch, and remote branch untouched.
4. `lib/queue/orchestrate.sh`: sources `lib/wrap/wt-guard.sh` and runs `_wt_remove_guard` inside `_wave_worktree` before removing any non-reusable worktree. Refusal returns 1 with the guard reason on stderr and leaves the worktree intact. Fixed 7 pre-existing shellcheck `-S warning` lines in `orchestrate.sh` (`SC1010` quoted `"done"` args, `SC2097`/`SC2098` local capture before subshell).

## Baseline red runs

### 1. Missing worktree guard on unmodified origin/master (e75b5b2d)

```text
Command: bash tests/test-worktree-removers-ignored.sh
Exit: 1
Output:
=== A. lib/goal/wt.sh close ===
  FAIL wt env: refuses (nonzero)
  FAIL wt env: says why (.env)
  FAIL wt env: kept file exists
...
=== B. lib/queue/orchestrate.sh (_wave_worktree) ===
  FAIL wave env: refuses (nonzero)
  FAIL wave env: says why (.env)
  FAIL wave env: .env kept
...
test-worktree-removers-ignored: 28 passed, 92 FAILED of 120
Verdict: RED (reproduced on unmodified origin/master)
```

### 2. Early registry-claim release before failed worktree remove (review B2, red before fix)

```text
Command: /bin/bash tests/test-worktree-removers-ignored.sh
Exit: 1
Output:
  PASS wt rmfail: setup claim exists
  PASS wt rmfail: refuses (nonzero)
  PASS wt rmfail: says worktree remove failed
  FAIL wt rmfail: registry claim survives
  PASS wt rmfail: kept file exists
  PASS wt rmfail: worktree exists
  PASS wt rmfail: local branch exists
  PASS wt rmfail: origin branch exists
...
test-worktree-removers-ignored: 106 passed, 1 FAILED of 107
Verdict: RED (claim was released before git worktree remove failed)
```

## Green runs

### 1. Shellcheck across all touched shell scripts

```text
Command: shellcheck --norc -S warning lib/wrap/wt-guard.sh lib/goal/wt.sh lib/queue/orchestrate.sh tests/test-worktree-removers-ignored.sh
Exit: 0
Output:
(no warnings or errors)
Verdict: PASS
```

### 2. New remover suite, wrap-apply-ignored, orchestrate, and adapter suites on macOS bash 3.2 and bash 5

```text
Command: /bin/bash tests/test-worktree-removers-ignored.sh && bash tests/test-worktree-removers-ignored.sh && /bin/bash tests/test-wrap-apply-ignored.sh && bash tests/test-wrap-apply-ignored.sh && /bin/bash lib/adapters/tests/test-adapters.sh && bash lib/adapters/tests/test-adapters.sh && /bin/bash tests/test-orchestrate-hardening.sh && /bin/bash tests/test-wave-converge.sh
Exit: 0
Output:
test-worktree-removers-ignored: all 107 passed
test-worktree-removers-ignored: all 107 passed
test-wrap-apply-ignored: all 211 passed
test-wrap-apply-ignored: all 211 passed
=== 218 passed, 0 failed ===
=== 218 passed, 0 failed ===
=== 13/13 passed, 0 failed ===
All wave-converge tests passed.
Verdict: PASS
```

### 3. Feature registry freshness

```text
Command: bash lib/registry/feature-registry.sh check
Exit: 0
Output:
feature-registry: docs/reference/FEATURES.md is fresh
Verdict: PASS
```

### 4. Diff-scoped affected suites (`run-all.sh --changed --time`, all 90/90 green)

```text
Command: RUN_ALL_TIMEOUT_SECS=450 bash tests/run-all.sh --changed --time
Exit: 0
Output:
run-all: --changed against e75b5b2d: 9 changed files -> 91 suites (84 named, the rest always-on)
test-harness-dispatch                          skip (needs opencode)
run-all: 90 suites, 4 at a time, 1 serial
test-board-writeback                           ok (13s)
test-branch-merged-callers                     ok (37s)
test-kit-contract                              ok (5s)
test-meta-docs-registry                        ok (15s)
test-no-personal-paths                         ok (1s)
test-no-scattered-ids                          ok (2s)
test-operator-pin                              ok (6s)
test-orchestrate                               ok (109s)
test-shared-lookups                            ok (1s)
test-worktree-removers-ignored                 ok (16s)
test-wrap-apply-ignored                        ok (47s)
test-wrap-apply                                ok (226s)
test-wrap-sweep                                ok (48s)
lib-adapters-test-adapters                     ok (33s)
run-all: all 90 suites passed, 1 skipped for missing tooling
Verdict: PASS
```

## Negative control

Four planted faults tested in isolated scratch copies against `tests/test-worktree-removers-ignored.sh` under `/bin/bash` (3.2): bypassing `_wt_remove_guard` in `wt.sh` (`m1-wt-bypass`) and `orchestrate.sh` (`m2-orch-bypass`), moving `goal-registry.sh release` back before `git worktree remove` in `wt.sh` (`m3-wt-early-release`), and dropping the second-pass `cmp -s "$raw1" "$raw2"` check in `lib/wrap/wt-guard.sh` (`m4-drop-2nd-pass`). Every mutant turned the suite red:

```text
Command: python3 <scratch-mutant-runner>  # plants 1 fault per scratch copy and runs /bin/bash tests/test-worktree-removers-ignored.sh
Exit: 1
Output:
MUTANT m1-wt-bypass         exit=1  test-worktree-removers-ignored: 53 passed, 54 FAILED of 107
MUTANT m2-orch-bypass       exit=1  test-worktree-removers-ignored: 85 passed, 22 FAILED of 107
MUTANT m3-wt-early-release  exit=1  test-worktree-removers-ignored: 106 passed, 1 FAILED of 107
MUTANT m4-drop-2nd-pass     exit=1  test-worktree-removers-ignored: 101 passed, 6 FAILED of 107
Verdict: RED, as expected
```

## Not proven locally

- Linux / Ubuntu 26.04 execution is verified on GitHub Actions CI (`ubuntu-latest`).
- D22a (`lib/queue/orchestrate.sh` goal-done semantics) was not implemented and was stopped for design clarification in the round-1 report.

## Rollback

Revert the branch or merge commit to restore `lib/wrap/wrap-common.sh`, `lib/wrap/wrap-apply.sh`, `lib/goal/wt.sh`, `lib/queue/orchestrate.sh`, and `docs/reference/FEATURES.md`, and remove `lib/wrap/wt-guard.sh`, `tests/test-worktree-removers-ignored.sh`, and this proof file:

```bash
git revert <merge-sha>
```

No persistent on-disk state, config schema, or ledger format changes.
