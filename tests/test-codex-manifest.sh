#!/usr/bin/env bash
# Structural tests for hooks/codex-hooks.json against hooks/hooks.json: the (event, guard) set,
# each guard's Codex matcher, and the exact entry call (runtime, event, guard) of every command.
# shellcheck disable=SC2016

set -uo pipefail

KIT_DIR="${KIT_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
CLAUDE_HOOKS="$KIT_DIR/hooks/hooks.json"
CODEX_HOOKS="${CODEX_HOOKS_FILE:-$KIT_DIR/hooks/codex-hooks.json}"

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); printf 'PASS %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$1"; }
assert_ok() { local name="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$name"; else fail "$name"; fi; }
assert_fail() { local name="$1"; shift; if "$@" >/dev/null 2>&1; then fail "$name"; else pass "$name"; fi; }

JQ_LIB='
def guard_name: ([scan("hooks/[A-Za-z0-9._-]+\\.sh")] | last // "") | sub("^hooks/"; "");
def entries($ev): [(.hooks[$ev] // [])[] as $g | $g.hooks[]
  | {event:$ev, matcher:($g.matcher // ""), guard:(.command | guard_name), command:.command, timeout:.timeout}];
def all_entries: entries("PreToolUse") + entries("Stop");
def codex_tools: if . == "Bash" then ["Bash"] elif . == "Read" then []
  elif . == "Edit" or . == "Write" or . == "MultiEdit" then ["apply_patch"]
  elif . == "*" then ["*"] else ["UNKNOWN:" + .] end;
'

check_pair_set() { # claude codex
  jq -e -n --slurpfile c "$1" --slurpfile m "$2" "$JQ_LIB"'
    ($c[0] | all_entries | map([.event, .guard]) | sort) as $cp
    | ($m[0] | all_entries | map([.event, .guard]) | sort) as $mp
    | ($cp | length) > 0 and $cp == $mp and ($mp | length) == ($mp | unique | length)'
}

check_matchers() { # claude codex
  jq -e -n --slurpfile c "$1" --slurpfile m "$2" "$JQ_LIB"'
    ($c[0] | all_entries | sort_by([.event, .guard])) as $ce
    | ($m[0] | all_entries | sort_by([.event, .guard])) as $me
    | ($ce | length) == ($me | length) and
      ([range(0; $ce | length) | $ce[.] as $a | $me[.] as $b
        | $a.event == $b.event and $a.guard == $b.guard and
          if $a.event == "PreToolUse"
          then ($a.matcher | split("|") | map(codex_tools) | add | unique) == ($b.matcher | split("|") | sort)
          else $b.matcher == "" end] | all)'
}

check_commands() { # codex
  jq -e "$JQ_LIB"'
    all_entries as $es
    | ($es | length) > 0 and
      ([$es[] | .event as $ev | .guard as $g
        | .timeout == 30 and
          (.command | test("; exec bash \"\\$\\{PLUGIN_ROOT\\}/hooks/anchor-root\\.sh\" --runtime codex --event "
            + $ev + " \"\\$\\{PLUGIN_ROOT\\}/hooks/" + ($g | gsub("\\."; "\\.")) + "\"$")) and
          (.command | test("codex-hook" + "-adapter") | not)] | all)' "$1"
}

assert_ok "codex-hooks.json is valid JSON" jq -e . "$CODEX_HOOKS"
assert_ok "codex: (event, guard) set equals hooks.json" check_pair_set "$CLAUDE_HOOKS" "$CODEX_HOOKS"
assert_ok "codex: matchers cover the Claude tools Codex has" check_matchers "$CLAUDE_HOOKS" "$CODEX_HOOKS"
assert_ok "codex: every command execs the entry as codex with its own event and guard" check_commands "$CODEX_HOOKS"

# Negative controls: each fault drops a guard on Codex and must fail a check.
drop_safety() { jq '.hooks.PreToolUse |= map(.hooks |= map(select(.command | contains("/hooks/safety-gate.sh") | not)))' "$CODEX_HOOKS"; }
bad_matcher() { jq '(.hooks.PreToolUse[] | select(.matcher == "Bash") | .matcher) |= "Bsh"' "$CODEX_HOOKS"; }
bad_runtime() { jq '(.hooks.PreToolUse[].hooks[] | select(.command | contains("/hooks/safety-gate.sh")) | .command) |= sub("--runtime codex"; "--runtime agy")' "$CODEX_HOOKS"; }
bad_event() { jq '(.hooks.PreToolUse[].hooks[] | select(.command | contains("/hooks/secrets-guard.sh")) | .command) |= sub("--event PreToolUse"; "--event Stop")' "$CODEX_HOOKS"; }
assert_fail "negative control: dropping safety-gate fails the set check" check_pair_set "$CLAUDE_HOOKS" <(drop_safety)
assert_fail "negative control: a Bash matcher typo fails the matcher check" check_matchers "$CLAUDE_HOOKS" <(bad_matcher)
assert_fail "negative control: --runtime agy fails the command check" check_commands <(bad_runtime)
assert_fail "negative control: secrets-guard as Stop fails the command check" check_commands <(bad_event)

echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
