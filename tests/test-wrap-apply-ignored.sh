#!/usr/bin/env bash
# test-wrap-apply-ignored.sh -- worktree cleanup keeps a tree holding non-regenerable ignored paths.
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
chk_has() { chk "$1" "$({ trap '' PIPE; printf '%s' "$2" 2>/dev/null || :; } | grep -qF -- "$3"; echo $?)"; }
chk_no()  { chk "$1" "$({ trap '' PIPE; printf '%s' "$2" 2>/dev/null || :; } | grep -qF -- "$3" && echo 1 || echo 0)"; }

SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/dk-wrap-ign.XXXXXX")" || exit 1
SANDBOX="$(cd "$SANDBOX" && pwd)"
SANDBOX_P="$(cd "$SANDBOX" && pwd -P)"
trap 'chmod -R u+w "$SANDBOX" 2>/dev/null; rm -rf "$SANDBOX"' EXIT

export HOME="$SANDBOX/home"
export XDG_CONFIG_HOME="$SANDBOX/xdg-config"
export XDG_STATE_HOME="$SANDBOX/xdg-state"
export XDG_CACHE_HOME="$SANDBOX/xdg-cache"
export XDG_DATA_HOME="$SANDBOX/xdg-data"
export GIT_CONFIG_GLOBAL="$SANDBOX/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
export GIT_TEMPLATE_DIR="$SANDBOX/git-template"
export CHROME=/nonexistent
export KIT_CONFIG_OPERATOR="$SANDBOX/no-operator-config"
export KIT_LEDGER_DIR="$SANDBOX/ledger"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$GIT_TEMPLATE_DIR" "$SANDBOX/stub"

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

# Offline gh stub so no network call can occur.
cat > "$SANDBOX/stub/gh" <<'STUB'
#!/usr/bin/env bash
exit 1
STUB
chmod +x "$SANDBOX/stub/gh"
export PATH="$SANDBOX/stub:$PATH:/usr/sbin:/sbin"

# Build one seed work repo and one bare origin with a proven-merged feature branch.
SEED="$SANDBOX/seed"
BARE="$SANDBOX/origin.git"
mkdir -p "$SEED"
git -C "$SEED" init -q
git -C "$SEED" symbolic-ref HEAD refs/heads/main
printf '.env\nnotes/\nsubrepo/\n*.tmp\nnode_modules/\n.claude/rules/\n' > "$SEED/.gitignore"
printf 'base\n' > "$SEED/a.txt"
git -C "$SEED" add -A
git -C "$SEED" commit -q -m "chore: base"
git -C "$SEED" checkout -q -b feat/merged
printf 'feature\n' > "$SEED/m.txt"
git -C "$SEED" add -A
git -C "$SEED" commit -q -m "feat: merged work"
git -C "$SEED" checkout -q main
git -C "$SEED" merge -q --no-ff --no-edit feat/merged
git clone -q --bare "$SEED" "$BARE"

# mk_case <name> <branch> -- creates clone and one merged worktree, prints "<clone>\t<wt>\t<wt_p>".
mk_case() {
  local name="$1" br="$2" clone="$SANDBOX/repo-$1" wt="$SANDBOX/wt-$1" wt_p
  git -C "$BARE" branch -f "$br" refs/heads/feat/merged >/dev/null 2>&1
  mkdir -p "$clone"
  git -C "$clone" init -q
  git -C "$clone" remote add origin "$BARE"
  git -C "$clone" fetch -q origin
  git -C "$clone" checkout -q -b main origin/main
  git -C "$clone" remote set-head origin main >/dev/null 2>&1
  git -C "$clone" worktree add -q -b "$br" "$wt" "origin/$br" >/dev/null 2>&1
  wt_p="$(cd "$wt" && pwd -P)"
  printf '%s\t%s\t%s\n' "$clone" "$wt" "$wt_p"
}

kept_all() { # kept_all <label> <clone> <wt> <branch> <path>
  chk "$1: kept file exists" "$([ -e "$5" ]; echo $?)"
  chk "$1: worktree exists" "$([ -d "$3" ]; echo $?)"
  chk "$1: branch exists" "$(git -C "$2" show-ref --verify --quiet "refs/heads/$4"; echo $?)"
}

echo "=== 1. ignored .env: kept on dry run, apply, and sweep json ==="
IFS=$'\t' read -r R WT WT_P <<< "$(mk_case env feat/env)"
printf 'KEY=val\n' > "$WT/.env"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "env dry-run: exits 0" "$rc"
chk_has "env dry-run: SKIP names count and .env" "$out" "SKIP ${WT_P}: 1 ignored paths would be lost, first .env"
chk_no "env dry-run: no WOULD remove" "$out" "WOULD remove worktree ${WT_P} "
kept_all "env dry-run" "$R" "$WT" feat/env "$WT/.env"

out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "env apply: exits 0" "$rc"
chk_has "env apply: SKIP names count and .env" "$out" "SKIP ${WT_P}: 1 ignored paths would be lost, first .env"
kept_all "env apply" "$R" "$WT" feat/env "$WT/.env"

SW_ENV="$SANDBOX/sweep-env.json"
KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" sweep --apply --worktrees --json "$R" > "$SW_ENV" 2>/dev/null; rc=$?
chk "env sweep: exits 0" "$rc"
chk "env sweep: row verdict is keep with ignored reason" \
  "$(jq -e '.repos[0].rows[] | select(.kind == "worktree" and .branch == "feat/env") | .verdict == "keep" and .reason == "1 ignored paths would be lost, first .env"' "$SW_ENV" >/dev/null 2>&1; echo $?)"
kept_all "env sweep" "$R" "$WT" feat/env "$WT/.env"

echo "=== 2. ignored directory with one file: kept on dry run and apply ==="
IFS=$'\t' read -r R WT WT_P <<< "$(mk_case dir feat/dir)"
mkdir -p "$WT/notes"
printf 'remember this\n' > "$WT/notes/memo.txt"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "dir dry-run: exits 0" "$rc"
chk_has "dir dry-run: SKIP names notes" "$out" "SKIP ${WT_P}: 1 ignored paths would be lost, first notes"
chk_no "dir dry-run: no WOULD remove" "$out" "WOULD remove worktree ${WT_P} "
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "dir apply: exits 0" "$rc"
chk_has "dir apply: SKIP names notes" "$out" "SKIP ${WT_P}: 1 ignored paths would be lost, first notes"
kept_all "dir apply" "$R" "$WT" feat/dir "$WT/notes/memo.txt"

echo "=== 3. ignored embedded git repository: kept on dry run and apply ==="
IFS=$'\t' read -r R WT WT_P <<< "$(mk_case sub feat/sub)"
mkdir -p "$WT/subrepo"
git -C "$WT/subrepo" init -q
printf 'inner\n' > "$WT/subrepo/inner.txt"
git -C "$WT/subrepo" add -A
git -C "$WT/subrepo" commit -q -m "chore: inner"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "subrepo dry-run: exits 0" "$rc"
chk_has "subrepo dry-run: SKIP names subrepo" "$out" "SKIP ${WT_P}: 1 ignored paths would be lost, first subrepo"
chk_no "subrepo dry-run: no WOULD remove" "$out" "WOULD remove worktree ${WT_P} "
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "subrepo apply: exits 0" "$rc"
chk_has "subrepo apply: SKIP names subrepo" "$out" "SKIP ${WT_P}: 1 ignored paths would be lost, first subrepo"
kept_all "subrepo apply" "$R" "$WT" feat/sub "$WT/subrepo/.git"
chk "subrepo apply: inner file exists" "$([ -f "$WT/subrepo/inner.txt" ]; echo $?)"

echo "=== 4. ignored file with a newline in its name: kept on dry run, apply, and sweep ==="
IFS=$'\t' read -r R WT WT_P <<< "$(mk_case nl feat/nl)"
NL_FILE="$WT/$(printf 'odd\nname.tmp')"
printf 'odd\n' > "$NL_FILE"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "newline dry-run: exits 0" "$rc"
chk_has "newline dry-run: SKIP reports odd path" "$out" "SKIP ${WT_P}: a path holds a newline or tab"
chk_no "newline dry-run: no WOULD remove" "$out" "WOULD remove worktree ${WT_P} "
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "newline apply: exits 0" "$rc"
chk_has "newline apply: SKIP reports odd path" "$out" "SKIP ${WT_P}: a path holds a newline or tab"
kept_all "newline apply" "$R" "$WT" feat/nl "$NL_FILE"
SW_NL="$SANDBOX/sweep-nl.json"
KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" sweep --worktrees --json "$R" > "$SW_NL" 2>/dev/null; rc=$?
chk "newline sweep: exits 0" "$rc"
chk "newline sweep: row verdict is keep" \
  "$(jq -e '.repos[0].rows[] | select(.kind == "worktree" and .branch == "feat/nl") | .verdict == "keep" and .reason == "a path holds a newline or tab"' "$SW_NL" >/dev/null 2>&1; echo $?)"

echo "=== 5. node_modules only: still removed on dry run and apply ==="
IFS=$'\t' read -r R WT WT_P <<< "$(mk_case nm feat/nm)"
mkdir -p "$WT/node_modules/pkg"
printf 'module.exports = 1;\n' > "$WT/node_modules/pkg/index.js"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "node_modules dry-run: exits 0" "$rc"
chk_has "node_modules dry-run: prints WOULD remove" "$out" "WOULD remove worktree ${WT_P} [feat/nm, unlocked] and delete feat/nm"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "node_modules apply: exits 0" "$rc"
chk "node_modules apply: worktree removed" "$([ ! -e "$WT" ]; echo $?)"
chk "node_modules apply: branch deleted" "$(git -C "$R" show-ref --verify --quiet refs/heads/feat/nm && echo 1 || echo 0)"

echo "=== 6. no ignored file: still removed on dry run and apply ==="
IFS=$'\t' read -r R WT WT_P <<< "$(mk_case clean feat/clean)"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "clean dry-run: exits 0" "$rc"
chk_has "clean dry-run: prints WOULD remove" "$out" "WOULD remove worktree ${WT_P} [feat/clean, unlocked] and delete feat/clean"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "clean apply: exits 0" "$rc"
chk "clean apply: worktree removed" "$([ ! -e "$WT" ]; echo $?)"
chk "clean apply: branch deleted" "$(git -C "$R" show-ref --verify --quiet refs/heads/feat/clean && echo 1 || echo 0)"

echo "=== 7. .claude copy: identical removed, differing kept ==="
git -C "$BARE" branch -f feat/cldiff refs/heads/feat/merged >/dev/null 2>&1
IFS=$'\t' read -r R WT_SAME WT_SAME_P <<< "$(mk_case clsame feat/clsame)"
WT_DIFF="$SANDBOX/wt-cldiff"
git -C "$R" worktree add -q -b feat/cldiff "$WT_DIFF" origin/feat/cldiff >/dev/null 2>&1
WT_DIFF_P="$(cd "$WT_DIFF" && pwd -P)"
mkdir -p "$R/.claude/rules" "$WT_SAME/.claude/rules" "$WT_DIFF/.claude/rules"
printf 'shared rule\n' > "$R/.claude/rules/r.md"
printf 'shared rule\n' > "$WT_SAME/.claude/rules/r.md"
printf 'local edit\n' > "$WT_DIFF/.claude/rules/r.md"

out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "claude dry-run: exits 0" "$rc"
chk_has "claude dry-run: identical copy prints WOULD remove" "$out" "WOULD remove worktree ${WT_SAME_P} [feat/clsame, unlocked] and delete feat/clsame"
chk_has "claude dry-run: differing copy prints SKIP" "$out" "SKIP ${WT_DIFF_P}: 1 ignored paths would be lost, first .claude/rules"
chk_no "claude dry-run: differing copy prints no WOULD" "$out" "WOULD remove worktree ${WT_DIFF_P} "

out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "claude apply: exits 0" "$rc"
chk "claude apply: identical worktree removed" "$([ ! -e "$WT_SAME" ]; echo $?)"
chk "claude apply: identical branch deleted" "$(git -C "$R" show-ref --verify --quiet refs/heads/feat/clsame && echo 1 || echo 0)"
kept_all "claude apply differing" "$R" "$WT_DIFF" feat/cldiff "$WT_DIFF/.claude/rules/r.md"
chk "claude apply: differing file content intact" "$(grep -qx 'local edit' "$WT_DIFF/.claude/rules/r.md"; echo $?)"

echo "=== 8. locked worktree with dead pid and ignored file: kept ==="
IFS=$'\t' read -r R WT WT_P <<< "$(mk_case deadlock feat/deadlock)"
( : ) & DEAD_PID=$!; wait "$DEAD_PID" 2>/dev/null
git -C "$R" worktree lock --reason "agent run (pid ${DEAD_PID} start 0)" "$WT" >/dev/null 2>&1
printf 'TOKEN=1\n' > "$WT/.env"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "dead-lock dry-run: exits 0" "$rc"
chk_has "dead-lock dry-run: SKIP names .env" "$out" "SKIP ${WT_P}: 1 ignored paths would be lost, first .env"
chk_no "dead-lock dry-run: no WOULD remove" "$out" "WOULD remove worktree ${WT_P} "
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "dead-lock apply: exits 0" "$rc"
chk_has "dead-lock apply: SKIP names .env" "$out" "SKIP ${WT_P}: 1 ignored paths would be lost, first .env"
kept_all "dead-lock apply" "$R" "$WT" feat/deadlock "$WT/.env"

echo "=== 9. ignored file created between first and second check via stubbed lsof ==="
LSOF_BIN="$SANDBOX/lsof-race-bin"
mkdir -p "$LSOF_BIN"
cat > "$LSOF_BIN/lsof" <<'STUB'
#!/usr/bin/env bash
case " $* " in
  *" -Fpcftn "*)
    n=0
    [ -f "$RACE_COUNT_FILE" ] && n="$(cat "$RACE_COUNT_FILE")"
    n=$(( n + 1 ))
    printf '%s\n' "$n" > "$RACE_COUNT_FILE"
    if [ "$n" -eq 2 ] && [ -n "${RACE_WT:-}" ]; then
      printf 'LATE=1\n' > "$RACE_WT/.env"
    fi
    ;;
esac
exit 0
STUB
chmod +x "$LSOF_BIN/lsof"

IFS=$'\t' read -r R WT WT_P <<< "$(mk_case race feat/race)"
RACE_CNT="$SANDBOX/race.cnt"
rm -f "$RACE_CNT"
out="$(PATH="$LSOF_BIN:$PATH" KIT_WRAP_SKIP_BUSY_CHECK=0 RACE_COUNT_FILE="$RACE_CNT" RACE_WT="$WT" \
  "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "race apply: exits 0" "$rc"
chk "race apply: lsof busy probe ran twice (snap then live)" "$([ "$(cat "$RACE_CNT" 2>/dev/null)" = "2" ]; echo $?)"
chk_has "race apply: second check prints SKIP naming .env" "$out" "SKIP ${WT_P}: 1 ignored paths would be lost, first .env"
kept_all "race apply" "$R" "$WT" feat/race "$WT/.env"

IFS=$'\t' read -r R WT WT_P <<< "$(mk_case racesw feat/racesw)"
RACE_SW_CNT="$SANDBOX/racesw.cnt"
SW_RACE="$SANDBOX/sweep-race.json"
rm -f "$RACE_SW_CNT"
PATH="$LSOF_BIN:$PATH" KIT_WRAP_SKIP_BUSY_CHECK=0 RACE_COUNT_FILE="$RACE_SW_CNT" RACE_WT="$WT" \
  "$WRAP" sweep --apply --worktrees --json "$R" > "$SW_RACE" 2>/dev/null; rc=$?
chk "race sweep: exits 0" "$rc"
chk "race sweep: second check emitted keep row" \
  "$(jq -e '.repos[0].rows[] | select(.kind == "worktree" and .branch == "feat/racesw") | .verdict == "keep" and .reason == "1 ignored paths would be lost, first .env"' "$SW_RACE" >/dev/null 2>&1; echo $?)"
kept_all "race sweep" "$R" "$WT" feat/racesw "$WT/.env"

echo "=== 10. failed _wt_status read keeps the worktree ==="
GIT_FAIL_BIN="$SANDBOX/git-fail-bin"
mkdir -p "$GIT_FAIL_BIN"
REAL_GIT="$(command -v git)"
cat > "$GIT_FAIL_BIN/git" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  [ "\$arg" = "--ignored=matching" ] && exit 1
done
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$GIT_FAIL_BIN/git"

IFS=$'\t' read -r R WT WT_P <<< "$(mk_case stfail feat/stfail)"
out="$(PATH="$GIT_FAIL_BIN:$PATH" KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "status-fail dry-run: exits 0" "$rc"
chk_has "status-fail dry-run: SKIP reports git status failed" "$out" "SKIP ${WT_P}: git status failed"
chk_no "status-fail dry-run: no WOULD remove" "$out" "WOULD remove worktree ${WT_P} "
out="$(PATH="$GIT_FAIL_BIN:$PATH" KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "status-fail apply: exits 0" "$rc"
chk_has "status-fail apply: SKIP reports git status failed" "$out" "SKIP ${WT_P}: git status failed"
kept_all "status-fail apply" "$R" "$WT" feat/stfail "$WT/a.txt"

# run_to <secs> <cmd...> -- runs command with a wall-clock timeout and reaps the child.
run_to() {
  local secs="$1"; shift
  if command -v timeout >/dev/null 2>&1; then timeout -k 2 "$secs" "$@"; return $?; fi
  if command -v gtimeout >/dev/null 2>&1; then gtimeout -k 2 "$secs" "$@"; return $?; fi
  "$@" &
  local cpid=$! wpid rc=0
  ( sleep "$secs"; kill -TERM "$cpid" 2>/dev/null; sleep 1; kill -KILL "$cpid" 2>/dev/null ) >/dev/null 2>&1 &
  wpid=$!
  wait "$cpid" 2>/dev/null || rc=$?
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
  return "$rc"
}

echo "=== 11. uncommitted work: late untracked/edit between checks, and showUntrackedFiles=no ==="
LSOF_ACT_BIN="$SANDBOX/lsof-act-bin"
mkdir -p "$LSOF_ACT_BIN"
cat > "$LSOF_ACT_BIN/lsof" <<'STUB'
#!/usr/bin/env bash
case " $* " in
  *" -Fpcftn "*)
    n=0
    [ -f "$LSOF_CNT_FILE" ] && n="$(cat "$LSOF_CNT_FILE")"
    n=$(( n + 1 ))
    printf '%s\n' "$n" > "$LSOF_CNT_FILE"
    if [ "$n" -eq 2 ] && [ -n "${LSOF_WT:-}" ]; then
      case "${LSOF_ACTION:-}" in
        untracked) printf 'LATE_UNTRACKED=1\n' > "$LSOF_WT/late-untracked.txt" ;;
        edit)      printf 'late edit\n' >> "$LSOF_WT/a.txt" ;;
        claude)    mkdir -p "$LSOF_WT/.claude/rules"
                   printf 'twin in linked only\n' > "$LSOF_WT/.claude/rules/r.md" ;;
      esac
    fi
    ;;
esac
exit 0
STUB
chmod +x "$LSOF_ACT_BIN/lsof"

IFS=$'\t' read -r R WT WT_P <<< "$(mk_case lateuntr feat/lateuntr)"
CNT="$SANDBOX/lateuntr.cnt"; rm -f "$CNT"
out="$(PATH="$LSOF_ACT_BIN:$PATH" KIT_WRAP_SKIP_BUSY_CHECK=0 LSOF_CNT_FILE="$CNT" LSOF_WT="$WT" LSOF_ACTION=untracked \
  "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "late-untracked apply: exits 0" "$rc"
chk "late-untracked apply: lsof probe ran twice" "$([ "$(cat "$CNT" 2>/dev/null)" = "2" ]; echo $?)"
chk_has "late-untracked apply: SKIP reports dirty" "$out" "SKIP ${WT_P}: dirty (uncommitted changes)"
kept_all "late-untracked apply" "$R" "$WT" feat/lateuntr "$WT/late-untracked.txt"

IFS=$'\t' read -r R WT WT_P <<< "$(mk_case lateedit feat/lateedit)"
CNT="$SANDBOX/lateedit.cnt"; rm -f "$CNT"
out="$(PATH="$LSOF_ACT_BIN:$PATH" KIT_WRAP_SKIP_BUSY_CHECK=0 LSOF_CNT_FILE="$CNT" LSOF_WT="$WT" LSOF_ACTION=edit \
  "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "late-edit apply: exits 0" "$rc"
chk "late-edit apply: lsof probe ran twice" "$([ "$(cat "$CNT" 2>/dev/null)" = "2" ]; echo $?)"
chk_has "late-edit apply: SKIP reports dirty" "$out" "SKIP ${WT_P}: dirty (uncommitted changes)"
kept_all "late-edit apply" "$R" "$WT" feat/lateedit "$WT/a.txt"
chk "late-edit apply: edited content intact" "$(grep -qx 'late edit' "$WT/a.txt"; echo $?)"

IFS=$'\t' read -r R WT WT_P <<< "$(mk_case hideuntr feat/hideuntr)"
git -C "$R" config status.showUntrackedFiles no
printf 'hidden untracked\n' > "$WT/untracked.txt"
chk "hide-untracked setup: git status --short is empty" "$([ -z "$(git -C "$WT" status --short 2>/dev/null)" ]; echo $?)"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "hide-untracked dry-run: exits 0" "$rc"
chk_has "hide-untracked dry-run: SKIP reports dirty" "$out" "SKIP ${WT_P}: dirty (uncommitted changes)"
chk_no "hide-untracked dry-run: no WOULD remove" "$out" "WOULD remove worktree ${WT_P} "
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "hide-untracked apply: exits 0" "$rc"
chk_has "hide-untracked apply: SKIP reports dirty" "$out" "SKIP ${WT_P}: dirty (uncommitted changes)"
kept_all "hide-untracked apply" "$R" "$WT" feat/hideuntr "$WT/untracked.txt"

echo "=== 12. nested checkouts: submodule, gitlink without .gitmodules, modules dir, uninitialized ==="
SUB_SEED="$SANDBOX/submod-seed"
SUB_BARE="$SANDBOX/submod-origin.git"
mkdir -p "$SUB_SEED"
git -C "$SUB_SEED" init -q
git -C "$SUB_SEED" symbolic-ref HEAD refs/heads/main
printf 'sub\n' > "$SUB_SEED/s.txt"
git -C "$SUB_SEED" add -A
git -C "$SUB_SEED" commit -q -m "chore: sub"
SUB_SHA="$(git -C "$SUB_SEED" rev-parse HEAD)"
git clone -q --bare "$SUB_SEED" "$SUB_BARE"

SP_SEED="$SANDBOX/sp-seed"
SP_BARE="$SANDBOX/sp-origin.git"
mkdir -p "$SP_SEED"
git -C "$SP_SEED" init -q
git -C "$SP_SEED" symbolic-ref HEAD refs/heads/main
printf 'parent\n' > "$SP_SEED/p.txt"
git -C "$SP_SEED" add -A
git -C "$SP_SEED" commit -q -m "chore: parent"
git -C "$SP_SEED" checkout -q -b feat/submerged
git -C "$SP_SEED" -c protocol.file.allow=always submodule add -q "$SUB_BARE" sub >/dev/null 2>&1
git -C "$SP_SEED" commit -q -m "feat: add submodule"
git -C "$SP_SEED" checkout -q main
git -C "$SP_SEED" merge -q --no-ff --no-edit feat/submerged
git clone -q --bare "$SP_SEED" "$SP_BARE"

# 12a. initialized submodule: kept
git -C "$SP_BARE" branch -f feat/subinit refs/heads/feat/submerged >/dev/null 2>&1
R="$SANDBOX/repo-subinit"; WT="$SANDBOX/wt-subinit"
mkdir -p "$R"
git -C "$R" init -q
git -C "$R" remote add origin "$SP_BARE"
git -C "$R" fetch -q origin
git -C "$R" checkout -q -b main origin/main
git -C "$R" remote set-head origin main >/dev/null 2>&1
git -C "$R" worktree add -q -b feat/subinit "$WT" origin/feat/subinit >/dev/null 2>&1
git -C "$WT" -c protocol.file.allow=always submodule update --init -q >/dev/null 2>&1
WT_P="$(cd "$WT" && pwd -P)"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "sub-init dry-run: exits 0" "$rc"
chk_has "sub-init dry-run: SKIP names initialized submodule" "$out" "SKIP ${WT_P}: holds an initialized submodule (sub)"
chk_no "sub-init dry-run: no WOULD remove" "$out" "WOULD remove worktree ${WT_P} "
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "sub-init apply: exits 0" "$rc"
chk_has "sub-init apply: SKIP names initialized submodule" "$out" "SKIP ${WT_P}: holds an initialized submodule (sub)"
kept_all "sub-init apply" "$R" "$WT" feat/subinit "$WT/sub/.git"

# 12b. gitlink in index with .git on disk, no .gitmodules: kept
GL_SEED="$SANDBOX/gl-seed"
GL_BARE="$SANDBOX/gl-origin.git"
mkdir -p "$GL_SEED"
git -C "$GL_SEED" init -q
git -C "$GL_SEED" symbolic-ref HEAD refs/heads/main
printf 'parent\n' > "$GL_SEED/p.txt"
git -C "$GL_SEED" add -A
git -C "$GL_SEED" commit -q -m "chore: parent"
git -C "$GL_SEED" checkout -q -b feat/glmerged
git -C "$GL_SEED" update-index --add --cacheinfo "160000,${SUB_SHA},nested"
git -C "$GL_SEED" commit -q -m "feat: add bare gitlink"
git -C "$GL_SEED" checkout -q main
git -C "$GL_SEED" merge -q --no-ff --no-edit feat/glmerged
git clone -q --bare "$GL_SEED" "$GL_BARE"

git -C "$GL_BARE" branch -f feat/gl refs/heads/feat/glmerged >/dev/null 2>&1
R="$SANDBOX/repo-gl"; WT="$SANDBOX/wt-gl"
mkdir -p "$R"
git -C "$R" init -q
git -C "$R" remote add origin "$GL_BARE"
git -C "$R" fetch -q origin
git -C "$R" checkout -q -b main origin/main
git -C "$R" remote set-head origin main >/dev/null 2>&1
git -C "$R" worktree add -q -b feat/gl "$WT" origin/feat/gl >/dev/null 2>&1
rm -rf "$WT/nested"
git clone -q "$SUB_BARE" "$WT/nested"
WT_P="$(cd "$WT" && pwd -P)"
chk "gitlink setup: no .gitmodules exists" "$([ ! -e "$WT/.gitmodules" ]; echo $?)"
chk "gitlink setup: worktree status is clean" "$([ -z "$(git -C "$WT" status --short 2>/dev/null)" ]; echo $?)"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "gitlink dry-run: exits 0" "$rc"
chk_has "gitlink dry-run: SKIP names nested" "$out" "SKIP ${WT_P}: holds an initialized submodule (nested)"
chk_no "gitlink dry-run: no WOULD remove" "$out" "WOULD remove worktree ${WT_P} "
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "gitlink apply: exits 0" "$rc"
chk_has "gitlink apply: SKIP names nested" "$out" "SKIP ${WT_P}: holds an initialized submodule (nested)"
kept_all "gitlink apply" "$R" "$WT" feat/gl "$WT/nested/.git"

# 12c. worktree own git dir holds a non-empty modules directory: kept
IFS=$'\t' read -r R WT WT_P <<< "$(mk_case moddir feat/moddir)"
WT_GD="$(git -C "$WT" rev-parse --path-format=absolute --git-dir)"
mkdir -p "$WT_GD/modules/oldsub"
printf 'ref: refs/heads/main\n' > "$WT_GD/modules/oldsub/HEAD"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "modules-dir dry-run: exits 0" "$rc"
chk_has "modules-dir dry-run: SKIP reports modules/" "$out" "SKIP ${WT_P}: holds submodule data in git dir (modules/)"
chk_no "modules-dir dry-run: no WOULD remove" "$out" "WOULD remove worktree ${WT_P} "
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "modules-dir apply: exits 0" "$rc"
chk_has "modules-dir apply: SKIP reports modules/" "$out" "SKIP ${WT_P}: holds submodule data in git dir (modules/)"
kept_all "modules-dir apply" "$R" "$WT" feat/moddir "$WT_GD/modules/oldsub/HEAD"

# 12d. submodule never initialized: still removed
git -C "$SP_BARE" branch -f feat/subuninit refs/heads/feat/submerged >/dev/null 2>&1
R="$SANDBOX/repo-subuninit"; WT="$SANDBOX/wt-subuninit"
mkdir -p "$R"
git -C "$R" init -q
git -C "$R" remote add origin "$SP_BARE"
git -C "$R" fetch -q origin
git -C "$R" checkout -q -b main origin/main
git -C "$R" remote set-head origin main >/dev/null 2>&1
git -C "$R" worktree add -q -b feat/subuninit "$WT" origin/feat/subuninit >/dev/null 2>&1
WT_P="$(cd "$WT" && pwd -P)"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "sub-uninit dry-run: exits 0" "$rc"
chk_has "sub-uninit dry-run: prints WOULD remove" "$out" "WOULD remove worktree ${WT_P} [feat/subuninit, unlocked] and delete feat/subuninit"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "sub-uninit apply: exits 0" "$rc"
chk "sub-uninit apply: worktree removed" "$([ ! -e "$WT" ]; echo $?)"
chk "sub-uninit apply: branch deleted" "$(git -C "$R" show-ref --verify --quiet refs/heads/feat/subuninit && echo 1 || echo 0)"

echo "=== 13. hidden edits: skip-worktree and assume-unchanged ==="
IFS=$'\t' read -r R WT WT_P <<< "$(mk_case skipwt feat/skipwt)"
git -C "$WT" update-index --skip-worktree a.txt
printf 'hidden skip-worktree edit\n' >> "$WT/a.txt"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "skip-worktree dry-run: exits 0" "$rc"
chk_has "skip-worktree dry-run: SKIP reports hidden edits" "$out" "SKIP ${WT_P}: skip-worktree or assume-unchanged entries hide their edits"
chk_no "skip-worktree dry-run: no WOULD remove" "$out" "WOULD remove worktree ${WT_P} "
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "skip-worktree apply: exits 0" "$rc"
chk_has "skip-worktree apply: SKIP reports hidden edits" "$out" "SKIP ${WT_P}: skip-worktree or assume-unchanged entries hide their edits"
kept_all "skip-worktree apply" "$R" "$WT" feat/skipwt "$WT/a.txt"
chk "skip-worktree apply: edited content intact" "$(grep -qx 'hidden skip-worktree edit' "$WT/a.txt"; echo $?)"

IFS=$'\t' read -r R WT WT_P <<< "$(mk_case assumeu feat/assumeu)"
git -C "$WT" update-index --assume-unchanged a.txt
printf 'hidden assume-unchanged edit\n' >> "$WT/a.txt"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "assume-unchanged dry-run: exits 0" "$rc"
chk_has "assume-unchanged dry-run: SKIP reports hidden edits" "$out" "SKIP ${WT_P}: skip-worktree or assume-unchanged entries hide their edits"
chk_no "assume-unchanged dry-run: no WOULD remove" "$out" "WOULD remove worktree ${WT_P} "
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "assume-unchanged apply: exits 0" "$rc"
chk_has "assume-unchanged apply: SKIP reports hidden edits" "$out" "SKIP ${WT_P}: skip-worktree or assume-unchanged entries hide their edits"
kept_all "assume-unchanged apply" "$R" "$WT" feat/assumeu "$WT/a.txt"
chk "assume-unchanged apply: edited content intact" "$(grep -qx 'hidden assume-unchanged edit' "$WT/a.txt"; echo $?)"

echo "=== 14. 5000 flat ignored files: linear runtime within 20s ==="
IFS=$'\t' read -r R WT WT_P <<< "$(mk_case scale5k feat/scale5k)"
WT="$WT" awk 'BEGIN { for (i = 1; i <= 5000; i++) printf "%s/flat-ignored-artifact-entry-file-%04d.tmp%c", ENVIRON["WT"], i, 0 }' | xargs -0 touch
t0="$(date +%s)"
out="$(run_to 25 env KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
t1="$(date +%s)"
elapsed=$(( t1 - t0 ))
echo "  (scale5k dry-run elapsed: ${elapsed}s)"
chk "scale5k dry-run: exits 0" "$rc"
chk "scale5k dry-run: completed within 20s (${elapsed}s)" "$([ "$elapsed" -le 20 ]; echo $?)"
chk_has "scale5k dry-run: SKIP reports 5000 ignored paths" "$out" "SKIP ${WT_P}: 5000 ignored paths would be lost, first flat-ignored-artifact-entry-file-0001.tmp"
chk_no "scale5k dry-run: no WOULD remove" "$out" "WOULD remove worktree ${WT_P} "

echo "=== 15. write after second full check and failed final status read: kept ==="
GIT_POST2_BIN="$SANDBOX/git-post2-bin"
mkdir -p "$GIT_POST2_BIN"
cat > "$GIT_POST2_BIN/git" <<EOF
#!/usr/bin/env bash
is_ign=0
for arg in "\$@"; do
  [ "\$arg" = "--ignored=matching" ] && is_ign=1
done
if [ "\$is_ign" = 1 ]; then
  n=0
  [ -f "\$POST2_CNT" ] && n="\$(cat "\$POST2_CNT")"
  n=\$(( n + 1 ))
  printf '%s\n' "\$n" > "\$POST2_CNT"
  if [ "\$n" -eq 3 ] && [ "\${POST2_MODE:-}" = "fail3" ]; then
    exit 1
  fi
  "$REAL_GIT" "\$@"; rc=\$?
  if [ "\$n" -eq 2 ] && [ "\${POST2_MODE:-}" = "write2" ] && [ -n "\${POST2_WT:-}" ]; then
    printf 'AFTER2=1\n' > "\$POST2_WT/.env"
  fi
  exit "\$rc"
fi
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$GIT_POST2_BIN/git"

IFS=$'\t' read -r R WT WT_P <<< "$(mk_case post2w feat/post2w)"
CNT="$SANDBOX/post2w.cnt"; rm -f "$CNT"
out="$(PATH="$GIT_POST2_BIN:$PATH" KIT_WRAP_SKIP_BUSY_CHECK=1 POST2_CNT="$CNT" POST2_MODE=write2 POST2_WT="$WT" \
  "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "post2-write apply: exits 0" "$rc"
chk "post2-write apply: status read ran 3 times" "$([ "$(cat "$CNT" 2>/dev/null)" = "3" ]; echo $?)"
chk_has "post2-write apply: SKIP reports status changed" "$out" "SKIP ${WT_P}: status changed before removal"
kept_all "post2-write apply" "$R" "$WT" feat/post2w "$WT/.env"

IFS=$'\t' read -r R WT WT_P <<< "$(mk_case post2f feat/post2f)"
CNT="$SANDBOX/post2f.cnt"; rm -f "$CNT"
out="$(PATH="$GIT_POST2_BIN:$PATH" KIT_WRAP_SKIP_BUSY_CHECK=1 POST2_CNT="$CNT" POST2_MODE=fail3 POST2_WT="$WT" \
  "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "post2-fail apply: exits 0" "$rc"
chk "post2-fail apply: status read ran 3 times" "$([ "$(cat "$CNT" 2>/dev/null)" = "3" ]; echo $?)"
chk_has "post2-fail apply: SKIP reports git status failed" "$out" "SKIP ${WT_P}: git status failed"
kept_all "post2-fail apply" "$R" "$WT" feat/post2f "$WT/a.txt"

echo "=== 16. symlinked directory in main checkout refuses twin ==="
IFS=$'\t' read -r R WT WT_P <<< "$(mk_case symdir1 feat/symdir1)"
mkdir -p "$WT/.claude/rules" "$R/.claude"
printf 'only copy\n' > "$WT/.claude/rules/r.md"
ln -s "$WT/.claude/rules" "$R/.claude/rules"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "symdir-self dry-run: exits 0" "$rc"
chk_has "symdir-self dry-run: SKIP names .claude/rules" "$out" "SKIP ${WT_P}: 1 ignored paths would be lost, first .claude/rules"
chk_no "symdir-self dry-run: no WOULD remove" "$out" "WOULD remove worktree ${WT_P} "
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "symdir-self apply: exits 0" "$rc"
chk_has "symdir-self apply: SKIP names .claude/rules" "$out" "SKIP ${WT_P}: 1 ignored paths would be lost, first .claude/rules"
kept_all "symdir-self apply" "$R" "$WT" feat/symdir1 "$WT/.claude/rules/r.md"
chk "symdir-self apply: file content intact" "$(grep -qx 'only copy' "$WT/.claude/rules/r.md"; echo $?)"

IFS=$'\t' read -r R WT WT_P <<< "$(mk_case symdir2 feat/symdir2)"
mkdir -p "$WT/.claude/rules" "$SANDBOX/ext-cl/rules"
printf 'same\n' > "$WT/.claude/rules/r.md"
printf 'same\n' > "$SANDBOX/ext-cl/rules/r.md"
ln -s "$SANDBOX/ext-cl" "$R/.claude"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R" 2>&1)"; rc=$?
chk "symdir-top dry-run: exits 0" "$rc"
chk_has "symdir-top dry-run: SKIP names .claude/rules" "$out" "SKIP ${WT_P}: 1 ignored paths would be lost, first .claude/rules"
chk_no "symdir-top dry-run: no WOULD remove" "$out" "WOULD remove worktree ${WT_P} "
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R" 2>&1)"; rc=$?
chk "symdir-top apply: exits 0" "$rc"
chk_has "symdir-top apply: SKIP names .claude/rules" "$out" "SKIP ${WT_P}: 1 ignored paths would be lost, first .claude/rules"
kept_all "symdir-top apply" "$R" "$WT" feat/symdir2 "$WT/.claude/rules/r.md"

echo "=== 17. linked worktree as repo arg holds twin while main checkout does not ==="
# 17a. twin present before check 1
IFS=$'\t' read -r R WT WT_P <<< "$(mk_case linkarg1 feat/linkarg1)"
WT_ARG="$SANDBOX/wt-linkholder1"
git -C "$R" worktree add -q -b feat/holder1 "$WT_ARG" main >/dev/null 2>&1
git -C "$R" checkout -q --detach main
mkdir -p "$WT_ARG/.claude/rules" "$WT/.claude/rules"
printf 'twin in linked only\n' > "$WT_ARG/.claude/rules/r.md"
printf 'twin in linked only\n' > "$WT/.claude/rules/r.md"
chk "linkarg1 setup: main checkout lacks .claude" "$([ ! -e "$R/.claude" ]; echo $?)"
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$WT_ARG" 2>&1)"; rc=$?
chk "linkarg1 dry-run: exits 0" "$rc"
chk_has "linkarg1 dry-run: SKIP names .claude/rules" "$out" "SKIP ${WT_P}: 1 ignored paths would be lost, first .claude/rules"
chk_no "linkarg1 dry-run: no WOULD remove" "$out" "WOULD remove worktree ${WT_P} "
out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$WT_ARG" 2>&1)"; rc=$?
chk "linkarg1 apply: exits 0" "$rc"
chk_has "linkarg1 apply: SKIP names .claude/rules" "$out" "SKIP ${WT_P}: 1 ignored paths would be lost, first .claude/rules"
kept_all "linkarg1 apply" "$R" "$WT" feat/linkarg1 "$WT/.claude/rules/r.md"

# 17b. twin created between check 1 and check 2 via stubbed lsof
IFS=$'\t' read -r R WT WT_P <<< "$(mk_case linkarg2 feat/linkarg2)"
WT_ARG="$SANDBOX/wt-linkholder2"
git -C "$R" worktree add -q -b feat/holder2 "$WT_ARG" main >/dev/null 2>&1
git -C "$R" checkout -q --detach main
mkdir -p "$WT_ARG/.claude/rules"
printf 'twin in linked only\n' > "$WT_ARG/.claude/rules/r.md"
chk "linkarg2 setup: main checkout lacks .claude" "$([ ! -e "$R/.claude" ]; echo $?)"
CNT="$SANDBOX/linkarg2.cnt"; rm -f "$CNT"
out="$(PATH="$LSOF_ACT_BIN:$PATH" KIT_WRAP_SKIP_BUSY_CHECK=0 LSOF_CNT_FILE="$CNT" LSOF_WT="$WT" LSOF_ACTION=claude \
  "$WRAP" apply --apply --worktrees "$WT_ARG" 2>&1)"; rc=$?
chk "linkarg2 apply: exits 0" "$rc"
chk "linkarg2 apply: lsof probe ran twice" "$([ "$(cat "$CNT" 2>/dev/null)" = "2" ]; echo $?)"
chk_has "linkarg2 apply: SKIP names .claude/rules" "$out" "SKIP ${WT_P}: 1 ignored paths would be lost, first .claude/rules"
kept_all "linkarg2 apply" "$R" "$WT" feat/linkarg2 "$WT/.claude/rules/r.md"

echo
if [ "$FAIL" -gt 0 ]; then
  echo "test-wrap-apply-ignored: $PASS passed, $FAIL FAILED of $TOTAL" >&2
  exit 1
fi
echo "test-wrap-apply-ignored: all $PASS passed"
