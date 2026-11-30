# docs/, the kit's documentation

To use the kit, start with the repo [`README.md`](../README.md) and [`QUICKSTART.md`](QUICKSTART.md). Everything in `docs/` is routed into six audience buckets below so you can jump straight to the layer you need.

Two install-time facts. `lib/adopt.sh` (`/kit:adopt`) seeds `[gate] proof_of_done = true` and `lane_gates = true` into a fresh `.kit.toml`, so an adopted repo starts with both gates on; a raw `install.sh` leaves every gate off. `install.sh` and `lib/adopt.sh` also run the one-time migration of old kit logs into the durable ledger root (`lib/telemetry/kit-migrate.sh`).

The kit's own board, staging buffer, and mega-goals live in the private `dwarves-kit-internal` repo; a maintainer links them in as a local `_meta` symlink, and a public clone has none.

## 1. Getting started

| Path | What it is |
|---|---|
| [`../README.md`](../README.md) | 60-second overview and install one-liner |
| [`QUICKSTART.md`](QUICKSTART.md) | 5-minute install, adopt, and first `/kit:spec` to ship walkthrough |
| [`../examples/hello-spec/README.md`](../examples/hello-spec/README.md) | Worked consumer repository showing what `/kit:adopt` writes |

## 2. User guide

| Path | What it is |
|---|---|
| [`guides/README.md`](guides/README.md) | Task-guide index and the 6-section guide shape |
| [`guides/adopt.md`](guides/adopt.md) | Adopting a repo onto the kit |
| [`guides/runtimes.md`](guides/runtimes.md) | Wiring Claude Code, Antigravity (`agy`), Codex, and Devin |
| [`guides/spine.md`](guides/spine.md) | The loop, risk lanes, and what happens at each step |
| [`guides/grill.md`](guides/grill.md) | Pre-work interview and phase-0 `Done =` |
| [`guides/debug.md`](guides/debug.md) | Root-cause-first debug loop |
| [`guides/review.md`](guides/review.md) | Review verdicts and `/kit:review-team` |
| [`guides/autonomy.md`](guides/autonomy.md) | Tuning check-in cadence and autonomy |
| [`guides/wrap.md`](guides/wrap.md) | Landing branches, PRs, and worktree cleanup |
| [`guides/gates-and-proof.md`](guides/gates-and-proof.md) | Proof of done and resolving blocked pushes |
| [`guides/v-model.md`](guides/v-model.md) | Testing at task, integration, and acceptance levels |
| [`guides/scenarios.md`](guides/scenarios.md) | Survival scenarios and must-not-happen rows |
| [`guides/gauntlet.md`](guides/gauntlet.md) | Cold-reader usability testing |
| [`guides/mega-goal.md`](guides/mega-goal.md) | Multi-piece roadmaps and wave dispatch |
| [`guides/queue-run-runbook.md`](guides/queue-run-runbook.md) | Operator runbook for `#auto` queue dispatch |
| [`guides/loops.md`](guides/loops.md) | Bounded revise loops, round caps, and honest halts |
| [`MANUAL.md`](MANUAL.md) | Complete `/kit:*` command, flag, agent, and recovery lookup |

## 3. Contributor guide

| Path | What it is |
|---|---|
| [`../CONTRIBUTING.md`](../CONTRIBUTING.md) | Front door: branch setup, fast changed-tests, module rules, PR checklist |
| [`team/TEAM-WORKFLOW.md`](team/TEAM-WORKFLOW.md) | Branch naming, PR shape, review, and merge norms |
| [`team/OWNERS.md`](team/OWNERS.md) | Ownership table for `scripts/`, `.githooks/`, and `.github/workflows/` |
| [`team/release.md`](team/release.md) | Cutting releases from `CHANGELOG.md` and tagging |
| [`reference/kit-contract.md`](reference/kit-contract.md) | C1-C10 mechanical contract every module, tool, and skill must pass |
| [`verification/test-design-standard.md`](verification/test-design-standard.md) | Tiered test design, negative controls, and hermetic fixtures |

## 4. Agent guide

| Path | What it is |
|---|---|
| [`../AGENTS.md`](../AGENTS.md) | Four-zone tool-agnostic operating contract read by every agent |
| [`../CLAUDE.md`](../CLAUDE.md) | Claude Code layer on top of `AGENTS.md` |
| [`../WORKFLOW.md`](../WORKFLOW.md) | Compact spine summary copied into adopted repos |
| [`reference/agent-runtimes.md`](reference/agent-runtimes.md) | One runtime contract for Claude Code, Antigravity (`agy`), Codex, and Devin |
| [`reference/skills.md`](reference/skills.md) | Index of portable skills under `.agents/skills/*/SKILL.md` (`skills` symlink) |

## 5. Reference

| Path | What it is |
|---|---|
| [`WORKFLOW.md`](WORKFLOW.md) | Authoritative lane, gate, proof, and ceremony specification |
| [`reference/install.md`](reference/install.md) | Install layers, module table, plugin/manifest/bash install, CLI stability |
| [`reference/consumer-contract.md`](reference/consumer-contract.md) | Stable surface a consumer repo may depend on |
| [`reference/tiers.md`](reference/tiers.md) | Feature inventory by distribution tier |
| [`reference/hooks.md`](reference/hooks.md) | Every hook message, knob, module, and source file |
| [`reference/wrap.md`](reference/wrap.md) | Which `wrap` verb to run in which situation |
| [`reference/operations.md`](reference/operations.md) | Testing, CI, weekly scheduler, dependencies, codebase index, archive tags |
| [`reference/project-structure.md`](reference/project-structure.md) | Top-level directory layout of the kit repo |
| [`reference/workflow-paths.md`](reference/workflow-paths.md) | Complete path map, flow topology, and the five stages |
| [`reference/execution-planes.md`](reference/execution-planes.md) | The four engines that run agents and their trust models |
| [`reference/hermes-layering.md`](reference/hermes-layering.md) | How thin Hermes skills in `integrations/hermes/` layer over the kit |
| [`reference/glossary.md`](reference/glossary.md) | Plain-word definitions of the kit's terms |
| [`reference/credits.md`](reference/credits.md) | Where each pattern came from (`/kit:absorb` audits it) |
| [`reference/roadmap.md`](reference/roadmap.md) | Work the kit defers on purpose |
| [`reference/FEATURES.md`](reference/FEATURES.md) | Generated one-row-per-feature registry |
| [`reference/hard-rules.tsv`](reference/hard-rules.tsv) | Hard-rule registry and what enforces each rule |
| [`../lib/README.md`](../lib/README.md) | One-row-per-module index across `lib/` subsystems |
| [`../lib/config/modules.tsv`](../lib/config/modules.tsv) | Module table read by both `install.sh` and `lib/adopt.sh` |
| [`impl-playbook/`](impl-playbook/) | Active stack and security checklists cited by review agents |

## 6. Design

| Path | What it is |
|---|---|
| [`SYSTEM-DESIGN.md`](SYSTEM-DESIGN.md) | Canonical L1-L4 UML model, rendered to [`design/kit-uml.html`](design/kit-uml.html) |
| [`figures/`](figures/) | Conceptual guide figures rendered from [`figures/MODEL.md`](figures/MODEL.md) |
| [`reference/PHILOSOPHY.md`](reference/PHILOSOPHY.md) | North Star commitments, fit check, and design rejection list |
| [`reference/architecture.md`](reference/architecture.md) | Four-plane architecture, component fit, and hook fallback layering |
| [`reference/data-flow.md`](reference/data-flow.md) | Signals, ledgers, and module call graph |
| [`product/DIRECTION.md`](product/DIRECTION.md) | Product direction and design guidelines ([`product/design/guideline.md`](product/design/guideline.md)) |
| [`decisions/`](decisions/) | Architectural Decision Records (`ADR-NNNN`), superseded in place |
| [`patterns/`](patterns/) | Reusable bounded-loop and state-machine engineering patterns |
| [`briefs/`](briefs/) | Pre-spec brief template ([`briefs/TEMPLATE.md`](briefs/TEMPLATE.md)); folded into specs once approved |
| [`specs/`](specs/) | Active and shipped feature contracts (`SPEC-NNN`), also read by hooks |

## Dated records and archive boundary

Release history lives in [`../CHANGELOG.md`](../CHANGELOG.md). [`verification/`](verification/) keeps its `README.md` marker (which `ship-gate` keys on), the runtime rule and baseline files (`task-types.md`, `test-design-standard.md`, `rejected-findings.md`, `COUNTS.md`, `done-modes.md`), and the [`verification/gauntlet/`](verification/gauntlet/) corpus. Per-branch working logs (`implementation-notes/`, `retro/`, `absorption/`, `research/`, and one-off `verification/*.md` proof logs) stay as dated records during a cycle and archive into a git tag `history/<date>` in `dwarves-kit-internal` at release cuts (see [`reference/operations.md#archive-tags`](reference/operations.md#archive-tags)).

No counts live in this map on purpose; enumerate specs with `bash lib/spec/spec-index.sh`.
