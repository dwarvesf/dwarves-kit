# Verification -- extractors-tools-off

The two per-session extractor hooks (`hooks/harvest.sh`, `hooks/backlog-stage.sh`) read session transcripts, which can hold hostile text. Their default command now passes `--tools ''`, so the extractor has no built-in tool to act with. The sweep extractor already did this. Found by a harness audit.

## Green run
```
Command: bash tests/test-harvest-parity.sh
Exit: 0
Output:
harvest parity: 171 passed, 0 failed
  PASS default extractor passes --tools ''
Verdict: PASS

Command: bash tests/test-backlog-stage-parity.sh
Exit: 0
Output:
backlog-stage parity: 204 passed, 0 failed
  PASS 2 MB transcript, detached: prompt of 2097962 bytes, candidate staged
  PASS default extractor passes --tools ''
Verdict: PASS
```

`bash tests/run-all.sh --changed --time` also passed on the fix commit (all 29 suites). CI job `test (fast)` runs the same suites on this PR.

A live probe of the default command (`printf 'Reply with the single word ok' | claude -p --model haiku --setting-sources project --tools ''`) exited 0 and printed `ok`, so the CLI accepts the empty tool list.

## Negative control
```
Command: bash tests/test-harvest-parity.sh; a=$?; bash tests/test-backlog-stage-parity.sh; b=$?; [ "$a" -eq 0 ] && [ "$b" -eq 0 ]
Exit: 1
Output:
harvest parity: 171 passed, 0 failed
  FAIL default extractor lacks --tools ''
backlog-stage parity: 204 passed, 0 failed
  FAIL default extractor lacks --tools ''
Verdict: RED, as expected
```
Broke: `perl -pi -e "s/ --tools ''//" hooks/harvest.sh hooks/backlog-stage.sh` (changed: hooks/backlog-stage.sh, hooks/harvest.sh). Run with `bash lib/gate/negctl.sh "$PWD" "<test>" "<mutation>"`: green before, red under the mutation, restored with `git checkout HEAD --`, green again (exit 0). Both pins went red. Two unrelated PASS lines are cut from the output.

## Rollback
Revert the commit. The hooks hold no state: the next session end runs the old default. `HARVEST_EXTRACTOR` and `BACKLOG_STAGE_EXTRACTOR` still override the default without a revert.

## Not proven
- No real session-end run of either hook with the new default. The tests use a stub `claude` that records its arguments.
- Whether an operator's own `*_EXTRACTOR` override keeps tools on. An override replaces the whole default.
