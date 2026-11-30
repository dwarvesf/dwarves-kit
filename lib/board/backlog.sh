#!/usr/bin/env bash
# backlog.sh -- the Active queue as a kanban board (PHILOSOPHY §6 N2).
#
# The BACKLOG stays a markdown file (one source of truth; no parallel database). This
# helper makes its Status column MECHANICAL: render the board, pick the next queued
# item, flip a row's state, so a pull (`/kit:assign --next`) is scriptable and testable
# instead of a hand-edit. Status vocabulary is declared in states.tsv, including `claimed` (a pulled
# item between `queued` and `speccing`; the cross-session claim itself lives in
# lib/goal/goal-registry.sh, this only records the board state).
#
# Rows are `| <ID> | ... | <status...> |` in the Active queue table, where <ID> is a
# prefixed id like ID-NNN (ops-toolkit), DS-NNN, DF-NNN, BK-NNN, FO-NNN. The status cell
# may carry prose after the keyword (e.g. "queued [re-eval ...]"); only the LEADING
# keyword is the state. Section-header rows (no id cell) are ignored.
#
# BACKLOG_ID_RE overrides the id pattern (default `[A-Z]+-[0-9]+`, matches any prefix).
#
# Usage:
#   backlog.sh board               -> kanban columns (state -> ID + title), exit 0
#   backlog.sh next                -> the first queued row's ID (file order = priority), exit 1 if none
#   backlog.sh get <ID-NNN>        -> the row's full status cell (e.g. "shipped [PR #700]"),
#                                    one compact line like `next`; exit 1 when no row carries the id
#   backlog.sh row <ID-NNN>        -> the row's CONTENT cells as
#                                    "<item>\t<notes>\t<full-status-cell>": item is the cell
#                                    after the id (board-init schema calls it Item; the 6-col
#                                    shape calls it Title), notes is every middle cell joined
#                                    with " | " (empty when the row carries none), status is
#                                    the last cell verbatim. Same no-row (exit 1) and
#                                    duplicate-id (exit 1, dedupe first) contract as `get`.
#                                    `board run` reads a row through this, nothing else does.
#   backlog.sh set <ID-NNN> <state> [note]  -> flip the row's leading status keyword.
#                                    Refuses (exit 1, writes nothing) when <ID-NNN> matches more
#                                    than one row -- a union-merge duplicate would otherwise have
#                                    both rows flipped silently. Run `dedupe` first.
#                                    Never refuses on direction: a move out of a terminal state
#                                    or back to an earlier active state (states.tsv order) still
#                                    writes, with a one-line notice on stderr.
#   backlog.sh dedupe <ID-NNN>     -> collapse duplicate rows sharing one id down to one: keeps
#                                    the shipped/dropped/parked copy (in that order), else the
#                                    last occurrence; a unique id is a no-op
#   backlog.sh dedupe-all [file]   -> sweep every id in the file (default BACKLOG_FILE), not just
#                                    one: for each id with more than one row, keep the first
#                                    non-queued copy (the one a merge flipped), or the first row
#                                    when every copy is still queued. Prints the deduped ids,
#                                    space-separated, empty when nothing changed. Driven by
#                                    `wrap.sh`'s union re-merge after a GitHub conflict, where the
#                                    rows to fix are unknown up front and every one wants the same
#                                    rule; a known single id still goes through plain `dedupe`.
#   backlog.sh lint [file]         -> enumerate malformed board rows (wrong cell count for
#                                    the table's own header, duplicate ids, `\|` escapes the bash parser cannot
#                                    see, non-id first cells, unrecognized statuses).
#                                    Enumerator, exits 0; the fix verbs are dedupe and
#                                    a hand edit.
#   backlog.sh add [--notes TEXT] [--mid VALUE]... [--status STATE] [--section HEADING] [--] <title>
#                                  -> mint the next id and write ONE new row, under the shared
#                                    board lock (the verb that files a new row: `board capture`,
#                                    `board promote`, /kit:assign freeform, /kit:wayfind and
#                                    web-drift all call it). Prints the id. The row is written in
#                                    the target table's own column count, read from its header:
#                                    --mid fills the cells between the title and the status in
#                                    order (--notes is the first), unfilled cells stay empty.
#                                    --section targets the table under that heading line (made
#                                    from the board's first table header when absent); without
#                                    it the row lands at the top of the first `| ID |` table.
#                                    The status must be a legal state (default queued).
#   backlog.sh states              -> the legal state names
#
# BACKLOG_FILE overrides the file path (tests point it at a fixture copy).

set -euo pipefail

BACKLOG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKLOG_FILE="${BACKLOG_FILE:-$BACKLOG_DIR/../../_meta/BACKLOG.md}"  # _meta/ is at repo root (above lib/)
# shellcheck source=lib/gate/default-branch-warn.sh
source "$BACKLOG_DIR/../gate/default-branch-warn.sh" \
  || { echo "FATAL: lib/gate/default-branch-warn.sh missing or unreadable" >&2; exit 1; }

# The machine is declared once, in states.tsv (state, class, next); this file and every other
# reader derive from it, so adding a state is a one-line edit there. A missing table is fatal:
# a board with no vocabulary would accept or reject every write by accident.
STATES_FILE="$BACKLOG_DIR/states.tsv"
[ -r "$STATES_FILE" ] || { echo "FATAL: $STATES_FILE missing or unreadable" >&2; exit 1; }
_machine() { awk -F'\t' '!/^#/ && NF >= 2' "$STATES_FILE"; }
_states_of_class() { _machine | awk -F'\t' -v c="$1" '$2 == c { print $1 }'; }
STATES="$(_machine | cut -f1 | paste -sd ' ' -)"
_TERMINAL_STATES="$(_states_of_class terminal | paste -sd ' ' -)"
BACKLOG_ID_RE="${BACKLOG_ID_RE:-[A-Z]+-[0-9]+}"

_rows() {  # emit: ID<TAB>title<TAB>leading-status
  awk -F'|' -v idre="$BACKLOG_ID_RE" '
    $0 ~ ("^\\| *" idre " *\\|") {
      id=$2;    gsub(/^[ \t]+|[ \t]+$/, "", id)
      title=$3; gsub(/^[ \t]+|[ \t]+$/, "", title); gsub(/\*\*/, "", title)
      status=$(NF-1); gsub(/^[ \t]+|[ \t]+$/, "", status)
      split(status, a, /[ \[(]/); lead=a[1]
      if (length(title) > 72) title = substr(title, 1, 69) "..."
      printf "%s\t%s\t%s\n", id, title, lead
    }' "$BACKLOG_FILE"
}

board() {
  local state found any=0
  for state in $STATES; do
    found="$(_rows | awk -F'\t' -v s="$state" '$3 == s { printf "  %s  %s\n", $1, $2 }')"
    [ -n "$found" ] || continue
    any=1
    printf '%s:\n%s\n' "$state" "$found"
  done
  # states outside the vocabulary surface loudly instead of vanishing
  found="$(_rows | awk -F'\t' -v all="$STATES" 'BEGIN{split(all,t," "); for(i in t) ok[t[i]]=1} !ok[$3] { printf "  %s  %s  (status: %s)\n", $1, $2, $3 }')"
  [ -n "$found" ] && printf 'UNRECOGNIZED:\n%s\n' "$found"
  [ "$any" -eq 1 ] || echo "(no Active-queue rows found)"
  return 0
}

next() {
  local id
  id="$(_rows | awk -F'\t' '$3 == "queued" { print $1; exit }')"
  [ -n "$id" ] || { echo "(no queued items)" >&2; return 1; }
  echo "$id"
}

_is_terminal() { case " $_TERMINAL_STATES " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

# _is_backward <from> <to>: true when both are active and <to> is declared EARLIER than <from>
# in states.tsv. The file order is the only source; awk reads the whole table, so no SIGPIPE.
_is_backward() {
  _machine | awk -F'\t' -v f="$1" -v t="$2" '
    $2 == "active" { n++; if ($1 == f) fi = n; if ($1 == t) ti = n }
    END { exit !(fi && ti && ti < fi) }'
}

# states [--class active|hold|terminal]: the vocabulary, one per line, in declared order.
states() {
  if [ "${1:-}" != "--class" ]; then echo "$STATES" | tr ' ' '\n'; return 0; fi
  case "${2:-}" in
    active|hold|terminal) _states_of_class "$2" ;;
    *) echo "usage: backlog.sh states [--class active|hold|terminal]" >&2; return 64 ;;
  esac
}

# machine: the whole declared table, so an agent reads states, classes and the forward path in
# one call instead of hunting the docs.
machine() {
  printf 'state\tclass\tnext\n'
  _machine
}

get() {
  local id="${1:-}"; [ -n "$id" ] || { echo "usage: backlog.sh get <ID-NNN>" >&2; return 64; }
  # <line>\t<full-status-cell> per matching row, file order -- same awk row-match dedupe uses.
  local rows
  rows="$(awk -v id="$id" -F'|' '
    $0 ~ ("^\\| *" id " *\\|") {
      s = $(NF-1); gsub(/^[ \t]+|[ \t]+$/, "", s)
      printf "%d\t%s\n", NR, s
    }' "$BACKLOG_FILE")"
  # grep -c exits 1 on zero matches, which set -e would turn into a silent death before the
  # error line, so the empty case is tested on $rows itself, not on the count.
  if [ -z "$rows" ]; then
    echo "no Active-queue row for $id" >&2
    return 1
  fi
  local count; count="$(printf '%s\n' "$rows" | grep -c .)"
  # Same ambiguity rule as `set`: a union-merge duplicate makes the id's status unknowable.
  if [ "$count" -gt 1 ]; then
    local joined; joined="$(printf '%s\n' "$rows" | cut -f1 | paste -sd ',' - | sed 's/,/, /g')"
    echo "board get: ${id} matches ${count} rows (lines ${joined}); dedupe first" >&2
    return 1
  fi
  printf '%s\n' "$rows" | cut -f2-
}

# row <id> -- the row's content cells as "item<TAB>notes<TAB>status-cell". Notes is the
# join of every cell between item and status, so a 4-col row (Item|Notes|Status) and a
# 6-col row (Title|Source|Target|Lane|Status) both read cleanly through one shape.
row() {
  local id="${1:-}"; [ -n "$id" ] || { echo "usage: backlog.sh row <ID-NNN>" >&2; return 64; }
  # <line>\t<item>\t<notes>\t<status-cell> per matching row, file order -- the same awk
  # row-match `get` uses, extended past the last cell.
  local rows
  rows="$(awk -v id="$id" -F'|' '
    $0 ~ ("^\\| *" id " *\\|") {
      item=$3;    gsub(/^[ \t]+|[ \t]+$/, "", item); gsub(/\*\*/, "", item)
      notes=""
      for (i = 4; i <= NF - 2; i++) {
        c = $i; gsub(/^[ \t]+|[ \t]+$/, "", c)
        notes = (notes == "") ? c : notes " | " c
      }
      s = $(NF-1); gsub(/^[ \t]+|[ \t]+$/, "", s)
      printf "%d\t%s\t%s\t%s\n", NR, item, notes, s
    }' "$BACKLOG_FILE")"
  if [ -z "$rows" ]; then
    echo "no Active-queue row for $id" >&2
    return 1
  fi
  local count; count="$(printf '%s\n' "$rows" | grep -c .)"
  # Same ambiguity rule as `get`/`set`: a union-merge duplicate makes the row's content
  # unknowable.
  if [ "$count" -gt 1 ]; then
    local joined; joined="$(printf '%s\n' "$rows" | cut -f1 | paste -sd ',' - | sed 's/,/, /g')"
    echo "board row: ${id} matches ${count} rows (lines ${joined}); dedupe first" >&2
    return 1
  fi
  printf '%s\n' "$rows" | cut -f2-
}

# _match_lines <id> -> that id's row line numbers (1-based), one per line, file order
_match_lines() {
  grep -nE "^\| *${1} *\|" "$BACKLOG_FILE" | cut -d: -f1
}

# _mk_tmp / _replace_board: unique temp file cleaned on exit/signals, keep mode, refuse empty rewrite.
_mk_tmp() {
  local s
  _BOARD_TMP=""
  trap '[ -z "${_BOARD_TMP:-}" ] || rm -f "$_BOARD_TMP"' EXIT
  for s in TERM INT HUP; do
    trap "[ -z \"\${_BOARD_TMP:-}\" ] || rm -f \"\$_BOARD_TMP\"; trap - $s; kill -$s \$\$" "$s"
  done
  _BOARD_TMP="$(mktemp "$1.tmp.XXXXXX")"
}
_replace_board() { [ -s "$1" ] || [ ! -s "$2" ] || { echo "backlog.sh: refusing empty rewrite of $2" >&2; return 1; }; chmod "$(stat -L -c '%a' "$2" 2>/dev/null || stat -L -f '%Lp' "$2")" "$1" && mv -f "$1" "$2" && _BOARD_TMP=""; }

set_state() {
  local id="${1:-}" state="${2:-}"; shift 2 2>/dev/null || { echo "usage: backlog.sh set <ID-NNN> <state> [note]" >&2; return 64; }
  # The note is everything left in argv joined by spaces (a legitimate multi-word note is
  # quoted by the caller and arrives as one $1). A caller that appends a flag this script
  # does not parse (e.g. a wrapper forwarding --backlog-file straight through) used to have
  # it silently folded into the note text, corrupting the row; refuse instead.
  for arg in "$@"; do
    case "$arg" in
      --*) echo "backlog.sh set: stray argument after the note: '$arg' (set takes <ID-NNN> <state> [note] only)" >&2; return 64 ;;
    esac
  done
  if [ "$#" -gt 1 ]; then
    echo "backlog.sh set: stray argument after the note: '$2' (set takes <ID-NNN> <state> [note] only)" >&2
    return 64
  fi
  local note="${*:-}"
  echo "$STATES" | tr ' ' '\n' | grep -qx "$state" || { echo "unknown state '$state' (states: $STATES)" >&2; return 64; }
  grep -qE "^\| *${id} *\|" "$BACKLOG_FILE" || { echo "no Active-queue row for $id" >&2; return 1; }
  # A union merge on _meta/BACKLOG.md can re-add a duplicate row for the same id; the awk write
  # below matches every row whose first cell is $id, so writing through a duplicate flips both
  # silently. Refuse instead of guessing which copy is current.
  local match_lines match_count
  match_lines="$(_match_lines "$id")"
  match_count="$(printf '%s\n' "$match_lines" | grep -c .)"
  if [ "$match_count" -gt 1 ]; then
    local joined; joined="$(printf '%s\n' "$match_lines" | paste -sd ',' - | sed 's/,/, /g')"
    echo "board set: ${id} matches ${match_count} rows (lines ${joined}); dedupe first" >&2
    return 1
  fi
  # Replace only the LEADING keyword of the last cell; keep the row's annotation prose.
  # A move out of a terminal state is a reopen. It stays legal (a wrong `shipped` needs a hand
  # repair), but it is a human decision, so the writer is told instead of left to guess.
  local from
  # No early `exit` in the reader: on a large board the writer would take SIGPIPE, and
  # pipefail would kill `set` before it writes (duplicates are already refused above).
  from="$(_rows | awk -F'\t' -v id="$id" '$1 == id { v = $3 } END { print v }')"
  if [ -n "$from" ] && [ "$from" != "$state" ] && _is_terminal "$from"; then
    echo "board set: $id reopens from terminal '$from' to '$state'" >&2
  elif [ -n "$from" ] && _is_backward "$from" "$state"; then
    echo "board set: $id moves back from '$from' to '$state'" >&2
  fi
  _mk_tmp "$BACKLOG_FILE" || return 1
  awk -F'|' -v OFS='|' -v id="$id" -v st="$state" -v note="$note" -v terminal=" $_TERMINAL_STATES " '
    $0 ~ "^\\| *" id " *\\|" {
      cell=$(NF-1); sub(/^[ \t]+/, "", cell)
      rest=cell; sub(/^[A-Za-z-]+/, "", rest)
      # A terminal state ends the row, so its note SUPERSEDES the in-flight ones rather than
      # stacking in front of them. Stacking let a shipped row keep an older note that still
      # described the work as open, and a reader cannot tell which note is current.
      # Only when a note is given: flipping to terminal with no note would otherwise erase
      # the only record the row has and leave nothing in its place.
      if (note != "") {
        if (index(terminal, " " st " ")) rest = " [" note "]"
        else rest = " [" note "]" rest
      }
      $(NF-1) = " " st rest " "
    } { print }' "$BACKLOG_FILE" > "$_BOARD_TMP" && _replace_board "$_BOARD_TMP" "$BACKLOG_FILE" || { rm -f "$_BOARD_TMP"; return 1; }
  echo "$id -> $state"
  kit_warn_default_branch "$BACKLOG_FILE" "board set"
}

dedupe() {
  local id="${1:-}"; [ -n "$id" ] || { echo "usage: backlog.sh dedupe <ID-NNN>" >&2; return 64; }
  # <line>\t<leading-status> per matching row, file order.
  local rows
  rows="$(awk -v id="$id" '
    $0 ~ ("^\\| *" id " *\\|") {
      n = split($0, f, "|"); status = f[n-1]; gsub(/^[ \t]+|[ \t]+$/, "", status)
      split(status, a, /[ \[(]/); printf "%d\t%s\n", NR, a[1]
    }' "$BACKLOG_FILE")"
  # grep -c exits 1 on zero matches, which set -e would turn into a silent death before the
  # error line, so the absent case is tested on $rows itself, not on the count (same as get).
  if [ -z "$rows" ]; then
    echo "no Active-queue row for $id" >&2
    return 1
  fi
  local count; count="$(printf '%s\n' "$rows" | grep -c .)"
  if [ "$count" -le 1 ]; then
    echo "nothing to dedupe"
    return 0
  fi
  # Keep priority: shipped, then dropped, then parked (all resolved/terminal-ish), else the
  # last occurrence in the file (the most recently written copy).
  local keep=""
  for want in shipped dropped parked; do
    keep="$(printf '%s\n' "$rows" | awk -F'\t' -v w="$want" '$2==w{print $1; exit}')"
    [ -n "$keep" ] && break
  done
  [ -n "$keep" ] || keep="$(printf '%s\n' "$rows" | awk -F'\t' 'END{print $1}')"
  local dropped; dropped="$(printf '%s\n' "$rows" | awk -F'\t' -v k="$keep" '$1!=k{print $1}' | paste -sd ',' - | sed 's/,/, /g')"
  local drop_csv; drop_csv="$(printf '%s\n' "$rows" | awk -F'\t' -v k="$keep" '$1!=k{printf "%s,",$1}')"
  _mk_tmp "$BACKLOG_FILE" || return 1
  awk -v dropset="$drop_csv" '
    BEGIN { n = split(dropset, d, ","); for (i = 1; i <= n; i++) if (d[i] != "") skip[d[i]] = 1 }
    !(NR in skip) { print }' "$BACKLOG_FILE" > "$_BOARD_TMP" && _replace_board "$_BOARD_TMP" "$BACKLOG_FILE" || { rm -f "$_BOARD_TMP"; return 1; }
  echo "board dedupe: ${id} kept line ${keep}, dropped lines ${dropped}"
  kit_warn_default_branch "$BACKLOG_FILE" "board dedupe"
}

# dedupe_all [file] -- sweep every duplicated id in one pass (default $BACKLOG_FILE). Unlike
# `dedupe <id>`, which keeps a terminal (shipped/dropped/parked) copy over the last occurrence,
# this rule is the one a union-merge duplicate actually needs: prefer whichever copy is NOT
# queued (the row a branch flipped), file order breaks a tie. Prints the deduped ids.
dedupe_all() {
  local file="${1:-$BACKLOG_FILE}"
  [ -f "$file" ] || return 0
  local ids; ids="$(awk -F'|' -v idre="$BACKLOG_ID_RE" '
    $0 ~ ("^\\| *" idre " *\\|") { id=$2; gsub(/^[ \t]+|[ \t]+$/, "", id); print id }' "$file" \
    | sort | uniq -d)"
  [ -n "$ids" ] || return 0
  local id rows keep skip_csv="" done_ids=""
  for id in $ids; do
    rows="$(awk -v id="$id" -F'|' '
      $0 ~ ("^\\| *" id " *\\|") {
        s = $(NF-1); gsub(/^[ \t]+|[ \t]+$/, "", s); split(s, a, /[ \[(]/)
        printf "%d\t%s\n", NR, a[1]
      }' "$file")"
    keep="$(printf '%s\n' "$rows" | awk -F'\t' '$2 != "queued" { print $1; exit }')"
    [ -n "$keep" ] || keep="$(printf '%s\n' "$rows" | head -n1 | cut -f1)"
    skip_csv="${skip_csv}$(printf '%s\n' "$rows" | awk -F'\t' -v k="$keep" '$1 != k { printf "%s,", $1 }')"
    done_ids="${done_ids}${done_ids:+ }${id}"
  done
  _mk_tmp "$file" || return 1
  awk -v dropset="$skip_csv" '
    BEGIN { n = split(dropset, d, ","); for (i = 1; i <= n; i++) if (d[i] != "") skip[d[i]] = 1 }
    !(NR in skip) { print }' "$file" > "$_BOARD_TMP" && _replace_board "$_BOARD_TMP" "$file" || { rm -f "$_BOARD_TMP"; return 1; }
  kit_warn_default_branch "$file" "board dedupe-all"
  echo "$done_ids"
}

# lint [file] -- enumerate malformed board rows under the bash parser's contract, the
# failures sync and the renderer trip on: wrong cell count, duplicate ids, a `\|`
# escape (legal to the sync parser, invisible to these raw-pipe splits; use &#124;),
# a non-id first cell inside the board table, an unrecognized leading status.
# Enumerator, not a gate: prints findings, exits 0 like lib/lint/scattered-ids.sh.
lint() {
  local file="${1:-$BACKLOG_FILE}"
  [ -f "$file" ] || { echo "backlog.sh lint: no readable file: $file" >&2; return 1; }
  awk -F'|' -v idre="$BACKLOG_ID_RE" -v states="$STATES" '
    BEGIN { split(states, t, " "); for (i in t) ok[t[i]] = 1; n = 0 }
    function report(rule, line, detail) {
      printf "line %s: %s: %s\n", line, rule, detail; n++
    }
    /^[ \t]*\|[ \t]*ID[ \t]*\|/ {
      intable = 1
      # column count from the table header itself: unescaped pipes minus one
      h = $0; gsub(/\\\|/, "", h); ncols = gsub(/\|/, "|", h) - 1
      next
    }
    intable && /^[ \t]*\|[\-: |]*$/ { next }
    intable && $0 !~ /^[ \t]*\|/ { intable = 0 }
    intable && /^[ \t]*\|/ {
      # divider rows are a layout convention: bold prose in cell 1, the rest empty
      rest_empty = 1
      for (i = 3; i < NF; i++) { c = $i; gsub(/^[ \t]+|[ \t]+$/, "", c); if (c != "") rest_empty = 0 }
      if (rest_empty) next
      # cell count is judged on UNESCAPED pipes: a mid-row `\|` is legal to the
      # sync parser and still leaves the status cell readable from the end
      esc = $0; gsub(/\\\|/, "", esc)
      pipes = gsub(/\|/, "|", esc)
      if (pipes != ncols + 1) report("cell-count", NR, "expected " ncols " cells, found " (pipes - 1))
      id = $2; gsub(/^[ \t]+|[ \t]+$/, "", id)
      if (id !~ ("^" idre "$")) { report("id-format", NR, "first cell is not an id: " substr(id, 1, 30)); next }
      seen[id]++; lines[id] = (id in lines) ? lines[id] ", " NR : NR
      status = $(NF - 1); gsub(/^[ \t]+|[ \t]+$/, "", status)
      split(status, a, /[ \[(]/)
      if (!(a[1] in ok)) {
        report("unknown-status", NR, "leading keyword: " a[1])
        # a `\|` inside the status cell splits it into fragments the bash parser
        # misreads; `&#124;` is the workaround (parser-parity fix is staged)
        if ($0 ~ /\\\|/) report("escaped-pipe", NR, "\\| inside the status cell, use &#124;")
      }
    }
    END {
      for (id in seen) if (seen[id] > 1) report("duplicate-id", lines[id], id ": " seen[id] " rows; dedupe first")
      if (n == 0) print "(no lint findings)"
    }' "$file"
}

# add <title> [flags] -- the verb for a NEW row. The flags, the lock, the id mint and the write
# all live in board_add.py (board_lock held across the whole read -> mint -> write); this hands
# over the legal states through the environment, so the one parser validates the status.
add_row() {
  command -v python3 >/dev/null 2>&1 || { echo "backlog.sh add: python3 is required (the board lock lives in sync_core)" >&2; return 1; }
  BOARD_ADD_STATES="$STATES" python3 "$BACKLOG_DIR/board_add.py" add "$BACKLOG_FILE" "$@"
}

# _board_locked <target-file> <argv...>: hold sync_core.board_lock, pass its fd in BACKLOG_LOCK_HELD, and verify that fd matches the target lock path.
_board_locked() {
  local lock_target="$1"; shift
  local mark rc=0 sh; [ -f "${BASH:-}" ] && [ -x "$BASH" ] && [ "${BASH##*/}" = "bash" ] && sh="$BASH" || sh="$(command -v bash 2>/dev/null || echo /bin/bash)"; mark="$(mktemp "${TMPDIR:-/tmp}/backlog-lock.XXXXXX")" || return 1
  BOARD_SYNC_LIB="$BACKLOG_DIR/../sync" python3 - "$lock_target" "$mark" "$sh" "$BACKLOG_DIR/backlog.sh" "$@" <<'PY' || rc=$?
import fcntl, os, signal, subprocess, sys
sys.path.insert(0, os.environ["BOARD_SYNC_LIB"])
from sync_core import board_lock, board_lock_path; os.unlink(sys.argv[2])
if os.environ.get("BACKLOG_LOCK_HELD"):
    try:
        if not os.path.samestat(os.fstat(fd := int(os.environ["BACKLOG_LOCK_HELD"])), os.stat(board_lock_path(sys.argv[1]))): raise OSError
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB); sys.exit(0)
    except (ValueError, OSError): sys.exit(f"backlog.sh {sys.argv[5]}: board lock not held")
with board_lock(sys.argv[1]) as fh:
    if signal.getsignal(signal.SIGINT) is not signal.SIG_IGN: signal.signal(signal.SIGINT, lambda *_: signal.signal(signal.SIGINT, signal.SIG_DFL))
    rc = subprocess.Popen(sys.argv[3:], pass_fds=(fh.fileno(),), env=dict(os.environ, BACKLOG_LOCK_HELD=str(fh.fileno()))).wait()
    if rc == -signal.SIGINT: signal.signal(signal.SIGINT, signal.SIG_DFL); os.kill(os.getpid(), signal.SIGINT)
    sys.exit(128 - rc if rc < 0 else rc)
PY
  [ ! -e "$mark" ] || { rm -f "$mark"; [ "$rc" -ne 0 ] || { echo "backlog.sh ${1}: lock wrapper did not run" >&2; rc=1; }; }; return "$rc"
}

main() {
  local sub="${1:-}"; shift || true
  # Every verb but `states` reads BACKLOG_FILE; a wrapper pointing it at a moved or
  # misspelled path used to fail deep inside _rows()'s awk call with a bare "can't open
  # file" and exit 2, naming neither the variable nor the wrapper as the likely cause.
  # dedupe-all and lint take their own file argument; they never read BACKLOG_FILE then, so a
  # kit install with no default board (a fresh public clone has no _meta/) still runs them.
  local need_default=1
  case "$sub" in dedupe-all|lint) [ -n "${1:-}" ] && need_default=0 ;; esac
  if [ "$sub" != "states" ] && [ "$sub" != "machine" ] && [ "$need_default" -eq 1 ] && [ ! -r "$BACKLOG_FILE" ]; then
    echo "backlog.sh: no board at $BACKLOG_FILE (the kit's own board is not in the public tree; set BACKLOG_FILE or pass a file)" >&2
    return 1
  fi
  case "$sub" in
    set|dedupe|dedupe-all)
      if command -v python3 >/dev/null 2>&1; then
        # dedupe-all takes an optional file argument; lock the file actually written.
        local lock_target="$BACKLOG_FILE"
        [ "$sub" = "dedupe-all" ] && [ -n "${1:-}" ] && lock_target="$1"
        _board_locked "$lock_target" "$sub" "$@" || return $?; [ -n "${BACKLOG_LOCK_HELD:-}" ] || return 0
      else echo "backlog.sh ${sub}: python3 is required (the board lock lives in sync_core)" >&2; return 1
      fi
      ;;
  esac
  case "$sub" in
    board)      board ;;
    next)       next ;;
    get)        get "$@" ;;
    row)        row "$@" ;;
    set)        set_state "$@" ;;
    dedupe)     dedupe "$@" ;;
    dedupe-all) dedupe_all "$@" ;;
    lint)       lint "$@" ;;
    add)        add_row "$@" ;;
    states)     states "$@" ;;
    machine)    machine ;;
    *) echo "backlog.sh: unknown verb '${sub}' (to read one row: get <ID-NNN>)" >&2
       echo "usage: backlog.sh {board|next|get <ID-NNN>|row <ID-NNN>|set <ID-NNN> <state> [note]|dedupe <ID-NNN>|dedupe-all [file]|lint [file]|add [--notes T] [--status S] [--section H] [--] <title>|states [--class C]|machine}" >&2; return 64 ;;
  esac
}

main "$@"
