# session-observe

See my own Claude Code usage as data: which Skills and tools I actually use (with error rates), and which hooks are slow. Pure read-only parsing of the session transcripts under `~/.claude/projects/`, no instrumentation, no daemon.

Part of the `cc-elevation` self-observability axis. Full design: `SPEC.md`. Why no hook wrapper: `history/2026-12-01:lib/session/observe/docs/implementation-notes/01-observability.md`.

## Install

Installed by the kit's `--with session` module: `install.sh` puts a single `session`
shim on `~/.local/bin` (ADR-0034 one-grammar entry); this tool is `session observe`
(and its siblings `session report` / `session semantic`). Direct deep path for dev:
`lib/session/observe/bin/session-observe`.

Needs only `python3` (stdlib).

## Use

```bash
session-observe report                   # all views, all projects, all time
session-observe report --days 7          # the weekly digest (recommended cadence)
session-observe skills --days 30         # which skills fired in the last 30 days
session-observe tools  --days 7          # tool usage + error rates
session-observe tools --errors Bash --days 7   # group Bash's error results by message prefix
session-observe hooks  --days 7          # per-hook p50/p95/max latency + hook errors
session-observe subagents --days 7       # subagent spawns per day + by type, per100 prompts
session-observe friction --days 7        # thrash / permission-friction / context-pressure / skill mis-fires
session-observe sessions --days 7        # archetype mix / circadian (by hour) / interruption rate
session-observe cost --days 7            # tokens by model + cache economics + $ estimate
session-observe burn --since 60          # live per-session token burn, ranked (not part of report)
session-observe entry-fee --days 14 --trend   # the fixed preamble every turn re-reads (not part of report)
session-observe entry-fee --detail            # + per-file instructions and per-hook hook_success sub-rows
session-observe prompts --days 30 --top 20    # what I type most: short prompts + typed slash commands (not part of report)
session-observe report --days 7 --json   # machine-readable, for vps-mon ingest
```

**`session-semantic`** (sibling script) , LLM-derived signals that a deterministic parser cannot produce, as **proposals only** (writes nothing durable):

```bash
session-semantic --days 7                 # topic-drift + self-correction over recent prompts (uses claude -p --model haiku)
SESSION_SEMANTIC_CMD="cat resp.json" session-semantic ...   # inject a fixed model response (tests)
```

It feeds a windowed, capped sample of recent user prompts to Claude Haiku (`claude -p --model haiku`, overridable via `SESSION_SEMANTIC_CMD`), which returns `{topics, self_corrections}`. Degrades to `_unavailable_` if the model is missing , it never fabricates. These are NLP estimates (noisier than the deterministic views); a human acts on them. NOT mini.ollama.

Scope to one project (note the **equals form**, slugs start with `-`):

```bash
session-observe hooks --project=<project-slug> --days 7
```

## What it reads

Each transcript entry already carries `hookInfos: [{command, durationMs}]` (Stop hooks only, via a `stop_hook_summary` system entry), `hookErrors`, an `attachment` record per hook fired under every other event, and the `tool_use` / `tool_result` blocks. session-observe tallies them:

- **skills / tools**: count `tool_use` by name (Skill by `input.skill`); attribute `is_error` results back via `tool_use_id`. `tools --errors <tool>` groups one tool's error results by message prefix (first 160 chars, whitespace-collapsed), so the count table's "why" is one flag away.
- **hooks**: group `durationMs` by `(hook label, event)`. Stop comes from `hookInfos[]`; every other event (SessionStart, PreToolUse, PostToolUse, PostToolUseFailure, UserPromptSubmit, SubagentStart, SubagentStop) comes from an `attachment` record (`hook_success`, `hook_cancelled`, `hook_non_blocking_error`, or any type carrying `command` + `durationMs`). A headless `claude -p` transcript has no `hookInfos` at all, so its Stop hooks are read from the `attachment` copy instead (per file: a Stop attachment is discarded only when that same file already has `hookInfos`). Counts `hookErrors`.
- **subagents**: count `tool_use` named `Agent`/`Task` by day and by `input.subagent_type`, normalized by user-prompt turns (`per100` = spawns per 100 prompts). Sidechain entries (`isSidechain`) are the subagents' own runs, so they are excluded to avoid double-counting. Answers "is my subagent mix drifting?" (e.g. Explore -> general-purpose) which a raw tool count hides.
- **friction**: four deterministic working-pattern signals. **thrash** = a file edited `>= THRASH_MIN` (3) times in one session (rework/debug spiral). **permission-friction** = `tool_result` content matching a real permission marker (capital-P `"Permission to use "`, `"doesn't want to proceed"`, `"denied by your permission"`), attributed to the tool (Bash by command). **context-pressure** = `isCompactSummary` entries per day (the window collapsing). **skill-precision** = skills that mis-fired (errored), ranked by inert-rate, surfaced from the skill-error data the `skills` view buries.
- **sessions**: per-transcript shape. **archetype** = each session bucketed quick / standard / deep / marathon / automation from wall-clock (first->last `timestamp`) + tool-use volume + whether a human prompted; subagent transcripts (`isSidechain`) are excluded so they do not inflate `automation`. **circadian** = prompt-turns + tool-uses by UTC hour-of-day. **interruption rate** = user turns carrying `"[Request interrupted"`, as a count + per-100-turns.
- **cost**: from the assistant `message.usage` block (input / output / cache-read / cache-create tokens) + `message.model`. **tokens-by-model** + a **$ estimate** from an embedded dated `PRICING` table (Max plan is flat-rate, so this is *attribution*, not a bill; unknown model families like `fable` count tokens but show `?`). **cache economics** = cache-read / (read + create) hit ratio, the biggest cost lever. (cost-per-merged-PR is deferred, see proof/impl-notes: transcripts are cross-repo and this repo squash-merges, so there is no clean per-PR attribution.)
- **burn**: which session is burning tokens *right now*, not over the week. One row per top-level session inside the last `--since` minutes (default 60); a subagent transcript (`<sid>/subagents/*.jsonl`) rolls its tokens into its parent row and counts toward `subs`. Usage is deduplicated by `(message.id, requestId)` (a streamed chunk repeats the same usage block). `ctx` is the live context size: input + cache-creation + cache-read of the last main-chain (non-sidechain) assistant usage, regardless of the window. Ranked by `input + cache_create + cache_read/10 + output*5` (attribution, not a bill). The `pid` column maps through the live `~/.claude/sessions/<pid>.json` files. `model share` splits the row's burn by model, biggest first, so an expensive fan-out is legible without reading the transcripts: a lead that dispatched its workers on Opus reads `opus 91%`. The split is priced through `model_cost()`, not counted, because equal Opus and Sonnet token counts are not equal spend (Opus lists at five times Sonnet on every axis, so equal tokens read `opus 83% sonnet 17%`). One model with an unknown family (fable) leaves the row unpriceable, so the whole row falls back to the same list-price token weight the ranking uses and a trailing `~` marks it. Not part of `report`.

- **prompts**: what I type most, for decisions like which prompt or command earns a macro-pad key. Two tables, from lead transcripts only (sidechain entries are the subagents' own runs and are skipped), over user entries whose content is a plain string.
  - **short prompts**: not `isMeta`, not starting with `<` (tag-led entries are command, hook and notification wrappers), whitespace-collapsed and lowercased, 1 to 30 characters. `proceed`, `Proceed` and `  proceed` merge into one row; `share` is the row's part of all short prompts.
  - **slash commands**, in separate columns so the two sources are never mixed. **typed** = a `<command-name>/x</command-name>` user entry that is not `isMeta` and has no `sourceToolUseID`: a command submitted as a user turn. **sdk** = how many of those came through an SDK client (`turnOrigin: sdk`: Orca, sdk-ts), the rest from a terminal or the desktop client. **model** = loads the model made through the Skill tool, one per Skill `tool_use` id.
  - Signal used. In the transcripts checked, a typed command and a model load are different record types. A typed command is a string user entry carrying the `<command-name>` tag. A model load is a Skill `tool_use` plus an `isMeta` entry (list content, `sourceToolUseID` set, no tag) that expands the skill body. So the tag count is not inflated by model loads there; what inflates a command's number is reading the Skill `tool_use` count (the `skills` view) as if it were typed, for example `/kit:wrap` counted from every "wrap up" the model answers by loading the skill. This view keeps the two apart. `sourceToolUseID` is also a guard: a tag-bearing entry that carries it is a load, never typed, and counts once per id with its `tool_use`. No tag entry in the transcripts checked carried it, so that branch is covered by a synthetic fixture only.
  - Where `typed` and `model` differ a lot, the skill is mostly loaded by the model, and a key bound to the command saves little. A high `sdk` share means the command is submitted by an SDK client (a GUI action or a script starting a session with it), so a macro pad key saves less there than the `typed` number suggests.
  - Caveats. `origin.kind` is NOT the split: only a prompt submitted from the cli or the desktop client carries it, so a terminal-typed `/model` has no origin at all and the field would drop it. A command that a script sends through the SDK looks the same as one typed in an SDK client. Headless `claude -p` runs are included, so a smoke-test prompt like `reply ok` can show up. `--top` caps each table and defaults to 20 for this view. `--days` is the same coarse file-mtime window as the other views.
  - Output is your own words. Not part of `report` (so `report --json`, which feeds vps-mon, never carries it); do not paste a real run into a public place.

- **entry-fee**: the fixed preamble every turn re-reads before any work (skill listing, CLAUDE.md stack, repo memory index, agent roster, output style, tool schemas). The per-session TOTAL is **measured**: the first main-chain assistant turn's input + cache-creation + cache-read, which is exactly what the model read before it acted. The per-component SPLIT is **estimated**: each preamble `attachment` entry is sized from its `rendered` text at 4 characters per token and keyed by `attachment.type`, because the API reports one usage block per turn and no per-component count exists in the data. The remainder against the measured total is one `(unattributed)` row (system prompt + built-in tool schemas, which reach the model but never the transcript). The split is reported for ONE real session rather than as a per-component median, since medians of separate components would not add up to the measured total; that session is the median of the sessions whose transcript records a rendered preamble. Four characters per token overshoots on dense markdown, so a session whose sized blocks exceed its measured fee prints an `(estimate over measured)` row with the magnitude rather than a negative token count, and its component shares read above 100%. The measured total also covers the first user prompt, so it is the preamble plus turn one; the `(unattributed)` row absorbs that too. Per-repo rows carry the median measured fee (the memory index and CLAUDE.md stack differ per checkout) and fold a repo's `--claude-worktrees-` slugs into one row, since a one-session worktree ranking above its own many-session checkout reads as a comparison when it is one codebase twice. `--trend` adds ISO-week medians newest-first so a cleanup shows as a drop. A subagent's own transcript has no main-chain turn and is excluded. Not part of `report`.
  `--detail` breaks the `instructions` and `hook_success` rows down further: `instructions` into per-file sub-rows (which CLAUDE.md or MEMORY.md costs what, proportional to file content length), `hook_success` into per-SessionStart-hook sub-rows (which hook injects what), flagging `SPILLED` on a hook whose stdout exceeded the harness's inline cap and was persisted to a file with only a preview reaching the model (silently dropped content otherwise). Sub-rows always sum to their parent row. `--json` always carries the sub-rows under `split_components[].files` / `.hooks`, `--detail` gates only the text table.

## Output (real run, abbreviated)

```
# tools  (225 transcripts)
  tool   count  errors  rate
  Bash    3697     219    6%
  Edit    1517     113    7%
  Read    1457     124    9%

# hooks
  hook              event         runs  p50ms  p95ms  maxms
  slop-cleaner.sh   Stop          1072   2967   6211  10303
  tool-first.sh     SessionStart    56     42     58     61
```

## Limits

- Script hooks (`*.sh`/`*.py`) label cleanly by basename. A long-text inline/condition hook (e.g. the `/goal` Stop-hook) hashes to a stable `inline-echo:<hash>` row per unique command; it does not fragment by first word (each distinct goal gets its own row, not a shared one keyed on a leading word like "Drive").
- `--days` is a coarse file-mtime window.
- Read-only by contract: session-observe never writes anything.

## session-report: weekly bridge to vps-mon + `/status`

`bin/session-report` pings the weekly-digest heartbeat (the default action; the heartbeat token keeps its historical `session-intel-weekly` identity in vps-mon). The
heartbeat surfaces digest liveness on the public `/status` page: if no digest lands for
>8 days (interval 7d + grace 1d) the item flips to 🔴 and a `heartbeat-silent` alert
fires, so a stopped digest is never silently green.

It can ALSO distill `session-observe report --json` into a handful of headline metrics
(subagent per100 + top type, tool/skill/hook error counts, friction/cost when present),
HMAC-sign a schema-v1 snapshot the same way the vps-mon host agent does, and POST it to
the `mon-ingest` Worker's `/v1/snapshot`, but only behind the opt-in `--snapshot` flag
(default OFF). The snapshot registers a vps-mon `hosts` row subject to the prober's
hardcoded 600s `agent-silent` rule, which false-fires for a weekly pusher (incident
2026-06-15); the heartbeat is the correct weekly liveness signal and does not touch that
table. Only opt in to `--snapshot` once vps-mon exempts low-frequency hosts.

```bash
bash tests/test-vps-report.sh            # deterministic signer + distiller test (no network)
bin/session-report --days 7 --dry-run     # see the signed envelope, no POST
# default = heartbeat-only (the weekly path; no hosts-row, no agent-silent risk):
SESSION_REPORT_HB_TOKEN=$(op read op://Toolkit/session-report/hb_token) \
  bin/session-report                       # -> heartbeat: 204
# opt-in snapshot (only once vps-mon exempts low-frequency hosts):
SESSION_REPORT_HMAC_KEY=$(op read op://Toolkit/session-report/credential) \
SESSION_REPORT_HB_TOKEN=$(op read op://Toolkit/session-report/hb_token) \
  bin/session-report --snapshot --days 7  # -> snapshot: 202 / heartbeat: 204
```

Read-only producer: session-observe/session-report never store state; only vps-mon does. The
signing scheme is the secret string's UTF-8 bytes (not base64-decode) per
`vps-mon/worker/src/hmac.ts`; see `history/2026-12-01:lib/session/observe/docs/implementation-notes/01-observability.md`. The
weekly scheduler (`deploy/macos/kit-weekly`, ADR-0034 decision 9; consumer bridge at
`~/.config/kit-weekly/bridge`) calls this after writing the weekly digest (best-effort,
non-fatal).
