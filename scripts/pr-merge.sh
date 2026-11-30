#!/usr/bin/env bash
# pr-merge.sh - the merge guard (MRG-03, MRG-04, MRG-06). Squash-merge a PR only when it is safe.
#
#   bash scripts/pr-merge.sh <number>            check, then merge and delete the branch
#   bash scripts/pr-merge.sh --wait <number>     wait for pending checks, then check and merge
#   bash scripts/pr-merge.sh --dry-run <number>  print the verdict, merge nothing
#   bash scripts/pr-merge.sh --help
#
# Refuses a draft, zero registered checks, a failing or pending check, and a merge
# conflict. --wait polls the PR's check rollup until a check has registered, none is
# pending and GitHub has computed mergeability, then judges as usual; --timeout <seconds>
# (default 900) bounds the wait: on a timeout it exits 1 and names the checks still
# pending. PR_MERGE_POLL_SECS sets the poll interval (default 15).
# It also refuses (MRG-06) a PR that changes scripts/, .github/, .githooks/ or
# .claude/ unless another maintainer (not the PR author) has submitted a latest
# APPROVED review on the exact PR head commit.
# And it refuses (MRG-04) a PR that changes a path in door_paths of repokit.toml
# (read from the PR's base branch, so the PR cannot edit its own door) unless
# the body has a line `One-way door: <door>. Second yes: #<login>` and <login>,
# who is not the author, approved the PR (latest review is an approval).
# The merge is pinned to the head that was judged, so a push after the check
# makes GitHub refuse it.
# Needs gh and jq. Exit 0 merged (or dry run clean), 1 refused, 2 bad usage.
set -euo pipefail

dry=0
wait=0
timeout=900
timeout_set=0
number=""
while [ $# -gt 0 ]; do
    arg="$1"
    shift
    case "$arg" in
    -h | --help)
        sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'
        exit 0
        ;;
    --dry-run) dry=1 ;;
    --wait) wait=1 ;;
    --allow-harness-change | --allow-harness-change=*)
        echo "pr-merge: --allow-harness-change is not accepted; MRG-06 requires a recorded approving review on the head commit from a second maintainer" >&2
        exit 2
        ;;
    --timeout | --timeout=*)
        if [ "$arg" = "--timeout" ]; then
            [ $# -gt 0 ] || {
                echo "pr-merge: --timeout needs a number of seconds" >&2
                exit 2
            }
            val="$1"
            shift
        else
            val="${arg#--timeout=}"
        fi
        case "$val" in
        '' | *[!0-9]*)
            echo "pr-merge: --timeout needs a whole number of seconds, got \"$val\"" >&2
            exit 2
            ;;
        esac
        timeout="$val"
        timeout_set=1
        ;;
    -*)
        echo "pr-merge: unknown option $arg" >&2
        exit 2
        ;;
    *) number="$arg" ;;
    esac
done
case "$number" in
'' | *[!0-9]*)
    echo "pr-merge: give a PR number: bash scripts/pr-merge.sh <number>" >&2
    exit 2
    ;;
esac
if [ "$timeout_set" -eq 1 ] && [ "$wait" -eq 0 ]; then
    echo "pr-merge: --timeout needs --wait" >&2
    exit 2
fi

view() { gh pr view "$number" --json "$1" --jq "$2"; }

# toml_list <key> reads a TOML file on stdin and prints the strings of
# `key = ["a", "b"]`, one per line, across lines until the closing bracket.
toml_list() {
    awk -v key="$1" '
        $0 ~ "^[ \t]*" key "[ \t]*=" { on = 1 }
        on { sub(/[ \t]#.*$/, ""); print }
        on && /\]/ { exit }' | { grep -o '"[^"]*"' || true; } | tr -d '"'
}

# A check run that has not concluded, or a status that is pending, is pending.
# An empty rollup is pending too: right after a PR opens no check has registered
# yet, and the harness always installs the pr-shape job.
# shellcheck disable=SC2016
pending_expr='if ((.statusCheckRollup // []) | length) == 0 then "(no check has registered yet)" else [.statusCheckRollup[]? | select(((.conclusion // "") == "") and (((.state // "") == "") or .state == "PENDING" or .state == "EXPECTED")) | (.name // .context)] | join(", ") end'

# --wait: poll until no check is pending and mergeability is computed. A draft
# is refused at once, so it is not waited on.
if [ "$wait" -eq 1 ] && [ "$(view isDraft .isDraft)" != "true" ]; then
    interval="${PR_MERGE_POLL_SECS:-15}"
    start=$SECONDS
    while :; do
        pending="$(view statusCheckRollup "$pending_expr")"
        if [ -z "$pending" ] && [ "$(view mergeable .mergeable)" = "UNKNOWN" ]; then
            pending="(GitHub has not computed mergeability yet)"
        fi
        [ -n "$pending" ] || break
        if [ $((SECONDS - start)) -ge "$timeout" ]; then
            echo "pr-merge: timed out after ${timeout}s waiting on PR #$number, still pending: $pending" >&2
            echo "pr-merge: fix: gh pr checks $number shows the state; a run stuck in the queue needs a rerun (gh run rerun <id>), then run this again" >&2
            exit 1
        fi
        echo "pr-merge: waiting on PR #$number ($((SECONDS - start))s of ${timeout}s), pending: $pending" >&2
        sleep "$interval"
    done
fi

draft="$(view isDraft .isDraft)"
head="$(view headRefOid .headRefOid)"
mergeable="$(view mergeable .mergeable)"
check_count="$(view statusCheckRollup '(.statusCheckRollup // []) | length')"
# A check is good when it concluded SUCCESS, SKIPPED or NEUTRAL. A check run
# still in progress has an empty conclusion, so it counts as not good.
not_green="$(view statusCheckRollup '[.statusCheckRollup[]? | select((.conclusion // .state // "") as $c | ($c != "SUCCESS" and $c != "SKIPPED" and $c != "NEUTRAL")) | (.name // .context)] | join(", ")')"

# The changed files come from the REST API, all pages, with the old name of a
# renamed file, so a script moved out of scripts/ still counts. A list that
# cannot be read in full counts as a hit, because the part that was not read
# could hold a harness path or a door.
harness_hits=""
door_candidates=""
listed=0
if changed="$(gh api "repos/{owner}/{repo}/pulls/$number/files" --paginate --jq '.[] | "F " + .filename, (if .previous_filename then "P " + .previous_filename else empty end)')"; then
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        path="${line#? }"
        [ "${line%% *}" = "F" ] && listed=$((listed + 1))
        door_candidates="${door_candidates}${path}
"
        case "$path" in
        scripts/* | .github/* | .githooks/* | .claude/*) harness_hits="${harness_hits}${harness_hits:+, }$path" ;;
        esac
    done <<EOF
$changed
EOF
    changed_total="$(view changedFiles '.changedFiles // empty')"
    if [ -n "$changed_total" ] && [ "$listed" -lt "$changed_total" ]; then
        harness_hits="${harness_hits}${harness_hits:+, }(only $listed of $changed_total changed files could be read)"
    fi
else
    harness_hits="(the changed files could not be read from the GitHub API)"
fi

# MRG-04: the door paths come from repokit.toml on the base branch. A file that
# is not there means no doors; any other read failure fails closed.
door_hits=""
door_unreadable=""
base="$(view baseRefName '.baseRefName // empty')"
ref=""
[ -z "$base" ] || ref="?ref=$base"
if toml="$(gh api "repos/{owner}/{repo}/contents/repokit.toml$ref" -H 'Accept: application/vnd.github.raw' 2>&1)"; then
    door_paths="$(printf '%s\n' "$toml" | toml_list door_paths)"
else
    case "$toml" in
    *404* | *"Not Found"*) door_paths="" ;;
    *)
        door_paths=""
        door_unreadable=1
        ;;
    esac
fi
if [ -n "$door_paths" ]; then
    while IFS= read -r path; do
        [ -n "$path" ] || continue
        while IFS= read -r door; do
            [ -n "$door" ] || continue
            case "$path" in
            "$door"*) door_hits="${door_hits}${door_hits:+, }$path" ;;
            esac
        done <<EOF
$door_paths
EOF
    done <<EOF
$door_candidates
EOF
fi

refusals=""
refuse() { refusals="${refusals}  refused: $1
"; }
if [ "$draft" = "true" ]; then refuse "the PR is a draft. Fix: gh pr ready $number"; fi
if [ "${check_count:-0}" -eq 0 ]; then
    refuse "no check has registered yet. Fix: run again with --wait"
elif [ -n "$not_green" ]; then
    refuse "checks are red or pending: $not_green. Fix: gh pr checks $number, fix the failure or wait (or run this again with --wait)"
fi
case "$mergeable" in
MERGEABLE) ;;
CONFLICTING) refuse "the PR has a merge conflict. Fix: gh pr update-branch $number, or merge main into the branch and resolve" ;;
*) refuse "GitHub has not computed mergeability yet ($mergeable). Fix: wait a minute and run again, or run with --wait" ;;
esac

# MRG-06: harness edits require a recorded latest APPROVED review on the exact
# head commit from a second maintainer (not the PR author).
if [ -n "$harness_hits" ]; then
    author="$(view author '.author.login')"
    if reviews_raw="$(gh api "repos/{owner}/{repo}/pulls/$number/reviews" --paginate 2>&1)"; then
        # shellcheck disable=SC2016
        head_approvers="$(printf '%s\n' "$reviews_raw" | jq -rs --arg head "$head" --arg author "$author" '
            [ (add // [])[]
              | select(.state == "APPROVED" or .state == "CHANGES_REQUESTED" or .state == "DISMISSED")
            ]
            | group_by(.user.login | ascii_downcase)
            | map(sort_by(.submitted_at) | last)
            | map(select(.state == "APPROVED" and .commit_id == $head and ((.user.login | ascii_downcase) != ($author | ascii_downcase))))
            | map(.user.login)
            | join(" ")
        ')"
        if [ -z "$head_approvers" ]; then
            refuse "MRG-06 the PR changes the harness ($harness_hits) and has no approving review on head commit $head from a second maintainer. Fix: ask another maintainer to review and approve commit $head, then run again"
        fi
    else
        refuse "MRG-06 could not read PR reviews from the GitHub API ($reviews_raw). Fix: gh auth status, then run again"
    fi
fi

if [ -n "$door_unreadable" ]; then
    refuse "MRG-04 repokit.toml could not be read from the base branch, so the door paths are unknown: $toml. Fix: gh auth status, then run again"
elif [ -n "$door_hits" ]; then
    body="$(view body '.body // ""')"
    author="$(view author '.author.login')"
    second=""
    while IFS= read -r line; do
        line="${line%$'\r'}"
        if [[ "$line" =~ ^One-way\ door:\ .+\.\ Second\ yes:\ \#([A-Za-z0-9][A-Za-z0-9-]*)[[:space:]]*$ ]]; then
            second="${BASH_REMATCH[1]}"
            break
        fi
    done <<EOF
$body
EOF
    # The latest decision of each reviewer counts; a comment does not change it.
    # shellcheck disable=SC2016
    approvers="$(view reviews '[(.reviews // []) | map(select(.state == "APPROVED" or .state == "CHANGES_REQUESTED" or .state == "DISMISSED")) | group_by(.author.login)[] | sort_by(.submittedAt) | last | select(.state == "APPROVED") | .author.login] | join(" ")')"
    lower() { printf '%s' "$1" | tr 'A-Z' 'a-z'; }
    door_fix="add one body line: One-way door: <door>. Second yes: #<github-login>, and ask that person to approve the PR"
    if [ -z "$second" ]; then
        refuse "MRG-04 the PR changes a one-way door ($door_hits) and the body has no line \"One-way door: <door>. Second yes: #<login>\". Fix: $door_fix"
    elif [ "$(lower "$second")" = "$(lower "$author")" ]; then
        refuse "MRG-04 the second yes (#$second) is the author of the PR. Fix: a different person says yes: $door_fix"
    else
        found=0
        for who in $approvers; do
            [ "$(lower "$who")" = "$(lower "$second")" ] && found=1
        done
        if [ "$found" -eq 0 ]; then
            refuse "MRG-04 #$second has not approved the PR (door paths changed: $door_hits). Fix: ask #$second to approve it (their latest review must be an approval), then run again"
        fi
    fi
fi

if [ -n "$refusals" ]; then
    printf 'pr-merge: PR #%s is not safe to merge\n%s' "$number" "$refusals" >&2
    exit 1
fi
if [ "$dry" -eq 1 ]; then
    echo "pr-merge: PR #$number would merge (green, not a draft, no conflict)"
    exit 0
fi
gh pr merge "$number" --squash --delete-branch --match-head-commit "$head"
