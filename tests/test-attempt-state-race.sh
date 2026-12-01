#!/usr/bin/env bash
# Concurrency, signal-safety, and transition tests for lib/goal/attempt-state.sh.
# Verifies per-task kernel flock serialization, fd inheritance, signal recovery, and _legal under load.
set -uo pipefail

KIT_DIR="${KIT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
AS="$KIT_DIR/lib/goal/attempt-state.sh"
BASH_BIN="${BASH:-/bin/bash}"
FAILED=0
BG_PIDS=()

pass() { printf 'PASS %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; FAILED=$((FAILED + 1)); }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/kit-as-race.XXXXXX")" || exit 1
MAIN_PID="$$"
cleanup() {
  [ "$(sh -c 'echo $PPID')" = "$MAIN_PID" ] || return 0
  local p
  for p in "${BG_PIDS[@]+"${BG_PIDS[@]}"}"; do
    kill -9 "$p" 2>/dev/null || true
    wait "$p" 2>/dev/null || true
  done
  chmod -R u+rwx "$TMP" 2>/dev/null || true
  rm -rf "$TMP"
}
trap cleanup EXIT

export HOME="$TMP/home"
export XDG_CONFIG_HOME="$TMP/xdg-config"
export XDG_STATE_HOME="$TMP/xdg-state"
export XDG_CACHE_HOME="$TMP/xdg-cache"
export XDG_DATA_HOME="$TMP/xdg-data"
export GIT_CONFIG_GLOBAL="$TMP/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
export CHROME=/nonexistent
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$TMP/repo"
git config --file "$GIT_CONFIG_GLOBAL" user.name "Test Runner"
git config --file "$GIT_CONFIG_GLOBAL" user.email "test@example.invalid"
git -C "$TMP/repo" init -q

export ATTEMPT_REGISTRY_DIR="$TMP/store"
PERL_BIN="$(command -v perl || true)"
MV_BIN="$(command -v mv)"

now_ms() { "$PERL_BIN" -MTime::HiRes=time -e 'printf "%d\n", time() * 1000'; }
inode_of() {
  local i
  [ -e "$1" ] || [ -L "$1" ] || return 1
  i="$(stat -c %i "$1" 2>/dev/null || true)"
  case "$i" in ''|*[!0-9]*) i="$(stat -f %i "$1" 2>/dev/null || true)" ;; esac
  case "$i" in ''|*[!0-9]*) return 1 ;; *) printf '%s\n' "$i" ;; esac
}
_has() { case "$1" in *"$2"*) return 0;; esac; return 1; }

# Run a command in background with a bounded timeout in tenths of a second.
_spawn_timed() {
  local limit_ds="$1" out="$2"; shift 2
  (
    "$@" >"$out" 2>&1 &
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

# Hold an exclusive kernel flock directly via perl on a lock file.
_hold_lock() {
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

# ---- 1. commit-result vs mark-disconnected (15 rounds each at 0, 20, 50 ms) ----
for pair in "0:0" "20:0.02" "50:0.05"; do
  ms="${pair%%:*}"
  delay="${pair#*:}"
  bad=0
  r=1
  while [ "$r" -le 15 ]; do
    t="t-cm-${ms}-${r}"
    "$BASH_BIN" "$AS" dispatch "$t" w1 a1 >/dev/null 2>&1 || bad=$((bad + 1))
    o1="$TMP/cm-${ms}-${r}-1.out"
    o2="$TMP/cm-${ms}-${r}-2.out"
    _spawn_timed 150 "$o1" "$BASH_BIN" "$AS" commit-result "$t" a1 "ref-${ms}-${r}"
    p1=$RUN_PID
    if [ "$delay" = "0" ]; then
      _spawn_timed 150 "$o2" "$BASH_BIN" "$AS" mark-disconnected "$t" a1 --grace 60
    else
      _spawn_timed 150 "$o2" "$BASH_BIN" -c "sleep $delay; exec \"\$1\" \"\$2\" mark-disconnected \"\$3\" a1 --grace 60" _ "$BASH_BIN" "$AS" "$t"
    fi
    p2=$RUN_PID
    rc1=0; wait "$p1" || rc1=$?
    rc2=0; wait "$p2" || rc2=$?
    out1="$(cat "$o1" 2>/dev/null || true)"
    st="$("$BASH_BIN" "$AS" status "$t" 2>/dev/null || true)"
    if [ "$rc1" -ne 0 ] || ! _has "$out1" "COMMITTED" \
       || ! _has "$st" "state=done" \
       || ! _has "$st" "winner=a1 ref=ref-${ms}-${r}" \
       || ! _has "$st" "attempt=a1 worker=w1 state=committed" \
       || [ ! -f "$ATTEMPT_REGISTRY_DIR/$t.lock" ]; then
      bad=$((bad + 1))
    fi
    r=$((r + 1))
  done
  if [ "$bad" -eq 0 ]; then
    pass "commit-result vs mark-disconnected (${ms}ms delay, 15 rounds): COMMITTED survived every round"
  else
    fail "commit-result vs mark-disconnected (${ms}ms delay, 15 rounds): $bad round(s) lost COMMITTED or lock file"
  fi
done

# ---- 2. two concurrent dispatch calls (15 rounds, exactly one DISPATCHED) ----
bad=0
r=1
while [ "$r" -le 15 ]; do
  t="t-disp-${r}"
  o1="$TMP/disp-${r}-1.out"
  o2="$TMP/disp-${r}-2.out"
  _spawn_timed 150 "$o1" "$BASH_BIN" "$AS" dispatch "$t" w1 a1
  p1=$RUN_PID
  _spawn_timed 150 "$o2" "$BASH_BIN" "$AS" dispatch "$t" w2 a2
  p2=$RUN_PID
  rc1=0; wait "$p1" || rc1=$?
  rc2=0; wait "$p2" || rc2=$?
  out1="$(cat "$o1" 2>/dev/null || true)"
  out2="$(cat "$o2" 2>/dev/null || true)"
  wins=0
  [ "$rc1" -eq 0 ] && _has "$out1" "DISPATCHED" && wins=$((wins + 1))
  [ "$rc2" -eq 0 ] && _has "$out2" "DISPATCHED" && wins=$((wins + 1))
  st="$("$BASH_BIN" "$AS" status "$t" 2>/dev/null || true)"
  att_n="$(printf '%s\n' "$st" | grep -c '^attempt=' || true)"
  if [ "$wins" -ne 1 ] || [ "$att_n" -ne 1 ] || [ ! -f "$ATTEMPT_REGISTRY_DIR/$t.lock" ]; then
    bad=$((bad + 1))
  fi
  r=$((r + 1))
done
if [ "$bad" -eq 0 ]; then
  pass "two concurrent dispatch calls (15 rounds): exactly one DISPATCHED each round"
else
  fail "two concurrent dispatch calls (15 rounds): $bad round(s) failed mutual exclusion"
fi

# ---- 3. live holder refuses writer after bound, store unchanged, reader unblocked ----
"$BASH_BIN" "$AS" dispatch t-live w1 a1 >/dev/null 2>&1
cp "$ATTEMPT_REGISTRY_DIR/t-live.task" "$TMP/t-live.before"
_hold_lock "$ATTEMPT_REGISTRY_DIR/t-live.lock" "$TMP/live.ready"
t0="$(now_ms)"
_spawn_timed 80 "$TMP/live.out" env GOAL_LOCK_TIMEOUT=2 "$BASH_BIN" "$AS" commit-result t-live a1 ref-live
rc=0; wait "$RUN_PID" || rc=$?
t1="$(now_ms)"
elapsed=$((t1 - t0))
out="$(cat "$TMP/live.out" 2>/dev/null || true)"
_spawn_timed 50 "$TMP/live-read.out" "$BASH_BIN" "$AS" status t-live
rrc=0; wait "$RUN_PID" || rrc=$?
kill -9 "$HOLD_PID" 2>/dev/null || true
wait "$HOLD_PID" 2>/dev/null || true
if [ "$rc" -ne 0 ] && [ "$rc" -ne 124 ] && [ -n "$out" ] \
   && [ "$elapsed" -ge 1600 ] && [ "$elapsed" -le 8000 ] \
   && cmp -s "$TMP/t-live.before" "$ATTEMPT_REGISTRY_DIR/t-live.task" \
   && [ "$rrc" -eq 0 ]; then
  pass "live holder refused after bound (${elapsed}ms), store unchanged, reader unblocked"
else
  fail "live holder failed (rc=$rc rrc=$rrc elapsed=${elapsed}ms out=$out)"
fi

# ---- 4. old plain lock file (left from before a reboot) is taken at once, inode kept ----
"$BASH_BIN" "$AS" dispatch t-reboot w1 a1 >/dev/null 2>&1
touch -t 202001010000 "$ATTEMPT_REGISTRY_DIR/t-reboot.lock"
ino_before="$(inode_of "$ATTEMPT_REGISTRY_DIR/t-reboot.lock" || echo missing)"
t0="$(now_ms)"
_spawn_timed 120 "$TMP/reb.out" env GOAL_LOCK_TIMEOUT=10 "$BASH_BIN" "$AS" commit-result t-reboot a1 ref-reboot
rc=0; wait "$RUN_PID" || rc=$?
t1="$(now_ms)"
elapsed=$((t1 - t0))
ino_after="$(inode_of "$ATTEMPT_REGISTRY_DIR/t-reboot.lock" || echo gone)"
if [ "$rc" -eq 0 ] && [ "$elapsed" -lt 5000 ] && [ "$ino_before" != "missing" ] && [ "$ino_before" = "$ino_after" ]; then
  pass "old plain lock file taken at once (${elapsed}ms) with inode preserved"
else
  fail "old plain lock file failed (rc=$rc elapsed=${elapsed}ms before=$ino_before after=$ino_after)"
fi

# ---- 5. TERM, INT, HUP, KILL of a holder at 200 random moments (plain, no stub) ----
sigs=(TERM INT HUP KILL)
sig_bad=0
r=1
while [ "$r" -le 200 ]; do
  t="t-sig-${r}"
  sig="${sigs[$(( (r - 1) % 4 ))]}"
  "$BASH_BIN" "$AS" dispatch "$t" w1 a1 >/dev/null 2>&1 || { sig_bad=$((sig_bad + 1)); r=$((r + 1)); continue; }
  "$PERL_BIN" -e '$SIG{INT}="DEFAULT"; exec @ARGV' -- "$BASH_BIN" "$AS" commit-result "$t" a1 "ref-v-${r}" >"$TMP/sig-v.out" 2>&1 &
  vpid=$!
  # Random delay between 0 and 35 ms to hit different points of the run.
  delay_ms=$(( RANDOM % 36 ))
  if [ "$delay_ms" -gt 0 ]; then
    sleep "$(printf '0.%03d' "$delay_ms")"
  fi
  kill "-$sig" "$vpid" 2>/dev/null || true
  wait "$vpid" 2>/dev/null || true
  _spawn_timed 80 "$TMP/sig-next.out" env GOAL_LOCK_TIMEOUT=3 "$BASH_BIN" "$AS" commit-result "$t" a1 "ref-n-${r}"
  nrc=0; wait "$RUN_PID" || nrc=$?
  st="$("$BASH_BIN" "$AS" status "$t" 2>/dev/null || true)"
  valid_ref=0
  if _has "$st" "winner=a1 ref=ref-v-${r}" || _has "$st" "winner=a1 ref=ref-n-${r}"; then
    valid_ref=1
  fi
  if [ "$nrc" -ne 0 ] || ! _has "$st" "task=$t state=done" \
     || [ "$valid_ref" -ne 1 ] || ! _has "$st" "attempt=a1 worker=w1 state=committed" \
     || [ ! -f "$ATTEMPT_REGISTRY_DIR/$t.lock" ]; then
    sig_bad=$((sig_bad + 1))
  fi
  r=$((r + 1))
done
if [ "$sig_bad" -eq 0 ]; then
  pass "TERM, INT, HUP and KILL at 200 random moments: next caller entered and store stayed whole"
else
  fail "signal stress at 200 random moments: $sig_bad/200 round(s) failed"
fi

# ---- 6. KILL of the shell only while a stub mv still runs (next caller waits for it) ----
"$BASH_BIN" "$AS" dispatch t-mv w1 a1 >/dev/null 2>&1
mv_bin="$TMP/bin-mv"
mkdir -p "$mv_bin"
cat > "$mv_bin/mv" <<EOF
#!$BASH_BIN
: > "$TMP/mv.started"
sleep 0.6
"$MV_BIN" "\$@"
rc=\$?
: > "$TMP/mv.done"
exit \$rc
EOF
chmod +x "$mv_bin/mv"
PATH="$mv_bin:$PATH" "$BASH_BIN" "$AS" commit-result t-mv a1 ref-mv >"$TMP/mv-v.out" 2>&1 &
mv_shell_pid=$!
BG_PIDS+=("$mv_shell_pid")
i=0
while [ ! -e "$TMP/mv.started" ] && [ "$i" -lt 80 ]; do sleep 0.02; i=$((i + 1)); done
if [ ! -e "$TMP/mv.started" ]; then
  kill -9 "$mv_shell_pid" 2>/dev/null || true
  wait "$mv_shell_pid" 2>/dev/null || true
  fail "stub mv never started"
else
  # Kill only the shell process; stub mv continues and still holds inherited fd 9.
  kill -KILL "$mv_shell_pid" 2>/dev/null || true
  wait "$mv_shell_pid" 2>/dev/null || true
  t0="$(now_ms)"
  _spawn_timed 80 "$TMP/mv-next.out" env GOAL_LOCK_TIMEOUT=5 "$BASH_BIN" "$AS" commit-result t-mv a1 ref-after
  nrc=0; wait "$RUN_PID" || nrc=$?
  t1="$(now_ms)"
  elapsed=$((t1 - t0))
  nout="$(cat "$TMP/mv-next.out" 2>/dev/null || true)"
  st="$("$BASH_BIN" "$AS" status t-mv 2>/dev/null || true)"
  if [ "$nrc" -eq 0 ] && [ -e "$TMP/mv.done" ] && [ "$elapsed" -ge 300 ] \
     && _has "$nout" "NOOP t-mv already committed by attempt=a1 (ref=ref-mv)" \
     && _has "$st" "winner=a1 ref=ref-mv"; then
    pass "KILL of shell while stub mv runs: next caller waited (${elapsed}ms) and saw ref-mv"
  else
    fail "stub mv KILL test failed (nrc=$nrc elapsed=${elapsed}ms mv_done=$([ -e "$TMP/mv.done" ] && echo yes || echo no) nout=$nout)"
  fi
fi

# ---- 7. 1,000 runs of a legal move under load with at most 4 processes (none refused) ----
load_bad=0
load_pids=()
w=1
while [ "$w" -le 4 ]; do
  t="t-load-${w}"
  "$BASH_BIN" "$AS" dispatch "$t" w1 a1 >/dev/null 2>&1 || load_bad=$((load_bad + 1))
  (
    i=1
    fails=0
    while [ "$i" -le 125 ]; do
      "$BASH_BIN" "$AS" mark-disconnected "$t" a1 --grace 60 >/dev/null 2>&1 || fails=$((fails + 1))
      "$BASH_BIN" "$AS" resume "$t" a1 >/dev/null 2>&1 || fails=$((fails + 1))
      i=$((i + 1))
    done
    printf '%d\n' "$fails" > "$TMP/load-${w}.fails"
  ) &
  load_pids+=("$!")
  BG_PIDS+=("$!")
  w=$((w + 1))
done
for lp in "${load_pids[@]}"; do
  wait "$lp" 2>/dev/null || load_bad=$((load_bad + 1))
done
w=1
while [ "$w" -le 4 ]; do
  wf="$(cat "$TMP/load-${w}.fails" 2>/dev/null || echo 1)"
  load_bad=$((load_bad + wf))
  w=$((w + 1))
done
if [ "$load_bad" -eq 0 ]; then
  pass "1,000 legal moves across 4 concurrent processes: none refused"
else
  fail "1,000 legal moves under 4-process load: $load_bad move(s) refused"
fi

# ---- 8. lock path as directory refuses cleanly ----
mkdir -p "$ATTEMPT_REGISTRY_DIR/t-dirlock.lock"
_spawn_timed 50 "$TMP/dirlock.out" "$BASH_BIN" "$AS" dispatch t-dirlock w1 a1
rc=0; wait "$RUN_PID" || rc=$?
if [ "$rc" -ne 0 ] && [ "$rc" -ne 124 ] && [ ! -e "$ATTEMPT_REGISTRY_DIR/t-dirlock.task" ]; then
  pass "directory at task lock path refuses dispatch and writes no task file"
else
  fail "directory at task lock path failed (rc=$rc task=$([ -e "$ATTEMPT_REGISTRY_DIR/t-dirlock.task" ] && echo written || echo absent))"
fi
rmdir "$ATTEMPT_REGISTRY_DIR/t-dirlock.lock" 2>/dev/null || true

# ---- 9. sequential control and reader isolation ----
ok=1
d_out="$("$BASH_BIN" "$AS" dispatch t-seq w1 a1 2>&1)" || ok=0
[ "$d_out" = "DISPATCHED t-seq attempt=a1 worker=w1" ] || ok=0
ino_seq="$(inode_of "$ATTEMPT_REGISTRY_DIR/t-seq.lock" || echo none)"
"$BASH_BIN" "$AS" mark-disconnected t-seq a1 --grace 60 >/dev/null 2>&1 || ok=0
r_out="$("$BASH_BIN" "$AS" resume t-seq a1 2>&1)" || ok=0
[ "$r_out" = "RESUMED t-seq attempt=a1" ] || ok=0
c_out="$("$BASH_BIN" "$AS" commit-result t-seq a1 ref-seq 2>&1)" || ok=0
[ "$c_out" = "COMMITTED t-seq attempt=a1 ref=ref-seq" ] || ok=0
st="$("$BASH_BIN" "$AS" status t-seq 2>&1)" || ok=0
_has "$st" "task=t-seq state=done" || ok=0
_has "$st" "winner=a1 ref=ref-seq" || ok=0
l_out="$("$BASH_BIN" "$AS" list 2>&1)" || ok=0
_has "$l_out" "t-seq" || ok=0
! _has "$l_out" ".lock" || ok=0
rel_out="$("$BASH_BIN" "$AS" release t-seq 2>&1)" || ok=0
[ "$rel_out" = "RELEASED t-seq" ] || ok=0
[ ! -f "$ATTEMPT_REGISTRY_DIR/t-seq.task" ] || ok=0
[ -f "$ATTEMPT_REGISTRY_DIR/t-seq.lock" ] || ok=0
[ "$ino_seq" != "none" ] && [ "$(inode_of "$ATTEMPT_REGISTRY_DIR/t-seq.lock" || echo gone)" = "$ino_seq" ] || ok=0
if [ "$ok" -eq 1 ]; then
  pass "sequential control: single-caller output, exit codes, and persistent lock file unchanged"
else
  fail "sequential control failed"
fi

if [ "$FAILED" -eq 0 ]; then
  echo "test-attempt-state-race: all cases passed"
else
  echo "test-attempt-state-race: $FAILED case(s) failed"
fi
exit "$FAILED"
