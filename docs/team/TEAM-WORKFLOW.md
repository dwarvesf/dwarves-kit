# Team workflow

How contributors and coding agents ship changes to `dwarvesf/dwarves-kit` while staying in sync. This page gives the reasons and the contributor dev-flow. The rules themselves live in [`AGENTS.md`](../../AGENTS.md), one home for people and agents alike. Each rule there cites a Repokit control ID; this page cites the same IDs and never restates a rule.

## Why

- Contributors build on branches with coding agents or by hand; work starts from an issue, not a meeting.
- A machine checks the shape of every pull request so reviewers focus on design and correctness instead of formatting and missing proof.
- Reversible changes move fast when checks are green; one-way doors require an explicit second maintainer's approval.

## Contributor dev-flow

```
 issue (Goal / Done when / Scope) --> branch off master --> build + proof --> check.sh --> PR --> pr-merge.sh
```

1. **One-time clone setup:** run `bash scripts/doctor.sh --fix` to verify `git`, `bash`, and `gh` and activate `.githooks/` (`pre-commit` blocks commits on `master`; `pre-push` runs `scripts/check.sh`).
2. **Take an issue:** pick or open an issue using `.github/ISSUE_TEMPLATE/task.yml` so Goal, Done when, and Scope are explicit.
3. **Branch from `master`:** `git switch -c <type>/<short-slug> origin/master`. Never commit or push directly to `master`.
4. **Implement and verify locally:** run `bash tests/run-all.sh` for diff-scoped test suites, add a proof file at `docs/verification/<slug>.md` with a negative control (`bash scripts/negctl.sh "<test>" "<mutation>"`) for any behavior change, then run `bash scripts/check.sh`.
5. **Open the PR:** use `.github/pull_request_template.md`, a conventional title (`<type>(<scope>): <subject>`, 72 chars max), and `Closes #<n>` (or `no-board-row: <reason, 10+ chars>`).
6. **Merge safely:** maintainers merge via `bash scripts/pr-merge.sh --wait <number>`. Harness edits (`scripts/`, `.github/`, `.githooks/`, or `.claude/`) need a second maintainer's approval of the head commit, and changes matching `door_paths` in `repokit.toml` require a second maintainer's approval.

## Why each rule exists

| Rule | Why |
|---|---|
| Direction and design (IDEA-01, DSN-01, DSN-02) | Contributors and agents read `docs/product/DIRECTION.md`, `docs/SYSTEM-DESIGN.md`, and `docs/product/design/guideline.md` before changing behavior or terminal panes. |
| Issue form and PR link (PLAN-01, PLAN-04) | A structured issue defines Goal, Done when, and Scope; linking it in the PR keeps the public tracker accurate. |
| One home for rules and mirror (BLD-01, BLD-02) | `AGENTS.md` holds the operating rules and this page holds the rationale; `pr-shape` fails a PR if their cited rule IDs drift apart. |
| No commit or push on default branch, no bare merge (BLD-03) | Direct commits to `master` and bare merges skip review and checks; `.claude/settings.json` (`scripts/agent-guard.sh`) stops them at command time. |
| Lessons at session start (BLD-04) | `.claude/memory/MEMORY.md` prevents repeating paid-for mistakes; `scripts/agent-lessons.sh` surfaces the index at session start. |
| Secret scanning (BLD-06) | `scripts/secret-scan.sh` runs in CI and locally to catch leaked keys or tokens before merge. |
| Git hooks and doctor (BLD-07) | `.githooks/pre-commit` and `.githooks/pre-push` protect every contributor and agent runtime; `scripts/doctor.sh --fix` enables them per clone. |
| Shared rules for Cursor (BLD-08) | `.cursor/rules/repokit.mdc` is rendered from `AGENTS.md` with a hash marker so Cursor stays in sync with one source. |
| Local pre-push check (VER-01) | `scripts/check.sh` runs owners, secret-scan, PR shape, and fast repo lints locally before CI sees the branch. |
| Proof, negative control, evidence, and marker (VER-02, VER-03, VER-04, VER-05) | Behavior changes ship a re-runnable proof in `docs/verification/<slug>.md` with a red negative control (`Verdict: RED`), keep screenshots in the PR rather than an evidence branch, and require a real 10+ character reason for `no-proof:`. |
| PR template and conventional title (MRG-01, MRG-02) | Consistent sections (What, Demo, Proof, Bookkeeping) and conventional titles keep reviews fast and commit history readable. |
| Merge guard, one-way doors, and harness guard (MRG-03, MRG-04, MRG-06) | `scripts/pr-merge.sh` refuses drafts, zero or failing/pending checks, conflicts, unapproved `door_paths` edits, and harness edits without a second maintainer's approval of the head commit. |
| PR shape CI and script ownership (CI-01, CI-05) | `.github/workflows/repokit.yml` runs base-branch scripts on `pull_request_target` without executing PR code, and `scripts/check-owners.sh` ensures every script, hook, and workflow has an owner in `docs/team/OWNERS.md`. |
| Changelog and release channel (REL-01, REL-02, REL-04) | Release tooling (`scripts/release-notes.sh`, `pr-shape` changelog support) and `docs/team/release.md` keep releases documented and repeatable. |

## One-way doors

Reversible work merges once checks are green. Changes to hard-to-undo paths (listed in the door table in `AGENTS.md` and `door_paths` in `repokit.toml`) require a second maintainer's recorded approval (`One-way door: <door>. Second yes: #<github-login>`) before `scripts/pr-merge.sh` allows the merge.
