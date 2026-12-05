# Spec: the harvest sweep retrieves with short slug windows and a batched judge picks the home

Generated: 2026-12-05
Status: SHIPPED on merge (branch `fix/harvest-precedent-judge`)
Lane: normal (the classifier suggested full on kit-machinery; the diff touches `hooks/`, so the ship-gate floor and the independent second review apply anyway)
Depth: standard (the code it changes is one annotator function and its helpers; every option was measured on the audit's labelled sets, below)
Type: spec-feature
File: `docs/specs/SPEC-433-harvest-precedent-judge.md`
References: `hooks/harvest_sweep.py` (`annotate_candidates`, `_precedent_hits`, the extractor seam `_spawn` / `sweep_extractor_argv` / `extract_json_object`, `sanitize_text`); `tests/test-harvest-sweep.sh` (T11 block, the stub extractor and stub precedent); `docs/verification/precedent-audit.md` (gap 1, the open finding this closes); SPEC-432 (the `--clauses` flag this reuses); `docs/verification/precedent-audit/recall.py`

## Problem

The harvest sweep annotates each candidate with `precedent find --surface inventory --json "<slug words>"` and takes the first code hit as its ENHANCE home. Slugs are five to nine words that describe a friction event (for example `docker-compose-up-retried-after-port-clash`); the inventory describes what each tool does. Precedent keeps a row only when it matches all terms but one, so a long slug matches nothing and reports `NEW (precedent: nothing matched)`. The audit measured it: long tuning set pick@1 1/16, the 8-row hold-out 0/8.

A short query finds the home but cannot pick it: the first three slug words put the gold among the top ten code homes for 12 of 16 long rows, yet the first code hit is right for only 9, and 8 of 18 gold-free rows then report a wrong ENHANCE.

## Solution

### Approaches considered

All measured on the long tuning set (16 with a home, 18 without; never the hold-out). pick@1 is the sweep's pick; `none` counts gold-free rows that end with no pick.

| approach | pick@1 | none | why not |
|---|---|---|---|
| before: whole slug, first code hit | 1/16 | 18/18 | finds nothing |
| first two slug words | 5/16 | 7/18 | floods gold-free rows |
| first three slug words | 9/16 | 10/18 | 8 wrong ENHANCE on gold-free rows |
| first three words, hit name must share a query word | 8/16 | 12/18 | still 6 wrong ENHANCE |
| stopwords stripped, first four words | 5/16 | 13/18 | low recall |
| sliding word pairs, `--clauses` | 5/16 | 0/18 | floods |
| model key phrases (one batched call names the tool; query those words) | 5/16 | 6/18 | the model cannot see the inventory, so it names the immediate tool (an encoder CLI, `git commit`), not the owning skill |
| model key phrases as `tool; area` clauses | 4/16 | 2/18 | worse on both |
| key phrases plus the name gate | 4/16 | 14/18 | low recall |
| local embeddings (prose-rag's model2vec engine over the inventory index) | 3 to 4/16 | 15 to 17/18 at a 0.45 to 0.50 floor | retrieval covers only 8/16 at k=10; a new runtime dependency for less than lexical retrieval |
| **chosen**: sliding three-word windows in one `--clauses` call, then one batched judge call picks a listed hit or none | **9 to 10/16** (2 runs) | **16/18** | |

The judge picked the gold every time retrieval showed it (8 of 8 in run 1). Every remaining miss was retrieval, so run 2 changed how hits are listed (round-robin across sections, 20 shown), never the prompt.

### Chosen approach + why

Retrieve-then-judge. Against the no-model leading-words option it buys precision at equal recall (both 9/16; 17/18 gold-free rows kept against 10/18). Retrieval stays lexical and local: one precedent call per candidate on the slug's sliding three-word windows, joined by `; ` and run with `--clauses --limit 10`, so each window scores on its own. The judge is the agent: one call through the existing extractor seam per batch of up to 10 candidates. It sees each candidate's slug and newest evidence line, then up to 20 numbered code homes with their summaries, and answers a number per slug, or 0 for none. Fuzzy matching (does this friction belong to that tool?) is model work; the model only chooses among homes precedent listed, so it cannot name a home that does not exist.

Cost: one extra `claude -p` call per sweep run per 10 candidates (mean 8.5 candidates, so one call), on the same seam and model as the extractor. No paid API call per search. A precedent call stays one per candidate, about 2.4s on the loaded Mini.

### Behavior

- A candidate whose window query lists at least one code home goes to the judge. The judge's number picks that hit: `ENHANCE <home>`. A 0 reports `NEW (precedent: no hit fits)`.
- A candidate with no code home in the window query, or one the judge left out (failed call, no `picks` object, a number that is not an int in range, a bool), keeps today's path exactly: the whole-slug query, first code hit, else the first prose hit and the PROSE-ONLY bullet, else `NEW (precedent: nothing matched)`.
- A run that already stopped on an auth or usage limit skips the judge; every candidate takes the old path.
- The lane classifier input is unchanged (slug words plus evidence).

### Design record

- **Windows, not leading words.** The tool is usually at the start of a slug, not always (a `deferred-<host>-<tool>-...` slug puts it third); windows cover the rest in the same single call.
- **Round-robin across sections.** Hits arrive per section; a flat list let a long `skills` section crowd out `ops-toolkit tools`. Interleaving section ranks lifted coverage from 8 to 11 of 13 harvest rows at 20 shown.
- **Index answer, not a path.** The reply is a number into the shown list, range-checked, so a hallucinated or injected path never reaches the report.
- **Fallback is the old behavior.** Any judge failure degrades to today's output, never to a stop.

### Extensibility & boundaries

- No change to `lib/precedent/`; the short set and the joined wrap replay are identical by construction (re-run anyway, below).
- The judge reuses `_spawn` and `sweep_extractor_argv` (`HARVEST_EXTRACTOR` still overrides it, which tests use).
- Prompt text is data-fenced; evidence and hits pass `sanitize_text`.

## Picture

```
candidate (slug, newest evidence)
   |
   v
retrieval_query: "a b c; b c d; c d e"  --clauses --limit 10   (1 precedent call)
   |
   v
_code_hits: round-robin over sections, drop prose, first per home, <= 20
   |                      |
   | none                 | some
   v                      v
old path            judge_picks: one extractor call per <= 10 candidates
(whole slug,           -> {"picks": {slug: n}}
 first code hit)          |            |              |
                          n in 1..k    0              missing / bad
                          ENHANCE      NEW (no hit    old path
                          hit n        fits)
```

## After state

- A sweep run reports `ENHANCE <home>` for long candidates whose home precedent lists in the window query and the judge confirms.
- A candidate the judge rejects reports `NEW (precedent: no hit fits)`.
- A judge failure leaves every candidate's report as it was before this change.

## Acceptance Criteria (global)

- AC1: the window query of a slug of n > 3 words is its n-2 three-word windows joined by `; `; a slug of three words or fewer is one window.
- AC2: precedent runs with `--clauses` and `--limit 10` for the window query, argv-style, one element per argument.
- AC3: the judge sees code hits only, first per home, round-robin across sections, at most 20.
- AC4: a judge number n picks hit n: `ENHANCE <its home>`; 0 reports `NEW (precedent: no hit fits)`.
- AC5: a judge reply that fails, lacks `picks`, or gives a number out of range, a bool, or a non-int leaves that candidate on the whole-slug path, unchanged from before.
- AC6: a candidate with no code hit in the window query never reaches the judge, and a run stopped on auth or a limit makes no judge call.
- AC7: one judge call per 10 candidates.
- AC8: on the hold-out, scored once after the design froze, the judged pick is gold for at least 6 of 8; the long set keeps at least 15/18 gold-free rows; the short set and joined replay score as before.
- AC9: every existing case in `tests/test-harvest-sweep.sh` stays green.

## Tasks

- [x] TASK-001: `retrieval_query`, `_precedent_sections`, `_code_hits`, `judge_picks`, `pick_homes`; route `annotate_candidates` through them. Acceptance: AC1 to AC7 cases pass.
- [x] TASK-002: `docs/verification/precedent-audit/judge_replay.py` and `recall.py --picks`, so the eval runs the shipped functions. Acceptance: AC8 on the saved sets.

## Test plan

| row | AC | case (tests/test-harvest-sweep.sh) | category |
|---|---|---|---|
| J1 | AC1 | judge: the window query of a long and a short slug | unit |
| J2 | AC2 | judge: precedent argv for the window query | wiring |
| J3 | AC3 | judge: code hits are round-robin, prose dropped, capped | unit |
| J4 | AC4 | judge: a picked number reports ENHANCE that hit; 0 reports NEW (no hit fits) | positive |
| J5 | AC5 | judge: out of range, bool, string, failed call fall back to the slug pick | negative |
| J6 | AC6 | judge: no code hit, no judge call; a stopped run, no judge call | negative |
| J7 | AC7 | judge: 11 candidates, 2 calls | boundary |
| J8 | AC8 | replay on the four labelled sets plus the hold-out (proof file) | acceptance |
| J9 | AC9 | the full suite | regression |

## Verification

```
bash tests/test-harvest-sweep.sh
bash lib/gate/negctl.sh "$PWD" "bash tests/test-harvest-sweep.sh" "<judge_picks returns {}>"
bash <private-ops-repo>/experiments/precedent-audit/run.sh "$PWD"   # the labelled sets are private
```

Proof of done: `docs/verification/harvest-precedent-judge.md`.

## Edge Cases

1. A slug of one or two words is one window; `--clauses` with one clause is the plain query.
2. Two candidates in one batch share no state; a pattern the reply omits falls back alone.
3. The judge may answer for a slug not in the batch: ignored.
4. A hit summary or evidence holding prompt-like text is data inside the fenced section; the reply can only select a listed number.

## Out of Scope

- The precedent scorer and its speed (audit gaps 2 to 5).
- `/kit:wrap` step 7b, which already sends `;` clauses.
- Relabelling the audit's sets.

## Decision Log

- DEC-001: retrieve-then-judge over key phrases and embeddings, on the table above.
- DEC-002: the judge answers an index, never a path.
- DEC-003: any judge failure falls back to the pre-change path.
