# Verification: smoke-mktemp-template-guard

`lib/session/observe/tests/smoke.sh` created a temporary stub directory with a bare `stub="$(mktemp -d)"` and never removed it, failing `tests/test-mktemp-template-guard.sh` rules R1 and R3 on `ubuntu-latest` and `macos-latest`. Line 132 now uses an explicit `${TMPDIR:-/tmp}` template with `|| exit 1`, registers an `EXIT` trap (`trap 'rm -rf "${stub:-}"' EXIT`), and removes `$stub` once case `[30b]` completes.

## Green run

```
Command: bash tests/test-mktemp-template-guard.sh
Exit: 0
Output:
=== G1: the live tree has no bare mktemp and no unguarded test use ===
  PASS scanned 877 files
  PASS no violations
=== 11 passed, 0 failed ===
Verdict: PASS
```

```
Command: bash lib/session/observe/tests/smoke.sh
Exit: 0
Output:
[30b] session-semantic: the default command asks for Haiku (stub claude on PATH)
  ok: default command pins --model haiku
smoke: all 120 passed
Verdict: PASS
```

Running `smoke.sh` with an isolated `TMPDIR` leaves zero `session-observe-smoke.*` directories behind after exit.

## Negative control

Before the fix (at `origin/master` `b6c9545b`, with bare `stub="$(mktemp -d)"` at `lib/session/observe/tests/smoke.sh:132`):

```
Command: bash tests/test-mktemp-template-guard.sh
Exit: 1
Output:
=== G1: the live tree has no bare mktemp and no unguarded test use ===
  PASS scanned 877 files
  FAIL violations:
R1 lib/session/observe/tests/smoke.sh:132: stub="$(mktemp -d)"
=== 10 passed, 1 failed ===
Verdict: RED, as expected
```

## Rollback

Revert the commit. The change is limited to a test script and holds no persistent state.
