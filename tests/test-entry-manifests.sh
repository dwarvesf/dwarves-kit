#!/usr/bin/env bash
# Structural tests for hooks/agy-hooks.json and hooks/devin-hooks.json against hooks/hooks.json.
# shellcheck disable=SC2016

set -uo pipefail

KIT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CLAUDE_HOOKS="$KIT_DIR/hooks/hooks.json"
AGY_HOOKS="$KIT_DIR/hooks/agy-hooks.json"
DEVIN_HOOKS="$KIT_DIR/hooks/devin-hooks.json"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/entry-manifests.XXXXXX")" || exit 1
trap 'rm -rf "$TMP_DIR"' EXIT

PASS=0
FAIL=0

pass() { PASS=$((PASS + 1)); printf 'PASS %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$1"; }

assert_ok() {
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then pass "$name"; else fail "$name"; fi
}

assert_fail() {
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then fail "$name"; else pass "$name"; fi
}

JQ_LIB='
def guard_name:
  ([scan("hooks/[A-Za-z0-9._-]+\\.sh")] | last // "") | sub("^hooks/"; "");
def claude_entries:
  [(.hooks.PreToolUse // [])[] as $g | $g.hooks[]
    | {event:"PreToolUse", matcher:($g.matcher // ""), guard:(.command | guard_name)}] +
  [(.hooks.Stop // [])[] as $g | $g.hooks[]
    | {event:"Stop", matcher:null, guard:(.command | guard_name)}];
def rt_entries($rt):
  if $rt == "agy" then
    [(.devkit.PreToolUse // [])[] as $g | $g.hooks[]
      | {event:"PreToolUse", matcher:$g.matcher, guard:(.command | guard_name),
         command:.command, type:.type, timeout:.timeout}] +
    [(.devkit.Stop // [])[]
      | {event:"Stop", matcher:null, guard:(.command | guard_name),
         command:.command, type:.type, timeout:.timeout}]
  else
    [(.hooks.PreToolUse // [])[] as $g | $g.hooks[]
      | {event:"PreToolUse", matcher:$g.matcher, guard:(.command | guard_name),
         command:.command, type:.type, timeout:.timeout}] +
    [(.hooks.Stop // [])[] as $g | $g.hooks[]
      | {event:"Stop", matcher:$g.matcher, guard:(.command | guard_name),
         command:.command, type:.type, timeout:.timeout}]
  end;
def map_tool($rt):
  if $rt == "agy" then
    if . == "Bash" then ["run_command"]
    elif . == "Read" then ["read_file","view_file"]
    elif . == "Write" then ["write_file"]
    elif . == "Edit" or . == "MultiEdit" then
      ["edit_file","replace_file_content","multi_replace_file_content"]
    elif . == "*" then ["*"]
    else ["UNKNOWN:" + .] end
  else
    if . == "Bash" then ["exec"]
    elif . == "Read" then ["read"]
    elif . == "Write" then ["write"]
    elif . == "Edit" or . == "MultiEdit" then ["edit","apply_patch"]
    elif . == "*" then [""]
    else ["UNKNOWN:" + .] end
  end;
'

check_pair_set() {
  local claude_file="$1" manifest="$2" rt="$3"
  jq -e -n --slurpfile c "$claude_file" --slurpfile m "$manifest" --arg rt "$rt" "$JQ_LIB"'
    ($c[0] | claude_entries | map([.event, .guard]) | sort) as $cp |
    ($m[0] | rt_entries($rt) | map([.event, .guard]) | sort) as $rp |
    ($cp | length) > 0 and ($cp == $rp) and ($rp | length) == ($rp | unique | length)
  '
}

check_matchers() {
  local claude_file="$1" manifest="$2" rt="$3"
  jq -e -n --slurpfile c "$claude_file" --slurpfile m "$manifest" --arg rt "$rt" "$JQ_LIB"'
    ($c[0] | claude_entries | sort_by([.event, .guard])) as $ce |
    ($m[0] | rt_entries($rt) | sort_by([.event, .guard])) as $re |
    ($ce | length) == ($re | length) and
    ([range(0; $ce | length) |
      ($ce[.] as $a | $re[.] as $b |
        $a.event == $b.event and $a.guard == $b.guard and
        if $a.event == "PreToolUse" then
          ($a.matcher | split("|") | map(map_tool($rt)) | add | unique) ==
          ($b.matcher | if . == "" then [""] else split("|") | sort end)
        elif $rt == "agy" then $b.matcher == null
        else $b.matcher == "" end)
    ] | all)
  '
}

check_commands() {
  local manifest="$1" rt="$2"
  jq -e --arg rt "$rt" "$JQ_LIB"'
    ("codex-hook" + "-adapter|" + "agy-hooks" + "\\.sh|" + "devin-hooks" + "\\.sh") as $ban |
    (rt_entries($rt)) as $es |
    ($es | length) > 0 and
    ([$es[] | .event as $ev |
      .type == "command" and .timeout == 30 and
      (.command | test("^bash \"\\$DEVKIT_ROOT/hooks/anchor-root\\.sh\" --runtime " + $rt +
        " --event " + $ev + " \"\\$DEVKIT_ROOT/hooks/[a-z-]+\\.sh\"$")) and
      (.command | test($ban) | not)
    ] | all)
  ' "$manifest"
}

assert_ok "agy-hooks.json exists and is valid JSON" jq -e . "$AGY_HOOKS"
assert_ok "devin-hooks.json exists and is valid JSON" jq -e . "$DEVIN_HOOKS"

assert_ok "agy-hooks.json matches agy schema (devkit, grouped PreToolUse, flat Stop)" jq -e '
  (keys == ["devkit"]) and (.devkit | keys == ["PreToolUse", "Stop"]) and
  ([.devkit.PreToolUse[] | (keys | sort) == ["hooks", "matcher"] and
    (.matcher | type == "string") and (.hooks | type == "array")] | all) and
  ([.devkit.Stop[] | (keys | sort) == ["command", "timeout", "type"]] | all)
' "$AGY_HOOKS"

assert_ok "devin-hooks.json matches Devin schema (hooks, grouped PreToolUse and Stop)" jq -e '
  (keys == ["hooks"]) and (.hooks | keys == ["PreToolUse", "Stop"]) and
  ([.hooks.PreToolUse[], .hooks.Stop[] | (keys | sort) == ["hooks", "matcher"] and
    (.matcher | type == "string") and (.hooks | type == "array")] | all)
' "$DEVIN_HOOKS"

for pair in "agy:$AGY_HOOKS" "devin:$DEVIN_HOOKS"; do
  rt="${pair%%:*}"; mf="${pair#*:}"
  assert_ok "$rt: (event, guard) set equals hooks.json" check_pair_set "$CLAUDE_HOOKS" "$mf" "$rt"
  assert_ok "$rt: matchers cover Claude tools exactly" check_matchers "$CLAUDE_HOOKS" "$mf" "$rt"
  assert_ok "$rt: commands match contract, timeout 30, no legacy names" check_commands "$mf" "$rt"
done

MUTATED="$TMP_DIR/hooks-missing-board-row-gate.json"
jq '.hooks.PreToolUse |= map(.hooks |= map(select(.command | contains("board-row-gate") | not)))' \
  "$CLAUDE_HOOKS" > "$MUTATED"
assert_fail "negative control (agy): removing board-row-gate fails set check" \
  check_pair_set "$MUTATED" "$AGY_HOOKS" agy
assert_fail "negative control (devin): removing board-row-gate fails set check" \
  check_pair_set "$MUTATED" "$DEVIN_HOOKS" devin

echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
