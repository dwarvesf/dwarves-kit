# Verification: spec-number-stays-spent

A realized spec reservation in `lib/spec/spec-next.sh` is promoted in place to a permanent `SPENT` record (`<iso> | SPENT | spec=<NNN> repo=<REPO>`) in the same reservations ledger, counted with no TTL and anchored `repo=` scoping, and preserved across foreign-repo pruning, 5,000-record scale, `check` on long number lists, and unterminated trailing ledger lines.

## Guarantees

1. **Foreign and own expiry ordering**: `_prune_reservations` checks realized-ness before expiry for the calling repo (so an expired but realized claim promotes to `SPENT`), and drops an expired foreign `RESERVE` line only when the directory after `repo=` no longer exists (`test-spec-reserve.sh` T11 stays green untouched).
2. **Linear scale without whole-file dedupe**: `_spent` parses `| SPENT |` lines in a single anchored `awk` pass, `_prune_reservations` redirects output once instead of reopening per line, and dedupe runs only at promotion time via one exact anchored `awk` lookup plus the current pass's promoted set.
3. **Pipe-safe `check`**: `check` captures `_numbers` before matching with anchored `grep -qxE`, eliminating broken-pipe false frees under `pipefail` on 5,000-number lists.
4. **Recovery path documented where operators look**: the `lib/spec/spec-next.sh` usage header, the `check` stderr message for a spent number (naming the exact `| SPENT | spec=<NNN> repo=<REPO>` line and ledger file path), and `commands/mega.md` lines 539 to 544 all state the current permanence rule and how to reclaim a burnt number.
5. **Unterminated trailing ledger line**: `_reservations` and `_prune_reservations` both read an unterminated final line (`while IFS= read -r line || [ -n "$line" ]`), and `reserve` ensures a newline precedes the appended record when the ledger does not end with one.

## RED baseline on `89c730b3`

```
Command: nice -n 10 /bin/bash tests/test-spec-next-spent.sh   # against 89c730b3
Exit: 1
Output:
  FAIL T11 foreign expired line for existing dir B is preserved (want '1' got '0')
  FAIL T11 repo B preserved expired claim became permanent SPENT (missing 'rc=1' in: ... SPEC-006 is free rc=0)
  FAIL T12b single reserve with 5,000 SPENT too slow or timed out (18s, timed_out=1)
  FAIL T12b single reserve with 5,000 SPENT returns 5001 (want '5001' got '')
  FAIL T12b 4 concurrent workers on 5,000 SPENT all got a number (want '4' got '0')
  FAIL T12b 4 concurrent numbers are all distinct (want '4' got '0')
  FAIL T12b lock released after 4 workers (want 'free' got 'held')
  FAIL T13 check 001 is TAKEN all 50 times with 5,000 numbers (want '50' got '4')
  FAIL T14 usage header names SPENT reclaim line
  FAIL T14 usage header names spec-reservations.log
  FAIL T14 check spent message names the exact SPENT line to delete
  FAIL T14 check spent message names the ledger file path
  FAIL T14 commands/mega.md documents permanent SPENT behavior
  FAIL T14 commands/mega.md documents reclaiming from spec-reservations.log
  FAIL T15a ledger has 2 separate lines after append (want '2' got '0')
  FAIL T15a prior SPENT 006 line stays intact on its own line (want '1' got '0')
  FAIL T15a new RESERVE 007 starts on its own line (want '1' got '0')
  FAIL T15a SPENT 006 still TAKEN after reserve (missing 'rc=1' in: ... SPEC-006 is free rc=0)
  FAIL T15b check sees unterminated trailing live RESERVE 006 (missing 'rc=1' in: ... SPEC-006 is free rc=0)
  FAIL T15b next sees unterminated trailing live RESERVE 006 (want '007' got '006')
  FAIL T15b ledger has 2 clean lines after promotion and append (want '2' got '1')
Passed: 72 / 93
21 assertions failed.
Verdict: RED on 89c730b3 as intended
```

## Green runs

```
Command: nice -n 10 /bin/bash tests/test-spec-next-spent.sh   # GNU bash 3.2.57
Exit: 0
Output:
=== T11: foreign expired line kept while dir exists; own expired realized promoted ===
  PASS T11 foreign expired line for existing dir B is preserved
  PASS T11 foreign expired line for deleted dir C is pruned
  PASS T11 own expired realized 008 promoted to SPENT
  PASS T11 repo B preserved expired claim became permanent SPENT
=== T12: promotion dedupe (anchored) and 5,000 SPENT scale + 4 concurrent workers ===
  PASS T12a existing SPENT 006 not duplicated on promotion
  PASS T12a duplicate RESERVE 007 promoted once
  PASS T12a sibling app-extra SPENT 008 does not block app SPENT 008 (anchored)
  PASS T12b single reserve with 5,000 SPENT completed in 1s (<= 15s)
  PASS T12b single reserve with 5,000 SPENT returns 5001
  PASS T12b 4 concurrent workers on 5,000 SPENT all got a number
  PASS T12b 4 concurrent numbers are all distinct
  PASS T12b lock released after 4 workers
=== T13: check 50 times against 5,000 numbers (no broken-pipe false free) ===
  PASS T13 check 001 is TAKEN all 50 times with 5,000 numbers
=== T14: recovery guidance for a burnt spent number ===
  PASS T14 check spent message names the exact SPENT line to delete
  PASS T14 deleting the named SPENT line frees 006
=== T15: unterminated last ledger line (read loops and append newline) ===
  PASS T15a ledger has 2 separate lines after append
  PASS T15b check sees unterminated trailing live RESERVE 006
  PASS T15b ledger has 2 clean lines after promotion and append
Passed: 93 / 93
spec-next-spent green.
Verdict: PASS
```

```
Command: nice -n 10 bash tests/test-spec-next-spent.sh   # GNU bash 5.3.20
Exit: 0
Output:
  PASS T12b single reserve with 5,000 SPENT completed in 0s (<= 15s)
  PASS T13 check 001 is TAKEN all 50 times with 5,000 numbers
Passed: 93 / 93
spec-next-spent green.
Verdict: PASS
```

```
Command: nice -n 10 bash tests/test-spec-reserve.sh
Exit: 0
Output:
=== T11: EXPIRED prune is cross-repo (review #3, bounded shared ledger) ===
  PASS T11 a foreign repo's EXPIRED line is pruned by any reserve
  PASS T11 a foreign repo's LIVE line is preserved
Passed: 71 / 71
spec-reserve green.
Verdict: PASS
```

```
Command: nice -n 10 bash tests/test-spec-next-pr-scan.sh
Exit: 0
Output:
Passed: 8 / 8
spec-next-pr-scan green.
Verdict: PASS
```

## Negative control and planted faults (scratch copies)

All probes ran in isolated scratch copies without mutating the workspace:

```
Probe: base 4f2c9a27 (fix removed)
Exit: 1 | Passed: 45 / 93 | 48 assertions failed.

Probe: promotion without keep (expired+realized lost)
Exit: 1 | Passed: 90 / 93 | 3 assertions failed.

Probe: foreign expired line dropped although dir exists
Exit: 1 | Passed: 91 / 93 | 2 assertions failed.

Probe: age test before realized test
Exit: 1 | Passed: 90 / 93 | 3 assertions failed.

Probe: double record on promotion (no dedupe)
Exit: 1 | Passed: 91 / 93 | 2 assertions failed.

Probe: promotion match without end anchor
Exit: 1 | Passed: 92 / 93 | 1 assertions failed (T12a sibling app-extra SPENT 008 blocked app SPENT 008).

Probe: number match without -x anchors
Exit: 1 | Passed: 91 / 93 | 2 assertions failed (T5b 010/100 and T5c 100/1000).

Probe: read loops without last unterminated line
Exit: 1 | Passed: 91 / 93 | 2 assertions failed (T15b check/next on unterminated trailing RESERVE 006).

Probe: old pipe in check (bash 5.3)
Exit: 1 | Passed: 92 / 93 | 1 assertions failed (T13 check 001 TAKEN 3 / 50).

Verdict: ALL RED as intended
```

## Not proven

- CI-only suites (`tests/test-wrap*.sh`, `tests/test-hooks.sh`, `tests/test-board*.sh`, `tests/test-ship-gate*.sh`, `tests/test-lane*.sh`, `tests/test-spec-find.sh`) were not started locally per host policy.
- Linux / GNU coreutils / Ubuntu 26.04 uutils execution was not run locally (verified on macOS with `/bin/bash` 3.2.57 and Homebrew `bash` 5.3.20).
- Live GitHub PR scanning (`SPEC_NEXT_NO_PR_SCAN=0`) and `tests/run-all.sh` were not run locally.
- Spec numbers created without `reserve` (never present in the ledger) or deleted before any later `reserve` observes realization are not recorded as `SPENT`.
