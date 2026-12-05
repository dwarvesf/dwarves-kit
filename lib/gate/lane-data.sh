#!/usr/bin/env bash
# kit-verb: lane data | the one reader of lane data ([lane.<name>] and [lanes] in kit.toml) for the gate ledger and the classifier
# lane-data.sh -- the ONE reader of lane data ([lane.<name>] and [lanes] in kit.toml).
# Sourced by gate-ledger.sh (plan, required, check, start) and lane-classify.sh (default
# lane, extra hard paths). Prints nothing on load.
#
# Layers, highest first: the project .kit.toml (only when tracked and clean against HEAD, the
# same rule gate-policy.sh applies, so an agent cannot edit its own lane uncommitted), the
# operator overlay, then the kit root. The kit root is PINNED to the install this script lives
# in: KIT_CONFIG_ROOT and DWARVES_KIT in the environment cannot redirect it.
#
# Meaning of a lane block: a phase in `phases` and not in `light` is required; in both it is
# light; absent it is skipped. Array order is plan order. The winning layer supplies both
# arrays, so an override that sets `phases` and omits `light` has no light phases.
#
# Fail-closed rules: a value that is not a one-line ["a", "b"] array makes the lane unknown.
# A project or operator override naming a phase no kit lane knows is ignored for that lane
# (one stderr line), so a typo never drops a phase silently.
[ -n "${_LANE_DATA_SOURCED:-}" ] && return 0 2>/dev/null || true
_LANE_DATA_SOURCED=1

_LD_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_LD_KIT_ROOT="$(cd "$_LD_DIR/../.." && pwd)"
# shellcheck source=lib/config/kit-config.sh
source "$_LD_DIR/../config/kit-config.sh"
LANE_NAMES="tiny normal full bug backfill"

_ld_kit_file() { printf '%s/kit.toml' "$_LD_KIT_ROOT"; }
_ld_operator_file() { kit_config_operator; }

# _ld_array <raw>: one element per line; exit 1 when raw is not a one-line array of names.
_ld_array() {
  local raw="$1" inner item rc=0
  case "$raw" in \[*\]) ;; *) return 1 ;; esac
  inner="${raw#\[}"; inner="${inner%\]}"
  [ -n "${inner//[[:space:]]/}" ] || return 0
  local IFS=','
  set -f   # a `*` in a value must not glob against the working directory
  # shellcheck disable=SC2086
  for item in $inner; do
    item="${item#"${item%%[![:space:]]*}"}"; item="${item%"${item##*[![:space:]]}"}"
    item="${item#\"}"; item="${item%\"}"
    printf '%s' "$item" | grep -Eq '^[a-z0-9][a-z0-9-]*$' || { rc=1; break; }
    printf '%s\n' "$item"
  done
  set +f
  return "$rc"
}

# lane_rank_of <lane>: strictness rank, tiny 1, normal 2, full 3. The special lanes bug and backfill
# sit at normal's rank. A lane outside the set prints nothing (and exits 1); callers choose how an
# unknown lane reads (the ledger: empty, the classifier: -1). The one place the rank is declared.
lane_rank_of() {
  case "$1" in
    tiny) echo 1 ;;
    normal|bug|backfill) echo 2 ;;
    full) echo 3 ;;
    *) return 1 ;;
  esac
}

# lane_known <name>: 0 when <name> is one of LANE_NAMES.
lane_known() {
  case " $LANE_NAMES " in *" $1 "*) return 0 ;; esac
  return 1
}

# lane_declared_names: every lane name a run may be started in, one line, space separated: LANE_NAMES plus the
# overlay lanes a vertical kit drops into lanes.d as <lane>.plan (the same directory `gate-ledger.sh plan` reads).
# Overlay lanes carry a plan only: they have no gate data, so `check` still fails closed on them.
lane_declared_names() {
  local d="${DWARVES_KIT_LANES_D:-$HOME/.config/dwarves-kit/lanes.d}" f n out="$LANE_NAMES"
  for f in "$d"/*.plan; do
    [ -f "$f" ] || continue
    n="${f##*/}"; n="${n%.plan}"
    printf '%s' "$n" | grep -Eq '^[a-z0-9][a-z0-9-]*$' || continue
    case " $out " in *" $n "*) ;; *) out="$out $n" ;; esac
  done
  printf '%s' "$out"
}

# lane_declared <name>: 0 when <name> is a kit lane or a lanes.d overlay lane.
lane_declared() {
  case " $(lane_declared_names) " in *" $1 "*) return 0 ;; esac
  return 1
}

# lane_spec_header <spec>: the lane a spec's header declares, raw (an unknown name comes back as written so
# check() can fail closed on it). `Lane: full` is canonical; the markdown-bold variants (`**Lane**: full`,
# `**Lane:** full`) parse the same. A leading `- ` list marker is NOT accepted: specs use `- **Lane:** ...`
# in prose bullets, and accepting it would parse a sentence as the lane.
lane_spec_header() {
  [ -r "${1:-}" ] || return 0
  grep -m1 -iE '^(\*\*)?Lane(\*\*)?:' "$1" 2>/dev/null \
    | sed -E 's/^(\*\*)?[Ll]ane(\*\*)?:(\*\*)?[[:space:]]*//; s/[[:space:]].*$//' || true
}

# lane_effective [--default] <ledger-file> [<spec>]: the ONE answer to "which lane does this run owe".
# Ledger lane (display and descent): the last START-AMEND, else the first START, else the spec `Lane:`
# header, else (only with --default) the classifier default. A START or START-AMEND whose lane is not a
# declared lane (old ledgers carry stray `fix`, `light`, `standard`) reads as absent, so the next source
# answers; ledgers are never rewritten.
# Check lane (the ship check): the STRICTER of the spec header and the ledger lane, by lane_rank_of, so a
# plain START cannot shed the header's gates. Two exceptions: an amend written through `--lower --reason`
# (it is immediately preceded by its `lane-lower` override line tagged `via=lane-lower`) may go below the header, and a tie in rank keeps the
# older winner (amend: the ledger lane; start: the header). A lane with no rank (a lanes.d overlay lane, or
# an unknown header) never lowers a ranked one: an unranked ledger lane yields to a kit-lane header, and an
# unranked header under a plain START still wins, as before, so check() fails closed on it.
# Prints "<ledger lane>\t<source>\t<spec header or ->\t<check lane>", source = amend|start|spec|default.
# Prints nothing and exits 1 when no source answers.
lane_effective() {
  local want_default=0 f spec hdr lane="" src="" lowered=0 chk rh rl
  if [ "${1:-}" = "--default" ]; then want_default=1; shift; fi
  f="${1:-}"; spec="${2:-}"
  hdr="$(lane_spec_header "$spec")"
  if [ -r "$f" ]; then
    IFS=$'\t' read -r lane src lowered < <(awk -F' [|] ' -v names=" $(lane_declared_names) " '
      function lane_of(s) { if (match(s, /lane=[^ ]+/)) return substr(s, RSTART + 5, RLENGTH - 5); return "" }
      function ok(l) { return l != "" && index(names, " " l " ") > 0 }
      $2 == "GATE" && $3 == "lane-lower" && $4 == "override" && NF >= 6 && $NF == "via=lane-lower" {
        n = split($5, p, " -> "); if (n >= 2) { t = p[2]; sub(/:.*$/, "", t); pend = t } else pend = ""; next
      }
      $2 == "START-AMEND" { l = lane_of($3); if (ok(l)) { a = l; low = (pend == l) } pend = ""; next }
      $2 == "START" && !seen { seen = 1; l = lane_of($3); if (ok(l)) first = l }
      { pend = "" }
      END { if (a != "") print a "\tamend\t" (low ? 1 : 0); else if (first != "") print first "\tstart\t0" }' "$f") || true
  fi
  if [ -z "$lane" ] && [ -n "$hdr" ]; then lane="$hdr"; src=spec; fi
  if [ -z "$lane" ] && [ "$want_default" = 1 ]; then lane="$(lane_default)"; src=default; fi
  [ -n "$lane" ] || return 1
  chk="$lane"
  if [ -n "$hdr" ] && [ "$lowered" != 1 ] && { [ "$src" = amend ] || [ "$src" = start ]; }; then
    rh="$(lane_rank_of "$hdr")" || rh=""
    rl="$(lane_rank_of "$lane")" || rl=""
    if [ -z "$rh" ]; then
      [ "$src" = start ] && chk="$hdr"
    elif [ -z "$rl" ]; then
      chk="$hdr"
    elif [ "$rh" -gt "$rl" ]; then
      chk="$hdr"
    elif [ "$rh" -eq "$rl" ] && [ "$src" = start ]; then
      chk="$hdr"
    fi
  fi
  printf '%s\t%s\t%s\t%s\n' "$lane" "$src" "${hdr:--}" "$chk"
}

# lane_project_applies [<file>]: 0 when the project config file is tracked and unmodified.
lane_project_applies() {
  local pf="${1:-$(kit_config_project)}"
  [ -f "$pf" ] || return 1
  kit_config_tracked_clean "$pf"
}

# The set of phase names any kit lane knows (kit root file only).
_ld_known_phases() {
  local l raw
  for l in $LANE_NAMES; do
    raw="$(_kit_toml_get "$(_ld_kit_file)" "lane.$l" phases)"
    _ld_array "$raw" 2>/dev/null
  done | sort -u
}

# _ld_kit_has_required <lane>: 0 when the kit root lane has at least one required phase.
_ld_kit_has_required() {
  local lane="$1" ph phases light
  phases="$(_ld_array "$(_kit_toml_get "$(_ld_kit_file)" "lane.$lane" phases)" 2>/dev/null)" || return 1
  light="$(_ld_array "$(_kit_toml_get "$(_ld_kit_file)" "lane.$lane" light)" 2>/dev/null)" || light=""
  while IFS= read -r ph; do
    [ -n "$ph" ] || continue
    printf '%s\n' "$light" | grep -qxF -- "$ph" || return 0
  done <<< "$phases"
  return 1
}

# lane_resolve <lane> [kit|nopro]: sets LANE_PHASES and LANE_LIGHT (newline lists).
# Exit 1 when the lane is unknown or its data is malformed. Mode `kit` reads the kit root ONLY
# (no operator overlay, no project); `nopro` skips just the project layer.
lane_resolve() {
  # KIT_LANE_PROJECT_AT=<rev>: read the project layer from the kit.toml / .kit.toml committed at <rev>
  # (the merge base at ship time), never the working tree, so a change under review cannot rewrite its own lanes.
  local _ld_at_kit="" _ld_at_leg="" _ld_rc=0 _pd
  if [ -n "${KIT_LANE_PROJECT_AT:-}" ]; then
    _pd="$(kit_config_project_dir)"
    _ld_at_kit="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")" || return 1
    _ld_at_leg="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")" || { command rm -f "$_ld_at_kit"; return 1; }
    kit_config_show_kit_at "$_pd" "$KIT_LANE_PROJECT_AT" > "$_ld_at_kit" 2>/dev/null || : > "$_ld_at_kit"
    kit_config_show_legacy_at "$_pd" "$KIT_LANE_PROJECT_AT" > "$_ld_at_leg" 2>/dev/null || : > "$_ld_at_leg"
  fi
  _ld_at_kit="$_ld_at_kit" _ld_at_leg="$_ld_at_leg" _lane_resolve_layers "$@" || _ld_rc=$?
  [ -z "$_ld_at_kit" ] || command rm -f "$_ld_at_kit"
  [ -z "$_ld_at_leg" ] || command rm -f "$_ld_at_leg"
  return "$_ld_rc"
}
_lane_resolve_layers() {
  local lane="$1" mode="${2:-}" layer f sec raw lraw ph known pd
  LANE_PHASES=""; LANE_LIGHT=""
  # Only the five kit lanes exist here. A committed `[lane.mega]` block must not make `mega` a
  # lane whose gate check passes; drop-in lanes answer `plan` only, through lanes.d.
  case " $LANE_NAMES " in *" $lane "*) ;; *) return 1 ;; esac
  pd="$(kit_config_project_dir)"
  for layer in project_kit project_legacy operator kit; do
    case "$layer" in
      project_kit)
        [ -n "$mode" ] && continue
        f="$pd/kit.toml"; [ -z "${_ld_at_kit:-}" ] || f="$_ld_at_kit"
        sec="dev.lane.$lane" ;;
      project_legacy)
        [ -n "$mode" ] && continue
        f="$pd/.kit.toml"; [ -z "${_ld_at_leg:-}" ] || f="$_ld_at_leg"
        sec="lane.$lane" ;;
      operator)
        [ "$mode" = kit ] && continue
        f="$(_ld_operator_file)"; sec="lane.$lane" ;;
      kit)
        f="$(_ld_kit_file)"; sec="lane.$lane" ;;
    esac
    raw="$(_kit_toml_get "$f" "$sec" phases)"
    [ -n "$raw" ] || continue
    if { [ "$layer" = project_kit ] && [ -z "${_ld_at_kit:-}" ]; } \
       || { [ "$layer" = project_legacy ] && [ -z "${_ld_at_leg:-}" ]; }; then
      if ! lane_project_applies "$f"; then
        echo "lane-data: [$sec] in $f is ignored: the file is not committed and clean" >&2
        continue
      fi
    fi
    LANE_PHASES="$(_ld_array "$raw")" || { LANE_PHASES=""; return 1; }
    lraw="$(_kit_toml_get "$f" "$sec" light)"
    if [ -n "$lraw" ]; then LANE_LIGHT="$(_ld_array "$lraw")" || { LANE_PHASES=""; LANE_LIGHT=""; return 1; }; fi
    if [ "$layer" != kit ]; then
      # An override may not empty a lane that carries required gates: `phases = []` would waive
      # every one of them.
      if [ -z "$LANE_PHASES" ] && _ld_kit_has_required "$lane"; then
        echo "lane-data: [$sec] in $f sets no phases but the kit lane has required gates; override ignored, kit lane used" >&2
        LANE_PHASES=""; LANE_LIGHT=""
        continue
      fi
      known="$(_ld_known_phases)"
      while IFS= read -r ph; do
        [ -n "$ph" ] || continue
        if ! printf '%s\n' "$known" | grep -qxF -- "$ph"; then
          echo "lane-data: [$sec] in $f names unknown phase '$ph'; override ignored, kit lane used" >&2
          LANE_PHASES=""; LANE_LIGHT=""
          continue 2
        fi
      done <<< "$LANE_PHASES"
    fi
    return 0
  done
  return 1
}

# lane_rows <lane> [kit|nopro]: "<phase>\t<measure-twice|run-lite>" in plan order; exit 1 = unknown lane.
lane_rows() {
  lane_resolve "$@" || return 1
  local ph
  while IFS= read -r ph; do
    [ -n "$ph" ] || continue
    if printf '%s\n' "$LANE_LIGHT" | grep -qxF -- "$ph"; then printf '%s\trun-lite\n' "$ph"
    else printf '%s\tmeasure-twice\n' "$ph"; fi
  done <<< "$LANE_PHASES"
}

# lane_dropped <lane>: phases the project override removed relative to the kit and operator lanes.
lane_dropped() {
  local lane="$1" kit eff ph
  lane_resolve "$lane" nopro 2>/dev/null || return 0
  kit="$LANE_PHASES"
  lane_resolve "$lane" 2>/dev/null || return 0
  eff="$LANE_PHASES"
  while IFS= read -r ph; do
    [ -n "$ph" ] || continue
    printf '%s\n' "$eff" | grep -qxF -- "$ph" || printf '%s\n' "$ph"
  done <<< "$kit"
}

# lane_default: the lane classify returns when no rule picks another.
lane_default() {
  local v="" pf="" hit
  hit="$(_kit_project_get_with_file "$(kit_config_project_dir)" lanes default)"
  if [ -n "$hit" ]; then
    pf="${hit%%$'\t'*}"
    v="${hit#*$'\t'}"
    if ! lane_project_applies "$pf"; then
      echo "lane-data: [lanes] default in $pf is ignored: the file is not committed and clean" >&2
      v=""
    fi
  fi
  [ -n "$v" ] || v="$(KIT_CONFIG_ROOT="$_LD_KIT_ROOT" kit_config_get_root lanes.default normal)"
  # tiny is not a default: it would waive the spec for every untagged task.
  if [ "$v" = tiny ]; then echo "lane-data: [lanes] default = tiny is not allowed; using normal" >&2; v=normal; fi
  case " $LANE_NAMES " in *" $v "*) printf '%s' "$v" ;; *) printf 'normal' ;; esac
}

# _ld_door_to_ere: convert newline-separated repo-relative door paths on stdin to anchored EREs.
# Escapes ERE metacharacters so literal dots (deploy/macos/firewall.sh) match only literal dots.
# A trailing `/` matches every file under that directory (`^<esc>`); any other path matches the
# exact path or files beneath it (`^<esc>(/|$)`).
_ld_door_to_ere() {
  awk '
    {
      p = $0
      sub(/^\.\//, "", p)
      sub(/^\/+/, "", p)
      if (p == "") next
      out = ""
      n = length(p)
      for (i = 1; i <= n; i++) {
        c = substr(p, i, 1)
        if (index("\\.^$*+?()[]{}|", c) > 0) out = out "\\" c
        else out = out c
      }
      if (substr(p, n, 1) == "/") print "^" out
      else print "^" out "(/|$)"
    }
  '
}

# _ld_door_paths_pair <kit-toml> <repokit-toml>: emit door_paths EREs from <kit-toml> [repo],
# falling back to <repokit-toml> (top-level or [repo]) only when [repo].door_paths is not declared
# in <kit-toml>.
_ld_door_paths_pair() {
  local kf="$1" rf="$2" arr
  if arr="$(_kit_toml_get_array "$kf" repo door_paths 2>/dev/null)"; then
    [ -n "$arr" ] && printf '%s\n' "$arr" | _ld_door_to_ere
    return 0
  fi
  if arr="$(_kit_toml_get_array "$rf" "" door_paths 2>/dev/null)"; then
    [ -n "$arr" ] && printf '%s\n' "$arr" | _ld_door_to_ere
    return 0
  fi
}

# lane_door_hard_paths: EREs auto-inherited from [repo].door_paths in kit.toml (or repokit.toml
# fallback). Unions working-tree, HEAD, and KIT_FLOOR_CONFIG_AT so an uncommitted edit cannot
# drop a door path.
lane_door_hard_paths() {
  local d r tmpk tmpr
  d="$(kit_config_project_dir)"
  {
    _ld_door_paths_pair "$d/kit.toml" "$d/repokit.toml"
    if git -C "$d" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      tmpk="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"
      tmpr="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"
      for r in HEAD ${KIT_FLOOR_CONFIG_AT:-}; do
        git -C "$d" show "$r:kit.toml" > "$tmpk" 2>/dev/null || : > "$tmpk"
        git -C "$d" show "$r:repokit.toml" > "$tmpr" 2>/dev/null || : > "$tmpr"
        _ld_door_paths_pair "$tmpk" "$tmpr"
      done
      rm -f "$tmpk" "$tmpr"
    fi
  } | sed '/^$/d' | sort -u
}

# lane_extra_hard_paths: every ERE from [dev.lanes]/[lanes] extra_hard_paths PLUS auto-inherited
# [repo].door_paths (kit.toml, or repokit.toml fallback), one per line. Unions all layers,
# including both the working-tree and the HEAD copy of the project files, so a dirty edit that
# deletes an entry cannot drop it. KIT_FLOOR_CONFIG_AT=<rev> (the mega gate's PR-head mode) adds
# the copy committed at <rev>, so a stale checkout cannot drop an entry the base-branch tip carries.
# An invalid ERE is skipped with one stderr line.
lane_extra_hard_paths() {
  local d v r tmp
  d="$(kit_config_project_dir)"
  {
    _kit_toml_get "$d/kit.toml" dev.lanes extra_hard_paths
    _kit_toml_get "$d/.kit.toml" lanes extra_hard_paths
    if git -C "$d" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      tmp="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"
      for r in HEAD ${KIT_FLOOR_CONFIG_AT:-}; do
        kit_config_show_kit_at "$d" "$r" > "$tmp" 2>/dev/null && _kit_toml_get "$tmp" dev.lanes extra_hard_paths
        kit_config_show_legacy_at "$d" "$r" > "$tmp" 2>/dev/null && _kit_toml_get "$tmp" lanes extra_hard_paths
      done
      rm -f "$tmp"
    fi
    lane_door_hard_paths
    _kit_toml_get "$(_ld_operator_file)" lanes extra_hard_paths
    _kit_toml_get "$(_ld_kit_file)" lanes extra_hard_paths
  } | while IFS= read -r v; do
    [ -n "$v" ] || continue
    printf '' | grep -Eq -- "$v" 2>/dev/null; rc=$?
    if [ "$rc" -gt 1 ]; then echo "lane-data: extra_hard_paths entry '$v' is not a valid ERE; skipped" >&2; continue; fi
    printf '%s\n' "$v"
  done | sort -u
}

# lane_hard_path_exempt <root> <rev>: the hard-path exemption records from the project config committed
# at <rev>, else nothing. Only those copies count: no working tree, no operator overlay, no kit root.
# Callers pass the merge base, so a PR cannot exempt its own push. The config is the array of
# tables [[dev.gate.hard_path_exempt]] in kit.toml, or [[gate.hard_path_exempt]] in .kit.toml (keys
# paths, kinds, reason; kinds auth or migration only). Entries come from ONE file: kit.toml when it
# declares such a table, else .kit.toml. Canaries come from BOTH. In kit.toml only [dev.*] sections
# are read, and a full-line comment never declares anything.
# Everything is validated before anything prints: any invalid entry refuses the WHOLE config (stdout
# empty, one stderr line per problem). Exit 0 always. Records, one per (entry, kind), TAB-separated:
#   <entry number> <kind> <ere> <globs joined by ", "> <reason>
# Not a TOML parser: it accepts exactly one-line arrays and double-quoted strings, and refuses the rest.
# A glob uses A-Z a-z 0-9 . _ - / @ + ~ * ?; `*` and `?` stay in one segment, `**` is a whole segment
# and crosses directories, and the match is anchored. An entry whose glob matches a canary is invalid:
# the built-in list below plus [dev.gate] / [gate] hard_path_canaries (literal paths) from the same <rev>.
_LD_EXEMPT_CANARIES='src/auth/login.ts
lib/session.ts
app/auth.py
.env
config/secrets/prod.txt
db/migrations/0001_init.sql
.github/workflows/ci.yml
Dockerfile'
# _ld_mentions_exempt <file>: 0 when a non-comment line mentions an exemption or canary key.
_ld_mentions_exempt() {
  [ -n "$(awk '!/^[[:space:]]*#/ && /hard_path_(exempt|canaries)/ { print; exit }' "$1" 2>/dev/null)" ]
}
lane_hard_path_exempt() {
  local root="$1" rev="$2" kit leg can sha kit_ent=0 leg_ent=1
  [ -n "$root" ] && [ -n "$rev" ] || return 0
  kit="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")" || return 0
  leg="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")" || { command rm -f "$kit"; return 0; }
  kit_config_show_kit_at "$root" "$rev" >| "$kit" 2>/dev/null || : >| "$kit"
  kit_config_show_legacy_at "$root" "$rev" >| "$leg" 2>/dev/null || : >| "$leg"
  if ! _ld_mentions_exempt "$kit" && ! _ld_mentions_exempt "$leg"; then
    command rm -f "$kit" "$leg"; return 0
  fi
  if grep -Eq '^[[:space:]]*\[+[[:space:]]*dev[[:space:]]*\.[[:space:]]*gate[[:space:]]*\.[[:space:]]*hard_path_exempt' "$kit"; then
    kit_ent=1; leg_ent=0
  fi
  can="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")" || { command rm -f "$kit" "$leg"; return 0; }
  printf '%s\n' "$_LD_EXEMPT_CANARIES" > "$can"
  sha="$(git -C "$root" rev-parse --short "$rev" 2>/dev/null || printf '%s' "$rev")"
  awk -v sha="$sha" -v BOM="$(printf '\357\273\277')" '
    function trim(s) { sub(/^[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); return s }
    function sw(v, i) { while (substr(v, i, 1) ~ /[ \t]/) i++; return i }
    function cfgerr(m) { cerr[++ncerr] = m }
    function eerr(e, m) { if (err[e] == "") err[e] = m }
    # parse_arr <v>: fills AV[1..AN] from a one-line array of double-quoted strings; returns the problem or "".
    function parse_arr(v,   i, j, s, c) {
      AN = 0
      if (substr(v, 1, 1) != "[") return "value must be a one-line array of double-quoted strings"
      i = sw(v, 2)
      if (substr(v, i, 1) == "]") return "array is empty"
      while (1) {
        i = sw(v, i)
        if (substr(v, i, 1) != "\"") return "elements must be double-quoted strings on one line"
        j = index(substr(v, i + 1), "\"")
        if (j == 0) return "unterminated string"
        s = substr(v, i + 1, j - 1)
        if (index(s, "\\")) return "string holds a backslash"
        if (s ~ /[[:cntrl:]]/) return "string holds a control character"
        AV[++AN] = s; i = sw(v, i + j + 1)
        c = substr(v, i, 1)
        if (c == ",") { i = sw(v, i + 1); if (substr(v, i, 1) == "]") return "trailing comma"; continue }
        if (c == "]") { i++; break }
        return "expected a comma or ] after an element"
      }
      i = sw(v, i)
      if (substr(v, i) != "" && substr(v, i) !~ /^#/) return "text after the closing bracket"
      return ""
    }
    # parse_str <v>: AS = the content of a one-line double-quoted string; returns the problem or "".
    function parse_str(v,   j, s, i) {
      if (substr(v, 1, 1) != "\"") return "value must be a one-line double-quoted string"
      j = index(substr(v, 2), "\"")
      if (j == 0) return "unterminated string"
      s = substr(v, 2, j - 1)
      if (index(s, "\\")) return "string holds a backslash"
      if (s ~ /[[:cntrl:]]/) return "string holds a control character"
      i = sw(v, j + 2)
      if (substr(v, i) != "" && substr(v, i) !~ /^#/) return "text after the closing quote"
      AS = s; return ""
    }
    # glob_check <g>: the problem with a glob, or "".
    function glob_check(g,   ns, seg, i, s, allw) {
      if (g == "") return "glob is empty"
      if (g !~ "^[A-Za-z0-9._/@+~*?-]+$") return "glob \047" g "\047 uses a character outside A-Z a-z 0-9 . _ - / @ + ~ * ?"
      if (substr(g, 1, 1) == "/") return "glob \047" g "\047 starts with /"
      ns = split(g, seg, "/"); allw = 1
      for (i = 1; i <= ns; i++) {
        s = seg[i]
        if (s == "") return "glob \047" g "\047 has an empty segment"
        if (s == "." || s == "..") return "glob \047" g "\047 has a . or .. segment"
        if (index(s, "**") && s != "**") return "glob \047" g "\047 uses ** inside a segment"
        if (s != "*" && s != "**") allw = 0
      }
      if (allw) return "glob \047" g "\047 names no literal path (every segment is a wildcard)"
      return ""
    }
    # glob_ere <g>: the ERE body for a valid glob, translated in ONE left-to-right pass (a chained
    # rewrite lets a later rule edit an earlier rule output).
    function glob_ere(g,   ns, seg, i, j, s, c, out) {
      ns = split(g, seg, "/"); out = ""
      for (i = 1; i <= ns; i++) {
        s = seg[i]
        if (s == "**") { out = out (i < ns ? "(.*/)?" : ".+"); continue }
        for (j = 1; j <= length(s); j++) {
          c = substr(s, j, 1)
          out = out (c == "." ? "[.]" : (c == "+" ? "[+]" : (c == "*" ? "[^/]*" : (c == "?" ? "[^/]" : c))))
        }
        if (i < ns) out = out "/"
      }
      return out
    }
    NR == FNR { can[++nc] = $0; next }
    # pfx, ent and fid are set per file on the command line. Section state never crosses a file.
    FNR == 1 { sec = (pfx == "") ? "other" : "outside" }
    { line = $0; sub(/\r$/, "", line); if (FNR == 1 && index(line, BOM) == 1) line = substr(line, 1 + length(BOM)); t = trim(line) }
    t == "" || t ~ /^#/ { next }
    index(t, "\"\"\"") || index(t, "\047\047\047") { tq[fid] = 1 }
    t ~ /^\[/ {
      h = t; sub(/[[:space:]]*#.*$/, "", h); hn = h; gsub(/[[:space:]]/, "", hn)
      sec = (pfx != "" && hn !~ /^\[+dev[.\]]/) ? "outside" : "other"
      if (!ent && index(hn, pfx "gate.hard_path_exempt]")) next
      if (hn == "[[" pfx "gate.hard_path_exempt]]") {
        hdr[fid] = 1
        if (h != "[[" pfx "gate.hard_path_exempt]]") cfgerr("line " FNR ": the header must be exactly [[" pfx "gate.hard_path_exempt]]")
        else { cur = ++ne; sec = "ent" }
      } else if (hn == "[" pfx "gate.hard_path_exempt]") {
        hdr[fid] = 1; cfgerr("line " FNR ": use the array-of-tables header [[" pfx "gate.hard_path_exempt]], not [" pfx "gate.hard_path_exempt]")
      } else if (hn == "[" pfx "gate]") sec = "gate"
      next
    }
    sec == "outside" && t !~ /^dev[ \t]*\./ { next }   # kit.toml: only [dev.*] and dotted dev. keys are project config
    sec == "ent" {
      if (t !~ /^[A-Za-z_][A-Za-z0-9_-]*[[:space:]]*=/) { eerr(cur, "line " FNR ": expected a key = value line"); next }
      key = t; sub(/[[:space:]]*=.*$/, "", key); val = t; sub(/^[^=]*=[[:space:]]*/, "", val)
      if (key != "paths" && key != "kinds" && key != "reason") { eerr(cur, "line " FNR ": unknown key \047" key "\047"); next }
      if (seen[cur, key]++) { eerr(cur, "line " FNR ": duplicate key \047" key "\047"); next }
      if (key == "reason") { m = parse_str(val); if (m == "") R[cur] = AS }
      else {
        m = parse_arr(val)
        if (m == "") { if (key == "paths") { NP[cur] = AN; for (x = 1; x <= AN; x++) P[cur, x] = AV[x] } else { NK[cur] = AN; for (x = 1; x <= AN; x++) K[cur, x] = AV[x] } }
      }
      if (m != "") eerr(cur, "line " FNR ": " key ": " m)
      next
    }
    sec == "gate" && t ~ /^hard_path_canaries[[:space:]]*=/ {
      val = t; sub(/^[^=]*=[[:space:]]*/, "", val); m = parse_arr(val)
      if (m != "") { cfgerr("line " FNR ": hard_path_canaries: " m); next }
      for (x = 1; x <= AN; x++) {
        if (AV[x] !~ "^[A-Za-z0-9._@+~-][A-Za-z0-9._/@+~-]*$") cfgerr("line " FNR ": hard_path_canaries entry \047" AV[x] "\047 is not a literal repo path")
        else can[++nc] = AV[x]
      }
      next
    }
    index(t, "hard_path_canaries") { cfgerr("line " FNR ": hard_path_canaries is read only as a key under [gate]") }
    END {
      if ((tq[1] && hdr[1]) || (tq[2] && hdr[2])) cfgerr("the file holds a multi-line string; a table inside one cannot be told from an entry")
      if (ne > 32) cfgerr(ne " entries; the limit is 32")
      for (e = 1; e <= ne; e++) {
        m = err[e]
        if (m == "") for (x = 1; x <= 3 && m == ""; x++) { k = (x == 1 ? "paths" : x == 2 ? "kinds" : "reason"); if (!seen[e, k]) m = "missing key \047" k "\047" }
        for (x = 1; m == "" && x <= NP[e]; x++) {
          m = glob_check(P[e, x])
          if (m == "") {
            ere = "^(" glob_ere(P[e, x]) ")$"
            for (y = 1; y <= nc && m == ""; y++) if (can[y] ~ ere) m = "glob \047" P[e, x] "\047 matches the canary path \047" can[y] "\047"
          }
        }
        if (m == "" && trim(R[e]) == "") m = "reason must not be empty"
        if (m == "" && index(R[e], "|")) m = "reason must not hold |"
        for (x = 1; m == "" && x <= NK[e]; x++) {
          k = K[e, x]
          if (k == "secret" || k == "ci" || k == "infra" || k == "kit-config") m = "kind \047" k "\047 is never exemptable"
          else if (k != "auth" && k != "migration") m = "unknown kind \047" k "\047"
        }
        if (m != "") { nerr++; print "lane-data: [[gate.hard_path_exempt]] entry " e " at " sha ": " m "; no exemption applies" > "/dev/stderr" }
      }
      for (x = 1; x <= ncerr; x++) { nerr++; print "lane-data: [[gate.hard_path_exempt]] config at " sha ": " cerr[x] "; no exemption applies" > "/dev/stderr" }
      if (nerr) exit 0
      for (e = 1; e <= ne; e++) {
        globs = ""; ere = ""
        for (x = 1; x <= NP[e]; x++) { globs = globs (x > 1 ? ", " : "") P[e, x]; ere = ere (x > 1 ? "|" : "") "^(" glob_ere(P[e, x]) ")$" }
        delete done
        for (x = 1; x <= NK[e]; x++) { k = K[e, x]; if (done[k]++) continue; print e "\t" k "\t" ere "\t" globs "\t" R[e] }
      }
    }
  ' "$can" fid=1 pfx=dev. ent="$kit_ent" "$kit" fid=2 pfx= ent="$leg_ent" "$leg"
  command rm -f "$kit" "$leg" "$can"
  return 0
}
