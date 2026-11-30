# Verification: spec-drift-guard-no-permission-answer

Updates `hooks/spec-drift-guard.sh` so drift warnings emit valid single-object JSON via `jq -n` with only `hookSpecificOutput.hookEventName` (`PreToolUse`) and `additionalContext`, omitting `permissionDecision`, `permissionDecisionReason`, and `decision` on every execution path while preserving all early returns, the drift log entry, exit status 0, and the note text. `tests/test-spec-drift-guard.sh` verifies parsed JSON keys and parsed log fields with `jq` across Write, Edit, MultiEdit, listed/unlisted files, outside-repo paths, missing specs, malformed/empty stdin, every skipped extension and directory pattern named in the hook, `.gsd/` fallback repos, drift logging, special-character paths, and failing output `jq` invocations via a PATH stub.

## Green run
```
Command: /bin/bash tests/test-spec-drift-guard.sh
Exit: 0
Output:
=== spec-drift-guard.sh ===
  PASS Write unlisted file: exit 0, valid JSON, no permission keys
  PASS Write unlisted file: preserves note text and PreToolUse event
  PASS Write listed file: exit 0 and empty output
  PASS No spec in repo: exit 0 and empty output
  PASS Outside-repo file from spec repo: exit 0, valid JSON, no permission keys
  PASS Outside-repo file from spec repo: preserves note text
  PASS Outside-repo cwd without spec: exit 0 and empty output
  PASS Edit unlisted file: exit 0, valid JSON, no permission keys
  PASS Edit unlisted file: preserves note text
  PASS Edit listed file: exit 0 and empty output
  PASS MultiEdit unlisted file: exit 0, valid JSON, no permission keys
  PASS MultiEdit unlisted file: preserves note text
  PASS MultiEdit listed file: exit 0 and empty output
  PASS Broken JSON on stdin: exit 0 and empty output
  PASS Non-object JSON on stdin: exit 0 and empty output
  PASS Empty stdin: exit 0 and empty output
  PASS Skipped extension (.md): exit 0 and empty output
  PASS Skipped extension (.json): exit 0 and empty output
  PASS Skipped extension (.yaml): exit 0 and empty output
  PASS Skipped extension (.yml): exit 0 and empty output
  PASS Skipped extension (.toml): exit 0 and empty output
  PASS Skipped extension (.lock): exit 0 and empty output
  PASS Skipped extension (.log): exit 0 and empty output
  PASS Skipped extension (.txt): exit 0 and empty output
  PASS Skipped extension (.env): exit 0 and empty output
  PASS Skipped extension (.env*): exit 0 and empty output
  PASS Skipped extension (.gitignore): exit 0 and empty output
  PASS Skipped extension (.cfg): exit 0 and empty output
  PASS Skipped extension (.ini): exit 0 and empty output
  PASS Special characters in file path: exit 0, valid JSON, no permission keys
  PASS Special characters in file path: preserves note text
  PASS Skipped directory (node_modules/): exit 0 and empty output
  PASS Skipped directory (vendor/): exit 0 and empty output
  PASS Skipped directory (dist/): exit 0 and empty output
  PASS Skipped directory (build/): exit 0 and empty output
  PASS Skipped directory (.git/): exit 0 and empty output
  PASS Skipped directory (.claude/): exit 0 and empty output
  PASS .gsd unlisted file: exit 0, valid JSON, no permission keys
  PASS .gsd unlisted file: preserves note text and PreToolUse event
  PASS .gsd listed file: exit 0 and empty output
  PASS Drift log case: exit 0, valid JSON, no permission keys
  PASS Drift log case: appends structured DRIFT entry
  PASS Last jq failure stub: reached output jq call (calls=2)
  PASS Last jq fails: hook exits 0 without propagating jq status
  PASS Last jq fails: empty or valid JSON without permission keys, exit 0

Results: 45 passed, 0 failed
Verdict: PASS on /bin/bash 3.2.57
```

```
Command: /opt/homebrew/bin/bash tests/test-spec-drift-guard.sh
Exit: 0
Output:
=== spec-drift-guard.sh ===
  PASS Write unlisted file: exit 0, valid JSON, no permission keys
  PASS Write unlisted file: preserves note text and PreToolUse event
  PASS Write listed file: exit 0 and empty output
  PASS No spec in repo: exit 0 and empty output
  PASS Outside-repo file from spec repo: exit 0, valid JSON, no permission keys
  PASS Outside-repo file from spec repo: preserves note text
  PASS Outside-repo cwd without spec: exit 0 and empty output
  PASS Edit unlisted file: exit 0, valid JSON, no permission keys
  PASS Edit unlisted file: preserves note text
  PASS Edit listed file: exit 0 and empty output
  PASS MultiEdit unlisted file: exit 0, valid JSON, no permission keys
  PASS MultiEdit unlisted file: preserves note text
  PASS MultiEdit listed file: exit 0 and empty output
  PASS Broken JSON on stdin: exit 0 and empty output
  PASS Non-object JSON on stdin: exit 0 and empty output
  PASS Empty stdin: exit 0 and empty output
  PASS Skipped extension (.md): exit 0 and empty output
  PASS Skipped extension (.json): exit 0 and empty output
  PASS Skipped extension (.yaml): exit 0 and empty output
  PASS Skipped extension (.yml): exit 0 and empty output
  PASS Skipped extension (.toml): exit 0 and empty output
  PASS Skipped extension (.lock): exit 0 and empty output
  PASS Skipped extension (.log): exit 0 and empty output
  PASS Skipped extension (.txt): exit 0 and empty output
  PASS Skipped extension (.env): exit 0 and empty output
  PASS Skipped extension (.env*): exit 0 and empty output
  PASS Skipped extension (.gitignore): exit 0 and empty output
  PASS Skipped extension (.cfg): exit 0 and empty output
  PASS Skipped extension (.ini): exit 0 and empty output
  PASS Special characters in file path: exit 0, valid JSON, no permission keys
  PASS Special characters in file path: preserves note text
  PASS Skipped directory (node_modules/): exit 0 and empty output
  PASS Skipped directory (vendor/): exit 0 and empty output
  PASS Skipped directory (dist/): exit 0 and empty output
  PASS Skipped directory (build/): exit 0 and empty output
  PASS Skipped directory (.git/): exit 0 and empty output
  PASS Skipped directory (.claude/): exit 0 and empty output
  PASS .gsd unlisted file: exit 0, valid JSON, no permission keys
  PASS .gsd unlisted file: preserves note text and PreToolUse event
  PASS .gsd listed file: exit 0 and empty output
  PASS Drift log case: exit 0, valid JSON, no permission keys
  PASS Drift log case: appends structured DRIFT entry
  PASS Last jq failure stub: reached output jq call (calls=2)
  PASS Last jq fails: hook exits 0 without propagating jq status
  PASS Last jq fails: empty or valid JSON without permission keys, exit 0

Results: 45 passed, 0 failed
Verdict: PASS on bash 5.3.20
```

Related suite run individually:
```
Command: bash tests/test-mktemp-template-guard.sh
Exit: 0
Output: === 11 passed, 0 failed ===
Verdict: PASS
```

## Negative control
A scratch copy extracted `hooks/spec-drift-guard.sh` from base commit `4f2c9a27` (removing only the fix) beside a symlink to `lib/` and ran `tests/test-spec-drift-guard.sh` via `SPEC_DRIFT_HOOK`. The working tree stayed clean throughout.
```
Command: SPEC_DRIFT_HOOK="$NC/hooks/f0.sh" /bin/bash tests/test-spec-drift-guard.sh
Exit: 1
Output:
  FAIL Write unlisted file: exit 0, valid JSON, no permission keys (output contains permissionDecision)
  FAIL Outside-repo file from spec repo: exit 0, valid JSON, no permission keys (output contains permissionDecision)
  FAIL Edit unlisted file: exit 0, valid JSON, no permission keys (output contains permissionDecision)
  FAIL MultiEdit unlisted file: exit 0, valid JSON, no permission keys (output contains permissionDecision)
  FAIL Special characters in file path: exit 0, valid JSON, no permission keys (invalid or non-single-object JSON)
  FAIL Special characters in file path: preserves note text (unexpected note or event: {
  FAIL .gsd unlisted file: exit 0, valid JSON, no permission keys (output contains permissionDecision)
  FAIL Drift log case: exit 0, valid JSON, no permission keys (output contains permissionDecision)
  FAIL Last jq failure stub: output jq call not reached (calls=1)
  FAIL Last jq fails: empty or valid JSON without permission keys, exit 0 (output contains permissionDecision)
Results: 35 passed, 10 failed
Verdict: RED without the fix
```

## Planted-fault verification
Each fault was planted in a scratch copy of `hooks/spec-drift-guard.sh` beside a symlink to `lib/` and run sequentially against `tests/test-spec-drift-guard.sh`:
```
1. Fallback emitting permissionDecision when the last jq call fails:
   Exit: 1
   FAIL Last jq fails: empty or valid JSON without permission keys, exit 0 (output contains permissionDecision)
   Results: 44 passed, 1 failed

2. Permission key emitted on the .gsd folder path:
   Exit: 1
   FAIL .gsd unlisted file: exit 0, valid JSON, no permission keys (output contains permissionDecision)
   Results: 44 passed, 1 failed

3. Early returns for skipped directories dropped:
   Exit: 1
   FAIL Skipped directory (node_modules/): exit 0 and empty output
   FAIL Skipped directory (vendor/): exit 0 and empty output
   FAIL Skipped directory (dist/): exit 0 and empty output
   FAIL Skipped directory (build/): exit 0 and empty output
   FAIL Skipped directory (.git/): exit 0 and empty output
   FAIL Skipped directory (.claude/): exit 0 and empty output
   Results: 39 passed, 6 failed

4a. Early return for .json dropped alone:
   Exit: 1
   FAIL Skipped extension (.json): exit 0 and empty output
   Results: 44 passed, 1 failed

4b. Early returns for all skipped extensions dropped:
   Exit: 1
   FAIL Skipped extension (.md) through (.ini) (all 13 cases)
   Results: 32 passed, 13 failed

5. Exit status of the last jq call passed on to the caller:
   Exit: 1
   FAIL Last jq fails: hook propagated non-zero exit status (3)
   FAIL Last jq fails: empty or valid JSON without permission keys, exit 0 (exit 3)
   Results: 43 passed, 2 failed

6. Drift log line dropped:
   Exit: 1
   FAIL Drift log case: appends structured DRIFT entry (expected 1 log lines, got 0)
   Results: 44 passed, 1 failed
```

## Rollback
Revert the commits on `tests/test-spec-drift-guard.sh` and `hooks/spec-drift-guard.sh`; the hook writes no persistent state beyond its append-only drift log.

## Not proven
- `tests/test-hooks.sh` was left unrun locally because the local `branch-guard` pre-tool hook refuses scripts containing `git push` (`tests/test-hooks.sh runs 'git push' inside a script, where this hook cannot resolve which branch each push will land on`).
- Full test matrix (`tests/run-all.sh --all`) and live Claude Code PreToolUse hook dispatch were not run locally.
- Delivery location of `additionalContext` (top-level vs inside `hookSpecificOutput`) is intentionally unchanged and deferred to a separate change.
