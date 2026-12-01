# Verification: entry-fixtures-live

Live capture of the hook payloads (Codex 0.172.0, agy 1.5.20, Devin 3000.15.14) against the documented entry fixtures. Codex PreToolUse shell, Codex Stop, agy PreToolUse shell and agy Stop match key for key. Devin Stop now carries `last_assistant_message`, which the documented fixture lacked; the fixture gains it, and `tests/test-entry.sh` gains a row that feeds the Devin Stop fixture a rationalization phrase through the real `anti-rationalization.sh` and expects the same block as Claude.

## Green run
```
Command: bash tests/test-entry.sh
Exit: 0
Output:
  PASS  codex Stop (follow-up PR) blocks like claude
  PASS  devin Stop (follow-up PR) blocks like claude
  PASS  agy Stop deny -> decision=continue
  PASS  devin Stop deny -> decision=block
Results: 81 passed, 0 failed
Verdict: PASS
```

## Live shape check
```
Command: jq -c '.session_id="s"|.prompt_id="p"|.last_assistant_message="I will handle the rest in a follow-up PR."' tests/fixtures/entry/devin-Stop.json | DEVIN_PROJECT_DIR=<temp repo> bash hooks/anchor-root.sh --runtime devin --event Stop hooks/anti-rationalization.sh
Exit: 0
Output:
{"decision":"block","reason":"Rationalization detected: your response contains 'follow-up PR'. If this work is genuinely out of scope, state why explicitly. Otherwise, finish what you started before stopping."}
Verdict: PASS
```

## Negative control
```
Command: bash tests/test-entry.sh
Exit: 1
Output:
  FAIL  devin Stop (follow-up PR) claude=deny devin=allow
  PASS  devin Stop deny -> decision=block
Results: 80 passed, 1 failed
Verdict: RED, as expected
```
Broke by restoring the old `tests/fixtures/entry/devin-Stop.json` (no `last_assistant_message`) from HEAD; restored the new fixture after, suite green again.

## Not proven
- agy Stop `executionNum` was 0 live and 1 in the fixture; a value, not a key, so the fixture keeps it.
