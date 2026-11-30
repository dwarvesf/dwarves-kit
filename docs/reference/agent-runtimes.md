# Agent runtimes: one contract for four runtimes

Canonical integration specification for running devkit across **Claude Code**, **Antigravity (`agy`)**, **Codex**, and **Devin**. For the step-by-step setup guide, see [`../guides/runtimes.md`](../guides/runtimes.md). For per-hook messages and knobs, see [`hooks.md`](hooks.md).

## Runtime matrix

| Runtime | Operating contract | Portable skills | Hook manifest | How hooks run | What the owner must register |
|---|---|---|---|---|---|
| **Claude Code** | `AGENTS.md` + `CLAUDE.md` | `.agents/skills/` (symlinked as `skills/` and `~/.claude/skills/`) | `hooks/hooks.json` (plugin) or root `settings.json` (bash install) | Full hook set across SessionStart, UserPromptSubmit, PreToolUse, PostToolUse, PreCompact, Stop, SessionEnd, Notification, PermissionRequest, StatusLine; every hook except `secrets-guard.sh` runs via `hooks/anchor-root.sh <hook>` | Install plugin (`/plugin marketplace add dwarvesf/dwarves-kit`, `/plugin install kit@dwarves-marketplace`) or run `bash install.sh`, then start a new session |
| **Codex** | `AGENTS.md` | `.agents/skills/` | `hooks/codex-hooks.json` (via `.codex-plugin/plugin.json`) | 12 shared PreToolUse and Stop guards via `hooks/anchor-root.sh --runtime codex --event <PreToolUse\|Stop> <guard>` with inline SHA-256 verification | Add plugin (`codex plugin marketplace add dwarvesf/dwarves-kit`, `codex plugin add kit@dwarves-marketplace`), then trust definitions in `/hooks` and re-trust after every kit update |
| **Antigravity (`agy`)** | `AGENTS.md` | `.agents/skills/` | `hooks/agy-hooks.json` | 12 shared PreToolUse and Stop guards via `hooks/anchor-root.sh --runtime agy --event <PreToolUse\|Stop> <guard>` | Set `DEVKIT_ROOT` to the kit checkout path and register `hooks/agy-hooks.json` in your `agy` hook configuration (inert until registered) |
| **Devin** | `AGENTS.md` | `.agents/skills/` | `hooks/devin-hooks.json` | 12 shared PreToolUse and Stop guards via `hooks/anchor-root.sh --runtime devin --event <PreToolUse\|Stop> <guard>` | Set `DEVKIT_ROOT` to the kit checkout path and register `hooks/devin-hooks.json` in your Devin hook configuration (inert until registered) |
| **Other runtimes** | `AGENTS.md` | `.agents/skills/` (if supported) | None | Standalone `bin/<subsystem>` CLI works from any shell; hooks are advisory only | None |

## Shared hook entry (`hooks/anchor-root.sh --runtime`)

```text
  Claude Code ──────────────────────> anchor-root.sh <guard> ───────────────────> guard.sh
                                          (cd repo root, check [modules])

  Codex  (hooks/codex-hooks.json) ─┐
  agy    (hooks/agy-hooks.json)   ─┼─> anchor-root.sh --runtime <rt> --event <ev> <guard>
  Devin  (hooks/devin-hooks.json) ─┘        |
                                            +-> jq -f hooks/entry-normalize.jq  (normal form)
                                            +-> check [modules] (spine always runs)
                                            +-> watchdog (DEVKIT_ENTRY_TIMEOUT, default 28s)
                                            +-> guard.sh (plus shell/patch path scan for secrets-guard)
                                            `-> runtime-specific deny / ask / continue output
```

### The 12 shared guards

`codex-hooks.json`, `agy-hooks.json`, and `devin-hooks.json` wire the same 12 guards across two events:

- **PreToolUse (9 guards):** `safety-gate.sh`, `ship-gate.sh`, `commit-format.sh`, `board-row-gate.sh`, `batch-debt-warn.sh`, `secrets-guard.sh`, `spec-drift-guard.sh`, `money-gate.sh`, `tool-policy-guard.sh`.
- **Stop (3 guards):** `anti-rationalization.sh`, `slop-cleaner.sh`, `citation-guard.sh`.

Spine guards (`safety-gate.sh`, `secrets-guard.sh`, `ship-gate.sh`, `spec-drift-guard.sh`, `commit-format.sh`, `anti-rationalization.sh`) run unconditionally. Module-gated guards check `lib/config/hook-module.sh` against `lib/config/modules.tsv` and exit 0 when their module is off.

### Tool-name and payload normalization (`hooks/entry-normalize.jq`)

`entry-normalize.jq` translates runtime stdin JSON into Claude Code normal form before invoking the guard:

| Normal tool | Codex | Antigravity (`agy`) | Devin |
|---|---|---|---|
| `Bash` | `Bash` | `run_command` | `exec` |
| `Read` | (via `Bash`) | `read_file`, `view_file` | `read` |
| `Write` | (via `apply_patch`) | `write_file` | `write` |
| `Edit` | `apply_patch` | `edit_file`, `replace_file_content`, `multi_replace_file_content` | `edit`, `apply_patch` |
| `Grep` | `Grep` | `grep_search` | `grep` |
| `Glob` | `Glob` | `find_by_name` | `glob` |

Working directory resolution:
- **Codex:** `.cwd`, else `$PWD`.
- **Antigravity (`agy`):** `.cwd`, else `.workspacePaths[0]`, else `$PWD`.
- **Devin:** `.tool_input.workdir`, else `$DEVIN_PROJECT_DIR`, else `.cwd`, else `$PWD`.

For `secrets-guard.sh` on `PreToolUse`, `anchor-root.sh` also extracts candidate file paths from `Bash` commands (resolving relative paths after `cd`) and `apply_patch` headers (`*** Add/Update/Delete File:` and `Move to/from:`) and runs `secrets-guard.sh` against each path.

### Decision mapping, redaction, and failure posture

`anchor-root.sh --runtime` redacts token-shaped strings (`ghp_*`, `sk-*`, `xox*-*`, `AKIA*`, 32+ hex strings) before emitting any reason text.

| Guard outcome | Codex | Antigravity (`agy`) | Devin |
|---|---|---|---|
| Block (`exit 2`) on PreToolUse | Reason on stderr, `exit 2` | `{"decision":"deny","reason":...}`, `exit 0` | Reason on stderr, `exit 2` |
| Block (`exit 2`) on Stop | Reason on stderr, `exit 2` | `{"decision":"continue","reason":...}`, `exit 0` | `{"decision":"block","reason":...}`, `exit 0` |
| Ask (`permissionDecision: "ask"`) | Treated as deny (`confirm by hand: ...`), `exit 2` | `{"decision":"ask","reason":...}`, `exit 0` | Treated as deny (`confirm by hand: ...`), `exit 2` |
| Advisory note (`additionalContext` / `systemMessage`) | Appended to `${TMPDIR:-/tmp}/devkit-entry.log`, `exit 0` | Appended to `${TMPDIR:-/tmp}/devkit-entry.log`, `exit 0` | Appended to `${TMPDIR:-/tmp}/devkit-entry.log`, `exit 0` |
| Internal error / timeout / missing `jq` | Blocking guards **fail closed**; note-only guards (`batch-debt-warn`, `spec-drift-guard`, `slop-cleaner`) **fail open** and log to `${TMPDIR:-/tmp}/devkit-entry.log` | Same fail-closed / fail-open split | Same fail-closed / fail-open split |

### Codex SHA-256 trust pinning (`lib/codex/repin.sh`)

Every command in `hooks/codex-hooks.json` verifies the SHA-256 digests of `hooks/anchor-root.sh`, `hooks/entry-normalize.jq`, and its target guard script before calling `exec`. Modified hook code exits `2` (`dwarves-kit: trusted hook content changed`) until a maintainer runs `bash lib/codex/repin.sh` and the owner re-trusts the updated command strings in Codex `/hooks`. `bash lib/codex/repin.sh check` verifies pin freshness in tests.

## Portable skills (`.agents/skills/`)

All portable `SKILL.md` playbooks live in `.agents/skills/<name>/SKILL.md` (with root `skills` symlinked to `.agents/skills` for Claude Code compatibility). `install.sh` symlinks every skill into both `~/.agents/skills/` and `~/.claude/skills/`, so Claude Code, Antigravity, Codex, and Devin discover the same skill set without duplicate copies. See [`skills.md`](skills.md) for the roster.

## Authoring surfaces and CLI fallback

- **Slash commands (`commands/*.md`) and subagent prompts (`agents/*.md`)** are Claude Code authoring surfaces.
- **Standalone CLI (`bin/<subsystem>`)** works identically in every runtime and bare terminal without slash commands (for example `bin/board`, `bin/classify`, `bin/gate`, `bin/spec`, `bin/stats`, `bin/wrap`, `bin/precedent`).
- **Session lifecycle hooks** (`SessionStart`, `UserPromptSubmit`, `PostToolUse`, `PreCompact`, `SessionEnd`, `Notification`, `PermissionRequest`, `StatusLine`) run only in Claude Code today; `codex-hooks.json`, `agy-hooks.json`, and `devin-hooks.json` cover `PreToolUse` and `Stop`.
