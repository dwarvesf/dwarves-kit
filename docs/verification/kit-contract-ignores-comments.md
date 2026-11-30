# Verification: kit-contract-ignores-comments

Contract check C2 in `tests/test-kit-contract.sh` now uses an `LC_ALL=C` pipeline (`grep -rhIF`, whole-line comment drop, blank-plus-`#` trailing strip, escaped whole-token `grep -E`) inside `c2_wired` and runs the real scan loop through `c2_unwired`, verified by planted loop, boundary, literal-dot, and UTF-8/C locale self-tests.

## Green run
```
Command: env HOME="$SBX/home" XDG_CONFIG_HOME="$SBX/cfg" XDG_STATE_HOME="$SBX/state" XDG_CACHE_HOME="$SBX/cache" XDG_DATA_HOME="$SBX/data" GIT_CONFIG_GLOBAL="$SBX/gitconfig" GIT_CONFIG_NOSYSTEM=1 CHROME=/nonexistent /bin/bash tests/test-kit-contract.sh
Exit: 0
Output:
== C2 wiring: every module executable is reachable from an operator surface ==
  PASS no module executable is unreachable from bin/ or a dispatcher
  PASS every EXEMPT executable is really dispatched (no laundering)
...
  PASS C2 would catch an unwired module executable
  PASS C2 loop catches comment-only exe
  PASS C2 rejects c2-whole
  PASS C2 rejects c2-trail
  PASS C2 rejects c2-pre
  PASS C2 rejects c2-post
  PASS C2 rejects c2-dir
  PASS C2 rejects c2.dot
  PASS C2 accepts real call under UTF-8 and C
...
=== kit-contract: 33 passed, 0 failed ===
Verdict: PASS on /bin/bash 3.2.57
```

```
Command: env HOME="$SBX/home" XDG_CONFIG_HOME="$SBX/cfg" XDG_STATE_HOME="$SBX/state" XDG_CACHE_HOME="$SBX/cache" XDG_DATA_HOME="$SBX/data" GIT_CONFIG_GLOBAL="$SBX/gitconfig" GIT_CONFIG_NOSYSTEM=1 CHROME=/nonexistent /opt/homebrew/bin/bash tests/test-kit-contract.sh
Exit: 0
Output:
  PASS C2 would catch an unwired module executable
  PASS C2 loop catches comment-only exe
  PASS C2 rejects c2-whole
  PASS C2 rejects c2-trail
  PASS C2 rejects c2-pre
  PASS C2 rejects c2-post
  PASS C2 rejects c2-dir
  PASS C2 rejects c2.dot
  PASS C2 accepts real call under UTF-8 and C
...
=== kit-contract: 33 passed, 0 failed ===
Verdict: PASS on /opt/homebrew/bin/bash 5.3.20
```

## Tree parity (all 14 executables)
Each executable under `lib/*/bin/*` yields the same `c2_wired` result under the old plain grep, the prior scanner, and the `LC_ALL=C` pipeline:

| Executable | c2_wired | Loop status |
|---|---|---|
| `lib/board/bin/add-backlog` | wired | exempt |
| `lib/board/bin/board-normalize` | wired | checked |
| `lib/plugin-check/bin/plugin-check` | wired | checked |
| `lib/proof-capture/bin/proof-capture` | wired | checked |
| `lib/session/audit/bin/session-audit` | wired | exempt |
| `lib/session/intel/bin/session-intel` | wired | exempt |
| `lib/session/observe/bin/session-observe` | wired | exempt |
| `lib/session/observe/bin/session-report` | wired | exempt |
| `lib/session/observe/bin/session-semantic` | wired | exempt |
| `lib/session/recall/bin/session-recall` | wired | exempt |
| `lib/skill-curator/bin/cc-improve` | unwired | deprecated-shim |
| `lib/skill-curator/bin/skill-improve` | wired | checked |
| `lib/skill-curator/bin/skill-review` | wired | checked |
| `lib/worktree-provision/bin/worktree-provision` | wired | checked |

## Negative control
Run in isolated scratch clones of this branch inside the sandbox (working tree untouched and remains GREEN):

1. Revert only the `c2_wired` fix commit (restoring the awk scanner):
```
Command: env HOME="$SBX/home" XDG_CONFIG_HOME="$SBX/cfg" XDG_STATE_HOME="$SBX/state" XDG_CACHE_HOME="$SBX/cache" XDG_DATA_HOME="$SBX/data" GIT_CONFIG_GLOBAL="$SBX/gitconfig" GIT_CONFIG_NOSYSTEM=1 CHROME=/nonexistent /bin/bash "$SBX/nc1/tests/test-kit-contract.sh"
Exit: 1
Output:
awk: towc: multibyte conversion failure on: ''
  FAIL C2 rejected real call
=== kit-contract: 32 passed, 1 failed ===
Verdict: RED
```

2. Replace `c2_wired` inside `c2_unwired` with plain `grep -rqF`:
```
Command: env HOME="$SBX/home" XDG_CONFIG_HOME="$SBX/cfg" XDG_STATE_HOME="$SBX/state" XDG_CACHE_HOME="$SBX/cache" XDG_DATA_HOME="$SBX/data" GIT_CONFIG_GLOBAL="$SBX/gitconfig" GIT_CONFIG_NOSYSTEM=1 CHROME=/nonexistent /bin/bash "$SBX/nc2/tests/test-kit-contract.sh"
Exit: 1
Output:
  FAIL C2 loop missed comment-only exe
=== kit-contract: 32 passed, 1 failed ===
Verdict: RED
```

3. Drop the character-before-name boundary check from `c2_wired`:
```
Command: env HOME="$SBX/home" XDG_CONFIG_HOME="$SBX/cfg" XDG_STATE_HOME="$SBX/state" XDG_CACHE_HOME="$SBX/cache" XDG_DATA_HOME="$SBX/data" GIT_CONFIG_GLOBAL="$SBX/gitconfig" GIT_CONFIG_NOSYSTEM=1 CHROME=/nonexistent /bin/bash "$SBX/nc3/tests/test-kit-contract.sh"
Exit: 1
Output:
  FAIL C2 accepted c2-pre
=== kit-contract: 32 passed, 1 failed ===
Verdict: RED
```

4. Drop the character-after-name boundary check from `c2_wired`:
```
Command: env HOME="$SBX/home" XDG_CONFIG_HOME="$SBX/cfg" XDG_STATE_HOME="$SBX/state" XDG_CACHE_HOME="$SBX/cache" XDG_DATA_HOME="$SBX/data" GIT_CONFIG_GLOBAL="$SBX/gitconfig" GIT_CONFIG_NOSYSTEM=1 CHROME=/nonexistent /bin/bash "$SBX/nc4/tests/test-kit-contract.sh"
Exit: 1
Output:
  FAIL C2 accepted c2-post
  FAIL C2 accepted c2-dir
=== kit-contract: 31 passed, 2 failed ===
Verdict: RED
```

## Not proven
- Only `tests/test-kit-contract.sh` was run (single-suite scope; no other suites or CI runners).
- Tested locally on macOS (`/bin/bash` 3.2.57, `/opt/homebrew/bin/bash` 5.3.20, BSD `grep` and `sed`); Linux / Ubuntu CI was not run locally.
