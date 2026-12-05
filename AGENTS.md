# AGENTS.md: the operating layer

Four-zone operate-contract. `$K` = `${DWARVES_KIT:-$HOME/.claude/dwarves-kit}`.

## Enforcement boundary

- **Claude Code** enforces everything (`hooks/hooks.json` / `settings.json`).
- **Codex, Antigravity (`agy`), and Devin** enforce 12 PreToolUse/Stop guards via `hooks/anchor-root.sh --runtime <codex|agy|devin>` (`docs/reference/agent-runtimes.md`).
- **Other runtimes** are **advisory only**.

Layering: `docs/reference/architecture.md` ("Hook fallback layer"), `docs/reference/PHILOSOPHY.md`, `CLAUDE.md`.

## 1. Read in this order

1. `AGENTS.md`
2. `CLAUDE.md`
3. Active `docs/specs/SPEC-NNN-<slug>.md` (`## Verification`, `## After state`)
4. `docs/reference/architecture.md`, `docs/reference/data-flow.md`, `docs/WORKFLOW.md` ("Mega-goal delegate execution")

## 2. Task loop

Smallest verifiable increment, verified locally, committed. Routing: design -> `/kit:think` -> `/kit:design`; bugs -> `/kit:debug`.

0. **Take work.** Handed task or `bash "$K/lib/board/backlog.sh" next`. New board rows require operator ask or blocker (`board-row-ok: <reason>`).
1. **Classify & gate.** Run `bash "$K/lib/classify/task-type-classify.sh" classify "<task>"`; run `/kit:grill` (tiny exempt) and log `bash "$K/lib/gate/gate-ledger.sh" record <rid> grill ran|skipped "<reason>"`. Define `Done =` via `bash "$K/lib/gate/proof-gate.sh" contract "<task>"`.
2. **Read spec**, implement minimal diff, verify locally (`## Verification`), never claim unrun checks.
3. **Commit:** conventional commit, <=72 chars, no spec/ticket IDs in subject (`commit-format`; `ship-gate` + `push-to-main` guard push).

- **One rid:** `bash "$K/lib/gate/gate-ledger.sh" rid` (branch slug; refuses main/master/detached).
- **Show the road, then your position on it:** `gate-ledger.sh plan|progress|record|descent|outcome` (`HOOK-ENFORCED` at ship); `review-team` on `lib/`/`hooks/`; `battery-gate.sh`; `spec-next.sh reserve`; `proof-table-gen.sh` (`docs/WORKFLOW.md`, `docs/verification/README.md`).

## 3. Done means

AC met, verifier ran check against `Done =`, review recorded, proof captured (`Output:` or image; `ship-gate` refuses words alone).

- **Fast tests:** iterate on `tests/test-<name>.sh`; regressions via `bash tests/run-all.sh --changed --time`; never `--all` locally (`docs/reference/operations.md`).
- **Deployable-done:** `stateful` diffs (`proof-ledger.sh classify`) owe `deploy-proof` + `UAT` (`proof-ledger.sh check`); inert/library/refactor/docs unchanged.
- **Understanding axis (ADR-0031):** advisory only; never blocks builds.

## 4. Pause if (ask a human)

Stop and name the blocker before:
- **Architecture direction** (new component, interface/data-model shape).
- **Source-of-truth hierarchy** (two canonical files disagree).
- **Validation removal** (weakening/deleting a test, hook, or guardrail).
- **Risk-classification change** (lighter lane or dropped phase).
- **Privacy / security** (secrets, credentials, access scope, outbound data).

## Self-intro

`/kit:` commands and dispatched agents open once with `[kit:<name>] <one-line purpose>` (`docs/MANUAL.md`).

## Kit composition & boundaries

- `lib/<subsystem>/` modules, standalone `<subsystem> <verb>`, `stats` read plane, `install.sh --with` (`docs/WORKFLOW.md`, `docs/reference/install.md`).
- `dwarves-kit` (process), `learning-kit` (learning), `context-kit` (knowledge tree; ADR-0036).
- `/goal` projection (`commands/assign.md`): Context-to-read = Zone 1, Constraints = CLAUDE.md/AGENTS.md, Operating rules = Zone 2, Validation loop = Spec `## Verification`, Done-when = Zone 3 + `## After state`, Pause-if = Zone 4.

## Contributor harness

Mirrored in `docs/team/TEAM-WORKFLOW.md` (BLD-01, BLD-02): `scripts/doctor.sh --fix` (BLD-07), `scripts/check.sh` (VER-01, BLD-06, CI-01, CI-05), templates/proof/PRs (PLAN-01, PLAN-04, VER-02, VER-03, VER-04, VER-05, MRG-01, MRG-02), `scripts/pr-merge.sh` (BLD-03, MRG-03, MRG-04, MRG-06), lessons/Cursor/docs/release (BLD-04, BLD-08, IDEA-01, DSN-01, DSN-02, REL-01, REL-02, REL-04).

| Door | Paths | Second yes |
|---|---|---|
| Core gates | `hooks/`, `lib/gate/`, `install.sh`, `SECURITY.md`, `LICENSE` | `@consolelabs` |

<!-- provenance: SPEC-070, SPEC-063, ADR-0031, SPEC-128, SPEC-129, SPEC-132 -->
