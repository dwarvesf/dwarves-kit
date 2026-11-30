#!/usr/bin/env bash
# release-notes.sh - print the release notes for one CHANGELOG.md section (REL-02).
#
#   bash scripts/release-notes.sh Unreleased          # the section waiting for a release
#   bash scripts/release-notes.sh 0.3.0 [changelog]   # a version section, optional file path
#
# Every entry starts with a tag and a colon (`- app: what changed`). The notes
# keep every entry except those tagged `dev:` (tooling, CI, docs), keep the
# tag in front of each line, and drop a heading left with no entries. Exit 1
# when the section is missing, an entry has no tag, or nothing is left for a
# reader. A section from before the tags began has untagged entries and is
# refused too. Needs bash and awk only.
set -euo pipefail

usage() { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; }

case "${1-}" in
-h | --help)
    usage
    exit 0
    ;;
"")
    usage >&2
    exit 2
    ;;
esac
[ "$#" -le 2 ] || {
    usage >&2
    exit 2
}

section="$1"
file="${2:-$(dirname "$0")/../CHANGELOG.md}"
[ -f "$file" ] || {
    echo "release-notes: $file not found" >&2
    exit 1
}
case "$section" in
v[0-9]*.[0-9]*.[0-9]*) section="${section#v}" ;;
esac

# Pass 1 prints the section body. Pass 2 refuses an untagged entry and drops dev: entries.
body="$(awk -v want="## [$section]" '
    /^## / || /^\[[^]]+\]: / { if (on) exit; on = (index($0, want) == 1); found = found || on; next }
    on { print }
    END { if (!found) exit 3 }' "$file")" || {
    echo "release-notes: no '## [$section]' section in $file" >&2
    exit 1
}

printf '%s\n' "$body" | awk '
    /^### / { head = $0; next }
    /^[-*] / {
        if ($0 !~ /^[-*] [a-z][a-z0-9-]*: /) bad = 1
        drop = ($0 ~ /^[-*] dev: /)
        if (drop) next
        entries++
        if (head != "") { if (n > 0) out[++n] = ""; out[++n] = head; head = "" }
        out[++n] = $0
        next
    }
    /^[ \t]+[^ \t]/ { if (!drop && entries > 0) out[++n] = $0 }
    END {
        if (bad) exit 4
        if (entries == 0) exit 5
        for (i = 1; i <= n; i++) print out[i]
    }' || {
    code=$?
    case "$code" in
    4) echo "release-notes: an entry in [$section] has no tag (a lowercase word and a colon, for example: - app: ...)" >&2 ;;
    5) echo "release-notes: [$section] has no entry for a reader; only dev: lines or none at all" >&2 ;;
    *) echo "release-notes: failed on [$section]" >&2 ;;
    esac
    exit 1
}
