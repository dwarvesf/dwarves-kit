#!/usr/bin/env bash
# spec-next.sh -- collision-proof next SPEC number.
#
# SPEC numbers collided twice in one week because "max of
# docs/specs/ + 1" goes stale the moment a numbered spec ages inside an unmerged
# branch. This scans EVERY visible surface: docs/specs/ filenames in every worktree of the
# repo, local branch names, remote branch names (after a fetch), and SPEC-NNN mentions in
# recent commit subjects, then prints max+1.
#
# Usage:
#   spec-next.sh next         -> the next free number (e.g. "064")
#   spec-next.sh check <NNN>  -> exit 0 if free, exit 1 (+ where seen) if taken
#   spec-next.sh reserve      -> atomically claim + print the next free number
#   Reclaim a spent number: delete its '| SPENT | spec=<NNN> repo=<REPO>' line from $SPEC_RESERVE_FILE (default: <kit-log-dir>/spec-reservations.log).
#
# This closes a CONCURRENCY gap the original scan-only version did not: a parallel wave that each calls
# `next` BEFORE any branch/spec exists all scan the same surfaces and get the SAME number.
# The scan is correct; the reservation happens too late. `reserve` claims a number under a
# kernel flock (lib/goal/goal-lock.sh) and records it in a reservations ledger that `_numbers()` folds in, so
# a reserved number reads as TAKEN by the very next caller. `next`/`check` are unchanged in
# contract for the RESERVATION LEDGER: with an empty ledger they behave as before that ledger
# existed. That is narrower than "byte-identical to the pre-reservation code" in every case:
# the worktree-wide docs/specs/ scan below counts a sibling worktree's uncommitted spec file
# regardless of ledger state, so a repo with sibling worktrees can see a different max than the
# single-checkout code did, even with zero reservations.
#
# A second concurrency gap: three workers each opened a PR before any of them merged, so none
# of their local scans (docs/specs/, local branches, commit subjects) saw the others' numbers,
# and none of them called `reserve`. `_numbers()` also folds in every OPEN PR's `docs/specs/`
# listing (fetched via `gh api .../contents/docs/specs?ref=<head>`, no clone, no fetch) when
# `gh` is on PATH and authenticated. Set SPEC_NEXT_NO_PR_SCAN=1 to skip this source (tests use
# it to keep runs hermetic); without `gh`, or if any bootstrap call fails, the scan falls back
# to the original local-only behavior and prints one stderr note.
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
# Reservations are keyed by the REPOSITORY, not the checkout. Every worktree of a repo shares
# one common git dir, so they share one key and see each other's claims; keyed by the
# checkout's folder name, three worktrees each saw zero claims and took the same number. The
# physical path (not the folder name) keeps two repos that share a folder name apart.
# `cd` + `pwd -P` instead of `--path-format=absolute`: that flag needs git 2.31, and without
# it the main checkout prints a relative `.git` while a worktree prints an absolute path.
# `CDPATH=` on the `cd` (review HIGH): an inherited CDPATH with an entry holding its own `.git`
# subdir makes a bare `cd "$_cd"` search CDPATH instead of the current directory. That both
# jumps into the wrong place and prints the found path to stdout, so command substitution below
# would capture two lines (the printed jump plus `pwd -P`), corrupting REPO into a key no
# ledger line ever matches and silently double-issuing numbers. Clearing CDPATH for this one
# `cd` closes it without touching the caller's shell.
_git_common_dir() {
  cd "$ROOT" 2>/dev/null || return 1
  local cd_rel; cd_rel="$(git rev-parse --git-common-dir 2>/dev/null)" || return 1
  CDPATH='' cd -- "$cd_rel" 2>/dev/null || return 1
  pwd -P
}
REPO="$(_git_common_dir)" || REPO=""
REPO="${REPO%/.git}"; [ -n "$REPO" ] || REPO="$ROOT"

# Durable reservations ledger under the kit log dir (same root gate-ledger.sh writes to).
# Sourced best-effort: if kit-log-dir.sh is missing (e.g. spec-next copied standalone), fall
# back to a temp-dir ledger so `next`/`check` still work; only `reserve` needs the durable path.
_SPEC_NEXT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_ROOT="$(cd "$_SPEC_NEXT_DIR/.." && pwd)"  # the lib/ dir; cross-subsystem siblings resolve as "$LIB_ROOT/<subsystem>/<file>"
if [ -r "$LIB_ROOT/telemetry/kit-log-dir.sh" ]; then
  # shellcheck source=lib/telemetry/kit-log-dir.sh
  source "$LIB_ROOT/telemetry/kit-log-dir.sh" 2>/dev/null || true
fi
if [ -r "$LIB_ROOT/goal/goal-lock.sh" ]; then
  # shellcheck source=lib/goal/goal-lock.sh
  source "$LIB_ROOT/goal/goal-lock.sh"
fi
# shellcheck source=lib/spec/spec-find.sh
# A stale install without spec-find.sh keeps the root-only lookup (mirrors hooks/ship-gate.sh).
if ! source "$LIB_ROOT/spec/spec-find.sh" 2>/dev/null; then
  spec_files() { ls "$1"/docs/specs/SPEC-*.md 2>/dev/null; return 0; } # spec-active-ok: stale-install fallback, the shared lookup is missing from an old install
  spec_for_slug() { [ -n "$2" ] || return 0; ls "$1"/docs/specs/SPEC-*-"$2".md 2>/dev/null | head -1 || true; return 0; } # spec-active-ok: stale-install fallback, the shared lookup is missing from an old install
fi
if command -v kit_resolve_log_dir >/dev/null 2>&1; then
  RES_DIR="$(kit_resolve_log_dir)"
else
  RES_DIR="${TMPDIR:-/tmp}/dwarves-kit-spec-reserve"
fi
RES_FILE="${SPEC_RESERVE_FILE:-$RES_DIR/spec-reservations.log}"
RES_LOCK="$RES_FILE.lock"
# Abandoned-reservation TTL: an unrealized reservation older than this stops counting and gets pruned.
SPEC_RESERVE_TTL="${SPEC_RESERVE_TTL:-86400}"   # 24h in seconds

now_epoch() { date -u +%s; }

# ISO8601 -> epoch seconds, portable across BSD (macOS) and GNU date. Empty on parse failure.
_iso_to_epoch() {
  local iso="$1" e
  e="$(date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$iso" +%s 2>/dev/null)" \
    || e="$(date -u -d "$iso" +%s 2>/dev/null)" || e=""
  printf '%s' "$e"
}

# The REAL scan surfaces (specs + branches + commits), the original union, unchanged. Split
# out so reconciliation can tell a REALIZED reservation (its number now here) from a live one.
_scan_numbers() {
  {
    # docs/specs of EVERY worktree, so a sibling's uncommitted spec file reads as taken.
    # spec_files adds co-located <ns>/docs/specs (tools/<x>/...), so their numbers count too.
    # Basenames only: a spec-shaped directory name in the path must not leak a number.
    # Branches and commit subjects below already come from the refs all worktrees share.
    local wts wt
    wts="$(git -C "$ROOT" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')" || wts=""
    [ -n "$wts" ] || wts="$ROOT"
    while IFS= read -r wt; do
      # shellcheck disable=SC2010
      ls "$wt/docs/specs" 2>/dev/null | grep -oE 'SPEC-[0-9]+' || true # spec-active-ok: numbering scan of another worktree, picks no spec
      spec_files "$wt" | sed 's|.*/||' | grep -oE '^SPEC-[0-9]+' || true
    done <<< "$wts"
    git -C "$ROOT" branch -a --format='%(refname:short)' 2>/dev/null | grep -oE 'SPEC-[0-9]+' || true
    git -C "$ROOT" log --all --format='%s' -200 2>/dev/null | grep -oE 'SPEC-[0-9]+' || true
  # `grep` exits 1 on no match; under pipefail that aborts a caller's `$(_scan_numbers)` on a
  # repo with no specs, branches, or SPEC commits yet. Empty is a valid answer, so mask it.
  } | { grep -oE '[0-9]+' || true; } | sort -n | uniq
}

# Open-PR SPEC numbers: for each open PR's head ref, list docs/specs/ via the GitHub contents
# API (no clone, no fetch) and pull out SPEC-NNN filenames. Fails soft everywhere: any missing
# tool, failed auth, or failed bootstrap call prints one stderr note and returns empty so
# `_numbers()` degrades to the original local-only scan.
_scan_pr_numbers() {
  if [ "${SPEC_NEXT_NO_PR_SCAN:-0}" = "1" ]; then
    echo "spec-next: open PR heads not scanned (SPEC_NEXT_NO_PR_SCAN=1)" >&2
    return 0
  fi
  command -v gh >/dev/null 2>&1 || { echo "spec-next: open PR heads not scanned (gh not on PATH)" >&2; return 0; }
  gh auth status >/dev/null 2>&1 || { echo "spec-next: open PR heads not scanned (gh not authenticated)" >&2; return 0; }
  local owner_repo heads
  owner_repo="$(gh repo view --json nameWithOwner --jq '.nameWithOwner' 2>/dev/null)" || owner_repo=""
  [ -n "$owner_repo" ] || { echo "spec-next: open PR heads not scanned (gh repo view failed)" >&2; return 0; }
  heads="$(gh pr list --state open --json headRefName --limit 100 --jq '.[].headRefName' 2>/dev/null)"
  local status=$?
  if [ "$status" -ne 0 ]; then
    echo "spec-next: open PR heads not scanned (gh pr list failed)" >&2
    return 0
  fi
  [ -n "$heads" ] || return 0
  local ref
  while IFS= read -r ref; do
    [ -n "$ref" ] || continue
    # A PR with no docs/specs/ dir 404s here; that is normal (not every PR touches specs), so
    # it is skipped silently rather than treated as a bootstrap failure.
    gh api "repos/$owner_repo/contents/docs/specs?ref=$ref" --jq '.[].name' 2>/dev/null \
      | grep -oE 'SPEC-[0-9]+' || true
  done <<< "$heads"
}

# LIVE reservation numbers for THIS repo: repo-scoped AND within TTL (an expired line stops
# counting even before it is physically pruned). Empty when no ledger exists (the common case,
# which keeps `next`/`check` byte-identical to the original scan-only behavior).
_reservations() {
  [ -f "$RES_FILE" ] || return 0
  local cutoff; cutoff=$(( $(now_epoch) - SPEC_RESERVE_TTL ))
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in *"| RESERVE |"*) ;; *) continue;; esac
    # Anchored to end-of-line (review LOW #4): `repo=` is always the trailing field, so this
    # exact-suffix match stops repo `foo` from also matching a line for `foo-bar`.
    case "$line" in *" repo=$REPO") ;; *) continue;; esac
    local iso num e
    iso="${line%% | *}"
    num=""; case "$line" in *" num="*) num="${line#* num=}"; num="${num%%[!0-9]*}" ;; esac
    [ -n "$num" ] || continue
    e="$(_iso_to_epoch "$iso")"
    # A line whose timestamp we cannot parse is kept (fail-safe: better to over-reserve than
    # to hand out a number a live sibling may hold).
    if [ -n "$e" ] && [ "$e" -lt "$cutoff" ]; then continue; fi
    printf '%s\n' "$num"
  done < "$RES_FILE"
}

# Permanent SPENT records for this repo (no TTL; anchored repo= match).
_spent() {
  [ -f "$RES_FILE" ] || return 0
  REPO="$REPO" awk 'BEGIN{s=" repo="ENVIRON["REPO"];sl=length(s)}
    {sub(/\r$/,""); p=index($0,"| SPENT | spec="); if(!p||length($0)<sl||substr($0,length($0)-sl+1)!=s) next
     n=substr($0,p+15,length($0)-sl-(p+15)+1); if(n~/^[0-9]+$/) printf "%03d\n",n+0}' "$RES_FILE"
}

# The full union readers see: the real scan PLUS live reservations and permanent SPENT records.
_numbers() {
  { _scan_numbers; { _scan_pr_numbers | grep -oE '[0-9]+' || true; }; _reservations; _spent; } | sort -n | uniq
}

next() {
  local max
  max="$(_numbers | tail -1)"
  [ -n "$max" ] || { echo "001"; return 0; }
  printf '%03d\n' "$((10#$max + 1))"
}

check() {
  local n="${1:-}"; [ -n "$n" ] || { echo "usage: check <NNN>" >&2; return 64; }
  n="$(printf '%03d' "$((10#$n))")"
  local nums; nums="$(_numbers)"
  if grep -qxE "0*$((10#$n))" <<< "$nums"; then
    # Byte-identical to the original scan-only behavior when no reservations exist (Acceptance 4): the reservation
    # clause is appended ONLY when the ledger actually contributed a live number (review LOW #5).
    local src="seen in specs/, a branch, or a recent commit subject"
    [ -n "$(_reservations)" ] && src="seen in specs/, a branch, a recent commit subject, or a live reservation"
    case $'\n'"$(_spent)"$'\n' in *$'\n'"$n"$'\n'*) src="seen in specs/, a branch, a recent commit subject, or a spent record; to reclaim, delete '| SPENT | spec=$n repo=$REPO' from $RES_FILE" ;; esac
    echo "SPEC-$n is TAKEN ($src)" >&2
    return 1
  fi
  echo "SPEC-$n is free"
}

# ---- Atomic reservation --------------------------------------------------------------------
# Prune dead reservation lines IN PLACE (called only while the lock is held, so the rewrite
# is serialized). Two independent rules:
#   * REALIZED (this repo, checked before age) -> promoted once to a permanent SPENT record
#     so deleting the spec file or branch later never reissues the number.
#   * EXPIRED unrealized (older than TTL) -> dropped for this repo, and for foreign repos whose
#     directory no longer exists (preserving live foreign repos until they can observe realization).
_prune_reservations() {
  [ -f "$RES_FILE" ] || return 0
  local realized cutoff tmp
  realized="$(exec 9>&-; _scan_numbers)"
  cutoff=$(( $(now_epoch) - SPEC_RESERVE_TTL ))
  tmp="$RES_FILE.tmp.$$"
  local line iso num e keep is_res r key promoted=$'\n'
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    keep=1
    is_res=0; case "$line" in *"| RESERVE |"*) is_res=1;; esac
    if [ "$is_res" = 1 ]; then
      iso="${line%% | *}"
      num=""; case "$line" in *" num="*) num="${line#* num=}"; num="${num%%[!0-9]*}" ;; esac
      r=""; case "$line" in *" repo="*) r="${line#* repo=}";; esac
      if [ "$r" = "$REPO" ] && [ -n "$num" ] && grep -qxE "0*$((10#$num))" <<< "$realized"; then
        key="spec=$(printf '%03d' "$((10#$num))") repo=$REPO"
        if S="| SPENT | $key" awk 'BEGIN{s=ENVIRON["S"];l=length(s)} {sub(/\r$/,"")} length($0)>=l&&substr($0,length($0)-l+1)==s{f=1;exit} END{exit !f}' "$RES_FILE"; then
          keep=0
        else
          case "$promoted" in
            *$'\n'"$key"$'\n'*) keep=0 ;;
            *) line="$iso | SPENT | $key"; promoted="${promoted}${key}"$'\n'; keep=1 ;;
          esac
        fi
      else
        e="$(_iso_to_epoch "$iso")"
        if [ -n "$e" ] && [ "$e" -lt "$cutoff" ] && { [ "$r" = "$REPO" ] || [ ! -d "$r" ]; }; then keep=0; fi
      fi
    fi
    if [ "$keep" = 1 ]; then printf '%s\n' "$line"; fi
  done < "$RES_FILE" > "$tmp"
  mv -f "$tmp" "$RES_FILE" 2>/dev/null || rm -f "$tmp"
}

# reserve: atomically claim + print the next free number under kernel flock(2) on fd 9
# (lib/goal/goal-lock.sh). The kernel releases the lock when fd 9 closes or the process exits.
reserve() {
  command -v goal_lock >/dev/null 2>&1 || { echo "REFUSED: spec-next reserve: goal-lock.sh missing" >&2; return 1; }
  mkdir -p "$(dirname "$RES_FILE")" 2>/dev/null || true
  if [ -d "$RES_LOCK" ]; then
    local _op; _op="$(cat "$RES_LOCK/owner" 2>/dev/null || true)"; _op="${_op%$'\r'}"; _op="${_op%%.*}"
    case "$_op" in
      ''|*[!0-9]*) rm -f "$RES_LOCK/owner" 2>/dev/null || true; rmdir "$RES_LOCK" 2>/dev/null || true ;;
      *) kill -0 "$_op" 2>/dev/null || { rm -f "$RES_LOCK/owner" 2>/dev/null || true; rmdir "$RES_LOCK" 2>/dev/null || true; } ;;
    esac
  fi
  GOAL_LOCK_TIMEOUT="${GOAL_LOCK_TIMEOUT:-60}" goal_lock "$RES_LOCK" || return 1
  trap 'exec 9>&- 2>/dev/null || true' EXIT
  trap 'exec 9>&- 2>/dev/null || true; exit 130' INT
  trap 'exec 9>&- 2>/dev/null || true; exit 143' TERM
  local n
  n="$(exec 9>&-; next)"
  if [ -s "$RES_FILE" ] && [ -n "$(exec 9>&-; tail -c 1 "$RES_FILE")" ]; then printf '\n' >> "$RES_FILE"; fi
  printf '%s | RESERVE | num=%s repo=%s\n' \
    "$(exec 9>&-; date -u +%Y-%m-%dT%H:%M:%SZ)" "$n" "$REPO" >> "$RES_FILE"
  _prune_reservations
  exec 9>&- 2>/dev/null || true
  trap - EXIT INT TERM
  printf '%s\n' "$n"
}

main() {
  local sub="${1:-next}"; shift || true
  case "$sub" in
    # `next` and `reserve` take no arguments. Silently ignoring them minted a real reservation
    # for `reserve --help`, so an argument is a usage error, refused before the ledger is touched.
    next)    [ "$#" -eq 0 ] || { echo "usage: spec-next.sh next" >&2; return 64; }; next ;;
    check)   check "$@" ;;
    reserve) [ "$#" -eq 0 ] || { echo "usage: spec-next.sh reserve" >&2; return 64; }; reserve ;;
    *) echo "usage: spec-next.sh {next|check <NNN>|reserve}" >&2; return 64 ;;
  esac
}

main "$@"
