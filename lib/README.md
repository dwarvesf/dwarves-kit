# `lib/`, kit engine helpers, grouped by subsystem

The kit's `lib/` scripts are call-by-path helpers (`bash "$DIR/x.sh"`, `$DIR`
resolved from the caller's own `BASH_SOURCE`). Claude Code's loader does not
depth-constrain `lib/`, so the files are grouped into subsystem subdirectories.
Each real file lives in exactly ONE place, its subsystem dir; there are **no
alias symlinks** (`find lib -maxdepth 1 -type l` is empty). Single-purpose
orphans with no cluster stay as bare scripts at the root.

## Subsystems

Every `lib/` directory has one row.

| Dir | Purpose |
|---|---|
| [`adapters/`](adapters/README.md) | Connectors behind one interface (Apple Reminders, Notion, Hermes kanban, Multica, GitHub issues): a manifest and an entry module each. Core `board` and `sync` read the manifests and name no app. |
| [`adopt/`](adopt/README.md) | `/kit:adopt` support: the AGENTS pointer template and known old-copy hashes. The driver is `adopt.sh` at the root. |
| [`audit/`](audit/README.md) | `audit.sh`, the cadence trigger for the audit-loop instances (`bin/audit`). |
| [`bench/`](bench/README.md) | The bench plane: a comparative benchmark runner, its `dashboard.py` control-plane view, and the lens eval. Backs `skills/observe`. |
| [`board/`](board/README.md) | The kanban cockpit: `board.sh` and its verbs (`work`, `mirror`, `writeback`, `promote`), `backlog.sh`, `parse-board.sh`. Entry: `bin/board`. |
| [`classify/`](classify/README.md) | The classifiers: lane, role, significance, task type and route suggestion. Entry: `bin/classify`. |
| [`codex/`](codex/README.md) | `repin.sh`, a hand-run verb that recomputes the sha256 pins in `hooks/codex-hooks.json`. |
| [`config/`](config/README.md) | The config layer: `kit-config.sh` resolver (project > operator > kit-root), `modules.tsv` (the one module table), `module-registry.md` (module to stage map). |
| [`cosmetic/`](cosmetic/README.md) | The `cosmetic` module's docs: six session-comfort hooks that sit outside the loop. The hook scripts live in `hooks/`. |
| [`decide/`](decide/README.md) | `flick.sh`, the decide engine: answer a pick-one-of-N question through a decision API, shadow-only and fail-open. Entry: `bin/flick`. |
| [`docdrift/`](docdrift/README.md) | `refcheck.sh`, Tier 1 of the `kit:doc-drift` audit: dead in-repo path references in living docs. |
| [`gate/`](gate/README.md) | The Check stage's engine: gate and proof ledgers, ship rules, dispatch gate, quiz gate, coverage-delta, mutation-smoke, battery and doc-projection checks. Entry: `bin/gate`; see `gate/README.md`. |
| [`gauntlet/`](gauntlet/README.md) | `stats.sh`, a read-only projection over the gauntlet run-record corpus. |
| [`goal/`](goal/README.md) | Goal drafts and the running-goal registry, attempt state, mega-goal merge helpers, the handoff generator. Entry: `bin/goal`. |
| [`host/`](host/README.md) | `load-warn.sh`, one warning line when the host is too loaded for a heavy run. |
| [`intake/`](intake/README.md) | `intake.sh`, the knowledge-intake dedup gate (`bin/intake`). No command, skill or hook in this kit calls it: the callers are an operator's own intake skills, so a kit-only install never exercises it. |
| [`ledger/`](ledger/README.md) | `ledger.sh`, the kit's one append substrate that the gate, proof and telemetry writers share. |
| [`lint/`](lint/README.md) | `scattered-ids.sh`, the lint for spec, task and ADR ids outside their sanctioned homes. Entry: `bin/lint`. |
| [`loop/`](loop/README.md) | `ql-verdict.sh`, the one QL-VERDICT parser and the `resume` verb that derives a bounded loop's next round from its own record. |
| [`mega/`](mega/README.md) | The mega-goal engine: `mega.sh` status reconcile against git truth, report, review and runs-dashboard halves, and `mega tick`, the one writer that records a merged sub-goal from gh truth. Entry: `bin/mega`. |
| [`money-gate/`](money-gate/README.md) | The `money_gate` module: a PreToolUse guard that asks before a money-touching edit lands in a repo you named financial. |
| [`plugin-check/`](plugin-check/README.md) | Read-only freshness lens over the installed Claude Code plugins. Entry: `bin/plugin-check`. |
| [`precedent/`](precedent/README.md) | "Have we done this before?": the records and inventory surfaces. Entry: `bin/precedent`. |
| [`proof/`](proof/README.md) | `asset.sh`, the proof-asset pipeline behind `bin/proof-asset`, and `digest.sh`, the manifest digest parser. |
| [`proof-capture/`](proof-capture/README.md) | The `proof_capture` module: makes one PNG from a page or one GIF from a terminal tape for visual proof; a standalone directory. Entry: `bin/proof-capture`. |
| [`prose-rag/`](prose-rag/README.md) | The `prose_rag` module: local semantic search over your own prose corpus, for prompt injection. Entry: `bin/prose-rag`. |
| [`queue/`](queue/README.md) | The overnight queue launcher, the non-LLM orchestrator (`orchestrate.sh`, one fresh session per sub-goal), harness and Orca backends. Entry: `bin/queue`. |
| [`reflect/`](reflect/README.md) | The Reflect stage: reads what the harness recorded, proposes work into staging, drains and promotes it. Entry: `bin/reflect`. |
| [`registry/`](registry/README.md) | `feature-registry.sh`, the generator for `docs/reference/FEATURES.md`, plus the id-parenthetical stripper. |
| [`repohygiene/`](repohygiene/README.md) | Tier 1 of the `kit:repo-hygiene` audit: mechanical findings on decayed files in one git repo. |
| [`session/`](session/README.md) | `session.sh`, the verb dispatcher (`bin/session`), the shared transcript parser, `handoffs.sh`, and the sub-tools `recall/` `observe/` `intel/` `audit/`. |
| [`skill-curator/`](skill-curator/README.md) | The skill half of the self-improvement loop: drafts a SKILL.md from a session, a promote gate, and a consolidating curator (`bin/skill-improve`, `bin/skill-review`). |
| [`spec/`](spec/README.md) | Spec index, depth, find, next and task-done helpers. Entry: `bin/spec`. |
| [`stats/`](stats/README.md) | The read plane: a stateless, read-only projection over the append-only ledgers (Python, run via `uv`). Entry: `bin/stats`. |
| [`sync/`](sync/README.md) | Board sync: the engine, planner and sweep for two-way sync between `BACKLOG.md` and its spokes. The spokes are adapters in `adapters/`. |
| [`system-design/`](system-design/README.md) | The UML drawing-set engine behind `skills/system-design`: renders `docs/SYSTEM-DESIGN.md` as HTML with the delta marked (bash + git to build, node optional). |
| [`telemetry/`](telemetry/README.md) | Lane telemetry, the durable log-dir resolver (`kit-log-dir.sh`), hook-log dir, ledger migration, egress-fail. |
| [`ui-verify/`](ui-verify/README.md) | Headless Playwright scenario runner (`run.mjs`) behind `kit:ui-acceptance-verifier`: runs a lead-written scenario against a PR preview and judges each criterion. |
| [`update-check/`](update-check/README.md) | The `update_check` core module's docs: a SessionStart notice (`hooks/kit-update-notice.sh`) when a newer release exists. |
| [`webcheck/`](webcheck/README.md) | Audits a live public website for agent readiness (stdlib Python, read-only HTTP). |
| [`worktree-provision/`](worktree-provision/README.md) | Provisions a fresh git worktree: links the gitignored env and runs the project install. Entry: `bin/worktree-provision`. |
| [`wrap/`](wrap/README.md) | The landing step after ship: scan, apply, merge, land, start, rebase, log, adopt and more; verb table in `docs/reference/wrap.md`. Entry: `bin/wrap`. |
| *(root)* | `adopt.sh` (the `/kit:adopt` driver), `explain.sh` (`/kit:explain` engine), `pitch.sh` (`/kit:pitch` engine), `onboard-detect.sh` (install-mode detector for `/kit:onboard`): orphans, no cluster |

## Resolution scheme (the `LIB_ROOT` anchor, no shims)

Every `lib/` script resolves its own dir from `BASH_SOURCE` (`SELF_DIR`) and,
when it needs a cross-subsystem sibling, computes ONE anchor:

```sh
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_ROOT="$(cd "$SELF_DIR/.." && pwd)"   # the lib/ dir
```

- **Same-subsystem** sibling  ->  `"$SELF_DIR/<callee>.sh"` (the real file sits
  right beside the caller).
- **Cross-subsystem** sibling  ->  `"$LIB_ROOT/<callee-subsystem>/<callee>.sh"`
  (e.g. `queue/orchestrate.sh` calls `"$LIB_ROOT/gate/gate-ledger.sh"`).
- **Repo-root** file (WORKFLOW.md, docs/, _meta/)  ->  `"$LIB_ROOT/.."` (two
  levels above a `lib/<subsystem>/` script). A bare root orphan (`pitch.sh`) sets
  `LIB_ROOT="$SELF_DIR"` since its own dir already IS `lib/`.

There are NO alias symlinks and NO dispatcher; the anchor is the whole mechanism.
External callers (hooks, commands, tests, `install.sh`) reference the real
subsystem path `lib/<subsystem>/<name>.sh` directly.

**Adding a file to a subsystem:** drop it in the subsystem dir. If it makes a
cross-subsystem sibling call, reference it as `"$LIB_ROOT/<subsystem>/<name>.sh"`
(add the `LIB_ROOT` line if the script does not have one yet). Nothing else, no
shim to register.
