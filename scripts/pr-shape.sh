#!/usr/bin/env bash
# pr-shape.sh - check the shape of one pull request. Runs in CI (job pr-shape)
# and by hand.
#
#   PR_TITLE='feat(x): y' PR_BODY='...' BASE_SHA=<sha> HEAD_SHA=<sha> bash scripts/pr-shape.sh
#
# Checks, each with a reason and a fix (rule IDs are in AGENTS.md):
#   1. title      MRG-02   conventional commit subject, 72 characters or less
#   2. proof      VER-02   a behavior path changed, so the PR adds or changes a
#                 VER-03   proof file under docs/verification/ (not README.md)
#                 VER-05   that holds an `Exit:` line, an `Output:` line followed
#                          by a non-empty line, a line that starts `Verdict: RED`
#                          and the words "negative control". Or the body has a
#                          line `no-proof: <reason of 10+ characters>`, for a
#                          change with no behavior effect. A `no-proof:` line
#                          whose reason is shorter fails (VER-05)
#   3. board      PLAN-04  a behavior path changed, so one of: _meta/BACKLOG.md
#                          changes; the body has a line `Closes #<n>` (also
#                          Fixes, Resolves); or the body has a line
#                          `no-board-row: <reason of 10+ characters>`
#   4. dashes              no em dash or en dash in added lines
#   5. shellcheck          severity warning on changed shell scripts
#   6. evidence   VER-04   the body links no file on an evidence branch
#   7. changelog  REL-01   repokit.toml (read at BASE_SHA) lists product_paths;
#                          a PR that changes one adds a tagged entry under
#                          ## [Unreleased] in CHANGELOG.md (`- tag: text`), or
#                          the body has a line `no-changelog: <reason, 10+
#                          characters>`. No product_paths: no check
#   8. mirror     BLD-02   when AGENTS.md or docs/team/TEAM-WORKFLOW.md changes,
#                          both cite the same set of rule IDs
# Behavior path: any changed file that is not documentation. A doc is *.md,
# *.txt, *.markdown, or a file under docs/ with a document or image extension.
# The diff is BASE_SHA...HEAD_SHA. Without shellcheck on PATH that check is
# skipped with a note. Exit 1 on any failure, 2 on bad usage.
set -uo pipefail

title="${PR_TITLE-}"
body="${PR_BODY-}"
if [ -z "${BASE_SHA-}" ] || [ -z "${HEAD_SHA-}" ]; then
    echo "pr-shape: set BASE_SHA and HEAD_SHA (and PR_TITLE, PR_BODY)" >&2
    exit 2
fi

if ! name_status="$(git diff --name-status -M "$BASE_SHA...$HEAD_SHA" 2>&1)"; then
    echo "pr-shape: git diff $BASE_SHA...$HEAD_SHA failed: $name_status" >&2
    exit 2
fi

fails=0
ok() { printf 'ok    %s\n' "$1"; }
note() { printf 'note  %s\n' "$1"; }
fail() { # fail <reason> <fix>
    printf 'FAIL  %s\n      fix: %s\n' "$1" "$2"
    fails=$((fails + 1))
}

# nondoc_paths: stdin paths minus the documentation.
nondoc_paths() {
    awk '$0 ~ /\.(md|txt|markdown)$/ { next }
        $0 ~ /(^|\/)docs\// && $0 ~ /\.(rst|adoc|png|jpe?g|gif|webp|pdf|csv)$/ { next }
        $0 ~ /^docs\// && $0 ~ /\.(html?|svg)$/ { next }
        { print }'
}

# marker_reason <marker> prints the reason of the first `<marker> <reason>`
# body line whose reason is 10+ characters, else nothing.
marker_reason() {
    local line reason
    while IFS= read -r line; do
        line="${line%$'\r'}"
        case "$line" in
        "$1"*)
            reason="${line#"$1"}"
            reason="${reason#"${reason%%[![:space:]]*}"}"
            if [ "${#reason}" -ge 10 ]; then
                printf '%s' "$reason"
                return 0
            fi
            ;;
        esac
    done <<EOF
$body
EOF
    return 0
}

# marker_short <marker> prints "x" and the reason of the first `<marker> <reason>`
# body line whose reason is under 10 characters (a marker that carries no
# reason), so an empty reason still prints something.
marker_short() {
    local line reason
    while IFS= read -r line; do
        line="${line%$'\r'}"
        case "$line" in
        "$1"*)
            reason="${line#"$1"}"
            reason="${reason#"${reason%%[![:space:]]*}"}"
            if [ "${#reason}" -lt 10 ]; then
                printf 'x%s' "$reason"
                return 0
            fi
            ;;
        esac
    done <<EOF
$body
EOF
    return 0
}

# toml_list <key> reads a TOML file on stdin and prints the strings of
# `key = ["a", "b"]`, one per line, across lines until the closing bracket.
toml_list() {
    awk -v key="$1" '
        $0 ~ "^[ \t]*" key "[ \t]*=" { on = 1 }
        on { sub(/[ \t]#.*$/, ""); print }
        on && /\]/ { exit }' | { grep -o '"[^"]*"' || true; } | tr -d '"'
}

behavior=0 board=0 changelog=0 product=0
all_paths="" proof_files="" shell_files=""
product_paths="$(git show "$BASE_SHA:repokit.toml" 2>/dev/null | toml_list product_paths)"
while IFS=$'\t' read -r status p1 p2; do
    [ -n "$status" ] || continue
    path="${p2:-$p1}"
    all_paths="${all_paths}${p1}
${path}
"
    while IFS= read -r pp; do
        [ -n "$pp" ] || continue
        case "$p1" in "$pp"*) product=1 ;; esac
        case "$path" in "$pp"*) product=1 ;; esac
    done <<EOF
$product_paths
EOF
    case "$status" in D*) continue ;; esac
    case "$path" in
    docs/verification/README.md | docs/verification/*/README.md) ;;
    docs/verification/*.md) proof_files="${proof_files}${path}
" ;;
    _meta/BACKLOG.md) board=1 ;;
    CHANGELOG.md) changelog=1 ;;
    esac
    first="$(git show "$HEAD_SHA:$path" 2>/dev/null | sed -n 1p)"
    if printf '%s' "$first" | grep -Eq '^#![[:space:]]*([^ ]*/)?(env +)?(ba)?sh([[:space:]]|$)'; then
        shell_files="${shell_files}${path}
"
    fi
done <<EOF
$name_status
EOF
if [ -n "$(printf '%s' "$all_paths" | nondoc_paths)" ]; then behavior=1; fi

# 1. title (MRG-02)
title_re='^(feat|fix|refactor|docs|test|chore|ci|build|perf)(\([a-z0-9._/-]+\))?: .+'
if [[ "$title" =~ $title_re ]] && [ "${#title}" -le 72 ]; then
    ok "title is a conventional commit subject"
else
    fail "title (MRG-02): \"$title\" is not type(scope): subject with a known type and 72 characters or less (${#title} now)" \
        "rename the PR, for example: gh pr edit <number> --title 'fix(scripts): short subject'"
fi

# 2. proof (VER-02, VER-03). The file is read from HEAD_SHA.
proof_missing() { # proof_missing <path>: one missing part per line, nothing when complete
    local text
    text="$(git show "$HEAD_SHA:$1" 2>/dev/null | tr -d '\r')"
    printf '%s\n' "$text" | grep -Eq '^[[:space:]]*Exit:' ||
        echo 'an "Exit:" line (the real exit code of a command)'
    printf '%s\n' "$text" | awk '
        prev && /[^[:space:]]/ { found = 1 }
        { prev = ($0 ~ /^[[:space:]]*Output:/) }
        END { exit !found }' ||
        echo 'an "Output:" line followed by a non-empty line (the pasted output)'
    printf '%s\n' "$text" | grep -Eq '^[[:space:]]*Verdict: RED' ||
        echo 'a line that starts "Verdict: RED" (the end of the negative control block)'
    printf '%s\n' "$text" | grep -Eiq 'negative control' ||
        echo 'the words "negative control"'
}
noproof_reason="$(marker_reason 'no-proof:')"
noproof_short="$(marker_short 'no-proof:')"
proof_howto="how to write one: docs/verification/README.md"
if [ -n "$noproof_short" ] && [ -z "$noproof_reason" ]; then
    noproof_short="${noproof_short#x}"
    fail "no-proof (VER-05): the reason \"$noproof_short\" has ${#noproof_short} characters and needs 10 or more" \
        "write the real reason on the line: no-proof: <what changed and why it has no behavior effect, 10+ characters>. A change that does have a behavior effect adds docs/verification/<slug>.md instead"
elif [ "$behavior" -eq 0 ]; then
    ok "proof: no behavior path changed"
elif [ -n "$noproof_reason" ]; then
    ok "proof: skipped by the body line no-proof: $noproof_reason"
elif [ -z "$proof_files" ]; then
    fail "proof (VER-02): a behavior path changed and the PR adds or changes no proof file (docs/verification/<slug>.md, not README.md)" \
        "add docs/verification/<slug>.md with Command/Exit/Output/Verdict blocks and a negative control that ends \`Verdict: RED, as expected\`; $proof_howto. A change with no behavior effect puts \`no-proof: <reason, 10+ characters>\` in the PR body"
else
    proof_ok=0
    proof_good=""
    proof_report=""
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        miss="$(proof_missing "$f")"
        if [ -z "$miss" ]; then
            proof_ok=1
            proof_good="$f"
            break
        fi
        proof_report="${proof_report}      $f lacks:
$(printf '%s\n' "$miss" | sed 's/^/        - /')
"
    done <<EOF
$proof_files
EOF
    if [ "$proof_ok" -eq 1 ]; then
        ok "proof: $proof_good has Exit, Output, Verdict: RED and a negative control"
    else
        fail "proof (VER-03): no proof file in this PR holds the blocks CI looks for" \
            "complete one of these files; $proof_howto. Missing:"
        printf '%s' "$proof_report"
    fi
fi

# 3. board link (PLAN-04)
nobrd_reason="$(marker_reason 'no-board-row:')"
closes=0
if grep -Eiq '^(closes|fixes|resolves) #[0-9]+' <<<"$body"; then closes=1; fi
if [ "$behavior" -eq 0 ]; then
    ok "board: no behavior path changed"
elif [ "$board" -eq 1 ]; then
    ok "board: _meta/BACKLOG.md changed"
elif [ "$closes" -eq 1 ]; then
    ok "board: body has a Closes #<n> line"
elif [ -n "$nobrd_reason" ]; then
    ok "board: no-board-row line with a reason"
else
    fail "board (PLAN-04): a behavior path changed, _meta/BACKLOG.md did not, and the body has no issue link" \
        "do one of: change the row in _meta/BACKLOG.md; add a body line Closes #<n> for the issue that holds the work; add a body line no-board-row: <reason, 10+ characters>"
fi

# 4. dashes in added lines (binary files have no added lines in the diff)
em="$(printf '\342\200\224')"
en="$(printf '\342\200\223')"
dashes="$(git diff -U0 --no-color --no-ext-diff "$BASE_SHA...$HEAD_SHA" 2>/dev/null |
    LC_ALL=C awk -v em="$em" -v en="$en" '
        /^diff --git / { hdr = 1; next }
        hdr && /^\+\+\+ / { f = substr($0, 7); hdr = 0; next }
        /^\+/ { if (index($0, em) || index($0, en)) print "      " f ": " substr($0, 2, 80) }')"
if [ -z "$dashes" ]; then
    ok "dashes: none in added lines"
else
    fail "dashes: an em dash or en dash in added lines (the rule is no dashes of either kind)" \
        "replace each with a comma, colon, semicolon, parentheses or a new sentence; lines:"
    printf '%s\n' "$dashes" | sed -n 1,10p
fi

# 5. shellcheck on changed shell scripts, read from HEAD_SHA, not the checkout
if [ -z "$shell_files" ]; then
    ok "shellcheck: no shell script changed"
elif ! command -v shellcheck >/dev/null 2>&1; then
    note "shellcheck: skipped, shellcheck is not installed on this machine"
else
    work="$(mktemp -d "${TMPDIR:-/tmp}/pr-shape.XXXXXX")"
    # --norc: a .shellcheckrc from the PR must not steer shellcheck (for
    # example external-sources to read runner files). Older shellcheck lacks it.
    norc=""
    if shellcheck --help 2>&1 | grep -q -- '--norc'; then norc="--norc"; fi
    findings=""
    count=0
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        count=$((count + 1))
        mkdir -p "$work/$(dirname "$f")"
        git show "$HEAD_SHA:$f" >"$work/$f" 2>/dev/null
        if ! out="$(cd "$work" && shellcheck ${norc:+"$norc"} -S warning -- "$f" 2>&1)"; then
            findings="${findings}${out}
"
        fi
    done <<EOF
$shell_files
EOF
    if [ -z "$findings" ]; then
        ok "shellcheck: $count shell script(s) clean at severity warning"
    else
        fail "shellcheck: findings at severity warning in a changed shell script" \
            "run shellcheck -S warning <file> and fix each finding; findings:"
        printf '%s' "$findings" | sed -n 1,30p | sed 's/^/      /'
    fi
fi

# 6. evidence stays in the PR (VER-04). A link into an evidence branch fails the
# PR: a blob, tree or raw URL on a branch named pr-evidence or evidence/..., or
# on any ref with a pr-<n>/ top folder.
evidence_urls="$(printf '%s\n' "$body" |
    { grep -oE "https?://[^])\"'<> [:space:]]+" || true; } |
    { grep -E '/(blob|tree|raw|blame|commits)/(pr-evidence|evidence/)|/(blob|tree|raw)/[^/]+/pr-[0-9]+/|^https?://raw\.githubusercontent\.com/[^/]+/[^/]+/[^/]+/pr-[0-9]+/' || true; } |
    sort -u)"
if [ -z "$evidence_urls" ]; then
    ok "evidence: the body links no evidence branch"
else
    fail "evidence (VER-04): the body links a file on an evidence branch (pr-evidence, evidence/..., or a pr-<n>/ folder); nothing goes to a side branch" \
        "commit the image under docs/verification/<slug>/ in this PR and link it by the head sha: https://github.com/<owner>/<repo>/blob/$HEAD_SHA/docs/verification/<slug>/<file>.png?raw=true . Links:"
    printf '%s\n' "$evidence_urls" | sed -n 1,10p | sed 's/^/      /'
fi

# 7. product code changes carry a tagged changelog line (REL-01). Product code
# is a path under product_paths in repokit.toml, read at BASE_SHA so a PR cannot
# switch the check off for itself. The tag check reads the new-side line numbers
# of the CHANGELOG.md diff, so only lines this PR adds count.
nochangelog_reason="$(marker_reason 'no-changelog:')"
tag_re='^[-*] [a-z][a-z0-9-]*: '
if [ -z "$product_paths" ]; then
    ok "changelog: repokit.toml lists no product_paths, so the check is off"
elif [ "$product" -eq 0 ]; then
    ok "changelog: no product path changed"
elif [ -n "$nochangelog_reason" ]; then
    ok "changelog: skipped by the body line no-changelog: $nochangelog_reason"
elif [ "$changelog" -eq 0 ]; then
    fail "changelog (REL-01): a product path changed (product_paths in repokit.toml) and CHANGELOG.md did not" \
        "add a line under ## [Unreleased] in CHANGELOG.md that starts with a tag, for example: - app: what changed for a user. Or add a body line no-changelog: <reason, 10+ characters>"
else
    added_nums="$(git diff -U0 --no-color --no-ext-diff "$BASE_SHA...$HEAD_SHA" -- CHANGELOG.md 2>/dev/null |
        awk '/^@@ / { s = $3; sub(/^\+/, "", s); n = split(s, p, ","); first = p[1] + 0; cnt = (n > 1 ? p[2] + 0 : 1); for (i = 0; i < cnt; i++) print first + i }' | tr '\n' ',')"
    entries="$(git show "$HEAD_SHA:CHANGELOG.md" 2>/dev/null |
        awk -v nums="$added_nums" '
            BEGIN { n = split(nums, a, ","); for (i = 1; i <= n; i++) if (a[i] != "") add[a[i]] = 1 }
            /^## / { unrel = ($0 ~ /^## \[Unreleased\]/); next }
            unrel && (NR in add) && /^[-*] / { print NR "\t" $0 }')"
    untagged="$(printf '%s\n' "$entries" | awk -F'\t' -v re="$tag_re" 'NF >= 2 && $2 !~ re { print "      line " $1 ": " substr($2, 1, 80) }')"
    if [ -z "$entries" ]; then
        fail "changelog (REL-01): CHANGELOG.md changed but adds no entry under ## [Unreleased]" \
            "add a line under ## [Unreleased] that starts with a tag, for example: - app: what changed for a user"
    elif [ -z "$untagged" ]; then
        ok "changelog: CHANGELOG.md adds tagged Unreleased entries"
    else
        fail "changelog (REL-01): an entry added under ## [Unreleased] does not start with a tag" \
            "start each added entry with a lowercase tag and a colon, for example: - app: ...; lines:"
        printf '%s\n' "$untagged" | sed -n 1,10p
    fi
fi

# 8. rule mirror (BLD-02): AGENTS.md and docs/team/TEAM-WORKFLOW.md cite the
# same rule IDs. It runs when either file changes in the PR.
touched() { printf '%s' "$all_paths" | grep -Fxq -- "$1"; }
if touched AGENTS.md || touched docs/team/TEAM-WORKFLOW.md; then
    rule_ids() { git show "$HEAD_SHA:$1" 2>/dev/null | { grep -oE '(IDEA|DSN|PLAN|BLD|VER|MRG|CI|REL|OPS)-[0-9]{2}' || true; } | sort -u; }
    if ! git cat-file -e "$HEAD_SHA:AGENTS.md" 2>/dev/null; then
        note "mirror: AGENTS.md is not in this PR's head, so there is nothing to mirror"
    elif ! git cat-file -e "$HEAD_SHA:docs/team/TEAM-WORKFLOW.md" 2>/dev/null; then
        fail "mirror (BLD-02): docs/team/TEAM-WORKFLOW.md does not exist" \
            "add docs/team/TEAM-WORKFLOW.md: the reasons behind each rule, citing the same rule IDs as AGENTS.md"
    else
        only_agents="$(comm -23 <(rule_ids AGENTS.md) <(rule_ids docs/team/TEAM-WORKFLOW.md) | tr '\n' ' ')"
        only_workflow="$(comm -13 <(rule_ids AGENTS.md) <(rule_ids docs/team/TEAM-WORKFLOW.md) | tr '\n' ' ')"
        if [ -z "$only_agents$only_workflow" ]; then
            ok "mirror: AGENTS.md and TEAM-WORKFLOW.md cite the same rule IDs"
        else
            fail "mirror (BLD-02): AGENTS.md and docs/team/TEAM-WORKFLOW.md cite different rule IDs. Only in AGENTS.md: ${only_agents:-none}. Only in TEAM-WORKFLOW.md: ${only_workflow:-none}" \
                "give each ID that is only in AGENTS.md a row in TEAM-WORKFLOW.md (the reason for the rule), and drop or add the ID that is only in TEAM-WORKFLOW.md"
        fi
    fi
else
    ok "mirror: neither AGENTS.md nor TEAM-WORKFLOW.md changed"
fi

echo "pr-shape: $fails failed"
[ "$fails" -eq 0 ]
