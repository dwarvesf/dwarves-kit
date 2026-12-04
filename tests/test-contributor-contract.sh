#!/usr/bin/env bash
# always: enforces contributor-stack invariants (cursor mirror, door_paths parity, no binaries, shell-only hook manifests, single-source CLAUDE.md, spec location, uv pin, rename-safe PR guards)
# test-contributor-contract.sh -- executable checks backing contributor agent-facing rules.
#
# Checks:
#   1. Cursor mirror parity: .cursor/rules/repokit.mdc hash + body match AGENTS.md.
#   2. One-way door parity: repokit.toml door_paths matches AGENTS.md door table.
#   3. Shipped runtime hygiene: no compiled binaries in bin/hooks/lib/scripts, and every
#      registered hook entrypoint across settings.json and hooks/*.json is a .sh script
#      (statusline carve-out allowed).
#   4. Single-source CLAUDE.md: does not duplicate command inventory (MANUAL.md) or repo
#      directory tree (docs/reference/project-structure.md).
#   5. Sole spec location: every tracked docs/specs/* file (except README.md) follows
#      SPEC-NNN-<slug>.md naming, and no legacy .planning/ or root specs/ dir is tracked.
#   6. uv Python pin: every tracked pyproject.toml has a sibling .python-version file.
#   7. Rename-safe PR guards: no non-comment code in hooks/, lib/, or scripts/ uses
#      `gh pr diff --name-only` or `gh pr view --json files`.
#
# Run: bash tests/test-contributor-contract.sh
set -uo pipefail
export KIT_CONFIG_OPERATOR="${TMPDIR:-/tmp}/kit-contributor-contract-no-op.$$"

KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0
FAIL=0
RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

ok()  { printf "  ${GREEN}PASS${NC} %s\n" "$1"; PASS=$((PASS + 1)); }
bad() { printf "  ${RED}FAIL${NC} %s %s\n" "$1" "${2:-}"; FAIL=$((FAIL + 1)); }
chk() { if [ -z "$2" ]; then ok "$1"; else bad "$1" "(offenders: $(printf '%s' "$2" | tr '\n' ' '))"; fi; }

sha256_12() {
  local raw
  if command -v shasum >/dev/null 2>&1; then
    raw="$(shasum -a 256 "$1" 2>/dev/null)" || return 1
  elif command -v sha256sum >/dev/null 2>&1; then
    raw="$(sha256sum "$1" 2>/dev/null)" || return 1
  else
    return 1
  fi
  printf '%s' "${raw%% *}" | cut -c1-12
}

# 1. Cursor rule mirror (.cursor/rules/repokit.mdc <-> AGENTS.md)
check_cursor_mirror() {
  local root="$1"
  local agents="$root/AGENTS.md"
  local mdc="$root/.cursor/rules/repokit.mdc"
  [ -f "$agents" ] || { printf 'missing AGENTS.md\n'; return 0; }
  [ -f "$mdc" ] || { printf 'missing .cursor/rules/repokit.mdc\n'; return 0; }

  local want_hash got_hash
  want_hash="$(sha256_12 "$agents")" || { printf 'cannot hash AGENTS.md\n'; return 0; }
  got_hash="$(sed -n 's/.*Rendered by Repokit from AGENTS\.md (sha256 \([0-9a-f]\{12\}\)).*/\1/p' "$mdc" | head -n 1)"
  if [ "$got_hash" != "$want_hash" ]; then
    printf 'repokit.mdc sha256=%s does not match AGENTS.md sha256=%s\n' "${got_hash:-missing}" "$want_hash"
    return 0
  fi

  local body_tmp
  body_tmp="$(mktemp "${TMPDIR:-/tmp}/kit-mdc.XXXXXX")" || return 1
  # Strip frontmatter + marker comment + one blank separator line (7 header lines).
  awk '
    !past && /Rendered by Repokit from AGENTS\.md/ { past = 1; skip_blank = 1; next }
    past && skip_blank && $0 == "" { skip_blank = 0; next }
    past { print }
  ' "$mdc" > "$body_tmp"
  if ! cmp -s "$agents" "$body_tmp"; then
    printf 'repokit.mdc body differs from AGENTS.md\n'
  fi
  rm -f "$body_tmp"
}

# 2. One-way door parity (repokit.toml door_paths <-> AGENTS.md door table)
check_door_paths_parity() {
  local root="$1"
  local toml="$root/repokit.toml"
  local agents="$root/AGENTS.md"
  [ -f "$toml" ] || { printf 'missing repokit.toml\n'; return 0; }
  [ -f "$agents" ] || { printf 'missing AGENTS.md\n'; return 0; }

  local toml_paths agents_paths
  toml_paths="$(awk '
    /^[ \t]*door_paths[ \t]*=/ { on = 1 }
    on { sub(/[ \t]#.*$/, ""); print }
    on && /\]/ { exit }
  ' "$toml" | grep -o '"[^"]*"' | tr -d '"' | LC_ALL=C sort -u)"

  agents_paths="$(awk '
    /^\| Door \| Paths \| Second yes \|/ { in_tbl = 1; next }
    in_tbl && /^\|---/ { next }
    in_tbl && /^\|/ {
      split($0, cols, "|")
      print cols[3]
      next
    }
    in_tbl { exit }
  ' "$agents" | grep -o '`[^`]*`' | tr -d '`' | LC_ALL=C sort -u)"

  if [ -z "$toml_paths" ] || [ -z "$agents_paths" ]; then
    printf 'door_paths empty (toml=%s agents=%s)\n' "${toml_paths:-none}" "${agents_paths:-none}"
    return 0
  fi
  if [ "$toml_paths" != "$agents_paths" ]; then
    printf 'door_paths mismatch: toml=[%s] vs AGENTS.md=[%s]\n' \
      "$(printf '%s' "$toml_paths" | tr '\n' ',')" \
      "$(printf '%s' "$agents_paths" | tr '\n' ',')"
  fi
}

# 3a. No compiled native binaries in bin/, hooks/, lib/, scripts/
check_no_compiled_binaries() {
  local root="$1"
  local f magic
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ -f "$root/$f" ] && [ ! -L "$root/$f" ] || continue
    magic="$(LC_ALL=C od -An -tx1 -N4 "$root/$f" 2>/dev/null | tr -d ' \n')"
    case "$magic" in
      7f454c46*|cffaedfe*|cefaedfe*|feedface*|feedfacf*|cafebabe*|4d5a*|0061736d*)
        printf '%s (magic=%s)\n' "$f" "$magic"
        ;;
    esac
  done < <(
    if git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      git -C "$root" ls-files --cached --others --exclude-standard -- bin hooks lib scripts 2>/dev/null
    else
      (cd "$root" && find bin hooks lib scripts -type f 2>/dev/null | sed 's|^\./||')
    fi
  )
}

# 3b. Every registered hook entrypoint in settings.json and hooks/*.json is a .sh script
#     (statusline carve-out allowed).
check_hook_manifest_shell_only() {
  local root="$1"
  local mf cmd
  for mf in "$root/settings.json" "$root/hooks/hooks.json" "$root/hooks/codex-hooks.json" \
            "$root/hooks/agy-hooks.json" "$root/hooks/devin-hooks.json"; do
    [ -f "$mf" ] || continue
    while IFS= read -r cmd; do
      [ -n "$cmd" ] || continue
      case "$cmd" in
        *statusline*) continue ;;
      esac
      if printf '%s\n' "$cmd" | grep -Eq '(^|[[:space:];&|])(node|npx|python|python3)[[:space:]]'; then
        printf '%s: non-shell runtime in hook command: %s\n' "${mf#"$root"/}" "$cmd"
      elif printf '%s\n' "$cmd" | grep -Eq '\.(py|js|mjs|cjs|ts)(["'\''[:space:]]|$)'; then
        printf '%s: non-shell hook target in command: %s\n' "${mf#"$root"/}" "$cmd"
      elif ! printf '%s\n' "$cmd" | grep -Eq '\.sh(["'\''[:space:]]|$)'; then
        printf '%s: hook command does not invoke a .sh script: %s\n' "${mf#"$root"/}" "$cmd"
      fi
    done < <(jq -r '[.hooks? // {} | .. | objects | .command? // empty] | .[]' "$mf" 2>/dev/null)
  done
}

# 4. Single-source CLAUDE.md (no duplicated command roster or file tree)
check_claude_single_source() {
  local claude_file="$1"
  [ -f "$claude_file" ] || { printf 'missing CLAUDE.md\n'; return 0; }
  if grep -Eq '^(###[[:space:]]+`?/kit:|\|[[:space:]]*`?/kit:)' "$claude_file"; then
    printf 'CLAUDE.md duplicates command inventory (canonical: docs/MANUAL.md)\n'
  fi
  if grep -Eq '^[[:space:]]*(dwarves-kit/|├──|└──)' "$claude_file"; then
    printf 'CLAUDE.md duplicates repo file tree (canonical: docs/reference/project-structure.md)\n'
  fi
}

# 5. Sole spec location and naming
check_spec_location() {
  local root="$1"
  local f
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in
      docs/specs/README.md) continue ;;
      docs/specs/*)
        if ! printf '%s\n' "$f" | grep -Eq '^docs/specs/SPEC-[0-9]{3}-[a-z0-9._-]+\.md$'; then
          printf 'bad spec filename: %s\n' "$f"
        fi
        ;;
      .planning/*|specs/*)
        printf 'legacy spec directory tracked: %s\n' "$f"
        ;;
    esac
  done < <(
    if git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      git -C "$root" ls-files --cached --others --exclude-standard -- docs/specs .planning specs 2>/dev/null
    else
      (cd "$root" && find docs/specs .planning specs -type f 2>/dev/null | sed 's|^\./||')
    fi
  )
}

# 6. Every tracked pyproject.toml has a sibling .python-version
check_uv_python_pin() {
  local root="$1"
  local f dir
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    dir="$(dirname "$f")"
    if [ ! -f "$root/$dir/.python-version" ]; then
      printf '%s lacks sibling .python-version\n' "$f"
    fi
  done < <(
    if git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      git -C "$root" ls-files --cached --others --exclude-standard -- '*pyproject.toml' 2>/dev/null
    else
      (cd "$root" && find . -name 'pyproject.toml' -type f 2>/dev/null | sed 's|^\./||')
    fi
  )
}

# 7. Rename-safe PR file guards (no `gh pr diff --name-only` or `gh pr view --json files` in code)
check_rename_safe_pr_guards() {
  local root="$1"
  local d f hits
  for d in hooks lib scripts; do
    [ -d "$root/$d" ] || continue
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      case "$f" in
        *.md|*/tests/*|*/fixtures/*) continue ;;
      esac
      [ -f "$root/$f" ] && [ ! -L "$root/$f" ] || continue
      hits="$(grep -nE 'gh[[:space:]]+pr[[:space:]]+(diff[^#]*--name-only|view[^#]*--json[[:space:]]+["'\'']?([A-Za-z0-9_,]*,)?files\b)' "$root/$f" 2>/dev/null \
        | grep -vE '^[0-9]+:[[:space:]]*#' || true)"
      if [ -n "$hits" ]; then
        printf '%s:%s\n' "$f" "$(printf '%s' "$hits" | head -n 1)"
      fi
    done < <(
      if git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        git -C "$root" ls-files --cached --others --exclude-standard -- "$d" 2>/dev/null
      else
        (cd "$root" && find "$d" -type f 2>/dev/null | sed 's|^\./||')
      fi
    )
  done
}

# ============================================================
echo "=== Live tree contributor-contract checks ==="
# ============================================================
chk "1. .cursor/rules/repokit.mdc matches AGENTS.md hash and body" "$(check_cursor_mirror "$KIT_DIR")"
chk "2. repokit.toml door_paths matches AGENTS.md door table" "$(check_door_paths_parity "$KIT_DIR")"
chk "3a. no compiled binaries in bin/, hooks/, lib/, scripts/" "$(check_no_compiled_binaries "$KIT_DIR")"
chk "3b. all registered hook entrypoints are .sh scripts" "$(check_hook_manifest_shell_only "$KIT_DIR")"
chk "4. CLAUDE.md does not duplicate command inventory or repo tree" "$(check_claude_single_source "$KIT_DIR/CLAUDE.md")"
chk "5. docs/specs/ naming is clean and no legacy spec dir is tracked" "$(check_spec_location "$KIT_DIR")"
chk "6. every tracked pyproject.toml has a sibling .python-version" "$(check_uv_python_pin "$KIT_DIR")"
chk "7. no code uses gh pr diff --name-only or gh pr view --json files" "$(check_rename_safe_pr_guards "$KIT_DIR")"

# ============================================================
echo ""
echo "=== Negative controls (planted violations must fail) ==="
# ============================================================
TMP="$(mktemp -d "${TMPDIR:-/tmp}/kit-contrib-nc.XXXXXX")" || exit 1
trap 'rm -rf "$TMP"' EXIT

# NC1: Cursor mirror drift (mutated AGENTS.md)
mkdir -p "$TMP/nc1/.cursor/rules"
cp "$KIT_DIR/AGENTS.md" "$TMP/nc1/AGENTS.md"
cp "$KIT_DIR/.cursor/rules/repokit.mdc" "$TMP/nc1/.cursor/rules/repokit.mdc"
printf '\nExtra drifted line.\n' >> "$TMP/nc1/AGENTS.md"
nc1="$(check_cursor_mirror "$TMP/nc1")"
if [ -n "$nc1" ]; then ok "NC1: mutated AGENTS.md caught as Cursor mirror drift"; else bad "NC1: missed Cursor mirror drift"; fi

# NC2: door_paths drift
mkdir -p "$TMP/nc2"
cp "$KIT_DIR/repokit.toml" "$TMP/nc2/repokit.toml"
cp "$KIT_DIR/AGENTS.md" "$TMP/nc2/AGENTS.md"
sed 's/"LICENSE"/"LICENSE", "bin\/"/' "$KIT_DIR/repokit.toml" > "$TMP/nc2/repokit.toml"
nc2="$(check_door_paths_parity "$TMP/nc2")"
if [ -n "$nc2" ]; then ok "NC2: extra door_path in repokit.toml caught as parity drift"; else bad "NC2: missed door_paths drift"; fi

# NC3a: planted ELF binary in bin/
mkdir -p "$TMP/nc3a/bin" "$TMP/nc3a/hooks" "$TMP/nc3a/lib" "$TMP/nc3a/scripts"
printf '\177ELF\002\001\001\000' > "$TMP/nc3a/bin/fake-bin"
nc3a="$(check_no_compiled_binaries "$TMP/nc3a")"
if [ -n "$nc3a" ]; then ok "NC3a: planted ELF binary in bin/ caught"; else bad "NC3a: missed planted binary"; fi

# NC3b: planted python3 hook command AND anchor-root.sh wrapping a .py target
mkdir -p "$TMP/nc3b/hooks"
printf '{"hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"python3 hooks/evil.py"},{"type":"command","command":"bash hooks/anchor-root.sh hooks/evil.py"}]}]}}\n' > "$TMP/nc3b/hooks/hooks.json"
nc3b="$(check_hook_manifest_shell_only "$TMP/nc3b")"
if [ "$(printf '%s\n' "$nc3b" | grep -c .)" -eq 2 ]; then ok "NC3b: planted python3 command and wrapped .py target both caught"; else bad "NC3b: missed non-shell hook entry" "$nc3b"; fi

# NC4: CLAUDE.md duplicating command inventory and file tree
printf '# CLAUDE.md\n\n### `/kit:fake`\n\ndwarves-kit/\n  hooks/\n' > "$TMP/nc4.md"
nc4="$(check_claude_single_source "$TMP/nc4.md")"
if [ "$(printf '%s\n' "$nc4" | grep -c .)" -eq 2 ]; then ok "NC4: duplicated command roster and file tree both caught"; else bad "NC4: missed CLAUDE.md duplication" "$nc4"; fi

# NC5: bad spec filename and legacy .planning/ dir
mkdir -p "$TMP/nc5/docs/specs" "$TMP/nc5/.planning"
printf '# Bad\n' > "$TMP/nc5/docs/specs/notes.md"
printf '# Legacy\n' > "$TMP/nc5/.planning/SPEC.md"
nc5="$(check_spec_location "$TMP/nc5")"
if [ "$(printf '%s\n' "$nc5" | grep -c .)" -eq 2 ]; then ok "NC5: rogue spec name and .planning/ dir both caught"; else bad "NC5: missed spec location violation" "$nc5"; fi

# NC6: pyproject.toml without sibling .python-version
mkdir -p "$TMP/nc6/lib/unpinned"
printf '[project]\nname = "unpinned"\n' > "$TMP/nc6/lib/unpinned/pyproject.toml"
nc6="$(check_uv_python_pin "$TMP/nc6")"
if [ -n "$nc6" ]; then ok "NC6: pyproject.toml without .python-version caught"; else bad "NC6: missed unpinned pyproject.toml"; fi

# NC7: gh pr diff --name-only and gh pr view --json files in scripts/
mkdir -p "$TMP/nc7/scripts"
printf '#!/usr/bin/env bash\ngh pr diff 1 --name-only\n' > "$TMP/nc7/scripts/bad1.sh"
printf '#!/usr/bin/env bash\ngh pr view 1 --json files\n' > "$TMP/nc7/scripts/bad2.sh"
nc7="$(check_rename_safe_pr_guards "$TMP/nc7")"
if [ "$(printf '%s\n' "$nc7" | grep -c .)" -eq 2 ]; then ok "NC7: gh pr diff --name-only and gh pr view --json files both caught"; else bad "NC7: missed unsafe PR file query" "$nc7"; fi

echo ""
echo "=== contributor-contract: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
