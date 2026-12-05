# Verification: Unified project kit.toml ([dev.*]), [repo].door_paths inheritance, and agents_only shim cleanup

Spec: `docs/specs/SPEC-434-unified-kit-toml-and-agents-only.md`
Date: 2026-12-06
Class: behavioral

## Green runs

### 1. Targeted unified config, door_paths, adopt migration, and shim cleanup suite

Command: `bash tests/test-unified-kit-toml.sh`
Exit: 0
Output:
```
ok - kit.toml [dev.*] wins over .kit.toml [*]
ok - gate-policy: kit.toml [dev.gate] lane_gates=true wins over .kit.toml false
ok - gate-policy: falls back to .kit.toml proof_of_done=false when absent in kit.toml
ok - kit.toml [repo].door_paths raises floor to full (zero extra_hard_paths)
ok - classify --files matches [repo].door_paths directory prefix
ok - ERE metacharacter escaping: literal dot does not match X
ok - negative control: unrelated path stays normal
ok - negative control: removing door_paths drops floor to normal
ok - fallback: legacy repokit.toml door_paths raises lane floor to full
ok - precedence: kit.toml [repo].door_paths wins over repokit.toml and unions with extra_hard_paths
ok - adopt --refresh migrates .kit.toml into kit.toml preserving [repo], removes 1-line @AGENTS.md shim, --check passes
ok - migration (repo-first): per-key merge keeps lane_gates, proof_of_done, commit_format; [repo] untouched
ok - migration (gate-first): per-key merge keeps lane_gates, proof_of_done, commit_format; [repo] untouched
ok - migration: canaries and extra_hard_paths union; inert legacy light and exemption stay inert
ok - exempt: commented keys in kit.toml do not hide the .kit.toml exemption
ok - exempt: devkit own repo still exempts lib/session/**
ok - exempt: mixed config still enforces the legacy canary
ok - exempt: a kit.toml canary refuses a legacy exemption glob
ok - exempt: a dotted dev.gate canary outside a section refuses the exemption
ok - repokit.toml edit trips the full floor when a door is dropped with the edit
ok - proof: a kit.toml-only diff is not inert
---
PASS=21 FAIL=0
```
Verdict: PASS

### 2. Full affected suite, hooks suite, and structural meta suite

Command: `bash tests/test-meta.sh && bash tests/run-all.sh --time`
Exit: 0
Output:
```
test-meta.sh: Passed: 945 / 945
run-all: --changed against 9fb8b075: 31 changed files -> 118 suites (110 named, the rest always-on)
test-hooks                                     ok (130s)
test-lanes-data                                ok (216s)
run-all: all 118 suites passed, 0 skipped for missing tooling
```
Run on f1edec97. `test-adopt.sh`, `test-config.sh`, `test-hooks.sh` and `test-unified-kit-toml.sh` also exit 0 when run alone. One later test-only change gives a fixture commit in `test-adopt.sh` its own git identity: CI Ubuntu failed there because Linux git does not guess one. In an `ubuntu:26.04` container `test-adopt.sh` then reports PASS=98 FAIL=0 and `test-unified-kit-toml.sh` PASS=21 FAIL=0.
Verdict: PASS

## Negative controls

### Negative control 1 (negctl, base-ref mode): unified kit.toml [dev.*] precedence + [repo].door_paths lane floor

Base ref: master
Command: `bash -c 'd=$(mktemp -d); trap "rm -rf $d" EXIT; printf "[repo]\ndoor_paths = [\"deploy/macos/firewall.sh\"]\n[dev.ledger]\nlocation = \"unified\"\n" > "$d/kit.toml"; printf "[ledger]\nlocation = \"legacy\"\n" > "$d/.kit.toml"; v=$(KIT_PROJECT_ROOT="$d" bash -c "source lib/config/kit-config.sh; kit_config_get ledger.location"); l=$(KIT_PROJECT_ROOT="$d" bash lib/classify/lane-classify.sh classify --files deploy/macos/firewall.sh "tweak script" 2>/dev/null); echo "loc=$v lane=$l"; [ "$v" = unified ] && [ "$l" = full ]'`
Exit: 1 (base ref, RED expected)
Output:
```
  loc=legacy lane=normal
```
Verdict: PASS

### Negative control 2 (negctl, base-ref mode): adopt --refresh migration preserving [repo] + agents_only 1-line @AGENTS.md shim removal

Base ref: master
Command: `bash -c 'd=$(mktemp -d); trap "rm -rf $d" EXIT; git -C "$d" init -q; printf "[repo]\nprofile = \"public-app\"\n" > "$d/kit.toml"; printf "[adopt]\nagents_only = true\n" > "$d/.kit.toml"; printf "@AGENTS.md\n" > "$d/CLAUDE.md"; CLAUDE_DIR="$d/.no-claude" KIT_CONFIG_OPERATOR="$d/.no-op" bash lib/adopt.sh --refresh "$d" >/dev/null 2>&1; echo "dotkit=$(test -e "$d/.kit.toml" && echo yes || echo no) claude=$(test -e "$d/CLAUDE.md" && echo yes || echo no)"; [ ! -e "$d/.kit.toml" ] && [ ! -e "$d/CLAUDE.md" ] && grep -q "^\[repo\]" "$d/kit.toml" && grep -q "^\[dev\.adopt\]" "$d/kit.toml"'`
Exit: 1 (base ref, RED expected)
Output:
```
  dotkit=yes claude=yes
```
Verdict: PASS

### Negative control 3 (negctl): review fixes (per-key migration, exemption and canary loading, repokit.toml floor, kit.toml proof class)

The mutation puts the four fixed files back to the pre-review head 7bcbadef. The new cases go RED, then green after restore.

```text
Command: bash tests/test-unified-kit-toml.sh 2>/dev/null
Exit: 1
Output:
phases = ["spec", "build", "ship"]

[[dev.gate.hard_path_exempt]]
paths = ["tools/demo/*"]
kinds = ["auth"]
reason = "demo"
NOT ok - comment-only kit.toml hid the legacy exemption
NOT ok - devkit own exemption: []
NOT ok - legacy canary dropped: mixed=[1	auth	^(src/billing/[^/]*)$	src/billing/*	demo] nocan=[1	auth	^(src/billing/[^/]*)$	src/billing/*	demo]
ok - exempt: a kit.toml canary refuses a legacy exemption glob
ok - exempt: a dotted dev.gate canary outside a section refuses the exemption
NOT ok - repokit.toml floor: []
NOT ok - kit.toml-only classed [inert]
---
PASS=13 FAIL=8
Verdict: RED, as expected

Broke: for f in lib/adopt.sh lib/gate/lane-data.sh lib/classify/lane-classify.sh lib/gate/proof-ledger.sh; do git show 7bcbadef:$f > $f; done (changed: lib/adopt.sh, lib/classify/lane-classify.sh, lib/gate/lane-data.sh, lib/gate/proof-ledger.sh). Restored with git checkout; the tree is clean and the test is green again (exit 0).
```

## Rollback

**The change itself:** revert the squash commit of this pull request. The readers then use `.kit.toml` only, as before. The kit stores no data in a new format.

**A repo that already ran `adopt.sh --refresh`:** revert its migration commit, which restores `.kit.toml` and `kit.toml`. Do this before or together with reverting the kit, because the old readers ignore `[dev.*]`. A `.kit.toml` that was never committed is not recoverable from git: its keys are in `kit.toml` under `[dev.*]` and have to be copied back by hand.

Rollback exercised on a scratch repo (tracked `.kit.toml`, migrate, commit, `git revert`, compare with the pre-migration commit):

```text
Command: bash rollback.sh   (init repo, adopt.sh --refresh, commit, git revert, git diff --quiet)
Exit: 0
Output:
after migration: .kit.toml=absent
after revert: .kit.toml=present
tree identical to the pre-migration commit
Verdict: PASS
```
