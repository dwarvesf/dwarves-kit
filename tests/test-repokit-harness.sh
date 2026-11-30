#!/usr/bin/env bash
# test-repokit-harness.sh - regression tests for repokit harness scripts and hooks.
# Runs strictly inside throwaway clones with sandboxed HOME, XDG_CONFIG_HOME,
# and GIT_CONFIG_GLOBAL; verifies real ~/.gitconfig checksum is untouched.
set -uo pipefail

KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REAL_HOME="$HOME"
REAL_GITCONFIG="$REAL_HOME/.gitconfig"

hash_file() {
    if [ -f "$1" ]; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        echo "ABSENT"
    fi
}

BEFORE_GITCONFIG_HASH="$(hash_file "$REAL_GITCONFIG")"

PASS=0
FAIL=0
ok() {
    PASS=$((PASS + 1))
    echo "ok - $1"
}
no() {
    FAIL=$((FAIL + 1))
    echo "NOT ok - $1"
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/repokit-harness-test.XXXXXX")" || exit 1
trap 'rm -rf "$WORK"' EXIT

# Helper: create a minimal throwaway clone with sandboxed git config and stub gh.
make_sandbox() {
    local name="$1"
    local dir="$WORK/$name"
    mkdir -p "$dir/home/.config" "$dir/bin" "$dir/remote.git" "$dir/repo"
    git init --bare -q -b master "$dir/remote.git"
    (
        export HOME="$dir/home"
        export XDG_CONFIG_HOME="$dir/home/.config"
        export GIT_CONFIG_GLOBAL="$dir/home/.gitconfig"
        export GIT_CONFIG_NOSYSTEM=1
        git -C "$dir/repo" init -q -b master
        git -C "$dir/repo" config user.name "Test Contributor"
        git -C "$dir/repo" config user.email "test@example.com"
        git -C "$dir/repo" remote add origin "$dir/remote.git"
        mkdir -p "$dir/repo/scripts" "$dir/repo/.githooks" "$dir/repo/docs/team"
        cp "$KIT_DIR/scripts/check.sh" "$KIT_DIR/scripts/check-owners.sh" \
           "$KIT_DIR/scripts/secret-scan.sh" "$KIT_DIR/scripts/pr-shape.sh" \
           "$KIT_DIR/scripts/doctor.sh" "$dir/repo/scripts/"
        cp "$KIT_DIR/.githooks/pre-commit" "$KIT_DIR/.githooks/pre-push" "$dir/repo/.githooks/"
        chmod +x "$dir/repo/scripts/"*.sh "$dir/repo/.githooks/"*
        cat >"$dir/repo/docs/team/OWNERS.md" <<'EOF'
# Owners
| Path | What | Owner | Sponsor |
|---|---|---|---|
| `scripts/check.sh` | check | @dwarvesf | |
| `scripts/check-owners.sh` | owners | @dwarvesf | |
| `scripts/secret-scan.sh` | secrets | @dwarvesf | |
| `scripts/pr-shape.sh` | shape | @dwarvesf | |
| `scripts/doctor.sh` | doctor | @dwarvesf | |
| `.githooks/pre-commit` | pre-commit | @dwarvesf | |
| `.githooks/pre-push` | pre-push | @dwarvesf | |
EOF
        git -C "$dir/repo" add -A
        git -C "$dir/repo" commit -q -m "chore: initial harness"
        git -C "$dir/repo" update-ref refs/remotes/origin/master HEAD
    )
    # Default stub gh: signed in, no open PR.
    cat >"$dir/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$1 ${2:-}" in
"--version "*) echo "gh version 2.60.0" ;;
"auth status") exit 0 ;;
"pr view") exit 1 ;;
*) exit 1 ;;
esac
EOF
    chmod +x "$dir/bin/gh"
    printf '%s' "$dir"
}

# -------------------------------------------------------------------------- B1
# B1: First push of a behavior branch with no open PR yet must succeed.
SB1="$(make_sandbox b1)"
(
    export HOME="$SB1/home" XDG_CONFIG_HOME="$SB1/home/.config"
    export GIT_CONFIG_GLOBAL="$SB1/home/.gitconfig" GIT_CONFIG_NOSYSTEM=1
    export PATH="$SB1/bin:$PATH"
    cd "$SB1/repo" || exit 1
    git switch -q -c feat/first-push
    printf 'echo hello\n' > app.sh
    git add app.sh
    git commit -q -m "feat: add app"
    out="$(bash scripts/check.sh 2>&1)"
    rc=$?
    printf '%s\n' "$out" >"$SB1/out.txt"
    exit "$rc"
)
rc_b1=$?
if [ "$rc_b1" -eq 0 ] && grep -q "no open PR yet" "$SB1/out.txt"; then
    ok "B1: check.sh allows first push of behavior branch with no open PR"
else
    no "B1: check.sh refused behavior branch with no open PR (rc=$rc_b1): $(tail -n 3 "$SB1/out.txt" | tr '\n' ' ')"
fi

# -------------------------------------------------------------------------- B2
# B2: Push from master whose last squash subject exceeds 72 chars must succeed.
SB2="$(make_sandbox b2)"
(
    export HOME="$SB2/home" XDG_CONFIG_HOME="$SB2/home/.config"
    export GIT_CONFIG_GLOBAL="$SB2/home/.gitconfig" GIT_CONFIG_NOSYSTEM=1
    export PATH="$SB2/bin:$PATH"
    cd "$SB2/repo" || exit 1
    printf 'release 1\n' > notes.txt
    git add notes.txt
    git commit -q -m "fix(gauntlet): disable detached git maintenance in staging and parity (#1243)"
    git update-ref refs/remotes/origin/master HEAD
    out="$(bash scripts/check.sh 2>&1)"
    rc=$?
    printf '%s\n' "$out" >"$SB2/out.txt"
    exit "$rc"
)
rc_b2=$?
if [ "$rc_b2" -eq 0 ]; then
    ok "B2: check.sh allows push on master with >72-char squash subject"
else
    no "B2: check.sh refused master with >72-char squash subject (rc=$rc_b2): $(tail -n 3 "$SB2/out.txt" | tr '\n' ' ')"
fi

# -------------------------------------------------------------------------- B3
# B3: doctor --fix preserves global core.hooksPath and chains via .git/hooks shims.
SB3="$(make_sandbox b3)"
mkdir -p "$SB3/global-hooks"
cat >"$SB3/global-hooks/pre-commit" <<EOF
#!/usr/bin/env bash
echo "global-hook-ran" >> "$SB3/global-fired.log"
common="\$(git rev-parse --git-common-dir)"
case "\$common" in /*) ;; *) common="\$(git rev-parse --show-toplevel)/\$common" ;; esac
if [ -x "\$common/hooks/pre-commit" ]; then
    exec "\$common/hooks/pre-commit" "\$@"
fi
EOF
chmod +x "$SB3/global-hooks/pre-commit"

(
    export HOME="$SB3/home" XDG_CONFIG_HOME="$SB3/home/.config"
    export GIT_CONFIG_GLOBAL="$SB3/home/.gitconfig" GIT_CONFIG_NOSYSTEM=1
    export PATH="$SB3/bin:$PATH"
    git config --global core.hooksPath "$SB3/global-hooks"
    cd "$SB3/repo" || exit 1
    out="$(bash scripts/doctor.sh --fix 2>&1)"
    rc=$?
    printf '%s\n' "$out" >"$SB3/doctor.out"
    local_hp="$(git config --local --get core.hooksPath 2>/dev/null || true)"
    merged_hp="$(git config --get core.hooksPath 2>/dev/null || true)"
    printf '%s\n' "$local_hp" >"$SB3/local_hp.txt"
    printf '%s\n' "$merged_hp" >"$SB3/merged_hp.txt"
    # Commit on master must fire global hook AND be blocked by chained repo pre-commit.
    printf 'x\n' > master-try.txt
    git add master-try.txt
    git commit -q -m "bad: on master" >/dev/null 2>&1
    echo $? >"$SB3/master_commit_rc.txt"
    git reset -q HEAD master-try.txt
    rm -f master-try.txt
    exit "$rc"
)
rc_b3=$?
local_hp="$(cat "$SB3/local_hp.txt")"
merged_hp="$(cat "$SB3/merged_hp.txt")"
master_rc="$(cat "$SB3/master_commit_rc.txt")"
if [ "$rc_b3" -eq 0 ] && [ -z "$local_hp" ] && [ "$merged_hp" = "$SB3/global-hooks" ] \
    && [ -x "$SB3/repo/.git/hooks/pre-commit" ] && [ -x "$SB3/repo/.git/hooks/pre-push" ] \
    && grep -q "global-hook-ran" "$SB3/global-fired.log" 2>/dev/null \
    && [ "$master_rc" -ne 0 ] \
    && grep -q "chains to repo hooks" "$SB3/doctor.out"; then
    ok "B3: doctor --fix keeps global core.hooksPath, installs shims, and chains hooks"
else
    no "B3: doctor --fix failed global hooksPath preservation (rc=$rc_b3 local='$local_hp' merged='$merged_hp' master_rc='$master_rc')"
fi

# B3b: without a global core.hooksPath, doctor --fix sets repo-local .githooks.
SB3B="$(make_sandbox b3b)"
(
    export HOME="$SB3B/home" XDG_CONFIG_HOME="$SB3B/home/.config"
    export GIT_CONFIG_GLOBAL="$SB3B/home/.gitconfig" GIT_CONFIG_NOSYSTEM=1
    export PATH="$SB3B/bin:$PATH"
    cd "$SB3B/repo" || exit 1
    bash scripts/doctor.sh --fix >"$SB3B/doctor.out" 2>&1
    rc=$?
    git config --local --get core.hooksPath >"$SB3B/local_hp.txt" 2>/dev/null || true
    exit "$rc"
)
rc_b3b=$?
if [ "$rc_b3b" -eq 0 ] && [ "$(cat "$SB3B/local_hp.txt")" = ".githooks" ]; then
    ok "B3b: doctor --fix sets repo-local core.hooksPath=.githooks when unset"
else
    no "B3b: doctor --fix failed when core.hooksPath was unset (rc=$rc_b3b local='$(cat "$SB3B/local_hp.txt")')"
fi

# -------------------------------------------------------------------------- B4 & B6
# Stub gh helper for pr-merge.sh tests.
make_gh_merge_stub() {
    local dir="$1" checks_json="$2" files_json="$3" reviews_json="$4"
    mkdir -p "$dir/bin"
    printf '%s\n' "$checks_json" >"$dir/checks.json"
    printf '%s\n' "$files_json" >"$dir/files.json"
    printf '%s\n' "$reviews_json" >"$dir/reviews.json"
    cat >"$dir/bin/gh" <<EOF
#!/usr/bin/env bash
case "\$1 \${2:-}" in
"pr view")
    field=""
    jq_expr=""
    shift 3
    while [ \$# -gt 0 ]; do
        case "\$1" in
        --json) field="\$2"; shift 2 ;;
        --jq) jq_expr="\$2"; shift 2 ;;
        *) shift ;;
        esac
    done
    case "\$field" in
    isDraft) echo "false" ;;
    headRefOid) echo "deadbeef1234567890" ;;
    mergeable) echo "MERGEABLE" ;;
    baseRefName) echo "master" ;;
    changedFiles) jq 'length' "$dir/files.json" ;;
    author) echo "alice" ;;
    body) echo "" ;;
    statusCheckRollup) jq -r "\$jq_expr" "$dir/checks.json" ;;
    reviews) echo "" ;;
    esac
    ;;
"api repos/{owner}/{repo}/pulls/42/files")
    jq -r '.[] | "F " + .filename' "$dir/files.json"
    ;;
"api repos/{owner}/{repo}/contents/repokit.toml"*)
    echo "404 Not Found" >&2
    exit 1
    ;;
"api repos/{owner}/{repo}/pulls/42/reviews")
    cat "$dir/reviews.json"
    ;;
"pr merge")
    echo "MERGED" >"$dir/merged.flag"
    exit 0
    ;;
*)
    exit 1
    ;;
esac
EOF
    chmod +x "$dir/bin/gh"
}

GREEN_CHECKS='{"statusCheckRollup":[{"name":"pr-shape","conclusion":"SUCCESS"}]}'
EMPTY_CHECKS='{"statusCheckRollup":[]}'
HARNESS_FILES='[{"filename":"scripts/pr-shape.sh"}]'
NORMAL_FILES='[{"filename":"README.md"}]'

# B4a: --allow-harness-change flag must be rejected (no self-attested bypass).
M1="$WORK/m4a"
make_gh_merge_stub "$M1" "$GREEN_CHECKS" "$HARNESS_FILES" '[]'
out_m4a="$(PATH="$M1/bin:$PATH" bash "$KIT_DIR/scripts/pr-merge.sh" --allow-harness-change=deadbeef1234567890 42 2>&1)"
rc_m4a=$?
if [ "$rc_m4a" -ne 0 ] && [ ! -f "$M1/merged.flag" ]; then
    ok "B4a: pr-merge refuses --allow-harness-change self-attested flag"
else
    no "B4a: pr-merge accepted --allow-harness-change (rc=$rc_m4a, out=$out_m4a)"
fi

# B4b: Harness PR with only author's approval or stale commit approval must be refused.
M2="$WORK/m4b"
make_gh_merge_stub "$M2" "$GREEN_CHECKS" "$HARNESS_FILES" \
    '[{"user":{"login":"alice"},"state":"APPROVED","commit_id":"deadbeef1234567890","submitted_at":"2026-12-01T00:00:00Z"},{"user":{"login":"bob"},"state":"APPROVED","commit_id":"oldsha000000000000","submitted_at":"2026-12-01T00:01:00Z"}]'
out_m4b="$(PATH="$M2/bin:$PATH" bash "$KIT_DIR/scripts/pr-merge.sh" 42 2>&1)"
rc_m4b=$?
if [ "$rc_m4b" -eq 1 ] && [ ! -f "$M2/merged.flag" ] && printf '%s' "$out_m4b" | grep -q "MRG-06"; then
    ok "B4b: pr-merge refuses harness PR without non-author head-commit approval"
else
    no "B4b: pr-merge did not refuse unapproved harness PR (rc=$rc_m4b, out=$out_m4b)"
fi

# B4c: Harness PR with non-author latest APPROVED review on exact head commit passes --dry-run.
M3="$WORK/m4c"
make_gh_merge_stub "$M3" "$GREEN_CHECKS" "$HARNESS_FILES" \
    '[{"user":{"login":"bob"},"state":"APPROVED","commit_id":"deadbeef1234567890","submitted_at":"2026-12-01T00:02:00Z"}]'
out_m4c="$(PATH="$M3/bin:$PATH" bash "$KIT_DIR/scripts/pr-merge.sh" --dry-run 42 2>&1)"
rc_m4c=$?
if [ "$rc_m4c" -eq 0 ]; then
    ok "B4c: pr-merge allows harness PR with non-author head-commit approval"
else
    no "B4c: pr-merge refused valid approved harness PR (rc=$rc_m4c, out=$out_m4c)"
fi

# B6: pr-merge without --wait must refuse a PR with zero registered checks.
M6="$WORK/m6"
make_gh_merge_stub "$M6" "$EMPTY_CHECKS" "$NORMAL_FILES" '[]'
out_m6="$(PATH="$M6/bin:$PATH" bash "$KIT_DIR/scripts/pr-merge.sh" 42 2>&1)"
rc_m6=$?
if [ "$rc_m6" -eq 1 ] && [ ! -f "$M6/merged.flag" ] && printf '%s' "$out_m6" | grep -q "no check has registered yet"; then
    ok "B6: pr-merge without --wait refuses PR with zero registered checks"
else
    no "B6: pr-merge treated zero checks as green (rc=$rc_m6, out=$out_m6)"
fi

# -------------------------------------------------------------------------- B5
# B5: No bypass teaching in agent-guard.sh or docs/verification/
# (historical repokit-harness log archived at history/2026-12-01:docs/verification/repokit-harness.md).
b5_ok=1
if grep -q "cannot see a command built from variables" "$KIT_DIR/scripts/agent-guard.sh"; then
    b5_ok=0
fi
if grep -rq "git config --unset core.hooksPath" "$KIT_DIR/docs/verification"; then
    b5_ok=0
fi
if [ "$b5_ok" -eq 1 ]; then
    ok "B5: no bypass teaching in agent-guard.sh or docs/verification/"
else
    no "B5: bypass teaching text still present"
fi

# -------------------------------------------------------------------------- C6
# C6: secret-scan.sh must catch a token appended to tests/test-codex-hooks.sh.
SC="$WORK/c6"
mkdir -p "$SC/repo/scripts" "$SC/repo/tests"
(
    export HOME="$WORK/c6-home" XDG_CONFIG_HOME="$WORK/c6-home/.config"
    export GIT_CONFIG_GLOBAL="$WORK/c6-home/.gitconfig" GIT_CONFIG_NOSYSTEM=1
    mkdir -p "$HOME/.config"
    git -C "$SC/repo" init -q -b master
    git -C "$SC/repo" config user.name "Test"
    git -C "$SC/repo" config user.email "test@example.com"
    cp "$KIT_DIR/scripts/secret-scan.sh" "$SC/repo/scripts/secret-scan.sh"
    cp "$KIT_DIR/tests/test-codex-hooks.sh" "$SC/repo/tests/test-codex-hooks.sh"
    # Build synthetic token by concatenation so this test file itself stays clean.
    tok='ghp''_abcd1234abcd1234abcd1234abcd1234abcd'
    printf '\n# planted leak: %s\n' "$tok" >> "$SC/repo/tests/test-codex-hooks.sh"
    git -C "$SC/repo" add -A
    git -C "$SC/repo" commit -q -m "test: plant leak in codex test"
    cd "$SC/repo" && bash scripts/secret-scan.sh >"$SC/out.txt" 2>&1
)
rc_c6=$?
if [ "$rc_c6" -eq 1 ] && grep -q "tests/test-codex-hooks.sh" "$SC/out.txt"; then
    ok "C6: secret-scan catches a token planted inside tests/test-codex-hooks.sh"
else
    no "C6: secret-scan missed planted token in tests/test-codex-hooks.sh (rc=$rc_c6)"
fi

# -------------------------------------------------------------------------- ~/.gitconfig guard
AFTER_GITCONFIG_HASH="$(hash_file "$REAL_GITCONFIG")"
if [ "$BEFORE_GITCONFIG_HASH" = "$AFTER_GITCONFIG_HASH" ]; then
    ok "real ~/.gitconfig checksum unchanged ($AFTER_GITCONFIG_HASH)"
else
    no "real ~/.gitconfig changed! before=$BEFORE_GITCONFIG_HASH after=$AFTER_GITCONFIG_HASH"
fi

echo ""
echo "Passed: $PASS / $((PASS + FAIL))"
[ "$FAIL" -eq 0 ] || { echo "$FAIL test(s) failed."; exit 1; }
echo "All repokit-harness tests passed."
