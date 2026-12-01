#!/usr/bin/env bash
# test-gauntlet-consumer.sh -- hermetic stub-docker tests for the cleanroom
# consumer persona (tests/gauntlet/cleanroom/run.sh consumer ...), including
# the --prereq variant-image hook, input/tar-safety validation, and byte-identical
# command parity for the existing user and contributor personas.
# Zero real containers started; docker is a stub on PATH.
# Run: bash tests/test-gauntlet-consumer.sh
set -uo pipefail

KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0
FAIL=0
ok()  { PASS=$((PASS+1)); printf '  PASS  %s\n' "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; }
assert_eq() {
  if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got '$2', want '$3')"; fi
}
check() {
  local name="$1"; shift
  if "$@"; then ok "${name}"; else bad "${name}"; fi
}

T="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1
trap 'rm -rf "${T}"' EXIT

mkdir -p "${T}/bin" "${T}/snap" "${T}/consumer-src/src" "${T}/caller"

# Stub docker: logs every invocation's argv, snapshots any -v <host>:/work mount
# before run.sh's EXIT trap removes STAGE, and snapshots any prereq-ctx directory
# passed to `docker build`.
cat > "${T}/bin/docker" <<'STUB_EOF'
#!/usr/bin/env bash
set -euo pipefail
LOG="${STUB_DOCKER_LOG:?}"
SNAP="${STUB_DOCKER_SNAP:?}"

printf '%s\n' "$*" >> "${LOG}"

if [ "${1:-}" = "build" ]; then
  ctx="${*: -1}"
  if [ -d "${ctx}" ] && [ -f "${ctx}/prereq.sh" ]; then
    rm -rf "${SNAP}/prereq-ctx"
    mkdir -p "${SNAP}/prereq-ctx"
    cp -R "${ctx}/." "${SNAP}/prereq-ctx/"
  fi
  exit 0
fi

if [ "${1:-}" = "run" ]; then
  prev=""
  for arg in "$@"; do
    if [ "${prev}" = "-v" ]; then
      host_dir="${arg%%:*}"
      if [ -d "${host_dir}" ]; then
        rm -rf "${SNAP}/work"
        mkdir -p "${SNAP}/work"
        cp -R "${host_dir}/." "${SNAP}/work/"
      fi
    fi
    prev="${arg}"
  done
  exit "${STUB_DOCKER_RUN_RC:-0}"
fi

exit 0
STUB_EOF
chmod +x "${T}/bin/docker"

# Build a realistic consumer git repo and export it via `git archive HEAD`.
cat > "${T}/consumer-src/README.md" <<'EOF'
# sample-consumer

Quickstart: run `pnpm test`.
EOF
cat > "${T}/consumer-src/package.json" <<'EOF'
{"name":"sample-consumer","version":"0.1.0","packageManager":"pnpm@10.0.0"}
EOF
cat > "${T}/consumer-src/src/app.js" <<'EOF'
export const greet = (name) => `hello ${name}`;
EOF
cat > "${T}/consumer-src/.gitignore" <<'EOF'
node_modules/
EOF

git -c init.defaultBranch=main -C "${T}/consumer-src" init -q
git -C "${T}/consumer-src" add -A
GIT_AUTHOR_DATE="2026-01-01T00:00:00Z" GIT_COMMITTER_DATE="2026-01-01T00:00:00Z" \
  git -c user.name="Test Author" -c user.email=test@example.local \
      -c commit.gpgsign=false -c core.hooksPath=/dev/null \
      -c gc.auto=0 -c maintenance.auto=false \
      -C "${T}/consumer-src" commit -qm "chore: consumer fixture seed"
git -C "${T}/consumer-src" archive HEAD > "${T}/caller/consumer.tar"

cat > "${T}/caller/card.md" <<'EOF'
# Consumer seed card

The repository is at `/work/repo`.
Verification command: `bash /work/checks/check-submission.sh /work/repo`
EOF

cat > "${T}/caller/check-submission.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
REPO="${1:?usage: check-submission.sh <repo>}"
[ -f "${REPO}/README.md" ] || { echo "FAIL README.md missing"; exit 1; }
[ -f "${REPO}/src/app.js" ] || { echo "FAIL src/app.js missing"; exit 1; }
[ "$(git -C "${REPO}" rev-list --count HEAD)" -ge 1 ] || { echo "FAIL no commits"; exit 1; }
echo "SUBMISSION: GREEN"
EOF
chmod +x "${T}/caller/check-submission.sh"

cat > "${T}/caller/prereq-switchboard.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
apt-get update && apt-get install -y --no-install-recommends python3 && rm -rf /var/lib/apt/lists/*
corepack enable
EOF

# ---------------------------------------------------------------------------
echo "== 1. consumer persona: stages /work/repo (1 seed commit), CARD.md, checks/ =="
LOG1="${T}/docker-consumer.log"
SNAP1="${T}/snap-consumer"
mkdir -p "${SNAP1}"
: > "${LOG1}"

OUT1="$(
  cd "${T}/caller" && \
  PATH="${T}/bin:${PATH}" \
  STUB_DOCKER_LOG="${LOG1}" \
  STUB_DOCKER_SNAP="${SNAP1}" \
  PROBE_CMD="exit 0" \
  RUN_OUT="out-consumer" \
  bash "${KIT_DIR}/tests/gauntlet/cleanroom/run.sh" consumer \
    --src-tar consumer.tar \
    --card card.md \
    --checker check-submission.sh 2>&1
)"
RC1=$?

assert_eq "consumer exits 0 from external cwd with relative paths" "${RC1}" "0"
check "staged /work/repo exists as git repo" test -d "${SNAP1}/work/repo/.git"
assert_eq "staged /work/repo has exactly 1 seed commit" "$(git -C "${SNAP1}/work/repo" rev-list --count HEAD)" "1"
assert_eq "staged /work/repo default branch is main" "$(git -C "${SNAP1}/work/repo" rev-parse --abbrev-ref HEAD)" "main"
assert_eq "staged /work/repo working tree is clean" "$(git -C "${SNAP1}/work/repo" status --porcelain)" ""
check "staged /work/repo contains archive src/app.js" test -f "${SNAP1}/work/repo/src/app.js"
check "staged /work/repo contains archive package.json" test -f "${SNAP1}/work/repo/package.json"
check "kit.tar.gz is NOT staged in consumer room" test ! -e "${SNAP1}/work/kit.tar.gz"
check "fixture-repo is NOT staged in consumer room" test ! -e "${SNAP1}/work/fixture-repo"
check "CARD.md matches --card byte-for-byte" cmp -s "${T}/caller/card.md" "${SNAP1}/work/CARD.md"
check "checker staged executable at /work/checks/check-submission.sh" test -x "${SNAP1}/work/checks/check-submission.sh"
check "checker matches --checker byte-for-byte" cmp -s "${T}/caller/check-submission.sh" "${SNAP1}/work/checks/check-submission.sh"
check "kit check-lib.sh is NOT leaked into consumer checks/" test ! -e "${SNAP1}/work/checks/check-lib.sh"
assert_eq "without --prereq only base docker build runs" "$(grep -c '^build ' "${LOG1}")" "1"
check "without --prereq docker run uses kit-gauntlet-room" grep -q '^run .* kit-gauntlet-room bash /work/\.probe-cmd\.sh$' "${LOG1}"
check "relative RUN_OUT persisted repo under caller cwd" test -d "${T}/caller/out-consumer/repo/.git"
check "relative RUN_OUT persisted CARD.md under caller cwd" test -f "${T}/caller/out-consumer/CARD.md"
if bash "${T}/caller/out-consumer/checks/check-submission.sh" "${T}/caller/out-consumer/repo" >/dev/null 2>&1; then
  ok "staged checker judges persisted repo GREEN"
else
  bad "staged checker judges persisted repo GREEN"
fi
rm -f "${T}/caller/out-consumer/repo/src/app.js"
if ! bash "${T}/caller/out-consumer/checks/check-submission.sh" "${T}/caller/out-consumer/repo" >/dev/null 2>&1; then
  ok "staged checker judges broken submission RED"
else
  bad "staged checker judges broken submission RED"
fi
if printf '%s' "${OUT1}" | grep -q "repository's own docs"; then
  ok "ready message references repository docs"
else
  bad "ready message references repository docs"
fi

# ---------------------------------------------------------------------------
echo "== 2. consumer --prereq: builds content-hashed variant image once =="
LOG2A="${T}/docker-prereq-a.log"
SNAP2A="${T}/snap-prereq-a"
mkdir -p "${SNAP2A}"
: > "${LOG2A}"

PATH="${T}/bin:${PATH}" \
STUB_DOCKER_LOG="${LOG2A}" \
STUB_DOCKER_SNAP="${SNAP2A}" \
ANTHROPIC_API_KEY="dummy-""probe-key-not-in-build" \
PROBE_CMD="exit 0" \
bash "${KIT_DIR}/tests/gauntlet/cleanroom/run.sh" consumer \
  --src-tar "${T}/caller/consumer.tar" \
  --card "${T}/caller/card.md" \
  --checker "${T}/caller/check-submission.sh" \
  --prereq "${T}/caller/prereq-switchboard.sh" >/dev/null 2>&1
RC2A=$?

assert_eq "consumer with --prereq exits 0" "${RC2A}" "0"
assert_eq "two docker build calls (base + variant)" "$(grep -c '^build ' "${LOG2A}")" "2"
TAG_A="$(awk '/^build / {for (i=1;i<=NF;i++) if ($i=="-t") tag=$(i+1)} END{print tag}' "${LOG2A}")"
if printf '%s' "${TAG_A}" | grep -qE '^kit-gauntlet-room-consumer-[0-9a-f]{12}$'; then
  ok "variant image tag has consumer hash prefix"
else
  bad "variant image tag has consumer hash prefix (got '${TAG_A}')"
fi
check "docker run uses variant image tag as -u node" grep -q "^run --rm -u node .* ${TAG_A} bash /work/\\.probe-cmd\\.sh\$" "${LOG2A}"
if ! grep '^build ' "${LOG2A}" | grep -q 'dummy-probe-key-not-in-build'; then
  ok "variant build receives no ANTHROPIC_API_KEY"
else
  bad "variant build receives no ANTHROPIC_API_KEY"
fi
CTX_FILES="$(find "${SNAP2A}/prereq-ctx" -maxdepth 1 -mindepth 1 -exec basename {} \; | LC_ALL=C sort | tr '\n' ',')"
assert_eq "variant build context contains only Dockerfile and prereq.sh" "${CTX_FILES}" "Dockerfile,prereq.sh,"
check "variant Dockerfile inherits FROM kit-gauntlet-room" grep -q '^FROM kit-gauntlet-room$' "${SNAP2A}/prereq-ctx/Dockerfile"
check "variant Dockerfile cleans up /tmp/gauntlet-prereq.sh" grep -q 'rm -f /tmp/gauntlet-prereq.sh' "${SNAP2A}/prereq-ctx/Dockerfile"
check "prereq.sh copied byte-for-byte into build context" cmp -s "${T}/caller/prereq-switchboard.sh" "${SNAP2A}/prereq-ctx/prereq.sh"

# Repeat with identical prereq -> same tag (cache hit); mutate prereq -> new tag.
LOG2B="${T}/docker-prereq-b.log"
: > "${LOG2B}"
PATH="${T}/bin:${PATH}" STUB_DOCKER_LOG="${LOG2B}" STUB_DOCKER_SNAP="${T}/snap-prereq-b" \
  PROBE_CMD="exit 0" \
  bash "${KIT_DIR}/tests/gauntlet/cleanroom/run.sh" consumer \
    --src-tar "${T}/caller/consumer.tar" --card "${T}/caller/card.md" \
    --checker "${T}/caller/check-submission.sh" --prereq "${T}/caller/prereq-switchboard.sh" >/dev/null 2>&1
TAG_B="$(awk '/^build / {for (i=1;i<=NF;i++) if ($i=="-t") tag=$(i+1)} END{print tag}' "${LOG2B}")"
assert_eq "identical prereq produces deterministic image tag" "${TAG_B}" "${TAG_A}"

cp "${T}/caller/prereq-switchboard.sh" "${T}/caller/prereq-v2.sh"
echo "# bump" >> "${T}/caller/prereq-v2.sh"
LOG2C="${T}/docker-prereq-c.log"
: > "${LOG2C}"
PATH="${T}/bin:${PATH}" STUB_DOCKER_LOG="${LOG2C}" STUB_DOCKER_SNAP="${T}/snap-prereq-c" \
  PROBE_CMD="exit 0" \
  bash "${KIT_DIR}/tests/gauntlet/cleanroom/run.sh" consumer \
    --src-tar "${T}/caller/consumer.tar" --card "${T}/caller/card.md" \
    --checker "${T}/caller/check-submission.sh" --prereq "${T}/caller/prereq-v2.sh" >/dev/null 2>&1
TAG_C="$(awk '/^build / {for (i=1;i<=NF;i++) if ($i=="-t") tag=$(i+1)} END{print tag}' "${LOG2C}")"
if [ "${TAG_C}" != "${TAG_A}" ]; then
  ok "changed prereq invalidates image tag"
else
  bad "changed prereq invalidates image tag (both '${TAG_A}')"
fi

# ---------------------------------------------------------------------------
echo "== 3. consumer validation and tar-safety refusals =="
LOG3="${T}/docker-bad.log"
: > "${LOG3}"

PATH="${T}/bin:${PATH}" STUB_DOCKER_LOG="${LOG3}" STUB_DOCKER_SNAP="${T}/snap-bad" \
  bash "${KIT_DIR}/tests/gauntlet/cleanroom/run.sh" consumer --src-tar "${T}/caller/consumer.tar" >/dev/null 2>&1
assert_eq "missing --card/--checker exits 64" "$?" "64"

PATH="${T}/bin:${PATH}" STUB_DOCKER_LOG="${LOG3}" STUB_DOCKER_SNAP="${T}/snap-bad" \
  bash "${KIT_DIR}/tests/gauntlet/cleanroom/run.sh" consumer --bogus x >/dev/null 2>&1
assert_eq "unknown option exits 64" "$?" "64"

PATH="${T}/bin:${PATH}" STUB_DOCKER_LOG="${LOG3}" STUB_DOCKER_SNAP="${T}/snap-bad" \
  bash "${KIT_DIR}/tests/gauntlet/cleanroom/run.sh" consumer \
    --src-tar "${T}/caller/missing.tar" --card "${T}/caller/card.md" --checker "${T}/caller/check-submission.sh" >/dev/null 2>&1
assert_eq "missing --src-tar file exits 2" "$?" "2"

# Hostile tar: symlink member.
mkdir -p "${T}/bad-sym"
ln -s /etc/passwd "${T}/bad-sym/leak"
tar -cf "${T}/bad-sym.tar" -C "${T}/bad-sym" leak
PATH="${T}/bin:${PATH}" STUB_DOCKER_LOG="${LOG3}" STUB_DOCKER_SNAP="${T}/snap-bad" \
  bash "${KIT_DIR}/tests/gauntlet/cleanroom/run.sh" consumer \
    --src-tar "${T}/bad-sym.tar" --card "${T}/caller/card.md" --checker "${T}/caller/check-submission.sh" >/dev/null 2>&1
assert_eq "symlink member in --src-tar refused (exit 2)" "$?" "2"

# Hostile tar: absolute path member.
printf 'abs\n' > "${T}/bad-abs-file"
tar -P -cf "${T}/bad-abs.tar" "${T}/bad-abs-file"
PATH="${T}/bin:${PATH}" STUB_DOCKER_LOG="${LOG3}" STUB_DOCKER_SNAP="${T}/snap-bad" \
  bash "${KIT_DIR}/tests/gauntlet/cleanroom/run.sh" consumer \
    --src-tar "${T}/bad-abs.tar" --card "${T}/caller/card.md" --checker "${T}/caller/check-submission.sh" >/dev/null 2>&1
assert_eq "absolute path member in --src-tar refused (exit 2)" "$?" "2"

# Hostile tar: hardlink member.
mkdir -p "${T}/bad-hard"
printf 'orig\n' > "${T}/bad-hard/orig"
ln "${T}/bad-hard/orig" "${T}/bad-hard/link"
tar -cf "${T}/bad-hard.tar" -C "${T}/bad-hard" orig link
PATH="${T}/bin:${PATH}" STUB_DOCKER_LOG="${LOG3}" STUB_DOCKER_SNAP="${T}/snap-bad" \
  bash "${KIT_DIR}/tests/gauntlet/cleanroom/run.sh" consumer \
    --src-tar "${T}/bad-hard.tar" --card "${T}/caller/card.md" --checker "${T}/caller/check-submission.sh" >/dev/null 2>&1
assert_eq "hardlink member in --src-tar refused (exit 2)" "$?" "2"

# Hostile tar: parent-traversal (..) member.
mkdir -p "${T}/bad-dotdot/sub"
printf 'escape\n' > "${T}/bad-dotdot/escape.txt"
(cd "${T}/bad-dotdot/sub" && tar -P -cf "${T}/bad-dotdot.tar" ../escape.txt)
PATH="${T}/bin:${PATH}" STUB_DOCKER_LOG="${LOG3}" STUB_DOCKER_SNAP="${T}/snap-bad" \
  bash "${KIT_DIR}/tests/gauntlet/cleanroom/run.sh" consumer \
    --src-tar "${T}/bad-dotdot.tar" --card "${T}/caller/card.md" --checker "${T}/caller/check-submission.sh" >/dev/null 2>&1
assert_eq "parent-traversal (..) member in --src-tar refused (exit 2)" "$?" "2"

# Hostile tar: embedded .git/config.
mkdir -p "${T}/bad-git/.git"
printf '[core]\n\tbare = false\n' > "${T}/bad-git/.git/config"
tar -cf "${T}/bad-git.tar" -C "${T}/bad-git" .git/config
PATH="${T}/bin:${PATH}" STUB_DOCKER_LOG="${LOG3}" STUB_DOCKER_SNAP="${T}/snap-bad" \
  bash "${KIT_DIR}/tests/gauntlet/cleanroom/run.sh" consumer \
    --src-tar "${T}/bad-git.tar" --card "${T}/caller/card.md" --checker "${T}/caller/check-submission.sh" >/dev/null 2>&1
assert_eq "embedded .git in --src-tar refused (exit 2)" "$?" "2"

# Hostile tar: case-variant .GIT/config (bypassed case-sensitive regex on case-insensitive FS).
mkdir -p "${T}/bad-upper-git/.GIT"
printf '# demo\n' > "${T}/bad-upper-git/README.md"
printf '[core]\n\tbare = false\n' > "${T}/bad-upper-git/.GIT/config"
tar -cf "${T}/bad-upper-git.tar" -C "${T}/bad-upper-git" README.md .GIT/config
PATH="${T}/bin:${PATH}" STUB_DOCKER_LOG="${LOG3}" STUB_DOCKER_SNAP="${T}/snap-bad" \
  bash "${KIT_DIR}/tests/gauntlet/cleanroom/run.sh" consumer \
    --src-tar "${T}/bad-upper-git.tar" --card "${T}/caller/card.md" --checker "${T}/caller/check-submission.sh" >/dev/null 2>&1
assert_eq "case-variant .GIT in --src-tar refused (exit 2)" "$?" "2"

check "docker never called on refused inputs" test ! -s "${LOG3}"

# ---------------------------------------------------------------------------
echo "== 4. user and contributor personas: rule-7 intact and byte-identical commands =="
assert_parity() { # <name> <prefix-a> <prefix-b> <suffix>
  local name="$1" pa="$2" pb="$3" suf="$4"
  local a="${pa}.${suf}" b="${pb}.${suf}"
  local rca rcb
  rca="$(cat "${pa}.rc")"
  rcb="$(cat "${pb}.rc")"
  if [ "${rca}" = "0" ] && [ "${rcb}" = "0" ] \
     && [ -s "${a}" ] && [ -s "${b}" ] && cmp -s "${a}" "${b}"; then
    ok "${name}"
  elif [ "${rca}" != "0" ] || [ "${rcb}" != "0" ]; then
    bad "${name} (old.rc=${rca}, new.rc=${rcb})"
  elif [ ! -s "${a}" ] || [ ! -s "${b}" ]; then
    bad "${name} (empty output)"
  else
    bad "${name} (content differs)"
  fi
}

run_and_normalize() { # <script> <out-prefix> <persona> [row]
  local script="$1" prefix="$2" persona="$3" row="${4:-}"
  local log="${prefix}.log" snap="${prefix}.snap" out="${prefix}.out" rc=0
  mkdir -p "${snap}"
  : > "${log}"
  # Supply explicit git identity, pinned commit timestamps, and disable detached
  # auto-gc/maintenance for run.sh's user and contributor fixture commits (and
  # the origin/master baseline copy): Linux CI runners have no global git
  # identity, and git 2.56+ detaches `git maintenance run --auto` (writing
  # commit-graphs/tmp_graph_* and commit-graph-chain.lock) on the cloned >100-
  # commit contributor repo, racing stub docker's `cp -R` on /work/kit/.git.
  if [ -n "${row}" ]; then
    PATH="${T}/bin:${PATH}" STUB_DOCKER_LOG="${log}" STUB_DOCKER_SNAP="${snap}" \
      GIT_AUTHOR_NAME="Test Author" GIT_AUTHOR_EMAIL="test@example.local" \
      GIT_COMMITTER_NAME="Test Author" GIT_COMMITTER_EMAIL="test@example.local" \
      GIT_AUTHOR_DATE="2026-01-01T00:00:00Z" GIT_COMMITTER_DATE="2026-01-01T00:00:00Z" \
      GIT_CONFIG_COUNT=4 \
      GIT_CONFIG_KEY_0=commit.gpgsign GIT_CONFIG_VALUE_0=false \
      GIT_CONFIG_KEY_1=core.hooksPath GIT_CONFIG_VALUE_1=/dev/null \
      GIT_CONFIG_KEY_2=gc.auto GIT_CONFIG_VALUE_2=0 \
      GIT_CONFIG_KEY_3=maintenance.auto GIT_CONFIG_VALUE_3=false \
      PROBE_CMD="exit 0" bash "${script}" "${persona}" "${row}" > "${out}" 2>&1 || rc=$?
  else
    PATH="${T}/bin:${PATH}" STUB_DOCKER_LOG="${log}" STUB_DOCKER_SNAP="${snap}" \
      GIT_AUTHOR_NAME="Test Author" GIT_AUTHOR_EMAIL="test@example.local" \
      GIT_COMMITTER_NAME="Test Author" GIT_COMMITTER_EMAIL="test@example.local" \
      GIT_AUTHOR_DATE="2026-01-01T00:00:00Z" GIT_COMMITTER_DATE="2026-01-01T00:00:00Z" \
      GIT_CONFIG_COUNT=4 \
      GIT_CONFIG_KEY_0=commit.gpgsign GIT_CONFIG_VALUE_0=false \
      GIT_CONFIG_KEY_1=core.hooksPath GIT_CONFIG_VALUE_1=/dev/null \
      GIT_CONFIG_KEY_2=gc.auto GIT_CONFIG_VALUE_2=0 \
      GIT_CONFIG_KEY_3=maintenance.auto GIT_CONFIG_VALUE_3=false \
      PROBE_CMD="exit 0" bash "${script}" "${persona}" > "${out}" 2>&1 || rc=$?
  fi
  printf '%s\n' "${rc}" > "${prefix}.rc"
  if [ "${rc}" -ne 0 ]; then
    printf 'run_and_normalize: %s %s %s exited %s\n' "${script}" "${persona}" "${row}" "${rc}" >&2
    cat "${out}" >&2
  fi
  sed -E 's#-v [^ ]+/work:/work#-v <STAGE>/work:/work#g' "${log}" > "${prefix}.norm"
  sed -E 's#[^ ]+/work/CARD\.md#<STAGE>/work/CARD.md#g' "${out}" > "${prefix}.out.norm"
  if [ -d "${snap}/work" ]; then
    (cd "${snap}/work" && find . -maxdepth 2 | LC_ALL=C sort) > "${prefix}.tree"
  else
    : > "${prefix}.tree"
  fi
}

run_and_normalize "${KIT_DIR}/tests/gauntlet/cleanroom/run.sh" "${T}/new-user" user doorway
run_and_normalize "${KIT_DIR}/tests/gauntlet/cleanroom/run.sh" "${T}/new-user-j4" user J4
run_and_normalize "${KIT_DIR}/tests/gauntlet/cleanroom/run.sh" "${T}/new-contrib" contributor

check "user stages kit.tar.gz" test -f "${T}/new-user.snap/work/kit.tar.gz"
check "user stages fixture-repo/.git" test -d "${T}/new-user.snap/work/fixture-repo/.git"
check "user stages CARD.md" test -f "${T}/new-user.snap/work/CARD.md"
check "user stages check-submission-user.sh" test -f "${T}/new-user.snap/work/checks/check-submission-user.sh"
kit_tar_list=""
if [ -f "${T}/new-user.snap/work/kit.tar.gz" ] \
   && kit_tar_list="$(tar -tzf "${T}/new-user.snap/work/kit.tar.gz")"; then
  case "${kit_tar_list}" in
    *tests/gauntlet*) bad "user rule-7 excludes tests/gauntlet from kit.tar.gz" ;;
    *)                ok "user rule-7 excludes tests/gauntlet from kit.tar.gz" ;;
  esac
else
  bad "user rule-7 excludes tests/gauntlet from kit.tar.gz (kit.tar.gz missing or unreadable)"
fi
check "contributor stages kit/.git" test -d "${T}/new-contrib.snap/work/kit/.git"
check "contributor stages kit.tar.gz" test -f "${T}/new-contrib.snap/work/kit.tar.gz"
if [ -d "${T}/new-contrib.snap/work/kit" ] && [ ! -e "${T}/new-contrib.snap/work/kit/tests/gauntlet" ]; then
  ok "contributor strips kit/tests/gauntlet"
else
  bad "contributor strips kit/tests/gauntlet"
fi
check "contributor stages check-submission-contributor.sh" test -f "${T}/new-contrib.snap/work/checks/check-submission-contributor.sh"

if git -C "${KIT_DIR}" cat-file -e origin/master:tests/gauntlet/cleanroom/run.sh 2>/dev/null; then
  git -C "${KIT_DIR}" show origin/master:tests/gauntlet/cleanroom/run.sh \
    | sed "s|KIT_ROOT=\"\$(cd \"\$(dirname \"\$0\")/../../..\" && pwd)\"|KIT_ROOT=\"${KIT_DIR}\"|" \
    > "${T}/old-run.sh"
  chmod +x "${T}/old-run.sh"

  run_and_normalize "${T}/old-run.sh" "${T}/old-user" user doorway
  run_and_normalize "${T}/old-run.sh" "${T}/old-user-j4" user J4
  run_and_normalize "${T}/old-run.sh" "${T}/old-contrib" contributor

  assert_parity "user doorway docker commands byte-identical before/after" "${T}/old-user" "${T}/new-user" norm
  assert_parity "user doorway stdout byte-identical before/after" "${T}/old-user" "${T}/new-user" out.norm
  assert_parity "user doorway staged /work tree byte-identical before/after" "${T}/old-user" "${T}/new-user" tree
  assert_parity "user J4 docker commands byte-identical before/after" "${T}/old-user-j4" "${T}/new-user-j4" norm
  assert_parity "user J4 staged /work tree byte-identical before/after" "${T}/old-user-j4" "${T}/new-user-j4" tree
  assert_parity "contributor docker commands byte-identical before/after" "${T}/old-contrib" "${T}/new-contrib" norm
  assert_parity "contributor stdout byte-identical before/after" "${T}/old-contrib" "${T}/new-contrib" out.norm
  assert_parity "contributor staged /work tree byte-identical before/after" "${T}/old-contrib" "${T}/new-contrib" tree

  # Negative control: deliberately alter one flag in a scratch copy of run.sh and prove cmp catches it.
  sed 's|-u node -e HOME=/tmp/probe-home|-u node -e HOME=/tmp/probe-home -e DRIFT_CANARY=1|' \
    "${KIT_DIR}/tests/gauntlet/cleanroom/run.sh" \
    | sed "s|KIT_ROOT=\"\$(cd \"\$(dirname \"\$0\")/../../..\" && pwd)\"|KIT_ROOT=\"${KIT_DIR}\"|" \
    > "${T}/mutated-run.sh"
  chmod +x "${T}/mutated-run.sh"
  run_and_normalize "${T}/mutated-run.sh" "${T}/mut-user" user doorway
  if [ "$(cat "${T}/old-user.rc")" = "0" ] && [ "$(cat "${T}/mut-user.rc")" = "0" ] \
     && [ -s "${T}/old-user.norm" ] && [ -s "${T}/mut-user.norm" ] \
     && ! cmp -s "${T}/old-user.norm" "${T}/mut-user.norm"; then
    ok "negative control: mutated user docker command is caught"
  else
    bad "negative control: mutated user docker command is caught"
  fi
fi

echo
echo "== ${PASS} passed, ${FAIL} failed =="
[ "${FAIL}" -eq 0 ]
