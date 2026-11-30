# Verification: consolelabs-devkit-urls

Update live repository URLs, plugin manifests, badges, security contact target, runtime and contributor-harness docs, repokit metadata and Cursor rule mirror, adopt pointer template (`agents-known.sha256` preserved), webcheck User-Agent, and test defaults from `dwarvesf/dwarves-kit` to `consolelabs/devkit` (merge after repository transfer; marketplace `dwarves-marketplace` and private `dwarvesf/dwarves-kit-internal` retained).

## Green run
```
Command: bash tests/test-adopt.sh && bash tests/test-meta.sh && bash tests/test-webcheck.sh && bash tests/test-pitch.sh && bash lib/registry/feature-registry.sh check
Exit: 0
Output:
PASS=88 FAIL=0
Passed: 945 / 945
All meta tests passed.
93 passed in 0.20s
TOTAL: 30   PASS: 30   FAIL: 0
feature-registry: docs/reference/FEATURES.md is fresh
Verdict: PASS
```

## Negative control
```
Command: bash tests/test-meta-contract.sh
Exit: 1
Output:
  PASS WORKFLOW carries the descent contract
  PASS gate-ledger dispatches the descent verb
  PASS ship-gate carries the descent advisory
  PASS stack-merge next_link self-reconciles every link
  PASS gate-ledger documents the amend path

=== Self-intro convention (SPEC-222) ===
  PASS AGENTS.md carries the Self-intro convention section + banner format (SPEC-222)
  PASS commands/start.md wires the self-intro banner (SPEC-222)
  PASS commands/assign.md wires the self-intro banner (SPEC-222)
  PASS commands/execute.md wires the self-intro banner (SPEC-222)

=== Results ===
Passed: 43 / 44
Failed: 1
Verdict: RED, as expected
```
Broke via `bash scripts/negctl.sh "bash tests/test-meta-contract.sh" "git checkout origin/master -- examples/hello-spec/AGENTS.md"` (changed `examples/hello-spec/AGENTS.md` back to `dwarvesf/dwarves-kit`, causing `test-meta-contract.sh` to fail on pointer drift against `lib/adopt/AGENTS.pointer.md`). Restored with `git checkout`; the tree is clean and the test is green again (exit 0).

## Not proven
- Live resolution of `https://github.com/consolelabs/devkit` (verified only after the owner executes the GitHub repository transfer and rename).
- `hooks/kit-update-notice.sh` default URL update (deferred to a post-transfer commit; `raw.githubusercontent.com` continues serving `VERSION` across repository transfers).
