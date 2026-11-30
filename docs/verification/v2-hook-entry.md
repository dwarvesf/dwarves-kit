# Verification: v2-hook-entry

Adds multi-runtime entry mode (`--runtime <codex|agy|devin> --event <PreToolUse|Stop> <guard>`) to `hooks/anchor-root.sh`, payload field normalizer `hooks/entry-normalize.jq`, `tests/test-entry.sh`, and 15 runtime fixtures under `tests/fixtures/entry/`, leaving the Claude Code path (no `--runtime`), all guard scripts, and `hooks/hooks.json` unchanged, plus refreshes `docs/reference/FEATURES.md`.

## Green run
```
Command: nice bash tests/test-entry.sh
Exit: 0
Output:
  PASS  codex Stop (out of scope) matches claude (allow)
  PASS  codex Stop (follow-up PR) blocks like claude
  PASS  agy Stop deny -> decision=continue
  PASS  devin Stop deny -> decision=block
  PASS  agy ask + redaction
  PASS  codex ask -> deny with confirm by hand + redaction
  PASS  note guard logged, empty stdout

Results: 80 passed, 0 failed
Verdict: PASS

Command: nice bash tests/test-hook-anchor.sh
Exit: 0
Output:
=== anchor lint: the real dispatch tables ===
  PASS  hooks/hooks.json: has hook entries to check (28)
  PASS  hooks/hooks.json: every entry routes through anchor-root.sh except the named exemption
  PASS  settings.json: has hook entries to check (28)
  PASS  settings.json: every entry routes through anchor-root.sh except the named exemption

Results: 9 passed, 0 failed
Verdict: PASS

Command: nice bash tests/test-anchor-module-gate.sh
Exit: 0
Output:
ok - the spine fast path matches the table's spine row
ok - spine = false is ignored
ok - negative control: without the gate an off module's hook runs
ok - every hooks.json hook is in the module table
Results: 39 passed, 0 failed
Verdict: PASS

Command: bash lib/registry/feature-registry.sh check
Exit: 0
Output:
feature-registry: docs/reference/FEATURES.md is fresh
Verdict: PASS

Command: Claude-path differential parity run (fresh review, scratch copy of HEAD vs base anchor-root.sh, 22 inputs x 12 guards x 2 module profiles)
Exit: 0
Output:
Run 1 (default modules): 264/264 byte-identical on rc, stdout, stderr, and written files (254 rc=0, 6 rc=2, 4 rc=5).
Run 2 (advisor, session, cosmetic enabled; all 12 guards reach exec bash): 264/264 byte-identical on rc, stdout, stderr, and written files.
Edge cases (extra args, non-.sh target, module-off hook, no args, bare --runtime): identical on both heads.
Verdict: PASS
```

## Negative control
Two planted/pre-fix failure checks proved the new assertions catch regressions:

1. Before applying the B1 (note-guard fail-open on unknown runtime/event) and N1 (straight-to-SIGKILL watchdog) fixes to `hooks/anchor-root.sh`, `tests/test-entry.sh` failed on all 7 new cases:
```
Command: nice bash tests/test-entry.sh   # before B1 + N1 fixes
Exit: 1
Output:
  FAIL  codex watchdog timeout want deny+137 got rc=2 out= err=devkit: commit-format failed closed (exit 143)
  FAIL  codex unknown event + note guard got rc=2 out= err=devkit: spec-drift-guard failed closed (exit 2)
  FAIL  agy watchdog timeout want deny+137 got rc=0 out={"decision":"deny","reason":"devkit: commit-format failed closed (exit 143)"} err=
  FAIL  agy unknown event + note guard got rc=0 out={"decision":"deny","reason":"devkit: spec-drift-guard failed closed (exit 2)"} err=
  FAIL  devin watchdog timeout want deny+137 got rc=2 out= err=devkit: commit-format failed closed (exit 143)
  FAIL  devin unknown event + note guard got rc=2 out= err=devkit: spec-drift-guard failed closed (exit 2)
  FAIL  cursor note guard got rc=2 out= err=devkit: spec-drift-guard failed closed (exit 2)
Results: 73 passed, 7 failed
Verdict: PASS (red before fix, 80/80 green after fix)
```

2. Applying reviewer planted fault M16 (`|| _fail_closed 1` -> `|| exit 0` on normalization in a scratch copy `<scratch>/hooks/anchor-root.sh`) caused `tests/test-entry.sh` to fail on all 6 bad-JSON/non-object deny cases:
```
Command: S="$(mktemp -d)"; cp -R hooks lib tests "$S/"; sed -i "" 's/2>\/dev\/null)" || _fail_closed 1/2>\/dev\/null)" || exit 0/' "$S/hooks/anchor-root.sh"; nice bash "$S/tests/test-entry.sh" | grep -E "FAIL|Results:"; rm -rf "$S"
Exit: 1
Output:
  FAIL  codex bad stdin (not json) got rc=0 out= err=
  FAIL  codex bad stdin ([1]) got rc=0 out= err=
  FAIL  agy bad stdin (not json) got rc=0 out= err=
  FAIL  agy bad stdin ([1]) got rc=0 out= err=
  FAIL  devin bad stdin (not json) got rc=0 out= err=
  FAIL  devin bad stdin ([1]) got rc=0 out= err=
Results: 74 passed, 6 failed
Verdict: PASS (M16 killed across codex, agy, and devin)
```

## Rollback
Revert the merge commit; no live config changes until the owner registers the manifests.

## Not proven
- Ubuntu/GNU Linux run (including uutils `tr` and `pipefail`): runs in PR CI.
- Live hook execution under Codex, agy, and Devin: requires owner manifest registration (briefs 2 and 3).
- Inline ad-hoc proof-row checks for `A1`, `A2`, and `A6`: refused locally by host PreToolUse guards; covered in lead Step 3 verification and final CI.
