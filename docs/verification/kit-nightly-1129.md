# Verification: kit-nightly-1129

Six suites failed the 2026-11-29 nightly (three assertions, three timeouts). This change fixes two of the three offending sources, puts the board vocabulary scan on every diff, and makes `bin/test-affected` pick `test-session-recall` for `commands/wrap.md`. The third fix, the `commands/wrap.md` doc line behind `test-session-recall`, ships in its own PR (see the section below). The three timeouts were measured, and no limit was changed.

## Cause and fix

| Suite | Broken by | Offending file | Fix |
|---|---|---|---|
| test-board-states | #1219 (introduced), #1220 | `lib/wrap/wrap-session.sh` hardcoded the open states in an awk regex | derive the non-terminal states from `lib/board/states.tsv`, compare them by equality, and make `wrap session --json` exit 1 naming the file when the table is missing or declares no states |
| test-mktemp-template-guard | #1220 | `tests/test-wrap-session.sh` line with an unguarded `mktemp` | add `|| exit 1` |
| test-session-recall | #1219 (wrap rewrite) | `commands/wrap.md` lost the `session recall --tail` confirm step | not in this PR: the sentence is restored in the separate wrap-tail-line PR |

## Green run
```
Command: bash tests/run-all.sh --only <suite> --time   (one suite each)
Exit: 0 for each
Output:
test-board-states                              ok (3s)
test-mktemp-template-guard                     ok (13s)
test-session-recall                            ok (4s)   (measured with the doc line present, before it moved out of this branch)
test-wrap-session                              ok (25s)
run-all: all 1 suites passed, 0 skipped for missing tooling   (each run)

Command: bash tests/run-all.sh --changed --time   (30 suites; run before the FEATURES.md regeneration)
Exit: 1, one suite red: test-meta-docs-registry, "docs/reference/FEATURES.md is fresh"
Output (slowest): 213s test-wrap-apply, 172s test-wrap-land, 56s test-gate-validate-round, 37s test-wrap-session
run-all: FAILED -> test-meta-docs-registry

Command: bash tests/run-all.sh --only test-meta-docs-registry --time   (after bash lib/registry/feature-registry.sh generate, committed)
Exit: 0
Output: test-meta-docs-registry                        ok (10s)
Verdict: the 29 other suites of the --changed run passed; the one red was the registry pin, regenerated and green.
```

## Negative control
Each break was made on the committed tree, the suite run, then restored with `git checkout -- <file>` (tree clean after).
```
Command: re-add the awk regex /^(queued|claimed|speccing|validated|executing|parked)$/ in lib/wrap/wrap-session.sh; run test-board-states
Exit: 1
Output: test-board-states                              FAIL (rc=1) (2s)
        ! FAIL hardcoded vocabulary, derive it from states.tsv instead:

Command: delete the --tail sentence from commands/wrap.md; run test-session-recall
Exit: 1
Output: test-session-recall                            FAIL (rc=1) (9s)
        ! FAIL: test_readme_and_wrap_document_tail
        | AssertionError: '--tail' not found in '---\ndescription: "The session-scoped landing step ...

Command: drop the || exit 1 from the mktemp line in tests/test-wrap-session.sh; run test-mktemp-template-guard
Exit: 1
Output: test-mktemp-template-guard                     FAIL (rc=1) (14s)
        !   FAIL violations:

Command: bash bin/test-affected --list with only commands/wrap.md changed, before the guard line existed (master tree)
Output: 22 suites listed (test-wrap-land, test-wrap-apply, ...); test-session-recall absent
Command: same, after the guard line
Output: tests/test-session-recall.sh  (references commands/wrap.md)

Command: grep -l '^# always:' tests/test-*.sh | grep board-states   (header removed, then restored)
Output: no match without the header; tests/test-board-states.sh with it
Verdict: each fix is what turns its suite green; each re-break turns it red.
```

## Timeouts (measured, nothing loosened)

Per-suite ceilings are `max(60, 2 x p95)` from `bin/test-affected.timeouts`: test-proof-negctl 60, test-wrap-ci 186, test-wrap-merge 250. Seconds alone with `run-all --only`, one suite at a time; load average in brackets.

| Suite | Nightly 11-28 (1911dd2) | Nightly 11-29 (4421422) | Alone at 1911dd2 | Alone at 4421422 or later |
|---|---|---|---|---|
| test-proof-negctl | 48 | 60 (killed) | 28 [19] | 30 [100] |
| test-wrap-ci | 83 | 187 (killed) | 62 [20] | 100, 110, 99 [18 to 84] |
| test-wrap-merge | 111 | 254 (killed) | 79 [20] | 82 [30] |

- test-wrap-ci: a real slowdown. Alone it is 57 s at 4aef0abf (#1219) and 105 s at 19cfc11f (#1220); with `_post_merge_sweep` returning at once it is 55 s. Cause: #1220 runs `wrap sweep --apply --worktrees` (a fetch plus a worktree and branch walk) after every merge and land, and this suite merges and lands many times. It is intended behaviour, so it is not changed here.
- test-wrap-merge and test-proof-negctl: no code slowdown; their alone times match the baseline.
- Host load: the summed suite time was 14634 s against 8403 s the night before (1.7x), and the suites that took 3 s or less took 1.7x longer too (180 s to 311 s over 154 suites), so most of the slowdown was the host. A Virtualization VM held about 290 percent CPU from 03:21 ICT through the whole window, and the load average now reads 11 to 100.

## Review fix: a missing state table fails loudly, states match by equality

A review found that a missing or comment-only `lib/board/states.tsv` made the board read return 1 while the caller ignored it, so `wrap session --json` dropped the repo and exited 0. It also found the open states were joined into a dynamic regex, so a state such as `a.b` matched `aXb`. `lib/wrap/wrap-session.sh` now checks the table once before gathering, exits 1 naming the file, and compares each row state to the declared list by equality. `tests/test-wrap-session.sh` gains seven checks: the missing and comment-only cases (exit non-zero, file named on stderr, no JSON on stdout) and a planted `a.b` state.

```
Command: bash tests/run-all.sh --only test-wrap-session --time   (fix committed first)
Exit: 0
Output: test-wrap-session                              ok (25s)

Command: same, with the empty-table check in _session_open_states neutralised
Exit: 1
Output: test-wrap-session                              FAIL (rc=1) (31s)
        !   FAIL a missing states.tsv makes session exit non-zero
        !   FAIL a comment-only states.tsv makes session exit non-zero
        | test-wrap-session: 61 passed, 6 FAILED of 67

Command: same, with the equality test replaced by a regex match per state
Exit: 1
Output: test-wrap-session                              FAIL (rc=1) (24s)
        !   FAIL a state is matched by equality: a.b is open, aXb is not
        | test-wrap-session: 66 passed, 1 FAILED of 67
Verdict: both mutations restored with git checkout; the suite is green again on the committed fix.
```

## The session-recall doc line moved to a second PR

`commands/wrap.md` is the rule file the unattended wrap sweep runs under, so its restore ships as its own change (branch docs/wrap-tail-line, proof docs/verification/wrap-tail-line.md). This PR no longer touches that file, and the commit that restored it here was reverted. Until that PR merges, `test-session-recall` is RED on this branch (`'--tail' not found` in `commands/wrap.md`). This PR does not fix that suite. The negative control above for `test-session-recall` is kept as the record of that line's effect; the live guard line in `tests/test-session-recall.sh` stays in this PR.

## Rollback
Revert the merge commit. The change writes no state outside the repo: a shell read of `states.tsv`, test headers and guard lines, a new test block and a regenerated registry. The doc sentence is not part of this PR.

## Not proven
- The nightly itself was not re-run; the full run-all was not run.
- test-wrap-ci stays near its 186 s ceiling under a four-wide run on a loaded host. Raising it, or cutting the post-merge sweep cost in the suite, is a separate decision.
