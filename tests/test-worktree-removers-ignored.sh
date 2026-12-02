#!/usr/bin/env bash
# test-worktree-removers-ignored.sh -- wt.sh, orchestrate.sh, and board-writeback.sh keep unique ignored/uncommitted work before removing a worktree.
# modules under test: lib/wrap/wt-guard.sh lib/wrap/wrap-common.sh lib/wrap/wrap-apply.sh lib/goal/wt.sh lib/queue/orchestrate.sh lib/adapters/hermes/board-writeback.sh
set -uo pipefail

KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WT_SH="$KIT_DIR/lib/goal/wt.sh"
ORCH_SH="$KIT_DIR/lib/queue/orchestrate.sh"
WB_SH="$KIT_DIR/lib/adapters/hermes/board-writeback.sh"

PASS=0; FAIL=0; TOTAL=0
chk() {
  TOTAL=$(( TOTAL + 1 ))
  if [ "$2" -eq 0 ] 2>/dev/null; then echo "  PASS $1"; PASS=$(( PASS + 1 ))
  else echo "  FAIL $1"; FAIL=$(( FAIL + 1 )); fi
}
chk_cmd() { local lbl="$1"; shift; if "$@"; then chk "$lbl" 0; else chk "$lbl" 1; fi; }
chk_not() { local lbl="$1"; shift; if "$@"; then chk "$lbl" 1; else chk "$lbl" 0; fi; }
chk_has() {
  if { trap '' PIPE; printf '%s' "$2" 2>/dev/null || :; } | grep -qF -- "$3"; then chk "$1" 0
  else chk "$1" 1; fi
}

SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/dk-wt-removers.XXXXXX")" || exit 1
SANDBOX="$(cd "$SANDBOX" && pwd)"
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
export DWARVES_KIT_LOG_DIR="$SANDBOX/ledger"
export GOAL_REGISTRY_DIR="$SANDBOX/goal-reg"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$GIT_TEMPLATE_DIR" "$SANDBOX/stub" "$GOAL_REGISTRY_DIR"

cat > "$GIT_CONFIG_GLOBAL" <<EOF
[user]
	name = Test User
	email = test@example.invalid
[commit]
	gpgsign = false
[core]
	excludesFile = $SANDBOX/no-excludes
[init]
	defaultBranch = master
EOF

# ---------------------------------------------------------------------------
# Offline gh shim (answers auth status + pr list for merged/open + pr create)
# ---------------------------------------------------------------------------
SHIM_DIR="$SANDBOX/gh-shim"
mkdir -p "$SHIM_DIR"
cat > "$SANDBOX/stub/gh" <<'STUB'
#!/usr/bin/env bash
case "$1 ${2:-}" in
  "auth status") exit 0 ;;
  "pr list")
    state=""; head=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --state) state="$2"; shift 2 ;;
        --head)  head="$2"; shift 2 ;;
        *) shift ;;
      esac
    done
    if [ "$state" = "open" ]; then
      printf '[]\n'; exit 0
    fi
    if [ "$state" = "merged" ]; then
      key="${head//\//_}"
      if [ -f "$SHIM_DIR/merged-$key" ]; then
        cat "$SHIM_DIR/merged-$key"; exit 0
      fi
      printf '[]\n'; exit 0
    fi
    exit 1 ;;
  "pr create")
    printf 'https://github.com/example/repo/pull/99\n'; exit 0 ;;
esac
exit 1
STUB
chmod +x "$SANDBOX/stub/gh"
export SHIM_DIR
export PATH="$SANDBOX/stub:$PATH:/usr/sbin:/sbin"

# Build a small submodule bare repo for submodule tests.
SUB_SEED="$SANDBOX/sub-seed"
SUB_BARE="$SANDBOX/sub-origin.git"
mkdir -p "$SUB_SEED"
git -C "$SUB_SEED" init -q
git -C "$SUB_SEED" symbolic-ref HEAD refs/heads/master
printf 'sub\n' > "$SUB_SEED/s.txt"
git -C "$SUB_SEED" add -A
git -C "$SUB_SEED" commit -q -m "chore: sub"
git clone -q --bare "$SUB_SEED" "$SUB_BARE"

# ===========================================================================
echo "=== A. lib/goal/wt.sh close ==="
# ===========================================================================
mk_wt_case() { # mk_wt_case <name> [with-submod]
  local name="$1" with_sub="${2:-0}"
  local seed="$SANDBOX/wt-seed-$name" bare="$SANDBOX/wt-bare-$name.git" clone="$SANDBOX/wt-clone-$name" tip
  mkdir -p "$seed" "$clone"
  git -C "$seed" init -q
  git -C "$seed" symbolic-ref HEAD refs/heads/master
  printf '.env\nnotes/\nsubrepo/\nnode_modules/\n.claude/rules/\n' > "$seed/.gitignore"
  printf 'base\n' > "$seed/a.txt"
  git -C "$seed" add -A
  git -C "$seed" commit -q -m "chore: base"
  git -C "$seed" checkout -q -b feat/x
  printf 'feature\n' > "$seed/f.txt"
  git -C "$seed" add f.txt
  if [ "$with_sub" = 1 ]; then
    git -C "$seed" -c protocol.file.allow=always submodule add -q "$SUB_BARE" sub >/dev/null 2>&1
  fi
  git -C "$seed" commit -q -m "feat: x"
  tip="$(git -C "$seed" rev-parse HEAD)"
  git -C "$seed" checkout -q master
  git -C "$seed" merge -q --no-ff --no-edit feat/x
  git clone -q --bare "$seed" "$bare"
  git -C "$clone" init -q
  git -C "$clone" remote add origin "https://github.com/example/wt-$name.git"
  git -C "$clone" config "url.$bare.insteadOf" "https://github.com/example/wt-$name.git"
  git -C "$clone" fetch -q origin
  git -C "$clone" checkout -q -b master origin/master
  git -C "$clone" branch -q feat/x origin/feat/x
  ln -s "$KIT_DIR/lib" "$clone/lib"
  git -C "$clone" worktree add -q "$clone/.claude/worktrees/x" feat/x >/dev/null 2>&1
  if [ "$with_sub" = 1 ]; then
    git -C "$clone/.claude/worktrees/x" -c protocol.file.allow=always submodule update --init -q >/dev/null 2>&1
  fi
  printf '[{"headRefName":"feat/x","headRefOid":"%s","baseRefName":"master","mergedAt":"2026-01-01T00:00:00Z","isCrossRepository":false}]\n' "$tip" > "$SHIM_DIR/merged-feat_x"
  WT_CLONE="$clone"
  WT_BARE="$bare"
  WT_DIR="$clone/.claude/worktrees/x"
}
run_wt_close() { ( cd "$WT_CLONE" && bash "$WT_SH" close x feat 2>&1 ); }
wt_kept() {
  local lbl="$1" keep_file="$2"
  chk_cmd "$lbl: kept file exists" test -e "$keep_file"
  chk_cmd "$lbl: worktree exists" test -d "$WT_DIR"
  chk_cmd "$lbl: local branch exists" git -C "$WT_CLONE" show-ref --verify --quiet refs/heads/feat/x
  chk_cmd "$lbl: origin branch exists" git -C "$WT_BARE" show-ref --verify --quiet refs/heads/feat/x
}

# A1: unique ignored .env -> refuses
mk_wt_case env
printf 'SECRET=1\n' > "$WT_DIR/.env"
out="$(run_wt_close)"; rc=$?
chk_cmd "wt env: refuses (nonzero)" test "$rc" -ne 0
chk_has "wt env: says why (.env)" "$out" "1 ignored paths would be lost, first .env"
wt_kept "wt env" "$WT_DIR/.env"

# A2: ignored directory with file -> refuses
mk_wt_case dir
mkdir -p "$WT_DIR/notes"
printf 'keep me\n' > "$WT_DIR/notes/memo.txt"
out="$(run_wt_close)"; rc=$?
chk_cmd "wt dir: refuses (nonzero)" test "$rc" -ne 0
chk_has "wt dir: says why (notes)" "$out" "1 ignored paths would be lost, first notes"
wt_kept "wt dir" "$WT_DIR/notes/memo.txt"

# A3: ignored embedded git repo -> refuses
mk_wt_case subrepo
mkdir -p "$WT_DIR/subrepo"
git -C "$WT_DIR/subrepo" init -q
printf 'inner\n' > "$WT_DIR/subrepo/inner.txt"
git -C "$WT_DIR/subrepo" add -A
git -C "$WT_DIR/subrepo" commit -q -m "chore: inner"
out="$(run_wt_close)"; rc=$?
chk_cmd "wt subrepo: refuses (nonzero)" test "$rc" -ne 0
chk_has "wt subrepo: says why (subrepo)" "$out" "1 ignored paths would be lost, first subrepo"
wt_kept "wt subrepo" "$WT_DIR/subrepo/inner.txt"

# A4: dirty untracked file with showUntrackedFiles=no -> refuses
mk_wt_case dirty
git -C "$WT_CLONE" config status.showUntrackedFiles no
printf 'untracked\n' > "$WT_DIR/u.txt"
out="$(run_wt_close)"; rc=$?
chk_cmd "wt dirty: refuses (nonzero)" test "$rc" -ne 0
chk_has "wt dirty: says why (dirty)" "$out" "dirty (uncommitted changes)"
wt_kept "wt dirty" "$WT_DIR/u.txt"

# A5: hidden edit (skip-worktree) -> refuses
mk_wt_case skipwt
git -C "$WT_DIR" update-index --skip-worktree a.txt
printf 'hidden\n' >> "$WT_DIR/a.txt"
out="$(run_wt_close)"; rc=$?
chk_cmd "wt skip-worktree: refuses (nonzero)" test "$rc" -ne 0
chk_has "wt skip-worktree: says why" "$out" "skip-worktree or assume-unchanged"
wt_kept "wt skip-worktree" "$WT_DIR/a.txt"

# A6: initialized submodule -> refuses
mk_wt_case submod 1
out="$(run_wt_close)"; rc=$?
chk_cmd "wt submodule: refuses (nonzero)" test "$rc" -ne 0
chk_has "wt submodule: says why" "$out" "holds an initialized submodule (sub)"
wt_kept "wt submodule" "$WT_DIR/sub/.git"

# A7: differing .claude/ copy refuses; identical .claude/ copy removes
mk_wt_case cldiff
mkdir -p "$WT_CLONE/.claude/rules" "$WT_DIR/.claude/rules"
printf 'main copy\n' > "$WT_CLONE/.claude/rules/r.md"
printf 'local edit\n' > "$WT_DIR/.claude/rules/r.md"
out="$(run_wt_close)"; rc=$?
chk_cmd "wt claude-diff: refuses (nonzero)" test "$rc" -ne 0
chk_has "wt claude-diff: says why" "$out" "1 ignored paths would be lost, first .claude/rules"
wt_kept "wt claude-diff" "$WT_DIR/.claude/rules/r.md"

mk_wt_case clsame
mkdir -p "$WT_CLONE/.claude/rules" "$WT_DIR/.claude/rules"
printf 'shared\n' > "$WT_CLONE/.claude/rules/r.md"
printf 'shared\n' > "$WT_DIR/.claude/rules/r.md"
out="$(run_wt_close)"; rc=$?
chk "wt claude-same: closes cleanly (rc 0)" "$rc"
chk_not "wt claude-same: worktree removed" test -e "$WT_DIR"
chk_not "wt claude-same: local branch deleted" git -C "$WT_CLONE" show-ref --verify --quiet refs/heads/feat/x

# A8: regenerable node_modules only -> removes cleanly
mk_wt_case nm
mkdir -p "$WT_DIR/node_modules/pkg"
printf 'x\n' > "$WT_DIR/node_modules/pkg/index.js"
out="$(run_wt_close)"; rc=$?
chk "wt node_modules: closes cleanly (rc 0)" "$rc"
chk_not "wt node_modules: worktree removed" test -e "$WT_DIR"
chk_not "wt node_modules: local branch deleted" git -C "$WT_CLONE" show-ref --verify --quiet refs/heads/feat/x

# A9: clean worktree -> closes cleanly
mk_wt_case clean
out="$(run_wt_close)"; rc=$?
chk "wt clean: closes cleanly (rc 0)" "$rc"
chk_not "wt clean: worktree removed" test -e "$WT_DIR"
chk_not "wt clean: local branch deleted" git -C "$WT_CLONE" show-ref --verify --quiet refs/heads/feat/x
chk_not "wt clean: origin branch deleted" git -C "$WT_BARE" show-ref --verify --quiet refs/heads/feat/x

# A10: failed git status --ignored=matching -> refuses
REAL_GIT="$(command -v git)"
GIT_FAIL_BIN="$SANDBOX/git-fail-bin"
mkdir -p "$GIT_FAIL_BIN"
cat > "$GIT_FAIL_BIN/git" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  [ "\$arg" = "--ignored=matching" ] && exit 1
done
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$GIT_FAIL_BIN/git"

mk_wt_case stfail
out="$(PATH="$GIT_FAIL_BIN:$PATH" run_wt_close)"; rc=$?
chk_cmd "wt status-fail: refuses (nonzero)" test "$rc" -ne 0
chk_has "wt status-fail: says git status failed" "$out" "git status failed"
wt_kept "wt status-fail" "$WT_DIR/a.txt"

# A11: file written between pass 1 and pass 2 -> refuses (status changed before removal)
GIT_RACE_BIN="$SANDBOX/git-race-bin"
mkdir -p "$GIT_RACE_BIN"
cat > "$GIT_RACE_BIN/git" <<EOF
#!/usr/bin/env bash
is_ign=0
for arg in "\$@"; do
  [ "\$arg" = "--ignored=matching" ] && is_ign=1
done
if [ "\$is_ign" = 1 ]; then
  n=0
  [ -f "\$RACE_CNT" ] && n="\$(cat "\$RACE_CNT")"
  n=\$(( n + 1 ))
  printf '%s\n' "\$n" > "\$RACE_CNT"
  "$REAL_GIT" "\$@"; rc=\$?
  if [ "\$n" -eq 1 ] && [ -n "\${RACE_WT:-}" ]; then
    printf 'LATE=1\n' > "\$RACE_WT/.env"
  fi
  exit "\$rc"
fi
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$GIT_RACE_BIN/git"

mk_wt_case race
RACE_CNT="$SANDBOX/wt-race.cnt"; rm -f "$RACE_CNT"
out="$(PATH="$GIT_RACE_BIN:$PATH" RACE_CNT="$RACE_CNT" RACE_WT="$WT_DIR" run_wt_close)"; rc=$?
chk_cmd "wt race: refuses (nonzero)" test "$rc" -ne 0
chk_has "wt race: says status changed before removal" "$out" "status changed before removal"
wt_kept "wt race" "$WT_DIR/.env"

# ===========================================================================
echo "=== B. lib/queue/orchestrate.sh (_wave_worktree) ==="
# ===========================================================================
mk_wave_case() { # mk_wave_case <name> [cur_branch] [with_submod]
  local name="$1" cur_br="${2:-other/branch}" with_sub="${3:-0}"
  local repo="$SANDBOX/wave-repo-$name"
  mkdir -p "$repo"
  git -C "$repo" init -q
  git -C "$repo" symbolic-ref HEAD refs/heads/master
  printf '.env\nnotes/\nsubrepo/\nnode_modules/\n.claude/rules/\n' > "$repo/.gitignore"
  printf 'base\n' > "$repo/a.txt"
  git -C "$repo" add -A
  git -C "$repo" commit -q -m "chore: base"
  git -C "$repo" checkout -q -b "$cur_br"
  if [ "$with_sub" = 1 ]; then
    git -C "$repo" -c protocol.file.allow=always submodule add -q "$SUB_BARE" sub >/dev/null 2>&1
    git -C "$repo" commit -q -m "feat: sub"
  fi
  git -C "$repo" checkout -q master
  mkdir -p "$repo/.claude/worktrees"
  git -C "$repo" worktree add -q "$repo/.claude/worktrees/SG-01" "$cur_br" >/dev/null 2>&1
  if [ "$with_sub" = 1 ]; then
    git -C "$repo/.claude/worktrees/SG-01" -c protocol.file.allow=always submodule update --init -q >/dev/null 2>&1
  fi
  WAVE_REPO="$repo"
  WAVE_WT="$repo/.claude/worktrees/SG-01"
}
run_wave_wt() {
  bash -c 'source "$1"; _wave_worktree "$2" "$3" "$4"' _ "$ORCH_SH" "$WAVE_REPO" "SG-01" "feat/sg-01" 2>&1
}

# B1: wrong branch + ignored .env -> refuses, keeps worktree and .env
mk_wave_case env
printf 'KEY=1\n' > "$WAVE_WT/.env"
out="$(run_wave_wt)"; rc=$?
chk_cmd "wave env: refuses (nonzero)" test "$rc" -ne 0
chk_has "wave env: says why (.env)" "$out" "1 ignored paths would be lost, first .env"
chk_cmd "wave env: .env kept" test -f "$WAVE_WT/.env"
chk_cmd "wave env: still on original branch" test "$(git -C "$WAVE_WT" rev-parse --abbrev-ref HEAD)" = "other/branch"

# B2: wrong branch + ignored directory -> refuses
mk_wave_case dir
mkdir -p "$WAVE_WT/notes"
printf 'keep\n' > "$WAVE_WT/notes/memo.txt"
out="$(run_wave_wt)"; rc=$?
chk_cmd "wave dir: refuses (nonzero)" test "$rc" -ne 0
chk_has "wave dir: says why (notes)" "$out" "1 ignored paths would be lost, first notes"
chk_cmd "wave dir: memo.txt kept" test -f "$WAVE_WT/notes/memo.txt"

# B3: wrong branch + differing .claude copy -> refuses
mk_wave_case cldiff
mkdir -p "$WAVE_REPO/.claude/rules" "$WAVE_WT/.claude/rules"
printf 'main\n' > "$WAVE_REPO/.claude/rules/r.md"
printf 'diff\n' > "$WAVE_WT/.claude/rules/r.md"
out="$(run_wave_wt)"; rc=$?
chk_cmd "wave claude-diff: refuses (nonzero)" test "$rc" -ne 0
chk_has "wave claude-diff: says why" "$out" "1 ignored paths would be lost, first .claude/rules"
chk_cmd "wave claude-diff: differing file kept" grep -qx 'diff' "$WAVE_WT/.claude/rules/r.md"

# B4: same branch + dirty file -> refuses (does not wipe uncommitted work)
mk_wave_case dirty feat/sg-01
printf 'wip\n' > "$WAVE_WT/wip.txt"
out="$(run_wave_wt)"; rc=$?
chk_cmd "wave dirty: refuses (nonzero)" test "$rc" -ne 0
chk_has "wave dirty: says why (dirty)" "$out" "dirty (uncommitted changes)"
chk_cmd "wave dirty: wip.txt kept" test -f "$WAVE_WT/wip.txt"

# B5: wrong branch + hidden edit (skip-worktree) -> refuses
mk_wave_case skipwt
git -C "$WAVE_WT" update-index --skip-worktree a.txt
printf 'hidden\n' >> "$WAVE_WT/a.txt"
out="$(run_wave_wt)"; rc=$?
chk_cmd "wave skip-worktree: refuses (nonzero)" test "$rc" -ne 0
chk_has "wave skip-worktree: says why" "$out" "skip-worktree or assume-unchanged"
chk_cmd "wave skip-worktree: edited file kept" grep -qx 'hidden' "$WAVE_WT/a.txt"

# B6: wrong branch + initialized submodule -> refuses
mk_wave_case submod other/branch 1
out="$(run_wave_wt)"; rc=$?
chk_cmd "wave submodule: refuses (nonzero)" test "$rc" -ne 0
chk_has "wave submodule: says why" "$out" "holds an initialized submodule (sub)"
chk_cmd "wave submodule: sub/.git kept" test -e "$WAVE_WT/sub/.git"

# B7: wrong branch + regenerable node_modules only -> recreates on target branch
mk_wave_case nm
mkdir -p "$WAVE_WT/node_modules/pkg"
printf 'x\n' > "$WAVE_WT/node_modules/pkg/index.js"
out="$(run_wave_wt)"; rc=$?
chk "wave node_modules: recreates cleanly (rc 0)" "$rc"
chk_cmd "wave node_modules: now on target branch" test "$(git -C "$WAVE_WT" rev-parse --abbrev-ref HEAD)" = "feat/sg-01"

# B8: wrong branch + identical .claude copy -> recreates on target branch
mk_wave_case clsame
mkdir -p "$WAVE_REPO/.claude/rules" "$WAVE_WT/.claude/rules"
printf 'shared\n' > "$WAVE_REPO/.claude/rules/r.md"
printf 'shared\n' > "$WAVE_WT/.claude/rules/r.md"
out="$(run_wave_wt)"; rc=$?
chk "wave claude-same: recreates cleanly (rc 0)" "$rc"
chk_cmd "wave claude-same: now on target branch" test "$(git -C "$WAVE_WT" rev-parse --abbrev-ref HEAD)" = "feat/sg-01"

# B9: same branch + clean + ignored .env -> reuses without removing, keeps .env
mk_wave_case reuse feat/sg-01
printf 'KEEP=1\n' > "$WAVE_WT/.env"
out="$(run_wave_wt)"; rc=$?
chk "wave reuse: exits 0" "$rc"
chk_cmd "wave reuse: .env kept" test -f "$WAVE_WT/.env"

# B10: failed git status on wrong branch -> refuses
mk_wave_case stfail
out="$(PATH="$GIT_FAIL_BIN:$PATH" run_wave_wt)"; rc=$?
chk_cmd "wave status-fail: refuses (nonzero)" test "$rc" -ne 0
chk_has "wave status-fail: says git status failed" "$out" "git status failed"
chk_cmd "wave status-fail: worktree kept on old branch" test "$(git -C "$WAVE_WT" rev-parse --abbrev-ref HEAD)" = "other/branch"

# ===========================================================================
echo "=== C. lib/adapters/hermes/board-writeback.sh (lines 494 and 529) ==="
# ===========================================================================
mk_wb_case() { # mk_wb_case <name> [hook-type] [hook-body]
  local name="$1" htype="${2:-}" hbody="${3:-}"
  local seed="$SANDBOX/wb-seed-$name" bare="$SANDBOX/wb-bare-$name.git" repo="$SANDBOX/wb-repo-$name" hooks="$SANDBOX/wb-hooks-$name"
  mkdir -p "$seed/_meta" "$repo" "$hooks"
  git -C "$seed" init -q
  git -C "$seed" symbolic-ref HEAD refs/heads/master
  printf '.env\nnotes/\nnode_modules/\n.claude/rules/\n' > "$seed/.gitignore"
  cat > "$seed/_meta/BACKLOG.md" <<'EOF'
# Backlog

## Active queue

| ID | Item | Notes & source | Status |
|---|---|---|---|
| ID-001 | First item | notes | queued |
EOF
  git -C "$seed" add -A
  git -C "$seed" commit -q -m "chore: init backlog"
  git clone -q --bare "$seed" "$bare"
  git -C "$repo" init -q
  git -C "$repo" remote add origin "$bare"
  git -C "$repo" fetch -q origin
  git -C "$repo" checkout -q -b master origin/master
  if [ -n "$htype" ]; then
    printf '#!/usr/bin/env bash\n%s\n' "$hbody" > "$hooks/$htype"
    chmod +x "$hooks/$htype"
    git -C "$repo" config core.hooksPath "$hooks"
  fi
  WB_REPO="$(cd "$repo" && pwd -P)"
  WB_BACKLOG="$WB_REPO/_meta/BACKLOG.md"
  WB_CS="$(jq -nc --arg rr "$WB_REPO" --arg bf "$WB_BACKLOG" \
    '{origin:"wb:ID-001",repo:"wb",id:"ID-001",hermes_id:"t_1",board:"wb",backlog_file:$bf,repo_root:$rr,current_status:"queued",target_status:"claimed",hermes_status:"ready",row_hash:"abc"}')"
}
wb_find_wt() {
  git -C "$WB_REPO" worktree list --porcelain | awk '$1=="worktree"{print $2}' | grep 'board-writeback-wt' | head -1
}

# C1: post-commit cleanup (line 529) with unique ignored .env -> refuses removal, keeps .env, still emits snapshot line
mk_wb_case post-env post-checkout 'printf "WB_SECRET=1\n" > .env'
wb_out_file="$SANDBOX/wb-c1.out"; wb_err_file="$SANDBOX/wb-c1.err"
printf '%s\n' "$WB_CS" | GH_BIN="$SANDBOX/stub/gh" bash "$WB_SH" apply > "$wb_out_file" 2> "$wb_err_file"; rc=$?
chk "wb post-env: exits 0 (commit+PR+snapshot complete)" "$rc"
chk_has "wb post-env: stderr refuses removal naming .env" "$(cat "$wb_err_file")" "1 ignored paths would be lost, first .env"
chk_cmd "wb post-env: stdout still emits snapshot upsert line" jq -e '.op == "writeback" and .origin == "wb:ID-001"' "$wb_out_file" >/dev/null 2>&1
kept_wt="$(wb_find_wt)"
chk_cmd "wb post-env: scratch worktree kept" test -d "${kept_wt:-/nonexistent}"
chk_cmd "wb post-env: .env intact" grep -qx 'WB_SECRET=1' "${kept_wt:-/nonexistent}/.env"

# C2: post-commit cleanup (line 529) with ignored dir -> refuses removal
mk_wb_case post-dir post-checkout 'mkdir -p notes && printf "keep\n" > notes/memo.txt'
wb_err_file="$SANDBOX/wb-c2.err"
printf '%s\n' "$WB_CS" | GH_BIN="$SANDBOX/stub/gh" bash "$WB_SH" apply >/dev/null 2> "$wb_err_file"; rc=$?
chk_has "wb post-dir: stderr refuses removal naming notes" "$(cat "$wb_err_file")" "1 ignored paths would be lost, first notes"
kept_wt="$(wb_find_wt)"
chk_cmd "wb post-dir: notes/memo.txt kept" test -f "${kept_wt:-/nonexistent}/notes/memo.txt"

# C3: post-commit cleanup (line 529) with regenerable node_modules only -> removes cleanly
mk_wb_case post-nm post-checkout 'mkdir -p node_modules/pkg && printf "x\n" > node_modules/pkg/index.js'
wb_err_file="$SANDBOX/wb-c3.err"
printf '%s\n' "$WB_CS" | GH_BIN="$SANDBOX/stub/gh" bash "$WB_SH" apply >/dev/null 2> "$wb_err_file"; rc=$?
chk "wb post-nm: exits 0" "$rc"
chk_cmd "wb post-nm: scratch worktree removed" test -z "$(wb_find_wt)"

# C4: post-commit cleanup (line 529) differing .claude copy refuses; identical copy removes
mk_wb_case post-cldiff post-checkout 'mkdir -p .claude/rules && printf "local\n" > .claude/rules/r.md'
mkdir -p "$WB_REPO/.claude/rules"
printf 'main\n' > "$WB_REPO/.claude/rules/r.md"
wb_err_file="$SANDBOX/wb-c4a.err"
printf '%s\n' "$WB_CS" | GH_BIN="$SANDBOX/stub/gh" bash "$WB_SH" apply >/dev/null 2> "$wb_err_file"; rc=$?
chk_has "wb post-cldiff: refuses naming .claude/rules" "$(cat "$wb_err_file")" "1 ignored paths would be lost, first .claude/rules"
kept_wt="$(wb_find_wt)"
chk_cmd "wb post-cldiff: differing .claude file kept" grep -qx 'local' "${kept_wt:-/nonexistent}/.claude/rules/r.md"

mk_wb_case post-clsame post-checkout 'mkdir -p .claude/rules && printf "shared\n" > .claude/rules/r.md'
mkdir -p "$WB_REPO/.claude/rules"
printf 'shared\n' > "$WB_REPO/.claude/rules/r.md"
printf '%s\n' "$WB_CS" | GH_BIN="$SANDBOX/stub/gh" bash "$WB_SH" apply >/dev/null 2>/dev/null; rc=$?
chk "wb post-clsame: exits 0" "$rc"
chk_cmd "wb post-clsame: identical .claude copy removed cleanly" test -z "$(wb_find_wt)"

# C5: commit-failure cleanup (line 494) with unique ignored .env -> refuses removal, names .env, keeps .env
mk_wb_case cfail-env pre-commit 'printf "FAIL_ENV=1\n" > .env; exit 1'
wb_err_file="$SANDBOX/wb-c5.err"
printf '%s\n' "$WB_CS" | GH_BIN="$SANDBOX/stub/gh" bash "$WB_SH" apply >/dev/null 2> "$wb_err_file"; rc=$?
chk "wb cfail-env: exits 0 (handled error)" "$rc"
chk_has "wb cfail-env: stderr refuses removal naming .env" "$(cat "$wb_err_file")" "1 ignored paths would be lost, first .env"
kept_wt="$(wb_find_wt)"
chk_cmd "wb cfail-env: scratch worktree kept" test -d "${kept_wt:-/nonexistent}"
chk_cmd "wb cfail-env: .env intact" grep -qx 'FAIL_ENV=1' "${kept_wt:-/nonexistent}/.env"

# C6: commit-failure cleanup (line 494) with NO unique files -> resets BACKLOG edit and removes scratch worktree
mk_wb_case cfail-clean pre-commit 'exit 1'
wb_err_file="$SANDBOX/wb-c6.err"
printf '%s\n' "$WB_CS" | GH_BIN="$SANDBOX/stub/gh" bash "$WB_SH" apply >/dev/null 2> "$wb_err_file"; rc=$?
chk "wb cfail-clean: exits 0" "$rc"
chk_cmd "wb cfail-clean: scratch worktree removed cleanly" test -z "$(wb_find_wt)"

# C7: direct _wb_remove_worktree on failed git status -> refuses (nonzero)
mk_wb_case wb-stfail
STF_WT="$SANDBOX/wb-stfail-wt"
git -C "$WB_REPO" worktree add -q -b chore/stfail "$STF_WT" HEAD >/dev/null 2>&1
out="$(PATH="$GIT_FAIL_BIN:$PATH" bash -c 'source "$1"; _wb_remove_worktree "$2" "$3"' _ "$WB_SH" "$WB_REPO" "$STF_WT" 2>&1)"; rc=$?
chk_cmd "wb status-fail: _wb_remove_worktree refuses (nonzero)" test "$rc" -ne 0
chk_has "wb status-fail: says git status failed" "$out" "git status failed"
chk_cmd "wb status-fail: worktree kept" test -d "$STF_WT"

# ===========================================================================
echo "=== D. Shared helper reuse (one copy in lib/wrap/wt-guard.sh) ==="
# ===========================================================================
chk_cmd "shared helper file exists" test -f "$KIT_DIR/lib/wrap/wt-guard.sh"
def_count="$(grep -rl '^_wt_ignored_guard()' "$KIT_DIR/lib/" 2>/dev/null | wc -l | tr -d ' ')"
chk_cmd "exactly one _wt_ignored_guard definition in lib/" test "$def_count" = 1
for caller in lib/wrap/wrap-common.sh lib/goal/wt.sh lib/queue/orchestrate.sh lib/adapters/hermes/board-writeback.sh; do
  chk_cmd "$caller references wt-guard.sh" grep -q 'wt-guard\.sh' "$KIT_DIR/$caller"
done

echo
if [ "$FAIL" -gt 0 ]; then
  echo "test-worktree-removers-ignored: $PASS passed, $FAIL FAILED of $TOTAL" >&2
  exit 1
fi
echo "test-worktree-removers-ignored: all $PASS passed"
