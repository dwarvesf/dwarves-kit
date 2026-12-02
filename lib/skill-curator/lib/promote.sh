#!/usr/bin/env bash
# promote.sh: the trusted promote core. This (via bin/skill-review) is the ONLY writer of
# ~/.claude/skills/ , the background reviewer never is. Sourced by bin/skill-review and the tests.
#
# promote_list                  list staged drafts (slug + description)
# promote_one <slug> [--force]  move skill-proposals/<slug> -> skills/<slug>; refuse to overwrite a
#                               live skill without --force; refuse a draft that still has a secret
# promote_reject <slug>         move the draft to skill-proposals/_rejected/ (never rm)
# auto_promote_eligible <slug>  true ONLY for the lowest-risk class (references-add to an existing
#                               umbrella); used by the optional auto_promote knob
# promote_auto                  if config auto_promote=on, auto-pass only the eligible drafts

HERE_PROMOTE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "$HERE_PROMOTE/common.sh"

# Reserved proposal subdirs that are not drafts.
_is_reserved() { case "$1" in _rejected|_replaced|_archive) return 0;; *) return 1;; esac; }

# A slug names exactly one draft dir: not empty, not reserved, no path separator, not . or ..
_valid_slug() {
  case "$1" in ""|.*|*/*) return 1;; esac
  _is_reserved "$1" && return 1
  return 0
}

_desc_of() {  # read `description:` from a SKILL.md frontmatter, else ""
  local f="$1"; [ -f "$f" ] || { printf ''; return; }
  sed -n 's/^description:[[:space:]]*//p' "$f" | head -1
}

_sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi | cut -c1-64; }
_draft_digest() {
  [ -d "$1" ] || return 1
  ( cd "$1" || exit 1; local p h
    LC_ALL=C find . -mindepth 1 | LC_ALL=C sort | while IFS= read -r p; do
      case "$p" in ./*) ;; *) exit 1;; esac
      if [ -L "$p" ]; then h="$(readlink "$p")"; case "$h" in /*|*..*) exit 1;; esac; printf 'L\t%s\t%s\n' "$p" "$h"
      elif [ -f "$p" ]; then h="$(_sha < "$p")" && [ "${#h}" -eq 64 ] || exit 1; [ -x "$p" ] && h="x$h"; printf 'F\t%s\t%s\n' "$p" "$h"
      elif [ -d "$p" ]; then printf 'D\t%s\n' "$p"; else exit 1; fi
    done ) | _sha | cut -c1-12
}
_put_back() {
  local priv="$1" src="$2" hold="$3" slug="$4" base alt n=1
  if [ ! -e "$src" ] && [ ! -L "$src" ]; then mv "$priv" "$src" 2>/dev/null || true
  else base="$SKILL_CURATOR_PROPOSALS_DIR/${slug}-prior-$(date +%Y%m%d-%H%M%S)"; alt="$base"
    while [ -e "$alt" ] || [ -L "$alt" ]; do alt="${base}-$((n++))"; done; mv "$priv" "$alt" 2>/dev/null || true; fi
  rmdir "$hold" 2>/dev/null || true
}

promote_list() {
  [ -d "$SKILL_CURATOR_PROPOSALS_DIR" ] || { echo "(no staged drafts)"; return 0; }
  local found=0 d slug
  for d in "$SKILL_CURATOR_PROPOSALS_DIR"/*/; do
    d="${d%/}"; [ ! -L "$d" ] && [ -d "$d" ] || continue
    slug="$(basename "$d")"; _is_reserved "$slug" && continue
    [ -f "$d/SKILL.md" ] || continue
    found=1
    printf '%s\t%s\t%s\n' "$slug" "$(_draft_digest "$d" || echo unreadable)" "$(_desc_of "$d/SKILL.md")"
  done
  [ "$found" = 1 ] || echo "(no staged drafts)"
}

promote_one() {
  local slug="${1:-}" want="${2:-}" force=0 rc=0; [ "${3:-}" = "--force" ] && force=1
  [ -n "$slug" ] || { echo "promote: need a slug" >&2; return 2; }
  _valid_slug "$slug" || { echo "promote: invalid slug '$slug'" >&2; return 2; }
  case "$want" in ""|--force|*[!0-9a-f]*) echo "promote: REFUSED '$slug', digest required" >&2; return 4 ;; esac
  local staged="$SKILL_CURATOR_PROPOSALS_DIR/$slug" dest="$SKILL_CURATOR_SKILLS_DIR/$slug" hold="" src=""
  [ ! -L "$staged" ] && [ -d "$staged" ] && [ -f "$staged/SKILL.md" ] || { echo "promote: no draft '$slug'" >&2; return 2; }
  hold="$(mktemp -d "$SKILL_CURATOR_PROPOSALS_DIR/.promote.XXXXXX" 2>/dev/null)" || { echo "promote: move failed" >&2; return 5; }
  src="$hold/$slug"; mv "$staged" "$src" 2>/dev/null || { rmdir "$hold" 2>/dev/null || true; echo "promote: move failed" >&2; return 5; }
  _promote_checked "$slug" "$want" "$force" "$src" "$dest" || rc=$?
  if [ "$rc" -ne 0 ] && [ -d "$src" ]; then _put_back "$src" "$staged" "$hold" "$slug"; else rmdir "$hold" 2>/dev/null || true; fi
  return "$rc"
}
_promote_checked() {
  local slug="$1" want="$2" force="$3" src="$4" dest="$5" got=""
  got="$(_draft_digest "$src")" || got=""
  if [ "${#want}" -ne 12 ] || [ "$got" != "$want" ]; then echo "promote: REFUSED '$slug', digest mismatch" >&2; return 4; fi

  if contains_secret "$(cat "$src/SKILL.md" 2>/dev/null)"; then
    echo "promote: REFUSED '$slug' , SKILL.md contains a secret-shaped string; scrub it first" >&2
    si_log "promote refused (secret): $slug"; return 3
  fi
  if [ -e "$dest" ] && [ "$force" != 1 ]; then
    echo "promote: REFUSED , '$slug' already exists under skills/; re-run with --force to replace" >&2
    return 4
  fi
  mkdir -p "$SKILL_CURATOR_SKILLS_DIR" 2>/dev/null || { echo "promote: cannot create $SKILL_CURATOR_SKILLS_DIR" >&2; return 5; }
  if [ -e "$dest" ] && [ "$force" = 1 ]; then   # back up the live skill before replacing (never rm)
    local bak
    bak="$SKILL_CURATOR_PROPOSALS_DIR/_replaced/${slug}-$(date +%Y%m%d-%H%M%S)"
    # No backup, no replace: a failed mv would leave dest in place and nest the draft inside it.
    if ! { mkdir -p "$(dirname "$bak")" 2>/dev/null && mv "$dest" "$bak" 2>/dev/null; }; then
      echo "promote: backup of live '$slug' failed; aborting, nothing replaced" >&2
      si_log "promote --force aborted (backup failed): $slug"; return 5
    fi
    si_log "promote --force: backed up live skill -> $bak"
  fi
  mv "$src" "$dest" 2>/dev/null || { echo "promote: move failed" >&2; return 5; }
  echo "promote: '$slug' -> $dest"
  si_log "promote: $slug -> skills/"
}

promote_reject() {
  local slug="${1:-}"; [ -n "$slug" ] || { echo "reject: need a slug" >&2; return 2; }
  _valid_slug "$slug" || { echo "reject: invalid slug '$slug'" >&2; return 2; }
  local src="$SKILL_CURATOR_PROPOSALS_DIR/$slug"
  [ -d "$src" ] || { echo "reject: no draft '$slug'" >&2; return 2; }
  local dest="$SKILL_CURATOR_PROPOSALS_DIR/_rejected/$slug"
  mkdir -p "$(dirname "$dest")" 2>/dev/null || true
  [ -e "$dest" ] && dest="${dest}-$(date +%Y%m%d-%H%M%S)"
  mv "$src" "$dest" 2>/dev/null || { echo "reject: move failed" >&2; return 5; }
  echo "reject: '$slug' -> _rejected/ (recoverable, not deleted)"
  si_log "reject: $slug -> _rejected/"
}

# auto_promote_eligible <slug>: the ONLY auto-passable class. The draft must explicitly mark itself
# a references-add (`cc-si-kind: references-add`) into an umbrella that ALREADY EXISTS under skills/,
# name a `references/<topic>.md` target path, and pass the secret scan. Never a new skill, never a
# SKILL.md-body edit. 02's reviewer does not emit this yet; the predicate is the safe gate for when
# it does.
auto_promote_eligible() {
  local slug="${1:-}" f="${2:-$SKILL_CURATOR_PROPOSALS_DIR/${1:-}}/SKILL.md"
  [ -f "$f" ] || return 1
  local kind umb path
  kind="$(sed -n 's/^cc-si-kind:[[:space:]]*//p' "$f" | head -1)"
  umb="$(sed -n 's/^cc-si-umbrella:[[:space:]]*//p' "$f" | head -1)"
  path="$(sed -n 's/^cc-si-path:[[:space:]]*//p' "$f" | head -1)"
  [ "$kind" = "references-add" ] || return 1
  _valid_slug "$umb" && [ -d "$SKILL_CURATOR_SKILLS_DIR/$umb" ] || return 1     # umbrella must already exist
  case "$path" in references/*.md) : ;; *) return 1;; esac        # references-only, no traversal
  case "$path" in *..*) return 1;; esac
  contains_secret "$(cat "$f" 2>/dev/null)" && return 1
  return 0
}

promote_auto() {
  [ "$(cfg auto_promote false)" = "true" ] || { echo "auto-promote: disabled (auto_promote=false)"; return 0; }
  local staged d slug umb path hold="" dig="" n=0
  for staged in "$SKILL_CURATOR_PROPOSALS_DIR"/*/; do
    staged="${staged%/}"; [ ! -L "$staged" ] && [ -d "$staged" ] && [ -f "$staged/SKILL.md" ] || continue
    slug="$(basename "$staged")"; _is_reserved "$slug" && continue
    hold="$(mktemp -d "$SKILL_CURATOR_PROPOSALS_DIR/.promote.XXXXXX" 2>/dev/null)" || continue
    d="$hold/$slug"; mv "$staged" "$d" 2>/dev/null || { rmdir "$hold" 2>/dev/null || true; continue; }
    if ! auto_promote_eligible "$slug" "$d" || ! dig="$(_draft_digest "$d")"; then _put_back "$d" "$staged" "$hold" "$slug"; continue; fi
    umb="$(sed -n 's/^cc-si-umbrella:[[:space:]]*//p' "$d/SKILL.md" | head -1)"
    path="$(sed -n 's/^cc-si-path:[[:space:]]*//p' "$d/SKILL.md" | head -1)"
    mkdir -p "$SKILL_CURATOR_SKILLS_DIR/$umb/$(dirname "$path")" 2>/dev/null || { _put_back "$d" "$staged" "$hold" "$slug"; continue; }
    if cp "$d/SKILL.md" "$SKILL_CURATOR_SKILLS_DIR/$umb/$path" 2>/dev/null; then
      mkdir -p "$SKILL_CURATOR_PROPOSALS_DIR/_rejected" 2>/dev/null || true
      mv "$d" "$SKILL_CURATOR_PROPOSALS_DIR/_rejected/${slug}-$(date +%Y%m%d-%H%M%S)-$$" 2>/dev/null || true; rmdir "$hold" 2>/dev/null || true
      echo "auto-promote: $slug -> skills/$umb/$path"; si_log "auto-promote: $slug ($dig) -> $umb/$path"; n=$((n+1))
    else _put_back "$d" "$staged" "$hold" "$slug"; fi
  done
  echo "auto-promote: $n promoted"
}
