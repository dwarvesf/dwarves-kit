# Wiring agent runtimes

Use this when you run devkit from Claude Code, Antigravity (`agy`), Codex, or Devin and want the safety and ship gates active in that runtime instead of advisory only.

## What happens

- Every runtime reads the same root operating contract (`AGENTS.md`) and discovers portable skills from `.agents/skills/`.
- **Claude Code** runs the full hook roster across all lifecycle events via `hooks/hooks.json` (plugin) or root `settings.json` (bash installer).
- **Codex**, **Antigravity (`agy`)**, and **Devin** run the 12 shared `PreToolUse` and `Stop` guards through one entry point: `hooks/anchor-root.sh --runtime <codex|agy|devin> --event <PreToolUse|Stop> <guard>` with `hooks/entry-normalize.jq`.
- Shipping a manifest file inside the repo does not arm hooks by itself: Codex requires trusting definitions in `/hooks`, and `agy` and Devin require the owner to export `DEVKIT_ROOT` and register the manifest in that runtime's hook config.

## What you do

### 1. Claude Code

1. Install as a plugin (recommended) inside a Claude Code session:

```text
/plugin marketplace add dwarvesf/dwarves-kit
/plugin install kit@dwarves-marketplace
```

2. Or install via bash (`jq` and `git` required), then open a new session:

```bash
git clone https://github.com/dwarvesf/dwarves-kit.git ~/.claude/dwarves-kit
bash ~/.claude/dwarves-kit/install.sh
```

### 2. Codex

1. Add the marketplace and plugin:

```bash
codex plugin marketplace add dwarvesf/dwarves-kit
codex plugin add kit@dwarves-marketplace
```

2. Open `/hooks` inside Codex and trust the hook definitions from `hooks/codex-hooks.json`.
3. Re-open `/hooks` and re-trust whenever the kit updates (each entry pins SHA-256 hashes of `anchor-root.sh`, `entry-normalize.jq`, and its guard script).

### 3. Antigravity (`agy`)

1. Point `DEVKIT_ROOT` at your kit checkout (for example `export DEVKIT_ROOT="$HOME/.claude/dwarves-kit"` in your shell profile).
2. Register `$DEVKIT_ROOT/hooks/agy-hooks.json` in your Antigravity hook configuration so `PreToolUse` and `Stop` invoke the `devkit` hook block.
3. Verify `jq` is on `PATH` and skills resolve via `~/.agents/skills/` (or repo `.agents/skills/`).

### 4. Devin

1. Point `DEVKIT_ROOT` at your kit checkout (`export DEVKIT_ROOT="$HOME/.claude/dwarves-kit"`).
2. Register `$DEVKIT_ROOT/hooks/devin-hooks.json` in your Devin hook configuration.
3. Verify `jq` is on `PATH` and `DEVIN_PROJECT_DIR` (or tool `workdir`) points at the target repo.

### 5. Verify any non-Claude runtime from the shell

Run one synthetic `PreToolUse` payload through `anchor-root.sh` to confirm the guard blocks destructive commands and allows safe ones:

```bash
printf '{"tool_name":"Bash","tool_input":{"command":"git status"}}\n' \
  | bash hooks/anchor-root.sh --runtime codex --event PreToolUse hooks/safety-gate.sh
echo "exit=$?"

printf '{"toolCall":{"name":"run_command","args":{"CommandLine":"git push --force origin main"}}}\n' \
  | bash hooks/anchor-root.sh --runtime agy --event PreToolUse hooks/safety-gate.sh
echo "exit=$?"
```

## What you will see

Safe `codex` command exits `0` with no output; blocked `agy` command returns a JSON deny object on stdout (real output from `hooks/anchor-root.sh`):

```text
exit=0
{"decision":"deny","reason":"BLOCKED: Force push is dangerous. Use --force-with-lease if you must overwrite remote history."}
exit=0
```

In `codex` and `devin`, a `PreToolUse` block prints the reason on stderr and exits `2`. Advisory notes from non-blocking guards append tab-separated lines to `${TMPDIR:-/tmp}/devkit-entry.log`.

## When it breaks

| You see | Do this |
|---|---|
| `agy` or Devin never blocks a dangerous command | Confirm `DEVKIT_ROOT` is exported in the runtime's environment and that `hooks/agy-hooks.json` or `hooks/devin-hooks.json` is registered in the runtime's hook config. |
| `dwarves-kit: trusted hook content changed` (exit 2) in Codex | A pinned hook script changed without repinning, or you updated the kit. Run `bash lib/codex/repin.sh check`, update via `bash lib/codex/repin.sh` if developing locally, and re-trust the definitions in Codex `/hooks`. |
| `devkit: jq missing` | Install `jq` onto `PATH`. Blocking guards fail closed when `jq` is absent. |
| `devkit: <guard> failed closed (exit ...)` | Check `DEVKIT_ROOT`, file permissions on `hooks/*.sh`, and whether the guard hit the 28-second `DEVKIT_ENTRY_TIMEOUT` watchdog. |
| Hooks did not arm in Claude Code right after `install.sh` | Start a new Claude Code session; running sessions and single-shot headless runs do not reload newly written `settings.json` hooks. |

## Related

- [`../reference/agent-runtimes.md`](../reference/agent-runtimes.md): full 4-runtime contract, tool-name normalization, and decision mapping
- [`../reference/hooks.md`](../reference/hooks.md): every hook's message prefix, knobs, and module
- [`../reference/install.md`](../reference/install.md): install layers, modules, and plugin-vs-bash detection
- [`adopt.md`](adopt.md): adopting a repository after your runtime is wired
