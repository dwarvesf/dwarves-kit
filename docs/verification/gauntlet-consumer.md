# Verification: gauntlet-consumer

Adds the `consumer` persona and `--prereq <script.sh>` variant-image hook to `tests/gauntlet/cleanroom/run.sh`, with hermetic stub-docker tests in `tests/test-gauntlet-consumer.sh` and updated docs in `tests/gauntlet/README.md` and `docs/guides/gauntlet.md`. Zero real containers were started (docker is on hold on this host; every check uses a stub `docker` on `PATH`).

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
  PASS  embedded .git in --src-tar refused (exit 2)
  PASS  docker never called on refused inputs
== 4. user and contributor personas: rule-7 intact and byte-identical commands ==
  PASS  user doorway docker commands byte-identical before/after
  PASS  user J4 docker commands byte-identical before/after
  PASS  contributor docker commands byte-identical before/after
  PASS  negative control: mutated user docker command is caught
== 56 passed, 0 failed ==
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
Command: bash tests/run-all.sh --changed --time
Exit: 0
Output:
test-gauntlet-consumer                         ok (24s)
test-no-personal-paths                         ok (1s)
test-no-scattered-ids                          ok (1s)
test-registry-freshness-guard                  ok (18s)
run-all: all 20 suites passed, 0 skipped for missing tooling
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

Deliberately added `-e DRIFT_CANARY=1` to the `docker run` invocation in `tests/gauntlet/cleanroom/run.sh`, ran `bash tests/test-gauntlet-consumer.sh`, then removed the flag and confirmed restoration.

```text
Command: bash tests/test-gauntlet-consumer.sh   (with -e DRIFT_CANARY=1 planted in run.sh)
Exit: 1
Output:
  FAIL  user doorway docker commands byte-identical before/after
  FAIL  user J4 docker commands byte-identical before/after
  FAIL  contributor docker commands byte-identical before/after
== 53 passed, 3 failed ==

Command: bash tests/test-gauntlet-consumer.sh   (mutation reverted)
Exit: 0
Output:
  PASS  user doorway docker commands byte-identical before/after
  PASS  user J4 docker commands byte-identical before/after
  PASS  contributor docker commands byte-identical before/after
  PASS  negative control: mutated user docker command is caught
== 56 passed, 0 failed ==
Verdict: PASS
```

## Rollback

Revert the branch commits (`git revert <sha>`). The change is additive to `tests/gauntlet/cleanroom/run.sh`, its tests, and docs; it writes no persistent host state, touches no hooks or gates, and leaves `user` and `contributor` commands and base image `kit-gauntlet-room` unchanged.

## Not proven

- Live `docker build` and `docker run` inside a real container daemon (containers are on hold on this host); end-to-end execution of a consumer prereq script (`python3`, `corepack enable`) runs once containers resume.

Verdict: PASS
