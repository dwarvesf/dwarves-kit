#!/usr/bin/env bash
# shellcheck disable=SC2319  # chk captures the exit status of [ ] tests via $(...; echo $?)
# test-board-lock-required.sh: board rewrite verbs require the shared board lock,
# verify inherited lock descriptors, and replace the board atomically with mode preserved.

set -uo pipefail

KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
BL="$KIT_DIR/lib/board/backlog.sh"
SYNC_LIB="$KIT_DIR/lib/sync"
BASH_BIN="${BASH:-bash}"

PASS=0
FAIL=0
SKIP=0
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

skip() {
  printf '  SKIP %s\n' "$1"
  SKIP=$((SKIP + 1))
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

wait_pid_exit() {
  local pid="$1" max="${2:-150}" i=0
  while kill -0 "$pid" 2>/dev/null; do
    [ "$i" -ge "$max" ] && return 124
    sleep 0.05
    i=$((i + 1))
  done
  return 0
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

echo "== 3. Hand-over without a valid inherited lock descriptor is refused =="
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

# Lock file exists and string carries parent pid, but no lock descriptor is held.
LP_HO="$(lock_path_for "$B_HO")"
: > "$LP_HO"
BACKLOG_LOCK_HELD="$$:${LP_HO}" BACKLOG_FILE="$B_HO" "$BASH_BIN" "$BL" set WK-001 claimed >"$SANDBOX/ho-unlk.out" 2>&1
rc=$?
chk "set refuses pid:path string when unlocked" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
chk "board unchanged when lock file is unlocked" "$(cmp -s "$SANDBOX/ho.orig" "$B_HO"; echo $?)"

# Holder holds lock on board A and passes its fd when targeting board B.
B_OTHER="$REPO/handover-other.md"
new_board "$B_OTHER"
cp "$B_OTHER" "$SANDBOX/ho-other.orig"
BOARD_SYNC_LIB="$SYNC_LIB" python3 - "$B_HO" "$B_OTHER" "$BASH_BIN" "$BL" <<'PY' >"$SANDBOX/ho-other.out" 2>"$SANDBOX/ho-other.err" &
import fcntl, os, subprocess, sys
sys.path.insert(0, os.environ["BOARD_SYNC_LIB"])
from sync_core import board_lock_path
b_held, b_target, sh, bl = sys.argv[1:5]
with open(board_lock_path(b_held), "w") as fh:
    fcntl.flock(fh, fcntl.LOCK_EX)
    env = dict(os.environ, BACKLOG_FILE=b_target, BACKLOG_LOCK_HELD=str(fh.fileno()))
    sys.exit(subprocess.call([sh, bl, "set", "WK-001", "claimed"], env=env, pass_fds=(fh.fileno(),)))
PY
wait_bounded "$!" 150
rc=$?
chk "set refuses lock descriptor held for a different board file" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
chk "other board unchanged after mismatched lock descriptor" "$(cmp -s "$SANDBOX/ho-other.orig" "$B_OTHER"; echo $?)"

# Missing lock file on disk is refused even with an open locked descriptor to an unlinked inode.
B_MISS="$REPO/missing-lock.md"
new_board "$B_MISS"
cp "$B_MISS" "$SANDBOX/miss.orig"
BOARD_SYNC_LIB="$SYNC_LIB" python3 - "$B_MISS" "$BASH_BIN" "$BL" <<'PY' >"$SANDBOX/miss.out" 2>"$SANDBOX/miss.err" &
import fcntl, os, subprocess, sys
sys.path.insert(0, os.environ["BOARD_SYNC_LIB"])
from sync_core import board_lock_path
board, sh, bl = sys.argv[1:4]
lp = board_lock_path(board)
with open(lp, "w") as fh:
    fcntl.flock(fh, fcntl.LOCK_EX)
    os.unlink(lp)
    env = dict(os.environ, BACKLOG_FILE=board, BACKLOG_LOCK_HELD=str(fh.fileno()))
    sys.exit(subprocess.call([sh, bl, "set", "WK-001", "claimed"], env=env, pass_fds=(fh.fileno(),)))
PY
wait_bounded "$!" 150
rc=$?
chk "set refuses unlinked missing lock path" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
chk "board unchanged when lock path is missing" "$(cmp -s "$SANDBOX/miss.orig" "$B_MISS"; echo $?)"

# Hand-over env set while python3 is missing on PATH.
out="$(PATH="$NO_PY_BIN" BACKLOG_LOCK_HELD=1 BACKLOG_FILE="$B_HO" "$BASH_BIN" "$BL" set WK-001 claimed 2>&1)"
rc=$?
chk "set refuses BACKLOG_LOCK_HELD when python3 is absent" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
chk "board unchanged when python3 absent with BACKLOG_LOCK_HELD" "$(cmp -s "$SANDBOX/ho.orig" "$B_HO"; echo $?)"

# Third process holds the lock; caller without the lock descriptor is refused.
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
    for _ in range(400):
        if os.path.exists(stop_flag):
            break
        time.sleep(0.05)
PY
THIRD_PID=$!
for _ in $(seq 1 100); do [ -s "$SENTINEL" ] && break; sleep 0.05; done
HELD_PID="$(cat "$SENTINEL" 2>/dev/null || true)"
chk "third process acquired the board lock" "$([ -n "$HELD_PID" ] && [ "$HELD_PID" != "$$" ]; echo $?)" "held_pid=$HELD_PID"

# Caller passes its own pid and lock path while another process holds the lock.
BACKLOG_LOCK_HELD="$$:${LP_THIRD}" BACKLOG_FILE="$B_THIRD" "$BASH_BIN" "$BL" set WK-001 claimed >"$SANDBOX/t1.out" 2>&1
rc=$?
chk "set refuses caller pid string while another process holds lock" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
BACKLOG_LOCK_HELD="$$:${LP_THIRD}" BACKLOG_FILE="$B_THIRD" "$BASH_BIN" "$BL" dedupe WK-002 >"$SANDBOX/t2.out" 2>&1
rc=$?
chk "dedupe refuses caller pid string while another process holds lock" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
BACKLOG_LOCK_HELD="$$:${LP_THIRD}" "$BASH_BIN" "$BL" dedupe-all "$B_THIRD" >"$SANDBOX/t3.out" 2>&1
rc=$?
chk "dedupe-all refuses caller pid string while another process holds lock" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"

# Caller opens the lock file independently on a separate descriptor while third process holds lock.
BOARD_SYNC_LIB="$SYNC_LIB" python3 - "$B_THIRD" "$LP_THIRD" "$BASH_BIN" "$BL" <<'PY' >/dev/null 2>&1 &
import os, subprocess, sys
board, lp, sh, bl = sys.argv[1:5]
with open(lp, "r") as fh:
    env = dict(os.environ, BACKLOG_FILE=board, BACKLOG_LOCK_HELD=str(fh.fileno()))
    sys.exit(subprocess.call([sh, bl, "set", "WK-001", "claimed"], env=env, pass_fds=(fh.fileno(),)))
PY
wait_bounded "$!" 150
rc=$?
chk "set refuses separate open descriptor while another process holds lock" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
chk "board unchanged while third process holds lock" "$(cmp -s "$SANDBOX/third.orig" "$B_THIRD"; echo $?)"
: > "$STOP_FLAG"
wait_bounded "$THIRD_PID" 50 || true

echo "== 4. Descriptor hand-over, wrappers, dedupe-all target, and board_lock readers =="
B_OK="$REPO/handover-ok.md"
new_dup_board "$B_OK"
BOARD_SYNC_LIB="$SYNC_LIB" python3 - "$B_OK" "$BASH_BIN" "$BL" <<'PY' >"$SANDBOX/ho-ok.out" 2>"$SANDBOX/ho-ok.err" &
import fcntl, os, subprocess, sys
sys.path.insert(0, os.environ["BOARD_SYNC_LIB"])
from sync_core import board_lock, board_lock_path
board, sh, bl = sys.argv[1:4]
lp = board_lock_path(board)
probe = "import fcntl, sys\nwith open(sys.argv[1], 'r') as f:\n    try:\n        fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)\n    except BlockingIOError:\n        sys.exit(0)\nsys.exit(1)\n"
with board_lock(board) as fh:
    if fh is None:
        sys.exit("board_lock did not yield open handle")
    fh.write("lock-sentinel")
    fh.flush()
    lock_fd = fh.fileno()
    env = dict(os.environ, BACKLOG_FILE=board, BACKLOG_LOCK_HELD=str(lock_fd))
    os.chmod(lp, 0o000)
    try:
        r1 = subprocess.call([sh, bl, "set", "WK-001", "claimed"], env=env, pass_fds=(lock_fd,))
        r2 = subprocess.call([sh, bl, "dedupe", "WK-002"], env=env, pass_fds=(lock_fd,))
    finally:
        os.chmod(lp, 0o600)
    p1 = subprocess.call([sys.executable, "-c", probe, lp])
    with open(lp, "r") as check_fh:
        kept = check_fh.read()
    if kept != "lock-sentinel":
        sys.exit(f"lock file modified: {kept!r}")
    sys.exit(r1 or r2 or p1)
PY
wait_bounded "$!" 150
rc=$?
chk "descriptor hand-over succeeds without opening or truncating lock path" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc err=$(cat "$SANDBOX/ho-ok.err")"
chk "descriptor hand-over updated WK-001" "$(grep -qE '^\| WK-001 \|.*claimed' "$B_OK"; echo $?)"
chk "descriptor hand-over deduped WK-002" "$([ "$(grep -cE '^\| WK-002 \|' "$B_OK")" -eq 1 ]; echo $?)"
LP_OK="$(lock_path_for "$B_OK")"
python3 - "$LP_OK" <<'PY'
import fcntl, sys
with open(sys.argv[1], "r") as fh:
    fcntl.flock(fh, fcntl.LOCK_EX | fcntl.LOCK_NB)
PY
chk "lock is free after holder exits" "$?"

# True holder starting the verb through time, a staying shell, env, nice, and timeout/gtimeout passes.
B_WRAP="$REPO/handover-wrappers.md"
new_board "$B_WRAP"
TIME_BIN=""
if [ -x /usr/bin/time ]; then
  TIME_BIN="/usr/bin/time"
else
  TIME_BIN="$(type -P time 2>/dev/null || true)"
fi
TIMEOUT_BIN="$(command -v gtimeout 2>/dev/null || command -v timeout 2>/dev/null || true)"
WRAPPERS_RAN="staying shell, env, nice"
[ -n "$TIME_BIN" ] && WRAPPERS_RAN="time, $WRAPPERS_RAN"
if [ -n "$TIMEOUT_BIN" ]; then
  WRAPPERS_RAN="$WRAPPERS_RAN, $(basename "$TIMEOUT_BIN")"
  EXPECTED_FINAL="shipped"
else
  EXPECTED_FINAL="executing"
fi
BOARD_SYNC_LIB="$SYNC_LIB" python3 - "$B_WRAP" "$BASH_BIN" "$BL" "$TIME_BIN" "$TIMEOUT_BIN" <<'PY' >"$SANDBOX/wrap.out" 2>"$SANDBOX/wrap.err" &
import os, re, subprocess, sys
sys.path.insert(0, os.environ["BOARD_SYNC_LIB"])
from sync_core import board_lock
board, sh, bl, time_bin, timeout_bin = sys.argv[1:6]
with board_lock(board) as fh:
    if fh is None:
        sys.exit("board_lock did not yield open handle")
    lock_fd = fh.fileno()
    env = dict(os.environ, BACKLOG_FILE=board, BACKLOG_LOCK_HELD=str(lock_fd))
    cmds = []
    if time_bin:
        cmds.append(("time", [time_bin, sh, bl, "set", "WK-001", "claimed"], "claimed"))
    cmds.extend([
        ("shell-stays", [sh, "-c", '"$1" "$2" set WK-001 speccing; rc=$?; exit "$rc"', "_", sh, bl], "speccing"),
        ("env", ["env", sh, bl, "set", "WK-001", "validated"], "validated"),
        ("nice", ["nice", "-n", "1", sh, bl, "set", "WK-001", "executing"], "executing"),
    ])
    if timeout_bin:
        cmds.append((os.path.basename(timeout_bin), [timeout_bin, "30", sh, bl, "set", "WK-001", "shipped"], "shipped"))
    for name, cmd, want in cmds:
        res = subprocess.run(cmd, env=env, pass_fds=(lock_fd,), stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        if res.returncode != 0:
            detail = " ".join((res.stderr or res.stdout).split())
            sys.exit(f"wrapper {name} failed with rc={res.returncode}: {detail}")
        with open(board, "r") as bfh:
            content = bfh.read()
        if not re.search(r"^\| WK-001 \|.*\|[ \t]*" + re.escape(want) + r"[ \t]*\|$", content, re.M):
            sys.exit(f"wrapper {name} did not apply state {want}")
PY
wait_bounded "$!" 150
rc=$?
chk "holder hand-over succeeds through $WRAPPERS_RAN" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc err=$(cat "$SANDBOX/wrap.err")"
chk "wrapper hand-overs applied final state ($EXPECTED_FINAL) to WK-001" "$(grep -qE "^\| WK-001 \|.*${EXPECTED_FINAL}" "$B_WRAP"; echo $?)"
[ -n "$TIME_BIN" ] || skip "holder hand-over through time (missing tool: /usr/bin/time)"
[ -n "$TIMEOUT_BIN" ] || skip "holder hand-over through timeout/gtimeout (missing tool: gtimeout/timeout)"

# dedupe-all <file> locks the explicit file argument, not the default BACKLOG_FILE.
B_DEF="$REPO/default-board.md"
B_TGT="$REPO/target-board.md"
new_board "$B_DEF"
new_dup_board "$B_TGT"
cp "$B_TGT" "$SANDBOX/tgt.orig"
BOARD_SYNC_LIB="$SYNC_LIB" python3 - "$B_DEF" "$B_TGT" "$BASH_BIN" "$BL" <<'PY' >"$SANDBOX/da-wrong.out" 2>"$SANDBOX/da-wrong.err" &
import os, subprocess, sys
sys.path.insert(0, os.environ["BOARD_SYNC_LIB"])
from sync_core import board_lock
b_def, b_tgt, sh, bl = sys.argv[1:5]
with board_lock(b_def) as fh:
    if fh is None:
        sys.exit(0)
    lock_fd = fh.fileno()
    env = dict(os.environ, BACKLOG_FILE=b_def, BACKLOG_LOCK_HELD=str(lock_fd))
    sys.exit(subprocess.call([sh, bl, "dedupe-all", b_tgt], env=env, pass_fds=(lock_fd,)))
PY
wait_bounded "$!" 150
rc=$?
chk "dedupe-all <file> refuses lock held for default BACKLOG_FILE" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc"
chk "dedupe-all target unchanged after default-board lock mismatch" "$(cmp -s "$SANDBOX/tgt.orig" "$B_TGT"; echo $?)"

BOARD_SYNC_LIB="$SYNC_LIB" python3 - "$B_DEF" "$B_TGT" "$BASH_BIN" "$BL" <<'PY' >"$SANDBOX/da-right.out" 2>"$SANDBOX/da-right.err" &
import os, subprocess, sys
sys.path.insert(0, os.environ["BOARD_SYNC_LIB"])
from sync_core import board_lock
b_def, b_tgt, sh, bl = sys.argv[1:5]
with board_lock(b_tgt) as fh:
    if fh is None:
        sys.exit("board_lock did not yield open handle")
    lock_fd = fh.fileno()
    env = dict(os.environ, BACKLOG_FILE=b_def, BACKLOG_LOCK_HELD=str(lock_fd))
    sys.exit(subprocess.call([sh, bl, "dedupe-all", b_tgt], env=env, pass_fds=(lock_fd,)))
PY
wait_bounded "$!" 150
rc=$?
chk "dedupe-all <file> succeeds with lock held for target file" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc err=$(cat "$SANDBOX/da-right.err")"
chk "dedupe-all <file> deduped target board" "$([ "$(grep -cE '^\| WK-002 \|' "$B_TGT")" -eq 1 ]; echo $?)"

# board_lock readers in lib stay compatible with the yielded handle.
B_READERS="$REPO/readers-board.md"
new_board "$B_READERS"
BOARD_SYNC_LIB="$SYNC_LIB" KIT_DIR="$KIT_DIR" python3 - "$B_READERS" <<'PY'
import os, sys
sys.path.insert(0, os.environ["BOARD_SYNC_LIB"])
sys.path.insert(0, os.path.join(os.environ["KIT_DIR"], "lib", "board"))
from sync_core import board_lock, board_lock_path
import board_add
import backlog_sync  # noqa: F401
board = sys.argv[1]
# Bare `with board_lock(...)` (as used by board_add, add-backlog, backlog_sync) stays compatible.
with board_lock(board):
    pass
# `with board_lock(...) as fh` yields the open handle for the lock path.
with board_lock(board) as fh:
    assert fh is not None and not fh.closed
    st, lst = os.fstat(fh.fileno()), os.stat(board_lock_path(board))
    assert (st.st_ino, st.st_dev) == (lst.st_ino, lst.st_dev)
assert fh.closed
ids = board_add.add_rows(board, [{"title": "Reader compatibility row"}])
assert ids == ["WK-004"], ids
PY
chk "board_lock readers in lib stay compatible with yielded handle" "$?"

# Legitimately empty board is accepted by dedupe-all and _replace_board.
B_EMPTY="$REPO/empty-board.md"
: > "$B_EMPTY"
chmod 640 "$B_EMPTY"
out="$("$BASH_BIN" "$BL" dedupe-all "$B_EMPTY" 2>&1)"
rc=$?
chk "dedupe-all accepts legitimately empty board" "$([ "$rc" -eq 0 ] && [ ! -s "$B_EMPTY" ]; echo $?)" "rc=$rc out=$out"
EMPTY_TMP="$SANDBOX/empty.tmp"
: > "$EMPTY_TMP"
"$BASH_BIN" -c 'source "$1" states >/dev/null && _replace_board "$2" "$3"' _ "$BL" "$EMPTY_TMP" "$B_EMPTY"
rc=$?
chk "_replace_board accepts empty rewrite of legitimately empty board" "$([ "$rc" -eq 0 ] && [ "$(file_mode "$B_EMPTY")" = "640" ]; echo $?)" "rc=$rc"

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

echo "== 7. File mode (including symlinks) and unique temp names are preserved =="
MODEDIR="$REPO/mode-dir"
mkdir -p "$MODEDIR"
B_MODE="$MODEDIR/BACKLOG.md"
new_dup_board "$B_MODE"
chmod 640 "$B_MODE"
printf 'keep-sentinel\n' > "$B_MODE.tmp"

BACKLOG_FILE="$B_MODE" "$BASH_BIN" "$BL" set WK-001 claimed >/dev/null
m1="$(file_mode "$B_MODE")"
chk "set preserves 640 file mode" "$([ "$m1" = "640" ]; echo $?)" "got=$m1"
chk "set uses unique temp name and leaves pre-existing .tmp intact" "$([ -f "$B_MODE.tmp" ] && [ "$(cat "$B_MODE.tmp")" = "keep-sentinel" ]; echo $?)"

BACKLOG_FILE="$B_MODE" "$BASH_BIN" "$BL" dedupe WK-002 >/dev/null
m2="$(file_mode "$B_MODE")"
chk "dedupe preserves 640 file mode" "$([ "$m2" = "640" ]; echo $?)" "got=$m2"
chk "dedupe uses unique temp name and leaves pre-existing .tmp intact" "$([ -f "$B_MODE.tmp" ] && [ "$(cat "$B_MODE.tmp")" = "keep-sentinel" ]; echo $?)"

new_dup_board "$B_MODE"
chmod 640 "$B_MODE"
"$BASH_BIN" "$BL" dedupe-all "$B_MODE" >/dev/null
m3="$(file_mode "$B_MODE")"
chk "dedupe-all preserves 640 file mode" "$([ "$m3" = "640" ]; echo $?)" "got=$m3"
chk "dedupe-all uses unique temp name and leaves pre-existing .tmp intact" "$([ -f "$B_MODE.tmp" ] && [ "$(cat "$B_MODE.tmp")" = "keep-sentinel" ]; echo $?)"

rm -f "$B_MODE.tmp"
stray_mode="$(find "$MODEDIR" -maxdepth 1 ! -path "$MODEDIR" ! -name 'BACKLOG.md' | grep -c . || true)"
chk "no temporary file left after mode checks" "$([ "$stray_mode" -eq 0 ]; echo $?)" "stray=$stray_mode"

# Symlinked board keeps target file's 640 mode, not the symlink's own mode.
LINKDIR="$REPO/link-dir"
mkdir -p "$LINKDIR"
B_LINK_REAL="$LINKDIR/real-board.md"
B_LINK="$LINKDIR/BACKLOG.md"
new_board "$B_LINK_REAL"
chmod 640 "$B_LINK_REAL"
ln -s "$B_LINK_REAL" "$B_LINK"
BACKLOG_FILE="$B_LINK" "$BASH_BIN" "$BL" set WK-001 claimed >/dev/null
m_link="$(file_mode "$B_LINK")"
chk "set reads mode by following symlink target (640)" "$([ "$m_link" = "640" ]; echo $?)" "got=$m_link"

echo "== 8. Lock stays held if holder exits on TERM or KILL while verb runs =="
PAUSE_AWK_BIN="$SANDBOX/pause-awk-bin"
mkdir -p "$PAUSE_AWK_BIN"
cat > "$PAUSE_AWK_BIN/awk" <<EOF
#!/usr/bin/env bash
case " \$* " in
  *" -v OFS=| "*)
    if [ -n "\${PAUSE_READY_FILE:-}" ] && [ -n "\${PAUSE_GO_FILE:-}" ]; then
      if [ "\${PAUSE_IGNORE_INT:-0}" = "1" ]; then
        trap '' INT
      else
        trap '[ -z "\${PAUSE_INT_DELAY:-}" ] || sleep "\$PAUSE_INT_DELAY"; trap - INT; kill -INT \$\$' INT
      fi
      "$REAL_AWK" "\$@"
      rc=\$?
      holder_pid="\$(ps -o ppid= -p "\$PPID" | tr -d ' ')"
      printf '%s %s\n' "\$PPID" "\$holder_pid" > "\$PAUSE_READY_FILE.tmp" && mv -f "\$PAUSE_READY_FILE.tmp" "\$PAUSE_READY_FILE"
      i=0
      while [ ! -e "\$PAUSE_GO_FILE" ] && [ "\$i" -lt 200 ]; do
        sleep 0.05
        i=\$((i + 1))
      done
      exit "\$rc"
    fi
    ;;
esac
exec "$REAL_AWK" "\$@"
EOF
chmod +x "$PAUSE_AWK_BIN/awk"

for sig in TERM KILL; do
  B_KILL="$REPO/holder-kill-${sig}.md"
  new_board "$B_KILL"
  READY_F="$SANDBOX/ready-${sig}"
  GO_F="$SANDBOX/go-${sig}"
  rm -f "$READY_F" "$GO_F"

  PATH="$PAUSE_AWK_BIN:$PATH" PAUSE_READY_FILE="$READY_F" PAUSE_GO_FILE="$GO_F" \
    BACKLOG_FILE="$B_KILL" "$BASH_BIN" "$BL" set WK-001 claimed \
    >"$SANDBOX/kill-${sig}.out" 2>"$SANDBOX/kill-${sig}.err" &
  OUTER_PID=$!

  for _ in $(seq 1 100); do [ -s "$READY_F" ] && break; sleep 0.05; done
  read -r INNER_PID HOLDER_PID < "$READY_F" 2>/dev/null || { INNER_PID=""; HOLDER_PID=""; }
  chk "holder-$sig test captured inner and holder pids" "$([ -n "$INNER_PID" ] && [ -n "$HOLDER_PID" ]; echo $?)" "inner=$INNER_PID holder=$HOLDER_PID"

  kill "-$sig" "$HOLDER_PID" 2>/dev/null || true
  wait_pid_exit "$HOLDER_PID" 100 || true
  wait_bounded "$OUTER_PID" 100 || true

  BACKLOG_FILE="$B_KILL" "$BASH_BIN" "$BL" add "Row added after holder $sig" \
    >"$SANDBOX/add-${sig}.out" 2>"$SANDBOX/add-${sig}.err" &
  ADD_PID=$!
  sleep 0.3
  add_blocked=1
  kill -0 "$ADD_PID" 2>/dev/null && add_blocked=0
  chk "concurrent add waits while verb runs after holder $sig" "$add_blocked"

  : > "$GO_F"
  wait_pid_exit "$INNER_PID" 100 || true
  wait_bounded "$ADD_PID" 150
  add_rc=$?
  chk "concurrent add completes after verb exits (holder $sig)" "$([ "$add_rc" -eq 0 ]; echo $?)" "rc=$add_rc"
  chk "verb update survives holder $sig" "$(grep -qE '^\| WK-001 \|.*claimed' "$B_KILL"; echo $?)"
  chk "row added after holder $sig is not lost" "$(grep -q "Row added after holder $sig" "$B_KILL"; echo $?)"
done

echo "== 9. Child starts when caller gives bash another process name =="
B_ARGV0="$REPO/argv0.md"
new_board "$B_ARGV0"
out="$(BACKLOG_FILE="$B_ARGV0" "$BASH_BIN" -c 'exec -a /nonexistent/mybash "$1" "$2" set WK-001 claimed' _ "$BASH_BIN" "$BL" 2>&1)"
rc=$?
chk "set succeeds when exec -a sets nonexistent path in BASH" "$([ "$rc" -eq 0 ] && grep -qE '^\| WK-001 \|.*claimed' "$B_ARGV0"; echo $?)" "rc=$rc out=$out"

out="$(BACKLOG_FILE="$B_ARGV0" "$BASH_BIN" -c 'exec -a not-a-real-bash "$1" "$2" set WK-002 claimed' _ "$BASH_BIN" "$BL" 2>&1)"
rc=$?
chk "set succeeds when exec -a sets bare name in argv0" "$([ "$rc" -eq 0 ] && grep -qE '^\| WK-002 \|.*claimed' "$B_ARGV0"; echo $?)" "rc=$rc out=$out"

echo "== 10. Temp file beside board is removed on TERM, INT, and HUP =="
for sig in TERM INT HUP; do
  SIGDIR="$REPO/sig-${sig}"
  mkdir -p "$SIGDIR"
  B_SIG="$SIGDIR/BACKLOG.md"
  new_board "$B_SIG"
  cp "$B_SIG" "$SANDBOX/sig-${sig}.orig"
  S_READY="$SANDBOX/sig-ready-${sig}"
  S_GO="$SANDBOX/sig-go-${sig}"
  rm -f "$S_READY" "$S_GO"

  sig_err="$(python3 - "$sig" "$B_SIG" "$SIGDIR" "$PAUSE_AWK_BIN" "$BASH_BIN" "$BL" "$S_READY" "$S_GO" <<'PY' 2>&1
import os, signal, subprocess, sys, time
sig_name, board, sigdir, awk_bin, sh, bl, ready_f, go_f = sys.argv[1:9]
sig_num = getattr(signal, f"SIG{sig_name}")
for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
    signal.signal(s, signal.SIG_DFL)
env = dict(os.environ, PATH=f"{awk_bin}:{os.environ.get('PATH', '')}",
           PAUSE_READY_FILE=ready_f, PAUSE_GO_FILE=go_f, BACKLOG_FILE=board)
p = subprocess.Popen([sh, bl, "set", "WK-001", "claimed"], env=env,
                     start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
try:
    for _ in range(100):
        if os.path.exists(ready_f) and os.path.getsize(ready_f) > 0:
            break
        time.sleep(0.05)
    if not os.path.exists(ready_f):
        sys.exit("ready file never appeared")
    inner_pid = int(open(ready_f).read().split()[0])
    tmps_before = [x for x in os.listdir(sigdir) if x != "BACKLOG.md"]
    if not tmps_before:
        sys.exit("no temp file observed before signal")
    os.killpg(p.pid, sig_num)
    rc = p.wait(timeout=10)
    inner_exited = False
    for _ in range(200):
        try:
            os.kill(inner_pid, 0)
        except ProcessLookupError:
            inner_exited = True
            break
        time.sleep(0.05)
    if not inner_exited:
        sys.exit("inner process still alive after signal")
    if rc == 0:
        sys.exit("expected non-zero exit after signal")
finally:
    try:
        os.killpg(p.pid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        # macOS XNU can return EPERM when signaling a pgid whose remaining members are exiting.
        pass
    try:
        p.wait(timeout=2)
    except Exception:
        pass
PY
  )"
  rc=$?
  sig_err="$(printf '%s' "$sig_err" | tr '\n' ' ')"
  stray_sig="$(find "$SIGDIR" -maxdepth 1 ! -path "$SIGDIR" ! -name 'BACKLOG.md' | grep -c . || true)"
  chk "verb exits non-zero on SIG${sig}" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc${sig_err:+ err=$sig_err}"
  chk "board unchanged after SIG${sig}" "$(cmp -s "$SANDBOX/sig-${sig}.orig" "$B_SIG"; echo $?)"
  chk "temp file beside board removed on SIG${sig}" "$([ "$stray_sig" -eq 0 ]; echo $?)" "stray=$stray_sig"
done

# SIGINT with slow child wind-down: lock wrapper must wait for inner verb cleanup instead of SIGKILLing it.
SIGDIR_SLOW="$REPO/sig-INT-slow"
mkdir -p "$SIGDIR_SLOW"
B_SIG_SLOW="$SIGDIR_SLOW/BACKLOG.md"
new_board "$B_SIG_SLOW"
cp "$B_SIG_SLOW" "$SANDBOX/sig-INT-slow.orig"
S_READY_SLOW="$SANDBOX/sig-ready-INT-slow"
S_GO_SLOW="$SANDBOX/sig-go-INT-slow"
rm -f "$S_READY_SLOW" "$S_GO_SLOW"
sig_err="$(python3 - "$B_SIG_SLOW" "$SIGDIR_SLOW" "$PAUSE_AWK_BIN" "$BASH_BIN" "$BL" "$S_READY_SLOW" "$S_GO_SLOW" <<'PY' 2>&1
import os, signal, subprocess, sys, time
board, sigdir, awk_bin, sh, bl, ready_f, go_f = sys.argv[1:8]
for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
    signal.signal(s, signal.SIG_DFL)
env = dict(os.environ, PATH=f"{awk_bin}:{os.environ.get('PATH', '')}",
           PAUSE_READY_FILE=ready_f, PAUSE_GO_FILE=go_f, PAUSE_INT_DELAY="0.4", BACKLOG_FILE=board)
p = subprocess.Popen([sh, bl, "set", "WK-001", "claimed"], env=env,
                     start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
try:
    for _ in range(100):
        if os.path.exists(ready_f) and os.path.getsize(ready_f) > 0:
            break
        time.sleep(0.05)
    if not os.path.exists(ready_f):
        sys.exit("ready file never appeared")
    inner_pid = int(open(ready_f).read().split()[0])
    os.killpg(p.pid, signal.SIGINT)
    rc = p.wait(timeout=10)
    inner_exited = False
    for _ in range(200):
        try:
            os.kill(inner_pid, 0)
        except ProcessLookupError:
            inner_exited = True
            break
        time.sleep(0.05)
    if not inner_exited:
        sys.exit("inner process still alive after slow SIGINT")
    if rc == 0:
        sys.exit("expected non-zero exit after slow SIGINT")
finally:
    try:
        os.killpg(p.pid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        # macOS XNU can return EPERM when signaling a pgid whose remaining members are exiting.
        pass
    try:
        p.wait(timeout=2)
    except Exception:
        pass
PY
)"
rc=$?
sig_err="$(printf '%s' "$sig_err" | tr '\n' ' ')"
stray_slow="$(find "$SIGDIR_SLOW" -maxdepth 1 ! -path "$SIGDIR_SLOW" ! -name 'BACKLOG.md' | grep -c . || true)"
chk "verb exits non-zero on SIGINT during slow child wind-down" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc${sig_err:+ err=$sig_err}"
chk "board unchanged after SIGINT during slow child wind-down" "$(cmp -s "$SANDBOX/sig-INT-slow.orig" "$B_SIG_SLOW"; echo $?)"
chk "temp file beside board removed on SIGINT during slow child wind-down" "$([ "$stray_slow" -eq 0 ]; echo $?)" "stray=$stray_slow"

# Child ignoring SIGINT: first SIGINT still lets child clean up, second SIGINT ends the wrapper promptly.
SIGDIR_IGN="$REPO/sig-INT-ignore"
mkdir -p "$SIGDIR_IGN"
B_SIG_IGN="$SIGDIR_IGN/BACKLOG.md"
new_board "$B_SIG_IGN"
cp "$B_SIG_IGN" "$SANDBOX/sig-INT-ignore.orig"
S_READY_IGN="$SANDBOX/sig-ready-INT-ignore"
S_GO_IGN="$SANDBOX/sig-go-INT-ignore"
rm -f "$S_READY_IGN" "$S_GO_IGN"
sig_err="$(python3 - "$B_SIG_IGN" "$SIGDIR_IGN" "$PAUSE_AWK_BIN" "$BASH_BIN" "$BL" "$S_READY_IGN" "$S_GO_IGN" <<'PY' 2>&1
import os, signal, subprocess, sys, time
board, sigdir, awk_bin, sh, bl, ready_f, go_f = sys.argv[1:8]
for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
    signal.signal(s, signal.SIG_DFL)
env = dict(os.environ, PATH=f"{awk_bin}:{os.environ.get('PATH', '')}",
           PAUSE_READY_FILE=ready_f, PAUSE_GO_FILE=go_f, PAUSE_IGNORE_INT="1", BACKLOG_FILE=board)
p = subprocess.Popen([sh, bl, "set", "WK-001", "claimed"], env=env,
                     start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
try:
    for _ in range(100):
        if os.path.exists(ready_f) and os.path.getsize(ready_f) > 0:
            break
        time.sleep(0.05)
    if not os.path.exists(ready_f):
        sys.exit("ready file never appeared")
    inner_pid = int(open(ready_f).read().split()[0])
    os.killpg(p.pid, signal.SIGINT)
    time.sleep(0.5)
    if p.poll() is not None:
        sys.exit(f"wrapper exited on first SIGINT (rc={p.returncode})")
    os.killpg(p.pid, signal.SIGINT)
    try:
        rc = p.wait(timeout=3)
    except subprocess.TimeoutExpired:
        sys.exit("wrapper stayed blocked after second SIGINT")
    if rc == 0:
        sys.exit("expected non-zero exit after second SIGINT")
    open(go_f, "w").close()
    inner_exited = False
    for _ in range(100):
        try:
            os.kill(inner_pid, 0)
        except ProcessLookupError:
            inner_exited = True
            break
        time.sleep(0.05)
    if not inner_exited:
        sys.exit("inner process still alive after child released")
finally:
    try:
        os.killpg(p.pid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        # macOS XNU can return EPERM when signaling a pgid whose remaining members are exiting.
        pass
    try:
        p.wait(timeout=2)
    except Exception:
        pass
PY
)"
rc=$?
sig_err="$(printf '%s' "$sig_err" | tr '\n' ' ')"
stray_ign="$(find "$SIGDIR_IGN" -maxdepth 1 ! -path "$SIGDIR_IGN" ! -name 'BACKLOG.md' | grep -c . || true)"
chk "second SIGINT ends lock wrapper promptly when child ignores SIGINT" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc${sig_err:+ err=$sig_err}"
chk "board unchanged after second SIGINT on SIGINT-ignoring child" "$(cmp -s "$SANDBOX/sig-INT-ignore.orig" "$B_SIG_IGN"; echo $?)"
chk "temp file removed when SIGINT-ignoring child finishes" "$([ "$stray_ign" -eq 0 ]; echo $?)" "stray=$stray_ign"

# SIGINT arriving right as mktemp creates the temp file: cleanup trap must already be installed.
MKTEMP_SIGINT_BIN="$SANDBOX/mktemp-sigint-bin"
mkdir -p "$MKTEMP_SIGINT_BIN"
REAL_MKTEMP="$(command -v "mktemp")"
cat > "$MKTEMP_SIGINT_BIN/mktemp" <<EOF
#!/usr/bin/env bash
case "\${1:-}" in
  "\${MKTEMP_SIGINT_PREFIX:-/nonexistent}"*)
    trap '' INT
    out="\$("$REAL_MKTEMP" "\$@")"
    kill -INT 0 2>/dev/null || true
    printf '%s\n' "\$out"
    exit 0
    ;;
esac
exec "$REAL_MKTEMP" "\$@"
EOF
chmod +x "$MKTEMP_SIGINT_BIN/mktemp"

SIGDIR_MK="$REPO/sig-INT-mktemp"
mkdir -p "$SIGDIR_MK"
B_SIG_MK="$SIGDIR_MK/BACKLOG.md"
new_board "$B_SIG_MK"
cp "$B_SIG_MK" "$SANDBOX/sig-INT-mktemp.orig"
sig_err="$(python3 - "$B_SIG_MK" "$MKTEMP_SIGINT_BIN" "$BASH_BIN" "$BL" <<'PY' 2>&1
import os, signal, subprocess, sys
board, mk_bin, sh, bl = sys.argv[1:5]
for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
    signal.signal(s, signal.SIG_DFL)
env = dict(os.environ, PATH=f"{mk_bin}:{os.environ.get('PATH', '')}",
           MKTEMP_SIGINT_PREFIX=f"{board}.tmp.", BACKLOG_FILE=board)
p = subprocess.Popen([sh, bl, "set", "WK-001", "claimed"], env=env,
                     start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
try:
    rc = p.wait(timeout=10)
    if rc == 0:
        sys.exit("expected non-zero exit when SIGINT hits during mktemp")
finally:
    try:
        os.killpg(p.pid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        # macOS XNU can return EPERM when signaling a pgid whose remaining members are exiting.
        pass
    try:
        p.wait(timeout=2)
    except Exception:
        pass
PY
)"
rc=$?
sig_err="$(printf '%s' "$sig_err" | tr '\n' ' ')"
stray_mk="$(find "$SIGDIR_MK" -maxdepth 1 ! -path "$SIGDIR_MK" ! -name 'BACKLOG.md' | grep -c . || true)"
chk "verb exits non-zero when SIGINT lands during mktemp" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc${sig_err:+ err=$sig_err}"
chk "board unchanged when SIGINT lands during mktemp" "$(cmp -s "$SANDBOX/sig-INT-mktemp.orig" "$B_SIG_MK"; echo $?)"
chk "temp file removed when SIGINT lands right after mktemp creates it" "$([ "$stray_mk" -eq 0 ]; echo $?)" "stray=$stray_mk"

echo "== 11. No-op python3 exiting 0 without running reports failure =="
NOOP_PY_BIN="$SANDBOX/noop-py-bin"
mkdir -p "$NOOP_PY_BIN"
cat > "$NOOP_PY_BIN/python3" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$NOOP_PY_BIN/python3"

B_NOOP="$REPO/noop-py.md"
new_dup_board "$B_NOOP"
cp "$B_NOOP" "$SANDBOX/noop.orig"

out="$(PATH="$NOOP_PY_BIN:$PATH" BACKLOG_FILE="$B_NOOP" "$BASH_BIN" "$BL" set WK-001 claimed 2>&1)"
rc=$?
chk "set fails when python3 exits 0 without running" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc out=$out"

out="$(PATH="$NOOP_PY_BIN:$PATH" BACKLOG_FILE="$B_NOOP" "$BASH_BIN" "$BL" dedupe WK-002 2>&1)"
rc=$?
chk "dedupe fails when python3 exits 0 without running" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc out=$out"

out="$(PATH="$NOOP_PY_BIN:$PATH" "$BASH_BIN" "$BL" dedupe-all "$B_NOOP" 2>&1)"
rc=$?
chk "dedupe-all fails when python3 exits 0 without running" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc out=$out"

out="$(PATH="$NOOP_PY_BIN:$PATH" BACKLOG_LOCK_HELD=3 BACKLOG_FILE="$B_NOOP" "$BASH_BIN" "$BL" set WK-001 claimed 2>&1)"
rc=$?
chk "child set fails when python3 exits 0 without running" "$([ "$rc" -ne 0 ]; echo $?)" "rc=$rc out=$out"
chk "board unchanged after no-op python3 attempts" "$(cmp -s "$SANDBOX/noop.orig" "$B_NOOP"; echo $?)"

echo
if [ "$SKIP" -gt 0 ]; then
  echo "test-board-lock-required: $PASS/$TOTAL passed, $FAIL failed, $SKIP skipped"
else
  echo "test-board-lock-required: $PASS/$TOTAL passed, $FAIL failed"
fi
[ "$FAIL" -eq 0 ]
