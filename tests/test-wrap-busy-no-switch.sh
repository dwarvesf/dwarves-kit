#!/usr/bin/env bash
# test-wrap-busy-no-switch.sh -- D13: busy check cannot be bypassed by KIT_WRAP_SKIP_BUSY_CHECK,
# and post-merge local branch deletes are leased to the verified tip.
# modules under test: lib/wrap/wrap.sh lib/wrap/wrap-common.sh lib/wrap/wrap-apply.sh lib/wrap/wrap-sweep.sh lib/wrap/wrap-land.sh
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
chk_no()  { chk "$1" "$({ trap '' PIPE; printf '%s' "$2" 2>/dev/null || :; } | grep -qF -- "$3" && echo 1 || echo 0)"; }

SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/dk-wrap-d13.XXXXXX")" || exit 1
SANDBOX="$(cd "$SANDBOX" && pwd)"
SANDBOX_P="$(cd "$SANDBOX" && pwd -P)"
HOLDER_PIDS=""
cleanup() {
  local p
  for p in $HOLDER_PIDS; do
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

# Build a seed repo + bare origin + clone.
mk_repo() { # mk_repo <name> -> prints "<clone>\t<bare>"
  local name="$1"
  local seed="$SANDBOX/seed-$name" bare="$SANDBOX/bare-$name.git" clone="$SANDBOX/repo-$name"
  mkdir -p "$seed" "$clone"
  git -C "$seed" init -q
  git -C "$seed" symbolic-ref HEAD refs/heads/main
  printf 'base\n' > "$seed/a.txt"
  git -C "$seed" add a.txt
  git -C "$seed" commit -qm "chore: base"
  git clone -q --bare "$seed" "$bare"
  git clone -q "$bare" "$clone"
  git -C "$clone" remote set-head origin main >/dev/null 2>&1
  printf '%s\t%s\n' "$clone" "$bare"
}

mk_merged_branch() { # mk_merged_branch <clone> <bare> <branch> <file>
  local clone="$1" bare="$2" br="$3" fname="$4"
  git -C "$clone" checkout -q -b "$br" main
  printf '%s\n' "$br" > "$clone/$fname"
  git -C "$clone" add "$fname"
  git -C "$clone" commit -qm "feat: $br"
  git -C "$clone" checkout -q main
  git -C "$clone" merge -q --no-ff --no-edit "$br"
  git -C "$bare" fetch -q "$clone" refs/heads/main:refs/heads/main
  git -C "$clone" fetch -q origin
}

echo "=== 1. D13 busy check works even when KIT_WRAP_SKIP_BUSY_CHECK=1 is set ==="
IFS=$'\t' read -r R1 B1 <<< "$(mk_repo busy)"
mk_merged_branch "$R1" "$B1" feat/busy busy.txt
WT1="$SANDBOX_P/wt-busy"
git -C "$R1" worktree add -q "$WT1" feat/busy
( cd "$WT1" && exec sleep 60 ) &
HPID=$!
HOLDER_PIDS="$HOLDER_PIDS $HPID"
sleep 0.5

out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --worktrees "$R1" 2>&1)"; rc=$?
chk "busy dry-run with switch=1 exits 0" "$rc"
chk_has "busy dry-run with switch=1 still reports busy SKIP" "$out" "SKIP ${WT1}: busy, held by pid ${HPID}"
chk_no "busy dry-run with switch=1 does not emit WOULD remove" "$out" "WOULD remove worktree ${WT1} "

out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --worktrees "$R1" 2>&1)"; rc=$?
chk "busy apply --worktrees with switch=1 exits 0" "$rc"
chk_has "busy apply --worktrees with switch=1 still skips" "$out" "SKIP ${WT1}: busy, held by pid ${HPID}"
chk_ok "busy apply --worktrees with switch=1 kept worktree" test -d "$WT1"
chk_ok "busy apply --worktrees with switch=1 kept branch" git -C "$R1" show-ref --verify --quiet refs/heads/feat/busy

# Recreate if unmodified master deleted it, so --own and sweep also probe the switch.
if [ ! -d "$WT1" ]; then
  kill "$HPID" 2>/dev/null || true; wait "$HPID" 2>/dev/null || true
  mk_merged_branch "$R1" "$B1" feat/busy busy2.txt
  git -C "$R1" worktree add -q "$WT1" feat/busy
  ( cd "$WT1" && exec sleep 60 ) &
  HPID=$!; HOLDER_PIDS="$HOLDER_PIDS $HPID"; sleep 0.5
fi

out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --apply --own "$WT1" "$R1" 2>&1)"; rc=$?
chk "busy apply --own with switch=1 exits 0" "$rc"
chk_has "busy apply --own with switch=1 still skips" "$out" "SKIP ${WT1}: busy, held by pid ${HPID}"
chk_ok "busy apply --own with switch=1 kept worktree" test -d "$WT1"

if [ ! -d "$WT1" ]; then
  kill "$HPID" 2>/dev/null || true; wait "$HPID" 2>/dev/null || true
  mk_merged_branch "$R1" "$B1" feat/busy busy3.txt
  git -C "$R1" worktree add -q "$WT1" feat/busy
  ( cd "$WT1" && exec sleep 60 ) &
  HPID=$!; HOLDER_PIDS="$HOLDER_PIDS $HPID"; sleep 0.5
fi

SW1="$SANDBOX/sweep-busy.json"
KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" sweep --apply --worktrees --json "$R1" > "$SW1" 2>/dev/null; rc=$?
chk "busy sweep with switch=1 exits 0" "$rc"
chk_ok "busy sweep with switch=1 keeps row with busy reason and holder pid" \
  jq -e --argjson p "$HPID" '.repos[0].rows[] | select(.kind == "worktree" and .branch == "feat/busy") | .verdict == "keep" and (.reason | startswith("busy, held by pid")) and .holder == $p' "$SW1"
chk_ok "busy sweep with switch=1 kept worktree" test -d "$WT1"

kill "$HPID" 2>/dev/null || true; wait "$HPID" 2>/dev/null || true

if [ -d "$WT1" ]; then
  out="$("$WRAP" apply --apply --worktrees "$R1" 2>&1)"; rc=$?
  chk "idle worktree removed with no switch (exit 0)" "$rc"
  chk_not "idle worktree directory gone" test -e "$WT1"
  chk_not "idle worktree branch deleted" git -C "$R1" show-ref --verify --quiet refs/heads/feat/busy
fi

echo "=== 2. D13 archive-worktrees ignores KIT_WRAP_SKIP_BUSY_CHECK=1 ==="
IFS=$'\t' read -r R2 _ <<< "$(mk_repo arch)"
WT2="$SANDBOX_P/wt-arch"
git -C "$R2" worktree add -q -b feat/arch "$WT2" main
printf 'unmerged\n' > "$WT2/u.txt"
git -C "$WT2" add u.txt
git -C "$WT2" commit -qm "feat: unmerged work"
GD2="$(git -C "$WT2" rev-parse --path-format=absolute --git-dir)"
git -C "$WT2" reflog expire --expire=now --all >/dev/null 2>&1 || true
touch -t 202001010000 "$GD2/HEAD" "$GD2/commondir" "$WT2/u.txt"

out="$(KIT_WRAP_SKIP_BUSY_CHECK=1 "$WRAP" apply --archive-worktrees "$R2" 2>&1)"; rc=$?
chk "archive-worktrees dry-run with switch=1 exits 0" "$rc"
chk_no "archive-worktrees does not treat switch=1 as busy check unavailable" "$out" "busy check unavailable"
chk_has "archive-worktrees still previews archiving stale idle worktree with switch=1" "$out" "WOULD archive worktree ${WT2}"

echo "=== 3. D13 R1: leased branch delete in _apply_worktrees refuses moved branch ==="
IFS=$'\t' read -r R3 B3 <<< "$(mk_repo lease-wt)"
mk_merged_branch "$R3" "$B3" feat/lease-wt lwt.txt
WT3="$SANDBOX_P/wt-lease"
git -C "$R3" worktree add -q "$WT3" feat/lease-wt
OLD_TIP3="$(git -C "$R3" rev-parse refs/heads/feat/lease-wt)"
BLOB3="$(printf 'new commit in window\n' | git -C "$R3" hash-object -w --stdin)"
TREE3="$(printf '100644 blob %s\twindow.txt\n' "$BLOB3" | git -C "$R3" mktree)"
NEW_TIP3="$(git -C "$R3" commit-tree "$TREE3" -p "$OLD_TIP3" -m "feat: commit in window")"

ADV_SEAM="$SANDBOX/advance-branch.sh"
cat > "$ADV_SEAM" <<EOF
#!/usr/bin/env bash
git -C "\$2" update-ref refs/heads/feat/lease-wt "$NEW_TIP3"
exit 0
EOF
chmod +x "$ADV_SEAM"
printf '[wrap]\nworkspace_rm = "%s"\n' "$ADV_SEAM" > "$KIT_CONFIG_OPERATOR/kit.toml"

out="$("$WRAP" apply --apply --worktrees "$R3" 2>&1)"; rc=$?
chk_ok "leased worktree delete: exits 2 when branch moved in window" test "$rc" -eq 2
chk_ok "leased worktree delete: branch still exists" git -C "$R3" show-ref --verify --quiet refs/heads/feat/lease-wt
chk_ok "leased worktree delete: branch still points at new commit" \
  test "$(git -C "$R3" rev-parse refs/heads/feat/lease-wt 2>/dev/null)" = "$NEW_TIP3"
rm -f "$KIT_CONFIG_OPERATOR/kit.toml"

echo "=== 4. D13 R1: leased branch delete in _apply_branches refuses moved branch ==="
IFS=$'\t' read -r R4 B4 <<< "$(mk_repo lease-br)"
git -C "$R4" checkout -q -b feat/lease-br main
printf 'sq\n' > "$R4/sq.txt"
git -C "$R4" add sq.txt
git -C "$R4" commit -qm "feat: squash candidate"
OLD_TIP4="$(git -C "$R4" rev-parse refs/heads/feat/lease-br)"
git -C "$R4" checkout -q main
printf 'other\n' > "$R4/other.txt"
git -C "$R4" add other.txt
git -C "$R4" commit -qm "chore: diverge"
git -C "$B4" fetch -q "$R4" refs/heads/main:refs/heads/main
git -C "$R4" fetch -q origin
git -C "$R4" remote set-url origin "https://github.com/o/lease-br.git"
git -C "$R4" config "url.${B4}.insteadOf" "https://github.com/o/lease-br.git"

BLOB4="$(printf 'race commit\n' | git -C "$R4" hash-object -w --stdin)"
TREE4="$(printf '100644 blob %s\trace.txt\n' "$BLOB4" | git -C "$R4" mktree)"
NEW_TIP4="$(git -C "$R4" commit-tree "$TREE4" -p "$OLD_TIP4" -m "feat: race commit")"

GH_RACE="$SANDBOX/gh-race"
mkdir -p "$GH_RACE"
cat > "$GH_RACE/gh" <<EOF
#!/usr/bin/env bash
case "\$1 \$2" in
  "auth status") exit 0 ;;
  "api graphql") exit 1 ;;
  "pr list")
    case "\$*" in
      *"--head feat/lease-br"*)
        git -C "$R4" update-ref refs/heads/feat/lease-br "$NEW_TIP4"
        printf '[{"number":10,"headRefName":"feat/lease-br","headRefOid":"%s","baseRefName":"main","mergedAt":"2026-01-01T00:00:00Z","isCrossRepository":false}]\n' "$OLD_TIP4"
        exit 0 ;;
      *)
        printf '[]\n'
        exit 0 ;;
    esac ;;
esac
exit 1
EOF
chmod +x "$GH_RACE/gh"

SW4="$SANDBOX/sweep-lease-br.json"
PATH="$GH_RACE:$PATH" "$WRAP" sweep --apply --json "$R4" > "$SW4" 2>"$SANDBOX/sweep-lease-br.err"; rc=$?
chk_ok "leased branch delete: sweep exits 2 when branch moved in window" test "$rc" -eq 2
chk_ok "leased branch delete: branch still exists" git -C "$R4" show-ref --verify --quiet refs/heads/feat/lease-br
chk_ok "leased branch delete: branch still points at new commit" \
  test "$(git -C "$R4" rev-parse refs/heads/feat/lease-br 2>/dev/null)" = "$NEW_TIP4"
chk_ok "leased branch delete: sweep JSON marks row error and deleted_tip null" \
  jq -e '.repos[0].rows[] | select(.kind == "branch" and .branch == "feat/lease-br") | .verdict == "error" and .deleted_tip == null' "$SW4"

echo "=== 5. D13 R1: unmoved branch is still deleted cleanly with branch config removed ==="
IFS=$'\t' read -r R5 B5 <<< "$(mk_repo lease-ok)"
mk_merged_branch "$R5" "$B5" feat/clean-del clean.txt
git -C "$R5" config branch.feat/clean-del.remote origin
git -C "$R5" config branch.feat/clean-del.merge refs/heads/feat/clean-del
out="$("$WRAP" apply --apply "$R5" 2>&1)"; rc=$?
chk "unmoved merged branch delete exits 0" "$rc"
chk_not "unmoved merged branch deleted" git -C "$R5" show-ref --verify --quiet refs/heads/feat/clean-del
chk_not "unmoved merged branch config section removed" git -C "$R5" config --get branch.feat/clean-del.remote

echo "=== 6. D13 B2: leased delete refuses a branch mid-rebase or mid-bisect ==="
# 6a) Rebase edit stop + amended unique commit: apply --apply must keep branch so rebase --continue lands it.
IFS=$'\t' read -r R6 B6 <<< "$(mk_repo b2-rebase)"
git -C "$R6" checkout -q -b feat/mid-rebase main
printf 'one\n' > "$R6/r1.txt"; git -C "$R6" add r1.txt; git -C "$R6" commit -qm "feat: r1"
printf 'two\n' > "$R6/r2.txt"; git -C "$R6" add r2.txt; git -C "$R6" commit -qm "feat: r2"
git -C "$R6" checkout -q main
git -C "$R6" merge -q --no-ff --no-edit feat/mid-rebase
git -C "$B6" fetch -q "$R6" refs/heads/main:refs/heads/main
git -C "$R6" fetch -q origin
WT6="$SANDBOX_P/wt-b2-rebase"
git -C "$R6" worktree add -q "$WT6" feat/mid-rebase
GIT_SEQUENCE_EDITOR="sed -i.bak '1s/^pick /edit /'" git -C "$WT6" rebase -q -i HEAD~2 >/dev/null 2>&1
printf 'amended unique work\n' > "$WT6/r1.txt"
git -C "$WT6" add r1.txt
git -C "$WT6" commit -q --amend -m "feat: r1 amended"

out="$("$WRAP" apply --apply "$R6" 2>&1)"; rc=$?
chk_ok "mid-rebase branch: apply --apply refuses delete (exit 2, got $rc)" test "$rc" -eq 2
chk_ok "mid-rebase branch: ref kept in place" git -C "$R6" show-ref --verify --quiet refs/heads/feat/mid-rebase
GIT_EDITOR=true git -C "$WT6" rebase --continue >/dev/null 2>&1; rb_rc=$?
chk "mid-rebase branch: rebase --continue exits 0" "$rb_rc"
chk_ok "mid-rebase branch: amended unique work landed on branch ref" \
  test "$(git -C "$R6" show feat/mid-rebase:r1.txt 2>/dev/null)" = "amended unique work"

# 6b) Bisect in progress: HEAD detached with BISECT_START naming branch; apply --apply must keep branch.
IFS=$'\t' read -r R7 B7 <<< "$(mk_repo b2-bisect)"
git -C "$R7" checkout -q -b feat/mid-bisect main
printf 'b1\n' > "$R7/b1.txt"; git -C "$R7" add b1.txt; git -C "$R7" commit -qm "feat: b1"
printf 'b2\n' > "$R7/b2.txt"; git -C "$R7" add b2.txt; git -C "$R7" commit -qm "feat: b2"
git -C "$R7" checkout -q main
git -C "$R7" merge -q --no-ff --no-edit feat/mid-bisect
git -C "$B7" fetch -q "$R7" refs/heads/main:refs/heads/main
git -C "$R7" fetch -q origin
WT7="$SANDBOX_P/wt-b2-bisect"
git -C "$R7" worktree add -q "$WT7" feat/mid-bisect
git -C "$WT7" bisect start HEAD HEAD~2 >/dev/null 2>&1

out="$("$WRAP" apply --apply "$R7" 2>&1)"; rc=$?
chk_ok "mid-bisect branch: apply --apply refuses delete (exit 2, got $rc)" test "$rc" -eq 2
chk_ok "mid-bisect branch: ref kept in place" git -C "$R7" show-ref --verify --quiet refs/heads/feat/mid-bisect
git -C "$WT7" bisect reset >/dev/null 2>&1; bs_rc=$?
chk "mid-bisect branch: bisect reset exits 0" "$bs_rc"

echo
if [ "$FAIL" -gt 0 ]; then echo "test-wrap-busy-no-switch: $PASS passed, $FAIL FAILED of $TOTAL" >&2; exit 1; fi
echo "test-wrap-busy-no-switch: all $PASS passed"
