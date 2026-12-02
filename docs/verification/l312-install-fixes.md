# Verification: Installer bugs and out-of-place copy trims

## Scope

Three installer bugs fixed and two out-of-place copy trims applied in `install.sh`, with sandboxed regression coverage in `tests/test-install-fixes.sh` (including review round 1 blockers B1 and B2):

1. In-place `--uninstall` (direct clone, symlinked `$CLAUDE_DIR/dwarves-kit -> checkout`, or case-variant path on case-insensitive filesystems such as macOS APFS) compares `$KIT_DIR` and `$CLAUDE_DIR/dwarves-kit` by inode (`-ef`), keeping checkout files (`hooks/`, `kit.toml`, `bin/`, `lib/`, `settings.json`, `docs/`) and removing only artifacts created outside the checkout.
2. `--force-both` (and `KIT_FORCE_FULL=1`) after a plugin-compat install exits 0 by replacing `ls -1 ... | while read` summary pipelines with glob loops that tolerate empty `commands/` and `agents/` directories under `set -euo pipefail`.
3. `kit_render_install_toml` preserves the destination `kit.toml` mode on update (or the source `kit.toml` mode on fresh install, fallback `0644`) instead of letting `mktemp` drop it to `0600`.
4. Out-of-place `lib/` tar copy excludes `lib/*/tests` and `lib/*/*/tests` (grep over `bin/`, `hooks/`, `lib/`, `agents/`, `commands/`, `.agents/` confirmed zero installed runtime tools read module test directories; only checkout-only dev scripts `bin/test-affected`, `lib/registry/feature-registry.sh`, and `hooks/ship-gate.sh` inspect them in a kit checkout).
5. Out-of-place `docs/impl-playbook/` copy installs only the 10 files referenced by `agents/`, `commands/`, `hooks/`, or `lib/`, plus sibling playbooks they point to:
   - Kept (10): `cloudflare.md` (`agents/infra-reviewer.md:29`), `coding-hygiene.md` (`agents/code-reviewer.md:24,99`), `exploratory-testing.md` (`commands/test-plan.md:17`), `financial-data-handling.md` (`agents/security-reviewer.md:70,108`), `frontend-design-engineering.md` (`agents/frontend-reviewer.md:28`), `red-team-engagement.md` (`docs/impl-playbook/threat-modeling.md:27`), `security.md` (`agents/security-reviewer.md:27,108`), `test-case-design.md` (`agents/test-writer.md:34,82`; `agents/code-reviewer.md:66,99`), `testing-strategy.md` (`agents/test-writer.md:33,82`; `agents/code-reviewer.md:65,99`), `threat-modeling.md` (`agents/security-reviewer.md:70,108`).
   - Dropped (11, zero direct or transitive references from `agents/`, `commands/`, `hooks/`, `lib/`): `README.md`, `architecture-decision.md`, `bash.md`, `ci-cd-pipeline.md`, `go.md`, `logging-observability.md`, `notification-design.md`, `python.md`, `requirements-gathering.md`, `rust.md`, `typescript.md`.

## Verification runs

### Regression suite on `/bin/bash` (3.2.57) and bash 5 (5.3.20)

Command: /bin/bash tests/test-install-fixes.sh && bash tests/test-install-fixes.sh
Exit: 0
Output:
  /bin/bash 3.2.57:
    PASS  case-variant in-place --uninstall exits 0
    PASS  case-variant in-place uninstall keeps checkout hooks and kit.toml intact
    PASS  out-of-place install copies exactly the referenced impl-playbooks
    PASS  re-install removes stale unreferenced impl-playbook files
    PASS=31 FAIL=0
  bash 5.3.20:
    PASS  case-variant in-place --uninstall exits 0
    PASS  case-variant in-place uninstall keeps checkout hooks and kit.toml intact
    PASS  out-of-place install copies exactly the referenced impl-playbooks
    PASS  re-install removes stale unreferenced impl-playbook files
    PASS=31 FAIL=0

### Suites selected by `tests/run-all.sh --changed --list` (40 suites)

Command: bash tests/run-all.sh --changed --list (executed per suite on bash 5.3.20 and /bin/bash 3.2.57)
Exit: 0 (for all 39 unlocked suites on bash 5.3.20)
Output:
  bash 5.3.20: 39/40 passed (test-adopt 88/0, test-install-modules 67/0, test-install-compat PASS, test-clean-room 75/0, test-install-fixes 31/0, test-meta-docs-registry 123/123, test-hooks 843/843, plus all other 32 unlocked suites). 1/40 (tests/test-wrap-land.sh, unrelated to install.sh) timed out waiting on the host test lock held by a sibling worktree.
  /bin/bash 3.2.57: 33/40 passed (all installer, adopt, clean-room, and meta-docs-registry suites passed: test-install-fixes 31/0, test-install-modules, test-install-compat, test-install-lib-copy, test-install-self-symlink, test-install-mods, test-install-contract, test-install-plugin-detect, test-adopt, test-clean-room, test-meta-docs-registry 123/123). 7/40 failed for pre-existing reasons outside install.sh (test-board-registry-env, test-board-states, test-install-clis board promote, test-hooks 837/843, test-wrap-merge require bash 4+; test-boundary-lint hit pre-existing lib/mega/mega-review.py; test-wrap-land waited on the sibling host test lock).

### Shellcheck lint

Command: shellcheck --norc -S warning install.sh tests/test-install-fixes.sh
Exit: 0
Output:
  (no warnings or errors)

### Host sandbox integrity

Before and after all test runs, real `~/.gitconfig` (`2c3e7653...57d4f21`) and `~/.claude/settings.json` (`203cd3b9...7a6a2adf`) SHA-256 digests were unchanged.

## Negative control

Ran `lib/gate/negctl.sh` against both the pre-round-1 commit (`f7a2a02e:install.sh`, proving B1 and B2 fail red) and `origin/master:install.sh` (proving all five items fail red), plus five individual planted faults.

Command: bash lib/gate/negctl.sh . "bash tests/test-install-fixes.sh" "git show f7a2a02e:install.sh > install.sh"
Exit: 1 (under mutation against f7a2a02e:install.sh; 0 before mutation and 0 after restore)
Output:
  == 1. In-place --uninstall keeps checkout hooks and kit.toml ==
    FAIL  case-variant in-place uninstall keeps checkout hooks and kit.toml intact
  == 5. Out-of-place installs copy only referenced impl-playbooks ==
    FAIL  out-of-place install copies exactly the referenced impl-playbooks
      expected: ... red-team-engagement.md ...
      got:      (9 files without red-team-engagement.md)
  ---
  PASS=29 FAIL=2
  Against origin/master:install.sh: rc=1 (PASS=17 FAIL=14); restore rc=0 (PASS=31 FAIL=0).
  Individual planted faults:
    Bug1-inplace-uninstall: rc=1 (PASS=25 FAIL=3)
    Bug2-force-both-pipefail: rc=1 (PASS=25 FAIL=3)
    Bug3-kit-toml-mode: rc=1 (PASS=25 FAIL=3)
    Trim4-lib-tests: rc=1 (PASS=26 FAIL=2)
    Trim5-impl-playbooks: rc=1 (PASS=26 FAIL=2)
Verdict: RED

## Rollback

Revert the commits on `install.sh`, `tests/test-install-fixes.sh`, and `docs/reference/FEATURES.md` with `git revert <sha>`, then re-run `bash install.sh` to restore the previous installer behavior and full `lib/` + `docs/impl-playbook/` copy set.
