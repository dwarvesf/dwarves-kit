# Owners

## Rule

- Every script, git hook, and workflow has one owner (CI-05).
- An owner is a GitHub login or team (`@login`) or a named agent with a human sponsor.
- The owner keeps it working, reviews changes to it, and retires it when no longer needed.
- A PR that adds a script, git hook, or workflow adds its row here in the same PR.
- `bash scripts/check-owners.sh` fails CI when any tracked file under `scripts/`, `.githooks/`, or `.github/workflows/` has no row or an empty owner.

## Scripts

| Path | What it does | Owner | Sponsor |
|---|---|---|---|
| `scripts/agent-guard.sh` | Claude Code hook: block a bare gh pr merge, a push to default branch, and a commit on default branch | @consolelabs | |
| `scripts/agent-lessons.sh` | Print the lesson index `.claude/memory/MEMORY.md` at session start | @consolelabs | |
| `scripts/check-owners.sh` | Fail when any tracked script, git hook, or workflow has no owner row | @consolelabs | |
| `scripts/check.sh` | Local pre-push check: owners, secret scan, PR shape, and fast kit integrity tests | @consolelabs | |
| `scripts/doctor.sh` | Check git, bash, gh, `.githooks/` path, and hook exec bits; `--fix` enables git hooks | @consolelabs | |
| `scripts/negctl.sh` | Negative control runner: green, mutate, require red, restore, require green; prints proof block | @consolelabs | |
| `scripts/pr-merge.sh` | Merge guard: squash-merge only green, non-draft, conflict-free PRs with MRG-04 and MRG-06 checks | @consolelabs | |
| `scripts/pr-shape.sh` | PR shape check: title, proof, issue link, dashes, shellcheck, evidence links, changelog, rule mirror | @consolelabs | |
| `scripts/release-notes.sh` | Print release notes for one CHANGELOG.md section from tagged lines | @consolelabs | |
| `scripts/secret-scan.sh` | Grep scanner over tracked files for leaked keys, tokens, or secret files | @consolelabs | |

## Git hooks

| Path | What it does | Owner | Sponsor |
|---|---|---|---|
| `.githooks/pre-commit` | Refuse a commit on the default branch | @consolelabs | |
| `.githooks/pre-push` | Run `scripts/check.sh` before a push leaves the machine | @consolelabs | |

## Workflows

| Path | What it does | Owner | Sponsor |
|---|---|---|---|
| `.github/workflows/repokit.yml` | Runs pr-shape, owners check, and secret-scan on every PR using base-branch scripts on ubuntu-latest | @consolelabs | |
| `.github/workflows/test.yml` | Runs diff-scoped `tests/run-all.sh --changed` on PRs (falling back to 5 shards above 80 suites) and the full 5-shard matrix on push to `master`, `v*` tags, and manual dispatch | @consolelabs | |
