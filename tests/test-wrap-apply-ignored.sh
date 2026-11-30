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

echo
if [ "$FAIL" -gt 0 ]; then
  echo "test-wrap-apply-ignored: $PASS passed, $FAIL FAILED of $TOTAL" >&2
  exit 1
fi
echo "test-wrap-apply-ignored: all $PASS passed"
