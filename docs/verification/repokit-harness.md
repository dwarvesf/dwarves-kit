# Verification: Repokit multi-contributor harness

Adopted the Repokit harness into `dwarvesf/dwarves-kit` on branch `chore/repokit-harness`: added `repokit.toml` (with 7 documented waivers for `team-private` controls that do not fit a public open-source bash/CLI repo), `docs/team/TEAM-WORKFLOW.md`, `docs/team/OWNERS.md`, `docs/team/release.md`, `docs/product/DIRECTION.md`, `docs/product/design/guideline.md`, `.github/pull_request_template.md`, `.github/ISSUE_TEMPLATE/task.yml`, `.github/workflows/repokit.yml`, `.githooks/{pre-commit,pre-push}`, `.claude/settings.json`, `.cursor/rules/repokit.mdc`, harness scripts under `scripts/`, a contributor dev-flow section in `CONTRIBUTING.md`, and a compact `## Contributor harness` section plus door table in `AGENTS.md` (6,948 bytes, under 7 KB). Left `.github/workflows/test.yml`, `hooks/`, and `lib/gate/` untouched.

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

## Not proven

- Live GitHub Actions execution of `.github/workflows/repokit.yml` on a pull request (branch is local-only and not pushed).
- `scripts/pr-merge.sh` against a live GitHub PR (no PR opened yet).

## Rollback

Revert the commits on `chore/repokit-harness` (`git revert --no-edit <sha>` or drop the unmerged branch `git branch -D chore/repokit-harness`). If a local clone enabled git hooks via `bash scripts/doctor.sh --fix`, unset them with `git config --unset core.hooksPath`. No live services, external configs, `hooks/`, `lib/gate/`, or `.github/workflows/test.yml` were modified.
