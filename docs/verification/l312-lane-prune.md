# Verification: l312-lane-prune

Headless shell library fix (`lib/gate/lane-data.sh`, branch `l312-lane-prune`, off `origin/master` `e75b5b2d`): no visible surface.

## Cause and baseline reproduction

In `lib/gate/lane-data.sh` (`lane_effective`), the awk rule matching a `lane-lower` override row checked only `$2 == "GATE" && $3 == "lane-lower" && $4 == "override"`, ignoring the writer tag (`$NF == "via=lane-lower"`). On a run started in a lighter lane under a stricter spec `Lane:` header (for example `START lane=tiny` under `Lane: full`), a hand override (`gate-ledger.sh override <rid> lane-lower "full -> tiny: x"`, tagged `| via=hand`) followed by a plain `start --amend <rid> tiny` (which required no `--lower` because the ledger lane was already `tiny`) lowered the resolved check lane from `full` to `tiny`. Two adjacent parsing bugs sat on the same line: `split($5, p, " -> "); t = p[n]` broke when a sanctioned `--reason` contained `" -> "` and accepted rows with no arrow at all (`n == 1`), and an intervening non-amend row did not clear `pend`.

Baseline red run of `tests/test-lane-lower-via.sh` on unchanged `origin/master` (`e75b5b2d`):

```text
Command: bash tests/test-lane-lower-via.sh
Exit: 1
Output:
=== hand override of lane-lower cannot lower check lane ===
  FAIL override lane-lower (via=hand) + start --amend tiny stays full (got 'tiny', want 'full')
  FAIL override lane-lower with forged trailing via=lane-lower stays full (got 'tiny', want 'full')
=== non-lane-lower writer tags and tag-less rows cannot lower check lane ===
  FAIL lane-lower row with via=hand does not sanction amend (got 'tiny', want 'full')
  FAIL lane-lower row with via=plan does not sanction amend (got 'tiny', want 'full')
  FAIL lane-lower row with via=batch does not sanction amend (got 'tiny', want 'full')
  FAIL lane-lower row with via=inherit does not sanction amend (got 'tiny', want 'full')
  FAIL tag-less lane-lower row reads as hand and does not sanction amend (got 'tiny', want 'full')
=== adjacency and format checks on via=lane-lower rows ===
  FAIL intervening line clears pending lane-lower before START-AMEND (got 'tiny', want 'full')
  FAIL lane-lower row without arrow does not sanction amend (got 'tiny', want 'full')
  PASS lane-lower aimed at tiny does not sanction amend to normal
=== sanctioned start --amend --lower still lowers check lane ===
  PASS start --amend --lower --reason lowers full to tiny
  FAIL reason containing ' -> ' still resolves target lane normal (got 'full', want 'normal')
  PASS reason containing ' | ' still recognizes trailing via=lane-lower
  PASS later non-lower amend after lowering restores stricter header full
=== direct lane_effective source check ===
  FAIL direct lane_effective rejects hand-bypass (got 'tiny', want 'full')
  PASS direct lane_effective accepts sanctioned lowering
---
PASS=5 FAIL=11
Verdict: RED (reproduced on unchanged origin/master)
```

## Fix

1. `lib/gate/lane-data.sh`: require `NF >= 6 && $NF == "via=lane-lower"` on `GATE | lane-lower | override` rows in `lane_effective`, parse the target lane from `p[2]` only when `split($5, p, " -> ")` yields `n >= 2`, clear `pend` on any non-matching intervening line, and remove the unused local variable `applies` in `_lane_resolve_layers` so `shellcheck -S warning` passes.
2. `tests/test-lane-lower-via.sh`: regression suite covering hand overrides, forged trailing `via=lane-lower`, other writer tags (`via=plan`, `via=batch`, `via=inherit`), tag-less legacy rows, intervening rows, arrow-less rows, target mismatch, reasons containing `" -> "` and `" | "`, subsequent non-lower amends, and direct `lane_effective` calls.
3. `docs/reference/FEATURES.md`: regenerated via `bash lib/registry/feature-registry.sh check --fix` to index the new test suite.

## Green runs

### 1. New regression suite on bash 5 and macOS bash 3.2, plus shellcheck

```text
Command: shellcheck -S warning lib/gate/lane-data.sh tests/test-lane-lower-via.sh && bash tests/test-lane-lower-via.sh && /bin/bash tests/test-lane-lower-via.sh
Exit: 0
Output:
=== hand override of lane-lower cannot lower check lane ===
  PASS override lane-lower (via=hand) + start --amend tiny stays full
  PASS override lane-lower with forged trailing via=lane-lower stays full
=== non-lane-lower writer tags and tag-less rows cannot lower check lane ===
  PASS lane-lower row with via=hand does not sanction amend
  PASS lane-lower row with via=plan does not sanction amend
  PASS lane-lower row with via=batch does not sanction amend
  PASS lane-lower row with via=inherit does not sanction amend
  PASS tag-less lane-lower row reads as hand and does not sanction amend
=== adjacency and format checks on via=lane-lower rows ===
  PASS intervening line clears pending lane-lower before START-AMEND
  PASS lane-lower row without arrow does not sanction amend
  PASS lane-lower aimed at tiny does not sanction amend to normal
=== sanctioned start --amend --lower still lowers check lane ===
  PASS start --amend --lower --reason lowers full to tiny
  PASS reason containing ' -> ' still resolves target lane normal
  PASS reason containing ' | ' still recognizes trailing via=lane-lower
  PASS later non-lower amend after lowering restores stricter header full
=== direct lane_effective source check ===
  PASS direct lane_effective rejects hand-bypass
  PASS direct lane_effective accepts sanctioned lowering
---
PASS=16 FAIL=0
Verdict: PASS
```

### 2. Local gate-ledger suites

```text
Command: bash tests/test-gate-ledger-amend.sh && bash tests/test-gate-ledger-override-via.sh && bash tests/test-gate-ledger-check-cache.sh
Exit: 0
Output:
gate-ledger amend: 39/39 passed
passed 20, failed 0
Passed: 48 / 48
All gate-ledger check cache tests passed.
Verdict: PASS
```

### 3. Repo lints, contract checks, and feature registry

```text
Command: bash tests/test-no-personal-paths.sh && bash tests/test-no-scattered-ids.sh && bash tests/test-operator-pin.sh && bash tests/test-kit-contract.sh && bash tests/test-boundary-lint.sh && bash tests/test-mktemp-template-guard.sh && bash tests/test-meta-docs-registry.sh && bash tests/test-meta-hard-claims.sh && bash scripts/secret-scan.sh && bash scripts/check-owners.sh
Exit: 0
Output:
Passed: 3 / 3
test-no-scattered-ids: all 9 passed
operator-pin: 4 passed, 0 failed
=== kit-contract: 33 passed, 0 failed ===
=== 36/36 passed ===
=== 11 passed, 0 failed ===
Passed: 123 / 123
Passed: 25 / 25
secret-scan: 2317 tracked files, no secret found
owners: 14 paths, all have a row
Verdict: PASS
```

## Negative control

### 1. Drop writer-tag check (`NF >= 6 && $NF == "via=lane-lower"`)

```text
Command: bash scripts/negctl.sh "bash tests/test-lane-lower-via.sh" "perl -i -pe 's/ && NF >= 6 && \\\$NF == \"via=lane-lower\"//' lib/gate/lane-data.sh"
Exit: 0
Output:
Command: bash tests/test-lane-lower-via.sh
Exit: 1
Output:
  FAIL tag-less lane-lower row reads as hand and does not sanction amend (got 'tiny', want 'full')
...
  FAIL direct lane_effective rejects hand-bypass (got 'tiny', want 'full')
  PASS direct lane_effective accepts sanctioned lowering
---
PASS=8 FAIL=8
Verdict: RED, as expected
```

Restored automatically by `scripts/negctl.sh` via `git checkout`; tree clean and post-restore check exited `0`.

### 2. Revert target arrow index (`p[2]` back to `p[n]`)

```text
Command: bash scripts/negctl.sh "bash tests/test-lane-lower-via.sh" "perl -i -pe 's/t = p\[2\]/t = p[n]/' lib/gate/lane-data.sh"
Exit: 0
Output:
Command: bash tests/test-lane-lower-via.sh
Exit: 1
Output:
  PASS start --amend --lower --reason lowers full to tiny
  FAIL reason containing ' -> ' still resolves target lane normal (got 'full', want 'normal')
  PASS reason containing ' | ' still recognizes trailing via=lane-lower
  PASS later non-lower amend after lowering restores stricter header full
---
PASS=15 FAIL=1
Verdict: RED, as expected
```

Restored automatically by `scripts/negctl.sh` via `git checkout`; tree clean and post-restore check exited `0`.

### 3. Remove intervening-line pending clear (`{ pend = "" }`)

```text
Command: bash scripts/negctl.sh "bash tests/test-lane-lower-via.sh" "perl -i -pe 's/\{ pend = \"\" \}//' lib/gate/lane-data.sh"
Exit: 0
Output:
Command: bash tests/test-lane-lower-via.sh
Exit: 1
Output:
  FAIL intervening line clears pending lane-lower before START-AMEND (got 'tiny', want 'full')
  PASS lane-lower row without arrow does not sanction amend
  PASS lane-lower aimed at tiny does not sanction amend to normal
---
PASS=15 FAIL=1
Verdict: RED, as expected
```

Restored automatically by `scripts/negctl.sh` via `git checkout`; tree clean and post-restore check exited `0`.

## Not proven locally

- `tests/test-lane-effective.sh` and `tests/test-lanes-data.sh` run on CI only (local push-pattern suites are deferred to GitHub Actions macOS + Ubuntu).

## Rollback

Revert the branch commits to restore `lib/gate/lane-data.sh`, `tests/test-lane-lower-via.sh`, and `docs/reference/FEATURES.md` to `e75b5b2d`:

```bash
git revert --no-edit <merge-sha>
```

No ledger file format or on-disk state changes; `gate-ledger.sh start --amend --lower` already emits `| via=lane-lower`.
