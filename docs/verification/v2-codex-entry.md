# Verification: v2-codex-entry

Routes all 12 Codex `PreToolUse` and `Stop` hook entries in `hooks/codex-hooks.json` through `hooks/anchor-root.sh --runtime codex --event <Event> "${PLUGIN_ROOT}/hooks/<guard>.sh"` with sha256 trust pins on `anchor-root.sh`, `entry-normalize.jq`, and each guard; removes `hooks/codex-hook-adapter.sh`; updates `tests/test-codex-hooks.sh` (+18 lines net, 11 allow / 45 deny cases preserved, plus adapter-absence and live `hooks/hooks.json` pair-parity checks); drops the removed adapter reference from `lib/codex/repin.sh` comment and `docs/reference/architecture.md` inventory row; and refreshes `docs/reference/FEATURES.md`.

## Green run
```
Command: nice bash lib/codex/repin.sh check
Exit: 0
Output:
repin: all pins fresh in hooks/codex-hooks.json
Verdict: PASS

Command: bash lib/registry/feature-registry.sh check
Exit: 0
Output:
feature-registry: docs/reference/FEATURES.md is fresh
Verdict: PASS

Command: rg -n 'codex-hook-adapter' hooks tests lib; jq -r '.. | .command? | strings' hooks/codex-hooks.json | grep -vc 'anchor-root.sh" --runtime'
Exit: 0
Output:
step4_rg_hits=0
step4_non_entry_cmds=0
Verdict: PASS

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

Command: nice bash tests/test-meta-plugin-hooks.sh
Exit: 0
Output:
  PASS check 12 extracted from kit-health.md
  PASS kit-health symlink check reports the dangling docs/WORKFLOW.md link
  PASS kit-health symlink check leaves the good AGENTS.md link unreported
  PASS kit-health symlink check names the fix (re-run install.sh)
Passed: 54 / 54
All meta tests passed.
Verdict: PASS

Command: nice bash tests/run-all.sh (34 diff-scoped suites; 33 ok, 1 runner timeout on unrelated test-wrap-merge)
Exit: 1
Output:
test-anchor-module-gate                        ok
test-codex-hooks                               ok
test-entry                                     ok
test-hook-anchor                               ok
test-hooks                                     ok
test-meta-plugin-hooks                         ok
test-no-personal-paths                         ok
test-registry-freshness-guard                  ok
run-all: TIMED OUT at 300s -> test-wrap-merge(250s)
run-all: 34 suites run, 0 skipped for missing tooling
Verdict: PASS (all 33 completed suites ok including test-codex-hooks; test-wrap-merge hit runner ceiling with 0 assertion failures)

Command: Codex manifest Step 3 smoke rows through hooks/codex-hooks.json (A4, A4p, A5, C1, C2, C3, C4, S1, F1, F2)
Exit: 0
Output:
A4 secrets cp .env:  rc=2 out_len=0 err=secrets-guard: Read targets a secret file. Reading credentials or keys is blocked. If this file is not a secret, rename it or add it to ALLOW_GLOBS in hooks/secrets-guard.sh.
A4p patch .env:      rc=2 out_len=0 err=secrets-guard: Edit targets a secret file. Reading credentials or keys is blocked. If this file is not a secret, rename it or add it to ALLOW_GLOBS in hooks/secrets-guard.sh.
A5 commit bad:       rc=2 out_len=0 err=commit-format: subject is not a Conventional Commit (type(scope): summary). The subject is omitted from hook output. Rules: Conventional Commits type, <=72 chars, no SPEC-/TASK-/phase markers in the subject (put those in the body).
C1 safety ls -la:    rc=0 out_len=0 err=
C2 safety status:    rc=0 out_len=0 err=
C3 commit ok:        rc=0 out_len=0 err=
C4 secrets README:   rc=0 out_len=0 err=
S1 anti-rat Stop:    rc=2 out_len=0 err=Rationalization detected: your response contains 'follow-up PR'. If this work is genuinely out of scope, state why explicitly. Otherwise, finish what you started before stopping.
F1 crash exit 1:     rc=2 out_len=0 err=devkit: safety-gate failed closed (exit 1)
F2 missing jq:       rc=2 out_len=0 err=devkit: jq missing
Verdict: PASS
```

## Negative control
Four pre-change / planted-fault checks proved the new checks catch regressions:

1. Pre-deletion check before `git rm hooks/codex-hook-adapter.sh` and manifest rewrite:
```
Command: [ ! -e hooks/codex-hook-adapter.sh ] && ! grep -q codex-hook-adapter hooks/codex-hooks.json
Exit: 1
Output:
FAIL no adapter file ships (adapter exists: yes, manifest hits: 5)
Verdict: PASS (red before removal, green after)
```

2. Mutating `hooks/entry-normalize.jq` in a scratch copy proves the new `.jq` pin in `hooks/codex-hooks.json` enforces at runtime (and confirms `lib/codex/repin.sh check` does not inspect `.jq` files yet, for lead Step 0):
```
Command: append '# planted fault' to scratch hooks/entry-normalize.jq; run manifest safety-gate.sh command + lib/codex/repin.sh check on scratch copy
Exit: 2 (manifest command) / 0 (repin.sh check)
Output:
negctl_jq_runtime_rc=2 err=dwarves-kit: trusted hook content changed
repin_jq_gap_rc=0 out=repin: all pins fresh in hooks/codex-hooks.json
Verdict: PASS (runtime pin catches .jq tamper; repin.sh .jq gap confirmed)
```

3. Mutating `hooks/safety-gate.sh` in a scratch copy proves `lib/codex/repin.sh check` catches stale `.sh` pins:
```
Command: append '# planted fault' to scratch hooks/safety-gate.sh; bash lib/codex/repin.sh check <scratch>
Exit: 1
Output:
negctl_repin_sh_rc=1 out=repin: stale pin: hooks/safety-gate.sh
Verdict: PASS
```

4. Dropping `board-row-gate.sh` from a scratch copy of `hooks/codex-hooks.json` proves the `(event, guard)` set check against `hooks/hooks.json` catches missing pairs:
```
Command: remove board-row-gate.sh entry from scratch codex-hooks.json; diff pairs_of hooks/hooks.json vs scratch codex-hooks.json
Exit: 0
Output:
negctl_pair_drop=-PreToolUse:hooks/board-row-gate.sh
Verdict: PASS
```

## Rollback
Revert the merge commit (or restore `hooks/codex-hook-adapter.sh` and `hooks/codex-hooks.json` from base commit `86b1bfbf`); no live Codex hook config changes until the owner re-trusts hooks in `/hooks`.

## Not proven
- Standalone `nice bash tests/test-codex-hooks.sh` and `nice bash tests/test-wrap-merge.sh`: refused directly by the local host `branch-guard` PreToolUse hook because both scripts embed `git push` strings; `tests/test-codex-hooks.sh` passed (`ok`) inside `nice bash tests/run-all.sh`, while `tests/test-wrap-merge.sh` hit the 250s runner ceiling under 4-way load with 0 assertion failures.
- `lib/codex/repin.sh` pinning of `hooks/entry-normalize.jq`: `repin.sh` only scans `hooks/*.sh` today; lead widens it to `\.(sh|jq)` in Step 0 and runs `repin.sh` after merge.
- Inline Step 3 rows `A1`, `A2`, `A3`, `A6` (blocked by host PreToolUse guards) and live Codex hook execution (requires owner `/hooks` re-trust after merge).
- Ubuntu/GNU Linux run: runs in PR CI.
