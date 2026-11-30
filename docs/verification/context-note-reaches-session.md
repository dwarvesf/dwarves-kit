# Verification: context-note-reaches-session

Wraps `hooks/context-readiness.sh` output in the `SessionStart` `hookSpecificOutput` JSON envelope built with `jq`, caps `additionalContext` to 400 characters at a character border with `...`, falls back to `{}` with exit 0 when `jq` is missing or fails, suppresses task counts and `next:` suggestions when a spec is resolved only by a branch-name token match or has no task list, and removes the source-file scan, code-index install prompt, and `cbm:indexed` state token.

## Green run
```
Command: nice -n 10 /bin/bash tests/test-context-note-shape.sh
Exit: 0
Output:
PASS hooks.json wires context-readiness.sh under SessionStart
PASS clean repo no spec: valid SessionStart JSON shape
PASS 60 source files omits missing-index warning
PASS 60 source files omits codebase-memory-mcp ask
PASS 60 source files with cbm artifacts omits cbm:indexed
PASS master branch-token match keeps spec status
PASS master branch-token match omits review it
PASS master branch-token match omits tasks count
PASS master branch-token match omits next sentence
PASS feature branch-token match omits tasks count
PASS feature branch-token match DRAFT omits next sentence
PASS exact slug match reports tasks count
PASS exact slug match reports next sentence
PASS spec branch without tasks omits tasks:0/0
PASS spec branch without tasks omits continue
PASS spec branch without tasks omits next sentence
PASS spec branch APPROVED without tasks omits tasks:0/0
PASS spec branch reviewed without tasks omits next sentence
PASS exact 400 char text is not truncated
PASS 401 char text is truncated to 400 chars ending with ...
PASS stdin closed: valid SessionStart JSON shape
pass=97 fail=0
Verdict: PASS on /bin/bash 3.2.57

Command: nice -n 10 /opt/homebrew/bin/bash tests/test-context-note-shape.sh
Exit: 0
Output:
pass=97 fail=0
Verdict: PASS on bash 5.3.20

Command: nice -n 10 /bin/bash tests/test-active-spec-pick.sh
Exit: 0
Output:
pass=37 fail=0
Verdict: PASS on /bin/bash 3.2.57

Command: nice -n 10 /bin/bash tests/test-spec-states.sh
Exit: 0
Output:
All spec-states tests passed.
Verdict: PASS on /bin/bash 3.2.57 and bash 5.3.20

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
In a `mktemp -d` scratch copy containing `hooks/` and `lib/`, the working tree was left untouched and `tests/test-context-note-shape.sh` was run against `KIT_DIR="$NC"` for: (1) reverting this round's hook edit to `dcd982de`, (2) dropping only the branch-token check, and (3) restoring the code-index scan and install warning.
```
Command: KIT_DIR="$NC" /bin/bash tests/test-context-note-shape.sh   # hook reverted to prior commit dcd982de
Exit: 1
Output:
FAIL 60 source files omits missing-index warning (unexpected '50+ source files')
FAIL 60 source files omits codebase-memory-mcp ask (unexpected 'codebase-memory-mcp')
FAIL 60 source files with cbm artifacts omits cbm:indexed (unexpected 'cbm:indexed')
FAIL master branch-token match omits review it (unexpected 'review it')
FAIL master branch-token match omits tasks count (unexpected 'tasks:')
FAIL master branch-token match omits next sentence (unexpected 'next:')
FAIL feature branch-token match omits tasks count (unexpected 'tasks:')
FAIL feature branch-token match omits next sentence (unexpected 'next:')
FAIL feature branch-token match DRAFT omits next sentence (unexpected 'next:')
FAIL spec branch without tasks omits tasks:0/0 (unexpected 'tasks:')
FAIL spec branch without tasks omits continue (unexpected 'continue')
FAIL spec branch without tasks omits next sentence (unexpected 'next:')
FAIL spec branch APPROVED without tasks omits tasks:0/0 (unexpected 'tasks:')
FAIL spec branch APPROVED without tasks omits next sentence (unexpected 'next:')
FAIL spec branch reviewed without tasks omits tasks (unexpected 'tasks:')
FAIL spec branch reviewed without tasks omits next sentence (unexpected 'next:')
pass=81 fail=16
NC1_EXIT=1

Command: KIT_DIR="$NC" /bin/bash tests/test-context-note-shape.sh   # planted fault: branch-token check dropped
Exit: 1
Output:
FAIL master branch-token match omits review it (unexpected 'review it')
FAIL master branch-token match omits tasks count (unexpected 'tasks:')
FAIL master branch-token match omits next sentence (unexpected 'next:')
FAIL feature branch-token match omits tasks count (unexpected 'tasks:')
FAIL feature branch-token match omits next sentence (unexpected 'next:')
FAIL feature branch-token match DRAFT omits next sentence (unexpected 'next:')
pass=91 fail=6
NC2_EXIT=1

Command: KIT_DIR="$NC" /bin/bash tests/test-context-note-shape.sh   # planted fault: install sentence and cbm block restored
Exit: 1
Output:
FAIL 60 source files omits missing-index warning (unexpected '50+ source files')
FAIL 60 source files omits codebase-memory-mcp ask (unexpected 'codebase-memory-mcp')
FAIL 60 source files with cbm artifacts omits cbm:indexed (unexpected 'cbm:indexed')
pass=94 fail=3
NC3_EXIT=1
Verdict: RED on revert and on each planted fault
```

## Not proven
- CI-only suites (`tests/test-hooks.sh`, `tests/test-wrap*.sh`, `tests/test-codex-hooks.sh`, `tests/test-board.sh`, `tests/test-ship-gate*.sh`, `tests/test-lane*.sh`) were not run locally. `tests/test-hooks.sh` lines 1189-1324 were checked by reading; all assertions on `context-readiness.sh` keep their expected answers.
- Live Claude Code runtime ingestion of the `SessionStart` `hookSpecificOutput.additionalContext` payload was not exercised end to end; only the JSON contract and `hooks/hooks.json` event wiring were verified.
- Linux (`ubuntu-latest`) runtime and GNU `awk` behavior were not run on this macOS host.
- The other hooks that still emit top-level `additionalContext` (`hooks/spec-drift-guard.sh`, `hooks/slop-cleaner.sh`, `hooks/output-offload.sh`) were left untouched.
