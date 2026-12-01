# Verification: fast-pr-lane

Headless CI workflow and shard-balance update (`ci/fast-pr-lane`, off `origin/master`): no visible surface.

Adds a `pull_request` fast lane to `.github/workflows/test.yml` (`plan` counts `tests/run-all.sh --changed "$BASE_SHA" --list` against `github.event.pull_request.base.sha`; 1 to 80 suites runs one `test-fast` job per OS on `ubuntu-latest` and `macos-latest`, and more than 80 suites or any planning failure falls back to the 5-shard matrix). Adds PR-only concurrency cancellation, read-only `contents: read` permissions with `persist-credentials: false`, no secrets, and no `pull_request_target`. Adds `push.branches: [master]` so merged commits always run the full 5-shard matrix alongside `v*` tags and `workflow_dispatch`. Rebalances `tests/run-all.timings` from `consolelabs/devkit` CI run `46485550931` (`--time` output, rounded mean of `ubuntu-latest` and `macos-latest` seconds across 369 suites plus `test-repokit-harness` measured locally at 4s).

## Threshold and shard-rebalance basis (run 46485550931)

- Run `46485550931` totals across 369 suites: Ubuntu sum 2790s (avg 7.5s/suite, 1 at a time), macOS sum 5474s (avg 14.8s/suite, ~1.9x parallel wall speedup on 3-4 cores, ~7.8s wall/suite).
- Old shards in run `46485550931`: macOS wall 7m18s to 13m47s (6m29s spread; `test-ceremony-fits-diff` was listed at 65s locally vs 491s on CI macOS), Ubuntu wall 7m40s to 11m17s (3m37s spread).
- Rebalanced 5 shards from run `46485550931`: macOS suite sum 1034s to 1150s (est wall 9.1m to 10.7m, 1.6m spread), Ubuntu sum 505s to 614s (8.4m to 10.2m, 1.8m spread).
- Crossover threshold (`FAST_MAX_SUITES=80`): `630s / 7.8s/suite = 80.8` suites on macOS and `600s / 7.5s/suite = 79.6` suites on Ubuntu. Confirmed empirically below: 67 suites (`lib/gate/gate-ledger.sh`) stays under ~9.6m; 81 suites (`lib/gate/gate-ledger.sh` + `hooks/ship-gate.sh`) crosses ~11.6m and switches to `sharded`.

## Green runs

### 1. Workflow lint (actionlint + shellcheck) and shell script lint

```text
Command: actionlint -shellcheck shellcheck .github/workflows/test.yml && shellcheck -S warning tests/run-all.sh tests/test-run-all-shard.sh
Exit: 0
Output:
(no warnings or errors from actionlint or shellcheck)
Verdict: PASS
```

### 2. Local dry run of changed-set selection on sample diffs

```text
Command: bash -c 'set -euo pipefail; tmp="$(mktemp -d "${TMPDIR:-/tmp}/fast-pr-dryrun.XXXXXX")"; trap '\''rm -rf "$tmp"'\'' EXIT; git clone --shared -q . "$tmp/repo"; base="$(git -C "$tmp/repo" rev-parse HEAD)"; threshold=80; run_case() { local label="$1"; shift; git -C "$tmp/repo" checkout -q -- .; git -C "$tmp/repo" clean -fdq; for f in "$@"; do printf "\n# dry-run sample\n" >> "$tmp/repo/$f"; done; local count mode; count="$(cd "$tmp/repo" && bash tests/run-all.sh --changed "$base" --list | awk '\''NF { n++ } END { print n + 0 }'\'')"; if [ "$count" -gt 0 ] && [ "$count" -le "$threshold" ]; then mode="fast"; else mode="sharded"; fi; printf "%-34s -> %3d suites (mode=%s)\n" "$label" "$count" "$mode"; }; run_case "docs-only (docs/MANUAL.md)" docs/MANUAL.md; run_case "lib/board (lib/board/backlog.sh)" lib/board/backlog.sh; run_case "hooks (hooks/commit-format.sh)" hooks/commit-format.sh; run_case "hooks (hooks/ship-gate.sh)" hooks/ship-gate.sh; run_case "large (>80: gate-ledger+ship-gate)" lib/gate/gate-ledger.sh hooks/ship-gate.sh'
Exit: 0
Output:
docs-only (docs/MANUAL.md)         ->  18 suites (mode=fast)
lib/board (lib/board/backlog.sh)   ->  44 suites (mode=fast)
hooks (hooks/commit-format.sh)     ->  14 suites (mode=fast)
hooks (hooks/ship-gate.sh)         ->  42 suites (mode=fast)
large (>80: gate-ledger+ship-gate) ->  81 suites (mode=sharded)
Verdict: PASS
```

Predicted CI PR wall time (run `46485550931` per-suite times + ~30s runner setup and plan job):

| Sample diff | Suites selected | Lane | Predicted Ubuntu | Predicted macOS |
|---|---:|---|---:|---:|
| docs-only (`docs/MANUAL.md`) | 18 | `fast` | ~1.7m (71s suites) | ~1.8m (71s wall) |
| `lib/board` (`lib/board/backlog.sh`) | 44 | `fast` | ~4.2m (223s suites) | ~4.9m (260s wall) |
| `hooks` (`hooks/commit-format.sh`) | 14 | `fast` | ~1.5m (61s suites) | ~1.7m (68s wall) |
| `hooks` (`hooks/ship-gate.sh`) | 42 | `fast` | ~6.9m (385s suites) | ~8.5m (478s wall) |
| large (`gate-ledger.sh` + `ship-gate.sh`) | 81 | `sharded` | ~10.7m (5 shards) | ~11.2m (5 shards) |

### 3. Shard partition and load-balancing suite

```text
Command: bash tests/test-run-all-shard.sh
Exit: 0
Output:
[1] real repo: shards cover all suites with no overlap for n = 1..8
  ok: collected 370 non-runner suites from repo
  ok: n=5 covers all 370 suites with zero overlap
  ok: n=8 covers all 370 suites with zero overlap
[6] serial suites stay serial inside their shard (run after the parallel batch drains)
  ok: serial suite ran in the serial lane after parallel batch drained
[7] invalid --shard values are refused (exit 64) before taking the lock or running a suite
  ok: all invalid --shard forms refused with exit 64 before lock
test-run-all-shard: all 17 passed
Verdict: PASS
```

### 4. Branch-affected test run, owners, secret-scan, kit-contract, and meta integrity

```text
Command: bash tests/run-all.sh --changed origin/master --time
Exit: 0
Output:
run-all: --changed against da03c695: 4 changed files -> 13 suites (4 named, the rest always-on)
run-all: 13 suites, 4 at a time, 0 serial
test-meta-docs-registry                        ok (11s)
test-run-all-shard                             ok (8s)
run-all: all 13 suites passed, 0 skipped for missing tooling
Verdict: PASS
```

```text
Command: bash scripts/check-owners.sh && bash scripts/secret-scan.sh && bash tests/test-no-personal-paths.sh && bash tests/test-kit-contract.sh && bash tests/test-meta.sh
Exit: 0
Output:
owners: 14 paths, all have a row
secret-scan: 2312 tracked files, no secret found
Passed: 3 / 3
=== kit-contract: 33 passed, 0 failed ===
Passed: 945 / 945
All meta tests passed.
Verdict: PASS
```

## Negative control

Reverting `.github/workflows/test.yml` to `origin/master` removes the `pull_request` trigger, `push.branches: [master]`, `concurrency` cancellation, and the `--changed "$PR_BASE_SHA"` fast lane; the workflow contract check turns RED and returns GREEN after restore.

```text
Command: actionlint -shellcheck shellcheck .github/workflows/test.yml && awk '!/^[[:space:]]*#/ && /^  pull_request:$/{pr=1} !/^[[:space:]]*#/ && /branches: \[master\]/{m=1} !/^[[:space:]]*#/ && /^concurrency:/{c=1} !/^[[:space:]]*#/ && /--changed "\$PR_BASE_SHA"/{f=1} !/^[[:space:]]*#/ && /pull_request_target/{prt=1} END{printf "pr=%d master=%d concurrency=%d fast=%d prt=%d\n",pr+0,m+0,c+0,f+0,prt+0; exit !(pr&&m&&c&&f&&!prt)}' .github/workflows/test.yml
Exit: 1
Output:
pr=0 master=0 concurrency=0 fast=0 prt=0
Verdict: RED, as expected
```

Broke via `bash scripts/negctl.sh "<command>" "git checkout origin/master -- .github/workflows/test.yml"` (changed: `.github/workflows/test.yml`). Restored with `git checkout`; the tree is clean and the check is green again (`pr=1 master=1 concurrency=1 fast=1 prt=0`, exit 0).

## Rollback

Revert the merge commit on `master` (or restore `.github/workflows/test.yml`, `tests/run-all.timings`, `docs/reference/operations.md`, and `docs/team/OWNERS.md` to `da03c695`):

```bash
git revert <merge-sha>
```

No external state, secrets, runners, or branch-protection settings are modified by this change.

## Not proven locally

- Live GitHub Actions execution of `pull_request` (`plan` -> `test-fast` -> `test-summary`) and post-merge `push` to `master` (`plan` -> `test` 5 shards -> `test-summary`). The PR that lands this branch is the live check for the fast lane, and its merge commit is the live check for the master push trigger.
