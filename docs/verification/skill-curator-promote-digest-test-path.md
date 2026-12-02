# Verification: skill-curator-promote-digest-test-path

Test-only change to `lib/skill-curator/tests/test-promote-digest.sh`, case [6]. No product code touched.

Cause: case [6] writes a `sha256sum` PATH stub that execs `${REAL_SHA256:-/usr/bin/sha256sum}`. On a PATH with no real `sha256sum` (the Mini nightly job sets `PATH=$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin`, so no `/sbin`), `promote.sh` would have used `shasum -a 256`, but the stub shadows it and execs a missing binary. The digest comes back empty and promote refuses with rc=4. The fix creates the `sha256sum` stub only when a real one exists.

## Green runs

| Env | Command | Result |
|---|---|---|
| nightly PATH | `env -i PATH=$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin bash lib/skill-curator/tests/test-promote-digest.sh` | all 17 passed |
| nightly PATH plus /sbin | same with `:/sbin:/usr/sbin` | all 17 passed |
| login shell PATH | `bash lib/skill-curator/tests/test-promote-digest.sh` | all 17 passed |

## Negative control

The unfixed script from `HEAD` under the nightly PATH:

```text
  FAIL: mid-digest re-stage failed (rc=4, list='beta	2a0ad9d2324c	tampered ...
test-promote-digest: 16 passed, 1 FAILED
```

This matches the nightly failure on 2026-12-03 04:38 ICT (first nightly after #1264 added the suite).

## Not covered

The full nightly run was not repeated; only this suite.
