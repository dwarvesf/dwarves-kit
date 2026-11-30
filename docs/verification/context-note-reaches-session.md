# Verification: context-note-reaches-session

Wraps `hooks/context-readiness.sh` output in the `SessionStart` `hookSpecificOutput` JSON envelope built with `jq`, caps `additionalContext` to 400 characters at a character border with `...`, falls back to `{}` with exit 0 when `jq` is missing or fails, and updates the two test suites that read the old top-level key.

## Green run
```
Command: nice -n 10 /bin/bash tests/test-context-note-shape.sh
Exit: 0
Output:
PASS hooks.json wires context-readiness.sh under SessionStart
PASS clean repo no spec: valid SessionStart JSON shape
PASS special-char spec name: valid SessionStart JSON shape
PASS special-char spec preserves quote and backslash
PASS special-char spec preserves non-ASCII letter
PASS jq missing prints {} and exits 0
PASS jq failing stub prints {} and exits 0
PASS jq noisy failing stub prints {} and exits 0
PASS 60 source files unindexed: valid SessionStart JSON shape
PASS 2,000+ char ASCII text capped at 400 chars ending with ...
PASS 2,000+ char UTF-8 text cut on character border at 400 chars with ...
PASS exact 400 char text is not truncated
PASS 401 char text is truncated to 400 chars ending with ...
PASS stdin closed: valid SessionStart JSON shape
pass=65 fail=0
Verdict: PASS on /bin/bash 3.2.57

Command: nice -n 10 /opt/homebrew/bin/bash tests/test-context-note-shape.sh
Exit: 0
Output:
pass=65 fail=0
Verdict: PASS on bash 5.3.20

Command: nice -n 10 /bin/bash tests/test-active-spec-pick.sh
Exit: 0
Output:
pass=37 fail=0
Verdict: PASS on /bin/bash 3.2.57 (and pass=37 fail=0 on bash 5.3.20)

Command: nice -n 10 /bin/bash tests/test-spec-states.sh
Exit: 0
Output:
All spec-states tests passed.
Verdict: PASS on /bin/bash 3.2.57 (and on bash 5.3.20)

Command: nice -n 10 /bin/bash tests/test-meta-plugin-hooks.sh
Exit: 0
Output:
Passed: 54 / 54
All meta tests passed.
Verdict: PASS

Command: nice -n 10 /bin/bash tests/test-shared-lookups.sh
Exit: 0
Output:
test-shared-lookups: all 15 passed
Verdict: PASS
```

## Negative control
In a `mktemp -d` scratch copy containing `hooks/` and `lib/`, only `hooks/context-readiness.sh` was reverted to the base commit (`git show HEAD:hooks/context-readiness.sh`) and the new suite was run against that scratch copy (`KIT_DIR="$NC_DIR"`). The working tree was untouched.
```
Command: KIT_DIR="$NC_DIR" /bin/bash tests/test-context-note-shape.sh
Exit: 1
Output:
PASS hooks.json wires context-readiness.sh under SessionStart
FAIL clean repo no spec: bad JSON shape (got: {"additionalContext": "[dwarves-kit] branch:main | next: no spec found; state the task (the kit routes it), or /kit:think then /kit:spec "})
FAIL special-char spec name: bad JSON shape (got: {"additionalContext": "[dwarves-kit] spec:ambiguous(SPEC-a"b\c,é.md,SPEC-other.md) branch:main dirty:1 | next: multiple live specs, no branch match; disambiguate (check out a spec's branch, or ship/p)
FAIL jq missing prints {} and exits 0 (rc=0 out={"additionalContext": "[dwarves-kit] branch:main | next: no spec found; state the task (the kit routes it), or /kit:think then /kit:spec "})
FAIL jq failing stub prints {} and exits 0 (rc=0 out={"additionalContext": "[dwarves-kit] branch:main | next: no spec found; state the task (the kit routes it), or /kit:think then /kit:spec "})
FAIL 2,000+ char ASCII cap check failed (len=0)
FAIL 2,000+ char UTF-8 cap check failed
pass=1 fail=64
NEGATIVE_CONTROL_EXIT=1
Verdict: RED without the hook fix
```

## Not proven
- CI-only suites (`tests/test-hooks.sh`, `tests/test-wrap*.sh`, `tests/test-codex-hooks.sh`, `tests/test-gate-opt-in.sh`, `tests/test-gate-opt-out.sh`, `tests/test-board.sh`, `tests/test-ship-gate*.sh`, `tests/test-lane*.sh`) were not run locally.
- Live Claude Code runtime ingestion of the `SessionStart` `hookSpecificOutput.additionalContext` payload was not exercised end to end; only the JSON contract and `hooks/hooks.json` event wiring were verified.
- Linux (`ubuntu-latest`) runtime and GNU `awk`/`find` behavior were not run on this macOS host.
- The three other hooks that still emit top-level `additionalContext` (`hooks/spec-drift-guard.sh`, `hooks/slop-cleaner.sh`, `hooks/output-offload.sh`) were intentionally left untouched.
