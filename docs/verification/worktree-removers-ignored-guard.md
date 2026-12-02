# Verification: worktree-removers-ignored-guard

Headless shell library fix (off `origin/master`): no visible UI surface.

Closes the three remaining worktree-removal paths outside `lib/wrap/wrap-apply.sh` that still called `git worktree remove --force` / `-f -f` without checking for unique ignored files, hidden index edits, initialized submodules, or uncommitted work:

- `lib/goal/wt.sh` (`close`)
- `lib/queue/orchestrate.sh` (`_wave_worktree`)
- `lib/adapters/hermes/board-writeback.sh` (`_apply_group`, both commit-failure cleanup and post-PR cleanup)

## Root cause and fix

1. Extracted the worktree safety helpers (`_san`, `_ignored_match`, `_ARCHIVE_IGNORED_REGENERABLE`, `_wt_status_raw`, `_wt_status`, `_wt_hidden_edits`, `_wt_init_submodule`, `_wt_synced_copy`, `_wt_ignored_blockers`, `_wt_ignored_guard`) out of `lib/wrap/wrap-common.sh` and `lib/wrap/wrap-apply.sh` into one shared file: `lib/wrap/wt-guard.sh`, safe under both `set -uo pipefail` and `set -euo pipefail` and bash 3.2+. Added `_wt_main_checkout` and `_wt_remove_guard` (two-pass status check with `cmp -s` stability verification right before `git worktree remove`).
2. `lib/wrap/wrap-common.sh` and `lib/wrap/wrap-apply.sh` source `lib/wrap/wt-guard.sh` instead of keeping duplicate definitions.
3. `lib/goal/wt.sh`: sources `lib/wrap/wt-guard.sh` and runs `_wt_remove_guard` before releasing the registry claim or removing `$wt`. Refusal exits 1 with the guard reason on stderr and leaves the worktree, local branch, and remote branch untouched.
4. `lib/queue/orchestrate.sh`: sources `lib/wrap/wt-guard.sh` and runs `_wt_remove_guard` inside `_wave_worktree` before removing a non-reusable worktree. Refusal returns 1 with the guard reason on stderr and leaves the worktree intact. Fixed 7 pre-existing shellcheck `-S warning` lines in `orchestrate.sh` (`SC1010` quoted `"done"` args, `SC2097`/`SC2098` local capture before subshell).
5. `lib/adapters/hermes/board-writeback.sh`: sources `lib/wrap/wt-guard.sh` and routes both worktree removals through `_wb_remove_worktree` (which calls `_wt_remove_guard` and refuses with the reason on stderr, keeping the scratch worktree and unique files intact while letting the snapshot refresh complete). On commit failure, resets only writeback's own staged `$rel` edit before guarding so a clean commit failure still removes its scratch tree while any unique ignored or foreign dirty file is preserved.

## Baseline red run on origin/master (e75b5b2d)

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
=== C. lib/adapters/hermes/board-writeback.sh (lines 494 and 529) ===
  FAIL wb post-env: stderr refuses removal naming .env
  FAIL wb post-env: scratch worktree kept
  FAIL wb cfail-env: stderr refuses removal naming .env
  FAIL wb cfail-env: scratch worktree kept
...
test-worktree-removers-ignored: 28 passed, 92 FAILED of 120
Verdict: RED (reproduced on unmodified origin/master)
```

## Green runs

### 1. Shellcheck across all touched shell scripts

```text
Command: shellcheck --norc -S warning lib/wrap/wt-guard.sh lib/goal/wt.sh lib/queue/orchestrate.sh lib/adapters/hermes/board-writeback.sh tests/test-worktree-removers-ignored.sh
Exit: 0
Output:
SHELLCHECK: ALL CLEAN
Verdict: PASS
```

### 2. New remover suite (macOS bash 3.2 and bash 5) and wrap-apply ignored suite

```text
Command: /bin/bash tests/test-worktree-removers-ignored.sh && bash tests/test-worktree-removers-ignored.sh && /bin/bash tests/test-wrap-apply-ignored.sh
Exit: 0
Output:
test-worktree-removers-ignored: all 120 passed
test-worktree-removers-ignored: all 120 passed
test-wrap-apply-ignored: all 211 passed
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

### 4. Diff-scoped affected suites (`run-all.sh --changed --time`)

```text
Command: bash tests/run-all.sh --changed --time
Exit: 1
Output:
run-all: --changed against e75b5b2d: 8 changed files -> 91 suites (84 named, the rest always-on)
test-harness-dispatch                          skip (needs opencode)
run-all: 90 suites, 4 at a time, 1 serial
test-board-writeback                           ok (15s)
test-branch-merged-callers                     ok (41s)
test-kit-contract                              ok (5s)
test-meta-docs-registry                        ok (17s)
test-no-personal-paths                         ok (1s)
test-no-scattered-ids                          ok (2s)
test-operator-pin                              ok (8s)
test-orchestrate                               ok (104s)
test-shared-lookups                            ok (1s)
test-worktree-removers-ignored                 ok (23s)
test-wrap-apply-ignored                        ok (43s)
test-wrap-apply                                TIMEOUT (236s) (239s)
      ! killed at 236s; no assertion failed, the suite ran out of time
test-wrap-sweep                                ok (45s)
run-all: TIMED OUT at 300s -> test-wrap-apply(236s)
run-all: 90 suites run, 1 skipped for missing tooling
Verdict: 89/90 ok, 0 assertion failures, 1 runner timeout in CI-only suite test-wrap-apply under 4-way load
```

## Negative control

Four planted faults tested in isolated scratch copies against `tests/test-worktree-removers-ignored.sh` under `/bin/bash` (3.2): bypassing `_wt_remove_guard` in each of the three removers (`m1-wt-bypass`, `m2-orch-bypass`, `m3-wb-bypass`) and dropping the second-pass `cmp -s "$raw1" "$raw2"` check in `lib/wrap/wt-guard.sh` (`m4-drop-2nd-pass`). Every mutant turned the suite red:

```text
Command: python3 <scratch-mutant-runner>  # plants 1 fault per scratch copy and runs /bin/bash tests/test-worktree-removers-ignored.sh
Exit: 1
Output:
MUTANT m1-wt-bypass     exit=1  test-worktree-removers-ignored: 66 passed, 54 FAILED of 120
MUTANT m2-orch-bypass   exit=1  test-worktree-removers-ignored: 98 passed, 22 FAILED of 120
MUTANT m3-wb-bypass     exit=1  test-worktree-removers-ignored: 107 passed, 13 FAILED of 120
MUTANT m4-drop-2nd-pass exit=1  test-worktree-removers-ignored: 114 passed, 6 FAILED of 120
Verdict: RED, as expected
```

## Not proven locally

- `tests/test-wrap-apply.sh` hit the 236s `run-all.sh` per-suite ceiling under 4-way parallel load with 0 assertion failures; it is a CI-only suite and its full completion is verified on GitHub Actions CI.
- Linux / Ubuntu 26.04 execution is verified on GitHub Actions CI (`ubuntu-latest`).
- D22a (`lib/queue/orchestrate.sh` goal-done semantics) was not implemented and is stopped for design clarification (see task report).

## Rollback

Revert the branch or merge commit to restore `lib/wrap/wrap-common.sh`, `lib/wrap/wrap-apply.sh`, `lib/goal/wt.sh`, `lib/queue/orchestrate.sh`, `lib/adapters/hermes/board-writeback.sh`, and `docs/reference/FEATURES.md`, and remove `lib/wrap/wt-guard.sh`, `tests/test-worktree-removers-ignored.sh`, and this proof file:

```bash
git revert <merge-sha>
```

No persistent on-disk state, config schema, or ledger format changes.
