# Verification: spec-drift-guard-no-permission-answer

Updates `hooks/spec-drift-guard.sh` so drift warnings emit valid JSON via `jq -n` with only `hookSpecificOutput.hookEventName` (`PreToolUse`) and `additionalContext`, omitting `permissionDecision` and `decision` on every execution path while preserving all early returns and the note text. Adds `tests/test-spec-drift-guard.sh` asserting the parsed JSON keys with `jq` across Write, Edit, MultiEdit, listed/unlisted files, outside-repo paths, missing specs, malformed/empty stdin, non-source files, and paths with special characters.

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
  PASS Non-source file (.md): exit 0 and empty output
  PASS Special characters in file path: exit 0, valid JSON, no permission keys
  PASS Special characters in file path: preserves note text

Results: 19 passed, 0 failed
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
  PASS Non-source file (.md): exit 0 and empty output
  PASS Special characters in file path: exit 0, valid JSON, no permission keys
  PASS Special characters in file path: preserves note text

Results: 19 passed, 0 failed
Verdict: PASS on bash 5.3.20
```

Related suites run individually:
```
Command: bash tests/test-mktemp-template-guard.sh
Exit: 0
Output: === 11 passed, 0 failed ===
Verdict: PASS

Command: bash tests/test-active-spec-pick.sh
Exit: 0
Output: pass=37 fail=0
Verdict: PASS

Command: bash tests/test-spec-states.sh
Exit: 0
Output: All spec-states tests passed.
Verdict: PASS

Command: bash tests/test-meta-hard-claims.sh
Exit: 0
Output: Passed: 25 / 25
All hard-claim tests passed.
Verdict: PASS

Command: bash tests/test-shared-lookups.sh
Exit: 0
Output: test-shared-lookups: all 15 passed
Verdict: PASS
```

## Negative control
A scratch copy extracted `hooks/spec-drift-guard.sh` from base commit `4f2c9a27` (removing only the fix) beside a symlink to `lib/` and ran `tests/test-spec-drift-guard.sh` via `SPEC_DRIFT_HOOK`. The working tree stayed clean throughout.
```
Command: SPEC_DRIFT_HOOK="$NC/hooks/spec-drift-guard.sh" /bin/bash tests/test-spec-drift-guard.sh
Exit: 1
Output:
=== spec-drift-guard.sh ===
  FAIL Write unlisted file: exit 0, valid JSON, no permission keys (output contains permissionDecision)
  FAIL Outside-repo file from spec repo: exit 0, valid JSON, no permission keys (output contains permissionDecision)
  FAIL Edit unlisted file: exit 0, valid JSON, no permission keys (output contains permissionDecision)
  FAIL MultiEdit unlisted file: exit 0, valid JSON, no permission keys (output contains permissionDecision)
  FAIL Special characters in file path: exit 0, valid JSON, no permission keys (invalid JSON)
  FAIL Special characters in file path: preserves note text (...)

Results: 13 passed, 6 failed
Verdict: RED without the fix
```

## Rollback
Revert the fix commit on `hooks/spec-drift-guard.sh`; the hook writes no persistent state beyond its append-only drift log.

## Not proven
- `tests/test-hooks.sh` was refused by the local `branch-guard` pre-tool hook (`tests/test-hooks.sh runs 'git push' inside a script, where this hook cannot resolve which branch each push will land on`) and was left unrun; static inspection confirmed none of its `spec-drift-guard` assertions check `permissionDecision`.
- Full test matrix (`tests/run-all.sh --all`) and live Claude Code PreToolUse hook dispatch were not run locally.
- Delivery location of `additionalContext` (top-level vs inside `hookSpecificOutput`) is intentionally unchanged and deferred to a separate change.
