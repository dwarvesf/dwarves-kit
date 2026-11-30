# Verification: v2-hook-entry

Combines briefs 1, 2, and 3 on `feat/v2-hook-entry`:
- Multi-runtime entry mode (`--runtime <codex|agy|devin> --event <PreToolUse|Stop> <guard>`) in `hooks/anchor-root.sh`, payload field normalizer `hooks/entry-normalize.jq`, `tests/test-entry.sh`, and 15 runtime fixtures under `tests/fixtures/entry/`, leaving the Claude Code path (no `--runtime`), all 12 guard scripts, and `hooks/hooks.json` byte-identical to `origin/master`.
- Codex migration onto the shared entry: all 12 `PreToolUse` and `Stop` entries in `hooks/codex-hooks.json` with sha256 pins on `anchor-root.sh`, `entry-normalize.jq`, and each guard; deletion of `hooks/codex-hook-adapter.sh`; updated `tests/test-codex-hooks.sh`; new local structural suite `tests/test-codex-manifest.sh`; `lib/codex/repin.sh` widened to pin both `.sh` and `.jq` files; removed stale adapter row from `docs/reference/architecture.md`.
- agy and Devin manifests `hooks/agy-hooks.json` and `hooks/devin-hooks.json`, plus structural suite `tests/test-entry-manifests.sh`.
- Regenerated `docs/reference/FEATURES.md`.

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

Command: nice bash tests/test-entry-manifests.sh
Exit: 0
Output:
PASS agy: (event, guard) set equals hooks.json
PASS agy: matchers cover Claude tools exactly
PASS agy: commands match contract, timeout 30, no legacy names
PASS devin: (event, guard) set equals hooks.json
PASS devin: matchers cover Claude tools exactly
PASS devin: commands match contract, timeout 30, no legacy names
PASS negative control (agy): removing board-row-gate fails set check
PASS negative control (devin): removing board-row-gate fails set check
Results: 12 passed, 0 failed
Verdict: PASS

Command: nice bash tests/test-codex-manifest.sh
Exit: 0
Output:
PASS codex-hooks.json is valid JSON
PASS codex: (event, guard) set equals hooks.json
PASS codex: matchers cover the Claude tools Codex has
PASS codex: every command execs the entry as codex with its own event and guard
PASS negative control: dropping safety-gate fails the set check
PASS negative control: a Bash matcher typo fails the matcher check
PASS negative control: --runtime agy fails the command check
PASS negative control: secrets-guard as Stop fails the command check
Results: 8 passed, 0 failed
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

Command: nice bash tests/test-meta.sh
Exit: 0
Output:
  PASS every HARD mark names a registry rule (a HARD with no code behind it must say warns or advisory)
  PASS NC: a HARD mark naming no rule (spec-drift-guard) is flagged
  PASS spec-drift-guard never exits 2 (it warns)
Passed: 943 / 943
All meta tests passed.
Verdict: PASS

Command: nice bash tests/test-no-personal-paths.sh
Exit: 0
Output:
ok - adopt renders no render-time install path into the consumer repo
ok - rendered files still point at the kit (portable ~ or $HOME form)
ok - no operator path or hostname anywhere in the tree
Passed: 3 / 3
All no-personal-paths tests passed.
Verdict: PASS

Command: bash lib/codex/repin.sh && bash lib/codex/repin.sh check
Exit: 0
Output:
repin: all pins fresh in hooks/codex-hooks.json
repin: all pins fresh in hooks/codex-hooks.json
Verdict: PASS

Command: bash lib/registry/feature-registry.sh check
Exit: 0
Output:
feature-registry: docs/reference/FEATURES.md is fresh
Verdict: PASS

Command: git diff origin/master -- hooks/hooks.json and 12 guard files; Step 4 text checks across codex/agy/devin manifests
Exit: 0
Output:
guards_and_hooks_json_diff_bytes=0
anchor_and_normalizer_diff_bytes=0
step4_rg_hits=0
step4_non_entry_cmds=0
Verdict: PASS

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

Command: Claude-path differential parity run (brief 1 fresh review, scratch copy of HEAD vs base anchor-root.sh, 22 inputs x 12 guards x 2 module profiles)
Exit: 0
Output:
Run 1 (default modules): 264/264 byte-identical on rc, stdout, stderr, and written files (254 rc=0, 6 rc=2, 4 rc=5).
Run 2 (advisor, session, cosmetic enabled; all 12 guards reach exec bash): 264/264 byte-identical on rc, stdout, stderr, and written files.
Edge cases (extra args, non-.sh target, module-off hook, no args, bare --runtime): identical on both heads.
Verdict: PASS
```

## Negative control
Planted-fault and pre-fix checks proved each surface catches regressions:

1. Three one-word routing faults planted in scratch copies of `hooks/codex-hooks.json` outside the repo (`M-A`: safety-gate `--runtime agy`; `M-B`: `Bash` matcher -> `Bsh`; `M-E`: secrets-guard `--event Stop`) all turn `tests/test-codex-manifest.sh` red (exit 1), while clean HEAD passes 8/8:
```
Command: CODEX_HOOKS_FILE=<scratch-fault>.json nice bash tests/test-codex-manifest.sh
Exit: 1
Output:
M-A (--runtime agy): rc=1 | FAIL codex: every command execs the entry as codex with its own event and guard
Results: 7 passed, 1 failed
M-B (Bash->Bsh): rc=1 | FAIL codex: matchers cover the Claude tools Codex has
Results: 7 passed, 1 failed
M-E (secrets->Stop): rc=1 | FAIL codex: every command execs the entry as codex with its own event and guard
Results: 7 passed, 1 failed
Verdict: PASS (red on all three planted routing faults, 8/8 green on HEAD)
```

2. Mutating `hooks/entry-normalize.jq` in a scratch copy proves widened `lib/codex/repin.sh` catches and repairs stale `.jq` pins:
```
Command: append comment to scratch hooks/entry-normalize.jq; bash lib/codex/repin.sh check <scratch>; bash lib/codex/repin.sh <scratch>; bash lib/codex/repin.sh check <scratch>
Exit: 1 (stale) -> 0 (repinned) -> 0 (fresh)
Output:
repin .jq stale: rc=1 | repin: stale pin: hooks/entry-normalize.jq
repin: repinned hooks/entry-normalize.jq
repin: all pins fresh in hooks/codex-hooks.json
Verdict: PASS
```

3. Pre-deletion check before `git rm hooks/codex-hook-adapter.sh` failed red:
```
Command: [ ! -e hooks/codex-hook-adapter.sh ] && ! grep -q codex-hook-adapter hooks/codex-hooks.json
Exit: 1
Output:
FAIL no adapter file ships (adapter exists: yes, manifest hits: 5)
Verdict: PASS (red before removal, green after)
```

4. Brief 1 pre-fix B1/N1 run and planted fault M16 (`|| _fail_closed 1` -> `|| exit 0` on normalization in a scratch copy) both failed red on `tests/test-entry.sh`:
```
Command: nice bash tests/test-entry.sh   # before B1 + N1 fixes, and with M16 planted in scratch
Exit: 1
Output:
  FAIL  codex watchdog timeout want deny+137 got rc=2 out= err=devkit: commit-format failed closed (exit 143)
  FAIL  codex unknown event + note guard got rc=2 out= err=devkit: spec-drift-guard failed closed (exit 2)
  FAIL  codex bad stdin (not json) got rc=0 out= err=
  FAIL  agy bad stdin ([1]) got rc=0 out= err=
  FAIL  devin bad stdin ([1]) got rc=0 out= err=
Results: 74 passed, 6 failed (M16); 73 passed, 7 failed (pre-B1/N1)
Verdict: PASS (80/80 green after fixes)
```

## Rollback
Revert the merge commit on `main`/`master`; no live hook config changes until the owner registers `hooks/agy-hooks.json` and `hooks/devin-hooks.json` and re-trusts Codex hooks in `/hooks`.

## Not proven
- `tests/test-codex-hooks.sh` runs in CI only (not run directly on the build host).
- Ubuntu/GNU Linux run (including uutils `tr` and `pipefail`): runs in PR CI.
- Live hook execution under Codex, agy, and Devin: requires owner manifest registration and Codex `/hooks` re-trust after merge.
- Inline Step 3 proof rows `A1`, `A2`, `A3`, and `A6`: covered in lead Step 3 verification and final CI.
