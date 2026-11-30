# Verification: consolelabs-devkit-urls

Update live repository URLs, plugin manifests, badges, security contact target, adopt pointer template, webcheck User-Agent, and test defaults from `dwarvesf/dwarves-kit` to `consolelabs/devkit` (merge after repository transfer).

## Green run
```
Command: bash tests/test-adopt.sh && bash tests/test-meta.sh && bash tests/test-webcheck.sh && bash tests/test-pitch.sh && bash tests/test-gauntlet-proof-audit.sh
Exit: 0
Output:
PASS=80 FAIL=0
Passed: 943 / 943
All meta tests passed.
93 passed in 0.25s
TOTAL: 30   PASS: 30   FAIL: 0
=== 17/17 passed ===
Verdict: PASS
```

## Negative control
```
Command: bash lib/gate/negctl.sh . "bash tests/test-meta-contract.sh" "git checkout origin/master -- examples/hello-spec/AGENTS.md"
Exit: 0
Output:
Mutation: git checkout origin/master -- examples/hello-spec/AGENTS.md
Changed: examples/hello-spec/AGENTS.md
Exit: 1 (under mutation, RED expected)
  === Results ===
  Passed: 43 / 44
  Failed: 1
Restore: git checkout HEAD -- examples/hello-spec/AGENTS.md
Exit: 0 (green after restore)
Verdict: PASS
```
Reverted `examples/hello-spec/AGENTS.md` to the `origin/master` pointer (`dwarvesf/dwarves-kit`), causing `test-meta-contract.sh` to fail on pointer drift against `lib/adopt/AGENTS.pointer.md`, then restored to green.

## Not proven
- Live resolution of `https://github.com/consolelabs/devkit` (verified only after the owner executes the GitHub repository transfer and rename).
- `hooks/kit-update-notice.sh` default URL update (deferred to a post-transfer commit; `raw.githubusercontent.com` continues serving `VERSION` across repository transfers).
