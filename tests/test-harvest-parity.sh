#!/usr/bin/env bash
# test-harvest-parity.sh -- hooks/harvest.sh reproduces the Python harvest on every case in
# tests/fixtures/harvest-parity/cases.jsonl. The expected results were generated from the Python
# hook behind its shim (gen-expected.sh) before the bash port replaced it: exit code, stdout,
# stderr, the files left behind, the ledger, the lab-log draft, and the exact prompt the model was
# sent. A detached run is awaited through the harness's `settle` field.
set -uo pipefail
KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FIX="$KIT_DIR/tests/fixtures/harvest-parity"
HOOK="$KIT_DIR/hooks/harvest.sh"
# shellcheck source=lib/hook-parity.sh
source "$KIT_DIR/tests/lib/hook-parity.sh"

# The hook ledgers a failed model call (lib/telemetry/egress-fail.sh); keep that file out of the observed tree.
KIT_LEDGER_DIR="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1; export KIT_LEDGER_DIR
trap 'mv -f "$KIT_LEDGER_DIR" "$KIT_LEDGER_DIR.discard" 2>/dev/null' EXIT

out=$(hp_check "$FIX/cases.jsonl" "$FIX/expected.jsonl" bash "$HOOK")
rc=$?
printf '%s\n' "$out" | sed 's/^\([0-9]* passed, [0-9]* failed\)$/harvest parity: \1/'
fail=0; [ "$rc" -eq 0 ] || fail=1

# The default command (no *_EXTRACTOR set) runs claude with every built-in tool off.
D="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1
mkdir -p "$D/bin" "$D/home" "$D/cwd/_meta"
printf '#!/bin/sh\ncat >/dev/null\nprintf "%%s\\n" "$@" > "$HOME/argv"\nprintf "[]"\n' > "$D/bin/claude"; chmod +x "$D/bin/claude"
printf '# Backlog\n' > "$D/cwd/_meta/BACKLOG.md"
jq -n -c '{type: "user", message: {content: [{type: "text", text: "we should add a retry to the uploader later"}]}}' > "$D/cwd/t.jsonl"
printf '{"transcript_path":"%s/cwd/t.jsonl","session_id":"s1"}' "$D" > "$D/payload"
env -i PATH="$D/bin:$PATH" HOME="$D/home" LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 REPO_ROOT="$D/cwd" KIT_LEDGER_DIR="$D/led" \
  HARVEST_STATE_DIR="$D/home/hv" HARVEST_SYNC=1 HARVEST_MIN_INTERVAL=0 perl -e 'alarm shift; exec @ARGV' 60 bash "$HOOK" < "$D/payload" >/dev/null 2>&1
if [ "$(grep -A1 -x -e '--tools' "$D/home/argv" 2>/dev/null | tail -1 | wc -c | tr -d ' ')" = 1 ] && grep -qx -e '--tools' "$D/home/argv"; then
  echo "  PASS default extractor passes --tools ''"
else
  fail=1; echo "  FAIL default extractor lacks --tools ''"
fi
mv -f "$D" "$D.discard" 2>/dev/null
[ "$fail" -eq 0 ]
