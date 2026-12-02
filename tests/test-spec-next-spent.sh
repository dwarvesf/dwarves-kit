#!/usr/bin/env bash
# test-spec-next-spent.sh -- realized spec reservations stay spent permanently
# and reserve serializes via kernel flock (lib/goal/goal-lock.sh), not mkdir.
# Run: bash tests/test-spec-next-spent.sh (also /bin/bash tests/test-spec-next-spent.sh).
set -uo pipefail

KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SN="$KIT_DIR/lib/spec/spec-next.sh"
LOCK_LIB="$KIT_DIR/lib/goal/goal-lock.sh"
RUN_BASH="${BASH:-bash}"
PERL_BIN="$(command -v perl || true)"
REAL_MKDIR="$(command -v mkdir)"

SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/kit-spec-spent.XXXXXX")" || exit 1
MAIN_PID="$$"
BG_PIDS=()
cleanup() {
  [ "$(sh -c 'echo $PPID')" = "$MAIN_PID" ] || return 0
  local p
  for p in "${BG_PIDS[@]+"${BG_PIDS[@]}"}"; do
    kill -9 "$p" 2>/dev/null || true
    wait "$p" 2>/dev/null || true
  done
  chmod -R u+w "$SANDBOX" 2>/dev/null || true
  rm -rf "$SANDBOX"
}
trap cleanup EXIT

export HOME="$SANDBOX/home"
export XDG_CONFIG_HOME="$SANDBOX/config"
export XDG_STATE_HOME="$SANDBOX/state"
export XDG_CACHE_HOME="$SANDBOX/cache"
export XDG_DATA_HOME="$SANDBOX/data"
export GIT_CONFIG_GLOBAL="$SANDBOX/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
export CHROME="/nonexistent"
export KIT_CONFIG_OPERATOR="$SANDBOX/operator"
export SPEC_NEXT_NO_PR_SCAN=1
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$KIT_CONFIG_OPERATOR"
git config --global user.name "Test User"
git config --global user.email "test@example.com"
git config --global init.defaultBranch main

GREEN='\033[0;32m'; RED='\033[0;31m'; NC='\033[0m'
PASS=0; FAIL=0; TOTAL=0
ok()  { TOTAL=$((TOTAL+1)); PASS=$((PASS+1)); echo -e "  ${GREEN}PASS${NC} $1"; }
bad() { TOTAL=$((TOTAL+1)); FAIL=$((FAIL+1)); echo -e "  ${RED}FAIL${NC} $1"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (want '$3' got '$2')"; fi; }
expect() {
  if { trap '' PIPE; printf '%s' "$3" 2>/dev/null || :; } | grep -q "$2"; then ok "$1"; else bad "$1 (missing '$2' in: $3)"; fi
}
count() { local c; c="$(grep -c "$1" "$2" 2>/dev/null)"; printf '%s' "${c:-0}"; }

# Check whether $1 (a lock path) is unheld: no directory and a non-blocking flock succeeds.
lock_state() {
  local lf="$1"
  [ -d "$lf" ] && { echo "held-dir"; return 0; }
  [ -e "$lf" ] || { echo "free"; return 0; }
  if (
    # shellcheck source=lib/goal/goal-lock.sh
    source "$LOCK_LIB"
    GOAL_LOCK_TIMEOUT=0 goal_lock "$lf" 2>/dev/null
  ); then
    echo "free"
  else
    echo "held"
  fi
}

# Hold an exclusive kernel flock directly via perl on $1; touch $2 when locked.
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

mkdir -p "$SANDBOX/repos"
mk_repo() {
  local seed="${1:-005}" name="${2:-}" r
  if [ -n "$name" ]; then
    r="$SANDBOX/repos/$name"
    mkdir -p "$r/docs/specs"
  else
    r="$(mktemp -d "$SANDBOX/repos/r.XXXXXX")" || exit 1
    mkdir -p "$r/docs/specs"
  fi
  git -C "$r" init -q
  : > "$r/docs/specs/SPEC-${seed}-init.md"
  git -C "$r" add -A
  git -C "$r" commit -qm "init" >/dev/null 2>&1
  printf '%s\n' "$r"
}

key() { (cd "$1" && pwd -P); }
sn_run() {
  local repo="$1" res="$2"; shift 2
  (cd "$repo" && SPEC_RESERVE_FILE="$res" "$RUN_BASH" "$SN" "$@")
}

# Run a command with a wall-clock cap in seconds, writing stdout to $2.
# Sets ELAPSED and TIMED_OUT=1 if killed.
run_timed() {
  local limit="$1" out="$2"; shift 2
  local t0 pid ticks=0
  TIMED_OUT=0
  t0="$(date -u +%s)"
  "$@" > "$out" 2>/dev/null &
  pid="$!"
  while [ "$ticks" -lt $((limit * 10)) ]; do
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    sleep 0.1
    ticks=$((ticks + 1))
  done
  if kill -0 "$pid" 2>/dev/null; then
    TIMED_OUT=1
    kill "$pid" 2>/dev/null || true
    sleep 0.1
    kill -9 "$pid" 2>/dev/null || true
  fi
  wait "$pid" 2>/dev/null || true
  ELAPSED=$(( $(date -u +%s) - t0 ))
}

# ============================================================
echo "=== T1: realized file deleted -- number stays spent ==="
# ============================================================
R="$(mk_repo 005)"; RES="$SANDBOX/t1.log"
N1="$(sn_run "$R" "$RES" reserve 2>/dev/null)"
eq "T1 first reserve is 006" "$N1" "006"
: > "$R/docs/specs/SPEC-006-temp.md"
N2="$(sn_run "$R" "$RES" reserve 2>/dev/null)"
eq "T1 second reserve prunes 006 and returns 007" "$N2" "007"
rm -f "$R/docs/specs/SPEC-006-temp.md"
CHK1="$(sn_run "$R" "$RES" check 006 2>&1; echo "rc=$?")"
expect "T1 check 006 stays TAKEN after file deletion" "TAKEN" "$CHK1"
expect "T1 check 006 exits 1 after file deletion" "rc=1" "$CHK1"
eq "T1 ledger holds no RESERVE line for 006" "$(count '| RESERVE |.*num=006' "$RES")" "0"
NON_RES="$(grep -v '| RESERVE |' "$RES" | grep -c "repo=$(key "$R")$" || true)"
eq "T1 ledger holds one permanent non-RESERVE record for this repo" "$NON_RES" "1"
# Let the unrealized 007 reservation expire while keeping the spent record intact.
sleep 2
NEXT1="$(cd "$R" && SPEC_RESERVE_TTL=1 SPEC_RESERVE_FILE="$RES" "$RUN_BASH" "$SN" next 2>/dev/null)"
eq "T1 next does not reissue deleted 006 after 007 expires" "$NEXT1" "007"
CHK1B="$(cd "$R" && SPEC_RESERVE_TTL=1 SPEC_RESERVE_FILE="$RES" "$RUN_BASH" "$SN" check 006 2>&1; echo "rc=$?")"
expect "T1 check 006 stays TAKEN past TTL" "rc=1" "$CHK1B"
CHK1C="$(cd "$R" && SPEC_RESERVE_TTL=1 SPEC_RESERVE_FILE="$RES" "$RUN_BASH" "$SN" check 007 2>&1; echo "rc=$?")"
expect "T1 expired unrealized 007 is free again" "rc=0" "$CHK1C"

# ============================================================
echo "=== T2: realized branch deleted -- number stays spent ==="
# ============================================================
R="$(mk_repo 005)"; RES="$SANDBOX/t2.log"
N1="$(sn_run "$R" "$RES" reserve 2>/dev/null)"
eq "T2 first reserve is 006" "$N1" "006"
git -C "$R" branch "feat/SPEC-006-gone" >/dev/null 2>&1
N2="$(sn_run "$R" "$RES" reserve 2>/dev/null)"
eq "T2 second reserve prunes 006 and returns 007" "$N2" "007"
git -C "$R" branch -D "feat/SPEC-006-gone" >/dev/null 2>&1
CHK2="$(sn_run "$R" "$RES" check 006 2>&1; echo "rc=$?")"
expect "T2 check 006 stays TAKEN after branch deletion" "TAKEN" "$CHK2"
expect "T2 check 006 exits 1 after branch deletion" "rc=1" "$CHK2"
sleep 2
NEXT2="$(cd "$R" && SPEC_RESERVE_TTL=1 SPEC_RESERVE_FILE="$RES" "$RUN_BASH" "$SN" next 2>/dev/null)"
eq "T2 next does not reissue deleted-branch 006 after 007 expires" "$NEXT2" "007"

# ============================================================
echo "=== T3: expired unrealized dropped; ancient spent stays taken ==="
# ============================================================
R="$(mk_repo 005)"; RES="$SANDBOX/t3.log"
sn_run "$R" "$RES" reserve >/dev/null 2>&1
: > "$R/docs/specs/SPEC-006-old.md"
sn_run "$R" "$RES" reserve >/dev/null 2>&1
rm -f "$R/docs/specs/SPEC-006-old.md"
sed 's/^[0-9T:-]*Z/1970-01-01T00:00:00Z/' "$RES" > "$RES.aged"
mv "$RES.aged" "$RES"
printf '1970-01-01T00:00:00Z | RESERVE | num=009 repo=%s\n' "$(key "$R")" >> "$RES"
NEXT3="$(sn_run "$R" "$RES" next 2>/dev/null)"
eq "T3 ancient spent 006 still counts while expired 007 and 009 do not" "$NEXT3" "007"
CHK3A="$(sn_run "$R" "$RES" check 006 2>&1; echo "rc=$?")"
expect "T3 ancient spent 006 is TAKEN" "rc=1" "$CHK3A"
CHK3B="$(sn_run "$R" "$RES" check 009 2>&1; echo "rc=$?")"
expect "T3 expired unrealized 009 is free" "rc=0" "$CHK3B"
N3="$(sn_run "$R" "$RES" reserve 2>/dev/null)"
eq "T3 reserve after expiry hands out 007" "$N3" "007"
eq "T3 expired unrealized 009 was pruned" "$(count 'num=009' "$RES")" "0"

# ============================================================
echo "=== T4: repo isolation and prefix-sharing repos ==="
# ============================================================
RA="$(mk_repo 005 t4/app)"; RB="$(mk_repo 005 t4/app-extra)"; RES="$SANDBOX/t4.log"
sn_run "$RA" "$RES" reserve >/dev/null 2>&1
: > "$RA/docs/specs/SPEC-006-a.md"
sn_run "$RA" "$RES" reserve >/dev/null 2>&1
rm -f "$RA/docs/specs/SPEC-006-a.md"
CHK4B="$(sn_run "$RB" "$RES" check 006 2>&1; echo "rc=$?")"
expect "T4 repo app-extra sees 006 as free" "rc=0" "$CHK4B"
NEXT4B="$(sn_run "$RB" "$RES" next 2>/dev/null)"
eq "T4 repo app-extra next is 006" "$NEXT4B" "006"
: > "$RB/docs/specs/SPEC-007-b.md"
sn_run "$RB" "$RES" reserve >/dev/null 2>&1
: > "$RB/docs/specs/SPEC-008-b.md"
sn_run "$RB" "$RES" reserve >/dev/null 2>&1
rm -f "$RB/docs/specs/SPEC-008-b.md"
CHK4A="$(sn_run "$RA" "$RES" check 008 2>&1; echo "rc=$?")"
expect "T4 prefix repo app ignores app-extra spent 008" "rc=0" "$CHK4A"
CHK4B2="$(sn_run "$RB" "$RES" check 008 2>&1; echo "rc=$?")"
expect "T4 repo app-extra keeps its own spent 008" "rc=1" "$CHK4B2"
sn_run "$RA" "$RES" reserve >/dev/null 2>&1
CHK4B3="$(sn_run "$RB" "$RES" check 008 2>&1; echo "rc=$?")"
expect "T4 repo A reserve preserves repo B spent 008" "rc=1" "$CHK4B3"

# ============================================================
echo "=== T5: numbers sharing a prefix do not touch each other ==="
# ============================================================
R="$(mk_repo 009)"; RES="$SANDBOX/t5a.log"
N5A="$(sn_run "$R" "$RES" reserve 2>/dev/null)"
eq "T5a reserve is 010" "$N5A" "010"
: > "$R/docs/specs/SPEC-010-p.md"
sn_run "$R" "$RES" reserve >/dev/null 2>&1
rm -f "$R/docs/specs/SPEC-010-p.md"
CHK5A1="$(sn_run "$R" "$RES" check 010 2>&1; echo "rc=$?")"
CHK5A2="$(sn_run "$R" "$RES" check 100 2>&1; echo "rc=$?")"
CHK5A3="$(sn_run "$R" "$RES" check 0100 2>&1; echo "rc=$?")"
expect "T5a spent 010 is TAKEN" "rc=1" "$CHK5A1"
expect "T5a 100 is still free when 010 is spent" "rc=0" "$CHK5A2"
expect "T5a 0100 is still free when 010 is spent" "rc=0" "$CHK5A3"

R2="$(mk_repo 099)"; RES2="$SANDBOX/t5b.log"
N5B="$(sn_run "$R2" "$RES2" reserve 2>/dev/null)"
eq "T5b reserve is 100" "$N5B" "100"
: > "$R2/docs/specs/SPEC-100-p.md"
sn_run "$R2" "$RES2" reserve >/dev/null 2>&1
rm -f "$R2/docs/specs/SPEC-100-p.md"
CHK5B1="$(sn_run "$R2" "$RES2" check 100 2>&1; echo "rc=$?")"
CHK5B2="$(sn_run "$R2" "$RES2" check 010 2>&1; echo "rc=$?")"
CHK5B3="$(sn_run "$R2" "$RES2" check 1000 2>&1; echo "rc=$?")"
expect "T5b spent 100 is TAKEN" "rc=1" "$CHK5B1"
expect "T5b 010 is still free when 100 is spent" "rc=0" "$CHK5B2"
expect "T5b 1000 is still free when 100 is spent" "rc=0" "$CHK5B3"

R3="$(mk_repo 099)"; RES3="$SANDBOX/t5c.log"
sn_run "$R3" "$RES3" reserve >/dev/null 2>&1
: > "$R3/docs/specs/SPEC-1000-p.md"
sn_run "$R3" "$RES3" reserve >/dev/null 2>&1
eq "T5c live RESERVE 100 is not falsely promoted by SPEC-1000" "$(count '| RESERVE |.*num=100 ' "$RES3")" "1"

# ============================================================
echo "=== T6: existing check messages stay unchanged ==="
# ============================================================
R="$(mk_repo 005)"; RES="$SANDBOX/t6.log"
MSG6A="$(sn_run "$R" "$RES" check 005 2>&1 | grep -v '^spec-next: open PR heads not scanned')"
eq "T6 empty-ledger TAKEN message unchanged" "$MSG6A" "SPEC-005 is TAKEN (seen in specs/, a branch, or a recent commit subject)"
MSG6F="$(sn_run "$R" "$RES" check 999 2>&1 | grep -v '^spec-next: open PR heads not scanned')"
eq "T6 free message unchanged" "$MSG6F" "SPEC-999 is free"
sn_run "$R" "$RES" reserve >/dev/null 2>&1
MSG6B="$(sn_run "$R" "$RES" check 006 2>&1 | grep -v '^spec-next: open PR heads not scanned')"
eq "T6 live-reservation TAKEN message unchanged" "$MSG6B" "SPEC-006 is TAKEN (seen in specs/, a branch, a recent commit subject, or a live reservation)"

# ============================================================
echo "=== T7: ledger written by the old code ==="
# ============================================================
R="$(mk_repo 005)"; RES="$SANDBOX/t7.log"
NOW_ISO="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
: > "$R/docs/specs/SPEC-006-oldcode.md"
{
  printf '%s | RESERVE | num=006 repo=%s\n' "$NOW_ISO" "$(key "$R")"
  printf '%s | RESERVE | num=008 repo=%s\n' "$NOW_ISO" "$(key "$R")"
  printf '1970-01-01T00:00:00Z | RESERVE | num=009 repo=%s\n' "$(key "$R")"
} > "$RES"
N7="$(sn_run "$R" "$RES" reserve 2>/dev/null)"
eq "T7 reserve on old-code ledger returns 009" "$N7" "009"
rm -f "$R/docs/specs/SPEC-006-oldcode.md"
CHK7A="$(sn_run "$R" "$RES" check 006 2>&1; echo "rc=$?")"
CHK7B="$(sn_run "$R" "$RES" check 008 2>&1; echo "rc=$?")"
expect "T7 realized old-code 006 stays TAKEN after deletion" "rc=1" "$CHK7A"
expect "T7 live old-code 008 stays TAKEN" "rc=1" "$CHK7B"
eq "T7 expired old-code 009 line dropped" "$(count '1970-01-01' "$RES")" "0"

# ============================================================
echo "=== T8: read-only ledger ==="
# ============================================================
R="$(mk_repo 005)"; RO_DIR="$SANDBOX/t8-ro"; mkdir -p "$RO_DIR"; RES="$RO_DIR/res.log"
sn_run "$R" "$RES" reserve >/dev/null 2>&1
: > "$R/docs/specs/SPEC-006-ro.md"
sn_run "$R" "$RES" reserve >/dev/null 2>&1
rm -f "$R/docs/specs/SPEC-006-ro.md"
sleep 2
chmod 444 "$RES"
BEFORE_RO="$(cksum < "$RES")"
CHK8="$(cd "$R" && SPEC_RESERVE_TTL=1 SPEC_RESERVE_FILE="$RES" "$RUN_BASH" "$SN" check 006 2>&1; echo "rc=$?")"
NEXT8="$(cd "$R" && SPEC_RESERVE_TTL=1 SPEC_RESERVE_FILE="$RES" "$RUN_BASH" "$SN" next 2>/dev/null; echo "rc=$?")"
expect "T8 check reads spent 006 from read-only ledger" "rc=1" "$CHK8"
eq "T8 next reads spent 006 from read-only ledger" "$NEXT8" "$(printf '007\nrc=0')"
RES8="$(cd "$R" && GOAL_LOCK_TIMEOUT=2 SPEC_RESERVE_FILE="$RES" "$RUN_BASH" "$SN" reserve 2>/dev/null; echo "rc=$?")"
expect "T8 reserve on read-only ledger fails cleanly" "rc=1" "$RES8"
eq "T8 read-only ledger untouched after failed reserve" "$(cksum < "$RES")" "$BEFORE_RO"
eq "T8 lock released after failed read-only reserve" "$(lock_state "$RES.lock")" "free"
chmod 555 "$RO_DIR"
CHK8D="$(cd "$R" && SPEC_RESERVE_TTL=1 SPEC_RESERVE_FILE="$RES" "$RUN_BASH" "$SN" check 006 2>&1; echo "rc=$?")"
expect "T8 check works when ledger dir is read-only" "rc=1" "$CHK8D"
chmod 755 "$RO_DIR"; chmod 644 "$RES"

# ============================================================
echo "=== T9: 20 parallel reservations (all distinct, skips spent) ==="
# ============================================================
R="$(mk_repo 005)"; RES="$SANDBOX/t9.log"; ACC="$SANDBOX/t9.acc"; : > "$ACC"
sn_run "$R" "$RES" reserve >/dev/null 2>&1
: > "$R/docs/specs/SPEC-006-par.md"
sn_run "$R" "$RES" reserve >/dev/null 2>&1
rm -f "$R/docs/specs/SPEC-006-par.md"
sed 's/^[0-9T:-]*Z | RESERVE |/1970-01-01T00:00:00Z | RESERVE |/' "$RES" > "$RES.tmp"
mv "$RES.tmp" "$RES"
PIDS=()
for i in $(seq 1 20); do
  (cd "$R" && exec env SPEC_RESERVE_FILE="$RES" GOAL_LOCK_TIMEOUT=30 "$RUN_BASH" "$SN" reserve) >> "$ACC" 2>"$SANDBOX/t9.err.$i" &
  PIDS+=("$!")
done
T9_TIMED_OUT=0
T9_DEADLINE=$(( $(date -u +%s) + 90 ))
while :; do
  ALIVE=0
  for p in "${PIDS[@]}"; do
    if kill -0 "$p" 2>/dev/null; then ALIVE=1; break; fi
  done
  [ "$ALIVE" -eq 0 ] && break
  if [ "$(date -u +%s)" -ge "$T9_DEADLINE" ]; then T9_TIMED_OUT=1; break; fi
  sleep 0.2
done
if [ "$T9_TIMED_OUT" -eq 1 ]; then
  for p in "${PIDS[@]}"; do
    kill -9 "$p" 2>/dev/null || true
  done
fi
for p in "${PIDS[@]}"; do
  wait "$p" 2>/dev/null || true
done
T9_TOTAL="$(grep -c . "$ACC" | tr -d ' ')"
T9_DISTINCT="$(sort -u "$ACC" | grep -c . | tr -d ' ')"
T9_REUSED="$(grep -cx '006' "$ACC" 2>/dev/null || true)"
T9_LOCK="$(lock_state "$RES.lock")"
if [ "$T9_TOTAL" != "20" ] || [ "$T9_LOCK" != "free" ]; then
  T9_ERR="$(grep -h . "$SANDBOX"/t9.err.* 2>/dev/null | grep -v '^spec-next: open PR heads not scanned' | head -5 | tr '\n' ' ' || true)"
  echo -e "  ${RED}FAIL${NC} T9 diag: timed_out=$T9_TIMED_OUT lock=$T9_LOCK err=${T9_ERR:-none}"
fi
eq "T9 20 parallel reservations emitted 20 numbers" "$T9_TOTAL" "20"
eq "T9 all 20 numbers are distinct" "$T9_DISTINCT" "20"
eq "T9 spent 006 was never reissued to any racer" "${T9_REUSED:-0}" "0"
eq "T9 lock released after parallel wave" "$T9_LOCK" "free"

# ============================================================
echo "=== T10: ledger line count after 50 rounds (no growth beyond 1 per number) ==="
# ============================================================
R="$(mk_repo 005)"; RES="$SANDBOX/t10.log"
for _ in $(seq 1 50); do
  N10="$(sn_run "$R" "$RES" reserve 2>/dev/null)"
  : > "$R/docs/specs/SPEC-${N10}-r.md"
done
N10_FINAL="$(sn_run "$R" "$RES" reserve 2>/dev/null)"
LINES10="$(wc -l < "$RES" | tr -d ' ')"
eq "T10 51st reserve is 056" "$N10_FINAL" "056"
eq "T10 ledger has exactly 51 lines (50 spent + 1 live)" "$LINES10" "51"
for _ in $(seq 1 5); do
  sn_run "$R" "$RES" reserve >/dev/null 2>&1
done
LINES10B="$(wc -l < "$RES" | tr -d ' ')"
eq "T10 5 extra reserves add only 5 live lines (56 total)" "$LINES10B" "56"
DUP10="$(grep -v '| RESERVE |' "$RES" | sort | uniq -d | wc -l | tr -d ' ')"
eq "T10 zero duplicate permanent lines" "$DUP10" "0"

# ============================================================
echo "=== T11: foreign expired line kept while dir exists; own expired realized promoted ==="
# ============================================================
RA="$(mk_repo 005 t11/a)"; RB="$(mk_repo 005 t11/b)"; RC_REPO="$(mk_repo 005 t11/c)"
RES="$SANDBOX/t11.log"
KEY_A="$(key "$RA")"; KEY_B="$(key "$RB")"; KEY_C="$(key "$RC_REPO")"
rm -rf "$RC_REPO"
{
  printf '1970-01-01T00:00:00Z | RESERVE | num=006 repo=%s\n' "$KEY_B"
  printf '1970-01-01T00:00:00Z | RESERVE | num=007 repo=%s\n' "$KEY_C"
  printf '1970-01-01T00:00:00Z | RESERVE | num=008 repo=%s\n' "$KEY_A"
} > "$RES"
: > "$RA/docs/specs/SPEC-008-a.md"
N11A="$(sn_run "$RA" "$RES" reserve 2>/dev/null)"
eq "T11 repo A reserve succeeds after own realized expired 008" "$N11A" "009"
eq "T11 foreign expired line for existing dir B is preserved" "$(count "num=006 repo=${KEY_B}$" "$RES")" "1"
eq "T11 foreign expired line for deleted dir C is pruned" "$(count "num=007 repo=${KEY_C}$" "$RES")" "0"
rm -f "$RA/docs/specs/SPEC-008-a.md"
CHK11A="$(sn_run "$RA" "$RES" check 008 2>&1; echo "rc=$?")"
expect "T11 own expired realized 008 stays TAKEN after file deletion" "rc=1" "$CHK11A"
eq "T11 own expired realized 008 promoted to SPENT" "$(count "| SPENT | spec=008 repo=${KEY_A}$" "$RES")" "1"
: > "$RB/docs/specs/SPEC-006-b.md"
N11B="$(sn_run "$RB" "$RES" reserve 2>/dev/null)"
eq "T11 repo B reserve advances past realized 006" "$N11B" "007"
rm -f "$RB/docs/specs/SPEC-006-b.md"
CHK11B="$(sn_run "$RB" "$RES" check 006 2>&1; echo "rc=$?")"
expect "T11 repo B preserved expired claim became permanent SPENT" "rc=1" "$CHK11B"

# ============================================================
echo "=== T12: promotion dedupe (anchored) and 5,000 SPENT scale + 4 concurrent workers ==="
# ============================================================
RA="$(mk_repo 005 t12/app)"; RB="$(mk_repo 005 t12/app-extra)"; RES="$SANDBOX/t12a.log"
KEY_A="$(key "$RA")"; KEY_B="$(key "$RB")"
NOW_ISO="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
{
  printf '%s | SPENT | spec=006 repo=%s\n' "$NOW_ISO" "$KEY_A"
  printf '%s | RESERVE | num=006 repo=%s\n' "$NOW_ISO" "$KEY_A"
  printf '%s | RESERVE | num=007 repo=%s\n' "$NOW_ISO" "$KEY_A"
  printf '%s | RESERVE | num=007 repo=%s\n' "$NOW_ISO" "$KEY_A"
  printf '%s | SPENT | spec=008 repo=%s\n' "$NOW_ISO" "$KEY_B"
  printf '%s | RESERVE | num=008 repo=%s\n' "$NOW_ISO" "$KEY_A"
} > "$RES"
: > "$RA/docs/specs/SPEC-006-dup.md"
: > "$RA/docs/specs/SPEC-007-dup.md"
: > "$RA/docs/specs/SPEC-008-prefix.md"
N12A="$(sn_run "$RA" "$RES" reserve 2>/dev/null)"
eq "T12a reserve advances to 009" "$N12A" "009"
eq "T12a existing SPENT 006 not duplicated on promotion" "$(count "| SPENT | spec=006 repo=${KEY_A}$" "$RES")" "1"
eq "T12a duplicate RESERVE 007 promoted once" "$(count "| SPENT | spec=007 repo=${KEY_A}$" "$RES")" "1"
eq "T12a sibling app-extra SPENT 008 does not block app SPENT 008 (anchored)" "$(count "| SPENT | spec=008 repo=${KEY_A}$" "$RES")" "1"
eq "T12a sibling app-extra SPENT 008 stays intact" "$(count "| SPENT | spec=008 repo=${KEY_B}$" "$RES")" "1"

R5K="$(mk_repo 005 t12/scale)"; RES5K="$SANDBOX/t12-5k.log"
KEY5K="$(key "$R5K")"
awk -v r="$KEY5K" 'BEGIN{for(i=1;i<=5000;i++) printf "2026-01-01T00:00:00Z | SPENT | spec=%03d repo=%s\n", i, r}' > "$RES5K"
OUT5K="$SANDBOX/t12-5k.out"
run_timed 16 "$OUT5K" env SPEC_RESERVE_FILE="$RES5K" "$RUN_BASH" -c 'cd "$1" && exec "$2" "$3" reserve' _ "$R5K" "$RUN_BASH" "$SN"
N5K="$(cat "$OUT5K" 2>/dev/null)"
if [ "$TIMED_OUT" -eq 0 ] && [ "$ELAPSED" -le 15 ]; then
  ok "T12b single reserve with 5,000 SPENT completed in ${ELAPSED}s (<= 15s)"
else
  bad "T12b single reserve with 5,000 SPENT too slow or timed out (${ELAPSED}s, timed_out=$TIMED_OUT)"
fi
eq "T12b single reserve with 5,000 SPENT returns 5001" "$N5K" "5001"

ACC5K="$SANDBOX/t12-5k.acc"; : > "$ACC5K"
PIDS=()
for _ in 1 2 3 4; do
  (cd "$R5K" && exec env SPEC_RESERVE_FILE="$RES5K" "$RUN_BASH" "$SN" reserve) >> "$ACC5K" 2>/dev/null &
  PIDS+=("$!")
done
T12_DEADLINE=$(( $(date -u +%s) + 60 ))
while :; do
  ALIVE=0
  for p in "${PIDS[@]}"; do
    if kill -0 "$p" 2>/dev/null; then ALIVE=1; break; fi
  done
  [ "$ALIVE" -eq 0 ] && break
  if [ "$(date -u +%s)" -ge "$T12_DEADLINE" ]; then
    for p in "${PIDS[@]}"; do kill -9 "$p" 2>/dev/null || true; done
    break
  fi
  sleep 0.2
done
for p in "${PIDS[@]}"; do wait "$p" 2>/dev/null || true; done
T12_TOTAL="$(grep -c . "$ACC5K" 2>/dev/null | tr -d ' ')"
T12_DISTINCT="$(sort -u "$ACC5K" 2>/dev/null | grep -c . | tr -d ' ')"
eq "T12b 4 concurrent workers on 5,000 SPENT all got a number" "${T12_TOTAL:-0}" "4"
eq "T12b 4 concurrent numbers are all distinct" "${T12_DISTINCT:-0}" "4"
eq "T12b lock released after 4 workers" "$(lock_state "$RES5K.lock")" "free"

# ============================================================
echo "=== T13: check 50 times against 5,000 numbers (no broken-pipe false free) ==="
# ============================================================
T13_TAKEN=0
for _ in $(seq 1 50); do
  CHK13="$(sn_run "$R5K" "$RES5K" check 001 2>&1; echo "rc=$?")"
  case "$CHK13" in *TAKEN*rc=1*) T13_TAKEN=$((T13_TAKEN + 1)) ;; esac
done
eq "T13 check 001 is TAKEN all 50 times with 5,000 numbers" "$T13_TAKEN" "50"
CHK13_END="$(sn_run "$R5K" "$RES5K" check 5000 2>&1; echo "rc=$?")"
expect "T13 check 5000 is TAKEN" "rc=1" "$CHK13_END"
CHK13_FREE="$(sn_run "$R5K" "$RES5K" check 9999 2>&1; echo "rc=$?")"
expect "T13 check 9999 is free" "rc=0" "$CHK13_FREE"

# ============================================================
echo "=== T14: recovery guidance for a burnt spent number ==="
# ============================================================
R="$(mk_repo 005 t14)"; RES="$SANDBOX/t14.log"; KEY14="$(key "$R")"
sn_run "$R" "$RES" reserve >/dev/null 2>&1
: > "$R/docs/specs/SPEC-006-burnt.md"
sn_run "$R" "$RES" reserve >/dev/null 2>&1
rm -f "$R/docs/specs/SPEC-006-burnt.md"
HDR14="$(sed -n '1,25p' "$SN")"
expect "T14 usage header names SPENT reclaim line" "| SPENT |" "$HDR14"
expect "T14 usage header names spec-reservations.log" "spec-reservations.log" "$HDR14"
MSG14="$(sn_run "$R" "$RES" check 006 2>&1 | grep -v '^spec-next: open PR heads not scanned')"
expect "T14 check spent message names the exact SPENT line to delete" "| SPENT | spec=006 repo=${KEY14}" "$MSG14"
expect "T14 check spent message names the ledger file path" "$RES" "$MSG14"
grep -Fv "| SPENT | spec=006 repo=${KEY14}" "$RES" > "$RES.reclaimed"
mv "$RES.reclaimed" "$RES"
CHK14_AFTER="$(sn_run "$R" "$RES" check 006 2>&1; echo "rc=$?")"
expect "T14 deleting the named SPENT line frees 006" "rc=0" "$CHK14_AFTER"
MEGA14="$(sed -n '535,552p' "$KIT_DIR/commands/mega.md")"
expect "T14 commands/mega.md documents permanent SPENT behavior" "SPENT" "$MEGA14"
expect "T14 commands/mega.md states SPENT happens when seen by a later reserve" "seen by a later" "$MEGA14"
expect "T14 commands/mega.md documents reclaiming from spec-reservations.log" "spec-reservations.log" "$MEGA14"

# ============================================================
echo "=== T15: unterminated last ledger line (read loops and append newline) ==="
# ============================================================
R="$(mk_repo 005 t15a)"; RES="$SANDBOX/t15a.log"; KEY15A="$(key "$R")"
printf '2026-01-01T00:00:00Z | SPENT | spec=006 repo=%s' "$KEY15A" > "$RES"
CHK15A="$(sn_run "$R" "$RES" check 006 2>&1; echo "rc=$?")"
expect "T15a check sees unterminated trailing SPENT 006" "rc=1" "$CHK15A"
NEXT15A="$(sn_run "$R" "$RES" next 2>/dev/null)"
eq "T15a next sees unterminated trailing SPENT 006" "$NEXT15A" "007"
N15A="$(sn_run "$R" "$RES" reserve 2>/dev/null)"
eq "T15a reserve after unterminated SPENT returns 007" "$N15A" "007"
eq "T15a ledger has 2 separate lines after append" "$(wc -l < "$RES" | tr -d ' ')" "2"
eq "T15a prior SPENT 006 line stays intact on its own line" "$(count "| SPENT | spec=006 repo=${KEY15A}$" "$RES")" "1"
eq "T15a new RESERVE 007 starts on its own line" "$(count "| RESERVE | num=007 repo=${KEY15A}$" "$RES")" "1"
CHK15A2="$(sn_run "$R" "$RES" check 006 2>&1; echo "rc=$?")"
expect "T15a SPENT 006 still TAKEN after reserve" "rc=1" "$CHK15A2"

R2="$(mk_repo 005 t15b)"; RES2="$SANDBOX/t15b.log"; KEY15B="$(key "$R2")"
NOW_ISO="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '%s | RESERVE | num=006 repo=%s' "$NOW_ISO" "$KEY15B" > "$RES2"
CHK15B="$(sn_run "$R2" "$RES2" check 006 2>&1; echo "rc=$?")"
expect "T15b check sees unterminated trailing live RESERVE 006" "rc=1" "$CHK15B"
NEXT15B="$(sn_run "$R2" "$RES2" next 2>/dev/null)"
eq "T15b next sees unterminated trailing live RESERVE 006" "$NEXT15B" "007"
: > "$R2/docs/specs/SPEC-006-unterm.md"
N15B="$(sn_run "$R2" "$RES2" reserve 2>/dev/null)"
eq "T15b reserve promotes unterminated realized 006 and returns 007" "$N15B" "007"
rm -f "$R2/docs/specs/SPEC-006-unterm.md"
CHK15B2="$(sn_run "$R2" "$RES2" check 006 2>&1; echo "rc=$?")"
expect "T15b promoted 006 from unterminated line stays TAKEN" "rc=1" "$CHK15B2"
eq "T15b ledger has 2 clean lines after promotion and append" "$(wc -l < "$RES2" | tr -d ' ')" "2"

# ============================================================
echo "=== T16: T20 worktree reserves under uutils mkdir EEXIST exit 0 (5 rounds) ==="
# ============================================================
# Matches Ubuntu 26.04 uutils coreutils 0.10.0 (uutils/coreutils#16344): racing non-recursive
# mkdir exits 0 on EEXIST after stat sees ENOENT. With kernel flock (goal-lock.sh), mkdir is
# never used as a lock, so concurrent worktrees serialize cleanly with zero retries or timeouts.
UUTILS_BIN="$SANDBOX/uutils-bin"; mkdir -p "$UUTILS_BIN"
cat > "$UUTILS_BIN/mkdir" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "-p" ]; then
  exec "$REAL_MKDIR" "\$@"
fi
p="\${1:-}"
if [ -e "\$p" ]; then
  exec "$REAL_MKDIR" "\$@"
fi
sleep 0.05
if "$REAL_MKDIR" "\$@" 2>/dev/null; then
  exit 0
fi
[ -d "\$p" ] && exit 0
exit 1
EOF
chmod +x "$UUTILS_BIN/mkdir"

R16="$(mk_repo 005 t16)"
for W in wa wb wc wd; do
  git -C "$R16" worktree add -q "$R16/.claude/worktrees/$W" -b "$W" >/dev/null 2>&1
done
T16_OK=0
for round in 1 2 3 4 5; do
  RES16="$SANDBOX/t16-r${round}.log"; ACC16="$SANDBOX/t16-r${round}.acc"; : > "$ACC16"
  PIDS=()
  for W in wa wb wc wd; do
    (cd "$R16/.claude/worktrees/$W" && exec env PATH="$UUTILS_BIN:$PATH" SPEC_RESERVE_MAX_TRIES=20 GOAL_LOCK_TIMEOUT=15 SPEC_RESERVE_FILE="$RES16" "$RUN_BASH" "$SN" reserve) >> "$ACC16" 2>"$SANDBOX/t16-r${round}.${W}.err" &
    PIDS+=("$!")
  done
  T16_DEADLINE=$(( $(date -u +%s) + 45 ))
  while :; do
    ALIVE=0
    for p in "${PIDS[@]}"; do
      if kill -0 "$p" 2>/dev/null; then ALIVE=1; break; fi
    done
    [ "$ALIVE" -eq 0 ] && break
    if [ "$(date -u +%s)" -ge "$T16_DEADLINE" ]; then
      for p in "${PIDS[@]}"; do kill -9 "$p" 2>/dev/null || true; done
      break
    fi
    sleep 0.1
  done
  for p in "${PIDS[@]}"; do wait "$p" 2>/dev/null || true; done
  c16="$(grep -c . "$ACC16" 2>/dev/null | tr -d ' ')"
  d16="$(sort -u "$ACC16" 2>/dev/null | grep -c . | tr -d ' ')"
  l16="$(lock_state "$RES16.lock")"
  retries16=0
  for W in wa wb wc wd; do
    rcnt="$(count 'open PR heads not scanned' "$SANDBOX/t16-r${round}.${W}.err")"
    [ "${rcnt:-0}" -gt 1 ] && retries16=$((retries16 + 1))
  done
  if [ "$c16" = "4" ] && [ "$d16" = "4" ] && [ "$l16" = "free" ] && [ "$retries16" -eq 0 ] && [ -f "$RES16.lock" ] && [ ! -d "$RES16.lock" ]; then
    T16_OK=$((T16_OK + 1))
  else
    echo -e "  ${RED}FAIL${NC} T16 round $round diag: total=$c16 distinct=$d16 retries=$retries16 lock=$l16 wa=$(tr '\n' ' ' < "$SANDBOX/t16-r${round}.wa.err") wb=$(tr '\n' ' ' < "$SANDBOX/t16-r${round}.wb.err")"
  fi
done
eq "T16 all 5 four-worktree rounds succeed cleanly under uutils mkdir" "$T16_OK" "5"

# ============================================================
echo "=== T17: kernel flock exclusion and immediate SIGKILL release ==="
# ============================================================
R17="$(mk_repo 005 t17)"; RES17="$SANDBOX/t17.log"
hold_flock "$RES17.lock" "$SANDBOX/t17.ready"
OUT17="$(cd "$R17" && GOAL_LOCK_TIMEOUT=1 SPEC_RESERVE_MAX_TRIES=5 SPEC_RESERVE_FILE="$RES17" "$RUN_BASH" "$SN" reserve 2>&1; echo "rc=$?")"
expect "T17 live kernel flock holder blocks reserve" "rc=1" "$OUT17"
eq "T17 no ledger written while kernel flock held" "$([ -f "$RES17" ] && echo wrote || echo none)" "none"
# SIGKILL the holder: kernel immediately releases flock on the existing lock file.
kill -9 "$HOLD_PID" 2>/dev/null || true
wait "$HOLD_PID" 2>/dev/null || true
T17_START="$(date -u +%s)"
N17="$(cd "$R17" && GOAL_LOCK_TIMEOUT=5 SPEC_RESERVE_MAX_TRIES=5 SPEC_RESERVE_FILE="$RES17" "$RUN_BASH" "$SN" reserve 2>/dev/null)"
T17_ELAPSED=$(( $(date -u +%s) - T17_START ))
eq "T17 reserve succeeds immediately after holder SIGKILL (006)" "$N17" "006"
if [ "$N17" = "006" ] && [ "$T17_ELAPSED" -lt 3 ]; then ok "T17 recovery after SIGKILL was immediate (${T17_ELAPSED}s < 3s)"; else bad "T17 recovery after SIGKILL failed or spun (got='$N17', ${T17_ELAPSED}s)"; fi
eq "T17 lock path is a regular file (never a mkdir dir)" "$([ -f "$RES17.lock" ] && [ ! -d "$RES17.lock" ] && echo file || echo other)" "file"
eq "T17 lock is unheld after reserve completes" "$(lock_state "$RES17.lock")" "free"

# ============================================================
echo "=== T18: stale old-code mkdir-lock dir migration (B1) ==="
# ============================================================
R18="$(mk_repo 005 t18)"
# Dead owner pid inside mkdir lock dir -> reclaimed and reserve succeeds.
RES18A="$SANDBOX/t18a.log"
sleep 0.05 & DEAD18=$!; wait "$DEAD18" 2>/dev/null || true
mkdir -p "$RES18A.lock"
printf '%s.1.1700000000' "$DEAD18" > "$RES18A.lock/owner"
N18A="$(sn_run "$R18" "$RES18A" reserve 2>/dev/null)"
eq "T18a stale mkdir lock dir with dead owner is reclaimed (006)" "$N18A" "006"
eq "T18a lock path migrated to regular file" "$([ -f "$RES18A.lock" ] && [ ! -d "$RES18A.lock" ] && echo file || echo other)" "file"
# Empty mkdir lock dir (killed between mkdir and owner write) -> reclaimed and reserve succeeds.
RES18B="$SANDBOX/t18b.log"
mkdir -p "$RES18B.lock"
N18B="$(sn_run "$R18" "$RES18B" reserve 2>/dev/null)"
eq "T18b empty stale mkdir lock dir is reclaimed (006)" "$N18B" "006"
# Live owner pid inside mkdir lock dir -> refused fail-closed, directory untouched.
RES18C="$SANDBOX/t18c.log"
mkdir -p "$RES18C.lock"
printf '%s.1.1700000000' "$$" > "$RES18C.lock/owner"
OUT18C="$(cd "$R18" && GOAL_LOCK_TIMEOUT=1 SPEC_RESERVE_FILE="$RES18C" "$RUN_BASH" "$SN" reserve 2>&1; echo "rc=$?")"
expect "T18c mkdir lock dir with live owner refuses cleanly" "rc=1" "$OUT18C"
eq "T18c live-owner mkdir lock dir is untouched" "$([ -d "$RES18C.lock" ] && [ -f "$RES18C.lock/owner" ] && echo held || echo gone)" "held"
eq "T18c no ledger written when live old-code lock dir is present" "$([ -f "$RES18C" ] && echo wrote || echo none)" "none"

# ============================================================
echo "=== T19: CRLF SPENT and RESERVE lines still count (R1) ==="
# ============================================================
R19="$(mk_repo 005 t19)"; RES19="$SANDBOX/t19.log"; KEY19="$(key "$R19")"
NOW19="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
{
  printf '2026-01-01T00:00:00Z | SPENT | spec=010 repo=%s\r\n' "$KEY19"
  printf '%s | RESERVE | num=011 repo=%s\r\n' "$NOW19" "$KEY19"
} > "$RES19"
CHK19A="$(sn_run "$R19" "$RES19" check 010 2>&1; echo "rc=$?")"
expect "T19 CRLF SPENT 010 reads as TAKEN" "rc=1" "$CHK19A"
CHK19B="$(sn_run "$R19" "$RES19" check 011 2>&1; echo "rc=$?")"
expect "T19 CRLF live RESERVE 011 reads as TAKEN" "rc=1" "$CHK19B"
NEXT19="$(sn_run "$R19" "$RES19" next 2>/dev/null)"
eq "T19 next advances past CRLF SPENT 010 and RESERVE 011 (012)" "$NEXT19" "012"
# Realizing 010 with an LF RESERVE while SPENT 010 has CRLF must not duplicate SPENT 010.
: > "$R19/docs/specs/SPEC-010-dup.md"
printf '%s | RESERVE | num=010 repo=%s\n' "$NOW19" "$KEY19" >> "$RES19"
N19="$(sn_run "$R19" "$RES19" reserve 2>/dev/null)"
eq "T19 reserve after CRLF ledger returns 012" "$N19" "012"
eq "T19 CRLF SPENT 010 is not duplicated on promotion" "$(count "| SPENT | spec=010 repo=${KEY19}" "$RES19")" "1"

# ============================================================
echo "=== T20: SIGKILLed reserve mid-scan frees lock at once (R2) ==="
# ============================================================
R20="$(mk_repo 005 t20)"; RES20="$SANDBOX/t20.log"; READY20="$SANDBOX/t20.ready"; SLEEPER20="$SANDBOX/t20.sleeper"
SLOW_BIN20="$SANDBOX/t20-bin"; mkdir -p "$SLOW_BIN20"
cat > "$SLOW_BIN20/gh" <<EOF
#!/usr/bin/env bash
case "\$1 \$2" in
  "auth status") exit 0 ;;
esac
case "\$*" in
  *"repo view"*) echo "acme/r" ;;
  *"pr list"*)
    printf '%s\n' "\$\$" > "$SLEEPER20"
    : > "$READY20"
    sleep 8
    ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$SLOW_BIN20/gh"
(cd "$R20" && exec env PATH="$SLOW_BIN20:$PATH" SPEC_NEXT_NO_PR_SCAN=0 SPEC_RESERVE_FILE="$RES20" "$RUN_BASH" "$SN" reserve) >"$SANDBOX/t20.out" 2>"$SANDBOX/t20.err" &
RPID20=$!; BG_PIDS+=("$RPID20")
_i20=0; while [ ! -e "$READY20" ] && [ "$_i20" -lt 100 ]; do sleep 0.05; _i20=$((_i20 + 1)); done
if [ -f "$SLEEPER20" ]; then BG_PIDS+=("$(cat "$SLEEPER20")"); fi
kill -9 "$RPID20" 2>/dev/null || true
wait "$RPID20" 2>/dev/null || true
T20_START="$(date -u +%s)"
N20="$(cd "$R20" && GOAL_LOCK_TIMEOUT=2 SPEC_NEXT_NO_PR_SCAN=1 SPEC_RESERVE_FILE="$RES20" "$RUN_BASH" "$SN" reserve 2>/dev/null)"
T20_ELAPSED=$(( $(date -u +%s) - T20_START ))
eq "T20 next reserve succeeds after SIGKILL mid-scan (006)" "$N20" "006"
if [ "$N20" = "006" ] && [ "$T20_ELAPSED" -lt 2 ]; then
  ok "T20 lock freed immediately on SIGKILL despite live orphaned child (${T20_ELAPSED}s < 2s)"
else
  bad "T20 orphaned child held lock after SIGKILL (got='$N20', ${T20_ELAPSED}s)"
fi
if [ -f "$SLEEPER20" ]; then kill -9 "$(cat "$SLEEPER20")" 2>/dev/null || true; fi

echo ""
echo "=== Results ==="
echo -e "Passed: ${GREEN}$PASS${NC} / $TOTAL"
if [ "$FAIL" -gt 0 ]; then echo -e "${RED}$FAIL assertions failed.${NC}"; exit 1; fi
echo -e "${GREEN}spec-next-spent green.${NC}"
