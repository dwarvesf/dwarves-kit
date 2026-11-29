# Verification: ci-full-run-suites

Clear the six failing test suites on master (run 46277116677) before the rename to devkit. After PR #1226 landed on master (`288053c6`), `origin/master` was merged into this branch and `tests/test-session-recall.sh` passes as well.

## Cause and fix

| Suite | Class | Root cause | Fix |
|---|---|---|---|
| `test-mega-box` | product bug | `_next` in `lib/queue/orchestrate.sh` piped `_subgoals` into an early-exiting `awk`; under CI runners that ignore `SIGPIPE`, bash's `printf` wrote `write error: Broken pipe` to stderr | Drain stdin in `_next` (`!found && $3==0`) and add a `SIGPIPE`-ignored regression check in `tests/test-mega-box.sh` |
| `lib-proof-capture-test-proof-capture`, `test-proof-capture-route` | test bug | POSIX forbids a non-interactive bash script from trapping an inherited `SIG_IGN`; CI runners ignore `SIGPIPE` (and non-TTY runners ignore `SIGHUP`), so signal cases timed out and leaked the work dir into case 15 | Reset tested signals to `SIG_DFL` via `perl` (fallback `python3`) `exec` in `start_tool` and case 17 of `lib/proof-capture/tests/test-proof-capture.sh` |
| `test-host-slots` | product bug (uutils + timing race) | On Ubuntu 26.04 (uutils), concurrent `mkdir -p` on a missing slot dir can return `EEXIST`; `_hs_dir` returned non-zero and `host_slot_acquire` failed open, allowing 3 holders into a 2-slot gate | Re-check `[ -d ]` after `mkdir -p` in `tests/lib/host-slots.sh` and add a racing-`mkdir -p` regression check in `tests/test-host-slots.sh` |
| `test-mega-tick` | test bug (GNU vs BSD) | `tests/test-mega-tick.sh:143` ran BSD `stat -f %Lp` before GNU `stat -c %a`; on Linux `stat -f` means `--file-system` and prints multi-line filesystem info to stdout | Switch to GNU-first `stat -c %a ... || stat -f %Lp ...` matching `lib/mega/mega.sh` |
| `test-shared-lookups` | test bug (GNU vs BSD awk) | `logical()` scanned `lib/mega/__pycache__/mega-review.cpython-312.pyc` left by earlier suites; BSD awk stops at NUL bytes while gawk/mawk match across them and emit NUL-bearing lines that turn `grep` into `Binary file matches` | Exclude `*/__pycache__/*`, `*.pyc`, `*.pyo`, and `*/.venv/*` in `tests/test-shared-lookups.sh`, pin `LC_ALL=C sort`, and add a `.pyc` fixture control |
| `test-wrap-sweep` | product bug (GNU vs BSD) | `_sweep_lock_mtime` in `lib/wrap/wrap-sweep.sh` ran BSD `stat -f %m` before GNU `stat -c %Y`, returning multi-line filesystem text that crashed `age=$(( now_s - lock_mtime ))` on every pid-less lock and cascaded into `--no-fetch` | Try GNU `stat -c %Y` first with digit validation in `lib/wrap/wrap-sweep.sh` and add a GNU-stat stub regression check in `tests/test-wrap-sweep.sh` |

## Green run

All suites below were run one at a time in an isolated mktemp `HOME`, `XDG_CONFIG_HOME`, `XDG_STATE_HOME`, `GIT_CONFIG_GLOBAL`, with `GIT_CONFIG_NOSYSTEM=1` and `CHROME=/nonexistent`.

```text
Command: (trap '' PIPE; bash tests/test-mega-box.sh)
Exit: 0
Output:
PASS orchestrate _next picks the open box
PASS orchestrate _next stays silent when SIGPIPE is ignored
...
All mega-box tests passed.
Verdict: PASS
```

```text
Command: (trap '' PIPE HUP; bash lib/proof-capture/tests/test-proof-capture.sh)
Exit: 0
Output:
PASS 6 TERM, INT and HUP to the tool
PASS 14 QUIT, USR1, USR2, ALRM and PIPE to the tool
PASS 15 launch window, slow ps, no own group
PASS 17 stderr is a closed pipe
17 passed, 0 failed, 1 skipped
Verdict: PASS
```

```text
Command: (trap '' PIPE HUP; bash tests/test-proof-capture-route.sh)
Exit: 0
Output:
PASS R1: standalone suite passes (17 passed, 0 failed, 1 skipped)
...
ALL PASS (29/29)
Verdict: PASS
```

```text
Command: bash tests/test-host-slots.sh
Exit: 0
Output:
PASS max concurrency is exactly 2 (saw 2)
PASS a racing mkdir -p does not skip the gate
=== 13/13 passed, 0 failed ===
Verdict: PASS
```

```text
Command: bash tests/test-mega-tick.sh
Exit: 0
Output:
test-mega-tick: 191 passed, 0 failed
Verdict: PASS
```

```text
Command: PATH="<gawk-dir>:$PATH" bash tests/test-shared-lookups.sh (also verified with /usr/bin/awk and /opt/homebrew/bin/mawk)
Exit: 0
Output:
test-shared-lookups: all 15 passed
Verdict: PASS
```

```text
Command: bash -n lib/wrap/wrap-sweep.sh tests/test-wrap-sweep.sh && source lib/wrap/wrap-sweep.sh; _sweep_lock_mtime (BSD stat + GNU stat stub)
Exit: 0
Output:
BSD: 1795969100
GNU: 946684800
Verdict: PASS
```

```text
Command: bash tests/test-session-recall.sh (after merging origin/master 288053c6)
Exit: 0
Output:
PASS: session-recall
Verdict: PASS
```

## Negative control

Each fix was verified red on the unfixed code before the change and green after:

- `test-mega-box` on unfixed `lib/queue/orchestrate.sh` under `trap '' PIPE`:
  ```text
  FAIL orchestrate _next stays silent when SIGPIPE is ignored: got 'SG-01:auto
  .../lib/queue/orchestrate.sh: line 410: printf: write error: Broken pipe
  1 mega-box test(s) failed.
  ```
- `lib/proof-capture/tests/test-proof-capture.sh` (`SUITE_CASES="14 15"`) on unfixed suite under `trap '' PIPE`:
  ```text
  FAIL 14 QUIT, USR1, USR2, ALRM and PIPE to the tool
    - never-write stub, PIPE: the tool did not exit after the signal
    - never-write stub, PIPE: exit 137, wanted 1
    - never-write stub, PIPE: a recorded stub pid is still alive
    - never-write stub, PIPE: the private TMPDIR is not empty (left: proof-capture.wD68tO)
  FAIL 15 launch window, slow ps, no own group
    - window: the private TMPDIR is not empty (left: proof-capture.wD68tO)
  0 passed, 2 failed, 0 skipped
  ```
- `test-host-slots` regression test on unfixed `tests/lib/host-slots.sh`:
  ```text
  FAIL a racing mkdir -p does not skip the gate
  === 12/13 passed, 1 failed ===
  ```
- `test-shared-lookups` on unfixed suite under `/opt/homebrew/bin/gawk` and `/opt/homebrew/bin/mawk`:
  ```text
  FAIL no unmarked hit, no marker without a reason, no dead marker
  FAIL the marked hits are exactly the pinned list (got: merged-ok Binary 1)
  test-shared-lookups: 13 passed, 2 FAILED
  ```
- `_sweep_lock_mtime` on unfixed `lib/wrap/wrap-sweep.sh` with GNU-stat stub:
  ```text
  GNU:   File: ".../lock"
      ID: 0 Namelen: 255 Type: ext2/ext3
  946684800
  ```

## Not proven locally

- `tests/test-wrap-sweep.sh`: not run locally (blocked by `branch-guard` PreToolUse hook because the test script contains `git push` calls against local bare fixtures; coordinator directed not to override or route around the hook). Verified via `bash -n`, direct `_sweep_lock_mtime` BSD/GNU-stat harness, and CI on the pushed PR branch.
- Ubuntu 26.04 container: Docker/Colima is not running on this host, so Ubuntu-only failures were reproduced via local GNU tools (`gawk`, `mawk`, GNU-stat stub, racing `mkdir -p` stub) and left to GitHub Actions CI on the PR for final Ubuntu 26.04 confirmation.
