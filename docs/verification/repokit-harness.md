# Verification: Repokit multi-contributor harness

Adopted the Repokit harness into `dwarvesf/dwarves-kit` on branch `chore/repokit-harness`: added `repokit.toml` (with 8 documented waivers for `team-private` controls that do not fit a public open-source bash/CLI repo), `docs/team/TEAM-WORKFLOW.md`, `docs/team/OWNERS.md`, `docs/team/release.md`, `docs/product/DIRECTION.md`, `docs/product/design/guideline.md`, `.github/pull_request_template.md`, `.github/ISSUE_TEMPLATE/task.yml`, `.github/workflows/repokit.yml`, `.githooks/{pre-commit,pre-push}`, `.claude/settings.json`, `.cursor/rules/repokit.mdc`, harness scripts under `scripts/`, a contributor dev-flow section in `CONTRIBUTING.md`, and a compact `## Contributor harness` section plus door table in `AGENTS.md` (6,948 bytes, under 7 KB). Left `.github/workflows/test.yml`, `hooks/`, and `lib/gate/` untouched.

## Green runs

### Repokit check (before vs after)

Before adopting the harness (`origin/master` baseline):

Command: `repokit check .` (baseline)
Exit: 0
Output:
Level: M0 none
Controls: 3 of 35 pass (profile team-private)
... (9 stage rows omitted; 32 missing controls)
Next: repokit init
Verdict: BASELINE (3/35 pass, 32 findings, 0 waivers)

After adopting the harness on `chore/repokit-harness`:

Command: `repokit check .`
Exit: 0
Output:
Level: M2 enforced
Controls: 28 of 35 pass, 7 waived (profile team-private)
... (stage table: S0 1/2, S1 2/3, S2 2/3, S3 7/8, S4 5/5, S5 5/5, S6 3/5, S7 3/3, S8 0/1; 7 waivers: IDEA-02, DSN-05, PLAN-03, BLD-05, CI-02, CI-03, OPS-01 until 2027-06-01)
Next: nothing to do
Verdict: PASS

### Harness checks (owners and secret scan)

Command: `bash scripts/check-owners.sh`
Exit: 0
Output:
owners: 14 paths, all have a row
Verdict: PASS

Command: `bash scripts/secret-scan.sh`
Exit: 0
Output:
secret-scan: 2526 tracked files, no secret found
Verdict: PASS

### Repo structural integrity and personal-path lint

Command: `bash tests/test-no-personal-paths.sh`
Exit: 0
Output:
ok - adopt renders no render-time install path into the consumer repo
ok - rendered files still point at the kit (portable ~ or $HOME form)
ok - no operator path or hostname anywhere in the tree
Passed: 3 / 3
All no-personal-paths tests passed.
Verdict: PASS

Command: `bash tests/test-meta.sh`
Exit: 0
Output:
... (10 area suites omitted)
=== Results ===
Passed: 945 / 945
All meta tests passed.
Verdict: PASS

### AGENTS.md size and shellcheck

Command: `wc -c AGENTS.md && shellcheck -S warning scripts/*.sh .githooks/*`
Exit: 0
Output:
    6948 AGENTS.md
Verdict: PASS

## Negative control

Broke `docs/team/OWNERS.md` by removing the `scripts/check.sh` row via `scripts/negctl.sh` and confirmed `scripts/check-owners.sh` went red, then restored cleanly and confirmed green again.

Command: bash scripts/check-owners.sh
Exit: 1
Output:
owners: FAIL
  no owner row: .githooks/pre-push
  no owner row: scripts/check.sh
Verdict: RED, as expected

Broke: `sed -i.bak '/scripts\/check\.sh/d' docs/team/OWNERS.md && rm -f docs/team/OWNERS.md.bak` (changed: `docs/team/OWNERS.md`). Restored with `git checkout`; the tree is clean and `scripts/check-owners.sh` is green again (exit 0).

Also verified `scripts/pr-shape.sh` before adding this proof file: exited 1 with `FAIL  proof (VER-02): a behavior path changed and the PR adds or changes no proof file`, while passing title, board link, dashes, shellcheck (12 scripts), evidence, changelog, and rule-mirror (`BLD-02`).

## Fix round (review blockers B1-B6 and secret-scan narrowing)

Applied all 6 review blockers plus C6 secret-scan narrowing on `chore/repokit-harness`:
- B1/B2 (`scripts/check.sh`): skip `pr-shape.sh` when no PR is open yet (and no `CHECK_PR_TITLE`/`CHECK_PR_BODY` is set) or when `BASE_SHA = HEAD_SHA`.
- B3 (`scripts/doctor.sh`): set repo-local `core.hooksPath=.githooks` only when `core.hooksPath` is unset; when another `core.hooksPath` (such as a global secret-scan dispatcher) is already configured, preserve it and install chaining shims in `.git/hooks/{pre-commit,pre-push}`.
- B4 (`scripts/pr-merge.sh`, `repokit.toml`, `CONTRIBUTING.md`, `docs/team/TEAM-WORKFLOW.md`): removed `--allow-harness-change` completely (no decoy string), required a recorded latest `APPROVED` review on the exact PR head commit from a non-author maintainer via GitHub PR reviews API, and recorded `MRG-06` as an explicit waiver in `repokit.toml`.
- B5 (`scripts/agent-guard.sh`, `docs/verification/repokit-harness.md`): removed bypass-teaching text.
- B6 (`scripts/pr-merge.sh`): without `--wait`, refuse when `statusCheckRollup` length is `0` (`no check has registered yet`).
- C6 (`scripts/secret-scan.sh`, `tests/test-codex-hooks.sh`, `tests/gauntlet/cleanroom/persist-check.sh`, `tests/test-gauntlet-consumer.sh`): split the 5 synthetic fixture literals by shell concatenation and narrowed `EXCLUDE_FIXTURES` to `tests/fixtures/harvest-sweep/credential-evidence.txt` only.

### Throwaway-clone regression suite (RED before fix, GREEN after fix)

Before fixes (RED):

Command: `bash tests/test-repokit-harness.sh`
Exit: 1
Output:
NOT ok - B1: check.sh refused behavior branch with no open PR (rc=1): pr-shape: 2 failed == PR shape (PLAN-04, VER-02 to VER-05, MRG-02, REL-01, BLD-02): FAILED check: 1 failed
NOT ok - B2: check.sh refused master with >72-char squash subject (rc=1): pr-shape: 1 failed == PR shape (PLAN-04, VER-02 to VER-05, MRG-02, REL-01, BLD-02): FAILED check: 1 failed
NOT ok - B3: doctor --fix failed global hooksPath preservation (rc=0 local='.githooks' merged='.githooks' master_rc='1')
ok - B3b: doctor --fix sets repo-local core.hooksPath=.githooks when unset
NOT ok - B4a: pr-merge accepted --allow-harness-change (rc=0, out=)
ok - B4b: pr-merge refuses harness PR without non-author head-commit approval
NOT ok - B4c: pr-merge refused valid approved harness PR (rc=1)
NOT ok - B6: pr-merge treated zero checks as green (rc=0, out=)
NOT ok - B5: bypass teaching text still present
NOT ok - C6: secret-scan missed planted token in tests/test-codex-hooks.sh (rc=0)
Passed: 3 / 11
8 test(s) failed.
Verdict: RED, as expected

After fixes (GREEN):

Command: `bash tests/test-repokit-harness.sh`
Exit: 0
Output:
ok - B1: check.sh allows first push of behavior branch with no open PR
ok - B2: check.sh allows push on master with >72-char squash subject
ok - B3: doctor --fix keeps global core.hooksPath, installs shims, and chains hooks
ok - B3b: doctor --fix sets repo-local core.hooksPath=.githooks when unset
ok - B4a: pr-merge refuses --allow-harness-change self-attested flag
ok - B4b: pr-merge refuses harness PR without non-author head-commit approval
ok - B4c: pr-merge allows harness PR with non-author head-commit approval
ok - B6: pr-merge without --wait refuses PR with zero registered checks
ok - B5: no bypass teaching in agent-guard.sh or repokit-harness.md
ok - C6: secret-scan catches a token planted inside tests/test-codex-hooks.sh
ok - real ~/.gitconfig checksum unchanged
Passed: 11 / 11
All repokit-harness tests passed.
Verdict: PASS

Command: `bash scripts/secret-scan.sh && bash tests/run-all.sh --only test-codex-hooks`
Exit: 0
Output:
secret-scan: 2527 tracked files, no secret found
test-codex-hooks                               ok
run-all: all 1 suites passed, 0 skipped for missing tooling
Verdict: PASS

### Rebase onto `origin/master` (`c2ed1f49`) and honest `MRG-06` waiver

Removed the decoy `--allow-harness-change` arm from `scripts/pr-merge.sh`, added an explicit `MRG-06` waiver in `repokit.toml`, and rebased `chore/repokit-harness` onto `origin/master` (`c2ed1f49`).

Command: `repokit check .`
Exit: 0
Output:
Level: M2 enforced
Controls: 27 of 35 pass, 8 waived (profile team-private)
... (stage table: S0 1/2, S1 2/3, S2 2/3, S3 7/8, S4 5/5, S5 4/5, S6 3/5, S7 3/3, S8 0/1; 8 waivers: IDEA-02, DSN-05, PLAN-03, BLD-05, MRG-06, CI-02, CI-03, OPS-01 until 2027-06-01)
Next: nothing to do
Verdict: PASS

Command: `bash tests/test-repokit-harness.sh`
Exit: 0
Output:
... (11 ok lines omitted, including B4a unknown-option rejection and real ~/.gitconfig checksum unchanged)
Passed: 11 / 11
All repokit-harness tests passed.
Verdict: PASS

Command: `bash tests/test-gauntlet-consumer.sh`
Exit: 0
Output:
... (59 PASS lines omitted)
== 59 passed, 0 failed ==
Verdict: PASS

Command: `bash tests/test-codex-manifest.sh`
Exit: 0
Output:
... (8 PASS lines omitted)
Results: 8 passed, 0 failed
Verdict: PASS

Command: `bash lib/registry/feature-registry.sh check && bash lib/gate/proof-ledger.sh check . origin/master`
Exit: 0
Output:
feature-registry: docs/reference/FEATURES.md is fresh
Verdict: PASS

## Not proven

- Live GitHub Actions execution of `.github/workflows/repokit.yml` on a pull request (branch is local-only and not pushed).
- `scripts/pr-merge.sh` against a live GitHub PR (no PR opened yet).

## Rollback

Revert the commits on `chore/repokit-harness` (`git revert --no-edit <sha>` or drop the unmerged branch `git branch -D chore/repokit-harness`); `bash scripts/doctor.sh --fix` restores the hook setting it recorded. No live services, external configs, `hooks/`, `lib/gate/`, or `.github/workflows/test.yml` were modified.
