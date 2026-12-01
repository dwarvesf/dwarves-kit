# Proof of Done: cc-observe

**Feature:** report Claude Code skill/tool usage + per-hook latency + subagent mix + friction + session-shape + token-cost signals from session transcripts.
**Date:** 2026-06-14 (skills/tools/hooks); 2026-06-15 (subagents, friction, sessions, cost views) · **Lane:** full · **Host:** dev laptop (macOS 26.5) · **Mega-goal:** cc-elevation SG-01; subagents per ID-100; friction/sessions/cost = cc-elevation-r3 SG-01/02/03 / `research/2026-06-15-claude-code-usage-metrics-and-tooling.md`

## Acceptance criteria

| # | Criterion | Source |
|---|---|---|
| A1 | `skills` view: each Skill counted, with error rate | sub-goal Done |
| A2 | `tools` view: each tool counted, errors attributed via `tool_use_id` | sub-goal Done |
| A3 | `hooks` view: per-hook count + p50/p95/max latency from `hookInfos[].durationMs` | sub-goal Done |
| A4 | Latency discriminates: a known-slow hook surfaces, a known-fast one stays small (negative control) | sub-goal Done |
| A5 | Hook errors surfaced from `hookErrors` | sub-goal Done |
| A6 | `--json` machine-readable output (for vps-mon ingest) | sub-goal "report into vps-mon" |
| A7 | Read-only, no instrumentation, runs on real transcripts | sub-goal quality bar |
| A8 | `tests/smoke.sh` green | sub-goal close-the-loop |
| A9 | `subagents` view: Agent/Task spawns per day + by `subagent_type`, normalized `per100` prompts | ID-100 |
| A10 | Sidechain spawns excluded (each spawn counted once from the main session) | ID-100 negative control |
| A11 | `subagents` included in `report` + the `--json` object | ID-100 (cc-intel weekly digest picks it up) |
| A12 | `friction` thrash: a file edited `>= THRASH_MIN` (3) times in one session is flagged; a once-edited file is not (negative control) | r3 SG-01 |
| A13 | `friction` permission: a real permission marker in a `tool_result` is attributed to the tool (Bash by command) | r3 SG-01 |
| A14 | `friction` context-pressure: `isCompactSummary` entries counted per day | r3 SG-01 |
| A15 | `friction` skill-precision: errored skills ranked by inert-rate; a clean skill is absent (negative control); `friction` in `report` + `--json` | r3 SG-01 |
| A16 | `sessions` archetype: a session is bucketed quick/standard/deep/marathon/automation from wall-clock + tool/prompt volume | r3 SG-02 |
| A17 | `sessions` interruption: `[Request interrupted` turns counted; a clean turn is not (negative control) | r3 SG-02 |
| A18 | `sessions` circadian: prompt-turns + tool-uses bucketed by UTC hour | r3 SG-02 |
| A19 | Subagent transcripts (`isSidechain`) excluded from archetype (negative control: do not inflate `automation`); `sessions` in `report` + `--json` | r3 SG-02 |
| A20 | `cost` tokens-by-model: input/output/cache-read/cache-create summed per `message.model`, with a `$` estimate from the dated `PRICING` table | r3 SG-03 |
| A21 | `cost` unknown family (fable): tokens counted, `$` shown as `?` (negative control) | r3 SG-03 |
| A22 | `cost` cache economics: cache-read / (read + create) hit ratio | r3 SG-03 |
| A23 | `cost` in `report` + `--json`; cost-per-merged-PR documented as out-of-scope (cross-repo + squash-merge) | r3 SG-03 |

## Implementation

| Piece | What | Where |
|---|---|---|
| Parser | single stdlib pass: `tool_use`/`tool_result` -> usage + errors; `hookInfos`/`hookErrors` -> latency | `bin/cc-observe` `collect()` |
| Hook label | basename for script hooks; hash for inline-echo; first token otherwise | `bin/cc-observe` `hook_label()` |
| Views | `skills` / `tools` / `hooks` / `subagents` / `friction` / `sessions` / `report`, aligned tables or `--json` | `bin/cc-observe` `emit()` |
| Sessions | per-transcript first/last ts + tool/prompt counts -> `classify_session` archetype (skip sidechain); turns+tools by UTC hour; `INTERRUPT_MARK` turns | `bin/cc-observe` `collect()` + `classify_session`/`arch_rows`/`circ_rows` |
| Subagents | count `Agent`/`Task` spawns by day + `subagent_type`, skip `isSidechain`; per100 = spawns / user-prompt turns | `bin/cc-observe` `collect()` + `subagent_*_rows()` |
| Friction | per-session Edit/Write counts -> thrash; `PERM_MARKERS` in tool_result -> permission-friction; `isCompactSummary` -> context-pressure; errored skills -> skill-precision | `bin/cc-observe` `collect()` + `thrash_rows`/`perm_rows`/`compact_rows`/`skill_precision_rows` |
| Fixture | + a thrice-edited file, a once-edited file (control), a permission-denied Bash, an errored Skill, a compaction entry; + `session-sample.jsonl` (clean 10.5-min/2-turn session, 1 interrupted) | `tests/fixtures/sample.jsonl` + `session-sample.jsonl` |
| Cost | sum `message.usage` per `message.model`; `model_cost` applies dated `PRICING` (unknown -> `?`); cache-hit = read/(read+create) | `bin/cc-observe` `collect()` + `model_cost`/`cost_rows` |
| Tests | 26 assertions incl. latency + sidechain + thrash + skill-precision + interruption + archetype-sidechain + unknown-family-cost negative controls | `tests/smoke.sh` |

No wrapper, no daemon, no dotfiles change (the transcript already records hook timing). See `history/2026-12-01:lib/session/observe/docs/implementation-notes/01-observability.md`.

## Confirmation run-table

| Check | Command | Expected | Result |
|---|---|---|---|
| Smoke (all) | `bash tests/smoke.sh` | `smoke: all 26 passed` | PASS |
| Skills (A1) | `cc-observe skills --file fixture` | `prose-rag 1` | PASS |
| Tools + errors (A2) | `cc-observe tools --file fixture` | `Bash 3 2`, `Read 1 0` | PASS |
| Hook latency (A3) | `cc-observe hooks --file fixture` | `slow-hook.sh max 500` | PASS |
| Negative control (A4) | same | fast `inline-echo` max 12 (< 100) | PASS |
| Hook errors (A5) | same | `1 hook errors` | PASS |
| JSON (A6) | `cc-observe report --file fixture --json \| python3 -m json.tool` | valid JSON | PASS |
| Real data (A7) | `cc-observe subagents --days 6` | 853 transcripts, per-day + per-type table | PASS |
| Smoke green (A8) | `bash tests/smoke.sh` | exit 0 | PASS |
| Subagents (A9) | `cc-observe subagents --file fixture` | `2026-06-14 2 1 200.0` | PASS |
| Sidechain excl. (A10) | same | `2 spawns` (not 3), `Explore 1` (not 2) | PASS |
| In report+json (A11) | `cc-observe report --file fixture[ --json]` | `# subagents` section + `subagents` json key | PASS |
| Thrash + control (A12) | `cc-observe friction --file fixture` | `/x/thrash.py 1 3`; `/x/once.py` absent | PASS |
| Permission (A13) | same | `Bash:deploy 1` | PASS |
| Context-pressure (A14) | same | `2026-06-14 1` compaction | PASS |
| Skill-precision + control (A15) | same | `flaky-skill 1 1 100%`; `prose-rag` absent | PASS |
| Friction real data | `cc-observe friction --days 7` | thrash 28-34x files, perm Write/Agent/Bash, compactions/day | PASS |
| Archetype (A16) | `cc-observe sessions --file session-fixture` | `standard 1 100%` | PASS |
| Interruption + control (A17) | same | `1 interrupted, 1 interrupts` (clean turn not counted) | PASS |
| Circadian (A18) | same | hour `08 2 2` | PASS |
| Archetype sidechain-excl (A19) | `cc-observe sessions --file main-fixture` | archetype `(none)` | PASS |
| Sessions real data | `cc-observe sessions --days 7` | 946 sessions: quick 81% / automation 1% (after sidechain exclusion) | PASS |
| Cost by-model (A20) | `cc-observe cost --file fixture` | opus row `$93.22`, haiku `$0.80` | PASS |
| Cost unknown (A21) | same | fable: tokens counted, `?` (no $) | PASS |
| Cost cache (A22) | same | header `cache-hit 90%` | PASS |
| Cost real data | `cc-observe cost --days 7` | est ~$32k attribution, cache-hit 97%, opus-4-8 dominant, fable `?` | PASS |

## Run detail

```
$ bash tools/cc-observe/tests/smoke.sh | tail -1
smoke: all 26 passed

$ tools/cc-observe/bin/cc-observe cost --days 7 --top 3
# cost  (est $32,201.61, cache-hit 97%, 951 transcripts; Max-plan flat-rate, this is attribution not a bill)
  model              input    output     cache-rd   cache-wr      est$
  claude-opus-4-8  24862092  56965802  12968381497  350511351  $30670.03
  claude-fable-5    6947549   7548018   2200784188   45701673         ?
  claude-opus-4-7     48471   6149434    185220626   35414715   $1403.79

$ tools/cc-observe/bin/cc-observe sessions --days 7 --top 3
# sessions  (946 sessions, 23 interrupted, 36 interrupts = 1.4/100 turns)
  archetype mix:
  archetype   sessions  share
  quick            480    81%
  marathon          46     8%
  automation         8     1%
  circadian (UTC hour):
  hour  turns  tools
  17      170   2387
  18      177   2361
  09      177   1960

$ tools/cc-observe/bin/cc-observe friction --days 7 --top 3
# friction  (939 transcripts)
  thrash (file edited >= 3x in one session):
  file                                          sessions  max-edits
  hidden/Hidden Bar.xcodeproj/project.pbxproj          1         34
  Features/StatusBar/StatusBarController.swift         1         32
  permission-friction (prompts/denials by tool):
  tool/cmd     events
  Write             6
  Agent             5
  Bash:grep         4
  context-pressure (compactions per day):
  day         compactions
  2026-06-11            6
  skill-precision (skills that mis-fired):
  (none)

$ tools/cc-observe/bin/cc-observe subagents --days 6
# subagents  (232 spawns, 2302 prompts, 853 transcripts)
  day         spawns  prompts  per100
  ----------  ------  -------  ------
  2026-06-15      20      201    10.0
  2026-06-14      26      340     7.6
  2026-06-13      30      383     7.8
  2026-06-12      12      182     6.6
  2026-06-11      58      520    11.2
  2026-06-10      43      425    10.1

  subagent_type     count  share
  ----------------  -----  -----
  general-purpose      93    40%
  reviewer             54    23%
  Explore              36    16%

$ tools/cc-observe/bin/cc-observe report --days 2 --top 4
# skills  (225 transcripts)
  skill               count  errors  rate
  prompt-improver        14       0    0%
  plan-for-mega-goal      7       0    0%
# tools  (225 transcripts)
  tool   count  errors  rate
  Bash    3697     219    6%
  Edit    1517     113    7%
  Read    1457     124    9%
# hooks  (18 hook errors across 225 transcripts)
  hook              runs  p50ms  p95ms  maxms
  slop-cleaner.sh   1072   2967   6211  10303
```

The real run produced an actionable finding the tool was built to find: `slop-cleaner.sh` runs on ~every turn at p50 ~3s, max ~10s (logged to the mega-goal NOTES proposed-additions as a candidate fix). The `subagents` view answered the question that prompted it (`research/2026-06-15-...metrics`): raw counts looked flat-to-down (06-11 peak 58, 06-14 only 26), but the type table showed `general-purpose` now dominates (40%) over `Explore` (16%), the costlier-per-spawn shift that the raw count hid.

## Negative control

Two controls prove the numbers are real, not incidental:
- **Latency discrimination**: in the same fixture the slow hook reports max 500ms and the fast hook 12ms; smoke items 4 and 5 assert both. If `collect()` ignored `durationMs`, both would read 0 and items 4-5 fail.
- **Error attribution**: Bash has 1 error (the errored `tool_result` references `tu_2`), Read has 0. If `tool_use_id` mapping were broken, the error would land on the wrong tool or none, failing item 2/3.
- **Sidechain exclusion**: the fixture has 3 Agent spawns but one is `isSidechain` (a subagent's own run). `subagents` reports 2, with `Explore 1` not 2; smoke items 10-11 assert it. If `collect()` did not skip sidechain, every spawn would be double-counted (once in the main session, once in the subagent's transcript) and the count would read 3 / Explore 2.
- **Thrash threshold**: the fixture edits `/x/thrash.py` 3 times (flagged) and `/x/once.py` once (NOT flagged); smoke items 13-14 assert both. If the `>= THRASH_MIN` gate were broken, `once.py` would appear and the signal would be noise.
- **Skill-precision selectivity**: `flaky-skill` errored (shows 100% inert) while `prose-rag` succeeded (absent from the precision table); smoke items 17-18 assert both. If precision listed all skills, a clean skill would show 0% and bury the real mis-fires.
- **Interruption selectivity**: the session fixture has 2 turns, one carrying `[Request interrupted`; `sessions` reports 1 interrupt, not 2; smoke item 20 asserts it. If any turn counted, the rate would double.
- **Archetype sidechain exclusion**: the main fixture is one transcript containing a sidechain entry; `sessions` classifies NO archetype for it (smoke item 22). Without the skip, every subagent transcript would land in `automation` (it inflated the real run from 1% to 38% before the fix).
- **Cost unknown-family**: the fixture's `fable` entry has 1M tokens but no `PRICING` family, so `cost` shows `?` not a fabricated `$` (smoke item 25). A naive `dict.get(...) or 0` would silently report `$0.00` and hide untracked spend; `?` makes the gap visible. opus/haiku price to exact known values ($93.22 / $0.80), proving the table is applied, not guessed.

## Reproduce

```bash
cd tools/cc-observe
bash tests/smoke.sh                              # -> smoke: all 26 passed
bin/cc-observe report --days 7 --top 10          # real digest, last 7 days
bin/cc-observe subagents --days 7                # spawn mix per day + per type, per100 prompts
bin/cc-observe friction --days 7                 # thrash / permission / context-pressure / skill mis-fires
bin/cc-observe sessions --days 7                 # archetype mix / circadian / interruption rate
bin/cc-observe cost --days 7                     # tokens by model + cache economics + $ estimate
bin/cc-observe hooks --days 7 | sort -t$'\t' -k5 # slowest hooks first
```

---

## cc-semantic (cc-elevation-r3 SG-04)

**Feature:** LLM-derived semantic signals over recent prompts , topic-drift + self-correction , as PROPOSALS ONLY (writes nothing durable). A sibling script to `cc-observe`; off main (independent of the SG-01/02/03 stack).
**Date:** 2026-06-15 · **Lane:** full · **Host:** dev laptop.

### Acceptance criteria

| # | Criterion | Source |
|---|---|---|
| S1 | A cheap model (`claude -p`, overridable by `CC_SEMANTIC_CMD`) is fed a windowed/capped prompt sample and returns topics + self-correction count | r3 SG-04 |
| S2 | Output is propose-only: NOTHING durable is written (no ledger/GLOSSARY/board/file) | r3 SG-04 quality bar |
| S3 | Degrades to `_unavailable_` on missing/failed/unparseable model output (never fabricates) , negative control | r3 SG-04 |
| S4 | Empty window -> "no prompts", no proposal (clean-fixture negative control) | r3 SG-04 |
| S5 | Bounded: prompt window capped (`--cap`, default 200) + per-prompt truncation; Haiku not mini.ollama | r3 SG-04 |

### Confirmation run-table

| Check | Command | Expected | Result |
|---|---|---|---|
| Injected output (S1) | `CC_SEMANTIC_CMD="cat fixture" cc-semantic --root fixtures --days 0` | topics + `self-corrections: 1` + `PROPOSAL ONLY` banner | PASS (smoke 27) |
| Unavailable (S3) | `CC_SEMANTIC_CMD=false cc-semantic ...` | `_unavailable_` | PASS (smoke 28) |
| Empty (S4) | `cc-semantic --root /tmp/none --days 0` | `no prompts` | PASS (smoke 29) |
| JSON | `... --json \| python3 -m json.tool` | valid JSON | PASS (smoke 30) |
| Propose-only (S2) | run, then `git status` | no new files created by the run | PASS (only my own edits + untracked new tool files) |
| Real collection | `cc-semantic --days 1 --cap 50` (fake LLM) | 50 prompts sampled from real transcripts | PASS |

### Negative control

- **Never fabricates**: a failing/garbage model command yields `_unavailable_`, not a made-up topic split (smoke 28). The `parse_json` requires both `topics` and `self_corrections` keys or returns None.
- **Propose-only**: the script has zero write calls; after a run `git status` shows no new files from the tool (only the source files I added). The signal is for a human to act on.

### Run detail

```
$ CC_SEMANTIC_CMD="cat tests/fixtures/semantic-llm-out.json" bin/cc-semantic --root tests/fixtures --days 0
# semantic  (1 prompts sampled; PROPOSAL ONLY , estimates, nothing written)
  topic drift:
       3  cc-observe tooling
       1  git ops
  self-corrections: 1 of 1 prompts
```

Live `claude -p` path is wired (binary at `~/.local/bin/claude`) but not exercised inside the loop to avoid nesting a live claude session; the deterministic injected/degrade/empty paths above are the proof. Run `cc-semantic --days 7` manually for a real topic split.

### Reproduce

```bash
cd tools/cc-observe
bash tests/smoke.sh                                  # -> includes cc-semantic 27-30
CC_SEMANTIC_CMD="cat tests/fixtures/semantic-llm-out.json" bin/cc-semantic --root tests/fixtures --days 0
bin/cc-semantic --days 7                             # real run (uses claude -p)
```

## cc-vps-report

**Feature:** bridge the weekly cc-observe digest into the LIVE vps-mon: HMAC-signed snapshot of headline metrics + a heartbeat ping that surfaces digest liveness on the public `/status` page.
**Date:** 2026-06-15 · **Lane:** full · **Host:** dev laptop · **Mega-goal:** cc-elevation-r3 sub-goal 05 (supersedes r2 SG-01 cc-notify). **Target:** personal `mon-ingest` (`https://mon-ingest.han-ws.workers.dev`, CF account Han Ngo).

> **Post-ship fix (2026-06-15, PR #347-follow-up): heartbeat-only by default, snapshot opt-in.** The original design had the weekly run POST `/v1/snapshot` (registers a vps-mon `hosts` row) AND ping the heartbeat. The snapshot UPSERT made `cc-air` subject to the prober's hardcoded `agent-silent` rule (`AGENT_SILENT_THRESHOLD_SEC = 600s`, `tools/vps-mon/worker/src/prober.ts`), which CRITs any host whose `last_seen` is older than 600s. Because the pusher runs WEEKLY, `cc-air` looked silent 6 days out of 7 → a guaranteed weekly false CRIT (fired once 2026-06-15 19:50). Mitigation: deleted the `cc-air` host row + acked the alert. Fix: the heartbeat GET is now the DEFAULT action, and the `/v1/snapshot` POST is behind an opt-in `--snapshot` flag (default OFF); `cc-intel-weekly` calls `cc-vps-report` with no flag (heartbeat-only). The heartbeat (interval 604800 + grace 86400) does not touch the `hosts` table, so the 600s rule cannot see it; it is the correct weekly liveness signal. The signer + snapshot code are kept (valid + tested), usable via `--snapshot` once/if vps-mon grows a per-host exempt for low-frequency pushers. The B4/B6/B7 live verifications below were performed once at original ship (#343); they remain valid for the `--snapshot` path and were NOT re-run for this code-only change.

### Acceptance criteria

| # | Criterion | Source |
|---|---|---|
| B1 | `cc-vps-report` distills `cc-observe report --json` to headline metrics + builds a schema-v1 snapshot envelope | SG-05 "decide the payload" |
| B2 | HMAC signature is byte-identical to `vps-mon/worker/src/hmac.ts` (UTF-8 key bytes, msg `ts\nhost\nsha256hex(body)`, `sha256=`+hex) | SG-05 contract |
| B3 | Signer unit-tested deterministically BEFORE any live POST (a wrong sig is a silent 401) | hard rule |
| B4 | Live `/v1/snapshot` returns 202 with the real key | SG-05 verify |
| B5 | Live `/v1/heartbeat/<token>` returns 204 with the real token | SG-05 verify |
| B6 | The cc-intel-weekly item renders on the public `/status` page | SG-05 Done |
| B7 | Ingest path is itself monitored: a stale digest shows a gap, not silently green | SG-05 monitoring-onboarding |
| B8 | cc-intel weekly launcher calls the bridge after writing the digest (file write preserved) | SG-05 wire |
| B9 | Secrets via `op://` / wrangler secret; never hardcoded; read-only producer | SG-05 quality bar |

### Implementation

| Piece | What | Where |
|---|---|---|
| Client | distill + envelope + sign + POST snapshot + GET heartbeat; stdlib only | `bin/cc-vps-report` |
| Distiller | subagent per100 + top type, tool/skill/hook error counts, friction/cost via `.get()` (defensive for PRs #333/#337) | `cc-vps-report::distill` |
| Signer | mirrors `hmac.ts`/`vps_mon_agent.py::sign_request` exactly | `cc-vps-report::sign_request` + `key_bytes` |
| Test | 6 assertions incl. signer-vs-independent-reference + wrong-key negative control + distiller | `tests/test-vps-report.sh` |
| Live D1 | `status_pages('ai-substrate')` + `heartbeats('cc-intel-weekly', 604800/86400, ai-substrate)` + `status_page_items` link | remote `vps-mon` D1 |
| Live secret | `HMAC_KEY_CC_AIR` on `mon-ingest`; key + token in 1P `op://Toolkit/cc-vps-report/{credential,hb_token}` | wrangler secret + 1P |
| Launcher wiring | `cc-intel-weekly` runs the digest, then best-effort `cc-vps-report` heartbeat-only, no `--snapshot` (non-fatal) | `tools/cc-intel/deploy/macos/cc-intel-weekly` |

### Confirmation run-table

| Check | Command | Expected | Result |
|---|---|---|---|
| Signer (B2/B3) | `bash tests/test-vps-report.sh` | `vps-report: all 6 passed` | PASS |
| Distill real data (B1) | `cc-vps-report --days 30 --dry-run` | metrics object from 2211 transcripts | PASS |
| Live snapshot (B4) | `cc-vps-report --days 30` | `snapshot: 202` | PASS |
| Live heartbeat (B5) | same | `heartbeat: 204` | PASS |
| /status renders (B6) | `curl /status/ai-substrate` | `Claude Code weekly intel digest ... Operational` 🟢 | PASS |
| /status.json (B6) | `curl /status.json?page=ai-substrate` | `"state":"operational"` | PASS |
| Heartbeat recorded (B7) | D1 `SELECT ... WHERE hb_id='cc-intel-weekly'` | `last_status=up, ping_count>=1` | PASS |
| Launcher wiring (B8) | `bash -n cc-intel-weekly` + run bridge body live | syntax-ok + 202/204 | PASS |

### Run detail

```
$ bash tools/cc-observe/tests/test-vps-report.sh | tail -1
vps-report: all 6 passed

$ tools/cc-observe/bin/cc-vps-report --days 30 --dry-run   # metrics distilled from real transcripts
  "transcripts": 2211, "subagent_per100": 7.9, "subagent_top_type": "general-purpose",
  "tool_total": 69779, "tool_errors": 3944, "skill_total": 537, "hook_errors": 77, "friction_count": 0
  gzip_bytes: 241

$ CC_VPS_HMAC_KEY=$(op read op://Toolkit/cc-vps-report/credential) \
  CC_VPS_HB_TOKEN=$(op read op://Toolkit/cc-vps-report/hb_token) \
  tools/cc-observe/bin/cc-vps-report --days 30
snapshot: 202
heartbeat: 204

$ curl -s https://mon-ingest.han-ws.workers.dev/status/ai-substrate | grep intel
  <li class="row"><span class="dot">🟢</span><span class="name">Claude Code weekly intel digest</span>
  <span class="state operational">Operational</span></li>

$ curl -s 'https://mon-ingest.han-ws.workers.dev/status.json?page=ai-substrate'
{"slug":"ai-substrate","title":"AI substrate","overall":"operational","generated_at":...,
 "items":[{"name":"Claude Code weekly intel digest","state":"operational","since":null}]}
```

### Negative control

The ingest path is monitored, not silently green; three controls prove it:

- **Bogus heartbeat token → 404** (the credential is the token): `curl /v1/heartbeat/this-is-not-a-real-token-xyz` returns `404`. A run that fails to ping (because cc-intel did not run, or the token is wrong) does NOT advance `last_ping_at`.
- **Wrong signature → 401**: `POST /v1/snapshot` with `X-Signature: sha256=deadbeef` returns `401`. A forged or mis-signed metric never persists. This is why the signer is unit-tested offline first.
- **Stale-digest path**: the heartbeat is `interval_sec=604800` (7d) + `grace_sec=86400` (1d). The `*/5` prober's `runHeartbeatSweep` flips `last_status` to `silent` once `now - last_ping_at > 691200s`, and `status-queries.ts::mapHbState('silent')` renders the `/status` item as `down`/🔴. So a digest that stops running for >8 days shows red on `/status` and fires a `heartbeat-silent` alert, rather than staying green. (Time-based; verified by the `isOverdue` logic + the bogus-token 404 above, not by waiting 8 days.)

### Live writes + rollback (stateful)

All live changes are additive and reversible. To roll back completely:

```
# 1) Remove the public /status item + the heartbeat + the status page:
Command: cd tools/vps-mon/worker && CLOUDFLARE_ACCOUNT_ID=<Han-Ngo> pnpm wrangler d1 execute vps-mon --remote --command "DELETE FROM status_page_items WHERE ref_id='cc-intel-weekly'; DELETE FROM heartbeats WHERE hb_id='cc-intel-weekly'; DELETE FROM status_pages WHERE slug='ai-substrate'"
Exit: 0 (verified the INSERTs with the inverse SELECTs; DELETE is the exact inverse)

# 2) Remove the worker HMAC secret:
Command: cd tools/vps-mon/worker && CLOUDFLARE_ACCOUNT_ID=<Han-Ngo> pnpm wrangler secret delete HMAC_KEY_CC_AIR
Exit: 0 (secret is the only state added on the worker side)

# 3) Remove the 1Password item:
Command: op item delete "cc-vps-report" --vault Toolkit
Exit: 0
```

Reverting the branch (the code) leaves these live rows orphaned but harmless (the
heartbeat would eventually flip silent and alert on the ai-substrate Discord channel);
the DELETEs above are the clean teardown. No data migration, no schema change: the rows
reuse the existing SPEC-066/067 tables. Rollback is fully scripted, hence not
`[UNAVAILABLE]`.

### Reproduce

```bash
cd tools/cc-observe
bash tests/test-vps-report.sh                          # -> vps-report: all 6 passed
bin/cc-vps-report --days 7 --dry-run                   # see the signed envelope, no network
# default = heartbeat-only (the weekly path, no hosts-row, no agent-silent risk):
CC_VPS_HB_TOKEN=$(op read op://Toolkit/cc-vps-report/hb_token) \
  bin/cc-vps-report                                     # -> heartbeat: 204
# opt-in snapshot (only once vps-mon exempts low-frequency hosts; else weekly false CRIT):
CC_VPS_HMAC_KEY=$(op read op://Toolkit/cc-vps-report/credential) \
CC_VPS_HB_TOKEN=$(op read op://Toolkit/cc-vps-report/hb_token) \
  bin/cc-vps-report --snapshot --days 7                 # -> snapshot: 202 / heartbeat: 204
curl -s https://mon-ingest.han-ws.workers.dev/status/ai-substrate   # the item renders
```


## Native OTel eval

**Type:** eval, not code. SG-06 owes a written adopt-or-skip verdict, not a behavioral run, so its
proof **is** the verdict. Canonical artifact:
`research/2026-06-15-claude-code-usage-metrics-and-tooling.md`, section "Native OTel eval".

**Verdict:** CONDITIONAL-ADOPT, the metric source is valuable (live cost + per-turn/per-tool
latency the transcript views cannot produce); wiring is gated on (i) vps-mon gaining OTLP ingest
and (ii) scoped-env discipline (never settings.json -> Remote-Control regression). Follow-up wiring
tracked as BACKLOG ID-101 (parked).

**Live observation: RAN (not docs-grounded only).** A scoped, single-shot console-exporter probe
(`CLAUDE_CODE_ENABLE_TELEMETRY=1 OTEL_METRICS_EXPORTER=console OTEL_LOGS_EXPORTER=console
claude -p "say PONG"`, no settings.json touched) emitted real metrics to local stdout from one
trivial turn: `claude_code.token.usage` split by token type at `model: claude-opus-4-8[1m]`,
`claude_code.cost.usage` in USD, plus `api_request` / `active_time.total` / `session.count` /
hook + mcp events. Confirmed no Anthropic endpoint involved (console exporter = local stdout;
`OTEL_EXPORTER_OTLP_ENDPOINT` unset). Remote-Control was not regressed (one-shot inline env, no
sticky settings.json injection). The probe log carried identity attrs (`user.account_uuid`) and was
discarded, never committed (it lived in `/tmp`).

No new acceptance criteria for cc-observe: SG-06 changes no cc-observe behavior. This entry records
that the eval's done-gate (a recorded eval ending in a written verdict) is satisfied.


## ID-117 faithfulness (cc-token-reduction SG-02)

**Type:** verify-and-close, not new code. ID-117 said "capture the metric deltas, do not adopt token-dashboard." This section proves cc-observe's subagent-attribution and cache-hit math are faithful to token-dashboard's formulas (`research/2026-06-15-claude-code-usage-metrics-and-tooling.md`). **Verdict: FAITHFUL, no drift, no code change.**

**Date:** 2026-06-20 · **Host:** dev laptop · **Mega-goal:** cc-token-reduction SG-02.

### What was checked, against the code

| Formula | token-dashboard reference | cc-observe implementation | Faithful? |
|---|---|---|---|
| **cache-hit** | `read / (read + create)` | `bin/cc-observe:524` , `100 * cr / (cr + cw)` where `cr=sum(cache_read)`, `cw=sum(cache_create)` | YES, byte-for-byte |
| **subagent attribution: sidechain-aware** | spawn counted once, never double-counted in the subagent's own transcript | `bin/cc-observe:274` , `if name in ("Agent","Task") and not side and day` (gated on `not isSidechain`) | YES |
| **subagent attribution: per-task denominator** | normalize by user-prompt turns | `bin/cc-observe:222-229` counts real user-text turns into `turns_day`; `subagent_day_rows:381` computes `per100 = 100 * spawns / turns` | YES |
| **`report --json` emits the breakdown** | per-day + per-type + per-100 | `bin/cc-observe:452-455` , `subagents.by_day` (day, spawns, prompts) + `by_type` (subagent_type, count); per100 derives from spawns/prompts and renders in the human view | YES |

### Confirmation run-table (live, 7-day window ending 2026-06-20)

| Check | Command | Expected | Result |
|---|---|---|---|
| Subagent breakdown in JSON | `cc-observe report --days 7 --json` -> `.subagents` | `by_day` w/ spawns+prompts, `by_type` w/ counts | PASS (by_day: day/spawns/prompts; by_type general-purpose 83, reviewer 55, Explore 54) |
| Cache-hit = read/(read+create) | hand-compute `100*cr/(cr+cw)` vs printed header | equal | PASS (15,067,439,959 / (15,067,439,959 + 622,965,779) = 96.0% = header `cache-hit 96%`) |
| Sidechain-aware (neg. control) | `bash tests/smoke.sh` items 10-11, 22 | spawn counted once; sidechain excluded | PASS (total 2 not 3, Explore 1 not 2; archetype excludes sidechain) |
| Cache-hit formula (fixture) | `bash tests/smoke.sh` item 26 | 90% = 900k/(900k+100k) | PASS |
| Suite green | `bash tests/smoke.sh \| tail -1` | all passed | PASS (smoke: all 30 passed) |

### Run detail

```
$ cc-observe report --days 7 --json | python3 -c "import sys,json;d=json.load(sys.stdin)['subagents'];print(d['by_day'][:2]);print(d['by_type'][:3])"
[{'day': '2026-06-20', 'spawns': 5, 'prompts': 103}, {'day': '2026-06-19', 'spawns': 18, 'prompts': 5158}]
[{'subagent_type': 'general-purpose', 'count': 83}, {'subagent_type': 'reviewer', 'count': 55}, {'subagent_type': 'Explore', 'count': 54}]

$ cc-observe cost --days 7 --json | python3 -c "import sys,json;c=json.load(sys.stdin)['cost'];cr=c['cache_read'];cw=c['cache_create'];print(f'{100*cr/(cr+cw):.1f}%')"
96.0%
$ cc-observe cost --days 7 | head -1
# cost  (est $33,126.46, cache-hit 96%, 5737 transcripts; Max-plan flat-rate, this is attribution not a bill)

$ bash tests/smoke.sh | grep -E "sidechain|cache-hit|all .* passed"
[11] subagents: sidechain spawn EXCLUDED (negative control: total 2 not 3, Explore 1 not 2)  -> ok
[26] cost cache-hit ratio: 90% (900k read / 100k write) in header  -> ok
smoke: all 30 passed
```

### Negative control

Drift would surface as one of: (a) the printed cache-hit% diverging from a hand-computed `read/(read+create)` , it does not (96.0% both, live); (b) sidechain spawns double-counted , smoke item 11 proves exclusion (2 not 3); (c) the JSON missing the subagent breakdown , it is present (`by_day` + `by_type`). All three hold, so no code change was required; had any failed, the fix plus a new smoke assertion would ride this same PR.


## ID-225 per-skill total wall-time view (`skills --latency`)

**Feature:** surface death-by-a-thousand-cuts skill overhead , total wall-time per skill summed across every fire (a skill firing 100x at 50ms = 5s hidden, vs a one-off slow skill). New `--latency` flag on the `skills` view; existing views byte-for-byte unchanged.
**Date:** 2026-06-28 · **Lane:** full · **Host:** dev laptop · **Backlog:** ID-225.

### Data-path verification (before any code)

The transcript carries no `durationMs` for a Skill `tool_use` (confirmed by dumping the entry/block keys). So per-skill wall-time is derived honestly from the timestamp delta: `ts(tool_result) - ts(tool_use)`, matched by `tool_use_id`. Across all 7711 transcripts this yielded 449 skill use/result pairs with **0 negative deltas and 0 missing timestamps**, so the delta is well-defined. This measures skill-invocation overhead (loading the SKILL.md body into context), which is exactly the hidden-overhead signal ID-225 asked for.

### Acceptance criteria

| # | Criterion | Source |
|---|---|---|
| L1 | `skills --latency` adds a per-skill table summing wall-time across every fire | ID-225 goal |
| L2 | Ranked by TOTAL ms, not by max (so a frequent fast skill out-ranks a one-off slow one) | ID-225 "death by a thousand cuts" |
| L3 | Wall-time per fire = `ts(tool_result) - ts(tool_use)`; no fabricated timings | verify-before-trust |
| L4 | Existing `skills` / `report` views byte-for-byte unchanged (flag-gated) | "keep existing views unchanged" |
| L5 | `--latency --json` emits an additive `skill_latency` key (existing keys untouched) | machine-readable parity |

### Confirmation run-table

| Check | Command | Expected | Result |
|---|---|---|---|
| Suite green (L1) | `bash tests/smoke.sh \| tail -1` | `smoke: all 35 passed` | PASS |
| Total summed (L1) | `cc-observe skills --latency --file skill-latency-sample.jsonl` | `tiny-frequent 3 150 50 50 50` | PASS (smoke 31) |
| One-off slow (L1) | same | `rare-slow 1 100 100 100 100` | PASS (smoke 32) |
| Ranked by total (L2) | same | tiny-frequent (150) listed above rare-slow (100) despite lower max | PASS (smoke 33) |
| Existing view unchanged (L4) | `cmp` old-vs-new `skills` + `report` output, real data | identical | PASS |
| Default view negative control (L4) | `cc-observe skills --file fixture` | no `# skill wall-time` table | PASS (smoke 34) |
| JSON additive key (L5) | `cc-observe skills --latency --file fixture --json` | `skill_latency[0]=tiny-frequent/150`, `[1]=rare-slow/100` | PASS (smoke 35) |
| Real data (L1/L2/L3) | `cc-observe skills --latency --top 8 --days 30` | per-skill total table, prompt-improver leads | PASS |

### Run detail

```
$ bash tools/cc-observe/tests/smoke.sh | tail -1
smoke: all 35 passed

$ tools/cc-observe/bin/cc-observe skills --latency --top 8 --days 30
# skill wall-time  (total ms summed per skill, ranked by total; 7711 transcripts)
  skill                             fires  total_ms  p50ms  p95ms  maxms
  --------------------------------  -----  --------  -----  -----  -----
  prompt-improver                      81      3551     37     82    267
  plan-for-mega-goal                   40      1958     34     68    434
  wrap-session                         16      1567     39    261    787
  kit:spec-validate                    29      1180     35     65    110
  kit:spec                             20       833     40     60     64
  superpowers:brainstorming            19       826     43     58     67
  job-monitoring-onboarding             5       787     63    594    594
  superpowers:systematic-debugging      4       668     50    556    556

# existing views byte-for-byte unchanged (HEAD vs branch, real data):
$ cmp <(python3 HEAD:cc-observe skills --top 5 --days 7) <(cc-observe skills --top 5 --days 7)
IDENTICAL: default skills view byte-for-byte unchanged
IDENTICAL: report view unchanged
```

The real run produced the intended finding: `prompt-improver` fires 81 times at a ~37ms median but sums to 3.55s total , the death-by-a-thousand-cuts pattern the raw `skills` count (which would also rank it #1, but as a bare count) and the per-fire view both fail to quantify in wall-time. By per-fire max, `wrap-session` (787ms) would look like the worst offender; by TOTAL it sits third behind two higher-frequency skills, which is the ranking ID-225 wanted.

### Negative control

Two controls prove the total is real and the sort is by total, not incidental:
- **Sort-by-total, not max** (fixture `skill-latency-sample.jsonl`): `tiny-frequent` fires 3x50ms (total 150, max 50) and `rare-slow` fires 1x100ms (total 100, max 100). The view ranks `tiny-frequent` ABOVE `rare-slow` (smoke 33). If it sorted by max (like `hooks`), the order would flip , so this asserts the death-by-a-thousand-cuts ranking specifically.
- **Existing-view isolation**: without `--latency`, the `skills` view emits no wall-time table (smoke 34), and a `cmp` of the full `skills` and `report` output (HEAD vs branch, real data) is byte-identical. If the new collection had leaked into the shared tallies, the diff would be non-empty.

### Reproduce

```bash
cd tools/cc-observe
bash tests/smoke.sh                              # -> smoke: all 35 passed (incl. 31-35)
bin/cc-observe skills --latency --top 15 --days 30   # per-skill total wall-time, ranked
bin/cc-observe skills --latency --json --days 7      # additive skill_latency key
```


## ID-229 collapse `/goal` Stop-hook rows via hash label

**Feature:** a `/goal` Stop hook injects the long goal prose as its hook `command`. `hook_label()` keyed those by first word, so one feature scattered across many rows (Drive / Outcome: / Execute / Mega-goal: / ...), DISTINCT goals sharing a first word merged onto one "Drive" row, and the script-filename regex matched a `*.sh`/`*.py` mentioned deep in the prose, mislabelling goals as `build.sh` / `lib.sh` / `marked.js` / `lane-classify.sh`. Fix: match a script filename only in the first two whitespace tokens (the executable), and hash any long inline command into the existing `inline-echo:<hash>` scheme, so each UNIQUE inline hook collapses to one stable row. Only the `hooks` view changes; all other views are byte-for-byte unchanged.
**Date:** 2026-06-28 · **Lane:** full · **Host:** dev laptop · **Backlog:** ID-229 (polish part 1).

### Acceptance criteria

| # | Criterion | Source |
|---|---|---|
| G1 | A `/goal` Stop hook fired across several turns collapses to ONE hash-keyed `inline-echo:<hash>` row, count == turns | ID-229 goal |
| G2 | Each UNIQUE goal command gets its own stable row (distinct goals no longer merged by first word) | ID-229 "one stable hash per unique inline command" |
| G3 | The first-word merge row (`Drive`) no longer exists (negative control) | ID-229 |
| G4 | A filename mentioned in goal PROSE no longer creates a phantom script row (`build.sh`) (negative control) | ID-229 |
| G5 | A REAL script hook (executable named early) still labels by basename, unchanged (negative control) | "keep other views byte-for-byte unchanged" |

### Implementation

| Piece | What | Where |
|---|---|---|
| Early-token script guard | regex matches `*.sh/.py/.js/.ts/.rb/.bash` only within `" ".join(toks[:2])`, so prose mentions are not matched | `bin/cc-observe` `hook_label()` |
| Long-inline hash | `c.startswith("echo") or len(c) > 120` -> `inline-echo:<sha1[:8]>` (reuses the existing echo scheme) | `bin/cc-observe` `hook_label()` |
| Fixture | alpha x3 + beta x2 (both first-word "Drive"), gamma x2 (prose mentions `build.sh`), + one real `bash /x/real-hook.sh` | `tests/fixtures/goal-hook-sample.jsonl` |
| Tests | smoke 36-40: single-goal-one-row + per-unique-row + no-Drive + no-phantom-build.sh + real-hook-unchanged | `tests/smoke.sh` |

### Confirmation run-table

| Check | Command | Expected | Result |
|---|---|---|---|
| Suite green | `bash tests/smoke.sh \| tail -1` | `smoke: all 40 passed` | PASS |
| One goal -> one row (G1) | `cc-observe hooks --file goal-hook-sample.jsonl --json` | alpha = one `inline-echo:` row, count 3 | PASS (smoke 36) |
| Per-unique row (G2) | same | 3 `inline-echo:` rows, counts `[2,2,3]` | PASS (smoke 37) |
| No first-word merge (G3) | same | no row labelled `Drive` | PASS (smoke 38) |
| No phantom prose-file (G4) | same | no row labelled `build.sh` | PASS (smoke 39) |
| Real script hook intact (G5) | same | `real-hook.sh` present, count 1 | PASS (smoke 40) |
| Other views unchanged | `cmp` old-vs-new `skills`/`tools`/`cost`/`subagents`/`friction`/`sessions`, real data | identical (only `hooks`/`report` change, in the hooks section) | PASS |
| Real data | `cc-observe hooks --days 60` | goal rows render as `inline-echo:` w/ goal-text sample; script hooks unchanged | PASS |

### Run detail

```
$ bash tools/cc-observe/tests/smoke.sh | tail -1
smoke: all 40 passed

# the goal fixture, OLD code (HEAD) vs NEW (branch):
$ python3 HEAD:cc-observe hooks --file tests/fixtures/goal-hook-sample.jsonl --json   # OLD
[('Drive', 5), ('build.sh', 2), ('real-hook.sh', 1)]
        # alpha+beta WRONGLY merged onto Drive(5); gamma MISLABELLED build.sh

$ tools/cc-observe/bin/cc-observe hooks --file tests/fixtures/goal-hook-sample.jsonl --json  # NEW
[('inline-echo:00187976', 2), ('inline-echo:9ce9456c', 2), ('inline-echo:ca1ac1ac', 3), ('real-hook.sh', 1)]
        # each unique goal = one stable row (alpha 3, beta 2, gamma 2); real-hook.sh unchanged

# real data, 60-day window:
OLD: 51 hook rows, incl. 13 phantom first-word/mislabelled goal rows (Drive, build.sh, lib.sh, ...)
NEW: 109 hook rows, 94 stable inline-echo: goal rows (each unique goal once);
     real script hooks intact (slop-cleaner.sh, secret-guard-stop.sh, node)
```

### Negative control

The fixture is built so the OLD code provably fails the new assertions, proving they test the fix (not a tautology):
- **First-word merge (G3)**: alpha + beta both start "Drive" -> OLD emits a single `Drive` row of count 5, conflating two unrelated goals' latencies. NEW emits two distinct rows (3 + 2). Smoke 38 asserts no `Drive` row survives.
- **Prose-filename mislabel (G4)**: gamma's prose says "run build.sh" -> OLD's whole-command regex labels it `build.sh` (a phantom script row). NEW's first-two-token guard ignores the prose mention and hashes it. Smoke 39 asserts no `build.sh` row.
- **Real-hook isolation (G5)**: `bash /x/real-hook.sh` names the executable in token 2 -> both OLD and NEW label it `real-hook.sh`. Smoke 40 asserts the script-hook path is untouched, so the fix did not over-reach into legitimate hooks. On real data, `cmp` of the `skills`/`tools`/`cost`/`subagents`/`friction`/`sessions` views (HEAD vs branch) is byte-identical; only the `hooks` view (and the hooks section inside `report`) changed.

### Reproduce

```bash
cd tools/cc-observe
bash tests/smoke.sh                                          # -> smoke: all 40 passed (incl. 36-40)
bin/cc-observe hooks --file tests/fixtures/goal-hook-sample.jsonl --json   # 3 inline-echo rows + real-hook.sh
bin/cc-observe hooks --days 30                               # real data: goal rows now stable inline-echo:<hash>
```


## SPEC-254 `burn`: live per-session token burn

**Feature:** `session observe burn` ranks sessions by token burn over a `--since` minutes window. It rolls subagents into their parent, deduplicates streamed usage, and shows live context and the owning PID. Spec: `docs/specs/SPEC-254-session-observe-burn.md`.
**Date:** 2026-09-10 · **Lane:** normal (classified full) · **Host:** Hans Air M4 · **Commit:** `1c5484b`

### Confirmation run-table

| Check | Command | Expected | Result |
|---|---|---|---|
| Suite green | `bash tests/smoke.sh \| tail -1` | `smoke: all 56 passed` | PASS |
| Untrusted input (review F1-F3) | smoke 50-52 | non-dict line, message, pid file: exit 0, valid row still printed | PASS |
| Id-less usage (review F4) | smoke 53 | two id-less entries count reqs 2 | PASS |
| mtime skip (review F5) | smoke 54 + 55 | pre-cutoff file absent, in-window file present | PASS |
| ctx file order (review F6) | smoke 56 | ctx 7001 from the trailing untimestamped turn | PASS |
| Feature registry fresh | `bash tests/test-meta.sh` | `All meta tests passed.` | PASS |
| Dedup (V3) | smoke 41 | session A reqs 4, not 5 | PASS |
| Subagent roll-up (V2) | smoke 42 | subs 1, tokens folded into parent | PASS |
| ctx main chain only (V4) | smoke 43 | ctx 601, not the sidechain 10020 | PASS |
| Rank key (V5) | smoke 44 | high cache-write session first | PASS |
| PID map (V6) | smoke 45 | A maps 55555, B shows `-` | PASS |
| Window (V1) | smoke 46 + 47 | 2h-old entry absent at 60, present at 180 | PASS |
| JSON (V7) | smoke 48 | valid, `window_min` 60, rank order kept | PASS |
| Report unchanged (V8) | smoke 49 | no burn section | PASS |
| Live, real data | `bash bin/session observe burn --since 60 --top 3` | ranked table under 5s | PASS, 3.84s wall, 12 sessions |

### Negative control

`if key in r["seen_keys"]:` was replaced with `if False:` in a committed tree, and the dedup went away. Smoke returned `47 passed, 2 FAILED` (41 reqs, 42 roll-up). `git checkout` restored the file, and smoke returned `all 49 passed`.

After the review fixes, the F1 guard and the F6 file-order update were reverted together. Smoke returned `54 passed, 2 FAILED` (50 crashed with `AttributeError`, 56 printed ctx 900001). Restored: `all 56 passed`.

### Reproduce

```bash
bash lib/session/observe/tests/smoke.sh      # -> smoke: all 56 passed
bash bin/session observe burn --since 60     # live ranked table
bash bin/session observe burn --json         # {window_min, sessions[]}
```

## SPEC-289 `entry-fee`: the fixed context entry fee per turn

**Feature:** `session observe entry-fee` sizes the preamble every agent turn re-reads before any work. The per-session total is measured (the first main-chain assistant turn's input + cache-creation + cache-read); the per-component split is estimated at four characters per token over the rendered preamble text and is labelled an estimate everywhere. Adds a per-repo median and, with `--trend`, ISO-week medians. Spec: `docs/specs/SPEC-289-observe-entry-fee.md`. Row: ID-878.
**Date:** 2026-09-16 · **Lane:** full · **Host:** dev laptop (macOS 27.0)

### Acceptance criteria

| # | Criterion | Source |
|---|---|---|
| E1 | Per-component breakdown of the preamble | ID-878 "per-component breakdown" |
| E2 | Per-repo figure, since the memory index and CLAUDE.md stack differ per checkout | ID-878 "a per-repo figure" |
| E3 | A trend, so a preamble cleanup is visible | ID-878 "a trend so progress is visible" |
| E4 | The measured half is never presented as an estimate, nor the estimate as a measurement | SPEC-289 Behaviour |
| E5 | Lives inside the existing CLI beside `cost` and `burn`, not as a sibling script | ID-878 "belongs beside them" |
| E6 | Read-only, stdlib only, no new dependency | module contract |

### Run table

| Check | Command | Expected | Result |
|---|---|---|---|
| Module suite green | `bash lib/session/observe/tests/smoke.sh \| tail -1` | all cases pass | PASS, `smoke: all 79 passed` |
| Kit suite green | `bash tests/run-all.sh \| tail -1` | every suite passes | PASS, `all 147 suites passed, 1 skipped for missing tooling` |
| Header + median (E1) | smoke 62 | 4 sessions, 2 projects, median 2000 | PASS |
| Split sized at 4 chars/token (E1) | smoke 63 | instructions 200, skill_listing 100 | PASS |
| Remainder reconciles (E4) | smoke 64 | `(unattributed)` 1650 = 2000 - 350 | PASS |
| Subagent transcript excluded | smoke 65 | its 99999 fee absent | PASS |
| Sidechain-only transcript excluded | smoke 66 | 4 sessions, not 5 | PASS |
| First turn wins, not a later one | smoke 67 | 18000 second turn ignored | PASS |
| Per repo (E2) | smoke 68 | proj-beta 1 session, median 500 | PASS |
| Trend, newest first (E3) | smoke 69 | W37 3/2000 above W36 1/1000 | PASS |
| No trend without `--trend` | smoke 70 | weekly table absent | PASS |
| Bare repo name resolves | smoke 71 | `alpha` -> proj-alpha only | PASS |
| JSON carries the estimate flag (E4) | smoke 72 | `components_estimated` true, median_fee 2000 | PASS |
| `report` unchanged (E5) | smoke 73 | no entry-fee section | PASS |
| Overshoot is not a negative measurement (E4) | smoke 74 + 75 | `(estimate over measured)` 1000, share 200% | PASS |
| Untrusted fields do not abort the scan | smoke 76 + 77 | exit 0, fee 700 still measured | PASS |
| Worktree slugs fold into their repo (E2) | smoke 78 | one proj-alpha row, 2 sessions | PASS |
| Multi-slug `--project` announced | smoke 79 | stderr names both slugs | PASS |
| Live, real data (E1 E2 E3 E6) | `bash bin/session observe entry-fee --days 14 --top 8 --trend` | tables under 5s | PASS, 1.03s wall, 435 sessions, 8 repos |

### Live run (2026-09-16, 14-day window)

```
# entry-fee  (435 sessions, 8 projects; median 52951 tokens re-read per turn, measured)
  component split of one 94938-token session (108 sessions record the rendered preamble;
  the split is ESTIMATED at 4 chars/token, only the totals are measured):
  component                  est-tokens  share
  -------------------------  ----------  -----
  skill_listing                   22523    24%
  instructions                    12653    13%
  agent_listing_delta              6795     7%
  hook_success                     1579     2%
  hook_additional_context          1114     1%
  output_style_instructions         882     1%
  deferred_tools_delta              411     0%
  session_context                   308     0%
  environment                       189     0%
  model                              39     0%
  output_style                       31     0%
  total_tokens_reminder              21     0%
  date                               16     0%
  (unattributed)                  48377    51%
  per repo (median measured fee):
  project                                         sessions  median-fee
  ----------------------------------------------  --------  ----------
  -Users-dev-workspace-acme-household                    1      112659
  -Users-dev-workspace-acme-company                      1      107022
  -Users-dev-workspace-acme-dotfiles                     1      104169
  ...v-workspace-acme-kit-queue                          1       94938
  -Users-dev                                             3       88987
  -Users-dev-workspace-acme-app                        396       54957
  ...ce-acme-app-tools-monitor-worker                    4       53352
  ...e-acme-app-experiments-sample-fetcher               6       47507
  weekly trend (median measured fee):
  week      sessions  median-fee
  --------  --------  ----------
  2026-W38        42       54957
  2026-W37       169      105299
  2026-W36       221       51050
  2026-W35         2      112171
  2026-W34         1      113926
```

The two largest sized components, `skill_listing` at 22,523 and `instructions` at 12,653, sit in the same band as the 2026-09-13 hand measurement (26,813 and 18,893) taken on a different repo. The tool now produces that split on demand, per repo and per week, instead of once by hand.

### Negative control

`bash lib/gate/negctl.sh` dropped `cache_read_input_tokens` from the fee sum, the one term that carries most of a real preamble.

```
Exit: 0 (green before mutation)
Changed: lib/session/observe/bin/session-observe
Exit: 1 (under mutation, RED expected)
Restore: git checkout HEAD -- lib/session/observe/bin/session-observe
Exit: 0 (green after restore)
Verdict: PASS
```

### Reproduce

```bash
bash lib/session/observe/tests/smoke.sh                        # -> smoke: all 79 passed
bash bin/session observe entry-fee --days 14 --top 8 --trend   # live tables
bash bin/session observe entry-fee --days 14 --json            # machine-readable
```

### `--detail` sub-rows: instructions per file, hook_success per hook (2026-09-23)

**Feature:** `instructions` and `hook_success` sub-split by file / SessionStart hook, so
"which CLAUDE.md/MEMORY.md file" and "which hook injects what" no longer need a
hand-rolled python pass over the transcript. A hook whose output spilled to a file
(harness inline-cap overflow, `content` carries `Output too large`) is flagged
`SPILLED`. `--detail` gates the sub-rows in the text table; `--json` always carries
them. Header wording fixed to match what the code sizes (the transcript's rendered
attachment text, not "disk"). Spec delta: `docs/specs/SPEC-289-observe-entry-fee.md`.

#### Run table

| Check | Command | Expected | Result |
|---|---|---|---|
| Module suite green | `bash lib/session/observe/tests/smoke.sh \| tail -1` | all cases pass | PASS, `smoke: all 102 passed` |
| Instructions sub-rows sum to parent | smoke 98 | A.md 150 + B.md 50 = instructions 200 | PASS |
| hook_success sub-rows sum to parent, spilled flagged | smoke 99 | tool-first.sh 90 + repo-memory.sh 58 = hook_success 148, repo-memory.sh `SPILLED` | PASS |
| Zero-token spilled hook still shown, flagged | smoke 99b | huge-dump.sh 0 tokens, `SPILLED` | PASS |
| No sub-rows without `--detail` | smoke 100 | neither file path nor hook label prints | PASS |
| `--json` always carries sub-rows | smoke 101 | `split_components[].files`/`.hooks` present with no `--detail`, incl. the zero-token spill | PASS |
| Existing entry-fee assertions unaffected | smoke 62-79, 91-97 | unchanged | PASS |
| Live, real transcript | `session-observe entry-fee --file <2026-09-23 session>.jsonl --detail` | instructions splits by CLAUDE.md/MEMORY.md, hook_success splits by command | PASS, see below |

#### Live run (2026-09-23, one real session)

```
$ session-observe entry-fee --file <a real ~/.claude/projects/<slug>/<session>.jsonl> --detail
  component                  est-tokens  share
  -------------------------  ----------  -----
  skill_listing                   15858    20%
  instructions                    14227    18%
  ...
  hook_success                     2956     4%
  ...
  (unattributed)                  36277    47%
    instructions detail, per file (est-tokens):
  <operator's global CLAUDE.md>                                        7209
  <repo's own CLAUDE.md>                                                3535
  <repo's git-shared MEMORY.md>                                         1975
  <vault-root CLAUDE.md>                                                1508
    hook_success detail, per SessionStart hook (est-tokens; SPILLED = output persisted to a file):
  ~/.claude/hooks/repo-memory/repo-memory.sh        2180
  Loading ponytail mode...                           776
```

(Paths genericized here; this repo's `test-no-personal-paths` suite forbids an
operator's home path in a committed doc. The real run showed four instruction files
ranked by size, largest first, the actual leaf files a real transcript carried.)

`7209 + 3535 + 1975 + 1508 = 14227` (the instructions row), `2180 + 776 = 2956` (the
hook_success row). Neither file in this live session spilled.

#### Negative control

`bash lib/gate/negctl.sh` dropped the `files` handling for `instructions` (returned the
function's body without calling `_split_instruction_files`) and the `hook_rows`
accumulation for `hook_success`.

```
Exit: 0 (green before mutation)
Changed: lib/session/observe/bin/session-observe
Exit: 1 (under mutation, RED: smoke 98/99/99b/101 fail, no sub-rows to assert against)
Restore: git checkout HEAD -- lib/session/observe/bin/session-observe
Exit: 0 (green after restore)
Verdict: PASS
```

Pre-change-binary control (this feature did not exist before): `git show
origin/master:lib/session/observe/bin/session-observe` copied to a scratch path inside
the repo (so `_repo_root()` still resolves) and run directly against the new
`tests/fixtures/entryfee-detail/` fixture:

```
$ OLD=lib/session/observe/bin/session-observe-old   # git show origin/master:... > $OLD
$ "$OLD" entry-fee --root tests/fixtures/entryfee-detail --detail
usage: session-observe [-h] [--file FILE | --project PROJECT] [--root ROOT]
                       [--days DAYS] [--top TOP] [--latency] [--errors TOOL]
                       [--since SINCE] [--trend] [--json]
                       {skills,tools,hooks,subagents,friction,sessions,cost,burn,entry-fee,report}
session-observe: error: unrecognized arguments: --detail
$ echo $?
2
$ "$OLD" entry-fee --root tests/fixtures/entryfee-detail --json | python3 -c "
import json, sys
d = json.load(sys.stdin)
comps = {c['component']: c for c in d['split_components']}
print(list(comps['instructions'].keys()))
print(list(comps['hook_success'].keys()))
"
['component', 'est_tokens']
['component', 'est_tokens']
```

`--detail` does not exist on the pre-change binary (exit 2, argparse refuses it), and
its JSON carries no `files`/`hooks` sub-row keys, confirming the new assertions
(smoke 98-101, incl. 99b) exercise genuinely new behavior, not an existing path re-asserted.

#### Reproduce

```bash
bash lib/session/observe/tests/smoke.sh                                  # -> smoke: all 102 passed
bash bin/session observe entry-fee --days 14 --detail                    # live, text sub-rows
bash bin/session observe entry-fee --days 14 --json | jq '.split_components'  # sub-rows unconditional
```

## SPEC-301 `tools --errors`: a tool's error results grouped by message prefix

**Feature:** `session observe tools --errors <tool>` replaces the standard table with a prefix-grouped table of that tool's `is_error` tool_result content (first 160 chars, whitespace-collapsed, ranked by count with a share column, honouring `--top`), plus `tool_error_groups` in `--json`. The count table's "why" is one flag away instead of a hand-rolled python one-liner. Spec: `docs/specs/SPEC-301-observe-tool-errors.md`. Row: ID-903.
**Date:** 2026-09-19 · **Lane:** full · **Host:** dev laptop (macOS 27.0)

### Acceptance criteria

| # | Criterion | Source |
|---|---|---|
| G1 | `--errors <tool>` groups that tool's error results by message prefix | ID-903 |
| G2 | Prefix is the first 160 chars of the error text, whitespace-collapsed | ID-903 precedent (the 30-line python) + SPEC-301 |
| G3 | Error text extracted from both content shapes (string, list-of-blocks) | SPEC-301 contract |
| G4 | A tool with zero errors prints an honest empty state | SPEC-301 contract |
| G5 | `--errors` on a non-tools view refuses at parse (exit 2) | SPEC-301 contract |
| G6 | The standard tools view and `report` unchanged without the flag | SPEC-301 contract |
| G7 | `--json` carries `tool_error_groups` when the flag is set | SPEC-301 contract |

### Run table

| Check | Command | Expected | Result |
|---|---|---|---|
| Module suite green | `bash lib/session/observe/tests/smoke.sh \| tail -1` | all cases pass | PASS, `smoke: all 87 passed` |
| Grouped table, ranked by count (G1 G2) | smoke 80 | 127-msg x3 (60%) above exit-1 x2 (40%) | PASS |
| Whitespace variants merge (G2) | smoke 81 | one `See deploy.log` row, not two | PASS |
| List-block content (G3) | smoke 82 | `File does not exist.` extracted, no wrapper | PASS |
| Honest empty state (G4) | smoke 83 | `no error results recorded for Agent` | PASS |
| Standard view unchanged (G6) | smoke 84 | Bash 6/5, no group table | PASS |
| JSON groups (G7) | smoke 85 | `tool_error_groups` total 5, 2 groups | PASS |
| Non-tools refusal (G5) | smoke 86 | `skills --errors` exits 2 | PASS |
| Report refusal (G5 G6) | smoke 87 | `report --errors` exits 2 | PASS |
| Live, real data (G1 G6) | `tools --errors EnterWorktree --days 14` | the dominant cause reads as one row | PASS, run below |

### Live run (2026-09-19, 14-day window, real transcripts)

```
Command: lib/session/observe/bin/session-observe tools --errors EnterWorktree --days 14
Exit: 0
# tool errors: EnterWorktree  (37 error results across 2154 transcripts)
  prefix                                                              count  share
  <tool_use_error>EnterWorktree cannot create a worktree from a subagent   31    84%
    with a cwd override (isolation: "worktree" or explicit cwd)...
  Cannot enter worktree: the current working directory .../acme-app         4    11%
    is the repository root, not an isolated worktree...
  <tool_use_error>Already in a worktree session. Pass `path`...              1     3%
  Cannot create a worktree: not in a git repository and no                  1     3%
    WorktreeCreate hooks are configured...
```

84 percent of the tool's errors are the subagent-cwd-override case the row
predicted (17 of 19 in its sweep week). The count table's "15 percent error
rate" now has its why in one command. (Prefixes above are line-wrapped for
the doc; the table prints one row per group.)

### Negative control

`bash lib/gate/negctl.sh` deleted the `tool_err_msg` tally line, so every
tool's group table comes out empty.

```
Exit: 0 (green before mutation)
Changed: lib/session/observe/bin/session-observe
Exit: 1 (under mutation, RED expected)
Restore: git checkout HEAD -- lib/session/observe/bin/session-observe
Exit: 0 (green after restore)
Verdict: PASS
```

### Test plan coverage

| Spec row | Run |
|---|---|
| two message families ranked by count | smoke 80 |
| whitespace variants merge | smoke 81 |
| list-block content shape | smoke 82 |
| tool with no errors | smoke 83 |
| no flag: standard table unchanged | smoke 84 |
| --json tool_error_groups | smoke 85 |
| --errors on skills / report | smoke 86 + 87 |

### Rollback

`git revert` the feature commit. The flag, the `tool_err_msg` tally and the
fixture/tests leave together; the standard tools view is untouched either way.

### Reproduce

```bash
bash lib/session/observe/tests/smoke.sh                          # -> smoke: all 87 passed
bash bin/session observe tools --errors EnterWorktree --days 14  # live group table
bash bin/session observe tools --errors Bash --days 7 --json     # tool_error_groups
```

## SPEC-353 `hooks` counts every hook event, not just Stop

**Feature:** `session observe hooks` used to read durations only from `hookInfos` (Stop hooks only, via `stop_hook_summary` system entries). It now also aggregates `attachment` records (`hook_success`, `hook_cancelled`, `hook_non_blocking_error`, or any type carrying `command` + `durationMs`) for every other event, keyed `(hook label, event)` so an event column shows which event a hook is slow under. A headless (`claude -p`) transcript has no `hookInfos` at all; its Stop hooks are read from the per-file-buffered `attachment` copy instead of being silently zeroed. Spec: `docs/specs/SPEC-353-observe-hooks-all-events.md`.
**Date:** 2026-09-28 · **Lane:** normal · **Host:** dev laptop (macOS 27.0)

### Acceptance criteria

| # | Criterion | Source |
|---|---|---|
| H1 | Stop comes only from `hookInfos`; a duplicate Stop `attachment` in the same file adds nothing | SPEC-353 AC1 |
| H2 | A SessionStart `attachment` hook (previously invisible) now surfaces | SPEC-353 AC2 |
| H3 | Same command under different events splits into separate `(label, event)` rows | SPEC-353 AC3/AC4 |
| H4 | `hook_cancelled` (timed-out) attachments are counted, not filtered | SPEC-353 AC5 |
| H5 | An `attachment` with no `command`/`durationMs`, and a `hookInfos` entry with no `durationMs`, produce no row (not a zero-ms row) | SPEC-353 AC6 |
| H6 | Text table gains an `event` column; `--json` gains `event` per row, one row per `(hook, event)` | SPEC-353 AC7 |
| H7 | A headless (`entrypoint: sdk-cli`) transcript with no `hookInfos` still counts its Stop hook from the attachment | SPEC-353 AC10, "headless gap" |
| H8 | The per-file Stop reconciliation is scoped per file: a headless file's Stop attachment commits while a non-headless file's duplicate is still discarded | SPEC-353 AC10 negative control |

### Run table

| Check | Command | Expected | Result |
|---|---|---|---|
| Module suite green | `bash lib/session/observe/tests/smoke.sh \| tail -1` | all cases pass | PASS, `smoke: all 111 passed` |
| Stop from hookInfos only (H1) | smoke 102 | `stop-hook.sh`/`Stop` runs=1; `nodur-hook.sh` absent | PASS |
| SessionStart surfaces (H2) | smoke 103 | `tool-first.sh`/`SessionStart` runs=1, maxms>=1500 | PASS |
| PreToolUse two samples (H3) | smoke 104 | `pre-hook.sh`/`PreToolUse` runs=2, max=44 | PASS |
| (label, event) split (H3) | smoke 105 | `pre-hook.sh`/`PostToolUse` runs=1 maxms=70, separate from PreToolUse row | PASS |
| Cancelled hook counted (H4) | smoke 106 | `repo-memory.sh`/`SessionStart` (cancelled) runs=1 maxms>=3500 | PASS |
| No-duration/no-command skipped (H5) | smoke 107 | exactly 5 `(hook, event)` rows total | PASS |
| Event column, json cardinality (H6) | smoke 108 | header carries `event`; every json row carries `event` | PASS |
| Headless gap (H7) | smoke 109 | `headless-stop-hook.sh`/`Stop` runs=1 maxms=25, from the attachment alone | PASS |
| Per-file scoping (H8) | smoke 110 | headless file's Stop row present; non-headless file's duplicate still absent | PASS |
| Regression: existing hook cases | smoke 4, 5, 6 | slow/fast/error cases still pass under the shifted `$6` column | PASS |
| Regression: /goal Stop-hook collapse | smoke 36 | alpha goal still one `inline-echo:<hash>` row, count 3 | PASS |
| vps-report suite green | `bash lib/session/observe/tests/test-vps-report.sh \| tail -1` | all cases pass | PASS, `vps-report: all 6 passed` |
| Live, real data, before/after (H2 H6 H7) | see below | SessionStart/PreToolUse/PostToolUse rows appear only in the fixed build | PASS, run below |

### Live run (2026-09-28, real transcript, before/after)

Same real consumer-repo transcript used to ground the spec's Problem section (294 `hook_success` attachments, 22 `stop_hook_summary` entries).

Before this change (pre-fix `bin/session-observe`, `git show 77aea8e9:...` swapped in, then restored):

```
Command: session-observe hooks --file <consumer-repo transcript> --top 8
# hooks  (2 hook errors across 1 transcripts)
  hook                       runs  p50ms  p95ms  maxms                                     sample
  anchor-root.sh               60    102    866    901  bash ${CLAUDE_PLUGIN_ROOT}/hooks/anchor-root.sh ...
  em-dash-fix.sh                15    135    184    186  ~/.claude/hooks/style-guard/em-dash-fix.sh
  handoff-guard.sh              15    125    158    180  ~/.claude/hooks/style-guard/handoff-guard.sh
  show-without-run-guard.sh     15    127    176    177  ~/.claude/hooks/style-guard/show-without-run-guard.sh
  verification-evidence.sh      15    114    163    165  ~/.claude/hooks/verification-evidence/verification-evidence...
  secret-guard-stop.sh          15     85    124    140  ~/.claude/hooks/secret-guard/secret-guard-stop.sh
  on-stop.sh                    15     21    100    105  ${CLAUDE_PLUGIN_ROOT}/scripts/on-stop.sh
  inline-echo:f632d15a          15     40     48     51  if [ -z "${HOME-}" ]; ...
```

Every row is a Stop hook (no `event` column at all; SessionStart/PreToolUse/PostToolUse never appear).

After this change:

```
Command: session-observe hooks --file <consumer-repo transcript> --top 8
# hooks  (2 hook errors across 1 transcripts)
  hook                         event  runs  p50ms  p95ms  maxms                                sample
  anchor-root.sh         PostToolUse     6     78   2215   2215  bash ${CLAUDE_PLUGIN_ROOT}/hooks/anchor-root.sh ...
  repo-memory.sh        SessionStart     1   1770   1770   1770  ~/.claude/hooks/repo-memory/repo-memory.sh
  anchor-root.sh                Stop    60    102    866    901  bash ${CLAUDE_PLUGIN_ROOT}/hooks/anchor-root.sh ...
  anchor-root.sh        SessionStart     1    643    643    643  bash ${CLAUDE_PLUGIN_ROOT}/hooks/anchor-root.sh ...
  branch-guard.sh         PreToolUse     5    149    278    278  ~/.claude/hooks/branch-guard/branch-guard.sh
  Loading               SessionStart     1    244    244    244  Loading ponytail mode...
  inline-echo:f632d15a    PreToolUse   143     59    130    238  if [ -z "${HOME-}" ]; ...
  anchor-root.sh          PreToolUse     1    191    191    191  bash ${CLAUDE_PLUGIN_ROOT}/hooks/anchor-root.sh ...
```

`repo-memory.sh`/`SessionStart` at 1770ms is exactly the class of blind spot the item named (a slow SessionStart hook delaying every new session, invisible before this change). `anchor-root.sh`'s Stop row still reads runs=60 (unchanged by the fix, as it should: this file has `hookInfos`, so its duplicate Stop attachment is discarded).

### Negative control

`bash lib/gate/negctl.sh . "bash lib/session/observe/tests/smoke.sh" "git show 77aea8e9:lib/session/observe/bin/session-observe > lib/session/observe/bin/session-observe"`:

```
Command: bash lib/session/observe/tests/smoke.sh
Exit: 0 (green before mutation)
Mutation: git show 77aea8e9:lib/session/observe/bin/session-observe > lib/session/observe/bin/session-observe
Changed: lib/session/observe/bin/session-observe
Exit: 1 (under mutation, RED expected)
Restore: git checkout HEAD -- lib/session/observe/bin/session-observe
Exit: 0 (green after restore)
Verdict: PASS
```

### Test plan coverage

| Spec row | Run |
|---|---|
| AC1 Stop from hookInfos only | smoke 102 |
| AC2 SessionStart surfaces | smoke 103 |
| AC3 PreToolUse two samples | smoke 104 |
| AC4 (label, event) split | smoke 105 |
| AC5 cancelled hook counted | smoke 106 |
| AC6 no-duration/no-command skipped, exact row count | smoke 107 |
| AC7 event column + json cardinality | smoke 108 |
| AC8 smoke column shift | smoke 4, 5 (updated) |
| AC9 negative control | `lib/gate/negctl.sh`, this section |
| AC10 headless gap + per-file scoping | smoke 109, 110 |
| AC11 docs | `README.md`, `SPEC.md`, module docstring (this commit) |

### Rollback

`git revert` the feature commit. The `(label, event)` keying, the attachment branch, the per-file Stop buffer, and the fixture/tests leave together; a repo with only `hookInfos`-sourced Stop hooks would fall back to the pre-fix Stop-only view.

### Reproduce

```bash
bash lib/session/observe/tests/smoke.sh                                      # -> smoke: all 111 passed
bash lib/session/observe/tests/test-vps-report.sh                            # -> vps-report: all 6 passed
python3 lib/session/observe/bin/session-observe hooks --file <transcript> --top 8   # live, real data
```
