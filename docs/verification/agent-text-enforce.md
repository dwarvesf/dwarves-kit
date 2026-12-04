# Verification: contributor agent-text enforcement

Headless test suite and doc trim, no visible UI surface.

## Summary

Adds `tests/test-contributor-contract.sh` (always-on suite) to mechanically enforce contributor agent-facing rules that previously lived only in prose or memory notes:
1. Cursor mirror parity: `.cursor/rules/repokit.mdc` sha256 marker and body match `AGENTS.md`.
2. One-way door parity: `repokit.toml` `door_paths` equals the `AGENTS.md` door table.
3. Shipped runtime hygiene: zero compiled native binaries in `bin/`, `hooks/`, `lib/`, `scripts/`, and every registered hook entrypoint across `settings.json` and `hooks/*.json` invokes a `.sh` script (statusline carve-out allowed, catching non-shell targets wrapped by `anchor-root.sh`).
4. Single-source `CLAUDE.md`: no duplicated command roster or repo file tree.
5. Sole spec location: tracked `docs/specs/*` files (except `README.md`) match `SPEC-NNN-<slug>.md`, and no `.planning/` or top-level `specs/` directory is tracked.
6. `uv` Python pin: every tracked `pyproject.toml` has a sibling `.python-version`.
7. Rename-safe PR guards: no non-comment code in `hooks/`, `lib/`, or `scripts/` uses `gh pr diff --name-only` or `gh pr view --json files`.

In the same commit, deletes the replaced prose rules from `CLAUDE.md` (5,280 B to 4,653 B, -627 B), keeping all judgment rules, orientation pointers, human product docs, and shipped product payload intact.

## Green run

Command: bash tests/test-contributor-contract.sh && /bin/bash tests/test-contributor-contract.sh && shellcheck --norc -S warning tests/test-contributor-contract.sh
Exit: 0
Output:
=== Live tree contributor-contract checks ===
  PASS 1. .cursor/rules/repokit.mdc matches AGENTS.md hash and body
  PASS 2. repokit.toml door_paths matches AGENTS.md door table
  PASS 3a. no compiled binaries in bin/, hooks/, lib/, scripts/
  PASS 3b. all registered hook entrypoints are .sh scripts
  PASS 4. CLAUDE.md does not duplicate command inventory or repo tree
  PASS 5. docs/specs/ naming is clean and no legacy spec dir is tracked
  PASS 6. every tracked pyproject.toml has a sibling .python-version
  PASS 7. no code uses gh pr diff --name-only or gh pr view --json files

=== Negative controls (planted violations must fail) ===
  PASS NC1: mutated AGENTS.md caught as Cursor mirror drift
  PASS NC2: extra door_path in repokit.toml caught as parity drift
  PASS NC3a: planted ELF binary in bin/ caught
  PASS NC3b: planted python3 command and wrapped .py target both caught
  PASS NC4: duplicated command roster and file tree both caught
  PASS NC5: rogue spec name and .planning/ dir both caught
  PASS NC6: pyproject.toml without .python-version caught
  PASS NC7: gh pr diff --name-only and gh pr view --json files both caught

=== contributor-contract: 16 passed, 0 failed ===

## Negative control runs (scripts/negctl.sh)

Every new check (Checks 1 through 7) plus the existing `tests/test-meta-contract.sh` read-order guard was mutated against the live tree via `scripts/negctl.sh`, verified RED (`Exit: 1`), restored with `git checkout`, and verified GREEN (`Exit: 0`).

### Check 1: Cursor mirror drift (`AGENTS.md` vs `.cursor/rules/repokit.mdc`)

Command: bash scripts/negctl.sh "bash tests/test-contributor-contract.sh" "printf '\n# drift\n' >> AGENTS.md"
Exit: 1
Output:
=== contributor-contract: 15 passed, 1 failed ===
Verdict: RED, as expected

### Check 2: `door_paths` parity drift (`repokit.toml` vs `AGENTS.md`)

Command: bash scripts/negctl.sh "bash tests/test-contributor-contract.sh" "sed -i.bak 's/\"LICENSE\"/\"LICENSE\", \"bin\/\"/' repokit.toml && rm -f repokit.toml.bak"
Exit: 1
Output:
=== contributor-contract: 15 passed, 1 failed ===
Verdict: RED, as expected

### Check 3a: Compiled ELF binary in `bin/`

Command: bash scripts/negctl.sh "bash tests/test-contributor-contract.sh" "printf '\177ELF\002\001\001\000' > bin/classify"
Exit: 1
Output:
=== contributor-contract: 15 passed, 1 failed ===
Verdict: RED, as expected

### Check 3b: Non-shell `.py` hook target wrapped by `anchor-root.sh` in `hooks/hooks.json`

Command: bash scripts/negctl.sh "bash tests/test-contributor-contract.sh" "sed -i.bak 's/safety-gate\.sh/safety-gate.py/' hooks/hooks.json && rm -f hooks/hooks.json.bak"
Exit: 1
Output:
=== contributor-contract: 15 passed, 1 failed ===
Verdict: RED, as expected

### Check 4: Duplicated command inventory in `CLAUDE.md`

Command: bash scripts/negctl.sh "bash tests/test-contributor-contract.sh" "printf '\n### \`/kit:fake\`\n' >> CLAUDE.md"
Exit: 1
Output:
=== contributor-contract: 15 passed, 1 failed ===
Verdict: RED, as expected

### Check 5: Rogue spec file under `docs/specs/`

Command: bash scripts/negctl.sh "bash tests/test-contributor-contract.sh" "printf '\n' >> CLAUDE.md && printf '# Rogue\n' > docs/specs/rogue-note.md"
Exit: 1
Output:
  FAIL 5. docs/specs/ naming is clean and no legacy spec dir is tracked (offenders: bad spec filename: docs/specs/rogue-note.md)
=== contributor-contract: 15 passed, 1 failed ===
Verdict: RED, as expected

### Check 6: Missing sibling `.python-version` beside `lib/stats/pyproject.toml`

Command: bash scripts/negctl.sh "bash tests/test-contributor-contract.sh" "rm lib/stats/.python-version"
Exit: 1
Output:
  FAIL 6. every tracked pyproject.toml has a sibling .python-version (offenders: lib/stats/pyproject.toml lacks sibling .python-version)
=== contributor-contract: 15 passed, 1 failed ===
Verdict: RED, as expected

### Check 7: `gh pr diff --name-only` planted in `scripts/pr-shape.sh`

Command: bash scripts/negctl.sh "bash tests/test-contributor-contract.sh" "printf '\ngh pr diff 1 --name-only\n' >> scripts/pr-shape.sh"
Exit: 1
Output:
  FAIL 7. no code uses gh pr diff --name-only or gh pr view --json files (offenders: scripts/pr-shape.sh:364:gh pr diff 1 --name-only)
=== contributor-contract: 15 passed, 1 failed ===
Verdict: RED, as expected

### Existing check (proving deleted `CLAUDE.md` read-order admonition): `tests/test-meta-contract.sh`

Command: bash scripts/negctl.sh "bash tests/test-meta-contract.sh" "printf '\n1. AGENTS.md\n' >> CLAUDE.md"
Exit: 1
Output:
Passed: 43 / 44
Failed: 1
Verdict: RED, as expected
