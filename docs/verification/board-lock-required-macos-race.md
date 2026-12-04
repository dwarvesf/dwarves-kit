# Verification: board-lock-required-macos-race

Test-only fix to `tests/test-board-lock-required.sh` (section 10 cleanup blocks). No product code in `lib/board/backlog.sh` or `lib/sync/sync_core.py` changed. Headless test suite, no visible surface.

## Cause

In GitHub Actions run `47345334540` on `macos-latest` (shard 5/5), `test-board-lock-required` failed 1 of 117 assertions (`FAIL verb exits non-zero on SIGTERM (rc=1)`) while both companion checks (`board unchanged after SIGTERM` and `temp file beside board removed on SIGTERM`) passed.

Section 10 runs four inline Python signal harnesses with `start_new_session=True` and cleans up in `finally:` via `os.killpg(p.pid, signal.SIGKILL)` catching only `ProcessLookupError`. On macOS (XNU kernel), calling `killpg(pgid, SIGKILL)` while any remaining member of that process group (such as an orphaned child process after `SIGTERM`) is still in kernel exit teardown returns `EPERM` (`PermissionError: [Errno 1] Operation not permitted`) instead of `ESRCH`. Because `finally:` did not catch `PermissionError`, Python exited with code 1 after all test assertions had already succeeded.

Direct macOS kernel reproduction (`400` trials of `start_new_session=True`, `os.killpg(p.pid, SIGTERM)`, `p.wait()`, then `os.killpg(p.pid, SIGKILL)` with `DEVNULL` stdio) reproduced `EPERM` on 22/400 runs (`{'ESRCH': 378, 'EPERM': 22}`).

Fix: catch `(ProcessLookupError, PermissionError)` in all four `finally:` `os.killpg(p.pid, signal.SIGKILL)` cleanup blocks in `tests/test-board-lock-required.sh`, and capture Python stderr on failure so `run-all.sh` surfaces the reason on the `FAIL` line instead of bare `rc=1`. Also add `# shellcheck disable=SC2319` at the top of the test file for the existing `chk ... "$([ ... ]; echo $?)"` pattern so `shellcheck -S warning` is clean.

## Negative control

Before the fix (`origin/master`, commit `f54c47ad3297df6ff1b21dc897e4d6e128a54e8f`), injecting the macOS XNU `EPERM` outcome on `os.killpg(..., signal.SIGKILL)` via a temporary `PYTHONPATH` `sitecustomize.py` reproduces the exact CI failure (`FAIL verb exits non-zero on SIGTERM (rc=1)` and its five sibling section-10 cleanup cases):

```text
Command: PYTHONPATH=<tmp-sitecustomize-injecting-SIGKILL-EPERM> bash tests/run-all.sh --only test-board-lock-required --time
Exit: 1
Output:
run-all: 1 suites, 4 at a time, 0 serial
F
test-board-lock-required                       FAIL (rc=1) (18s)
      !   FAIL verb exits non-zero on SIGTERM (rc=1)
      !   FAIL verb exits non-zero on SIGINT (rc=1)
      !   FAIL verb exits non-zero on SIGHUP (rc=1)
      !   FAIL verb exits non-zero on SIGINT during slow child wind-down (rc=1)
      !   FAIL second SIGINT ends lock wrapper promptly when child ignores SIGINT (rc=1)
      !   FAIL verb exits non-zero when SIGINT lands during mktemp (rc=1)
      | test-board-lock-required: 111/117 passed, 6 failed

run-all: FAILED -> test-board-lock-required
run-all: 1 suites run, 0 skipped for missing tooling
```

Verdict: RED, as expected.

## Green run (injected SIGKILL EPERM, after the fix)

The exact same `EPERM`-injecting command after catching `(ProcessLookupError, PermissionError)` in the four `finally:` blocks:

```text
Command: PYTHONPATH=<tmp-sitecustomize-injecting-SIGKILL-EPERM> bash tests/run-all.sh --only test-board-lock-required --time
Exit: 0
Output:
run-all: 1 suites, 4 at a time, 0 serial
.
test-board-lock-required                       ok (17s)

run-all: slowest:
  17s test-board-lock-required

run-all: all 1 suites passed, 0 skipped for missing tooling
```

Verdict: PASS

## Shellcheck and syntax check

```text
Command: bash -n tests/test-board-lock-required.sh && shellcheck --norc -S warning -- tests/test-board-lock-required.sh
Exit: 0
Output:
shellcheck clean
```

Verdict: PASS

## Consecutive post-fix macOS runs (10/10)

```text
Command: for i in $(seq 1 10); do bash tests/run-all.sh --only test-board-lock-required --time; done
Exit: 0
Output:
post-fix iter 1: test-board-lock-required                       ok (17s)
post-fix iter 2: test-board-lock-required                       ok (18s)
post-fix iter 3: test-board-lock-required                       ok (18s)
post-fix iter 4: test-board-lock-required                       ok (17s)
post-fix iter 5: test-board-lock-required                       ok (17s)
post-fix iter 6: test-board-lock-required                       ok (17s)
post-fix iter 7: test-board-lock-required                       ok (17s)
post-fix iter 8: test-board-lock-required                       ok (17s)
post-fix iter 9: test-board-lock-required                       ok (17s)
post-fix iter 10: test-board-lock-required                       ok (17s)
10/10 post-fix consecutive passes
```

Verdict: PASS

## Diff-scoped and related lock suites

```text
Command: bash tests/run-all.sh --changed --time && bash tests/run-all.sh --only lock --time
Exit: 0
Output:
run-all: all 12 suites passed, 0 skipped for missing tooling
test-board-lock-required                       ok (18s)
test-goal-lock                                 ok (14s)
test-run-lock                                  ok (4s)
test-ship-gate-refs-block                      ok (27s)
test-wrap-sweep-lock                           ok (17s)
run-all: all 5 suites passed, 0 skipped for missing tooling
```

Verdict: PASS
