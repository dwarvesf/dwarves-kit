# Spec: precedent scores each `;` clause on its own, and drops skill body-only hits for long queries

Generated: 2026-12-04
Status: SHIPPED on merge (branch `fix/precedent-wrap-clauses`)
Lane: normal
Type: spec-feature
File: `docs/specs/SPEC-432-precedent-wrap-clauses.md`
References: `lib/precedent/inventory.py` (`score`, new `Clauses`, `query_clauses`, `clause_score`, `SKILL_BODY_MAX_TERMS`, `add_skill_entries`); `tests/test-precedent.sh`; `commands/wrap.md` step 7b; `docs/reference/wrap.md` step 7b; SPEC-308 (the n-1 floor this keeps); the audit `docs/verification/precedent-audit.md`.

## Problem

`/kit:wrap` step 7b calls `precedent find --surface inventory --json` ONCE per wrap and puts every distill candidate's key words in that one query. The scorer reads the query as one list of terms and keeps a row only when it matches all but one of them (the SPEC-308 floor, `min_match`). Three candidates of four words make a twelve-term query; no row matches eleven of twelve unrelated words. On the operator's log every `;`-joined call returned nothing: 17 of 17 calls, 0 of 23 labelled candidates found. Each candidate then reports as `NEW (precedent: nothing matched)`, so wrap marks covered ideas as new.

A second, smaller defect shows on the harvest sweep, which sends one five-to-nine-word pattern slug per call. A skill whose name and description miss the query still scores 1 when every query word appears somewhere in its body. A long skill body holds most common words, so this body-only row is often the only hit and becomes the sweep's ENHANCE pick. On 30 hand-labelled recent ENHANCE rows, 20 picks were wrong, and every wrong skill pick checked (11 of 11) came from the body-only path.

## Solution

### Approaches considered

1. **Score each `;` clause as its own query, in one scan.** A row's score is its best clause. Tradeoff: wrap must separate candidates with `;` (a doc change), and the one `nothing_matched` flag answers for the whole call, not per candidate.
2. **Relax the floor for long queries** (half or a third of the terms, with or without the name anchor). Tradeoff: measured below; it finds little and floods the negatives.
3. **Rarity weighting (IDF over the catalog) or name coverage for long queries.** Tradeoff: measured below; neither beats approach 2.
4. **One call per candidate in wrap.** Tradeoff: k scans of about 1.5s each instead of one; on the replay it found fewer candidates (5 of 23) than approach 1 (8 of 23), because the joined call's `--limit` shows more rows.

### Chosen approach + why

Approach 1, behind a `--clauses` flag that only wrap step 7b passes. It is the only change that moves the logged wrap queries (0 to 8 of 23 labelled candidates; 7 of 23 with the body gate below) without touching a query that has no second clause: on 100 such queries the output is byte-identical (JSON and the `all` text digest).

For the second defect: a skill body-only match counts only for a query (or clause) of up to four terms (`SKILL_BODY_MAX_TERMS`). The SPEC-308 short set is all four terms or fewer, so it keeps the body path.

### Design record

Variants on the audit's long-query tuning set (16 queries with a known home, 18 with none; logged harvest and wrap queries plus five written in the harvest grammar), and on the SPEC-308 short set (45 + 14). `none` counts gold-free queries that return no hit at all.

| variant | long pick@1 | long none | short pick@1 | short none |
|---|---|---|---|---|
| origin/master (n-1 floor, name anchor) | 1/16 | 18/18 | 27/45 | 5/14 |
| 5+ terms: floor half, name anchor | 3/16 | 14/18 | 27/45 | 5/14 |
| 5+ terms: floor half, no anchor | 4/16 | 8/18 | 27/45 | 5/14 |
| 5+ terms: floor a third, name anchor | 3/16 | 13/18 | 27/45 | 5/14 |
| 5+ terms: floor 3, no anchor | 5/16 | 6/18 | 27/45 | 5/14 |
| 5+ terms: IDF coverage 0.5, no anchor | 3/16 | 14/18 | not run | not run |
| 5+ terms: name tokens all in the query | 2/16 | 14/18 | not run | not run |

On the 14 distinct `;`-joined wrap queries from the log (23 labelled clauses):

| variant | clause found in the top 3 per clause |
|---|---|
| origin/master | 0/23 |
| one call per clause, `--limit 3` | 5/23 |
| **chosen**: clause split, one call, `--limit 3 x clauses` | **8/23** |
| the same plus the skill body gate below | 7/23 |

The body gate drops one correct joined hit: a seven-term clause whose right home matched only in its skill body.

On the 30 hand-labelled harvest ENHANCE rows (6 correct, 4 plausible, 20 wrong):

| variant | wrong picks | correct kept | plausible kept | picks turned NEW |
|---|---|---|---|---|
| before | 20 | 6 | 4 | 0 |
| **chosen**: skill body only up to 4 terms | **8** | 4 | 2 | 16 |

The 8 wrong picks after: 6 wrong picks unchanged, 1 wrong pick moved to another wrong home, and 1 correct pick whose skill hit dropped, leaving a prose note as the pick. The 16 NEW: 13 wrong, 2 plausible, 1 correct.

The long tuning set, the short set and the 8-row hold-out score the same with and without the gate.

Decisions the tables settle:

- **The floor stays.** Every long-query variant buys at most four more hits and costs between 4 and 12 false hits on 18 negatives. SPEC-308 found a false hit costlier than a false none.
- **Clause coverage is a share.** A row's clause score is `matched x 100 // clause terms`, so a four-term clause matched three of four does not outrank a two-term clause matched in full. Within one clause the order is the old order.
- **A one-term clause is a name lookup.** A lone common word in a joined call would otherwise flood the digest; a one-word candidate is almost always a name.
- **The skill body path stops at four terms.** It removes 13 wrong picks and costs 2 correct picks (one to NEW, one to a prose note) and 2 plausible picks (to NEW); SPEC-308 rated a false hit costlier than a false none. Memory note bodies already count only toward an all-terms match and are prose, which the sweep ranks below code.
- **No interleave by clause.** On the replay every missed clause was absent from the whole hit list (up to 50 rows), never crowded out, so a round-robin by clause buys nothing today.

### Extensibility & boundaries

- `Clauses` is a tuple subclass the scan passes where it passed the word list; every scorer call site already routes through `score()`, so no iterator changed.
- **The split is opt-in (`--clauses`).** Other callers pass free text: `lib/intake/intake.sh` sends a subject and stops the item on any owned hit, and a `;` in a title would turn its last word into a name lookup. Only wrap step 7b passes the flag.
- Only the inventory surface splits. The records surface (`precedent.sh _records_find`) reads keywords and is unchanged.

## Picture

```
"a b c; d e f; g" --clauses --main-->  Clauses(["a","b","c"], ["d","e","f"], ["g"])
                                         |
row (name, haystack) --> score() --isinstance Clauses--> clause_score()
        per clause: score(words, name, haystack or "" if one term)
                    -> matched x 100 // n  x COVERAGE_SCALE + weight
        row score = best clause; 0 when no clause clears its own floor
no --clauses, no `;`, or one clause with terms -> the plain word list, old path
```

## After state

- `bin/precedent find --clauses --surface inventory --json "alpha notion payroll; omicronunique ledger"` on the test fixture lists `tools/alpha/` and `skill omicron`; before, nothing.
- `"alpha zzzqqq yyyxxx; kubernetes pod autoscaler"` still reports `nothing_matched: true`.
- Without `--clauses`, the same joined query still reports `nothing_matched: true`, as before.
- A query with no `;`, or one clause plus a trailing `;`, prints what it printed before, except that a query of five or more terms no longer lists a skill whose only match was its body.
- `commands/wrap.md` and `docs/reference/wrap.md` step 7b pass `--clauses` and say one `;` clause of two to four key words per candidate.

## Acceptance Criteria (global)

- AC1: with `--clauses`, a `;`-joined query finds the row each clause finds alone, in one call.
- AC2: the floor holds per clause: a clause below its own floor adds nothing.
- AC3: a one-term clause matches an item name and never a header or description.
- AC4: a fully matched short clause outranks a partially matched longer clause.
- AC5: a query of four terms or fewer with fewer than two clauses that hold terms gives byte-identical output to origin/master.
- AC7: a skill whose only match is its body is a hit for a query of up to four terms, and not for five or more.
- AC8: without `--clauses`, a `;` in the query changes nothing.
- AC6: every pre-existing case in `tests/test-precedent.sh` stays green.

## Tasks

- [x] TASK-001: Add `Clauses`, `query_clauses` and `clause_score` to `lib/precedent/inventory.py`, route `score()` through them, build the clauses in `main`; add C1 to C5; update the step 7b call shape in `commands/wrap.md` and `docs/reference/wrap.md` and the usage text. Acceptance: C1 to C5 pass and the 100-query byte diff is empty.
- [x] TASK-003: depends: TASK-001. Gate the split behind `--clauses` (review finding: intake subjects); add C9. Acceptance: C9 passes; an intake-shaped subject with `; docs` has no hit.
- [x] TASK-002: depends: TASK-001. Add `SKILL_BODY_MAX_TERMS` and the `max_terms` gate on the skill body-only match; add C8. Acceptance: C8 passes and the byte diff changes only queries of five or more terms.

## Test plan

| row | AC | case (tests/test-precedent.sh) | category |
|---|---|---|---|
| C1 | AC1 | clauses: a ;-joined query finds each clause's row in one call | positive |
| C2 | AC2 | clauses: the floor holds per clause, nothing_matched | negative |
| C3 | AC3 | clauses: a one-term clause matches a name, never a header | boundary |
| C4 | AC4 | clauses: a fully matched short clause outranks a partial long one | ordering |
| C5 | AC5 | clauses: one clause plus a trailing ; prints the plain query's JSON | regression |
| C6 | AC5 | 100 live queries without `;`, byte diff before and after (audit) | regression |
| C7 | AC6 | the full existing suite | regression |
| C8 | AC7 | skill body: a four-term body match counts, a five-term one does not | boundary |
| C9 | AC8 | clauses: without --clauses a ; query stays one query | negative |

## Verification

```
bash tests/test-precedent.sh
bash lib/gate/negctl.sh "$PWD" "bash tests/test-precedent.sh" "git show origin/master:lib/precedent/inventory.py > lib/precedent/inventory.py"
RUN_ALL_TIMEOUT_SECS=600 bash tests/run-all.sh --changed
```

Proof of done: `docs/verification/precedent-audit.md`.

## Edge Cases

1. A trailing or doubled `;` leaves an empty clause: dropped, so `"a b;"` is the plain query.
2. A clause of stopwords only holds no term: dropped like an empty one.
3. `exact` (a query equal to one item's name) needs a one-word query, so a joined query never prints that section; a one-word clause still finds the name through the scan.
4. `nothing_matched` is true only when no clause matched anything. Wrap reads hits per candidate.

## Out of Scope

- Long single queries (the harvest sweep's pattern slugs). The audit ranks it the largest open gap; no lexical variant above fixes it.
- The harvest sweep (`hooks/`), which sends one call per candidate and no `;`.
- The launchd scan cost (about half of each call).

## Decision Log

- DEC-001: clause split over floor relaxation, on the two tables above.
- DEC-002: clause coverage as a share, so clause length does not set the rank.
- DEC-003: one-term clause matches names only.
- DEC-004: skill body-only match only up to four terms, on the 30-row ENHANCE table.
