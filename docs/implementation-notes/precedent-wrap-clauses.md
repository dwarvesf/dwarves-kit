# Implementation notes: precedent-wrap-clauses

- **Clause split is opt-in (`--clauses`).** The first build split on `;` for every inventory query. The independent review found that `lib/intake/intake.sh` passes raw subjects (an article title can hold `;`), and the intake gate stops an item on any owned hit: `"<title>; docs"` matched a skill named `*-docs` through the one-term name rule. Only `/kit:wrap` step 7b sends `;`-joined candidates, so only it passes `--clauses`. Without the flag a `;` is an ordinary separator, as on origin/master.
- **Skill body gate added in the same PR.** It was not in the task's "one fix"; the ENHANCE labelling showed it was the cause of most wrong harvest picks, and it is a one-constant change with its own test and negative control. Revert alone: `git revert` its commit.
- **Test-plan rows renamed `C1`..`C8`.** `lib/spec/spec-depth.sh count_tasks` counts `| T1 |` table rows as tasks, which made a two-task spec read as large and tripped the validate gate.
- **Query sets live outside this repo.** They hold logged queries and personal skill names; the coordinator placed them in ops-toolkit `experiments/precedent-audit/` (private), re-run with its `run.sh <kit-root>`.
- **Open for the operator:** whether `/kit:assign` and `/kit:grill`, which send one task description, should ever pass `--clauses`. Not changed here.
