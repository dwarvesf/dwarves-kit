#!/usr/bin/env bash
# check-owners.sh - fail when a script or workflow has no owner (CI-05).
#
#   bash scripts/check-owners.sh
#
# Every tracked file under scripts/, .githooks/ and .github/workflows/ needs a row in
# docs/team/OWNERS.md: a first cell that holds the path in backticks and an
# owner cell. An owner is an @login or a named agent; an agent owner also names
# a sponsor. A row for a path that no longer exists, and an owner still set to
# the placeholder @TODO, are reported as notes only. Exit 1 lists each offender.
set -euo pipefail
# The tree to check is the git work tree of the current folder, not the folder
# of this script: CI runs the base copy of this script inside the PR head.
cd "$(git rev-parse --show-toplevel 2>/dev/null)" 2>/dev/null || {
    echo "owners: run it inside a git work tree" >&2
    exit 2
}

OWNERS=docs/team/OWNERS.md
if [ ! -f "$OWNERS" ]; then
    echo "owners: $OWNERS is missing" >&2
    exit 1
fi

# One line per table row: path;owner;sponsor. A table row is | path | what | owner | sponsor |.
rows="$(awk -F'|' '
    function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    /^\|/ {
        path = trim($2)
        if (path !~ /^`.*`$/) next
        gsub(/`/, "", path)
        print path ";" trim($4) ";" trim($5)
    }' "$OWNERS")"

failures=""
fail() { failures="${failures}  $1
"; }

count=0
while IFS= read -r file; do
    [ -n "$file" ] || continue
    count=$((count + 1))
    if ! printf '%s\n' "$rows" | awk -F';' '{ print $1 }' | grep -Fxq -- "$file"; then
        fail "no owner row: $file"
    fi
done <<EOF
$(git ls-files scripts .githooks .github/workflows)
EOF

placeholders=0
while IFS=';' read -r path owner sponsor; do
    [ -n "$path" ] || continue
    if [ ! -e "$path" ]; then
        echo "note  row names a missing path: $path"
    fi
    if [ -z "$owner" ]; then
        fail "empty owner: $path"
    elif [ "$owner" = "@TODO" ]; then
        placeholders=$((placeholders + 1))
    elif [ "${owner#@}" = "$owner" ] && [ -z "$sponsor" ]; then
        fail "agent owner '$owner' has no sponsor: $path"
    fi
done <<EOF
$rows
EOF

if [ "$placeholders" -gt 0 ]; then
    echo "note  $placeholders row(s) in $OWNERS still have the placeholder owner @TODO: set a real owner"
fi
if [ -n "$failures" ]; then
    echo "owners: FAIL" >&2
    printf '%s' "$failures" >&2
    exit 1
fi
echo "owners: $count paths, all have a row"
