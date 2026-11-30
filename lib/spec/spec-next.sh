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
# portable mkdir-mutex and records it in a reservations ledger that `_numbers()` folds in, so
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
  CDPATH= cd -- "$cd_rel" 2>/dev/null || return 1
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
# Abandoned-reservation TTL: a reservation older than this (worker died before creating its
# branch) stops counting and gets pruned. A stale LOCK dir older than this is reclaimed.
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
    case "$line" in *"| RESERVE |"*) ;; *) continue;; esac
    # Anchored to end-of-line (review LOW #4): `repo=` is always the trailing field, so this
    # exact-suffix match stops repo `foo` from also matching a line for `foo-bar`.
    case "$line" in *"repo=$REPO") ;; *) continue;; esac
    local iso num e
    iso="${line%% | *}"
    num="$(printf '%s' "$line" | grep -oE 'num=[0-9]+' | head -1 | cut -d= -f2)"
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
    {p=index($0,"| SPENT | spec="); if(!p||length($0)<sl||substr($0,length($0)-sl+1)!=s) next
     n=substr($0,p+15,length($0)-sl-(p+15)+1); if(n~/^[0-9]+$/) printf "%03d\n",n+0}' "$RES_FILE"
}

# The full union readers see: the real scan PLUS live reservations. `_scan_numbers` is the
# original scan-only body verbatim; folding reservations in is purely additive.
_numbers() {
  { _scan_numbers; _scan_pr_numbers | grep -oE '[0-9]+'; _reservations; _spent; } | sort -n | uniq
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
#   * EXPIRED (older than TTL) -> dropped for EVERY repo. Expiry is pure timestamp math and
#     does not need the calling repo's git state, so a one-shot / archived repo's abandoned
#     lines are cleaned up by ANY later reserve -- the machine-global ledger stays bounded
#     (review MEDIUM #3). Non-RESERVE lines and unparseable timestamps are always kept.
#   * REALIZED (number now in the real scan) -> dropped only for THIS repo, because "realized"
#     is scoped to this repo's branches/specs/commits. Other repos' realized-ness is theirs
#     to prune when they next reserve.
_prune_reservations() {
  [ -f "$RES_FILE" ] || return 0
  local realized cutoff tmp
  realized="$(_scan_numbers)"
  cutoff=$(( $(now_epoch) - SPEC_RESERVE_TTL ))
  tmp="$RES_FILE.tmp.$$"
  local line iso num e keep is_res r key promoted=$'\n'
  while IFS= read -r line || [ -n "$line" ]; do
    keep=1
    is_res=0; case "$line" in *"| RESERVE |"*) is_res=1;; esac
    if [ "$is_res" = 1 ]; then
      iso="${line%% | *}"
      num="$(printf '%s' "$line" | grep -oE 'num=[0-9]+' | head -1 | cut -d= -f2)"
      r=""; case "$line" in *" repo="*) r="${line#* repo=}";; esac
      # Own repo: check realized first (promote once to SPENT), then age; foreign expired only if dir gone.
      if [ "$r" = "$REPO" ] && [ -n "$num" ] && grep -qxE "0*$((10#$num))" <<< "$realized"; then
        key="spec=$(printf '%03d' "$((10#$num))") repo=$REPO"
        if S="| SPENT | $key" awk 'BEGIN{s=ENVIRON["S"];l=length(s)} length($0)>=l&&substr($0,length($0)-l+1)==s{f=1;exit} END{exit !f}' "$RES_FILE" || [[ "$promoted" == *$'\n'"$key"$'\n'* ]]; then keep=0
        else line="$iso | SPENT | $key"; promoted="${promoted}${key}"$'\n'; keep=1; fi
      else
        e="$(_iso_to_epoch "$iso")"
        if [ -n "$e" ] && [ "$e" -lt "$cutoff" ] && { [ "$r" = "$REPO" ] || [ ! -d "$r" ]; }; then keep=0; fi
      fi
    fi
    if [ "$keep" = 1 ]; then printf '%s\n' "$line"; fi
  done < "$RES_FILE" > "$tmp"
  mv -f "$tmp" "$RES_FILE" 2>/dev/null || rm -f "$tmp"
}

# Lock-dir mtime as epoch seconds, portable + POISON-PROOF. GNU coreutils (`stat -c %Y`)
# FIRST, then BSD/macOS (`stat -f %m`). Critical: on Linux `stat -f %m` is the
# `--file-system` format and prints a NON-numeric token with EXIT 0 (not an error), so a
# BSD-first `stat -f %m || stat -c %Y` never reaches the fallback and returns garbage. That
# garbage poisons the `lockage` arithmetic in `_reserve_lock`, making every fresh lock look
# older-than-TTL -> every contender spuriously RECLAIMS a live sibling's lock -> the mutex
# fails OPEN (the Linux-only T2/T9 failure the macOS CI masked). Only a pure-integer result
# is accepted; anything else -> empty -> the caller treats the lock as not-yet-stale (safe:
# it waits rather than steals). GNU-first so Linux hits the numeric path directly.
_lock_mtime_epoch() {
  local d="$1" v=""
  v="$(stat -c %Y "$d" 2>/dev/null)"; case "$v" in ''|*[!0-9]*) v="";; esac
  if [ -z "$v" ]; then v="$(stat -f %m "$d" 2>/dev/null)"; case "$v" in ''|*[!0-9]*) v="";; esac; fi
  printf '%s' "$v"
}

# Release the lock ONLY if we still own it (review MAJOR #1). The owner token guards against
# deleting a lock a stale-reclaim already handed to another process: a reserve that lost the
# lock mid-flight must never rmdir the new holder's lock. Idempotent + best-effort.
_reserve_unlock() {
  [ "$(cat "$RES_LOCK/owner" 2>/dev/null)" = "${_LOCK_TOKEN:-}" ] || return 0
  rm -f "$RES_LOCK/owner" 2>/dev/null || true
  rmdir "$RES_LOCK" 2>/dev/null || true
}

# Acquire the mkdir-mutex (portable; macOS has no flock, orchestrate.sh is no-flock by
# contract). Exactly one racer creates the dir; the winner stamps an OWNER TOKEN inside so a
# later reclaim + the release path can tell a live holder from a dead one. A lock DIR older
# than TTL is reclaimed (a dead holder must not wedge the wave). Loud fail after a bounded
# number of tries so a live contender never spins forever silently.
_reserve_lock() {
  mkdir -p "$RES_DIR" 2>/dev/null || true
  # Per-acquire unique token: pid + a random nonce + epoch defeats pid-reuse aliasing.
  _LOCK_TOKEN="$$.${RANDOM}.$(now_epoch)"
  # Bounded spin so a live contender never wedges forever; env-overridable for tests.
  local tries=0 max="${SPEC_RESERVE_MAX_TRIES:-600}"   # ~ up to 30s; ample for a wave of a few workers
  while ! mkdir "$RES_LOCK" 2>/dev/null; do
    if [ -d "$RES_LOCK" ]; then
      # DEAD-HOLDER reclaim, tried FIRST: a holder that died with the lock held is the common
      # case, and its owner stamp names the pid. The TTL path below is the fallback for a lock
      # whose owner file is missing or unparseable, which takes 24h to clear. `kill -0` on a pid
      # this user cannot signal (EPERM, another user's process) SUCCEEDS, so such a holder reads
      # as alive and its lock is left alone.
      local owner_pid
      owner_pid="$(cat "$RES_LOCK/owner" 2>/dev/null)"
      owner_pid="${owner_pid%%.*}"
      case "$owner_pid" in
        ''|*[!0-9]*) ;;
        *)
          if ! kill -0 "$owner_pid" 2>/dev/null; then
            # Owner file first: rmdir refuses a non-empty dir. Never a recursive rm.
            rm -f "$RES_LOCK/owner" 2>/dev/null || true
            rmdir "$RES_LOCK" 2>/dev/null || true
            continue
          fi
          ;;
      esac
      # stale-lock reclaim: if the lock dir is older than TTL, a prior holder died with it held.
      local lockage e
      e="$(_lock_mtime_epoch "$RES_LOCK")"
      if [ -n "$e" ]; then
        lockage=$(( $(now_epoch) - e ))
        if [ "$lockage" -gt "$SPEC_RESERVE_TTL" ]; then
          # Reclaim a genuinely-old lock: remove its owner stamp then the dir (rmdir refuses a
          # non-empty dir, so the owner file must go first). Never a recursive rm.
          rm -f "$RES_LOCK/owner" 2>/dev/null || true
          rmdir "$RES_LOCK" 2>/dev/null || true
          continue
        fi
      fi
    fi
    tries=$((tries + 1))
    [ "$tries" -ge "$max" ] && { echo "spec-next reserve: could not acquire lock after $max tries ($RES_LOCK)" >&2; return 1; }
    # randomized sub-100ms backoff to desynchronize racers
    sleep "0.0$(( (RANDOM % 9) + 1 ))"
  done
  printf '%s' "$_LOCK_TOKEN" > "$RES_LOCK/owner" 2>/dev/null || true
  return 0
}

# reserve: atomically claim + print the next free number. acquire -> compute next (folding
# live reservations) -> RE-VALIDATE ownership -> append the claim -> prune dead lines ->
# release. Indivisible, so two concurrent `reserve` calls serialize and get DISTINCT numbers.
# The ownership re-check (review MAJOR #1) closes the window where a TTL-stale reclaim could
# hand our lock to another process WHILE we were still scanning: if we no longer own the
# lock, discard this attempt and retry rather than append under a lock we lost.
reserve() {
  local attempt=0 n
  while [ "$attempt" -lt 5 ]; do
    attempt=$((attempt + 1))
    _reserve_lock || return 1
    # Split traps (review MAJOR #2): a bare `trap ... INT TERM` releases the lock but bash then
    # RESUMES the critical section unprotected. On a signal we must actually EXIT after cleanup.
    trap '_reserve_unlock' EXIT
    trap '_reserve_unlock; exit 130' INT
    trap '_reserve_unlock; exit 143' TERM
    n="$(next)"
    if [ "$(cat "$RES_LOCK/owner" 2>/dev/null)" != "$_LOCK_TOKEN" ]; then
      # Lost the lock to a stale-reclaim mid-scan. We do NOT own it, so do NOT unlock
      # (that is the new holder's lock); clear the trap and retry from scratch.
      trap - EXIT INT TERM
      continue
    fi
    mkdir -p "$RES_DIR" 2>/dev/null || true
    if [ -s "$RES_FILE" ] && [ -n "$(tail -c 1 "$RES_FILE")" ]; then printf '\n' >> "$RES_FILE"; fi
    printf '%s | RESERVE | num=%s repo=%s\n' \
      "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$n" "$REPO" >> "$RES_FILE"
    _prune_reservations
    _reserve_unlock
    trap - EXIT INT TERM
    printf '%s\n' "$n"
    return 0
  done
  echo "spec-next reserve: lost the lock to a stale-reclaim race ${attempt}x; giving up" >&2
  return 1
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
