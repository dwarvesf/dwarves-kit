# Verification: skill-curator-promote-digest-test-path

Test-only change to `lib/skill-curator/tests/test-promote-digest.sh`, case [6]. No product code touched.

Cause: case [6] writes a `sha256sum` PATH stub that execs `${REAL_SHA256:-/usr/bin/sha256sum}`. On a PATH with no real `sha256sum` (the Mini nightly job sets `PATH=$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin`, no `/sbin`), `promote.sh` would fall back to `shasum -a 256`, but the stub shadows it and execs a missing binary. The digest comes back empty and promote refuses with rc=4. The fix creates the `sha256sum` stub only when a real one exists.

## Negative control

The same command on the test script from before this change (`HEAD~1`), same PATH. It fails with the nightly assertion:

```text
Command: env -i HOME=$HOME PATH=$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin bash <pre-change test-promote-digest.sh>
Exit: 1
Output:
[1] list prints 12-hex digest; added file and symlink target change it
[2] re-stage between list and promote is refused (rc=4), nothing moves
[3] no digest, --force in digest slot, and wrong digest all refuse (rc=4)
[4] right digest promotes exact reviewed draft including extra files and symlinks
[5] --force after digest replaces live skill and backs up previous live copy
[6] re-stage during promotion (PATH stub) publishes reviewed copy, newer draft stays visible
  FAIL: mid-digest re-stage failed (rc=4, list='beta	2a0ad9d2324c	tampered
[7] late re-stage during promote (mkdir stub, Fault 2) does not hide newer draft
[8] re-stage during refused promotion preserves BOTH old and new drafts
[9] inherited temp variable does not recursively delete unrelated folder (Fault 1)
[10] auto mode promotes eligible draft from private copy and preserves concurrent newer draft
[11] curate_restore refuses over a live skill (rc=5), no nesting, manifest unchanged
[12] normal curate_restore moves archive back and removes only its manifest row
[13] file with newline in name added after list is refused (rc=4), not installed
[14] fifo added after list is refused (rc=4), not installed
[15] chmod +x after list changes digest and is refused (rc=4), not installed
[16] absolute symlink target swap after list is refused (rc=4), not installed
[17] curate_restore refuses traversal, slash, empty, and leading-dash slugs
test-promote-digest: 16 passed, 1 FAILED
Result: RED as expected, proves the check bites
```

Verdict: RED

## Green run (nightly PATH, after the fix)

```text
Command: env -i HOME=$HOME PATH=$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin bash lib/skill-curator/tests/test-promote-digest.sh
Exit: 0
Output:
[1] list prints 12-hex digest; added file and symlink target change it
[2] re-stage between list and promote is refused (rc=4), nothing moves
[3] no digest, --force in digest slot, and wrong digest all refuse (rc=4)
[4] right digest promotes exact reviewed draft including extra files and symlinks
[5] --force after digest replaces live skill and backs up previous live copy
[6] re-stage during promotion (PATH stub) publishes reviewed copy, newer draft stays visible
[7] late re-stage during promote (mkdir stub, Fault 2) does not hide newer draft
[8] re-stage during refused promotion preserves BOTH old and new drafts
[9] inherited temp variable does not recursively delete unrelated folder (Fault 1)
[10] auto mode promotes eligible draft from private copy and preserves concurrent newer draft
[11] curate_restore refuses over a live skill (rc=5), no nesting, manifest unchanged
[12] normal curate_restore moves archive back and removes only its manifest row
[13] file with newline in name added after list is refused (rc=4), not installed
[14] fifo added after list is refused (rc=4), not installed
[15] chmod +x after list changes digest and is refused (rc=4), not installed
[16] absolute symlink target swap after list is refused (rc=4), not installed
[17] curate_restore refuses traversal, slash, empty, and leading-dash slugs
test-promote-digest: all 17 passed
Verdict: PASS
```

## Not covered

The full nightly run was not repeated; only this suite. With `/sbin` on PATH and in a login shell the suite also passed 17 of 17.
