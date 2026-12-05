#!/usr/bin/env bash
# test-unified-kit-toml.sh -- end-to-end verification of unified kit.toml ([dev.*]),
# [repo].door_paths / repokit.toml auto-inheritance, and adopt.sh --refresh migration +
# agents_only = true CLAUDE.md shim cleanup.
set -uo pipefail

KIT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
export KIT_CONFIG_OPERATOR="${TMPDIR:-/tmp}/kit-no-operator.$$"
NO_CLAUDE="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1
export CLAUDE_DIR="$NO_CLAUDE"
TMPD="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1
trap 'rm -rf "$TMPD" "$NO_CLAUDE"' EXIT

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "ok - $1"; }
no() { FAIL=$((FAIL + 1)); echo "NOT ok - $1"; }

newrepo() {
  local d; d="$(mktemp -d "$TMPD/repo.XXXXXX")" || return 1
  git -C "$d" init -q -b main
  git -C "$d" config user.email t@users.noreply.github.com
  git -C "$d" config user.name t
  echo hi > "$d/README.md"
  git -C "$d" add README.md
  git -C "$d" commit -qm "chore: init"
  echo "$d"
}

# 1. Precedence: kit.toml [dev.*] wins over .kit.toml [*]; .kit.toml fallback works.
R1="$(newrepo)"
printf '[gate]\nlane_gates = false\nproof_of_done = false\n[ledger]\nlocation = "legacy"\n' > "$R1/.kit.toml"
printf '[repo]\nprofile = "public-app"\n\n[dev.gate]\nlane_gates = true\n[dev.ledger]\nlocation = "unified"\n' > "$R1/kit.toml"
git -C "$R1" add -A && git -C "$R1" commit -qm "chore: both configs"
v_loc="$(KIT_CONFIG_ROOT="$KIT_DIR" KIT_PROJECT_ROOT="$R1" bash -c "source '$KIT_DIR/lib/config/kit-config.sh'; kit_config_get ledger.location")"
[ "$v_loc" = "unified" ] && ok "kit.toml [dev.*] wins over .kit.toml [*]" || no "precedence: got [$v_loc]"
bash "$KIT_DIR/lib/gate/gate-policy.sh" enabled lane_gates "$R1" && ok "gate-policy: kit.toml [dev.gate] lane_gates=true wins over .kit.toml false" || no "gate-policy lane_gates"
! bash "$KIT_DIR/lib/gate/gate-policy.sh" enabled proof_of_done "$R1" && ok "gate-policy: falls back to .kit.toml proof_of_done=false when absent in kit.toml" || no "gate-policy fallback"

# 2. [repo].door_paths in kit.toml raises lane floor to full (single-line + multi-line + ERE escaping + negative control).
R2="$(newrepo)"
cat > "$R2/kit.toml" <<'TOML'
[repo]
door_paths = [
  "deploy/macos/firewall.sh",
  "internal/ghauth/",
]

[dev.gate]
lane_gates = true
TOML
git -C "$R2" add -A && git -C "$R2" commit -qm "chore: door_paths"
git -C "$R2" checkout -q -b feat/test
mkdir -p "$R2/deploy/macos" "$R2/internal/ghauth" "$R2/src"
echo "fw" > "$R2/deploy/macos/firewall.sh"
git -C "$R2" add -A && git -C "$R2" commit -qm "chore: touch firewall"
f2="$(bash "$KIT_DIR/lib/classify/lane-classify.sh" floor "$R2" main 2>/dev/null)"
[ "$f2" = "full extra: deploy/macos/firewall.sh" ] && ok "kit.toml [repo].door_paths raises floor to full (zero extra_hard_paths)" || no "door_paths floor: [$f2]"
c2="$(KIT_PROJECT_ROOT="$R2" bash "$KIT_DIR/lib/classify/lane-classify.sh" classify --files "internal/ghauth/token.go" "update helper" 2>/dev/null)"
[ "$c2" = "full" ] && ok "classify --files matches [repo].door_paths directory prefix" || no "classify dir prefix: [$c2]"
c2_dot="$(KIT_PROJECT_ROOT="$R2" bash "$KIT_DIR/lib/classify/lane-classify.sh" classify --files "deploy/macos/firewallXsh" "update helper" 2>/dev/null)"
[ "$c2_dot" = "normal" ] && ok "ERE metacharacter escaping: literal dot does not match X" || no "dot escape failed: [$c2_dot]"
c2_nc="$(KIT_PROJECT_ROOT="$R2" bash "$KIT_DIR/lib/classify/lane-classify.sh" classify --files "src/app.go" "update helper" 2>/dev/null)"
[ "$c2_nc" = "normal" ] && ok "negative control: unrelated path stays normal" || no "unrelated path: [$c2_nc]"

# Removing door_paths drops the floor (negative control)
git -C "$R2" checkout -q main
printf '[repo]\ndoor_paths = []\n' > "$R2/kit.toml"
git -C "$R2" add kit.toml && git -C "$R2" commit -qm "chore: clear door_paths"
c2_drop="$(KIT_PROJECT_ROOT="$R2" bash "$KIT_DIR/lib/classify/lane-classify.sh" classify --files "deploy/macos/firewall.sh" "update helper" 2>/dev/null)"
[ "$c2_drop" = "normal" ] && ok "negative control: removing door_paths drops floor to normal" || no "removing door_paths: [$c2_drop]"

# 3. Fallback: legacy repokit.toml door_paths raises lane floor to full; kit.toml [repo].door_paths wins when both exist.
R3="$(newrepo)"
printf 'door_paths = ["ops/net.sh"]\n' > "$R3/repokit.toml"
git -C "$R3" add -A && git -C "$R3" commit -qm "chore: repokit.toml"
c3="$(KIT_PROJECT_ROOT="$R3" bash "$KIT_DIR/lib/classify/lane-classify.sh" classify --files "ops/net.sh" "tweak script" 2>/dev/null)"
[ "$c3" = "full" ] && ok "fallback: legacy repokit.toml door_paths raises lane floor to full" || no "repokit fallback: [$c3]"
printf '[repo]\ndoor_paths = ["sec/key.sh"]\n[dev.lanes]\nextra_hard_paths = "^pay/"\n' > "$R3/kit.toml"
git -C "$R3" add -A && git -C "$R3" commit -qm "chore: kit.toml overrides repokit.toml"
c3_new="$(KIT_PROJECT_ROOT="$R3" bash "$KIT_DIR/lib/classify/lane-classify.sh" classify --files "sec/key.sh" "tweak script" 2>/dev/null)"
c3_ext="$(KIT_PROJECT_ROOT="$R3" bash "$KIT_DIR/lib/classify/lane-classify.sh" classify --files "pay/x.go" "tweak script" 2>/dev/null)"
c3_old="$(KIT_PROJECT_ROOT="$R3" bash "$KIT_DIR/lib/classify/lane-classify.sh" classify --files "ops/net.sh" "tweak script" 2>/dev/null)"
if [ "$c3_new" = "full" ] && [ "$c3_ext" = "full" ] && [ "$c3_old" = "normal" ]; then
  ok "precedence: kit.toml [repo].door_paths wins over repokit.toml and unions with extra_hard_paths"
else
  no "precedence mismatch (new=$c3_new ext=$c3_ext old=$c3_old)"
fi

# 4. adopt.sh --refresh migrates .kit.toml -> kit.toml [dev.*] preserving [repo], and cleans 1-line @AGENTS.md shim under agents_only=true.
R4="$(newrepo)"
printf '[repo]\nprofile = "public-app"\ndoor_paths = ["infra/"]\n' > "$R4/kit.toml"
printf '[modules]\nboard = true\n[adopt]\nagents_only = true\n' > "$R4/.kit.toml"
printf '@AGENTS.md\n' > "$R4/CLAUDE.md"
git -C "$R4" add -A && git -C "$R4" commit -qm "chore: pre-migration"
bash "$KIT_DIR/lib/adopt.sh" --refresh "$R4" >/dev/null
if [ ! -e "$R4/.kit.toml" ] && [ ! -e "$R4/CLAUDE.md" ] \
  && grep -q '^\[repo\]' "$R4/kit.toml" && grep -q '^\[dev\.adopt\]' "$R4/kit.toml" \
  && bash "$KIT_DIR/lib/adopt.sh" --check "$R4" >/dev/null; then
  ok "adopt --refresh migrates .kit.toml into kit.toml preserving [repo], removes 1-line @AGENTS.md shim, --check passes"
else
  no "adopt --refresh end-to-end failed"
fi

# 5. Migration merges per key into an existing [dev.X] section: kit.toml wins, no legacy key is lost.
dget() { bash -c 'source "$1"; _kit_toml_get "$2" "$3" "$4"' _ "$KIT_DIR/lib/config/kit-config.sh" "$@"; }
for order in repo-first gate-first; do
  R5="$(newrepo)"
  if [ "$order" = repo-first ]; then
    printf '[repo]\nprofile = "public-app"\n\n[dev.gate]\ncommit_format = true\n' > "$R5/kit.toml"
  else
    printf '[dev.gate]\ncommit_format = true\n# lane_gates = false\n\n# repokit settings\n[repo]\nprofile = "public-app"\n' > "$R5/kit.toml"
  fi
  printf '[gate]\nlane_gates = true\nproof_of_done = true\ncommit_format = false\n' > "$R5/.kit.toml"
  git -C "$R5" add -A && git -C "$R5" commit -qm "chore: split config"
  bash "$KIT_DIR/lib/adopt.sh" --refresh "$R5" >/dev/null 2>&1
  got="lane=$(dget "$R5/kit.toml" dev.gate lane_gates) proof=$(dget "$R5/kit.toml" dev.gate proof_of_done) commit=$(dget "$R5/kit.toml" dev.gate commit_format)"
  hdrs="$(grep -c '^\[dev\.gate\]' "$R5/kit.toml")"
  repo_block="$(awk '/^\[/{r=($0=="[repo]"); next} r && /^[a-z]/' "$R5/kit.toml")"
  if [ ! -e "$R5/.kit.toml" ] && [ "$got" = "lane=true proof=true commit=true" ] && [ "$hdrs" = 1 ] \
    && [ "$repo_block" = 'profile = "public-app"' ]; then
    ok "migration ($order): per-key merge keeps lane_gates, proof_of_done, commit_format; [repo] untouched"
  else
    no "migration ($order): $got headers=$hdrs repo=[$repo_block]"
  fi
done

# Keys the readers union across both files stay unioned; a legacy lane `light` that was not in
# effect is not switched on; legacy exemption tables that were not in effect stay inert.
R6="$(newrepo)"
cat > "$R6/kit.toml" <<'TOML'
[dev.gate]
hard_path_canaries = ["src/a/login.ts"]

[dev.lanes]
extra_hard_paths = "^pay/"

[dev.lane.normal]
phases = ["spec", "build", "ship"]

[[dev.gate.hard_path_exempt]]
paths = ["tools/demo/*"]
kinds = ["auth"]
reason = "demo"
TOML
cat > "$R6/.kit.toml" <<'TOML'
[gate]
hard_path_canaries = [
  "src/b/login.ts",
]

[lanes]
extra_hard_paths = "^billing/"
default = "full"

[lane.normal]
phases = ["spec"]
light = ["spec"]

[[gate.hard_path_exempt]]
paths = ["lib/legacy/**"]
kinds = ["auth"]
reason = "legacy"
TOML
git -C "$R6" add -A && git -C "$R6" commit -qm "chore: both"
bash "$KIT_DIR/lib/adopt.sh" --refresh "$R6" >/dev/null 2>&1
can6="$(bash -c 'source "$1"; _kit_toml_get_array "$2" dev.gate hard_path_canaries' _ "$KIT_DIR/lib/config/kit-config.sh" "$R6/kit.toml" | tr '\n' ' ')"
if [ "$can6" = "src/a/login.ts src/b/login.ts " ] \
  && [ "$(dget "$R6/kit.toml" dev.lanes extra_hard_paths)" = '^pay/|^billing/' ] \
  && [ "$(dget "$R6/kit.toml" dev.lanes default)" = full ] \
  && [ -z "$(dget "$R6/kit.toml" dev.lane.normal light)" ] \
  && [ "$(grep -c '^\[\[dev\.gate\.hard_path_exempt\]\]' "$R6/kit.toml")" = 1 ] \
  && grep -q '^# .*lib/legacy' "$R6/kit.toml"; then
  ok "migration: canaries and extra_hard_paths union; inert legacy light and exemption stay inert"
else
  no "migration union: canaries=[$can6]"; cat "$R6/kit.toml"
fi

# 6. Exemption and canary loading ignores comments and reads canaries from both files.
exempt() { bash -c 'source "$1"; lane_hard_path_exempt "$2" HEAD' _ "$KIT_DIR/lib/gate/lane-data.sh" "$1" 2>/dev/null; }
R7="$(newrepo)"
# devkit own shape: unprefixed kit-root file that only mentions the keys in comments.
printf '[gate]\n# hard_path_canaries = ["src/billing/login.ts"]\n# [[gate.hard_path_exempt]]\nlane_gates = false # hard_path_exempt\n' > "$R7/kit.toml"
printf '[[gate.hard_path_exempt]]\npaths = ["lib/session/**"]\nkinds = ["auth"]\nreason = "tooling"\n' > "$R7/.kit.toml"
git -C "$R7" add -A && git -C "$R7" commit -qm "chore: comment-only kit.toml"
case "$(exempt "$R7")" in *"lib/session/**"*) ok "exempt: commented keys in kit.toml do not hide the .kit.toml exemption" ;; *) no "comment-only kit.toml hid the legacy exemption" ;; esac
own="$(exempt "$KIT_DIR")"
case "$own" in *"lib/session/**"*) ok "exempt: devkit own repo still exempts lib/session/**" ;; *) no "devkit own exemption: [$own]" ;; esac

R8="$(newrepo)"
printf '[[dev.gate.hard_path_exempt]]\npaths = ["src/billing/*"]\nkinds = ["auth"]\nreason = "demo"\n' > "$R8/kit.toml"
printf '[gate]\nhard_path_canaries = ["src/billing/login.ts"]\n' > "$R8/.kit.toml"
git -C "$R8" add -A && git -C "$R8" commit -qm "chore: mixed"
mixed="$(exempt "$R8")"
git -C "$R8" rm -q .kit.toml && git -C "$R8" commit -qm "chore: drop canary"
nocan="$(exempt "$R8")"
if [ -z "$mixed" ] && [ -n "$nocan" ]; then ok "exempt: mixed config still enforces the legacy canary"; else no "legacy canary dropped: mixed=[$mixed] nocan=[$nocan]"; fi

# The other direction: legacy exemption, canary declared in kit.toml [dev.gate].
R9="$(newrepo)"
printf '[dev.gate]\nhard_path_canaries = ["src/billing/login.ts"]\n' > "$R9/kit.toml"
printf '[[gate.hard_path_exempt]]\npaths = ["src/billing/*"]\nkinds = ["auth"]\nreason = "demo"\n' > "$R9/.kit.toml"
git -C "$R9" add -A && git -C "$R9" commit -qm "chore: mixed reverse"
rev9="$(exempt "$R9")"
[ -z "$rev9" ] && ok "exempt: a kit.toml canary refuses a legacy exemption glob" || no "kit.toml canary ignored: [$rev9]"

# A dotted top-level canary in kit.toml is not a readable declaration: refuse, never ignore it.
printf 'dev.gate.hard_path_canaries = ["src/billing/login.ts"]\n' > "$R9/kit.toml"
git -C "$R9" add -A && git -C "$R9" commit -qm "chore: dotted canary"
dot9="$(exempt "$R9")"
[ -z "$dot9" ] && ok "exempt: a dotted dev.gate canary outside a section refuses the exemption" || no "dotted canary ignored: [$dot9]"

# 7. repokit.toml is a hard path: one commit cannot drop a door and edit the protected file.
R10="$(newrepo)"
printf 'door_paths = ["ops/net.sh", "ops/other.sh"]\n' > "$R10/repokit.toml"
mkdir -p "$R10/ops"; echo a > "$R10/ops/net.sh"
git -C "$R10" add -A && git -C "$R10" commit -qm "chore: doors"
git -C "$R10" checkout -q -b feat/drop
printf 'door_paths = ["ops/other.sh"]\n' > "$R10/repokit.toml"; echo b > "$R10/ops/net.sh"
git -C "$R10" add -A && git -C "$R10" commit -qm "chore: drop door and edit"
f10="$(bash "$KIT_DIR/lib/classify/lane-classify.sh" floor "$R10" main 2>/dev/null)"
[ "$f10" = "full kit-config: repokit.toml" ] && ok "repokit.toml edit trips the full floor when a door is dropped with the edit" || no "repokit.toml floor: [$f10]"

# 8. A kit.toml-only diff still owes proof; a .kit.toml-only diff stays inert.
R11="$(newrepo)"
git -C "$R11" checkout -q -b feat/cfg
printf '[dev.gate]\nlane_gates = false\n' > "$R11/kit.toml"
git -C "$R11" add -A && git -C "$R11" commit -qm "chore: config"
p11="$(bash "$KIT_DIR/lib/gate/proof-ledger.sh" classify "$R11" main 2>/dev/null)"
[ -n "$p11" ] && [ "$p11" != inert ] && ok "proof: a kit.toml-only diff is not inert" || no "kit.toml-only classed [$p11]"

echo "---"
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
