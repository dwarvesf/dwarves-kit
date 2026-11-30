# Verification -- wrap apply keeps ignored files

`wrap apply --worktrees`, `wrap apply --own`, and `wrap sweep --worktrees` guard merged worktrees with `_wt_ignored_guard` both before the verdict and again right before removal after the live busy check, followed by `_write_guard` and a final raw `git status -z` byte comparison immediately before `git worktree remove`. A worktree and its branch are kept when removal would lose uncommitted work (including untracked files when `status.showUntrackedFiles=no`), skip-worktree or assume-unchanged entries (including sparse checkouts, which mark skip-worktree on paths outside the cone), an initialized submodule or bare gitlink or non-empty git-dir `modules/` directory, a non-regenerable ignored path (including `.claude/` paths whose main-checkout twin passes through a symlinked directory below the checkout root), a path holding a newline or tab, a status that changes before removal, or any failed check.

| Claim | Evidence |
|---|---|
| Dry run, apply, and sweep keep worktrees with non-regenerable ignored files, ignored directories, ignored embedded repositories, differing `.claude/` copies, odd paths, failed status reads, and dead-pid locks | Green runs below (211/211 assertions, cases 1 to 4, 7 to 10) |
| Worktrees with uncommitted changes (late untracked file or tracked edit between checks, or untracked files under `status.showUntrackedFiles=no`) are kept | Case 11 in green runs below |
| Worktrees with initialized submodules, bare gitlinks with `.git` on disk, or a non-empty git-dir `modules/` directory are kept; an uninitialized submodule is still removed | Case 12 in green runs below |
| Worktrees with skip-worktree or assume-unchanged entries (and therefore sparse checkouts) are kept; shared helpers preserve archive-path output | Case 13 and `test-wrap-apply.sh` (470/470) below |
| `_wt_status` and `_wt_ignored_blockers` run linearly (5,000 flat ignored files dry run measured at 3s on bash 3.2 and 1s on bash 5.3), and writes or status failures after the second full check keep the worktree | Cases 14 and 15 in green runs below |
| `_wt_synced_copy` refuses a `.claude/` twin when any directory component below the main checkout root is a symlink (also applies to the archive path, strictly safer); passing a linked worktree as `<repo>` still resolves twins against the main checkout at both checks | Cases 16 and 17 in green runs below |
| Worktrees with only regenerable ignored paths (`node_modules/`), identical `.claude/` copies under non-symlinked directories, uninitialized submodules, or no ignored files are still removed | Cases 5, 6, 7, and 12d in green runs below |
| The change works under both `/bin/bash` 3.2 and bash 5.3, and fails without the fix or under targeted mutations | Green runs and negative controls below |

## Green run (/bin/bash 3.2)

```text
Command: PATH="/bin:/usr/bin:/usr/sbin:/sbin:/opt/homebrew/bin" /bin/bash tests/test-wrap-apply-ignored.sh
Exit: 0
Output:
=== 14. 5000 flat ignored files: linear runtime within 20s ===
  (scale5k dry-run elapsed: 3s)
...
=== 17. linked worktree as repo arg holds twin while main checkout does not ===
  PASS linkarg1 setup: main checkout lacks .claude
  PASS linkarg1 dry-run: exits 0
  PASS linkarg1 dry-run: SKIP names .claude/rules
  PASS linkarg1 dry-run: no WOULD remove
  PASS linkarg1 apply: exits 0
  PASS linkarg1 apply: SKIP names .claude/rules
  PASS linkarg1 apply: kept file exists
  PASS linkarg1 apply: worktree exists
  PASS linkarg1 apply: branch exists
  PASS linkarg2 setup: main checkout lacks .claude
  PASS linkarg2 apply: exits 0
  PASS linkarg2 apply: lsof probe ran twice
  PASS linkarg2 apply: SKIP names .claude/rules
  PASS linkarg2 apply: kept file exists
  PASS linkarg2 apply: worktree exists
  PASS linkarg2 apply: branch exists

test-wrap-apply-ignored: all 211 passed
Verdict: PASS
```

## Green run (bash 5.3)

```text
Command: PATH="/opt/homebrew/bin:/bin:/usr/bin:/usr/sbin:/sbin" /opt/homebrew/bin/bash tests/test-wrap-apply-ignored.sh
Exit: 0
Output:
=== 14. 5000 flat ignored files: linear runtime within 20s ===
  (scale5k dry-run elapsed: 1s)
...
=== 17. linked worktree as repo arg holds twin while main checkout does not ===
  PASS linkarg1 setup: main checkout lacks .claude
  PASS linkarg1 dry-run: exits 0
  PASS linkarg1 dry-run: SKIP names .claude/rules
  PASS linkarg1 dry-run: no WOULD remove
  PASS linkarg1 apply: exits 0
  PASS linkarg1 apply: SKIP names .claude/rules
  PASS linkarg1 apply: kept file exists
  PASS linkarg1 apply: worktree exists
  PASS linkarg1 apply: branch exists
  PASS linkarg2 setup: main checkout lacks .claude
  PASS linkarg2 apply: exits 0
  PASS linkarg2 apply: lsof probe ran twice
  PASS linkarg2 apply: SKIP names .claude/rules
  PASS linkarg2 apply: kept file exists
  PASS linkarg2 apply: worktree exists
  PASS linkarg2 apply: branch exists

test-wrap-apply-ignored: all 211 passed
Verdict: PASS
```

## Archive and apply regression run (/bin/bash 3.2)

```text
Command: PATH="/bin:/usr/bin:/usr/sbin:/sbin:/opt/homebrew/bin" /bin/bash tests/test-wrap-apply.sh
Exit: 0
Output:
--- AC-41 a skip-worktree entry hides an edit, so the worktree is kept
  PASS AC-41 skip-worktree skips
  PASS AC-41 the hidden edit stays
  PASS AC-41 nothing pushed
...
test-wrap-apply: all 470 passed
Verdict: PASS
```

## Negative controls and per-point mutations

```text
Command: scratch copy mutations against /bin/bash "$sc/tests/test-wrap-apply-ignored.sh"
Exit: 1 (every mutation)
Output:
  base 9b988b92 unchanged:                 138 passed, 73 FAILED of 211 (scale5k timed out at 25s)
  full restore to 4f2c9a27:                 73 passed, 138 FAILED of 211
  1-undo-dirty-guard:                      196 passed, 15 FAILED of 211
  2a-undo-init-submodule:                  203 passed, 8 FAILED of 211
  2b-undo-modules-dir:                     205 passed, 6 FAILED of 211
  3-undo-hidden-edits:                     197 passed, 14 FAILED of 211
  4a-undo-linear-loops:                    208 passed, 3 FAILED of 211 (scale5k timed out at 25s)
  4b-undo-raw-recheck:                     201 passed, 10 FAILED of 211
  5-undo-synced-copy-symlink:              198 passed, 13 FAILED of 211
  6a-repo-in-place-of-main_wt-call1:       209 passed, 2 FAILED of 211
  6b-repo-in-place-of-main_wt-call2:       207 passed, 4 FAILED of 211
Verdict: PASS
```

## Not proven

- `tests/test-wrap-sweep.sh` was not run locally (CI runs it); sweep JSON output for ignored/dirty worktrees is exercised in `tests/test-wrap-apply-ignored.sh`.
- Linux / Ubuntu runtime behavior was not exercised locally (macOS only; CI covers Ubuntu).
- Sparse checkout behavior relies on git marking paths outside the cone with skip-worktree (`S` in `git ls-files -v`); an explicit `git sparse-checkout` fixture was not separately added beyond the `update-index --skip-worktree` case.
