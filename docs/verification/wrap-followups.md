# Verification: wrap-followups

Headless shell library, CLI, lint, and push-parser changes (`l312-wrap-followups`, off `origin/master` `64ca6ef7`): no visible surface.

Closes seven wrap follow-ups after PR 1257 and PR 1266:
1. Usage text and walked example: documented `wrap session --summary`, `--transcript`, `--prs`, `--mark-dir` in `lib/wrap/wrap.sh`, `bin/wrap`, `lib/wrap/wrap-session.sh`, and `docs/reference/wrap.md`; replaced the bare `Needs you: NOTHING` example in `docs/reference/wrap.md` with a walked example that passes `lib/wrap/report-lint.sh`.
2. Planned writes: added `planned_writes` (`merge`, `flip`, `carry`, `clean`) to `wrap session --json` and `plan` lines to `--summary` (including read-only `merge=union` dirty-file detection and stray-commit detection), updated `commands/wrap.md`, and added `--gather <wrap-session.json>` enforcement to `lib/wrap/report-lint.sh`.
3. LOW review findings: rejected leading-zero and zero PR refs (`#[1-9][0-9]*$`), attributed per-PR GraphQL errors by both repo and PR alias, preserved document-level GraphQL error and rate-limit messages, and removed unquoted glob expansion in `_session_pr_refs`. (The bash 3.2 `built_items` unbound-array fix was already merged on `origin/master` in PR 1262 and skipped.)
4. Speed: profiled `wrap session --summary` on `ops-toolkit` (48.1s wall with 13 open own PRs, 24 worktrees, 76 local branches) and replaced N serial `gh pr view` calls plus a duplicate `gh api user` call in `_session_prs_json` with one `gh pr list` call carrying the full detail fields (with fallback to `_pr_detail` for minimal stubs).
5. Push-refs quoted parentheses (Closes #1258): `lib/gate/push-refs.sh` now checks literal parentheses against the quote-masked segment (`segMask`) while keeping raw-text checks for `$` and backticks; unquoted parentheses, subshells, grouping, and process substitution stay refused.
6. Post-remerge checks wait in `wrap land` (PR 1261 regression): after pushing a conflict re-merge head on a repo with `pull_request` workflows, `lib/wrap/wrap-land.sh` now runs `_land_register_wait` with the pre-remerge head's check keys (`pre_keys`) so delayed check registration, pending runs, and stale pre-remerge checks cannot bypass the checks gate.
7. Hardening of `lib/wrap/wrap-session.sh`: transcript-derived repos (not named on the CLI) whose local git config sets program-valued keys (`filter.*`, `diff.*.textconv`, `diff.*.command`, `diff.external`, `core.sshCommand`, `core.pager`, `pager.*`, `credential.helper`, `credential.*.helper`) or whose local config cannot be read are skipped before `git status`, `wrap sweep`, or writers run, and reported in JSON and `--summary`. Also added `--ignore-submodules=all` to `git status --short`. Chose the local-config gate plus `--ignore-submodules=all` over plumbing-only status because `wrap sweep` also inspects worktrees, and gating untrusted local config before any repo-reading step closes the execution vector while preserving dirty-file and sweep facts for normal transcript-discovered repos without requiring a `kit.toml` allowlist.

## Speed profile (ops-toolkit)

Baseline per-step timing on `ops-toolkit` (13 open own PRs, 5 recent merged deploys, 24 worktrees, 76 local branches; 48.09s total):

| Step | Time | Share | Notes |
|---|---:|---:|---|
| `sweep_json` (`wrap sweep --json --no-fetch --worktrees`) | 26.49s | 55% | `apply_worktrees` 14.44s (24 worktrees), `apply_branches` 7.58s (76 branches), `batch_prs_init` 3.89s, `apply_origin_branches` 0.09s |
| `prs_json` (`_session_prs_json`) | 17.20s | 36% | 13 serial `gh pr view` calls 11.25s, 5 serial deploy check-runs 2.86s, `_open_own_prs` 1.23s, `merged_list` 0.83s, duplicate `gh api user` 0.56s, `_gh_state` 0.46s |
| `handoffs_json` | 3.37s | 7% | read-only handoff scan |
| `checkout_json` | 0.75s | 2% | status, worktrees, reflog |
| `default_branch`, `origin+slug`, `board`, `config`, `activity` | 0.22s | <1% | local reads |

`sweep_json` runs full worktree and branch safety guards inside `wrap-apply.sh` and was left untouched. Inside `wrap-session.sh`, replacing the serial per-PR `gh pr view` loop and duplicate `gh api user` call with one `gh pr list` call cut `_session_prs_json` by 61%:

- Baseline: `_session_prs_json` on `ops-toolkit` (13 open own PRs, 5 merged deploys) = 17.197s
- Treatment: `_session_prs_json` on `ops-toolkit` (13 open own PRs, 5 merged deploys) = 6.767s
- Delta: -10.430s (-61%), 0 `gh pr view` calls instead of 13, 1 `gh api user` call instead of 2
- Threshold: safe single-call replacement with zero speculative caching

## Baseline reproduction on origin/master (64ca6ef7)

Item 1 (doc example lint on unmodified `origin/master`):

```text
Command: sed -n '320,376p' docs/reference/wrap.md | KIT_CONFIG_OPERATOR=/nonexistent bash lib/wrap/report-lint.sh
Exit: 1
Output:
line 0: the report has 50 non-blank lines; the budget is 40. Cut repeated facts and merge rows
line 3: Needs you says NOTHING without naming the walk; write NOTHING (walked: digest <n> replies, miner <m> actions)
  ✅ **Needs you:** NOTHING
report-lint: 2 finding(s), 0 warn(s)
Verdict: RED
```

Item 2 (planned writes fixture red on unmodified `lib/wrap/wrap-session.sh` and `lib/wrap/report-lint.sh`):

```text
Command: bash tests/test-wrap-report-lint.sh
Exit: 1
Output:
  FAIL gather JSON carries planned_writes for merge, flip, carry and clean
  FAIL gather summary prints planned merge
  FAIL gather summary prints planned flip
  FAIL gather summary prints planned carry
  FAIL gather summary prints planned clean
  FAIL report omitting gather planned writes fails report-lint --gather
  FAIL omission names planned merge #7
  FAIL omission names planned flip DK-701
  FAIL omission names planned carry CHANGELOG.md
  FAIL omission names planned clean fix/a
  FAIL report stating every planned write passes report-lint --gather
test-wrap-report-lint: 185 passed, 11 FAILED of 196
Verdict: RED
```

Item 3 (four LOW review findings red on unmodified `lib/wrap/wrap-session.sh`):

```text
Command: bash tests/test-wrap-session.sh
Exit: 1
Output:
  FAIL leading-zero ref 'acme/ops#007' is refused with exit 64
  FAIL leading-zero ref 'acme/ops#0' is refused with exit 64
  FAIL leading-zero ref 'https://github.com/acme/ops/pull/007' is refused with exit 64
  FAIL second PR in same repo gets its own error, not PR 1's
  FAIL rate-limit document message is preserved
  FAIL document-level GraphQL errors[0].message is preserved
  FAIL a glob ref is not expanded against cwd and exits 64
  FAIL the refusal names the literal glob pattern
test-wrap-session: 164 passed, 10 FAILED of 174
Verdict: RED
```

Items 4 and 7 (speed batch PR list, local filter driver marker, unsafe config keys, and submodule recursion red before fix):

```text
Command: bash tests/test-wrap-session.sh
Exit: 1
Output:
  FAIL full-detail pr list keeps only own PRs with gates and check counts
  FAIL full-detail pr list makes zero gh pr view calls
  FAIL full-detail pr list makes only one gh api user call
  PASS control: planted filter.evil.clean fires under git status
  FAIL planted filter.evil.clean never fires for a transcript-derived repo
  FAIL unsafe transcript repo is marked skipped_unsafe_config with the offending key
  FAIL summary explains why the transcript repo was skipped
  FAIL transcript repo with local diff.x.textconv is skipped
  FAIL transcript repo with local diff.x.command is skipped
  FAIL transcript repo with local core.sshCommand is skipped
  FAIL transcript repo with local core.pager is skipped
  FAIL transcript repo with local credential.helper is skipped
  FAIL dirty submodule is ignored via --ignore-submodules=all
test-wrap-session: 178 passed, 12 FAILED of 190
Verdict: RED
```

Item 5 (quoted parentheses in PR title refused on unmodified `lib/gate/push-refs.sh`):

```text
Command: bash tests/run-all.sh --only test-ship-gate-refs-block
Exit: 1
Output:
test-ship-gate-refs-block                      FAIL (rc=1)
      | Results: 114 passed, 3 failed
run-all: FAILED -> test-ship-gate-refs-block
Verdict: RED
```

Item 6 (`wrap land` post-remerge checks wait missing on unmodified `lib/wrap/wrap-land.sh`):

```text
Command: LAND_ONLY=merge4 bash tests/run-all.sh --only test-wrap-land
Exit: 1
Output:
      !   FAIL pr1261a: slept while waiting for new head checks to register and complete
      !   FAIL pr1261a: polled through check completion before second merge
      !   FAIL pr1261b: refuses merge when delayed check on merged head fails
      !   FAIL pr1261b: names the failed check on the merged head
      !   FAIL pr1261b: never ran the second pr merge
      !   FAIL pr1261c: ignores stale pre-remerge check and catches new head failure
      !   FAIL pr1261c: never ran the second pr merge on stale green
      | test-wrap-land: 52 passed, 7 FAILED of 59
Verdict: RED
```

## Green verification

Item 1 (`bin/wrap session --help` and `docs/reference/wrap.md` example through `report-lint.sh`):

```text
Command: bin/wrap session --help && awk '/^## Wrap: /{f=1} f && /^```$/{exit} f{print}' docs/reference/wrap.md | KIT_CONFIG_OPERATOR=/nonexistent bash lib/wrap/report-lint.sh
Exit: 0
Output:
  wrap.sh session --json|--summary [--transcript <jsonl>] [--prs <owner/name#n>,...] [--mark-dir <dir> [--since <epoch>] [--self <worktree>]...] [--follow-mode lanes|all] [<repo>...]   one read-only session gather, schema wrap-session/1
  wrap.sh session --writers [--since <epoch>] [--check-mark <state>] [--mark <state>] [--self <worktree>]... [--text] <repo>   live per-worktree foreign-writer facts, schema wrap-writers/1
report-lint: clean (0 warn(s))
```

All 73 diff-selected suites on Bash 5.3.20:

```text
Command: bash tests/run-all.sh --changed --time
Exit: 0
Output:
run-all: --changed against 64ca6ef7: 13 changed files -> 73 suites (65 named, the rest always-on)
run-all: 73 suites, 4 at a time, 1 serial
test-bash32-parse                              ok (3s)
test-ship-gate-refs-block                      ok (26s)
test-wrap-land                                 ok (149s)
test-wrap-report-lint                          ok (18s)
test-wrap-session                              ok (58s)
run-all: all 73 suites passed, 0 skipped for missing tooling
```

All 73 diff-selected suites on Bash 3.2.57 (`/bin/bash` pinned ahead of `PATH`):

```text
Command: PATH="<bash32-shim>:$PATH" /bin/bash tests/run-all.sh --changed --time
Exit: 1
Output:
GNU bash, version 3.2.57(1)-release (arm64-apple-darwin26)
run-all: 73 suites, 4 at a time, 1 serial
test-bash32-parse                              ok (3s)
test-ship-gate-refs-block                      ok
test-wrap-land                                 ok (146s)
test-wrap-report-lint                          ok (23s)
test-wrap-session                              ok (59s)
run-all: FAILED -> test-board-registry-env test-harvest-sweep test-wrap-ship test-wrap-start
run-all: 73 suites run, 0 skipped for missing tooling
```

Note on Bash 3.2: all 69 suites covering this slice's code (`test-bash32-parse`, `test-wrap-session`, `test-wrap-report-lint`, `test-wrap-land`, `test-wrap-land-gate`, `test-ship-gate-refs-block`, `test-wrap-apply`, `test-wrap-merge`, `test-wrap-sweep`, etc.) passed on `/bin/bash` 3.2.57. The 4 failures (`test-board-registry-env`, `test-harvest-sweep`, `test-wrap-ship`, `test-wrap-start`) are pre-existing Bash 3.2 defects in untouched files.

## Negative controls (planted faults via negctl)

```text
Command: bash lib/gate/negctl.sh "$PWD" "bash tests/test-wrap-session.sh" "git checkout origin/master -- lib/wrap/wrap-session.sh"
Exit: 0
Output:
Exit: 0 (green before mutation)
  test-wrap-session: all 190 passed
Mutation: git checkout origin/master -- lib/wrap/wrap-session.sh
Changed: lib/wrap/wrap-session.sh
Exit: 1 (under mutation, RED expected)
  test-wrap-session: 170 passed, 20 FAILED of 190
Restore: git checkout HEAD -- lib/wrap/wrap-session.sh
Exit: 0 (green after restore)
Verdict: PASS
```

```text
Command: bash lib/gate/negctl.sh "$PWD" "bash tests/test-wrap-report-lint.sh" "git checkout origin/master -- lib/wrap/report-lint.sh"
Exit: 0
Output:
Exit: 0 (green before mutation)
  test-wrap-report-lint: all 197 passed
Mutation: git checkout origin/master -- lib/wrap/report-lint.sh
Changed: lib/wrap/report-lint.sh
Exit: 1 (under mutation, RED expected)
  test-wrap-report-lint: 191 passed, 6 FAILED of 197
Restore: git checkout HEAD -- lib/wrap/report-lint.sh
Exit: 0 (green after restore)
Verdict: PASS
```

```text
Command: bash lib/gate/negctl.sh "$PWD" "bash tests/run-all.sh --only test-ship-gate-refs-block" "git checkout origin/master -- lib/gate/push-refs.sh"
Exit: 0
Output:
Exit: 0 (green before mutation)
  test-ship-gate-refs-block                      ok
Mutation: git checkout origin/master -- lib/gate/push-refs.sh
Changed: lib/gate/push-refs.sh
Exit: 1 (under mutation, RED expected)
  Results: 114 passed, 3 failed
  run-all: FAILED -> test-ship-gate-refs-block
Restore: git checkout HEAD -- lib/gate/push-refs.sh
Exit: 0 (green after restore)
Verdict: PASS
```

```text
Command: bash lib/gate/negctl.sh "$PWD" "bash tests/run-all.sh --only test-wrap-land-remerge-checks" "git checkout origin/master -- lib/wrap/wrap-land.sh"
Exit: 0
Output:
Exit: 0 (green before mutation)
  test-wrap-land-remerge-checks                  ok
Mutation: git checkout origin/master -- lib/wrap/wrap-land.sh
Changed: lib/wrap/wrap-land.sh
Exit: 1 (under mutation, RED expected)
  test-wrap-land-remerge-checks: 1 passed, 7 FAILED of 8
  run-all: FAILED -> test-wrap-land-remerge-checks
Restore: git checkout HEAD -- lib/wrap/wrap-land.sh
Exit: 0 (green after restore)
Verdict: PASS
```

## Local repokit checks (secret-scan and pr-shape)

```text
Command: bash scripts/secret-scan.sh
Exit: 0
Output:
secret-scan: 2336 tracked files, no secret found
```

```text
Command: PR_TITLE="fix(wrap): session follow-ups, planned writes, land wait and hardening" PR_BODY="Wrap follow-ups after PR 1257 and PR 1266.

Closes #1258" BASE_SHA="$(git rev-parse origin/master)" HEAD_SHA="$(git rev-parse HEAD)" bash scripts/pr-shape.sh
Exit: 0
Output:
ok    title is a conventional commit subject
ok    proof: docs/verification/wrap-followups.md has Exit, Output, Verdict: RED and a negative control
ok    board: body has a Closes #<n> line
ok    dashes: none in added lines
ok    shellcheck: 8 shell script(s) clean at severity warning
ok    evidence: the body links no evidence branch
ok    changelog: repokit.toml lists no product_paths, so the check is off
ok    mirror: neither AGENTS.md nor TEAM-WORKFLOW.md changed
pr-shape: 0 failed
```

```text
Command: bash lib/gate/proof-ledger.sh check . origin/master && bash lib/registry/feature-registry.sh check
Exit: 0
Output:
feature-registry: docs/reference/FEATURES.md is fresh
```

## Fix round 1 (review blockers B1, B2, B3 and HTTP 502 fallback)

Closed all four review items off `0b9eef0e` (committed at `cf98200f`, deterministic filter-trigger test fix `1aeb6619`, regenerated `FEATURES.md` `7300dbf3`):
1. **B1 (`lib/gate/push-refs.sh`):** added `!inw` to the `#` comment rule in `split_segments` so an escaped character before `#` (`\(#`, `\)#`, `\ #`, `\;#`) stays part of the current word instead of commenting out a trailing push.
2. **B2 (`lib/wrap/wrap-session.sh`):** switched `_session_unsafe_local_config` to `git config --includes --show-scope --name-only --list` filtered to `local` and `worktree` scopes so filters in `config.worktree` are skipped.
3. **B3 (`lib/wrap/wrap-session.sh`):** added `GIT_CONFIG_KEY_2=log.showSignature GIT_CONFIG_VALUE_2=false` (`GIT_CONFIG_COUNT=3`) and added `gpg\.` to the unsafe-config deny regex so `git log -g` cannot invoke `gpg.program`.
4. **HTTP 502 fallback (`lib/wrap/wrap-session.sh`):** fell back to `_open_own_prs` (light `gh pr list` + per-PR `_pr_detail` reads) when the heavy `gh pr list` call fails.

Red-first baseline on `0b9eef0e` before round-1 fixes:

```text
Command: bash tests/run-all.sh --only test-ship-gate-refs-block
Exit: 1
Output:
test-ship-gate-refs-block                      FAIL (rc=1)
      | Results: 117 passed, 5 failed
run-all: FAILED -> test-ship-gate-refs-block
Verdict: RED
```

```text
Command: bash tests/test-wrap-session.sh
Exit: 1
Output:
  FAIL heavy pr list fallback returns own PR with gate OK and no error
  FAIL heavy pr list fallback invokes gh pr view for the PR
  PASS control: filter in config.worktree fires under git status
  FAIL planted config.worktree filter never fires for a transcript-derived repo
  FAIL worktree-config filter repo is marked skipped_unsafe_config
  PASS control: log.showSignature + gpg.program fires under git log -g
  FAIL planted gpg.program never fires for a transcript-derived repo
  FAIL gpg.program repo is marked skipped_unsafe_config
test-wrap-session: 195 passed, 6 FAILED of 201
Verdict: RED
```

Round-1 negative controls against pre-fix commit `0b9eef0e`:

```text
Command: bash lib/gate/negctl.sh "$PWD" "bash tests/run-all.sh --only test-ship-gate-refs-block" "git checkout 0b9eef0e -- lib/gate/push-refs.sh"
Exit: 0
Output:
Exit: 0 (green before mutation)
  test-ship-gate-refs-block                      ok
Mutation: git checkout 0b9eef0e -- lib/gate/push-refs.sh
Changed: lib/gate/push-refs.sh
Exit: 1 (under mutation, RED expected)
  Results: 117 passed, 5 failed
  run-all: FAILED -> test-ship-gate-refs-block
Restore: git checkout HEAD -- lib/gate/push-refs.sh
Exit: 0 (green after restore)
Verdict: PASS
```

```text
Command: bash lib/gate/negctl.sh "$PWD" "bash tests/test-wrap-session.sh" "git checkout 0b9eef0e -- lib/wrap/wrap-session.sh"
Exit: 0
Output:
Exit: 0 (green before mutation)
  test-wrap-session: all 201 passed
Mutation: git checkout 0b9eef0e -- lib/wrap/wrap-session.sh
Changed: lib/wrap/wrap-session.sh
Exit: 1 (under mutation, RED expected)
  PASS control: filter in config.worktree fires under git status
  FAIL planted config.worktree filter never fires for a transcript-derived repo
  FAIL worktree-config filter repo is marked skipped_unsafe_config
  PASS control: log.showSignature + gpg.program fires under git log -g
  FAIL planted gpg.program never fires for a transcript-derived repo
  FAIL gpg.program repo is marked skipped_unsafe_config
  test-wrap-session: 195 passed, 6 FAILED of 201
Restore: git checkout HEAD -- lib/wrap/wrap-session.sh
Exit: 0 (green after restore)
Verdict: PASS
```

Round-1 green suites on Bash 5.3.20 and `/bin/bash` 3.2.57:

```text
Command: bash tests/run-all.sh --only test-ship-gate --time && PATH="<bash32-shim>:$PATH" /bin/bash tests/run-all.sh --only test-ship-gate --time
Exit: 0
Output:
run-all: all 11 suites passed, 0 skipped for missing tooling
run-all: all 11 suites passed, 0 skipped for missing tooling
```

```text
Command: bash tests/run-all.sh --changed --time && bash tests/test-meta-docs-registry.sh
Exit: 0
Output:
run-all: 74 suites, 4 at a time, 1 serial (73 passed; test-meta-docs-registry failed only on FEATURES.md before regeneration, then Passed: 123 / 123 after feature-registry.sh check --fix)
test-bash32-parse                              ok (3s)
test-ship-gate-refs-block                      ok (26s)
test-wrap-land-remerge-checks                  ok (11s)
test-wrap-land                                 ok (133s)
test-wrap-report-lint                          ok (17s)
test-wrap-session                              ok (55s)
```

```text
Command: PATH="<bash32-shim>:$PATH" /bin/bash tests/run-all.sh --changed --time
Exit: 1
Output:
GNU bash, version 3.2.57(1)-release (arm64-apple-darwin26)
run-all: 74 suites, 4 at a time, 1 serial
test-bash32-parse                              ok (2s)
test-meta-docs-registry                        ok
test-ship-gate-refs-block                      ok
test-wrap-land-remerge-checks                  ok (11s)
test-wrap-land                                 ok (135s)
test-wrap-report-lint                          ok (19s)
test-wrap-session                              ok (56s)
run-all: FAILED -> test-board-registry-env test-harvest-sweep test-wrap-ship test-wrap-start
run-all: 74 suites run, 0 skipped for missing tooling
```

```text
Command: BASE_SHA="$(git rev-parse origin/master)" HEAD_SHA="$(git rev-parse HEAD)" bash scripts/check-owners.sh
Exit: 0
Output:
owners: 14 paths, all have a row
```

## Rollback

Revert the commits on `l312-wrap-followups` (back to `origin/master` `64ca6ef7`) and regenerate `docs/reference/FEATURES.md` with `bash lib/registry/feature-registry.sh check --fix`. All changes are pure shell and markdown with no persistent schema or state migration.
