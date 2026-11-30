# Verification: kit-contract-ignores-comments

Contract check C2 in `tests/test-kit-contract.sh` now requires an executable name to appear in non-comment code as a whole token (not inside a whole-line comment, not after `#` outside quotes, and not as a substring of a longer identifier), with four planted self-tests pinning those guarantees.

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
  PASS C2 flags exe named only in a whole-line comment
  PASS C2 flags exe named only in a trailing comment
  PASS C2 flags exe named only as tail of longer name
  PASS C2 accepts exe that is really called
...
=== kit-contract: 29 passed, 0 failed ===
Verdict: PASS on /bin/bash 3.2.57
```

```
Command: env HOME="$SBX/home" XDG_CONFIG_HOME="$SBX/cfg" XDG_STATE_HOME="$SBX/state" XDG_CACHE_HOME="$SBX/cache" XDG_DATA_HOME="$SBX/data" GIT_CONFIG_GLOBAL="$SBX/gitconfig" GIT_CONFIG_NOSYSTEM=1 CHROME=/nonexistent /opt/homebrew/bin/bash tests/test-kit-contract.sh
Exit: 0
Output:
  PASS C2 would catch an unwired module executable
  PASS C2 flags exe named only in a whole-line comment
  PASS C2 flags exe named only in a trailing comment
  PASS C2 flags exe named only as tail of longer name
  PASS C2 accepts exe that is really called
...
=== kit-contract: 29 passed, 0 failed ===
Verdict: PASS on /opt/homebrew/bin/bash 5.3.20
```

## Negative control
In a scratch clone of the branch, only the fix commit was reverted (`git revert --no-commit HEAD`), restoring the plain fixed-string check while keeping the planted self-tests.
```
Command: env HOME="$SBX/home" XDG_CONFIG_HOME="$SBX/cfg" XDG_STATE_HOME="$SBX/state" XDG_CACHE_HOME="$SBX/cache" XDG_DATA_HOME="$SBX/data" GIT_CONFIG_GLOBAL="$SBX/gitconfig" GIT_CONFIG_NOSYSTEM=1 CHROME=/nonexistent /bin/bash "$SBX/repo/tests/test-kit-contract.sh"
Exit: 1
Output:
  PASS C2 would catch an unwired module executable
  FAIL C2 missed whole-line comment
  FAIL C2 missed trailing comment
  FAIL C2 missed tail-of-name
  PASS C2 accepts exe that is really called
...
=== kit-contract: 26 passed, 3 failed ===
Verdict: RED when only the fix is removed (working tree untouched and remains GREEN)
```

## Not proven
- Only `tests/test-kit-contract.sh` was run (single-suite scope; no other suites or CI runners).
- Multi-line shell constructs such as heredocs or multi-line quoted strings are not parsed line-across-line; the check evaluates each line independently.
- Tested locally on macOS (`/bin/bash` 3.2.57, `/opt/homebrew/bin/bash` 5.3.20, BSD `grep` and `awk`); Linux / Ubuntu 26.04 `uutils` and multibyte `awk` were not run locally.
