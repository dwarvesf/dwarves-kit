# Adopt a repo

Use this when you installed the kit and want one of your repos to use it: classify the work, pick a lane, and have the ship gate engage on push.

![What /kit:adopt writes into a repo: an AGENTS.md pointer, a CLAUDE.md loader block, a WORKFLOW.md pointer, the proof marker, and a starter .kit.toml.](../figures/adopt.png)

_Figure: adoption writes a few small pointer files. The engine stays in the kit install and is never copied into your repo._

## What happens

- `/kit:onboard` is the guided first run. It detects how the kit is installed, offers to adopt the current repo, lets you pick modules, and ends with a short tour.
- `/kit:adopt` is the part that writes. It calls `lib/adopt.sh`, which only creates files and never overwrites one you wrote.
- The files are small pointers. `AGENTS.md` carries four default rules, which apply only where the repo states no rule of its own, and a link to the full contract. `WORKFLOW.md` points at the installed lane matrix.
- `CLAUDE.md` gets a loader block, because Claude Code reads `CLAUDE.md` and not `AGENTS.md`.
- The proof marker `docs/verification/README.md` is what makes the ship gate engage. A fresh `kit.toml` (`[dev.gate]`) turns `proof_of_done` and `lane_gates` on for the repo. If `kit.toml` already exists with `[repo]`, `[dev.modules]` and `[dev.gate]` are appended without touching `[repo]`.

## What you do

1. Install the kit, then open a session in the repo you want to adopt.
2. Say `/kit:onboard` for the guided path. Every write is previewed and confirmed, and a "no" changes nothing. Or run `/kit:adopt` directly.
   `/kit:onboard` asks, in order, with a default on every question so Enter takes the sane choice:

   - How is the kit installed here: plugin, bash, both, or not at all? "Both" gets a warning, because the hooks would fire twice.
   - Adopt this repo now? Yes is the default. The kit shows a dry run first.
   - Which modules do you want? The default is the kit baseline. Adoption happens once, after you pick, in one call.
   - Does any chosen module need a setting before it does anything? The kit prints the exact line to add or the `export` to run.
   - After `/kit:wrap` reports, should it build and merge the follow-ups itself? The choices are `off`, `lanes`, and `all`. The answer goes in your own `kit.toml`, never in the repo.
   - Do you want a board in this repo? The kit offers it and never assumes it.

   It ends with a short tour of two ideas: the lane and the proof of done.
3. To check first, run `bash ~/.claude/dwarves-kit/lib/adopt.sh --check .`. It exits 0 when adopted and 1 when not, and writes nothing.
4. To preview, add `--dry-run`. To seed modules in a fresh `.kit.toml`, add `--with board,session` (exactly the modules you name start on).
5. Commit what adoption wrote. `lib/adopt.sh` does not commit. To adopt several repos and land one PR each, use `bin/wrap adopt <repo>...`; it is a dry run until you add `--apply`.
6. Open a session in the adopted repo and say `/kit:start`.

**Refresh.** After you edit `[dev.modules]` in `kit.toml`, run `/kit:adopt --refresh`. It re-syncs the `WORKFLOW.md` pointer and the `CLAUDE.md` block and re-wires the project settings file to match. If the repo still uses a legacy `.kit.toml`, `--refresh` migrates it into `kit.toml` under `[dev.*]` (preserving `[repo]` if present) and removes `.kit.toml`. The merge is per key: a key `kit.toml` already sets wins and every other legacy key is added. `extra_hard_paths` and `hard_path_canaries` are unioned, since both files were read before. Legacy entries that were not in effect (a lane `light` beside `kit.toml` `phases`, exemption tables beside `kit.toml` ones) are kept as comments. An existing `AGENTS.md` and proof marker are never touched. An old, unmodified kit `AGENTS.md` is replaced only with `--refresh --swap-agents`.

**Undo.** Nothing removes adoption for you. Delete the files it created, or revert the commit that added them. Removing `docs/verification/README.md` takes the repo out of the ship gate. Remove the `kit:adopt` block from `CLAUDE.md` by hand.

**One guide file.** `--single-source` folds `CLAUDE.md` into `AGENTS.md` and leaves `CLAUDE.md` as a one-line import. If both files exist and differ, it refuses and writes nothing.

**No CLAUDE.md at all.** A repo that wants `AGENTS.md` as its only instruction file sets one key in its `kit.toml` (or `[adopt]` in legacy `.kit.toml`):

```toml
[dev.adopt]
agents_only = true
```

With the key set, `adopt` never creates a `CLAUDE.md` shim, and `adopt --refresh` removes an existing pure 1-line `@AGENTS.md` `CLAUDE.md` shim while leaving any custom `CLAUDE.md` untouched. The operate-contract block lands in `AGENTS.md` (the same managed block `--single-source` writes), `adopt --check` stops asking for `CLAUDE.md`, and `bin/wrap adopt` stops counting a dirty `CLAUDE.md` as a collision. The key wins over `--single-source`. The default is `false`, so no other repo changes.

This needs Claude Code v2.1.277 or later. From that version Claude Code reads `AGENTS.md` directly when no `CLAUDE.md` exists in the working directory or above it ([docs](https://code.claude.com/docs/en/memory), section "AGENTS.md"). Before v2.1.281 some sessions, such as Bedrock or telemetry off, read only `CLAUDE.md`. If your team runs older builds, leave the key off. The session-start check in `hooks/context-readiness.sh` no longer warns about a missing `CLAUDE.md` when `AGENTS.md` exists. Detail: `kit.toml` `[adopt] agents_only`.

## What you will see

A first run in a fresh repo, on a machine with the kit plugin installed:

```
$ bash ~/.claude/dwarves-kit/lib/adopt.sh --check .
not adopted: .
$ bash ~/.claude/dwarves-kit/lib/adopt.sh .
adopt: project hook-module wiring for . -> modules: board (project settings.json left alone, the kit plugin already registers every hook)
adopt: . (updated)
$ bash ~/.claude/dwarves-kit/lib/adopt.sh --check .
adopted: .
$ bash ~/.claude/dwarves-kit/lib/adopt.sh .
adopt: project hook-module wiring for . -> modules: board (project settings.json left alone, the kit plugin already registers every hook)
adopt: . (already adopted, no-op)
```

The repo now holds `AGENTS.md`, `CLAUDE.md`, `WORKFLOW.md`, `.kit.toml`, and `docs/verification/README.md`. If you already had an `AGENTS.md`, the dry run says so and leaves it:

```
adopt: AGENTS.md is not a kit file, 1 lines (left alone)
```

## When it breaks

| You see | Do this |
|---|---|
| `/kit:onboard` says the kit is not installed | Install it first: `/plugin marketplace add consolelabs/devkit`, then `/plugin install kit@dwarves-marketplace`. Run `/kit:onboard` again. |
| `onboard` warns that a plugin and a bash install are both present | The hooks fire twice. Keep one path; the warning names how to remove the other. |
| `AGENTS.md is not a kit file ... (left alone)` | Expected. Your file stays. The operate-contract block lands in `CLAUDE.md`. |
| A module change had no effect | Edit `[dev.modules]` in `kit.toml` (or `[modules]` in `.kit.toml`), then run `/kit:adopt --refresh`. On a plugin machine the plugin registers every hook, so the choice is recorded but adds no project hooks. |
| The ship gate never engages | Run `--check`. If it says not adopted, check that `docs/verification/README.md` exists. |
| `--single-source` exits 1 | Both guide files exist and differ. Merge them by hand, then run it again. |
| `adopt` keeps writing `CLAUDE.md` and you want it gone | Set `[dev.adopt] agents_only = true` in the repo's `kit.toml` and run `/kit:adopt --refresh` (removes a pure 1-line `@AGENTS.md` shim automatically; remove custom blocks by hand). |

## Related

- [gates-and-proof.md](gates-and-proof.md) explains the ship gate the proof marker turns on.
- [spine.md](spine.md) is the map of what to do after adoption.
- [wrap.md](wrap.md) covers landing the adoption PR with the rest of a session.
- `docs/reference/consumer-contract.md` is the contract adoption wires up.
