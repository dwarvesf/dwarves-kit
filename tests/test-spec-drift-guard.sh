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
  local extra_path="${3:-}"
  : > "$OUT_FILE"
  : > "$ERR_FILE"
  (
    cd "$cwd" || exit 1
    unset KIT_LEDGER_DIR DWARVES_KIT_LOG_DIR KIT_CONFIG_OPERATOR KIT_CONFIG_ROOT KIT_PROJECT_ROOT DWARVES_KIT
    if [ -n "$extra_path" ]; then
      PATH="$extra_path:$PATH"
      export PATH
    fi
    printf '%s' "$payload" | kit_timeout 10 "$BASH_BIN" "$HOOK"
  ) >"$OUT_FILE" 2>"$ERR_FILE"
  RC=$?
}

# Verify exit 0, valid single JSON object (when non-empty), and absence of permission keys anywhere.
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
  if ! jq -s -e 'length == 1 and (.[0] | type == "object")' "$OUT_FILE" >/dev/null 2>&1; then
    fail "$label (invalid or non-single-object JSON)"
    return
  fi
  if ! jq -s -e '([.. | objects | has("permissionDecision")] | any) == false' "$OUT_FILE" >/dev/null 2>&1; then
    fail "$label (output contains permissionDecision)"
    return
  fi
  if ! jq -s -e '([.. | objects | has("permissionDecisionReason")] | any) == false' "$OUT_FILE" >/dev/null 2>&1; then
    fail "$label (output contains permissionDecisionReason)"
    return
  fi
  if ! jq -s -e '([.. | objects | has("decision")] | any) == false' "$OUT_FILE" >/dev/null 2>&1; then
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
  if ! jq -s -e --arg want "$want" 'length == 1 and .[0].additionalContext == $want and .[0].hookSpecificOutput.hookEventName == "PreToolUse"' "$OUT_FILE" >/dev/null 2>&1; then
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

log_line_count() {
  local f="$1"
  if [ -f "$f" ]; then
    awk 'END { print NR + 0 }' "$f"
  else
    printf '0\n'
  fi
}

# Parse the newly appended pipe-delimited drift log entry into its four structured fields.
assert_drift_logged() {
  local label="$1"
  local log_file="$2"
  local before_count="$3"
  local file="$4"
  local cwd="$5"
  local after_count cwd_log cwd_phys last_line
  after_count="$(log_line_count "$log_file")"
  if [ "$after_count" -ne $((before_count + 1)) ]; then
    fail "$label (expected $((before_count + 1)) log lines, got $after_count)"
    return
  fi
  cwd_log="$(cd "$cwd" && pwd)"
  cwd_phys="$(cd "$cwd" && pwd -P)"
  last_line="$(tail -n 1 "$log_file")"
  if ! printf '%s\n' "$last_line" | jq -e -R --arg f "$file" --arg d1 "$cwd_log" --arg d2 "$cwd_phys" '
    split(" | ") as $c
    | ($c | length) == 4
    and ($c[0] | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"))
    and $c[1] == "DRIFT"
    and $c[2] == $f
    and ($c[3] == $d1 or $c[3] == $d2)
  ' >/dev/null 2>&1; then
    fail "$label (unexpected log entry: $last_line)"
    return
  fi
  pass "$label"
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

# Fixture 4: repo using .gsd/ with no docs/specs/.
REPO_GSD="$SB/repo-gsd"
mkdir -p "$REPO_GSD/.gsd"
git -C "$REPO_GSD" init -q -b main
printf 'Planned file: gsdpkg/listed.ts\n' > "$REPO_GSD/.gsd/plan.md"

# Stub jq that fails only on the second invocation (the output-emitting call).
REAL_JQ="$(command -v jq)"
STUB_BIN="$SB/stub-bin"
JQ_COUNT_FILE="$SB/jq-count"
mkdir -p "$STUB_BIN"
cat > "$STUB_BIN/jq" <<EOF
#!/bin/sh
count=\$(cat "$JQ_COUNT_FILE" 2>/dev/null || printf '0')
count=\$((count + 1))
printf '%s' "\$count" > "$JQ_COUNT_FILE"
if [ "\$count" -eq 2 ]; then
  exit 3
fi
exec "$REAL_JQ" "\$@"
EOF
chmod +x "$STUB_BIN/jq"

DRIFT_LOG="$XDG_STATE_HOME/dwarves-kit/logs/hooks/spec-drift-guard.log"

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

# 8. Skipped non-source extensions: one case per extension pattern named in the hook.
SKIP_EXT_CASES=(
  ".md:other/notes.md"
  ".json:other/config.json"
  ".yaml:other/service.yaml"
  ".yml:other/pipeline.yml"
  ".toml:other/settings.toml"
  ".lock:other/deps.lock"
  ".log:other/runtime.log"
  ".txt:other/readme.txt"
  ".env:other/.env"
  ".env*:other/.env.local"
  ".gitignore:other/.gitignore"
  ".cfg:other/setup.cfg"
  ".ini:other/defaults.ini"
)
for entry in "${SKIP_EXT_CASES[@]}"; do
  ext_label="${entry%%:*}"
  ext_path="${entry#*:}"
  P="$(jq -cn --arg f "$ext_path" '{tool_name:"Write",tool_input:{file_path:$f}}')"
  run_hook "$REPO_SPEC" "$P"
  assert_silent "Skipped extension (${ext_label}): exit 0 and empty output"
done

# 9. File path with quotes and backslashes still emits valid JSON without permission keys.
SPECIAL_FILE='special/quote"slash\item.ts'
P="$(jq -cn --arg f "$SPECIAL_FILE" '{tool_name:"Write",tool_input:{file_path:$f}}')"
run_hook "$REPO_SPEC" "$P"
assert_no_permission_keys "Special characters in file path: exit 0, valid JSON, no permission keys"
assert_drift_note "Special characters in file path: preserves note text" "$SPECIAL_FILE" "$SPEC_REL"

# 10. Skipped directories: one case per directory pattern named in the hook.
SKIP_DIR_CASES=(
  "node_modules/:node_modules/unlisted_pkg/index.ts"
  "vendor/:vendor/unlisted_lib/helper.go"
  "dist/:dist/unlisted_out/bundle.js"
  "build/:build/unlisted_art/app.py"
  ".git/:.git/unlisted_dir/script.sh"
  ".claude/:.claude/unlisted_dir/tool.sh"
)
for entry in "${SKIP_DIR_CASES[@]}"; do
  dir_label="${entry%%:*}"
  dir_path="${entry#*:}"
  P="$(jq -cn --arg f "$dir_path" '{tool_name:"Write",tool_input:{file_path:$f}}')"
  run_hook "$REPO_SPEC" "$P"
  assert_silent "Skipped directory (${dir_label}): exit 0 and empty output"
done

# 11. .gsd folder path: unlisted file emits valid JSON without permission keys; listed file stays silent.
P="$(jq -cn --arg f "other/gsd_unlisted.ts" '{tool_name:"Write",tool_input:{file_path:$f}}')"
run_hook "$REPO_GSD" "$P"
assert_no_permission_keys ".gsd unlisted file: exit 0, valid JSON, no permission keys"
assert_drift_note ".gsd unlisted file: preserves note text and PreToolUse event" "other/gsd_unlisted.ts" ".gsd"

P="$(jq -cn --arg f "gsdpkg/listed.ts" '{tool_name:"Write",tool_input:{file_path:$f}}')"
run_hook "$REPO_GSD" "$P"
assert_silent ".gsd listed file: exit 0 and empty output"

# 12. Drift detection appends a structured DRIFT line to the hook log.
DRIFT_BEFORE="$(log_line_count "$DRIFT_LOG")"
P="$(jq -cn --arg f "other/logged_drift.ts" '{tool_name:"Write",tool_input:{file_path:$f}}')"
run_hook "$REPO_SPEC" "$P"
assert_no_permission_keys "Drift log case: exit 0, valid JSON, no permission keys"
assert_drift_logged "Drift log case: appends structured DRIFT entry" "$DRIFT_LOG" "$DRIFT_BEFORE" "other/logged_drift.ts" "$REPO_SPEC"

# 13. Failing last jq call: hook still exits 0 and prints nothing or valid JSON without permission keys.
printf '0' > "$JQ_COUNT_FILE"
P="$(jq -cn --arg f "other/jq_fail_check.ts" '{tool_name:"Write",tool_input:{file_path:$f}}')"
run_hook "$REPO_SPEC" "$P" "$STUB_BIN"
JQ_CALLS="$(cat "$JQ_COUNT_FILE" 2>/dev/null || printf '0')"
if [ "$JQ_CALLS" -ge 2 ]; then
  pass "Last jq failure stub: reached output jq call (calls=$JQ_CALLS)"
else
  fail "Last jq failure stub: output jq call not reached (calls=$JQ_CALLS)"
fi
if [ "$RC" -eq 0 ]; then
  pass "Last jq fails: hook exits 0 without propagating jq status"
else
  fail "Last jq fails: hook propagated non-zero exit status ($RC)"
fi
assert_no_permission_keys "Last jq fails: empty or valid JSON without permission keys, exit 0"

printf '\nResults: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
