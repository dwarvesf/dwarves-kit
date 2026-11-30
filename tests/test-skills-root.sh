#!/usr/bin/env bash
# test-skills-root.sh: check single skills root under .agents/skills with committed
# relative link at skills, codex plugin manifest entry, and symlink install/uninstall.
set -uo pipefail

KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$KIT_DIR" || exit 1

PASS=0; FAIL=0
ok()  { PASS=$((PASS + 1)); printf '  PASS  %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; }

T="$(mktemp -d "${TMPDIR:-/tmp}/skills-root.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT

# 1. Single real folder + relative symlink
[ -d .agents/skills ] && [ -L skills ] && [ "$(readlink skills)" = .agents/skills ] \
  && ok "skills is a relative symlink to .agents/skills" \
  || bad "skills is a relative symlink to .agents/skills"

# 2. Git index records skills as symlink mode 120000
MODE="$(git ls-files -s skills | awk '{print $1}')"
[ "$MODE" = "120000" ] && ok "git ls-files -s skills shows mode 120000" \
  || bad "git ls-files -s skills shows mode 120000 (got: ${MODE:-none})"

# 3. The skill list comes from the tracked tree, so no master ref is needed (a PR checkout has none)
MASTER_SKILLS="$(git ls-files '.agents/skills/*/SKILL.md' | awk -F/ '{print $3}' | sort -u)"
MASTER_COUNT="$(printf '%s\n' "$MASTER_SKILLS" | grep -c .)"
CURR_SKILLS="$(find .agents/skills -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sed 's|^\.agents/skills/||' | sort)"
[ "$MASTER_COUNT" -ge 14 ] && [ "$CURR_SKILLS" = "$MASTER_SKILLS" ] \
  && ok ".agents/skills holds at least 14 tracked skills, each with SKILL.md" \
  || bad ".agents/skills holds at least 14 tracked skills (tracked=$MASTER_COUNT)"

# 4. No second real copy in the repo
FOUND="$(find . -name SKILL.md -not -path './.git/*' | sort)"
DUP_FAIL=""
for s in $MASTER_SKILLS; do
  c="$(printf '%s\n' "$FOUND" | grep -c "/$s/SKILL\.md$" || true)"
  p="$(printf '%s\n' "$FOUND" | grep -x "\./\.agents/skills/$s/SKILL\.md" || true)"
  [ "$c" -eq 1 ] && [ -n "$p" ] || DUP_FAIL="$DUP_FAIL $s($c)"
done
SKILLS_HITS="$(printf '%s\n' "$FOUND" | grep -c '^\./skills/' || true)"
[ -z "$DUP_FAIL" ] && [ "$SKILLS_HITS" -eq 0 ] \
  && ok "find lists each of the 14 skills once under .agents/skills and none under skills/" \
  || bad "find lists each of the 14 skills once under .agents/skills (bad:$DUP_FAIL skills_hits=$SKILLS_HITS)"

# 5. Codex plugin manifest points to ./skills/
CODEX_SKILLS="$(jq -r '.skills // empty' .codex-plugin/plugin.json)"
[ "$CODEX_SKILLS" = "./skills/" ] && ok "jq -r .skills .codex-plugin/plugin.json prints ./skills/" \
  || bad "jq -r .skills .codex-plugin/plugin.json prints ./skills/ (got: ${CODEX_SKILLS:-empty})"

# 6. Temp HOME install (including old-install real-dir migration), idempotent re-run, safe uninstall
FIRST_SKILL="$(printf '%s\n' "$MASTER_SKILLS" | head -n 1)"
mkdir -p "$T/.claude/skills/$FIRST_SKILL"
printf 'old copy\n' > "$T/.claude/skills/$FIRST_SKILL/SKILL.md"

HOME="$T" CLAUDE_DIR="$T/.claude" bash "$KIT_DIR/install.sh" > "$T/install1.log" 2>&1
RC1=$?
[ "$RC1" -eq 0 ] && ok "install.sh exits 0 in temp HOME" || bad "install.sh exits 0 in temp HOME (exit $RC1)"

LINK_BAD=""
for s in $MASTER_SKILLS; do
  EXP="$(cd -P "$KIT_DIR/.agents/skills/$s" 2>/dev/null && pwd)"
  for base in "$T/.claude/skills" "$T/.agents/skills"; do
    dst="$base/$s"
    [ -L "$dst" ] && [ "$(cd -P "$dst" 2>/dev/null && pwd)" = "$EXP" ] || LINK_BAD="$LINK_BAD $dst"
  done
done
[ -z "$LINK_BAD" ] && ok "all 14 skills linked under .claude/skills and .agents/skills into KIT_DIR/.agents/skills" \
  || bad "all 14 skills linked under .claude/skills and .agents/skills (bad:$LINK_BAD)"

snap_links() {
  for base in "$T/.claude/skills" "$T/.agents/skills"; do
    for s in $MASTER_SKILLS; do printf '%s -> %s\n' "$base/$s" "$(readlink "$base/$s" 2>/dev/null)"; done
  done
}
SNAP1="$(snap_links)"
HOME="$T" CLAUDE_DIR="$T/.claude" bash "$KIT_DIR/install.sh" > "$T/install2.log" 2>&1
RC2=$?
SNAP2="$(snap_links)"
NESTED="$(find "$KIT_DIR/.agents/skills" -type l 2>/dev/null)"
[ "$RC2" -eq 0 ] && [ -z "$LINK_BAD" ] && [ "$SNAP1" = "$SNAP2" ] && [ -z "$NESTED" ] \
  && ok "second install.sh run changes nothing and creates no nested symlinks" \
  || bad "second install.sh run changes nothing (rc=$RC2 nested=${NESTED:-none})"

# Negative controls: decoy link + skill-named link pointing outside KIT_DIR
mkdir -p "$T/.agents/skills"
ln -s /tmp "$T/.agents/skills/other"
HOME="$T" CLAUDE_DIR="$T/.claude" bash "$KIT_DIR/install.sh" --uninstall > "$T/uninstall1.log" 2>&1
RC3=$?
LEFT=""
for s in $MASTER_SKILLS; do
  for base in "$T/.claude/skills" "$T/.agents/skills"; do
    { [ -e "$base/$s" ] || [ -L "$base/$s" ]; } && LEFT="$LEFT $base/$s"
  done
done
[ "$RC3" -eq 0 ] && [ -z "$LEFT" ] && [ -L "$T/.agents/skills/other" ] && [ "$(readlink "$T/.agents/skills/other")" = "/tmp" ] \
  && ok "--uninstall removes all 14 links from both roots and keeps decoy other -> /tmp" \
  || bad "--uninstall removes all 14 links and keeps decoy (rc=$RC3 left=${LEFT:-none})"

ln -s /tmp "$T/.agents/skills/$FIRST_SKILL"
HOME="$T" CLAUDE_DIR="$T/.claude" bash "$KIT_DIR/install.sh" --uninstall > "$T/uninstall2.log" 2>&1
[ -L "$T/.agents/skills/$FIRST_SKILL" ] && [ "$(readlink "$T/.agents/skills/$FIRST_SKILL")" = "/tmp" ] \
  && ok "--uninstall leaves a skill-named link pointing outside KIT_DIR untouched" \
  || bad "--uninstall leaves a skill-named link pointing outside KIT_DIR untouched"

# A folder the kit did not write survives install (old installs never wrote ~/.agents/skills)
unlink "$T/.agents/skills/$FIRST_SKILL"
mkdir -p "$T/.agents/skills/$FIRST_SKILL"; printf 'mine\n' > "$T/.agents/skills/$FIRST_SKILL/SKILL.md"
HOME="$T" CLAUDE_DIR="$T/.claude" bash "$KIT_DIR/install.sh" > "$T/install3.log" 2>&1
[ "$(cat "$T/.agents/skills/$FIRST_SKILL/SKILL.md" 2>/dev/null)" = "mine" ] && ok "install keeps a foreign skill folder" \
  || bad "install keeps a foreign skill folder"

# 7. Plugin compat mode: links all 14 under ~/.agents/skills, none under ~/.claude/skills, keeps foreign items
P="$T/plugin-home"
mkdir -p "$P/.claude/plugins"
printf '%s\n' '{"version":2,"plugins":{"kit@dwarves-marketplace":[{"scope":"user"}]}}' > "$P/.claude/plugins/installed_plugins.json"
HOME="$P" CLAUDE_DIR="$P/.claude" bash "$KIT_DIR/install.sh" > "$T/compat1.log" 2>&1
RC_C1=$?
COMPAT_BAD=""
for s in $MASTER_SKILLS; do
  EXP="$(cd -P "$KIT_DIR/.agents/skills/$s" 2>/dev/null && pwd)"
  dst="$P/.agents/skills/$s"
  [ -L "$dst" ] && [ "$(cd -P "$dst" 2>/dev/null && pwd)" = "$EXP" ] || COMPAT_BAD="$COMPAT_BAD $dst"
done
if [ "$RC_C1" -eq 0 ] && grep -q 'COMPAT-ONLY' "$T/compat1.log" && [ -z "$COMPAT_BAD" ] && [ ! -e "$P/.claude/skills" ]; then
  ok "compat mode links all 14 ~/.agents/skills and creates no ~/.claude/skills"
else
  bad "compat mode links all 14 ~/.agents/skills and no ~/.claude/skills (rc=$RC_C1 bad:${COMPAT_BAD:-none})"
fi

# Negative control for compat mode: foreign folder and foreign link under ~/.agents/skills are untouched
SECOND_SKILL="$(printf '%s\n' "$MASTER_SKILLS" | sed -n 2p)"
rm -rf "$P/.agents/skills/$FIRST_SKILL" "$P/.agents/skills/$SECOND_SKILL"
mkdir -p "$P/.agents/skills/$FIRST_SKILL"; printf 'foreign\n' > "$P/.agents/skills/$FIRST_SKILL/SKILL.md"
ln -s /tmp "$P/.agents/skills/$SECOND_SKILL"
HOME="$P" CLAUDE_DIR="$P/.claude" bash "$KIT_DIR/install.sh" > "$T/compat2.log" 2>&1
if [ "$(cat "$P/.agents/skills/$FIRST_SKILL/SKILL.md" 2>/dev/null)" = "foreign" ] \
   && [ -L "$P/.agents/skills/$SECOND_SKILL" ] && [ "$(readlink "$P/.agents/skills/$SECOND_SKILL")" = "/tmp" ] \
   && grep -q '\[warn\].*is not the kit' "$T/compat2.log" \
   && grep -q '\[warn\].*links elsewhere' "$T/compat2.log" \
   && [ ! -e "$P/.claude/skills" ]; then
  ok "compat mode warns and keeps foreign folder and foreign link under ~/.agents/skills"
else
  bad "compat mode warns and keeps foreign folder and foreign link under ~/.agents/skills"
fi

printf '\ntest-skills-root.sh: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
