# shellcheck shell=bash
# wrap-session.sh -- the session verb: one read-only gather for commands/wrap.md.
# Sourced by lib/wrap/wrap.sh. stdout is exactly one JSON document; diagnostics stay on stderr.

# _session_lines_json -- stdin lines as a JSON array of strings.
_session_lines_json() { jq -R . 2>/dev/null | jq -s . 2>/dev/null; }

# _session_open_states -- the non-terminal board states, one per line, from the declared machine
# (lib/board/states.tsv). A missing or comment-only table is an error that names the file.
_session_open_states() {
  local states
  states="$(awk -F'\t' '!/^#/ && NF >= 2 && $2 != "terminal" { print $1 }' "$LIB_ROOT/board/states.tsv" 2>/dev/null)"
  [ -n "$states" ] || { echo "wrap session: $LIB_ROOT/board/states.tsv is missing or declares no states" >&2; return 1; }
  printf '%s\n' "$states"
}

# _session_board_json <repo> -- active and held board rows, read straight from BACKLOG.md.
# Terminal rows are omitted: step 1 only needs rows a session could still close, and the
# board itself can be long. The wrapper path is reported so the write still goes through
# the repo's own board surface.
_session_board_json() {
  local repo="$1" file wrapper="" rows open_states
  file="$repo/_meta/BACKLOG.md"
  [ -e "$repo/_meta/board" ] && wrapper="$repo/_meta/board"
  [ -z "$wrapper" ] && [ -e "$repo/board" ] && wrapper="$repo/board"
  if [ ! -f "$file" ]; then
    jq -cn --arg file "$file" --arg wrapper "$wrapper" \
      '{present:false,file:$file,wrapper:(if $wrapper=="" then null else $wrapper end),rows:[]}'
    return 0
  fi
  # Open rows are every state whose class is not terminal in the declared machine.
  open_states="$(_session_open_states)" || return 1
  rows="$(OPEN_STATES="$open_states" awk -F'|' '
    function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    BEGIN { n = split(ENVIRON["OPEN_STATES"], list, "\n"); for (i = 1; i <= n; i++) open[list[i]] = 1 }
    /^[ \t]*\|/ {
      id=trim($2)
      if (id !~ /^[A-Z]+-[0-9]+$/) next
      title=trim($3)
      status=trim($(NF-1))
      state=status; sub(/[ \t].*$/, "", state)
      if (state in open)
        printf "%s\t%s\t%s\t%s\n", id, title, state, status
    }' "$file" 2>/dev/null \
    | jq -R 'split("\t") | {id:.[0],title:.[1],state:.[2],status:.[3]}' 2>/dev/null \
    | jq -s . 2>/dev/null)"
  [ -n "$rows" ] || rows='[]'
  jq -cn --arg file "$file" --arg wrapper "$wrapper" --argjson rows "$rows" \
    '{present:true,file:$file,wrapper:(if $wrapper=="" then null else $wrapper end),rows:$rows}'
}

# _session_worktrees_json <repo> -- porcelain worktree inventory as structured rows.
_session_worktrees_json() {
  git -C "$1" worktree list --porcelain 2>/dev/null | awk '
    function emit() {
      if (path != "") printf "%s\t%s\t%s\t%s\n", path, head, branch, detached
    }
    /^worktree / { emit(); path=substr($0, 10); head=""; branch="-"; detached="false" }
    /^HEAD / { head=$2 }
    /^branch / { branch=$2; sub(/^refs\/heads\//, "", branch) }
    /^detached/ { detached="true" }
    END { emit() }' \
  | jq -R 'split("\t") | {path:.[0],head:.[1],branch:(if .[2]=="-" then null else .[2] end),detached:(.[3]=="true")}' 2>/dev/null \
  | jq -s . 2>/dev/null
}

# _session_reflog_latest_at <worktree> -- newest HEAD reflog entry time. `%ct` is the
# commit's date; `%gd` with --date=unix is the reflog entry's own write time.
_session_reflog_latest_at() {
  local wt="$1" sel t
  sel="$(git -C "$wt" log -g -1 --date=unix --format=%gd HEAD 2>/dev/null)"
  t="$(printf '%s' "$sel" | awk -F'[{}]' '{print $2}' 2>/dev/null)"
  case "$t" in ''|*[!0-9]*) return 1 ;; esac
  printf '%s\n' "$t"
}

# _session_newest_reflog <repo> -- newest HEAD reflog unix timestamp across the worktrees.
_session_newest_reflog() {
  local repo="$1" wt ts newest=0
  while IFS= read -r wt; do
    [ -n "$wt" ] || continue
    ts="$(_session_reflog_latest_at "$wt" 2>/dev/null)"
    case "$ts" in ''|*[!0-9]*) ;; *) [ "$ts" -gt "$newest" ] && newest="$ts" ;; esac
  done <<EOF_SESSION_REFL
$(git -C "$repo" worktree list --porcelain 2>/dev/null | awk '/^worktree / { print substr($0, 10) }')
EOF_SESSION_REFL
  [ "$newest" -gt 0 ] && printf '%s\n' "$newest"
}

# _session_abs_path <path> -- symlink-free directory path when it exists.
_session_abs_path() {
  [ -d "$1" ] && (cd "$1" 2>/dev/null && pwd -P) || printf '%s\n' "$1"
}

# _session_main_checkout <repo> -- the primary checkout behind a worktree or main repo.
_session_main_checkout() {
  local common main
  common="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  case "$common" in
    */.git) main="${common%/.git}" ;;
    *) return 1 ;;
  esac
  _session_abs_path "$main"
}

# _session_reflog_identity <worktree> -- HEAD reflog head, entry time, and content digest.
# The digest changes on every reflog append, including one that lands on the same commit.
_session_reflog_identity() {
  local wt="$1" gd log head latest digest
  head="$(git -C "$wt" log -g -1 --format=%H HEAD 2>/dev/null)"
  latest="$(_session_reflog_latest_at "$wt" 2>/dev/null)"
  gd="$(git -C "$wt" rev-parse --path-format=absolute --git-dir 2>/dev/null)"
  log="$gd/logs/HEAD"
  digest=""
  [ -n "$gd" ] && [ -f "$log" ] && digest="$(git hash-object "$log" 2>/dev/null)"
  case "$head" in ''|*[!0-9a-f]*) head=null ;; *) head="\"$head\"" ;; esac
  case "$latest" in ''|*[!0-9]*) latest=null ;; esac
  case "$digest" in ''|*[!0-9a-f]*) digest=null ;; *) digest="\"$digest\"" ;; esac
  jq -cn --argjson head "$head" --argjson latest "$latest" --argjson digest "$digest" \
    '{head:$head,latest_at:$latest,digest:$digest}'
}

# _session_writer_mark_write <file> <repo> <rows-json> -- atomically save every worktree's
# reflog identity. The mark is scratch state, never repository state.
_session_writer_mark_write() {
  local file="$1" repo="$2" rows="$3" tmp rc
  [ ! -d "$file" ] || return 1
  tmp="$(mktemp "${file}.XXXXXX")" || return 1
  jq -cn --arg repo "$repo" --argjson rows "$rows" --argjson now "$(date +%s)" \
    '{schema:"wrap-writer-mark/1",marked_at_epoch:$now,repo:$repo,
      worktrees:[$rows[] | {path:.path,reflog:{head:.reflog.head,latest_at:.reflog.latest_at,digest:.reflog.digest}}]}' \
    > "$tmp" 2>/dev/null
  rc=$?
  if [ "$rc" -eq 0 ]; then mv "$tmp" "$file" 2>/dev/null; rc=$?; fi
  [ ! -e "$tmp" ] || rm -f "$tmp"
  return "$rc"
}

# _session_writers_json <repo> <since> <check-mark> <write-mark> [self]... --
# live per-worktree foreign-writer facts. Session worktrees are excluded except the
# main checkout, whose lock always counts and whose reflog is judged against the mark.
_session_writers_json() {
  local input="$1" since="$2" check_mark="$3" write_mark="$4"
  shift 4
  local repo rows tmp row wt branch detached head main_top
  local wt_abs gd lock_exists lock_age ts newer foreign rows_json any_foreign
  local ident rhead rdigest changed marked_head marked_digest mark_found mark_valid mark_error
  local self_in self_top selfs_json filtered_rows write_error=""
  local -a self_tops=()
  repo="$(_session_abs_path "$input")"
  if ! _is_repo "$repo"; then
    jq -cn --arg path "$input" '{schema:"wrap-writers/1",repo:$path,is_repo:false,error:"not a git repo",worktrees:[]}'
    return 0
  fi
  if [ $# -eq 0 ]; then set -- "$PWD"; fi
  for self_in in "$@"; do
    self_top="$(git -C "$self_in" rev-parse --path-format=absolute --show-toplevel 2>/dev/null)"
    [ -n "$self_top" ] || self_top="$(_session_abs_path "$self_in")"
    self_tops+=("$self_top")
  done
  selfs_json='[]'
  for self_top in "${self_tops[@]}"; do
    selfs_json="$(jq -cn --argjson rows "$selfs_json" --arg path "$self_top" '$rows + [$path]' 2>/dev/null)"
  done
  [ -n "$selfs_json" ] || selfs_json='[]'
  main_top="$(_session_main_checkout "$repo" 2>/dev/null)"
  rows="$(_session_worktrees_json "$repo")"
  [ -n "$rows" ] || rows='[]'
  if [ -z "$main_top" ]; then
    main_top="$(printf '%s' "$rows" | jq -r '.[0].path // empty' 2>/dev/null)"
    [ -z "$main_top" ] || main_top="$(_session_abs_path "$main_top")"
  fi

  mark_valid=null
  if [ -n "$check_mark" ]; then
    if [ -f "$check_mark" ] && jq -e '.schema == "wrap-writer-mark/1" and (.worktrees|type) == "array"' "$check_mark" >/dev/null 2>&1; then
      mark_valid=true
    else
      mark_valid=false
    fi
  fi

  tmp="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"
  printf '%s' "$rows" | jq -c '.[]' 2>/dev/null | while IFS= read -r row; do
    wt="$(printf '%s' "$row" | jq -r '.path' 2>/dev/null)"
    [ -n "$wt" ] || continue
    wt_abs="$(_session_abs_path "$wt")"
    branch="$(printf '%s' "$row" | jq -r '.branch // ""' 2>/dev/null)"
    detached="$(printf '%s' "$row" | jq -r '.detached' 2>/dev/null)"
    head="$(printf '%s' "$row" | jq -r '.head // ""' 2>/dev/null)"
    gd="$(git -C "$wt" rev-parse --path-format=absolute --git-dir 2>/dev/null)"
    lock_exists=false; lock_age=null
    if [ -n "$gd" ] && [ -e "$gd/index.lock" ]; then
      lock_exists=true
      lock_age="$(( $(date +%s) - $(_mtime "$gd/index.lock") ))"
      case "$lock_age" in ''|*[!0-9-]*) lock_age=null ;; esac
    fi
    ident="$(_session_reflog_identity "$wt" 2>/dev/null)"
    [ -n "$ident" ] || ident='{"head":null,"latest_at":null,"digest":null}'
    ts="$(printf '%s' "$ident" | jq -r '.latest_at // null' 2>/dev/null)"
    rhead="$(printf '%s' "$ident" | jq -r 'if .head == null then "" else .head end' 2>/dev/null)"
    rdigest="$(printf '%s' "$ident" | jq -r 'if .digest == null then "" else .digest end' 2>/dev/null)"
    newer=null
    if [ "$since" != "null" ] && [ "$ts" != "null" ]; then
      if [ "$ts" -gt "$since" ]; then newer=true; else newer=false; fi
    fi
    changed=null
    if [ -n "$check_mark" ] && [ "$mark_valid" = true ]; then
      mark_found="$(jq -r --arg path "$wt_abs" '([.worktrees[]? | select(.path == $path)] | length) > 0' "$check_mark" 2>/dev/null)"
      marked_head="$(jq -r --arg path "$wt_abs" '(([.worktrees[]? | select(.path == $path)][0]).reflog.head) // ""' "$check_mark" 2>/dev/null)"
      marked_digest="$(jq -r --arg path "$wt_abs" '(([.worktrees[]? | select(.path == $path)][0]).reflog.digest) // ""' "$check_mark" 2>/dev/null)"
      if [ "$mark_found" != true ]; then
        changed=true
      elif [ "$marked_head" != "$rhead" ] || [ "$marked_digest" != "$rdigest" ]; then
        changed=true
      else
        changed=false
      fi
    fi
    foreign=false
    [ "$lock_exists" = true ] && foreign=true
    if [ -n "$check_mark" ]; then
      [ "$mark_valid" != true ] && foreign=true
      [ "$changed" = true ] && foreign=true
    else
      [ "$newer" = true ] && foreign=true
    fi
    jq -cn --arg path "$wt_abs" --arg branch "$branch" --arg head "$head" \
      --argjson detached "$detached" --argjson lock_exists "$lock_exists" --argjson lock_age "$lock_age" \
      --argjson ts "$ts" --argjson newer "$newer" --arg reflog_head "$rhead" --arg reflog_digest "$rdigest" \
      --argjson changed "$changed" --argjson foreign "$foreign" \
      '{path:$path,branch:(if $branch=="" then null else $branch end),head:(if $head=="" then null else $head end),
        detached:$detached,index_lock:{present:$lock_exists,age_seconds:$lock_age},
        reflog:{latest_at:$ts,newer_than_since:$newer,
          head:(if $reflog_head=="" then null else $reflog_head end),
          digest:(if $reflog_digest=="" then null else $reflog_digest end),changed_since_mark:$changed},
        foreign_activity:$foreign}' >> "$tmp"
  done
  rows_json="$(jq -s . "$tmp" 2>/dev/null)"; [ -n "$rows_json" ] || rows_json='[]'
  rm -f "$tmp"

  if [ -n "$write_mark" ]; then
    if ! _session_writer_mark_write "$write_mark" "$repo" "$rows_json"; then
      write_error="writer mark write failed"
    fi
  fi

  filtered_rows="$(jq -cn --argjson rows "$rows_json" --argjson selves "$selfs_json" --arg main "$main_top" \
    '[ $rows[] | . as $row | select(($row.path == $main) or (($selves | index($row.path)) == null)) ]' 2>/dev/null)"
  [ -n "$filtered_rows" ] || filtered_rows='[]'
  any_foreign="$(printf '%s' "$filtered_rows" | jq 'any(.[]; .foreign_activity)' 2>/dev/null)"
  [ -n "$any_foreign" ] || any_foreign=false
  [ "$mark_valid" = false ] && any_foreign=true
  [ -n "$write_error" ] && any_foreign=true
  mark_error=null
  [ "$mark_valid" = false ] && mark_error='"writer mark missing or invalid"'
  [ -n "$write_error" ] && mark_error="\"$write_error\""
  jq -cn --arg repo "$repo" --arg main "$main_top" --argjson selves "$selfs_json" --argjson since "$since" \
    --arg check_mark "$check_mark" --arg write_mark "$write_mark" --argjson mark_valid "$mark_valid" --argjson mark_error "$mark_error" \
    --argjson rows "$filtered_rows" --argjson any_foreign "$any_foreign" --argjson now "$(date +%s)" \
    '{schema:"wrap-writers/1",generated_at_epoch:$now,repo:$repo,is_repo:true,error:null,
      since:$since,self:$selves,main_checkout:(if $main=="" then null else $main end),
      writer_mark:{check:(if $check_mark=="" then null else $check_mark end),write:(if $write_mark=="" then null else $write_mark end),valid:$mark_valid,error:$mark_error},
      foreign_activity:$any_foreign,worktrees:$rows}'
}

# _session_writers_text <json> -- the same writer facts in the text fallback shape.
_session_writers_text() {
  printf '%s' "$1" | jq -r '
    "wrap-writers repo=\(.repo) is_repo=\(.is_repo) since=\(.since // "null") self=\((.self // []) | join(",")) foreign_activity=\(.foreign_activity // false)",
    (.worktrees[]? | "writer path=\(.path) branch=\(.branch // "null") detached=\(.detached) index_lock_present=\(.index_lock.present) index_lock_age_seconds=\(if .index_lock.age_seconds == null then "null" else .index_lock.age_seconds end) reflog_latest_at=\(if .reflog.latest_at == null then "null" else .reflog.latest_at end) reflog_newer_than_since=\(if .reflog.newer_than_since == null then "null" else .reflog.newer_than_since end) reflog_changed_since_mark=\(if .reflog.changed_since_mark == null then "null" else .reflog.changed_since_mark end) foreign_activity=\(.foreign_activity)")' 2>/dev/null
}

# _session_checkout_json <repo> <default-branch> -- checkout, dirty, counts, lock, reflog facts.
_session_checkout_json() {
  local repo="$1" def="$2" branch ahead behind dirty_raw dirty union_dirty uline upath worktrees gd lock_exists=false lock_age="" newest
  branch="$(git -C "$repo" branch --show-current 2>/dev/null)"
  ahead=""; behind=""
  if [ -n "$def" ]; then
    ahead="$(git -C "$repo" rev-list --count "origin/${def}..HEAD" 2>/dev/null)" # merged-ok: ahead/behind counts are session facts, never a deletion proof
    behind="$(git -C "$repo" rev-list --count "HEAD..origin/${def}" 2>/dev/null)" # merged-ok: ahead/behind counts are session facts, never a deletion proof
  fi
  case "$ahead" in ''|*[!0-9]*) ahead=null ;; esac
  case "$behind" in ''|*[!0-9]*) behind=null ;; esac
  dirty_raw="$(git --no-optional-locks -C "$repo" status --short --ignore-submodules=all 2>/dev/null)"
  dirty="$(printf '%s\n' "$dirty_raw" | sed '/^$/d' | _session_lines_json)"
  [ -n "$dirty" ] || dirty='[]'
  union_dirty=""
  while IFS= read -r uline; do
    case "$uline" in ''|'?? '*|'!! '*) continue ;; esac
    upath="${uline#???}"
    case "$upath" in *' -> '*) upath="${upath#* -> }" ;; esac
    upath="${upath#\"}"; upath="${upath%\"}"
    [ -n "$upath" ] && _union_marked "$repo" "$upath" && union_dirty="${union_dirty}${upath}"$'\n'
  done <<EOF_SESSION_UNION
$dirty_raw
EOF_SESSION_UNION
  union_dirty="$(printf '%s' "$union_dirty" | sed '/^$/d' | awk '!seen[$0]++' | _session_lines_json)"
  [ -n "$union_dirty" ] || union_dirty='[]'
  worktrees="$(_session_worktrees_json "$repo")"
  [ -n "$worktrees" ] || worktrees='[]'
  gd="$(git -C "$repo" rev-parse --path-format=absolute --git-dir 2>/dev/null)"
  if [ -n "$gd" ] && [ -e "$gd/index.lock" ]; then
    lock_exists=true
    lock_age="$(( $(date +%s) - $(_mtime "$gd/index.lock") ))"
  fi
  case "$lock_age" in ''|*[!0-9-]*) lock_age=null ;; esac
  newest="$(_session_newest_reflog "$repo")"
  case "$newest" in ''|*[!0-9]*) newest=null ;; esac
  jq -cn --arg branch "$branch" --arg git_dir "$gd" \
    --argjson ahead "$ahead" --argjson behind "$behind" \
    --argjson dirty "$dirty" --argjson union_dirty "$union_dirty" --argjson worktrees "$worktrees" \
    --argjson lock_exists "$lock_exists" --argjson lock_age "$lock_age" --argjson newest "$newest" \
    '{branch:(if $branch=="" then null else $branch end),detached:($branch==""),ahead:$ahead,behind:$behind,
      dirty_files:$dirty,union_dirty:$union_dirty,worktrees:$worktrees,newest_reflog_at:$newest,
      index_lock:{present:$lock_exists,age_seconds:$lock_age,git_dir:(if $git_dir=="" then null else $git_dir end)}}'
}

# _session_handoffs_json <repo> -- the read-only handoff scan, kept as lines plus status.
_session_handoffs_json() {
  local repo="$1" out err rc lines errline
  out="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"; err="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"
  bash "$LIB_ROOT/session/handoffs.sh" list --repo "$repo" --limit 0 >"$out" 2>"$err"; rc=$?
  lines="$(_session_lines_json < "$out")"; [ -n "$lines" ] || lines='[]'
  IFS= read -r errline < "$err" || errline=""
  rm -f "$out" "$err"
  jq -cn --argjson lines "$lines" --arg error "$errline" --argjson rc "$rc" \
    '{lines:$lines,exit_code:$rc,error:(if $error=="" then null else $error end)}'
}

# _session_repo_slug <origin-url> -- owner/name for GitHub remotes, empty otherwise.
_session_repo_slug() {
  local url="${1%/}" rest
  url="${url%.git}"
  case "$url" in
    git@github.com:*) rest="${url#git@github.com:}" ;;
    https://github.com/*) rest="${url#https://github.com/}" ;;
    http://github.com/*) rest="${url#http://github.com/}" ;;
    ssh://git@github.com/*) rest="${url#ssh://git@github.com/}" ;;
    *) return 1 ;;
  esac
  rest="${rest#/}"
  case "$rest" in ""|*/*/*) return 1 ;; esac
  printf '%s\n' "$rest"
}

# _session_pr_json <detail-json> <gate> -- one compact open-PR row with check totals.
_session_pr_json() {
  local detail="$1" gate="$2"
  printf '%s' "$detail" | jq -c --arg gate "$gate" "${CI_JQ_DEFS}
    def rtime: [.completedAt, .startedAt, .createdAt] | map(real) | .[0] // \"\";
    def latest: (.statusCheckRollup // []) | group_by(.name // .context)
      | map(sort_by([(if pending then 1 else 0 end), rtime]) | last);
    {
      number, title, headRefName, headRefOid, baseRefName, isDraft,
      mergeable, mergeStateStatus, reviewDecision, gate: \$gate,
      checks: (latest as \$c | {
        total: (\$c | length),
        pending: (\$c | map(select(pending)) | length),
        failed: (\$c | map(select((pending | not)
          and (((.conclusion // .state // \"\") | ascii_upcase) != \"SUCCESS\")
          and (((.conclusion // .state // \"\") | ascii_upcase) != \"SKIPPED\"))) | length),
        latest: (\$c | map({name:(.name // .context // \"\"), status:(.status // null),
          conclusion:(.conclusion // .state // null), url:(.detailsUrl // .targetUrl // null)}))
      })
    }" 2>/dev/null
}

# _session_deploy_json <slug> <pr-json> -- check state on one merged PR's merge commit.
# All checks are reported; step 4 still chooses which names are deploy checks for the repo.
_session_deploy_json() {
  local slug="$1" prjson="$2" n sha checks state rows rc
  n="$(printf '%s' "$prjson" | jq -r '.number' 2>/dev/null)"
  sha="$(printf '%s' "$prjson" | jq -r '.merge_sha // ""' 2>/dev/null)"
  if [ -z "$slug" ] || [ -z "$sha" ]; then
    jq -cn --argjson pr "$n" --arg sha "$sha" \
      '{pr:$pr,merge_sha:(if $sha=="" then null else $sha end),state:"unsupported",checks:[]}'
    return 0
  fi
  checks="$(gh api "repos/${slug}/commits/${sha}/check-runs" 2>/dev/null)"; rc=$?
  if [ "$rc" -ne 0 ] || ! printf '%s' "$checks" | jq -e 'type == "object"' >/dev/null 2>&1; then
    jq -cn --argjson pr "$n" --arg sha "$sha" \
      '{pr:$pr,merge_sha:$sha,state:"unverified",checks:[]}'
    return 0
  fi
  rows="$(printf '%s' "$checks" | jq -c '
    [.check_runs // [] | .[]] | group_by(.name) | map(sort_by(.id // 0) | last
      | {name, status, conclusion:(.conclusion // null), url:(.html_url // null)})' 2>/dev/null)"
  [ -n "$rows" ] || rows='[]'
  state="$(printf '%s' "$rows" | jq -r '
    if length == 0 then "none"
    elif any(.[]; .status != "completed") then "pending"
    elif any(.[]; ((.conclusion // "") != "success" and (.conclusion // "") != "skipped" and (.conclusion // "") != "neutral")) then "failed"
    else "success" end' 2>/dev/null)"
  jq -cn --argjson pr "$n" --arg sha "$sha" --arg state "$state" --argjson checks "$rows" \
    '{pr:$pr,merge_sha:$sha,state:$state,checks:$checks}'
}

# _session_prs_json <repo> <default-branch> -- own open PRs, check totals, recent merge deploy state.
# Requests full PR detail fields in one `gh pr list` call (avoiding N serial `gh pr view` calls)
# and reuses the single `gh api user` login for both open and merged PR lists; falls back to
# `_pr_detail` per PR only when a row lacks detail fields (e.g. a minimal test stub).
_session_prs_json() {
  local repo="$1" def="$2" ghs url list own me row n detail gate tmp open_json merged_raw merged slug prjson deploys dtmp workflows
  ghs="$(_gh_state)"
  url="$(_origin_url "$repo")"
  if [ "$ghs" != "ok" ]; then
    jq -cn --arg state "$ghs" '{gh_state:$state,error:null,open_own:[],merged_recent:[],deploys:[],dispatch_workflows:[]}'
    return 0
  fi
  slug="$(_session_repo_slug "$url" 2>/dev/null)"
  me="$(gh api user --jq .login 2>/dev/null)"
  list=""
  if [ -n "$me" ]; then
    list="$(gh pr list --repo "$url" --state open --limit "$_OWN_PR_LIMIT" \
      --json number,title,headRefName,headRefOid,baseRefName,isDraft,mergeable,mergeStateStatus,reviewDecision,statusCheckRollup,author 2>/dev/null)" || list=""
  fi
  if [ -n "$me" ] && [ -n "$list" ]; then
    if [ "$(printf '%s' "$list" | jq -r 'length' 2>/dev/null)" = "$_OWN_PR_LIMIT" ]; then
      echo "note: ${url} has at least ${_OWN_PR_LIMIT} open PRs; only the first ${_OWN_PR_LIMIT} were read" >&2
    fi
    own="$(printf '%s' "$list" | jq -c --arg me "$me" '[.[] | select((.author.login // "") | ascii_downcase == ($me | ascii_downcase))]' 2>/dev/null)"
  else
    # Fall back to the light list + per-PR `_pr_detail` path when the heavy GraphQL field set
    # fails (e.g. GitHub HTTP 502 on a large repository).
    own="$(_open_own_prs "$url" 2>/dev/null)"
  fi
  if [ -z "$own" ]; then
    jq -cn --arg state "$ghs" '{gh_state:$state,error:"open PR query failed",open_own:[],merged_recent:[],deploys:[],dispatch_workflows:[]}'
    return 0
  fi
  tmp="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    n="$(printf '%s' "$row" | jq -r '.number // empty' 2>/dev/null)"
    [ -n "$n" ] || continue
    if printf '%s' "$row" | jq -e 'has("mergeable")' >/dev/null 2>&1; then
      detail="$row"
    else
      detail="$(_pr_detail "$url" "$n" 2>/dev/null)"
    fi
    gate=""
    [ -n "$detail" ] && gate="$(_pr_gate "$detail" "$def")"
    [ -n "$gate" ] || gate="unreadable PR JSON"
    if [ -n "$detail" ]; then
      _session_pr_json "$detail" "$gate" >> "$tmp"
    else
      jq -cn --argjson number "$n" --arg gate "$gate" '{number:$number,gate:$gate,error:"gh pr view failed"}' >> "$tmp"
    fi
  done <<EOF_SESSION_PRS
$(printf '%s' "$own" | jq -c '.[]' 2>/dev/null)
EOF_SESSION_PRS
  open_json="$(jq -s . "$tmp" 2>/dev/null)"; [ -n "$open_json" ] || open_json='[]'
  rm -f "$tmp"
  open_json="$(printf '%s' "$open_json" | jq -c --arg slug "$slug" \
    'map(. + {url:(if $slug == "" then null else "https://github.com/\($slug)/pull/\(.number)" end)})' 2>/dev/null)"
  [ -n "$open_json" ] || open_json='[]'

  merged_raw="$(gh pr list --repo "$url" --state merged --limit 20 \
    --json number,title,headRefName,mergedAt,mergeCommit,author,mergedBy 2>/dev/null)" # merged-ok: recent merged PRs are deploy-report facts, never a deletion proof
  if [ -n "$merged_raw" ] && [ -n "$me" ]; then
    merged="$(printf '%s' "$merged_raw" | jq -c --arg me "$me" \
      '[.[] | select((.author.login // "") | ascii_downcase == ($me | ascii_downcase))]
       | .[0:5] | map({number,title,headRefName,mergedAt,merge_sha:(.mergeCommit.oid // null),author:(.author.login // null),merged_by:(.mergedBy.login // null)})' 2>/dev/null)" # merged-ok: recent merged PR fields are deploy-report facts, never a deletion proof
  fi
  [ -n "$merged" ] || merged='[]'
  merged="$(printf '%s' "$merged" | jq -c --arg slug "$slug" \
    'map(. + {url:(if $slug == "" then null else "https://github.com/\($slug)/pull/\(.number)" end)})' 2>/dev/null)"
  [ -n "$merged" ] || merged='[]'

  dtmp="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"
  while IFS= read -r prjson; do
    [ -n "$prjson" ] || continue
    _session_deploy_json "$slug" "$prjson" >> "$dtmp"
  done <<EOF_SESSION_DEPLOY
$(printf '%s' "$merged" | jq -c '.[]' 2>/dev/null)
EOF_SESSION_DEPLOY
  deploys="$(jq -s . "$dtmp" 2>/dev/null)"; [ -n "$deploys" ] || deploys='[]'
  rm -f "$dtmp"

  workflows="$(for f in "$repo"/.github/workflows/*.yml "$repo"/.github/workflows/*.yaml; do
    [ -f "$f" ] || continue
    grep -q 'workflow_dispatch' "$f" 2>/dev/null && printf '%s\n' "${f##*/}"
  done | _session_lines_json)"
  [ -n "$workflows" ] || workflows='[]'

  jq -cn --arg state "$ghs" --argjson open "$open_json" --argjson merged "$merged" \
    --argjson deploys "$deploys" --argjson workflows "$workflows" \
    '{gh_state:$state,error:null,open_own:$open,merged_recent:$merged,deploys:$deploys,dispatch_workflows:$workflows}'
}

# _session_sweep_text_readonly <repo> -- the fallback sweep facts without a fetch. This is
# deliberately narrower than `apply`: no deletion verdict needs fresh origin state here, and
# the session gather's read-only contract outranks a preview of what apply would remove.
_session_sweep_text_readonly() {
  local repo="$1" def="$2" b tip wt merged
  {
    printf 'wrap-session sweep fallback (read-only; no fetch; origin refs may be stale)\n'
    printf 'worktrees:\n'
    _session_worktrees_json "$repo" | jq -r '.[]? | "  \(.path) branch=\(.branch // "detached") head=\((.head // "")[0:7])"' 2>/dev/null
    printf 'branches:\n'
    while IFS="$(printf '\t')" read -r b tip wt; do
      [ -n "$b" ] || continue
      merged=unknown
      if [ -n "$def" ] && git -C "$repo" rev-parse --verify -q "refs/remotes/origin/$def" >/dev/null 2>&1; then
        if git -C "$repo" merge-base --is-ancestor "$b" "refs/remotes/origin/$def" >/dev/null 2>&1; then # merged-ok: read-only branch fact in the no-fetch fallback, never a deletion proof
          merged=yes
        else
          merged=no
        fi
      fi
      printf '  %s tip=%s merged_in_origin_%s=%s worktree=%s\n' "$b" "$tip" "${def:-unknown}" "$merged" "${wt:-none}"
    done <<EOF_SESSION_BRANCHES
$(git -C "$repo" for-each-ref --format='%(refname:short)%09%(objectname:short)%09%(worktreepath)' refs/heads 2>/dev/null)
EOF_SESSION_BRANCHES
    printf 'fetch: not attempted (read-only gather)\n'
  } 2>/dev/null
}

# _session_sweep_json <repo> -- one sweep-read seam. `wrap sweep --json` wins once the verb
# exists; until then the row carries read-only local inventory text, never an apply dry run
# (even a dry-run apply fetches, which breaks this gather's no-write contract).
# WRAP_SESSION_WRAP_BIN is an internal test seam, defaulting to this install's bin/wrap.
_session_sweep_json() {
  local repo="$1" def="$2" bin out err rc errline valid apply_out arc
  bin="${WRAP_SESSION_WRAP_BIN:-$LIB_ROOT/../bin/wrap}"
  err="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"
  out="$("$bin" sweep --json --no-fetch --worktrees "$repo" 2>"$err")"; rc=$?
  IFS= read -r errline < "$err" || errline=""
  rm -f "$err"
  valid=1
  if [ -n "$out" ] && printf '%s' "$out" | jq -e '.schema == "wrap-sweep/1"' >/dev/null 2>&1; then
    valid=0
  fi
  if [ "$valid" -eq 0 ]; then
    jq -cn --argjson exit_code "$rc" --argjson document "$out" --arg error "$errline" \
      '{format:"json",exit_code:$exit_code,document:$document,text:null,error:(if $error=="" then null else $error end)}'
    return 0
  fi
  apply_out="$(_session_sweep_text_readonly "$repo" "$def")"; arc=0
  jq -cn --arg text "$apply_out" --argjson exit_code "$arc" --arg error "$errline" \
    '{format:"text",exit_code:$exit_code,document:null,text:$text,error:(if $error=="" then null else $error end)}'
}

# _session_activity_json -- where step 6's line would land, without writing it.
_session_activity_json() {
  local target resolved copy exists=false regular=false writable=false worktree_copy=false home_ok=true err=""
  target="$(kit_config_get_root wrap.activity_log "")"
  if [ -z "$target" ]; then
    jq -cn '{configured:false,target:null,resolved:null,exists:false,writable:false,worktree_copy:false,error:null}'
    return 0
  fi
  case "$target" in "~"/*) target="${HOME}/${target#\~/}" ;; esac
  resolved="$(_realpath_f "$target" 2>/dev/null)"
  if [ -z "$resolved" ]; then
    err="cannot resolve target"
  else
    copy="$(_worktree_copy "$resolved")"
    [ "$copy" != "$resolved" ] && worktree_copy=true && resolved="$copy"
    [ -e "$resolved" ] && exists=true
    [ -f "$resolved" ] && regular=true
    [ -w "$resolved" ] && writable=true
    _home_fence "$resolved" "wrap log" >/dev/null 2>&1 || home_ok=false
  fi
  jq -cn --arg target "$target" --arg resolved "$resolved" --arg error "$err" \
    --argjson exists "$exists" --argjson regular "$regular" --argjson writable "$writable" \
    --argjson worktree_copy "$worktree_copy" --argjson home_ok "$home_ok" \
    '{configured:true,target:$target,resolved:(if $resolved=="" then null else $resolved end),
      exists:$exists,regular_file:$regular,writable:$writable,worktree_copy:$worktree_copy,home_ok:$home_ok,
      error:(if $error=="" then null else $error end)}'
}

# _session_config_json [lanes|all] -- the root-only knobs the command otherwise reads one by one.
_session_config_json() {
  local override="${1:-}" fm mode lanes
  fm="$(cmd_follow_mode "$override" 2>/dev/null)"
  mode="${fm%% *}"; lanes="${fm#* }"
  jq -cn \
    --arg distill "$(kit_config_get_root wrap.distill true)" \
    --arg before "$(kit_config_get_root wrap.before "")" \
    --arg after "$(kit_config_get_root wrap.after "")" \
    --arg merge_own_prs "$(kit_config_get_root wrap.merge_own_prs true)" \
    --arg tidy_worktrees "$(kit_config_get_root wrap.tidy_worktrees true)" \
    --arg delete_merged_remote_branches "$(kit_config_get_root wrap.delete_merged_remote_branches true)" \
    --arg carry_stray_lines "$(kit_config_get_root wrap.carry_stray_lines true)" \
    --arg autoland_carry "$(kit_config_get_root wrap.autoland_carry false)" \
    --arg build_candidates "$(kit_config_get_root wrap.build_candidates true)" \
    --arg build_lanes "$(kit_config_get_root wrap.build_lanes tiny)" \
    --arg drain_staged "$(kit_config_get_root wrap.drain_staged false)" \
    --arg follow_mode "$mode" --arg follow_lanes "$lanes" \
    '{wrap:{distill:$distill,before:$before,after:$after,merge_own_prs:$merge_own_prs,
      tidy_worktrees:$tidy_worktrees,delete_merged_remote_branches:$delete_merged_remote_branches,
      carry_stray_lines:$carry_stray_lines,autoland_carry:$autoland_carry,build_candidates:$build_candidates,
      build_lanes:$build_lanes,drain_staged:$drain_staged,follow_mode:$follow_mode,follow_lanes:$follow_lanes}}'
}

# _session_transcript_json <transcript> -- the landing facts a script can read from a session
# transcript and its subagent transcripts, so the lead never mines one: the start epoch (first
# timestamp), every GitHub PR URL, and the main checkout of every repo the session worked in (each
# cwd, each Edit/Write path, each `git -C` or `cd` target). A path that no longer exists walks up to
# its nearest existing parent, so a removed worktree still names its repo.
_session_transcript_json() {
  local t="$1" start prs acted board_ids paths p d main repos_json clean lead_clean skipped bare raw
  local dir slug n branch ref url
  local -a tfiles=("$t")
  for p in "${t%.jsonl}"/subagents/*.jsonl; do [ -f "$p" ] && tfiles+=("$p"); done
  # Parse line by line, so one truncated line (a live self-wrap, a crashed worker) costs only that
  # line; the count of lines that are not a JSON object is reported, never dropped in silence.
  clean="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"; lead_clean="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"
  jq -cR 'select(length > 0) | (fromjson? | select(type == "object")) // {"__bad":true}' "$t" > "$lead_clean" 2>/dev/null
  for p in "${tfiles[@]:1}"; do
    jq -cR 'select(length > 0) | (fromjson? | select(type == "object")) // {"__bad":true}' "$p" 2>/dev/null
  done | cat "$lead_clean" - > "$clean"
  skipped="$(jq -s '[.[] | select(.__bad == true)] | length' "$clean" 2>/dev/null)"
  case "$skipped" in ''|*[!0-9]*) skipped=0 ;; esac
  start="$(jq -r 'select(.timestamp != null) | .timestamp' "$lead_clean" 2>/dev/null | head -n 1 \
    | jq -R 'sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch empty' 2>/dev/null)"
  case "$start" in ''|*[!0-9]*) start=null ;; esac
  prs="$(cat "${tfiles[@]}" 2>/dev/null | grep -Eo 'https://github\.com/[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+/pull/[1-9][0-9]*' \
    | sed -E 's#^https://github\.com/([^/]+)/([^/]+)/pull/([1-9][0-9]*)$#\1/\2\#\3#' | awk '!seen[$0]++' | head -n 50 | _session_lines_json)"
  [ -n "$prs" ] || prs='[]'
  board_ids="$(cat "${tfiles[@]}" 2>/dev/null | grep -Eo '(^|[^A-Za-z0-9_-])[A-Z]{2,}-[0-9]+' \
    | grep -Eo '[A-Z]{2,}-[0-9]+' | awk '!seen[$0]++' | head -n 100 | _session_lines_json)"
  [ -n "$board_ids" ] || board_ids='[]'
  # The PRs this session acted on: a URL in a PR-writing command or its output (gh pr create, merge,
  # ready, close; wrap land, ship, merge), or `gh pr merge|ready|close [<n>] [--repo <owner/name>]`.
  # A merge with no URL and no --repo resolves against the origin of the repo it ran in (its last
  # `cd` target, else the record's cwd), and one with no number against that record's git branch.
  # Every other URL was only mentioned, and a report never credits the session with it.
  raw="$(jq -rn '
      def abs($cwd): gsub("^[\"'"'"']|[\"'"'"']$"; "") | if startswith("/") or startswith("~/") then . elif . == "-" or . == "" or $cwd == "" then "" else $cwd + "/" + . end;
      [inputs | select(.__bad != true) | . as $r | .message.content[]? | select(type == "object")
        | . + {_cwd:($r.cwd // ""), _branch:($r.gitBranch // "")}] as $b
      | [$b[] | select(.type == "tool_use" and .name == "Bash")
          | select((.input.command // "") | test("gh +pr +(create|merge|ready|close)|wrap +(land|ship|merge)"))] as $acts
      | ($acts | map(.id)) as $ids
      | ($acts[] | .input.command),
        ($b[] | select(.type == "tool_result" and (.tool_use_id as $t | $ids | index($t))) | .content | tostring),
        ($acts[] | (.input.command // "") as $c | ._cwd as $cwd | ._branch as $br | select($c | test("gh +pr +(merge|ready|close)"))
          | select($c | test("https://github\\.com/[^ ]+/pull/[0-9]+") | not)
          | ([$c | scan("(?:--repo|-R)[ =]+([A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+)") | .[0]] | first // "") as $repo
          | ([$c | scan("gh +pr +(?:merge|ready|close) +([1-9][0-9]*)") | .[0]] | first // "") as $n
          | ([$c | sub("gh +pr +(?:merge|ready|close)[\\s\\S]*$"; "") | scan("\\bcd\\s+(\"[^\"]+\"|'"'"'[^'"'"']+'"'"'|[^\\s;&|)]+)") | .[0]] | reduce .[] as $t ($cwd; . as $acc | $t | abs($acc))) as $dir
          | if $repo != "" and $n != "" then "https://github.com/\($repo)/pull/\($n)"
            else "\u0001BARE\u001f\($dir)\u001f\($repo)\u001f\($n)\u001f\($br)" end)
    ' "$clean" 2>/dev/null)"
  bare="$(printf '%s\n' "$raw" | grep -a "$(printf '^\001BARE')" | cut -c2-)"
  unknown="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"
  acted="$( { printf '%s\n' "$raw" | grep -av "$(printf '^\001BARE')"
      # \037 (unit separator), not a tab: IFS would fold a run of tabs and shift empty fields.
      # A relative cd target is already joined onto the record cwd; a target that does not
      # land in a git repo with a GitHub origin is UNKNOWN, never credited to another repo.
      while IFS="$(printf '\037')" read -r _ dir slug n branch; do
        [ -n "$dir$slug$n$branch" ] || continue
        if [ -z "$slug" ]; then
          d="$(printf '%s' "$dir" | sed "s#^~/#$HOME/#")"
          case "$d" in (/*) ;; (*) d="" ;; esac
          while [ -n "$d" ] && [ "$d" != "/" ] && [ ! -d "$d" ]; do d="$(dirname "$d")"; done
          main=""
          [ -n "$d" ] && [ "$d" != "/" ] && main="$(_session_main_checkout "$d" 2>/dev/null)"
          [ -n "$main" ] && slug="$(_session_repo_slug "$(git -C "$main" remote get-url origin 2>/dev/null)" 2>/dev/null)"
        fi
        if [ -z "$slug" ]; then
          printf 'gh pr merge %s in %s\n' "${n:-branch ${branch:-?}}" "${dir:-an unknown directory}" >> "$unknown"
          continue
        fi
        if [ -z "$n" ] && [ -n "$branch" ] && [ "$(_gh_state)" = ok ]; then
          n="$(gh pr list --repo "$slug" --head "$branch" --state all --limit 1 --json number --jq '.[0].number // empty' 2>/dev/null)" # merged-ok: names the PR a branch-only merge acted on, read live after; never a deletion proof
        fi
        case "$n" in (''|*[!0-9]*) continue ;; esac
        printf 'https://github.com/%s/pull/%s\n' "$slug" "$n"
      done <<EOF_SESSION_BARE
$bare
EOF_SESSION_BARE
    } | grep -Eo 'https://github\.com/[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+/pull/[1-9][0-9]*' \
    | sed -E 's#^https://github\.com/([^/]+)/([^/]+)/pull/([1-9][0-9]*)$#\1/\2\#\3#' | awk '!seen[$0]++' | _session_lines_json)"
  [ -n "$acted" ] || acted='[]'
  prs="$(jq -cn --argjson a "$acted" --argjson p "$prs" '$a + [$p[] | select(. as $x | $a | index($x) | not)]')"
  paths="$(jq -r '
      def abs($cwd): gsub("^[\"'"'"']|[\"'"'"']$"; "") | if startswith("/") or startswith("~/") then . elif . == "-" or . == "" or $cwd == "" then "" else $cwd + "/" + . end;
      select(.__bad != true) | (.cwd // "") as $cwd |
      (select($cwd != "") | $cwd),
      (.message.content[]? | select(type == "object" and .type == "tool_use") | .input
        | ((.file_path // .notebook_path // empty | abs($cwd)),
           ((.command // "") | [scan("(git\\s+-C|\\bcd)\\s+(\"[^\"]+\"|'"'"'[^'"'"']+'"'"'|[^\\s;&|)]+)") ] | reduce .[] as $m ({acc:$cwd, out:[]}; . as $st | ($m[1] | abs($st.acc)) as $d | if ($m[0] | startswith("cd")) then {acc:$d, out:($st.out + [$d])} else .out += [$d] end) | .out[])))
    ' "$clean" 2>/dev/null | tr -d "\"'" | sed "s#^~/#$HOME/#" | grep '^/' | awk '!seen[$0]++')"
  unresolved="$(_session_lines_json < "$unknown")"; [ -n "$unresolved" ] || unresolved='[]'
  rm -f "$clean" "$lead_clean" "$unknown"
  repos_json="$(while IFS= read -r p; do
      [ -n "$p" ] || continue
      d="$p"
      while [ -n "$d" ] && [ "$d" != "/" ] && [ ! -d "$d" ]; do d="$(dirname "$d")"; done
      [ -d "$d" ] && [ "$d" != "/" ] && [ "$d" != "$HOME" ] || continue
      main="$(_session_main_checkout "$d" 2>/dev/null)" || continue
      # Only a checkout owned by the current user; a repo owned by another user is never gathered from transcript text.
      [ -n "$main" ] && [ "$main" != "$HOME" ] && [ -O "$main" ] && printf '%s\n' "$main"
    done <<EOF_SESSION_TPATHS | awk '!seen[$0]++' | _session_lines_json
$paths
EOF_SESSION_TPATHS
)"
  [ -n "$repos_json" ] || repos_json='[]'
  jq -cn --arg path "$t" --argjson start "$start" --argjson prs "$prs" --argjson repos "$repos_json" \
    --argjson subagents "$(( ${#tfiles[@]} - 1 ))" --argjson acted "$acted" --argjson skipped "$skipped" \
    --argjson unresolved "$unresolved" --argjson board_ids "$board_ids" \
    '{path:$path,started_at_epoch:$start,subagent_transcripts:$subagents,skipped_lines:$skipped,prs:$prs,acted_prs:$acted,unresolved_merges:$unresolved,board_ids:$board_ids,repos:$repos}'
}

# _session_pr_refs <word>... -- every PR ref as `owner/name#n`, one per line, deduplicated.
# Accepts `owner/name#n` and `https://github.com/owner/name/pull/n`, comma or space separated.
# A ref that matches neither shape is an error: it never reaches the GraphQL query text.
_session_pr_refs() {
  local word ref owner name n
  for word in "$@"; do
    while IFS= read -r ref; do
      [ -n "$ref" ] || continue
      case "$ref" in
        https://github.com/*/pull/*) ref="${ref#https://github.com/}"; n="${ref##*/pull/}"; n="${n%%[/?#]*}"; ref="${ref%%/pull/*}#$n" ;;
      esac
      owner="${ref%%/*}"; name="${ref#*/}"; name="${name%%#*}"; n="${ref##*#}"
      if ! printf '%s' "$ref" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+#[1-9][0-9]*$'; then
        echo "wrap.sh session --prs: '$ref' is not owner/name#n" >&2; return 64
      fi
      printf '%s/%s#%s\n' "$owner" "$name" "$n"
    done <<EOF_SESSION_PRREFS
$(printf '%s\n' "$word" | awk '{ gsub(/[, \t]+/, "\n"); print }')
EOF_SESSION_PRREFS
  done | awk '!seen[$0]++'
}

# _session_named_prs_json <refs-lines> -- every named PR read live in ONE batched GraphQL call,
# so the report never states a PR state cached in a transcript. A ref GitHub cannot resolve
# stays a row with its error; no ref is dropped.
_session_named_prs_json() {
  local refs="$1" ghs query out rows now
  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  ghs="$(_gh_state)"
  if [ "$ghs" != "ok" ]; then
    rows="$(printf '%s\n' "$refs" | jq -R --arg e "gh $ghs" 'select(length > 0) | {ref:., error:$e}' | jq -s .)"
    jq -cn --arg state "$ghs" --arg now "$now" --argjson rows "$rows" '{gh_state:$state,read_at:$now,error:"gh \($state)",rows:$rows}'
    return 0
  fi
  # One alias per repo (r<i>) and per PR (p<n>); refs are validated, so the text is safe to inline.
  query="$(printf '%s\n' "$refs" | awk -F'[/#]' 'NF == 3 {
      key = $1 "/" $2
      if (!(key in idx)) { idx[key] = n++; order[idx[key]] = key }
      prs[idx[key]] = prs[idx[key]] sprintf(" p%s: pullRequest(number: %s) { ...F }", $3, $3)
    }
    END {
      printf "query {"
      for (i = 0; i < n; i++) { split(order[i], on, "/"); printf " r%d: repository(owner: \"%s\", name: \"%s\") {%s }", i, on[1], on[2], prs[i] }
      printf " } fragment F on PullRequest { number title url state merged mergedAt mergeCommit { oid statusCheckRollup { state } } headRefName baseRefName isDraft author { login } mergedBy { login } }\n" # merged-ok: a live PR merge state read as a report fact, never a deletion proof
    }')"
  # gh exits non-zero on a partial GraphQL error but still prints the data, so stdout is read either way.
  out="$(gh api graphql -f query="$query" 2>/dev/null)"
  printf '%s' "$out" | jq -e 'type == "object"' >/dev/null 2>&1 || out='{}'
  rows="$(printf '%s\n' "$refs" | awk -F'[/#]' 'NF == 3 {
      key = $1 "/" $2
      if (!(key in idx)) idx[key] = n++
      printf "%s\tr%d\tp%s\n", $0, idx[key], $3
    }' | jq -R --argjson doc "$out" '
      split("\t") as [$ref, $r, $p]
      | ($doc.data[$r][$p] // null) as $pr
      | if $pr == null then
          {ref:$ref, error:(
            ([$doc.errors[]? | (.path // []) as $ep | select($ep[0] == $r and (($ep | length) == 1 or $ep[1] == $p)) | .message] | first)
            // ([$doc.errors[]? | select((.path // []) | length == 0) | .message] | first)
            // (if ($doc.data // null) == null then ($doc.errors[0].message // $doc.message // "graphql read failed") else "not found" end))}
        else
          {ref:$ref, number:$pr.number, title:$pr.title, url:$pr.url, state:$pr.state, merged:$pr.merged,
           merged_at:$pr.mergedAt, merge_sha:($pr.mergeCommit.oid // null), # merged-ok: a live PR merge state read as a report fact, never a deletion proof
           merge_checks:($pr.mergeCommit.statusCheckRollup.state // null), head_branch:$pr.headRefName,
           base_branch:$pr.baseRefName, draft:$pr.isDraft, author:($pr.author.login // null), merged_by:($pr.mergedBy.login // null), error:null}
        end' | jq -s .)"
  [ -n "$rows" ] || rows='[]'
  jq -cn --arg now "$now" --argjson rows "$rows" '{gh_state:"ok",read_at:$now,error:null,rows:$rows}'
}

# _session_unsafe_local_config <repo> -- prints any program-valued repo git config keys
# (local and worktree scopes: filter.*, diff.*.textconv/command, diff.external, core.sshCommand,
# core.pager, pager.*, credential helpers, gpg.*) one per line and returns 0 when found or when
# config cannot be read (fail closed). Used to skip untrusted transcript-derived repos before
# `git status`, `git log`, or sweep runs.
_session_unsafe_local_config() {
  local repo="$1" names hits
  names="$(git -C "$repo" config --includes --show-scope --name-only --list 2>/dev/null)" || {
    printf '%s\n' "unreadable-local-config"
    return 0
  }
  names="$(printf '%s\n' "$names" | awk -F'\t' '$1 == "local" || $1 == "worktree" { print $2 }')"
  hits="$(printf '%s\n' "$names" \
    | grep -iE '^(filter\.|diff\.[^.]+\.(textconv|command)$|diff\.external$|core\.sshcommand$|core\.pager$|pager\.|credential(\..+)?\.helper$|gpg\.)' \
    | awk '!seen[$0]++')"
  [ -n "$hits" ] || return 1
  printf '%s\n' "$hits"
  return 0
}

# _session_summary_text <json> -- the compact view of one wrap-session/1 document: every field
# commands/wrap.md reads, one fact per line, so the report never re-reads the JSON.
_session_summary_text() {
  local prog
  IFS= read -r -d '' prog <<'EOF_SESSION_SUMMARY_JQ' || true
    def v: if . == null then "-" else tostring end;
    def sha: if . == null then "-" else .[0:12] end;
    "wrap-session/1 generated_at=\(.generated_at) epoch=\(.generated_at_epoch) repos=\(.summary.repos) open_own_prs=\(.summary.open_own_prs) pending_prs=\(.summary.pending_prs) named_prs=\(.summary.named_prs) foreign_activity_repos=\(.summary.foreign_activity_repos)",
    "config " + (.config | to_entries | map("\(.key)=\(.value | v)") | join(" ")),
    (.transcript // null | select(. != null) |
      "transcript started_at_epoch=\(.started_at_epoch | v) subagent_transcripts=\(.subagent_transcripts) skipped_lines=\(.skipped_lines) repos=\(.repos | join(",") | if . == "" then "-" else . end) prs=\(.prs | length) unresolved_merges=\(.unresolved_merges | length) acted_prs=\(.acted_prs | join(",") | if . == "" then "-" else . end)"),
    "writer_since=\(.since | v)",
    "activity_log configured=\(.activity_log.configured) target=\(.activity_log.resolved | v) writable=\(.activity_log.writable) error=\(.activity_log.error | v)",
    (.named_prs // null | select(. != null) |
      "named_prs read_at=\(.read_at) gh=\(.gh_state) error=\(.error | v)",
      (.rows[] | if .error then "  pr \(.ref) ERROR \(.error)"
        else "  pr \(.ref)\(if .session then " session=\(.session)" else "" end) state=\(.state) merged=\(.merged) merged_at=\(.merged_at | v) merge=\(.merge_sha | sha) merge_checks=\(.merge_checks | v) head=\(.head_branch | v) draft=\(.draft) author=\(.author | v) merged_by=\(.merged_by | v) \"\(.title)\"" end)), # merged-ok: a live PR merge state printed as a report fact, never a deletion proof
    (.repos[] |
      if .is_repo != true then "repo \(.path) NOT A REPO: \(.error | v)"
      elif .skipped_unsafe_config == true then "repo \(.path) SKIPPED (unsafe local config): \((.unsafe_config_keys // []) | join(", "))"
      else
        "repo \(.path) slug=\(.github_slug | v) default=\(.default_branch | v) branch=\(.checkout.branch | v) ahead=\(.checkout.ahead | v) behind=\(.checkout.behind | v) dirty=\(.checkout.dirty_files | length) index_lock=\(.checkout.index_lock.present) fetch=\"\(.fetch_error | v)\"",
        (.writers // null | select(. != null) |
          "  writers foreign_activity=\(.foreign_activity) mark=\(.writer_mark.write | v) mark_error=\(.writer_mark.error | v)",
          (.worktrees[] | select(.foreign_activity) | "    foreign \(.path) branch=\(.branch | v) index_lock=\(.index_lock.present) reflog_newer=\(.reflog.newer_than_since | v)")),
        (.checkout.dirty_files[] | "  dirty \(.)"),
        (.checkout.worktrees[] | "  worktree \(.path) branch=\(.branch // "detached")"),
        (if .board.present then
          "  board file=\(.board.file) wrapper=\(.board.wrapper | v) open_rows=\(.board.rows | length)",
          (.board.rows[] | "    row \(.id) \(.state) \(.title[0:90])")
        else "  board none" end),
        "  handoffs exit=\(.handoffs.exit_code) error=\(.handoffs.error | v)",
        (.handoffs.lines[] | "    \(.)"),
        "  prs gh=\(.pull_requests.gh_state) error=\(.pull_requests.error | v) dispatch_workflows=\((.pull_requests.dispatch_workflows // []) | join(",") | if . == "" then "-" else . end)",
        (.pull_requests.open_own[]? | "    open #\(.number) gate=\"\(.gate)\" draft=\(.isDraft // false) checks=\(.checks.total // 0)/pending \(.checks.pending // 0)/failed \(.checks.failed // 0) head=\(.headRefName | v) \"\(.title // "")\"",
          ((.checks.latest // [])[] | select(((.conclusion // "") | ascii_upcase) as $c | $c != "SUCCESS" and $c != "SKIPPED" and $c != "NEUTRAL") | "      check \(.name) \(.status // "-") \(.conclusion // "pending")")),
        (.pull_requests as $p | $p.merged_recent[]? | . as $m
          | ([$p.deploys[]? | select(.pr == $m.number)][0] // {}) as $d
          | "    merged #\(.number) at=\(.mergedAt | v) merge=\(.merge_sha | sha) deploy=\($d.state // "-") author=\(.author | v) merged_by=\(.merged_by | v) head=\(.headRefName | v) \"\(.title // "")\""), # merged-ok: a live PR merge state printed as a report fact, never a deletion proof
        (.sweep | if .format == "json" then
            (.document.repos[]? |
              "  sweep " + ((.rows // []) | group_by(.verdict) | map("\(.[0].verdict)=\(length)") | join(" ") | if . == "" then "rows=0" else . end) + (if .error then " error=\"\(.error)\"" else "" end),
              ((.rows // [])[] | select(.verdict != "keep") | "    \(.verdict) \(.kind) \(.branch // .path | v) \(.reason)"))
          else "  sweep text-fallback (read-only, no fetch): see --json" end),
        (.planned_writes // null | select(. != null) |
          if ((.merge | length) + (.flip | length) + (.carry | length) + (.clean | length)) == 0 then
            "  plan none"
          else
            (.merge[] | "  plan merge #\(.pr) \(.action)\(if .session_acted == true then " session=acted" elif .session_acted == false then " session=other" else "" end) head=\(.head | v) \"\(.title // "")\""),
            (.flip[] | "  plan flip \(.id) \(.action) state=\(.state | v) \"\(.title[0:90])\""),
            (.carry[] | if .kind == "stray_lines" then "  plan carry stray_lines \(.path) \(.action)"
              else "  plan carry stray_commits \(.branch) ahead=\(.count) \(.action)" end),
            (.clean[] | if .kind == "pull" then "  plan clean pull \(.branch) behind=\(.behind) \(.action)"
              else "  plan clean \(.kind) \(.name | v) \(.action) (\(.reason // ""))" end)
          end)
      end)
EOF_SESSION_SUMMARY_JQ
  printf '%s' "$1" | jq -r "$prog" 2>/dev/null
}

# _session_repo_json <repo> -- one repo object. Every child read degrades into a field,
# never into extra stdout, so the final document stays machine-readable.
_session_repo_json() {
  local input="$1" repo def board checkout handoffs prs sweep origin slug fetch_err
  repo="$(cd "$input" 2>/dev/null && pwd -P)"
  [ -n "$repo" ] || repo="$input"
  if ! _is_repo "$repo"; then
    jq -cn --arg path "$input" '{path:$path,is_repo:false,error:"not a git repo",default_branch:null,
      origin_url:null,github_slug:null,checkout:null,board:null,handoffs:null,pull_requests:null,sweep:null}'
    return 0
  fi

  def="$(_default_branch "$repo" 2>/dev/null)"
  origin="$(_origin_url "$repo")"
  slug="$(_session_repo_slug "$origin" 2>/dev/null)"
  checkout="$(_session_checkout_json "$repo" "$def")"
  board="$(_session_board_json "$repo")" || return 1
  handoffs="$(_session_handoffs_json "$repo")"
  prs="$(_session_prs_json "$repo" "$def")"
  sweep="$(_session_sweep_json "$repo" "$def")"

  fetch_err="$(printf '%s' "$sweep" | jq -r --arg repo "$repo" \
    'if .format == "json" then ([.document.repos[]? | select(.path == $repo) | .error // empty] | first // "") else "" end' 2>/dev/null)"
  if [ -z "$fetch_err" ]; then
    if [ -z "$origin" ]; then
      fetch_err="no origin remote"
    elif [ -n "$def" ] && ! git -C "$repo" rev-parse --verify -q "refs/remotes/origin/$def" >/dev/null 2>&1; then
      fetch_err="origin/$def missing locally; the read-only gather does not fetch"
    else
      fetch_err="fetch not attempted (read-only gather); origin data may be stale"
    fi
  fi

  jq -cn --arg path "$repo" --arg def "$def" --arg origin "$origin" --arg slug "$slug" \
    --arg fetch_err "$fetch_err" \
    --argjson checkout "$checkout" --argjson board "$board" --argjson handoffs "$handoffs" \
    --argjson prs "$prs" --argjson sweep "$sweep" \
    '{path:$path,is_repo:true,error:(if $def=="" then "no default branch resolved" else null end),
      fetch_error:(if $fetch_err=="" then null else $fetch_err end),
      default_branch:(if $def=="" then null else $def end),
      origin_url:(if $origin=="" then null else $origin end),github_slug:(if $slug=="" then null else $slug end),
      checkout:$checkout,board:$board,
      handoffs:$handoffs,pull_requests:$prs,sweep:$sweep}'
}

cmd_session() {
  local json=0 follow="" arg count=0 start end duration tmp repos config activity
  local writers=0 writers_text=0 since_json=null start_epoch writers_out check_mark="" write_mark=""
  local summary=0 mark_dir="" refs="" named='null' repo_out wjson key out transcript="" tjson='null' since_given=0
  local cli_keys="" arg_abs unsafe_keys unsafe_json
  local wusage="usage: wrap.sh session --writers [--since <epoch>] [--check-mark <state>] [--mark <state>] [--self <worktree>]... [--text] <repo>"
  local gusage="usage: wrap.sh session --json|--summary [--transcript <jsonl>] [--prs owner/name#n,...] [--mark-dir <dir> [--since <epoch>] [--self <worktree>]...] [--follow-mode lanes|all] <repo> [<repo>...]"
  local -a repos_args=() selfs=() pr_words=()
  while [ $# -gt 0 ]; do
    arg="$1"
    case "$arg" in
      --json) json=1 ;;
      --summary) summary=1 ;;
      --writers) writers=1 ;;
      --text) writers_text=1 ;;
      --prs) [ $# -ge 2 ] || { echo "$gusage" >&2; return 64; }
        pr_words+=("$2"); shift 2; continue ;;
      --mark-dir) [ $# -ge 2 ] || { echo "$gusage" >&2; return 64; }
        # An empty value (an unset $scratch) would skip step 0's check without a word.
        [ -n "$2" ] || { echo "wrap.sh session --mark-dir: empty path; step 0's writer check needs a scratch directory" >&2; return 64; }
        mark_dir="$2"; shift 2; continue ;;
      --transcript) [ $# -ge 2 ] || { echo "$gusage" >&2; return 64; }
        transcript="$2"; shift 2; continue ;;
      --since) [ $# -ge 2 ] || { echo "$wusage" >&2; return 64; }
        case "$2" in ''|*[!0-9]*) echo "wrap.sh session --since: epoch must be a whole number" >&2; return 64 ;; esac
        since_json="$2"; since_given=1; shift 2; continue ;;
      --self) [ $# -ge 2 ] || { echo "$wusage" >&2; return 64; }
        selfs+=("$2"); shift 2; continue ;;
      --mark) [ $# -ge 2 ] || { echo "$wusage" >&2; return 64; }
        write_mark="$2"; shift 2; continue ;;
      --check-mark) [ $# -ge 2 ] || { echo "$wusage" >&2; return 64; }
        check_mark="$2"; shift 2; continue ;;
      --follow-mode) [ $# -ge 2 ] || { echo "$gusage" >&2; return 64; }
        case "$2" in lanes|all) ;; *) echo "$gusage" >&2; return 64 ;; esac
        follow="$2"; shift 2; continue ;;
      -*) echo "wrap.sh session: unknown flag '$arg'" >&2; return 64 ;;
      *) _reject_packed session "$arg" || return 64
         repos_args+=("$arg") ;;
    esac
    shift
  done
  count="${#repos_args[@]}"

  if [ "$writers" = 1 ]; then
    [ "$count" -eq 1 ] || { echo "$wusage" >&2; return 64; }
    if [ "${#pr_words[@]}" -gt 0 ] || [ -n "$mark_dir" ] || [ "$summary" = 1 ] || [ -n "$transcript" ]; then
      echo "wrap.sh session --writers: --prs, --mark-dir, --transcript and --summary belong to the gather" >&2; return 64
    fi
    if [ "$since_json" = "null" ]; then
      case "${WRAP_SESSION_START:-}" in ''|*[!0-9]*) ;; *) since_json="$WRAP_SESSION_START" ;; esac
    fi
    if [ -n "$check_mark" ] && [ -n "$write_mark" ]; then
      echo "wrap.sh session --writers: --mark and --check-mark are separate steps" >&2; return 64
    fi
    if [ "${#selfs[@]}" -eq 0 ]; then
      writers_out="$(_session_writers_json "${repos_args[0]}" "$since_json" "$check_mark" "$write_mark")"
    else
      writers_out="$(_session_writers_json "${repos_args[0]}" "$since_json" "$check_mark" "$write_mark" "${selfs[@]}")"
    fi
    if [ "$writers_text" = 1 ]; then
      _session_writers_text "$writers_out"
    else
      printf '%s\n' "$writers_out"
    fi
    return 0
  fi

  # On the gather, `--text` (the writers text switch) asks for the summary view.
  [ "$writers_text" = 1 ] && summary=1
  if [ "$json" = 1 ] && [ "$summary" = 1 ]; then
    echo "wrap.sh session: --json and --summary are two views of one gather; pick one" >&2; return 64
  fi
  # Remember which repos were explicitly named on the CLI (operator-trusted) before --transcript
  # appends transcript-derived repos, which are gated on unsafe local git config before reading.
  for arg in ${repos_args[@]+"${repos_args[@]}"}; do cli_keys="$cli_keys"$'\n'"$(_session_abs_path "$arg")"; done
  # --transcript adds the session's own repos, PR URLs and start epoch, read by the script.
  if [ -n "$transcript" ]; then
    [ -f "$transcript" ] || { echo "wrap.sh session --transcript: '$transcript' is not a file" >&2; return 64; }
    # Repos named by transcript text get read-only git with no repo-configured program: env config
    # outranks every repo config file, so a planted core.fsmonitor, hooksPath or log.showSignature never runs.
    export GIT_CONFIG_COUNT=3 GIT_CONFIG_KEY_0=core.fsmonitor GIT_CONFIG_VALUE_0=false \
      GIT_CONFIG_KEY_1=core.hooksPath GIT_CONFIG_VALUE_1=/dev/null \
      GIT_CONFIG_KEY_2=log.showSignature GIT_CONFIG_VALUE_2=false
    tjson="$(_session_transcript_json "$transcript")"
    [ -n "$tjson" ] || tjson='null'
    # A repo named on the command line is not gathered twice: compare symlink-free paths.
    key="$cli_keys"
    while IFS= read -r arg; do
      [ -n "$arg" ] || continue
      case "$key"$'\n' in *$'\n'"$arg"$'\n'*) ;; *) repos_args+=("$arg"); key="$key"$'\n'"$arg" ;; esac
    done <<EOF_SESSION_TREPOS
$(printf '%s' "$tjson" | jq -r '.repos[]?' 2>/dev/null)
EOF_SESSION_TREPOS
    pr_words+=("$(printf '%s' "$tjson" | jq -r '.prs | join(",")' 2>/dev/null)")
    if [ "$since_given" = 0 ]; then
      arg="$(printf '%s' "$tjson" | jq -r '.started_at_epoch // empty' 2>/dev/null)"
      case "$arg" in ''|*[!0-9]*) ;; *) since_json="$arg" ;; esac
    fi
    count="${#repos_args[@]}"
  fi
  { [ "$json" = 1 ] || [ "$summary" = 1 ]; } && [ "$count" -ge 1 ] || { echo "$gusage" >&2; return 64; }
  if [ -n "$write_mark" ] || [ -n "$check_mark" ]; then
    echo "wrap.sh session: --mark and --check-mark belong to --writers; the gather takes --mark-dir" >&2; return 64
  fi
  if [ "${#pr_words[@]}" -gt 0 ]; then
    refs="$(_session_pr_refs "${pr_words[@]}")" || return 64
  fi
  if [ -n "$mark_dir" ]; then
    # Mark files are scratch state: never $HOME itself and never inside a git work tree, where
    # they would show as dirty files and step 3 could commit them. Judge the nearest existing
    # ancestor, before anything is created.
    key="$mark_dir"
    while [ -n "$key" ] && [ "$key" != "/" ] && [ ! -d "$key" ]; do key="$(dirname "$key")"; done
    if [ "$(_session_abs_path "$mark_dir")" = "$(_session_abs_path "$HOME")" ] \
       || [ "$(git -C "$key" rev-parse --is-inside-work-tree 2>/dev/null)" = true ]; then
      echo "wrap.sh session --mark-dir: '$mark_dir' is \$HOME or inside a git work tree; use a scratch directory" >&2; return 64
    fi
    mkdir -p "$mark_dir" 2>/dev/null && [ -d "$mark_dir" ] && [ -w "$mark_dir" ] \
      || { echo "wrap.sh session --mark-dir: '$mark_dir' is not a writable directory" >&2; return 64; }
    mark_dir="$(cd "$mark_dir" && pwd -P)"
    if [ "$since_json" = "null" ]; then
      case "${WRAP_SESSION_START:-}" in ''|*[!0-9]*) ;; *) since_json="$WRAP_SESSION_START" ;; esac
    fi
  fi

  start_epoch="$(date +%s)"; start=$(( start_epoch * 1000 ))
  tmp="$(mktemp "${TMPDIR:-/tmp}/kit.XXXXXX")"
  _session_open_states >/dev/null || { rm -f "$tmp"; return 1; }
  for arg in "${repos_args[@]}"; do
    # A repo discovered only from transcript text is skipped before git status, sweep or writers
    # run if its local git config sets program-valued keys (filters, diff drivers, ssh, pager, creds).
    arg_abs="$(_session_abs_path "$arg")"
    case "$cli_keys"$'\n' in
      *$'\n'"$arg_abs"$'\n'*) ;;
      *)
        if _is_repo "$arg_abs"; then
          if unsafe_keys="$(_session_unsafe_local_config "$arg_abs")"; then
            unsafe_json="$(printf '%s\n' "$unsafe_keys" | _session_lines_json)"
            [ -n "$unsafe_json" ] || unsafe_json='[]'
            jq -cn --arg path "$arg_abs" --argjson keys "$unsafe_json" \
              '{path:$path,is_repo:true,skipped_unsafe_config:true,unsafe_config_keys:$keys,
                error:("skipped transcript-derived repo: local git config sets program-valued key(s): " + ($keys | join(", "))),
                fetch_error:null,default_branch:null,origin_url:null,github_slug:null,
                checkout:null,board:null,handoffs:null,pull_requests:null,sweep:null,planned_writes:null}' >> "$tmp"
            continue
          fi
        fi ;;
    esac
    # With --mark-dir, step 0's writer check and mark ride the same call, taken before the
    # repo is read: one mark file per repo, keyed by its slash-free path.
    wjson=""
    if [ -n "$mark_dir" ]; then
      key="$(_session_abs_path "$arg" | sed 's#^/##; s#/#-#g')"
      if [ "${#selfs[@]}" -eq 0 ]; then
        wjson="$(_session_writers_json "$arg" "$since_json" "" "$mark_dir/writers-$key.json")"
      else
        wjson="$(_session_writers_json "$arg" "$since_json" "" "$mark_dir/writers-$key.json" "${selfs[@]}")"
      fi
    fi
    repo_out="$(_session_repo_json "$arg")" || { rm -f "$tmp"; return 1; }
    if [ -n "$wjson" ]; then
      printf '%s' "$repo_out" | jq -c --argjson w "$wjson" '. + {writers:$w}' >> "$tmp"
    else
      printf '%s\n' "$repo_out" >> "$tmp"
    fi
  done
  repos="$(jq -s . "$tmp" 2>/dev/null)"; [ -n "$repos" ] || repos='[]'
  rm -f "$tmp"
  [ -n "$refs" ] && named="$(_session_named_prs_json "$refs")"
  [ -n "$named" ] || named='null'
  if [ "$named" != null ] && [ "$tjson" != null ]; then
    named="$(printf '%s' "$named" | jq -c --argjson t "$tjson" '.rows |= map(.ref as $r
      | . + {session:(if ($t.acted_prs | index($r)) then "acted" elif ($t.prs | index($r)) then "mentioned" else "named" end)})')"
  fi
  config="$(_session_config_json "$follow")"
  activity="$(_session_activity_json)"
  repos="$(printf '%s' "$repos" | jq -c --argjson cfg "$config" --argjson t "$tjson" '
    ($cfg.wrap) as $w |
    map(if .is_repo != true or .skipped_unsafe_config == true then . else
      . as $r |
      ($r.writers.foreign_activity == true) as $foreign |
      . + {planned_writes: {
        merge: [($r.pull_requests.open_own // [])[] | select(.gate == "OK" and (.isDraft != true)) |
          .number as $num |
          {pr:$num, head:.headRefName, title:(.title // ""),
           action:(if $w.merge_own_prs != "true" then "skip_config"
                   elif ($foreign and .headRefName == $r.checkout.branch) then "skip_foreign_head"
                   elif $foreign then "merge_no_pull"
                   else "merge" end),
           session_acted:(if $t == null then null
                          elif ($r.github_slug // "") != "" then ((($t.acted_prs // []) | index("\($r.github_slug)#\($num)")) != null)
                          else null end)}],
        flip: [($r.board.rows // [])[] |
          .id as $bid |
          select($t == null or ((($t.board_ids // []) | index($bid)) != null)) |
          {id:$bid, state:.state, title:.title,
           action:(if $foreign then "skip_foreign" else "flip" end),
           matched_transcript:(if $t == null then null else true end)}],
        carry: (
          [($r.checkout.union_dirty // [])[] |
            {kind:"stray_lines", path:.,
             action:(if $w.carry_stray_lines != "true" then "skip_config"
                     elif $foreign then "skip_foreign" else "carry" end)}] +
          (if $r.checkout.branch != null and $r.checkout.branch == $r.default_branch and (($r.checkout.ahead // 0) > 0) then
            [{kind:"stray_commits", branch:$r.checkout.branch, count:$r.checkout.ahead,
              action:(if $w.carry_stray_lines != "true" then "skip_config"
                      elif $foreign then "skip_foreign" else "carry" end)}]
          else [] end)),
        clean: (
          [($r.sweep.document.repos // [])[]?.rows[]? | select(.verdict == "would_remove") |
            {kind:.kind, name:(.branch // .path), reason:(.reason // ""),
             action:(if (.kind == "worktree" and $w.tidy_worktrees != "true")
                        or (.kind == "origin_branch" and $w.delete_merged_remote_branches != "true")
                     then "skip_config" else "remove" end)}] +
          (if $r.checkout.branch != null and $r.checkout.branch == $r.default_branch and (($r.checkout.behind // 0) > 0) then
            [{kind:"pull", branch:$r.checkout.branch, behind:$r.checkout.behind,
              action:(if $foreign then "pull_blocked" else "pull" end)}]
          else [] end))
      }}
    end)' 2>/dev/null)"
  [ -n "$repos" ] || repos='[]'
  end=$(( $(date +%s) * 1000 )); duration=$(( end - start ))

  out="$(jq -cn --arg started_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --argjson started_epoch "$start_epoch" \
    --argjson duration_ms "$duration" --argjson named "$named" --argjson transcript "$tjson" --argjson since "$since_json" \
    --argjson repos "$repos" --argjson config "$config" --argjson activity "$activity" \
    '{schema:"wrap-session/1",generated_at:$started_at,generated_at_epoch:$started_epoch,duration_ms:$duration_ms,
      config:$config.wrap,activity_log:$activity,transcript:$transcript,since:$since,named_prs:$named,repos:$repos,
      summary:{repos:($repos|length),
        invalid_repos:([$repos[] | select(.is_repo != true)] | length),
        skipped_unsafe_repos:([$repos[] | select(.skipped_unsafe_config == true)] | length),
        open_own_prs:([$repos[].pull_requests.open_own[]?] | length),
        pending_prs:([$repos[].pull_requests.open_own[]? | select((.checks.pending // 0) > 0)] | length),
        named_prs:(($named.rows // []) | length),
        foreign_activity_repos:([$repos[] | select(.writers.foreign_activity == true)] | length),
        sweep_would_remove:([$repos[].sweep.document.summary.would_remove? // 0] | add // 0),
        sweep_rows:([$repos[].sweep.document.repos[]?.rows[]?] | length),
        planned_writes:([$repos[].planned_writes // empty | (.merge + .flip + .carry + .clean) | length] | add // 0)}}')"
  if [ "$summary" = 1 ]; then
    _session_summary_text "$out"
  else
    printf '%s\n' "$out"
  fi
  return 0
}
