#!/usr/bin/env bash
# check.sh - the one local command before a push (VER-01). It runs the checks
# CI runs, so a push does not wait for CI to find them. Needs bash, git and gh.
#
#   bash scripts/check.sh
#
# PR shape reads commits, so commit first. The base is the merge base with
# origin/master (fallback origin/main; CHECK_BASE_REF changes the ref). PR shape
# runs when gh finds an open PR or CHECK_PR_TITLE / CHECK_PR_BODY is set, and
# is skipped when the diff against base is empty or no PR is open yet (CI runs
# it once the PR opens).
# Exit 0 all clear, 1 a check failed, 2 no base ref.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2

if [ -n "${CHECK_BASE_REF:-}" ]; then
    base_ref="$CHECK_BASE_REF"
elif git rev-parse --verify --quiet origin/master >/dev/null 2>&1; then
    base_ref="origin/master"
else
    base_ref="origin/main"
fi
if ! BASE_SHA="$(git merge-base "$base_ref" HEAD 2>/dev/null)"; then
    echo "check: no merge base with $base_ref. Run: git fetch origin master" >&2
    exit 2
fi
HEAD_SHA="$(git rev-parse HEAD)"
export BASE_SHA HEAD_SHA

if [ -n "$(git status --porcelain 2>/dev/null)" ]; then
    echo "note  uncommitted changes are not checked: PR shape reads commits, so commit first"
fi

PR_TITLE="${CHECK_PR_TITLE-}"
PR_BODY="${CHECK_PR_BODY-}"
has_pr_input=0
if [ -n "$PR_TITLE" ] || [ -n "$PR_BODY" ]; then
    has_pr_input=1
elif command -v gh >/dev/null 2>&1; then
    PR_TITLE="$(gh pr view --json title --jq .title 2>/dev/null || true)"
    if [ -n "$PR_TITLE" ]; then
        has_pr_input=1
        PR_BODY="$(gh pr view --json body --jq .body 2>/dev/null || true)"
    fi
fi
if [ "$has_pr_input" -eq 1 ] && [ -z "$PR_TITLE" ]; then
    PR_TITLE="$(git log -1 --format=%s 2>/dev/null || true)"
fi
export PR_TITLE PR_BODY

fails=0
step() { # step <label> <command...>
    local label="$1"
    shift
    echo "== $label"
    if ! "$@"; then
        fails=$((fails + 1))
        echo "== $label: FAILED"
    fi
}

if [ -f scripts/check-owners.sh ]; then step "owners (CI-05)" bash scripts/check-owners.sh; fi
if [ -f scripts/secret-scan.sh ]; then step "secret scan (BLD-06)" bash scripts/secret-scan.sh; fi
if [ -f scripts/pr-shape.sh ]; then
    if [ "$BASE_SHA" = "$HEAD_SHA" ]; then
        echo "note  PR shape: empty diff (HEAD equals $base_ref); skipped"
    elif [ "$has_pr_input" -eq 0 ]; then
        echo "note  PR shape: no open PR yet; CI checks it on the PR"
    else
        step "PR shape (PLAN-04, VER-02 to VER-05, MRG-02, REL-01, BLD-02)" bash scripts/pr-shape.sh
    fi
fi

# Repo-specific fast checks (full dev loop: bash tests/run-all.sh).
if [ -f tests/test-no-personal-paths.sh ]; then step "no personal paths" bash tests/test-no-personal-paths.sh; fi
if [ -f tests/test-meta.sh ]; then step "meta structural integrity" bash tests/test-meta.sh; fi

if [ "$fails" -ne 0 ]; then
    echo "check: $fails failed"
    exit 1
fi
echo "check: all clear"
