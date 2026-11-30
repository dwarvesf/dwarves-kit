# Verification -- wrap apply keeps ignored files

`wrap apply --worktrees`, `wrap apply --own`, and `wrap sweep --worktrees` check merged worktrees with `_wt_status` and `_wt_ignored_blockers` both before the verdict and again right before removal after the live busy check, keeping the worktree and its branch when removal would lose a non-regenerable ignored path, when a path carries a newline or tab, or when status fails.

| Claim | Evidence |
|---|---|
| Dry run, apply, and sweep keep worktrees with non-regenerable ignored files, ignored directories, ignored embedded repositories, differing `.claude/` copies, odd paths, failed status reads, and dead-pid locks | Green runs below (91/91 assertions) |
| Late ignored files created between the first check and the live busy check are caught before removal | Case 9 in green runs below |
| Worktrees with only regenerable ignored paths (`node_modules/`), identical `.claude/` copies, or no ignored files are still removed | Cases 5, 6, and 7 in green runs below |
| The change works under both `/bin/bash` 3.2 and bash 5 | Both green runs below |
| The new suite fails without the fix | Negative control below |

## Green run (/bin/bash 3.2)

```text
Command: PATH="/bin:/usr/bin:/usr/sbin:/sbin:/opt/homebrew/bin" /bin/bash tests/test-wrap-apply-ignored.sh
Exit: 0
Output:
  PASS race sweep: exits 0
  PASS race sweep: second check emitted keep row
  PASS race sweep: kept file exists
  PASS race sweep: worktree exists
  PASS race sweep: branch exists
=== 10. failed _wt_status read keeps the worktree ===
  PASS status-fail dry-run: exits 0
  PASS status-fail dry-run: SKIP reports git status failed
  PASS status-fail dry-run: no WOULD remove
  PASS status-fail apply: exits 0
  PASS status-fail apply: SKIP reports git status failed
  PASS status-fail apply: kept file exists
  PASS status-fail apply: worktree exists
  PASS status-fail apply: branch exists

test-wrap-apply-ignored: all 91 passed
Verdict: PASS
```

## Green run (bash 5.3)

```text
Command: /opt/homebrew/bin/bash tests/test-wrap-apply-ignored.sh
Exit: 0
Output:
=== 10. failed _wt_status read keeps the worktree ===
  PASS status-fail dry-run: exits 0
  PASS status-fail dry-run: SKIP reports git status failed
  PASS status-fail dry-run: no WOULD remove
  PASS status-fail apply: exits 0
  PASS status-fail apply: SKIP reports git status failed
  PASS status-fail apply: kept file exists
  PASS status-fail apply: worktree exists
  PASS status-fail apply: branch exists

test-wrap-apply-ignored: all 91 passed
Verdict: PASS
```

## Negative control

```text
Command: scratch copy with lib/wrap/wrap-apply.sh restored to 4f2c9a27, running /bin/bash "$nc/tests/test-wrap-apply-ignored.sh"
Exit: 1
Output:
  FAIL env dry-run: SKIP names count and .env
  FAIL env apply: kept file exists
  FAIL dir apply: kept file exists
  FAIL subrepo apply: kept file exists
  FAIL newline apply: kept file exists
  FAIL claude apply differing: kept file exists
  FAIL dead-lock apply: kept file exists
  FAIL race apply: kept file exists
  FAIL race sweep: kept file exists
  FAIL status-fail apply: kept file exists

test-wrap-apply-ignored: 35 passed, 56 FAILED of 91
Verdict: PASS
```

Restoring only `lib/wrap/wrap-apply.sh` to the base commit `4f2c9a27` in an isolated scratch directory caused 56 of 91 assertions to fail; the working tree was untouched and passes all 91 assertions on both bash versions.

## Not proven

- `tests/test-wrap-apply.sh` and `tests/test-wrap-sweep.sh` were not run locally (CI runs them); static inspection of both suites showed no `--worktrees` or `--own` fixture places ignored files inside a candidate worktree.
- Linux / Ubuntu runtime behavior was not exercised locally (macOS only; CI covers Ubuntu).
