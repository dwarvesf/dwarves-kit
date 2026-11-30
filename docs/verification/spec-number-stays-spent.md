# Verification -- spec-number-stays-spent

A realized spec reservation in `lib/spec/spec-next.sh` is promoted in place to a permanent `SPENT` record (`<iso> | SPENT | spec=<NNN> repo=<REPO>`) in the same reservations ledger, deduplicated per repository and number, and counted by `_numbers` and `check` with no TTL and anchored `repo=` scoping.

## Ledger reader audit

Searched `lib/`, `bin/`, `hooks/`, and `tests/` for `spec-reservations`, `SPEC_RESERVE`, `RESERVE |`, and callers of `kit_resolve_log_dir`:

- `lib/spec/spec-next.sh`: sole production reader and writer of `spec-reservations.log`. `_reservations` matches only `| RESERVE |`, `_spent` matches only `| SPENT | spec=<digits> repo=<REPO>`, and `_prune_reservations` preserves and deduplicates `| SPENT |` lines while dropping expired unrealized `RESERVE` lines.
- `tests/test-spec-reserve.sh`: reads the ledger directly in T1, T6, T7, T11, T16, T20, T21, T22, T24. T6 asserts `count 'num=006' "$RES"` is `0` after realization; using `spec=<NNN>` in `| SPENT |` keeps T6 and every other assertion green without modifying the suite.
- `tests/test-spec-find.sh`: passes `SPEC_RESERVE_FILE` to `spec-next.sh` and does not parse ledger lines directly.
- `lib/stats/src/stats/adapters.py`, `lib/telemetry/lane-telemetry.sh`, `lib/telemetry/kit-migrate.sh`: read only `runs/*.log`, `completeness.log`, or named hook logs, never `spec-reservations.log`.

## Green run

```
Command: bash tests/test-spec-next-spent.sh   # GNU bash 5.3.20
Exit: 0
Output:
=== T1: realized file deleted -- number stays spent ===
  PASS T1 first reserve is 006
  PASS T1 second reserve prunes 006 and returns 007
  PASS T1 check 006 stays TAKEN after file deletion
  PASS T1 check 006 exits 1 after file deletion
  PASS T1 ledger holds no RESERVE line for 006
  PASS T1 ledger holds one permanent non-RESERVE record for this repo
  PASS T1 next does not reissue deleted 006 after 007 expires
  PASS T1 check 006 stays TAKEN past TTL
  PASS T1 expired unrealized 007 is free again
=== T2: realized branch deleted -- number stays spent ===
  PASS T2 next does not reissue deleted-branch 006 after 007 expires
=== T3: expired unrealized dropped; ancient spent stays taken ===
  PASS T3 ancient spent 006 still counts while expired 007 and 009 do not
  PASS T3 expired unrealized 009 was pruned
=== T4: repo isolation and prefix-sharing repos ===
  PASS T4 prefix repo app ignores app-extra spent 008
  PASS T4 repo A reserve preserves repo B spent 008
=== T5: numbers sharing a prefix do not touch each other ===
  PASS T5a spent 010 is TAKEN
  PASS T5a 100 is still free when 010 is spent
  PASS T5b spent 100 is TAKEN
  PASS T5c live RESERVE 100 is not falsely promoted by SPEC-1000
=== T6: existing check messages stay unchanged ===
  PASS T6 empty-ledger TAKEN message unchanged
  PASS T6 free message unchanged
  PASS T6 live-reservation TAKEN message unchanged
=== T7: ledger written by the old code ===
  PASS T7 realized old-code 006 stays TAKEN after deletion
=== T8: read-only ledger ===
  PASS T8 next reads spent 006 from read-only ledger
  PASS T8 check works when ledger dir is read-only
=== T9: 20 parallel reservations (all distinct, skips spent) ===
  PASS T9 all 20 numbers are distinct
  PASS T9 spent 006 was never reissued to any racer
=== T10: ledger line count after 50 rounds (no growth beyond 1 per number) ===
  PASS T10 ledger has exactly 51 lines (50 spent + 1 live)
  PASS T10 zero duplicate permanent lines
Passed: 54 / 54
spec-next-spent green.
Verdict: PASS
```

```
Command: /bin/bash tests/test-spec-next-spent.sh   # GNU bash 3.2.57
Exit: 0
Output:
Passed: 54 / 54
spec-next-spent green.
Verdict: PASS
```

```
Command: bash tests/test-spec-reserve.sh
Exit: 0
Output:
=== T6: reconcile -- a REALIZED reservation (now a branch) stops counting ===
  PASS T6 next reserve after realization is 007
  PASS T6 the realized 006 reservation line was pruned
Passed: 71 / 71
spec-reserve green.
Verdict: PASS
```

```
Command: bash tests/test-spec-next-pr-scan.sh
Exit: 0
Output:
Passed: 8 / 8
spec-next-pr-scan green.
Verdict: PASS
```

## Negative control

Copied `lib/spec/`, `lib/telemetry/`, and `tests/test-spec-next-spent.sh` to a scratch directory, replaced only `lib/spec/spec-next.sh` with base `4f2c9a27`, and ran the suite against the scratch copy. The workspace itself stayed untouched.

```
Command: bash "$SCRATCH/tests/test-spec-next-spent.sh"   # lib/spec/spec-next.sh from 4f2c9a27
Exit: 1
Output:
  FAIL T1 check 006 stays TAKEN after file deletion (missing 'TAKEN' in: ... SPEC-006 is free rc=0)
  FAIL T1 ledger holds one permanent non-RESERVE record for this repo (want '1' got '0')
  FAIL T1 next does not reissue deleted 006 after 007 expires (want '007' got '006')
  FAIL T2 next does not reissue deleted-branch 006 after 007 expires (want '007' got '006')
  FAIL T3 ancient spent 006 still counts while expired 007 and 009 do not (want '007' got '006')
  FAIL T4 repo app-extra keeps its own spent 008 (missing 'rc=1' in: ... SPEC-008 is free rc=0)
  FAIL T5a spent 010 is TAKEN (missing 'rc=1' in: ... SPEC-010 is free rc=0)
  FAIL T5b spent 100 is TAKEN (missing 'rc=1' in: ... SPEC-100 is free rc=0)
  FAIL T7 realized old-code 006 stays TAKEN after deletion (missing 'rc=1' in: ... SPEC-006 is free rc=0)
  FAIL T8 next reads spent 006 from read-only ledger (want '007 rc=0' got '006 rc=0')
  FAIL T9 spent 006 was never reissued to any racer (want '0' got '1')
  FAIL T10 ledger has exactly 51 lines (50 spent + 1 live) (want '51' got '1')
Passed: 32 / 54
22 assertions failed.
Verdict: RED as intended
```

## Not proven

- Spec numbers created without going through `reserve` (for example hand-numbered files deleted before any `reserve` ever ran) are never in the reservation ledger and are not recorded as `SPENT`.
- A spec created and deleted before any subsequent `reserve` runs to prune it stays a live `RESERVE` until TTL and is then dropped as unrealized; permanence begins once `_prune_reservations` observes realization.
- Linux / GNU coreutils execution was not run locally (tested on macOS with `/bin/bash` 3.2.57 and Homebrew bash 5.3.20 only).
- Full `tests/run-all.sh` and live GitHub PR scanning (`SPEC_NEXT_NO_PR_SCAN=0`) were not run.
