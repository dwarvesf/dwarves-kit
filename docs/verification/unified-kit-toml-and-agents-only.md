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
---
PASS=11 FAIL=0
```
Verdict: PASS

### 2. Full affected suite, hooks suite, and structural meta suite

Command: `bash tests/test-meta.sh && bash tests/run-all.sh --time`
Exit: 0
Output:
```
test-meta.sh: Passed: 945 / 945, Failed: 0
test-adopt.sh: PASS=98 FAIL=0
test-config.sh: PASS kit-config selftest (33/33)
test-anchor-module-gate.sh: Results: 41 passed, 0 failed
test-config-registry.sh: 60/60 passed
test-hooks: ok (137s)
test-lanes-data: ok (212s)
test-unified-kit-toml: ok (4s)
run-all: all 118 suites passed, 0 skipped for missing tooling
```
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
