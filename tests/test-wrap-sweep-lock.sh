#!/usr/bin/env bash
# test-wrap-sweep-lock.sh -- S1 (recycled PID by start time vs lock age, and two reclaimers
# never evicting a live holder) and S2 (sweep JSON rows carry deleted_tip sha).
# modules under test: lib/wrap/wrap.sh lib/wrap/wrap-common.sh lib/wrap/wrap-apply.sh lib/wrap/wrap-sweep.sh
set -uo pipefail

KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WRAP="$KIT_DIR/bin/wrap"

PASS=0; FAIL=0; TOTAL=0
chk() {
  TOTAL=$(( TOTAL + 1 ))
  if [ "$2" -eq 0 ] 2>/dev/null; then echo "  PASS $1"; PASS=$(( PASS + 1 ))
  else echo "  FAIL $1"; FAIL=$(( FAIL + 1 )); fi
}
chk_ok()  { local lbl="$1"; shift; if "$@" >/dev/null 2>&1; then chk "$lbl" 0; else chk "$lbl" 1; fi; }
chk_not() { local lbl="$1"; shift; if "$@" >/dev/null 2>&1; then chk "$lbl" 1; else chk "$lbl" 0; fi; }
chk_has() { chk "$1" "$({ trap '' PIPE; printf '%s' "$2" 2>/dev/null || :; } | grep -qF -- "$3"; echo $?)"; }

SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/dk-wrap-s12.XXXXXX")" || exit 1
SANDBOX="$(cd "$SANDBOX" && pwd)"
SANDBOX_P="$(cd "$SANDBOX" && pwd -P)"
BG_PIDS=""
cleanup() {
  local p
  for p in $BG_PIDS; do
    kill "$p" 2>/dev/null || true
    wait "$p" 2>/dev/null || true
  done
  chmod -R u+w "$SANDBOX" 2>/dev/null || true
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
export GIT_TEMPLATE_DIR="$SANDBOX/git-template"
export CHROME=/nonexistent
export KIT_CONFIG_OPERATOR="$SANDBOX/op-cfg"
export KIT_LEDGER_DIR="$SANDBOX/ledger"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$GIT_TEMPLATE_DIR" "$KIT_CONFIG_OPERATOR" "$SANDBOX/stub"

cat > "$GIT_CONFIG_GLOBAL" <<EOF
[user]
	name = Test User
	email = test@example.invalid
[commit]
	gpgsign = false
[core]
	excludesFile = $SANDBOX/no-excludes
[init]
	defaultBranch = main
EOF

cat > "$SANDBOX/stub/gh" <<'STUB'
#!/usr/bin/env bash
exit 1
STUB
chmod +x "$SANDBOX/stub/gh"
export PATH="$SANDBOX/stub:$PATH:/usr/sbin:/sbin"

sha1_of() {
  if command -v shasum >/dev/null 2>&1; then
    printf '%s' "$1" | shasum -a 1 | awk '{print $1}'
  else
    printf '%s' "$1" | sha1sum | awk '{print $1}'
  fi
}

mk_repo() { # mk_repo <name> [slug] -> prints "<clone>\t<bare>"
  local name="$1" slug="${2:-}"
  local seed="$SANDBOX/seed-$name" bare="$SANDBOX/bare-$name.git" clone="$SANDBOX_P/repo-$name"
  mkdir -p "$seed" "$clone"
  git -C "$seed" init -q
  git -C "$seed" symbolic-ref HEAD refs/heads/main
  printf 'base\n' > "$seed/a.txt"
  git -C "$seed" add a.txt
  git -C "$seed" commit -qm "chore: base"
  git clone -q --bare "$seed" "$bare"
  git clone -q "$bare" "$clone"
  git -C "$clone" remote set-head origin main >/dev/null 2>&1
  if [ -n "$slug" ]; then
    git -C "$clone" remote set-url origin "https://github.com/${slug}.git"
    git -C "$clone" config "url.${bare}.insteadOf" "https://github.com/${slug}.git"
  fi
  printf '%s\t%s\n' "$clone" "$bare"
}

echo "=== 1. S1: recycled PID (process started after lock creation) is reclaimed ==="
IFS=$'\t' read -r R1 _ <<< "$(mk_repo recycled)"
L1="$XDG_STATE_HOME/wrap/locks/$(sha1_of "$R1")"

# 1a) Recycled PID with both lock dir and pid file older than the process start time.
sleep 30 >/dev/null 2>&1 &
REC_PID=$!
BG_PIDS="$BG_PIDS $REC_PID"
mkdir -p "$L1"
printf '%s\n' "$REC_PID" > "$L1/pid"
touch -t 202001010000 "$L1" "$L1/pid"

SW_REC="$SANDBOX/rec.json"
"$WRAP" sweep --json "$R1" > "$SW_REC" 2>"$SANDBOX/rec.err"; rc=$?
chk "recycled pid (dir+pid backdated): sweep reclaims and exits 0" "$rc"
chk_ok "recycled pid (dir+pid backdated): skipped is null" jq -e '.repos[0].skipped == null' "$SW_REC"
chk_has "recycled pid (dir+pid backdated): stderr notes reclaimed recycled pid" "$(cat "$SANDBOX/rec.err")" "reclaimed stale lock (recycled pid ${REC_PID})"

# 1b) Recycled PID where only the lock directory mtime predates the process start time.
mkdir -p "$L1"
printf '%s\n' "$REC_PID" > "$L1/pid"
touch -t 202001010000 "$L1"
SW_REC2="$SANDBOX/rec2.json"
"$WRAP" sweep --json "$R1" > "$SW_REC2" 2>"$SANDBOX/rec2.err"; rc=$?
chk "recycled pid (dir-only backdated): sweep reclaims and exits 0" "$rc"
chk_ok "recycled pid (dir-only backdated): skipped is null" jq -e '.repos[0].skipped == null' "$SW_REC2"

# 1c) Recycled PID caught immediately by mismatched start stamp even when mtime is fresh.
mkdir -p "$L1"
printf '%s\n' "$REC_PID" > "$L1/pid"
printf 'Wed Jan  1 00:00:00 2020\n' > "$L1/start"
SW_REC3="$SANDBOX/rec3.json"
"$WRAP" sweep --json "$R1" > "$SW_REC3" 2>"$SANDBOX/rec3.err"; rc=$?
chk "recycled pid (mismatched start stamp, fresh mtime): sweep reclaims and exits 0" "$rc"
chk_ok "recycled pid (mismatched start stamp, fresh mtime): skipped is null" jq -e '.repos[0].skipped == null' "$SW_REC3"

kill "$REC_PID" 2>/dev/null || true; wait "$REC_PID" 2>/dev/null || true

echo "=== 2. S1: genuine live holder older than lock stays locked past max_age ==="
sleep 30 >/dev/null 2>&1 &
LIVE_PID=$!
BG_PIDS="$BG_PIDS $LIVE_PID"
sleep 1
mkdir -p "$L1"
printf '%s\n' "$LIVE_PID" > "$L1/pid"
sleep 2
SW_LIVE="$SANDBOX/live.json"
WRAP_SWEEP_LOCK_MAX_AGE=1 "$WRAP" sweep --json "$R1" > "$SW_LIVE" 2>/dev/null; rc=$?
kill "$LIVE_PID" 2>/dev/null || true; wait "$LIVE_PID" 2>/dev/null || true
rm -rf "$L1"
chk_ok "genuine live holder older than lock stays locked (exit 3)" test "$rc" -eq 3
chk_ok "genuine live holder reports skipped=locked" jq -e '.repos[0].skipped == "locked"' "$SW_LIVE"

echo "=== 3. S1: deterministic two-reclaimer race never evicts live holder ==="
IFS=$'\t' read -r R2 _ <<< "$(mk_repo race)"
L2="$XDG_STATE_HOME/wrap/locks/$(sha1_of "$R2")"
mkdir -p "$L2"
printf '999999\n' > "$L2/pid"

# Slow git-fetch wrapper that records concurrent entries into the sweep critical section
# and signals when holder 1 is inside the repo so reclaimer 2 attacks right then.
RACE_DIR="$SANDBOX/race-state"
RACE_BIN="$SANDBOX/race-bin"
mkdir -p "$RACE_DIR" "$RACE_BIN"
REAL_GIT="$(command -v git)"
REAL_MV="$(command -v mv)"

cat > "$RACE_BIN/git" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do
  if [ "\$a" = "fetch" ]; then
    d="$RACE_DIR/active-\$\$-${RANDOM}"
    mkdir -p "\$d"
    : > "$RACE_DIR/holder-in"
    cur="\$(ls -1d "$RACE_DIR"/active-* 2>/dev/null | wc -l | tr -d ' ')"
    printf '%s\n' "\$cur" >> "$RACE_DIR/conc.log"
    sleep 1
    cur="\$(ls -1d "$RACE_DIR"/active-* 2>/dev/null | wc -l | tr -d ' ')"
    printf '%s\n' "\$cur" >> "$RACE_DIR/conc.log"
    rmdir "\$d" 2>/dev/null || true
    break
  fi
done
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$RACE_BIN/git"

# Delayed mv stub for reclaimer 2: waits until holder 1 is inside git fetch before invoking mv.
RACE_MV2="$SANDBOX/race-mv2"
mkdir -p "$RACE_MV2"
cat > "$RACE_MV2/mv" <<EOF
#!/usr/bin/env bash
i=0
while [ ! -f "$RACE_DIR/holder-in" ] && [ "\$i" -lt 60 ]; do
  sleep 0.05
  i=\$(( i + 1 ))
done
exec "$REAL_MV" "\$@"
EOF
chmod +x "$RACE_MV2/mv"

# Launch reclaimer 1 (normal mv) and reclaimer 2 (delayed mv that stalls right at mv if
# reclaim is not serialized). Both see the stale lock (dead pid 999999).
PATH="$RACE_BIN:$PATH" "$WRAP" sweep --json "$R2" > "$SANDBOX/r1.json" 2>"$SANDBOX/r1.err" &
P_R1=$!
PATH="$RACE_MV2:$RACE_BIN:$PATH" "$WRAP" sweep --json "$R2" > "$SANDBOX/r2.json" 2>"$SANDBOX/r2.err" &
P_R2=$!

# Bounded wait (cap 15s, kill stragglers).
waited=0
while { kill -0 "$P_R1" 2>/dev/null || kill -0 "$P_R2" 2>/dev/null; } && [ "$waited" -lt 150 ]; do
  sleep 0.1
  waited=$(( waited + 1 ))
done
kill "$P_R1" "$P_R2" 2>/dev/null || true
wait "$P_R1" 2>/dev/null; rc1=$?
wait "$P_R2" 2>/dev/null; rc2=$?

max_conc="$(awk 'BEGIN{m=0} $1+0>m{m=$1+0} END{print m}' "$RACE_DIR/conc.log" 2>/dev/null)"
winners=0; locked_cnt=0
for jf in "$SANDBOX/r1.json" "$SANDBOX/r2.json"; do
  if jq -e '.repos[0].skipped == null' "$jf" >/dev/null 2>&1; then winners=$(( winners + 1 )); fi
  if jq -e '.repos[0].skipped == "locked"' "$jf" >/dev/null 2>&1; then locked_cnt=$(( locked_cnt + 1 )); fi
done
chk_ok "two reclaimers: max concurrent holders is 1 (saw ${max_conc:-0})" test "${max_conc:-0}" -eq 1
if [ "$winners" -eq 1 ] && [ "$locked_cnt" -eq 1 ]; then chk "two reclaimers: exactly 1 won and 1 got skipped=locked (won=$winners locked=$locked_cnt)" 0
else chk "two reclaimers: exactly 1 won and 1 got skipped=locked (won=$winners locked=$locked_cnt)" 1; fi
if { [ "$rc1" -eq 0 ] && [ "$rc2" -eq 3 ]; } || { [ "$rc1" -eq 3 ] && [ "$rc2" -eq 0 ]; }; then
  chk "two reclaimers: one exited 0 and one exited 3 (rc1=$rc1 rc2=$rc2)" 0
else
  chk "two reclaimers: one exited 0 and one exited 3 (rc1=$rc1 rc2=$rc2)" 1
fi
chk_not "two reclaimers: lock directory cleaned up after winner exits" test -d "$L2"

echo "=== 4. S1: real concurrent burst of 4 reclaimers over 3 rounds ==="
burst_fail=0
round=1
while [ "$round" -le 3 ]; do
  rm -rf "$RACE_DIR"
  mkdir -p "$RACE_DIR" "$L2"
  printf '999999\n' > "$L2/pid"
  bpids=""
  k=1
  while [ "$k" -le 4 ]; do
    PATH="$RACE_BIN:$PATH" "$WRAP" sweep --json "$R2" > "$SANDBOX/b-${round}-${k}.json" 2>/dev/null &
    bpids="$bpids $!"
    k=$(( k + 1 ))
  done
  bw=0
  while [ "$bw" -lt 150 ]; do
    still=0
    for bp in $bpids; do kill -0 "$bp" 2>/dev/null && still=1; done
    [ "$still" -eq 0 ] && break
    sleep 0.1
    bw=$(( bw + 1 ))
  done
  for bp in $bpids; do kill "$bp" 2>/dev/null || true; wait "$bp" 2>/dev/null || true; done
  mc="$(awk 'BEGIN{m=0} $1+0>m{m=$1+0} END{print m}' "$RACE_DIR/conc.log" 2>/dev/null)"
  rw=0; rl=0
  k=1
  while [ "$k" -le 4 ]; do
    jf="$SANDBOX/b-${round}-${k}.json"
    jq -e '.repos[0].skipped == null' "$jf" >/dev/null 2>&1 && rw=$(( rw + 1 ))
    jq -e '.repos[0].skipped == "locked"' "$jf" >/dev/null 2>&1 && rl=$(( rl + 1 ))
    k=$(( k + 1 ))
  done
  if [ "${mc:-0}" -ne 1 ] || [ "$rw" -ne 1 ] || [ "$rl" -ne 3 ] || [ -d "$L2" ]; then
    burst_fail=1
  fi
  round=$(( round + 1 ))
done
chk "burst 4 reclaimers x 3 rounds: max_conc=1, 1 winner, 3 locked, clean lock" "$burst_fail"

echo "=== 4b. S1 B1: holder and reclaimer with different TZ values never evict holder ==="
rm -rf "$RACE_DIR" "$L2"
mkdir -p "$RACE_DIR"
TZ=UTC PATH="$RACE_BIN:$PATH" "$WRAP" sweep --json "$R2" > "$SANDBOX/tz-holder.json" 2>"$SANDBOX/tz-holder.err" &
P_TZH=$!
tzw=0
while [ ! -f "$RACE_DIR/holder-in" ] && [ "$tzw" -lt 80 ]; do
  sleep 0.05
  tzw=$(( tzw + 1 ))
done
TZ=Asia/Ho_Chi_Minh PATH="$RACE_BIN:$PATH" "$WRAP" sweep --json "$R2" > "$SANDBOX/tz-reclaim.json" 2>"$SANDBOX/tz-reclaim.err"
tz_rc=$?
tzw=0
while kill -0 "$P_TZH" 2>/dev/null && [ "$tzw" -lt 150 ]; do
  sleep 0.1
  tzw=$(( tzw + 1 ))
done
kill "$P_TZH" 2>/dev/null || true
wait "$P_TZH" 2>/dev/null; tzh_rc=$?
tz_mc="$(awk 'BEGIN{m=0} $1+0>m{m=$1+0} END{print m}' "$RACE_DIR/conc.log" 2>/dev/null)"
chk_ok "cross-TZ reclaimer stays locked (exit 3, got $tz_rc)" test "$tz_rc" -eq 3
chk_ok "cross-TZ reclaimer reports skipped=locked" jq -e '.repos[0].skipped == "locked"' "$SANDBOX/tz-reclaim.json"
chk "cross-TZ holder finishes cleanly (exit 0)" "$tzh_rc"
chk_ok "cross-TZ max concurrent holders is 1 (saw ${tz_mc:-0})" test "${tz_mc:-0}" -eq 1

echo "=== 5. S2: sweep JSON rows carry deleted_tip sha on removed rows and null otherwise ==="
IFS=$'\t' read -r R3 B3 <<< "$(mk_repo s2 "o/s2")"
# 1) merged worktree branch
git -C "$R3" checkout -q -b feat/wt-del main
printf 'wt\n' > "$R3/wt.txt"; git -C "$R3" add wt.txt; git -C "$R3" commit -qm "feat: wt"
WT_TIP="$(git -C "$R3" rev-parse HEAD)"
git -C "$R3" checkout -q main
git -C "$R3" merge -q --no-ff --no-edit feat/wt-del
git -C "$B3" fetch -q "$R3" refs/heads/main:refs/heads/main
git -C "$R3" fetch -q origin
WT3="$SANDBOX_P/wt-s2"
git -C "$R3" worktree add -q "$WT3" feat/wt-del

# 2) merged standalone local branch
git -C "$R3" checkout -q -b feat/br-del main
printf 'br\n' > "$R3/br.txt"; git -C "$R3" add br.txt; git -C "$R3" commit -qm "feat: br"
BR_TIP="$(git -C "$R3" rev-parse HEAD)"
git -C "$R3" checkout -q main
git -C "$R3" merge -q --no-ff --no-edit feat/br-del
git -C "$B3" fetch -q "$R3" refs/heads/main:refs/heads/main
git -C "$R3" fetch -q origin

# 3) merged origin branch (only on origin, proven by stub gh)
git -C "$R3" checkout -q -b feat/or-del main
printf 'or\n' > "$R3/or.txt"; git -C "$R3" add or.txt; git -C "$R3" commit -qm "feat: or"
OR_TIP="$(git -C "$R3" rev-parse HEAD)"
git -C "$B3" fetch -q "$R3" refs/heads/feat/or-del:refs/heads/feat/or-del
git -C "$R3" fetch -q origin
git -C "$R3" checkout -q main
git -C "$R3" branch -D feat/or-del >/dev/null 2>&1

# 4) unmerged branch (kept)
git -C "$R3" checkout -q -b feat/keep-me main
printf 'keep\n' > "$R3/keep.txt"; git -C "$R3" add keep.txt; git -C "$R3" commit -qm "feat: keep"
git -C "$R3" checkout -q main

GH_S2="$SANDBOX/gh-s2"
mkdir -p "$GH_S2"
cat > "$GH_S2/gh" <<EOF
#!/usr/bin/env bash
case "\$1 \$2" in
  "auth status") exit 0 ;;
  "api graphql") exit 1 ;;
  "pr list")
    case "\$*" in
      *"--state merged"*)
        printf '[{"number":91,"headRefName":"feat/or-del","headRefOid":"%s","baseRefName":"main","mergedAt":"2026-01-01T00:00:00Z","isCrossRepository":false}]\n' "$OR_TIP"
        exit 0 ;;
      *)
        printf '[]\n'
        exit 0 ;;
    esac ;;
esac
exit 1
EOF
chmod +x "$GH_S2/gh"

# Dry run: every row has deleted_tip == null
SW_DRY="$SANDBOX/s2-dry.json"
PATH="$GH_S2:$PATH" "$WRAP" sweep --worktrees --json "$R3" > "$SW_DRY" 2>/dev/null; rc=$?
chk "S2 dry-run exits 0" "$rc"
chk_ok "S2 dry-run: all rows have deleted_tip == null" \
  jq -e '(.repos[0].rows | length) >= 4 and all(.repos[0].rows[]; has("deleted_tip") and .deleted_tip == null)' "$SW_DRY"

# Apply: removed rows carry exact 40-char tip sha, keep rows carry null
SW_APP="$SANDBOX/s2-app.json"
PATH="$GH_S2:$PATH" "$WRAP" sweep --apply --worktrees --json "$R3" > "$SW_APP" 2>/dev/null; rc=$?
chk "S2 apply exits 0" "$rc"
chk_ok "S2 apply: removed worktree row carries exact WT_TIP" \
  jq -e --arg t "$WT_TIP" '.repos[0].rows[] | select(.kind == "worktree" and .branch == "feat/wt-del") | .verdict == "removed" and .deleted_tip == $t' "$SW_APP"
chk_ok "S2 apply: removed branch row carries exact BR_TIP" \
  jq -e --arg t "$BR_TIP" '.repos[0].rows[] | select(.kind == "branch" and .branch == "feat/br-del") | .verdict == "removed" and .deleted_tip == $t' "$SW_APP"
chk_ok "S2 apply: removed origin_branch row carries exact OR_TIP" \
  jq -e --arg t "$OR_TIP" '.repos[0].rows[] | select(.kind == "origin_branch" and .branch == "feat/or-del") | .verdict == "removed" and .deleted_tip == $t' "$SW_APP"
chk_ok "S2 apply: kept branch row carries deleted_tip == null" \
  jq -e '.repos[0].rows[] | select(.kind == "branch" and .branch == "feat/keep-me") | .verdict == "keep" and has("deleted_tip") and .deleted_tip == null' "$SW_APP"

echo
if [ "$FAIL" -gt 0 ]; then echo "test-wrap-sweep-lock: $PASS passed, $FAIL FAILED of $TOTAL" >&2; exit 1; fi
echo "test-wrap-sweep-lock: all $PASS passed"
