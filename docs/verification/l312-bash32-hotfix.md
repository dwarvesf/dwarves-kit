# Verification: l312-bash32-hotfix

Headless bash 3.2 compatibility hotfix for `lib/wrap/wrap-session.sh` and `lib/wrap/report-lint.sh`, plus an always-on `/bin/bash -n` parse guard (`tests/test-bash32-parse.sh`) that runs in the fast PR lane on macOS: no visible UI surface.

## Cause

`lib/wrap/wrap-session.sh` (merged in PR 1257) failed to parse under Apple's stock `/bin/bash` 3.2 (`line 740: syntax error near unexpected token '('`). Under bash 3.2, `parse_comsub` inside `"$( ... )"` tracks quotes before stripping comments: the unmatched apostrophes in `# ... its record's cwd` (line 611, inside `acted="$( ... )"`) and `# ... another user's repo` (line 655, inside `repos_json="$( ... )"`) left a phantom single quote open until line 736's `jq -r '`, which closed it and exposed line 740 as unquoted bash syntax. Running the wrap pipeline under a bash 3.2 PATH shim exposed two more 3.2-only runtime failures: unparenthesized `case` clauses inside `acted="$( ... )"` in `lib/wrap/wrap-session.sh` (lines 617 and 630), and an unguarded empty array expansion `"${built_items[@]}"` under `set -u` in `lib/wrap/report-lint.sh` (line 284). CI missed these because `.github/workflows/test.yml` prepends Homebrew bash 5 to `PATH` on `macos-latest`, so `#!/usr/bin/env bash` never ran under `/bin/bash` 3.2.

## Green runs

### 1. Bash 3.2 parse check over every shipped shell file

```text
Command: bash tests/test-bash32-parse.sh && /bin/bash tests/test-bash32-parse.sh
Exit: 0
Output:
test-bash32-parse: all 272 shipped shell files parsed cleanly under /bin/bash 3.2
test-bash32-parse: all 272 shipped shell files parsed cleanly under /bin/bash 3.2
Verdict: PASS
```

### 2. Output parity on `wrap session --summary` before and after (bash 5 and `/bin/bash` 3.2 shim)

Captured `wrap session --summary --prs acme/widgets#12 --transcript <fixture> <repo>` and direct `_session_summary_text` output on `origin/master` (under bash 5) before editing, then diffed against post-fix output under bash 5 and under `/bin/bash` 3.2 with `bash` shimmed to `/bin/bash` first on `PATH` (timestamps normalized for `generated_at`, `epoch`, and `read_at`).

```text
Command: diff -u before.direct.summary after.direct.bash5.summary && diff -u before.direct.summary after.direct.bash32.summary && diff -u <(norm before.summary) <(norm after.bash5.summary) && diff -u <(norm before.summary) <(norm after.bash32.summary)
Exit: 0
Output:
DIRECT BASH5 DIFF: IDENTICAL (0 diffs)
DIRECT BASH32 DIFF: IDENTICAL (0 diffs)
E2E BASH5 DIFF: IDENTICAL (0 diffs)
E2E BASH32 DIFF: IDENTICAL (0 diffs)
Verdict: PASS
```

### 3. Wrap suites on bash 5 and `/bin/bash` 3.2 (with `PATH` shimmed to `/bin/bash`)

```text
Command: bash tests/test-wrap-session.sh && PATH="$SHIM:$PATH" /bin/bash tests/test-wrap-session.sh && bash tests/test-wrap-report-lint.sh && PATH="$SHIM:$PATH" /bin/bash tests/test-wrap-report-lint.sh
Exit: 0
Output:
test-wrap-session: all 159 passed
test-wrap-session: all 159 passed
test-wrap-report-lint: all 184 passed
test-wrap-report-lint: all 184 passed
Verdict: PASS
```

### 4. Fast PR lane selection on an unrelated diff (`# always:` header)

```text
Command: bash tests/run-all.sh --changed "$base" --list | grep -Fx "tests/test-bash32-parse.sh"
Exit: 0
Output:
docs-only diff selected 19 suites
tests/test-bash32-parse.sh
CONFIRMED: test-bash32-parse.sh runs in fast PR lane on any diff
Verdict: PASS
```

### 5. All 15 suites selected by `tests/run-all.sh --changed origin/master --list`, plus shellcheck, owners, secret-scan, and feature-registry

```text
Command: for s in $(bash tests/run-all.sh --changed origin/master --list); do KIT_CONFIG_OPERATOR=/tmp/no-operator-config bash "$s"; done
Exit: 0
Output:
tests/test-bash32-parse.sh               ok (2s)
tests/test-board-registry-env.sh         ok (0s)
tests/test-board-states.sh               ok (4s)
tests/test-boundary-lint.sh              ok (3s)
tests/test-config-registry.sh            ok (20s)
tests/test-harvest-sweep.sh              ok (20s)
tests/test-kit-contract.sh               ok (4s)
tests/test-meta-hard-claims.sh           ok (3s)
tests/test-no-personal-paths.sh          ok (2s)
tests/test-no-scattered-ids.sh           ok (2s)
tests/test-operator-pin.sh               ok (5s)
tests/test-shared-lookups.sh             ok (2s)
tests/test-wrap-flick.sh                 ok (5s)
tests/test-wrap-report-lint.sh           ok (17s)
tests/test-wrap-session.sh               ok (50s)
SUMMARY: 15/15 passed, 0 failed
Verdict: PASS
```

```text
Command: shellcheck --norc -S warning lib/wrap/wrap-session.sh lib/wrap/report-lint.sh tests/test-bash32-parse.sh && bash scripts/check-owners.sh && bash scripts/secret-scan.sh && bash lib/registry/feature-registry.sh check
Exit: 0
Output:
owners: 14 paths, all have a row
secret-scan: 2317 tracked files, no secret found
feature-registry: docs/reference/FEATURES.md is fresh
Verdict: PASS
```

## Negative control

### 1. Reverting `lib/wrap/wrap-session.sh` to `origin/master` fails `tests/test-bash32-parse.sh`

```text
Command: bash tests/test-bash32-parse.sh
Exit: 1
Output:
FAIL: lib/wrap/wrap-session.sh
  lib/wrap/wrap-session.sh: line 740: syntax error near unexpected token `('
  lib/wrap/wrap-session.sh: line 740: `    "config " + (.config | to_entries | map("\(.key)=\(.value | v)") | join(" ")),'

test-bash32-parse: 1 of 272 shipped shell file(s) failed /bin/bash (3.2) -n:
  - lib/wrap/wrap-session.sh
Verdict: RED, as expected
```

Broke via `bash scripts/negctl.sh "bash tests/test-bash32-parse.sh" "git checkout origin/master -- lib/wrap/wrap-session.sh"` (changed: `lib/wrap/wrap-session.sh`). Restored with `git checkout`; the tree is clean and the test is green again (exit 0).

### 2. Reverting `lib/wrap/report-lint.sh` to `origin/master` fails under `/bin/bash` 3.2

```text
Command: printf '## Wrap: t\n\n✅ **Needs you:** NOTHING (walked: own replies 6)\n\n**Built:** NOTHING: no candidates\n\n**Seam:** NOTHING: no seam configured\n\n**What happened**\n- One fact.\n' | KIT_CONFIG_OPERATOR=/dev/null /bin/bash lib/wrap/report-lint.sh
Exit: 1
Output:
lib/wrap/report-lint.sh: line 392: built_items[@]: unbound variable
Verdict: RED, as expected
```

Broke via `bash scripts/negctl.sh "<command>" "git checkout origin/master -- lib/wrap/report-lint.sh"` (changed: `lib/wrap/report-lint.sh`). Restored with `git checkout`; the tree is clean and the check is green again (exit 0).

## Rollback

Revert the merge commit on `master` (or restore `lib/wrap/wrap-session.sh` and `lib/wrap/report-lint.sh` and remove `tests/test-bash32-parse.sh` and this proof file):

```bash
git revert <merge-sha>
```

No external state, secrets, hooks, gates, or workflow files are modified by this change.
