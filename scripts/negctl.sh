#!/usr/bin/env bash
# negctl.sh (VER-03) - the negative control in one command: green, break one thing, red, restore, green.
#
#   bash scripts/negctl.sh "<test command>" "<mutate command>"
#   bash scripts/negctl.sh --help
#
# Example:
#   bash scripts/negctl.sh "make test" "sed -i.bak 's/>= 8/>= 0/' src/login.sh"
#
# Steps, all run through bash -c in the repo root:
#   1. refuse when a tracked file has uncommitted changes (the restore uses git)
#   2. run the test: it must exit 0
#   3. run the mutate command: it must change at least one tracked file
#   4. run the test: it must exit non-zero, else the test does not cover the break
#   5. restore: git checkout the changed files, remove the untracked files the
#      mutation created (proved by comparing the untracked list before and after;
#      a file that existed before the mutation is never removed)
#   6. run the test: it must exit 0 again
# A trap restores on any exit, Ctrl-C included. Progress goes to stderr. On
# success stdout holds a proof block (Command, Exit, the last 15 lines of the
# red run, Verdict) in the shape docs/verification/README.md asks for.
#
# The mutation must edit tracked files. A tracked file the mutation adds to
# git cannot be restored by checkout: it is named and left in place.
#
# Exit codes: 0 green, red, green; 1 a step failed; 2 refused (dirty tree,
# not a git work tree); 64 bad usage. bash 3.2 safe.
set -euo pipefail

usage() {
    awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
}

case "${1-}" in
-h | --help)
    usage
    exit 0
    ;;
esac
if [ "$#" -ne 2 ] || [ -z "$1" ] || [ -z "$2" ]; then
    echo "negctl: need exactly two arguments, a test command and a mutate command (see --help)" >&2
    exit 64
fi
test_cmd="$1"
mutate_cmd="$2"

if ! top="$(git rev-parse --show-toplevel 2>/dev/null)" || ! git rev-parse --verify -q HEAD >/dev/null 2>&1; then
    echo "negctl: REFUSED, this is not a git work tree with a commit" >&2
    exit 2
fi
cd "$top"
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    echo "negctl: REFUSED, tracked files have uncommitted changes; commit first, the restore uses git" >&2
    exit 2
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/negctl.XXXXXX")"
out="$work/out"
created="$work/created"
: >"$created"
child=""
mutating=0
created_known=0
restore_failed=0

tracked_changes() { git -c core.quotepath=off diff HEAD --no-renames --name-only; }
untracked_files() { git -c core.quotepath=off ls-files --others --exclude-standard | LC_ALL=C sort; }
show_tail() { tail -n 15 "$out" | sed 's/^/    /' >&2; }

# The test runs as a background job in its own process group, so a signal to
# negctl can stop the whole test tree before the restore starts.
kill_child() {
    [ -n "$child" ] || return 0
    kill -TERM -- "-$child" 2>/dev/null || kill -TERM "$child" 2>/dev/null || true
    wait "$child" 2>/dev/null || true
    child=""
}

run_test() {
    set -m
    (
        trap - INT TERM HUP
        exec bash -c "$test_cmd"
    ) >"$out" 2>&1 </dev/null &
    child=$!
    set +m
    rc=0
    wait "$child" || rc=$?
    child=""
}

on_signal() {
    echo "negctl: interrupted, restoring" >&2
    exit "$1"
}

# Idempotent: a second call finds nothing left to do. Signals are ignored while
# it runs so a second Ctrl-C cannot leave the break in place.
restore() {
    trap '' INT TERM HUP
    kill_child
    local f
    local to_restore=() stuck=()
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        if git cat-file -e "HEAD:$f" 2>/dev/null; then
            to_restore+=("$f")
        else
            stuck+=("$f")
        fi
    done <<EOF
$(tracked_changes)
EOF
    if [ "${#to_restore[@]}" -gt 0 ]; then
        git checkout -q HEAD -- "${to_restore[@]}" || {
            echo "negctl: git checkout failed for: ${to_restore[*]}" >&2
            restore_failed=1
        }
    fi
    if [ "${#stuck[@]}" -gt 0 ]; then
        echo "negctl: not in HEAD, left in place: ${stuck[*]}" >&2
        restore_failed=1
    fi
    if [ "$mutating" -eq 1 ] && [ "$created_known" -eq 0 ]; then
        echo "negctl: stopped while the mutation ran; untracked files it may have created were left alone" >&2
        mutating=0
    fi
    if [ -s "$created" ]; then
        untracked_files >"$work/now"
        LC_ALL=C comm -12 "$created" "$work/now" >"$work/remove"
        while IFS= read -r f; do
            [ -n "$f" ] || continue
            rm -f -- "$f"
        done <"$work/remove"
        : >"$created"
    fi
    trap 'on_signal 130' INT
    trap 'on_signal 143' TERM
    trap 'on_signal 129' HUP
}

cleanup() {
    local status=$?
    restore
    case "$work" in
    */negctl.*) rm -rf "$work" ;;
    esac
    if [ "$status" -eq 0 ] && [ "$restore_failed" -ne 0 ]; then
        status=1
    fi
    exit "$status"
}

die() {
    echo "negctl: $1" >&2
    exit 1
}

trap cleanup EXIT
trap 'on_signal 130' INT
trap 'on_signal 143' TERM
trap 'on_signal 129' HUP

echo "negctl: 1/4 test before the change" >&2
run_test
if [ "$rc" -ne 0 ]; then
    show_tail
    die "the test is not green before the change, nothing was mutated"
fi
if [ -n "$(tracked_changes)" ]; then
    die "the test changed tracked files by itself, so a mutation cannot be told apart; restored"
fi

untracked_files >"$work/before"
mutating=1
mutate_rc=0
(bash -c "$mutate_cmd") >"$work/mutate-out" 2>&1 || mutate_rc=$?
untracked_files >"$work/after"
LC_ALL=C comm -13 "$work/before" "$work/after" >"$created"
created_known=1
if [ "$mutate_rc" -ne 0 ]; then
    tail -n 15 "$work/mutate-out" | sed 's/^/    /' >&2
    die "the mutate command failed with exit $mutate_rc; restored"
fi
changed="$(tracked_changes)"
if [ -z "$changed" ]; then
    die "the mutation changed nothing"
fi
changed_line="$(printf '%s\n' "$changed" | paste -sd, - | sed 's/,/, /g')"

echo "negctl: 2/4 test with the break in place (changed: $changed_line)" >&2
run_test
red_rc="$rc"
if [ "$red_rc" -eq 0 ]; then
    show_tail
    die "the test stayed green with the break in place: the test does not cover it; restored"
fi
tail -n 15 "$out" >"$work/red-tail"

echo "negctl: 3/4 restore" >&2
restore
if [ -n "$(tracked_changes)" ] || [ "$restore_failed" -ne 0 ]; then
    die "the tree is not restored"
fi

echo "negctl: 4/4 test after the restore" >&2
run_test
if [ "$rc" -ne 0 ]; then
    show_tail
    die "the test is not green after the restore"
fi
restore
if [ "$restore_failed" -ne 0 ]; then
    die "the tree is not restored"
fi

echo "Command: $test_cmd"
echo "Exit: $red_rc"
echo "Output:"
cat "$work/red-tail"
echo "Verdict: RED, as expected"
echo
echo "Broke: $mutate_cmd (changed: $changed_line). Restored with git checkout; the tree is clean and the test is green again (exit 0)."
