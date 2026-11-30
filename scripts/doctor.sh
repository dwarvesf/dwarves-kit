#!/usr/bin/env bash
# doctor.sh - is this machine ready to work in this repo? (BLD-07)
#
#   bash scripts/doctor.sh          check, print one fix line per failure
#   bash scripts/doctor.sh --fix    enable repo hooks (preserves any global core.hooksPath)
#   bash scripts/doctor.sh --help
#
# Checks: git, bash, gh installed; gh signed in; repo hooks wired; every file in
# .githooks is executable. When core.hooksPath is unset, --fix sets the repo-local
# value to .githooks. When core.hooksPath is already set to another path (for
# example a global secret-scan dispatcher), --fix leaves it untouched and writes
# chaining shims into .git/hooks/ instead.
# Exit 0 all clear, 1 at least one failure, 2 bad usage.
set -uo pipefail

fix=0
for arg in "$@"; do
    case "$arg" in
    -h | --help)
        sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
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
note() { printf 'note  %s\n' "$1"; }
bad() { # bad <what is wrong> <fix command>
    printf 'FAIL  %s\n      Fix: %s\n' "$1" "$2"
    fails=$((fails + 1))
}

ensure_shim() { # ensure_shim <common_dir> <hook_name>
    local common_dir="$1" name="$2"
    local target="$common_dir/hooks/$name"
    local is_shim=0
    if [ -f "$target" ] && grep -q '# repokit-shim:' "$target" 2>/dev/null; then
        is_shim=1
    fi
    if [ "$fix" -eq 1 ] && { [ ! -e "$target" ] || [ "$is_shim" -eq 1 ]; }; then
        mkdir -p "$common_dir/hooks"
        cat >"$target" <<EOF
#!/usr/bin/env bash
# repokit-shim: chain to this worktree's .githooks/$name
top="\$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
[ -x "\$top/.githooks/$name" ] || exit 0
exec "\$top/.githooks/$name" "\$@"
EOF
        chmod +x "$target"
        is_shim=1
    fi
    if [ "$is_shim" -eq 1 ] && [ -x "$target" ]; then
        ok "hook shim $name installed in $common_dir/hooks"
    elif [ -e "$target" ] && [ "$is_shim" -eq 0 ]; then
        bad "$target exists and is not a repokit shim (BLD-07)" \
            "chain $target to .githooks/$name"
    else
        bad "hook shim $name is missing in $common_dir/hooks (BLD-07)" \
            "bash scripts/doctor.sh --fix"
    fi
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
    if [ -z "$path" ]; then
        if [ "$fix" -eq 1 ]; then
            git -C "$root" config --local core.hooksPath .githooks && path=".githooks"
        fi
        if [ "$path" = ".githooks" ]; then
            ok "core.hooksPath is .githooks"
        else
            bad "core.hooksPath is 'unset', not .githooks, so git runs no hooks here (BLD-07)" "bash scripts/doctor.sh --fix"
        fi
    elif [ "$path" = ".githooks" ]; then
        ok "core.hooksPath is .githooks"
    else
        common_dir="$(git -C "$root" rev-parse --git-common-dir 2>/dev/null)"
        case "$common_dir" in
        /*) ;;
        *) common_dir="$root/$common_dir" ;;
        esac
        ensure_shim "$common_dir" "pre-commit"
        ensure_shim "$common_dir" "pre-push"
        note "core.hooksPath is $path; repo hooks are linked into .git/hooks and run only if that path chains to repo hooks"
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
