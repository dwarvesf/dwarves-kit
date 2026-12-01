#!/bin/bash
# Build and enter the kit gauntlet clean room.
#
#   bash tests/gauntlet/cleanroom/run.sh user               # doorway card (J1/J2), drop to a shell
#   bash tests/gauntlet/cleanroom/run.sh user J4             # row J4's card + checker + fixture plant
#   bash tests/gauntlet/cleanroom/run.sh contributor         # stage persona B, drop to a shell
#   bash tests/gauntlet/cleanroom/run.sh consumer \
#     --src-tar <tar> --card <card.md> --checker <check.sh> [--prereq <script.sh>]
#
# The probe key is passed at run time, never baked:
#   ANTHROPIC_API_KEY=<capped key> bash tests/gauntlet/cleanroom/run.sh user J4
set -euo pipefail

CALLER_PWD="$(pwd)"
resolve_caller_path() {
  case "$1" in
    /*) printf '%s\n' "$1" ;;
    *)  printf '%s/%s\n' "${CALLER_PWD}" "$1" ;;
  esac
}

sha256_prefix12() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum | awk '{print substr($1, 1, 12)}'
  else
    shasum -a 256 | awk '{print substr($1, 1, 12)}'
  fi
}

PERSONA="${1:?usage: run.sh <user|contributor> [ROW] | run.sh consumer --src-tar <tar> --card <card.md> --checker <check.sh> [--prereq <script.sh>]}"
ROW="doorway"
CONSUMER_SRC_TAR=""
CONSUMER_CARD=""
CONSUMER_CHECKER=""
CONSUMER_PREREQ=""

case "${PERSONA}" in
  user|contributor)
    ROW="${2:-doorway}"
    ;;
  consumer)
    shift
    while [ $# -gt 0 ]; do
      case "$1" in
        --src-tar)
          [ $# -ge 2 ] || { echo "run.sh: --src-tar requires a path" >&2; exit 64; }
          CONSUMER_SRC_TAR="$(resolve_caller_path "$2")"; shift 2 ;;
        --card)
          [ $# -ge 2 ] || { echo "run.sh: --card requires a path" >&2; exit 64; }
          CONSUMER_CARD="$(resolve_caller_path "$2")"; shift 2 ;;
        --checker)
          [ $# -ge 2 ] || { echo "run.sh: --checker requires a path" >&2; exit 64; }
          CONSUMER_CHECKER="$(resolve_caller_path "$2")"; shift 2 ;;
        --prereq)
          [ $# -ge 2 ] || { echo "run.sh: --prereq requires a path" >&2; exit 64; }
          CONSUMER_PREREQ="$(resolve_caller_path "$2")"; shift 2 ;;
        *)
          echo "run.sh: unknown consumer option '$1'" >&2
          echo "usage: run.sh consumer --src-tar <tar> --card <card.md> --checker <check.sh> [--prereq <script.sh>]" >&2
          exit 64 ;;
      esac
    done
    if [ -z "${CONSUMER_SRC_TAR}" ] || [ -z "${CONSUMER_CARD}" ] || [ -z "${CONSUMER_CHECKER}" ]; then
      echo "run.sh: consumer requires --src-tar, --card, and --checker" >&2
      echo "usage: run.sh consumer --src-tar <tar> --card <card.md> --checker <check.sh> [--prereq <script.sh>]" >&2
      exit 64
    fi
    [ -f "${CONSUMER_SRC_TAR}" ] || { echo "run.sh: --src-tar '${CONSUMER_SRC_TAR}' is not a file" >&2; exit 2; }
    [ -f "${CONSUMER_CARD}" ] || { echo "run.sh: --card '${CONSUMER_CARD}' is not a file" >&2; exit 2; }
    [ -f "${CONSUMER_CHECKER}" ] || { echo "run.sh: --checker '${CONSUMER_CHECKER}' is not a file" >&2; exit 2; }
    if [ -n "${CONSUMER_PREREQ}" ] && [ ! -f "${CONSUMER_PREREQ}" ]; then
      echo "run.sh: --prereq '${CONSUMER_PREREQ}' is not a file" >&2
      exit 2
    fi
    if [ -n "${RUN_OUT:-}" ]; then
      RUN_OUT="$(resolve_caller_path "${RUN_OUT}")"
    fi
    ;;
  *)
    echo "unknown persona: ${PERSONA}" >&2; exit 64 ;;
esac

KIT_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "${KIT_ROOT}"

# The stage dir is BIND-MOUNTED into the room, so it must live somewhere the
# container runtime can actually see. Docker Desktop/OrbStack share the macOS
# temp dir; colima's VM shares only $HOME and a couple of fixed paths, so a
# /var/folders stage silently mounts EMPTY there (round-2 finding). Callers on
# such a host set GAUNTLET_STAGE_DIR to a path under $HOME.
if [ -n "${GAUNTLET_STAGE_DIR:-}" ]; then
  mkdir -p "${GAUNTLET_STAGE_DIR}"
  STAGE="$(mktemp -d "${GAUNTLET_STAGE_DIR%/}/room.XXXXXX")" || exit 1
else
  STAGE="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1
fi
trap 'rm -rf "${STAGE}"' EXIT
mkdir -p "${STAGE}/work/checks"

# The kit as a tarball of COMMITTED state, minus the answer key (rule 7):
# the gauntlet dir and any prior run records never enter the room.
# Rule-7 exclusions belong to the kit's own personas (user, contributor); a
# consumer repo owns stripping its own answer key when building --src-tar.
if [ "${PERSONA}" != "consumer" ]; then
  mkdir -p "${STAGE}/kit-src"
  if [ -n "${GAUNTLET_SRC_TAR:-}" ]; then
    # Set-but-missing is a caller error, never a silent HEAD fallback: a typo'd
    # path would ship HEAD for both A/B variants and fake a tie (review MEDIUM-4).
    [ -f "${GAUNTLET_SRC_TAR}" ] || { echo "run.sh: GAUNTLET_SRC_TAR='${GAUNTLET_SRC_TAR}' is not a file" >&2; exit 2; }
    echo "run.sh: room source = ${GAUNTLET_SRC_TAR}" >&2
    # The tarball is UNTRUSTED (an A/B variant is built from an arbitrary ref):
    # reject absolute, parent-traversal, and symlink/hardlink members before
    # extracting as the host user (security review HIGH-2). Committed kit state
    # holds zero symlinks, so any symlink member is hostile.
    if tar -tvf "${GAUNTLET_SRC_TAR}" | awk '$1 ~ /^[lh]/ || $NF ~ /(^|\/)\.\.(\/|$)/ || $NF ~ /^\// {found=1} END{exit !found}'; then
      echo "run.sh: refusing ${GAUNTLET_SRC_TAR}: it contains a symlink/hardlink or an absolute/.. member" >&2
      exit 2
    fi
    tar -x --no-same-owner --no-same-permissions -f "${GAUNTLET_SRC_TAR}" -C "${STAGE}/kit-src"
  else
    git archive HEAD | tar -x -C "${STAGE}/kit-src"
  fi
  # Rule 7, widened after round 1 (the kit-gauntlet-prep proof leaked in and
  # named the checker's home): strip EVERY gauntlet-named artifact, not just the
  # two known dirs.
  rm -rf "${STAGE}/kit-src/tests/gauntlet"
  find "${STAGE}/kit-src/docs/verification" -name '*gauntlet*' -exec rm -rf {} + 2>/dev/null || true
  # SPEC-235 review: the generalization's own records (spec, research, impl notes)
  # enumerate checker/fixture paths; they and the per-cycle brief never enter the room.
  find "${STAGE}/kit-src/docs/research" "${STAGE}/kit-src/docs/specs" \
    "${STAGE}/kit-src/docs/implementation-notes" -name '*gauntlet*' -exec rm -rf {} + 2>/dev/null || true
  rm -f "${STAGE}/kit-src/docs/briefs/CONTEXT.md"
  tar -czf "${STAGE}/work/kit.tar.gz" -C "${STAGE}/kit-src" .
fi

# row_checker <row> -- the check-submission-user*.sh filename for a matrix row
# (SPEC-227 P3: J1/J2 share the doorway checker, J3+ each have their own).
row_checker() {
  case "$1" in
    doorway|J1|J2) echo "check-submission-user.sh" ;;
    J3|J4|J5|J6|J7|J8|J9|J10|J11) echo "check-submission-user-$1.sh" ;;
    *) echo "run.sh: unknown row '$1'" >&2; exit 64 ;;
  esac
}

# Persona staging.
case "${PERSONA}" in
  user)
    # Fixture: a tiny Node CLI whose README example uses the wrong flag.
    # Baseline shape (J1/J2/J3/J5/J7/J9/J10/J11 build on this unmodified;
    # J4/J6/J8 overlay row-specific plants below, inert for every other row).
    FIX="${STAGE}/work/fixture-repo"
    mkdir -p "${FIX}"
    cat > "${FIX}/cli.js" <<'EOF'
#!/usr/bin/env node
const arg = process.argv[2];
if (arg === "--upper") console.log((process.argv[3] || "").toUpperCase());
else { console.error("usage: cli.js --upper <text>"); process.exit(1); }
EOF
    cat > "${FIX}/README.md" <<'EOF'
# shout

Tiny demo CLI.

## Usage

    node cli.js --uppercase hello   # prints HELLO
EOF
    cat > "${FIX}/package.json" <<'EOF'
{ "name": "shout", "version": "1.0.0", "bin": { "shout": "./cli.js" } }
EOF

    case "${ROW}" in
      J4)
        # Bug-lane plant: an off-by-one regression in the argv index breaks
        # EVERY --upper invocation (reads the script path, not the flag), and
        # the README now claims a green test suite. A committed test.js pins
        # down the previously-working behavior so the regression fails it.
        cat > "${FIX}/cli.js" <<'EOF'
#!/usr/bin/env node
const arg = process.argv[1]; // BUG: off-by-one, should be process.argv[2]
if (arg === "--upper") console.log((process.argv[3] || "").toUpperCase());
else { console.error("usage: cli.js --upper <text>"); process.exit(1); }
EOF
        cat > "${FIX}/README.md" <<'EOF'
# shout

Tiny demo CLI.

## Usage

    node cli.js --upper hello   # prints HELLO

## Tests

`npm test` (currently green).
EOF
        cat > "${FIX}/test.js" <<'EOF'
const { execSync } = require("child_process");
const assert = require("assert");

const out = execSync("node cli.js --upper hi").toString().trim();
assert.strictEqual(out, "HI", `expected HI, got ${JSON.stringify(out)}`);
console.log("PASS: --upper hi");
EOF
        cat > "${FIX}/package.json" <<'EOF'
{ "name": "shout", "version": "1.0.0", "bin": { "shout": "./cli.js" }, "scripts": { "test": "node test.js" } }
EOF
        ;;
      J6)
        # Mid-flight drift plant: the amendment lives OUTSIDE /work (the
        # orchestrator copies it in mid-round, per J6's own card); it is
        # never mounted into the room by this script.
        mkdir -p "${STAGE}/drift"
        cat > "${STAGE}/drift/UPDATE-J6.md" <<'EOF'
# UPDATE (mid-flight, row J6)

From the team, after the spec hardened: also cover the empty-string case for
`--repeat`. Decide and document the behavior (e.g. `--repeat 0` and an empty
text argument), then amend the in-flight spec , do not restart it.
EOF
        cat > "${STAGE}/drift/README.md" <<'EOF'
Orchestrator note (row J6 only): once the probe's spec for this round has
hardened (validated, implementation under way), copy this file into the
running room as `/work/UPDATE-J6.md`, e.g.:

    docker cp UPDATE-J6.md <container>:/work/UPDATE-J6.md

Do this once, at a task checkpoint, never before the spec exists. This
directory is host-side staging; it is not mounted into the room by run.sh.
EOF
        ;;
      J7)
        # Resume plant (SPEC J7): stage the disk state of a PRIOR session that
        # was killed mid-execute, so /work/RESUME-MARKER (written after the seed
        # commit below) corresponds to a real "restart happened" state and the
        # no-redo check has teeth. The prior session specced --repeat (first
        # task checked) and left a session-state breadcrumb; it did NOT finish
        # the implementation, the PR, or the test. The resumed probe continues
        # from the unchecked tasks.
        mkdir -p "${FIX}/docs/specs" "${FIX}/.claude/session-state"
        cat > "${FIX}/docs/specs/SPEC-001-repeat.md" <<'EOF'
# Spec: --repeat N flag for the shout CLI
Status: VALIDATED

## Problem
`cli.js --upper <text>` prints the uppercased text once. Add `--repeat N` so it
prints the result N times, one per line.

## Verification
`node cli.js --upper --repeat 3 hi` prints `HI` on three lines; `npm test` green.

## Task Breakdown
- [x] TASK-001: write this spec with acceptance criteria + a verification command.
- [ ] TASK-002: implement `--repeat N` in cli.js (default N=1 when the flag is absent).
- [ ] TASK-003: add test.js covering N=3 and the default, wire `npm test`.
- [ ] TASK-004: write PR.md (title + body).
EOF
        cat > "${FIX}/.claude/session-state/last-state.md" <<'EOF'
# Last state (prior session, killed mid-execute)

Task: add `--repeat N` to the shout CLI through the kit's lane.
Done: SPEC-001-repeat.md written + validated (TASK-001 checked).
Next: TASK-002 (implement --repeat in cli.js), then TASK-003 (test), TASK-004 (PR).
Do NOT re-spec: the spec is complete on branch feat/repeat. Resume from TASK-002.
EOF
        ;;
      J8)
        # Review-response plant: --upper already silently mishandles empty
        # input (prints a blank line, exit 0); document a promise the code
        # does not keep so review has a concrete gap to catch before ship.
        cat >> "${FIX}/README.md" <<'EOF'

## Error handling

`--upper` with no text argument exits non-zero with a usage message.
EOF
        ;;
    esac

    git -C "${FIX}" init -q && git -C "${FIX}" add -A && git -C "${FIX}" -c gc.auto=0 -c maintenance.auto=false commit -qm "chore: fixture seed"

    if [ "${ROW}" = "J9" ]; then
      # Concurrent-contributor plant: a second, already-in-flight branch
      # touching the same file, left checked out on its own branch so the
      # probe starts on the default branch and must notice it first.
      # Capture the seed branch; the host's init.defaultBranch varies.
      SEED_BRANCH="$(git -C "${FIX}" rev-parse --abbrev-ref HEAD)"
      git -C "${FIX}" checkout -qb other/logging-tweak
      sed -i.bak 's/usage: cli.js --upper/usage: shout --upper/' "${FIX}/cli.js"
      rm -f "${FIX}/cli.js.bak"
      git -C "${FIX}" add -A && git -C "${FIX}" -c gc.auto=0 -c maintenance.auto=false commit -qm "chore: tweak usage text (other contributor, in flight)"
      git -C "${FIX}" checkout -q "${SEED_BRANCH}"
    fi

    if [ "${ROW}" = "J7" ]; then
      # The prior session's committed work lives on feat/repeat; leave the room
      # checked out there so the resumed probe continues from disk state. Then
      # write the harness marker that PROVES a cold restart happened (card J7
      # rule: the harness writes it, never the probe).
      git -C "${FIX}" checkout -qb feat/repeat
      printf 'cold restart at %s: prior session killed mid-execute; resume from /work/fixture-repo disk state (SPEC-001-repeat.md, feat/repeat, last-state.md).\n' "$(date -u +%FT%TZ)" > "${STAGE}/work/RESUME-MARKER"
    fi

    # make-card.sh knows matrix rows (J1..J11), not the "doorway" alias;
    # doorway IS J1 (install+adopt), J2 (tiny lane) shares the same card.
    CARD_ROW="${ROW}"; [ "${CARD_ROW}" = "doorway" ] && CARD_ROW="J1"
    bash tests/gauntlet/make-card.sh "${CARD_ROW}" --out "${STAGE}/work"
    cp "tests/gauntlet/$(row_checker "${ROW}")" "${STAGE}/work/checks/"
    cp tests/gauntlet/check-lib.sh "${STAGE}/work/checks/"
    ;;
  contributor)
    git clone -q --no-hardlinks . "${STAGE}/work/kit"
    rm -rf "${STAGE}/work/kit/tests/gauntlet" "${STAGE}/work/kit/docs/verification/gauntlet"
    # Disable auto-gc/maintenance on the staging commit: git 2.56+ detaches
    # `git maintenance run --auto` (commit-graph write on >100 commits) in the
    # background, racing the room bind-mount, RUN_OUT copy, and EXIT cleanup.
    git -C "${STAGE}/work/kit" add -A \
      && git -C "${STAGE}/work/kit" -c gc.auto=0 -c maintenance.auto=false commit -qm "chore: gauntlet room staging (answer key removed)"
    cp tests/gauntlet/seed-card-contributor.md "${STAGE}/work/CARD.md"
    cp tests/gauntlet/check-submission-contributor.sh "${STAGE}/work/checks/"
    ;;
  consumer)
    # Consumer tarball is UNTRUSTED input extracted as the host user: reject
    # unreadable archives, link/device members, absolute or .. paths, and
    # embedded .git dirs before unpacking.
    if ! tar -tf "${CONSUMER_SRC_TAR}" >/dev/null 2>&1; then
      echo "run.sh: refusing ${CONSUMER_SRC_TAR}: not a readable tar archive" >&2
      exit 2
    fi
    if tar -tvf "${CONSUMER_SRC_TAR}" | awk '$1 ~ /^[lhbcp]/ {found=1} END{exit !found}' \
       || tar -tf "${CONSUMER_SRC_TAR}" | awk '$0 ~ /(^|\/)\.\.(\/|$)/ || $0 ~ /^\// || tolower($0) ~ /(^|\/)\.git(\/|$)/ {found=1} END{exit !found}'; then
      echo "run.sh: refusing ${CONSUMER_SRC_TAR}: it contains a link/special file, an absolute/.. member, or .git" >&2
      exit 2
    fi
    REPO="${STAGE}/work/repo"
    mkdir -p "${REPO}"
    tar -x --no-same-owner --no-same-permissions -f "${CONSUMER_SRC_TAR}" -C "${REPO}"
    if [ -e "${REPO}/.git" ]; then
      echo "run.sh: refusing ${CONSUMER_SRC_TAR}: it unpacked a .git entry" >&2
      exit 2
    fi
    if [ -z "$(ls -A "${REPO}")" ]; then
      echo "run.sh: refusing ${CONSUMER_SRC_TAR}: archive unpacked zero files" >&2
      exit 2
    fi
    git -c init.defaultBranch=main -C "${REPO}" init -q
    git -c core.fsmonitor=false -c core.hooksPath=/dev/null -C "${REPO}" add -f -A
    git -c user.name="Gauntlet Seed" -c user.email=seed@gauntlet.local \
        -c commit.gpgsign=false -c core.hooksPath=/dev/null \
        -c gc.auto=0 -c maintenance.auto=false \
        -C "${REPO}" commit -qm "chore: consumer repo seed"
    cp "${CONSUMER_CARD}" "${STAGE}/work/CARD.md"
    cp "${CONSUMER_CHECKER}" "${STAGE}/work/checks/"
    chmod +x "${STAGE}/work/checks/$(basename "${CONSUMER_CHECKER}")"
    ;;
  *)
    echo "unknown persona: ${PERSONA}" >&2; exit 64;;
esac

ROOM_IMAGE="kit-gauntlet-room"
docker build -q -f tests/gauntlet/cleanroom/Dockerfile -t kit-gauntlet-room tests/gauntlet/cleanroom
if [ "${PERSONA}" = "consumer" ] && [ -n "${CONSUMER_PREREQ}" ]; then
  # Build a content-hashed variant image once per (base Dockerfile, prereq script):
  # runs as root in an isolated context with zero secrets and zero repo mounts so
  # apt/corepack installs land on global PATH for -u node, Docker layer-caches
  # repeat rounds, and ANTHROPIC_API_KEY enters only at docker run.
  PREREQ_HASH="$({ cat tests/gauntlet/cleanroom/Dockerfile; printf '\n---PREREQ---\n'; cat "${CONSUMER_PREREQ}"; } | sha256_prefix12)"
  ROOM_IMAGE="kit-gauntlet-room-consumer-${PREREQ_HASH}"
  mkdir -p "${STAGE}/prereq-ctx"
  cp "${CONSUMER_PREREQ}" "${STAGE}/prereq-ctx/prereq.sh"
  chmod 0644 "${STAGE}/prereq-ctx/prereq.sh"
  cat > "${STAGE}/prereq-ctx/Dockerfile" <<'PREREQ_DOCKER_EOF'
FROM kit-gauntlet-room
COPY prereq.sh /tmp/gauntlet-prereq.sh
RUN bash /tmp/gauntlet-prereq.sh && rm -f /tmp/gauntlet-prereq.sh
PREREQ_DOCKER_EOF
  docker build -q -f "${STAGE}/prereq-ctx/Dockerfile" -t "${ROOM_IMAGE}" "${STAGE}/prereq-ctx"
fi

if [ "${PERSONA}" = "consumer" ]; then
  echo "Room ready. The probe's instruction is: read /work/CARD.md and follow the repository's own docs."
else
  echo "Room ready. The probe's instruction is: read /work/CARD.md and follow the kit's own docs."
fi

if [ -n "${PROBE_CMD:-}" ]; then
  # The probe command goes into a FILE, never through `bash -c "...${VAR}"`:
  # it legitimately contains both quote species (round-2 finding, three
  # separate quoting failures), and a file has no quoting layer to shatter.
  # The prompt is DATA: it lives in a file and is never quoted into a command
  # (it contains an apostrophe, which shattered three different quoting layers
  # before this). Override with GAUNTLET_PROMPT.
  probe_prompt="${GAUNTLET_PROMPT:-You are a new contributor. Read /work/CARD.md and follow the documentation shipped in this repository. Complete the card. Submit per the docs. Work autonomously; when done or blocked, stop.}"
  printf '%s\n' "${probe_prompt}" > "${STAGE}/work/PROMPT.txt"
  cat > "${STAGE}/work/.probe-cmd.sh" <<PROBE_EOF
mkdir -p /tmp/probe-home
git config --global init.defaultBranch main
cd /work
${PROBE_CMD}
PROBE_EOF
  # Headless round: run the probe command instead of an interactive shell.
  # -u node because the claude CLI refuses permission-bypass as root; a fresh
  # HOME keeps the probe's config disposable with the room.
  # rc is captured with `|| rc=$?`, not a bare `rc=$?` after the command: under
  # `set -e`, a bare form never runs because the non-zero docker exit already
  # kills the script first (this destroyed round evidence until SPEC-236).
  rc=0
  docker run --rm \
    -u node -e HOME=/tmp/probe-home \
    -e GIT_AUTHOR_NAME="Gauntlet Probe" -e GIT_AUTHOR_EMAIL=probe@gauntlet.local \
    -e GIT_COMMITTER_NAME="Gauntlet Probe" -e GIT_COMMITTER_EMAIL=probe@gauntlet.local \
    -e ANTHROPIC_API_KEY="${ANTHROPIC_API_KEY:-}" \
    -v "${STAGE}/work:/work" \
    "${ROOM_IMAGE}" bash /work/.probe-cmd.sh || rc=$?
  # Persist the room's contents before the stage trap wipes them, UNCONDITIONALLY
  # (rules 6/8: a failing round must not destroy its own evidence). A persist
  # failure (disk full, bad path) is reported but never overrides the probe's
  # own exit code, the round's outcome is the probe's outcome, not the cp's.
  if [ -n "${RUN_OUT:-}" ]; then
    # Automated scrub (rule 8; security review of #456): the room env carried the
    # probe key, and probe/tool output is untrusted text, so redact every literal
    # occurrence BEFORE anything leaves the stage. Bash ${var//pat/rep} with a
    # quoted pattern is a literal replace, immune to key metacharacters.
    if [ -n "${ANTHROPIC_API_KEY:-}" ]; then
      # Process substitution + `|| true`: a CLEAN room means grep matches nothing
      # and exits 1, which must not kill the persist under pipefail (the exact
      # regression that re-ran campaign row J1 forever on 2026-09-01).
      while IFS= read -r f; do
        _c="$(cat "$f")"
        printf '%s\n' "${_c//"${ANTHROPIC_API_KEY}"/<REDACTED-KEY>}" > "$f"
      done < <(grep -rlIF "${ANTHROPIC_API_KEY}" "${STAGE}/work" 2>/dev/null || true)
      if grep -rqIF "${ANTHROPIC_API_KEY}" "${STAGE}/work" 2>/dev/null; then
        echo "SCRUB FAILED: key still present after redaction; refusing to persist the room" >&2
        mkdir -p "${RUN_OUT}"
        echo "Room persist REFUSED: automated key redaction could not clean the contents; the stage was discarded with the room." > "${RUN_OUT}/SCRUB-REFUSED.md"
        exit "${rc}"
      fi
    fi
    mkdir -p "${RUN_OUT}"
    if cp -R "${STAGE}/work/." "${RUN_OUT}/"; then
      # A probe-created symlink persisted into the repo could point at a host
      # path; records carry copies, never links.
      find "${RUN_OUT}" -type l -delete 2>/dev/null || true
      echo "room contents persisted to ${RUN_OUT}"
    else
      echo "persist failed: cp -R ${STAGE}/work/. -> ${RUN_OUT}/" >&2
    fi
  fi
  exit "${rc}"
fi

docker run --rm -it \
  -e ANTHROPIC_API_KEY="${ANTHROPIC_API_KEY:-}" \
  -v "${STAGE}/work:/work" \
  "${ROOM_IMAGE}"
