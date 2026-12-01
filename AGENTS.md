# AGENTS.md: the operating layer

Tool-agnostic front door (Claude Code, Codex, Gemini, human): four-zone operate-contract. `$K` below is `${DWARVES_KIT:-$HOME/.claude/dwarves-kit}`.

## Enforcement boundary

**Contract, not a guardrail.** Hooks share one entry (`hooks/anchor-root.sh`); coverage varies by runtime:
- **Claude Code** enforces everything (all hooks in `hooks/hooks.json` / `settings.json`).
- **Codex, Antigravity (`agy`), and Devin** enforce the 12 PreToolUse/Stop guards via `hooks/anchor-root.sh --runtime <codex|agy|devin>` (`hooks/codex-hooks.json` trusted in `/hooks`; `hooks/agy-hooks.json` and `hooks/devin-hooks.json` owner-registered with `DEVKIT_ROOT`; `docs/reference/agent-runtimes.md`).
- **Other runtimes** (or unregistered manifests) are **advisory only**.

Layering: `docs/reference/architecture.md` ("Hook fallback layer"), `docs/reference/PHILOSOPHY.md`, `CLAUDE.md`.

## 1. Read in this order

1. `AGENTS.md` - operate-contract.
2. `CLAUDE.md` - CC layer (stack, rules, hooks, commands).
3. `docs/specs/SPEC-NNN-<slug>.md` - active spec (`## Verification`, `## After state`).
4. `docs/reference/architecture.md`, `docs/reference/data-flow.md`, `docs/WORKFLOW.md` (lanes, gates, "Mega-goal delegate execution").

## 2. Task loop

Smallest verifiable increment, verified locally, committed. **Skill routing:** design -> `/kit:think` -> `/kit:design`; bugs -> `/kit:debug`; skip overlapping third-party skills.

0. **Take work.** Use handed task. **WAVE** (2+ items): one at a time from chat, never mint board rows; list follow-ups at close. New rows need operator ask or blocker (`board-row-gate`: `board-row-ok: <reason>`; `[gate] board_row_gate = false` opts out). Else pull `bash "$K/lib/board/backlog.sh" next` and claim (`_meta` is maintainer-only).
1. **Classify, lane, grill, Done.** Run `bash "$K/lib/classify/task-type-classify.sh" classify "<task>"`. `spec-feature` picks `tiny`/`normal`/`full`/`bug`/`backfill` (default `normal`; classifier suggests `full`; push floor applies full gates on hard paths); other types run their type loop + `Lane:`. Run `/kit:grill` (tiny exempt), log `bash "$K/lib/gate/gate-ledger.sh" record <rid> grill ran|skipped "<reason>"`. Phase 0: define `Done =` via `bash "$K/lib/gate/proof-gate.sh" contract "<task>"`.
2. **Read spec:** task row, AC, `## Verification`, `## After state` (tiny: one edit).
3. **Implement** smallest verifiable increment; no speculation or premature abstraction.
4. **Verify locally:** run `## Verification` yourself (CI is second opinion); never claim unrun checks.
5. **Commit:** conventional commit, one logical change, no spec/ticket IDs in subject (`commit-format`; `ship-gate` + `push-to-main` guard push).

Stuck -> zone 4; never churn.
- **One rid:** `<rid>` = `bash "$K/lib/gate/gate-ledger.sh" rid` (branch slug, `type/` stripped; refuses master/main/detached).
- **Show the road, then your position on it:** `bash "$K/lib/gate/gate-ledger.sh" plan <lane>`, `bash "$K/lib/gate/gate-ledger.sh" progress <rid> <lane>` per phase, `bash "$K/lib/telemetry/lane-telemetry.sh" trace <rid>`.
- **Review & battery:** `lib/` or `hooks/` uses `/kit:review-team`; `/kit:battery` skips small diffs (`bash "$K/lib/gate/battery-gate.sh"`).
- **Gates:** `bash "$K/lib/gate/gate-ledger.sh" record <rid> <Phase> ran|skipped "<why>"` (`ship-gate` blocks missing gates without `ran`/`override`; `bash "$K/lib/gate/gate-ledger.sh" descent <rid> <lane>` checks order). `bash "$K/lib/gate/gate-ledger.sh" outcome` (`HOOK-ENFORCED` at ship), `bash "$K/lib/spec/spec-next.sh" reserve`, `bash "$K/lib/gate/proof-table-gen.sh" <rid>`: `docs/WORKFLOW.md`, `docs/verification/README.md`.

## 3. Done means

Done only when **AC are met AND the verifier ran the check** against phase-0 `Done =`, review recorded, report written, and final reply lists what changed and what was not attempted. Say plainly if a check could not run. Self-reported "done" is not proof.

- **Show proof:** capture `Output:` (or screenshot/GIF); `ship-gate` refuses typed words alone. Copy to reply and PR (`bash "$K/bin/wrap" land`); `[proof] visual = true` UI diffs owe `bash "$K/bin/proof-asset" put` (`docs/verification/README.md`).
- **Fast tests:** iterate on `tests/test-<name>.sh`; regressions once via `bash tests/run-all.sh --changed --time`. Never loop suites, clone master, or run `--all` (`docs/reference/operations.md`).
- **Deployable-done:** services, daemons, flagged features, or `stateful` diffs (`bash "$K/lib/gate/proof-ledger.sh" classify`) owe `deploy-proof` (`Command:`/`Exit:` + rollback or `[UNAVAILABLE: reason]`) + `UAT` (`bash "$K/lib/gate/proof-ledger.sh" check` or override). Inert/library/refactor/docs unchanged (`docs/verification/README.md`).
- **Understanding axis (ADR-0031):** design records and explainer/quiz nudges are advisory; never alter "done" or block builds (`docs/WORKFLOW.md`).

## 4. Pause if (ask a human)

Stop, write a named blocker (decision + why), and ask before:
- **Architecture direction** - component fit, new component, interface/data-model shape.
- **Source-of-truth hierarchy** - canonical file when two disagree.
- **Validation removal** - weakening, deleting, or bypassing a test, hook, or guardrail.
- **Risk-classification change** - lighter lane, dropped phase, narrower full-lane trigger (keeping default is not a change).
- **Privacy / security** - secrets, credentials, access scope, or data leaving the repo.

## Self-intro

Every `/kit:` command and dispatched agent opens its first reply/report with `[kit:<name>] <one-line purpose>`, once; stricter modes (`/kit:start --brief`) win (`docs/MANUAL.md`).

## How the kit composes

`lib/<subsystem>/` modules, standalone `<subsystem> <verb>` commands (no `kit` uber-dispatcher), `stats` read plane, layered `bash "$K/install.sh" --with`: `docs/WORKFLOW.md`, `docs/reference/install.md`.

## The learning boundary

`dwarves-kit` owns process; `learning-kit` owns human learning; `context-kit` owns the knowledge tree (ADR-0036: `README.md`).

## How a goal is composed

Keep zone names stable (`commands/assign.md`).

| `/goal` section | Source |
|---|---|
| Context-to-read | Zone 1 |
| Constraints | CLAUDE.md / AGENTS.md |
| Operating rules | Zone 2 |
| Validation loop | Spec `## Verification` |
| Done-when | Zone 3 + Spec `## After state` |
| Pause-if | Zone 4 |

## Contributor harness

Mirrored in `docs/team/TEAM-WORKFLOW.md` (BLD-01, BLD-02): `scripts/doctor.sh --fix` (BLD-07), `scripts/check.sh` (VER-01, BLD-06, CI-01, CI-05), templates + proof + conventional PRs (PLAN-01, PLAN-04, VER-02, VER-03, VER-04, VER-05, MRG-01, MRG-02), `scripts/pr-merge.sh` (BLD-03, MRG-03, MRG-04, MRG-06); lessons/Cursor/docs/release (BLD-04, BLD-08, IDEA-01, DSN-01, DSN-02, REL-01, REL-02, REL-04).

| Door | Paths | Second yes |
|---|---|---|
| Core gates | `hooks/`, `lib/gate/`, `install.sh`, `SECURITY.md`, `LICENSE` | `@consolelabs` |

<!-- provenance: SPEC-070, SPEC-063, ADR-0031, SPEC-128, SPEC-129, SPEC-132 -->
