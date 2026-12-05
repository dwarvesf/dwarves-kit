# Spec: Unified project kit.toml ([dev.*]), [repo].door_paths inheritance, and agents_only shim cleanup

Generated: 2026-12-06
Status: VALIDATED
Lane: full (touches lib/config/kit-config.sh, lib/gate/, lib/classify/lane-classify.sh, and lib/adopt.sh)
Depth: standard (all config readers, gate surfaces, and adopt code paths read live in the repo)
Type: spec-feature
File: `docs/specs/SPEC-434-unified-kit-toml-and-agents-only.md`
References: `lib/config/kit-config.sh`, `lib/config/config.sh`, `lib/config/hook-module.sh`, `lib/config/merge-command.sh`, `lib/gate/lane-data.sh`, `lib/gate/gate-policy.sh`, `lib/gate/proof-ledger.sh`, `lib/gate/ledger-key.sh`, `lib/classify/lane-classify.sh`, `lib/goal/mega-merge.sh`, `lib/adopt.sh`, `lib/wrap/wrap-adopt.sh`, `lib/bench/dashboard.py`

## Problem

1. Adopted repositories currently carry separate config files for `repokit` (`repokit.toml`) and `devkit` (`.kit.toml`). Consolidating into one root `kit.toml` with `[repo]` owned by `repokit` and `[dev.*]` owned by `devkit` removes config fragmentation without breaking existing `.kit.toml` repos.
2. `repokit` already declares one-way doors in `door_paths` (`[repo].door_paths` in `kit.toml`, or legacy `repokit.toml`), while `devkit` required duplicating them into `[lanes] extra_hard_paths` for the lane floor to engage.
3. Under `[dev.adopt] agents_only = true`, Claude Code v2.1.277+ reads `AGENTS.md` directly when no `CLAUDE.md` exists, leaving pre-existing 1-line `@AGENTS.md` `CLAUDE.md` shims redundant during `adopt.sh --refresh`.

## Rules

| # | Rule |
|---|---|
| R1 | Canonical project config is `<project>/kit.toml`, where devkit sections live under `[dev.<section>]` (`[dev.modules]`, `[dev.gate]`, `[dev.adopt]`, `[dev.lanes]`, `[dev.lane.<name>]`, `[dev.merge]`, `[dev.output]`, `[dev.proof]`, `[dev.ledger]`, `[dev.mega]`, `[dev.sync]`, `[dev.test]`, `[dev.battery]`, `[dev.wrap]`, `[dev.observe]`) and `[[dev.gate.hard_path_exempt]]`. `[repo]` and `[repo.*]` belong to `repokit` and are preserved untouched. |
| R2 | Precedence for project reads: `<project>/kit.toml` `[dev.<section>]` wins over `<project>/.kit.toml` `[<section>]`, which wins over operator `kit.toml` `[<section>]`, which wins over kit-root `kit.toml` `[<section>]`. Unprefixed `[<section>]` in `<project>/kit.toml` is not read as a project override so devkit's own kit-root `kit.toml` never shadows the operator layer. |
| R3 | Every config reader (`kit-config.sh`, `config.sh`, `hook-module.sh`, `merge-command.sh`, `lane-data.sh`, `gate-policy.sh`, `proof-ledger.sh`, `ledger-key.sh`, `wrap-adopt.sh`, `mega-merge.sh`, `dashboard.py`) respects R1 and R2, including committed-at-rev reads (`--at`, `KIT_LANE_PROJECT_AT`, `KIT_FLOOR_CONFIG_AT`) and tracked-clean checks on the specific file that supplied the value. |
| R4 | `lane-classify.sh` treats `.kit.toml`, `kit.toml` and a root `repokit.toml` as `kit-config` hard paths; `mega-merge.sh` config guard blocks auto-merge on either; `proof-ledger.sh` treats a `.kit.toml`-only diff as inert and a `kit.toml` diff as behavior that owes proof. Exemption tables come from `kit.toml` when it declares one under `[dev.gate]`, else `.kit.toml`; canaries come from both; comments declare nothing. |
| R5 | `lane_extra_hard_paths` automatically inherits `door_paths` from `[repo]` in `kit.toml`, falling back to `repokit.toml` (`door_paths` at top-level or `[repo]`) when `[repo].door_paths` is not declared in `kit.toml`. Supports single-line and multi-line TOML string arrays in pure POSIX awk. Escapes ERE metacharacters; trailing `/` matches directory prefix (`^<esc>`), non-trailing matches exact path or subdir (`^<esc>(/|$)`). Unions across working tree, HEAD, and `KIT_FLOOR_CONFIG_AT`, alongside `extra_hard_paths`. |
| R6 | `lib/adopt.sh` fresh adoption writes devkit sections under `[dev.*]` in `kit.toml` (appending `[dev.modules]` and `[dev.gate]` to an existing `kit.toml` that has `[repo]` without clobbering it). `adopt.sh --refresh` migrates an existing `.kit.toml` into `kit.toml` under `[dev.*]` (merged per key: `kit.toml` wins on a key it sets, `extra_hard_paths` and `hard_path_canaries` are unioned, `[repo]` is untouched), removes `.kit.toml` (`git rm -f` if tracked, `rm -f` otherwise), and is idempotent on re-run. |
| R7 | Under `agents_only = true` (`[dev.adopt]` in `kit.toml` or `[adopt]` in `.kit.toml`), `lib/adopt.sh` never creates a `CLAUDE.md` shim. During `adopt.sh --refresh`, if `CLAUDE.md` is a regular non-symlink file whose trimmed content equals `@AGENTS.md`, remove it (`git rm -f` if tracked, `rm -f` otherwise); never remove any custom `CLAUDE.md`. `adopt.sh --check` exits 0 when `CLAUDE.md` is absent. |

## Technical Design

- `lib/config/kit-config.sh`: add `kit_config_project_dir`, `kit_config_project_kit`, `kit_config_project_legacy`, `_kit_project_get`, `_kit_project_get_with_file`, `kit_config_show_kit_at`, `kit_config_show_legacy_at`, `_kit_project_get_at`, and `_kit_toml_get_array` (pure POSIX awk parser for single-line and multi-line TOML string arrays). Update `kit_config_project`, `kit_config_get`, `kit_config_show_at`, and `kit_config_get_at`.
- `lib/gate/lane-data.sh`: read project `[dev.lane.<name>]`, `[dev.lanes]`, `[[dev.gate.hard_path_exempt]]` / `[dev.gate] hard_path_canaries` from `kit.toml` with `.kit.toml` fallback; inherit `[repo].door_paths` (or `repokit.toml` fallback) into `lane_extra_hard_paths` with ERE escaping and anti-tamper git union.
- `lib/classify/lane-classify.sh`: widen `_HP_kitconfig` to `(^|/)\.?kit\.toml$`; exempt exact `.md` `door_paths` entries (like `SECURITY.md`) from doc-blanking in `_floor_scan`.
- `lib/gate/gate-policy.sh`, `lib/gate/proof-ledger.sh`, `lib/gate/ledger-key.sh`, `lib/config/config.sh`, `lib/config/hook-module.sh`, `lib/config/merge-command.sh`, `lib/goal/mega-merge.sh`, `lib/wrap/wrap-adopt.sh`, `lib/bench/dashboard.py`: support `kit.toml` `[dev.*]` with `.kit.toml` fallback.
- `lib/adopt.sh`: seed/append `[dev.modules]` + `[dev.gate]` into `kit.toml`; on `--refresh`, migrate `.kit.toml` -> `kit.toml` (`[dev.*]`) preserving `[repo]` and remove `.kit.toml`; under `agents_only = true` + `--refresh`, remove pure 1-line `@AGENTS.md` `CLAUDE.md` shim while preserving custom `CLAUDE.md`.

## Test Plan

- Unit tests in `lib/config/kit-config.sh selftest` (`tests/test-config.sh`): `kit.toml` `[dev.*]` precedence over `.kit.toml`, `.kit.toml` fallback, partial override across both files, `kit_config_get_at` precedence, single-line and multi-line `_kit_toml_get_array`, unprefixed kit-root isolation.
- Unit tests in `tests/test-lanes-data.sh`: `kit.toml` `[repo].door_paths` raises floor to `full` with zero `extra_hard_paths`, literal dot escaping (`deploy/macos/firewall.sh` vs `firewallXsh`), directory prefix (`internal/ghauth/`), multi-line array, `kit.toml` `[repo].door_paths` beats `repokit.toml`, legacy `repokit.toml` fallback, union with `[dev.lanes] extra_hard_paths`, negative control (unrelated path stays non-full, removing `door_paths` drops floor), `kit.toml` `[dev.gate]` / `[dev.lane.*]` / `[[dev.gate.hard_path_exempt]]`.
- Unit tests in `tests/test-adopt.sh`: fresh adopt seeds `kit.toml` (`[dev.modules]` + `[dev.gate]`), fresh adopt preserves existing `[repo]` in `kit.toml`, `--refresh` migrates `.kit.toml` into `kit.toml` under `[dev.*]` (with and without existing `[repo]`) and removes `.kit.toml` idempotently, `agents_only = true` shim-free adoption, `--refresh` removes pure 1-line `@AGENTS.md` `CLAUDE.md` shim (tracked and untracked, `--dry-run`), negative control preserving custom `CLAUDE.md`.
- Unit tests in `tests/test-anchor-module-gate.sh`, `tests/test-merge-command.sh`, `tests/test-config-registry.sh`, `tests/test-wrap-adopt.sh`, `tests/test-meta.sh`, `tests/test-hooks.sh`, and full `bash tests/run-all.sh`.

## Task Breakdown

- [x] Implement unified `kit.toml` (`[dev.*]`) resolver and update config readers across `lib/` and `bin/`.
- [x] Implement `[repo].door_paths` and `repokit.toml` auto-inheritance into `lane-data.sh` / `lane-classify.sh`.
- [x] Update `lib/adopt.sh` for `kit.toml` `[dev.*]` seeding, `--refresh` migration, and `agents_only = true` 1-line `@AGENTS.md` shim removal.
- [x] Update docs and unit tests; run full test suites and record proof with negative controls.

## Review

### Verdict: SHIP

- Checked kit-root vs project `kit.toml` isolation: unprefixed `[<section>]` in project `kit.toml` is never read as a project override, preventing `consolelabs/devkit`'s own shipped-default `kit.toml` from shadowing the operator layer.
- Checked tracked-clean and committed-at-rev guards across `gate-policy.sh`, `lane-data.sh`, `proof-ledger.sh`, `merge-command.sh`, `wrap-adopt.sh`, and `ledger-key.sh`: every gate checks tracked-clean on the exact file (`kit.toml` or `.kit.toml`) that supplied the winning value.
- Checked anti-tamper union for `[repo].door_paths` / `repokit.toml` `door_paths` across working tree, `HEAD`, and `KIT_FLOOR_CONFIG_AT`, plus ERE metacharacter escaping and exact `.md` door preservation (`SECURITY.md`).
- Checked `adopt.sh --refresh` migration preserves `[repo]` and existing `[dev.*]` sections atomically, removes `.kit.toml` (`git rm` when tracked), and removes only pure 1-line `@AGENTS.md` `CLAUDE.md` shims under `agents_only = true` (never custom `CLAUDE.md` or symlinks).
- Verified with `bash tests/test-meta.sh`, `bash tests/run-all.sh`, targeted suites, and mechanized base-ref negative controls.

## After state

Projects adopt directly into `kit.toml` (`[dev.*]`), existing `.kit.toml` repos keep working and migrate cleanly on `adopt.sh --refresh` without touching `[repo]`, `door_paths` from `kit.toml [repo]` or `repokit.toml` automatically raise the lane floor to `full`, and `agents_only = true` stays free of redundant `@AGENTS.md` `CLAUDE.md` shims.

## Acceptance Criteria

| AC | Check |
|---|---|
| AC1 `kit.toml` `[dev.*]` wins over `.kit.toml`; `.kit.toml` fallback works; kit-root unprefixed `kit.toml` does not shadow operator | `bash tests/test-config.sh`, `bash tests/test-config-registry.sh`, `bash tests/test-anchor-module-gate.sh`, `bash tests/test-merge-command.sh` |
| AC2 `kit.toml` `[repo].door_paths` and `repokit.toml` `door_paths` (single-line and multi-line, ERE-escaped) raise lane floor to `full`, with precedence and negative controls | `bash tests/test-lanes-data.sh` |
| AC3 `adopt.sh` seeds/appends `kit.toml` `[dev.*]` preserving `[repo]`, `--refresh` migrates `.kit.toml` -> `kit.toml` idempotently, `agents_only = true` removes pure 1-line `@AGENTS.md` shim on `--refresh` without touching custom `CLAUDE.md` | `bash tests/test-adopt.sh`, `bash tests/test-wrap-adopt.sh` |
| AC4 Full test suites and structural meta checks pass | `bash tests/run-all.sh`, `bash tests/test-hooks.sh`, `bash tests/test-meta.sh` |

## Verification

```bash
bash tests/test-config.sh
bash tests/test-adopt.sh
bash tests/test-lanes-data.sh
bash tests/test-hooks.sh
bash tests/test-meta.sh
bash tests/run-all.sh
```
