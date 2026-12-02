#!/usr/bin/env bash
# test-lane-lower-via.sh -- only `start --amend --lower` (`| via=lane-lower`) may sanction a
# START-AMEND below the spec's Lane: header in lib/gate/lane-data.sh (lane_effective).
# Hand overrides (`via=hand`), other override writers (`via=plan|batch|inherit`), tag-less rows,
# intervening ledger lines, and malformed arrows must not lower the check lane.
#
# Run: bash tests/test-lane-lower-via.sh   (exit 0 = all green)

set -uo pipefail
export KIT_CONFIG_OPERATOR="${TMPDIR:-/tmp}/kit-no-operator.$$"
KIT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
GL="$KIT_DIR/lib/gate/gate-ledger.sh"

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1
trap 'rm -rf "$TMP_ROOT"' EXIT

export HOME="$TMP_ROOT/home"
export XDG_CONFIG_HOME="$TMP_ROOT/xdg-config"
export XDG_STATE_HOME="$TMP_ROOT/xdg-state"
export XDG_CACHE_HOME="$TMP_ROOT/xdg-cache"
export XDG_DATA_HOME="$TMP_ROOT/xdg-data"
export GIT_CONFIG_GLOBAL="$TMP_ROOT/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
export DWARVES_KIT_LOG_DIR="$TMP_ROOT/logs"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$DWARVES_KIT_LOG_DIR/runs"

RUNS="$DWARVES_KIT_LOG_DIR/runs"
SPECF="$TMP_ROOT/spec-full.md"
printf '# Spec: lane-lower-via\nStatus: DRAFT\nLane: full\n' > "$SPECF"

PASS=0
FAIL=0
check() {
  local label="$1" got="$2" want="$3"
  if [ "$got" = "$want" ]; then
    echo "  PASS $label"
    PASS=$((PASS + 1))
  else
    echo "  FAIL $label (got '$got', want '$want')"
    FAIL=$((FAIL + 1))
  fi
}

gl() { bash "$GL" "$@"; }
ck() { gl lane "$1" --spec "$SPECF" | cut -f4; }
legacy() {
  local rid="$1"
  shift
  printf '%s\n' "$@" > "$RUNS/$rid.log"
}

ST_FULL='2026-01-01T00:00:00Z | START | lane=full classified=full type=feature repo=r'
AM_TINY='2026-01-01T00:02:00Z | START-AMEND | lane=tiny classified=full type=feature repo=r'
AM_NORM='2026-01-01T00:02:00Z | START-AMEND | lane=normal classified=full type=feature repo=r'

echo "=== hand override of lane-lower cannot lower check lane ==="
gl start hand-bypass tiny full feature feature r >/dev/null 2>&1
gl override hand-bypass lane-lower "full -> tiny: hand override" >/dev/null 2>&1
gl start --amend hand-bypass tiny full feature feature r >/dev/null 2>&1
check "override lane-lower (via=hand) + start --amend tiny stays full" "$(ck hand-bypass)" "full"

gl start hand-spoof tiny full feature feature r >/dev/null 2>&1
gl override hand-spoof lane-lower "full -> tiny: spoof | via=lane-lower" >/dev/null 2>&1
gl start --amend hand-spoof tiny full feature feature r >/dev/null 2>&1
check "override lane-lower with forged trailing via=lane-lower stays full" "$(ck hand-spoof)" "full"

echo "=== non-lane-lower writer tags and tag-less rows cannot lower check lane ==="
for tag in "via=hand" "via=plan" "via=batch" "via=inherit"; do
  rid="tag-${tag#via=}"
  legacy "$rid" \
    "$ST_FULL" \
    "2026-01-01T00:01:00Z | GATE | lane-lower | override | full -> tiny: x | $tag" \
    "$AM_TINY"
  check "lane-lower row with $tag does not sanction amend" "$(ck "$rid")" "full"
done

legacy tag-none \
  "$ST_FULL" \
  "2026-01-01T00:01:00Z | GATE | lane-lower | override | full -> tiny: x" \
  "$AM_TINY"
check "tag-less lane-lower row reads as hand and does not sanction amend" "$(ck tag-none)" "full"

echo "=== adjacency and format checks on via=lane-lower rows ==="
legacy stale-gap \
  "$ST_FULL" \
  "2026-01-01T00:01:00Z | GATE | lane-lower | override | full -> tiny: x | via=lane-lower" \
  "2026-01-01T00:01:30Z | GATE | build | ran | ok" \
  "$AM_TINY"
check "intervening line clears pending lane-lower before START-AMEND" "$(ck stale-gap)" "full"

legacy no-arrow \
  "$ST_FULL" \
  "2026-01-01T00:01:00Z | GATE | lane-lower | override | tiny: x | via=lane-lower" \
  "$AM_TINY"
check "lane-lower row without arrow does not sanction amend" "$(ck no-arrow)" "full"

legacy wrong-target \
  "$ST_FULL" \
  "2026-01-01T00:01:00Z | GATE | lane-lower | override | full -> tiny: x | via=lane-lower" \
  "$AM_NORM"
check "lane-lower aimed at tiny does not sanction amend to normal" "$(ck wrong-target)" "full"

echo "=== sanctioned start --amend --lower still lowers check lane ==="
gl start ok-lower full full feature feature r >/dev/null 2>&1
gl start --amend --lower --reason "docs only" ok-lower tiny full feature feature r >/dev/null 2>&1
check "start --amend --lower --reason lowers full to tiny" "$(ck ok-lower)" "tiny"

gl start arrow-reason full full feature feature r >/dev/null 2>&1
gl start --amend --lower --reason "moved scope -> tiny doc" arrow-reason normal full feature feature r >/dev/null 2>&1
check "reason containing ' -> ' still resolves target lane normal" "$(ck arrow-reason)" "normal"

gl start pipe-reason full full feature feature r >/dev/null 2>&1
gl start --amend --lower --reason "doc only | no code" pipe-reason tiny full feature feature r >/dev/null 2>&1
check "reason containing ' | ' still recognizes trailing via=lane-lower" "$(ck pipe-reason)" "tiny"

gl start relift full full feature feature r >/dev/null 2>&1
gl start --amend --lower --reason "narrowed" relift normal full feature feature r >/dev/null 2>&1
gl start --amend relift bug full feature feature r >/dev/null 2>&1
check "later non-lower amend after lowering restores stricter header full" "$(ck relift)" "full"

echo "=== direct lane_effective source check ==="
DIRECT_BYPASS="$(bash -c 'source "$1/lib/gate/lane-data.sh"; lane_effective "$2" "$3" | cut -f4' _ "$KIT_DIR" "$RUNS/hand-bypass.log" "$SPECF")"
DIRECT_OK="$(bash -c 'source "$1/lib/gate/lane-data.sh"; lane_effective "$2" "$3" | cut -f4' _ "$KIT_DIR" "$RUNS/ok-lower.log" "$SPECF")"
check "direct lane_effective rejects hand-bypass" "$DIRECT_BYPASS" "full"
check "direct lane_effective accepts sanctioned lowering" "$DIRECT_OK" "tiny"

echo "---"
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
