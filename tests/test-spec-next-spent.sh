#!/usr/bin/env bash
# test-spec-next-spent.sh -- realized spec reservations stay spent permanently.
# Run: bash tests/test-spec-next-spent.sh (also /bin/bash tests/test-spec-next-spent.sh).
set -uo pipefail

KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SN="$KIT_DIR/lib/spec/spec-next.sh"
RUN_BASH="${BASH:-bash}"

SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/kit-spec-spent.XXXXXX")" || exit 1
cleanup() {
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
# Rewrite all timestamps to 1970 and add an expired unrealized 009.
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
# Repo A realizes and deletes 006.
sn_run "$RA" "$RES" reserve >/dev/null 2>&1
: > "$RA/docs/specs/SPEC-006-a.md"
sn_run "$RA" "$RES" reserve >/dev/null 2>&1
rm -f "$RA/docs/specs/SPEC-006-a.md"
# Repo B has the same base prefix and shares the ledger: 006 must be free there.
CHK4B="$(sn_run "$RB" "$RES" check 006 2>&1; echo "rc=$?")"
expect "T4 repo app-extra sees 006 as free" "rc=0" "$CHK4B"
NEXT4B="$(sn_run "$RB" "$RES" next 2>/dev/null)"
eq "T4 repo app-extra next is 006" "$NEXT4B" "006"
# Repo B realizes and deletes 008 (after creating 007).
: > "$RB/docs/specs/SPEC-007-b.md"
sn_run "$RB" "$RES" reserve >/dev/null 2>&1
: > "$RB/docs/specs/SPEC-008-b.md"
sn_run "$RB" "$RES" reserve >/dev/null 2>&1
rm -f "$RB/docs/specs/SPEC-008-b.md"
# Repo A (strict prefix of app-extra) must NOT see repo B's spent 008.
CHK4A="$(sn_run "$RA" "$RES" check 008 2>&1; echo "rc=$?")"
expect "T4 prefix repo app ignores app-extra spent 008" "rc=0" "$CHK4A"
# Repo B's spent 008 stays taken in repo B.
CHK4B2="$(sn_run "$RB" "$RES" check 008 2>&1; echo "rc=$?")"
expect "T4 repo app-extra keeps its own spent 008" "rc=1" "$CHK4B2"
# Repo A pruning leaves repo B's spent line intact.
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
# Creating SPEC-1000 must not prematurely realize a live RESERVE for 100.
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
RES8="$(cd "$R" && SPEC_RESERVE_MAX_TRIES=3 SPEC_RESERVE_FILE="$RES" "$RUN_BASH" "$SN" reserve 2>/dev/null; echo "rc=$?")"
expect "T8 reserve on read-only ledger fails cleanly" "rc=1" "$RES8"
eq "T8 read-only ledger untouched after failed reserve" "$(cksum < "$RES")" "$BEFORE_RO"
eq "T8 no lock left behind after failed reserve" "$([ -d "$RES.lock" ] && echo held || echo free)" "free"
chmod 555 "$RO_DIR"
CHK8D="$(cd "$R" && SPEC_RESERVE_TTL=1 SPEC_RESERVE_FILE="$RES" "$RUN_BASH" "$SN" check 006 2>&1; echo "rc=$?")"
expect "T8 check works when ledger dir is read-only" "rc=1" "$CHK8D"
chmod 755 "$RO_DIR"; chmod 644 "$RES"

# ============================================================
echo "=== T9: 20 parallel reservations (all distinct, skips spent) ==="
# ============================================================
R="$(mk_repo 005)"; RES="$SANDBOX/t9.log"; ACC="$SANDBOX/t9.acc"; : > "$ACC"
# Seed a spent 006 and expire the follow-up 007 reservation so racers start at 007+.
sn_run "$R" "$RES" reserve >/dev/null 2>&1
: > "$R/docs/specs/SPEC-006-par.md"
sn_run "$R" "$RES" reserve >/dev/null 2>&1
rm -f "$R/docs/specs/SPEC-006-par.md"
sed 's/^[0-9T:-]*Z | RESERVE |/1970-01-01T00:00:00Z | RESERVE |/' "$RES" > "$RES.tmp"
mv "$RES.tmp" "$RES"
PIDS=()
for i in $(seq 1 20); do
  (cd "$R" && exec env SPEC_RESERVE_FILE="$RES" SPEC_RESERVE_MAX_TRIES=2000 "$RUN_BASH" "$SN" reserve) >> "$ACC" 2>"$SANDBOX/t9.err.$i" &
  PIDS+=("$!")
done
# Bounded wall-clock wait (120s for 20 serialized reserves on slow CI VMs) and reaping.
T9_TIMED_OUT=0
T9_DEADLINE=$(( $(date -u +%s) + 120 ))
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
    if kill -0 "$p" 2>/dev/null; then kill "$p" 2>/dev/null || true; fi
  done
fi
for p in "${PIDS[@]}"; do
  wait "$p" 2>/dev/null || true
done
T9_TOTAL="$(grep -c . "$ACC" | tr -d ' ')"
T9_DISTINCT="$(sort -u "$ACC" | grep -c . | tr -d ' ')"
T9_REUSED="$(grep -cx '006' "$ACC" 2>/dev/null || true)"
T9_LOCK="$([ -d "$RES.lock" ] && echo held || echo free)"
if [ "$T9_TOTAL" != "20" ] || [ "$T9_LOCK" != "free" ]; then
  T9_ERR="$(grep -h . "$SANDBOX"/t9.err.* 2>/dev/null | grep -v '^spec-next: open PR heads not scanned' | head -5 | tr '\n' ' ' || true)"
  echo -e "  ${RED}FAIL${NC} T9 diag: timed_out=$T9_TIMED_OUT lock=$T9_LOCK owner=$(cat "$RES.lock/owner" 2>/dev/null || echo none) err=${T9_ERR:-none}"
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
# One more reserve prunes the 50th realized file into a permanent record.
N10_FINAL="$(sn_run "$R" "$RES" reserve 2>/dev/null)"
LINES10="$(wc -l < "$RES" | tr -d ' ')"
eq "T10 51st reserve is 056" "$N10_FINAL" "056"
eq "T10 ledger has exactly 51 lines (50 spent + 1 live)" "$LINES10" "51"
# Repeat reserves without creating new files: existing spent lines never duplicate.
for _ in $(seq 1 5); do
  sn_run "$R" "$RES" reserve >/dev/null 2>&1
done
LINES10B="$(wc -l < "$RES" | tr -d ' ')"
eq "T10 5 extra reserves add only 5 live lines (56 total)" "$LINES10B" "56"
DUP10="$(grep -v '| RESERVE |' "$RES" | sort | uniq -d | wc -l | tr -d ' ')"
eq "T10 zero duplicate permanent lines" "$DUP10" "0"

# Helper: run a command with a wall-clock timeout in seconds, writing stdout to $2.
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
echo "=== T11: foreign expired line kept while dir exists; own expired realized promoted ==="
# ============================================================
RA="$(mk_repo 005 t11/a)"; RB="$(mk_repo 005 t11/b)"; RC_REPO="$(mk_repo 005 t11/c)"
RES="$SANDBOX/t11.log"
KEY_A="$(key "$RA")"; KEY_B="$(key "$RB")"; KEY_C="$(key "$RC_REPO")"
# Remove repo C's directory so only repo B still exists on disk.
rm -rf "$RC_REPO"
{
  printf '1970-01-01T00:00:00Z | RESERVE | num=006 repo=%s\n' "$KEY_B"
  printf '1970-01-01T00:00:00Z | RESERVE | num=007 repo=%s\n' "$KEY_C"
  printf '1970-01-01T00:00:00Z | RESERVE | num=008 repo=%s\n' "$KEY_A"
} > "$RES"
# Repo A realizes its own expired 008 before reserving.
: > "$RA/docs/specs/SPEC-008-a.md"
N11A="$(sn_run "$RA" "$RES" reserve 2>/dev/null)"
eq "T11 repo A reserve succeeds after own realized expired 008" "$N11A" "009"
eq "T11 foreign expired line for existing dir B is preserved" "$(count "num=006 repo=${KEY_B}$" "$RES")" "1"
eq "T11 foreign expired line for deleted dir C is pruned" "$(count "num=007 repo=${KEY_C}$" "$RES")" "0"
# Delete repo A's 008 file: it must have been promoted to SPENT, not dropped as expired.
rm -f "$RA/docs/specs/SPEC-008-a.md"
CHK11A="$(sn_run "$RA" "$RES" check 008 2>&1; echo "rc=$?")"
expect "T11 own expired realized 008 stays TAKEN after file deletion" "rc=1" "$CHK11A"
eq "T11 own expired realized 008 promoted to SPENT" "$(count "| SPENT | spec=008 repo=${KEY_A}$" "$RES")" "1"
# Now repo B realizes its preserved expired 006 and reserves: 006 promotes to SPENT.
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

# Scale: 5,000 SPENT records of own repo -> 1 reserve <= 15s, then 4 concurrent workers all succeed.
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
rm -rf "$RES5K.lock" 2>/dev/null || true

ACC5K="$SANDBOX/t12-5k.acc"; : > "$ACC5K"
PIDS=()
for _ in 1 2 3 4; do
  (cd "$R5K" && exec env SPEC_RESERVE_FILE="$RES5K" "$RUN_BASH" "$SN" reserve) >> "$ACC5K" 2>/dev/null &
  PIDS+=("$!")
done
T12_TIMED_OUT=0
T12_DEADLINE=$(( $(date -u +%s) + 60 ))
while :; do
  ALIVE=0
  for p in "${PIDS[@]}"; do
    if kill -0 "$p" 2>/dev/null; then ALIVE=1; break; fi
  done
  [ "$ALIVE" -eq 0 ] && break
  if [ "$(date -u +%s)" -ge "$T12_DEADLINE" ]; then T12_TIMED_OUT=1; break; fi
  sleep 0.2
done
if [ "$T12_TIMED_OUT" -eq 1 ]; then
  for p in "${PIDS[@]}"; do
    if kill -0 "$p" 2>/dev/null; then kill "$p" 2>/dev/null || true; fi
  done
fi
for p in "${PIDS[@]}"; do
  wait "$p" 2>/dev/null || true
done
T12_TOTAL="$(grep -c . "$ACC5K" 2>/dev/null | tr -d ' ')"
T12_DISTINCT="$(sort -u "$ACC5K" 2>/dev/null | grep -c . | tr -d ' ')"
eq "T12b 4 concurrent workers on 5,000 SPENT all got a number" "${T12_TOTAL:-0}" "4"
eq "T12b 4 concurrent numbers are all distinct" "${T12_DISTINCT:-0}" "4"
eq "T12b lock released after 4 workers" "$([ -d "$RES5K.lock" ] && echo held || echo free)" "free"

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
# Following the message (deleting that line) frees 006 again.
grep -Fv "| SPENT | spec=006 repo=${KEY14}" "$RES" > "$RES.reclaimed"
mv "$RES.reclaimed" "$RES"
CHK14_AFTER="$(sn_run "$R" "$RES" check 006 2>&1; echo "rc=$?")"
expect "T14 deleting the named SPENT line frees 006" "rc=0" "$CHK14_AFTER"
MEGA14="$(sed -n '535,550p' "$KIT_DIR/commands/mega.md")"
expect "T14 commands/mega.md documents permanent SPENT behavior" "SPENT" "$MEGA14"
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

echo ""
echo "=== Results ==="
echo -e "Passed: ${GREEN}$PASS${NC} / $TOTAL"
if [ "$FAIL" -gt 0 ]; then echo -e "${RED}$FAIL assertions failed.${NC}"; exit 1; fi
echo -e "${GREEN}spec-next-spent green.${NC}"
