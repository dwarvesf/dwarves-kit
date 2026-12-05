#!/usr/bin/env bash
# kit-verb: adopt pointer | inject the small AGENTS.md pointer, proof marker and CLAUDE.md loader into a target repo, hash-safe and idempotent
# adopt.sh -- idempotently inject the dwarves-kit operate-contract into a target repo.
#
# Adoption = the per-repo trigger that makes an agent classify + pick a lane and that makes the
# ship-gate engage. It injects a small AGENTS.md POINTER (lib/adopt/AGENTS.pointer.md: four default rules
# that yield to a repo's own rules, plus where the full contract lives) + a proof marker + pointers; it never copies the engine
# (lib/, the full WORKFLOW matrix) -- the gate machinery reads those from the install
# ($KIT_ROOT). Non-destructive: a local AGENTS.md is never overwritten (only a known unmodified
# kit copy is replaced, and only by --refresh --swap-agents) and the proof marker never is.
#
# The CLAUDE.md loader uses an `@AGENTS.md` import (Claude Code includes the file, not just a
# "go read it" pointer; absorbed from repository-harness's --claude shim). A repo that wants
# AGENTS.md as its only instruction file sets `adopt.agents_only = true` (see below).
#
# Usage: adopt.sh [--check | --dry-run | --refresh [--swap-agents]] [--single-source | --no-single-source] [--with <a,b,c>] <target-dir>
#   --check   : report status only (exit 0 adopted / 1 not), write nothing.
#   --dry-run : print what would change, write nothing.
#   --refresh : re-sync the kit-managed pieces (WORKFLOW pointer + the CLAUDE.md loader block)
#               to their current form. A local AGENTS.md + the proof marker are still never overwritten.
#   --swap-agents : with --refresh only. Replace an AGENTS.md that is a known unmodified old kit
#               copy (hash in lib/adopt/agents-known.sha256) with the current pointer. Without
#               it such a file only gets a notice. An edited or repo-authored file is left alone
#               in every mode; adopt prints how far it drifts. Refused without --refresh.
#   --single-source : for a repo that wants to keep exactly one agent guide. Folds an existing
#               CLAUDE.md into AGENTS.md (`git mv`) and leaves CLAUDE.md as a one-line
#               `@AGENTS.md` import, then targets the operate-contract block at AGENTS.md instead
#               of CLAUDE.md. AGENTS.md is the pointer plus the folded notes (neither file: the pointer
#               alone; the block is skipped when AGENTS.md is the pointer). Already single-source:
#               no-op. Both files exist and differ: refuses (exit 1), writes nothing -- merge by hand. The root-only
#               knob `adopt.single_source` (default false) turns this mode on without the flag;
#               `--single-source` always wins, and `--no-single-source` forces it off over a
#               `true` knob. Whichever of the flag or the knob turned it on, adopt prints one
#               line naming which.
#   adopt.agents_only (kit.toml knob, default false; a project .kit.toml may set it): the repo keeps
#               AGENTS.md as its ONE instruction file. adopt, fresh or --refresh, never creates,
#               restores or edits CLAUDE.md, and an existing CLAUDE.md is left exactly as found.
#               The operate-contract block lands in AGENTS.md (the same managed block --single-source
#               writes). AGENTS.md itself is still created as the pointer when absent and never
#               overwritten when present. Claude Code v2.1.277 and later reads AGENTS.md directly
#               when no CLAUDE.md exists in the working directory or above it; older builds, and
#               some later sessions (Bedrock, telemetry off) before v2.1.281, read only CLAUDE.md.
#               It wins over --single-source and adopt.single_source, which both write a CLAUDE.md.
#   --with <a,b,c> : only meaningful the first time (seeding a fresh <target>/.kit.toml): the
#               named modules start `true` in the seeded [modules] section instead of the
#               kit-root defaults. Ignored (with a note) once <target>/.kit.toml exists -- a
#               project's own config is never overwritten by re-running adopt.
#
# Per-project override close-out (goal 06): the resolver (lib/config/kit-config.sh,
# goal 01) already merges <target>/.kit.toml over the kit-root default. This closes the loop:
# adopt seeds a starter <target>/.kit.toml (opt-in; never overwritten after creation) and, on
# EVERY run (fresh or --refresh), wires the currently-enabled HOOK-bearing modules into
# <target>/.claude/settings.json via a jq MERGE (never a wholesale file rewrite -- other entries
# in that file are preserved). The module list and each module's hooks come from the ONE module
# table, lib/config/modules.tsv (the same file install.sh reads); a module with no hook (queue,
# stats, ...) is recorded in .kit.toml but never touches settings.json. On a machine with the kit
# plugin installed it leaves the project's settings.json alone: the plugin's hooks.json already
# registers every hook, under a different command string, so a second set would fire twice.
# (A hook the operator's own ~/.claude/settings.json also wires is fine: Claude Code runs an
# identical handler once.) The project file is committed and shared, so it never changes on the
# strength of one machine's plugin. This is "wired at adopt time", not read
# per hook fire: re-running adopt.sh (an explicit, deliberate action) recomputes the project's
# wired set from its CURRENT .kit.toml; nothing reads .kit.toml at hook-fire time.
set -uo pipefail

KIT_ROOT="${CLAUDE_PLUGIN_ROOT:-$HOME/.claude/dwarves-kit}"
# KIT_ROOT is THIS machine's absolute install path. Never render it into a consumer repo:
# those files get committed, so an expanded /Users/<operator> leaks a personal home to every
# reader of that repo. KIT_REF is the portable form the consumer's own shell expands, and it
# resolves for every install mode because install.sh keeps ~/.claude/dwarves-kit pointing at
# the install (in place, or via the per-dir compat symlinks). settings.json already writes its
# hook commands as $HOME/.claude/dwarves-kit/hooks/*.sh for the same reason.
# shellcheck disable=SC2088 # intentional literal tilde rendered into committed consumer files
KIT_REF="~/.claude/dwarves-kit"
CLAUDE_DIR="${CLAUDE_DIR:-$HOME/.claude}"   # overridable for fixtures, like install.sh
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_ROOT="$(cd "$SELF_DIR/.." && pwd)"   # the dwarves-kit repo root when run from its lib/
# The one module table (names, hooks, defaults), shared with install.sh.
# shellcheck source=lib/config/modules.sh
source "$SELF_DIR/config/modules.sh" || { echo "adopt: module table missing: $SELF_DIR/config/modules.sh" >&2; exit 1; }
KIT_KNOWN_MODULES="$(kit_modules_known)"
START="<!-- kit:adopt -->"               # managed-block markers in the consumer CLAUDE.md
END="<!-- /kit:adopt -->"

tmp=""                                   # scratch file; the trap cleans it up on any early exit
trap 'rm -f "$tmp"' EXIT

usage() { echo "usage: adopt.sh [--check | --dry-run | --refresh [--swap-agents]] [--single-source | --no-single-source] [--with <a,b,c>] [--] <target-dir>" >&2; exit 64; }

CHECK=0 DRY=0 REFRESH=0 SWAP=0 SINGLE_FLAG="" WITH_ARG=""
while [ $# -gt 0 ]; do
  case "$1" in
    --check) CHECK=1; shift;;
    --dry-run) DRY=1; shift;;
    --refresh) REFRESH=1; shift;;
    --swap-agents) SWAP=1; shift;;
    --single-source) SINGLE_FLAG=1; shift;;
    --no-single-source) SINGLE_FLAG=0; shift;;
    --with) shift; WITH_ARG="${1:-}"; shift;;
    --with=*) WITH_ARG="${1#--with=}"; shift;;
    --) shift; break;;
    -*) usage;;
    *) break;;
  esac
done
[ "$SWAP" -eq 0 ] || [ "$REFRESH" -eq 1 ] || { echo "adopt: --swap-agents needs --refresh" >&2; usage; }
TARGET="${1:-}"; [ -n "$TARGET" ] || usage
[ -d "$TARGET" ] || { echo "adopt: target dir not found: $TARGET" >&2; exit 1; }
# The kit's own tree is never a target: adopt would write a pointer over the source contract.
target_real="$(cd "$TARGET" && pwd -P)"
for kit_dir in "$SRC_ROOT" "$KIT_ROOT"; do
  [ -d "$kit_dir" ] && [ "$target_real" = "$(cd "$kit_dir" && pwd -P)" ] \
    && { echo "adopt: refusing to adopt the kit's own tree: $TARGET" >&2; exit 1; }
done

agents="$TARGET/AGENTS.md"
workflow="$TARGET/WORKFLOW.md"
claude="$TARGET/CLAUDE.md"
marker="$TARGET/docs/verification/README.md"
kitfile="$TARGET/kit.toml"
dotkit="$TARGET/.kit.toml"
project_settings="$TARGET/.claude/settings.json"

# Resolve the kit-root kit.toml (dev checkout first, then the install) and load the config
# resolver up front -- both the single_source knob below and the per-project .kit.toml close-
# out further down need them. Load in a function scope so the resolver's own `${1:-}` selftest
# guard never sees adopt.sh's own positional params (TARGET etc).
kit_root_toml=""
for c in "$SRC_ROOT/kit.toml" "$KIT_ROOT/kit.toml"; do
  [ -f "$c" ] && { kit_root_toml="$c"; break; }
done
_kit_load_config_resolver() {
  # shellcheck source=lib/config/kit-config.sh
  source "$SELF_DIR/config/kit-config.sh"
}
RESOLVER_OK=1
_kit_load_config_resolver 2>/dev/null || RESOLVER_OK=0

# adopt.single_source resolution: an explicit --single-source/--no-single-source flag always
# wins; otherwise the root-only knob decides (a project .kit.toml never sets it -- it changes
# what adopt writes into the target).
SINGLE=0
if [ -n "$SINGLE_FLAG" ]; then
  SINGLE="$SINGLE_FLAG"
  [ "$SINGLE" -eq 1 ] && [ "$CHECK" -eq 0 ] && echo "adopt: single-source mode on (--single-source flag)"
elif [ -n "$kit_root_toml" ] && [ "$RESOLVER_OK" -eq 1 ] \
  && [ "$(KIT_CONFIG_ROOT="$(dirname "$kit_root_toml")" kit_config_get_root adopt.single_source false)" = "true" ]; then
  SINGLE=1
  [ "$CHECK" -eq 0 ] && echo "adopt: single-source mode on (adopt.single_source knob)"
fi

# adopt.agents_only: the repo wants AGENTS.md as its one instruction file. Resolved project >
# operator > kit-root, so a project .kit.toml can set it. It only decides which of two files
# adopt writes inside the project being adopted, and adopt is run by hand on that project.
AGENTS_ONLY=0
if [ -n "$kit_root_toml" ] && [ "$RESOLVER_OK" -eq 1 ] \
  && [ "$(KIT_CONFIG_ROOT="$(dirname "$kit_root_toml")" KIT_PROJECT_ROOT="$TARGET" kit_config_get adopt.agents_only false)" = "true" ]; then
  AGENTS_ONLY=1
  if [ "$SINGLE" -eq 1 ]; then
    SINGLE=0
    [ "$CHECK" -eq 0 ] && echo "adopt: adopt.agents_only is on: single-source mode skipped, CLAUDE.md is never written"
  fi
  [ "$CHECK" -eq 0 ] && echo "adopt: agents-only mode on (adopt.agents_only knob): CLAUDE.md is left alone"
fi

# --single-source and agents-only: the operate-contract block lands in AGENTS.md, never in the
# CLAUDE.md `@AGENTS.md` pointer. block_target is used everywhere the block used to hardcode
# $claude; normal mode leaves it pointed at $claude (zero behavior change).
BLOCK_IN_AGENTS=0
{ [ "$SINGLE" -eq 1 ] || [ "$AGENTS_ONLY" -eq 1 ]; } && BLOCK_IN_AGENTS=1
block_target="$claude"
[ "$BLOCK_IN_AGENTS" -eq 1 ] && block_target="$agents"

is_adopted() {
  # -qxF: the marker must be its own full line (matches how awk strips the block). A substring
  # grep would mis-detect a marker quoted inside prose and skip the append path (review #6).
  # Agents-only: there is no CLAUDE.md to require.
  [ -f "$agents" ] && [ -f "$marker" ] && { [ "$AGENTS_ONLY" -eq 1 ] || [ -f "$claude" ]; } \
    && { grep -qxF "$START" "$block_target" 2>/dev/null \
         || { [ "$BLOCK_IN_AGENTS" -eq 1 ] && head -n 1 "$agents" | grep -q '^<!-- kit:agents-pointer'; }; }
}

if [ "$CHECK" -eq 1 ]; then
  is_adopted && { echo "adopted: $TARGET"; exit 0; } || { echo "not adopted: $TARGET"; exit 1; }
fi

# Adopt reads and rewrites these fixed paths. A symlink at any of them, or at a directory above
# them, would send the read or the write to a file outside the project, so refuse the target.
# shellcheck source=lib/config/safe-path.sh
source "$SELF_DIR/config/safe-path.sh"
claude_guard="$claude"; [ "$AGENTS_ONLY" -eq 1 ] && claude_guard=""   # never touched on fresh adopt; shim cleanup checks ! -L
kit_refuse_symlink_path "$TARGET" "$agents" ${claude_guard:+"$claude_guard"} "$workflow" "$marker" "$kitfile" "$dotkit" \
  "$project_settings" "$TARGET/.claude/output-styles" \
  || { echo "adopt: not adopting $TARGET" >&2; exit 1; }

pointer_tpl="$SELF_DIR/adopt/AGENTS.pointer.md"
known_list="$SELF_DIR/adopt/agents-known.sha256"
[ -f "$pointer_tpl" ] || { echo "adopt: pointer template missing: $pointer_tpl" >&2; exit 1; }

# write_pointer <dest> [<notes-file>]: pointer (plus a blank line and the notes) via tmp + mv, so
# a short copy or a full disk never leaves a truncated AGENTS.md. Exit 1 on any failure.
write_pointer() {
  # tmp lives beside the target so mv is a same-filesystem atomic rename; mktemp makes it 0600.
  tmp="$(mktemp "$(dirname "$1")/.AGENTS.md.XXXXXX")" || exit 1
  chmod 0644 "$tmp" || exit 1
  { cat "$pointer_tpl" && { [ -z "${2:-}" ] || { printf '\n' && cat "$2"; }; }; } > "$tmp" && mv "$tmp" "$1" \
    || { echo "adopt: failed to write the pointer to $1" >&2; exit 1; }
}

git -C "$TARGET" rev-parse --git-dir >/dev/null 2>&1 \
  || echo "adopt: warning: $TARGET is not a git repo (adopting at filesystem level anyway)" >&2

# Move any legacy kit logs into the durable ledger root, once. This is the only place besides
# install.sh that copies them; hooks and resolvers never do (lib/telemetry/kit-migrate.sh).
[ "$DRY" -eq 1 ] || bash "$SELF_DIR/telemetry/kit-migrate.sh" || true

did=0
note() { echo "adopt: would $*"; }

# --single-source resolution -- runs before any artifact writes below, and either leaves
# AGENTS.md + CLAUDE.md in a consistent single-source shape or exits 1 having written nothing.
if [ "$SINGLE" -eq 1 ]; then
  claude_exists=0; [ -f "$claude" ] && claude_exists=1
  agents_exists=0; [ -f "$agents" ] && agents_exists=1
  if [ "$claude_exists" -eq 1 ] && [ "$agents_exists" -eq 0 ]; then
    # The common case: fold the existing CLAUDE.md into AGENTS.md, leave a one-line pointer.
    if [ "$DRY" -eq 1 ]; then
      note "git mv CLAUDE.md -> AGENTS.md and replace CLAUDE.md with a one-line @AGENTS.md import"
    else
      # git mv needs CLAUDE.md tracked; fall back to a plain mv for an untracked file or a
      # non-git target (the WARNING above already covered the latter).
      notes="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"; cp "$claude" "$notes" || exit 1
      if ! git -C "$TARGET" rev-parse --git-dir >/dev/null 2>&1 \
        || ! git -C "$TARGET" mv CLAUDE.md AGENTS.md 2>/dev/null; then
        mv "$claude" "$agents"
      fi
      # AGENTS.md becomes the pointer plus the folded repo notes.
      write_pointer "$agents" "$notes"; rm -f "$notes"
      printf '@AGENTS.md\n' > "$claude"
      did=1
    fi
  elif [ "$claude_exists" -eq 1 ] && [ "$agents_exists" -eq 1 ]; then
    if [ "$(cat "$claude" 2>/dev/null)" = "@AGENTS.md" ]; then
      echo "adopt: already single-source: $TARGET"
    else
      echo "adopt: --single-source refuses: $claude and $agents both exist and differ; merge them by hand" >&2
      exit 1
    fi
  elif [ "$claude_exists" -eq 0 ] && [ "$agents_exists" -eq 1 ]; then
    # AGENTS.md only: already the single source, just missing the CLAUDE.md pointer.
    if [ "$DRY" -eq 1 ]; then note "write CLAUDE.md as a one-line @AGENTS.md import"; else
      printf '@AGENTS.md\n' > "$claude"; did=1
    fi
  else
    # Neither exists: the pointer is the single source, CLAUDE.md the one-line import.
    if [ "$DRY" -eq 1 ]; then note "write AGENTS.md (pointer) and CLAUDE.md as a one-line @AGENTS.md import"; else
      write_pointer "$agents"; printf '@AGENTS.md\n' > "$claude"; did=1
    fi
  fi
fi

# The full kit contract, only read to measure drift of an edited old copy: the kit repo (dev)
# first, then the install. Its absence is not an error.
src_agents=""
for c in "$SRC_ROOT/AGENTS.md" "$KIT_ROOT/AGENTS.md"; do
  [ -f "$c" ] && { src_agents="$c"; break; }
done

workflow_block() {
  cat <<EOF
# WORKFLOW.md (pointer)

This repo is adopted into the dwarves-kit. The canonical lanes and the lane x phase gate matrix
live in the installed kit: \`$KIT_REF/WORKFLOW.md\`. Read that for the lanes and the gate at each
phase boundary. The gate machinery (gate-ledger, ship-gate) parses that copy, not this file.
EOF
}

# claude_block $1: pass "self" when block_target IS AGENTS.md (--single-source or agents-only) to drop the
# @AGENTS.md import line -- AGENTS.md importing itself would be circular. Any other value (the
# normal case, writing into CLAUDE.md) keeps the import.
claude_block() {
  printf '%s\n' "$START"
  printf '## Operating layer (dwarves-kit)\n\n'
  [ "${1:-}" = "self" ] || printf '@AGENTS.md\n\n'
  printf 'Before touching code, classify the lane: `bash %s/bin/classify lane classify "<task>"`.\n' "$KIT_REF"
  printf 'A full-lane change records its gates via `%s/bin/gate ledger` or the ship-gate blocks the push.\n' "$KIT_REF"
  printf '%s\n' "$END"
}

sha256_of() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 < "$1"; else sha256sum < "$1"; fi | cut -d' ' -f1; }
diff_lines() { diff "$1" "$2" | grep -c '^[<>]'; }

# 1. AGENTS.md -- a small pointer (lib/adopt/AGENTS.pointer.md). Decided by hash, and every
# unsure branch leaves the file alone: a local file is never rewritten, merged or deleted. Only
# an unmodified old kit copy (hash in agents-known.sha256) is replaced, and only on
# --refresh --swap-agents. --single-source skips this step: AGENTS.md is the folded CLAUDE.md.
if [ "$SINGLE" -eq 1 ]; then :
elif [ ! -f "$agents" ]; then
  if [ "$DRY" -eq 1 ]; then note "create AGENTS.md (pointer)"; else write_pointer "$agents"; fi
  did=1
else
  have="$(sha256_of "$agents")"
  if [ "$have" = "$(sha256_of "$pointer_tpl")" ]; then :
  elif grep -q "^$have " "$known_list" 2>/dev/null; then
    if [ "$SWAP" -eq 1 ]; then
      if [ "$DRY" -eq 1 ]; then note "swap AGENTS.md (known old kit copy) for the pointer"; else
        write_pointer "$agents"; echo "adopt: swapped AGENTS.md (known old kit copy) for the pointer"
      fi
      did=1
    else
      echo "adopt: AGENTS.md: old kit copy, run --refresh --swap-agents to replace"
    fi
  else
    # A CRLF or BOM old copy still matches its first line (and is still left alone).
    first_line="$(head -n 1 "$agents" | sed "1s/^$(printf '\357\273\277')//" | tr -d '\r')"
    case "$first_line" in
      "<!-- kit:agents-pointer"*)
        echo "adopt: AGENTS.md differs from the pointer by $(diff_lines "$pointer_tpl" "$agents") lines (left alone)";;
      "# AGENTS.md: the operating layer")
        if [ -n "$src_agents" ]; then
          echo "adopt: AGENTS.md differs from the old kit contract by $(diff_lines "$src_agents" "$agents") lines (left alone)"
        else
          echo "adopt: AGENTS.md differs from the old kit contract (left alone; installed contract not readable)"
        fi;;
      *) echo "adopt: AGENTS.md is not a kit file, $(grep -c '' "$agents") lines (left alone)";;
    esac
  fi
fi

# 2. WORKFLOW.md pointer -- create if absent; --refresh overwrites to current. Write atomically
# (tmp + mv) so a kill / full disk mid-write can't leave a half-written pointer (review #3).
if [ ! -f "$workflow" ] || { [ "$REFRESH" -eq 1 ] && ! cmp -s <(workflow_block) "$workflow"; }; then
  if [ "$DRY" -eq 1 ]; then note "write WORKFLOW.md pointer"; else
    tmp="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"; workflow_block > "$tmp"; mv "$tmp" "$workflow"
  fi
  did=1
fi

# 3. Operate-contract block -- append once; --refresh replaces the managed block. Normal mode
# writes it into CLAUDE.md as an @AGENTS.md import; --single-source and agents-only write it
# directly into AGENTS.md (block_target), and CLAUDE.md is left alone.
block_mode=""; [ "$BLOCK_IN_AGENTS" -eq 1 ] && block_mode="self"
pointer_is_block=0
[ "$BLOCK_IN_AGENTS" -eq 1 ] && head -n 1 "$agents" 2>/dev/null | grep -q '^<!-- kit:agents-pointer' && pointer_is_block=1
# A dry run on a repo with no AGENTS.md: step 1 would write the pointer, which carries the rules.
[ "$AGENTS_ONLY" -eq 1 ] && [ "$DRY" -eq 1 ] && [ ! -f "$agents" ] && pointer_is_block=1
# Agents-only and an AGENTS.md that is an old kit copy (a known hash, or the old contract's own
# first line): that file carries the rules itself, and a block appended now would change its hash
# so a later --refresh --swap-agents could no longer recognise it.
if [ "$AGENTS_ONLY" -eq 1 ] && [ -f "$agents" ]; then
  if grep -q "^$(sha256_of "$agents") " "$known_list" 2>/dev/null \
    || [ "$(head -n 1 "$agents" | tr -d '\r')" = "# AGENTS.md: the operating layer" ]; then pointer_is_block=1; fi
fi
# keep_mode <from> <to>: the replacement of a file keeps its permission bits (mktemp makes 0600).
keep_mode() { [ -f "$1" ] && chmod "$(stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1" 2>/dev/null)" "$2" 2>/dev/null || :; }
if [ ! -f "$block_target" ] || ! grep -qxF "$START" "$block_target" 2>/dev/null; then
  if [ "$pointer_is_block" -eq 1 ]; then :   # the pointer already carries the rules; no block
  elif [ "$DRY" -eq 1 ]; then note "append the operate-contract block to $block_target"; else
    tmp="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"; { [ -f "$block_target" ] && cat "$block_target"; printf '\n'; claude_block "$block_mode"; } > "$tmp"; keep_mode "$block_target" "$tmp"; mv "$tmp" "$block_target"
  fi
  [ "$pointer_is_block" -eq 1 ] || did=1
elif [ "$REFRESH" -eq 1 ]; then
  # Refuse to refresh a block with a START but no END: the awk strip would drop everything from
  # START to EOF and mv would install the truncated file (silent data loss; review CRITICAL #1).
  # This is exactly the legacy single-sentinel shape, so the operator migrates it by hand.
  if ! grep -qxF "$END" "$block_target" 2>/dev/null; then
    echo "adopt: $block_target has '$START' but no '$END' line; refusing --refresh (would truncate)." >&2
    echo "adopt: add an '$END' line after the managed block, or delete the block, then re-run." >&2
    exit 1
  fi
  # The strip below drops everything between a START line and the next END line. Two STARTs, two
  # ENDs, or an END before the START (a quoted example in a consumer file) would drop text outside
  # the block, so refuse unless the file holds exactly one block in order.
  if [ "$(grep -cxF "$START" "$block_target")" -ne 1 ] || [ "$(grep -cxF "$END" "$block_target")" -ne 1 ] \
    || [ "$(grep -nxF "$START" "$block_target" | cut -d: -f1)" -gt "$(grep -nxF "$END" "$block_target" | cut -d: -f1)" ]; then
    echo "adopt: $block_target holds more than one '$START' / '$END' line, or an '$END' before the '$START'; refusing --refresh (would drop text outside the block)." >&2
    echo "adopt: leave exactly one block, then re-run." >&2
    exit 1
  fi
  if [ "$DRY" -eq 1 ]; then note "refresh the operate-contract block in $block_target"; did=1; else
    tmp="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"
    # END{if(drop)exit 3}: belt-and-suspenders against an unterminated block slipping past the
    # guard above; the `|| exit` stops us from mv-ing a truncated file when awk bails.
    awk -v s="$START" -v e="$END" '
      $0==s{drop=1; next} drop&&$0==e{drop=0; next} !drop{print}
      END{if(drop) exit 3}' "$block_target" > "$tmp" \
      || { echo "adopt: failed to strip the managed block from $block_target (unterminated?)" >&2; exit 1; }
    claude_block "$block_mode" >> "$tmp"
    if cmp -s "$tmp" "$block_target"; then rm -f "$tmp"; else keep_mode "$block_target" "$tmp"; mv "$tmp" "$block_target"; did=1; fi
  fi
fi

# 3b. agents-only shim cleanup (--refresh only): Claude Code v2.1.277+ reads AGENTS.md natively
# when no CLAUDE.md exists. Remove a pure 1-line `@AGENTS.md` shim cleanly without ever touching
# a custom CLAUDE.md or a symlink.
_is_pure_agents_shim() {
  [ -f "$1" ] && [ ! -L "$1" ] || return 1
  local trimmed
  trimmed="$(tr -d '\r' < "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e '/^$/d')"
  [ "$trimmed" = "@AGENTS.md" ]
}
if [ "$AGENTS_ONLY" -eq 1 ] && [ "$REFRESH" -eq 1 ] && _is_pure_agents_shim "$claude"; then
  if [ "$DRY" -eq 1 ]; then
    note "remove redundant 1-line @AGENTS.md shim CLAUDE.md (adopt.agents_only is on)"
  else
    if git -C "$TARGET" rev-parse --git-dir >/dev/null 2>&1 \
      && git -C "$TARGET" ls-files --error-unmatch CLAUDE.md >/dev/null 2>&1; then
      git -C "$TARGET" rm -f -q CLAUDE.md >/dev/null 2>&1 || rm -f "$claude"
    else
      rm -f "$claude"
    fi
    echo "adopt: removed redundant 1-line @AGENTS.md shim CLAUDE.md (adopt.agents_only is on)"
  fi
  did=1
fi

# 4. proof marker -- presence opts this repo into the ship-gate. NEVER overwritten.
if [ ! -f "$marker" ]; then
  if [ "$DRY" -eq 1 ]; then note "create docs/verification/README.md (proof marker)"; else
    mkdir -p "$(dirname "$marker")"
    cat > "$marker" <<EOF
# Verification (proof-of-done marker)

Presence of this file opts this repo into the dwarves-kit proof-of-done ship-gate. A
behavioral/stateful change owes a recorded run here; the shape per loop type comes from the
install: \`bash $KIT_REF/lib/gate/proof-gate.sh contract "<task>"\`.
EOF
  fi
  did=1
fi

# --- Close the per-project override loop (goal 06) ---------------------------------------
# kit_root_toml and the config resolver are already loaded up front (needed for the
# single_source knob before this point too).

# 5. Per-project unified kit.toml ([dev.*] sections; [repo] belongs to repokit and is preserved).
# - Fresh adopt (neither kit.toml nor .kit.toml): seeds kit.toml with [dev.modules] and [dev.gate].
# - Fresh adopt with existing kit.toml that has no [dev.*] sections (e.g. repokit [repo]): appends
#   [dev.modules] and [dev.gate] without clobbering existing sections.
# - --refresh when legacy .kit.toml exists: migrates .kit.toml into kit.toml under [dev.*]
#   (preserving all values and any existing [repo] or [dev.*] sections in kit.toml), then removes
#   .kit.toml (`git rm` if tracked, `rm` otherwise). Idempotent on re-run.
# - Existing devkit config is otherwise never overwritten.
_adopt_has_dev_sections() {
  [ -f "$1" ] && grep -qE '^[[:space:]]*\[+[[:space:]]*dev(\.|])' "$1" 2>/dev/null
}

_adopt_render_dev_sections() {
  local with_norm="" m g v
  [ -n "$WITH_ARG" ] && with_norm=" $(echo "$WITH_ARG" | tr ',' ' ' | xargs) "
  echo "# [dev.*] sections -- this project's devkit overrides of $KIT_REF/kit.toml."
  echo "# [repo] / [repo.*] sections belong to repokit and are preserved untouched."
  echo "# Re-run \`bash $KIT_REF/lib/adopt.sh --refresh <this repo>\` (or /kit:adopt) after"
  echo "# editing [dev.modules] to re-wire this project's .claude/settings.json to match."
  echo "# [dev.gate] is read when a hook fires: set a key to true/false and commit."
  echo ""
  echo "[dev.modules]"
  for m in $KIT_KNOWN_MODULES; do
    if [ -n "$with_norm" ]; then
      case "$with_norm" in *" $m "*) v=true ;; *) v=false ;; esac
    else
      v="$(KIT_CONFIG_ROOT="$(dirname "$kit_root_toml")" KIT_PROJECT_ROOT="$TARGET" kit_config_get "modules.$m" "false")"
    fi
    echo "$m = $v"
  done
  echo ""
  echo "[dev.gate]   # quality gates. An adopted repo starts with proof_of_done and lane_gates ON (the kit root"
  echo "             # keeps them off for a raw install). The others are OPT-IN except board_row_gate,"
  echo "             # fixture_identities and review_verdict (on by default). true turns a gate on for this repo,"
  echo "             # false keeps it off (a false counts once this file is committed). To turn one of the two seeded"
  echo "             # gates off, set \`proof_of_done = false\` or \`lane_gates = false\` below and commit. Safety gates have no key."
  echo "             #   proof_of_done      ship-gate: a load-bearing diff needs a proof-of-done record (seeded true)"
  echo "             #   lane_gates         ship-gate: the lane x phase required gates + the no-Lane refusal (seeded true)"
  echo "             #   understanding_gate Stop hook: blocks a stop that rationalizes unfinished work"
  echo "             #   commit_format      commit-subject lint (conventional type, <=72 chars)"
  echo "             #   board_row_gate     a commit adding a new board row needs a board-row-ok: line"
  echo "             #   fixture_identities ship-gate: refuses fixture git identities on new commits"
  echo "             #   review_verdict     ship-gate: refuses push while spec last ## Review verdict is DO NOT SHIP"
  for g in $(bash "$SELF_DIR/gate/gate-policy.sh" keys 2>/dev/null); do
    case "$g" in
      proof_of_done|lane_gates)
        v="$(KIT_CONFIG_ROOT=/nonexistent KIT_PROJECT_ROOT=/nonexistent kit_config_get "gate.$g" "true")" ;;
      *)
        v="$(KIT_CONFIG_ROOT="$(dirname "$kit_root_toml")" KIT_PROJECT_ROOT="$TARGET" kit_config_get "gate.$g" "false")" ;;
    esac
    echo "$g = $v"
  done
}

# _ADOPT_AWK_MAP_HDR: awk map_hdr(line), a .kit.toml section header renamed under dev.
_ADOPT_AWK_MAP_HDR='
  function map_hdr(line,   pre, br, name, tail, raw, arr) {
    sub(/\r$/, "", line)
    raw = line
    sub(/^[[:space:]]*/, "", raw)
    pre = substr(line, 1, length(line) - length(raw))
    arr = (substr(raw, 1, 2) == "[[")
    if (!match(raw, arr ? "^\\[\\[[^]#]+\\]\\]" : "^\\[[^]#]+\\]")) return line
    br = substr(raw, 1, RLENGTH)
    tail = substr(raw, RLENGTH + 1)
    name = br; gsub(/^\[+[[:space:]]*|[[:space:]]*\]+$/, "", name)
    if (name !~ /^(dev(\.|$)|repo(\.|$))/) name = "dev." name
    return pre (arr ? "[[" name "]]" : "[" name "]") tail
  }'

# _adopt_ere_ok <value>: 0 when <value> is empty or compiles as an ERE.
_adopt_ere_ok() {
  local rc=0
  [ -n "$1" ] || return 0
  printf '' | grep -Eq -- "$1" 2>/dev/null || rc=$?
  [ "$rc" -le 1 ]
}

# _adopt_migrate_dotkit <dotkit> <kitfile> <dest-tmp> -- transform <dotkit> sections to [dev.*]
# and merge with <kitfile> KEY BY KEY: a key <kitfile> already sets wins, every other legacy key is
# inserted into the matching [dev.*] section, and [repo] is left as it is. Three cases follow what
# the readers did before the migration, so it cannot weaken a gate:
#   - extra_hard_paths and hard_path_canaries are read from both files, so they are unioned;
#   - a lane's `light` is not inserted when <kitfile> already sets that lane's `phases`;
#   - a [[...]] table <kitfile> already declares hid the legacy ones, which are kept as comments.
_adopt_migrate_dotkit() {
  local src="$1" existing="$2" dest="$3"
  if [ ! -f "$existing" ]; then
    awk "$_ADOPT_AWK_MAP_HDR"'
      {
        line = $0; sub(/\r$/, "", line)
        if (line ~ /^[[:space:]]*\[/) { print map_hdr(line); next }
        print line
      }
    ' "$src" > "$dest"
    return
  fi
  if ! _adopt_ere_ok "$(_kit_toml_get "$existing" dev.lanes extra_hard_paths)" \
    || ! _adopt_ere_ok "$(_kit_toml_get "$src" lanes extra_hard_paths)"; then
    echo "adopt: extra_hard_paths in $src or $existing is not a valid ERE; fix it, then re-run" >&2
    return 1
  fi
  awk "$_ADOPT_AWK_MAP_HDR"'
    function norm_hdr(s,   h) { h = s; sub(/[[:space:]]*#.*$/, "", h); gsub(/[[:space:]\r]/, "", h); return h }
    # scan <line>: updates depth (open brackets of a value) and tq (inside a multi-line string).
    function scan(s,   i, c, q) {
      q = ""
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (tq != "") { if (substr(s, i, 3) == tq) { tq = ""; i += 2 }; continue }
        if (q != "") { if (c == "\\" && q == "\"") i++; else if (c == q) q = ""; continue }
        if (substr(s, i, 3) == "\"\"\"" || substr(s, i, 3) == "\047\047\047") { tq = substr(s, i, 3); i += 2; continue }
        if (c == "\"" || c == "\047") q = c
        else if (c == "#") return
        else if (c == "[" || c == "{") depth++
        else if (c == "]" || c == "}") depth--
      }
    }
    function open_value() { return depth > 0 || tq != "" }
    function key_of(s,   k) {
      if (s !~ /^[[:space:]]*[^#=[:space:]][^=]*=/) return ""
      k = s; sub(/=.*$/, "", k); gsub(/[[:space:]]/, "", k); return k
    }
    # strings <text>: adds each quoted element of an array value to U, once.
    function strings(text,   n, ln, i, s) {
      n = split(text, ln, "\n")
      for (i = 1; i <= n; i++) {
        s = ln[i]
        if (i == 1) sub(/^[^=]*=/, "", s)
        while (match(s, /^[[:space:],\[\]]*("[^"]*"|\047[^\047]*\047)/)) {
          el = substr(s, 1, RLENGTH); s = substr(s, RLENGTH + 1)
          sub(/^[[:space:],\[\]]*/, "", el); el = substr(el, 2, length(el) - 2)
          if (!(el in U)) { U[el] = 1; UL = UL (UL == "" ? "" : ", ") "\"" el "\"" }
        }
      }
    }
    function scalar(text,   s) {
      s = text; sub(/^[^=]*=[[:space:]]*/, "", s); sub(/[[:space:]]*#.*$/, "", s); gsub(/^["\047]|["\047]$/, "", s); return s
    }
    function commented(text,   s) { s = text; gsub(/\n/, "\n# ", s); return "# " s }
    # emit <entry>: one complete legacy `key = value` of section cur, <entry> holding every line of it.
    function emit(entry,   k, id, a, b, i, n, old) {
      if (mode == "new") { app = app pend entry "\n"; pend = ""; return }
      if (mode == "inert") { app = app commented(pend entry) "\n"; pend = ""; return }
      k = key_of(entry); id = cur SUBSEP k
      if (!(id in kstart)) {
        if (cur ~ /^\[dev\.lane\./ && k == "light" && ((cur SUBSEP "phases") in kstart))
          ins[cur] = ins[cur] "# not in effect before the migration, so left off:\n" commented(entry) "\n"
        else ins[cur] = ins[cur] pend entry "\n"
      } else if ((cur == "[dev.lanes]" && k == "extra_hard_paths") || (cur == "[dev.gate]" && k == "hard_path_canaries")) {
        old = ""
        for (i = kstart[id]; i <= kend[id]; i++) old = old (old == "" ? "" : "\n") E[i]
        if (k == "extra_hard_paths") {
          a = scalar(old); b = scalar(entry)
          if (b != "" && a != b) { repl[kstart[id]] = k " = \"" a (a == "" ? "" : "|") b "\""; for (i = kstart[id] + 1; i <= kend[id]; i++) gone[i] = 1 }
        } else {
          split("", U); UL = ""; strings(old); strings(entry)
          repl[kstart[id]] = k " = [" UL "]"; for (i = kstart[id] + 1; i <= kend[id]; i++) gone[i] = 1
        }
      }
      pend = ""
    }
    fid == 1 {
      E[++ne] = $0
      line = $0; sub(/\r$/, "", line)
      if (!open_value() && line ~ /^[[:space:]]*\[/) { esec = norm_hdr(line); have[esec] = 1; last[esec] = ne; next }
      if (!open_value()) {
        if (line ~ /^[[:space:]]*(#|$)/) next
        ekey = key_of(line); if (ekey != "") kstart[esec, ekey] = ne
      }
      scan(line)
      if (ekey != "") kend[esec, ekey] = ne
      if (esec != "") last[esec] = ne
      next
    }
    FNR == 1 { depth = 0; tq = ""; mode = "preamble" }
    {
      line = $0; sub(/\r$/, "", line)
      if (open_value()) { buf = buf "\n" line; scan(line); if (!open_value()) emit(buf); next }
      if (line ~ /^[[:space:]]*\[/) {
        mapped = map_hdr(line); cur = norm_hdr(mapped)
        # pend holds the comments right above this header: they travel with it.
        if (!(cur in have)) { mode = "new"; app = app (app == "" ? "" : "\n") pend mapped "\n" }
        else if (substr(cur, 1, 2) == "[[") {
          mode = "inert"
          app = app (app == "" ? "" : "\n") pend "# Not migrated as live config: kit.toml already declares " cur ", which replaced these.\n# " mapped "\n"
          print "adopt: note: " cur " entries from .kit.toml were not in effect (kit.toml declares its own); kept as comments" > "/dev/stderr"
        } else mode = "merge"
        pend = ""
        next
      }
      if (line ~ /^[[:space:]]*(#|$)/) {
        # Drop the auto-generated .kit.toml header boilerplate.
        if (mode == "preamble") {
          if (line ~ /^# \.kit\.toml --/ || line ~ /^# Only the keys you set here/ \
              || line ~ /^# default at / || line ~ /^# Re-run `bash .*adopt\.sh/ \
              || line ~ /^# editing \[modules\]/ || line ~ /^# adopt reads \[modules\]/ \
              || line ~ /^# true, commit, and that quality gate/ || line ~ /^[[:space:]]*$/) next
          app = app line "\n"
        } else if (line ~ /^[[:space:]]*#/) pend = pend line "\n"
        else if (mode == "merge") pend = ""
        next
      }
      if (key_of(line) == "") next
      buf = line; scan(line); if (!open_value()) emit(buf)
    }
    END {
      for (s in ins) at[last[s]] = at[last[s]] ins[s]
      for (i = 1; i <= ne; i++) {
        if (i in repl) print repl[i]; else if (!(i in gone)) print E[i]
        if (i in at) printf "%s", at[i]
      }
      if (mode != "merge") app = app pend
      if (app != "") { if (ne) print ""; printf "%s", app }
    }
  ' fid=1 "$existing" fid=2 "$src" > "$dest"
}

if [ -n "$kit_root_toml" ] && [ "$RESOLVER_OK" -eq 1 ]; then
  if [ "$REFRESH" -eq 1 ] && [ -f "$dotkit" ]; then
    if [ "$DRY" -eq 1 ]; then
      note "migrate .kit.toml into kit.toml under [dev.*] and remove .kit.toml"
    else
      tmp="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"
      if _adopt_migrate_dotkit "$dotkit" "$kitfile" "$tmp"; then
        if [ -f "$kitfile" ]; then keep_mode "$kitfile" "$tmp"; else chmod 0644 "$tmp"; fi
        mv "$tmp" "$kitfile"
        if git -C "$TARGET" rev-parse --git-dir >/dev/null 2>&1 \
          && git -C "$TARGET" ls-files --error-unmatch .kit.toml >/dev/null 2>&1; then
          git -C "$TARGET" rm -f -q .kit.toml >/dev/null 2>&1 || rm -f "$dotkit"
        else
          rm -f "$dotkit"
        fi
        echo "adopt: migrated .kit.toml into kit.toml under [dev.*] and removed .kit.toml"
      else
        rm -f "$tmp"
        echo "adopt: failed to migrate $dotkit into $kitfile" >&2
        exit 1
      fi
    fi
    did=1
  elif [ ! -f "$kitfile" ] && [ ! -f "$dotkit" ]; then
    if [ "$DRY" -eq 1 ]; then
      note "seed a starter kit.toml (modules: ${WITH_ARG:-kit-root defaults})"
    else
      tmp="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"
      _adopt_render_dev_sections > "$tmp"
      chmod 0644 "$tmp"
      mv "$tmp" "$kitfile"
    fi
    did=1
  elif [ -f "$kitfile" ] && [ ! -f "$dotkit" ] && ! _adopt_has_dev_sections "$kitfile"; then
    if [ "$DRY" -eq 1 ]; then
      note "append [dev.modules] and [dev.gate] to existing kit.toml (modules: ${WITH_ARG:-kit-root defaults})"
    else
      tmp="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"
      cat "$kitfile" > "$tmp"
      if [ -s "$tmp" ]; then
        [ -z "$(tail -c 1 "$tmp")" ] || printf '\n' >> "$tmp"
        printf '\n' >> "$tmp"
      fi
      _adopt_render_dev_sections >> "$tmp"
      keep_mode "$kitfile" "$tmp"
      mv "$tmp" "$kitfile"
    fi
    did=1
  elif [ -n "$WITH_ARG" ]; then
    existing_cfg="$kitfile"; _adopt_has_dev_sections "$kitfile" || existing_cfg="$dotkit"
    echo "adopt: note: $existing_cfg already exists; --with ignored (edit the file's [dev.modules] section directly)" >&2
  fi
fi

# 6. Per-project hook-module wiring into <target>/.claude/settings.json. Runs on
# EVERY adopt invocation (fresh or --refresh), reading this project's CURRENT .kit.toml (project
# override, else the kit-root default -- the resolver from goal 01), so a hand-edited .kit.toml
# is picked up the next time adopt runs. Never on hook-fire (Not: runtime per-call module
# toggling). A jq MERGE, never a settings.json rewrite: only kit-module hook entries
# (dwarves-kit/hooks/*) are added/removed; every other entry in the file is preserved untouched.
# Modules with no hook in the table never touch settings.json regardless of their .kit.toml value.
if [ -n "$kit_root_toml" ] && [ "$RESOLVER_OK" -eq 1 ] && command -v jq >/dev/null 2>&1; then
  enabled_list="" wired_hook_names=""
  for m in $KIT_KNOWN_MODULES; do
    v="$(KIT_CONFIG_ROOT="$(dirname "$kit_root_toml")" KIT_PROJECT_ROOT="$TARGET" kit_config_get "modules.$m" "false")"
    if [ "$v" = "true" ]; then
      enabled_list="$enabled_list $m"
      wired_hook_names="$wired_hook_names $(kit_module_hooks "$m")"
    fi
  done
  wired_hook_names="$(echo "$wired_hook_names" | xargs)"

  # The plugin registers every hook itself. The project settings.json is committed and shared, so
  # on a plugin machine adopt neither adds hooks to it nor strips any: it leaves the file alone.
  shared_note="" plugin_machine=0
  install_mode="$(CLAUDE_DIR="$CLAUDE_DIR" bash "$SELF_DIR/onboard-detect.sh" mode 2>/dev/null || echo none)"
  case "$install_mode" in
    plugin|both)
      plugin_machine=1
      shared_note=" (project settings.json left alone, the kit plugin already registers every hook)"
      ;;
  esac

  settings_src=""
  for c in "$SRC_ROOT/settings.json" "$KIT_ROOT/settings.json"; do
    [ -f "$c" ] && { settings_src="$c"; break; }
  done

  if [ "$plugin_machine" -eq 1 ]; then
    if [ "$DRY" -eq 1 ]; then note "leave $project_settings alone$shared_note"
    else echo "adopt: project hook-module wiring for $TARGET -> modules:${enabled_list:-<none>}$shared_note"; fi
  elif [ -z "$settings_src" ]; then
    if [ "$SRC_ROOT" = "$KIT_ROOT" ]; then
      echo "adopt: warning: kit settings.json not found in $SRC_ROOT; skipping $project_settings hook wiring (re-run install.sh)" >&2
    else
      echo "adopt: warning: kit settings.json not found in $SRC_ROOT or $KIT_ROOT; skipping $project_settings hook wiring (re-run install.sh)" >&2
    fi
  elif [ "$DRY" -eq 1 ]; then
    note "wire $project_settings for modules:${enabled_list:-<none>} (hooks:${wired_hook_names:-none})"
  elif [ -z "$wired_hook_names" ] && [ ! -f "$project_settings" ]; then
    # Nothing to add and no file to clean: do not create an empty settings.json.
    echo "adopt: project hook-module wiring for $TARGET -> modules:${enabled_list:-<none>}"
  else
    hook_re=""
    for h in $wired_hook_names; do
      esc="$(printf '%s' "$h" | sed 's/\./\\./g')"
      if [ -z "$hook_re" ]; then hook_re="$esc"; else hook_re="$hook_re|$esc"; fi
    done

    # Whole kit command strings, not hook basenames: a rewrite that keeps the same hooks but
    # changes how they are invoked (the anchor-root.sh prefix) is still a change to report.
    before_wired=""
    [ -f "$project_settings" ] && before_wired="$(jq -r '[.hooks // {} | to_entries[]? | .value[]? | .hooks[]? | .command] | .[]' "$project_settings" 2>/dev/null | grep -F 'dwarves-kit/hooks/' | sort -u)"

    filtered="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"
    if [ -n "$hook_re" ]; then
      jq --arg re "$hook_re" '
        .hooks |= (
          to_entries | map(
            .value |= (
              map(.hooks |= map(select(.command | test($re)))) | map(select(.hooks | length > 0))
            )
          ) | from_entries
        )
      ' "$settings_src" > "$filtered" 2>/dev/null || echo '{"hooks":{}}' > "$filtered"
    else
      echo '{"hooks":{}}' > "$filtered"
    fi

    mkdir -p "$(dirname "$project_settings")"
    # One code path for both "no project settings.json yet" and "re-wiring an existing
    # one" (a missing file reads as {}): strip any prior kit-module hook (dwarves-kit/
    # hooks/*, added by an earlier adopt run), then union in the currently-enabled set.
    # Canonicalized (jq -S, arrays sorted by their own JSON text) so a re-run over an
    # UNCHANGED .kit.toml reproduces byte-identical output -- adopt's own idempotency
    # invariant (test-adopt.sh), not just "the same hook names, any order".
    existing_json='{}'
    [ -f "$project_settings" ] && existing_json="$(cat "$project_settings")"
    merged="$(jq -n --argjson existing "$existing_json" --slurpfile kit "$filtered" '
      $existing as $ex | ($kit[0].hooks // {}) as $kh
      | $ex
      | .hooks = (
          ((($ex.hooks // {}) | to_entries
            | map(.value |= (
                map(.hooks |= map(select(.command | tostring | contains("dwarves-kit/hooks/") | not)))
                | map(select(.hooks | length > 0))
              ))
           ) + ($kh | to_entries))
          | group_by(.key)
          | map({
              key: .[0].key,
              value: ([.[].value[]] | unique_by(tostring) | sort_by(tostring))
            })
          | sort_by(.key)
          | from_entries
        )
    ' 2>/dev/null)"
    if [ -n "$merged" ] && echo "$merged" | jq -S '.' >/dev/null 2>&1; then
      echo "$merged" | jq -S '.' > "$project_settings"
    else
      echo "adopt: warning: jq merge of $project_settings failed; left untouched" >&2
    fi
    rm -f "$filtered"

    after_wired=""
    [ -f "$project_settings" ] && after_wired="$(jq -r '[.hooks // {} | to_entries[]? | .value[]? | .hooks[]? | .command] | .[]' "$project_settings" 2>/dev/null | grep -F 'dwarves-kit/hooks/' | sort -u)"
    [ "$before_wired" != "$after_wired" ] && did=1
    echo "adopt: project hook-module wiring for $TARGET -> modules:${enabled_list:-<none>}"
  fi
fi

# 6b. Output style. `[output] style` resolves project > operator > kit-root. A set
# value is written on EVERY adopt run (that is what makes it reconfigurable); the harness's
# own settings.local.json (what /output-style writes) outranks the project file, so a
# person's pick still wins on their machine. An empty value never touches settings.json
# and never removes a style file: handing control back is the operator's edit, not ours.
if [ -n "$kit_root_toml" ] && [ "$RESOLVER_OK" -eq 1 ] && command -v jq >/dev/null 2>&1; then
  style_name="$(KIT_CONFIG_ROOT="$(dirname "$kit_root_toml")" KIT_PROJECT_ROOT="$TARGET" kit_config_get "output.style" "")"
  case "$style_name" in
    */*|*..*) echo "adopt: warning: output.style '$style_name' is not a bare name; ignored" >&2; style_name="" ;;
  esac
  [ -z "$style_name" ] || kit_refuse_symlink_path "$TARGET" "$TARGET/.claude/output-styles/$style_name.md" \
    || { echo "adopt: warning: output style '$style_name' skipped" >&2; style_name=""; }
  if [ -n "$style_name" ]; then
    style_src=""
    for c in "$SRC_ROOT/output-styles/$style_name.md" "$KIT_ROOT/output-styles/$style_name.md"; do
      [ -f "$c" ] && { style_src="$c"; break; }
    done
    style_dst="$TARGET/.claude/output-styles/$style_name.md"
    if [ "$DRY" -eq 1 ]; then
      note "set outputStyle=$style_name in $project_settings$([ -n "$style_src" ] && echo " and copy $style_src -> $style_dst")"
    else
      if [ -n "$style_src" ] && ! cmp -s "$style_src" "$style_dst" 2>/dev/null; then
        mkdir -p "$(dirname "$style_dst")"
        cp "$style_src" "$style_dst"
        did=1
      fi
      existing_style=""
      [ -f "$project_settings" ] && existing_style="$(jq -r '.outputStyle // ""' "$project_settings" 2>/dev/null)"
      if [ "$existing_style" != "$style_name" ]; then
        mkdir -p "$(dirname "$project_settings")"
        existing_json='{}'
        [ -f "$project_settings" ] && existing_json="$(cat "$project_settings")"
        merged="$(jq -S --arg s "$style_name" '.outputStyle = $s' <<<"$existing_json" 2>/dev/null)"
        if [ -n "$merged" ]; then
          printf '%s\n' "$merged" > "$project_settings"
          did=1
        else
          echo "adopt: warning: could not set outputStyle in $project_settings; left untouched" >&2
        fi
      fi
      echo "adopt: output style for $TARGET -> $style_name$([ -z "$style_src" ] && echo ' (not kit-shipped; key only)')"
    fi
  fi
fi

if [ "$DRY" -eq 1 ]; then
  echo "adopt: --dry-run for $TARGET ($([ "$did" -eq 1 ] && echo 'changes above' || echo 'already adopted, nothing to do'))"
else
  echo "adopt: $TARGET ($([ "$did" -eq 1 ] && echo updated || echo 'already adopted, no-op'))"
fi
