# Verification -- session-semantic-model

`session-semantic` documents Claude Haiku as its model, but its default command was a bare `claude -p`, so it ran on whatever model the session default was. The default command now passes `--model haiku`. `SESSION_SEMANTIC_CMD` still replaces the whole command.

## Green run
```
Command: bash lib/session/observe/tests/smoke.sh
Exit: 0
Output:
[30b] session-semantic: the default command asks for Haiku (stub claude on PATH)
  ok: default command pins --model haiku
smoke: all 120 passed
Verdict: PASS
```

The new case puts a stub `claude` first on PATH, unsets `SESSION_SEMANTIC_CMD`, runs the tool, and reads the arguments the stub got.

## Negative control
```
Command: bash lib/session/observe/tests/smoke.sh
Exit: 1
Output:
smoke: 119 passed, 1 FAILED
Verdict: RED, as expected
```
Broke: `perl -pi -e 's/claude -p --model haiku\x22  #/claude -p\x22  #/' lib/session/observe/bin/session-semantic` (changed: lib/session/observe/bin/session-semantic). Run with `bash lib/gate/negctl.sh "$PWD" "<test>" "<mutation>"`: green before, red under the mutation, restored with `git checkout`, green again.

## Rollback
Revert the commit. The tool holds no state. `SESSION_SEMANTIC_CMD` overrides the default without a revert.

## Not proven
- No live run of the default command against the real CLI. The test uses a stub `claude` that records its arguments.
- What the tool cost before the change. No run records were read.
