# skill-curator

The **skill half** of a Claude Code self-improvement loop. A separate memory-capture tool (e.g.
cc-harvest) ships the memory half (transcript -> learnings -> a learning ledger). skill-curator
adds: a background reviewer that **drafts a reusable SKILL.md** from a session, a **promote gate**,
and a **curator** that consolidates + archives (never deletes). Same posture throughout:
read-only, propose-and-stage, background, non-blocking.

Master spec: `docs/specs/SPEC-103-cc-self-improve.md` (VALIDATED, historical, written under the
tool's original name). Suite parity was asserted at the originating cc-elevation-r4 mega-goal.

> Diagrams + trust boundary: [docs/architecture.md](./docs/architecture.md).
> Incident recovery: [RUNBOOK.md](./docs/RUNBOOK.md). Doc index: [SPEC.md](./SPEC.md). Why it is built this
> way: [docs/decisions/](./docs/decisions/). Proof: [docs/proof-of-done.md](./docs/proof-of-done.md).

## The one idea: the model has no write

```
PreCompact/SessionEnd ─▶ skill-review hook (async) ─▶ nohup reviewer-spawn.sh & ; hook returns now
                                                          │
   reviewer-run.sh (TRUSTED bash):                        ▼
     last-K turns ─stdin▶ CLAUDE_REVIEWING=1 claude -p --safe-mode --no-session-persistence
                          --allowedTools "" --model haiku --output-format json
                              │ returns JSON {draft?, reason}  (model has NO filesystem write)
                              ▼
     wrapper writes draft ▶ <proposals dir>/<slug>/SKILL.md   (NEVER ~/.claude/skills/)
     wrapper appends cost ▶ ~/.claude/skill-curator/ledger.jsonl

   /skill-review ─▶ writing-skills checklist ─▶ mv proposal ─▶ ~/.claude/skills/<name>/   (Phase B)
   bin/skill-improve curate ─▶ claude -p plan ─▶ wrapper git-mv to skills/_archive/ (never rm) (Phase C)
```

The reviewer **`claude -p` process runs `--allowedTools ""`**, so the model cannot write any file.
Only the trusted bash wrapper writes, and only to `skill-proposals/` (a path Claude Code does NOT
auto-load) and the cost ledger. Even a prompt-injected transcript cannot make a skill appear under
`~/.claude/skills/`: staging-by-path is a structural gate, not a prompt instruction (SPEC-103
DEC-008). Promotion into the live library is a separate, human-run step.

## Status

- **Phase A (shipped): the skill-draft reviewer.** Transcript parser, the no-write reviewer, the
  trusted staging writer + cost ledger, `bin/skill-improve status`.
- **Phase B (shipped): the gate + visibility + install.** `/skill-review` promote gate
  (`bin/skill-review`), SessionStart surfacing, idempotent `deploy/install.sh` / `uninstall.sh`,
  and the full staging-gate / async / reentrancy test suite.
- **Phase C (shipped): the curator.** `bin/skill-improve curate` consolidates the library into umbrellas and
  archives stale/superseded skills via `git mv`, **never deletes** (`bin/skill-improve restore` brings one
  back). Propose-only by default; wire it to a scheduler (cron/launchd/systemd) yourself for a
  report-only cadence, see `deploy/install.sh`'s hook wiring for the pattern.

This completes the suite: **a memory-capture tool + skill-curator (skill draft + promote + curator)
+ unified surfacing = memory + skill self-improvement-loop parity** (automatic, background,
non-blocking, propose-and-stage).

## Install

```bash
bash deploy/install.sh        # idempotent: wires the hooks (async) into ~/.claude/settings.json, backs it up first
```

This adds the skill-review reviewer on PreCompact + SessionEnd and the surfacing hook on
SessionStart (all `"async": true`), seeds `~/.claude/skill-curator/config.toml`, and is safe to
re-run (no duplicate entries). `deploy/uninstall.sh` removes only this tool's entries (state and
staged drafts are kept). Tune via the config; `SKILL_CURATOR_SETTINGS` lets you target a non-default
settings.json.

After a session stages drafts, inspect status and review them:

```bash
bin/skill-improve status                           # staged-draft count + reviewer runs + 7-day loop spend
bin/skill-review list                              # one line per draft: <slug>\t<digest>\t<description>
bin/skill-review promote <slug> <digest>           # vet (writing-skills) then move into ~/.claude/skills/<slug>/
bin/skill-review promote <slug> <digest> --force   # replace an existing live skill (backs old copy to _replaced/)
bin/skill-review reject <slug>                     # move to skill-proposals/_rejected/<slug>/ (recoverable)
```

Or run `/skill-review` (the skill) for the guided, vet-each-draft flow.

Promote exit codes: `2` no such draft, `3` secret-shaped string found (scrub it first), `4` missing/mismatched digest or live skill already exists (re-run with `--force` after reading the live skill), `5` move/mkdir failure.

**Gotchas:**
- `deploy/install.sh` aborts if `settings.json` is invalid JSON, after backing it up to `settings.json.bak-<ts>`. The reviewer only fires on a real session end or compaction, so `status` stays empty until a substantial session finishes.
- The "staged memory" count in the SessionStart summary comes from cc-harvest's ledger, not this tool (see `docs/RUNBOOK.md` incident 9 if it reads 0 unexpectedly).
- `bin/skill-improve curate` never archives a skill whose frontmatter sets `pinned: true` or `cc-si-protected: true`, and `curate` does not log a cost row to the 7-day ledger line.
- `deploy/uninstall.sh` removes only entries matching `skill-curator` from `settings.json` and leaves the ledger, staged drafts, and any scheduled cron/LaunchAgent job intact. To leave it installed but inert, set `enabled = false` in `~/.claude/skill-curator/config.toml`.

Periodically consolidate the library (propose-only; nothing changes without `--apply`):

```bash
bin/skill-improve curate          # report: umbrella clusters + archive candidates (nothing changed)
bin/skill-improve curate --apply  # archive the proposed skills via git mv to _archive/ (never rm)
bin/skill-improve restore <name>  # bring an archived skill back
```

A weekly report-only curator job can be scheduled via cron or launchd; see [deploy/macos/README.md](../../deploy/macos/README.md) for the kit's LaunchAgent pattern.

## Knobs

Config lives at `~/.claude/skill-curator/config.toml` (copy of `config/config.example.toml`). Every key is also overridable by a `SKILL_CURATOR_<KEY>` env var, and **env wins** over the file (tests use the env path).

| Key / env | Default | Effect |
|---|---|---|
| `enabled` / `SKILL_CURATOR_ENABLED` | `true` | master switch for the skill-review hook + surfacing |
| `model` / `SKILL_CURATOR_MODEL` | `haiku` | reviewer model (`claude -p --model`) |
| `curator_model` / `SKILL_CURATOR_CURATOR_MODEL` | (`= model`) | curator model |
| `max_turns` / `SKILL_CURATOR_MAX_TURNS` | `2` | `claude -p --max-turns` for both calls |
| `transcript_k` / `SKILL_CURATOR_TRANSCRIPT_K` | `40` | last-K turns fed to the reviewer (smaller = cheaper) |
| `auto_promote` / `SKILL_CURATOR_AUTO_PROMOTE` | `false` | enable `skill-review auto` (`references/` add to an existing umbrella only) |
| `signal_gate` / `SKILL_CURATOR_SIGNAL_GATE` | `true` | skip the model call for a summary with zero signal markers (`skip-no-signal` in ledger; ADR-0010) |
| `signal_markers` / `SKILL_CURATOR_SIGNAL_MARKERS` | (built-in regex) | override the marker pattern the gate matches on |
| `SKILL_CURATOR_STATE_DIR` | `~/.claude/skill-curator` | ledger + lock + config + reports |
| `SKILL_CURATOR_PROPOSALS_DIR` | `config data path state skill-proposals` | the staging gate |
| `SKILL_CURATOR_SKILLS_DIR` | `~/.claude/skills` | the live library + `_archive/` |
| `SKILL_CURATOR_MEMORY_LEDGER` | (unset; required) | the harvest ledger the surface line counts |
| `SKILL_CURATOR_SETTINGS` | `~/.claude/settings.json` | install/uninstall target (point elsewhere for a dry run) |
| `SKILL_CURATOR_REVIEWER_CMD` / `SKILL_CURATOR_CURATOR_CMD` | (unset) | test seam: replace the `claude -p` call with a mock |

Every reviewer run appends `total_cost_usd` to `ledger.jsonl`. The reviewer always runs `--allowedTools ""` (no model filesystem write); that is not configurable by design.

## Test

```bash
# Phase A
bash tests/test-transcript-parse.sh   # parser locked against a committed sample (6)
bash tests/test-reviewer.sh           # wrapper: stage / null / secret-drop / unavailable / lock (10)
bash tests/test-hook-async.sh         # hook returns fast; detached reviewer; reentrancy; disabled (4)
# Phase B
bash tests/test-staging-gate.sh       # draft stays in proposals/; traversal slug contained; no model write (5)
bash tests/test-promote.sh            # promote/reject/force-backup/secret-refuse/auto-eligibility (9)
bash tests/test-surface.sh            # SessionStart counts + JSON; disabled control (4)
bash tests/test-async.sh              # sleep-30 reviewer never blocks the hook (2)
bash tests/test-reentrancy.sh         # a reviewer cannot trigger a reviewer (3)
bash tests/test-curate.sh             # Phase C: curate propose-only / git-mv archive / restore / pinned-guard (9)
bash tests/test-install.sh            # idempotent install + surgical uninstall, temp settings.json (6)
```

All use a mock reviewer (`SKILL_CURATOR_REVIEWER_CMD`) / temp dirs; no live model, never the real
settings.json. Proof + a recorded run:
`docs/proof-of-done.md`.
