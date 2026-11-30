#!/usr/bin/env bash
# test-board-lock-required.sh: board rewrite verbs require the shared board lock,
# verify lock hand-overs, and replace the board atomically with mode preserved.

set -uo pipefail

KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
BL="$KIT_DIR/lib/board/backlog.sh"
SYNC_LIB="$KIT_DIR/lib/sync"
BASH_BIN="${BASH:-bash}"

PASS=0
FAIL=0
TOTAL=0

chk() {
  TOTAL=$((TOTAL + 1))
  if [ "$2" -eq 0 ] 2>/dev/null; then
    printf '  PASS %s\n' "$1"
    PASS=$((PASS + 1))
  else
    printf '  FAIL %s%s\n' "$1" "${3:+ ($3)}"
    FAIL=$((FAIL + 1))
  fi
}

SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/dk-board-lock-req.XXXXXX")" || exit 1
SANDBOX="$(cd "$SANDBOX" && pwd -P)"
cleanup() {
  chmod -R u+rwx "$SANDBOX" 2>/dev/null || true
  rm -rf "$SANDBOX"
}
trap cleanup EXIT

export HOME="$SANDBOX/home"
export XDG_CONFIG_HOME="$SANDBOX/xdg-config"
export XDG_STATE_HOME="$SANDBOX/xdg-state"
export XDG_CACHE_HOME="$SANDBOX/xdg-cache"
export XDG_DATA_HOME="$SANDBOX/xdg-data"
export GIT_CONFIG_GLOBAL="$SANDBOX/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
export CHROME="/nonexistent"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME"
cat > "$GIT_CONFIG_GLOBAL" <<'EOF'
[user]
  name = Sandbox Tester
  email = sandbox@example.invalid
EOF

# Build a scratch git repo so default-branch-warn stays inside the sandbox.
REPO="$SANDBOX/repo"
git init -q "$REPO"
git -C "$REPO" checkout -q -b feat/sandbox-board

# Bounded wait for a child process; kills and reaps on timeout.
wait_bounded() {
  local pid="$1" max="${2:-150}" i=0
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$i" -ge "$max" ]; then
      kill -TERM "$pid" 2>/dev/null || true
      sleep 0.1
      kill -KILL "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      return 124
    fi
    sleep 0.1
    i=$((i + 1))
  done
  wait "$pid"
}

file_mode() {
  stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"
}

lock_path_for() {
  BOARD_SYNC_LIB="$SYNC_LIB" python3 - "$1" <<'PY'
import os, sys
sys.path.insert(0, os.environ["BOARD_SYNC_LIB"])
from sync_core import board_lock_path
print(board_lock_path(sys.argv[1]))
PY
}

new_board() {
  cat > "$1" <<'EOF'
# Backlog

## Active queue

| ID | Item | Notes | Status |
|---|---|---|---|
| WK-001 | Alpha task | seed | queued |
| WK-002 | Beta task | seed | queued |
| WK-003 | Gamma task | seed | queued |
EOF
}

new_dup_board() {
  cat > "$1" <<'EOF'
# Backlog

## Active queue

| ID | Item | Notes | Status |
|---|---|---|---|
| WK-001 | Alpha task | seed | queued |
| WK-002 | Beta task | seed | queued |
| WK-002 | Beta task copy | seed | shipped |
| WK-003 | Gamma task | seed | queued |
EOF
}

# Build a PATH directory containing standard tools but no python3.
NO_PY_BIN="$SANDBOX/no-py-bin"
mkdir -p "$NO_PY_BIN"
ln -s "$BASH_BIN" "$NO_PY_BIN/bash"
for tool in sh env awk grep sed cut paste tr head sort uniq dirname basename mktemp stat chmod mv rm cat cmp git sleep kill; do
  tpath="$(command -v "$tool" 2>/dev/null || true)"
  [ -n "$tpath" ] && [ ! -e "$NO_PY_BIN/$tool" ] && ln -s "$tpath" "$NO_PY_BIN/$tool"
done

echo "== 1. Verbs refuse when lock tool (python3) is absent on PATH =="
if PATH="$NO_PY_BIN" command -v python3 >/dev/null 2>&1; then
  chk "sandbox PATH has no python3" 1 "python3 still visible"
else
  chk "sandbox PATH has no python3" 0
fi

B_NOPY="$REPO/nopy-set.md"
new_board "$B_NOPY"
cp "$B_NOPY" "$SANDBOX/nopy-set.orig"
out="$(PATH="$NO_PY_BIN" BACKLOG_FILE="$B_NOPY" "$BASH_BIN" "$BL" set WK-001 claimed 2>&1)"
rc=$?
chk "set exits non-zero without python3" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
chk "set refuses with one line naming python3" "$([ "$(printf '%s\n' "$out" | grep -c .)" -eq 1 ] && printf '%s' "$out" | grep -q 'backlog.sh set: python3 is required'; echo $?)" "out=$out"
chk "set leaves board byte-for-byte unchanged without python3" "$(cmp -s "$SANDBOX/nopy-set.orig" "$B_NOPY"; echo $?)"

B_NOPY_D="$REPO/nopy-dedupe.md"
new_dup_board "$B_NOPY_D"
cp "$B_NOPY_D" "$SANDBOX/nopy-dedupe.orig"
out="$(PATH="$NO_PY_BIN" BACKLOG_FILE="$B_NOPY_D" "$BASH_BIN" "$BL" dedupe WK-002 2>&1)"
rc=$?
chk "dedupe exits non-zero without python3" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
chk "dedupe refuses with one line naming python3" "$([ "$(printf '%s\n' "$out" | grep -c .)" -eq 1 ] && printf '%s' "$out" | grep -q 'backlog.sh dedupe: python3 is required'; echo $?)" "out=$out"
chk "dedupe leaves board byte-for-byte unchanged without python3" "$(cmp -s "$SANDBOX/nopy-dedupe.orig" "$B_NOPY_D"; echo $?)"

B_NOPY_DA="$REPO/nopy-dedupe-all.md"
new_dup_board "$B_NOPY_DA"
cp "$B_NOPY_DA" "$SANDBOX/nopy-dedupe-all.orig"
out="$(PATH="$NO_PY_BIN" "$BASH_BIN" "$BL" dedupe-all "$B_NOPY_DA" 2>&1)"
rc=$?
chk "dedupe-all exits non-zero without python3" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
chk "dedupe-all refuses with one line naming python3" "$([ "$(printf '%s\n' "$out" | grep -c .)" -eq 1 ] && printf '%s' "$out" | grep -q 'backlog.sh dedupe-all: python3 is required'; echo $?)" "out=$out"
chk "dedupe-all leaves board byte-for-byte unchanged without python3" "$(cmp -s "$SANDBOX/nopy-dedupe-all.orig" "$B_NOPY_DA"; echo $?)"

echo "== 2. Eight parallel writers over five rounds lose no rows =="
PDIR="$REPO/parallel"
mkdir -p "$PDIR"
B_PAR="$PDIR/BACKLOG.md"
cat > "$B_PAR" <<'EOF'
# Backlog

## Active queue

| ID | Item | Notes | Status |
|---|---|---|---|
| WK-001 | Worker 1 | seed | queued |
| WK-002 | Worker 2 | seed | queued |
| WK-003 | Worker 3 | seed | queued |
| WK-004 | Worker 4 | seed | queued |
| WK-005 | Worker 5 | seed | queued |
| WK-006 | Worker 6 | seed | queued |
| WK-007 | Worker 7 | seed | queued |
| WK-008 | Worker 8 | seed | queued |
EOF

par_fail=0
round_states=(queued claimed speccing validated executing)
for r in 1 2 3 4 5; do
  st="${round_states[$((r - 1))]}"
  pids=()
  for w in 1 2 3 4 5 6 7 8; do
    BACKLOG_FILE="$B_PAR" "$BASH_BIN" "$BL" set "WK-00$w" "$st" "r${r}-w${w}" \
      >"$SANDBOX/par-r${r}-w${w}.out" 2>"$SANDBOX/par-r${r}-w${w}.err" &
    pids+=("$!")
  done
  for pid in "${pids[@]}"; do
    wait_bounded "$pid" 300 || par_fail=$((par_fail + 1))
  done
done

row_count="$(grep -cE '^\| WK-00[1-8] \|' "$B_PAR")"
all_final=0
for w in 1 2 3 4 5 6 7 8; do
  grep -qE "^\| WK-00${w} \|.*executing \[r5-w${w}\]" "$B_PAR" || all_final=1
done
stray_par="$(find "$PDIR" -maxdepth 1 ! -path "$PDIR" ! -name 'BACKLOG.md' | grep -c . || true)"
chk "all 40 parallel writer invocations exit 0" "$([ "$par_fail" -eq 0 ]; echo $?)" "failures=$par_fail"
chk "all 8 rows survive 8x5 parallel writes" "$([ "$row_count" -eq 8 ]; echo $?)" "rows=$row_count"
chk "every row carries its final round-5 update" "$all_final"
chk "no temporary file left after parallel writes" "$([ "$stray_par" -eq 0 ]; echo $?)" "stray=$stray_par"

echo "== 3. Hand-over without a valid holder is refused =="
B_HO="$REPO/handover.md"
new_dup_board "$B_HO"
cp "$B_HO" "$SANDBOX/ho.orig"

out="$(BACKLOG_LOCK_HELD=1 BACKLOG_FILE="$B_HO" "$BASH_BIN" "$BL" set WK-001 claimed 2>&1)"
rc=$?
chk "set refuses plain BACKLOG_LOCK_HELD=1" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
chk "board unchanged after plain BACKLOG_LOCK_HELD=1" "$(cmp -s "$SANDBOX/ho.orig" "$B_HO"; echo $?)"

out="$(BACKLOG_LOCK_HELD=1 BACKLOG_FILE="$B_HO" "$BASH_BIN" "$BL" dedupe WK-002 2>&1)"
rc=$?
chk "dedupe refuses plain BACKLOG_LOCK_HELD=1" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"

out="$(BACKLOG_LOCK_HELD=1 "$BASH_BIN" "$BL" dedupe-all "$B_HO" 2>&1)"
rc=$?
chk "dedupe-all refuses plain BACKLOG_LOCK_HELD=1" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
chk "board unchanged after dedupe/dedupe-all unverified hand-overs" "$(cmp -s "$SANDBOX/ho.orig" "$B_HO"; echo $?)"

# Lock file exists and pid matches parent, but lock is not held.
LP_HO="$(lock_path_for "$B_HO")"
: > "$LP_HO"
out="$(BACKLOG_LOCK_HELD="$$:${LP_HO}" BACKLOG_FILE="$B_HO" "$BASH_BIN" "$BL" set WK-001 claimed 2>&1)"
rc=$?
chk "set refuses matching pid and lock path when unlocked" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
chk "board unchanged when lock file is unlocked" "$(cmp -s "$SANDBOX/ho.orig" "$B_HO"; echo $?)"

# Parent holds lock on board A, passes it when targeting board B.
B_OTHER="$REPO/handover-other.md"
new_board "$B_OTHER"
cp "$B_OTHER" "$SANDBOX/ho-other.orig"
BOARD_SYNC_LIB="$SYNC_LIB" python3 - "$B_HO" "$B_OTHER" "$BASH_BIN" "$BL" <<'PY' >/dev/null 2>&1 &
import os, subprocess, sys
sys.path.insert(0, os.environ["BOARD_SYNC_LIB"])
from sync_core import board_lock, board_lock_path
b_held, b_target, sh, bl = sys.argv[1:5]
with board_lock(b_held):
    env = dict(os.environ, BACKLOG_FILE=b_target,
               BACKLOG_LOCK_HELD=f"{os.getpid()}:{board_lock_path(b_held)}")
    sys.exit(subprocess.call([sh, bl, "set", "WK-001", "claimed"], env=env))
PY
wait_bounded "$!" 150
rc=$?
chk "set refuses lock held for a different board file" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
chk "other board unchanged after mismatched lock hand-over" "$(cmp -s "$SANDBOX/ho-other.orig" "$B_OTHER"; echo $?)"

# Hand-over env set while python3 is missing on PATH.
out="$(PATH="$NO_PY_BIN" BACKLOG_LOCK_HELD=1 BACKLOG_FILE="$B_HO" "$BASH_BIN" "$BL" set WK-001 claimed 2>&1)"
rc=$?
chk "set refuses BACKLOG_LOCK_HELD when python3 is absent" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
chk "board unchanged when python3 absent with BACKLOG_LOCK_HELD" "$(cmp -s "$SANDBOX/ho.orig" "$B_HO"; echo $?)"

# Third process holds the lock; a child with a wrong parent pid is still refused.
B_THIRD="$REPO/third-holder.md"
new_dup_board "$B_THIRD"
cp "$B_THIRD" "$SANDBOX/third.orig"
LP_THIRD="$(lock_path_for "$B_THIRD")"
SENTINEL="$SANDBOX/third.pid"
STOP_FLAG="$SANDBOX/third.stop"
BOARD_SYNC_LIB="$SYNC_LIB" python3 - "$B_THIRD" "$SENTINEL" "$STOP_FLAG" <<'PY' >/dev/null 2>&1 &
import os, sys, time
sys.path.insert(0, os.environ["BOARD_SYNC_LIB"])
from sync_core import board_lock
board, sentinel, stop_flag = sys.argv[1:4]
with board_lock(board):
    with open(sentinel, "w") as fh:
        fh.write(str(os.getpid()))
    for _ in range(200):
        if os.path.exists(stop_flag):
            break
        time.sleep(0.05)
PY
THIRD_PID=$!
for _ in $(seq 1 100); do [ -s "$SENTINEL" ] && break; sleep 0.05; done
HELD_PID="$(cat "$SENTINEL" 2>/dev/null || true)"
chk "third process acquired the board lock" "$([ -n "$HELD_PID" ] && [ "$HELD_PID" != "$$" ]; echo $?)" "held_pid=$HELD_PID"

out="$(BACKLOG_LOCK_HELD="${HELD_PID}:${LP_THIRD}" BACKLOG_FILE="$B_THIRD" "$BASH_BIN" "$BL" set WK-001 claimed 2>&1)"
rc=$?
chk "set refuses wrong parent pid while third process holds lock" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
out="$(BACKLOG_LOCK_HELD="${HELD_PID}:${LP_THIRD}" BACKLOG_FILE="$B_THIRD" "$BASH_BIN" "$BL" dedupe WK-002 2>&1)"
rc=$?
chk "dedupe refuses wrong parent pid while third process holds lock" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
out="$(BACKLOG_LOCK_HELD="${HELD_PID}:${LP_THIRD}" "$BASH_BIN" "$BL" dedupe-all "$B_THIRD" 2>&1)"
rc=$?
chk "dedupe-all refuses wrong parent pid while third process holds lock" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
chk "board unchanged after wrong-parent-pid attempts under third-party lock" "$(cmp -s "$SANDBOX/third.orig" "$B_THIRD"; echo $?)"
: > "$STOP_FLAG"
wait_bounded "$THIRD_PID" 50 || true

echo "== 4. Normal parent hand-over and single-caller contracts =="
B_OK="$REPO/handover-ok.md"
new_dup_board "$B_OK"
BOARD_SYNC_LIB="$SYNC_LIB" python3 - "$B_OK" "$BASH_BIN" "$BL" <<'PY' >"$SANDBOX/ho-ok.out" 2>"$SANDBOX/ho-ok.err" &
import os, subprocess, sys
sys.path.insert(0, os.environ["BOARD_SYNC_LIB"])
from sync_core import board_lock, board_lock_path
board, sh, bl = sys.argv[1:4]
lp = board_lock_path(board)
probe = "import fcntl, sys\nwith open(sys.argv[1], 'r') as f:\n    try:\n        fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)\n    except BlockingIOError:\n        sys.exit(0)\nsys.exit(1)\n"
with board_lock(board):
    env = dict(os.environ, BACKLOG_FILE=board,
               BACKLOG_LOCK_HELD=f"{os.getpid()}:{lp}")
    r1 = subprocess.call([sh, bl, "set", "WK-001", "claimed"], env=env)
    p1 = subprocess.call([sys.executable, "-c", probe, lp])
    r2 = subprocess.call([sh, bl, "dedupe", "WK-002"], env=env)
    p2 = subprocess.call([sys.executable, "-c", probe, lp])
    sys.exit(r1 or p1 or r2 or p2)
PY
wait_bounded "$!" 150
rc=$?
chk "normal parent hand-over succeeds and preserves parent lock" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc"
chk "normal hand-over updated WK-001" "$(grep -qE '^\| WK-001 \|.*claimed' "$B_OK"; echo $?)"
chk "normal hand-over deduped WK-002" "$([ "$(grep -cE '^\| WK-002 \|' "$B_OK")" -eq 1 ]; echo $?)"
# After parent releases lock, lock is free (child check did not retain it).
LP_OK="$(lock_path_for "$B_OK")"
python3 - "$LP_OK" <<'PY'
import fcntl, sys
with open(sys.argv[1], "r") as fh:
    fcntl.flock(fh, fcntl.LOCK_EX | fcntl.LOCK_NB)
PY
chk "lock is free after parent exits (child check never retains lock)" "$?"

# Single-caller output and exit codes remain unchanged.
B_SC="$REPO/single-caller.md"
new_dup_board "$B_SC"
out="$(BACKLOG_FILE="$B_SC" "$BASH_BIN" "$BL" set WK-001 claimed 2>&1)"
rc=$?
chk "single-caller set exits 0 with expected stdout" "$([ "$rc" -eq 0 ] && [ "$out" = "WK-001 -> claimed" ]; echo $?)" "rc=$rc out=$out"
out="$(BACKLOG_FILE="$B_SC" "$BASH_BIN" "$BL" set WK-999 claimed 2>&1)"
rc=$?
chk "single-caller set missing id exits 1" "$([ "$rc" -eq 1 ]; echo $?)" "rc=$rc"
out="$(BACKLOG_FILE="$B_SC" "$BASH_BIN" "$BL" set 2>&1)"
rc=$?
chk "single-caller set usage error exits 64" "$([ "$rc" -eq 64 ]; echo $?)" "rc=$rc"
out="$("$BASH_BIN" "$BL" dedupe-all "$B_SC" 2>&1)"
rc=$?
chk "single-caller dedupe-all prints deduped id and exits 0" "$([ "$rc" -eq 0 ] && [ "$out" = "WK-002" ]; echo $?)" "rc=$rc out=$out"
out="$(BACKLOG_FILE="$B_SC" "$BASH_BIN" "$BL" dedupe WK-002 2>&1)"
rc=$?
chk "single-caller dedupe on unique id prints nothing to dedupe" "$([ "$rc" -eq 0 ] && [ "$out" = "nothing to dedupe" ]; echo $?)" "rc=$rc out=$out"

echo "== 5. Unwritable directory refuses and leaves board unchanged =="
RODIR="$REPO/ro-dir"
mkdir -p "$RODIR"
B_RO="$RODIR/BACKLOG.md"
new_dup_board "$B_RO"
cp "$B_RO" "$SANDBOX/ro.orig"
chmod 555 "$RODIR"

out="$(BACKLOG_FILE="$B_RO" "$BASH_BIN" "$BL" set WK-001 claimed 2>&1)"
rc=$?
chk "set exits non-zero in unwritable dir" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
out="$(BACKLOG_FILE="$B_RO" "$BASH_BIN" "$BL" dedupe WK-002 2>&1)"
rc=$?
chk "dedupe exits non-zero in unwritable dir" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
out="$("$BASH_BIN" "$BL" dedupe-all "$B_RO" 2>&1)"
rc=$?
chk "dedupe-all exits non-zero in unwritable dir" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
chk "board unchanged after unwritable dir attempts" "$(cmp -s "$SANDBOX/ro.orig" "$B_RO"; echo $?)"
stray_ro="$(find "$RODIR" -maxdepth 1 ! -path "$RODIR" ! -name 'BACKLOG.md' | grep -c . || true)"
chk "no temp files in unwritable dir" "$([ "$stray_ro" -eq 0 ]; echo $?)" "stray=$stray_ro"
chmod 755 "$RODIR"

echo "== 6. Stub awk failing halfway or writing empty leaves board intact =="
AWK_STUB_BIN="$SANDBOX/awk-stub-bin"
mkdir -p "$AWK_STUB_BIN"
REAL_AWK="$(command -v awk)"
cat > "$AWK_STUB_BIN/awk" <<EOF
#!/usr/bin/env bash
case " \$* " in
  *" -v OFS=| "*|*" -v dropset="*)
    if [ "\${AWK_STUB_MODE:-}" = "partial" ]; then
      for last in "\$@"; do :; done
      head -n 2 "\$last"
      exit 2
    elif [ "\${AWK_STUB_MODE:-}" = "empty" ]; then
      exit 0
    fi
    ;;
esac
exec "$REAL_AWK" "\$@"
EOF
chmod +x "$AWK_STUB_BIN/awk"

STUBDIR="$REPO/awk-stub"
mkdir -p "$STUBDIR"
B_STUB="$STUBDIR/BACKLOG.md"
new_dup_board "$B_STUB"
cp "$B_STUB" "$SANDBOX/stub.orig"

for mode in partial empty; do
  new_dup_board "$B_STUB"
  cp "$B_STUB" "$SANDBOX/stub.orig"
  out="$(PATH="$AWK_STUB_BIN:$PATH" AWK_STUB_MODE="$mode" BACKLOG_FILE="$B_STUB" "$BASH_BIN" "$BL" set WK-001 claimed 2>&1)"
  rc=$?
  chk "set fails on $mode awk output" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
  chk "board unchanged after set $mode awk" "$(cmp -s "$SANDBOX/stub.orig" "$B_STUB"; echo $?)"
  stray_s="$(find "$STUBDIR" -maxdepth 1 ! -path "$STUBDIR" ! -name 'BACKLOG.md' | grep -c . || true)"
  chk "no temp file left after set $mode awk" "$([ "$stray_s" -eq 0 ]; echo $?)" "stray=$stray_s"
  find "$STUBDIR" -maxdepth 1 ! -path "$STUBDIR" ! -name 'BACKLOG.md' -delete 2>/dev/null || true

  new_dup_board "$B_STUB"
  cp "$B_STUB" "$SANDBOX/stub.orig"
  out="$(PATH="$AWK_STUB_BIN:$PATH" AWK_STUB_MODE="$mode" BACKLOG_FILE="$B_STUB" "$BASH_BIN" "$BL" dedupe WK-002 2>&1)"
  rc=$?
  chk "dedupe fails on $mode awk output" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
  chk "board unchanged after dedupe $mode awk" "$(cmp -s "$SANDBOX/stub.orig" "$B_STUB"; echo $?)"
  stray_s="$(find "$STUBDIR" -maxdepth 1 ! -path "$STUBDIR" ! -name 'BACKLOG.md' | grep -c . || true)"
  chk "no temp file left after dedupe $mode awk" "$([ "$stray_s" -eq 0 ]; echo $?)" "stray=$stray_s"
  find "$STUBDIR" -maxdepth 1 ! -path "$STUBDIR" ! -name 'BACKLOG.md' -delete 2>/dev/null || true

  new_dup_board "$B_STUB"
  cp "$B_STUB" "$SANDBOX/stub.orig"
  out="$(PATH="$AWK_STUB_BIN:$PATH" AWK_STUB_MODE="$mode" "$BASH_BIN" "$BL" dedupe-all "$B_STUB" 2>&1)"
  rc=$?
  chk "dedupe-all fails on $mode awk output" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
  chk "board unchanged after dedupe-all $mode awk" "$(cmp -s "$SANDBOX/stub.orig" "$B_STUB"; echo $?)"
  stray_s="$(find "$STUBDIR" -maxdepth 1 ! -path "$STUBDIR" ! -name 'BACKLOG.md' | grep -c . || true)"
  chk "no temp file left after dedupe-all $mode awk" "$([ "$stray_s" -eq 0 ]; echo $?)" "stray=$stray_s"
  find "$STUBDIR" -maxdepth 1 ! -path "$STUBDIR" ! -name 'BACKLOG.md' -delete 2>/dev/null || true
done

echo "== 7. File mode is preserved and no temp file remains =="
MODEDIR="$REPO/mode-dir"
mkdir -p "$MODEDIR"
B_MODE="$MODEDIR/BACKLOG.md"
new_dup_board "$B_MODE"
chmod 640 "$B_MODE"

BACKLOG_FILE="$B_MODE" "$BASH_BIN" "$BL" set WK-001 claimed >/dev/null
m1="$(file_mode "$B_MODE")"
chk "set preserves 640 file mode" "$([ "$m1" = "640" ]; echo $?)" "got=$m1"

BACKLOG_FILE="$B_MODE" "$BASH_BIN" "$BL" dedupe WK-002 >/dev/null
m2="$(file_mode "$B_MODE")"
chk "dedupe preserves 640 file mode" "$([ "$m2" = "640" ]; echo $?)" "got=$m2"

new_dup_board "$B_MODE"
chmod 640 "$B_MODE"
"$BASH_BIN" "$BL" dedupe-all "$B_MODE" >/dev/null
m3="$(file_mode "$B_MODE")"
chk "dedupe-all preserves 640 file mode" "$([ "$m3" = "640" ]; echo $?)" "got=$m3"

stray_mode="$(find "$MODEDIR" -maxdepth 1 ! -path "$MODEDIR" ! -name 'BACKLOG.md' | grep -c . || true)"
chk "no temporary file left after mode checks" "$([ "$stray_mode" -eq 0 ]; echo $?)" "stray=$stray_mode"

echo
echo "test-board-lock-required: $PASS/$TOTAL passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
