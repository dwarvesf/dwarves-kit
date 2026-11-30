#!/usr/bin/env bash
# Behavioral tests for hooks/spec-drift-guard.sh: drift warnings emit valid JSON without permission keys.

set -uo pipefail
KIT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="${SPEC_DRIFT_HOOK:-$KIT_DIR/hooks/spec-drift-guard.sh}"
BASH_BIN="${BASH:-bash}"

. "$KIT_DIR/tests/lib/timeout.sh"

PASS=0
FAIL=0
pass() { printf '  PASS %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf '  FAIL %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }

SB="$(mktemp -d "${TMPDIR:-/tmp}/spec-drift-guard.XXXXXX")" || exit 1
trap 'rm -rf "$SB"' EXIT

export HOME="$SB/home"
export XDG_CONFIG_HOME="$SB/xdg-config"
export XDG_STATE_HOME="$SB/xdg-state"
export XDG_CACHE_HOME="$SB/xdg-cache"
export XDG_DATA_HOME="$SB/xdg-data"
export GIT_CONFIG_GLOBAL="$SB/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
export CHROME=/nonexistent

mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME"
git config --file "$GIT_CONFIG_GLOBAL" user.name "Test Runner"
git config --file "$GIT_CONFIG_GLOBAL" user.email "test@example.invalid"

OUT_FILE="$SB/stdout"
ERR_FILE="$SB/stderr"
RC=0

# Run the hook inside a given directory with isolated env and a child timeout.
run_hook() {
  local cwd="$1"
  local payload="$2"
  : > "$OUT_FILE"
  : > "$ERR_FILE"
  (
    cd "$cwd" || exit 1
    unset KIT_LEDGER_DIR DWARVES_KIT_LOG_DIR
    printf '%s' "$payload" | kit_timeout 10 "$BASH_BIN" "$HOOK"
  ) >"$OUT_FILE" 2>"$ERR_FILE"
  RC=$?
}

# Verify exit 0, valid JSON (when non-empty), and absence of permission keys anywhere in the tree.
assert_no_permission_keys() {
  local label="$1"
  if [ "$RC" -ne 0 ]; then
    fail "$label (exit $RC)"
    return
  fi
  if [ ! -s "$OUT_FILE" ]; then
    pass "$label"
    return
  fi
  if ! jq -e . "$OUT_FILE" >/dev/null 2>&1; then
    fail "$label (invalid JSON)"
    return
  fi
  if ! jq -e '([.. | objects | has("permissionDecision")] | any) == false' "$OUT_FILE" >/dev/null 2>&1; then
    fail "$label (output contains permissionDecision)"
    return
  fi
  if ! jq -e '([.. | objects | has("decision")] | any) == false' "$OUT_FILE" >/dev/null 2>&1; then
    fail "$label (output contains decision)"
    return
  fi
  pass "$label"
}

assert_drift_note() {
  local label="$1"
  local file="$2"
  local spec="$3"
  local want="[dwarves-kit] '${file}' is not in any active spec (${spec}). Verify this file is needed."
  if [ ! -s "$OUT_FILE" ]; then
    fail "$label (empty stdout)"
    return
  fi
  if ! jq -e --arg want "$want" '.additionalContext == $want and .hookSpecificOutput.hookEventName == "PreToolUse"' "$OUT_FILE" >/dev/null 2>&1; then
    fail "$label (unexpected note or event: $(cat "$OUT_FILE"))"
    return
  fi
  pass "$label"
}

assert_silent() {
  local label="$1"
  if [ "$RC" -eq 0 ] && [ ! -s "$OUT_FILE" ]; then
    pass "$label"
  else
    fail "$label (rc=$RC, stdout=$(cat "$OUT_FILE"))"
  fi
}

# Fixture 1: repo with one active spec naming pkg/known.ts.
REPO_SPEC="$SB/repo-spec"
mkdir -p "$REPO_SPEC/docs/specs" "$REPO_SPEC/pkg"
git -C "$REPO_SPEC" init -q -b main
printf 'Status: VALIDATED\nTouches pkg/known.ts.\n' > "$REPO_SPEC/docs/specs/SPEC-001-alpha.md"
SPEC_REL="docs/specs/SPEC-001-alpha.md"

# Fixture 2: repo with no specs at all.
REPO_EMPTY="$SB/repo-empty"
mkdir -p "$REPO_EMPTY/other"
git -C "$REPO_EMPTY" init -q -b main

# Fixture 3: directory outside any git repo.
OUTSIDE_DIR="$SB/outside"
mkdir -p "$OUTSIDE_DIR"
OUTSIDE_FILE="$OUTSIDE_DIR/external.py"

printf '=== spec-drift-guard.sh ===\n'

# 1. Write to a file that no spec names.
P="$(jq -cn --arg f "other/unlisted.ts" '{tool_name:"Write",tool_input:{file_path:$f}}')"
run_hook "$REPO_SPEC" "$P"
assert_no_permission_keys "Write unlisted file: exit 0, valid JSON, no permission keys"
assert_drift_note "Write unlisted file: preserves note text and PreToolUse event" "other/unlisted.ts" "$SPEC_REL"

# 2. Write to a file a spec names.
P="$(jq -cn --arg f "pkg/known.ts" '{tool_name:"Write",tool_input:{file_path:$f}}')"
run_hook "$REPO_SPEC" "$P"
assert_silent "Write listed file: exit 0 and empty output"

# 3. No spec at all.
P="$(jq -cn --arg f "other/anything.ts" '{tool_name:"Write",tool_input:{file_path:$f}}')"
run_hook "$REPO_EMPTY" "$P"
assert_silent "No spec in repo: exit 0 and empty output"

# 4. File outside the repo (from repo with active spec, and from outside dir).
P="$(jq -cn --arg f "$OUTSIDE_FILE" '{tool_name:"Write",tool_input:{file_path:$f}}')"
run_hook "$REPO_SPEC" "$P"
assert_no_permission_keys "Outside-repo file from spec repo: exit 0, valid JSON, no permission keys"
assert_drift_note "Outside-repo file from spec repo: preserves note text" "$OUTSIDE_FILE" "$SPEC_REL"

run_hook "$OUTSIDE_DIR" "$P"
assert_silent "Outside-repo cwd without spec: exit 0 and empty output"

# 5. Edit and MultiEdit (unlisted and listed files).
P="$(jq -cn --arg f "editdir/unlisted_edit.ts" '{tool_name:"Edit",tool_input:{file_path:$f,old_string:"a",new_string:"b"}}')"
run_hook "$REPO_SPEC" "$P"
assert_no_permission_keys "Edit unlisted file: exit 0, valid JSON, no permission keys"
assert_drift_note "Edit unlisted file: preserves note text" "editdir/unlisted_edit.ts" "$SPEC_REL"

P="$(jq -cn --arg f "pkg/known.ts" '{tool_name:"Edit",tool_input:{file_path:$f,old_string:"a",new_string:"b"}}')"
run_hook "$REPO_SPEC" "$P"
assert_silent "Edit listed file: exit 0 and empty output"

P="$(jq -cn --arg f "multidir/unlisted_multi.ts" '{tool_name:"MultiEdit",tool_input:{file_path:$f,edits:[{old_string:"a",new_string:"b"}]}}')"
run_hook "$REPO_SPEC" "$P"
assert_no_permission_keys "MultiEdit unlisted file: exit 0, valid JSON, no permission keys"
assert_drift_note "MultiEdit unlisted file: preserves note text" "multidir/unlisted_multi.ts" "$SPEC_REL"

P="$(jq -cn --arg f "pkg/known.ts" '{tool_name:"MultiEdit",tool_input:{file_path:$f,edits:[{old_string:"a",new_string:"b"}]}}')"
run_hook "$REPO_SPEC" "$P"
assert_silent "MultiEdit listed file: exit 0 and empty output"

# 6. Broken JSON on stdin.
run_hook "$REPO_SPEC" '{broken json'
assert_silent "Broken JSON on stdin: exit 0 and empty output"

run_hook "$REPO_SPEC" '[1,2,3]'
assert_silent "Non-object JSON on stdin: exit 0 and empty output"

# 7. Empty stdin.
run_hook "$REPO_SPEC" ''
assert_silent "Empty stdin: exit 0 and empty output"

# 8. Non-source file early return preserved.
P="$(jq -cn --arg f "README.md" '{tool_name:"Write",tool_input:{file_path:$f}}')"
run_hook "$REPO_SPEC" "$P"
assert_silent "Non-source file (.md): exit 0 and empty output"

# 9. File path with quotes and backslashes still emits valid JSON without permission keys.
SPECIAL_FILE='special/quote"slash\item.ts'
P="$(jq -cn --arg f "$SPECIAL_FILE" '{tool_name:"Write",tool_input:{file_path:$f}}')"
run_hook "$REPO_SPEC" "$P"
assert_no_permission_keys "Special characters in file path: exit 0, valid JSON, no permission keys"
assert_drift_note "Special characters in file path: preserves note text" "$SPECIAL_FILE" "$SPEC_REL"

printf '\nResults: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
