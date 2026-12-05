#!/usr/bin/env bash
# test-adopt.sh -- lib/adopt.sh: fresh adopt, idempotency, --check, no-clobber.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "ok - $1"; }
no() { FAIL=$((FAIL + 1)); echo "NOT ok - $1"; }

newrepo() { local d; d="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || return 1; git -C "$d" init -q; echo "$d"; }
POINTER="lib/adopt/AGENTS.pointer.md"
# fold_ok <repo> <original-file>: AGENTS.md is exactly the pointer, a blank line, then the original bytes.
fold_ok() { { cat "$POINTER"; printf '\n'; cat "$2"; } | cmp -s - "$1/AGENTS.md"; }

# The operator kit.toml is fenced off for the whole suite: a real operator may have
# adopt.single_source or output.style turned on, and every case below asserts the kit-root
# default. Cases that need their own operator file re-export the variable and restore this one.
NO_OPERATOR="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1; export KIT_CONFIG_OPERATOR="$NO_OPERATOR"
# The same for the Claude home: adopt reads $CLAUDE_DIR to see whether the kit plugin is installed, and a real machine
# may have it. An empty home is the baseline here.
NO_CLAUDE="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1; export CLAUDE_DIR="$NO_CLAUDE"

# 1. fresh adopt creates the 4 artifacts
T1="$(newrepo)"
bash lib/adopt.sh "$T1" >/dev/null
if [ -f "$T1/AGENTS.md" ] && [ -f "$T1/WORKFLOW.md" ] && [ -f "$T1/docs/verification/README.md" ] \
  && grep -q 'kit:adopt' "$T1/CLAUDE.md"; then
  ok "fresh adopt creates AGENTS.md + WORKFLOW pointer + CLAUDE pointer + proof marker"
else
  no "fresh adopt artifacts"
fi

# 2. idempotent re-run = clean git diff
git -C "$T1" add -A
git -C "$T1" -c user.email=t@t -c user.name=t commit -qm init
bash lib/adopt.sh "$T1" >/dev/null
if git -C "$T1" diff --quiet; then ok "re-run is a clean no-op (idempotent)"; else no "re-run dirtied the tree"; fi

# 3. --check: 0 on adopted, 1 on fresh
if bash lib/adopt.sh --check "$T1" >/dev/null; then ok "--check exits 0 on an adopted repo"; else no "--check should be 0 on adopted"; fi
T2="$(newrepo)"
if bash lib/adopt.sh --check "$T2" >/dev/null; then no "--check should be 1 on a fresh repo"; else ok "--check exits 1 on a fresh repo"; fi

# 4. no-clobber: a pre-existing repo-authored AGENTS.md is never overwritten
T3="$(newrepo)"
printf 'SENTINEL-DO-NOT-CLOBBER\n' > "$T3/AGENTS.md"
bash lib/adopt.sh "$T3" >/dev/null
if grep -q SENTINEL-DO-NOT-CLOBBER "$T3/AGENTS.md"; then ok "existing repo-authored AGENTS.md is not clobbered"; else no "AGENTS.md was clobbered"; fi

# 5. CLAUDE.md loader uses an @AGENTS.md import + paired markers
if grep -q '@AGENTS.md' "$T1/CLAUDE.md" && grep -q '<!-- /kit:adopt -->' "$T1/CLAUDE.md"; then
  ok "CLAUDE.md loader uses @AGENTS.md import + paired end marker"
else
  no "CLAUDE.md loader missing @-import or end marker"
fi

# 6. --dry-run writes nothing
T4="$(newrepo)"
bash lib/adopt.sh --dry-run "$T4" >/dev/null
if [ ! -f "$T4/AGENTS.md" ] && [ ! -f "$T4/CLAUDE.md" ]; then ok "--dry-run writes nothing"; else no "--dry-run wrote files"; fi

# 7. --refresh keeps exactly one managed block (idempotent replace)
bash lib/adopt.sh --refresh "$T1" >/dev/null
s=$(grep -c '<!-- kit:adopt -->' "$T1/CLAUDE.md"); e=$(grep -c '<!-- /kit:adopt -->' "$T1/CLAUDE.md")
if [ "$s" = 1 ] && [ "$e" = 1 ]; then ok "--refresh keeps a single managed block"; else no "--refresh duplicated the block (s=$s e=$e)"; fi

# 8. --refresh REFUSES to truncate a block whose END marker is gone (review CRITICAL #1: the awk
#    strip would otherwise drop everything from START to EOF and mv the truncated file).
T5="$(newrepo)"
bash lib/adopt.sh "$T5" >/dev/null
printf 'TAIL-SENTINEL-KEEP-ME\n' >> "$T5/CLAUDE.md"
grep -v '<!-- /kit:adopt -->' "$T5/CLAUDE.md" > "$T5/CLAUDE.noend" && mv "$T5/CLAUDE.noend" "$T5/CLAUDE.md"
cp "$T5/CLAUDE.md" "$T5/CLAUDE.before"
if bash lib/adopt.sh --refresh "$T5" >/dev/null 2>&1; then
  no "--refresh should FAIL on a block missing its END marker"
elif cmp -s "$T5/CLAUDE.md" "$T5/CLAUDE.before" && grep -q TAIL-SENTINEL-KEEP-ME "$T5/CLAUDE.md"; then
  ok "--refresh refuses to truncate a block missing its END marker (file untouched)"
else
  no "--refresh mutated a file it should have refused (tail lost)"
fi

# 9. --refresh re-syncs a STALE block body (the actual purpose, not just idempotency) and keeps
#    the surrounding prose.
T6="$(newrepo)"
printf '# Repo\n\n<!-- kit:adopt -->\nSTALE-BODY\n<!-- /kit:adopt -->\n\n## Keep this tail\n' > "$T6/CLAUDE.md"
bash lib/adopt.sh --refresh "$T6" >/dev/null
if ! grep -q STALE-BODY "$T6/CLAUDE.md" && grep -q '@AGENTS.md' "$T6/CLAUDE.md" && grep -q 'Keep this tail' "$T6/CLAUDE.md"; then
  ok "--refresh replaces a stale block body and preserves surrounding content"
else
  no "--refresh did not re-sync the stale block or lost surrounding content"
fi

# 10. --refresh never overwrites an edited AGENTS.md or the proof marker (documented invariant).
T7="$(newrepo)"
bash lib/adopt.sh "$T7" >/dev/null
printf 'AGENTS-SENTINEL\n' >> "$T7/AGENTS.md"
printf 'MARKER-SENTINEL\n' >> "$T7/docs/verification/README.md"
bash lib/adopt.sh --refresh "$T7" >/dev/null
if grep -q AGENTS-SENTINEL "$T7/AGENTS.md" && grep -q MARKER-SENTINEL "$T7/docs/verification/README.md"; then
  ok "--refresh preserves an edited AGENTS.md + proof marker (never overwritten)"
else
  no "--refresh overwrote AGENTS.md or the proof marker"
fi

# 11. --dry-run on an already-adopted repo writes nothing (T1 was committed in test 2).
bash lib/adopt.sh --dry-run "$T1" >/dev/null
if git -C "$T1" diff --quiet; then ok "--dry-run on an adopted repo writes nothing"; else no "--dry-run dirtied an adopted repo"; fi

# ------------------------------------------------------------------------------------------
# SPEC-192 (goal 06, harness-ops): per-project .kit.toml override + adopt-time module wiring.
# The resolver (lib/config/kit-config.sh, goal 01) already merges <project>/.kit.toml over the
# kit-root default; these tests close the loop through adopt: a starter .kit.toml is seeded,
# and the currently-enabled hook-modules (per lib/config/modules.tsv) are wired into
# <project>/.claude/settings.json at adopt time.
# ------------------------------------------------------------------------------------------
wired_hooks() { jq -r '[.hooks // {} | to_entries[]? | .value[]? | .hooks[]? | .command] | .[]' "$1" 2>/dev/null | grep -oE 'dwarves-kit/hooks/[A-Za-z0-9._-]+\.sh' | sed 's#dwarves-kit/hooks/##' | sort -u; }

if ! command -v jq >/dev/null 2>&1; then
  echo "skip - SPEC-192 module-wiring tests need jq; not found on PATH"
else

# 12. Fresh adopt seeds a starter kit.toml with [dev.modules] and [dev.gate].
T8="$(newrepo)"
bash lib/adopt.sh "$T8" >/dev/null
if [ -f "$T8/kit.toml" ] && [ ! -e "$T8/.kit.toml" ] && grep -q '^\[dev\.modules\]' "$T8/kit.toml" \
  && grep -q '^\[dev\.gate\]' "$T8/kit.toml" \
  && grep -qE '^board[[:space:]]*=' "$T8/kit.toml" && grep -qE '^cosmetic[[:space:]]*=' "$T8/kit.toml"; then
  ok "fresh adopt seeds a starter kit.toml with [dev.modules] and [dev.gate]"
else
  no "fresh adopt did not seed kit.toml with the expected [dev.modules] and [dev.gate] sections"
fi
# 12b. The seeded modules are exactly the module table's toggleable modules, in table order: the
# ones the old private table lacked (worktree, money_gate, prose_rag, sync) are in, the folded
# bridge is out.
SEEDED="$(awk '/^\[dev\.modules\]/ { s = 1; next } /^\[/ { s = 0 } s && /^[a-z_]+ = / { printf "%s ", $1 }' "$T8/kit.toml" | sed 's/ $//')"
TABLE_MODS="$(bash -c "source lib/config/modules.sh; kit_modules_known")"
if [ "$SEEDED" = "$TABLE_MODS" ] && ! printf '%s' "$SEEDED" | grep -qw bridge && printf '%s' "$SEEDED" | grep -qw money_gate; then
  ok "fresh adopt seeds exactly the module table's modules (incl. money_gate, prose_rag, worktree, sync; no bridge)"
else
  no "seeded [dev.modules] differ from the module table: [$SEEDED] vs [$TABLE_MODS]"
fi

# 13. That same fresh adopt wires the core modules' hooks into the project's settings.json
# (board is core; session, advisor and cosmetic are opt-in and stay out).
W13="$(wired_hooks "$T8/.claude/settings.json")"
if { trap '' PIPE; printf '%s\n' "$W13" 2>/dev/null || :; } | grep -qx backlog-stage.sh && { trap '' PIPE; printf '%s\n' "$W13" 2>/dev/null || :; } | grep -qx board-row-gate.sh \
  && ! { trap '' PIPE; printf '%s\n' "$W13" 2>/dev/null || :; } | grep -qx context-hints.sh \
  && ! { trap '' PIPE; printf '%s\n' "$W13" 2>/dev/null || :; } | grep -qx context-readiness.sh \
  && ! { trap '' PIPE; printf '%s\n' "$W13" 2>/dev/null || :; } | grep -qx auto-format.sh; then
  ok "fresh adopt wires only the core module's hooks (board in; session, advisor, cosmetic out)"
else
  no "fresh adopt wired the wrong hook set: [$W13]"
fi

# 14. --with on a FRESH repo seeds the named modules true and wires their hooks even when the
# kit-root default is false (cosmetic defaults false; --with cosmetic turns it on for THIS repo).
T9="$(newrepo)"
bash lib/adopt.sh --with cosmetic "$T9" >/dev/null
if grep -qx 'cosmetic = true' "$T9/kit.toml" \
  && { trap '' PIPE; printf '%s\n' "$(wired_hooks "$T9/.claude/settings.json")" 2>/dev/null || :; } | grep -qx auto-format.sh; then
  ok "--with cosmetic on a fresh repo seeds cosmetic=true and wires its hook"
else
  no "--with cosmetic did not seed/wire cosmetic for a fresh repo"
fi

# 15. THE Done= proof: a project kit.toml [dev.modules] board=false results in that project NOT
# wiring the board hook (backlog-stage.sh), verified via its settings.json.
T10="$(newrepo)"
bash lib/adopt.sh --with board,session "$T10" >/dev/null
W15_BEFORE="$(wired_hooks "$T10/.claude/settings.json")"
{ trap '' PIPE; printf '%s\n' "$W15_BEFORE" 2>/dev/null || :; } | grep -qx backlog-stage.sh \
  && ok "precondition: board's hook is wired before the override (--with board,session)" \
  || no "precondition failed: board's hook was never wired to begin with"
sed -i.bak 's/^board = true$/board = false/' "$T10/kit.toml" && rm -f "$T10/kit.toml.bak"
grep -qx 'board = false' "$T10/kit.toml" || no "test setup: could not flip board=false in $T10/kit.toml"
bash lib/adopt.sh --refresh "$T10" >/dev/null
W15_AFTER="$(wired_hooks "$T10/.claude/settings.json")"
if ! { trap '' PIPE; printf '%s\n' "$W15_AFTER" 2>/dev/null || :; } | grep -qx backlog-stage.sh; then
  ok "DONE=: project kit.toml [dev.modules] board=false -> board's hook is NOT wired (settings.json)"
else
  no "DONE=: board=false in kit.toml did not stop board's hook from being wired"
fi
# session's hook must be untouched by the board-only edit (surgical re-wiring, not a full reset).
if { trap '' PIPE; printf '%s\n' "$W15_AFTER" 2>/dev/null || :; } | grep -qx context-readiness.sh; then
  ok "re-wiring after a board=false edit leaves the still-enabled session module's hooks wired"
else
  no "re-wiring after a board=false edit dropped an unrelated still-enabled module's hooks"
fi

# 15b. Migrating a pre-anchor settings.json (same hooks, no anchor-root.sh prefix) is a real
# rewrite, so adopt reports "updated", never "already adopted, no-op". A second run is the no-op.
T10B="$(newrepo)"
bash lib/adopt.sh "$T10B" >/dev/null
sed -i.bak 's#\$HOME/\.claude/dwarves-kit/hooks/anchor-root\.sh ##' "$T10B/.claude/settings.json" && rm -f "$T10B/.claude/settings.json.bak"
grep -q 'anchor-root' "$T10B/.claude/settings.json" && no "test setup: could not strip the anchor prefix in $T10B"
OUT15B="$(bash lib/adopt.sh "$T10B" 2>&1 | tail -1)"
if grep -q 'anchor-root' "$T10B/.claude/settings.json" && printf '%s\n' "$OUT15B" | grep -q '(updated)$'; then
  ok "unwrapped -> wrapped hook migration re-adds the anchor and reports updated"
else
  no "unwrapped -> wrapped hook migration misreported: [$OUT15B]"
fi
if bash lib/adopt.sh "$T10B" 2>&1 | tail -1 | grep -q 'already adopted, no-op'; then
  ok "a re-run after the anchor migration is a no-op"
else
  no "a re-run after the anchor migration was not a no-op"
fi

# 16. THE Done= proof, second clause: a [dev.ledger] override in the project kit.toml is honored
# by a command reading it (the resolver from goal 01, exercised end-to-end through a real
# adopted project directory rather than a synthetic fixture).
T11="$(newrepo)"
bash lib/adopt.sh "$T11" >/dev/null
printf '\n[dev.ledger]\nlocation = "isolated"\n' >> "$T11/kit.toml"
KIT_REPO_ROOT="$(pwd)"
LEDGER_VAL="$(KIT_CONFIG_ROOT="$KIT_REPO_ROOT" KIT_PROJECT_ROOT="$T11" bash -c "source '$KIT_REPO_ROOT/lib/config/kit-config.sh'; kit_config_get ledger.location")"
if [ "$LEDGER_VAL" = "isolated" ]; then
  ok "DONE=: a [dev.ledger] override in the project kit.toml is honored by the resolver"
else
  no "DONE=: [dev.ledger] override was not honored (got [$LEDGER_VAL], want isolated)"
fi

# 17. --with is ignored (never clobbers) once <project>/kit.toml already has [dev.*].
bash lib/adopt.sh --with cosmetic "$T11" >/dev/null 2>&1
if ! grep -qx 'cosmetic = true' "$T11/kit.toml"; then
  ok "--with is ignored once kit.toml already exists (never overwritten)"
else
  no "--with clobbered an existing kit.toml"
fi

# 18. Idempotent re-run after a config edit: re-running adopt again with NO further edits is a
# clean no-op on the module wiring (settled state is stable, not re-churned every run).
git -C "$T10" init -q >/dev/null 2>&1 || true
git -C "$T10" add -A && git -C "$T10" -c user.email=t@t -c user.name=t commit -qm settle >/dev/null
bash lib/adopt.sh --refresh "$T10" >/dev/null
if git -C "$T10" diff --quiet; then
  ok "re-running adopt --refresh with an unchanged .kit.toml is a clean no-op on module wiring"
else
  no "re-running adopt --refresh churned settings.json with no .kit.toml change"
fi

# 19. A module the old private table lacked now wires: --with money_gate seeds it and wires money-gate.sh.
T13="$(newrepo)"
bash lib/adopt.sh --with money_gate,prose_rag "$T13" >/dev/null
W19="$(wired_hooks "$T13/.claude/settings.json")"
if { trap '' PIPE; printf '%s\n' "$W19" 2>/dev/null || :; } | grep -qx money-gate.sh && { trap '' PIPE; printf '%s\n' "$W19" 2>/dev/null || :; } | grep -qx prose-rag.sh; then
  ok "--with money_gate,prose_rag wires money-gate.sh and prose-rag.sh (modules the old adopt table did not know)"
else
  no "--with money_gate,prose_rag did not wire its hooks: [$W19]"
fi
# Each wired hook sits under the event the module table names.
EV19="$(jq -r '.hooks | to_entries[] | .key as $e | .value[] | .hooks[] | .command | gsub("^.*/hooks/"; "") | split(" ")[0] | "\($e):\(.)"' "$T13/.claude/settings.json" | sort -u | tr '\n' ' ')"
if [ "$EV19" = "PreToolUse:money-gate.sh UserPromptSubmit:prose-rag.sh " ]; then
  ok "wired hooks sit under the events the module table names"
else
  no "wired events differ from the table: [$EV19]"
fi

# 20. The committed project file does not depend on the operator's own settings: a hook wired
# user-level is still wired per project (Claude Code runs an identical handler once, so there is
# no double-fire to avoid, and teammates without the user-level wiring still get the hook).
T14="$(newrepo)"
CD20="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1
printf '%s' '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"bash $HOME/.claude/dwarves-kit/hooks/anchor-root.sh $HOME/.claude/dwarves-kit/hooks/board-row-gate.sh"}]}]}}' > "$CD20/settings.json"
CLAUDE_DIR="$CD20" bash lib/adopt.sh "$T14" >/dev/null 2>&1
T14B="$(newrepo)"
bash lib/adopt.sh "$T14B" >/dev/null 2>&1
if [ "$(wired_hooks "$T14/.claude/settings.json")" = "$(wired_hooks "$T14B/.claude/settings.json")" ] \
  && wired_hooks "$T14/.claude/settings.json" | grep -qx board-row-gate.sh; then
  ok "adopt output is the same with or without user-level kit hooks (board-row-gate wired in both)"
else
  no "adopt output depends on the operator's user-level settings"
fi

# 21. On a machine with the kit plugin, adopt leaves the project's settings.json alone (the plugin registers every hook).
T15="$(newrepo)"
CD21="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1
mkdir -p "$CD21/plugins/cache/dwarves-marketplace/kit/1.0.0/lib"
OUT21="$(CLAUDE_DIR="$CD21" bash lib/adopt.sh --with board,session "$T15" 2>&1)"
if [ ! -f "$T15/.claude/settings.json" ] && grep -qx 'board = true' "$T15/kit.toml" && grep -qx 'session = true' "$T15/kit.toml" \
  && printf '%s' "$OUT21" | grep -q 'the kit plugin already registers'; then
  ok "plugin machine: kit.toml records the modules, no project settings.json is written, adopt names why"
else
  no "plugin machine wiring wrong: $OUT21"
fi
# NC: the same repo with the plugin gone wires its hooks, so the empty result above was the plugin rule.
CLAUDE_DIR="$NO_CLAUDE" bash lib/adopt.sh --refresh "$T15" >/dev/null 2>&1
if wired_hooks "$T15/.claude/settings.json" | grep -qx context-readiness.sh; then
  ok "NC: without the plugin the same repo wires its hooks"
else
  no "NC: hooks did not appear without the plugin"
fi
# The project file is committed and shared, so a plugin machine leaves it byte for byte alone.
cp "$T15/.claude/settings.json" "$T15/.settings.before"
OUT21B="$(CLAUDE_DIR="$CD21" bash lib/adopt.sh --refresh "$T15" 2>&1)"
if cmp -s "$T15/.settings.before" "$T15/.claude/settings.json" && printf '%s' "$OUT21B" | grep -q 'left alone'; then
  ok "plugin machine: re-adopt leaves an existing project settings.json byte for byte alone"
else
  no "plugin machine changed the committed project settings.json: $OUT21B"
fi
# --dry-run says the same and writes nothing.
OUT21C="$(CLAUDE_DIR="$CD21" bash lib/adopt.sh --dry-run "$T15" 2>&1)"
if printf '%s' "$OUT21C" | grep -q 'would leave .*settings.json alone'; then
  ok "plugin machine: --dry-run reports it would leave settings.json alone"
else
  no "plugin machine --dry-run output: $OUT21C"
fi

rm -rf "$T8" "$T9" "$T10" "$T11" "$T13" "$T14" "$T14B" "$T15" "$CD20" "$CD21"
fi

# --- SPEC-252: [output] style -> project output-styles/ + settings.json outputStyle ---
# The operator kit.toml is fenced off (a real operator may set output.style); only the
# kit-root default ("") and the project .kit.toml speak here.
KIT_CONFIG_OPERATOR="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1; export KIT_CONFIG_OPERATOR
T12="$(newrepo)"
bash lib/adopt.sh "$T12" >/dev/null
if [ ! -f "$T12/.claude/output-styles/adhd.md" ] \
  && { [ ! -f "$T12/.claude/settings.json" ] || [ "$(jq -r '.outputStyle // ""' "$T12/.claude/settings.json")" = "" ]; }; then
  ok "kit-root default style=\"\" leaves the project's outputStyle and output-styles/ untouched"
else
  no "empty output.style still wrote a style into the project"
fi
printf '\n[dev.output]\nstyle = "adhd"\n' >> "$T12/kit.toml"
bash lib/adopt.sh --refresh "$T12" >/dev/null
if [ -f "$T12/.claude/output-styles/adhd.md" ] && cmp -s output-styles/adhd.md "$T12/.claude/output-styles/adhd.md" \
  && [ "$(jq -r '.outputStyle' "$T12/.claude/settings.json")" = "adhd" ]; then
  ok "project kit.toml [dev.output] style=adhd copies the kit style in and sets outputStyle"
else
  no "output.style=adhd did not wire the style file + settings key"
fi
git -C "$T12" add -A
git -C "$T12" -c user.email=t@t -c user.name=t commit -qm styled
bash lib/adopt.sh --refresh "$T12" >/dev/null
if git -C "$T12" diff --quiet; then
  ok "re-running adopt --refresh with an unchanged output.style is a clean no-op"
else
  no "re-running adopt --refresh churned the style file or settings.json"
fi
# Negative control (name the kit does not ship): the key is set, nothing is copied.
sed -i.bak 's/^style = "adhd"/style = "Explanatory"/' "$T12/kit.toml" && rm -f "$T12/kit.toml.bak"
bash lib/adopt.sh --refresh "$T12" >/dev/null
if [ "$(jq -r '.outputStyle' "$T12/.claude/settings.json")" = "Explanatory" ] \
  && [ ! -f "$T12/.claude/output-styles/Explanatory.md" ]; then
  ok "a style the kit does not ship sets the key only (nothing copied)"
else
  no "non-kit style name mishandled"
fi
# A name with a path component is refused: nothing copied, the key left as it was.
sed -i.bak 's#^style = "Explanatory"#style = "../../etc/passwd"#' "$T12/kit.toml" && rm -f "$T12/kit.toml.bak"
bash lib/adopt.sh --refresh "$T12" >/dev/null 2>&1
if [ "$(jq -r '.outputStyle' "$T12/.claude/settings.json")" = "Explanatory" ] \
  && [ ! -e "$T12/.claude/output-styles/../../etc/passwd" ] && [ ! -e "$T12/etc/passwd" ]; then
  ok "output.style with a path component is refused (key unchanged, nothing written)"
else
  no "path-shaped output.style was not refused"
fi
# Hook wiring survives the style write (the merge is targeted, never a file rewrite).
if jq -e '.hooks | length > 0' "$T12/.claude/settings.json" >/dev/null 2>&1; then
  ok "setting outputStyle preserves the hook-module wiring in settings.json"
else
  no "outputStyle write dropped the hooks block"
fi
rm -rf "$T12" "$KIT_CONFIG_OPERATOR"; export KIT_CONFIG_OPERATOR="$NO_OPERATOR"

# --- --single-source: one repo, one agent guide (CLAUDE.md folds into AGENTS.md) ---

# 19. CLAUDE.md only -> git mv to AGENTS.md, CLAUDE.md becomes a one-line @AGENTS.md pointer,
# AGENTS.md is the pointer plus the folded notes (the pointer replaces the block), content kept.
T13="$(newrepo)"
printf '# Repo\n\nORIGINAL-CLAUDE-CONTENT\nsecond line\n' > "$T13/CLAUDE.md"; cp "$T13/CLAUDE.md" "$T13/CLAUDE.orig"
bash lib/adopt.sh --single-source "$T13" >/dev/null
if [ "$(cat "$T13/CLAUDE.md")" = "@AGENTS.md" ] && fold_ok "$T13" "$T13/CLAUDE.orig" \
  && head -n 1 "$T13/AGENTS.md" | grep -qF 'kit:agents-pointer' && ! grep -q '^@AGENTS.md$' "$T13/AGENTS.md"; then
  ok "--single-source folds an existing CLAUDE.md into AGENTS.md and leaves a one-line pointer"
else
  no "--single-source did not fold CLAUDE.md into AGENTS.md correctly"
fi

# 20. Idempotent rerun: a second --single-source pass is a clean no-op.
cp "$T13/AGENTS.md" "$T13/AGENTS.before"
cp "$T13/CLAUDE.md" "$T13/CLAUDE.before"
OUT20="$(bash lib/adopt.sh --single-source "$T13" 2>&1)"
if cmp -s "$T13/AGENTS.md" "$T13/AGENTS.before" && cmp -s "$T13/CLAUDE.md" "$T13/CLAUDE.before" \
  && echo "$OUT20" | grep -q 'already single-source'; then
  ok "--single-source rerun is a clean idempotent no-op and reports already single-source"
else
  no "--single-source rerun changed files or did not report already single-source"
fi
rm -f "$T13/AGENTS.before" "$T13/CLAUDE.before" "$T13/CLAUDE.orig"

# 21. Both exist and differ -> refuse, exit 1, write nothing.
T14="$(newrepo)"
printf 'AGENTS-CONTENT\n' > "$T14/AGENTS.md"
printf 'CLAUDE-CONTENT-NOT-A-POINTER\n' > "$T14/CLAUDE.md"
if bash lib/adopt.sh --single-source "$T14" >/dev/null 2>${TMPDIR:-/tmp}/single-source-t14.err; then
  no "--single-source should refuse when AGENTS.md and CLAUDE.md both exist and differ"
elif grep -q AGENTS-CONTENT "$T14/AGENTS.md" && grep -q CLAUDE-CONTENT-NOT-A-POINTER "$T14/CLAUDE.md" \
  && grep -q 'AGENTS.md' ${TMPDIR:-/tmp}/single-source-t14.err && grep -q 'CLAUDE.md' ${TMPDIR:-/tmp}/single-source-t14.err; then
  ok "--single-source refuses (exit 1, writes nothing) when both files exist and differ, naming both"
else
  no "--single-source did not refuse cleanly on a real conflict"
fi
rm -f ${TMPDIR:-/tmp}/single-source-t14.err

# 22. Neither exists -> AGENTS.md is the pointer alone, CLAUDE.md the one-line import, exit 0.
T15="$(newrepo)"
if bash lib/adopt.sh --single-source "$T15" >/dev/null 2>&1 && cmp -s "$T15/AGENTS.md" lib/adopt/AGENTS.pointer.md \
  && [ "$(cat "$T15/CLAUDE.md")" = "@AGENTS.md" ]; then
  ok "--single-source with neither file writes the pointer plus a one-line CLAUDE.md import"
else
  no "--single-source with neither file"
fi

# 23. --single-source already in single-source shape (both exist, CLAUDE.md is exactly
# @AGENTS.md) is a no-op even on a repo that never went through case 1.
T16="$(newrepo)"
bash lib/adopt.sh "$T16" >/dev/null   # normal adopt: block lands in CLAUDE.md
printf '@AGENTS.md\n' > "$T16/CLAUDE.md"  # hand-fold it into single-source shape
cp "$T16/AGENTS.md" "$T16/AGENTS.before"
OUT23="$(bash lib/adopt.sh --single-source "$T16" 2>&1)"
if [ "$(cat "$T16/CLAUDE.md")" = "@AGENTS.md" ] && cmp -s "$T16/AGENTS.md" "$T16/AGENTS.before" \
  && echo "$OUT23" | grep -q 'already single-source'; then
  ok "--single-source recognizes an already-single-source repo and reports it"
else
  no "--single-source mishandled an already-single-source repo"
fi

# --- adopt.single_source knob (root-only): flag beats the knob either direction ---
#
# adopt.sh resolves its OWN kit-root kit.toml as "the dev checkout first" (SRC_ROOT/kit.toml,
# same lookup as src_agents), ahead of KIT_CONFIG_ROOT -- so exercising the knob means
# editing this checkout's own kit.toml for the duration of the test, restored after (trap
# covers a mid-test failure too).
# The knob is set in a temp COPY of the kit tree (lib, kit.toml, AGENTS.md): the tracked kit.toml
# is never edited, so a concurrent run cannot see a flipped knob.
KT="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1; mkdir "$KT/lib"; cp lib/adopt.sh "$KT/lib/"; cp -R lib/adopt lib/config "$KT/lib/"
cp AGENTS.md "$KT/"; cp kit.toml "$KT/kit.toml.orig"
set_single_source_knob() {
  awk -v v="$1" '{ if ($0 ~ /^single_source = /) print "single_source = " v; else print }' "$KT/kit.toml.orig" > "$KT/kit.toml"
}

# 24. Knob true, no flag: adopt.sh folds CLAUDE.md into AGENTS.md as if --single-source
# had been passed, and names the knob in its one-line report.
set_single_source_knob true
T17="$(newrepo)"
printf '# Repo\n\nKNOB-TRUE-CONTENT\nsecond line\n' > "$T17/CLAUDE.md"; cp "$T17/CLAUDE.md" "$T17/CLAUDE.orig"
OUT24="$(bash "$KT/lib/adopt.sh" "$T17" 2>&1)"
if [ "$(cat "$T17/CLAUDE.md")" = "@AGENTS.md" ] && fold_ok "$T17" "$T17/CLAUDE.orig" \
  && head -n 1 "$T17/AGENTS.md" | grep -qF 'kit:agents-pointer' \
  && echo "$OUT24" | grep -q 'single-source mode on (adopt.single_source knob)'; then
  ok "adopt.single_source=true with no flag folds CLAUDE.md into AGENTS.md and names the knob"
else
  no "adopt.single_source=true with no flag did not fold (or did not name the knob)"
fi

# 25. Knob true, --no-single-source: the flag overrides the knob back off; normal two-file
# adopt runs (block lands in CLAUDE.md, CLAUDE.md is not folded, AGENTS.md carries no block).
T18="$(newrepo)"
printf '# Repo\n\nKNOB-OVERRIDE-CONTENT\n' > "$T18/CLAUDE.md"
OUT25="$(bash "$KT/lib/adopt.sh" --no-single-source "$T18" 2>&1)"
agents_untouched=1
grep -qxF '<!-- kit:adopt -->' "$T18/AGENTS.md" 2>/dev/null && agents_untouched=0
if grep -q KNOB-OVERRIDE-CONTENT "$T18/CLAUDE.md" && grep -qxF '<!-- kit:adopt -->' "$T18/CLAUDE.md" \
  && [ "$agents_untouched" -eq 1 ] && ! echo "$OUT25" | grep -q 'single-source mode on'; then
  ok "--no-single-source overrides a true knob back off (normal two-file adopt runs)"
else
  no "--no-single-source did not override the true knob"
fi

# 26. Knob false, --single-source: unchanged existing behaviour (the flag still folds).
set_single_source_knob false
T19="$(newrepo)"
printf '# Repo\n\nKNOB-FALSE-FLAG-CONTENT\nsecond line\n' > "$T19/CLAUDE.md"; cp "$T19/CLAUDE.md" "$T19/CLAUDE.orig"
OUT26="$(bash "$KT/lib/adopt.sh" --single-source "$T19" 2>&1)"
if [ "$(cat "$T19/CLAUDE.md")" = "@AGENTS.md" ] && fold_ok "$T19" "$T19/CLAUDE.orig" \
  && head -n 1 "$T19/AGENTS.md" | grep -qF 'kit:agents-pointer' \
  && echo "$OUT26" | grep -q 'single-source mode on (--single-source flag)'; then
  ok "adopt.single_source=false plus --single-source still folds (flag beats a false knob)"
else
  no "adopt.single_source=false plus --single-source did not fold"
fi


# ------------------------------------------------------------------------------------------
# SPEC-371: adopt writes a small pointer AGENTS.md. Decision by hash: absent -> pointer; equals
# the pointer -> silent; known old copy -> notice, swapped only by --refresh --swap-agents;
# anything else -> left alone with a drift line. Every case runs against temp repos.
# ------------------------------------------------------------------------------------------
POINTER="lib/adopt/AGENTS.pointer.md"
KNOWN="lib/adopt/agents-known.sha256"
sha_of() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 < "$1"; else sha256sum < "$1"; fi | cut -d' ' -f1; }
old_kit_copy() { git show "$(git log --format=%H -- AGENTS.md | tail -n 1):AGENTS.md"; }
dcount() { diff "$1" "$2" | grep -c '^[<>]'; }
seed_old() { local d; d="$(newrepo)"; old_kit_copy > "$d/AGENTS.md"; echo "$d"; }

# T1 / AC-1 / AC-2: a fresh adopt writes a pointer at or under the cap that names the contract.
P1="$(newrepo)"; bash lib/adopt.sh "$P1" >/dev/null
# shellcheck disable=SC2088 # pointer text intentionally carries a literal tilde path
if [ "$(wc -c < "$P1/AGENTS.md")" -le 1200 ] && grep -qF '~/.claude/dwarves-kit/AGENTS.md' "$P1/AGENTS.md" \
  && head -n 1 "$P1/AGENTS.md" | grep -qF 'kit:agents-pointer' && cmp -s "$P1/AGENTS.md" "$POINTER"; then
  ok "fresh adopt writes the pointer: at or under 1200 bytes, names the installed contract, has the marker"
else
  no "fresh adopt did not write a small pointer that names the contract"
fi

# T2 / AC-3: an edited AGENTS.md survives --refresh and --refresh --swap-agents byte for byte.
P2="$(newrepo)"; bash lib/adopt.sh "$P2" >/dev/null
printf 'LOCAL-EDIT-SENTINEL\n' >> "$P2/AGENTS.md"; cp "$P2/AGENTS.md" "$P2/AGENTS.before"
bash lib/adopt.sh --refresh "$P2" >/dev/null; c1=1; cmp -s "$P2/AGENTS.md" "$P2/AGENTS.before" && c1=0
bash lib/adopt.sh --refresh --swap-agents "$P2" >/dev/null; c2=1; cmp -s "$P2/AGENTS.md" "$P2/AGENTS.before" && c2=0
if [ "$c1" -eq 0 ] && [ "$c2" -eq 0 ] && grep -q LOCAL-EDIT-SENTINEL "$P2/AGENTS.md"; then
  ok "edited AGENTS.md survives refresh and swap"
else
  no "edited AGENTS.md survives refresh and swap (c1=$c1 c2=$c2)"
fi

# T3 / AC-4: a repo-authored file survives all modes; the line gives its own line count, no diff count.
P3="$(newrepo)"; printf '# Trading\n\nOur own rules.\nSecond rule.\n' > "$P3/AGENTS.md"; cp "$P3/AGENTS.md" "$P3/AGENTS.before"
O3="$(bash lib/adopt.sh "$P3" 2>&1; bash lib/adopt.sh --refresh "$P3" 2>&1; bash lib/adopt.sh --refresh --swap-agents "$P3" 2>&1)"
if cmp -s "$P3/AGENTS.md" "$P3/AGENTS.before" && echo "$O3" | grep -qF 'AGENTS.md is not a kit file, 4 lines (left alone)' \
  && ! echo "$O3" | grep -q 'AGENTS.md differs'; then
  ok "not a kit file: left byte-identical, reports its own line count"
else
  no "not a kit file case (repo-authored AGENTS.md)"
fi

# T4 / AC-5: an unmodified old kit copy is swapped only by --refresh --swap-agents.
P4="$(seed_old)"; cp "$P4/AGENTS.md" "$P4/AGENTS.before"
O4a="$(bash lib/adopt.sh "$P4" 2>&1)"; a=1; cmp -s "$P4/AGENTS.md" "$P4/AGENTS.before" && a=0
O4b="$(bash lib/adopt.sh --refresh "$P4" 2>&1)"; b=1; cmp -s "$P4/AGENTS.md" "$P4/AGENTS.before" && b=0
bash lib/adopt.sh --refresh --swap-agents "$P4" >/dev/null; c=1; cmp -s "$P4/AGENTS.md" "$POINTER" && c=0
if [ "$a" -eq 0 ] && [ "$b" -eq 0 ] && [ "$c" -eq 0 ] \
  && echo "$O4a" | grep -qF 'old kit copy, run --refresh --swap-agents to replace' \
  && echo "$O4b" | grep -qF 'old kit copy, run --refresh --swap-agents to replace'; then
  ok "old copy swap needs flag"
else
  no "old copy swap needs flag (plain=$a refresh=$b swap=$c)"
fi

# T4b: a file equal to the current pointer is a silent no-op in every mode.
P4b="$(newrepo)"; bash lib/adopt.sh "$P4b" >/dev/null
O4c="$(bash lib/adopt.sh "$P4b" 2>&1; bash lib/adopt.sh --refresh "$P4b" 2>&1; bash lib/adopt.sh --refresh --swap-agents "$P4b" 2>&1)"
if cmp -s "$P4b/AGENTS.md" "$POINTER" && ! echo "$O4c" | grep -q 'AGENTS.md'; then
  ok "current pointer is a silent no-op"
else
  no "current pointer printed something about AGENTS.md or changed"
fi

# T4d: the pointer's generic rules apply only where the repo states none of its own. A team repo
# with its own rule section (a CLAUDE.md folded under the pointer) must never read an unconditional
# "stop and ask" above its own rules. yields_ok: line-1 marker, then the defaults heading, then the
# precedence sentence, then the stop-and-ask default, then the repo's own rule section, in that order.
yields_ok() {
  local f="$1" h p s r
  head -n 1 "$f" | grep -qF 'kit:agents-pointer' || return 1
  grep -q '^Rules that hold without it' "$f" && return 1
  h="$(grep -n '^## Kit defaults (apply only where this repo states no rule of its own)$' "$f" | head -n 1 | cut -d: -f1)"
  p="$(grep -n 'wins over the matching default' "$f" | head -n 1 | cut -d: -f1)"
  s="$(grep -n 'Stop and ask a human before' "$f" | head -n 1 | cut -d: -f1)"
  r="$(grep -n '^## Team rules$' "$f" | head -n 1 | cut -d: -f1)"
  [ -n "$h" ] && [ -n "$p" ] && [ -n "$s" ] && [ -n "$r" ] && [ "$h" -lt "$p" ] && [ "$p" -lt "$s" ] && [ "$s" -lt "$r" ]
}
P4D="$(newrepo)"
printf '# Repo\n\n## Team rules\nAn interface change needs no human sign-off; one reviewer on the PR is enough.\n' > "$P4D/CLAUDE.md"; cp "$P4D/CLAUDE.md" "$P4D/CLAUDE.orig"
bash lib/adopt.sh --single-source "$P4D" >/dev/null
if yields_ok "$P4D/AGENTS.md" && fold_ok "$P4D" "$P4D/CLAUDE.orig"; then
  ok "pointer over a repo's own rule section: defaults scoped to repos with no rule of their own, own rules kept below"
else
  no "pointer over a repo's own rule section is not scoped as a default"
fi

# T4e: a repo that holds the previous pointer (unconditional rules) is recognised by hash: a notice
# plus a swap only on --refresh --swap-agents; the same file with an edit is left alone.
P4E="$(newrepo)"
cat > "$P4E/AGENTS.md" <<'OLDPTR'
<!-- kit:agents-pointer v1 -->
# AGENTS.md

This repo uses dwarves-kit. Full contract, advisory (nothing forces you to read it, read it before your first task): ~/.claude/dwarves-kit/AGENTS.md or https://github.com/dwarvesf/dwarves-kit/blob/master/AGENTS.md

Rules that hold without it:
1. Size the work: tiny, normal or full. Full when it touches auth, authz, hooks, data model, data loss, audit or security, an external provider, an API contract, or a migration.
2. A change to behavior or state needs a recorded proof of done under docs/verification/ before you push.
3. Work on a branch and open a PR. Never push to main.
4. Stop and ask a human before: an architecture or interface change, which file is canonical, weakening a test or guardrail, a lighter lane, secrets or access.

No kit on this machine: the rules still apply, nothing enforces them. Ask a human to install it: clone https://github.com/dwarvesf/dwarves-kit, review install.sh, then run it (never pipe it to a shell)
OLDPTR
P4F="$(newrepo)"; cp "$P4E/AGENTS.md" "$P4F/AGENTS.md"; printf 'TEAM-EDIT\n' >> "$P4F/AGENTS.md"; cp "$P4F/AGENTS.md" "$P4F/AGENTS.before"
O4e1="$(bash lib/adopt.sh --refresh "$P4E" 2>&1)"
cp "$P4E/AGENTS.md" "$P4E/AGENTS.before"
bash lib/adopt.sh --refresh --swap-agents "$P4E" >/dev/null; bash lib/adopt.sh --refresh --swap-agents "$P4F" >/dev/null
if echo "$O4e1" | grep -qF 'old kit copy, run --refresh --swap-agents to replace' && cmp -s "$P4E/AGENTS.md" "$POINTER" \
  && cmp -s "$P4F/AGENTS.md" "$P4F/AGENTS.before" && ! cmp -s "$P4E/AGENTS.before" "$POINTER"; then
  ok "previous pointer is a known old copy: swapped only on request, an edited one is left alone"
else
  no "previous pointer migration"
fi
# the current pointer's hash is in the known list, so a later template change still recognises it
grep -q "^$(sha_of "$POINTER") " "$KNOWN" && ok "known list holds the current pointer hash" || no "known list lacks the current pointer hash (run lib/adopt/known-hashes.sh)"

# T4c / AC-4: drift is counted against the MATCHED template.
P5="$(newrepo)"; bash lib/adopt.sh "$P5" >/dev/null; printf 'EDIT-ONE\nEDIT-TWO\n' >> "$P5/AGENTS.md"
n5="$(dcount "$POINTER" "$P5/AGENTS.md")"
O5="$(bash lib/adopt.sh --refresh "$P5" 2>&1)"
if [ "$n5" = 2 ] && echo "$O5" | grep -qF "AGENTS.md differs from the pointer by 2 lines (left alone)"; then
  ok "drift vs pointer"
else
  no "drift vs pointer (expected 2, count=$n5)"
fi
P6="$(seed_old)"; printf 'EDIT-ONE\n' >> "$P6/AGENTS.md"; cp "$P6/AGENTS.md" "$P6/AGENTS.before"
n6="$(dcount AGENTS.md "$P6/AGENTS.md")"
O6="$(bash lib/adopt.sh --refresh --swap-agents "$P6" 2>&1)"
if echo "$O6" | grep -qF "AGENTS.md differs from the old kit contract by $n6 lines (left alone)" && cmp -s "$P6/AGENTS.md" "$P6/AGENTS.before"; then
  ok "drift vs old contract"
else
  no "drift vs old contract (expected $n6)"
fi

# T5 / AC-5: every committed AGENTS.md version is in the known list. A shallow clone cannot say.
if [ "$(git rev-parse --is-shallow-repository)" != "false" ]; then
  echo "SKIP: shallow clone, history incomplete (known list complete against git log)"
else
  miss=0
  for c in $(git log --format=%H -- AGENTS.md); do
    git cat-file -e "$c:AGENTS.md" 2>/dev/null || continue
    h="$(git show "$c:AGENTS.md" | { if command -v shasum >/dev/null 2>&1; then shasum -a 256; else sha256sum; fi; } | cut -d' ' -f1)"
    grep -q "^$h " "$KNOWN" || { miss=$((miss + 1)); echo "  missing from list: $c"; }
  done
  [ "$miss" -eq 0 ] && ok "known list complete against git log" || no "known list complete against git log ($miss missing; run lib/adopt/known-hashes.sh)"
fi

# T5b / AC-9: known-hashes.sh refuses in a shallow clone and leaves the list unchanged. The
# synthetic repo also proves the script works in a full clone, so the refusal is not a broken setup.
KS="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1; mkdir -p "$KS/lib/adopt"; cp lib/adopt/known-hashes.sh "$KS/lib/adopt/"
printf 'KEEP\n' > "$KS/lib/adopt/agents-known.sha256"
git -C "$KS" init -q; printf 'one\n' > "$KS/AGENTS.md"; git -C "$KS" add -A
git -C "$KS" -c user.email=t@t -c user.name=t commit -qm one
printf 'two\n' >> "$KS/AGENTS.md"; git -C "$KS" -c user.email=t@t -c user.name=t commit -qam two
KC="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1; KC="$KC/clone"; git clone -q --depth 1 "file://$KS" "$KC" 2>/dev/null
E5="$(bash "$KC/lib/adopt/known-hashes.sh" 2>&1)"; r5=$?
bash "$KS/lib/adopt/known-hashes.sh" >/dev/null 2>&1; rf=$?
if [ "$r5" -ne 0 ] && echo "$E5" | grep -qi 'shallow' && [ "$(cat "$KC/lib/adopt/agents-known.sha256")" = "KEEP" ] \
  && [ "$rf" -eq 0 ] && [ "$(grep -c '^[0-9a-f]\{64\} agents:' "$KS/lib/adopt/agents-known.sha256")" -eq 2 ]; then
  ok "known-hashes refuses shallow"
else
  no "known-hashes refuses shallow (rc=$r5 full-rc=$rf)"
fi

# T6b / AC-11: --swap-agents alone is refused, exit non-zero, nothing written.
P7="$(seed_old)"; cp "$P7/AGENTS.md" "$P7/AGENTS.before"
E7="$(bash lib/adopt.sh --swap-agents "$P7" 2>&1)"; r7=$?
if [ "$r7" -ne 0 ] && echo "$E7" | grep -qF -- '--refresh' && cmp -s "$P7/AGENTS.md" "$P7/AGENTS.before" && [ ! -f "$P7/CLAUDE.md" ]; then
  ok "swap-agents alone refused"
else
  no "swap-agents alone refused (rc=$r7)"
fi

# T6c / AC-11: --dry-run --refresh --swap-agents plans the swap and writes nothing.
O8="$(bash lib/adopt.sh --dry-run --refresh --swap-agents "$P7" 2>&1)"
if echo "$O8" | grep -qF 'would swap AGENTS.md' && cmp -s "$P7/AGENTS.md" "$P7/AGENTS.before" && [ ! -f "$P7/CLAUDE.md" ]; then
  ok "dry-run swap plans only"
else
  no "dry-run swap plans only"
fi

# T7: --single-source never swaps or reports on an AGENTS.md that already exists, even a known old
# copy under --swap-agents (its text stays a byte-identical prefix; only the existing operate-contract
# block is appended); a CLAUDE.md-only repo gets the pointer plus its folded notes.
P9="$(newrepo)"; printf '# Repo\n\nSINGLE-SOURCE-CONTENT\nsecond line\n' > "$P9/CLAUDE.md"; cp "$P9/CLAUDE.md" "$P9/CLAUDE.orig"
O9="$(bash lib/adopt.sh --single-source "$P9" 2>&1)"; r9=$?
P10="$(newrepo)"; old_kit_copy > "$P10/AGENTS.md"; printf '@AGENTS.md\n' > "$P10/CLAUDE.md"; cp "$P10/AGENTS.md" "$P10/AGENTS.before"
O10="$(bash lib/adopt.sh --single-source --refresh --swap-agents "$P10" 2>&1)"; r10=$?
if ! echo "$O10" | grep -qE 'old kit copy|swapped|differs|not a kit file' && ! echo "$O9" | grep -q 'AGENTS.md:' \
  && head -c "$(wc -c < "$P10/AGENTS.before")" "$P10/AGENTS.md" | cmp -s - "$P10/AGENTS.before" && ! grep -q 'kit:agents-pointer' "$P10/AGENTS.md" \
  && head -n 1 "$P9/AGENTS.md" | grep -qF 'kit:agents-pointer' && fold_ok "$P9" "$P9/CLAUDE.orig" \
  && [ "$r9" -eq 0 ] && [ "$r10" -eq 0 ]; then
  ok "--single-source leaves an existing AGENTS.md alone (no notice, no swap) and folds CLAUDE.md under the pointer"
else
  no "--single-source AGENTS.md handling (rc=$r9/$r10)"
fi

# Operator config with single_source = true: AC-1 and AC-2 still pass (pointer only, no block).
OPD="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1; printf '[adopt]\nsingle_source = true\n' > "$OPD/kit.toml"
P11="$(newrepo)"; KIT_CONFIG_OPERATOR="$OPD" bash lib/adopt.sh "$P11" >/dev/null 2>&1; r12=$?
# shellcheck disable=SC2088 # pointer text intentionally carries a literal tilde path
if [ "$r12" -eq 0 ] && [ "$(wc -c < "$P11/AGENTS.md")" -le 1200 ] && grep -qF '~/.claude/dwarves-kit/AGENTS.md' "$P11/AGENTS.md" \
  && head -n 1 "$P11/AGENTS.md" | grep -qF 'kit:agents-pointer' && [ "$(cat "$P11/CLAUDE.md")" = "@AGENTS.md" ] \
  && KIT_CONFIG_OPERATOR="$OPD" bash lib/adopt.sh --check "$P11" >/dev/null; then
  ok "operator single_source=true: fresh adopt succeeds, pointer under the cap, CLAUDE.md one-line import"
else
  no "operator single_source=true fresh adopt (rc=$r12)"
fi

# Missing pointer template: exit 1, an existing AGENTS.md stays byte-identical, nothing is reported swapped.
MT="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1; mkdir "$MT/lib"; cp lib/adopt.sh "$MT/lib/"; cp -R lib/adopt lib/config "$MT/lib/"; rm -f "$MT/lib/adopt/AGENTS.pointer.md"
P12="$(seed_old)"; cp "$P12/AGENTS.md" "$P12/AGENTS.before"
E12="$(bash "$MT/lib/adopt.sh" --refresh --swap-agents "$P12" 2>&1)"; r13=$?
P13="$(newrepo)"; bash "$MT/lib/adopt.sh" "$P13" >/dev/null 2>&1; r14=$?
if [ "$r13" -eq 1 ] && [ "$r14" -eq 1 ] && cmp -s "$P12/AGENTS.md" "$P12/AGENTS.before" && [ ! -e "$P13/AGENTS.md" ] \
  && ! echo "$E12" | grep -q swapped && echo "$E12" | grep -q 'template missing'; then
  ok "missing pointer template: exit 1, AGENTS.md untouched, nothing reported swapped"
else
  no "missing pointer template (rc=$r13/$r14)"
fi

# Adopting the kit's own tree is refused. Runs on a temp COPY of the tree, never the checkout.
ST="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1; mkdir "$ST/lib"; cp lib/adopt.sh "$ST/lib/"; cp -R lib/adopt lib/config "$ST/lib/"; cp AGENTS.md "$ST/"; cp AGENTS.md "$ST/AGENTS.before"
KO="$(bash "$ST/lib/adopt.sh" "$ST" 2>&1)"; r15=$?
if [ "$r15" -eq 1 ] && echo "$KO" | grep -q "own tree" && cmp -s "$ST/AGENTS.md" "$ST/AGENTS.before" && [ ! -e "$ST/WORKFLOW.md" ]; then
  ok "adopt refuses the kit's own tree"
else
  no "adopt refuses the kit's own tree (rc=$r15)"
fi

# CRLF and BOM old copies: not a known hash, so left alone, and the drift line still names the old contract.
P14="$(newrepo)"; old_kit_copy | sed 's/$/\r/' > "$P14/AGENTS.md"; cp "$P14/AGENTS.md" "$P14/AGENTS.before"
P15="$(newrepo)"; { printf '\357\273\277'; old_kit_copy; } > "$P15/AGENTS.md"; cp "$P15/AGENTS.md" "$P15/AGENTS.before"
O14="$(bash lib/adopt.sh --refresh --swap-agents "$P14" 2>&1)"; O15="$(bash lib/adopt.sh --refresh --swap-agents "$P15" 2>&1)"
if cmp -s "$P14/AGENTS.md" "$P14/AGENTS.before" && cmp -s "$P15/AGENTS.md" "$P15/AGENTS.before" \
  && echo "$O14" | grep -q 'differs from the old kit contract' && echo "$O15" | grep -q 'differs from the old kit contract'; then
  ok "CRLF and BOM old copies are left alone with the old-contract drift line"
else
  no "CRLF/BOM old copies"; echo "$O14"; echo "$O15"
fi

# T8 / AC-10: no source AGENTS.md anywhere still adopts and writes the pointer.
NS="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1; mkdir -p "$NS/lib"; cp lib/adopt.sh "$NS/lib/"; cp -R lib/adopt lib/config "$NS/lib/"
NSTARGET="$(newrepo)" || exit 1; NSEMPTY="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1
CLAUDE_PLUGIN_ROOT="$NSEMPTY" bash "$NS/lib/adopt.sh" "$NSTARGET" >/dev/null 2>&1; r11=$?
if [ "$r11" -eq 0 ] && cmp -s "$NSTARGET/AGENTS.md" "$POINTER"; then ok "no source contract"; else no "no source contract (rc=$r11)"; fi

# --- adopt.agents_only: AGENTS.md is the repo's one instruction file; CLAUDE.md is never written ---
ao_repo() { local d; d="$(newrepo)"; printf '[dev.adopt]\nagents_only = true\n' > "$d/kit.toml"; echo "$d"; }

# AO1: a fresh adopt writes the pointer, the marker and the hook wiring, but no CLAUDE.md;
# --check passes; a second run is a clean no-op.
AO1="$(ao_repo)"
O_AO1="$(bash lib/adopt.sh "$AO1" 2>&1)"
if [ ! -e "$AO1/CLAUDE.md" ] && cmp -s "$AO1/AGENTS.md" "$POINTER" && [ -f "$AO1/docs/verification/README.md" ] \
  && echo "$O_AO1" | grep -q 'agents-only mode on (adopt.agents_only knob)'; then
  ok "agents_only: fresh adopt writes the pointer and no CLAUDE.md, and names the knob"
else
  no "agents_only fresh adopt"; echo "$O_AO1"; ls -a "$AO1"
fi
if bash lib/adopt.sh --check "$AO1" >/dev/null; then ok "agents_only: --check exits 0 with no CLAUDE.md"; else no "agents_only --check"; fi
git -C "$AO1" add -A; git -C "$AO1" -c user.email=t@t -c user.name=t commit -qm "chore: adopt"
bash lib/adopt.sh "$AO1" >/dev/null; bash lib/adopt.sh --refresh "$AO1" >/dev/null
if git -C "$AO1" diff --quiet && [ ! -e "$AO1/CLAUDE.md" ] && [ -z "$(git -C "$AO1" status --porcelain)" ]; then
  ok "agents_only: re-run and --refresh are clean no-ops and never restore CLAUDE.md"
else
  no "agents_only idempotency"; git -C "$AO1" status --short
fi

# AO2: an existing CLAUDE.md is left byte-identical across adopt and --refresh, and a
# repo-authored AGENTS.md gets exactly one managed block (refresh keeps one).
AO2="$(ao_repo)"; printf 'CONSUMER CLAUDE RULES\n@AGENTS.md\n' > "$AO2/CLAUDE.md"; cp "$AO2/CLAUDE.md" "$AO2/CLAUDE.before"
printf 'REPO AGENTS RULES\n' > "$AO2/AGENTS.md"
bash lib/adopt.sh "$AO2" >/dev/null; bash lib/adopt.sh --refresh "$AO2" >/dev/null
s2="$(grep -cxF '<!-- kit:adopt -->' "$AO2/AGENTS.md")"; e2="$(grep -cxF '<!-- /kit:adopt -->' "$AO2/AGENTS.md")"
if cmp -s "$AO2/CLAUDE.md" "$AO2/CLAUDE.before" && [ "$s2" = 1 ] && [ "$e2" = 1 ] \
  && head -n 1 "$AO2/AGENTS.md" | grep -qx 'REPO AGENTS RULES' && ! grep -q '^@AGENTS.md$' "$AO2/AGENTS.md"; then
  ok "agents_only: existing CLAUDE.md untouched; AGENTS.md keeps its text plus one block with no self-import"
else
  no "agents_only existing CLAUDE.md (s=$s2 e=$e2)"; cat "$AO2/AGENTS.md"
fi
if bash lib/adopt.sh --check "$AO2" >/dev/null; then ok "agents_only: --check exits 0 for a repo-authored AGENTS.md carrying the block"; else no "agents_only --check with block"; fi

# AO3: a legacy kit block already inside the consumer CLAUDE.md is not stripped or refreshed.
AO3="$(ao_repo)"; printf 'x\n<!-- kit:adopt -->\nSTALE\n<!-- /kit:adopt -->\n' > "$AO3/CLAUDE.md"; cp "$AO3/CLAUDE.md" "$AO3/CLAUDE.before"
bash lib/adopt.sh --refresh "$AO3" >/dev/null
if cmp -s "$AO3/CLAUDE.md" "$AO3/CLAUDE.before"; then ok "agents_only: --refresh leaves a legacy block in CLAUDE.md alone"; else no "agents_only touched a legacy CLAUDE.md block"; fi

# AO4: --dry-run writes nothing and never plans a CLAUDE.md write.
AO4="$(ao_repo)"
O_AO4="$(bash lib/adopt.sh --dry-run "$AO4" 2>&1)"; R_AO4=$?
if [ "$R_AO4" -eq 0 ] && [ ! -e "$AO4/AGENTS.md" ] && [ ! -e "$AO4/CLAUDE.md" ] && echo "$O_AO4" | grep -q 'would create AGENTS.md' \
  && ! echo "$O_AO4" | grep -q 'would .*CLAUDE\.md' && ! echo "$O_AO4" | grep -q 'append the operate-contract block'; then
  ok "agents_only: --dry-run writes nothing and plans no CLAUDE.md or duplicate block"
else
  no "agents_only dry-run"; echo "$O_AO4"
fi

# AO5: the knob wins over an explicit --single-source, which would otherwise write CLAUDE.md.
# With two DIFFERENT files --single-source alone refuses (exit 1); the key makes it a plain agents-only run.
AO5="$(ao_repo)"; printf 'CLAUDE TEXT\n' > "$AO5/CLAUDE.md"; printf 'AGENTS TEXT\n' > "$AO5/AGENTS.md"
bash lib/adopt.sh --single-source "$AO5" >/dev/null 2>&1; r_ao5=$?
if [ "$r_ao5" -eq 0 ] && [ "$(cat "$AO5/CLAUDE.md")" = "CLAUDE TEXT" ] && grep -qxF '<!-- kit:adopt -->' "$AO5/AGENTS.md"; then
  ok "agents_only: wins over --single-source (differing files adopt, CLAUDE.md untouched)"
else
  no "agents_only vs --single-source (rc=$r_ao5)"
fi
AO5N="$(newrepo)"; printf 'CLAUDE TEXT\n' > "$AO5N/CLAUDE.md"; printf 'AGENTS TEXT\n' > "$AO5N/AGENTS.md"
if bash lib/adopt.sh --single-source "$AO5N" >/dev/null 2>&1; then no "--single-source without the key should refuse differing files"; else ok "negative control: without the key --single-source refuses the same two files"; fi

# AO6: the operator kit.toml can set the key for a repo with no .kit.toml of its own.
OPAO="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1; printf '[adopt]\nagents_only = true\n' > "$OPAO/kit.toml"
AO6="$(newrepo)"
KIT_CONFIG_OPERATOR="$OPAO" bash lib/adopt.sh "$AO6" >/dev/null 2>&1
if [ ! -e "$AO6/CLAUDE.md" ] && [ -f "$AO6/AGENTS.md" ]; then ok "agents_only: operator kit.toml sets it for a fresh repo"; else no "agents_only via operator kit.toml"; fi

# AO7: a project key of false (or no key) keeps today's loader. The default is unchanged.
AO7="$(newrepo)"; printf '[adopt]\nagents_only = false\n' > "$AO7/.kit.toml"
bash lib/adopt.sh "$AO7" >/dev/null 2>&1
if grep -q '@AGENTS.md' "$AO7/CLAUDE.md" 2>/dev/null && grep -qxF '<!-- kit:adopt -->' "$AO7/CLAUDE.md"; then
  ok "agents_only = false (and unset) keeps the CLAUDE.md loader"
else
  no "agents_only=false still writes the loader"
fi

# AO8: an old kit AGENTS.md is not given a block (that would change its hash); --refresh --swap-agents still swaps it.
AO8="$(ao_repo)"; old_kit_copy > "$AO8/AGENTS.md"; cp "$AO8/AGENTS.md" "$AO8/AGENTS.before"
bash lib/adopt.sh "$AO8" >/dev/null 2>&1
keep_ok=0; cmp -s "$AO8/AGENTS.md" "$AO8/AGENTS.before" && keep_ok=1
bash lib/adopt.sh --refresh --swap-agents "$AO8" >/dev/null 2>&1
if [ "$keep_ok" -eq 1 ] && cmp -s "$AO8/AGENTS.md" "$POINTER"; then ok "agents_only: an old kit AGENTS.md gets no block and still swaps to the pointer"; else no "agents_only vs --swap-agents (keep=$keep_ok)"; fi

# AO9: --refresh refuses an AGENTS.md with two blocks, or an END before the START, and writes nothing.
AO9="$(ao_repo)"; printf 'top\n<!-- kit:adopt -->\na\n<!-- /kit:adopt -->\nmiddle consumer text\n<!-- kit:adopt -->\nb\n<!-- /kit:adopt -->\n' > "$AO9/AGENTS.md"; cp "$AO9/AGENTS.md" "$AO9/AGENTS.before"
bash lib/adopt.sh --refresh "$AO9" >/dev/null 2>&1; r_ao9=$?
if [ "$r_ao9" -eq 1 ] && cmp -s "$AO9/AGENTS.md" "$AO9/AGENTS.before"; then ok "agents_only: --refresh refuses two blocks and keeps the consumer text between them"; else no "agents_only two blocks (rc=$r_ao9)"; fi
AO9B="$(ao_repo)"; printf '<!-- /kit:adopt -->\nquoted example\n<!-- kit:adopt -->\n' > "$AO9B/AGENTS.md"; cp "$AO9B/AGENTS.md" "$AO9B/AGENTS.before"
bash lib/adopt.sh --refresh "$AO9B" >/dev/null 2>&1; r_ao9b=$?
if [ "$r_ao9b" -eq 1 ] && cmp -s "$AO9B/AGENTS.md" "$AO9B/AGENTS.before"; then ok "agents_only: --refresh refuses an END before the START"; else no "agents_only reversed markers (rc=$r_ao9b)"; fi

# AO10: appending and refreshing the block keeps the file's permission bits.
AO10="$(ao_repo)"; printf 'REPO RULES\n' > "$AO10/AGENTS.md"; chmod 640 "$AO10/AGENTS.md"
bash lib/adopt.sh "$AO10" >/dev/null 2>&1; m1="$(stat -c %a "$AO10/AGENTS.md" 2>/dev/null || stat -f %Lp "$AO10/AGENTS.md")"
printf '<!-- kit:adopt -->\nstale\n<!-- /kit:adopt -->\n' >> "$AO10/AGENTS.md"
bash lib/adopt.sh --refresh "$AO10" >/dev/null 2>&1; m2="$(stat -c %a "$AO10/AGENTS.md" 2>/dev/null || stat -f %Lp "$AO10/AGENTS.md")"
if [ "$m1" = 640 ] && [ "$m2" = 640 ]; then ok "agents_only: the block append keeps the AGENTS.md mode (640)"; else no "agents_only mode after append/refresh ($m1/$m2)"; fi

# AO11: --refresh with agents_only = true removes a tracked pure 1-line @AGENTS.md CLAUDE.md shim.
AO11="$(ao_repo)"; printf '@AGENTS.md\n' > "$AO11/CLAUDE.md"
bash lib/adopt.sh "$AO11" >/dev/null 2>&1
git -C "$AO11" add -A; git -C "$AO11" -c user.email=t@t -c user.name=t commit -qm "chore: init with shim"
OUT_AO11="$(bash lib/adopt.sh --refresh "$AO11" 2>&1)"
if [ ! -e "$AO11/CLAUDE.md" ] && ! git -C "$AO11" ls-files --error-unmatch CLAUDE.md >/dev/null 2>&1 \
  && echo "$OUT_AO11" | grep -q 'removed redundant 1-line @AGENTS.md shim' \
  && bash lib/adopt.sh --check "$AO11" >/dev/null; then
  ok "agents_only: --refresh git-rms a tracked 1-line @AGENTS.md CLAUDE.md shim and --check passes"
else
  no "agents_only tracked shim removal ($OUT_AO11)"
fi
git -C "$AO11" -c user.email=t@t -c user.name=t commit -qm "chore: remove shim"
bash lib/adopt.sh --refresh "$AO11" >/dev/null 2>&1
if git -C "$AO11" diff --quiet && [ -z "$(git -C "$AO11" status --porcelain)" ]; then
  ok "agents_only: second --refresh after shim removal is a clean no-op"
else
  no "agents_only second --refresh after shim removal was not a no-op"
fi

# AO12: --refresh with agents_only = true removes an untracked whitespace/CRLF @AGENTS.md shim;
# --dry-run plans the removal without deleting the file.
AO12="$(ao_repo)"; printf '  @AGENTS.md  \r\n\n' > "$AO12/CLAUDE.md"
OUT_AO12D="$(bash lib/adopt.sh --dry-run --refresh "$AO12" 2>&1)"
if [ -f "$AO12/CLAUDE.md" ] && echo "$OUT_AO12D" | grep -q 'would remove redundant 1-line @AGENTS.md shim'; then
  ok "agents_only: --dry-run --refresh plans shim removal and leaves CLAUDE.md untouched"
else
  no "agents_only dry-run shim removal ($OUT_AO12D)"
fi
bash lib/adopt.sh --refresh "$AO12" >/dev/null 2>&1
if [ ! -e "$AO12/CLAUDE.md" ]; then
  ok "agents_only: --refresh removes an untracked whitespace/CRLF @AGENTS.md shim"
else
  no "agents_only untracked shim was not removed"
fi

# AO13 (negative control): --refresh with agents_only = true NEVER removes a custom CLAUDE.md
# even when it contains @AGENTS.md plus other content.
AO13="$(ao_repo)"; printf '@AGENTS.md\n\nCustom repo instructions.\n' > "$AO13/CLAUDE.md"
cp "$AO13/CLAUDE.md" "$AO13/CLAUDE.before"
bash lib/adopt.sh --refresh "$AO13" >/dev/null 2>&1
if [ -f "$AO13/CLAUDE.md" ] && cmp -s "$AO13/CLAUDE.md" "$AO13/CLAUDE.before"; then
  ok "agents_only [NC]: --refresh never removes a custom CLAUDE.md with extra content"
else
  no "agents_only [NC] unexpectedly touched custom CLAUDE.md"
fi

# --- Unified kit.toml: append beside [repo] + --refresh migration from .kit.toml ---
# UK1: fresh adopt on a repo that already has kit.toml with [repo] appends [dev.modules] and
# [dev.gate] without clobbering [repo].
UK1="$(newrepo)"
cat > "$UK1/kit.toml" <<'TOML'
[repo]
profile = "public-app"
door_paths = ["deploy/macos/firewall.sh", "internal/ghauth/"]
TOML
bash lib/adopt.sh "$UK1" >/dev/null 2>&1
if grep -q '^\[repo\]' "$UK1/kit.toml" && grep -q 'profile = "public-app"' "$UK1/kit.toml" \
  && grep -q 'deploy/macos/firewall.sh' "$UK1/kit.toml" \
  && grep -q '^\[dev\.modules\]' "$UK1/kit.toml" && grep -q '^\[dev\.gate\]' "$UK1/kit.toml" \
  && [ ! -e "$UK1/.kit.toml" ]; then
  ok "unified kit.toml: fresh adopt appends [dev.*] beside existing [repo] without clobbering it"
else
  no "unified kit.toml append beside [repo]"; cat "$UK1/kit.toml"
fi

# UK2: --refresh migrates a tracked .kit.toml into kit.toml under [dev.*], preserving existing
# [repo] in kit.toml and all user values (including nested sections and [[gate.hard_path_exempt]]),
# removes .kit.toml via git rm, and is idempotent on re-run.
UK2="$(newrepo)"
cat > "$UK2/kit.toml" <<'TOML'
[repo]
profile = "private-app"
door_paths = ["infra/"]
TOML
cat > "$UK2/.kit.toml" <<'TOML'
[modules]
board = true
cosmetic = true

[gate]
proof_of_done = true
lane_gates = false

[adopt]
agents_only = true

[lane.normal]
phases = ["spec", "build", "ship"]

[[gate.hard_path_exempt]]
paths = ["tools/demo/*"]
kinds = ["auth"]
reason = "demo only"
TOML
printf '@AGENTS.md\n' > "$UK2/CLAUDE.md"
git -C "$UK2" add -A; git -C "$UK2" -c user.email=t@t -c user.name=t commit -qm "chore: legacy config"
OUT_UK2D="$(bash lib/adopt.sh --dry-run --refresh "$UK2" 2>&1)"
if [ -f "$UK2/.kit.toml" ] && echo "$OUT_UK2D" | grep -q 'would migrate .kit.toml into kit.toml'; then
  ok "unified kit.toml: --dry-run --refresh plans .kit.toml migration without modifying files"
else
  no "unified kit.toml dry-run migration ($OUT_UK2D)"
fi
bash lib/adopt.sh --refresh "$UK2" >/dev/null 2>&1
if [ ! -e "$UK2/.kit.toml" ] && ! git -C "$UK2" ls-files --error-unmatch .kit.toml >/dev/null 2>&1 \
  && [ ! -e "$UK2/CLAUDE.md" ] \
  && grep -q '^\[repo\]' "$UK2/kit.toml" && grep -q 'profile = "private-app"' "$UK2/kit.toml" \
  && grep -q '^\[dev\.modules\]' "$UK2/kit.toml" && grep -q '^cosmetic = true$' "$UK2/kit.toml" \
  && grep -q '^\[dev\.gate\]' "$UK2/kit.toml" && grep -q '^lane_gates = false$' "$UK2/kit.toml" \
  && grep -q '^\[dev\.adopt\]' "$UK2/kit.toml" && grep -q '^agents_only = true$' "$UK2/kit.toml" \
  && grep -q '^\[dev\.lane\.normal\]' "$UK2/kit.toml" \
  && grep -q '^\[\[dev\.gate\.hard_path_exempt\]\]' "$UK2/kit.toml" \
  && bash lib/adopt.sh --check "$UK2" >/dev/null; then
  ok "unified kit.toml: --refresh migrates .kit.toml -> kit.toml [dev.*], preserves [repo], git-rms .kit.toml + shim"
else
  no "unified kit.toml --refresh migration"; cat "$UK2/kit.toml"
fi
git -C "$UK2" add -A; git -C "$UK2" -c user.email=t@t -c user.name=t commit -qm "chore: migrated"
bash lib/adopt.sh --refresh "$UK2" >/dev/null 2>&1
if git -C "$UK2" diff --quiet && [ -z "$(git -C "$UK2" status --porcelain)" ]; then
  ok "unified kit.toml: second --refresh after migration is a clean idempotent no-op"
else
  no "unified kit.toml second --refresh dirtied tree"
fi

# UK3: --refresh migrates an untracked .kit.toml when no kit.toml exists yet.
UK3="$(newrepo)"
printf '[modules]\nboard = false\n[gate]\nproof_of_done = true\n' > "$UK3/.kit.toml"
bash lib/adopt.sh --refresh "$UK3" >/dev/null 2>&1
if [ ! -e "$UK3/.kit.toml" ] && [ -f "$UK3/kit.toml" ] \
  && grep -q '^\[dev\.modules\]' "$UK3/kit.toml" && grep -q '^board = false$' "$UK3/kit.toml" \
  && grep -q '^\[dev\.gate\]' "$UK3/kit.toml"; then
  ok "unified kit.toml: --refresh migrates untracked .kit.toml into fresh kit.toml"
else
  no "unified kit.toml untracked migration"
fi

rm -rf "$AO1" "$AO2" "$AO3" "$AO4" "$AO5" "$AO5N" "$AO6" "$AO7" "$AO8" "$AO9" "$AO9B" "$AO10" "$AO11" "$AO12" "$AO13" "$UK1" "$UK2" "$UK3" "$OPAO"
rm -rf "$T1" "$T2" "$T3" "$T4" "$T5" "$T6" "$T7" "$T13" "$T14" "$T15" "$T16" "$T17" "$T18" "$T19"

# ------------------------------------------------------------------------------------------
# Out-of-place install.sh + installed adopt.sh settings.json wiring, loud missing-source
# warning, and in-place (symlink checkout + plugin) preservation.
# ------------------------------------------------------------------------------------------
if command -v jq >/dev/null 2>&1; then
  KIT_REPO="$(pwd)"

  # 1. Out-of-place install.sh into a throwaway HOME, then installed adopt.sh on a throwaway repo.
  H_OOP="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1
  ( cd "$H_OOP" && HOME="$H_OOP" CLAUDE_DIR="$H_OOP/.claude" KIT_CONFIG_OPERATOR="$NO_OPERATOR" bash "$KIT_REPO/install.sh" >/dev/null 2>&1 )
  if [ -f "$H_OOP/.claude/dwarves-kit/settings.json" ] && [ ! -L "$H_OOP/.claude/dwarves-kit/settings.json" ]; then
    ok "out-of-place install.sh copies root settings.json into the install"
  else
    no "out-of-place install.sh did not copy settings.json into $H_OOP/.claude/dwarves-kit/settings.json"
  fi

  R_OOP="$(newrepo)"
  HOME="$H_OOP" CLAUDE_DIR="$H_OOP/.claude" CLAUDE_PLUGIN_ROOT="" KIT_CONFIG_OPERATOR="$NO_OPERATOR" \
    bash "$H_OOP/.claude/dwarves-kit/lib/adopt.sh" "$R_OOP" >/dev/null 2>&1
  EXPECT_CORE="$(bash -c "source '$KIT_REPO/lib/config/modules.sh'; for m in \$(kit_modules_core); do kit_module_hooks \"\$m\"; done" | tr ' ' '\n' | sed '/^$/d' | sort -u)"
  W_OOP="$(wired_hooks "$R_OOP/.claude/settings.json" | grep -v '^anchor-root\.sh$')"
  if [ -f "$R_OOP/.claude/settings.json" ] && [ -n "$EXPECT_CORE" ] && [ "$W_OOP" = "$EXPECT_CORE" ]; then
    ok "installed adopt.sh after out-of-place install.sh writes .claude/settings.json with enabled core modules' hooks"
  else
    no "installed adopt.sh after out-of-place install.sh did not wire .claude/settings.json (exists=$([ -f "$R_OOP/.claude/settings.json" ] && echo yes || echo no), got=[$W_OOP], want=[$EXPECT_CORE])"
  fi

  R_OOP2="$(newrepo)"
  HOME="$H_OOP" CLAUDE_DIR="$H_OOP/.claude" CLAUDE_PLUGIN_ROOT="" KIT_CONFIG_OPERATOR="$NO_OPERATOR" \
    bash "$H_OOP/.claude/dwarves-kit/lib/adopt.sh" --with cosmetic "$R_OOP2" >/dev/null 2>&1
  W_OOP2="$(wired_hooks "$R_OOP2/.claude/settings.json")"
  if [ -f "$R_OOP2/.claude/settings.json" ] \
    && printf '%s\n' "$W_OOP2" | grep -qx auto-format.sh \
    && ! printf '%s\n' "$W_OOP2" | grep -qx backlog-stage.sh; then
    ok "installed adopt.sh --with cosmetic wires the opted-in module's hooks into .claude/settings.json"
  else
    no "installed adopt.sh --with cosmetic did not wire cosmetic hooks (hooks=[$W_OOP2])"
  fi

  # 2. Truly missing settings.json: adopt.sh must warn loudly on stderr instead of skipping silently.
  rm -f "$H_OOP/.claude/dwarves-kit/settings.json"
  R_MISS="$(newrepo)"
  OUT_MISS="$(HOME="$H_OOP" CLAUDE_DIR="$H_OOP/.claude" CLAUDE_PLUGIN_ROOT="" KIT_CONFIG_OPERATOR="$NO_OPERATOR" \
    bash "$H_OOP/.claude/dwarves-kit/lib/adopt.sh" "$R_MISS" 2>&1)"; RC_MISS=$?
  if [ "$RC_MISS" -eq 0 ] && [ ! -f "$R_MISS/.claude/settings.json" ] \
    && printf '%s\n' "$OUT_MISS" | grep -qi 'warning:.*settings\.json.*not found' \
    && printf '%s\n' "$OUT_MISS" | grep -qi 'skipping'; then
    ok "missing kit settings.json: adopt.sh warns loudly instead of skipping silently"
  else
    no "missing kit settings.json: adopt.sh stayed silent or failed (rc=$RC_MISS, out=[$OUT_MISS])"
  fi

  # Uninstall removes the copied settings.json template cleanly.
  cp "$KIT_REPO/settings.json" "$H_OOP/.claude/dwarves-kit/settings.json"
  ( cd "$H_OOP" && HOME="$H_OOP" CLAUDE_DIR="$H_OOP/.claude" bash "$KIT_REPO/install.sh" --uninstall >/dev/null 2>&1 )
  if [ ! -e "$H_OOP/.claude/dwarves-kit/settings.json" ]; then
    ok "install.sh --uninstall removes the copied settings.json template"
  else
    no "install.sh --uninstall left settings.json behind in $H_OOP/.claude/dwarves-kit/"
  fi

  # 3. In-place symlink checkout install (~/.claude/dwarves-kit -> checkout) keeps working.
  S_KIT="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1
  mkdir -p "$S_KIT/docs" "$S_KIT/.agents"
  cp "$KIT_REPO/install.sh" "$KIT_REPO/kit.toml" "$KIT_REPO/settings.json" "$KIT_REPO/AGENTS.md" "$KIT_REPO/WORKFLOW.md" "$KIT_REPO/VERSION" "$S_KIT/"
  cp "$KIT_REPO/docs/WORKFLOW.md" "$S_KIT/docs/"
  cp -R "$KIT_REPO/docs/impl-playbook" "$S_KIT/docs/"
  cp -R "$KIT_REPO/hooks" "$KIT_REPO/bin" "$KIT_REPO/commands" "$KIT_REPO/agents" "$S_KIT/"
  cp -R "$KIT_REPO/.agents/skills" "$S_KIT/.agents/"
  ( cd "$KIT_REPO" && tar -cf - --exclude='.venv' --exclude='__pycache__' --exclude='*.pyc' --exclude='lib/*/rust/target' --exclude='lib/*/bin/*-rs' lib ) | tar -xpf - -C "$S_KIT"
  H_SYM="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1
  mkdir -p "$H_SYM/.claude"
  ln -s "$S_KIT" "$H_SYM/.claude/dwarves-kit"
  ( cd "$H_SYM" && HOME="$H_SYM" CLAUDE_DIR="$H_SYM/.claude" KIT_CONFIG_OPERATOR="$NO_OPERATOR" bash "$S_KIT/install.sh" --no-mods >/dev/null 2>&1 )
  R_SYM="$(newrepo)"
  HOME="$H_SYM" CLAUDE_DIR="$H_SYM/.claude" CLAUDE_PLUGIN_ROOT="" KIT_CONFIG_OPERATOR="$NO_OPERATOR" \
    bash "$H_SYM/.claude/dwarves-kit/lib/adopt.sh" "$R_SYM" >/dev/null 2>&1
  W_SYM="$(wired_hooks "$R_SYM/.claude/settings.json")"
  if [ -L "$H_SYM/.claude/dwarves-kit" ] && [ -f "$S_KIT/settings.json" ] && [ ! -L "$S_KIT/settings.json" ] \
    && [ -f "$R_SYM/.claude/settings.json" ] \
    && printf '%s\n' "$W_SYM" | grep -qx backlog-stage.sh \
    && printf '%s\n' "$W_SYM" | grep -qx board-row-gate.sh; then
    ok "in-place symlink checkout install keeps settings.json intact and wires project .claude/settings.json"
  else
    no "in-place symlink checkout install failed (hooks=[$W_SYM])"
  fi

  # 4a. Plugin install + compat-only install.sh symlinks settings.json and leaves project settings.json alone without warning.
  H_PLUG="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1
  mkdir -p "$H_PLUG/.claude/plugins/cache/dwarves-marketplace/kit/1.0.0/lib"
  ( cd "$H_PLUG" && HOME="$H_PLUG" CLAUDE_DIR="$H_PLUG/.claude" KIT_CONFIG_OPERATOR="$NO_OPERATOR" bash "$KIT_REPO/install.sh" --no-mods >/dev/null 2>&1 )
  R_PLUG="$(newrepo)"
  OUT_PLUG="$(HOME="$H_PLUG" CLAUDE_DIR="$H_PLUG/.claude" CLAUDE_PLUGIN_ROOT="" KIT_CONFIG_OPERATOR="$NO_OPERATOR" \
    bash "$H_PLUG/.claude/dwarves-kit/lib/adopt.sh" "$R_PLUG" 2>&1)"
  if [ -L "$H_PLUG/.claude/dwarves-kit/settings.json" ] && [ -f "$H_PLUG/.claude/dwarves-kit/settings.json" ] \
    && [ ! -f "$R_PLUG/.claude/settings.json" ] && [ -f "$R_PLUG/kit.toml" ] \
    && printf '%s\n' "$OUT_PLUG" | grep -q 'the kit plugin already registers' \
    && ! printf '%s\n' "$OUT_PLUG" | grep -qi 'settings\.json.*not found'; then
    ok "plugin compat install symlinks settings.json and leaves project settings.json alone without warning"
  else
    no "plugin compat install misbehaved (link=$([ -L "$H_PLUG/.claude/dwarves-kit/settings.json" ] && echo yes || echo no), out=[$OUT_PLUG])"
  fi

  # 4b. In-place plugin cache install (direct CLAUDE_PLUGIN_ROOT) leaves project settings.json alone without warning.
  H_PLUG2="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1
  mkdir -p "$H_PLUG2/.claude/plugins/cache/dwarves-marketplace/kit"
  ln -s "$S_KIT" "$H_PLUG2/.claude/plugins/cache/dwarves-marketplace/kit/1.0.0"
  R_PLUG2="$(newrepo)"
  OUT_PLUG2="$(HOME="$H_PLUG2" CLAUDE_DIR="$H_PLUG2/.claude" CLAUDE_PLUGIN_ROOT="$H_PLUG2/.claude/plugins/cache/dwarves-marketplace/kit/1.0.0" KIT_CONFIG_OPERATOR="$NO_OPERATOR" \
    bash "$H_PLUG2/.claude/plugins/cache/dwarves-marketplace/kit/1.0.0/lib/adopt.sh" "$R_PLUG2" 2>&1)"
  if [ ! -f "$R_PLUG2/.claude/settings.json" ] && [ -f "$R_PLUG2/kit.toml" ] \
    && printf '%s\n' "$OUT_PLUG2" | grep -q 'the kit plugin already registers' \
    && ! printf '%s\n' "$OUT_PLUG2" | grep -qi 'settings\.json.*not found'; then
    ok "in-place plugin cache install leaves project settings.json alone without warning"
  else
    no "in-place plugin cache install misbehaved (out=[$OUT_PLUG2])"
  fi

  rm -rf "$H_OOP" "$R_OOP" "$R_OOP2" "$R_MISS" "$S_KIT" "$H_SYM" "$R_SYM" "$H_PLUG" "$R_PLUG" "$H_PLUG2" "$R_PLUG2"
fi

echo "---"
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
