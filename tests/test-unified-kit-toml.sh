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

echo "---"
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
