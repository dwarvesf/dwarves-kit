# Verification: docs-truth-after-v2

**Verdict:** Living docs now match the lean v2 4-runtime hook architecture, resolve all 31 dead refcheck citations and all 7 real broken relative links, replace all 3 mermaid blocks with ASCII, and drop personal host names and broken runner instructions with zero file moves or deletes.
**Proof:** `refcheck.sh` dropped from 31 dead to 0 dead (890 refs across 53 docs), inline-code-aware relative links dropped from 7 broken to 0 (with 7 inline-code syntax literals documented), `test-meta.sh` passed 943/943, `test-meta-hard-claims.sh` passed 25/25, `test-no-personal-paths.sh` passed 3/3, `feature-registry.sh check` stayed fresh, and negative controls in a scratch git repo caught injected dead refs (`2 dead`) and a broken relative link (`exit 1`).
**Risk:** `AGENTS.md` lines 8-10 still describe the old five-hook Codex adapter and "Other runtimes are advisory only" because another branch owns `AGENTS.md`, and `tests/test-meta-contract.sh:57-60` pins those literal strings until that branch updates both together.
**Needs Han:** Register `hooks/agy-hooks.json` in your agy config and `hooks/devin-hooks.json` in your Devin config (with `DEVKIT_ROOT` set), re-trust `hooks/codex-hooks.json` in Codex `/hooks`, and have the `AGENTS.md`-owning branch update `AGENTS.md:8-10` alongside `tests/test-meta-contract.sh:57-60`.

---

## Changes Made (No File Moves, No Deletes)

1. **4-runtime hook docs (5 files):** Updated `docs/reference/hooks.md`, `docs/reference/architecture.md`, `docs/SYSTEM-DESIGN.md`, `docs/reference/install.md`, and `SECURITY.md` to replace the deleted `hooks/codex-hook-adapter.sh` and five-hook description with the single entry `hooks/anchor-root.sh --runtime <codex|agy|devin> --event <PreToolUse|Stop> <guard>`, `hooks/entry-normalize.jq`, and the three non-Claude manifests (`hooks/codex-hooks.json`, `hooks/agy-hooks.json`, `hooks/devin-hooks.json`). Stated plainly that agy and Devin manifests require owner registration (with `DEVKIT_ROOT` set) and Codex requires a re-trust in `/hooks` after updates. Preserved `SECURITY.md` line 14 in place.
2. **Dead references (31 -> 0) and broken relative links (7 real -> 0):**
   - Replaced dead repo-path refcheck hits with live paths or explicit scope prefixes (`<repo>/.claude/...`, `<repo>/docs/...`, `<forge>/docs/...`, `lib/<mod>/docs/proof-of-done.md`, `docs/specs/SPEC-NNN-<slug>.md`, and dropped dead `docs/runs/` and `lib/board.sh` tokens).
   - Fixed broken relative links in `CHANGELOG.md` (`docs/releases/2.3.0.md`), `docs/releases/2.3.0.md` (`../../CHANGELOG.md`), `lib/skill-curator/SPEC.md` (`./docs/specs/SPEC-103-cc-self-improve.md`), and `lib/skill-curator/MANUAL.md` (`../../deploy/macos/README.md`); dropped unreplaced dead links in `integrations/claude-code/{context-inspector,loop-detective}/README.md` (`README_KR.md`) and `lib/session/recall/README.md` (`../../experiments/cc-deterministic-compaction/`); fixed malformed inline backtick nesting around `[title](<url>)` in `CHANGELOG.md:45` and `lib/sync/README.md:265`.
3. **Mermaid -> ASCII (3 blocks):** Replaced the 2 mermaid blocks in `docs/reference/lifecycle.md` and the 1 mermaid block in `lib/stats/docs/specs/SPEC-126-ledger-event-schema.md` with ASCII diagrams.
4. **Module index and `lib/skill-curator` docs:** Added `ui-verify/` and `update-check/` rows to `lib/README.md` (42/42 subdirs covered). Updated `lib/skill-curator/{README.md,MANUAL.md,SPEC.md,docs/architecture.md}` to point at `bin/skill-improve` and `docs/specs/SPEC-103-cc-self-improve.md`, and removed personal host names (`Han's Air/Mini`, `mini.cc-curator`, `mini.*`).
5. **Broken test runner refs:** Updated `docs/reference/operations.md` and `docs/briefs/CONTEXT.md` to point at `tests/run-all.sh` (diff-scoped locally; `KIT_RUN_ALL=1 bash tests/run-all.sh --all` for the full CI glob) instead of the broken `tests/run-workflow.sh` (left untouched for the outline wave).

## Deferred `AGENTS.md` Lines (Owned by Another Branch)

Do not edit `AGENTS.md` on this branch. The branch owning `AGENTS.md` should apply the same 4-runtime hook update to:

- `AGENTS.md:8-10`:
  - Line 8: `- **Claude Code** enforces everything (safety-gate, push-to-main, anti-rationalization, verification).`
  - Line 9: `- **Codex** enforces the five hard controls (\`hooks/codex-hooks.json\`; \`SECURITY.md\`).` -> update to the 12 shared PreToolUse and Stop guards via `hooks/anchor-root.sh --runtime codex --event <PreToolUse|Stop>`, `hooks/entry-normalize.jq`, and `hooks/codex-hooks.json` (requires owner re-trust in `/hooks`).
  - Line 10: `- **Other runtimes** are **advisory only**.` -> update to note that **agy** and **Devin** ship the same 12 shared guards via `hooks/anchor-root.sh --runtime <agy|devin> --event <PreToolUse|Stop>` (`hooks/agy-hooks.json`, `hooks/devin-hooks.json`) once registered by the owner (with `DEVKIT_ROOT` set), and any other runtime stays advisory only.
- Paired test pin to update in the same commit: `tests/test-meta-contract.sh:57-60` currently asserts the literal substrings `'five hard controls'` and `'advisory only'` against `AGENTS.md`.

---

## Before vs After

### 1. `refcheck.sh` (31 dead -> 0 dead)

Before (on `origin/master` `fd6e8451`):

```text
Command: bash lib/docdrift/refcheck.sh scan --repo .
Exit: 0
Output:
docs/MANUAL.md	85	tick	.claude/settings.json
docs/MANUAL.md	93	tick	docs/QUALITY.md
docs/MANUAL.md	161	tick	docs/CHECKLIST.md
docs/MANUAL.md	169	tick	.claude/last-goal.md
docs/MANUAL.md	487	tick	.claude/rules/
docs/MANUAL.md	487	tick	.claude/rules/
docs/MANUAL.md	514	tick	.claude/goals/
docs/SYSTEM-DESIGN.md	1268	tick	.claude/worktrees/
docs/WORKFLOW.md	757	tick	.claude/last-goal.md
docs/WORKFLOW.md	890	tick	docs/specs/SPEC-NNN
docs/WORKFLOW.md	1098	tick	.claude/last-goal.md
docs/WORKFLOW.md	1110	tick	.claude/goals/
docs/WORKFLOW.md	1112	tick	.claude/goals/done/
docs/guides/spine.md	29	tick	.claude/goals/
docs/reference/PHILOSOPHY.md	366	tick	docs/runs/
docs/reference/architecture.md	19	tick	lib/board.sh
docs/reference/architecture.md	329	tick	.claude/last-goal.md
docs/reference/architecture.md	646	tick	docs/architecture.md
docs/reference/architecture.md	646	tick	docs/design/kit-distribution.md
docs/reference/architecture.md	646	tick	docs/design/kit-versioning.md
docs/reference/consumer-contract.md	19	tick	.claude/settings.json
docs/reference/consumer-contract.md	20	tick	.claude/settings.json
docs/reference/consumer-contract.md	20	tick	.claude/output-styles/
docs/reference/consumer-contract.md	69	tick	.claude/settings.json
docs/reference/hooks.md	40	tick	.claude/backups/
docs/reference/hooks.md	60	tick	hooks/codex-hook-adapter.sh
docs/reference/kit-contract.md	17	tick	docs/proof-of-done.md
docs/reference/kit-contract.md	100	tick	docs/proof-of-done.md
docs/reference/tiers.md	5	tick	docs/briefs/DECISION-BRIEF-kit-monetization.md
docs/reference/wrap.md	25	tick	docs/proof-of-done.md
docs/reference/wrap.md	29	tick	docs/proof-of-done.md
SUMMARY	53 docs	885 refs checked	31 dead
```

After (on `docs/truth-after-v2`):

```text
Command: bash lib/docdrift/refcheck.sh scan --repo .
Exit: 0
Output:
SUMMARY	53 docs	890 refs checked	0 dead
Verdict: PASS
```

### 2. Relative Link Check (14 raw / 7 real -> 7 inline-code syntax literals / 0 real broken)

Before (proposal regex without stripping inline code):

```text
broken_living_links=14
  CHANGELOG.md -> <url>
  CHANGELOG.md -> releases/2.3.0.md
  commands/absorb.md -> url
  commands/verify.md -> url
  commands/verify.md -> url
  docs/releases/2.3.0.md -> ../CHANGELOG.md
  integrations/claude-code/context-inspector/README.md -> README_KR.md
  integrations/claude-code/loop-detective/README.md -> README_KR.md
  lib/proof/README.md -> url
  lib/session/recall/README.md -> ../../experiments/cc-deterministic-compaction/
  lib/skill-curator/MANUAL.md -> ./deploy/macos/cc-curator-runbook.md
  lib/skill-curator/SPEC.md -> ./docs/specs/SPEC-103-skill-curator.md
  lib/sync/README.md -> <url>
  lib/sync/README.md -> <url>
```

After (both raw proposal regex and inline-code-aware scan):

```text
proposal_regex_matches=7
  RAW: CHANGELOG.md -> <url>
  RAW: commands/absorb.md -> url
  RAW: commands/verify.md -> url
  RAW: commands/verify.md -> url
  RAW: lib/proof/README.md -> url
  RAW: lib/sync/README.md -> <url>
  RAW: lib/sync/README.md -> <url>
real_broken_living_links=0
Verdict: PASS
```

All 7 remaining raw regex matches are inline-code format literals documenting Markdown syntax (not hyperlinks): ``• `[tag]` [title](<url>)`` (`CHANGELOG.md:45`, `lib/sync/README.md:265`), `` `- [name](url)` `` (`commands/absorb.md:15`), `` `![name](url)` `` (`commands/verify.md:140,145`, `lib/proof/README.md:6`), and `` `[ID-538](<url>)` `` (`lib/sync/README.md:288`).

---

## Green run

```text
Command: nice bash tests/test-meta.sh
Exit: 0
Output:
Passed: 943 / 943
All meta tests passed.
Verdict: PASS

Command: nice bash tests/test-meta-hard-claims.sh
Exit: 0
Output:
Passed: 25 / 25
All hard-claim tests passed.
Verdict: PASS

Command: nice bash tests/test-no-personal-paths.sh
Exit: 0
Output:
ok - adopt renders no render-time install path into the consumer repo
ok - rendered files still point at the kit (portable ~ or $HOME form)
ok - no operator path or hostname anywhere in the tree
Passed: 3 / 3
All no-personal-paths tests passed.
Verdict: PASS

Command: nice bash lib/registry/feature-registry.sh check
Exit: 0
Output:
feature-registry: docs/reference/FEATURES.md is fresh
Verdict: PASS

Command: nice bash lib/system-design/build --model docs/SYSTEM-DESIGN.md --out <tmp-html>
Exit: 0
Output:
built <tmp-html> (title: dwarves-kit)
Verdict: PASS
```

---

## Negative control

In a throwaway git repo containing one doc line `See \`hooks/does-not-exist.sh\` and [broken](missing-page.md).`, both checks fail as expected:

```text
Command: bash lib/docdrift/refcheck.sh scan --repo <scratch-repo>
Exit: 0
Output:
docs/reference/hooks.md	1	tick	hooks/does-not-exist.sh
docs/reference/hooks.md	1	link	missing-page.md
SUMMARY	1 docs	2 refs checked	2 dead
Verdict: PASS (negative control caught both dead refs)

Command: python3 <inline-code-aware link check> <scratch-repo>
Exit: 1
Output:
real_broken_living_links=1
  BROKEN: docs/reference/hooks.md -> missing-page.md
Verdict: PASS (negative control exited 1 on broken link)
```

---

## Reproduce

```bash
bash lib/docdrift/refcheck.sh scan --repo .
nice bash tests/test-meta.sh
nice bash tests/test-meta-hard-claims.sh
nice bash tests/test-no-personal-paths.sh
nice bash lib/registry/feature-registry.sh check
```
