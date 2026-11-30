# Verification: gauntlet-consumer

Adds the `consumer` persona and `--prereq <script.sh>` variant-image hook to `tests/gauntlet/cleanroom/run.sh`, hardens consumer tarball `.git` refusal against case-variant members (case-insensitive `tolower($0)` pre-check plus post-extract `[ -e "${REPO}/.git" ]` guard and `core.fsmonitor=false` on seed `git add`), adds hermetic stub-docker tests in `tests/test-gauntlet-consumer.sh`, and updates `tests/gauntlet/README.md` and `docs/guides/gauntlet.md`. Zero real containers were started (docker is on hold on this host; every check uses a stub `docker` on `PATH`).

## Prerequisite hook choice

Picked **variant image built once** (`--prereq <script.sh>` layered `FROM kit-gauntlet-room` into `kit-gauntlet-room-consumer-<12-hex>`) over installing at room start inside `docker run`:

- Root installs (`apt-get install python3`, `corepack enable`) succeed during `docker build` and land on global `PATH` for the `-u node` probe, whereas room-start scripts run as `-u node` and fail on root package operations.
- The build context holds only `Dockerfile` and `prereq.sh`, with zero secrets and zero repo mounts; `ANTHROPIC_API_KEY` enters only at `docker run`, keeping the one-key, non-root, and prepared-room invariants intact.
- Docker layer-caches the content-hashed tag (`sha256(base Dockerfile, prereq.sh)`), so repeat rounds skip per-round installs and both headless and interactive rooms share the same environment.

## Three-persona staging (stub docker, no containers started)

```text
user:
  docker build -q -f tests/gauntlet/cleanroom/Dockerfile -t kit-gauntlet-room tests/gauntlet/cleanroom
  docker run --rm -u node -e HOME=/tmp/probe-home ... -v <STAGE>/work:/work kit-gauntlet-room bash /work/.probe-cmd.sh
  /work: CARD.md, PROMPT.txt, .probe-cmd.sh, checks/{check-lib.sh, check-submission-user.sh}, fixture-repo/, kit.tar.gz

contributor:
  docker build -q -f tests/gauntlet/cleanroom/Dockerfile -t kit-gauntlet-room tests/gauntlet/cleanroom
  docker run --rm -u node -e HOME=/tmp/probe-home ... -v <STAGE>/work:/work kit-gauntlet-room bash /work/.probe-cmd.sh
  /work: CARD.md, PROMPT.txt, .probe-cmd.sh, checks/check-submission-contributor.sh, kit/, kit.tar.gz

consumer (with --prereq):
  docker build -q -f tests/gauntlet/cleanroom/Dockerfile -t kit-gauntlet-room tests/gauntlet/cleanroom
  docker build -q -f <STAGE>/prereq-ctx/Dockerfile -t kit-gauntlet-room-consumer-d11183c80a9f <STAGE>/prereq-ctx
  docker run --rm -u node -e HOME=/tmp/probe-home ... -v <STAGE>/work:/work kit-gauntlet-room-consumer-d11183c80a9f bash /work/.probe-cmd.sh
  /work: CARD.md, PROMPT.txt, .probe-cmd.sh, checks/check-submission.sh, repo/ (1 seed commit on main; no kit.tar.gz)
```

## Green runs

```text
Command: shellcheck -x tests/gauntlet/cleanroom/run.sh tests/test-gauntlet-consumer.sh && bash tests/test-gauntlet-consumer.sh
Exit: 0
Output:
== 1. consumer persona: stages /work/repo (1 seed commit), CARD.md, checks/ ==
  PASS  consumer exits 0 from external cwd with relative paths
  PASS  staged /work/repo has exactly 1 seed commit
  PASS  kit.tar.gz is NOT staged in consumer room
  PASS  staged checker judges persisted repo GREEN
  PASS  staged checker judges broken submission RED
== 2. consumer --prereq: builds content-hashed variant image once ==
  PASS  two docker build calls (base + variant)
  PASS  variant build receives no ANTHROPIC_API_KEY
  PASS  variant build context contains only Dockerfile and prereq.sh
  PASS  identical prereq produces deterministic image tag
  PASS  changed prereq invalidates image tag
== 3. consumer validation and tar-safety refusals ==
  PASS  symlink member in --src-tar refused (exit 2)
  PASS  absolute path member in --src-tar refused (exit 2)
  PASS  hardlink member in --src-tar refused (exit 2)
  PASS  parent-traversal (..) member in --src-tar refused (exit 2)
  PASS  embedded .git in --src-tar refused (exit 2)
  PASS  case-variant .GIT in --src-tar refused (exit 2)
  PASS  docker never called on refused inputs
== 4. user and contributor personas: rule-7 intact and byte-identical commands ==
  PASS  user doorway docker commands byte-identical before/after
  PASS  user J4 docker commands byte-identical before/after
  PASS  contributor docker commands byte-identical before/after
  PASS  negative control: mutated user docker command is caught
== 59 passed, 0 failed ==
Verdict: PASS
```

```text
Command: bash tests/gauntlet/tier1.sh
Exit: 0
Output:
PASS  tests/test-adopt.sh
PASS  shellcheck -x tests/gauntlet/*.sh tests/gauntlet/cleanroom/*.sh tests/gauntlet/deploy/gauntlet-campaign
TIER1: GREEN
Verdict: PASS
```

```text
Command: bash lib/registry/feature-registry.sh check
Exit: 0
Output:
feature-registry: docs/reference/FEATURES.md is fresh
Verdict: PASS
```

## NEGATIVE CONTROL

### 1. Case-variant `.GIT/config` tar bypass (red before fix, green after)

Tested in a scratch copy outside the repo using a harmless `.GIT/config` (`[core] bare = false`, no fsmonitor payload) plus hardlink and `..` archives. Before the fix, `.GIT/config` bypassed the case-sensitive `.git` check and staged the room (`rc=0`, `docker_calls=2`), while hardlink and `..` were already refused (`rc=2`, `docker_calls=0`). After applying both layers (`tolower($0)` in the pre-extract awk check and `[ -e "${REPO}/.git" ]` after `tar -x`), both layers refuse `.GIT/config` with `rc=2` and `docker_calls=0`.

```text
Command: stub-docker harness against scratch copy of pre-fix run.sh (.GIT/config, hardlink, ..)
Exit: 0 (harness completed; upper-git case RED because run.sh exited 0 instead of 2)
Output:
case=upper-git rc=0 docker_calls=2 msg=Room ready. The probe's instruction is: read /work/CARD.md and follow the repository's own docs.
case=hard rc=2 docker_calls=0 msg=run.sh: refusing <TMP>/bad-hard.tar: it contains a link/special file, an absolute/.. member, or .git
case=dd rc=2 docker_calls=0 msg=run.sh: refusing <TMP>/bad-dd.tar: it contains a link/special file, an absolute/.. member, or .git

Command: stub-docker harness against fixed run.sh (both layers) and scratch copy with tolower removed (post-extract layer only)
Exit: 0 (all cases refused with rc=2, docker_calls=0)
Output:
case=upper-git rc=2 docker_calls=0 msg=run.sh: refusing <TMP>/bad-upper-git.tar: it contains a link/special file, an absolute/.. member, or .git
case=hard rc=2 docker_calls=0 msg=run.sh: refusing <TMP>/bad-hard.tar: it contains a link/special file, an absolute/.. member, or .git
case=dd rc=2 docker_calls=0 msg=run.sh: refusing <TMP>/bad-dd.tar: it contains a link/special file, an absolute/.. member, or .git
case=upper-git-post-only rc=2 docker_calls=0 msg=run.sh: refusing <TMP>/bad-upper-git.tar: it unpacked a .git entry
Verdict: PASS
```

### 2. User and contributor byte-identical parity control

Deliberately added `-e DRIFT_CANARY=1` to `docker run` in `tests/gauntlet/cleanroom/run.sh`, ran `bash tests/test-gauntlet-consumer.sh`, then removed the flag and confirmed restoration.

```text
Command: bash tests/test-gauntlet-consumer.sh   (with -e DRIFT_CANARY=1 planted in run.sh)
Exit: 1
Output:
  FAIL  user doorway docker commands byte-identical before/after
  FAIL  user J4 docker commands byte-identical before/after
  FAIL  contributor docker commands byte-identical before/after
== 53 passed, 3 failed ==

Command: bash tests/test-gauntlet-consumer.sh   (mutation reverted + B1 fix)
Exit: 0
Output:
  PASS  user doorway docker commands byte-identical before/after
  PASS  user J4 docker commands byte-identical before/after
  PASS  contributor docker commands byte-identical before/after
  PASS  negative control: mutated user docker command is caught
== 59 passed, 0 failed ==
Verdict: PASS
```

## Rollback

Revert the branch commits (`git revert <sha>`). The change is additive to `tests/gauntlet/cleanroom/run.sh`, its tests, and docs; it writes no persistent host state, touches no hooks or gates, and leaves `user` and `contributor` commands and base image `kit-gauntlet-room` unchanged.

## Not proven

- Live `docker build` and `docker run` inside a real container daemon (containers are on hold on this host); end-to-end execution of a consumer prereq script (`python3`, `corepack enable`) runs once containers resume.

Verdict: PASS
