#!/usr/bin/env bash
# test-install-fixes.sh -- regression tests for install.sh fixes and trims:
#   1. In-place --uninstall keeps checkout hooks and kit.toml, removing only outside artifacts.
#   2. --force-both after a plugin-compat install exits 0 (empty commands/ and agents/ under pipefail).
#   3. kit.toml keeps its original mode on fresh install and update (never drops to 0600 via mktemp).
#   4. Out-of-place installs skip lib/*/tests and lib/*/*/tests.
#   5. Out-of-place installs copy only impl-playbooks referenced by agents, commands, hooks, or lib.
set -euo pipefail

KIT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
PASS=0
FAIL=0

ok()  { PASS=$((PASS + 1)); printf '  PASS  %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; }

file_mode() {
  stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1" 2>/dev/null
}

SB="$(mktemp -d "${TMPDIR:-/tmp}/kit-install-fixes.XXXXXX")" || exit 1
trap 'rm -rf "$SB"' EXIT

# Helper: build a self-contained minimal checkout fixture under $1.
make_checkout_fixture() {
  local dir="$1"
  mkdir -p "$dir/hooks" "$dir/lib/config" "$dir/lib/telemetry" "$dir/bin" \
    "$dir/docs/impl-playbook" "$dir/commands" "$dir/agents" \
    "$dir/.agents/skills/demo" "$dir/output-styles" \
    "$dir/lib/demo/tests" "$dir/lib/demo/sub/tests"
  cp "$KIT_DIR/install.sh" "$dir/install.sh"
  cp "$KIT_DIR/kit.toml" "$dir/kit.toml"
  cp "$KIT_DIR/settings.json" "$dir/settings.json"
  cp "$KIT_DIR/AGENTS.md" "$dir/AGENTS.md"
  cp "$KIT_DIR/WORKFLOW.md" "$dir/WORKFLOW.md"
  cp "$KIT_DIR/docs/WORKFLOW.md" "$dir/docs/WORKFLOW.md"
  cp "$KIT_DIR/VERSION" "$dir/VERSION"
  cp "$KIT_DIR/docs/impl-playbook/security.md" "$dir/docs/impl-playbook/security.md"
  cp "$KIT_DIR/lib/config/modules.sh" "$KIT_DIR/lib/config/modules.tsv" "$KIT_DIR/lib/config/kit-config.sh" "$dir/lib/config/"
  cp "$KIT_DIR/lib/onboard-detect.sh" "$dir/lib/onboard-detect.sh"
  cp "$KIT_DIR/lib/telemetry/kit-migrate.sh" "$dir/lib/telemetry/kit-migrate.sh"
  cp "$KIT_DIR/hooks/safety-gate.sh" "$dir/hooks/safety-gate.sh"
  printf '# helper py\n' > "$dir/hooks/helper.py"
  printf '{"ok":true}\n' > "$dir/hooks/rules.json"
  printf '#!/usr/bin/env bash\n' > "$dir/bin/config"
  chmod +x "$dir/bin/config"
  printf 'command\n' > "$dir/commands/demo.md"
  printf 'agent\n' > "$dir/agents/demo.md"
  printf 'skill\n' > "$dir/.agents/skills/demo/SKILL.md"
  printf 'style\n' > "$dir/output-styles/demo.md"
  printf 'keep\n' > "$dir/lib/demo/keep.sh"
  printf 'deep\n' > "$dir/lib/demo/sub/deep.sh"
  printf 'unit test\n' > "$dir/lib/demo/tests/test-demo.sh"
  printf 'sub test\n' > "$dir/lib/demo/sub/tests/test-sub.sh"
}

# Helper: run install.sh inside an isolated sandbox home ($1 = sandbox root, $2 = kit dir, shift 2 -> args).
run_in_sandbox() {
  local sroot="$1" kdir="$2"
  shift 2
  mkdir -p "$sroot/home" "$sroot/xdg" "$sroot/claude"
  : > "$sroot/gitconfig"
  (
    cd "$sroot/home"
    HOME="$sroot/home" \
    CLAUDE_DIR="$sroot/claude" \
    XDG_CONFIG_HOME="$sroot/xdg" \
    GIT_CONFIG_GLOBAL="$sroot/gitconfig" \
    KIT_CONFIG_OPERATOR="$sroot/no-op" \
    bash "$kdir/install.sh" "$@"
  )
}

# ============================================================
echo "== 1. In-place --uninstall keeps checkout hooks and kit.toml =="
# ============================================================
S1="$SB/case1-inplace"
mkdir -p "$S1/claude"
make_checkout_fixture "$S1/claude/dwarves-kit"
cp "$S1/claude/dwarves-kit/kit.toml" "$S1/kit.toml.orig"

if run_in_sandbox "$S1" "$S1/claude/dwarves-kit" --no-mods >/dev/null 2>&1; then
  ok "in-place install exits 0"
else
  bad "in-place install exits 0"
fi

if run_in_sandbox "$S1" "$S1/claude/dwarves-kit" --uninstall >/dev/null 2>&1; then
  ok "in-place --uninstall exits 0"
else
  bad "in-place --uninstall exits 0"
fi

if [ -f "$S1/claude/dwarves-kit/hooks/safety-gate.sh" ] \
  && [ -f "$S1/claude/dwarves-kit/hooks/helper.py" ] \
  && [ -f "$S1/claude/dwarves-kit/hooks/rules.json" ]; then
  ok "in-place uninstall keeps checkout hooks (.sh, .py, .json)"
else
  bad "in-place uninstall keeps checkout hooks (.sh, .py, .json)"
fi

if [ -f "$S1/claude/dwarves-kit/kit.toml" ] && cmp -s "$S1/kit.toml.orig" "$S1/claude/dwarves-kit/kit.toml"; then
  ok "in-place uninstall keeps checkout kit.toml byte-intact"
else
  bad "in-place uninstall keeps checkout kit.toml byte-intact"
fi

if [ -f "$S1/claude/dwarves-kit/bin/config" ] \
  && [ -f "$S1/claude/dwarves-kit/lib/onboard-detect.sh" ] \
  && [ -f "$S1/claude/dwarves-kit/settings.json" ]; then
  ok "in-place uninstall keeps checkout bin, lib, and settings.json"
else
  bad "in-place uninstall keeps checkout bin, lib, and settings.json"
fi

if [ ! -e "$S1/claude/commands/demo.md" ] \
  && [ ! -e "$S1/claude/agents/demo.md" ] \
  && [ ! -e "$S1/claude/skills/demo" ] \
  && [ ! -e "$S1/home/.agents/skills/demo" ] \
  && [ ! -e "$S1/claude/output-styles/demo.md" ]; then
  ok "in-place uninstall removes outside commands, agents, skills, and output-styles"
else
  bad "in-place uninstall removes outside commands, agents, skills, and output-styles"
fi

if ! jq -e '[.hooks // {} | .. | strings | select(contains("dwarves-kit"))] | length > 0' "$S1/claude/settings.json" >/dev/null 2>&1; then
  ok "in-place uninstall strips dwarves-kit hooks from settings.json"
else
  bad "in-place uninstall strips dwarves-kit hooks from settings.json"
fi

# Symlinked in-place checkout ($CLAUDE_DIR/dwarves-kit -> checkout)
S1B="$SB/case1b-symlink"
mkdir -p "$S1B/claude"
make_checkout_fixture "$S1B/checkout"
cp "$S1B/checkout/kit.toml" "$S1B/kit.toml.orig"
ln -s "$S1B/checkout" "$S1B/claude/dwarves-kit"

run_in_sandbox "$S1B" "$S1B/checkout" --no-mods >/dev/null 2>&1 || true
if run_in_sandbox "$S1B" "$S1B/checkout" --uninstall >/dev/null 2>&1; then
  ok "symlinked in-place --uninstall exits 0"
else
  bad "symlinked in-place --uninstall exits 0"
fi

if [ -f "$S1B/checkout/hooks/safety-gate.sh" ] \
  && [ -f "$S1B/checkout/hooks/helper.py" ] \
  && [ -f "$S1B/checkout/hooks/rules.json" ] \
  && [ -f "$S1B/checkout/kit.toml" ] \
  && cmp -s "$S1B/kit.toml.orig" "$S1B/checkout/kit.toml"; then
  ok "symlinked in-place uninstall keeps checkout hooks and kit.toml intact"
else
  bad "symlinked in-place uninstall keeps checkout hooks and kit.toml intact"
fi

if [ ! -e "$S1B/claude/commands/demo.md" ] && [ ! -e "$S1B/claude/agents/demo.md" ]; then
  ok "symlinked in-place uninstall removes outside command and agent"
else
  bad "symlinked in-place uninstall removes outside command and agent"
fi

# Case-variant in-place path on case-insensitive filesystems (e.g. macOS APFS)
mkdir -p "$SB/case-probe"
if [ -d "$SB/CASE-PROBE" ] && [ "$SB/case-probe" -ef "$SB/CASE-PROBE" ]; then
  S1D="$SB/case1d-case-variant"
  mkdir -p "$S1D/claude"
  make_checkout_fixture "$S1D/claude/dwarves-kit"
  cp "$S1D/claude/dwarves-kit/kit.toml" "$S1D/kit.toml.orig"

  run_in_sandbox "$S1D" "$S1D/claude/dwarves-kit" --no-mods >/dev/null 2>&1 || true
  if run_in_sandbox "$S1D" "$S1D/CLAUDE/dwarves-kit" --uninstall >/dev/null 2>&1; then
    ok "case-variant in-place --uninstall exits 0"
  else
    bad "case-variant in-place --uninstall exits 0"
  fi

  if [ -f "$S1D/claude/dwarves-kit/hooks/safety-gate.sh" ] \
    && [ -f "$S1D/claude/dwarves-kit/hooks/helper.py" ] \
    && [ -f "$S1D/claude/dwarves-kit/hooks/rules.json" ] \
    && [ -f "$S1D/claude/dwarves-kit/kit.toml" ] \
    && cmp -s "$S1D/kit.toml.orig" "$S1D/claude/dwarves-kit/kit.toml"; then
    ok "case-variant in-place uninstall keeps checkout hooks and kit.toml intact"
  else
    bad "case-variant in-place uninstall keeps checkout hooks and kit.toml intact"
  fi

  if [ ! -e "$S1D/claude/commands/demo.md" ] && [ ! -e "$S1D/claude/agents/demo.md" ]; then
    ok "case-variant in-place uninstall removes outside command and agent"
  else
    bad "case-variant in-place uninstall removes outside command and agent"
  fi
else
  printf '  SKIP  case-variant in-place uninstall (case-sensitive filesystem)\n'
fi

# Positive control: out-of-place uninstall still deletes the installed copies
S1C="$SB/case1c-oop"
make_checkout_fixture "$S1C/checkout"
run_in_sandbox "$S1C" "$S1C/checkout" --no-mods >/dev/null 2>&1 || true
if run_in_sandbox "$S1C" "$S1C/checkout" --uninstall >/dev/null 2>&1; then
  ok "out-of-place --uninstall exits 0"
else
  bad "out-of-place --uninstall exits 0"
fi

if [ ! -e "$S1C/claude/dwarves-kit/hooks/safety-gate.sh" ] && [ ! -e "$S1C/claude/dwarves-kit/kit.toml" ]; then
  ok "out-of-place uninstall removes installed hooks and kit.toml copies"
else
  bad "out-of-place uninstall removes installed hooks and kit.toml copies"
fi

if [ -f "$S1C/checkout/hooks/safety-gate.sh" ] && [ -f "$S1C/checkout/kit.toml" ]; then
  ok "out-of-place uninstall leaves source checkout intact"
else
  bad "out-of-place uninstall leaves source checkout intact"
fi

# ============================================================
echo "== 2. --force-both after plugin-compat install exits 0 =="
# ============================================================
S2="$SB/case2-force-both"
mkdir -p "$S2/claude/plugins/cache/dwarves-marketplace/kit/1.0.0/lib"

if run_in_sandbox "$S2" "$KIT_DIR" --no-mods >/dev/null 2>&1; then
  ok "plugin-compat install exits 0"
else
  bad "plugin-compat install exits 0"
fi

rc2=0
out2="$(run_in_sandbox "$S2" "$KIT_DIR" --no-mods --force-both 2>&1)" || rc2=$?
if [ "$rc2" -eq 0 ]; then
  ok "--force-both after plugin-compat install exits 0"
else
  bad "--force-both after plugin-compat install exits 0 (rc=$rc2)"
fi

if grep -qF '=== Done ===' <<<"$out2"; then
  ok "--force-both after compat reaches === Done ==="
else
  bad "--force-both after compat reaches === Done ==="
fi

if jq -e '.hooks.PreToolUse | length > 0' "$S2/claude/settings.json" >/dev/null 2>&1; then
  ok "--force-both after compat wires hooks into settings.json"
else
  bad "--force-both after compat wires hooks into settings.json"
fi

if [ -f "$S2/claude/dwarves-kit/kit.toml" ] && [ ! -L "$S2/claude/dwarves-kit/kit.toml" ]; then
  ok "--force-both after compat replaces kit.toml symlink with real file"
else
  bad "--force-both after compat replaces kit.toml symlink with real file"
fi

if [ -z "$(ls -A "$S2/claude/commands" 2>/dev/null)" ] && [ -z "$(ls -A "$S2/claude/agents" 2>/dev/null)" ]; then
  ok "--force-both after compat keeps bare commands/ and agents/ empty"
else
  bad "--force-both after compat keeps bare commands/ and agents/ empty"
fi

# Also check KIT_FORCE_FULL=1 exits 0 directly with plugin cached
S2B="$SB/case2b-force-full"
mkdir -p "$S2B/claude/plugins/cache/dwarves-marketplace/kit/1.0.0/lib" "$S2B/home" "$S2B/xdg"
: > "$S2B/gitconfig"
rc2b=0
(
  cd "$S2B/home"
  HOME="$S2B/home" CLAUDE_DIR="$S2B/claude" XDG_CONFIG_HOME="$S2B/xdg" \
  GIT_CONFIG_GLOBAL="$S2B/gitconfig" KIT_CONFIG_OPERATOR="$S2B/no-op" \
  KIT_FORCE_FULL=1 bash "$KIT_DIR/install.sh" --no-mods >/dev/null 2>&1
) || rc2b=$?
if [ "$rc2b" -eq 0 ]; then
  ok "KIT_FORCE_FULL=1 with plugin cached exits 0"
else
  bad "KIT_FORCE_FULL=1 with plugin cached exits 0 (rc=$rc2b)"
fi

# ============================================================
echo "== 3. kit.toml keeps its original mode on install and update =="
# ============================================================
S3="$SB/case3-mode"
SRC_MODE="$(file_mode "$KIT_DIR/kit.toml")"
run_in_sandbox "$S3" "$KIT_DIR" --no-mods >/dev/null 2>&1 || true
M3_FRESH="$(file_mode "$S3/claude/dwarves-kit/kit.toml")"
if [ "$M3_FRESH" = "$SRC_MODE" ]; then
  ok "fresh install kit.toml keeps source mode ($SRC_MODE)"
else
  bad "fresh install kit.toml keeps source mode (want $SRC_MODE, got $M3_FRESH)"
fi

chmod 640 "$S3/claude/dwarves-kit/kit.toml"
run_in_sandbox "$S3" "$KIT_DIR" --no-mods --with board,stats >/dev/null 2>&1 || true
M3_640="$(file_mode "$S3/claude/dwarves-kit/kit.toml")"
if [ "$M3_640" = "640" ]; then
  ok "update preserves custom kit.toml mode 640"
else
  bad "update preserves custom kit.toml mode 640 (got $M3_640)"
fi

chmod 644 "$S3/claude/dwarves-kit/kit.toml"
run_in_sandbox "$S3" "$KIT_DIR" --no-mods --with board >/dev/null 2>&1 || true
M3_644="$(file_mode "$S3/claude/dwarves-kit/kit.toml")"
if [ "$M3_644" = "644" ]; then
  ok "update preserves kit.toml mode 644"
else
  bad "update preserves kit.toml mode 644 (got $M3_644)"
fi

# ============================================================
echo "== 4. Out-of-place installs skip lib/*/tests and lib/*/*/tests =="
# ============================================================
S4="$SB/case4-lib-tests"
make_checkout_fixture "$S4/checkout"
run_in_sandbox "$S4" "$S4/checkout" --no-mods >/dev/null 2>&1 || true
if [ -f "$S4/claude/dwarves-kit/lib/demo/keep.sh" ] && [ -f "$S4/claude/dwarves-kit/lib/demo/sub/deep.sh" ]; then
  ok "fixture install copies tracked lib files"
else
  bad "fixture install copies tracked lib files"
fi

if [ ! -e "$S4/claude/dwarves-kit/lib/demo/tests" ] && [ ! -e "$S4/claude/dwarves-kit/lib/demo/sub/tests" ]; then
  ok "fixture install skips lib/*/tests and lib/*/*/tests"
else
  bad "fixture install skips lib/*/tests and lib/*/*/tests"
fi

# Real checkout check (reuses S3 out-of-place install of real $KIT_DIR)
REAL_TEST_DIRS="$(find "$S3/claude/dwarves-kit/lib" -type d -name tests 2>/dev/null || true)"
if [ -z "$REAL_TEST_DIRS" ]; then
  ok "real checkout out-of-place install copies zero lib/**/tests dirs"
else
  bad "real checkout out-of-place install copies zero lib/**/tests dirs (found: $REAL_TEST_DIRS)"
fi

# ============================================================
echo "== 5. Out-of-place installs copy only referenced impl-playbooks =="
# ============================================================
EXPECTED_PB="$(grep -rohE 'docs/impl-playbook/[A-Za-z0-9._-]+\.md' \
  "$KIT_DIR/agents" "$KIT_DIR/commands" "$KIT_DIR/hooks" "$KIT_DIR/lib" 2>/dev/null \
  | sed 's|docs/impl-playbook/||' | sort -u)"
# Follow playbook-to-playbook links transitively: any kept playbook that names
# a sibling playbook requires that sibling to ship too (bounded fixpoint).
_pb_pass=0
while [ "$_pb_pass" -lt 10 ]; do
  _pb_pass=$((_pb_pass + 1))
  _pb_next="$(
    {
      printf '%s\n' "$EXPECTED_PB"
      while IFS= read -r _pbf; do
        [ -n "$_pbf" ] && [ -f "$KIT_DIR/docs/impl-playbook/$_pbf" ] || continue
        grep -ohE '[A-Za-z0-9._-]+\.md' "$KIT_DIR/docs/impl-playbook/$_pbf" 2>/dev/null || true
      done <<<"$EXPECTED_PB"
    } | while IFS= read -r _pbn; do
      [ -n "$_pbn" ] && [ -f "$KIT_DIR/docs/impl-playbook/$_pbn" ] && printf '%s\n' "$_pbn"
    done | sort -u
  )"
  [ "$_pb_next" = "$EXPECTED_PB" ] && break
  EXPECTED_PB="$_pb_next"
done
INSTALLED_PB="$(find "$S3/claude/dwarves-kit/docs/impl-playbook" -maxdepth 1 -type f -exec basename {} \; 2>/dev/null | sort)"
if [ "$INSTALLED_PB" = "$EXPECTED_PB" ]; then
  ok "out-of-place install copies exactly the referenced impl-playbooks"
else
  bad "out-of-place install copies exactly the referenced impl-playbooks"
  printf '    expected: %s\n' "$(printf '%s' "$EXPECTED_PB" | tr '\n' ' ')"
  printf '    got:      %s\n' "$(printf '%s' "$INSTALLED_PB" | tr '\n' ' ')"
fi

printf 'stale\n' > "$S3/claude/dwarves-kit/docs/impl-playbook/rust.md"
run_in_sandbox "$S3" "$KIT_DIR" --no-mods >/dev/null 2>&1 || true
if [ ! -e "$S3/claude/dwarves-kit/docs/impl-playbook/rust.md" ]; then
  ok "re-install removes stale unreferenced impl-playbook files"
else
  bad "re-install removes stale unreferenced impl-playbook files"
fi

echo "---"
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
