# Implementation Notes: Unified project kit.toml ([dev.*]), [repo].door_paths inheritance, and agents_only shim cleanup

Spec: `docs/specs/SPEC-434-unified-kit-toml-and-agents-only.md`

## Delta from spec

- `lib/goal/mega-merge.sh` `_merge_config_guard`: emits the exact matched filename (`kit.toml` or `.kit.toml`) in its refusal message rather than a combined `kit.toml/.kit.toml` string so existing consumers and tests asserting `touches .kit.toml` stay backward-compatible while `kit.toml` PRs report `touches kit.toml`.
- `lib/adopt.sh` `_adopt_render_dev_sections`: retained the explicit `proof_of_done = false` / `lane_gates = false` turn-off comment inside the seeded `[dev.gate]` header to preserve the existing opt-out documentation contract tested by `tests/test-gate-opt-in.sh`.
- All other behavior matches `SPEC-434` verbatim.
