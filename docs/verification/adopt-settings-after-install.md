# Verification: adopt-settings-after-install

Fixes out-of-place `install.sh` omitting root `settings.json`, which caused the installed `lib/adopt.sh` to silently skip wiring `<repo>/.claude/settings.json`. Also preserves in-place (symlinked checkout and plugin) installs, adds a loud stderr warning when `settings.json` truly cannot be found on a non-plugin machine, and cleans up kit-deployed `settings.json` copies/symlinks on `--uninstall`.

Surface: headless CLI/installer scripts, no visible UI surface.

## Green runs

```text
Command: bash tests/test-adopt.sh
Exit: 0
Output:
ok - out-of-place install.sh copies root settings.json into the install
ok - installed adopt.sh after out-of-place install.sh writes .claude/settings.json with enabled core modules' hooks
ok - installed adopt.sh --with cosmetic wires the opted-in module's hooks into .claude/settings.json
ok - missing kit settings.json: adopt.sh warns loudly instead of skipping silently
ok - install.sh --uninstall removes the copied settings.json template
ok - in-place symlink checkout install keeps settings.json intact and wires project .claude/settings.json
ok - plugin compat install symlinks settings.json and leaves project settings.json alone without warning
ok - in-place plugin cache install leaves project settings.json alone without warning
---
PASS=88 FAIL=0
Verdict: PASS
```

```text
Command: bash tests/test-install-modules.sh
Exit: 0
Output:
  PASS  'stray' exits 64
  PASS  'stray' prints usage to stderr
  PASS  'stray' writes nothing under HOME

== 67 passed, 0 failed ==
Verdict: PASS
```

```text
Command: META_JOBS=2 bash tests/test-meta.sh
Exit: 0
Output:
=== Results ===
Passed: 25 / 25
All hard-claim tests passed.

=== Results ===
Passed: 943 / 943
All meta tests passed.
Verdict: PASS
```

```text
Command: bash -c 'for s in tests/test-install-compat.sh tests/test-install-self-symlink.sh tests/test-install-contract.sh tests/test-install-lib-copy.sh tests/test-clean-room.sh; do bash "$s" || exit 1; done'
Exit: 0
Output:
PASS: install compat
PASS: install self-symlink guard
PASS=4 FAIL=0
PASS: install lib copy skips build output
clean-room: 75 passed, 0 failed
Verdict: PASS
```

## Negative control (negctl)

Ran `bash lib/gate/negctl.sh "$PWD" "bash tests/test-adopt.sh" "git checkout HEAD~1 -- install.sh lib/adopt.sh"` on the committed fix (`c4868698`). Temporary paths below are redacted to `<tmp>`.

```text
Command: bash tests/test-adopt.sh
Exit: 0 (green before mutation)
Output:
  ok - missing kit settings.json: adopt.sh warns loudly instead of skipping silently
  ok - install.sh --uninstall removes the copied settings.json template
  ok - in-place symlink checkout install keeps settings.json intact and wires project .claude/settings.json
  ok - plugin compat install symlinks settings.json and leaves project settings.json alone without warning
  ok - in-place plugin cache install leaves project settings.json alone without warning
  ---
  PASS=88 FAIL=0

Mutation: git checkout HEAD~1 -- install.sh lib/adopt.sh
Changed: install.sh, lib/adopt.sh
Exit: 1 (under mutation, RED expected)
Output:
  NOT ok - out-of-place install.sh did not copy settings.json into <tmp>/.claude/dwarves-kit/settings.json
  NOT ok - installed adopt.sh after out-of-place install.sh did not wire .claude/settings.json (exists=no, hooks=[])
  NOT ok - installed adopt.sh --with cosmetic did not wire cosmetic hooks (hooks=[])
  NOT ok - missing kit settings.json: adopt.sh stayed silent or failed (rc=0, out=[adopt: <tmp> (updated)])
  NOT ok - install.sh --uninstall left settings.json behind in <tmp>/.claude/dwarves-kit/
  NOT ok - in-place symlink checkout install failed (hooks=[])
  NOT ok - plugin compat install misbehaved (link=no, out=[adopt: <tmp> (updated)])
  ok - in-place plugin cache install leaves project settings.json alone without warning
  ---
  PASS=81 FAIL=7
Verdict: RED, as expected (7 assertions fail on the pre-fix install.sh and lib/adopt.sh)

Restore: git checkout HEAD -- install.sh lib/adopt.sh
Exit: 0 (green after restore)
Output:
  PASS=88 FAIL=0
Verdict: PASS
```

## Rollback

Revert the fix commit (`git revert c4868698`). No external state, schema, or live user config is migrated; any already-installed `$CLAUDE_DIR/dwarves-kit/settings.json` copy or symlink can be removed directly or left inert, and `install.sh --uninstall` removes it cleanly.

## Not proven

- The full `tests/run-all.sh --all` matrix (all 330+ suites across macOS and Linux CI) was not run locally; verification covered `test-adopt.sh`, `test-install-modules.sh`, `test-meta.sh`, `test-install-compat.sh`, `test-install-self-symlink.sh`, `test-install-contract.sh`, `test-install-lib-copy.sh`, and `test-clean-room.sh` on macOS.
