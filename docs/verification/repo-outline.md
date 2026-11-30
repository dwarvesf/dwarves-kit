# Verification: repo outline (`chore/repo-outline`)

Before/after proof for the repository outline cleanup on `chore/repo-outline` rebased cleanly onto `origin/master` (`de38da2f`, before baseline measured on `05221e85`). Scope: table 3.5 folds (`docs/releases/`, `docs/HISTORY.md`, `docs/reference/lifecycle.md`, `docs/reference/project-structure.md` slim, `docs/guides/rename-to-devkit.md`, `lib/skill-curator/MANUAL.md`, `docs/briefs/` to `README.md` + `TEMPLATE.md`), table 3.6 deletes (keeping `bin/learn` and `lib/skill-curator/bin/cc-improve` until `2.4.0`), 6-bucket `docs/README.md` router, `docs/guides/runtimes.md` + `docs/reference/agent-runtimes.md`, `AGENTS.md` 4-runtime hook-entry update (< 7 KB) plus its `lib/adopt/agents-known.sha256` entry, and `docs/reference/FEATURES.md` regeneration. `install.sh`, `lib/adopt.sh`, `hooks/`, and `lib/gate/` were not modified.

## Summary (Before on `origin/master` vs After on `chore/repo-outline`)

| Check | Before (`05221e85`) | After (`chore/repo-outline`) |
|---|---|---|
| Runnable `tests/test-*.sh` count | `332` | `332` (`0` dropped) |
| `feature-registry.sh check docs/reference/FEATURES.md` | `EXIT=0` (fresh) | `EXIT=0` (fresh; only removed `proof-loop-09-scenario-b.sh`, `run-workflow.sh`, plus `+1` `anchor-root.sh` ref in `test-meta-contract.sh`) |
| `doc-projection-check.sh .` | `EXIT=0` | `EXIT=0` |
| `refcheck.sh scan --repo .` | `53 docs, 903 refs, 0 dead` | `52 docs, 987 refs, 0 dead` |
| Living Markdown relative link check | `broken_living_links=0` (`EXIT=0`) | `broken_living_links=0` (`EXIT=0`) |
| `tests/test-doc-figures.sh` | `54 passed, 0 failed` (`EXIT=0`) | `54 passed, 0 failed` (`EXIT=0`, 11 manifest ids) |
| `tests/test-meta-vmodel-dispatch.sh` | `75 / 75` (`EXIT=0`) | `75 / 75` (`EXIT=0`) |
| `tests/test-meta.sh` | `945 / 945` (`EXIT=0`) | `945 / 945` (`EXIT=0`) |
| `tests/test-kit-contract.sh` | `33 / 33` (`EXIT=0`; 12 allowlist rows) | `33 / 33` (`EXIT=0`; 9 allowlist rows) |
| `tests/test-no-personal-paths.sh` | `3 / 3` (`EXIT=0`) | `3 / 3` (`EXIT=0`) |
| `tests/test-no-scattered-ids.sh` | `9 / 9` (`EXIT=0`) | `9 / 9` (`EXIT=0`) |
| `tests/test-kri-wiring.sh` | `31 / 31` (`EXIT=0`) | `31 / 31` (`EXIT=0`) |
| `AGENTS.md` size and `$K` paths | `6948` bytes | `6993` bytes (< 7 KB); all 12 `$K` paths exist and are executable |
| `tests/test-adopt.sh` | `88 / 88` (`de38da2f`) | `88 / 88` (`EXIT=0`, after recording new `AGENTS.md` sha256 in `lib/adopt/agents-known.sha256`) |
| Throwaway `HOME` install + adopt + uninstall | `install=0`, `8752 KB`, `adopt=0`, `check=0`, `uninstall=0`, `dangling=0` | `install=0`, `8728 KB`, `has_settings_json=yes`, `repo_has_settings=yes`, `adopt=0`, `check=0`, `idempotent=0`, `uninstall=0`, `dangling=0` |

## Green runs (After on `chore/repo-outline`)

### 1. Suite count, registry freshness, and doc projection

Command:
```bash
find tests -maxdepth 1 -name "test-*.sh" | sort | wc -l && \
bash lib/registry/feature-registry.sh check docs/reference/FEATURES.md && \
bash lib/gate/doc-projection-check.sh .
```
Exit: `0`
Verdict: PASS
Output:
```text
     332
feature-registry: docs/reference/FEATURES.md is fresh
```

### 2. Reference check and living relative links

Command:
```bash
bash lib/docdrift/refcheck.sh scan --repo . && \
python3 -c '
import os, re, subprocess
files = [f for f in subprocess.check_output(["git","ls-files","-z"]).decode().split("\0")
         if f.endswith(".md") and not f.startswith(("tests/","docs/specs/","docs/verification/","docs/implementation-notes/","docs/retro/","docs/absorption/","docs/research/"))]
link_re = re.compile(r"\[[^\]]*\]\((?!https?:|mailto:|#)([^)\s#]+)(?:#[^)]*)?\)")
bad = []
for f in files:
    txt = re.sub(r"```.*?```", "", open(f, errors="replace").read(), flags=re.S)
    txt = re.sub(r"`[^`\n]+`", "", txt)
    for m in link_re.finditer(txt):
        rel = m.group(1)
        target = os.path.normpath(os.path.join(os.path.dirname(f), rel))
        if not os.path.exists(target):
            bad.append(f"{f} -> {rel}")
print(f"broken_living_links={len(bad)}")
raise SystemExit(1 if bad else 0)
'
```
Exit: `0`
Verdict: PASS
Output:
```text
SUMMARY	52 docs	987 refs checked	0 dead
broken_living_links=0
```

### 3. Figures, kit contract, registry verbs, and meta suites

Command:
```bash
bash tests/test-doc-figures.sh
```
Exit: `0`
Output:
```text
  PASS check passes straight after an SVG render
  PASS front matter fz: 1.5 scales the SVG to 1.5 times its viewBox
  PASS the --fz flag wins over the front matter
  PASS front matter fz scales the PNG too (2344 px for a 780-unit drawing)

doc-figures: 54 passed, 0 failed (54 checks)
```

Command:
```bash
bash tests/test-kit-contract.sh
```
Exit: `0`
Output:
```text
  DEBT 8 known doc gaps (see tests/kit-contract-known-gaps.txt)
  DEBT 1 known test gaps (see tests/kit-contract-known-gaps.txt)
=== kit-contract: 33 passed, 0 failed ===
```

Command:
```bash
bash tests/test-meta-vmodel-dispatch.sh
```
Exit: `0`
Output:
```text
  PASS precedent lookup wired into intake (SPEC-068)
  PASS retro follow-ups wired: escalation + advisory + grill + colors + detectors (SPEC-069)

=== Results ===
Passed: 75 / 75
All meta tests passed.
```

Command:
```bash
bash tests/test-meta.sh
```
Exit: `0`
Verdict: PASS
Output:
```text
=== Results ===
Passed: 25 / 25
All hard-claim tests passed.

=== Results ===
Passed: 945 / 945
All meta tests passed.
```

Command:
```bash
bash tests/test-no-personal-paths.sh && bash tests/test-no-scattered-ids.sh && bash tests/test-registry-verbs.sh
```
Exit: `0`
Output:
```text
Passed: 3 / 3
All no-personal-paths tests passed.
test-no-scattered-ids: all 9 passed
PASS=11 FAIL=0
```

### 4. Throwaway `HOME` install and throwaway repo adopt

Command:
```bash
TMP="$(mktemp -d)" && trap 'rm -rf "$TMP"' EXIT && \
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u XDG_CACHE_HOME \
    -u KIT_DATA_ROOT -u KIT_CONFIG_OPERATOR -u CLAUDE_PLUGIN_ROOT \
    HOME="$TMP/home" CLAUDE_DIR="$TMP/home/.claude" \
    bash install.sh && \
REPO="$TMP/consumer" && mkdir -p "$REPO" && git -C "$REPO" init -q && \
git -C "$REPO" config user.email "test@example.com" && git -C "$REPO" config user.name "Test" && \
printf '# Demo\n' > "$REPO/README.md" && git -C "$REPO" add README.md && git -C "$REPO" commit -qm "chore: init" && \
KIT_BIN="$TMP/home/.claude/dwarves-kit" && \
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u XDG_CACHE_HOME \
    -u KIT_DATA_ROOT -u KIT_CONFIG_OPERATOR -u CLAUDE_PLUGIN_ROOT \
    HOME="$TMP/home" CLAUDE_DIR="$TMP/home/.claude" \
    bash "$KIT_BIN/lib/adopt.sh" "$REPO" && \
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u XDG_CACHE_HOME \
    -u KIT_DATA_ROOT -u KIT_CONFIG_OPERATOR -u CLAUDE_PLUGIN_ROOT \
    HOME="$TMP/home" CLAUDE_DIR="$TMP/home/.claude" \
    bash "$KIT_BIN/lib/adopt.sh" --check "$REPO" && \
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u XDG_CACHE_HOME \
    -u KIT_DATA_ROOT -u KIT_CONFIG_OPERATOR -u CLAUDE_PLUGIN_ROOT \
    HOME="$TMP/home" CLAUDE_DIR="$TMP/home/.claude" \
    bash install.sh --uninstall
```
Exit: `0`
Verdict: PASS
Output:
```text
install_exit=0
installed_kb=8728
has_settings_json=yes
skills_count=14
has_board_shim=yes
deleted_playbooks_absent=yes
adopt_exit=0
repo_has_settings=yes
adopt_check_exit=0
adopt_second_exit=0
uninstall_exit=0
dangling_links=0
```

Command:
```bash
bash tests/test-adopt.sh
```
Exit: `0`
Verdict: PASS
Output:
```text
PASS=88 FAIL=0
```

## Negative controls

### NC-1. Stale `origin/master` `FEATURES.md` fails registry freshness check

Command:
```bash
TMP="$(mktemp -d)" && trap 'rm -rf "$TMP"' EXIT && \
git show origin/master:docs/reference/FEATURES.md > "$TMP/FEATURES.before.md" && \
bash lib/registry/feature-registry.sh check "$TMP/FEATURES.before.md"
```
Exit: `1`
Verdict: RED
Output:
```text
feature-registry: .../FEATURES.before.md has DRIFTED; regenerate with 'feature-registry.sh check --fix'
```

### NC-2. Broken reference to removed `docs/HISTORY.md` is caught by `refcheck.sh`

Command:
```bash
TMP="$(mktemp -d)" && trap 'rm -rf "$TMP"' EXIT && \
git -C "$TMP" init -q && \
printf '# Test\nSee `docs/HISTORY.md`.\n' > "$TMP/README.md" && \
mkdir -p "$TMP/docs" && printf '# Docs\n' > "$TMP/docs/README.md" && \
git -C "$TMP" add README.md docs/README.md && \
bash lib/docdrift/refcheck.sh scan --repo "$TMP"
```
Exit: `0` (scanner reports dead refs on stdout)
Verdict: RED
Output:
```text
README.md	2	tick	docs/HISTORY.md
SUMMARY	2 docs	1 refs checked	1 dead
```

## Final verification (post-review fix round)

Command:
```bash
bash tests/test-kri-wiring.sh && bash lib/registry/feature-registry.sh check docs/reference/FEATURES.md
```
Exit: `0`
Verdict: PASS
Output:
```text
=== 31/31 passed ===
feature-registry: docs/reference/FEATURES.md is fresh
```

## Rollback

Revert the single `chore/repo-outline` commit with `git revert <sha>` to restore all folded/deleted files and prior doc layout cleanly; no external state, hook, installer, or tag was mutated by this branch.
