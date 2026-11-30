#!/usr/bin/env bash
# test-context-note-shape.sh -- verifies context-readiness.sh JSON envelope, escaping, cap, and fallbacks.
set -uo pipefail
unset $(git rev-parse --local-env-vars 2>/dev/null) 2>/dev/null || true

KIT_DIR="${KIT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
HOOK="$KIT_DIR/hooks/context-readiness.sh"
HOOKS_JSON="$KIT_DIR/hooks/hooks.json"
JQ_BIN="$(command -v jq 2>/dev/null || true)"
if [ -z "$JQ_BIN" ] || [ ! -x "$JQ_BIN" ]; then
  echo "FAIL jq is required to run this test suite"
  exit 1
fi

SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1
SANDBOX="$(cd "$SANDBOX" && pwd -P)"
cleanup() { chmod -R u+rwx "$SANDBOX" 2>/dev/null || true; rm -rf "$SANDBOX"; }
trap cleanup EXIT

export HOME="$SANDBOX/home"
export XDG_CONFIG_HOME="$SANDBOX/xdg-config"
export XDG_STATE_HOME="$SANDBOX/xdg-state"
export XDG_CACHE_HOME="$SANDBOX/xdg-cache"
export XDG_DATA_HOME="$SANDBOX/xdg-data"
export GIT_CONFIG_GLOBAL="$SANDBOX/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
export CHROME=/nonexistent
unset CLAUDE_PLUGIN_ROOT KIT_LEDGER_DIR DWARVES_KIT_DEBUG

mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME"
git config --file "$GIT_CONFIG_GLOBAL" user.name "Test User"
git config --file "$GIT_CONFIG_GLOBAL" user.email "test@example.com"
git config --file "$GIT_CONFIG_GLOBAL" commit.gpgsign false
git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch master

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'PASS %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$1"; }

# Run the hook in a child with a bounded timeout and reap both child and watchdog.
RUN_RC=0
RUN_OUT=""
run_hook() {
  local dir="$1" path_override="${2:-}" close_stdin="${3:-0}"
  local out_file="$SANDBOX/out.json" pid wpid rc=0
  : > "$out_file"
  if [ "$close_stdin" = "1" ]; then
    (
      cd "$dir" || exit 1
      [ -n "$path_override" ] && export PATH="$path_override"
      exec "$BASH" "$HOOK" <&-
    ) >"$out_file" 2>/dev/null &
  else
    (
      cd "$dir" || exit 1
      [ -n "$path_override" ] && export PATH="$path_override"
      exec "$BASH" "$HOOK" </dev/null
    ) >"$out_file" 2>/dev/null &
  fi
  pid=$!
  (
    i=0
    while [ "$i" -lt 150 ]; do
      kill -0 "$pid" 2>/dev/null || exit 0
      sleep 0.1
      i=$((i + 1))
    done
    kill "$pid" 2>/dev/null || true
  ) &
  wpid=$!
  wait "$pid" 2>/dev/null || rc=$?
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
  RUN_RC="$rc"
  RUN_OUT="$(cat "$out_file")"
}

# Verify exit 0, strict SessionStart envelope with no extra keys, and length <= 400.
check_shape() {
  local label="$1" expected_event="$2"
  if [ "$RUN_RC" -ne 0 ]; then
    bad "$label (exit=$RUN_RC)"
    return 1
  fi
  if printf '%s' "$RUN_OUT" | "$JQ_BIN" -e --arg ev "$expected_event" '
      type == "object"
      and (keys | sort) == ["hookSpecificOutput"]
      and (.hookSpecificOutput | type == "object")
      and ((.hookSpecificOutput | keys | sort) == ["additionalContext", "hookEventName"])
      and (.hookSpecificOutput.hookEventName == $ev)
      and (.hookSpecificOutput.additionalContext | type == "string")
      and ((.hookSpecificOutput.additionalContext | length) > 0)
      and ((.hookSpecificOutput.additionalContext | length) <= 400)
    ' >/dev/null 2>&1; then
    ok "$label: valid SessionStart JSON shape"
    return 0
  else
    bad "$label: bad JSON shape (got: $(printf '%s' "$RUN_OUT" | head -c 200))"
    return 1
  fi
}

check_ctx_has() {
  local label="$1" needle="$2"
  if printf '%s' "$RUN_OUT" | "$JQ_BIN" -e --arg s "$needle" '
      .hookSpecificOutput.additionalContext | type == "string" and contains($s)
    ' >/dev/null 2>&1; then
    ok "$label"
  else
    bad "$label (missing '$needle')"
  fi
}

check_ctx_lacks() {
  local label="$1" needle="$2"
  if printf '%s' "$RUN_OUT" | "$JQ_BIN" -e --arg s "$needle" '
      .hookSpecificOutput.additionalContext | type == "string" and (contains($s) | not)
    ' >/dev/null 2>&1; then
    ok "$label"
  else
    bad "$label (unexpected '$needle')"
  fi
}

check_empty_obj() {
  local label="$1"
  if [ "$RUN_RC" -eq 0 ] && printf '%s' "$RUN_OUT" | "$JQ_BIN" -e '
      type == "object" and (keys | length) == 0
    ' >/dev/null 2>&1; then
    ok "$label"
  else
    bad "$label (rc=$RUN_RC out=$(printf '%s' "$RUN_OUT" | head -c 160))"
  fi
}

mkrepo() {
  local dir="$1" br="${2:-master}"
  mkdir -p "$dir"
  git init -q -b "$br" "$dir"
  printf '# Repo\n' > "$dir/CLAUDE.md"
  git -C "$dir" add CLAUDE.md
  git -C "$dir" commit -qm init
}

# 1. Event wired in hooks/hooks.json matches SessionStart.
EVENT_NAME="$("$JQ_BIN" -r '
  .hooks | to_entries[]
  | select(.value[].hooks[].command | contains("context-readiness.sh"))
  | .key
' "$HOOKS_JSON" 2>/dev/null | head -n 1)"
if [ "$EVENT_NAME" = "SessionStart" ]; then
  ok "hooks.json wires context-readiness.sh under SessionStart"
else
  bad "hooks.json event lookup (got '$EVENT_NAME')"
  EVENT_NAME="SessionStart"
fi

# 2. All text kinds: clean repo, missing CLAUDE.md, adopted AGENTS.md, board queue, spec states, package.json.
R_CLEAN="$SANDBOX/r-clean"
mkrepo "$R_CLEAN" main
run_hook "$R_CLEAN"
check_shape "clean repo no spec" "$EVENT_NAME"
check_ctx_has "clean repo starts with prefix" "[dwarves-kit] "
check_ctx_has "clean repo reports branch" "branch:main "
check_ctx_lacks "clean repo has no dirty token" "dirty:"
check_ctx_has "clean repo suggests next without spec" "no spec found; state the task"
check_ctx_lacks "clean repo with CLAUDE.md has no CLAUDE.md warning" "No CLAUDE.md"

R_NOCL="$SANDBOX/r-nocl"
mkrepo "$R_NOCL" main
rm -f "$R_NOCL/CLAUDE.md"
run_hook "$R_NOCL"
check_shape "missing CLAUDE.md and dirty" "$EVENT_NAME"
check_ctx_has "missing CLAUDE.md warns" "No CLAUDE.md in project root."
check_ctx_has "dirty repo reports dirty count" "dirty:1 "

printf '<!-- kit:adopt -->\n' > "$R_NOCL/AGENTS.md"
run_hook "$R_NOCL"
check_shape "adopted AGENTS.md" "$EVENT_NAME"
check_ctx_lacks "adopted AGENTS.md suppresses CLAUDE.md warning" "No CLAUDE.md"

printf '<!-- kit:agents-pointer v1 -->\n' > "$R_NOCL/AGENTS.md"
run_hook "$R_NOCL"
check_shape "pointer AGENTS.md" "$EVENT_NAME"
check_ctx_lacks "pointer AGENTS.md suppresses CLAUDE.md warning" "No CLAUDE.md"

R_BOARD="$SANDBOX/r-board"
mkrepo "$R_BOARD" main
mkdir -p "$R_BOARD/_meta"
printf '| ID-001 | item one | queued |\n| ID-002 | item two | queued (p1) |\n| ID-003 | done | shipped |\n' > "$R_BOARD/_meta/BACKLOG.md"
run_hook "$R_BOARD"
check_shape "board queue" "$EVENT_NAME"
check_ctx_has "board queue reports count" "board:2q "
check_ctx_has "board queue suggests assign" "2 queued on the board; state the task, or /kit:assign --next"

R_DRAFT="$SANDBOX/r-draft"
mkrepo "$R_DRAFT" main
mkdir -p "$R_DRAFT/docs/specs"
printf 'Status: DRAFT\n' > "$R_DRAFT/docs/specs/SPEC-001-draft.md"
run_hook "$R_DRAFT"
check_shape "DRAFT spec" "$EVENT_NAME"
check_ctx_has "DRAFT reports status" "spec:DRAFT "
check_ctx_has "DRAFT suggests validate" "spec is DRAFT; say 'validate it'"

R_VAL_WIP="$SANDBOX/r-val-wip"
mkrepo "$R_VAL_WIP" main
mkdir -p "$R_VAL_WIP/docs/specs"
printf 'Status: VALIDATED\n- [x] one\n- [ ] two\n' > "$R_VAL_WIP/docs/specs/SPEC-001-wip.md"
run_hook "$R_VAL_WIP"
check_shape "VALIDATED in progress" "$EVENT_NAME"
check_ctx_has "VALIDATED reports status and tasks" "spec:VALIDATED tasks:1/2 "
check_ctx_has "VALIDATED in progress suggests continue" "tasks in progress; say 'continue'"

R_VAL_DONE="$SANDBOX/r-val-done"
mkrepo "$R_VAL_DONE" main
mkdir -p "$R_VAL_DONE/docs/specs"
printf 'Status: VALIDATED\n- [x] one\n- [x] two\n' > "$R_VAL_DONE/docs/specs/SPEC-001-done.md"
run_hook "$R_VAL_DONE"
check_shape "VALIDATED all done" "$EVENT_NAME"
check_ctx_has "VALIDATED all done reports tasks" "tasks:2/2 "
check_ctx_has "VALIDATED all done suggests review" "all tasks done; say 'review it'"

printf '\n## Review\nLooks good.\n' >> "$R_VAL_DONE/docs/specs/SPEC-001-done.md"
run_hook "$R_VAL_DONE"
check_shape "VALIDATED done and reviewed" "$EVENT_NAME"
check_ctx_has "VALIDATED reviewed suggests ship" "all tasks done and reviewed; say 'ship it'"

R_APPR="$SANDBOX/r-appr"
mkrepo "$R_APPR" main
mkdir -p "$R_APPR/docs/specs"
printf 'Status: APPROVED\n- [ ] one\n' > "$R_APPR/docs/specs/SPEC-001-appr.md"
run_hook "$R_APPR"
check_shape "APPROVED spec" "$EVENT_NAME"
check_ctx_has "APPROVED reports status and tasks" "spec:APPROVED tasks:0/1 "

R_AMBIG="$SANDBOX/r-ambig"
mkrepo "$R_AMBIG" main
mkdir -p "$R_AMBIG/docs/specs"
printf 'Status: DRAFT\n' > "$R_AMBIG/docs/specs/SPEC-001-one.md"
printf 'Status: DRAFT\n' > "$R_AMBIG/docs/specs/SPEC-002-two.md"
run_hook "$R_AMBIG"
check_shape "ambiguous specs" "$EVENT_NAME"
check_ctx_has "ambiguous lists both ids" "spec:ambiguous(SPEC-001,SPEC-002) "
check_ctx_has "ambiguous suggests disambiguate" "multiple live specs, no branch match"

R_PKG="$SANDBOX/r-pkg"
mkrepo "$R_PKG" main
printf '{"name":"demo"}\n' > "$R_PKG/package.json"
run_hook "$R_PKG"
check_shape "package.json without test" "$EVENT_NAME"
check_ctx_has "package.json without test warns" "No test script in package.json."

printf '{"name":"demo","scripts":{"test":"echo ok"}}\n' > "$R_PKG/package.json"
run_hook "$R_PKG"
check_shape "package.json with test" "$EVENT_NAME"
check_ctx_lacks "package.json with test suppresses warning" "No test script in package.json."

# 3. Spec name with quote, backslash, newline, and non-ASCII letter.
R_SPEC_CHARS="$SANDBOX/r-spec-chars"
mkrepo "$R_SPEC_CHARS" main
mkdir -p "$R_SPEC_CHARS/docs/specs"
printf 'Status: DRAFT\n' > "$R_SPEC_CHARS/docs/specs/SPEC-a\"b\\c
é.md"
printf 'Status: DRAFT\n' > "$R_SPEC_CHARS/docs/specs/SPEC-other.md"
run_hook "$R_SPEC_CHARS"
check_shape "special-char spec name" "$EVENT_NAME"
check_ctx_has "special-char spec preserves quote and backslash" 'SPEC-a"b\c'
check_ctx_has "special-char spec preserves non-ASCII letter" "é.md"

# 4. jq missing: clean PATH containing required utilities except jq.
NOJQ_BIN="$SANDBOX/nojq-bin"
mkdir -p "$NOJQ_BIN"
for tool in bash git awk grep head wc tr find dirname basename cut paste mktemp cp mv rm cat sed id env sh; do
  tpath="$(command -v "$tool" 2>/dev/null || true)"
  if [ -n "$tpath" ] && [ -x "$tpath" ]; then
    ln -sf "$tpath" "$NOJQ_BIN/$tool"
  fi
done
if PATH="$NOJQ_BIN" command -v jq >/dev/null 2>&1; then
  bad "jq missing setup failed: jq still reachable"
else
  run_hook "$R_CLEAN" "$NOJQ_BIN"
  check_empty_obj "jq missing prints {} and exits 0"
fi

# 5. jq failing: stub exits 1 (silent and noisy variants).
BADJQ_BIN="$SANDBOX/badjq-bin"
mkdir -p "$BADJQ_BIN"
printf '#!/bin/sh\nexit 1\n' > "$BADJQ_BIN/jq"
chmod +x "$BADJQ_BIN/jq"
run_hook "$R_CLEAN" "$BADJQ_BIN:$PATH"
check_empty_obj "jq failing stub prints {} and exits 0"

printf '#!/bin/sh\nprintf "partial"\nexit 1\n' > "$BADJQ_BIN/jq"
run_hook "$R_CLEAN" "$BADJQ_BIN:$PATH"
check_empty_obj "jq noisy failing stub prints {} and exits 0"

# 6. Folder that is no repository.
D_NOREPO="$SANDBOX/not-a-repo"
mkdir -p "$D_NOREPO"
printf '# Notes\n' > "$D_NOREPO/CLAUDE.md"
printf '{"name":"plain"}\n' > "$D_NOREPO/package.json"
run_hook "$D_NOREPO"
check_shape "folder that is no repository" "$EVENT_NAME"
check_ctx_lacks "non-repo omits branch token" "branch:"
check_ctx_has "non-repo still reports package.json warning" "No test script in package.json."

# 7. Empty folder.
D_EMPTY="$SANDBOX/empty-folder"
mkdir -p "$D_EMPTY"
run_hook "$D_EMPTY"
check_shape "empty folder" "$EVENT_NAME"
check_ctx_has "empty folder warns missing CLAUDE.md" "No CLAUDE.md in project root."
check_ctx_has "empty folder reports no spec" "no spec found"
check_ctx_lacks "empty folder omits branch token" "branch:"

# 8. 60 source files (unindexed and with cbm artifacts: neither warning nor cbm:indexed).
R_SRC60="$SANDBOX/r-src60"
mkrepo "$R_SRC60" main
mkdir -p "$R_SRC60/src"
i=1
while [ "$i" -le 60 ]; do
  : > "$R_SRC60/src/f${i}.ts"
  i=$((i + 1))
done
run_hook "$R_SRC60"
check_shape "60 source files unindexed" "$EVENT_NAME"
check_ctx_lacks "60 source files omits missing-index warning" "50+ source files"
check_ctx_lacks "60 source files omits codebase-memory-mcp ask" "codebase-memory-mcp"
check_ctx_lacks "60 source files omits cbm:indexed" "cbm:indexed"

mkdir -p "$R_SRC60/.codebase-memory" "$HOME/.cache/codebase-memory-mcp"
: > "$R_SRC60/.codebase-memory.db"
run_hook "$R_SRC60"
check_shape "60 source files with cbm artifacts" "$EVENT_NAME"
check_ctx_lacks "60 source files with cbm artifacts omits cbm:indexed" "cbm:indexed"
check_ctx_lacks "60 source files with cbm artifacts omits missing-index warning" "50+ source files"
check_ctx_lacks "60 source files with cbm artifacts omits codebase-memory-mcp ask" "codebase-memory-mcp"

# 8b. Branch-token match carries spec status only (no tasks count, no next sentence).
R_MASTER_TOK="$SANDBOX/r-master-tok"
mkrepo "$R_MASTER_TOK" master
mkdir -p "$R_MASTER_TOK/docs/specs"
printf 'Status: VALIDATED\n- [x] done\n' > "$R_MASTER_TOK/docs/specs/SPEC-001-master-cleanup.md"
printf 'Status: DRAFT\n' > "$R_MASTER_TOK/docs/specs/SPEC-002-other.md"
run_hook "$R_MASTER_TOK"
check_shape "master branch-token match" "$EVENT_NAME"
check_ctx_has "master branch-token match keeps spec status" "spec:VALIDATED "
check_ctx_has "master branch-token match keeps branch" "branch:master "
check_ctx_lacks "master branch-token match omits review it" "review it"
check_ctx_lacks "master branch-token match omits tasks count" "tasks:"
check_ctx_lacks "master branch-token match omits next sentence" "next:"

R_TOK_FEAT="$SANDBOX/r-tok-feat"
mkrepo "$R_TOK_FEAT" master
git -C "$R_TOK_FEAT" checkout -q -b feat/gate-cleanup
mkdir -p "$R_TOK_FEAT/docs/specs"
printf 'Status: VALIDATED\n- [x] one\n- [ ] two\n' > "$R_TOK_FEAT/docs/specs/SPEC-001-gate.md"
printf 'Status: DRAFT\n' > "$R_TOK_FEAT/docs/specs/SPEC-002-other.md"
run_hook "$R_TOK_FEAT"
check_shape "feature branch-token match VALIDATED" "$EVENT_NAME"
check_ctx_has "feature branch-token match keeps spec status" "spec:VALIDATED "
check_ctx_lacks "feature branch-token match omits tasks count" "tasks:"
check_ctx_lacks "feature branch-token match omits next sentence" "next:"

printf 'Status: DRAFT\n' > "$R_TOK_FEAT/docs/specs/SPEC-001-gate.md"
run_hook "$R_TOK_FEAT"
check_shape "feature branch-token match DRAFT" "$EVENT_NAME"
check_ctx_has "feature branch-token match DRAFT keeps spec status" "spec:DRAFT "
check_ctx_lacks "feature branch-token match DRAFT omits next sentence" "next:"

# Exact slug match (kind=name) still emits tasks count and next sentence.
git -C "$R_TOK_FEAT" checkout -q -b feat/gate
printf 'Status: VALIDATED\n- [x] one\n- [ ] two\n' > "$R_TOK_FEAT/docs/specs/SPEC-001-gate.md"
run_hook "$R_TOK_FEAT"
check_shape "exact slug match" "$EVENT_NAME"
check_ctx_has "exact slug match reports tasks count" "spec:VALIDATED tasks:1/2 "
check_ctx_has "exact slug match reports next sentence" "next: tasks in progress; say 'continue'"

# 8c. Spec branch with no task list emits no tasks:0/0 and no continue sentence.
R_NOTASKS="$SANDBOX/r-notasks"
mkrepo "$R_NOTASKS" master
git -C "$R_NOTASKS" checkout -q -b feat/notasks
mkdir -p "$R_NOTASKS/docs/specs"
printf 'Status: VALIDATED\nSummary without checkboxes.\n' > "$R_NOTASKS/docs/specs/SPEC-001-notasks.md"
run_hook "$R_NOTASKS"
check_shape "spec branch VALIDATED without tasks" "$EVENT_NAME"
check_ctx_has "spec branch without tasks keeps spec status" "spec:VALIDATED "
check_ctx_lacks "spec branch without tasks omits tasks:0/0" "tasks:"
check_ctx_lacks "spec branch without tasks omits continue" "continue"
check_ctx_lacks "spec branch without tasks omits next sentence" "next:"

printf 'Status: APPROVED\nSummary without checkboxes.\n' > "$R_NOTASKS/docs/specs/SPEC-001-notasks.md"
run_hook "$R_NOTASKS"
check_shape "spec branch APPROVED without tasks" "$EVENT_NAME"
check_ctx_has "spec branch APPROVED without tasks keeps spec status" "spec:APPROVED "
check_ctx_lacks "spec branch APPROVED without tasks omits tasks:0/0" "tasks:"
check_ctx_lacks "spec branch APPROVED without tasks omits next sentence" "next:"

printf 'Status: VALIDATED\n## Review\nLooks good.\n' > "$R_NOTASKS/docs/specs/SPEC-001-notasks.md"
run_hook "$R_NOTASKS"
check_shape "spec branch reviewed without tasks" "$EVENT_NAME"
check_ctx_has "spec branch reviewed without tasks keeps spec status" "spec:VALIDATED "
check_ctx_lacks "spec branch reviewed without tasks omits tasks" "tasks:"
check_ctx_lacks "spec branch reviewed without tasks omits next sentence" "next:"

# 9. 2,000+ character text (ASCII and multi-byte UTF-8 across character 397).
R_LONG_ASCII="$SANDBOX/r-long-ascii"
mkrepo "$R_LONG_ASCII" main
mkdir -p "$R_LONG_ASCII/docs/specs"
PAD_A="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
i=1
while [ "$i" -le 25 ]; do
  printf 'Status: DRAFT\n' > "$R_LONG_ASCII/docs/specs/SPEC-long-${i}-${PAD_A}.md"
  i=$((i + 1))
done
run_hook "$R_LONG_ASCII"
check_shape "2,000+ char ASCII text" "$EVENT_NAME"
if printf '%s' "$RUN_OUT" | "$JQ_BIN" -e '
    .hookSpecificOutput.additionalContext
    | length == 400 and endswith("...") and startswith("[dwarves-kit] ")
  ' >/dev/null 2>&1; then
  ok "2,000+ char ASCII text capped at 400 chars ending with ..."
else
  bad "2,000+ char ASCII cap check failed (len=$(printf '%s' "$RUN_OUT" | "$JQ_BIN" -r '.hookSpecificOutput.additionalContext | length' 2>/dev/null || echo err))"
fi

R_LONG_UTF8="$SANDBOX/r-long-utf8"
mkrepo "$R_LONG_UTF8" main
mkdir -p "$R_LONG_UTF8/docs/specs"
PAD_U="éééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééé"
i=1
while [ "$i" -le 25 ]; do
  printf 'Status: DRAFT\n' > "$R_LONG_UTF8/docs/specs/SPEC-utf-${i}-${PAD_U}.md"
  i=$((i + 1))
done
run_hook "$R_LONG_UTF8"
check_shape "2,000+ char UTF-8 text" "$EVENT_NAME"
if printf '%s' "$RUN_OUT" | "$JQ_BIN" -e '
    .hookSpecificOutput.additionalContext
    | length == 400 and endswith("...") and (contains("\ufffd") | not) and contains("é")
  ' >/dev/null 2>&1; then
  ok "2,000+ char UTF-8 text cut on character border at 400 chars with ..."
else
  bad "2,000+ char UTF-8 cap check failed"
fi

# 9b. Exact boundary: 400 chars is not cut; 401 chars is cut to 400 with ...
R_BOUND="$SANDBOX/r-bound"
mkrepo "$R_BOUND" main
SEG144="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
SEG143="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
git -C "$R_BOUND" checkout -q -b "x/${SEG144}/${SEG143}"
run_hook "$R_BOUND"
check_shape "exact 400 char boundary" "$EVENT_NAME"
if printf '%s' "$RUN_OUT" | "$JQ_BIN" -e '
    .hookSpecificOutput.additionalContext
    | length == 400 and (endswith("...") | not)
  ' >/dev/null 2>&1; then
  ok "exact 400 char text is not truncated"
else
  bad "exact 400 char text check failed"
fi

git -C "$R_BOUND" checkout -q -b "x/${SEG144}/${SEG144}"
run_hook "$R_BOUND"
check_shape "exact 401 char boundary" "$EVENT_NAME"
if printf '%s' "$RUN_OUT" | "$JQ_BIN" -e '
    .hookSpecificOutput.additionalContext
    | length == 400 and endswith("...")
  ' >/dev/null 2>&1; then
  ok "401 char text is truncated to 400 chars ending with ..."
else
  bad "401 char text check failed"
fi

# 10. Stdin closed.
run_hook "$R_CLEAN" "" 1
check_shape "stdin closed" "$EVENT_NAME"
check_ctx_has "stdin closed still returns branch" "branch:main "

echo
echo "pass=$PASS fail=$FAIL"
[ "$FAIL" -eq 0 ]
