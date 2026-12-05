# Verification: harvest precedent judge

Sweep change (`fix/harvest-precedent-judge`, off `origin/master` at `5bac42eb`): no visible surface. Spec: `docs/specs/SPEC-433-harvest-precedent-judge.md`. Closes gap 1 of `docs/verification/precedent-audit.md` (long single-query recall for the harvest sweep).

**Verdict: mostly.** On the saved hold-out the sweep's pick is right for 5 of 8 rows (was 0 of 8), or 6 of 8 when the source copy of the right skill counts. The target was 6 of 8; strictly it is one short. Short-query recall and the wrap `--clauses` replay are byte-identical before and after; on the long tuning set one of 18 gold-free rows now gets a pick.

## Re-run (an independent checker)

These two commands are the proof a fresh checkout can re-run, in about two minutes. Everything else below was run by the author: the recall rows need the private labelled sets and real extractor calls, and `tests/run-all.sh --changed` takes several minutes.

| Role | Command | Expected |
|---|---|---|
| proof | `bash tests/test-harvest-sweep.sh` | exit 0, `Passed: 663 / 663` |
| negative control | in `hooks/harvest_sweep.py`, change the line `picks = obj.get("picks") if isinstance(obj, dict) else None` to `picks = None` (a judge that never answers), then `bash tests/test-harvest-sweep.sh`, then `git checkout -- hooks/harvest_sweep.py` | exit 1 (four J cases fail), then green after restore |

## Recall before and after

The labelled sets live in the operator's private ops repo (`experiments/precedent-audit/`), with the logged queries; this file quotes aggregates only. `run.sh <kit-root>` re-runs every row below. "before" is `origin/master` (exported tree); "after" is this branch.

| Set | Metric | Before (`origin/master`) | After |
|---|---|---|---|
| short (SPEC-308, 45 + 14) | pick@1, hit@5, none | 27/45, 30/45, 5/14 | identical (digest of the scored lines) |
| wrap joined replay (23 clauses) | clause hit | 7/23 | identical |
| long tuning (16 + 18) | sweep pick@1 | 1/16 | **9/16** (tuning runs: 8, 10, 9) |
| long tuning | gold-free rows with no pick | 18/18 | **17/18** (tuning runs: 16, 16, 16) |
| **hold-out (8), scored once after the design froze, then once more** | sweep pick@1 | **0/8** | **5/8** both runs; 6/8 counting a skill's source copy |
| harvest ENHANCE 30 (6 C, 4 P, 20 W) | wrong ENHANCE picks | 7 | 6 |
| harvest ENHANCE 30 | C rows: same home, other home, NEW | 4, 1, 1 | 4, 1, 1 |

- The before column re-runs `origin/master` today (the slug-only sweep pick). The unjudged lines of `run.sh` (the plain `recall.py` rows) are byte-identical between the two trees for all five sets, which is expected: `lib/precedent/` did not change.
- "after" for long, hold-out and ENHANCE 30 runs the shipped `pick_homes` with the real extractor (`judge_replay.py`, one call per 9 candidates), each candidate carrying its newest stored evidence line (`seed-data/evidence.json` in the private set).
- **The negative control for recall** is the before column: the same harness and the same rows on `origin/master` score 0/8 on the hold-out.
- **Hold-out misses.** One row's right skill exists twice in the inventory (the installed copy and its source repo copy); the judge picked the source copy, which the label does not name. One row picked the tool its gold skill drives. One row's gold never reached the shown hits, so the judge correctly said none.
- **Why the judge is not the bottleneck.** On the first long run the judge picked the gold in every one of the 8 rows where retrieval showed it. Run 2 only changed how hits are listed (round-robin across sections, 20 shown), never the prompt.
- **ENHANCE 30.** Wrong ENHANCE picks fall from 7 to 6, and W rows reporting NEW rise from 13 to 14. The two P rows that kept their labelled home now pick another home (not re-labelled).

## Options measured first

Long tuning set only. The task's two named options did not meet the bar on their own, so the design combined cheap lexical retrieval with the agent's judgement. Full table: SPEC-433 "Approaches considered".

| Option | pick@1 | gold-free kept |
|---|---|---|
| sweep turns the slug into key phrases (one batched model call) | 5/16 | 6/18 |
| local embeddings (prose-rag's model2vec engine over the inventory) | 3 to 4/16 | 15 to 17/18 |
| first three slug words, first code hit (no model) | 9/16 | 10/18 |
| **chosen: slug windows, then a batched judge** | **9/16** | **17/18** |

Against the no-model leading-words option the judge buys precision at equal recall: the same 9/16, with 7 more gold-free rows left without a wrong ENHANCE.

## Speed and cost

The Mini, load average about 8.5 right after a reboot.

| Call | Time |
|---|---|
| precedent window call (`--clauses --limit 10`), 10 calls | median 1.82s, max 2.12s |
| judge call over 10 candidates, 3 calls | 3.4s, 5.7s, 5.4s |

- One precedent call per candidate, as before, plus one whole-slug call only for a candidate the judge does not answer.
- One judge call per 10 candidates (the mean run has 8.5): a `claude -p` call on the extractor's own seam, model and flags. No paid API call per search.

## Green runs

```text
Command: bash tests/test-harvest-sweep.sh
Exit: 0
Output:
  === T11b judged precedent pick ===
  PASS J1: a long slug is its sliding three-word windows
  PASS J3: code hits go round-robin across sections, prose and repeat homes dropped
  PASS J4: a judged number picks that code hit
  PASS J4: a judged 0 reports NEW (precedent: no hit fits)
  PASS J2: a judged candidate makes one precedent call, the windows with --clauses and --limit 10
  PASS J5: a bool keeps the whole-slug path
  PASS J5: a failed judge call keeps the whole-slug path
  PASS J6: no code hit means no judge call
  PASS J7: eleven candidates cost two judge calls
  ...
  === Results ===
  Passed: 663 / 663
```

```text
Command: RUN_ALL_TIMEOUT_SECS=600 bash tests/run-all.sh --changed
Exit: 0
Output:
  run-all: all 23 suites passed, 0 skipped for missing tooling
```

## Negative control

```text
Command: bash lib/gate/negctl.sh "$PWD" "bash tests/test-harvest-sweep.sh" "sed -i '' 's/^    picks = obj.get(\"picks\") if isinstance(obj, dict) else None$/    picks = None/' hooks/harvest_sweep.py"
Exit: 0 (green before mutation)
    Passed: 661 / 661
Exit: 1 (under mutation, RED expected)
    Passed: 657 / 661
Exit: 0 (green after restore)
Verdict: RED under a judge that never answers, green again after restore
```

The review's mutant (a lenient judge that takes `True`, `"1"` and `1.0` as picks) passed the first version of J5, because hit 1 was also the slug path's pick. Each J5 case now also checks that the last precedent call is the whole-slug query:

```text
Command: bash lib/gate/negctl.sh "$PWD" "bash tests/test-harvest-sweep.sh" "python3 <scratch>/mutant_int.py"   # int(n) in place of the type check
Exit: 0 (green before mutation)
    Passed: 661 / 661
Exit: 1 (under mutation, RED expected)
    Passed: 658 / 661
Exit: 0 (green after restore)
```

## Review

One blockers-only review on a fresh context (Opus): no blockers in `hooks/harvest_sweep.py` (prompt injection can only steer the pick among listed hits; every failure falls back; the judge runs through `_spawn` with `HARVEST_SWEEP_CHILD=1`, the extractor flags and the state-dir cwd; `NEW (precedent: no hit fits)` passes `report-lint.sh`). One blocker in the tests, fixed above. One advisory, taken: the judge no longer runs when the run already stopped on an auth or usage limit (J6, two cases).

A design critique on a fresh context (Sonnet) said sound with concerns: the judge buys precision, not recall, over the no-model leading-words option (both 9/16 on the long tuning rows; gold-free rows kept 17/18 against 10/18); the hold-out is 8 rows, so one row is within noise; the duplicate skill copies are left open (gap 1).

## Test plan coverage

| Row | Run |
|---|---|
| J1 | three "J1" cases: PASS |
| J2 | "a judged candidate makes one precedent call, the windows with --clauses and --limit 10": PASS |
| J3 | round-robin, cap, numbered prompt, no prose in the prompt: PASS |
| J4 | number picks the hit; 0 reports NEW (precedent: no hit fits): PASS |
| J5 | out of range, negative, bool, string, float, another slug, no `picks`, failed call: PASS, each ending on the whole-slug query |
| J6 | no code hit, no judge call; a stopped run, no judge call and the whole-slug path: PASS |
| J7 | 2 candidates 1 call, 11 candidates 2 calls: PASS |
| J8 | the recall table above |
| J9 | the full suite, 663/663 |

## Remaining gaps

1. **Duplicate skill copies.** The inventory lists an installed skill and its source-repo copy as two homes; the judge can pick either. Collapsing copies by name in `_code_hits` or in precedent would count the hold-out row it costs.
2. **Retrieval ceiling.** On the long set the gold reaches the judge for 11 of 13 harvest rows; two rows' homes share no slug words.
3. Audit gaps 2 to 5 (precedent speed, section order, output weight, wrap queries without `;`) are unchanged.

## Reflect

- **Measure retrieval before the picker.** The first judge run showed the judge right every time it saw the gold; every later gain came from how hits were listed. Logging "gold shown at index k" per row from the start would have pointed there an hour sooner.
- **A test whose two paths give one answer proves nothing.** The first J5 cases asked for hit 1, which the fallback also picks. The review's lenient-type mutant passed them; asserting the path taken (the last precedent argv) fixed that.
- **The hold-out is small.** Eight rows cannot separate 5 from 6. A larger once-scored set, labelled before any variant, is the next lever for this question.
