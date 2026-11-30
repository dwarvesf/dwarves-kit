#!/usr/bin/env bash
# Unit and stress tests for lib/goal/goal-lock.sh.
# Verifies kernel flock exclusion, time-bounded waits, tool fallbacks, signals, and fd inheritance.
set -uo pipefail

KIT_DIR="${KIT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
LOCK_LIB="$KIT_DIR/lib/goal/goal-lock.sh"
BASH_BIN="${BASH:-/bin/bash}"
FAILED=0
BG_PIDS=()

pass() { printf 'PASS %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; FAILED=$((FAILED + 1)); }

SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/kit-goal-lock.XXXXXX")" || exit 1
MAIN_PID="$$"
cleanup() {
  [ "$(sh -c 'echo $PPID')" = "$MAIN_PID" ] || return 0
  local p
  for p in "${BG_PIDS[@]+"${BG_PIDS[@]}"}"; do
    kill -9 "$p" 2>/dev/null || true
    wait "$p" 2>/dev/null || true
  done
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
export CHROME=/nonexistent
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME"
git config --file "$GIT_CONFIG_GLOBAL" user.name "Test Runner"
git config --file "$GIT_CONFIG_GLOBAL" user.email "test@example.invalid"

PERL_BIN="$(command -v perl || true)"

now_ms() {
  "$PERL_BIN" -MTime::HiRes=time -e 'printf "%d\n", time() * 1000'
}

inode_of() {
  local i
  [ -e "$1" ] || [ -L "$1" ] || return 1
  i="$(stat -c %i "$1" 2>/dev/null || true)"
  case "$i" in ''|*[!0-9]*) i="$(stat -f %i "$1" 2>/dev/null || true)" ;; esac
  case "$i" in ''|*[!0-9]*) return 1 ;; *) printf '%s\n' "$i" ;; esac
}

# Run a command with a bounded wall timeout in tenths of a second.
spawn_timed() {
  local limit_ds="$1" out="$2" err="$3"; shift 3
  (
    "$@" >"$out" 2>"$err" &
    local cp=$! t=0
    while kill -0 "$cp" 2>/dev/null; do
      if [ "$t" -ge "$limit_ds" ]; then
        kill -9 "$cp" 2>/dev/null || true
        wait "$cp" 2>/dev/null || true
        exit 124
      fi
      sleep 0.1
      t=$((t + 1))
    done
    wait "$cp"
  ) &
  RUN_PID=$!
}

# Hold an exclusive flock(2) directly via perl (independent of goal_lock).
start_raw_holder() {
  local lf="$1" ready="$2"
  "$PERL_BIN" -MFcntl=:flock -e '
    open(my $f, ">>", $ARGV[0]) or exit 2;
    flock($f, LOCK_EX|LOCK_NB) or exit 3;
    open(my $r, ">", $ARGV[1]) or exit 4;
    close($r);
    sleep 30;
  ' "$lf" "$ready" &
  RAW_PID=$!
  BG_PIDS+=("$RAW_PID")
  local i=0
  while [ ! -e "$ready" ] && [ "$i" -lt 80 ]; do sleep 0.05; i=$((i + 1)); done
}

# Hold a lock via goal_lock itself (catches shared-mode locks).
start_lib_holder() {
  local lf="$1" ready="$2"
  "$BASH_BIN" -c '
    set -euo pipefail
    . "$1"
    goal_lock "$2"
    exec "$4" -e '\''$SIG{INT}="DEFAULT"; $SIG{HUP}="DEFAULT"; $SIG{TERM}="DEFAULT"; open(my $r, ">", $ARGV[0]) or exit 4; close($r); sleep 30;'\'' "$3"
  ' _ "$LOCK_LIB" "$lf" "$ready" "$PERL_BIN" >/dev/null 2>&1 &
  LIB_PID=$!
  BG_PIDS+=("$LIB_PID")
  local i=0
  while [ ! -e "$ready" ] && [ "$i" -lt 80 ]; do sleep 0.05; i=$((i + 1)); done
}

stop_pid() {
  kill -9 "$1" 2>/dev/null || true
  wait "$1" 2>/dev/null || true
}

# Build a bin directory containing standard tools except excluded names.
make_restricted_bin() {
  local dir="$1"; shift
  mkdir -p "$dir"
  local cmd path skip excl
  for cmd in mkdir sleep cat rm mv chmod stat awk grep sed cut date git env; do
    skip=0
    for excl in "$@"; do
      [ "$cmd" = "$excl" ] && skip=1
    done
    [ "$skip" -eq 1 ] && continue
    path="$(command -v "$cmd" 2>/dev/null || true)"
    [ -n "$path" ] && ln -sf "$path" "$dir/$cmd"
  done
  if [ "$#" -eq 0 ] || [ "$1" != "perl" ]; then
    local want_perl=1
    for excl in "$@"; do [ "$excl" = "perl" ] && want_perl=0; done
    [ "$want_perl" -eq 1 ] && [ -n "$PERL_BIN" ] && ln -sf "$PERL_BIN" "$dir/perl"
  fi
}

# ---- 1. library exists and enforces mutual exclusion across concurrent callers ----
if [ ! -f "$LOCK_LIB" ]; then
  fail "lib/goal/goal-lock.sh missing"
  echo "test-goal-lock: $FAILED case(s) failed"
  exit "$FAILED"
fi

lf="$SANDBOX/mutex.lock"
active="$SANDBOX/mutex.active"
overlap="$SANDBOX/mutex.overlap"
count_file="$SANDBOX/mutex.count"
printf '0\n' > "$count_file"
bad=0
r=1
while [ "$r" -le 12 ]; do
  spawn_timed 100 "$SANDBOX/m1-$r.out" "$SANDBOX/m1-$r.err" "$BASH_BIN" -c '
    set -euo pipefail
    . "$1"
    goal_lock "$2"
    if [ -e "$3" ]; then : > "$4"; fi
    : > "$3"
    sleep 0.03
    n="$(cat "$5")"; printf "%d\n" "$((n + 1))" > "$5"
    rm -f "$3"
  ' _ "$LOCK_LIB" "$lf" "$active" "$overlap" "$count_file"
  p1=$RUN_PID
  spawn_timed 100 "$SANDBOX/m2-$r.out" "$SANDBOX/m2-$r.err" "$BASH_BIN" -c '
    set -euo pipefail
    . "$1"
    goal_lock "$2"
    if [ -e "$3" ]; then : > "$4"; fi
    : > "$3"
    sleep 0.03
    n="$(cat "$5")"; printf "%d\n" "$((n + 1))" > "$5"
    rm -f "$3"
  ' _ "$LOCK_LIB" "$lf" "$active" "$overlap" "$count_file"
  p2=$RUN_PID
  rc1=0; wait "$p1" || rc1=$?
  rc2=0; wait "$p2" || rc2=$?
  if [ "$rc1" -ne 0 ] || [ "$rc2" -ne 0 ] || [ -e "$overlap" ]; then
    bad=$((bad + 1))
  fi
  r=$((r + 1))
done
final_count="$(cat "$count_file")"
if [ "$bad" -eq 0 ] && [ "$final_count" -eq 24 ] && [ -f "$lf" ]; then
  pass "mutual exclusion across 12 concurrent pairs (count=24, zero overlap, lock file kept)"
else
  fail "mutual exclusion failed (bad=$bad count=$final_count lock=$([ -f "$lf" ] && echo present || echo missing))"
fi

# ---- 2. lock file stays in place with same inode, never removed or replaced ----
lf="$SANDBOX/reboot.lock"
: > "$lf"
touch -t 202001010000 "$lf"
ino_before="$(inode_of "$lf" || echo missing)"
t0="$(now_ms)"
spawn_timed 50 "$SANDBOX/reb.out" "$SANDBOX/reb.err" "$BASH_BIN" -c '
  set -euo pipefail
  . "$1"
  goal_lock "$2"
  echo OK
' _ "$LOCK_LIB" "$lf"
rc=0; wait "$RUN_PID" || rc=$?
t1="$(now_ms)"
elapsed=$((t1 - t0))
ino_after="$(inode_of "$lf" || echo gone)"
if [ "$rc" -eq 0 ] && [ -f "$lf" ] && [ "$ino_before" != "missing" ] && [ "$ino_before" = "$ino_after" ] && [ "$elapsed" -lt 5000 ]; then
  pass "old plain lock file taken at once (${elapsed}ms) with inode preserved"
else
  fail "old plain lock file failed (rc=$rc elapsed=${elapsed}ms before=$ino_before after=$ino_after)"
fi

# ---- 3. live holder via goal_lock: refused after bound, not before 80 percent ----
lf="$SANDBOX/bound-lib.lock"
start_lib_holder "$lf" "$SANDBOX/bound-lib.ready"
if [ ! -e "$SANDBOX/bound-lib.ready" ]; then
  stop_pid "$LIB_PID"
  fail "live lib holder failed to acquire lock"
else
  t0="$(now_ms)"
  spawn_timed 80 "$SANDBOX/bl.out" "$SANDBOX/bl.err" env GOAL_LOCK_TIMEOUT=2 "$BASH_BIN" -c '
    set -euo pipefail
    . "$1"
    goal_lock "$2"
    echo ENTERED
  ' _ "$LOCK_LIB" "$lf"
  rc=0; wait "$RUN_PID" || rc=$?
  t1="$(now_ms)"
  stop_pid "$LIB_PID"
  elapsed=$((t1 - t0))
  err_lines="$(wc -l < "$SANDBOX/bl.err" | tr -d ' ')"
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 124 ] && [ ! -s "$SANDBOX/bl.out" ] \
     && [ "$err_lines" -eq 1 ] && [ "$elapsed" -ge 1600 ] && [ "$elapsed" -le 5000 ]; then
    pass "live goal_lock holder refuses contender after bound (${elapsed}ms >= 1600ms, 1 error line)"
  else
    fail "live goal_lock holder bound failed (rc=$rc elapsed=${elapsed}ms err_lines=$err_lines err=$(cat "$SANDBOX/bl.err"))"
  fi
fi

# ---- 4. live holder via independent perl flock on exact path (catches wrong lock file) ----
lf="$SANDBOX/bound-raw.lock"
start_raw_holder "$lf" "$SANDBOX/bound-raw.ready"
if [ ! -e "$SANDBOX/bound-raw.ready" ]; then
  stop_pid "$RAW_PID"
  fail "raw perl holder failed to acquire lock"
else
  t0="$(now_ms)"
  spawn_timed 80 "$SANDBOX/br.out" "$SANDBOX/br.err" env GOAL_LOCK_TIMEOUT=2 "$BASH_BIN" -c '
    set -euo pipefail
    . "$1"
    goal_lock "$2"
    echo ENTERED
  ' _ "$LOCK_LIB" "$lf"
  rc=0; wait "$RUN_PID" || rc=$?
  t1="$(now_ms)"
  stop_pid "$RAW_PID"
  elapsed=$((t1 - t0))
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 124 ] && [ ! -s "$SANDBOX/br.out" ] \
     && [ "$elapsed" -ge 1600 ] && [ "$elapsed" -le 5000 ]; then
    pass "raw perl flock on exact lock file blocks goal_lock (${elapsed}ms)"
  else
    fail "raw perl flock contention failed (rc=$rc elapsed=${elapsed}ms out=$(cat "$SANDBOX/br.out"))"
  fi
fi

# ---- 5. time-based bound under slow flock stub (catches count-of-tries loop) ----
slow_bin="$SANDBOX/bin-slow"
make_restricted_bin "$slow_bin"
cat > "$slow_bin/flock" <<EOF
#!$BASH_BIN
sleep 0.35
exit 1
EOF
chmod +x "$slow_bin/flock"
lf="$SANDBOX/slow.lock"
t0="$(now_ms)"
spawn_timed 80 "$SANDBOX/slow.out" "$SANDBOX/slow.err" env PATH="$slow_bin" GOAL_LOCK_TIMEOUT=2 "$BASH_BIN" -c '
  set -euo pipefail
  . "$1"
  goal_lock "$2"
' _ "$LOCK_LIB" "$lf"
rc=0; wait "$RUN_PID" || rc=$?
t1="$(now_ms)"
elapsed=$((t1 - t0))
if [ "$rc" -ne 0 ] && [ "$rc" -ne 124 ] && [ "$elapsed" -ge 1600 ] && [ "$elapsed" -le 5500 ]; then
  pass "time bound holds under slow flock contention (${elapsed}ms, not a try count)"
else
  fail "time bound under slow contention failed (rc=$rc elapsed=${elapsed}ms)"
fi

# ---- 6. flock(1) present (stub calling perl) and flock(1) absent (perl fallback) ----
flock_bin="$SANDBOX/bin-flock"
make_restricted_bin "$flock_bin"
cat > "$flock_bin/flock" <<EOF
#!$BASH_BIN
: >> "$SANDBOX/flock-stub.called"
[ "\${1:-}" = "-n" ] && [ "\${2:-}" = "9" ] || exit 2
exec "$PERL_BIN" -MFcntl=:flock -e 'open(my \$f, ">&=", 9) or exit 3; exit(flock(\$f, LOCK_EX|LOCK_NB) ? 0 : 1)'
EOF
chmod +x "$flock_bin/flock"
lf="$SANDBOX/with-flock.lock"
spawn_timed 60 "$SANDBOX/wf.out" "$SANDBOX/wf.err" env PATH="$flock_bin" "$BASH_BIN" -c '
  set -euo pipefail
  . "$1"
  goal_lock "$2"
  echo LOCKED
' _ "$LOCK_LIB" "$lf"
rc=0; wait "$RUN_PID" || rc=$?
# Also verify stub flock excludes a second caller while held.
start_raw_holder "$lf" "$SANDBOX/wf.ready"
spawn_timed 60 "$SANDBOX/wf2.out" "$SANDBOX/wf2.err" env PATH="$flock_bin" GOAL_LOCK_TIMEOUT=1 "$BASH_BIN" -c '
  set -euo pipefail
  . "$1"
  goal_lock "$2"
' _ "$LOCK_LIB" "$lf"
rc2=0; wait "$RUN_PID" || rc2=$?
stop_pid "$RAW_PID"
if [ "$rc" -eq 0 ] && [ -s "$SANDBOX/wf.out" ] && [ -e "$SANDBOX/flock-stub.called" ] && [ "$rc2" -ne 0 ] && [ "$rc2" -ne 124 ]; then
  pass "flock(1) present (stub calling perl) is used and enforces exclusion"
else
  fail "flock(1) present path failed (rc=$rc rc2=$rc2 called=$([ -e "$SANDBOX/flock-stub.called" ] && echo yes || echo no))"
fi

noflock_bin="$SANDBOX/bin-noflock"
make_restricted_bin "$noflock_bin"
lf="$SANDBOX/no-flock.lock"
spawn_timed 60 "$SANDBOX/nf.out" "$SANDBOX/nf.err" env PATH="$noflock_bin" "$BASH_BIN" -c '
  set -euo pipefail
  . "$1"
  goal_lock "$2"
  echo LOCKED
' _ "$LOCK_LIB" "$lf"
rc=0; wait "$RUN_PID" || rc=$?
start_raw_holder "$lf" "$SANDBOX/nf.ready"
spawn_timed 60 "$SANDBOX/nf2.out" "$SANDBOX/nf2.err" env PATH="$noflock_bin" GOAL_LOCK_TIMEOUT=1 "$BASH_BIN" -c '
  set -euo pipefail
  . "$1"
  goal_lock "$2"
' _ "$LOCK_LIB" "$lf"
rc2=0; wait "$RUN_PID" || rc2=$?
stop_pid "$RAW_PID"
if [ "$rc" -eq 0 ] && [ -s "$SANDBOX/nf.out" ] && [ "$rc2" -ne 0 ] && [ "$rc2" -ne 124 ]; then
  pass "flock(1) absent falls back to perl and enforces exclusion"
else
  fail "flock(1) absent perl fallback failed (rc=$rc rc2=$rc2)"
fi

# ---- 7. flock(1) and perl both missing (refused, one line, nothing written) ----
notool_bin="$SANDBOX/bin-notool"
make_restricted_bin "$notool_bin" perl
lf="$SANDBOX/notool-dir/missing.lock"
spawn_timed 50 "$SANDBOX/nt.out" "$SANDBOX/nt.err" env PATH="$notool_bin" "$BASH_BIN" -c '
  set -euo pipefail
  . "$1"
  goal_lock "$2"
  echo ENTERED
' _ "$LOCK_LIB" "$lf"
rc=0; wait "$RUN_PID" || rc=$?
err_lines="$(wc -l < "$SANDBOX/nt.err" | tr -d ' ')"
if [ "$rc" -ne 0 ] && [ "$rc" -ne 124 ] && [ ! -s "$SANDBOX/nt.out" ] \
   && [ "$err_lines" -eq 1 ] && [ ! -e "$lf" ] && [ ! -e "$SANDBOX/notool-dir" ]; then
  pass "flock and perl both missing: refused with 1 line and nothing written"
else
  fail "both tools missing failed (rc=$rc err_lines=$err_lines file=$([ -e "$lf" ] && echo created || echo absent))"
fi

# ---- 8. unwritable folder and lock file that is a folder ----
if [ "$(id -u)" -eq 0 ]; then
  printf 'SKIP unwritable folder (running as root)\n'
else
  ro_dir="$SANDBOX/ro-dir"
  mkdir -p "$ro_dir"
  chmod 555 "$ro_dir"
  spawn_timed 50 "$SANDBOX/ro.out" "$SANDBOX/ro.err" "$BASH_BIN" -c '
    set -euo pipefail
    . "$1"
    goal_lock "$2"
    echo ENTERED
  ' _ "$LOCK_LIB" "$ro_dir/x.lock"
  rc=0; wait "$RUN_PID" || rc=$?
  chmod 755 "$ro_dir"
  err_lines="$(wc -l < "$SANDBOX/ro.err" | tr -d ' ')"
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 124 ] && [ ! -s "$SANDBOX/ro.out" ] \
     && [ "$err_lines" -eq 1 ] && [ ! -e "$ro_dir/x.lock" ]; then
    pass "unwritable folder refused with 1 line and nothing written"
  else
    fail "unwritable folder failed (rc=$rc err_lines=$err_lines err=$(cat "$SANDBOX/ro.err"))"
  fi
fi

dir_lock="$SANDBOX/isdir.lock"
mkdir -p "$dir_lock"
spawn_timed 50 "$SANDBOX/dl.out" "$SANDBOX/dl.err" "$BASH_BIN" -c '
  set -euo pipefail
  . "$1"
  goal_lock "$2"
  echo ENTERED
' _ "$LOCK_LIB" "$dir_lock"
rc=0; wait "$RUN_PID" || rc=$?
err_lines="$(wc -l < "$SANDBOX/dl.err" | tr -d ' ')"
if [ "$rc" -ne 0 ] && [ "$rc" -ne 124 ] && [ ! -s "$SANDBOX/dl.out" ] \
   && [ "$err_lines" -eq 1 ] && [ -d "$dir_lock" ]; then
  pass "lock path that is a folder refused with 1 line and directory intact"
else
  fail "lock path as folder failed (rc=$rc err_lines=$err_lines err=$(cat "$SANDBOX/dl.err"))"
fi

# ---- 9. TERM, INT, HUP, KILL release the kernel lock immediately ----
sig_bad=0
for sig in TERM INT HUP KILL; do
  lf="$SANDBOX/sig-$sig.lock"
  ready="$SANDBOX/sig-$sig.ready"
  start_lib_holder "$lf" "$ready"
  if [ ! -e "$ready" ]; then
    stop_pid "$LIB_PID"
    sig_bad=$((sig_bad + 1))
    continue
  fi
  kill "-$sig" "$LIB_PID" 2>/dev/null || true
  wait "$LIB_PID" 2>/dev/null || true
  spawn_timed 50 "$SANDBOX/sig-$sig.out" "$SANDBOX/sig-$sig.err" env GOAL_LOCK_TIMEOUT=1 "$BASH_BIN" -c '
    set -euo pipefail
    . "$1"
    goal_lock "$2"
    echo NEXT_OK
  ' _ "$LOCK_LIB" "$lf"
  rc=0; wait "$RUN_PID" || rc=$?
  if [ "$rc" -ne 0 ] || [ ! -s "$SANDBOX/sig-$sig.out" ]; then
    sig_bad=$((sig_bad + 1))
  fi
done
if [ "$sig_bad" -eq 0 ]; then
  pass "TERM, INT, HUP and KILL on holder all release lock for next caller"
else
  fail "signal release failed for $sig_bad signal(s)"
fi

# ---- 10. inherited fd 9 holds lock after parent KILL; closed fd 9 (9>&-) does not ----
lf="$SANDBOX/inherit.lock"
"$BASH_BIN" -c '
  set -euo pipefail
  . "$1"
  goal_lock "$2"
  : > "$3"
  sleep 0.6
  : > "$4"
' _ "$LOCK_LIB" "$lf" "$SANDBOX/inh.ready" "$SANDBOX/inh.done" >/dev/null 2>&1 &
parent_pid=$!
BG_PIDS+=("$parent_pid")
i=0
while [ ! -e "$SANDBOX/inh.ready" ] && [ "$i" -lt 80 ]; do sleep 0.05; i=$((i + 1)); done
# Find the sleep child before killing only the parent shell.
sleep 0.05
kill -KILL "$parent_pid" 2>/dev/null || true
wait "$parent_pid" 2>/dev/null || true
t0="$(now_ms)"
spawn_timed 60 "$SANDBOX/inh.out" "$SANDBOX/inh.err" env GOAL_LOCK_TIMEOUT=5 "$BASH_BIN" -c '
  set -euo pipefail
  . "$1"
  goal_lock "$2"
  echo ACQUIRED
' _ "$LOCK_LIB" "$lf"
rc=0; wait "$RUN_PID" || rc=$?
t1="$(now_ms)"
elapsed=$((t1 - t0))
if [ "$rc" -eq 0 ] && [ "$elapsed" -ge 350 ]; then
  pass "short child inheriting fd 9 holds lock after parent KILL (${elapsed}ms wait)"
else
  fail "inherited fd 9 test failed (rc=$rc elapsed=${elapsed}ms)"
fi

lf="$SANDBOX/closefd.lock"
"$BASH_BIN" -c '
  set -euo pipefail
  . "$1"
  goal_lock "$2"
  sleep 30 9>&- &
  echo $! > "$3"
' _ "$LOCK_LIB" "$lf" "$SANDBOX/bg.pid" >/dev/null 2>&1
bg_pid="$(cat "$SANDBOX/bg.pid" 2>/dev/null || true)"
[ -n "$bg_pid" ] && BG_PIDS+=("$bg_pid")
t0="$(now_ms)"
spawn_timed 50 "$SANDBOX/cfd.out" "$SANDBOX/cfd.err" env GOAL_LOCK_TIMEOUT=2 "$BASH_BIN" -c '
  set -euo pipefail
  . "$1"
  goal_lock "$2"
  echo ACQUIRED
' _ "$LOCK_LIB" "$lf"
rc=0; wait "$RUN_PID" || rc=$?
t1="$(now_ms)"
elapsed=$((t1 - t0))
[ -n "$bg_pid" ] && stop_pid "$bg_pid"
if [ "$rc" -eq 0 ] && [ "$elapsed" -lt 1000 ]; then
  pass "background child closing 9>&- does not hold lock after parent exits (${elapsed}ms)"
else
  fail "background child 9>&- test failed (rc=$rc elapsed=${elapsed}ms)"
fi

if [ "$FAILED" -eq 0 ]; then
  echo "test-goal-lock: all cases passed"
else
  echo "test-goal-lock: $FAILED case(s) failed"
fi
exit "$FAILED"
