# Verification: skill-promote-reviewed-digest

Proof of done for digest-pinned skill promotion (atomic private move out of staging, no inherited-temp recursive delete, no post-promote retire step hiding newer drafts) and non-nesting `curate_restore` with `manifest.tsv` row removal.

## Green runs

```
Command: bash lib/skill-curator/tests/test-promote-digest.sh
Exit: 0
Output:
  [1] list prints 12-hex digest; added file and symlink target change it
    ok: 12-hex digests change on added file and symlink target (b5e281e2a95f -> a438b47fd3f0 -> 0924f274b843 -> 50101cd74165)
  [2] re-stage between list and promote is refused (rc=4), nothing moves
    ok: re-staged draft refused (rc=4), nothing moved
  [3] no digest, --force in digest slot, and wrong digest all refuse (rc=4)
    ok: missing/wrong digest refused (rc=4), draft untouched
  [4] right digest promotes exact reviewed draft including extra files and symlinks
    ok: right digest promoted draft with extra file and symlink intact
  [5] --force after digest replaces live skill and backs up previous live copy
    ok: --force after digest replaced live skill and backed up old copy
  [6] re-stage during promotion (PATH stub) publishes reviewed copy, newer draft stays visible
    ok: mid-digest re-stage: live got V1, newer V2 stayed staged and listed
  [7] late re-stage during promote (mkdir stub, Fault 2) does not hide newer draft
    ok: late re-stage: live got V1, newer V2 not hidden by retire step
  [8] re-stage during refused promotion preserves BOTH old and new drafts
    ok: refusal during re-stage preserved both V2-REF-NEW and V1-REF-OLD
  [9] inherited temp variable does not recursively delete unrelated folder (Fault 1)
    ok: inherited temp env left canary folder untouched; no recursive rm in promote.sh
  [10] auto mode promotes eligible draft from private copy and preserves concurrent newer draft
    ok: auto mode published V1 from private copy, kept newer V2 staged, skipped ineligible
  [11] curate_restore refuses over a live skill (rc=5), no nesting, manifest unchanged
    ok: restore over live skill refused (rc=5), no nesting, manifest unchanged
  [12] normal curate_restore moves archive back and removes only its manifest row
    ok: normal restore moved skill back and pruned only its exact manifest row
  test-promote-digest: all 12 passed
Verdict: PASS
```

```
Command: bash lib/skill-curator/tests/test-promote.sh && bash lib/skill-curator/tests/test-curate.sh && bash lib/skill-curator/tests/test-staging-gate.sh
Exit: 0
Output:
  test-promote: all 11 passed
  test-curate: all 11 passed
  test-staging-gate: all 5 passed
Verdict: PASS
```

```
Command: bash tests/test-meta-docs-registry.sh
Exit: 0
Output:
  Passed: 123 / 123
  All meta tests passed.
Verdict: PASS
```

## Negative controls

### Baseline on origin/master (before the fix)

```
Command: bash lib/skill-curator/tests/test-promote-digest.sh
Exit: 1
Output:
  FAIL: digest sensitivity failed: d1='first draft' d2='first draft' d3='first draft' d4='first draft'
  FAIL: re-stage not refused cleanly (rc=0, live=beta)
  FAIL: bad-digest refusal wrong (none=2 flag=2 wrong=2)
  FAIL: --force behavior wrong (noforce=4 force=4)
  FAIL: mid-digest re-stage failed (rc=0, list='alpha	replacement')
  FAIL: late re-stage hid or lost newer draft (rc=0, list='alpha	replacement')
  FAIL: refusal during re-stage lost a draft (rc=0)
  FAIL: auto mode wrong (rc=0)
  FAIL: restore over live skill failed (rc=0, nested=live-one
  FAIL: normal restore wrong (rc=0, manifest='live-one	2026-01-01T00:00:00+0000	umb
  test-promote-digest: 2 passed, 10 FAILED
Verdict: RED
```

### Planted faults on a temp sandbox copy of the fixed code

| Fault | Mutation | Exit | Failing cases |
|---|---|---|---|
| A | Disable digest comparison in `promote.sh` | 1 | `test-promote-digest: 9 passed, 3 FAILED` (re-stage, wrong digest, refusal re-stage) |
| B | Remove live-exists guard in `curate_restore` | 1 | `test-promote-digest: 10 passed, 2 FAILED` (restore over live skill nested, manifest drift) |
| C | Re-introduce inherited `_PTMP` removal in `promote_one` | 1 | `test-promote-digest: 11 passed, 1 FAILED` (canary folder deleted) |
| D | Re-introduce post-promote retire move of `$staged` | 1 | `test-promote-digest: 10 passed, 2 FAILED` (mid-digest and late re-stage hid newer draft) |

```
Command: planted-fault sandbox runs A, B, C, D against lib/skill-curator/tests/test-promote-digest.sh
Exit: 1
Output:
  Fault A: test-promote-digest: 9 passed, 3 FAILED
  Fault B: test-promote-digest: 10 passed, 2 FAILED
  Fault C: test-promote-digest: 11 passed, 1 FAILED
  Fault D: test-promote-digest: 10 passed, 2 FAILED
Verdict: RED
```

## Rollback

Revert the commit on this branch (`git revert <sha>`). No data migration, hook change, or live skill mutation occurs; staged drafts remain under `skill-proposals/` and archived skills under `skills/_archive/`.
