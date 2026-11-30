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

## Linux CI fix (ubuntu-latest)

On `ubuntu-latest` CI, `tests/test-gauntlet-consumer.sh` failed 51/59 (8 failures in section 4 plus `cd: .../mut-user.snap/work: No such file or directory`), while `macos-latest` passed 59/59.

- **Cause:** `tests/gauntlet/cleanroom/run.sh` passes `-c user.name=... -c user.email=...` only in the `consumer` arm; the `user` and `contributor` arms call bare `git commit -qm`. Neither `actions/checkout` nor the runner configures global `user.name`/`user.email`. On `macos-latest`, git falls back to OpenDirectory GECOS and the `.local` hostname, so bare `git commit` exits 0. On `ubuntu-latest`, git cannot auto-detect an identity and exits 128 (`Author identity unknown`) under `set -euo pipefail` before `docker build` or `docker run` is called. Because `run_and_normalize` ignored `run.sh`'s exit status and `cmp -s` compared empty `.norm`/`.tree` files, 8 parity checks and 2 exclusion checks false-passed while the 7 staged-file checks and the negative control failed.
- **Fix (in `tests/test-gauntlet-consumer.sh` only; `run.sh` untouched):** `run_and_normalize` now supplies explicit `GIT_AUTHOR_NAME`, `GIT_AUTHOR_EMAIL`, `GIT_COMMITTER_NAME`, `GIT_COMMITTER_EMAIL`, and disables host `commit.gpgsign`/`core.hooksPath` via `GIT_CONFIG_COUNT=2` for both the current `run.sh` and the `origin/master` baseline copy. It records `run.sh`'s exit code in `<prefix>.rc`, reports non-zero exits with captured output, guards `cd "${snap}/work"`, replaces `tar -tzf ... | grep -q` with capture + `case` (preventing missing-tar and `pipefail` SIGPIPE false-passes), and requires exit 0 plus non-empty files in `assert_parity` and the negative control.
- **GNU tool coverage on this host:** Homebrew `gnubin` directories were prepended to `PATH` for `coreutils`, `gnu-tar`, `gnu-sed`, and `gawk`; `findutils` is not installed on this host (system `find` was used). No BSD-vs-GNU flag incompatibility was found in the test, stub `docker`, or `run.sh`.

```text
Command: shellcheck -x tests/gauntlet/cleanroom/run.sh tests/test-gauntlet-consumer.sh && bash tests/test-gauntlet-consumer.sh
Exit: 0
Output:
== 4. user and contributor personas: rule-7 intact and byte-identical commands ==
  PASS  user stages kit.tar.gz
  PASS  user stages fixture-repo/.git
  PASS  user stages CARD.md
  PASS  user stages check-submission-user.sh
  PASS  user rule-7 excludes tests/gauntlet from kit.tar.gz
  PASS  contributor stages kit/.git
  PASS  contributor stages kit.tar.gz
  PASS  contributor strips kit/tests/gauntlet
  PASS  contributor stages check-submission-contributor.sh
  PASS  user doorway docker commands byte-identical before/after
  PASS  user doorway stdout byte-identical before/after
  PASS  user doorway staged /work tree byte-identical before/after
  PASS  user J4 docker commands byte-identical before/after
  PASS  user J4 staged /work tree byte-identical before/after
  PASS  contributor docker commands byte-identical before/after
  PASS  contributor stdout byte-identical before/after
  PASS  contributor staged /work tree byte-identical before/after
  PASS  negative control: mutated user docker command is caught

== 59 passed, 0 failed ==
Verdict: PASS
```

```text
Command: PATH="<BREW_PREFIX>/opt/coreutils/libexec/gnubin:<BREW_PREFIX>/opt/gnu-tar/libexec/gnubin:<BREW_PREFIX>/opt/gnu-sed/libexec/gnubin:<BREW_PREFIX>/opt/gawk/libexec/gnubin:$PATH" GIT_CONFIG_PARAMETERS="'user.useConfigOnly=true'" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 bash tests/test-gauntlet-consumer.sh
Exit: 0
Output:
  PASS  contributor docker commands byte-identical before/after
  PASS  contributor stdout byte-identical before/after
  PASS  contributor staged /work tree byte-identical before/after
  PASS  negative control: mutated user docker command is caught

== 59 passed, 0 failed ==
Verdict: PASS
```

### 3. Missing git identity negative control (red before fix, green after)

Running the pre-fix test under Homebrew GNU tools (`coreutils`, `gnu-tar`, `gnu-sed`, `gawk`) with `GIT_CONFIG_PARAMETERS="'user.useConfigOnly=true'" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1` reproduced the exact Ubuntu CI failure (51 passed, 8 failed, `cd: .../mut-user.snap/work: No such file or directory`). Running a scratch copy of the fixed test with `GIT_AUTHOR_*`/`GIT_COMMITTER_*` stripped under the same environment fails all 18 section-4 checks (`Author identity unknown`, exit 128) with zero false-passes.

```text
Command: pre-fix tests/test-gauntlet-consumer.sh with GNU gnubin PATH + user.useConfigOnly=true + empty global/system git config
Exit: 1
Output:
  FAIL  user stages kit.tar.gz
  FAIL  user stages fixture-repo/.git
  FAIL  user stages CARD.md
  FAIL  user stages check-submission-user.sh
  FAIL  contributor stages kit/.git
  FAIL  contributor stages kit.tar.gz
  FAIL  contributor stages check-submission-contributor.sh
  tests/test-gauntlet-consumer.sh: line 329: cd: <TMP>/mut-user.snap/work: No such file or directory
  FAIL  negative control: mutated user docker command is caught
== 51 passed, 8 failed ==

Command: post-fix scratch copy with GIT_AUTHOR_*/GIT_COMMITTER_* stripped, same GNU + no-identity env
Exit: 1
Output:
  run_and_normalize: <TMP>/mutated-run.sh user doorway exited 128
  Author identity unknown
  fatal: no email was given and auto-detection is disabled
  FAIL  negative control: mutated user docker command is caught
== 41 passed, 18 failed ==
Verdict: PASS
```

## Contributor parity flake fix (detached git maintenance race)

On `ubuntu-latest` CI (commit `624b025`, run `46459205018`), `tests/test-gauntlet-consumer.sh` failed 56/59 on the three `contributor` parity assertions (`docker commands`, `stdout`, `staged /work tree`) while `user doorway`, `user J4`, `new-contrib` staging checks, and the negative control all passed.

- **Cause:** On `git 2.56.1` (Ubuntu 26.04 and Homebrew), `git commit` forks `git maintenance run --auto --quiet --detach`. A fresh CI checkout (`actions/checkout`) sets `gc.auto 0` only in the parent repo's `.git/config` and has no `.git/objects/info/commit-graphs/`. When `run.sh`'s `contributor` arm runs `git clone -q --no-hardlinks . "${STAGE}/work/kit"` and `git -C "${STAGE}/work/kit" commit -qm ...`, the clone does not inherit `gc.auto 0` and has >100 commits (about 1,618), crossing `maintenance.commit-graph.auto`. Detached `git commit-graph write --split --reachable` asynchronously creates and renames `commit-graphs/commit-graph-chain.lock` and `commit-graphs/tmp_graph_XXXXXX` inside `${STAGE}/work/kit/.git/objects/info/` (observed at `+16.18ms` to `+16.79ms` after `git commit` exits on this host). Stub `docker run` immediately runs `cp -R "${host_dir}/." "${SNAP}/work/"` under `set -euo pipefail`; when `cp -R` stats a temp/lock file between `readdir()` and rename, GNU `cp` fails with `cp: cannot stat '.../commit-graphs/tmp_graph_...': No such file or directory` (exit 1), turning `<prefix>.rc` non-zero and failing all three `contributor` `assert_parity` checks simultaneously.
- **Why `run.sh` changed too:** Real `run.sh` users hit the same detached host-side `git maintenance` process mutating `/work/kit/.git` concurrently with the `-u node` container bind-mount, `RUN_OUT` copy (`cp -R`), and `EXIT` cleanup (`rm -rf "${STAGE}"`). `run.sh` now passes `-c gc.auto=0 -c maintenance.auto=false` on its staging `git commit` calls.
- **Test fix (`tests/test-gauntlet-consumer.sh`):** `run_and_normalize` now passes `gc.auto=0` and `maintenance.auto=false` (`GIT_CONFIG_COUNT=4`) so both the current `run.sh` and the `origin/master` baseline copy suppress detached maintenance, pins `GIT_AUTHOR_DATE` and `GIT_COMMITTER_DATE`, uses `LC_ALL=C sort` on `prereq-ctx`, and reports failure reasons (`old.rc`/`new.rc`, `empty output`, `content differs`) directly on `assert_parity` `FAIL` lines.
- **Pre-fix vs post-fix bounded loops:**
  - Full contributor parity loop against a fresh CI-like checkout (before fix): `0/10` system, `0/10` GNU + 1.1s sleep across second boundary, `0/30` GNU, `0/30` system (macOS AMFI/fork delay on `docker build` pushed `cp -R` past the 16ms NVMe commit-graph window).
  - Direct 0-40ms `cp -R` vs detached `git maintenance` race loop against a fresh CI-like checkout (before fix): `2/60` failures on GNU `cp` (`3.3%`, plus `1/60` in the initial sweep, `3/120` total) with `cp: cannot stat '.../commit-graphs/tmp_graph_tP1CvL': No such file or directory`; `0/60` on BSD `cp`.
  - Same bounded race loop after fix (`gc.auto=0`, `maintenance.auto=false`): `0/60` GNU, `0/60` system.
  - Post-fix contributor parity loop against a fresh CI-like checkout (also asserting zero `commit-graphs/` created in staged `kit/.git`): `0/10` GNU + 1.1s sleep, `0/10` system.

```text
Command: shellcheck -x tests/gauntlet/cleanroom/run.sh tests/test-gauntlet-consumer.sh && /bin/bash tests/test-gauntlet-consumer.sh && /opt/homebrew/bin/bash tests/test-gauntlet-consumer.sh
Exit: 0
Output:
=== bash 3.2 ===
  PASS  contributor docker commands byte-identical before/after
  PASS  contributor stdout byte-identical before/after
  PASS  contributor staged /work tree byte-identical before/after
  PASS  negative control: mutated user docker command is caught
== 59 passed, 0 failed ==
=== bash 5 ===
  PASS  contributor docker commands byte-identical before/after
  PASS  contributor stdout byte-identical before/after
  PASS  contributor staged /work tree byte-identical before/after
  PASS  negative control: mutated user docker command is caught
== 59 passed, 0 failed ==
Verdict: PASS
```

```text
Command: PATH="<BREW_PREFIX>/opt/coreutils/libexec/gnubin:<BREW_PREFIX>/opt/gnu-tar/libexec/gnubin:<BREW_PREFIX>/opt/gnu-sed/libexec/gnubin:<BREW_PREFIX>/opt/gawk/libexec/gnubin:$PATH" GIT_CONFIG_PARAMETERS="'user.useConfigOnly=true'" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 /opt/homebrew/bin/bash tests/test-gauntlet-consumer.sh
Exit: 0
Output:
  PASS  contributor docker commands byte-identical before/after
  PASS  contributor stdout byte-identical before/after
  PASS  contributor staged /work tree byte-identical before/after
  PASS  negative control: mutated user docker command is caught
== 59 passed, 0 failed ==
Verdict: PASS
```

```text
Command: bounded 60-iteration race loop (before fix vs after fix) + 10-iteration post-fix parity loop (GNU+1.1s sleep and system tools)
Exit: 0
Output:
SUMMARY mode=gnu disable_maint=0 fails=2/60
SAMPLE_ERR: cp: cannot stat '<TMP>/iter-21/work/kit/.git/objects/info/./commit-graphs/tmp_graph_tP1CvL': No such file or directory
SUMMARY mode=sys disable_maint=0 fails=0/60
SUMMARY mode=gnu disable_maint=1 fails=0/60
SUMMARY mode=sys disable_maint=1 fails=0/60
SUMMARY postfix-parity mode=gnu sleep=1.1 fails=0/10
SUMMARY postfix-parity mode=sys sleep=0 fails=0/10
Verdict: PASS
```

### 4. Contributor-only docker argument drift negative control

In a throwaway copy of this repo (with `origin/master` ref preserved), added `-e CONTRIB_DRIFT=1` to `docker run` only when `PERSONA=contributor`, and ran `bash tests/test-gauntlet-consumer.sh`. The contributor docker parity assertion turned red while `user doorway` and `user J4` remained green.

```text
Command: bash tests/test-gauntlet-consumer.sh   (with -e CONTRIB_DRIFT=1 planted on contributor arm only in throwaway copy)
Exit: 1
Output:
  PASS  user doorway docker commands byte-identical before/after
  PASS  user doorway stdout byte-identical before/after
  PASS  user doorway staged /work tree byte-identical before/after
  PASS  user J4 docker commands byte-identical before/after
  PASS  user J4 staged /work tree byte-identical before/after
  FAIL  contributor docker commands byte-identical before/after (content differs)
  PASS  contributor stdout byte-identical before/after
  PASS  contributor staged /work tree byte-identical before/after
== 58 passed, 1 failed ==
Verdict: PASS
```

## Rollback

Revert the branch commits (`git revert <sha>`). The change is additive to `tests/gauntlet/cleanroom/run.sh`, its tests, and docs; it writes no persistent host state, touches no hooks or gates, and leaves `user` and `contributor` commands and base image `kit-gauntlet-room` unchanged.

## Not proven

- Live `docker build` and `docker run` inside a real container daemon (containers are on hold on this host); end-to-end execution of a consumer prereq script (`python3`, `corepack enable`) runs once containers resume.

Verdict: PASS
