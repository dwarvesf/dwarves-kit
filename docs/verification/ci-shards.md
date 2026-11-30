# Verification: ci-shards

Verdict: `n = 5` shards per OS (`os x shard` matrix plus `test-summary` gate); predicted wall clock ~9.9 min/shard on `ubuntu-latest` (9.1-10.7 min) and ~10.5 min/shard on `macos-latest` (8.7-12.0 min), fitting within GitHub Actions' 5-concurrent-macOS-job limit on standard hosted runners without queueing.

## Baseline and shard sizing

Recent single-job `test.yml` dispatches on `dwarvesf/dwarves-kit`:

| Run ID | `ubuntu-latest` | `macos-latest` | Notes |
|---|---|---|---|
| `46473814318` | in progress (>39m) | in progress (>39m) | Still running during audit; `test.yml` lacked `--time` |
| `46459205018` | 44m27s | 41m33s | 367 suites (Ubuntu 1-wide, macOS 3-wide, 3 serial); no `--time` |
| `46438155768` | 47m14s | 57m51s | Full matrix |
| `46425471375` | 52m16s | 57m13s | Full matrix |
| `46360784539` | 49m47s | 45m44s | Full matrix (both green) |

Average full-run duration across the four completed runs: 48.4 min on `ubuntu-latest`, 50.6 min on `macos-latest`.

Because `test.yml` previously ran `bash tests/run-all.sh --all` without `--time`, CI logs did not print per-suite elapsed seconds. `tests/run-all.timings` records all 369 non-runner suites (362 exit-0 medians from `suite-times` history plus 7 suites timed directly on this host, total 5,499s). `test.yml` now passes `--time` on every shard so future CI logs print per-suite seconds directly.

Why `n = 5`:
- Divides the ~48-51 min single-job run to ~10 min per OS (including ~0.3-0.5 min job setup).
- Standard GitHub-hosted runners cap concurrent macOS jobs at 5 (Free, Pro, and Team plans). `n = 6` would queue macOS shard 6 behind shards 1-5 and double macOS wall clock.
- Longest-first greedy bin-packing over `tests/run-all.timings` (weight floor 1s for 0s suites, default 10s for unlisted suites) balances all 5 shards within 1 second of packing weight:

| Shard | Suites | Recorded (s) | Pack weight (s) | Serial suites inside shard | Predicted Ubuntu | Predicted macOS |
|---|---:|---:|---:|---|---:|---:|
| 1/5 | 74 | 1100 | 1110 | none | 9.9m (9.1-10.7m) | 10.5m (8.7-12.0m) |
| 2/5 | 74 | 1101 | 1110 | none | 9.9m (9.1-10.7m) | 10.5m (8.7-12.0m) |
| 3/5 | 74 | 1100 | 1110 | none | 9.9m (9.1-10.7m) | 10.5m (8.7-12.0m) |
| 4/5 | 73 | 1101 | 1109 | `test-lint-scattered-ids`, `test-runs-dashboard`, `test-wrap-apply` | 9.9m (9.1-10.7m) | 10.5m (8.7-12.0m) |
| 5/5 | 74 | 1097 | 1109 | none | 9.9m (9.1-10.7m) | 10.5m (8.7-12.0m) |

## Green run

```text
Command: bash tests/test-run-all-shard.sh
Exit: 0
Output:
[1] real repo: shards cover all suites with no overlap for n = 1..8
  ok: collected 369 non-runner suites from repo
  ok: n=1 covers all 369 suites with zero overlap
  ok: n=2 covers all 369 suites with zero overlap
  ok: n=3 covers all 369 suites with zero overlap
  ok: n=4 covers all 369 suites with zero overlap
  ok: n=5 covers all 369 suites with zero overlap
  ok: n=6 covers all 369 suites with zero overlap
  ok: n=7 covers all 369 suites with zero overlap
  ok: n=8 covers all 369 suites with zero overlap
[2] negative control: partition checker catches both overlap and a missing suite
  ok: partition checker rejects duplicate and missing suites
[3] load balancing places the two heaviest suites in different shards and runs every suite once
  ok: heavy-a (100s) and heavy-b (90s) split across shards 1/2 and 2/2
  ok: real execution across shards 1/2 and 2/2 ran every suite exactly once
[4] a new suite missing from tests/run-all.timings is still picked up in exactly one shard
  ok: new unlisted suite picked up with zero overlap for n = 1..8
  ok: new unlisted suite actually executed in exactly one of 3 shards
[5] missing timing file still partitions cleanly with zero overlap
  ok: missing timing file falls back cleanly and covers all suites
[6] serial suites stay serial inside their shard (run after the parallel batch drains)
  ok: serial suite ran in the serial lane after parallel batch drained
[7] invalid --shard values are refused (exit 64) before taking the lock or running a suite
  ok: all invalid --shard forms refused with exit 64 before lock
test-run-all-shard: all 17 passed
Verdict: PASS
```

```text
Command: bash tests/run-all.sh --all --shard 1/5 --list
Exit: 0
Output:
(74 suites)
tests/test-audit-cadence.sh
tests/test-audit-scanner-contract.sh
tests/test-board-brief.sh
...
lib/stats/tests/test-docs-wiring.sh
lib/telemetry/tests/smoke.sh
lib/session/audit/tests/smoke.sh
Verdict: PASS
```

```text
Command: bash tests/run-all.sh --all --shard 5/5 --list
Exit: 0
Output:
(74 suites)
tests/test-anchor-module-gate.sh
tests/test-attempt-state.sh
tests/test-bench.sh
...
lib/stats/tests/test-feedback.sh
lib/stats/tests/test-review-yield.sh
lib/stats/tests/test-schema-parity.sh
Verdict: PASS
```

```text
Command: actionlint .github/workflows/test.yml && shellcheck -S warning tests/run-all.sh tests/test-run-all-shard.sh
Exit: 0
Output:
actionlint: OK
shellcheck: OK
Verdict: PASS
```

```text
Command: nice -n 10 bash tests/run-all.sh --changed --time
Exit: 0
Output:
run-all: --changed against fd6e8451: 4 changed files -> 19 suites (11 named, the rest always-on)
...
test-meta-docs-registry                        ok (10s)
test-no-personal-paths                         ok (1s)
test-no-scattered-ids                          ok (1s)
test-run-all-changed                           ok (4s)
test-run-all-shard                             ok (8s)
test-run-all-time                              ok (9s)
test-run-all-timeout                           ok (12s)
test-run-all-times                             ok (5s)
test-run-all-tmpdir                            ok (0s)
test-run-all-unknown-flag                      ok (2s)
test-suites-collect                            ok (4s)
run-all: all 19 suites passed, 0 skipped for missing tooling
Verdict: PASS
```

## Negative control

1. Unpatched `origin/master:tests/run-all.sh` refuses `--shard` before taking the lock:

```text
Command: bash <(git show origin/master:tests/run-all.sh) --all --shard 1/5 --list
Exit: 64
Output:
run-all: unknown or misplaced argument; usage: bash tests/run-all.sh [--all | --only <pattern> | --changed [<base>] | --failed] [--time] | --times <verb> | --help
Verdict: PASS (unpatched script rejects --shard; patched script lists 74 suites and exits 0)
```

2. `tests/test-run-all-shard.sh` case [2] plants both a duplicated suite and a dropped suite into the partition checker and verifies both fail; case [7] passes 14 malformed `--shard` specs (`0/5`, `6/5`, `1/0`, `01/5`, `1/05`, `abc`, `1/`, `/5`, `1/2/3`, duplicate `--shard`, etc.) and verifies every one exits 64 before the lock is requested or any suite starts.

## Rollback

Revert the single commit for this change (`git revert <sha>`) to restore the single-job `.github/workflows/test.yml` and pre-shard `tests/run-all.sh`. No external state, repository settings, runner labels, or branch protection rules were modified; `tests/run-all.sh` output without `--shard` stays byte-identical to `origin/master` (verified by `test-run-all-time` case [4]).

## Not proven locally

- Live GitHub Actions execution of the `os x shard` matrix and `test-summary` job: not dispatched from this worker; left for the lead's single CI dispatch on the branch.

## Fix: bash 3.2 with no positional arguments

A fresh review found that on bash 3.2 (the macOS system bash) `tests/run-all.sh --time`, or a bare run, stopped at the option loop with `_m[@]: unbound variable`, because `set -u` treats an empty array as unset there. The loop now expands the array only when it has members.

Command: /bin/bash tests/run-all.sh --time (bash 3.2.57), on the parent commit and on this fix, stopped after 8 seconds
Exit: parent stops at once; fix starts the run
Output:
```
parent: tests/run-all.sh: line 141: _m[@]: unbound variable
fix:    run-all: --changed against e72d4a3f: 1 changed files -> 19 suites (11 named, the rest always-on)
```

Command: /bin/bash tests/test-run-all-shard.sh
Exit: 0
Output:
```
  ok: all invalid --shard forms refused with exit 64 before lock
test-run-all-shard: all 17 passed
```

Rollback: revert this commit; nothing outside the repo changes.
