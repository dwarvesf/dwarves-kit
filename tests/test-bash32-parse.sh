#!/usr/bin/env bash
# always: checks every shipped shell file parses and wrap runtime paths work under macOS /bin/bash 3.2
# test-bash32-parse.sh -- every shell file the kit ships (bin/, hooks/, lib/,
# scripts/, install.sh) must parse cleanly under Apple's stock /bin/bash 3.2,
# and runtime-only 3.2 traps ("$(...)" bodies, empty arrays under set -u) must
# pass when executed under /bin/bash 3.2.
#
# CI on macOS prepends Homebrew bash 5 to PATH, so `#!/usr/bin/env bash` runs
# under bash 5 there, while end-user Macs without Homebrew bash run `/bin/bash`
# (3.2). Both stages therefore invoke `/bin/bash` explicitly and shim `bash` to
# `/bin/bash` first on PATH for child processes. Skips cleanly with exit 0 when
# `/bin/bash` is not 3.2 (for example, Ubuntu CI where `/bin/bash` is 5.x).
set -uo pipefail
KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$KIT_DIR" || exit 1

BASH32="/bin/bash"
if [ ! -x "$BASH32" ]; then
  echo "test-bash32-parse: SKIP ($BASH32 not found; bash 3.2 check runs on macOS)"
  exit 0
fi

ver="$("$BASH32" -c 'printf "%s.%s" "${BASH_VERSINFO[0]:-0}" "${BASH_VERSINFO[1]:-0}"' 2>/dev/null || true)"
if [ "$ver" != "3.2" ]; then
  echo "test-bash32-parse: SKIP ($BASH32 is ${ver:-unknown}, not 3.2; bash 3.2 check runs on macOS)"
  exit 0
fi

echo "test-bash32-parse: RUNNING under $BASH32 ($ver)"

checked=0
failed=0
failed_items=""

# --------------------------------------------------------------- Stage 1: parse
while IFS= read -r f; do
  [ -n "$f" ] || continue
  [ -f "$f" ] && [ ! -L "$f" ] || continue
  is_shell=0
  case "$f" in
    *.sh) is_shell=1 ;;
    *)
      IFS= read -r first_line < "$f" 2>/dev/null || first_line=""
      case "$first_line" in
        '#!'*bash*|'#!'*/sh|'#!'*' sh'|'#!'*' sh '*) is_shell=1 ;;
      esac
      ;;
  esac
  [ "$is_shell" -eq 1 ] || continue
  checked=$((checked + 1))
  if ! err="$("$BASH32" -n "$f" 2>&1)"; then
    failed=$((failed + 1))
    failed_items="${failed_items}parse: ${f}
"
    echo "FAIL: $f"
    printf '%s\n' "$err" | sed 's/^/  /'
  fi
done < <(git ls-files --cached --others --exclude-standard -- install.sh bin hooks lib scripts | LC_ALL=C sort -u)

if [ "$checked" -eq 0 ]; then
  echo "FAIL: no shipped shell files found to check" >&2
  exit 1
fi

# ------------------------------------------------------------- Stage 2: runtime
# A command substitution inside double quotes ("$(...)") is not parsed by bash 3.2
# until it runs, and empty-array expansion under set -u is a runtime error. Run
# the wrap paths that carry those constructs with /bin/bash 3.2 first on PATH and
# assert both stderr cleanliness and real output.
tmp="$(mktemp -d "${TMPDIR:-/tmp}/test-bash32.XXXXXX")" || exit 1
trap 'rm -rf "$tmp"' EXIT

export KIT_CONFIG_OPERATOR="$tmp/no-operator-config"
mkdir -p "$tmp/bin" "$tmp/r/sub"
ln -s "$BASH32" "$tmp/bin/bash"
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/gh"
chmod +x "$tmp/bin/gh"

git init -q "$tmp/r" 2>/dev/null
git -C "$tmp/r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "chore: init" 2>/dev/null
git -C "$tmp/r" remote add origin https://github.com/acme/merged.git

jq -cn --arg cwd "$tmp/r" \
  '{type:"assistant",timestamp:"2026-11-27T03:00:00Z",cwd:$cwd,gitBranch:"feat/x",message:{content:[{type:"tool_use",id:"m1",name:"Bash",input:{command:"gh pr merge 42 --squash"}},{type:"tool_use",id:"m2",name:"Bash",input:{command:"cd sub && gh pr merge 9 --squash"}}]}}' \
  > "$tmp/t.jsonl"

rc_json=0
PATH="$tmp/bin:$PATH" "$BASH32" bin/wrap session --json --transcript "$tmp/t.jsonl" "$tmp/r" \
  > "$tmp/out.json" 2> "$tmp/json.err" || rc_json=$?
if [ "$rc_json" -ne 0 ] \
   || grep -qE 'syntax error|unbound variable' "$tmp/json.err" \
   || ! jq -e '.transcript != null and (.transcript.acted_prs | index("acme/merged#42") != null) and (.transcript.acted_prs | index("acme/merged#9") != null)' "$tmp/out.json" >/dev/null 2>&1; then
  failed=$((failed + 1))
  failed_items="${failed_items}runtime: bin/wrap session --json --transcript
"
  echo "FAIL: runtime bin/wrap session --json --transcript under $BASH32 ($ver) (exit $rc_json)"
  [ -s "$tmp/json.err" ] && sed 's/^/  stderr: /' "$tmp/json.err"
  echo "  transcript: $(jq -c '.transcript // null' "$tmp/out.json" 2>/dev/null || echo 'invalid json')"
fi

rc_sum=0
PATH="$tmp/bin:$PATH" "$BASH32" bin/wrap session --summary --transcript "$tmp/t.jsonl" "$tmp/r" \
  > "$tmp/out.summary" 2> "$tmp/sum.err" || rc_sum=$?
if [ "$rc_sum" -ne 0 ] \
   || grep -qE 'syntax error|unbound variable' "$tmp/sum.err" \
   || ! grep -q '^transcript .*acted_prs=acme/merged#42,acme/merged#9' "$tmp/out.summary"; then
  failed=$((failed + 1))
  failed_items="${failed_items}runtime: bin/wrap session --summary --transcript
"
  echo "FAIL: runtime bin/wrap session --summary --transcript under $BASH32 ($ver) (exit $rc_sum)"
  [ -s "$tmp/sum.err" ] && sed 's/^/  stderr: /' "$tmp/sum.err"
  grep '^transcript ' "$tmp/out.summary" 2>/dev/null | sed 's/^/  summary: /'
fi

rc_lint=0
printf '## Wrap: t\n\n✅ **Needs you:** NOTHING (walked: own replies 6)\n\n**Built:** NOTHING: no candidates\n\n**Seam:** NOTHING: no seam configured\n\n**What happened**\n- One fact.\n' \
  | PATH="$tmp/bin:$PATH" "$BASH32" lib/wrap/report-lint.sh > "$tmp/lint.out" 2> "$tmp/lint.err" || rc_lint=$?
if [ "$rc_lint" -ne 0 ] \
   || [ -s "$tmp/lint.err" ] \
   || ! grep -q '^report-lint: clean' "$tmp/lint.out"; then
  failed=$((failed + 1))
  failed_items="${failed_items}runtime: lib/wrap/report-lint.sh (empty built_items)
"
  echo "FAIL: runtime lib/wrap/report-lint.sh under $BASH32 ($ver) (exit $rc_lint)"
  [ -s "$tmp/lint.err" ] && sed 's/^/  stderr: /' "$tmp/lint.err"
  [ -s "$tmp/lint.out" ] && sed 's/^/  stdout: /' "$tmp/lint.out"
fi

if [ "$failed" -gt 0 ]; then
  echo ""
  echo "test-bash32-parse: FAILED ($failed failure(s) under $BASH32 $ver; $checked files parsed):"
  printf '%s' "$failed_items" | sed 's/^/  - /'
  exit 1
fi

echo "test-bash32-parse: PASS under $BASH32 ($ver) ($checked shipped shell files parsed; wrap session and report-lint runtime verified)"
exit 0
