#!/usr/bin/env bash
# test-wrap-land-remerge-checks.sh -- PR 1261 regression: after a conflict re-merge push,
# wrap land must wait for the checks on the newly pushed head to register and finish on a
# repo with pull_request workflows, the same way it does on the first push.
# modules under test: lib/wrap/wrap.sh lib/wrap/wrap-land.sh lib/wrap/wrap-ci.sh lib/wrap/wrap-merge.sh lib/wrap/wrap-common.sh
KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/lib/wrap-stub.sh
source "$KIT_DIR/tests/lib/wrap-stub.sh"

export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false GIT_CONFIG_KEY_1=gc.auto GIT_CONFIG_VALUE_1=0

build_pr1261_repo() {
  local name="$1" work="$TMPD/ld-work-$1" repo="$TMPD/ld-repo-$1"
  mkdir -p "$work/lib/registry" "$work/specs" "$work/docs/reference"
  git -C "$work" init -q; gitc "$work"
  git -C "$work" symbolic-ref HEAD refs/heads/main
  cat > "$work/lib/registry/feature-registry.sh" <<'GEN'
#!/usr/bin/env bash
root="$(cd "$(dirname "$0")/../.." && pwd)"
ls "$root/specs" | LC_ALL=C sort > "$root/docs/reference/FEATURES.md"
GEN
  chmod +x "$work/lib/registry/feature-registry.sh"
  echo a > "$work/specs/a.md"
  ( cd "$work" && bash lib/registry/feature-registry.sh generate )
  git -C "$work" add -A; git -C "$work" commit -qm base
  git clone -q --bare "$work" "$TMPD/ld-bare-$name"
  git clone -q "$TMPD/ld-bare-$name" "$repo"; gitc "$repo"
  git -C "$repo" remote set-head origin main >/dev/null 2>&1
  git -C "$repo" worktree add -q -b feat/land "$repo/wt" main >/dev/null 2>&1
  mkdir -p "$repo/wt/.github/workflows"
  printf 'on:\n  pull_request:\n    branches: [main]\njobs:\n  t:\n    runs-on: [self-hosted]\n' > "$repo/wt/.github/workflows/pr.yml"
  echo b > "$repo/wt/specs/b.md"
  ( cd "$repo/wt" && bash lib/registry/feature-registry.sh generate )
  git -C "$repo/wt" add -A; git -C "$repo/wt" commit -qm "feat: the landed change"
}

adv_regen() {
  local name="$1" adv="$TMPD/ld-adv-$1"
  git clone -q "$TMPD/ld-bare-$name" "$adv"; gitc "$adv"
  echo o > "$adv/specs/o.md"
  ( cd "$adv" && bash lib/registry/feature-registry.sh generate )
  git -C "$adv" add -A; git -C "$adv" commit -qm "origin: another feature"
  git -C "$adv" push -q origin main
}

mkdir -p "$TMPD/sleepshim"
printf '#!/bin/sh\necho slept >> "%s"\nexit 0\n' "$TMPD/sleep-pr1261.log" > "$TMPD/sleepshim/sleep"
chmod +x "$TMPD/sleepshim/sleep"

CHK_R1='{"name":"fast-tests","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-01T10:00:00Z","completedAt":"2026-12-01T10:01:00Z","detailsUrl":"https://gh/run/1"}'
CHK_R2_PEND='{"name":"fast-tests","status":"IN_PROGRESS","conclusion":null,"startedAt":"2026-12-01T10:05:00Z","completedAt":"0001-01-01T00:00:00Z","detailsUrl":"https://gh/run/2"}'
CHK_R2_OK='{"name":"fast-tests","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-01T10:05:00Z","completedAt":"2026-12-01T10:06:00Z","detailsUrl":"https://gh/run/2"}'
CHK_R2_FAIL='{"name":"fast-tests","status":"COMPLETED","conclusion":"FAILURE","startedAt":"2026-12-01T10:05:00Z","completedAt":"2026-12-01T10:06:00Z","detailsUrl":"https://gh/run/2"}'

echo "=== 1. delayed empty -> IN_PROGRESS -> SUCCESS on merged head ==="
build_pr1261_repo pr1261a
adv_regen pr1261a
LWT="$(cd "$TMPD/ld-repo-pr1261a/wt" && pwd -P)"
LTIP="$(git -C "$LWT" rev-parse HEAD)"
rm -f "$TMPD/sleep-pr1261.log"; : > "$GH_STUB_CALLS"; rm -f "$GH_STUB_CALLS".*
out="$(PATH="$TMPD/sleepshim:$PATH" GH_STUB_OPEN_PRS='[]' GH_STUB_CREATE_NUM=42 \
  GH_STUB_MERGE_FAILS=1 GH_STUB_MERGE_ERR='Pull Request is not mergeable' \
  GH_STUB_PR_42="{\"number\":42,\"title\":\"x\",\"headRefName\":\"feat/land\",\"baseRefName\":\"main\",\"mergeable\":\"MERGEABLE\",\"mergeStateStatus\":\"CLEAN\",\"statusCheckRollup\":[${CHK_R1}],\"headRefOid\":\"${LTIP}\"}" \
  GH_STUB_PR_42_3="{\"number\":42,\"title\":\"x\",\"headRefName\":\"feat/land\",\"baseRefName\":\"main\",\"mergeable\":\"CONFLICTING\",\"mergeStateStatus\":\"DIRTY\",\"statusCheckRollup\":[${CHK_R1}],\"headRefOid\":\"${LTIP}\"}" \
  GH_STUB_PR_42_4='{"number":42,"title":"x","headRefName":"feat/land","baseRefName":"main","mergeable":"MERGEABLE","mergeStateStatus":"CLEAN","statusCheckRollup":[],"headRefOid":"%REMERGE_TIP%"}' \
  GH_STUB_PR_42_5='{"statusCheckRollup":[]}' \
  GH_STUB_PR_42_6="{\"statusCheckRollup\":[${CHK_R2_PEND}]}" \
  GH_STUB_PR_42_7="{\"statusCheckRollup\":[${CHK_R2_OK}]}" \
  KIT_WRAP_LAND_REGISTER_SECS=60 KIT_WRAP_LAND_GRACE_SECS=30 KIT_WRAP_CARRY_CHECKS_SECS=60 \
  GH_STUB_LAND_REPO="$LWT" GH_STUB_LAND_REMOTE="$TMPD/ld-bare-pr1261a" \
  GH_STUB_LAND_BRANCH=feat/land GH_STUB_LAND_DEF=main "$WRAP" land "$LWT" 2>&1)"; rc=$?
chk "pr1261a: waits through empty + pending and merges when green" "$rc"
sleeps="$(wc -l < "$TMPD/sleep-pr1261.log" 2>/dev/null | tr -d ' ')"
if [ "${sleeps:-0}" -ge 2 ]; then s_ok=0; else s_ok=1; fi
chk "pr1261a: slept while waiting for new head checks to register and complete" "$s_ok"
views="$(awk '/^pr merge 42 /{m++; if(m==2) exit} /^pr view 42 /{c++} END{print c+0}' "$GH_STUB_CALLS")"
if [ "${views:-0}" -ge 7 ]; then v_ok=0; else v_ok=1; fi
chk "pr1261a: polled through check completion before second merge" "$v_ok"

echo "=== 2. delayed empty -> IN_PROGRESS -> FAILURE refuses second merge ==="
build_pr1261_repo pr1261b
adv_regen pr1261b
LWT="$(cd "$TMPD/ld-repo-pr1261b/wt" && pwd -P)"
LTIP="$(git -C "$LWT" rev-parse HEAD)"
rm -f "$TMPD/sleep-pr1261.log"; : > "$GH_STUB_CALLS"; rm -f "$GH_STUB_CALLS".*
out="$(PATH="$TMPD/sleepshim:$PATH" GH_STUB_OPEN_PRS='[]' GH_STUB_CREATE_NUM=42 \
  GH_STUB_MERGE_FAILS=1 GH_STUB_MERGE_ERR='Pull Request is not mergeable' \
  GH_STUB_PR_42="{\"number\":42,\"title\":\"x\",\"headRefName\":\"feat/land\",\"baseRefName\":\"main\",\"mergeable\":\"MERGEABLE\",\"mergeStateStatus\":\"CLEAN\",\"statusCheckRollup\":[${CHK_R1}],\"headRefOid\":\"${LTIP}\"}" \
  GH_STUB_PR_42_3="{\"number\":42,\"title\":\"x\",\"headRefName\":\"feat/land\",\"baseRefName\":\"main\",\"mergeable\":\"CONFLICTING\",\"mergeStateStatus\":\"DIRTY\",\"statusCheckRollup\":[${CHK_R1}],\"headRefOid\":\"${LTIP}\"}" \
  GH_STUB_PR_42_4='{"number":42,"title":"x","headRefName":"feat/land","baseRefName":"main","mergeable":"MERGEABLE","mergeStateStatus":"CLEAN","statusCheckRollup":[],"headRefOid":"%REMERGE_TIP%"}' \
  GH_STUB_PR_42_5='{"statusCheckRollup":[]}' \
  GH_STUB_PR_42_6="{\"statusCheckRollup\":[${CHK_R2_PEND}]}" \
  GH_STUB_PR_42_7="{\"statusCheckRollup\":[${CHK_R2_FAIL}]}" \
  KIT_WRAP_LAND_REGISTER_SECS=60 KIT_WRAP_LAND_GRACE_SECS=30 KIT_WRAP_CARRY_CHECKS_SECS=60 \
  GH_STUB_LAND_REPO="$LWT" GH_STUB_LAND_REMOTE="$TMPD/ld-bare-pr1261b" \
  GH_STUB_LAND_BRANCH=feat/land GH_STUB_LAND_DEF=main "$WRAP" land "$LWT" 2>&1)"; rc=$?
if [ "$rc" -eq 2 ]; then b_rc=0; else b_rc=1; fi
chk "pr1261b: refuses merge when delayed check on merged head fails" "$b_rc"
chk_has "pr1261b: names the failed check on the merged head" "$out" "checks failed on the merged head"
mcount="$(grep -c '^pr merge 42 ' "$GH_STUB_CALLS")"
if [ "$mcount" -eq 1 ]; then b_mc=0; else b_mc=1; fi
chk "pr1261b: never ran the second pr merge" "$b_mc"

echo "=== 3. stale completed check from pre-remerge head does not bypass waiting ==="
build_pr1261_repo pr1261c
adv_regen pr1261c
LWT="$(cd "$TMPD/ld-repo-pr1261c/wt" && pwd -P)"
LTIP="$(git -C "$LWT" rev-parse HEAD)"
rm -f "$TMPD/sleep-pr1261.log"; : > "$GH_STUB_CALLS"; rm -f "$GH_STUB_CALLS".*
out="$(PATH="$TMPD/sleepshim:$PATH" GH_STUB_OPEN_PRS='[]' GH_STUB_CREATE_NUM=42 \
  GH_STUB_MERGE_FAILS=1 GH_STUB_MERGE_ERR='Pull Request is not mergeable' \
  GH_STUB_PR_42="{\"number\":42,\"title\":\"x\",\"headRefName\":\"feat/land\",\"baseRefName\":\"main\",\"mergeable\":\"MERGEABLE\",\"mergeStateStatus\":\"CLEAN\",\"statusCheckRollup\":[${CHK_R1}],\"headRefOid\":\"${LTIP}\"}" \
  GH_STUB_PR_42_3="{\"number\":42,\"title\":\"x\",\"headRefName\":\"feat/land\",\"baseRefName\":\"main\",\"mergeable\":\"CONFLICTING\",\"mergeStateStatus\":\"DIRTY\",\"statusCheckRollup\":[${CHK_R1}],\"headRefOid\":\"${LTIP}\"}" \
  GH_STUB_PR_42_4="{\"number\":42,\"title\":\"x\",\"headRefName\":\"feat/land\",\"baseRefName\":\"main\",\"mergeable\":\"MERGEABLE\",\"mergeStateStatus\":\"CLEAN\",\"statusCheckRollup\":[${CHK_R1}],\"headRefOid\":\"%REMERGE_TIP%\"}" \
  GH_STUB_PR_42_5="{\"statusCheckRollup\":[${CHK_R1}]}" \
  GH_STUB_PR_42_6="{\"statusCheckRollup\":[${CHK_R2_FAIL}]}" \
  KIT_WRAP_LAND_REGISTER_SECS=60 KIT_WRAP_LAND_GRACE_SECS=30 KIT_WRAP_CARRY_CHECKS_SECS=60 \
  GH_STUB_LAND_REPO="$LWT" GH_STUB_LAND_REMOTE="$TMPD/ld-bare-pr1261c" \
  GH_STUB_LAND_BRANCH=feat/land GH_STUB_LAND_DEF=main "$WRAP" land "$LWT" 2>&1)"; rc=$?
if [ "$rc" -eq 2 ]; then c_rc=0; else c_rc=1; fi
chk "pr1261c: ignores stale pre-remerge check and catches new head failure" "$c_rc"
mcount="$(grep -c '^pr merge 42 ' "$GH_STUB_CALLS")"
if [ "$mcount" -eq 1 ]; then c_mc=0; else c_mc=1; fi
chk "pr1261c: never ran the second pr merge on stale green" "$c_mc"

echo
if [ "$FAIL" -gt 0 ]; then echo "test-wrap-land-remerge-checks: $PASS passed, $FAIL FAILED of $TOTAL" >&2; exit 1; fi
echo "test-wrap-land-remerge-checks: all $PASS passed"
