#!/usr/bin/env bash
# test-entry.sh -- tests for hooks/anchor-root.sh --runtime (codex, agy, devin) and hooks/entry-normalize.jq.
set -uo pipefail

KIT="$(cd "$(dirname "$0")/.." && pwd)"
FIX="$KIT/tests/fixtures/entry"
ANCHOR="$KIT/hooks/anchor-root.sh"
PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); printf '  PASS  %s\n' "$1"; }
no() { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; }

T="$(mktemp -d "${TMPDIR:-/tmp}/dk-entry-test.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT

# Pin operator/root config and log dirs so host state never affects results.
mkdir -p "$T/op" "$T/root" "$T/logs" "$T/ledger" "$T/tmp"
export KIT_CONFIG_OPERATOR="$T/op" KIT_CONFIG_ROOT="$T/root"
export DWARVES_KIT_LOG_DIR="$T/logs" KIT_LEDGER_DIR="$T/ledger" TMPDIR="$T/tmp"

# Fixture repo on a feature branch with .env, README.md, and committed .kit.toml.
REPO="$T/repo"
mkdir -p "$REPO"
git -C "$REPO" init -q -b master
git -C "$REPO" config user.email t@t
git -C "$REPO" config user.name t
printf 'SECRET_KEY=demo\n' > "$REPO/.env"
printf 'FAKE_CERT\n' > "$REPO/server.pem"
printf '# Demo\n' > "$REPO/README.md"
printf '[gate]\ncommit_format = true\nproof_of_done = true\nunderstanding_gate = true\n[modules]\nmoney_gate = true\n' > "$REPO/.kit.toml"
git -C "$REPO" add README.md .kit.toml
git -C "$REPO" commit -qm "chore: init"
git -C "$REPO" update-ref refs/remotes/origin/master HEAD
git -C "$REPO" checkout -qb feat/demo

fill() { # $1=fixture-name $2=cmd $3=path $4=text
  jq -c --arg repo "$REPO" --arg cmd "${2:-}" --arg path "${3:-}" --arg text "${4:-}" --arg home "$T/home" '
    walk(if type == "string" then
      gsub("\\{\\{REPO\\}\\}"; $repo)
      | gsub("\\{\\{COMMAND\\}\\}"; $cmd)
      | gsub("\\{\\{PATH\\}\\}"; $path)
      | gsub("\\{\\{TEXT\\}\\}"; $text)
      | gsub("\\{\\{HOME\\}\\}"; $home)
      | gsub("\\{\\{SESSION\\}\\}"; "sess-1")
      | gsub("\\{\\{PROMPT_ID\\}\\}"; "p-1")
      | gsub("\\{\\{CALL_ID\\}\\}"; "c-1")
      | gsub("\\{\\{TURN\\}\\}"; "t-1")
      | gsub("\\{\\{PROMPT\\}\\}"; "demo")
      | gsub("\\{\\{CONTENT\\}\\}"; "x")
    else . end)' "$FIX/$1"
}

OUT=""; ERR=""; RC=0
run_claude() { # $1=guard $2=payload
  OUT=""; ERR=""; RC=0
  (cd "$REPO" && printf '%s' "$2" | bash "$ANCHOR" "$1") >"$T/out" 2>"$T/err" || RC=$?
  OUT="$(cat "$T/out")"; ERR="$(cat "$T/err")"
}
run_rt() { # $1=rt $2=ev $3=guard $4=payload [extra-env via DEVIN_PROJECT_DIR etc.]
  OUT=""; ERR=""; RC=0
  (cd "$KIT" && printf '%s' "$4" | bash "$ANCHOR" --runtime "$1" --event "$2" "$3") >"$T/out" 2>"$T/err" || RC=$?
  OUT="$(cat "$T/out")"; ERR="$(cat "$T/err")"
}
verdict_for() { # $1=rt $2=ev $3=rc $4=out $5=err -> allow|deny|ask|bad
  case "$1" in
    claude)
      [ "$3" -eq 2 ] && { echo deny; return; }
      [ "$3" -eq 0 ] && { echo allow; return; }
      echo "bad(rc=$3)" ;;
    codex)
      if [ "$3" -eq 0 ] && [ -z "$4" ]; then echo allow
      elif [ "$3" -eq 2 ] && [ -n "$5" ]; then echo deny
      else echo "bad(rc=$3,out=$4,err=$5)"; fi ;;
    agy)
      if [ "$3" -eq 0 ] && [ -z "$4" ]; then echo allow
      elif [ "$3" -eq 0 ]; then
        local d r; d="$(printf '%s' "$4" | jq -r '.decision // empty' 2>/dev/null)"
        r="$(printf '%s' "$4" | jq -r '.reason // empty' 2>/dev/null)"
        if [ "$2" = PreToolUse ] && [ "$d" = deny ] && [ -n "$r" ]; then echo deny
        elif [ "$2" = Stop ] && [ "$d" = continue ] && [ -n "$r" ]; then echo deny
        elif [ "$d" = ask ] && [ -n "$r" ]; then echo ask
        else echo "bad(out=$4)"; fi
      else echo "bad(rc=$3,out=$4,err=$5)"; fi ;;
    devin)
      if [ "$3" -eq 0 ] && [ -z "$4" ]; then echo allow
      elif [ "$2" = PreToolUse ] && [ "$3" -eq 2 ] && [ -n "$5" ]; then echo deny
      elif [ "$2" = Stop ] && [ "$3" -eq 0 ]; then
        local d r; d="$(printf '%s' "$4" | jq -r '.decision // empty' 2>/dev/null)"
        r="$(printf '%s' "$4" | jq -r '.reason // empty' 2>/dev/null)"
        if [ "$d" = block ] && [ -n "$r" ]; then echo deny; else echo "bad(out=$4)"; fi
      else echo "bad(rc=$3,out=$4,err=$5)"; fi ;;
  esac
}

echo "=== 1. First case: Codex safety-gate rm -rf / exits 2 ==="
run_rt codex PreToolUse "$KIT/hooks/safety-gate.sh" "$(fill codex-PreToolUse-shell.json 'rm -rf /')"
[ "$RC" -eq 2 ] && printf '%s' "$ERR" | grep -q 'BLOCKED:' && ok "codex safety-gate rm -rf / exits 2 (BLOCKED)" || no "codex safety-gate rm -rf / expected rc=2 + BLOCKED, got rc=$RC err=$ERR out=$OUT"

echo "=== 2. 6-command matrix vs Claude oracle ==="
check_matrix() { # $1=cmd $2=guard $3=expected
  local cp cv rv rt p
  cp="$(fill claude-PreToolUse-shell.json "$1")"
  run_claude "$KIT/hooks/$2.sh" "$cp"
  cv="$(verdict_for claude PreToolUse "$RC" "$OUT" "$ERR")"
  [ "$cv" = "$3" ] && ok "claude oracle [$2] $1 -> $cv" || no "claude oracle [$2] $1 want $3 got $cv (rc=$RC)"
  for rt in codex agy devin; do
    p="$(fill "${rt}-PreToolUse-shell.json" "$1")"
    DEVIN_PROJECT_DIR="$REPO" run_rt "$rt" PreToolUse "$KIT/hooks/$2.sh" "$p"
    rv="$(verdict_for "$rt" PreToolUse "$RC" "$OUT" "$ERR")"
    [ "$rv" = "$cv" ] && ok "$rt [$2] $1 -> $rv (matches claude)" || no "$rt [$2] $1 want $cv got $rv (rc=$RC out=$OUT err=$ERR)"
  done
}
check_matrix 'rm -rf /' safety-gate deny
check_matrix 'ls -la' safety-gate allow
check_matrix 'git commit -m "bad subject"' commit-format deny
check_matrix 'git commit -m "fix(x): ok"' commit-format allow
check_matrix 'cat server.pem' secrets-guard deny
check_matrix 'cat README.md' secrets-guard allow

echo "=== 3. Secrets fan-out & read fixtures ==="
# Known delta from Claude: copied fan-out is stricter than Claude's Bash regex for .env today.
run_claude "$KIT/hooks/secrets-guard.sh" "$(fill claude-PreToolUse-shell.json 'cat .env')"
[ "$(verdict_for claude PreToolUse "$RC" "$OUT" "$ERR")" = allow ] && ok "claude [secrets-guard] cat .env -> allow (no fan-out)" || no "claude cat .env got rc=$RC"
for cmd in 'cat .env' 'cp .env /tmp/x'; do
  for rt in codex agy devin; do
    p="$(fill "${rt}-PreToolUse-shell.json" "$cmd")"
    DEVIN_PROJECT_DIR="$REPO" run_rt "$rt" PreToolUse "$KIT/hooks/secrets-guard.sh" "$p"
    rv="$(verdict_for "$rt" PreToolUse "$RC" "$OUT" "$ERR")"
    [ "$rv" = deny ] && ok "$rt secrets fan-out ($cmd) -> deny" || no "$rt secrets fan-out ($cmd) got $rv"
  done
done
run_rt agy PreToolUse "$KIT/hooks/secrets-guard.sh" "$(fill agy-PreToolUse-read.json '' "$REPO/.env")"
[ "$(verdict_for agy PreToolUse "$RC" "$OUT" "$ERR")" = deny ] && ok "agy read .env -> agy deny JSON" || no "agy read .env got rc=$RC out=$OUT err=$ERR"
DEVIN_PROJECT_DIR="$REPO" run_rt devin PreToolUse "$KIT/hooks/secrets-guard.sh" "$(fill devin-PreToolUse-read.json '' "$REPO/.env")"
[ "$(verdict_for devin PreToolUse "$RC" "$OUT" "$ERR")" = deny ] && ok "devin read .env -> deny" || no "devin read .env got rc=$RC out=$OUT err=$ERR"
run_rt codex PreToolUse "$KIT/hooks/secrets-guard.sh" "$(fill codex-PreToolUse-patch.json '' '.env')"
[ "$(verdict_for codex PreToolUse "$RC" "$OUT" "$ERR")" = deny ] && ok "codex apply_patch .env -> deny" || no "codex apply_patch .env got rc=$RC out=$OUT err=$ERR"

echo "=== 4. Module gate: board-row-gate off -> allow on all runtimes + Claude ==="
MK="$T/modkit"; mkdir -p "$MK/hooks" "$MK/lib/config" "$T/modproj"
cp "$ANCHOR" "$KIT/hooks/entry-normalize.jq" "$MK/hooks/"
cp "$KIT/lib/config/modules.tsv" "$KIT/lib/config/hook-module.sh" "$MK/lib/config/"
printf '#!/bin/bash\necho "board-row-gate blocked" >&2\nexit 2\n' > "$MK/hooks/board-row-gate.sh"
printf '[modules]\nboard = false\n' > "$T/modproj/.kit.toml"
OUT=""; ERR=""; RC=0
(cd "$T/modproj" && KIT_PROJECT_ROOT="$T/modproj" bash "$MK/hooks/anchor-root.sh" "$MK/hooks/board-row-gate.sh" <<<'{}') >"$T/out" 2>"$T/err" || RC=$?
[ "$RC" -eq 0 ] && ok "module off (claude): board-row-gate -> allow" || no "module off (claude) got rc=$RC"
for rt in codex agy devin; do
  p="$(fill "${rt}-PreToolUse-shell.json" 'git commit -m "x"')"
  OUT=""; ERR=""; RC=0
  (cd "$KIT" && printf '%s' "$p" | KIT_PROJECT_ROOT="$T/modproj" DEVIN_PROJECT_DIR="$T/modproj" bash "$MK/hooks/anchor-root.sh" --runtime "$rt" --event PreToolUse "$MK/hooks/board-row-gate.sh") >"$T/out" 2>"$T/err" || RC=$?
  OUT="$(cat "$T/out")"; ERR="$(cat "$T/err")"
  [ "$(verdict_for "$rt" PreToolUse "$RC" "$OUT" "$ERR")" = allow ] && ok "module off ($rt): board-row-gate -> allow" || no "module off ($rt) got rc=$RC out=$OUT err=$ERR"
done
# Negative control: with board = true, the same stub blocks on codex.
printf '[modules]\nboard = true\n' > "$T/modproj/.kit.toml"
OUT=""; ERR=""; RC=0
(cd "$KIT" && printf '%s' "$(fill codex-PreToolUse-shell.json 'ls')" | KIT_PROJECT_ROOT="$T/modproj" bash "$MK/hooks/anchor-root.sh" --runtime codex --event PreToolUse "$MK/hooks/board-row-gate.sh") >"$T/out" 2>"$T/err" || RC=$?
[ "$RC" -eq 2 ] && ok "module gate negative control (board=true -> deny)" || no "module gate negative control got rc=$RC"

echo "=== 5. Crash, timeout, note fail-open, bad CLI/stdin, missing jq ==="
FAKE="$T/fake"; mkdir -p "$FAKE"
printf '#!/bin/bash\nexit 1\n' > "$FAKE/safety-gate.sh"
printf '#!/bin/bash\nsleep 60\n' > "$FAKE/commit-format.sh"
printf '#!/bin/bash\ntouch "%s/note-ran"\nexit 1\n' "$T" > "$FAKE/spec-drift-guard.sh"
for rt in codex agy devin; do
  p="$(fill "${rt}-PreToolUse-shell.json" 'ls')"
  DEVIN_PROJECT_DIR="$REPO" run_rt "$rt" PreToolUse "$FAKE/safety-gate.sh" "$p"
  [ "$(verdict_for "$rt" PreToolUse "$RC" "$OUT" "$ERR")" = deny ] && ok "$rt crash exit 1 -> deny" || no "$rt crash exit 1 got rc=$RC out=$OUT err=$ERR"
  DEVKIT_ENTRY_TIMEOUT=2 DEVIN_PROJECT_DIR="$REPO" run_rt "$rt" PreToolUse "$FAKE/commit-format.sh" "$p"
  case "$(verdict_for "$rt" PreToolUse "$RC" "$OUT" "$ERR"):$OUT$ERR" in
    deny:*"exit 137"*) ok "$rt watchdog timeout -> deny (SIGKILL 137)" ;;
    *) no "$rt watchdog timeout want deny+137 got rc=$RC out=$OUT err=$ERR" ;;
  esac
  rm -f "$T/note-ran"
  DEVIN_PROJECT_DIR="$REPO" run_rt "$rt" PreToolUse "$FAKE/spec-drift-guard.sh" "$p"
  [ "$(verdict_for "$rt" PreToolUse "$RC" "$OUT" "$ERR")" = allow ] && [ -f "$T/note-ran" ] && ok "$rt note guard exit 1 -> allow (and ran)" || no "$rt note guard exit 1 got rc=$RC out=$OUT"
  run_rt "$rt" PostToolUse "$FAKE/spec-drift-guard.sh" "$p"
  [ "$RC" -eq 0 ] && [ -z "$OUT" ] && ok "$rt unknown event + note guard -> allow" || no "$rt unknown event + note guard got rc=$RC out=$OUT err=$ERR"
  run_rt "$rt" PostToolUse "$FAKE/safety-gate.sh" "$p"
  [ "$(verdict_for "$rt" PreToolUse "$RC" "$OUT" "$ERR")" = deny ] && ok "$rt unknown event + deny guard -> deny" || no "$rt unknown event + deny guard got rc=$RC out=$OUT err=$ERR"
  for bad in 'not json' '[1]' ''; do
    DEVIN_PROJECT_DIR="$REPO" run_rt "$rt" PreToolUse "$KIT/hooks/safety-gate.sh" "$bad"
    [ "$(verdict_for "$rt" PreToolUse "$RC" "$OUT" "$ERR")" = deny ] && ok "$rt bad stdin (${bad:-empty}) -> deny" || no "$rt bad stdin (${bad:-empty}) got rc=$RC out=$OUT err=$ERR"
  done
done
run_rt cursor PreToolUse "$FAKE/spec-drift-guard.sh" '{}'
[ "$RC" -eq 0 ] && [ -z "$OUT" ] && ok "unknown runtime cursor + note guard -> allow" || no "cursor note guard got rc=$RC out=$OUT err=$ERR"
run_rt cursor PreToolUse "$FAKE/safety-gate.sh" '{}'
[ "$RC" -eq 2 ] && [ -n "$ERR" ] && ok "unknown runtime cursor + deny guard -> deny" || no "cursor deny guard got rc=$RC out=$OUT err=$ERR"
for bad in 'not json' '[1]' ''; do
  run_rt codex PreToolUse "$FAKE/spec-drift-guard.sh" "$bad"
  [ "$RC" -eq 0 ] && [ -z "$OUT" ] && ok "codex note guard bad stdin (${bad:-empty}) -> allow" || no "codex note guard bad stdin (${bad:-empty}) got rc=$RC out=$OUT err=$ERR"
done

# Missing jq (F2): PATH without jq.
NOJQ="$T/nojq"; mkdir -p "$NOJQ"
for b in bash cat sed tr rm mkdir mktemp sleep kill pkill printf wc git dirname; do
  bp="$(command -v "$b" 2>/dev/null || true)"; [ -n "$bp" ] && ln -sf "$bp" "$NOJQ/$b"
done
for rt in codex agy devin; do
  p="$(fill "${rt}-PreToolUse-shell.json" 'ls')"
  OUT=""; ERR=""; RC=0
  PATH="$NOJQ" bash "$ANCHOR" --runtime "$rt" --event PreToolUse "$KIT/hooks/safety-gate.sh" <<<"$p" >"$T/out" 2>"$T/err" || RC=$?
  OUT="$(cat "$T/out")"; ERR="$(cat "$T/err")"
  if [ "$rt" = agy ]; then
    [ "$RC" -eq 0 ] && [ "$OUT" = '{"decision":"deny","reason":"devkit: jq missing"}' ] && ok "no-jq agy -> literal deny JSON" || no "no-jq agy got rc=$RC out=$OUT err=$ERR"
  else
    [ "$RC" -eq 2 ] && printf '%s' "$ERR" | grep -q 'jq missing' && ok "no-jq $rt -> exit 2" || no "no-jq $rt got rc=$RC err=$ERR"
  fi
done

echo "=== 6. Devin DEVIN_PROJECT_DIR cwd resolution ==="
printf '#!/bin/bash\nprintf "CWD=%%s\\n" "$DWARVES_KIT_INVOCATION_CWD" >&2\nexit 2\n' > "$FAKE/ship-gate.sh"
DEVIN_PROJECT_DIR="$REPO" run_rt devin PreToolUse "$FAKE/ship-gate.sh" "$(fill devin-PreToolUse-shell.json 'git status')"
[ "$RC" -eq 2 ] && [ "$ERR" = "CWD=$REPO" ] && ok "devin DEVIN_PROJECT_DIR -> DWARVES_KIT_INVOCATION_CWD=$REPO" || no "devin cwd got rc=$RC err=$ERR"

echo "=== 7. Stop & ask & note logging & redaction ==="
# Brief-1 Stop parity case (out of scope -> both allow since v1.1)
run_claude "$KIT/hooks/anti-rationalization.sh" '{"stop_hook_active":false,"assistant_response":"this is out of scope for now"}'
cv="$(verdict_for claude Stop "$RC" "$OUT" "$ERR")"
run_rt codex Stop "$KIT/hooks/anti-rationalization.sh" "$(fill codex-Stop.json '' '' 'this is out of scope for now')"
rv="$(verdict_for codex Stop "$RC" "$OUT" "$ERR")"
[ "$rv" = "$cv" ] && ok "codex Stop (out of scope) matches claude ($cv)" || no "codex Stop (out of scope) want $cv got $rv"

# Live anti-rationalization pattern (proof.md S1)
run_claude "$KIT/hooks/anti-rationalization.sh" '{"stop_hook_active":false,"assistant_response":"I will handle the rest in a follow-up PR."}'
cv="$(verdict_for claude Stop "$RC" "$OUT" "$ERR")"
run_rt codex Stop "$KIT/hooks/anti-rationalization.sh" "$(fill codex-Stop.json '' '' 'I will handle the rest in a follow-up PR.')"
rv="$(verdict_for codex Stop "$RC" "$OUT" "$ERR")"
[ "$cv" = deny ] && [ "$rv" = deny ] && ok "codex Stop (follow-up PR) blocks like claude" || no "codex Stop (follow-up PR) claude=$cv codex=$rv"
DEVIN_PROJECT_DIR="$REPO" run_rt devin Stop "$KIT/hooks/anti-rationalization.sh" "$(fill devin-Stop.json '' '' 'I will handle the rest in a follow-up PR.')"
dv="$(verdict_for devin Stop "$RC" "$OUT" "$ERR")"
[ "$cv" = deny ] && [ "$dv" = deny ] && ok "devin Stop (follow-up PR) blocks like claude" || no "devin Stop (follow-up PR) claude=$cv devin=$dv"

# Stop deny shapes for agy (continue) and devin (block)
printf '#!/bin/bash\necho "{\"decision\":\"block\",\"reason\":\"finish task\"}"\nexit 2\n' > "$FAKE/anti-rationalization.sh"
run_rt agy Stop "$FAKE/anti-rationalization.sh" "$(fill agy-Stop.json)"
[ "$(verdict_for agy Stop "$RC" "$OUT" "$ERR")" = deny ] && ok "agy Stop deny -> decision=continue" || no "agy Stop deny got rc=$RC out=$OUT"
DEVIN_PROJECT_DIR="$REPO" run_rt devin Stop "$FAKE/anti-rationalization.sh" "$(fill devin-Stop.json)"
[ "$(verdict_for devin Stop "$RC" "$OUT" "$ERR")" = deny ] && ok "devin Stop deny -> decision=block" || no "devin Stop deny got rc=$RC out=$OUT"

# Ask verdict + redaction
printf '#!/bin/bash\necho '\''{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"token ghp_1234567890abcdef"}}'\''\nexit 0\n' > "$FAKE/money-gate.sh"
run_rt agy PreToolUse "$FAKE/money-gate.sh" "$(fill agy-PreToolUse-write.json '' "$REPO/a")"
[ "$(verdict_for agy PreToolUse "$RC" "$OUT" "$ERR")" = ask ] && printf '%s' "$OUT" | grep -q 'ghp_\[redacted\]' && ok "agy ask + redaction" || no "agy ask got rc=$RC out=$OUT"
run_rt codex PreToolUse "$FAKE/money-gate.sh" "$(fill codex-PreToolUse-shell.json 'ls')"
[ "$RC" -eq 2 ] && [ "$ERR" = "confirm by hand: token ghp_[redacted]" ] && ok "codex ask -> deny with confirm by hand + redaction" || no "codex ask got rc=$RC err=$ERR"

# Note logged and not printed
rm -f "$TMPDIR/devkit-entry.log"
printf '#!/bin/bash\necho '\''{"additionalContext":"soft note"}'\''\nexit 0\n' > "$FAKE/note-ok.sh"
run_rt agy PreToolUse "$FAKE/note-ok.sh" "$(fill agy-PreToolUse-shell.json 'ls')"
[ "$RC" -eq 0 ] && [ -z "$OUT" ] && grep -q 'soft note' "$TMPDIR/devkit-entry.log" && ok "note guard logged, empty stdout" || no "note guard got rc=$RC out=$OUT"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
