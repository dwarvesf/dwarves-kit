#!/usr/bin/env bash
# Concurrency, signal-safety, mixed-version, and unreadable-record tests for lib/goal/goal-registry.sh.
# Verifies kernel flock claim serialization, atomic publish, re-read safety, and error refusal.
set -uo pipefail

KIT_DIR="${KIT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
REG="$KIT_DIR/lib/goal/goal-registry.sh"
BASH_BIN="${BASH:-/bin/bash}"

GREEN='\033[0;32m'; RED='\033[0;31m'; NC='\033[0m'
PASS=0; FAIL=0; TOTAL=0
chk() {
  local label="$1" rc="$2"
  TOTAL=$((TOTAL + 1))
  if [ "$rc" -eq 0 ] 2>/dev/null; then
    echo -e "  ${GREEN}PASS${NC} $label"
    PASS=$((PASS + 1))
  else
    echo -e "  ${RED}FAIL${NC} $label"
    FAIL=$((FAIL + 1))
  fi
}

SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/kit-goal-reg-race.XXXXXX")" || exit 1
MAIN_PID="$$"
BG_PIDS=()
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
export XDG_CONFIG_HOME="$SANDBOX/xdg/config"
export XDG_STATE_HOME="$SANDBOX/xdg/state"
export XDG_CACHE_HOME="$SANDBOX/xdg/cache"
export XDG_DATA_HOME="$SANDBOX/xdg/data"
export GIT_CONFIG_GLOBAL="$SANDBOX/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
export CHROME=/nonexistent
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME"
git config --file "$GIT_CONFIG_GLOBAL" user.name "Test Runner"
git config --file "$GIT_CONFIG_GLOBAL" user.email "test@example.invalid"

REPO="$SANDBOX/repo"
mkdir -p "$REPO"
git -C "$REPO" init -q
printf 'seed\n' > "$REPO/README.md"
git -C "$REPO" add README.md
git -C "$REPO" commit -qm "init"
cd "$REPO" || exit 1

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

# Run a command in a timed child; record stdout, stderr, and exit code.
spawn_timed() {
  local prefix="$1" limit="$2"; shift 2
  (
    "$@" >"$prefix.out" 2>"$prefix.err" &
    local cpid=$! ticks=0 max_ticks=$((limit * 10)) rc=0
    while kill -0 "$cpid" 2>/dev/null; do
      if [ "$ticks" -ge "$max_ticks" ]; then
        kill -9 "$cpid" 2>/dev/null || true
        wait "$cpid" 2>/dev/null || true
        printf '124\n' >"$prefix.rc"
        exit 124
      fi
      sleep 0.1
      ticks=$((ticks + 1))
    done
    wait "$cpid" || rc=$?
    printf '%s\n' "$rc" >"$prefix.rc"
  ) &
  SPAWN_PID=$!
}

count_goals() {
  local d="$1" n=0 f
  for f in "$d"/*.goal; do
    [ -f "$f" ] && n=$((n + 1))
  done
  printf '%s' "$n"
}

hold_lock() {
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

echo "=== 1. 25 rounds of two overlapping claims ==="
overlap_ok=0
i=1
while [ "$i" -le 25 ]; do
  rdir="$SANDBOX/overlap-$i"; odir="$SANDBOX/out-overlap-$i"
  mkdir -p "$rdir" "$odir"
  spawn_timed "$odir/a" 15 env GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim goal-a normal "src/**"
  pa="$SPAWN_PID"
  spawn_timed "$odir/b" 15 env GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim goal-b normal "src/sub/**"
  pb="$SPAWN_PID"
  wait "$pa" 2>/dev/null || true
  wait "$pb" 2>/dev/null || true
  rca="$(cat "$odir/a.rc" 2>/dev/null || echo 99)"
  rcb="$(cat "$odir/b.rc" 2>/dev/null || echo 99)"
  wins=0; refs=0
  if [ "$rca" -eq 0 ] && grep -q '^CLAIMED goal-a ' "$odir/a.out"; then wins=$((wins + 1)); fi
  if [ "$rcb" -eq 0 ] && grep -q '^CLAIMED goal-b ' "$odir/b.out"; then wins=$((wins + 1)); fi
  if [ "$rca" -eq 1 ] && grep -q "^REFUSED: goal 'goal-a' overlaps running goal 'goal-b'" "$odir/a.err"; then refs=$((refs + 1)); fi
  if [ "$rcb" -eq 1 ] && grep -q "^REFUSED: goal 'goal-b' overlaps running goal 'goal-a'" "$odir/b.err"; then refs=$((refs + 1)); fi
  if [ "$wins" -eq 1 ] && [ "$refs" -eq 1 ] && [ "$(count_goals "$rdir")" -eq 1 ] && [ -f "$rdir/.claim.lock" ]; then
    overlap_ok=$((overlap_ok + 1))
  fi
  i=$((i + 1))
done
if [ "$overlap_ok" -eq 25 ]; then rc=0; else rc=1; fi
chk "25/25 overlapping pairs yield 1 CLAIMED, 1 REFUSED, persistent lock ($overlap_ok/25)" "$rc"

echo
echo "=== 2. 10 rounds of two disjoint claims ==="
disjoint_ok=0
i=1
while [ "$i" -le 10 ]; do
  rdir="$SANDBOX/disjoint-$i"; odir="$SANDBOX/out-disjoint-$i"
  mkdir -p "$rdir" "$odir"
  spawn_timed "$odir/a" 15 env GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim goal-a normal "src-a/**"
  pa="$SPAWN_PID"
  spawn_timed "$odir/b" 15 env GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim goal-b normal "src-b/**"
  pb="$SPAWN_PID"
  wait "$pa" 2>/dev/null || true
  wait "$pb" 2>/dev/null || true
  rca="$(cat "$odir/a.rc" 2>/dev/null || echo 99)"
  rcb="$(cat "$odir/b.rc" 2>/dev/null || echo 99)"
  if [ "$rca" -eq 0 ] && [ "$rcb" -eq 0 ] && [ -f "$rdir/goal-a.goal" ] && [ -f "$rdir/goal-b.goal" ] && [ -f "$rdir/.claim.lock" ]; then
    disjoint_ok=$((disjoint_ok + 1))
  fi
  i=$((i + 1))
done
if [ "$disjoint_ok" -eq 10 ]; then rc=0; else rc=1; fi
chk "10/10 disjoint pairs both succeed ($disjoint_ok/10)" "$rc"

echo
echo "=== 3. three overlapping claims at once ==="
tri_ok=0
i=1
while [ "$i" -le 5 ]; do
  rdir="$SANDBOX/tri-$i"; odir="$SANDBOX/out-tri-$i"
  mkdir -p "$rdir" "$odir"
  spawn_timed "$odir/a" 15 env GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim goal-a normal "src/**"
  pa="$SPAWN_PID"
  spawn_timed "$odir/b" 15 env GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim goal-b normal "src/sub/**"
  pb="$SPAWN_PID"
  spawn_timed "$odir/c" 15 env GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim goal-c normal "src/sub/leaf/**"
  pc="$SPAWN_PID"
  wait "$pa" 2>/dev/null || true
  wait "$pb" 2>/dev/null || true
  wait "$pc" 2>/dev/null || true
  wins=0; refs=0
  for k in a b c; do
    rck="$(cat "$odir/$k.rc" 2>/dev/null || echo 99)"
    if [ "$rck" -eq 0 ] && grep -q "^CLAIMED goal-$k " "$odir/$k.out"; then wins=$((wins + 1)); fi
    if [ "$rck" -eq 1 ] && grep -q "^REFUSED: goal 'goal-$k' overlaps running goal " "$odir/$k.err"; then refs=$((refs + 1)); fi
  done
  if [ "$wins" -eq 1 ] && [ "$refs" -eq 2 ] && [ "$(count_goals "$rdir")" -eq 1 ]; then
    tri_ok=$((tri_ok + 1))
  fi
  i=$((i + 1))
done
if [ "$tri_ok" -eq 5 ]; then rc=0; else rc=1; fi
chk "5/5 three-way overlapping races yield 1 winner and 2 refusals ($tri_ok/5)" "$rc"

echo
echo "=== 4. 12 concurrent disjoint claims with 40 records present ==="
rdir="$SANDBOX/many-40"; odir="$SANDBOX/out-many-40"
mkdir -p "$rdir" "$odir"
i=1
while [ "$i" -le 40 ]; do
  printf 'slug=pre-%02d\nlane=normal\nbranch=main\nworktree=/tmp\ntouches=pre-%02d/**\nstarted=2026-01-01T00:00:00Z\nupdated=2026-01-01T00:00:00Z\n' "$i" "$i" > "$rdir/pre-$(printf '%02d' "$i").goal"
  i=$((i + 1))
done
batch_pids=()
i=1
while [ "$i" -le 12 ]; do
  tag="$(printf 'batch-%02d' "$i")"
  spawn_timed "$odir/$tag" 60 env GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim "$tag" normal "$tag/**"
  batch_pids+=("$SPAWN_PID")
  i=$((i + 1))
done
for bp in "${batch_pids[@]}"; do
  wait "$bp" 2>/dev/null || true
done
many_ok=0
i=1
while [ "$i" -le 12 ]; do
  tag="$(printf 'batch-%02d' "$i")"
  brc="$(cat "$odir/$tag.rc" 2>/dev/null || echo 99)"
  if [ "$brc" -eq 0 ] && [ -f "$rdir/$tag.goal" ]; then
    many_ok=$((many_ok + 1))
  fi
  i=$((i + 1))
done
if [ "$many_ok" -eq 12 ] && [ "$(count_goals "$rdir")" -eq 52 ]; then rc=0; else rc=1; fi
chk "12/12 concurrent disjoint claims succeed with 40 records present ($many_ok/12, total=$(count_goals "$rdir"))" "$rc"

echo
echo "=== 5. old unlocked script against new locked script (20 rounds, never two winners) ==="
old_root="$SANDBOX/old-kit"
mkdir -p "$old_root/lib/goal" "$old_root/lib/gate"
cp "$KIT_DIR/lib/gate/dispatch-gate.sh" "$old_root/lib/gate/dispatch-gate.sh"
if git -C "$KIT_DIR" cat-file -e 4f2c9a27:lib/goal/goal-registry.sh 2>/dev/null; then
  git -C "$KIT_DIR" show 4f2c9a27:lib/goal/goal-registry.sh > "$old_root/lib/goal/goal-registry.sh"
else
  sed '/goal-lock\.sh/d; /goal_lock /d' "$REG" > "$old_root/lib/goal/goal-registry.sh"
fi
chmod +x "$old_root/lib/goal/goal-registry.sh"
OLD_REG="$old_root/lib/goal/goal-registry.sh"

mixed_bad=0
i=1
while [ "$i" -le 20 ]; do
  rdir="$SANDBOX/mixed-$i"; odir="$SANDBOX/out-mixed-$i"
  mkdir -p "$rdir" "$odir"
  # Slight stagger across rounds so old and new interleave in both directions.
  stagger_ms=$(( (i % 4) * 5 ))
  if [ "$((i % 2))" -eq 0 ]; then
    spawn_timed "$odir/new" 15 env GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim goal-new normal "src/sub/**"
    pnew="$SPAWN_PID"
    if [ "$stagger_ms" -gt 0 ]; then sleep "$(printf '0.%03d' "$stagger_ms")"; fi
    spawn_timed "$odir/old" 15 env GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$OLD_REG" claim goal-old normal "src/**"
    pold="$SPAWN_PID"
  else
    spawn_timed "$odir/old" 15 env GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$OLD_REG" claim goal-old normal "src/**"
    pold="$SPAWN_PID"
    if [ "$stagger_ms" -gt 0 ]; then sleep "$(printf '0.%03d' "$stagger_ms")"; fi
    spawn_timed "$odir/new" 15 env GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim goal-new normal "src/sub/**"
    pnew="$SPAWN_PID"
  fi
  wait "$pold" 2>/dev/null || true
  wait "$pnew" 2>/dev/null || true
  rco="$(cat "$odir/old.rc" 2>/dev/null || echo 99)"
  rcn="$(cat "$odir/new.rc" 2>/dev/null || echo 99)"
  wins=0
  [ "$rco" -eq 0 ] && wins=$((wins + 1))
  [ "$rcn" -eq 0 ] && wins=$((wins + 1))
  if [ "$wins" -gt 1 ] || [ "$(count_goals "$rdir")" -gt 1 ]; then
    mixed_bad=$((mixed_bad + 1))
  fi
  i=$((i + 1))
done
if [ "$mixed_bad" -eq 0 ]; then rc=0; else rc=1; fi
chk "20/20 old-vs-new mixed races produce never two winners (bad=$mixed_bad)" "$rc"

echo
echo "=== 6. live holder refuses after bound, directory unchanged, list unblocked ==="
rdir="$SANDBOX/live-holder"; odir="$SANDBOX/out-live-holder"
mkdir -p "$rdir" "$odir"
GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim existing normal "keep/**" >/dev/null 2>&1
hold_lock "$rdir/.claim.lock" "$SANDBOX/live.ready"
before="$(find "$rdir" -maxdepth 2 | sort)"
t0="$(now_ms)"
spawn_timed "$odir/run" 15 env GOAL_REGISTRY_DIR="$rdir" GOAL_LOCK_TIMEOUT=2 "$BASH_BIN" "$REG" claim goal-blocked normal "other/**"
wait "$SPAWN_PID" 2>/dev/null || true
t1="$(now_ms)"
elapsed=$((t1 - t0))
rc_run="$(cat "$odir/run.rc" 2>/dev/null || echo 99)"
list_live="$(GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" list 2>&1)"; rc_list=$?
after="$(find "$rdir" -maxdepth 2 | sort)"
kill -9 "$HOLD_PID" 2>/dev/null || true
wait "$HOLD_PID" 2>/dev/null || true
err_lines="$(wc -l < "$odir/run.err" | tr -d ' ')"
if [ "$rc_run" -ne 0 ] && [ "$rc_run" -ne 124 ] && [ ! -f "$rdir/goal-blocked.goal" ] \
   && [ "$err_lines" -eq 1 ] && [ "$elapsed" -ge 1600 ] && [ "$elapsed" -le 8000 ]; then
  rc=0
else
  rc=1
fi
chk "live holder refuses claim after bound (${elapsed}ms >= 1600ms, 1 error line, no record)" "$rc"
if [ "$before" = "$after" ] && [ "$rc_list" -eq 0 ] && printf '%s' "$list_live" | grep -q 'existing'; then rc=0; else rc=1; fi
chk "directory unchanged during live hold and list stays unblocked" "$rc"

echo
echo "=== 7. old plain lock file (pre-reboot) taken at once with inode preserved ==="
rdir="$SANDBOX/reboot"; odir="$SANDBOX/out-reboot"
mkdir -p "$rdir" "$odir"
: > "$rdir/.claim.lock"
touch -t 202001010000 "$rdir/.claim.lock"
ino_before="$(inode_of "$rdir/.claim.lock" || echo missing)"
t0="$(now_ms)"
spawn_timed "$odir/run" 12 env GOAL_REGISTRY_DIR="$rdir" GOAL_LOCK_TIMEOUT=10 "$BASH_BIN" "$REG" claim goal-reb normal "reb/**"
wait "$SPAWN_PID" 2>/dev/null || true
t1="$(now_ms)"
elapsed=$((t1 - t0))
rc_reb="$(cat "$odir/run.rc" 2>/dev/null || echo 99)"
ino_after="$(inode_of "$rdir/.claim.lock" || echo gone)"
if [ "$rc_reb" -eq 0 ] && [ "$elapsed" -lt 5000 ] && [ "$ino_before" != "missing" ] && [ "$ino_before" = "$ino_after" ] && [ -f "$rdir/goal-reb.goal" ]; then
  rc=0
else
  rc=1
fi
chk "old plain .claim.lock taken at once (${elapsed}ms) with inode preserved" "$rc"

echo
echo "=== 8. unreadable existing record refuses claim ==="
rdir="$SANDBOX/unreadable"; odir="$SANDBOX/out-unreadable"
mkdir -p "$rdir" "$odir"
mkdir -p "$rdir/bad-dir.goal"
spawn_timed "$odir/dirrec" 10 env GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim newcomer-a normal "fresh-a/**"
wait "$SPAWN_PID" 2>/dev/null || true
rc_dir="$(cat "$odir/dirrec.rc" 2>/dev/null || echo 99)"
if [ "$rc_dir" -ne 0 ] && [ "$rc_dir" -ne 124 ] && [ ! -f "$rdir/newcomer-a.goal" ] \
   && grep -q 'cannot read' "$odir/dirrec.err"; then rc=0; else rc=1; fi
chk "non-regular directory .goal record refuses claim and writes nothing" "$rc"
rmdir "$rdir/bad-dir.goal"

if [ "$(id -u)" -eq 0 ]; then
  echo "  SKIP chmod 000 .goal record (running as root)"
else
  printf 'slug=locked\ntouches=secret/**\n' > "$rdir/locked.goal"
  chmod 000 "$rdir/locked.goal"
  spawn_timed "$odir/chmodrec" 10 env GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim newcomer-b normal "fresh-b/**"
  wait "$SPAWN_PID" 2>/dev/null || true
  chmod 644 "$rdir/locked.goal"
  rc_ch="$(cat "$odir/chmodrec.rc" 2>/dev/null || echo 99)"
  if [ "$rc_ch" -ne 0 ] && [ "$rc_ch" -ne 124 ] && [ ! -f "$rdir/newcomer-b.goal" ] \
     && grep -q 'cannot read' "$odir/chmodrec.err"; then rc=0; else rc=1; fi
  chk "unreadable (chmod 000) .goal record refuses claim and writes nothing" "$rc"
fi

rdir="$SANDBOX/legacy"; odir="$SANDBOX/out-legacy"
mkdir -p "$rdir" "$odir"
printf 'slug=legacy-no-touches\nlane=normal\n' > "$rdir/legacy-no-touches.goal"
printf 'lane=normal\ntouches=legacy-ns/**\n' > "$rdir/legacy-no-slug.goal"
spawn_timed "$odir/leg1" 10 env GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim newcomer-leg normal "fresh-leg/**"
wait "$SPAWN_PID" 2>/dev/null || true
rc_leg="$(cat "$odir/leg1.rc" 2>/dev/null || echo 99)"
if [ "$rc_leg" -eq 0 ] && [ -f "$rdir/newcomer-leg.goal" ] \
   && grep -qx 'CLAIMED newcomer-leg (lane=normal)' "$odir/leg1.out"; then rc=0; else rc=1; fi
chk "legacy .goal records missing slug= or touches= do not block disjoint claims" "$rc"

echo
echo "=== 9. TERM, INT, HUP, KILL at 200 random moments (plain, no stub) ==="
sigs=(TERM INT HUP KILL)
sig_bad=0
i=1
while [ "$i" -le 200 ]; do
  rdir="$SANDBOX/sig-$i"; odir="$SANDBOX/out-sig-$i"
  mkdir -p "$rdir" "$odir"
  sig="${sigs[$(( (i - 1) % 4 ))]}"
  GOAL_REGISTRY_DIR="$rdir" "$PERL_BIN" -e '$SIG{INT}="DEFAULT"; exec @ARGV' -- "$BASH_BIN" "$REG" claim goal-v normal "src/**" >"$odir/v.out" 2>"$odir/v.err" &
  vpid=$!
  delay_ms=$(( RANDOM % 36 ))
  if [ "$delay_ms" -gt 0 ]; then
    sleep "$(printf '0.%03d' "$delay_ms")"
  fi
  kill "-$sig" "$vpid" 2>/dev/null || true
  wait "$vpid" 2>/dev/null || true
  # If goal-v.goal exists, atomic rename guarantees it is complete (not half-written).
  if [ -f "$rdir/goal-v.goal" ]; then
    if ! grep -qx 'slug=goal-v' "$rdir/goal-v.goal" || ! grep -qx 'touches=src/\*\*' "$rdir/goal-v.goal" || ! grep -q '^updated=' "$rdir/goal-v.goal"; then
      sig_bad=$((sig_bad + 1))
      i=$((i + 1))
      continue
    fi
  fi
  spawn_timed "$odir/next" 10 env GOAL_REGISTRY_DIR="$rdir" GOAL_LOCK_TIMEOUT=3 "$BASH_BIN" "$REG" claim goal-next normal "other/**"
  wait "$SPAWN_PID" 2>/dev/null || true
  nrc="$(cat "$odir/next.rc" 2>/dev/null || echo 99)"
  if [ "$nrc" -ne 0 ] || [ ! -f "$rdir/goal-next.goal" ] || [ ! -f "$rdir/.claim.lock" ]; then
    sig_bad=$((sig_bad + 1))
  fi
  i=$((i + 1))
done
if [ "$sig_bad" -eq 0 ]; then rc=0; else rc=1; fi
chk "200/200 TERM/INT/HUP/KILL at random moments leave whole store and unblocked lock (bad=$sig_bad)" "$rc"

echo
echo "=== 10. KILL of shell only while stub mv publishes a claim ==="
rdir="$SANDBOX/mv-kill"; odir="$SANDBOX/out-mv-kill"
mkdir -p "$rdir" "$odir"
mv_bin="$SANDBOX/bin-mv"
mkdir -p "$mv_bin"
cat > "$mv_bin/mv" <<EOF
#!$BASH_BIN
: > "$SANDBOX/gr-mv.started"
sleep 0.6
"$MV_BIN" "\$@"
rc=\$?
: > "$SANDBOX/gr-mv.done"
exit \$rc
EOF
chmod +x "$mv_bin/mv"
PATH="$mv_bin:$PATH" GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim goal-a normal "src/**" >"$odir/a.out" 2>"$odir/a.err" &
mv_pid=$!
BG_PIDS+=("$mv_pid")
i=0
while [ ! -e "$SANDBOX/gr-mv.started" ] && [ "$i" -lt 80 ]; do sleep 0.02; i=$((i + 1)); done
if [ ! -e "$SANDBOX/gr-mv.started" ]; then
  kill -9 "$mv_pid" 2>/dev/null || true
  wait "$mv_pid" 2>/dev/null || true
  chk "KILL of shell while stub mv runs (stub mv never started)" 1
else
  kill -KILL "$mv_pid" 2>/dev/null || true
  wait "$mv_pid" 2>/dev/null || true
  t0="$(now_ms)"
  spawn_timed "$odir/b" 10 env GOAL_REGISTRY_DIR="$rdir" GOAL_LOCK_TIMEOUT=5 "$BASH_BIN" "$REG" claim goal-b normal "src/sub/**"
  wait "$SPAWN_PID" 2>/dev/null || true
  t1="$(now_ms)"
  elapsed=$((t1 - t0))
  rcb="$(cat "$odir/b.rc" 2>/dev/null || echo 99)"
  if [ "$rcb" -eq 1 ] && [ -e "$SANDBOX/gr-mv.done" ] && [ "$elapsed" -ge 300 ] \
     && [ -f "$rdir/goal-a.goal" ] && [ ! -f "$rdir/goal-b.goal" ]; then
    rc=0
  else
    rc=1
  fi
  chk "KILL of shell during stub mv: next overlapping claim waited (${elapsed}ms) and refused" "$rc"
fi

echo
echo "=== 11. release during claim and lock visibility ==="
rel_ok=0
i=1
while [ "$i" -le 5 ]; do
  rdir="$SANDBOX/rel-$i"; odir="$SANDBOX/out-rel-$i"
  mkdir -p "$rdir" "$odir"
  GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim goal-keep normal "keep/**" >/dev/null 2>&1
  GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim goal-drop normal "drop/**" >/dev/null 2>&1
  spawn_timed "$odir/rel" 15 env GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" release goal-drop
  pr="$SPAWN_PID"
  spawn_timed "$odir/clm" 15 env GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim goal-new normal "new/**"
  pc="$SPAWN_PID"
  wait "$pr" 2>/dev/null || true
  wait "$pc" 2>/dev/null || true
  if [ "$(cat "$odir/rel.rc")" -eq 0 ] && [ "$(cat "$odir/clm.rc")" -eq 0 ] \
     && grep -qx 'RELEASED goal-drop' "$odir/rel.out" \
     && [ -f "$rdir/goal-keep.goal" ] && [ -f "$rdir/goal-new.goal" ] && [ ! -f "$rdir/goal-drop.goal" ]; then
    rel_ok=$((rel_ok + 1))
  fi
  i=$((i + 1))
done
if [ "$rel_ok" -eq 5 ]; then rc=0; else rc=1; fi
chk "5/5 release during claim preserves other records ($rel_ok/5)" "$rc"

rdir="$SANDBOX/list-lock"
mkdir -p "$rdir"
: > "$rdir/.claim.lock"
list_empty="$(GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" list 2>&1)"
if [ "$list_empty" = "(no running goals)" ]; then rc=0; else rc=1; fi
chk "list ignores .claim.lock file when no goals exist" "$rc"

echo
echo "=== 12. sequential control ==="
rdir="$SANDBOX/seq"
mkdir -p "$rdir"
out1="$(GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim goal-1 normal "src-a/**" 2>&1)"; rc1=$?
ino_seq="$(inode_of "$rdir/.claim.lock" || echo none)"
out2="$(GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim goal-2 normal "src-b/**" 2>&1)"; rc2=$?
out3="$(GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim goal-3 normal "src-a/sub/**" 2>&1)"; rc3=$?
list_out="$(GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" list 2>&1)"
GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" log goal-1 "step one" >/dev/null 2>&1; rc_log=$?
rel_out="$(GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" release goal-1 2>&1)"; rc_rel=$?
out4="$(GOAL_REGISTRY_DIR="$rdir" "$BASH_BIN" "$REG" claim goal-3 normal "src-a/sub/**" 2>&1)"; rc4=$?
if [ "$rc1" -eq 0 ] && [ "$rc2" -eq 0 ] && [ "$out1" = "CLAIMED goal-1 (lane=normal)" ] && [ "$out2" = "CLAIMED goal-2 (lane=normal)" ]; then
  rc=0
else
  rc=1
fi
chk "sequential disjoint claims succeed" "$rc"
if [ "$rc3" -eq 1 ] && printf '%s' "$out3" | grep -q "^REFUSED: goal 'goal-3' overlaps running goal 'goal-1'"; then
  rc=0
else
  rc=1
fi
chk "sequential overlapping claim is refused with existing format" "$rc"
if [ "$rc_log" -eq 0 ] && [ "$rc_rel" -eq 0 ] && [ "$rel_out" = "RELEASED goal-1" ] \
   && [ "$rc4" -eq 0 ] && [ "$out4" = "CLAIMED goal-3 (lane=normal)" ] \
   && printf '%s' "$list_out" | grep -q 'goal-1' && printf '%s' "$list_out" | grep -q 'goal-2' \
   && ! printf '%s' "$list_out" | grep -q 'goal-3' \
   && [ ! -f "$rdir/goal-1.goal" ] && [ ! -f "$rdir/goal-1.attempts" ] && [ -f "$rdir/goal-2.goal" ] \
   && [ -f "$rdir/.claim.lock" ] && [ "$ino_seq" != "none" ] && [ "$(inode_of "$rdir/.claim.lock" || echo gone)" = "$ino_seq" ]; then
  rc=0
else
  rc=1
fi
chk "list, log, release, re-claim, and persistent .claim.lock behave as expected" "$rc"

echo
if [ "$FAIL" -gt 0 ]; then
  echo "test-goal-registry-race: $PASS passed, $FAIL FAILED of $TOTAL" >&2
  exit 1
fi
echo "test-goal-registry-race: all $PASS passed"
