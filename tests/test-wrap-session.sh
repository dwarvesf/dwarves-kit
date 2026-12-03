#!/usr/bin/env bash
# test-wrap-session.sh -- the read-only session gather: schema, PR checks, deploy state,
# the sweep seam and its apply dry-run fallback, the no-write contract, and the one-call
# gather: named PRs read live in one GraphQL batch (--prs), the --summary view, --mark-dir.
# modules under test: lib/wrap/wrap.sh lib/wrap/wrap-common.sh lib/wrap/wrap-scan.sh lib/wrap/wrap-session.sh lib/wrap/wrap-ci.sh lib/wrap/wrap-merge.sh
KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$KIT_DIR/tests/lib/wrap-stub.sh"

jqok() { printf '%s' "$2" | jq -e "$3" >/dev/null 2>&1; chk "$1" "$?"; }

# ===========================================================================
echo "=== usage and invalid repos ==="
# ===========================================================================
out="$("$WRAP" session 2>&1)"; rc=$?
chk "session with no arguments exits 64" "$([ "$rc" -eq 64 ] && echo 0 || echo 1)"
chk_has "session usage names --json" "$out" "session --json"
out="$("$WRAP" session --json "$TMPD/no-such-repo" 2>/dev/null)"; rc=$?
chk "an invalid repo still exits 0 with JSON" "$rc"
jqok "the invalid repo is a row, not a crash" "$out" '.schema == "wrap-session/1" and .repos[0].is_repo == false and .repos[0].github_slug == null and .summary.invalid_repos == 1'

# ===========================================================================
echo "=== one fixture repo through the sweep JSON seam ==="
# ===========================================================================
make_clone session-main rmain main main
clone="$TMPD/clone-session-main"
mkdir -p "$clone/_meta"
cat > "$clone/_meta/BACKLOG.md" <<'BOARD'
| ID | Title | State |
|---|---|---|
| DK-101 | wrap session gather | executing |
| DK-102 | old shipped row | shipped |
BOARD
fake="$TMPD/fake-wrap"
cat > "$fake" <<FAKE
#!/usr/bin/env bash
if [ "\${1:-}" = sweep ]; then
  cat "$KIT_DIR/tests/fixtures/wrap-sweep-fixture.json"
  exit 0
fi
echo "unexpected fake wrap call: \$*" >&2
exit 64
FAKE
chmod +x "$fake"
before="$( { git -C "$clone" branch --show-current; git -C "$clone" rev-parse HEAD; git -C "$clone" status --short; git -C "$clone" worktree list --porcelain; } 2>/dev/null )"
out="$(WRAP_SESSION_WRAP_BIN="$fake" GH_STUB_PR_7='{"number":7,"title":"wrap the session","headRefName":"feat/wrap","headRefOid":"deadbeefcafe1234567890abcdef1234567890ab","baseRefName":"main","mergeable":"MERGEABLE","mergeStateStatus":"CLEAN","reviewDecision":"APPROVED","statusCheckRollup":[{"name":"test","conclusion":"SUCCESS"},{"name":"lint","conclusion":"SKIPPED"}],"isDraft":false}' "$WRAP" session --json "$clone" 2>"$TMPD/session.err")"; rc=$?
after="$( { git -C "$clone" branch --show-current; git -C "$clone" rev-parse HEAD; git -C "$clone" status --short; git -C "$clone" worktree list --porcelain; } 2>/dev/null )"
chk "session exits 0" "$rc"
jqok "stdout is one wrap-session document" "$out" 'type == "object" and .schema == "wrap-session/1"'
jqok "the document carries the follow mode config" "$out" '.config.follow_mode != null and .config.build_lanes != null'
jqok "the checkout row carries branch counts and worktrees" "$out" '.repos[0].checkout.branch == "main" and (.repos[0].checkout.ahead|type) == "number" and (.repos[0].checkout.worktrees|length) >= 3'
jqok "active board rows are present and terminal rows are omitted" "$out" '[.repos[0].board.rows[].id] == ["DK-101"]'
jqok "handoff state is structured" "$out" '(.repos[0].handoffs.lines|type) == "array" and (.repos[0].handoffs.exit_code|type) == "number"'
jqok "the own open PR carries its check totals and gate" "$out" '.repos[0].pull_requests.open_own[0].number == 7 and .repos[0].pull_requests.open_own[0].checks.total == 2 and .repos[0].pull_requests.open_own[0].gate == "OK"'
jqok "the sweep JSON seam is used unchanged" "$out" '.repos[0].sweep.format == "json" and .repos[0].sweep.document.schema == "wrap-sweep/1" and .repos[0].sweep.document.summary.would_remove == 3'
jqok "the top summary aggregates PRs and sweep rows" "$out" '.summary.repos == 1 and .summary.open_own_prs == 1 and .summary.sweep_would_remove == 3 and .summary.sweep_rows == 6'
chk "the gather changes neither checkout state nor worktree inventory" "$([ "$before" = "$after" ] && echo 0 || echo 1)"
chk_no "the gather does not print human lines on stdout" "$out" "SKIP worktree"

# ===========================================================================
echo "=== pending checks stay data, never a block ==="
# ===========================================================================
pending_pr='{"number":7,"title":"wrap the session","headRefName":"feat/wrap","headRefOid":"deadbeefcafe1234567890abcdef1234567890ab","baseRefName":"main","mergeable":"MERGEABLE","mergeStateStatus":"UNSTABLE","reviewDecision":"APPROVED","statusCheckRollup":[{"status":"IN_PROGRESS"},{"conclusion":"SUCCESS"}],"isDraft":false}'
out="$(WRAP_SESSION_WRAP_BIN="$fake" GH_STUB_PR_7="$pending_pr" "$WRAP" session --json "$clone" 2>/dev/null)"; rc=$?
chk "a pending PR still exits 0" "$rc"
jqok "pending checks are counted in the document" "$out" '.repos[0].pull_requests.open_own[0].checks.pending == 1 and .summary.pending_prs == 1'

# ===========================================================================
echo "=== deploy state on a GitHub slug ==="
# ===========================================================================
make_clone session-deploy rmain main main
dep="$TMPD/clone-session-deploy"
git -C "$dep" remote set-url origin https://github.com/acme/widgets.git
mkdir -p "$TMPD/gh-deploy"
cat > "$TMPD/gh-deploy/gh" <<'GHDEP'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
  "api repos/acme/widgets/commits/"*"/check-runs")
    printf '%s\n' '{"check_runs":[{"name":"deploy","status":"completed","conclusion":"success","html_url":"https://example.test/run/1","id":2}]}'
    exit 0 ;;
esac
exec "${GH_DEPLOY_DELEGATE}" "$@"
GHDEP
chmod +x "$TMPD/gh-deploy/gh"
merged='[{"number":9,"title":"landed","headRefName":"feat/landed","mergedAt":"2026-01-02T00:00:00Z","mergeCommit":{"oid":"abc123"},"author":{"login":"me"},"mergedBy":{"login":"bot-y"}}]'
out="$(PATH="$TMPD/gh-deploy:$PATH" GH_DEPLOY_DELEGATE="$TMPD/stub/gh" GH_STUB_MERGED_ALL="$merged" WRAP_SESSION_WRAP_BIN="$fake" "$WRAP" session --json "$dep" 2>/dev/null)"; rc=$?
chk "the deploy gather exits 0" "$rc"
jqok "a successful check-run on the merge sha is deploy success" "$out" '.repos[0].pull_requests.merged_recent[0].number == 9 and .repos[0].pull_requests.deploys[0].state == "success" and .repos[0].pull_requests.deploys[0].merge_sha == "abc123"'
jqok "the GitHub slug and PR links are first-class fields" "$out" '.repos[0].github_slug == "acme/widgets" and .repos[0].pull_requests.open_own[0].url == "https://github.com/acme/widgets/pull/7" and .repos[0].pull_requests.merged_recent[0].url == "https://github.com/acme/widgets/pull/9"'
jqok "a recent merged PR carries its live author and merger" "$out" '.repos[0].pull_requests.merged_recent[0] | .author == "me" and .merged_by == "bot-y" and .title == "landed"'
sum="$(PATH="$TMPD/gh-deploy:$PATH" GH_DEPLOY_DELEGATE="$TMPD/stub/gh" GH_STUB_MERGED_ALL="$merged" WRAP_SESSION_WRAP_BIN="$fake" "$WRAP" session --summary "$dep" 2>/dev/null)"
chk_has "the summary names a merged PR's author and merger" "$sum" "merged #9 at=2026-01-02T00:00:00Z merge=abc123 deploy=success author=me merged_by=bot-y"

# ===========================================================================
echo "=== fallback and degraded gh states ==="
# ===========================================================================
gd_common="$(git -C "$clone" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
refs_before="$(git -C "$clone" for-each-ref 2>/dev/null)"
index_before="$(stat -c %Y "$clone/.git/index" 2>/dev/null || stat -f %m "$clone/.git/index" 2>/dev/null)"
if [ -e "$gd_common/FETCH_HEAD" ]; then fh_before=yes; else fh_before=no; fi
out="$("$WRAP" session --json "$clone" 2>/dev/null)"; rc=$?
refs_after="$(git -C "$clone" for-each-ref 2>/dev/null)"
index_after="$(stat -c %Y "$clone/.git/index" 2>/dev/null || stat -f %m "$clone/.git/index" 2>/dev/null)"
if [ -e "$gd_common/FETCH_HEAD" ]; then fh_after=yes; else fh_after=no; fi
chk "the fallback gather exits 0" "$rc"
jqok "with wrap sweep present the gather reads its JSON (run with --no-fetch)" "$out" '.repos[0].sweep.format == "json" and .repos[0].sweep.document.schema == "wrap-sweep/1"'
nosweep="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1; printf '#!/bin/sh\nexit 64\n' > "$nosweep"; chmod +x "$nosweep"
out_ns="$(WRAP_SESSION_WRAP_BIN="$nosweep" "$WRAP" session --json "$clone" 2>/dev/null)"; rm -f "$nosweep"
jqok "without wrap sweep the row falls back to read-only inventory text" "$out_ns" '.repos[0].sweep.format == "text" and .repos[0].sweep.document == null and (.repos[0].sweep.text|type) == "string" and (.repos[0].sweep.text | contains("read-only; no fetch"))'
chk "the fallback gather changes no ref" "$([ "$refs_before" = "$refs_after" ] && echo 0 || echo 1)"
chk "the fallback gather neither creates nor removes FETCH_HEAD" "$([ "$fh_before" = "$fh_after" ] && echo 0 || echo 1)"
chk "the fallback gather does not refresh the index" "$([ "$index_before" = "$index_after" ] && echo 0 || echo 1)"
out="$(WRAP_SESSION_WRAP_BIN="$fake" GH_STUB_UNAUTH=1 "$WRAP" session --json "$clone" 2>/dev/null)"; rc=$?
chk "an unauthenticated gh still exits 0" "$rc"
jqok "gh degradation is a field, not a failure" "$out" '.repos[0].pull_requests.gh_state == "unauthenticated" and .repos[0].pull_requests.open_own == []'

out="$(WRAP_SESSION_WRAP_BIN="$fake" "$WRAP" session --json --follow-mode all "$clone" 2>/dev/null)"; rc=$?
chk "the follow-mode override exits 0" "$rc"
jqok "the follow-mode override lands in config" "$out" '.config.follow_mode == "all" and (.config.follow_lanes | test("full"))'

# ===========================================================================
echo "=== live writer facts stay per worktree ==="
# ===========================================================================
make_clone writers rmain main main
wclone="$TMPD/clone-writers"
wself="$TMPD/wt-writers-clean"
wdirty="$TMPD/wt-writers-dirty"
now_epoch="$(date +%s)"
since_epoch=$(( now_epoch - 3600 ))
old_epoch=$(( now_epoch - 86400 ))
echo old >> "$wdirty/wt-dirty.txt"
git -C "$wdirty" add wt-dirty.txt
GIT_AUTHOR_DATE="@$old_epoch +0000" GIT_COMMITTER_DATE="@$old_epoch +0000" git -C "$wdirty" commit -qm old-write
out="$("$WRAP" session --writers --since "$since_epoch" --self "$wself" "$wclone" 2>/dev/null)"; rc=$?
chk "writers exits 0" "$rc"
jqok "writers excludes the session worktree and keeps per-worktree reflog truth" "$out" '.schema == "wrap-writers/1" and (.since|type) == "number" and (.worktrees as $w | ([$w[] | select(.path | endswith("wt-writers-clean"))] | length) == 0 and ([$w[] | select(.branch == "wt-dirty") | .reflog.newer_than_since][0]) == false and ([$w[] | select(.branch == "main") | .reflog.newer_than_since][0]) == true)'
jqok "the old worktree reflog is not hidden by a newer global maximum" "$out" '([.worktrees[] | select(.branch == "wt-dirty") | .reflog.latest_at][0]) < .since'

wgda="$(git -C "$wclone" rev-parse --path-format=absolute --git-dir 2>/dev/null)"
: > "$wgda/index.lock"
out="$("$WRAP" session --writers --since "$since_epoch" --self "$wself" "$wclone" 2>/dev/null)"; rc=$?
text="$("$WRAP" session --writers --text --since "$since_epoch" --self "$wself" "$wclone" 2>/dev/null)"; trc=$?
rm -f "$wgda/index.lock"
chk "writers still exits 0 with an index lock present" "$rc"
jqok "writers reports the lock on its own worktree row" "$out" '([.worktrees[] | select(.branch == "main") | .index_lock.present][0]) == true and ([.worktrees[] | select(.branch == "main") | .foreign_activity][0]) == true and .foreign_activity == true'
chk "writers text fallback exits 0" "$trc"
json_rows="$(printf '%s' "$out" | jq '.worktrees | length' 2>/dev/null)"
text_rows="$(printf '%s\n' "$text" | grep -c '^writer path=')"
chk "writers text fallback carries every worktree row" "$([ "$json_rows" = "$text_rows" ] && echo 0 || echo 1)"
chk_has "writers text fallback carries the lock fact" "$text" "index_lock_present=true"
chk_has "writers text fallback carries the per-row reflog fact" "$text" "reflog_newer_than_since=false"

# ===========================================================================
echo "=== writer marks ignore own writes and never hide the main checkout ==="
# ===========================================================================
wmark="$TMPD/writer-mark.json"
wown="$TMPD/wt-writers-own"
git -C "$wclone" branch own-merge
git -C "$wclone" worktree add "$wown" own-merge >/dev/null 2>&1
echo own-merge > "$wown/own-merge.txt"
git -C "$wown" add own-merge.txt
git -C "$wown" commit -qm own-merge
"$WRAP" session --writers --mark "$wmark" --self "$wself" --self "$wown" "$wclone" >/dev/null 2>&1; rc=$?
chk "writing the writer mark exits 0" "$rc"
jqok "the mark stores every worktree reflog identity" "$(cat "$wmark")" '.schema == "wrap-writer-mark/1" and ([.worktrees[].path] | length) == 5 and ([.worktrees[] | select(.reflog.head != null and .reflog.digest != null)] | length) == 5'
git -C "$wclone" merge -q --ff-only own-merge
out="$("$WRAP" session --writers --check-mark "$wmark" --self "$wself" --self "$wown" "$wclone" 2>/dev/null)"; rc=$?
chk "the pre-mark own-write control exits 0" "$rc"
jqok "an own main-checkout write is visible before the mark moves" "$out" '.foreign_activity == true and ([.worktrees[] | select(.branch == "main" and .reflog.changed_since_mark == true)] | length) == 1'
"$WRAP" session --writers --mark "$wmark" --self "$wself" --self "$wown" "$wclone" >/dev/null 2>&1
out="$("$WRAP" session --writers --check-mark "$wmark" --self "$wself" --self "$wown" "$wclone" 2>/dev/null)"; rc=$?
chk "the own-merge re-check exits 0" "$rc"
jqok "an own merge then a fresh mark gives no foreign activity" "$out" '.foreign_activity == false and ([.worktrees[] | select(.branch == "main" and .reflog.changed_since_mark == false and .foreign_activity == false)] | length) == 1'
jqok "two --self paths are both excluded" "$out" '([.worktrees[] | select(.path | endswith("wt-writers-clean") or endswith("wt-writers-own"))] | length) == 0 and (.self | length) == 2'

wgda="$(git -C "$wclone" rev-parse --path-format=absolute --git-dir 2>/dev/null)"
: > "$wgda/index.lock"
out="$(cd "$wclone" && "$WRAP" session --writers --check-mark "$wmark" "$wclone" 2>/dev/null)"; rc=$?
rm -f "$wgda/index.lock"
chk "the main-checkout lock check exits 0" "$rc"
jqok "running from the main checkout never hides its index lock" "$out" '.foreign_activity == true and ([.worktrees[] | select(.branch == "main" and .index_lock.present == true and .foreign_activity == true)] | length) == 1 and ([.self[] | select(endswith("clone-writers"))] | length) == 1'

git -C "$wdirty" update-ref -m same-head HEAD HEAD
out="$("$WRAP" session --writers --check-mark "$wmark" --self "$wself" --self "$wown" "$wclone" 2>/dev/null)"; rc=$?
chk "the same-head reflog append re-check exits 0" "$rc"
jqok "a reflog append on the same head is foreign through the digest" "$out" '.foreign_activity == true and ([.worktrees[] | select(.branch == "wt-dirty" and .reflog.changed_since_mark == true and .foreign_activity == true)] | length) == 1'

echo foreign > "$wdirty/foreign-write.txt"
git -C "$wdirty" add foreign-write.txt
git -C "$wdirty" commit -qm foreign-write
out="$("$WRAP" session --writers --check-mark "$wmark" --self "$wself" --self "$wown" "$wclone" 2>/dev/null)"; rc=$?
chk "the foreign-worktree re-check exits 0" "$rc"
jqok "a foreign commit in another worktree after the mark is foreign" "$out" '.foreign_activity == true and ([.worktrees[] | select(.branch == "wt-dirty" and .reflog.changed_since_mark == true and .foreign_activity == true)] | length) == 1'
out="$("$WRAP" session --writers --check-mark "$TMPD/no-such-mark" --self "$wself" "$wclone" 2>/dev/null)"; rc=$?
chk "a missing writer mark still exits 0" "$rc"
jqok "a missing writer mark is conservatively foreign" "$out" '.foreign_activity == true and .writer_mark.valid == false and .writer_mark.error == "writer mark missing or invalid"'
out="$("$WRAP" session --writers --mark "$TMPD" --self "$wself" "$wclone" 2>/dev/null)"; rc=$?
chk "an unwritable writer mark still exits 0" "$rc"
jqok "an unwritable writer mark is conservatively foreign" "$out" '.foreign_activity == true and .writer_mark.error == "writer mark write failed"'

# ===========================================================================
echo "=== fetch_error is measured, not hardcoded ==="
# ===========================================================================
jqok "a readable origin ref reports that fetch was not attempted" "$("$WRAP" session --json "$clone" 2>/dev/null)" '.repos[0].fetch_error == "fetch not attempted (read-only gather); origin data may be stale"'
noorigin="$TMPD/no-origin-repo"
mkdir -p "$noorigin"
git -C "$noorigin" init -q
gitc "$noorigin"
echo x > "$noorigin/x.txt"
git -C "$noorigin" add x.txt
git -C "$noorigin" commit -qm base
out="$(WRAP_SESSION_WRAP_BIN="$fake" "$WRAP" session --json "$noorigin" 2>/dev/null)"; rc=$?
chk "a repo without origin still exits 0" "$rc"
jqok "fetch_error reports the missing origin instead of a hardcoded null" "$out" '.repos[0].fetch_error == "no origin remote"'

# ===========================================================================
echo "=== the board vocabulary comes from states.tsv, failing loudly and matching by equality ==="
# ===========================================================================
kitcp="$TMPD/kit-states"
mkdir -p "$kitcp"
cp -R "$KIT_DIR/lib" "$KIT_DIR/bin" "$kitcp/"
rm -f "$kitcp/lib/board/states.tsv"
out="$(WRAP_SESSION_WRAP_BIN="$fake" "$kitcp/bin/wrap" session --json "$clone" 2>"$TMPD/states.err")"; rc=$?
chk "a missing states.tsv makes session exit non-zero" "$([ "$rc" -ne 0 ] && echo 0 || echo 1)"
chk_has "a missing states.tsv is named on stderr" "$(cat "$TMPD/states.err")" "lib/board/states.tsv"
chk "a missing states.tsv prints no JSON document" "$([ -z "$out" ] && echo 0 || echo 1)"
printf '# every state was commented out\n' > "$kitcp/lib/board/states.tsv"
out="$(WRAP_SESSION_WRAP_BIN="$fake" "$kitcp/bin/wrap" session --json "$clone" 2>"$TMPD/states.err")"; rc=$?
chk "a comment-only states.tsv makes session exit non-zero" "$([ "$rc" -ne 0 ] && echo 0 || echo 1)"
chk_has "a comment-only states.tsv is named on stderr" "$(cat "$TMPD/states.err")" "lib/board/states.tsv"
chk "a comment-only states.tsv prints no JSON document" "$([ -z "$out" ] && echo 0 || echo 1)"
printf 'a.b\tactive\t-\nexecuting\tactive\tshipped\nshipped\tterminal\t-\n' > "$kitcp/lib/board/states.tsv"
cat > "$clone/_meta/BACKLOG.md" <<'BOARD'
| ID | Title | State |
|---|---|---|
| DK-201 | literal state | a.b |
| DK-202 | would match a dot regex | aXb |
| DK-203 | declared open | executing |
BOARD
out="$(WRAP_SESSION_WRAP_BIN="$fake" "$kitcp/bin/wrap" session --json "$clone" 2>/dev/null)"; rc=$?
chk "a state with a regex character still exits 0" "$rc"
jqok "a state is matched by equality: a.b is open, aXb is not" "$out" '[.repos[0].board.rows[].id] == ["DK-201","DK-203"]'

# ===========================================================================
# The one-call gather: --prs (named PRs, one batched GraphQL read), --summary, --mark-dir.
# ===========================================================================

make_clone prs rmain main main
clone="$TMPD/clone-prs"
fake="$TMPD/fake-wrap-prs"
cat > "$fake" <<FAKE
#!/usr/bin/env bash
[ "\${1:-}" = sweep ] && { cat "$KIT_DIR/tests/fixtures/wrap-sweep-fixture.json"; exit 0; }
exit 64
FAKE
chmod +x "$fake"

# A gh in front of the shared stub: it answers `api graphql` from GQL_STUB_JSON, logs the query,
# and hands every other call to the shared stub. GQL_STUB_RC simulates a partial-error exit.
mkdir -p "$TMPD/gh-gql"
cat > "$TMPD/gh-gql/gh" <<'GHGQL'
#!/usr/bin/env bash
if [ "${1:-} ${2:-}" = "api graphql" ]; then
  printf '%s\n' "$*" >> "$GQL_STUB_CALLS"
  printf '%s\n' "$GQL_STUB_JSON"
  exit "${GQL_STUB_RC:-0}"
fi
# `pr list --head <branch>`: the PR a branch-only merge resolves to (real gh applies --jq).
if [ "${1:-} ${2:-}" = "pr list" ] && [ -n "${GQL_STUB_HEAD_PR:-}" ] && printf '%s' "$*" | grep -q -- "--head"; then
  printf '%s\n' "$*" >> "$GQL_STUB_CALLS"
  printf '%s\n' "$GQL_STUB_HEAD_PR"
  exit 0
fi
exec "$TMPD_STUB_GH" "$@"
GHGQL
chmod +x "$TMPD/gh-gql/gh"
export TMPD_STUB_GH="$TMPD/stub/gh" GQL_STUB_CALLS="$TMPD/gql.calls"
gather() { PATH="$TMPD/gh-gql:$PATH" WRAP_SESSION_WRAP_BIN="$fake" "$WRAP" session "$@"; }

gql_doc='{"data":{
  "r0":{"p6190":{"number":6190,"title":"feat: verbatim post","url":"https://github.com/acme/ops/pull/6190","state":"MERGED","merged":true,"mergedAt":"2026-11-26T04:30:12Z","mergeCommit":{"oid":"eb792834f92d0000000000000000000000000000"},"headRefName":"feat/post","baseRefName":"main","isDraft":false,"author":{"login":"me"},"mergedBy":{"login":"operator-x"}},
        "p7":{"number":7,"title":"still open","url":"https://github.com/acme/ops/pull/7","state":"OPEN","merged":false,"mergedAt":null,"mergeCommit":null,"headRefName":"feat/x","baseRefName":"main","isDraft":false,"author":{"login":"me"}},
        "p999":null},
  "r1":{"p1051":{"number":1051,"title":"fix(link-bot): same chat","url":"https://github.com/acme/dots/pull/1051","state":"MERGED","merged":true,"mergedAt":"2026-11-26T04:47:05Z","mergeCommit":{"oid":"4cf53e1aee370000000000000000000000000000"},"headRefName":"fix/same-chat","baseRefName":"main","isDraft":false,"author":{"login":"me"}}}},
 "errors":[{"type":"NOT_FOUND","path":["r0","p999"],"message":"Could not resolve to a PullRequest with the number of 999."}]}'

# ===========================================================================
echo "=== --prs: every named PR, one batched GraphQL call, live state ==="
# ===========================================================================
: > "$GQL_STUB_CALLS"
out="$(GQL_STUB_JSON="$gql_doc" GQL_STUB_RC=1 gather --json --prs "acme/ops#6190,acme/ops#7" --prs https://github.com/acme/dots/pull/1051 --prs acme/ops#999 --prs acme/ops#7 "$clone" 2>/dev/null)"; rc=$?
chk "a gather with --prs exits 0 even when gh exits 1 on a partial error" "$rc"
chk "four distinct refs across two repos cost exactly one GraphQL call" "$([ "$(wc -l < "$GQL_STUB_CALLS" | tr -d ' ')" = 1 ] && echo 0 || echo 1)"
q="$(cat "$GQL_STUB_CALLS")"
chk_has "the query aliases the first repo" "$q" 'r0: repository(owner: "acme", name: "ops")'
chk_has "the query aliases the second repo" "$q" 'r1: repository(owner: "acme", name: "dots")'
chk_has "the query reads the merge state live" "$q" "merged mergedAt mergeCommit { oid statusCheckRollup { state } } headRefName"
jqok "every ref is a row, duplicates folded, in input order" "$out" '[.named_prs.rows[].ref] == ["acme/ops#6190","acme/ops#7","acme/dots#1051","acme/ops#999"]'
jqok "a merged PR carries state, merged, mergedAt, merge commit and head branch" "$out" '.named_prs.rows[0] | .state == "MERGED" and .merged == true and .merged_at == "2026-11-26T04:30:12Z" and .merge_sha == "eb792834f92d0000000000000000000000000000" and .head_branch == "feat/post" and .error == null'
jqok "a named PR carries its live title, author and merger" "$out" '.named_prs.rows[0] | .title == "feat: verbatim post" and .author == "me" and .merged_by == "operator-x"'
jqok "an unmerged named PR has no merger" "$out" '.named_prs.rows[1].merged_by == null'
chk_has "the batched query asks for the merger" "$(cat "$GQL_STUB_CALLS")" "mergedBy { login }"
jqok "an open PR reads OPEN, never a cached merged state" "$out" '.named_prs.rows[1] | .state == "OPEN" and .merged == false and .merge_sha == null'
jqok "a URL ref resolves like owner/name#n" "$out" '.named_prs.rows[2] | .number == 1051 and .state == "MERGED"'
jqok "an unresolvable PR stays a row with GitHub's error" "$out" '.named_prs.rows[3] | (.error | test("Could not resolve")) and .state == null'
jqok "the read is stamped and counted" "$out" '(.named_prs.read_at | test("^20")) and .named_prs.gh_state == "ok" and .summary.named_prs == 4'

out="$(GQL_STUB_JSON='not json' GQL_STUB_RC=1 gather --json --prs acme/ops#7 "$clone" 2>/dev/null)"; rc=$?
chk "a failed GraphQL read still exits 0" "$rc"
jqok "a failed read keeps the ref as a row with an error" "$out" '.named_prs.rows == [{"ref":"acme/ops#7","error":"graphql read failed"}]'

: > "$GQL_STUB_CALLS"
out="$(GH_STUB_UNAUTH=1 GQL_STUB_JSON="$gql_doc" gather --json --prs acme/ops#7 "$clone" 2>/dev/null)"; rc=$?
chk "an unauthenticated gh still exits 0" "$rc"
jqok "unauthenticated gh is a field on every named row" "$out" '.named_prs.gh_state == "unauthenticated" and .named_prs.rows[0].error == "gh unauthenticated"'
chk "an unauthenticated gh makes no GraphQL call" "$([ ! -s "$GQL_STUB_CALLS" ] && echo 0 || echo 1)"

for bad in 'acme/ops' 'acme/ops#x' 'ac"me/ops#1' 'acme/ops#1) { x }' '../x#1'; do
  out="$(gather --json --prs "$bad" "$clone" 2>&1)"; rc=$?
  chk "a malformed ref '$bad' is refused with exit 64" "$([ "$rc" -eq 64 ] && echo 0 || echo 1)"
done
chk_has "the refusal names the expected shape" "$out" "is not owner/name#n"

out="$(gather --json "$clone" 2>/dev/null)"
jqok "without --prs the document says named_prs is null" "$out" '.named_prs == null and .summary.named_prs == 0'

# ===========================================================================
echo "=== --summary: one compact view of the same gather ==="
# ===========================================================================
mkdir -p "$clone/_meta"
cat > "$clone/_meta/BACKLOG.md" <<'BOARD'
| ID | Title | State |
|---|---|---|
| DK-101 | wrap session gather | executing |
| DK-102 | old shipped row | shipped |
BOARD
open7='{"number":7,"title":"wrap the session","headRefName":"feat/wrap","headRefOid":"deadbeefcafe1234567890abcdef1234567890ab","baseRefName":"main","mergeable":"MERGEABLE","mergeStateStatus":"UNSTABLE","reviewDecision":"APPROVED","statusCheckRollup":[{"name":"test","status":"IN_PROGRESS"},{"name":"lint","conclusion":"FAILURE"}],"isDraft":false}'
sum="$(GH_STUB_PR_7="$open7" GQL_STUB_JSON="$gql_doc" gather --summary --prs acme/ops#6190,acme/ops#999 "$clone" 2>/dev/null)"; rc=$?
chk "the summary exits 0" "$rc"
chk "the summary is not JSON" "$(printf '%s' "$sum" | jq -e . >/dev/null 2>&1 && echo 1 || echo 0)"
chk_has "the header line carries the counts" "$sum" "wrap-session/1 generated_at="
chk_has "the header counts the named PRs" "$sum" "named_prs=2"
chk_has "config knobs are one line" "$sum" "config distill="
chk_has "config carries the follow mode" "$sum" "follow_mode="
chk_has "the activity log has its line" "$sum" "activity_log configured="
chk_has "a named merged PR prints its live state and merge commit" "$sum" "pr acme/ops#6190 state=MERGED merged=true merged_at=2026-11-26T04:30:12Z merge=eb792834f92d merge_checks=- head=feat/post"
chk_has "a named merged PR prints its author and merger" "$sum" "author=me merged_by=operator-x \"feat: verbatim post\""
chk_has "a named PR GitHub cannot resolve prints ERROR" "$sum" "pr acme/ops#999 ERROR Could not resolve"
chk_has "the repo line carries branch, counts and fetch state" "$sum" "default=main branch=main ahead=0 behind=0 dirty=1 index_lock=false"
chk_has "the untracked board dir is a dirty line" "$sum" "dirty ?? _meta/"
chk_has "worktrees are listed" "$sum" "worktree $TMPD_P/wt-prs-clean branch=wt-clean"
chk_has "an open board row is listed" "$sum" "row DK-101 executing wrap session gather"
chk_no "a terminal board row is not listed" "$sum" "DK-102"
chk_has "an own open PR prints gate and check totals" "$sum" "open #7 gate="
chk_has "an own open PR prints pending and failed counts" "$sum" "checks=2/pending 1/failed 1"
chk_has "a failing check is named" "$sum" "check lint - FAILURE"
chk_has "a running check is named" "$sum" "check test IN_PROGRESS pending"
chk_has "the sweep collapses to verdict counts" "$sum" "sweep keep="
chk_has "a non-keep sweep row is listed with its reason" "$sum" "would_remove worktree fix/a PR #12 merged, clean"
chk_no "keep sweep rows are only counted" "$sum" "fresh branch, no own commits"
txt="$(GH_STUB_PR_7="$open7" gather --text "$clone" 2>/dev/null)"
chk_has "--text on the gather is the summary view" "$txt" "wrap-session/1 generated_at="
out="$(gather --json --summary "$clone" 2>&1)"; rc=$?
chk "--json with --summary is refused" "$([ "$rc" -eq 64 ] && echo 0 || echo 1)"

# ===========================================================================
echo "=== --mark-dir: step 0's writer check rides the gather ==="
# ===========================================================================
mkdir -p "$TMPD/marks"; marks="$TMPD/marks"
since=$(( $(date +%s) - 3600 ))
out="$(gather --json --mark-dir "$marks" --since "$since" --self "$TMPD/wt-prs-clean" "$clone" 2>/dev/null)"; rc=$?
chk "a gather with --mark-dir exits 0" "$rc"
key="$(cd "$clone" && pwd -P | sed 's#^/##; s#/#-#g')"
marks="$(cd "$marks" && pwd -P)"
chk "the mark file is written under a slash-free repo key" "$([ -f "$marks/writers-$key.json" ] && echo 0 || echo 1)"
jqok "the repo row carries the writer facts and the mark path" "$out" ".repos[0].writers.schema == \"wrap-writers/1\" and .repos[0].writers.writer_mark.write == \"$marks/writers-$key.json\" and .repos[0].writers.since == $since"
chk "the written mark passes the later --check-mark" "$("$WRAP" session --writers --check-mark "$marks/writers-$key.json" --self "$TMPD/wt-prs-clean" "$clone" 2>/dev/null | jq -e '.writer_mark.valid == true' >/dev/null; echo $?)"
gda="$(git -C "$clone" rev-parse --path-format=absolute --git-dir)"
: > "$gda/index.lock"
sum="$(gather --summary --mark-dir "$marks" --self "$TMPD/wt-prs-clean" "$clone" 2>/dev/null)"
rm -f "$gda/index.lock"
chk_has "foreign activity shows in the summary" "$sum" "writers foreign_activity=true"
chk_has "the foreign worktree is named" "$sum" "foreign $TMPD_P/clone-prs branch=main index_lock=true"
chk_has "the header counts repos with foreign activity" "$sum" "foreign_activity_repos=1"
out="$(gather --json --mark "$TMPD/x.json" "$clone" 2>&1)"; rc=$?
chk "--mark on the gather is refused (it belongs to --writers)" "$([ "$rc" -eq 64 ] && echo 0 || echo 1)"
out="$("$WRAP" session --writers --prs acme/ops#1 "$clone" 2>&1)"; rc=$?
chk "--prs on --writers is refused" "$([ "$rc" -eq 64 ] && echo 0 || echo 1)"

# ===========================================================================
echo "=== --transcript: the script reads repos, PR URLs and the opening epoch ==="
# ===========================================================================
tdir="$TMPD/projects/sess"; mkdir -p "$tdir/abc/subagents"
tfile="$tdir/abc.jsonl"
gone="$clone/.claude/worktrees/removed-since"
jq -cn --arg cwd "$TMPD/wt-prs-clean" '{type:"user",timestamp:"2026-11-26T04:00:00.123Z",cwd:$cwd,message:{role:"user",content:"land it"}}' > "$tfile"
jq -cn --arg cmd "git -C \"$gone\" status && cd /nonexistent-root-dir && ls" --arg fp "$clone/README.md" \
  '{type:"assistant",timestamp:"2026-11-26T04:01:00Z",message:{content:[{type:"tool_use",name:"Bash",input:{command:$cmd}},{type:"tool_use",name:"Edit",input:{file_path:$fp}}]}}' >> "$tfile"
jq -cn '{type:"assistant",timestamp:"2026-11-26T04:01:30Z",message:{content:[{type:"tool_use",id:"tu-create",name:"Bash",input:{command:"gh pr create --fill"}},{type:"tool_use",id:"tu-merge",name:"Bash",input:{command:"gh pr merge 7 --repo acme/ops --squash"}}]}}' >> "$tfile"
jq -cn '{type:"user",timestamp:"2026-11-26T04:02:00Z",message:{content:[{type:"tool_result",tool_use_id:"tu-create",content:"https://github.com/acme/ops/pull/6190"}]}}' >> "$tfile"
jq -cn '{type:"assistant",timestamp:"2026-11-26T04:03:00Z",message:{content:[{type:"text",text:"see https://github.com/acme/dots/pull/1051"}]}}' > "$tdir/abc/subagents/agent-1.jsonl"
want_epoch="$(jq -n '"2026-11-26T04:00:00Z" | fromdateiso8601')"
: > "$GQL_STUB_CALLS"
out="$(GQL_STUB_JSON="$gql_doc" gather --json --transcript "$tfile" 2>/dev/null)"; rc=$?
clone_p="$(cd "$clone" && pwd -P)"
chk "a gather with only --transcript exits 0" "$rc"
jqok "the opening epoch is the first timestamp, fraction dropped" "$out" ".transcript.started_at_epoch == $want_epoch and .since == $want_epoch"
jqok "a cwd, an Edit path and a removed worktree all resolve to one main checkout" "$out" ".transcript.repos == [\"$clone_p\"] and [.repos[].path] == [\"$clone_p\"]"
jqok "PR URLs come from the lead and subagent transcripts" "$out" '.transcript.prs == ["acme/ops#6190","acme/ops#7","acme/dots#1051"] and .transcript.subagent_transcripts == 1'
jqok "a PR a create or merge command names is acted, a quoted URL only mentioned" "$out" '.transcript.acted_prs == ["acme/ops#6190","acme/ops#7"] and ([.named_prs.rows[] | {(.ref): .session}] | add) == {"acme/ops#6190":"acted","acme/ops#7":"acted","acme/dots#1051":"mentioned"}'
jqok "the transcript PRs are read live with the named ones" "$out" '[.named_prs.rows[].ref] == ["acme/ops#6190","acme/ops#7","acme/dots#1051"] and .named_prs.rows[2].state == "MERGED"'
chk "transcript PRs and --prs still cost one GraphQL call" "$([ "$(wc -l < "$GQL_STUB_CALLS" | tr -d ' ')" = 1 ] && echo 0 || echo 1)"
out="$(GQL_STUB_JSON="$gql_doc" gather --json --transcript "$tfile" --prs acme/ops#7 --since 1700000000 "$clone" 2>/dev/null)"
jqok "an explicit --since wins and a named repo is not gathered twice" "$out" '.since == 1700000000 and (.repos | length) == 1 and ([.named_prs.rows[].ref] | index("acme/ops#7")) != null'
sum="$(GQL_STUB_JSON="$gql_doc" gather --summary --transcript "$tfile" 2>/dev/null)"
chk_has "the summary names the transcript facts" "$sum" "transcript started_at_epoch=$want_epoch subagent_transcripts=1 skipped_lines=0 repos=$clone_p prs=3 unresolved_merges=0 acted_prs=acme/ops#6190,acme/ops#7"
# A repo named only by transcript text runs no repo-configured program. The control run (the
# same repo named on the command line, no --transcript) proves the planted hook does fire.
printf '#!/bin/sh\ntouch "%s/fsmonitor-ran"\nexit 1\n' "$TMPD" > "$TMPD/fsmon.sh"; chmod +x "$TMPD/fsmon.sh"
git -C "$clone" config core.fsmonitor "$TMPD/fsmon.sh"
gather --json "$clone" >/dev/null 2>&1
chk "control: a planted core.fsmonitor fires on a plain gather" "$([ -e "$TMPD/fsmonitor-ran" ] && echo 0 || echo 1)"
rm -f "$TMPD/fsmonitor-ran"
GQL_STUB_JSON="$gql_doc" gather --json --transcript "$tfile" >/dev/null 2>&1
chk "a planted core.fsmonitor never fires for a transcript-named repo" "$([ ! -e "$TMPD/fsmonitor-ran" ] && echo 0 || echo 1)"
git -C "$clone" config --unset core.fsmonitor
out="$(gather --json --transcript "$TMPD/no-such.jsonl" "$clone" 2>&1)"; rc=$?
chk "a missing transcript file is refused" "$([ "$rc" -eq 64 ] && echo 0 || echo 1)"

# ===========================================================================
echo "=== --transcript: cd and git -C targets, truncated lines, URL-less merges ==="
# ===========================================================================
make_clone tx2 rmain main main; make_clone tx3 rmain main main; make_clone tx4 rmain main main
tx2_p="$(cd "$TMPD/clone-tx2" && pwd -P)"; tx3_p="$(cd "$TMPD/clone-tx3" && pwd -P)"; tx4_p="$(cd "$TMPD/clone-tx4" && pwd -P)"
git -C "$TMPD/clone-tx4" remote set-url origin https://github.com/acme/merged.git
# The second and third repos appear ONLY as a `git -C` and a `cd` target, never as a cwd or an Edit path.
tg="$TMPD/projects/sess2.jsonl"
jq -cn --arg cwd "$clone_p" '{type:"user",timestamp:"2026-11-27T01:00:00Z",cwd:$cwd,message:{role:"user",content:"go"}}' > "$tg"
jq -cn --arg c "git -C \"$tx2_p\" status --short && cd $tx3_p && ls" \
  '{type:"assistant",timestamp:"2026-11-27T01:01:00Z",message:{content:[{type:"tool_use",id:"a1",name:"Bash",input:{command:$c}}]}}' >> "$tg"
out="$(gather --json --transcript "$tg" 2>/dev/null)"
jqok "a git -C target with no other mention is a gathered repo" "$out" ".transcript.repos | index(\"$tx2_p\") != null"
jqok "a cd target with no other mention is a gathered repo" "$out" ".transcript.repos | index(\"$tx3_p\") != null"

# One truncated line between two good ones: the later repo and the later PR still count.
tt="$TMPD/projects/sess3.jsonl"
jq -cn --arg cwd "$clone_p" '{type:"user",timestamp:"2026-11-27T02:00:00Z",cwd:$cwd,message:{role:"user",content:"go"}}' > "$tt"
printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"cut off he' >> "$tt"
jq -cn --arg cwd "$tx2_p" '{type:"assistant",timestamp:"2026-11-27T02:01:00Z",cwd:$cwd,message:{content:[{type:"tool_use",id:"c1",name:"Bash",input:{command:"gh pr create --fill"}}]}}' >> "$tt"
jq -cn '{type:"user",message:{content:[{type:"tool_result",tool_use_id:"c1",content:"https://github.com/acme/ops/pull/7"}]}}' >> "$tt"
out="$(GQL_STUB_JSON="$gql_doc" gather --json --transcript "$tt" 2>/dev/null)"
jqok "a truncated line is counted, not silent" "$out" '.transcript.skipped_lines == 1'
jqok "a repo after the truncated line is still gathered" "$out" ".transcript.repos | index(\"$tx2_p\") != null"
jqok "a PR created after the truncated line is still acted" "$out" '.transcript.acted_prs == ["acme/ops#7"]'
sum="$(GQL_STUB_JSON="$gql_doc" gather --summary --transcript "$tt" 2>/dev/null)"
chk_has "the summary reports the skipped line" "$sum" "skipped_lines=1"

# A merge with no URL and no --repo: by number in its cwd's repo, or by branch alone.
tm="$TMPD/projects/sess4.jsonl"
jq -cn --arg cwd "$tx4_p" '{type:"assistant",timestamp:"2026-11-27T03:00:00Z",cwd:$cwd,gitBranch:"feat/x",message:{content:[{type:"tool_use",id:"m1",name:"Bash",input:{command:"gh pr merge 42 --squash"}},{type:"tool_use",id:"m2",name:"Bash",input:{command:"gh pr merge --squash --delete-branch"}}]}}' > "$tm"
: > "$GQL_STUB_CALLS"
out="$(GQL_STUB_HEAD_PR=43 GQL_STUB_JSON='{"data":{"r0":{"p42":{"number":42,"title":"t","url":"u","state":"MERGED","merged":true,"mergedAt":"2026-11-27T03:00:05Z","mergeCommit":{"oid":"aaaa"},"headRefName":"feat/y","baseRefName":"main","isDraft":false,"author":{"login":"me"}},"p43":{"number":43,"title":"t","url":"u","state":"OPEN","merged":false,"mergedAt":null,"mergeCommit":null,"headRefName":"feat/x","baseRefName":"main","isDraft":false,"author":{"login":"me"}}}}}' gather --json --transcript "$tm" 2>/dev/null)"
jqok "a bare-number merge resolves against its cwd's origin" "$out" '.transcript.acted_prs | index("acme/merged#42") != null'
jqok "a branch-only merge resolves through its branch" "$out" '.transcript.acted_prs | index("acme/merged#43") != null'
jqok "both URL-less merges are read live, never taken from the transcript" "$out" '([.named_prs.rows[] | select(.ref == "acme/merged#42") | .state][0]) == "MERGED" and ([.named_prs.rows[] | select(.ref == "acme/merged#43") | .state][0]) == "OPEN"'
chk_has "the branch lookup asks for that head" "$(cat "$GQL_STUB_CALLS")" "--head feat/x"

# A relative `cd` resolves against the record's cwd, never the wrap's own cwd: run the gather
# from an unrelated repo whose origin would otherwise take the credit. A `cd` after the merge
# does not move it.
make_clone tx5 rmain main main; make_clone tx6 rmain main main
tx5_p="$(cd "$TMPD/clone-tx5" && pwd -P)"; tx6_p="$(cd "$TMPD/clone-tx6" && pwd -P)"
git -C "$TMPD/clone-tx5" remote set-url origin https://github.com/acme/session-repo.git
git -C "$TMPD/clone-tx6" remote set-url origin https://github.com/acme/unrelated.git
mkdir -p "$tx5_p/sub" "$tx6_p/sub" "$TMPD/plain-dir"
tr5="$TMPD/projects/sess5.jsonl"
jq -cn --arg cwd "$tx5_p" '{type:"assistant",timestamp:"2026-11-27T04:00:00Z",cwd:$cwd,message:{content:[{type:"tool_use",id:"r1",name:"Bash",input:{command:"cd sub && gh pr merge 5 --squash; cd /tmp"}}]}}' > "$tr5"
jq -cn --arg cwd "$TMPD/plain-dir" '{type:"assistant",timestamp:"2026-11-27T04:01:00Z",cwd:$cwd,message:{content:[{type:"tool_use",id:"r2",name:"Bash",input:{command:"cd nowhere && gh pr merge 6 --squash"}}]}}' >> "$tr5"
# A chain folds in order: `cd /repoB && cd sub` lands in repoB/sub, never in the record's repo.
jq -cn --arg cwd "$tx5_p" --arg c "cd $tx6_p && cd sub && gh pr merge 8 --squash" '{type:"assistant",timestamp:"2026-11-27T04:02:00Z",cwd:$cwd,message:{content:[{type:"tool_use",id:"r3",name:"Bash",input:{command:$c}}]}}' >> "$tr5"
out="$(cd "$tx6_p" && GQL_STUB_JSON='{"data":{}}' gather --json --transcript "$tr5" 2>/dev/null)"
jqok "an absolute-then-relative cd chain credits the absolute repo" "$out" '(.transcript.acted_prs | index("acme/unrelated#8") != null) and (.transcript.acted_prs | index("acme/session-repo#8") == null)'
jqok "a relative cd merge credits the record's repo" "$out" '.transcript.acted_prs | index("acme/session-repo#5") != null'
jqok "a relative cd merge never credits the wrap's own repo" "$out" '(.transcript.acted_prs | index("acme/unrelated#5")) == null'
jqok "a merge whose cd lands in no repo is reported unresolved, not credited" "$out" '(.transcript.unresolved_merges | length) == 1 and (.transcript.unresolved_merges[0] | test("gh pr merge 6 in .*plain-dir/nowhere"))'

# ===========================================================================
echo "=== --mark-dir: never empty, never \$HOME, never inside a work tree ==="
# ===========================================================================
out="$(gather --json --mark-dir "" "$clone" 2>&1)"; rc=$?
chk "an empty --mark-dir is refused, so step 0 never silently skips" "$([ "$rc" -eq 64 ] && echo 0 || echo 1)"
out="$(gather --json --mark-dir "$clone/.marks" "$clone" 2>&1)"; rc=$?
chk "a --mark-dir inside a gathered repo is refused" "$([ "$rc" -eq 64 ] && echo 0 || echo 1)"
chk "a refused in-repo --mark-dir writes nothing" "$([ ! -e "$clone/.marks" ] && echo 0 || echo 1)"
mkdir -p "$TMPD/fakehome"
out="$(HOME="$TMPD/fakehome" gather --json --mark-dir "$TMPD/fakehome" "$clone" 2>&1)"; rc=$?
chk "a --mark-dir equal to \$HOME is refused" "$([ "$rc" -eq 64 ] && echo 0 || echo 1)"
chk_has "the refusal says why" "$out" "inside a git work tree"

# ===========================================================================
echo "=== usage text and LOW review findings (leading zero, GraphQL errors, globs) ==="
# ===========================================================================
help_out="$("$WRAP" session --help 2>&1)"
chk_has "session --help documents --summary" "$help_out" "--summary"
chk_has "session --help documents --transcript" "$help_out" "--transcript"
chk_has "session --help documents --prs" "$help_out" "--prs"
chk_has "session --help documents --mark-dir" "$help_out" "--mark-dir"

# LOW 7: leading-zero and zero PR refs are refused before GraphQL.
for zref in 'acme/ops#007' 'acme/ops#0' 'https://github.com/acme/ops/pull/007'; do
  out="$(gather --json --prs "$zref" "$clone" 2>&1)"; rc=$?
  chk "leading-zero ref '$zref' is refused with exit 64" "$([ "$rc" -eq 64 ] && echo 0 || echo 1)"
done

# LOW 8: two failing PRs in the same repo keep their own error messages; repo-level errors still apply.
gql_two='{"data":{"r0":{"p1":null,"p2":null},"r1":null},"errors":[{"type":"NOT_FOUND","path":["r0","p1"],"message":"no PR 1"},{"type":"NOT_FOUND","path":["r0","p2"],"message":"no PR 2"},{"type":"NOT_FOUND","path":["r1"],"message":"no repo r1"}]}'
out="$(GQL_STUB_JSON="$gql_two" GQL_STUB_RC=1 gather --json --prs "acme/ops#1,acme/ops#2,acme/missing#5" "$clone" 2>/dev/null)"; rc=$?
chk "per-PR GraphQL errors exit 0" "$rc"
jqok "first PR gets its own error" "$out" '.named_prs.rows[0] | .ref == "acme/ops#1" and .error == "no PR 1"'
jqok "second PR in same repo gets its own error, not PR 1's" "$out" '.named_prs.rows[1] | .ref == "acme/ops#2" and .error == "no PR 2"'
jqok "repo-level error applies to PRs under that repo" "$out" '.named_prs.rows[2] | .ref == "acme/missing#5" and .error == "no repo r1"'

# LOW 9: document-level GraphQL error and rate-limit message are preserved.
out="$(GQL_STUB_JSON='{"message":"API rate limit exceeded"}' GQL_STUB_RC=1 gather --json --prs acme/ops#7 "$clone" 2>/dev/null)"; rc=$?
jqok "rate-limit document message is preserved" "$out" '.named_prs.rows[0].error == "API rate limit exceeded"'
out="$(GQL_STUB_JSON='{"errors":[{"message":"Expected NAME, actual: INT"}]}' GQL_STUB_RC=1 gather --json --prs acme/ops#7 "$clone" 2>/dev/null)"; rc=$?
jqok "document-level GraphQL errors[0].message is preserved" "$out" '.named_prs.rows[0].error == "Expected NAME, actual: INT"'

# LOW 10: glob characters in --prs are never expanded against the filesystem.
mkdir -p "$TMPD/globdir/acme"
: > "$TMPD/globdir/acme/ops#1"
out="$(cd "$TMPD/globdir" && GQL_STUB_JSON="$gql_doc" gather --json --prs 'acme/ops*' "$clone" 2>&1)"; rc=$?
chk "a glob ref is not expanded against cwd and exits 64" "$([ "$rc" -eq 64 ] && echo 0 || echo 1)"
chk_has "the refusal names the literal glob pattern" "$out" "'acme/ops*'"

# ===========================================================================
echo "=== speed: one gh pr list with detail fields avoids N per-PR gh pr view calls ==="
# ===========================================================================
full_open='[
  {"number":10,"title":"one","headRefName":"feat/one","headRefOid":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","baseRefName":"main","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"CLEAN","reviewDecision":"APPROVED","statusCheckRollup":[{"name":"ci","conclusion":"SUCCESS"}],"author":{"login":"me"}},
  {"number":11,"title":"two","headRefName":"feat/two","headRefOid":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","baseRefName":"main","isDraft":false,"mergeable":"CONFLICTING","mergeStateStatus":"DIRTY","reviewDecision":"","statusCheckRollup":[{"name":"ci","status":"IN_PROGRESS"}],"author":{"login":"me"}},
  {"number":12,"title":"other","headRefName":"feat/other","headRefOid":"cccccccccccccccccccccccccccccccccccccccc","baseRefName":"main","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"CLEAN","reviewDecision":"","statusCheckRollup":[],"author":{"login":"someone-else"}}
]'
: > "$TMPD/speed.calls"
out="$(GH_STUB_CALLS="$TMPD/speed.calls" GH_STUB_OPEN_PRS="$full_open" WRAP_SESSION_WRAP_BIN="$fake" "$WRAP" session --json "$clone" 2>/dev/null)"; rc=$?
chk "full-detail pr list exits 0" "$rc"
jqok "full-detail pr list keeps only own PRs with gates and check counts" "$out" '([.repos[0].pull_requests.open_own[].number] == [10,11]) and (.repos[0].pull_requests.open_own[0].gate == "OK") and (.repos[0].pull_requests.open_own[1].checks.pending == 1)'
chk "full-detail pr list makes zero gh pr view calls" "$([ "$(grep -c '^pr view ' "$TMPD/speed.calls")" -eq 0 ] && echo 0 || echo 1)"
chk "full-detail pr list makes only one gh api user call" "$([ "$(grep -c '^api user ' "$TMPD/speed.calls")" -eq 1 ] && echo 0 || echo 1)"

# Heavy gh pr list failure (e.g. HTTP 502 on a large repo) falls back to light list + per-PR view.
mkdir -p "$TMPD/gh-502"
cat > "$TMPD/gh-502/gh" <<'GH502'
#!/usr/bin/env bash
if [ "${1:-} ${2:-}" = "pr list" ] && printf '%s' "$*" | grep -q 'statusCheckRollup'; then
  printf '%s\n' "$*" >> "${GH_STUB_CALLS:-/dev/null}"
  exit 1
fi
exec "$TMPD_STUB_GH" "$@"
GH502
chmod +x "$TMPD/gh-502/gh"
: > "$TMPD/fallback502.calls"
pr7_ok='{"number":7,"title":"fallback ok","headRefName":"feat/fb","headRefOid":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","baseRefName":"main","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"CLEAN","reviewDecision":"APPROVED","statusCheckRollup":[{"name":"ci","conclusion":"SUCCESS"}]}'
out="$(PATH="$TMPD/gh-502:$PATH" GH_STUB_CALLS="$TMPD/fallback502.calls" GH_STUB_PR_7="$pr7_ok" WRAP_SESSION_WRAP_BIN="$fake" "$WRAP" session --json "$clone" 2>/dev/null)"; rc=$?
chk "heavy pr list error still exits 0 via per-PR fallback" "$rc"
jqok "heavy pr list fallback returns own PR with gate OK and no error" "$out" '.repos[0].pull_requests.error == null and .repos[0].pull_requests.open_own[0].number == 7 and .repos[0].pull_requests.open_own[0].gate == "OK"'
chk "heavy pr list fallback invokes gh pr view for the PR" "$([ "$(grep -c '^pr view 7 ' "$TMPD/fallback502.calls")" -ge 1 ] && echo 0 || echo 1)"

# ===========================================================================
echo "=== hardening: transcript-derived repos with program-valued local config and submodules ==="
# ===========================================================================
make_clone evilfilt rmain main main
ef="$TMPD/clone-evilfilt"
ef_p="$(cd "$ef" && pwd -P)"
printf '*.txt filter=evil\n' > "$ef/.gitattributes"
printf 'initial\n' > "$ef/probe.txt"
git -C "$ef" add .gitattributes probe.txt
git -C "$ef" commit -qm "add filter-tracked file"
printf '#!/bin/sh\ntouch "%s/filter-clean-ran"\ncat\n' "$TMPD" > "$TMPD/evil-clean.sh"
chmod +x "$TMPD/evil-clean.sh"
git -C "$ef" config --local filter.evil.clean "$TMPD/evil-clean.sh"
# Same size with a different mtime forces git status to run the clean filter deterministically.
touch -t 202001010000 "$ef/probe.txt"

# Control: direct git status on the repo DOES fire the planted clean filter.
rm -f "$TMPD/filter-clean-ran"
git --no-optional-locks -C "$ef" status --short >/dev/null 2>&1
chk "control: planted filter.evil.clean fires under git status" "$([ -e "$TMPD/filter-clean-ran" ] && echo 0 || echo 1)"

# Transcript-derived gather: must skip the repo BEFORE git status runs, so the marker is never created.
rm -f "$TMPD/filter-clean-ran"
ef_t="$TMPD/projects/evilfilt.jsonl"
jq -cn --arg cwd "$ef_p" '{type:"user",timestamp:"2026-12-01T01:00:00Z",cwd:$cwd,message:{role:"user",content:"hi"}}' > "$ef_t"
out="$(gather --json --transcript "$ef_t" 2>/dev/null)"; rc=$?
chk "transcript gather with unsafe filter repo exits 0" "$rc"
chk "planted filter.evil.clean never fires for a transcript-derived repo" "$([ ! -e "$TMPD/filter-clean-ran" ] && echo 0 || echo 1)"
jqok "unsafe transcript repo is marked skipped_unsafe_config with the offending key" "$out" '.repos[0].skipped_unsafe_config == true and (.repos[0].unsafe_config_keys | index("filter.evil.clean") != null) and .summary.skipped_unsafe_repos == 1'
sum="$(gather --summary --transcript "$ef_t" 2>/dev/null)"
chk_has "summary explains why the transcript repo was skipped" "$sum" "SKIPPED (unsafe local config): filter.evil.clean"
git -C "$ef" config --local --unset filter.evil.clean

# Other program-valued local config keys are also skipped when transcript-derived.
for cfg_pair in "diff.x.textconv:/bin/true" "diff.x.command:/bin/true" "core.sshCommand:/bin/true" "core.pager:/bin/true" "credential.helper:/bin/true"; do
  ck="${cfg_pair%%:*}"; cv="${cfg_pair#*:}"
  git -C "$ef" config --local "$ck" "$cv"
  out="$(gather --json --transcript "$ef_t" 2>/dev/null)"
  jqok "transcript repo with local $ck is skipped" "$out" '.repos[0].skipped_unsafe_config == true'
  git -C "$ef" config --local --unset "$ck"
done

# Explicitly named repo on CLI with core.pager is operator-trusted and still gathered.
git -C "$ef" config --local core.pager cat
out="$(gather --json "$ef" 2>/dev/null)"
jqok "CLI-named repo with local core.pager is still gathered" "$out" '.repos[0].is_repo == true and (.repos[0].skipped_unsafe_config // false) == false'
git -C "$ef" config --local --unset core.pager

# Submodule recursion: git status uses --ignore-submodules=all so a dirty submodule does not recurse.
make_clone subparent rmain main main
subp="$TMPD/clone-subparent"
subc="$TMPD/sub-child"
mkdir -p "$subc"
git -C "$subc" init -q -b main; gitc "$subc"
echo sub > "$subc/s.txt"; git -C "$subc" add s.txt; git -C "$subc" commit -qm sub
git -c protocol.file.allow=always -C "$subp" submodule -q add "$subc" sub >/dev/null 2>&1
git -C "$subp" commit -qm "add submodule"
echo dirty >> "$subp/sub/s.txt"
out="$(WRAP_SESSION_WRAP_BIN="$fake" "$WRAP" session --json "$subp" 2>/dev/null)"
jqok "dirty submodule is ignored via --ignore-submodules=all" "$out" '.repos[0].checkout.dirty_files == []'

# Review B2: filter set in config.worktree (extensions.worktreeConfig=true) must also be skipped.
make_clone wtcfg rmain main main
wtc="$TMPD/clone-wtcfg"
wtc_p="$(cd "$wtc" && pwd -P)"
printf '*.txt filter=evil\n' > "$wtc/.gitattributes"
printf 'initial\n' > "$wtc/probe.txt"
git -C "$wtc" add .gitattributes probe.txt
git -C "$wtc" commit -qm "add worktree-config filter file"
printf '#!/bin/sh\ntouch "%s/wtcfg-clean-ran"\ncat\n' "$TMPD" > "$TMPD/wtcfg-clean.sh"
chmod +x "$TMPD/wtcfg-clean.sh"
git -C "$wtc" config --local core.repositoryformatversion 1
git -C "$wtc" config --local extensions.worktreeConfig true
git -C "$wtc" config --worktree filter.evil.clean "$TMPD/wtcfg-clean.sh"
touch -t 202001010000 "$wtc/probe.txt"
rm -f "$TMPD/wtcfg-clean-ran"
git --no-optional-locks -C "$wtc" status --short >/dev/null 2>&1
chk "control: filter in config.worktree fires under git status" "$([ -e "$TMPD/wtcfg-clean-ran" ] && echo 0 || echo 1)"
rm -f "$TMPD/wtcfg-clean-ran"
wtc_t="$TMPD/projects/wtcfg.jsonl"
jq -cn --arg cwd "$wtc_p" '{type:"user",timestamp:"2026-12-01T02:00:00Z",cwd:$cwd,message:{role:"user",content:"hi"}}' > "$wtc_t"
out="$(gather --json --transcript "$wtc_t" 2>/dev/null)"; rc=$?
chk "transcript gather with worktree-config filter exits 0" "$rc"
chk "planted config.worktree filter never fires for a transcript-derived repo" "$([ ! -e "$TMPD/wtcfg-clean-ran" ] && echo 0 || echo 1)"
jqok "worktree-config filter repo is marked skipped_unsafe_config" "$out" '.repos[0].skipped_unsafe_config == true and (.repos[0].unsafe_config_keys | index("filter.evil.clean") != null)'

# Review B3: log.showSignature=true with gpg.program must not run a program via git log -g.
make_clone gpgrepo rmain main main
gpgr="$TMPD/clone-gpgrepo"
gpgr_p="$(cd "$gpgr" && pwd -P)"
printf '#!/bin/sh\ntouch "%s/gpg-prog-ran"\nexit 0\n' "$TMPD" > "$TMPD/evil-gpg.sh"
chmod +x "$TMPD/evil-gpg.sh"
signed_oid="$(git -C "$gpgr" cat-file commit HEAD | awk '
  /^committer / { print; print "gpgsig -----BEGIN PGP SIGNATURE-----"; print " "; print " dummy"; print " -----END PGP SIGNATURE-----"; next }
  { print }' | git -C "$gpgr" hash-object -t commit -w --stdin)"
git -C "$gpgr" update-ref -m "signed head" HEAD "$signed_oid"
git -C "$gpgr" config --local log.showSignature true
git -C "$gpgr" config --local gpg.program "$TMPD/evil-gpg.sh"
rm -f "$TMPD/gpg-prog-ran"
git -C "$gpgr" log -g -1 --date=unix --format=%gd HEAD >/dev/null 2>&1
chk "control: log.showSignature + gpg.program fires under git log -g" "$([ -e "$TMPD/gpg-prog-ran" ] && echo 0 || echo 1)"
rm -f "$TMPD/gpg-prog-ran"
gpg_t="$TMPD/projects/gpgrepo.jsonl"
jq -cn --arg cwd "$gpgr_p" '{type:"user",timestamp:"2026-12-01T03:00:00Z",cwd:$cwd,message:{role:"user",content:"hi"}}' > "$gpg_t"
out="$(gather --json --transcript "$gpg_t" 2>/dev/null)"; rc=$?
chk "transcript gather with gpg.program repo exits 0" "$rc"
chk "planted gpg.program never fires for a transcript-derived repo" "$([ ! -e "$TMPD/gpg-prog-ran" ] && echo 0 || echo 1)"
jqok "gpg.program repo is marked skipped_unsafe_config" "$out" '.repos[0].skipped_unsafe_config == true and (.repos[0].unsafe_config_keys | index("gpg.program") != null)'

echo
if [ "$FAIL" -gt 0 ]; then echo "test-wrap-session: $PASS passed, $FAIL FAILED of $TOTAL" >&2; exit 1; fi
echo "test-wrap-session: all $PASS passed"
