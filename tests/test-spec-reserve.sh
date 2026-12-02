#!/usr/bin/env bash
# test-spec-reserve.sh -- SPEC-128: atomic wavefront SPEC-number reservation.
#
# Proves the CONCURRENCY case SPEC-064 did not: a parallel wave that each calls `next` before
# any branch/spec exists all get the SAME number. `reserve` claims a number under a kernel
# flock (lib/goal/goal-lock.sh) + a reservations ledger folded into the scan, so N concurrent claims yield N
# DISTINCT numbers. Includes the required negative control (the OLD `next` path DOES collide),
# the SPEC-064 contract regression, reconciliation (realized + expired), repo-scope, lock
# crash-safety, and the orchestrate.sh reserve-inject wiring.
#
# Run: bash tests/test-spec-reserve.sh
# Exit 0 = all pass. Exit 1 = failures.
set -uo pipefail

KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SN="$KIT_DIR/lib/spec/spec-next.sh"
LOCK_LIB="$KIT_DIR/lib/goal/goal-lock.sh"
PERL_BIN="$(command -v perl || true)"
# Hermetic host state: the operator config and the XDG dirs point at a scratch dir, so a runner's real
# ~/.config and ~/.local/state (written by suites running beside this one) never reach the run.
PIN_DIR="$(mktemp -d "${TMPDIR:-/tmp}/kit-spec-reserve-pin.XXXXXX")" || exit 1
export KIT_CONFIG_OPERATOR="$PIN_DIR/operator" XDG_CONFIG_HOME="$PIN_DIR/config" XDG_STATE_HOME="$PIN_DIR/state" XDG_CACHE_HOME="$PIN_DIR/cache"
BG_PIDS=()
_cleanup_pin() {
  local p
  for p in "${BG_PIDS[@]+"${BG_PIDS[@]}"}"; do
    kill -9 "$p" 2>/dev/null || true
    wait "$p" 2>/dev/null || true
  done
  rm -rf "$PIN_DIR"
}
trap _cleanup_pin EXIT
# Hermetic by default: no test here needs the real open-PR gh scan, and leaving it on made
# T21/T22 reach real `gh` (slow, and a false pass/fail on a machine without `gh` auth).
export SPEC_NEXT_NO_PR_SCAN=1
GREEN='\033[0;32m'; RED='\033[0;31m'; NC='\033[0m'
PASS=0; FAIL=0; TOTAL=0
ok()  { TOTAL=$((TOTAL+1)); PASS=$((PASS+1)); echo -e "  ${GREEN}PASS${NC} $1"; }
bad() { TOTAL=$((TOTAL+1)); FAIL=$((FAIL+1)); echo -e "  ${RED}FAIL${NC} $1"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (want '$3' got '$2')"; fi; }
expect() { if { trap '' PIPE; printf '%s' "$3" 2>/dev/null || :; } | grep -q "$2"; then ok "$1"; else bad "$1 (missing '$2' in: $3)"; fi; }
# grep -c prints "0" AND exits 1 on no match, so `grep -c || echo 0` double-prints. This
# returns a single clean integer whether or not the file exists / the pattern matches.
count() { local c; c="$(grep -c "$1" "$2" 2>/dev/null)"; printf '%s' "${c:-0}"; }
lock_state() {
  local lf="$1"
  [ -d "$lf" ] && { echo "held-dir"; return 0; }
  [ -e "$lf" ] || { echo "free"; return 0; }
  if (
    # shellcheck source=lib/goal/goal-lock.sh
    source "$LOCK_LIB"
    GOAL_LOCK_TIMEOUT=0 goal_lock "$lf" 2>/dev/null
  ); then echo "free"; else echo "held"; fi
}
hold_flock() {
  local lf="$1" ready="$2"
  mkdir -p "$(dirname "$lf")"
  "$PERL_BIN" -MFcntl=:flock -e '
    open(my $f, ">>", $ARGV[0]) or exit 2;
    flock($f, LOCK_EX|LOCK_NB) or exit 3;
    open(my $r, ">", $ARGV[1]) or exit 4;
    close($r);
    sleep 30;
  ' "$lf" "$ready" &
  HOLD_PID=$!
  BG_PIDS+=("$HOLD_PID")
  local i=0
  while [ ! -e "$ready" ] && [ "$i" -lt 80 ]; do sleep 0.05; i=$((i + 1)); done
}

# A temp git repo whose only spec is SPEC-005 => next free is 006. `cd` into it so spec-next's
# `git rev-parse --show-toplevel` resolves here; SPEC_RESERVE_FILE isolates the ledger.
mk_repo() {
  local r; r="$(mktemp -d "${TMPDIR:-/tmp}/kit-spec-reserve.XXXXXX")" || exit 1
  git -C "$r" init -q; git -C "$r" config user.email t@t.t; git -C "$r" config user.name t
  mkdir -p "$r/docs/specs"; : > "$r/docs/specs/SPEC-005-x.md"
  git -C "$r" add -A; git -C "$r" commit -qm init >/dev/null 2>&1
  printf '%s\n' "$r"
}
# The reservation key: the repo's physical path (the main checkout for a non-bare repo).
key() { (cd "$1" && pwd -P); }

# ============================================================
echo "=== T1: single reserve on empty ledger ==="
# ============================================================
R="$(mk_repo)"; RES="$R/res.log"
OUT="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve)"
eq "T1 reserve returns max+1 (006)" "$OUT" "006"
LINES="$(count '| RESERVE |' "$RES")"
eq "T1 exactly one RESERVE line appended" "$LINES" "1"
expect "T1 line is repo-scoped + carries num" "num=006 repo=$(key "$R")$" "$(cat "$RES")"

# ============================================================
echo "=== T2: 20 parallel reserve -> 20 distinct (atomic claim, CORE) ==="
# ============================================================
R="$(mk_repo)"; RES="$R/res.log"; ACC="$R/acc"; : > "$ACC"
( cd "$R" || exit 1
  for _ in $(seq 1 20); do ( SPEC_RESERVE_FILE="$RES" bash "$SN" reserve >> "$ACC" 2>/dev/null ) & done
  wait )
T2_TOTAL="$(grep -c . "$ACC" | tr -d ' ')"
T2_DISTINCT="$(sort -u "$ACC" | grep -c . | tr -d ' ')"
eq "T2 emitted 20 numbers" "$T2_TOTAL" "20"
eq "T2 all 20 distinct (zero collisions)" "$T2_DISTINCT" "20"

# ============================================================
echo "=== T3: a reserved number reads as TAKEN before its branch exists ==="
# ============================================================
R="$(mk_repo)"; RES="$R/res.log"
N="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve)"       # 006
CHK="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" check "$N" 2>&1; echo "rc=$?")"
expect "T3 check <reserved> says TAKEN" "TAKEN" "$CHK"
expect "T3 check <reserved> exits 1"    "rc=1"  "$CHK"
NEXT="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" next)"
eq "T3 next advances past the reservation (007)" "$NEXT" "007"

# ============================================================
echo "=== T4: NEGATIVE CONTROL -- 20 parallel next (old path) DOES collide ==="
# ============================================================
R="$(mk_repo)"; RES="$R/res.log"; ACC="$R/acc"; : > "$ACC"    # empty ledger: `next` has no reservation
( cd "$R" || exit 1
  for _ in $(seq 1 20); do ( SPEC_RESERVE_FILE="$RES" bash "$SN" next >> "$ACC" 2>/dev/null ) & done
  wait )
NC_TOTAL="$(grep -c . "$ACC" | tr -d ' ')"
NC_DISTINCT="$(sort -u "$ACC" | grep -c . | tr -d ' ')"
if [ "$NC_DISTINCT" -lt "$NC_TOTAL" ]; then
  ok "T4 old next path collides ($NC_DISTINCT distinct < $NC_TOTAL) -- harness CAN see a collision"
else
  bad "T4 expected a collision from the un-reserved path, got $NC_DISTINCT distinct of $NC_TOTAL"
fi

# ============================================================
echo "=== T5: SPEC-064 contract intact with an empty ledger ==="
# ============================================================
R="$(mk_repo)"; RES="$R/res.log"
# SPEC-005 present + SPEC-041 in a branch name => check 041 TAKEN (branch scan), next numeric.
git -C "$R" branch "feat/SPEC-041-x" >/dev/null 2>&1
N5="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" next)"
expect "T5 next is a 3-digit number" "^[0-9][0-9][0-9]$" "$N5"
CHK5="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" check 041 2>&1; echo "rc=$?")"
expect "T5 check sees a branch-only number as TAKEN (SPEC-064 scan)" "TAKEN" "$CHK5"
expect "T5 taken exits 1" "rc=1" "$CHK5"
CHK5F="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" check 999 2>&1; echo "rc=$?")"
expect "T5 a free number reports free + exits 0" "rc=0" "$CHK5F"
eq "T5 no ledger file created by next/check (contract untouched)" "$([ -f "$RES" ] && echo yes || echo no)" "no"

# ============================================================
echo "=== T6: reconcile -- a REALIZED reservation (now a branch) stops counting ==="
# ============================================================
R="$(mk_repo)"; RES="$R/res.log"
(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve >/dev/null)   # 006 reserved
# Realize it: create a branch carrying SPEC-006 (the worker made its branch).
git -C "$R" branch "feat/SPEC-006-done" >/dev/null 2>&1
# Next reserve must prune the now-redundant 006 line and still not double-count it.
N6B="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve)"  # should be 007 (006 realized)
eq "T6 next reserve after realization is 007" "$N6B" "007"
REALIZED_LINES="$(count 'num=006' "$RES")"
eq "T6 the realized 006 reservation line was pruned" "$REALIZED_LINES" "0"

# ============================================================
echo "=== T7: reconcile -- an EXPIRED reservation stops counting ==="
# ============================================================
R="$(mk_repo)"; RES="$R/res.log"
# Hand-write a reservation dated in 1970 (definitely older than any TTL).
printf '1970-01-01T00:00:00Z | RESERVE | num=006 repo=%s\n' "$(key "$R")" > "$RES"
# With TTL default 24h, the ancient 006 is expired => not counted => next free is still 006.
N7="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" next)"
eq "T7 expired reservation does not inflate next (still 006)" "$N7" "006"
# A fresh reserve prunes the expired line.
(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve >/dev/null)
EXP_LINES="$(count '1970-01-01' "$RES")"
eq "T7 expired line pruned on next reserve" "$EXP_LINES" "0"

# ============================================================
echo "=== T8: reservations are REPO-SCOPED (repo A does not inflate repo B) ==="
# ============================================================
RA="$(mk_repo)"; RB="$(mk_repo)"; RES="$RA/shared.log"    # one shared ledger file, two repos
(cd "$RA" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve >/dev/null)   # reserves 006 for repo A
(cd "$RA" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve >/dev/null)   # 007 for repo A
N8B="$(cd "$RB" && SPEC_RESERVE_FILE="$RES" bash "$SN" next)"          # repo B ignores A's lines
eq "T8 repo B's next ignores repo A's reservations (006)" "$N8B" "006"

# ============================================================
echo "=== T9: leftover unheld lock file does not block reserve ==="
# ============================================================
R="$(mk_repo)"; RES="$R/res.log"
mkdir -p "$(dirname "$RES")"; : > "$RES.lock"             # leftover lock file with no live holder
touch -t 200001010000 "$RES.lock" 2>/dev/null || true
N9="$(cd "$R" && SPEC_RESERVE_TTL=1 SPEC_RESERVE_FILE="$RES" bash "$SN" reserve 2>/dev/null)"
eq "T9 reserve acquires an unheld leftover lock file and claims (006)" "$N9" "006"
eq "T9 lock released after reserve" "$(lock_state "$RES.lock")" "free"

# ============================================================
echo "=== T10: orchestrate _wave_reserve_spec wiring (mock spec-next) ==="
# ============================================================
# Source orchestrate.sh (its source-guard skips main) and drive the helper with a mock.
# shellcheck disable=SC1090
( source "$KIT_DIR/lib/queue/orchestrate.sh" 2>/dev/null
  MOCK="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1; printf '#!/usr/bin/env bash\necho 128\n' > "$MOCK"; chmod +x "$MOCK"
  got="$(SPEC_NEXT_CMD="$MOCK" _wave_reserve_spec)"
  [ "$got" = "128" ] && echo "T10A-OK" || echo "T10A-BAD:$got"
  # degrade path: a mock that fails (nonzero, no output) => helper returns nonzero, empty
  BADMOCK="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1; printf '#!/usr/bin/env bash\nexit 1\n' > "$BADMOCK"; chmod +x "$BADMOCK"
  if got2="$(SPEC_NEXT_CMD="$BADMOCK" _wave_reserve_spec)"; then echo "T10B-BAD:nonempty:$got2"; else
    [ -z "$got2" ] && echo "T10B-OK" || echo "T10B-BAD:$got2"; fi
) > "${TMPDIR:-/tmp}/t10.$$" 2>/dev/null
T10="$(cat "${TMPDIR:-/tmp}/t10.$$" 2>/dev/null)"
expect "T10 helper returns the reserved number from spec-next" "T10A-OK" "$T10"
expect "T10 helper degrades (nonzero+empty) on reserve failure" "T10B-OK" "$T10"

# ============================================================
echo "=== T11: EXPIRED prune is cross-repo (review #3, bounded shared ledger) ==="
# ============================================================
# An expired reservation for repo B must be cleaned up by repo A's reserve, or the
# machine-global ledger grows unbounded across repos.
RA="$(mk_repo)"; RES="$RA/shared.log"
printf '1970-01-01T00:00:00Z | RESERVE | num=006 repo=some-other-repo\n' > "$RES"   # expired, foreign repo
(cd "$RA" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve >/dev/null)
FOREIGN_EXPIRED="$(count 'some-other-repo' "$RES")"
eq "T11 a foreign repo's EXPIRED line is pruned by any reserve" "$FOREIGN_EXPIRED" "0"
# But a foreign repo's LIVE (non-expired) line is left alone (realized-prune stays repo-scoped).
RB2="$(mk_repo)"; RES2="$RB2/shared.log"
printf '%s | RESERVE | num=006 repo=some-other-repo\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$RES2"
(cd "$RB2" && SPEC_RESERVE_FILE="$RES2" bash "$SN" reserve >/dev/null)
FOREIGN_LIVE="$(count 'some-other-repo' "$RES2")"
eq "T11 a foreign repo's LIVE line is preserved" "$FOREIGN_LIVE" "1"

# ============================================================
echo "=== T12: repo match is anchored (review #4: 'foo' != 'foo-bar') ==="
# ============================================================
# Reserve under a repo whose name is a prefix of the ledger line's repo; it must NOT count.
R="$(mktemp -d "${TMPDIR:-/tmp}/kit-spec-reserve.XXXXXX")" || exit 1; mv "$R" "$R-bar"; R="$R-bar"
git -C "$R" init -q; git -C "$R" config user.email t@t.t; git -C "$R" config user.name t
mkdir -p "$R/docs/specs"; : > "$R/docs/specs/SPEC-005-x.md"
git -C "$R" add -A; git -C "$R" commit -qm init >/dev/null 2>&1
RES="$R/res.log"
# A live reservation for repo "<base>-bar" (this repo). A DIFFERENT repo whose name is the
# bare prefix must not fold this in. Simulate by writing a line for this repo, then asking a
# would-be prefix repo... simpler: assert the anchored fold only matches the exact repo.
BASE="$(key "$R")"                      # e.g. /tmp/kit-spec-reserve.xxx-bar
PREFIX="${BASE%-bar}"                    # the bare prefix, /tmp/kit-spec-reserve.xxx
printf '%s | RESERVE | num=006 repo=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$PREFIX" > "$RES"
# This repo is "<...>-bar"; a line for the PREFIX repo must NOT be folded in, so next is 006.
N12="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" next)"
eq "T12 a prefix-repo reservation is NOT folded into this repo (006)" "$N12" "006"

# ============================================================
echo "=== T13: check message byte-identical to SPEC-064 on empty ledger (review #5) ==="
# ============================================================
R="$(mk_repo)"; RES="$R/res.log"
MSG13="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" check 005 2>&1)"
expect "T13 empty-ledger TAKEN message has NO reservation clause" "seen in specs/, a branch, or a recent commit subject)" "$MSG13"
if { trap '' PIPE; printf '%s' "$MSG13" 2>/dev/null || :; } | grep -q 'reservation'; then bad "T13 empty-ledger message leaked a reservation clause"; else ok "T13 no reservation clause on empty ledger"; fi

# ============================================================
echo "=== T14: a normal reserve FREES the lock (no held lock, no owner leak) ==="
# ============================================================
R="$(mk_repo)"; RES="$R/res.log"
N14="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve)"
eq "T14 normal reserve returns a number" "$N14" "006"
eq "T14 lock released after a normal reserve" "$(lock_state "$RES.lock")" "free"
eq "T14 no mkdir lock dir or owner file left behind" "$([ -d "$RES.lock" ] || [ -e "$RES.lock/owner" ] && echo leak || echo clean)" "clean"

# ============================================================
echo "=== T15: a held foreign kernel flock is RESPECTED, not stolen ==="
# ============================================================
R="$(mk_repo)"; RES="$R/res.log"
hold_flock "$RES.lock" "$R/t15.ready"
OUT15="$(cd "$R" && GOAL_LOCK_TIMEOUT=1 SPEC_RESERVE_FILE="$RES" bash "$SN" reserve 2>/dev/null; echo "rc=$?")"
if { trap '' PIPE; printf '%s' "$OUT15" 2>/dev/null || :; } | grep -qE '^[0-9]{3}$'; then bad "T15 reserve STOLE a held foreign flock (fail-open: $OUT15)"; else ok "T15 reserve did not steal a held foreign flock"; fi
expect "T15 bounded reserve fails loudly rather than fail-open" "rc=1" "$OUT15"
eq "T15 the foreign flock is still held" "$(lock_state "$RES.lock")" "held"
eq "T15 no ledger written while foreign flock held" "$([ -f "$RES" ] && echo wrote || echo none)" "none"
kill -9 "$HOLD_PID" 2>/dev/null || true; wait "$HOLD_PID" 2>/dev/null || true

# ============================================================
echo "=== T16: a holder killed with SIGKILL releases the kernel lock at once ==="
# ============================================================
R="$(mk_repo)"; RES="$R/res.log"
hold_flock "$RES.lock" "$R/t16.ready"
kill -9 "$HOLD_PID" 2>/dev/null || true; wait "$HOLD_PID" 2>/dev/null || true
T16_START="$(date -u +%s)"
N16="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve 2>/dev/null)"
T16_ELAPSED=$(( $(date -u +%s) - T16_START ))
eq "T16 reserve acquires after holder SIGKILL and claims (006)" "$N16" "006"
if [ "$N16" = "006" ] && [ "$T16_ELAPSED" -lt 3 ]; then ok "T16 recovery was immediate (${T16_ELAPSED}s < 3s)"; else bad "T16 recovery spun or failed (${T16_ELAPSED}s)"; fi
eq "T16 the ledger gained exactly one RESERVE line" "$(count '| RESERVE |' "$RES")" "1"
eq "T16 lock released after reserve" "$(lock_state "$RES.lock")" "free"

# ============================================================
echo "=== T17: a live goal_lock holder is NOT stolen ==="
# ============================================================
R="$(mk_repo)"; RES="$R/res.log"
(
  # shellcheck source=lib/goal/goal-lock.sh
  source "$LOCK_LIB"
  goal_lock "$RES.lock" || exit 2
  : > "$R/t17.ready"
  sleep 30
) &
LIVEPID=$!; BG_PIDS+=("$LIVEPID")
_i17=0; while [ ! -e "$R/t17.ready" ] && [ "$_i17" -lt 80 ]; do sleep 0.05; _i17=$((_i17 + 1)); done
OUT17="$(cd "$R" && GOAL_LOCK_TIMEOUT=1 SPEC_RESERVE_FILE="$RES" bash "$SN" reserve 2>&1; echo "rc=$?")"
expect "T17 reserve fails loudly rather than stealing a live holder's lock" "could not lock" "$OUT17"
expect "T17 reserve exits nonzero" "rc=1" "$OUT17"
eq "T17 the live holder's lock is still held" "$(lock_state "$RES.lock")" "held"
eq "T17 no ledger written while the lock was held" "$([ -f "$RES" ] && echo wrote || echo none)" "none"
kill -9 "$LIVEPID" 2>/dev/null || true; wait "$LIVEPID" 2>/dev/null || true

# ============================================================
echo "=== T18: a non-empty directory at the lock path is refused safely (never deleted) ==="
# ============================================================
R="$(mk_repo)"; RES="$R/res.log"
mkdir -p "$(dirname "$RES")"; mkdir "$RES.lock"; : > "$RES.lock/keep"
OUT18="$(cd "$R" && GOAL_LOCK_TIMEOUT=1 SPEC_RESERVE_FILE="$RES" bash "$SN" reserve 2>&1; echo "rc=$?")"
expect "T18 directory at lock path is refused with cannot open" "cannot open" "$OUT18"
expect "T18 reserve exits nonzero" "rc=1" "$OUT18"
eq "T18 the directory at lock path is untouched" "$([ -d "$RES.lock" ] && [ -e "$RES.lock/keep" ] && echo held || echo gone)" "held"

# ============================================================
echo "=== T19: reserve takes NO arguments (--help must not mint a number) ==="
# ============================================================
R="$(mk_repo)"; RES="$R/res.log"
(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve >/dev/null)   # a real ledger to compare against
BEFORE19="$(cksum < "$RES")"
for ARG in --help foo; do
  O="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve "$ARG" 2>&1 >/dev/null; echo "rc=$?")"
  expect "T19 reserve $ARG exits 64" "rc=64" "$O"
  expect "T19 reserve $ARG prints usage on stderr" "usage: spec-next.sh reserve" "$O"
done
eq "T19 the ledger is byte-identical after both rejected calls" "$(cksum < "$RES")" "$BEFORE19"
N19="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" next foo 2>&1 >/dev/null; echo "rc=$?")"
expect "T19 next also rejects an argument" "rc=64" "$N19"

# ============================================================
echo "=== T20: two WORKTREES of one repo reserve concurrently -> distinct numbers ==="
# ============================================================
# The observed bug: worktrees at <repo>/.claude/worktrees/<slug> keyed their claims by slug,
# so each saw zero live reservations and all claimed the same number.
R="$(mk_repo)"; RES="$R/res.log"; ACC="$R/acc20"; : > "$ACC"
WTLOG="$R/wt.log"
git -C "$R" worktree add -q "$R/.claude/worktrees/wa" -b wa >"$WTLOG" 2>&1
git -C "$R" worktree add -q "$R/.claude/worktrees/wb" -b wb >>"$WTLOG" 2>&1
for W in wa wb; do ( cd "$R/.claude/worktrees/$W" && SPEC_RESERVE_FILE="$RES" SPEC_NEXT_NO_PR_SCAN=1 bash "$SN" reserve >> "$ACC" 2>"$R/err.$W" ) & done
wait
# When a claim goes missing, show why on lines run-all surfaces (it keeps only the FAIL lines and a tail).
if [ "$(grep -c . "$ACC" | tr -d ' ')" != 2 ]; then
  { echo "git log: $(git -C "$R" log --oneline 2>&1 | head -2 | tr '\n' ' ')"; echo "worktrees: $(git -C "$R" worktree list 2>&1 | tr '\n' ' ')"
    echo "wt.log: $(tr '\n' ' ' < "$WTLOG")"; for W in wa wb; do echo "reserve $W stderr: $(tr '\n' ' ' < "$R/err.$W" 2>&1)"; done
    echo "ledger: $(ls -la "$RES" 2>&1 | tr '\n' ' ')"; } | cut -c1-300 | while IFS= read -r l; do echo -e "  ${RED}FAIL${NC} T20 diag: $l"; done
fi
eq "T20 both worktrees got a number" "$(grep -c . "$ACC" | tr -d ' ')" "2"
eq "T20 the two numbers differ" "$(sort -u "$ACC" | grep -c . | tr -d ' ')" "2"
eq "T20 both claims carry the one repo key" "$(grep -c "repo=$(key "$R")\$" "$RES" | tr -d ' ')" "2"
N20M="$(cd "$R" && SPEC_RESERVE_FILE="$RES" SPEC_NEXT_NO_PR_SCAN=1 bash "$SN" next 2>/dev/null)"
eq "T20 the main checkout sees both worktree claims (008)" "$N20M" "008"

# ============================================================
echo "=== T21: two DIFFERENT repos sharing a folder name keep separate counters ==="
# ============================================================
P1="$(mktemp -d "${TMPDIR:-/tmp}/kit-spec-reserve-p1.XXXXXX")" || exit 1; P2="$(mktemp -d "${TMPDIR:-/tmp}/kit-spec-reserve-p2.XXXXXX")"
for P in "$P1" "$P2"; do
  mkdir -p "$P/same/docs/specs"; git -C "$P/same" init -q; git -C "$P/same" config user.email t@t.t; git -C "$P/same" config user.name t
  : > "$P/same/docs/specs/SPEC-005-x.md"; git -C "$P/same" add -A; git -C "$P/same" commit -qm init >/dev/null 2>&1
done
RES="$P1/shared.log"
(cd "$P1/same" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve >/dev/null 2>&1)   # 006 for repo 1
(cd "$P1/same" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve >/dev/null 2>&1)   # 007 for repo 1
N21="$(cd "$P2/same" && SPEC_RESERVE_FILE="$RES" bash "$SN" next 2>/dev/null)"
eq "T21 repo 2 ignores repo 1's claims despite the shared folder name (006)" "$N21" "006"
(cd "$P2/same" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve >/dev/null 2>&1)
eq "T21 repo 2's reserve leaves repo 1's live lines alone" "$(grep -c "repo=$(key "$P1/same")\$" "$RES" | tr -d ' ')" "2"

# ============================================================
echo "=== T22: a LEGACY folder-name line does not break parsing ==="
# ============================================================
R="$(mk_repo)"; RES="$R/res.log"
{ printf '%s | RESERVE | num=040 repo=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(basename "$R")"
  printf '1970-01-01T00:00:00Z | RESERVE | num=041 repo=%s\n' "$(basename "$R")"; } > "$RES"
N22="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" next 2>/dev/null; echo "rc=$?")"
expect "T22 next still works with legacy lines present" "rc=0" "$N22"
expect "T22 a live legacy line is not counted (006)" "^006" "$N22"
(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve >/dev/null 2>&1)
eq "T22 an expired legacy line is pruned" "$(count 'num=041' "$RES")" "0"
eq "T22 a live legacy line stays until its TTL" "$(count 'num=040' "$RES")" "1"

# ============================================================
echo "=== T23: an uncommitted spec in a SIBLING worktree reads as taken ==="
# ============================================================
R="$(mk_repo)"; RES="$R/res.log"
git -C "$R" worktree add -q "$R/.claude/worktrees/wa" -b wa >/dev/null 2>&1
git -C "$R" worktree add -q "$R/.claude/worktrees/wb" -b wb >/dev/null 2>&1
: > "$R/.claude/worktrees/wb/docs/specs/SPEC-009-x.md"     # written, never committed
N23="$(cd "$R/.claude/worktrees/wa" && SPEC_RESERVE_FILE="$RES" bash "$SN" next 2>/dev/null)"
eq "T23 next from worktree a sees worktree b's spec file (010)" "$N23" "010"
CHK23="$(cd "$R/.claude/worktrees/wa" && SPEC_RESERVE_FILE="$RES" bash "$SN" check 009 2>&1; echo "rc=$?")"
expect "T23 check 009 from worktree a says TAKEN" "rc=1" "$CHK23"

# ============================================================

# ============================================================
echo "=== T24: CDPATH must not hijack the bare 'cd' that computes the repo key (HIGH) ==="
# ============================================================
# A CDPATH entry holding a decoy .git makes a bare `cd "$_cd"` search CDPATH: it jumps into the
# decoy AND prints the found path to stdout. Command substitution captures that print alongside
# `pwd -P`, so REPO becomes two lines -- a key no ledger line's suffix match ever hits, so
# `_reservations()` never sees a repo's own prior claims and every `reserve` re-derives the SAME
# max+1, double-issuing a number.
R="$(mk_repo)"; RES="$R/res.log"
DECOY_PARENT="$(mktemp -d "${TMPDIR:-/tmp}/kit-spec-reserve-decoy.XXXXXX")" || exit 1
mkdir -p "$DECOY_PARENT/decoy/.git"
N24A="$(cd "$R" && CDPATH="$DECOY_PARENT/decoy" SPEC_RESERVE_FILE="$RES" bash "$SN" reserve 2>/dev/null)"
N24B="$(cd "$R" && CDPATH="$DECOY_PARENT/decoy" SPEC_RESERVE_FILE="$RES" bash "$SN" reserve 2>/dev/null)"
if [ "$N24A" != "$N24B" ]; then ok "T24 two reserves under CDPATH get distinct numbers ($N24A != $N24B)"; else bad "T24 two reserves under CDPATH double-issued the same number ($N24A == $N24B)"; fi
LEDGER_LINES="$(wc -l < "$RES" | tr -d ' ')"
RESERVE_LINES="$(count '| RESERVE |' "$RES")"
eq "T24 the ledger has exactly one physical line per RESERVE entry (no CDPATH-split key)" "$LEDGER_LINES" "$RESERVE_LINES"

# ============================================================
echo "=== T25: reserve on a fresh repo with zero specs mints 001 (empty scan must not abort) ==="
# ============================================================
# `_scan_numbers` ends in `grep -oE '[0-9]+'`, which exits 1 on empty input. Under pipefail that
# made `realized="$(_scan_numbers)"` in `_prune_reservations` fail, and `set -e` killed `reserve`
# after the ledger line was written: rc=1, no stdout. A repo with specs never hit it.
R="$(mktemp -d "${TMPDIR:-/tmp}/kit-spec-reserve-empty.XXXXXX")" || exit 1
git -C "$R" init -q; RES="$R/res.log"
N25A="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve 2>/dev/null; echo "rc=$?")"
eq "T25 first reserve on an empty repo prints 001 and exits 0" "$N25A" "$(printf '001\nrc=0')"
N25B="$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" reserve 2>/dev/null; echo "rc=$?")"
eq "T25 second reserve sees the first claim and prints 002" "$N25B" "$(printf '002\nrc=0')"
eq "T25 next on the empty repo reads the ledger (003)" "$(cd "$R" && SPEC_RESERVE_FILE="$RES" bash "$SN" next 2>/dev/null)" "003"
eq "T25 the lock is released after the empty-repo reserve" "$(lock_state "$RES.lock")" "free"

echo ""
echo "=== Results ==="
echo -e "Passed: ${GREEN}$PASS${NC} / $TOTAL"
if [ "$FAIL" -gt 0 ]; then echo -e "${RED}$FAIL assertions failed.${NC}"; exit 1; fi
echo -e "${GREEN}spec-reserve green.${NC}"
