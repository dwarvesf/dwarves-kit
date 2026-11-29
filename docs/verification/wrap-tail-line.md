# Verification: wrap-tail-line

Restores one sentence in commands/wrap.md: when wrapping another session, confirm the target with `bin/session recall --tail <id>` and check its hint against `git` or `gh`. The wrap rewrite dropped it, and `test-session-recall` (`test_readme_and_wrap_document_tail`) asserts `--tail` appears in that file.

## Green run
```
Command: bash tests/run-all.sh --only test-session-recall --time
Exit: 0
Output:
test-session-recall                            ok (5s)
run-all: all 1 suites passed, 0 skipped for missing tooling
Verdict: PASS with the line present
```

## Negative control
The line was committed first, then removed from the working tree, the suite run, and the file restored with `git checkout -- commands/wrap.md`.
```
Command: bash tests/run-all.sh --only test-session-recall --time   (sentence removed)
Exit: 1
Output:
test-session-recall                            FAIL (rc=1) (9s)
      ! FAIL: test_readme_and_wrap_document_tail (__main__.TestRecall.test_readme_and_wrap_document_tail)
      | AssertionError: '--tail' not found in '---\ndescription: "The session-scoped landing step after ship: ...
run-all: FAILED -> test-session-recall
Verdict: RED without the line

Command: bash tests/run-all.sh --only test-session-recall --time   (file restored, tree clean)
Exit: 0
Output: test-session-recall                            ok (4s)
Verdict: PASS again
```

## Rollback
Revert the commit; it is one sentence of documentation and writes no state.

## Not proven
- Only `test-session-recall` was run; the sentence is prose in a command file.
