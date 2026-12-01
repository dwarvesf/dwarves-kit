# bench

The kit's **bench plane**: a standalone comparative benchmark runner. It
replays a frozen, content-hashed task suite under a config matrix (model x
executor, later x modules x tool), scores each cell with the task's own
hand-verified check script, and appends one immutable JSONL row per cell.
Comparing models, workflows, or tools is then a GROUP BY over one fact table.

Design brief: `history/2026-10-27:docs/briefs/DECISION-BRIEF-bench-plane.md`. Metric contract:
`docs/METRICS.md` (what is measured, why, and on which surface it is shown).
Board rows: ID-420 (config stamping), ID-421 (this module), ID-422 (signal
registry + tool suites).

**Standalone by contract (N4):** stdlib-only Python, no kit required. Delete
the kit and `bench.py` still freezes, runs, scores, diffs, and renders. With
the kit present, rows carry `kit_version` and join the wider ledgers by
`session_id`.

## Quickstart

```sh
# race two models over the smoke suite, 4 cells in parallel
python3 bench.py run --suite suites/smoke-code --models haiku,sonnet --out runs.jsonl

# scoreboard: terminal table + self-contained HTML
python3 bench.py render runs.jsonl --html scoreboard.html

# new-model protocol: same suite, only the model dim changes, diff vs baseline
python3 bench.py run --suite suites/smoke-code --models new-model --out candidate.jsonl
python3 bench.py diff --baseline runs.jsonl --candidate candidate.jsonl  # exit 1 on regression

# flake rate: repeat every cell
python3 bench.py run --suite suites/smoke-code --models haiku --repeats 3 --out flake.jsonl
```

## Executors

| Executor | What it measures | How |
|---|---|---|
| `model` | raw model capability, single completion, no tools | `claude -p`, code written by bench |
| `agent` | the full tool-using workflow | `claude -p --permission-mode acceptEdits` inside the cell dir |

The delta between the two FOR THE SAME MODEL is the first workflow
measurement: what the harness adds beyond the raw model. The kit-on vs
kit-off headline (gates + verifiers as a togglable dimension) extends the
`agent` executor and is queued on ID-421.

## Suites

A suite is a directory: `suite.json` (name + task list) + `tasks/<id>/task.md`
(the prompt) + `tasks/<id>/check.py` (the verifier: prints `PASSED x/y`,
exit 0 iff all pass). The suite hash covers every byte, so a baseline is only
comparable to runs of the byte-identical suite; `diff` warns across hashes.

Rules for suite authors:
- Expected values are worked BY HAND before any model runs the task (N3).
- `check.py` is copied into the cell only AFTER the executor finishes; an
  executor can never read the verifier (anti-overfit).
- Smoke tier stays tiny: minutes and cents per config, so "run it again on
  the new model" is the default reaction, not a project.

`suites/smoke-code/` ships as the seed. Next suites per the brief: more task
types (research, ETL, review) and tool capability probes (browser-use first:
pinned fixture pages + drift-checked live targets, recorded traces as the
user-facing proof, flake rate first-class).

## Row schema

One JSON object per line, append-only. Config dims first, outcomes second:

| Field | Meaning |
|---|---|
| `ts`, `suite`, `suite_hash` | when, what corpus, which frozen version |
| `task`, `model`, `executor`, `repeat` | the cell coordinates |
| `kit_version`, `session_id` | join keys to the kit ledgers + transcripts |
| `pass`, `tests_passed`, `tests_total` | outcome, with granularity |
| `duration_s`, `model_duration_s` | wall clock vs model-reported time |
| `cost_usd`, `turns`, `tokens_in`, `tokens_out` | efficiency dims |
| `error` | harness failure, kept distinct from task failure |

## The verb surface (complete)

Eight verbs. Query verbs print JSON for agents; render verbs write self-contained HTML
for humans. Nothing here needs a server.

| Verb | What it produces | Primary caller |
|---|---|---|
| `stats` | fleet + money + debt + alerts as one JSON blob | agent |
| `debt` | cognitive-debt score, open defers, last paydown (legacy `wave` rows read as `log` / `accept`) | agent |
| `allocation` | pool → member → feature, period comparison, proposed allowances | lead / agent |
| `export` | the fleet data payload (`sections.json`) the forge dashboard SPA loads; `--push` PUTs it to the gateway; `--repos a,b` = TEAM scope (allowlist filtered before any metric; default is personal scope, the whole host) | machine (the SPA / CI) |
| `session <rid>` | ONE standalone session-log page (gate timeline, conformance, outcomes) | human, shareable |
| `sessions` | a session page per run, plus an index | human |
| `transcript <id>` | ONE full-transcript page (prompts, tool calls, results, commentary) | human, shareable |
| `transcripts` | the most recent N transcript pages, plus an index | human |

```sh
# agent surfaces
python3 dashboard.py stats
python3 dashboard.py debt --format json
python3 dashboard.py allocation --period week --budget 1500 --format json

# the lead's weekly/monthly report (paste-ready markdown)
python3 dashboard.py allocation --period month --budget 6000 --format md

# pages
python3 dashboard.py export --monthly-budget 1500 --period week \
  --out <forge>/site/dashboard/data/sections.json
python3 dashboard.py session <rid> --out session.html
python3 dashboard.py sessions --out-dir sessions/
python3 dashboard.py transcript <session-id> --out transcript.html   # opt-in: reads content
python3 dashboard.py transcripts --limit 20 --out-dir transcripts/
```

### What each surface is honest about

- **Money is computed**, never invoiced: a list-price table in this file, stated on the page.
- **Transcripts are opt-in.** Aggregates elsewhere stay counts-only. Content passes a
  redaction mask whose hit count is printed and whose fail-open nature is stated. Real
  transcripts are never committed to a tree that ships publicly.
- **Allocation proposals export, never apply.** Feature attribution is the git branch;
  `main`/`HEAD` are labeled unattributed. Period-over-period is suppressed when a bucket
  is partial.
- **Efficiency measures token economics, not value delivered**, and carries a volume floor.

The `observe` skill (kit `skills/observe`) makes these auto-firable from agent
sessions. The run TUI is a forge product now (`forge/cli/forge-tui`, with
`runs`/`debt`/`stats` mirroring the agent verbs); this repo keeps the data plane
in `events.py` (protocol + adapters + conformance overlay).

## Live TUI (the run frontend)

`forge/cli/forge-tui` renders a workflow run as an animated step list: pending ○ → spinner →
✓/✗, sub-items under the running stage, retry badges, accumulating cost, and an
expressive final report (verdict banner, per-stage table, failure fingerprints,
reproduce line). Falls back to plain per-event lines when not a TTY (CI logs).

```sh
forge-tui demo                    # feel the interaction: synthesized full-lane
                                       # run incl. verifier fail -> fix-agent -> retry
forge-tui demo --record run.events.jsonl
forge-tui replay run.events.jsonl --speed 2
forge-tui watch  run.events.jsonl # follow a live runner appending events
forge-tui run <rid>               # replay a REAL recorded kit session from
                                       # logs/runs/<rid>.log (gate-ledger history)
```

### Replaying real sessions (the condition tree)

Every kit run already locks its history: gate-ledger writes `logs/runs/<rid>.log`
(`START` = the routing decision, `GATE <phase> ran|skipped|rejected|override <reason>`,
`OUTCOME` = ship timings). `ledger_to_events` adapts that record into the event
protocol, so a recorded session replays in the TUI (`forge-tui run <rid>`) or the
web viewer (`viewer.py build --ledger name=<rid>`). The decision tree is shown
as the path taken: the `route` root node carries lane-chosen vs lane-classified
(misfires flagged ⚑), skipped gates render dashed ⊘ with the skip reason (the
branch NOT taken and why), overrides render ⚑ with the override reason. Hour
gaps compress to watchable pacing; real wall-clock stays in the summary.
Terminal twin: `bash lib/telemetry/lane-telemetry.sh trace <rid>`.

### Web diagram player

`viewer.py build` emits a self-contained HTML player for the same event streams:
stages as flow-diagram nodes, the pointer advancing with the run, hover tooltip
with the step's numbers and fingerprints, click to pin a detail panel, run
summary on finish, plus scenario picker / play / pause / speed / scrub.

```sh
python3 viewer.py build --out viewer.html                 # built-in demo scenarios
python3 viewer.py build --events "my run"=run.events.jsonl --out viewer.html
```

The built-in scenarios cover the variant axes: task types (feature, research,
eval), workflow shapes (full lane, tiny lane, loops), and a fault-injection
failure run (retry exhausted), so the red path is designed, not hoped.

### Control-plane data plane (one page lives in forge)

`dashboard.py export` emits the fleet payload the forge dashboard SPA injects:
12 section fragments (Fleet, Run explorer, Event stream, Tool activity, Cost &
tokens, Efficiency, Allocation, Runtime, Cognitive debt, Config & policy,
Bench/RCA, Alerts) plus their behavior JS, as one `sections.json`
(`schema: 1`). The PAGE itself is a forge product (`site/dashboard/index.html`);
the old `build` verb that emitted a second standalone page is retired (one-page
rule, 2026-07-25). `--push <url>` PUTs the payload to the gateway's
`/admin/observe` (Bearer from `FORGE_ADMIN_TOKEN`) for the dashboard's connected
mode. Design record: `docs/dashboard-design.md` Rev 6 (internal revisions, not releases).

```sh
python3 dashboard.py export --out sections.json          # ~0.5s over 200+ ledgers
python3 dashboard.py export --alerts examples/alerts.json --window-days 14
python3 dashboard.py export --push https://forge-api.infras.workers.dev
```

### Control-plane report (many runs, one surface)

`report.py build` renders the RUN_REPORT as a page: fleet timeline (swimlanes,
per-worker bars colored by model), worker minutes by model, the gate-coverage
matrix (● recorded / ○ skipped-with-reason / ⚑ override / − not recorded,
reasons on hover), an optional wave dispatch board, and incidents.

```sh
python3 report.py build --rids rid1,rid2,rid3 \
  --overlay examples/kit-absorptions.overlay.json --out report.html
```

Honest data split: spans, gates, statuses, and reasons come ONLY from the run
ledgers; model / PR / lane / incidents ride a declared overlay JSON until the
trace spine records those dims natively, at which point the overlay
shrinks to nothing. Zero-JS output; tooltips are title attributes.

### Event protocol

Runner and frontend are decoupled by JSONL events, one object per line; any
runner that emits these gets the TUI (and any future frontend) for free. The
real L1/L2/L3 runners plug in by emitting the same stream (`watch` mode).

| Event | Fields | Meaning |
|---|---|---|
| `run_start` | `run_id, scenario, layer, config, stages[]` | announce the plan; TUI shows all stages as pending |
| `stage_start` | `stage` | stage begins (spinner) |
| `item` | `stage, name, status, detail?, fingerprint?` | a sub-step inside a stage (worker, verifier, lens, check) |
| `retry` | `stage, attempt` | bounded retry; badge on the stage |
| `stage_end` | `stage, status, detail?, duration_s?, cost_usd?` | stage verdict |
| `run_end` | `status, totals{cost_usd,duration_s,retries,reproduce}` | final verdict + summary |

`dt` (seconds since previous event) is optional pacing metadata for `replay`.
Failure `item`s carry `fingerprint`: the verbatim failing case, so a red run
always answers "failed on what, exactly". The case inventory these runs will
cover lives in `docs/test-catalog.md` (L1 mechanism / L2 stage / L3 E2E).

## lens-eval (prompt-only lenses)

`bench.py` scores generated code. A reviewer lens (`commands/spec-validate.md`,
`commands/devs-team.md`, an `agents/*.md` reviewer) is prompt text, so its
structural tests cannot show that a changed lens finds anything new.
`lens-eval.sh` runs the lens twice per fixture spec: the working-tree text
(treatment) and the same file at a base ref (control), through headless
`claude -p --safe-mode --tools ""`. It then greps each saved report for the
case file's signals. Spec: `docs/specs/SPEC-316-prompt-lens-eval.md`.

```sh
# dry run: prints the call count, spends nothing, exits 3
bash lib/bench/lens-eval.sh commands/spec-validate.md 118485af~1 \
  tests/fixtures/sustainability-lens/lens-eval.json
# the SPEC-314 sustainability-lens eval, live, one sample per arm
bash lib/bench/lens-eval.sh commands/spec-validate.md 118485af~1 \
  tests/fixtures/sustainability-lens/lens-eval.json --live [--samples 3] [--model haiku]
```

Case file: `{"cases":[{"name","fixture","signals":[{"name","pattern","reviewer"?,"treatment"?,"control"?}]}]}`.
`fixture` is relative to the case file; an absolute path or a `..` segment is
refused. Case and signal names use `[A-Za-z0-9._-]` and are unique within
their scope. `pattern` and `reviewer` are case-insensitive extended regexes.
`treatment` is `hit` or `miss`. `control` is `hit`, `miss`, or `fewer`, and
`fewer` needs `treatment: hit`. A signal needs at least one arm. An arm runs
only when a signal of its case names it. `--samples` is 1 or odd.

Scoring: a sample hits when one finding block (a top-level list item, a
heading, or a paragraph, plus its indented lines) matches `pattern` and
`reviewer`. A table row is its own block. Everything under a `Passed` heading
is dropped up to the next heading, so a pass bullet never counts. A block
under a `### Reviewer N` heading carries that heading, so the `reviewer`
regex credits it. An arm hits on a majority of its N samples. Write
`reviewer` as `Reviewer 7|R7|Sustainab`, because models name a reviewer both
ways.

Two control expectations, picked per signal by the case file:

| `control` | Passes when | Use it for |
|---|---|---|
| `fewer` | treatment hits, and control has fewer hits than treatment; the control count is info | a planted gap the old text may also notice now and then |
| `miss` | control misses on the majority | a hard check that the old text never raises it |

The quiet case uses a hard `treatment: miss`: no numbered finding tagged
Reviewer 7 on a short-lived spec.

A `fewer` signal is only meaningful evidence when `<base-ref>` predates the
capability the signal names. Run it against a base that already carries that
capability, and control ties or beats treatment, so the signal fails by
construction, not from a regression: `history/2026-10-27:docs/verification/r7-quiet-calibration.md`
hit exactly this, three `-any` signals FAILing against `origin/master` because
master already carried the sustainability lens the fix under test only
reworded one branch of. Pick a base before the lens landed, or drop the
`fewer` signal for that base and keep the hard `hit`/`miss` signals, which
carry no such assumption. When every `fewer` signal in a run shows no gap
between arms (and at least one ran, and treatment itself hit the majority --
a treatment miss is its own regression, not a base problem), the script
prints one line after the table: `note: all <n> 'fewer' signals show no gap
between arms; base <base-ref> may already carry what they assume it
predates`. It never changes the exit code.

One model plays every reviewer inline, in a single context, from a header
that says to run no tools. The real command dispatches reviewers as separate
subagents. A PASS is evidence about the prompt text, not about a production
run of the command.

| Exit | Meaning |
|---|---|
| 0 | every signal held on a live run |
| 1 | one or more signals failed; the verdict names them |
| 2 | a sample failed (claude missing, non-zero exit, `is_error`, empty result); the run stops at the first one and scores nothing |
| 3 | dry run, no `--live` |
| 64 | usage, including a bad ref, a path missing at the ref, identical control and treatment text, and an even `--samples` |

Every call carries `--max-budget-usd 1`. The summary names the samples
directory, the base ref and its sha, the first 12 hex of each arm's text
sha256, and the cost. Read the samples before you trust a FAIL or a PASS:
the grep checks that a block names a thing, not that the finding is right.
Cost: about $0.06 per call for `spec-validate.md` on sonnet; the SPEC-314
case is 3 calls at N=1.

## Tests

```sh
python3 tests/test_bench.py   # runner: hashing, scoring, summarize/diff, HTML render
python3 tests/test_events.py  # event protocol: state machine, ledger adapter, roundtrip
bash ../../tests/test-lens-eval.sh   # lens-eval, stub claude on PATH
```

Offline self-checks, no model calls.
