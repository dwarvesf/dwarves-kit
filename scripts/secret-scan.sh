#!/usr/bin/env bash
# secret-scan.sh - fail when a tracked file holds a secret value (BLD-06).
#
#   bash scripts/secret-scan.sh
#
# A grep scanner, no download and no network: bash, git and grep. It reads every
# tracked text file of the current checkout (not the git history) for:
#   - a private key block
#   - a cloud, source host, chat, payment or model API token with a known prefix
#   - a quoted value of 16+ characters assigned to a name like password, secret,
#     api_key, access_token or auth_token
#   - a tracked file named .env, *.pem, *.p12, *.pfx, id_rsa or id_ed25519
# It prints the file and line, never the value. Synthetic credential-guard test
# fixtures in tests/ that intentionally exercise secret redaction are excluded
# below by explicit path (reviewed under MRG-06).
# Exit 0 clean, 1 findings, 2 not in a git work tree.
set -uo pipefail
cd "$(git rev-parse --show-toplevel 2>/dev/null)" 2>/dev/null || {
    echo "secret-scan: run it inside a git work tree" >&2
    exit 2
}

# Tracked synthetic test fixtures that assert secret-guard and cleanroom redaction.
EXCLUDE_FIXTURES=(
    ':(exclude)tests/fixtures/harvest-sweep/credential-evidence.txt'
    ':(exclude)tests/test-codex-hooks.sh'
    ':(exclude)tests/gauntlet/cleanroom/persist-check.sh'
    ':(exclude)tests/test-gauntlet-consumer.sh'
)

fails=0
report() { # report <what> <file:line>...
    local what="$1"
    shift
    local hit
    for hit in "$@"; do
        printf 'FAIL  secret-scan (BLD-06): %s at %s\n' "$what" "$hit"
        fails=$((fails + 1))
    done
}

# scan <what> <extra git grep flag or ""> <regex>: report file:line for each hit.
scan() {
    local what="$1" flag="$2" re="$3" hits
    # shellcheck disable=SC2086
    hits="$(git grep -InE $flag -e "$re" -- . "${EXCLUDE_FIXTURES[@]}" 2>/dev/null | cut -d: -f1,2)"
    [ -z "$hits" ] || {
        # shellcheck disable=SC2086
        report "$what" $hits
    }
}

scan "a private key block" "" '-----BEGIN ([A-Z]+ )*PRIVATE KEY-----'
scan "an AWS access key id" "" '(^|[^A-Za-z0-9])(AKIA|ASIA)[0-9A-Z]{16}([^A-Za-z0-9]|$)'
scan "a GitHub token" "" '(^|[^A-Za-z0-9])(gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{22,})'
scan "a Slack token" "" '(^|[^A-Za-z0-9])xox[abprs]-[A-Za-z0-9-]{10,}'
scan "a Google API key" "" '(^|[^A-Za-z0-9])AIza[0-9A-Za-z_-]{35}'
scan "a live payment key" "" '(^|[^A-Za-z0-9])[sr]k_live_[0-9A-Za-z]{16,}'
scan "a model API key" "" '(^|[^A-Za-z0-9])sk-(ant-)?[A-Za-z0-9_-]{32,}'
scan "a quoted secret assignment" "-i" "(password|passwd|secret|api[_-]?key|access[_-]?token|auth[_-]?token)[A-Za-z0-9_]*[[:space:]]*[:=][[:space:]]*[\"'][^\"'\$<{[:space:]]{16,}[\"']"

while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$(basename "$f")" in
    .env | *.pem | *.p12 | *.pfx | id_rsa | id_ed25519)
        report "a file that holds secrets by name" "$f"
        ;;
    esac
done <<EOF
$(git ls-files)
EOF

if [ "$fails" -ne 0 ]; then
    echo "      fix: remove the value, rotate the credential, and read it from the environment or a secret store"
    echo "secret-scan: $fails finding(s)"
    exit 1
fi
echo "secret-scan: $(git ls-files | wc -l | tr -d ' ') tracked files, no secret found"
