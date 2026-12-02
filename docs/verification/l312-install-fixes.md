# Verification: Installer bugs and out-of-place copy trims

## Scope

Three installer bugs fixed and two out-of-place copy trims applied in `install.sh`, with sandboxed regression coverage in `tests/test-install-fixes.sh`:

1. In-place `--uninstall` (direct clone or symlinked `$CLAUDE_DIR/dwarves-kit -> checkout`) keeps checkout files (`hooks/`, `kit.toml`, `bin/`, `lib/`, `settings.json`, `docs/`) and removes only artifacts created outside the checkout.
2. `--force-both` (and `KIT_FORCE_FULL=1`) after a plugin-compat install exits 0 by replacing `ls -1 ... | while read` summary pipelines with glob loops that tolerate empty `commands/` and `agents/` directories under `set -euo pipefail`.
3. `kit_render_install_toml` preserves the destination `kit.toml` mode on update (or the source `kit.toml` mode on fresh install, fallback `0644`) instead of letting `mktemp` drop it to `0600`.
4. Out-of-place `lib/` tar copy excludes `lib/*/tests` and `lib/*/*/tests` (grep over `bin/`, `hooks/`, `lib/`, `agents/`, `commands/`, `.agents/` confirmed zero installed runtime tools read module test directories; only checkout-only dev scripts `bin/test-affected`, `lib/registry/feature-registry.sh`, and `hooks/ship-gate.sh` inspect them in a kit checkout).
5. Out-of-place `docs/impl-playbook/` copy installs only the 9 files referenced by `agents/`, `commands/`, `hooks/`, or `lib/`:
   - Kept (9): `cloudflare.md` (`agents/infra-reviewer.md:29`), `coding-hygiene.md` (`agents/code-reviewer.md:24,99`), `exploratory-testing.md` (`commands/test-plan.md:17`), `financial-data-handling.md` (`agents/security-reviewer.md:70,108`), `frontend-design-engineering.md` (`agents/frontend-reviewer.md:28`), `security.md` (`agents/security-reviewer.md:27,108`), `test-case-design.md` (`agents/test-writer.md:34,82`; `agents/code-reviewer.md:66,99`), `testing-strategy.md` (`agents/test-writer.md:33,82`; `agents/code-reviewer.md:65,99`), `threat-modeling.md` (`agents/security-reviewer.md:70,108`).
   - Dropped (12, zero references in `agents/`, `commands/`, `hooks/`, `lib/`): `README.md`, `architecture-decision.md`, `bash.md`, `ci-cd-pipeline.md`, `go.md`, `logging-observability.md`, `notification-design.md`, `python.md`, `red-team-engagement.md`, `requirements-gathering.md`, `rust.md`, `typescript.md`.

## Verification runs

### Regression suite (all 5 items)

Command: bash tests/test-install-fixes.sh
Exit: 0
Output:
  == 4. Out-of-place installs skip lib/*/tests and lib/*/*/tests ==
    PASS  fixture install copies tracked lib files
    PASS  fixture install skips lib/*/tests and lib/*/*/tests
    PASS  real checkout out-of-place install copies zero lib/**/tests dirs
  == 5. Out-of-place installs copy only referenced impl-playbooks ==
    PASS  out-of-place install copies exactly the referenced impl-playbooks
    PASS  re-install removes stale unreferenced impl-playbook files
  ---
  PASS=28 FAIL=0

### Existing installer and adopt suites

Command: bash tests/test-adopt.sh && bash tests/test-install-modules.sh && bash tests/test-install-compat.sh && bash tests/test-clean-room.sh
Exit: 0
Output:
  tests/test-adopt.sh: PASS=88 FAIL=0
  tests/test-install-modules.sh: 67 passed, 0 failed
  tests/test-install-compat.sh: PASS: install compat
  tests/test-clean-room.sh: clean-room: 75 passed, 0 failed

### Shellcheck lint

Command: shellcheck --norc -S warning install.sh tests/test-install-fixes.sh
Exit: 0
Output:
  (no warnings or errors)

### Host sandbox integrity

Before and after all test runs, real `~/.gitconfig` (`2c3e7653...57d4f21`) and `~/.claude/settings.json` (`203cd3b9...7a6a2adf`) SHA-256 digests were unchanged.

## Negative control

Reverted `install.sh` to `origin/master:install.sh` via `bash lib/gate/negctl.sh . "bash tests/test-install-fixes.sh" "git show origin/master:install.sh > install.sh"` and also verified each of the 5 fixes/trims with an individual planted fault.

Command: bash lib/gate/negctl.sh . "bash tests/test-install-fixes.sh" "git show origin/master:install.sh > install.sh"
Exit: 1 (under mutation against origin/master:install.sh; 0 before mutation and 0 after restore)
Output:
  == 5. Out-of-place installs copy only referenced impl-playbooks ==
    FAIL  out-of-place install copies exactly the referenced impl-playbooks
    FAIL  re-install removes stale unreferenced impl-playbook files
  ---
  PASS=15 FAIL=13
  Individual planted faults:
    Bug1-inplace-uninstall: rc=1 (PASS=25 FAIL=3)
    Bug2-force-both-pipefail: rc=1 (PASS=25 FAIL=3)
    Bug3-kit-toml-mode: rc=1 (PASS=25 FAIL=3)
    Trim4-lib-tests: rc=1 (PASS=26 FAIL=2)
    Trim5-impl-playbooks: rc=1 (PASS=26 FAIL=2)
Verdict: RED

## Rollback

Revert the commit on `install.sh`, `tests/test-install-fixes.sh`, and `docs/reference/FEATURES.md` with `git revert <sha>`, then re-run `bash install.sh` to restore the previous installer behavior and full `lib/` + `docs/impl-playbook/` copy set.
