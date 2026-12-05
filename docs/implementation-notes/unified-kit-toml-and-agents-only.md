# Implementation Notes: Unified project kit.toml ([dev.*]), [repo].door_paths inheritance, and agents_only shim cleanup

Spec: `docs/specs/SPEC-434-unified-kit-toml-and-agents-only.md`

## Delta from spec

- `lib/goal/mega-merge.sh` `_merge_config_guard`: emits the exact matched filename (`kit.toml` or `.kit.toml`) in its refusal message rather than a combined `kit.toml/.kit.toml` string so existing consumers and tests asserting `touches .kit.toml` stay backward-compatible while `kit.toml` PRs report `touches kit.toml`.
- `lib/adopt.sh` `_adopt_render_dev_sections`: retained the explicit `proof_of_done = false` / `lane_gates = false` turn-off comment inside the seeded `[dev.gate]` header to preserve the existing opt-out documentation contract tested by `tests/test-gate-opt-in.sh`.
- `lib/adopt.sh` migration: "insert every missing legacy key" has three exceptions, each so the migration cannot weaken a gate. `extra_hard_paths` and `hard_path_canaries` are unioned even when `kit.toml` sets them, because the readers read both files. A legacy lane `light` is left as a comment when `kit.toml` sets that lane's `phases`. Legacy `[[...]]` tables are left as comments when `kit.toml` declares its own.
- `lib/adopt.sh` migration refuses (keeps `.kit.toml`) when either `extra_hard_paths` is not a valid ERE, since joining it would disable the valid one.
- All other behavior matches `SPEC-434`.
