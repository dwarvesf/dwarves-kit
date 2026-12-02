# shellcheck shell=bash
# wt-guard.sh -- shared worktree-removal safety guard; sourced by wrap, wt.sh, orchestrate.sh, and board-writeback.sh.
# Keeps unique ignored paths, uncommitted edits, hidden index flags, and initialized submodules from being destroyed
# by `git worktree remove --force`. Safe under both `set -uo pipefail` and `set -euo pipefail`, and bash 3.2+.

[ -n "${_KIT_WT_GUARD_LOADED:-}" ] && return 0
_KIT_WT_GUARD_LOADED=1

# _san <text> -- control characters replaced by `?`, so a path or an error line cannot
# rewrite the report.
_san() { printf '%s' "$1" | env LC_ALL=C tr '[:cntrl:]' '?'; }

# _ignored_match <path> <entries> -- 0 when one of the space-separated <entries> covers
# <path> (a `git status` entry, trailing `/` already stripped). Forms: no `/` globs the LAST
# component only, never an ancestor; a trailing `/` covers the whole subtree under any
# directory of that name; any other entry with a `/` globs the whole path or a leading run of
# its components. Split under set -f so an entry such as `*.json` never expands against the
# cwd. `land`'s ignored-file guard and worktree cleanup each pass their own list.
_ignored_match() {
  local p="$1" entries="$2" entry name last prefix part comp rest restore="" hit=1
  case "$-" in *f*) ;; *) restore=1; set -f ;; esac
  last="${p##*/}"
  for entry in $entries; do
    case "$entry" in
      */)
        name="${entry%/}"
        case "$name" in
          */*) entry="$name" ;;
          *) rest="$p"
             while :; do
               comp="${rest%%/*}"
               # shellcheck disable=SC2254
               case "$comp" in $name) hit=0; break ;; esac
               case "$rest" in */*) rest="${rest#*/}" ;; *) break ;; esac
             done
             if [ "$hit" -eq 0 ]; then break; fi
             continue ;;
        esac ;;
      */*) ;;
      *) # shellcheck disable=SC2254
         case "$last" in $entry) hit=0; break ;; esac
         continue ;;
    esac
    prefix=""; rest="$p"
    while :; do
      part="${rest%%/*}"
      prefix="${prefix:+${prefix}/}${part}"
      # shellcheck disable=SC2254
      case "$prefix" in $entry) hit=0; break ;; esac
      case "$rest" in */*) rest="${rest#*/}" ;; *) break ;; esac
    done
    if [ "$hit" -eq 0 ]; then break; fi
  done
  if [ -n "$restore" ]; then set +f; fi
  return "$hit"
}

# _ARCHIVE_IGNORED_REGENERABLE -- ignored entries worktree removal may delete with a
# worktree, because a build or an install recreates them (forms: _ignored_match). Never land's
# list or wrap.land_ignored_allow: those also allow local config such as `.env` and `.envrc`,
# which in a stale worktree may be the only copy.
_ARCHIVE_IGNORED_REGENERABLE="node_modules .wrangler dist build .next coverage *.tsbuildinfo __pycache__ target .pytest_cache/ .venv/ .mypy_cache/ .ruff_cache/ .DS_Store tests/.cache .claude/session-state lib/*/bin/*-rs"

# _wt_main_checkout <repo> -- prints the physical path of the repo's main checkout.
_wt_main_checkout() {
  local common
  common="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  [ -n "$common" ] || return 1
  common="${common%/.git}"; common="${common%/}"
  ( cd "$common" 2>/dev/null && pwd -P )
}

# _wt_status_raw <wt> <file> -- writes raw NUL-delimited status including all untracked and ignored paths.
_wt_status_raw() { git -C "$1" --no-optional-locks status --porcelain=v1 -z --untracked-files=all --ignored=matching > "$2" 2>/dev/null; }

# _wt_status <wt> [<raw>] -- one `git status` read for worktree guards, with --no-optional-locks so
# the read never rewrites a worktree's index. Sets WT_ST_DIRTY and WT_ST_UNMERGED (0/1),
# WT_ST_ODD (1 when an uncommitted path holds a newline or tab, which the newline lists below
# cannot carry), WT_ST_N (non-ignored records), and newline lists: WT_ST_PATHS (every
# non-ignored path, renamed-from included, for the idle age), WT_ST_NEW (untracked, added and
# renamed-to paths, for the secret scan), WT_ST_NESTED (`??` directories holding .git) and
# WT_ST_IGNORED (`!!` paths, trailing `/` stripped), plus WT_ST_MOD (modified tracked paths). In `all` mode git lists untracked files one
# by one but stops at a nested repository and prints it as a directory ending in `/`.
# Returns 1 when the read fails.
_wt_status() {
  local wt="$1" raw="${2:-}" tmp rec xy p orig
  WT_ST_DIRTY=0; WT_ST_UNMERGED=0; WT_ST_ODD=0; WT_ST_N=0
  WT_ST_PATHS=""; WT_ST_NEW=""; WT_ST_MOD=""; WT_ST_NESTED=""; WT_ST_IGNORED=""
  if [ -n "$raw" ]; then
    tmp="$raw"
  else
    tmp="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")" || return 1
  fi
  if ! _wt_status_raw "$wt" "$tmp"; then
    [ -n "$raw" ] || rm -f "$tmp"
    return 1
  fi
  while IFS= read -r -d '' rec; do
    xy="${rec:0:2}"; p="${rec:3}"; orig=""
    # -z reverses a rename: `R  <to>` NUL `<from>`, on either side (` R` is an intent-to-add
    # rename in the worktree).
    case "$xy" in R?|C?|?R|?C) IFS= read -r -d '' orig || orig="" ;; esac
    case "$p$orig" in *$'\n'*|*$'\t'*) WT_ST_ODD=1; continue ;; esac
    if [ "$xy" = '!!' ]; then WT_ST_IGNORED+="${p%/}"$'\n'; continue; fi
    WT_ST_DIRTY=1; WT_ST_N=$(( WT_ST_N + 1 ))
    # shellcheck disable=SC2034 # read by wrap-apply.sh archive guards
    case "$xy" in DD|AU|UD|UA|DU|AA|UU) WT_ST_UNMERGED=1 ;; esac
    WT_ST_PATHS+="${p%/}"$'\n'
    if [ -n "$orig" ]; then WT_ST_PATHS+="${orig}"$'\n'; fi
    case "$xy" in
      '??')
        case "$p" in
          */)
            if [ -e "$wt/${p}.git" ] || [ -L "$wt/${p}.git" ]; then
              WT_ST_NESTED+="${p%/}"$'\n'
            fi ;;
        esac
        WT_ST_NEW+="${p%/}"$'\n' ;;
      A?|R?|C?|?A|?R|?C) WT_ST_NEW+="${p}"$'\n' ;;
      M?|?M|T?|?T) WT_ST_MOD+="${p}"$'\n' ;;
    esac
  done < "$tmp"
  if [ -z "$raw" ]; then rm -f "$tmp"; fi
  return 0
}

# _wt_hidden_edits <wt> -- 0 on skip-worktree/assume-unchanged ([[:lower:]] for bash 3.2) or ls-files failure.
_wt_hidden_edits() {
  local lv
  if ! lv="$(git -C "$1" ls-files -v 2>/dev/null)"; then
    WT_IGN_MSG="git ls-files failed"; return 0
  fi
  case $'\n'"$lv" in
    *$'\n'[[:lower:]S]' '*) WT_IGN_MSG="skip-worktree or assume-unchanged entries hide their edits"; return 0 ;;
  esac
  return 1
}

# _wt_init_submodule <wt> -- 0 on an initialized submodule/gitlink or ls-files failure; sets WT_IGN_MSG.
_wt_init_submodule() {
  local wt="$1" lsf rec mode p
  lsf="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")" || { WT_IGN_MSG="mktemp failed"; return 0; }
  if ! git -C "$wt" ls-files -s -z > "$lsf" 2>/dev/null; then
    rm -f "$lsf"; WT_IGN_MSG="git ls-files failed"; return 0
  fi
  while IFS= read -r -d '' rec; do
    mode="${rec%% *}"; p="${rec#*$'\t'}"
    if [ "$mode" = 160000 ] && { [ -e "$wt/$p/.git" ] || [ -L "$wt/$p/.git" ]; }; then
      rm -f "$lsf"; WT_IGN_MSG="holds an initialized submodule ($(_san "$p"))"; return 0
    fi
  done < "$lsf"
  rm -f "$lsf"
  return 1
}

# _wt_synced_copy <wt> <main checkout> <path> -- 0 when every non-directory entry at or under
# <wt>/<path> has a twin at the same relative path in the main checkout: a byte-identical
# regular file, or a link with the same target. The main checkout copies such `.claude/`
# paths into each worktree and keeps the canonical copy, so removing the worktree loses
# nothing. A failed listing, a missing twin, or any other file type returns 1.
_wt_synced_copy() {
  local wt="$1" main="$2" p="$3" lst f rel d rc=0
  [ -n "$main" ] && [ "$main" != "$wt" ] || return 1
  lst="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")" || return 1
  if ! find "$wt/$p" ! -type d -print0 > "$lst" 2>/dev/null; then rm -f "$lst"; return 1; fi
  while IFS= read -r -d '' f; do
    rel="${f#"$wt"/}"; d="$rel"
    while case "$d" in */*) true ;; *) false ;; esac; do
      d="${d%/*}"
      if [ -L "$main/$d" ]; then rc=1; break 2; fi
    done
    if [ -L "$f" ]; then
      if ! { [ -L "$main/$rel" ] && [ "$(readlink "$f")" = "$(readlink "$main/$rel")" ]; }; then
        rc=1; break
      fi
    elif [ -f "$f" ]; then
      if ! { [ -f "$main/$rel" ] && [ ! -L "$main/$rel" ] && cmp -s "$f" "$main/$rel"; }; then
        rc=1; break
      fi
    else
      rc=1; break
    fi
  done < "$lst"
  rm -f "$lst"
  return "$rc"
}

# _wt_ignored_blockers <wt> <main checkout> -- prints each WT_ST_IGNORED path removal would
# lose: on neither _ARCHIVE_IGNORED_REGENERABLE nor a `.claude/` copy identical to the main
# checkout's (_wt_synced_copy).
_wt_ignored_blockers() {
  local wt="$1" main="$2" p
  [ -n "$WT_ST_IGNORED" ] || return 0
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if _ignored_match "$p" "$_ARCHIVE_IGNORED_REGENERABLE"; then continue; fi
    case "$p" in
      .claude|.claude/*) if _wt_synced_copy "$wt" "$main" "$p"; then continue; fi ;;
    esac
    printf '%s\n' "$p"
  done <<< "$WT_ST_IGNORED"
}

# _wt_ignored_guard <wt> <main> [<raw>] -- 0 when removal would lose work or a check fails; sets WT_IGN_MSG.
WT_IGN_MSG=""
# shellcheck disable=SC2034 # WT_IGN_DIRTY is read by wrap-apply.sh sweep rows
WT_IGN_DIRTY=false
_wt_ignored_guard() {
  local wt="$1" main="$2" raw="${3:-}" wt_c main_c="" gd mods blockers nb first
  WT_IGN_MSG=""
  # shellcheck disable=SC2034
  WT_IGN_DIRTY=false
  if ! wt_c="$(cd "$wt" 2>/dev/null && pwd -P)"; then
    WT_IGN_MSG="worktree path unreadable"; return 0
  fi
  if [ -n "$main" ]; then
    main_c="$(cd "$main" 2>/dev/null && pwd -P)" || main_c=""
  fi
  if ! _wt_status "$wt_c" "$raw"; then
    WT_IGN_MSG="git status failed"; return 0
  fi
  if [ "$WT_ST_ODD" = 1 ]; then
    WT_IGN_MSG="a path holds a newline or tab"; return 0
  fi
  if [ "$WT_ST_DIRTY" = 1 ]; then
    WT_IGN_MSG="dirty (uncommitted changes)"; WT_IGN_DIRTY=true; return 0
  fi
  if _wt_hidden_edits "$wt_c"; then return 0; fi
  if _wt_init_submodule "$wt_c"; then return 0; fi
  if ! gd="$(git -C "$wt_c" rev-parse --path-format=absolute --git-dir 2>/dev/null)" || [ -z "$gd" ]; then
    WT_IGN_MSG="git dir unreadable"; return 0
  fi
  if [ -d "$gd/modules" ]; then
    if ! mods="$(ls -A "$gd/modules/" 2>/dev/null)" || [ -n "$mods" ]; then
      WT_IGN_MSG="holds submodule data in git dir (modules/)"; return 0
    fi
  fi
  blockers="$(_wt_ignored_blockers "$wt_c" "$main_c")"
  [ -n "$blockers" ] || return 1
  nb="$(printf '%s\n' "$blockers" | grep -c .)"
  first="${blockers%%$'\n'*}"
  WT_IGN_MSG="${nb} ignored paths would be lost, first $(_san "$first")"
  return 0
}

# _wt_remove_guard <wt> <main> -- two-pass worktree safety check right before `git worktree remove`.
# Returns 0 when removal would lose unique/uncommitted work, status changed between reads, or a check
# failed (WT_IGN_MSG carries the reason); returns 1 when safe to remove.
_wt_remove_guard() {
  local wt="$1" main="$2" raw1="" raw2=""
  WT_IGN_MSG=""
  # shellcheck disable=SC2034 # WT_IGN_DIRTY is part of the shared guard result surface
  WT_IGN_DIRTY=false
  raw1="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX" 2>/dev/null)" || raw1=""
  raw2="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX" 2>/dev/null)" || raw2=""
  if [ -z "$raw1" ] || [ -z "$raw2" ]; then
    WT_IGN_MSG="mktemp failed"
  elif _wt_ignored_guard "$wt" "$main" "$raw1"; then
    :
  elif ! _wt_status_raw "$wt" "$raw2"; then
    WT_IGN_MSG="git status failed"
  elif ! cmp -s "$raw1" "$raw2"; then
    WT_IGN_MSG="status changed before removal"
  fi
  if [ -n "$raw1$raw2" ]; then
    rm -f ${raw1:+"$raw1"} ${raw2:+"$raw2"}
  fi
  [ -n "$WT_IGN_MSG" ]
}
