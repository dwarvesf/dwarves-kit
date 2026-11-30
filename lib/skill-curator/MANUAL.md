# skill-curator MANUAL

Daily-use guide. What it is + the design: [README.md](./README.md) and
[docs/architecture.md](./docs/architecture.md). When something breaks: [RUNBOOK.md](./docs/RUNBOOK.md).

| Task | Section |
|---|---|
| Install + verify | [1](#1-install-and-verify) |
| See what the loop staged | [2](#2-see-what-the-loop-staged) |
| Promote or reject a draft | [3](#3-promote-or-reject-a-draft) |
| Curate the skill library | [4](#4-curate-the-skill-library) |
| Tune cost + cadence | [5](#5-tune-cost-and-cadence) |
| Turn it off | [6](#6-turn-it-off) |

## 1. Install and verify

**What this does:** wires three hooks (async) into `~/.claude/settings.json` (skill-review on
PreCompact + SessionEnd, surfacing on SessionStart), backs the file up first, seeds the config.

```bash
cd lib/skill-curator     # from your consumer repo's dwarves-kit checkout
bash deploy/install.sh
../../bin/skill-improve status   # should print state dir, 0 drafts, 0 spend
```

**Gotcha:** install is idempotent (re-run adds no duplicate entries) and aborts if `settings.json`
is not valid JSON, after backing it up to `settings.json.bak-<ts>`. The reviewer only fires on a
real session end / compaction, so `status` stays empty until you have finished a substantial session.

## 2. See what the loop staged

**What this does:** shows the staged drafts and the 7-day reviewer spend.

```bash
bin/skill-improve status # staged-draft count + reviewer runs + loop spend (7d)
bin/skill-review list    # one line per draft: <slug>\t<description>
```

`bin/skill-improve status` reads `~/.claude/skill-curator/ledger.jsonl`; `bin/skill-review list` reads
the proposals dir (`config data path state skill-proposals`). SessionStart also surfaces a one-line summary at the top of each new
session.

**Gotcha:** the "staged memory" count in the SessionStart line comes from cc-harvest's ledger, not
this tool. If it reads 0 unexpectedly, see RUNBOOK incident 9 (the cc-harvest path coupling).

## 3. Promote or reject a draft

**What this does:** `skill-review` is the only writer of `~/.claude/skills/`. Promote moves a vetted
draft into the live library; reject sets it aside (recoverable).

```bash
skill-review list                 # pick a slug
# read <proposals dir>/<slug>/SKILL.md and vet it against the skill-review quality bar
skill-review promote <slug>       # mv into ~/.claude/skills/<slug>/
skill-review promote <slug> --force   # only if a live skill of that name already exists
skill-review reject <slug>        # mv to skill-proposals/_rejected/<slug>/ (recoverable, not deleted)
```

Or run the `/skill-review` skill for the guided, vet-each-draft flow (it runs the quality-bar
checklist for you, then calls these commands).

**Gotcha:** exit codes tell you why a promote refused: `2` no such draft, `3` the draft still
contains a secret-shaped string (scrub it), `4` a live skill exists (re-run with `--force`, which
backs the old one up to `_replaced/` first), `5` a move/mkdir failure. Never `--force` without
reading the live skill you are about to replace.

## 4. Curate the skill library

**What this does:** consolidates narrow skills into umbrellas and archives stale/superseded ones.
Propose-only by default; nothing changes without `--apply`. Never deletes.

```bash
bin/skill-improve curate          # writes a report; changes NOTHING. Read the report it prints the path to.
bin/skill-improve curate --apply  # execute the proposed archives: git mv to skills/_archive/
bin/skill-improve restore <name>  # bring an archived skill back
```

You can schedule a weekly report-only run of `bin/skill-improve curate` via launchd or cron, then read its report and run `--apply` by hand; see [deploy/macos/README.md](../../deploy/macos/README.md) for the kit's LaunchAgent pattern.

**Gotcha:** the curator NEVER archives a skill whose frontmatter has `pinned: true` (or
`cc-si-protected: true`), even if its plan names it. Pin anything you never want consolidated. Unlike
the reviewer, `curate` does not log a cost row to the ledger, so its spend is not in the 7-day line.

## 5. Tune cost and cadence

**What this does:** config lives at `~/.claude/skill-curator/config.toml` (copy of
`config/config.example.toml`). Every key is also overridable by a `SKILL_CURATOR_<KEY>` env var, and **env
wins** over the file. Tests use the env path; you will normally edit the file.

| Key / env | Default | Effect |
|---|---|---|
| `enabled` / `SKILL_CURATOR_ENABLED` | `true` | master switch for the skill-review hook + surfacing |
| `model` / `SKILL_CURATOR_MODEL` | `haiku` | reviewer model (`claude -p --model`) |
| `curator_model` / `SKILL_CURATOR_CURATOR_MODEL` | (= `model`) | curator model |
| `max_turns` / `SKILL_CURATOR_MAX_TURNS` | `2` | `claude -p --max-turns` for both calls |
| `transcript_k` / `SKILL_CURATOR_TRANSCRIPT_K` | `40` | last-K turns fed to the reviewer (smaller = cheaper) |
| `auto_promote` / `SKILL_CURATOR_AUTO_PROMOTE` | `false` | enable `skill-review auto` (references-add to an existing umbrella only) |
| `signal_gate` / `SKILL_CURATOR_SIGNAL_GATE` | `true` | skip the model call for a summary with zero signal markers (default-on cost gate; set `false` to opt out; ADR-0010) |
| `signal_markers` / `SKILL_CURATOR_SIGNAL_MARKERS` | (built-in regex) | override the marker pattern the gate matches on |
| `SKILL_CURATOR_STATE_DIR` | `~/.claude/skill-curator` | ledger + lock + config + reports |
| `SKILL_CURATOR_PROPOSALS_DIR` | `config data path state skill-proposals` | the staging gate |
| `SKILL_CURATOR_SKILLS_DIR` | `~/.claude/skills` | the live library + `_archive/` |
| `SKILL_CURATOR_MEMORY_LEDGER` | (unset; required) | the harvest ledger the surface line counts |
| `SKILL_CURATOR_SETTINGS` | `~/.claude/settings.json` | install/uninstall target (point elsewhere for a dry run) |
| `SKILL_CURATOR_REVIEWER_CMD` / `SKILL_CURATOR_CURATOR_CMD` | (unset) | test seam: replace the `claude -p` call with a mock |

To spend less: raise `transcript_k` only if drafts are missing context (smaller is cheaper), keep
`model = haiku`, or set `enabled = false`. The per-session trigger + single-flight lock already bound
cost to roughly one Haiku call per substantial session. `signal_gate` is on by default: it skips the
model entirely on sessions with no signal markers (skips are ledgered as `skip-no-signal` so you can
audit what it dropped; set `signal_gate = false` to review every session , see ADR-0010).

**Gotcha:** the reviewer always runs `--allowedTools ""` (the model can write nothing); that is not
configurable by design.

## 6. Turn it off

```bash
bash deploy/uninstall.sh          # removes ONLY this tool's hook entries from settings.json
# or, leave it installed but inert:
# set enabled = false in ~/.claude/skill-curator/config.toml
```

`uninstall.sh` backs up `settings.json` first and removes only entries whose command path matches
`skill-curator` (your other hooks survive). It leaves the ledger and any staged drafts in place,
those are yours, not the installer's, to delete.

**Gotcha:** uninstall does not remove any separate weekly curator LaunchAgent or cron job you configured yourself. Unload that scheduled job directly if you installed one.
