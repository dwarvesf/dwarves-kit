# Verification: prune-pass-1

Prunes unused bench/stats history docs and scripts, slims `AGENTS.md` under 6.5 KB with `$K` (`${DWARVES_KIT:-$HOME/.claude/dwarves-kit}`) prefixes on every kit command, restores the zone 3 honesty clause ("If you could not run a check, say so plainly."), and updates `lib/adopt/agents-known.sha256`.

## Green run
```
Command: bash tests/test-adopt.sh
Exit: 0
Output:
ok - agents_only: an old kit AGENTS.md gets no block and still swaps to the pointer
ok - agents_only: --refresh refuses two blocks and keeps the consumer text between them
ok - agents_only: --refresh refuses an END before the START
ok - agents_only: the block append keeps the AGENTS.md mode (640)
---
PASS=80 FAIL=0
Verdict: PASS

Command: bash tests/test-meta-contract.sh
Exit: 0
Output:
  PASS AGENTS.md carries the Self-intro convention section + banner format (SPEC-222)
  PASS commands/start.md wires the self-intro banner (SPEC-222)
  PASS commands/assign.md wires the self-intro banner (SPEC-222)
  PASS commands/execute.md wires the self-intro banner (SPEC-222)

=== Results ===
Passed: 44 / 44
All meta tests passed.
Verdict: PASS

Command: bash tests/test-docs-wiring.sh
Exit: 0
Output:
  PASS AC9: a pane spawns under MULTIPLEXER=1 (live call site in lib/queue/orchestrate.sh)
  PASS AC11: mega.md's conductor prose points at 'orchestrate.sh panes' (live invoker, named exemption)
  PASS AC11: panes has a live main() dispatch entry in lib/queue/orchestrate.sh
--- AC10 [NEGATIVE CONTROL, load-bearing]: an over-claim is CAUGHT by the sweep ---
  PASS AC10: negative-control precondition holds (MULTIPLEXER does NOT default to 1 today)
  PASS AC10: the sweep CATCHES the planted over-claim ('the multiplexer is enabled by default for every wave run')

=== 25/25 passed ===
Verdict: PASS

Command: bash tests/run-all.sh --only test-registry-freshness-guard --time
Exit: 0
Output:
run-all: 1 suites, 4 at a time, 0 serial
.
test-registry-freshness-guard                  ok (13s)

run-all: slowest:
  13s test-registry-freshness-guard

run-all: all 1 suites passed, 0 skipped for missing tooling
Verdict: PASS

Command: KIT_DIR="$(pwd)"; TMP="$(mktemp -d)"; git -C "$TMP" init -q && git -C "$TMP" -c user.email=t@t -c user.name=t commit --allow-empty -qm init && bash "$KIT_DIR/lib/adopt.sh" "$TMP" >/dev/null && git -C "$TMP" checkout -qb feat/x && (cd "$TMP"; DWARVES_KIT="$KIT_DIR"; K="${DWARVES_KIT:-$HOME/.claude/dwarves-kit}"; out_rid="$(bash "$K/lib/gate/gate-ledger.sh" rid 2>&1)"; echo "positive gate-ledger rid: rc=$? out=$out_rid"; out_bl="$(bash "$K/lib/board/backlog.sh" next 2>&1)"; echo "positive backlog next: rc=$? out=$out_bl"); rm -rf "$TMP"
Exit: 0
Output:
positive gate-ledger rid: rc=0 out=x
positive backlog next: rc=1 out=backlog.sh: no board at /Users/tieubao/workspace/dwarvesf/dwarves-kit/.claude/worktrees/prune-pass-1/lib/board/../../_meta/BACKLOG.md (the kit's own board is not in the public tree; set BACKLOG_FILE or pass a file)
Verdict: PASS (neither command exits 127; both resolve and run in an adopted consumer repo)
```

## Negative control
In the same throwaway adopted consumer repo on `feat/x`, the old bare forms without `$K/` fail with exit 127.
```
Command: KIT_DIR="$(pwd)"; TMP="$(mktemp -d)"; git -C "$TMP" init -q && git -C "$TMP" -c user.email=t@t -c user.name=t commit --allow-empty -qm init && bash "$KIT_DIR/lib/adopt.sh" "$TMP" >/dev/null && git -C "$TMP" checkout -qb feat/x && (cd "$TMP"; out_rid="$(bash lib/gate/gate-ledger.sh rid 2>&1)"; echo "negative-control bare gate-ledger rid: rc=$? out=$out_rid"; out_bl="$(bash lib/board/backlog.sh next 2>&1)"; echo "negative-control bare backlog next: rc=$? out=$out_bl"); rm -rf "$TMP"
Exit: 0
Output:
negative-control bare gate-ledger rid: rc=127 out=bash: lib/gate/gate-ledger.sh: No such file or directory
negative-control bare backlog next: rc=127 out=bash: lib/board/backlog.sh: No such file or directory
Verdict: RED-as-expected (both bare forms exit 127)
```

## Rollback
Revert the merge commit; nothing outside the repo changes.

## Not proven
- Full `tests/run-all.sh --changed` (remaining suites outside the targeted adopt, contract, wiring, and freshness-guard runs were not rerun here).
- Live consumer repos outside the throwaway adopted-repo sandbox.
