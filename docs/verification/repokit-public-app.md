# Verification: repokit-public-app

Config-only change (`chore/repokit-public-app`, off `origin/master` `767354b3`): no visible surface. `repokit.toml` moves from `team-private` to the `public-app` profile that repokit shipped in consolelabs/repokit `5898fd4` and hardened in `9fd8509`.

What changed in `repokit.toml`:
1. `profile = "public-app"`.
2. Top-level `test_commands = ["bash tests/run-all.sh"]`, above the waiver blocks. CI-03 now passes on it, so its waiver goes.
3. Removed the waivers for IDEA-02, DSN-05, PLAN-03, CI-02, CI-03 and OPS-01. Under public-app, IDEA-02, DSN-05, PLAN-03, CI-02 and OPS-01 are not in the profile at all.
4. BLD-05 stays waived, with a new reason (see the BLD-05 section).
5. MRG-06 waiver unchanged.

`repokit init --profile public-app` was not run in the repo: its dry run writes nothing (LICENSE, CONTRIBUTING.md and `.github/workflows/repokit.yml` already exist, and every other control passes or is waived).

Binary: `repokit v0.0.0-20261204023432-9fd850921eab`, built with `go build -o /private/tmp/repokit-devkit-74887/repokit ./cmd/repokit` from consolelabs/repokit `main` at `9fd8509`. All runs below are on a fresh scratch clone of this branch.

## Before (origin/master, team-private)

```text
Command: repokit check
Exit: 0
Output:
Level: M2 enforced
warn: CI-07 test.yml: runs on every pull_request change, with no paths: or paths-ignore: filter and no `changes` job that the others need
Controls: 30 of 38 pass, 8 waived (profile team-private)

Stage       Pass  Missing
S0 Idea     1/2   IDEA-02(waived)
S1 Design   2/3   DSN-05(waived)
S2 Plan     2/3   PLAN-03(waived)
S3 Build    7/8   BLD-05(waived)
S4 Verify   5/5   -
S5 Merge    4/5   MRG-06(waived)
S6 CI       6/8   CI-02(waived) CI-03(waived)
S7 Release  3/3   -
S8 Operate  0/1   OPS-01(waived)
(waiver list cut: 8 lines)

Next: nothing to do
Verdict: PASS (baseline: M2 with 8 waivers)
```

## After (this branch, public-app)

```text
Command: repokit check
Exit: 0
Output:
Level: M2 enforced
warn: CI-07 test.yml: runs on every pull_request change, with no paths: or paths-ignore: filter and no `changes` job that the others need
Controls: 30 of 32 pass, 2 waived (profile public-app)

Stage       Pass  Missing
S1 Design   2/2   -
S2 Plan     2/2   -
S3 Build    7/8   BLD-05(waived)
S4 Verify   5/5   -
S5 Merge    4/5   MRG-06(waived)
S6 CI       6/6   -
S7 Release  4/4   -

Waived:
  BLD-05  waived: .agents/skills/ is the kit's shipped skill set: install.sh links each SKILL.md into every user's home, so a repokit ship-pr there would ship to all users beside /kit:ship, which this repo ships through; .claude/skills/ is gitignored. (until 2027-06-01)
  MRG-06  waived: Harness changes require a recorded non-author approving review on the head commit instead of a self-attested CLI flag. (until 2027-06-01)

Checked by doctor, not here (needs GitHub): CI-09. Run: repokit doctor --repo

Next: nothing to do
Verdict: PASS (M2 enforced under public-app, only BLD-05 and MRG-06 waived)
```

The CI-07 warning is the same before and after; it is advice, not a failing control.

## Negative control: drop test_commands, CI-03 fails

The test script greps `repokit check` and exits 1 when S6 lists CI-03 as missing. The break deletes the `test_commands` line.

```text
Command: bash scripts/negctl.sh "bash /private/tmp/repokit-devkit-74887/ci03.sh" "sed -i '' '/^test_commands/d' repokit.toml"
Exit: 1
Output:
Controls: 29 of 32 pass, 2 waived (profile public-app)
S6 CI       5/6   CI-03
Verdict: RED, as expected

Broke: sed -i '' '/^test_commands/d' repokit.toml (changed: repokit.toml). Restored with git checkout; the tree is clean and the test is green again (exit 0).
```

Without `test_commands`, the level also drops: `repokit check` prints `Level: M1 readable`.

## BLD-05: waiver kept

`repokit init --dry-run --profile public-app` with the BLD-05 waiver removed (scratch clone) would write `.claude/skills/{ship-pr,ui-change,write-proof,repokit-adopt,repokit-check}/SKILL.md`. The real init on the scratch clone failed at `git add`:

```text
Command: repokit init --profile public-app
Exit: 1
Output:
repokit: init: git add failed: The following paths are ignored by one of your .gitignore files:
.claude/skills
.repokit/base/.claude
Verdict: RED (the generated playbooks cannot land where init writes them)
```

Moving them to `.agents/skills/` does not fit either:
- `.agents/skills/` is the kit's product: `install.sh` (lines 133 and 649-660) links every `.agents/skills/*/SKILL.md` into each user's `~/.agents/skills`, and the plugin serves them. A `ship-pr` there would ship to every kit user.
- It would sit beside `/kit:ship`, the ship pipeline this repo uses (CLAUDE.md), so an agent asked to ship would have two paths.
- The generated `ship-pr` names things this repo lacks: a `ready` issue label, a Commands table in `AGENTS.md`, and the `--allow-harness-change` flag that the MRG-06 waiver replaces with a non-author review.
- `ui-change` is not required: BLD-05 flagged only `ship-pr`, so repokit finds no UI code here.

## repokit doctor --repo

Read only. The Actions event policy is present, so there is no command to print:

```text
Command: repokit doctor --repo
Exit: 0
Output:
repokit  ok       M2 enforced, 30 of 38 pass
kit      finding  not adopted
ci       finding  public; Actions event policy allows pull_request_target for .github/workflows/repokit.yml; trust open (derived); last runs: test failure, repokit success, test success, repokit failure, repokit cancelled; test failed (run 47052853714)
Verdict: PASS for the policy check
```

(Run before the toml change, so the repokit line still reads team-private.) The `ci` finding is run 47052853714 on master: `test-board-mirror-cleanup` failed on the macOS shard 4/5. The same suite passes locally at `767354b3` (`TOTAL: 31 PASS: 31 FAIL: 0`). This PR does not touch it. The `kit: not adopted` finding is expected: this repo is the kit itself.

## Not proven

- `.github/workflows/repokit.yml` was left as is. It has drifted from the public-app template (checkout `v4.1.1` instead of `v5.1.0` with `allow-unsafe-pr-checkout`), and its line-2 comment still says "CI-02 waived in repokit.toml". Changing it is a harness change under MRG-06, outside this PR.
- CI-09 is checked only by `repokit doctor --repo` on GitHub, not by `repokit check`.
