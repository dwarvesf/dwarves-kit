#!/usr/bin/env bash
# doctor.sh - is this machine ready to work in this repo? (BLD-07)
#
#   bash scripts/doctor.sh          check, print one fix line per failure
#   bash scripts/doctor.sh --fix    also turn the git hooks on (core.hooksPath, exec bit)
#   bash scripts/doctor.sh --help
#
# Checks: git, bash, gh installed; gh signed in; core.hooksPath is .githooks;
# every file in .githooks is executable. Only the hooks can be fixed here: the
# rest needs a tool installed or a sign-in, so the fix line names the command.
# Exit 0 all clear, 1 at least one failure, 2 bad usage.
set -uo pipefail

fix=0
for arg in "$@"; do
    case "$arg" in
    -h | --help)
        sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'
        exit 0
        ;;
    --fix) fix=1 ;;
    *)
        echo "doctor: unknown option $arg" >&2
        exit 2
        ;;
    esac
done

fails=0
ok() { printf 'ok    %s\n' "$1"; }
bad() { # bad <what is wrong> <fix command>
    printf 'FAIL  %s\n      Fix: %s\n' "$1" "$2"
    fails=$((fails + 1))
}

if command -v git >/dev/null 2>&1; then
    ok "git $(git --version | awk '{print $3}')"
else
    bad "git is not installed" "install git (macOS: xcode-select --install; Debian: sudo apt install git)"
fi

ok "bash ${BASH_VERSION%%(*}"

if command -v gh >/dev/null 2>&1; then
    ok "gh $(gh --version | awk 'NR==1 {print $3}')"
    if gh auth status >/dev/null 2>&1; then
        ok "gh is signed in"
    else
        bad "gh is not signed in" "gh auth login"
    fi
else
    bad "gh is not installed" "install the GitHub CLI (macOS: brew install gh; other systems: https://cli.github.com)"
fi

if ! command -v git >/dev/null 2>&1 || ! root="$(git rev-parse --show-toplevel 2>/dev/null)"; then
    bad "this folder is not inside a git repo, so the hooks cannot be checked" "cd into the repo, then run this again"
elif [ ! -d "$root/.githooks" ]; then
    bad "$root/.githooks does not exist, so there are no git hooks (BLD-07)" "repokit init, or copy .githooks/ from the Repokit harness"
else
    path="$(git -C "$root" config --get core.hooksPath 2>/dev/null || true)"
    if [ "$path" != ".githooks" ] && [ "$fix" -eq 1 ]; then
        git -C "$root" config core.hooksPath .githooks && path=".githooks"
    fi
    if [ "$path" = ".githooks" ]; then
        ok "core.hooksPath is .githooks"
    else
        bad "core.hooksPath is '${path:-unset}', not .githooks, so git runs no hooks here (BLD-07)" "bash scripts/doctor.sh --fix   (or: git config core.hooksPath .githooks)"
    fi
    for hook in "$root"/.githooks/*; do
        [ -f "$hook" ] || continue
        if [ ! -x "$hook" ] && [ "$fix" -eq 1 ]; then chmod +x "$hook"; fi
        if [ -x "$hook" ]; then
            ok "hook $(basename "$hook") is executable"
        else
            bad "hook $(basename "$hook") is not executable, so git skips it (BLD-07)" "bash scripts/doctor.sh --fix   (or: chmod +x .githooks/$(basename "$hook"))"
        fi
    done
fi

if [ "$fails" -ne 0 ]; then
    echo "doctor: $fails failed"
    exit 1
fi
echo "doctor: all clear"
