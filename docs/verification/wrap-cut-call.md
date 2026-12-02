# Verification: wrap-cut-call

Headless shell library and command-file change (`feat-wrap-cut-call`, off `origin/master` at `e75b5b2d`): no visible surface.

An A/B replay of `/kit:wrap` (ops-toolkit `experiments/wrap-ab-replay/`) found the new command worse than the old one on 2 of 6 sessions: B4 stated a stale PR state, and P3 printed `Needs you: NOTHING` while the owner still had an action. It also counted 127 lead calls over 6 wraps, against a target of 10 per wrap. This change gives `wrap session` the flags that let `commands/wrap.md` run one gather call, and adds a needs-you check.

## What changed

1. `lib/wrap/wrap-session.sh`, on the gather (not `--writers`):
   - `--prs owner/name#n,...` (also `https://github.com/owner/name/pull/n`, repeatable) resolves every ref in ONE `gh api graphql` call: state, merged, mergedAt, merge commit, head branch, base, draft, author. Refs are validated before they enter the query text. A ref GitHub cannot resolve stays a row with GitHub's error; no ref is dropped. A non-ok `gh` makes no call and marks each row.
   - `--summary` prints the gather as one fact per line (`--text` means the same on the gather). Sweep keep rows collapse to a count.
   - `--mark-dir <dir>` (with `--since`, `--self`) runs step 0's writer check and mark per repo inside the gather, writing `<dir>/writers-<repo-key>.json`.
2. `commands/wrap.md`: one `session recall --replies` digest, one gather, then the report. It names the calls the gather replaces, finds handed-off PRs with one live `gh pr list --search`, re-gathers only after a write, and walks the digest for owner actions before `Needs you` may say `NOTHING`.

## Green runs

```text
Command: bash tests/test-wrap-session.sh
Exit: 0
Output:
=== --prs: every named PR, one batched GraphQL call, live state ===
  PASS a gather with --prs exits 0 even when gh exits 1 on a partial error
  PASS four distinct refs across two repos cost exactly one GraphQL call
  PASS an open PR reads OPEN, never a cached merged state
  PASS an unresolvable PR stays a row with GitHub's error
=== --summary: one compact view of the same gather ===
  PASS a named merged PR prints its live state and merge commit
  PASS an own open PR prints pending and failed counts
=== --mark-dir: step 0's writer check rides the gather ===
  PASS the written mark passes the later --check-mark
  PASS foreign activity shows in the summary
test-wrap-session: all 122 passed
Verdict: PASS
```

```text
Command: for t in test-meta-spec-depth test-wrap-report-lint test-wrap-cli test-wrap-start test-wrap-land test-wrap-ship test-wrap-rebase test-wrap-deploy test-meta-docs-registry test-ship-gate-impl-notes test-ship-pr-body-verified test-gate-validate-round; do bash tests/$t.sh; done
Exit: 0
Output:
test-meta-spec-depth: All meta tests passed.
test-wrap-report-lint: all 159 passed
test-wrap-cli: all 106 passed
test-wrap-start: all 143 passed
test-wrap-land: all 889 passed
test-wrap-ship: all 120 passed
test-wrap-rebase: all 104 passed
test-wrap-deploy: all 176 passed
test-meta-docs-registry: Passed 123 / 123
test-ship-gate-impl-notes: PASS=19 FAIL=0
test-ship-pr-body-verified: 7/7 passed
test-gate-validate-round: 202/202 pass, 0 fail
Verdict: PASS (every suite that reads commands/wrap.md)
```

```text
Command: shellcheck -s bash -x lib/wrap/wrap-session.sh
Exit: 0
Output:
(no findings)
Verdict: PASS
```

## Negative control

```text
Command: bash scripts/negctl.sh "bash tests/test-wrap-session.sh" "git show origin/master:lib/wrap/wrap-session.sh >| lib/wrap/wrap-session.sh"
Exit: 1
Output:
  FAIL --text on the gather is the summary view
  PASS --json with --summary is refused
=== --mark-dir: step 0's writer check rides the gather ===
  FAIL a gather with --mark-dir exits 0
  FAIL the mark file is written under a slash-free repo key
  FAIL the repo row carries the writer facts and the mark path
  FAIL the written mark passes the later --check-mark
  FAIL foreign activity shows in the summary
  FAIL the foreign worktree is named
  FAIL the header counts repos with foreign activity
  FAIL --mark on the gather is refused (it belongs to --writers)
  PASS --prs on --writers is refused

test-wrap-session: 78 passed, 44 FAILED of 122
Verdict: RED, as expected
```

The 11 new cases that pass on master are refusals (master refuses the unknown flags with exit 64 too) and two `chk_no` lines.

## Not proven locally

- The full suite (`bash tests/run-all.sh`) did not run: the host was loaded, so only the suites that read the touched files ran. CI is the second opinion.
- `wrap.sh` usage and `docs/reference/wrap.md` do not yet name the new flags: another session holds those files.

## Rollback

Revert the commit. The new flags are additive; `--json` output only gains `named_prs` and two summary counts.
