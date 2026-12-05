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
  PASS 2 MB transcript, detached: prompt of 2097962 bytes, candidate staged
  PASS default extractor passes --tools ''
Verdict: PASS

Command: bash tests/run-all.sh --changed --time
Exit: 0
Output:
run-all: all 29 suites passed, 0 skipped for missing tooling
Verdict: PASS
```

A live probe of the default command (`printf 'Reply with the single word ok' | claude -p --model haiku --setting-sources project --tools ''`) exited 0 and printed `ok`, so the CLI accepts the empty tool list.

## Negative control
```
Command: bash lib/gate/negctl.sh "$PWD" "bash tests/test-harvest-parity.sh && bash tests/test-backlog-stage-parity.sh" "git show HEAD~1:hooks/harvest.sh >| hooks/harvest.sh && git show HEAD~1:hooks/backlog-stage.sh >| hooks/backlog-stage.sh"
Exit: 0
Output:
Exit: 0 (green before mutation)
    PASS default extractor passes --tools ''
    PASS default extractor passes --tools ''
Exit: 1 (under mutation, RED expected)
    FAIL default extractor lacks --tools ''
Restore: git checkout HEAD -- hooks/backlog-stage.sh hooks/harvest.sh
Exit: 0 (green after restore)
Verdict: PASS
```
The mutation put both hooks back to the commit before the fix. The new pin went red, and both suites were green again after the restore.

## Rollback
Revert the commit. The hooks hold no state: the next session end runs the old default. `HARVEST_EXTRACTOR` and `BACKLOG_STAGE_EXTRACTOR` still override the default without a revert.

## Not proven
- No real session-end run of either hook with the new default. The tests use a stub `claude` that records its arguments.
- Whether an operator's own `*_EXTRACTOR` override keeps tools on. An override replaces the whole default.
