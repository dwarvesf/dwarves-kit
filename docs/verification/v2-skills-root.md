# Verification: v2-skills-root

Moves the 14 kit skills to `.agents/skills/<name>/SKILL.md` with a committed relative symlink `skills -> .agents/skills` (mode `120000`), adds `"skills": "./skills/"` to `.codex-plugin/plugin.json`, updates `install.sh` to symlink skills into `~/.claude/skills` and `~/.agents/skills` (and only `~/.agents/skills` in plugin compat mode) with ownership checks, and updates skill-path consumers (`bin/test-affected`, `lib/lint/scattered-ids.sh`, `lib/registry/feature-registry.sh`, `tests/test-clean-room.sh`, `tests/test-meta-hard-claims.sh`).

## Green run
```
Command: nice bash tests/test-skills-root.sh
Exit: 0
Output:
  PASS  --uninstall removes all 14 links from both roots and keeps decoy other -> /tmp
  PASS  --uninstall leaves a skill-named link pointing outside KIT_DIR untouched
  PASS  install keeps a foreign skill folder
  PASS  compat mode links all 14 ~/.agents/skills and creates no ~/.claude/skills
  PASS  compat mode warns and keeps foreign folder and foreign link under ~/.agents/skills

test-skills-root.sh: 13 passed, 0 failed
Verdict: PASS

Command: nice bash tests/test-meta.sh
Exit: 0
Output:
=== HARD marks in live docs name a registry rule ===
  PASS the scan reached the live docs (174 files, 20 HARD mentions)
  PASS every HARD mark names a registry rule (a HARD with no code behind it must say warns or advisory)
  PASS NC: a HARD mark naming no rule (spec-drift-guard) is flagged
  PASS NC: only the two unnamed marks are flagged; ship-gate and the legend pass
  PASS spec-drift-guard never exits 2 (it warns)

=== Results ===
Passed: 25 / 25
All hard-claim tests passed.

=== Results ===
Passed: 943 / 943
All meta tests passed.
Verdict: PASS

Command: nice bash tests/test-install-modules.sh
Exit: 0
Output:
  PASS  '--uninstall-x' writes nothing under HOME
  PASS  'stray' exits 64
  PASS  'stray' prints usage to stderr
  PASS  'stray' writes nothing under HOME

== 67 passed, 0 failed ==
Verdict: PASS

Command: bash lib/registry/feature-registry.sh check
Exit: 0
Output:
feature-registry: docs/reference/FEATURES.md is fresh
Verdict: PASS

Command: T="$(mktemp -d)"; mkdir -p "$T/.claude/plugins"; printf '%s\n' '{"version":2,"plugins":{"kit@dwarves-marketplace":[{"scope":"user"}]}}' >| "$T/.claude/plugins/installed_plugins.json"; HOME="$T" CLAUDE_DIR="$T/.claude" bash install.sh >| "$T/run1.log" 2>&1; COUNT="$(find "$T/.agents/skills" -mindepth 1 -maxdepth 1 -type l | wc -l | tr -d ' ')"; CLAUDE_EXISTS="$([ -e "$T/.claude/skills" ] && echo yes || echo no)"; echo "compat-mode links: $COUNT, claude_skills_exists: $CLAUDE_EXISTS"; rm -rf "$T"
Exit: 0
Output:
compat-mode links: 14, claude_skills_exists: no
Verdict: PASS
```

## Negative control
In the same plugin compat-mode scratch HOME, replacing one kit skill link with a foreign real folder (`stats/SKILL.md`) and another with a foreign symlink (`observe -> /tmp`) causes `install.sh` to warn and leave both untouched without touching `~/.claude/skills`.
```
Command: T="$(mktemp -d)"; mkdir -p "$T/.claude/plugins"; printf '%s\n' '{"version":2,"plugins":{"kit@dwarves-marketplace":[{"scope":"user"}]}}' >| "$T/.claude/plugins/installed_plugins.json"; HOME="$T" CLAUDE_DIR="$T/.claude" bash install.sh >/dev/null 2>&1; rm -f "$T/.agents/skills/stats" "$T/.agents/skills/observe"; mkdir -p "$T/.agents/skills/stats"; printf 'foreign\n' >| "$T/.agents/skills/stats/SKILL.md"; ln -s /tmp "$T/.agents/skills/observe"; HOME="$T" CLAUDE_DIR="$T/.claude" bash install.sh >| "$T/run2.log" 2>&1; echo "foreign folder kept: $(cat "$T/.agents/skills/stats/SKILL.md")"; echo "foreign link kept: $(readlink "$T/.agents/skills/observe")"; grep -E '^\[warn\]' "$T/run2.log" | sed "s|$T|\$HOME|g"; rm -rf "$T"
Exit: 0
Output:
foreign folder kept: foreign
foreign link kept: /tmp
[warn] $HOME/.agents/skills/observe links elsewhere; left as is
[warn] $HOME/.agents/skills/stats is not the kit's; left as is
Verdict: PASS (both foreign entries preserved with warnings)
```

## Rollback
Revert the merge commit, then run `install.sh` on each host to restore the copied skills.

## Not proven
- `tests/test-clean-room.sh`: not run locally (refused by local `branch-guard` because the script runs `git push` internally); runs in the final CI.
- `tests/test-registry-freshness-guard.sh`: not run locally (refused by local `branch-guard` because the script runs `git push` internally); runs in the final CI.
- Live Claude plugin skill loading through the `skills` symlink (proof step 5, verified by the lead).
