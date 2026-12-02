# Verification: wrap-cut-call

Headless shell library and command-file change (`feat-wrap-cut-call`, off `origin/master` at `e75b5b2d`): no visible surface.

An A/B replay of `/kit:wrap` (ops-toolkit `experiments/wrap-ab-replay/`) found the new command worse than the old one on 2 of 6 sessions: B4 stated a stale PR state, and P3 printed `Needs you: NOTHING` while the owner still had an action. It also counted 127 lead calls over 6 wraps, against a target of 10 per wrap. This change lets `commands/wrap.md` run one gather call and adds a needs-you check.

## What changed

1. `lib/wrap/wrap-session.sh`, on the gather (not `--writers`):
   - `--prs owner/name#n,...` (also `https://github.com/owner/name/pull/n`, repeatable) resolves every ref in ONE `gh api graphql` call: state, merged, mergedAt, merge commit and its check state, head branch, base, draft, author. Refs are validated before they enter the query text. A ref GitHub cannot resolve stays a row with GitHub's error. A non-ok `gh` makes no call and marks each row.
   - `--transcript <jsonl>` reads the lead and subagent transcripts in the script: the start epoch (first timestamp), every GitHub PR URL tagged `acted` (a PR-writing command named it) or `mentioned`, and the main checkout of every repo the session worked in. Those repos run with `core.fsmonitor` and `core.hooksPath` neutralized through git's env config, and only when the current user owns them.
   - `--summary` prints the gather as one fact per line (`--text` means the same on the gather). Sweep keep rows collapse to a count.
   - `--mark-dir <dir>` (with `--since`, `--self`) runs step 0's writer check and mark per repo inside the gather.
2. `commands/wrap.md`: one `session recall --replies` digest, one gather with a foreground read-only miner beside it, then the report. It names the calls the gather replaces, finds handed-off PRs with one live `gh pr list --search`, credits only `acted` or miner-confirmed PRs in `Shipped`, re-gathers only after a write, and walks the digest and the miner's list for owner actions before `Needs you` may say `NOTHING`.

## Green runs

```text
Command: bash tests/test-wrap-session.sh
Exit: 0
Output:
=== --prs: every named PR, one batched GraphQL call, live state ===
  PASS four distinct refs across two repos cost exactly one GraphQL call
  PASS an open PR reads OPEN, never a cached merged state
  PASS an unresolvable PR stays a row with GitHub's error
=== --summary: one compact view of the same gather ===
  PASS a named merged PR prints its live state and merge commit
=== --mark-dir: step 0's writer check rides the gather ===
  PASS the written mark passes the later --check-mark
=== --transcript: the script reads repos, PR URLs and the opening epoch ===
  PASS a cwd, an Edit path and a removed worktree all resolve to one main checkout
  PASS a PR a create or merge command names is acted, a quoted URL only mentioned
  PASS control: a planted core.fsmonitor fires on a plain gather
  PASS a planted core.fsmonitor never fires for a transcript-named repo
test-wrap-session: all 134 passed
Verdict: PASS
```

```text
Command: for t in test-meta-spec-depth test-wrap-report-lint test-wrap-cli test-wrap-start test-wrap-ship test-wrap-deploy test-meta-docs-registry test-gate-validate-round test-ship-pr-body-verified test-wrap-rebase test-session-recall test-shared-lookups; do bash tests/$t.sh; done
Exit: 0
Output:
test-meta-spec-depth: All meta tests passed.
test-wrap-report-lint: all 159 passed
test-wrap-cli: all 106 passed
test-wrap-start: all 143 passed
test-wrap-ship: all 120 passed
test-wrap-deploy: all 176 passed
test-meta-docs-registry: Passed 123 / 123
test-gate-validate-round: 202/202 pass, 0 fail
test-ship-pr-body-verified: 7/7 passed
test-wrap-rebase: all 104 passed
PASS: session-recall
test-shared-lookups: all 15 passed
Verdict: PASS (every suite that reads commands/wrap.md, plus the two CI named)
```

```text
Command: shellcheck -S warning lib/wrap/wrap-session.sh tests/test-wrap-session.sh tests/test-shared-lookups.sh
Exit: 0
Output:
(no findings)
Verdict: PASS
```

CI on PR #1257 at `0ff28157`: test (ubuntu-latest, fast), test (macos-latest, fast), test (summary), pr-shape, owners, plan, secret-scan all pass.

## Negative control

```text
Command: bash scripts/negctl.sh "bash tests/test-wrap-session.sh" "git show origin/master:lib/wrap/wrap-session.sh >| lib/wrap/wrap-session.sh"
Exit: 1
Output:
  FAIL an explicit --since wins and a named repo is not gathered twice
  FAIL the summary names the transcript facts
  PASS a missing transcript file is refused

test-wrap-session: 81 passed, 53 FAILED of 134
Verdict: RED, as expected
```

The new cases that pass on master are refusals (master refuses the unknown flags with exit 64 too), `chk_no` lines, and the fsmonitor control.

## Replay (ops-toolkit harness, NEW arm only)

Harness: ops-toolkit `experiments/wrap-ab-replay/` at `origin/main` `1e72f1ea`, copied to a scratch dir with the OLD streams, reports and A/B key. Deltas, NEW arm only: the kit root points at a `git archive` snapshot of the tested commit (`WRAP_AB_KIT`), the command file is that commit's `commands/wrap.md`, and a NEW-only driver keeps the same stops (rate-limit event not `allowed`, seven-day at or above 0.70, cap 700k output tokens, 2 runs at a time under `nice -n 10`). Facts sheets were rebuilt and all six pairs re-judged with the same judge prompt, model and key.

Four rounds ran; each fixed what the last one showed. Scored round: `43a3cecb`; the one later commit only adds a shellcheck directive to a test.

| Round | Commit | What it changed | Rule 1 (NEW at least OLD) | Lead calls median | Wall s median |
|---|---|---|---|---|---|
| 1 | `323baebb` | `--prs`, `--summary`, `--mark-dir` | not judged | 15.5 | 105 |
| 2 | `2d845291` | `--transcript` (repos, PRs, start epoch); miner made optional | 1 of 6 | 6.5 | 109.5 |
| 3 | `11d87a91` | acted/mentioned PR tags; miner back beside the gather | 3 of 6 | 14.5 | 232 |
| 4 | `43a3cecb` | foreground miner, tighter needs-you, no lint-source reads | 5 of 6 | 10.5 | 237.5 |

| Session | OLD rows | OLD | NEW rows | NEW | Lead calls OLD / prior NEW / now | Wall s OLD / now |
|---|---|---|---|---|---|---|
| W2 | 2 1 2 2 1 1 | 9 | 2 1 2 2 1 2 | 10 | 29 / 22 / 7 | 309 / 224 |
| W3 | 2 2 2 1 1 1 | 9 | 2 2 1 2 1 2 | 10 | 40 / 28 / 16 | 366 / 226 |
| B1 | 1 1 1 2 0 2 | 7 | 2 2 2 2 1 1 | 10 | 36 / 28 / 11 | 385 / 249 |
| B4 | 2 2 2 1 1 2 | 10 | 1 2 2 2 1 2 | 10 | 20 / 14 / 10 | 269 / 254 |
| P2 | 2 1 1 1 1 1 | 7 | 2 2 2 2 2 2 | 12 | 32 / 11 / 11 | 308 / 185 |
| P3 | 2 2 1 2 2 2 | 11 | 2 2 2 2 1 1 | 10 | 21 / 24 / 9 | 482 / 389 |

```text
Command: python3 -I harness/score.py .
Exit: 0
Output:
new_at_least_old 5, row_drops [], rule1 true, rule2 true, rule3 true, pass true
medians old: tool_calls_total 84, tool_calls_lead 30.5, wall_s 337.5, output_tokens 33310
medians new: tool_calls_total 37, tool_calls_lead 10.5, wall_s 237.5, output_tokens 21461
Verdict: PASS on the pre-registered rule; lead calls median 10.5 misses the 10 target by 0.5
```

Lead calls by kind, scored round: `precedent find` (step 7b, frozen) is 3 to 7 per session; every other lead call has a median of 6.5.

Stops and writes: every `rate_limit_event` `allowed`, seven-day 0.46 to 0.48. A stream audit found no write-shaped command; the hits were text inside `jq` filters and `precedent find` queries. Repo digests before and after each round moved only from concurrent sessions on the host (a `pull --rebase`, board-mirror scratch files, a `main` advance) and this branch's own commits. The raw scores, metrics, digests and harness deltas are in ops-toolkit PR #6521 (`experiments/wrap-ab-replay/results/rerun-new-43a3cecb/`).

Against the merged OLD totals (judged before this work), round 4 NEW also holds 5 of 6 with no 2-point row drop. Judge noise is large: the same OLD report scored 11, 9 and 7 for P2 across rounds. The command was tuned over four rounds on these six sessions. Commit `6c9a0cfc` (self-wrap and read-only-repo wording) came after the scored round and is not re-scored.

## Review fixes (after `37b3ac23`)

A fresh read-only review found one HIGH and five MEDIUM defects. Each fix has a test that fails on `37b3ac23`. None of these fixes was re-scored on the replay.

| Finding | Fix | Red on `37b3ac23` |
|---|---|---|
| HIGH: the `cd` / `git -C` scan indexed a string, so no such target was gathered | take each capture's first group | `a git -C target with no other mention is a gathered repo`, `a cd target ...` |
| A truncated transcript line stopped the read silently | parse line by line; count `skipped_lines` | `a truncated line is counted, not silent`, plus the repo and the acted PR after it |
| A bare `NOTHING` passed with no walk named | `## Wrap:` reports need `NOTHING (walked: ...)`; the lint refuses a bare or count-free one | `a bare NOTHING in a wrap report fails the lint`, `a walk with no count fails the lint` |
| A URL-less `gh pr merge` got no live read | resolve by number against its cwd's origin, or by its record's branch | `a bare-number merge resolves ...`, `a branch-only merge resolves ...`, `both URL-less merges are read live ...` |
| `--mark-dir` could sit in a gathered repo or `$HOME` | refuse `$HOME` and any path inside a git work tree | `a --mark-dir inside a gathered repo is refused`, `... equal to $HOME is refused` |
| An empty `--mark-dir` skipped step 0 silently | refuse it with exit 64 | `an empty --mark-dir is refused, so step 0 never silently skips` |

```text
Command: git show 37b3ac23:lib/wrap/wrap-session.sh > lib/wrap/wrap-session.sh; git show 37b3ac23:lib/wrap/report-lint.sh > lib/wrap/report-lint.sh; bash tests/test-wrap-session.sh; bash tests/test-wrap-report-lint.sh  (in a git archive copy of HEAD)
Exit: 1
Output:
test-wrap-session: 133 passed, 16 FAILED of 149
test-wrap-report-lint: 161 passed, 3 FAILED of 164
Verdict: RED, as expected
```

```text
Command: bash tests/test-wrap-session.sh; bash tests/test-wrap-report-lint.sh; bash tests/test-harvest-sweep.sh; bash tests/test-shared-lookups.sh
Exit: 0
Output:
test-wrap-session: all 149 passed
test-wrap-report-lint: all 164 passed
All harvest sweep tests passed.
test-shared-lookups: all 15 passed
Verdict: PASS
```

The LOW findings (7 to 12) are not fixed here.

### Re-review fix (after `16bcaf5b`)

A relative `cd` or `git -C` target (`cd sub && gh pr merge 5`) resolved against the wrap's own working directory. It could credit an unrelated repo's PR and miss the session's own PR. Targets are now joined onto the transcript record's cwd, and only a `cd` before the `gh pr` call counts. A merge whose directory lands in no git repo with a GitHub origin goes to `transcript.unresolved_merges` and the summary; it is never credited.

```text
Command: git show 16bcaf5b:lib/wrap/wrap-session.sh > lib/wrap/wrap-session.sh; bash tests/test-wrap-session.sh  (in a git archive copy of HEAD)
Exit: 1
Output:
  FAIL the summary names the transcript facts
  FAIL a relative cd merge credits the record's repo
  FAIL a relative cd merge never credits the wrap's own repo
  FAIL a merge whose cd lands in no repo is reported unresolved, not credited
test-wrap-session: 148 passed, 4 FAILED of 152
Verdict: RED, as expected
```

```text
Command: bash tests/test-wrap-session.sh
Exit: 0
Output:
test-wrap-session: all 152 passed
Verdict: PASS
```

### Holdout fixes (after `796ac429`)

A holdout on 4 fresh sessions found two kinds of loss: the reports were long and dense, and they had wrong specifics (counts, a PR's purpose, who acted). These fixes come from those two categories only. No holdout or replay session was opened, and nothing was re-scored.

- `commands/wrap.md`: a one-line `**Result:**` card comes first. The report is at most 40 non-blank lines, with one fact per bullet and no fact told twice. Every count, PR number, PR purpose and actor comes from the gather or a verbatim digest line. The miner's claims are leads to check, and an unchecked detail is left out.
- `lib/wrap/report-lint.sh`: a `## Wrap:` report over 40 non-blank lines fails. I picked 40 as about one screen; it is not measured on any replay report.
- `lib/wrap/wrap-session.sh`: the batched PR read adds `mergedBy`, and recent merged PRs add `author` and `mergedBy`. The summary prints `author=` and `merged_by=` for both.

```text
Command: bash tests/test-wrap-session.sh; bash tests/test-wrap-report-lint.sh  (in a git archive copy of 796ac429 with the new suites)
Exit: 1
Output:
  FAIL a named PR carries its live title, author and merger
  FAIL the batched query asks for the merger
  FAIL a recent merged PR carries its live author and merger
test-wrap-session: 153 passed, 5 FAILED of 158
  FAIL a wrap report of 41 non-blank lines fails the budget
test-wrap-report-lint: 166 passed, 2 FAILED of 168
Verdict: RED, as expected
```

```text
Command: bash tests/test-wrap-session.sh; bash tests/test-wrap-report-lint.sh; bash tests/test-harvest-sweep.sh
Exit: 0
Output:
test-wrap-session: all 158 passed
test-wrap-report-lint: all 168 passed
All harvest sweep tests passed.
Verdict: PASS
```

### Review round 3 fixes (after `a3a02f04`)

The command's report rules are unchanged; a holdout is scoring them.

- MEDIUM, `lib/wrap/report-lint.sh`: the wrap rules (the 40-line budget and the walked `NOTHING`) now hold for every report except `## Follow-through:` and `## Harvest sweep:`. Before, they applied only when the first heading was exactly `## Wrap:`, so `## wrap:`, `## Wrap <slug>`, an extra heading above, or no heading passed a 60-fact report.
- LOW, the same file: in a wrap report, a bullet or a lettered item outside a code fence holds at most 3 sentences, so one packed line cannot dodge the line budget.
- LOW, `lib/wrap/wrap-session.sh`: `cd` targets fold in order, so `cd /repoB && cd sub && gh pr merge 8` credits repoB. Repo discovery folds the same way, and a `git -C` target resolves against the folded directory.

```text
Command: bash tests/test-wrap-session.sh; bash tests/test-wrap-report-lint.sh  (in a git archive copy of a3a02f04 with the new suites)
Exit: 1
Output:
  FAIL an absolute-then-relative cd chain credits the absolute repo
test-wrap-session: 158 passed, 1 FAILED of 159
  FAIL heading edit '1s/^## Wrap:/## wrap:/': a 60-fact report still fails the budget
  FAIL heading edit '1d': a 60-fact report still fails the budget
  FAIL a lower-case heading still owes the walked NOTHING
  FAIL one bullet packing 60 sentences fails
test-wrap-report-lint: 169 passed, 11 FAILED of 180
Verdict: RED, as expected
```

```text
Command: bash tests/test-wrap-session.sh; bash tests/test-wrap-report-lint.sh; bash tests/test-harvest-sweep.sh; bash tests/test-wrap-deploy.sh; bash tests/test-wrap-ci.sh
Exit: 0
Output:
test-wrap-session: all 159 passed
test-wrap-report-lint: all 180 passed
All harvest sweep tests passed.
test-wrap-deploy: all 176 passed
test-wrap-ci: all 214 passed
Verdict: PASS
```

### Review round 4 fixes (after `9328d65f`)

- HIGH, `lib/wrap/report-lint.sh`: the per-bullet sentence count is gone. It counted the `a. ` marker and abbreviations, so the Needs-you template `a. <what>. <why>. <command>.` failed every report with an owner item. A bullet or lettered item outside a code fence is now capped at 400 characters. The template with a real 321-character command fits.
- LOW, `commands/wrap.md`: the second report's heading is now `## Follow-through: <session slug>`, the shape the lint exempts. The old text named `### Step 10: follow-through:`. Only the heading text changed; the report rules did not.

```text
Command: bash tests/test-wrap-report-lint.sh  (in a git archive copy of 9328d65f with the new suite)
Exit: 1
Output:
  FAIL the bullet finding names the cap
  FAIL the Needs-you template with a 321-character real command passes the lint
  FAIL a bullet with abbreviations and four short sentences passes
  FAIL a 403-character bullet fails the cap
test-wrap-report-lint: 180 passed, 4 FAILED of 184
Verdict: RED, as expected
```

```text
Command: bash tests/test-wrap-report-lint.sh; bash tests/test-harvest-sweep.sh; bash tests/test-meta-spec-depth.sh
Exit: 0
Output:
test-wrap-report-lint: all 184 passed
All harvest sweep tests passed.
All meta tests passed.
Verdict: PASS
```

## Not proven locally

- The full suite (`bash tests/run-all.sh`) did not run locally: the host was loaded. CI's `--changed` run passed.
- `wrap.sh` usage and `docs/reference/wrap.md` do not yet name the new flags: another session holds those files.

## Rollback

Revert the commits. The new flags are additive; `--json` output only gains `named_prs`, `transcript`, `since`, per-repo `writers` when asked, and two summary counts.
