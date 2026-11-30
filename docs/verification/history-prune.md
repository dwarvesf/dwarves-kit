# Verification: History prune (history/2026-12-01)

Pruned 200 dated working-history logs on branch `chore/history-prune` off `origin/master` (`95248d1c`), archived under the already-pushed tag `history/2026-12-01` (at `95248d1c`, private `internal` remote).

Dropped 1 file from the 201-file prune list and kept it in the live tree: `docs/verification/ui-acceptance-verifier.md`, because `tests/test-ui-acceptance-verifier.sh` (`live-record`) asserts it exists and parses its live dispatch record, and `lib/ui-verify/README.md` directs maintainers to update it on Playwright pin bumps. Rewrote living-doc and test mentions in `lib/proof-capture/docs/proof-of-done.md`, `lib/plugin-check/README.md`, `lib/session/observe/README.md`, `lib/session/observe/docs/proof-of-done.md`, `docs/verification/ui-acceptance-verifier.md`, `tests/test-orchestrate-serial-join.sh`, and `tests/test-repokit-harness.sh` (prefixing archived paths with `history/2026-12-01:` and updating repokit B5 to scan `docs/verification/`).

## Negative control

Ran `prune-history.sh` against an earlier commit (`5c8ca856`) that predates `docs/verification/repokit-harness.md`, confirming the script refuses to cut or apply a prune when any listed file is absent from the target commit:

Command: `bash <prune-bundle>/prune-history.sh --repo . --tag history/2026-12-01 --at 5c8ca856`
Exit: 1
Output:
prune-history: refusing 5c8ca856 (5c8ca856d1e1fa1a62b1e227debc8235ac8d4964): 1 listed file(s) are absent at that commit (pass --at <pre-delete-commit>):
  docs/verification/repokit-harness.md
Verdict: RED, as expected

## Green runs

### Apply prune and keep test-asserted live record

Applied `prune-history.sh --apply` against `95248d1c`, then restored `docs/verification/ui-acceptance-verifier.md` from `history/2026-12-01` (200 tracked files removed).

Command: `bash <prune-bundle>/prune-history.sh --repo . --tag history/2026-12-01 --at 95248d1c --apply && git checkout history/2026-12-01 -- docs/verification/ui-acceptance-verifier.md`
Exit: 0
Output:
prune-history: to_remove=201 already_absent_in_head=0 mode=apply
... (201 rm lines omitted)
prune-history: removed 201 tracked files (verified archived at internal:history/2026-12-01).
(restored docs/verification/ui-acceptance-verifier.md; net removed: 200 tracked files)
Verdict: PASS

### Feature registry, refcheck, and whole-tree removed-path scan

Command: `bash lib/registry/feature-registry.sh check --fix && bash lib/docdrift/refcheck.sh scan --repo .`
Exit: 0
Output:
feature-registry: docs/reference/FEATURES.md is fresh
SUMMARY	52 docs	987 refs checked	0 dead
Verdict: PASS

Whole-tree scan over all tracked files for all 200 removed paths found 0 unprefixed live references outside dated records (`CHANGELOG.md`, `docs/specs/SPEC-*.md`) and 8 `history/2026-12-01:` prefixed archive references.

### Test suites and hygiene lints

Command: `bash tests/test-meta.sh`
Exit: 0
Output:
... (10 meta groups omitted)
=== Results ===
Passed: 945 / 945
All meta tests passed.
Verdict: PASS

Command: `bash tests/test-doc-figures.sh`
Exit: 0
Output:
... (54 PASS lines omitted)
doc-figures: 54 passed, 0 failed (54 checks)
Verdict: PASS

Command: `bash tests/test-repokit-harness.sh`
Exit: 0
Output:
... (11 ok lines omitted, including B5 on docs/verification/ and ~/.gitconfig guard)
Passed: 11 / 11
All repokit-harness tests passed.
Verdict: PASS

Command: `bash tests/run-all.sh --only test-orchestrate-serial-join`
Exit: 0
Output:
test-orchestrate-serial-join                   ok
run-all: all 1 suites passed, 0 skipped for missing tooling
Verdict: PASS

Command: `bash tests/test-ui-acceptance-verifier.sh`
Exit: 0
Output:
... (all groups including live-record and browser cases omitted)
test-ui-acceptance-verifier: 500 passed, 0 failed, 0 skipped
Verdict: PASS

Command: `bash tests/test-no-personal-paths.sh && bash scripts/secret-scan.sh`
Exit: 0
Output:
Passed: 3 / 3
All no-personal-paths tests passed.
secret-scan: 2310 tracked files, no secret found
Verdict: PASS

## Rollback

Restore any single pruned file or the entire pruned set from the archive tag:

```bash
git checkout history/2026-12-01 -- <paths>
```

Or revert the commit on `chore/history-prune` (`git revert --no-edit <sha>`). No tag was created, moved, or pushed; no files under `hooks/` or `lib/gate/` were changed.
