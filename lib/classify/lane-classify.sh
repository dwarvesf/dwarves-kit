#!/usr/bin/env bash
# kit-verb: classify floor | the diff floor: full when changed paths hit a hard path, else the size floor for the chosen lane
# kit-verb: classify risk | risk verdict for a task and its files: full when the lane is full or a full-lane flag fires
# lane-classify.sh -- deterministic task-type -> risk-lane classifier.
#
# Turns a one-line task description into one of the WORKFLOW.md risk lanes
# (tiny | normal | full | bug | backfill) so the intake path (/kit:assign) and the
# dispatch path (/kit:dispatch) can auto-choose the lane instead of relying on ad-hoc
# judgment. Pure bash + grep; no binary.
#
# Words never pick `full`. A hard-flag hit (or 4+ soft flags) returns the default lane
# ([lanes] default, normal) and prints one stderr `LANE-SUGGEST: full (<flags>)` line; with
# `--rid <rid>` it also writes a `lane-suggest` action to the run ledger. The operator assigns
# full. The floor for risk is the diff: `floor <root> [<base>]` returns `full` from changed
# file paths and added lines (migrations, auth, secrets, CI, kit config, data loss), and
# `--files` on classify applies the same path test.
#
# Flag-scoring model (absorbed from hoangnb24/repository-harness FEATURE_INTAKE, 2026-06-10;
# see this module's own flag-scoring design doc + docs/absorption/2026-06-10-repository-harness.md). Named risk flags
# are matched against the description:
#   - HARD-gate flags: any one hit -> a `full` SUGGESTION (mirrors the harness auto-escalate
#     list + the WORKFLOW full-lane triggers, PLUS a `kit-machinery` flag).
#   - SOFT flags: counted; 4+ -> a `full` suggestion, 2-3 -> `normal` (noted as near-full).
# `explain` prints which flags fired so a classification (and any override) is auditable, not a
# black box. This SUGGESTS a lane; it never blocks ("Detect, don't dictate").
#
# Precedence (first match wins): backfill > tiny > hard path in --files > bug > soft-count >
# default lane; hard-gate flags only add the suggestion. tiny stays above them so "a typo about
# auth" is still a typo; backfill stays first so a keyword inside a doc task (e.g. "write its
# AGENTS.md") does not escalate.
#
# The `check` subcommand adds the floor guard: given the lane actually CHOSEN
# plus the task text, it warns (advisory, exit 0) when the choice is lighter than the
# suggestion, so an under-sized full/bug task does not slip through /kit:assign unnoticed.
#
# Usage:
#   lane-classify.sh classify [--files "<paths>"] [--rid <rid>] "<desc>"  -> prints the lane, exit 0
#   lane-classify.sh explain  [--files ...] [--rid <rid>] "<desc>"   -> lane + reason + fired flags (+ suggest:)
#   lane-classify.sh check [--files ...] [--rid <rid>] <chosen-lane> "<desc>"  -> warn+log if chosen < floor, exit 0
#   lane-classify.sh risk [--files ...] [--rid <rid>] "<desc>"  -> `full` when the lane is full OR a full
#                                                            suggestion fired, else the lane: the answer for
#                                                            callers that use "full" as a risk signal
#   lane-classify.sh escalate <current-lane> <spec-file>  -> up-only spec->build re-classify
#                                                            (ESCALATE <cur> -> <heavier> | HOLD <cur>), exit 0
#   lane-classify.sh floor <root> [<base>]              -> `full <kind>: <path>` for the first hard-path hit
#                                                            in the base..HEAD diff, else nothing, exit 0.
#                                                            A new workflow file whose whole text matches the closed
#                                                            line grammar of _floor_workflow_additive is sized down
#                                                            too; every sized path writes one `floor-sized` line on
#                                                            stderr.
#                                                            A hit counts only for a non-doc file (.md,
#                                                            README or README.<text ext>, anything under docs/)
#                                                            whose hunks change more than comment or blank
#                                                            lines; see _floor_comment_only
#   lane-classify.sh deescalate <chosen-lane> [--rid <rid>] [--root <path>] [--base <ref>] [--floor <N>]
#                                                        -> down-only SHIP-time size nudge:
#                                                           advisory line + ledger action, never blocks, exit 0
#   lane-classify.sh lanes                              -> prints the 5 lane names
#   lane-classify.sh flags                              -> prints the flag names

set -euo pipefail

# Durable run-telemetry root: the LANE-CHECK downgrade writer below must land
# in the same durable dir lane-telemetry.sh reads from, or downgrades go split-brain
# (written to the legacy path, invisible to the migrated reader).
LC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_ROOT="$(cd "$LC_DIR/.." && pwd)"  # the lib/ dir; cross-subsystem siblings resolve as "$LIB_ROOT/<subsystem>/<file>"
# shellcheck source=lib/telemetry/kit-log-dir.sh
source "$LIB_ROOT/telemetry/kit-log-dir.sh" || { echo "FATAL: lib/telemetry/kit-log-dir.sh missing or unreadable" >&2; exit 1; }
# deescalate()'s ledger write only; no other verb in this file touches gate-ledger.
GATE_LEDGER="$LIB_ROOT/gate/gate-ledger.sh"
# The default lane and the extra hard paths come from kit.toml through the one lane-data reader.
# shellcheck source=lib/gate/lane-data.sh
source "$LIB_ROOT/gate/lane-data.sh" || { echo "FATAL: lib/gate/lane-data.sh missing or unreadable" >&2; exit 1; }

# Hard-gate flags (any hit -> full). name <-> regex, index-aligned.
_hard_name=(auth data-model audit-security external-provider public-contract weaken-validation kit-machinery)
_hard_re=(
  'auth[a-z]*|login|logout|password|jwt|\bsessions? (token|cookie|id|hijack|fixation|store|management|expiry)|(login|auth|user) sessions?\b|refresh token|permission|role[s]? (check|permission|grant|assignment)|role-based|rbac|tenant'
  'migrat|schema|data[ -]model|uniqueness|retention|data loss|delete[s]? .*data|drop (table|column)'
  'audit|privacy|sensitive data|access log|secret|(auth|access|refresh|api|bearer|session) token|token (leak|rotation|storage|refresh)|crypto|encrypt|\bsecurity\b|harden|vulnerab|exploit|injection|\bxss\b|\bcsrf\b|rate.?limit'
  'external (api|provider|service)|payment|billing|webhook (signature|secret|verif[a-z]*|auth[a-z]*|endpoint|handler)|provider sdk|email send'
  'api contract|response envelope|public (api|contract)|client[ -]visible|breaking change'
  'weaken[s]? .*validation|remove[s]? .*validation|disabl[a-z]* .*(check|guard|validation)'
  'hooks/|hooks\.json|\bhook(s)?\b.{0,30}(kit|machinery|enforcement|gate-ledger|ship-gate|lane-classify)|the kit.{0,30}\bhook(s)?\b|(disable|bypass|turn off|skip|remove)[a-z]*\b.{0,20}\bhook(s)?\b|\bhook(s)?\b.{0,20}(disable|bypass|turn off|skip|remove)|\bsafety\b.{0,15}\bhook(s)?\b|\bguard\b.{0,15}\bhook(s)?\b|gate-ledger|ship-gate|lane-classify|lane-telemetry|mega-merge|stack-merge|proof-ledger|kit-log-dir|orchestrate\.sh|role-classify|goal-drafts|proof-gate|task-type-classify|backlog\.sh|goal-registry|dispatch-gate|install\.sh|adopt\.sh|workflow\.md|adopt @|/?kit:adopt|adopt(s|ed|ing)? .{0,30}(agents?\.md|contract|kit|loader|marker|workflow|gate)|gate machinery|the kit.{0,12}(lane|gate|machinery|classifier)'
)
# Soft flags (counted; 4+ -> full, 2-3 -> normal-noted). name <-> regex, index-aligned.
_soft_name=(cross-platform existing-behavior weak-proof multi-domain concurrency)
_soft_re=(
  'cross[ -]platform|desktop.*mobile|native shell|deep link'
  'existing behavio|already (implemented|test-covered|shipped)|change[s]? .*(existing|current) behavio'
  'no tests?|missing tests?|untested|unclear test|weak (proof|coverage)'
  'multi[ -]domain|more than one .*domain|two domains'
  'concurren|race condition|\bparallel\b|locking|index\.lock'
)

# A name array out of sync with its regex array would mislabel `explain` output silently
# (review: parallel-array footgun). Fail loud at load instead.
[ "${#_hard_name[@]}" -eq "${#_hard_re[@]}" ] && [ "${#_soft_name[@]}" -eq "${#_soft_re[@]}" ] \
  || { echo "lane-classify: flag name/regex arrays are misaligned (bug)" >&2; exit 70; }

LANE=""; REASON=""; FIRED=""; SUGGEST=""; RID=""

# Edit-vs-mention signal. FILES = the change's touched files (space-
# separated); FILES_SET = 1 when the caller passed --files (even empty). Default: no files
# supplied -> the kit-machinery hard-gate keeps its legacy text-only behavior (a mention
# escalates), so nothing regresses for callers that pass none. Set per-invocation by
# _extract_files below; a fresh CLI process starts at the defaults.
FILES=""; FILES_SET=0; REMAIN=()

# Built-in hard paths (case-insensitive ERE over changed paths). Constants on purpose: no
# config file can remove one. `[lanes] extra_hard_paths` only adds.
# Liquibase changelog layouts (docs.liquibase.com: db.changelog-master.xml, db/changelog/ dir); a bare changelog-<date>.json is content.
_HP_migration='(^|/)(migrations?|migrate)/|(^|/)alembic/versions/|(^|/)drizzle/|(^|/)schema\.(sql|rb|prisma)$|(^|/)db\.changelog[^/]*\.(xml|ya?ml|json|sql)$|(^|/)changelog-master\.(xml|ya?ml|json|sql)$|(^|/)(db|liquibase)/([^/]+/)*([^/]*changelog[^/]*|changelog/[^/]+)\.(xml|ya?ml|json|sql)$'
_HP_auth='(^|/)(auth(entication|orization|orisation|n|z|[_-][a-z_-]*)?|oauth|rbac|permissions?|sessions?)(/|\.[a-z]+$)|(^|/)[^/]*(login|password|passwd|jwt)[^/]*$'
_HP_secret='(^|/)\.env(\.(local|dev|development|prod|production|staging|test))?$|(^|/)secrets?/|\.(pem|key|p12|pfx)$|(^|/)[^/]*credentials?[^/]*$'
_HP_ci='(^|/)\.github/'
_HP_infra='(^|/)Dockerfile[^/]*$|(^|/)[^/]*(iam|role|polic)[^/]*\.tf$|(^|/)(iam|policies)/[^/]*\.tf$'
# repokit.toml at the root feeds the door_paths floor, so one push cannot drop a door and edit behind it.
_HP_kitconfig='(^|/)\.?kit\.toml$|^repokit[.]toml$'
# Test paths never count as kind `auth` (every other kind still matches them). Fixed, case-sensitive,
# not configurable: a config hook here would be a second, unreviewed exemption path.
# The data-loss sqli carve-out keeps its own _HL_sqli_testpath below; neither list feeds the other.
_HP_testpath='(^|/)(tests|__tests__|fixtures|cases)/|\.(test|spec)\.[^/]+$'
# Added-line signatures for data loss, checked only in non-doc files. `truncate` counts as SQL:
# any use in a .sql file, or a statement-shaped `truncate <name>;` elsewhere. With
# KIT_FLOOR_SQLI_CARVEOUT=1 (the ship-gate only), _floor_sqli first blanks a canonical SQL injection
# literal that a test file loops over (`for x in "x'; <drop> table t;--"`); see _floor_sqli.
_HL_common='drop[[:space:]]+(table|column|database|schema)|deletemany\([[:space:]]*\{[[:space:]]*\}[[:space:]]*\)'
_HL_truncate_code='(truncate[[:space:]]+(table[[:space:]]+)?[a-z_."]+[[:space:]]*;|["'"'"'`][[:space:]]*truncate[[:space:]]+(table[[:space:]]+)?[a-z_."]+([^a-z0-9_."-]|$))'
# A CSS `truncate` utility in a class attribute (`className="truncate flex"`) is not SQL.
_HL_truncate_css='class(name)?[[:space:]]*=[[:space:]]*[{"'"'"'`]'
_HL_truncate_sql='(.*[^a-z_])?truncate[[:space:]]+(table[[:space:]]+)?[a-z_."]+'
# The sqli carve-out's own constants, matched on lowercased text. _HL_sqli_testpath is local to the
# carve-out: it is not _HP_testpath above, and no hard-path kind reads it. A `test-` or `test_`
# basename alone does not qualify: ops scripts such as `scripts/test-db-reset.sh` carry real SQL.
# Any bare `$` counts as a join: shell interpolates `"$q$b"` without braces.
_HL_sqli_payload='"[a-z0-9_]*'"'"';[[:space:]]*drop[[:space:]]+table[[:space:]]+[a-z0-9_]+;--"'
_HL_sqli_testpath='(^|/)(test|tests|spec|__tests__)/|(^|/)[^/]*(_test|\.test)\.[^/]+$'
_HL_sqli_ext='\.(py|sh|bash|js|ts|go|rb|rs|java|kt)$'
_HL_sqli_join='[+%]|[|][|]|\.format|fr?"|rf"|\$|#\{'

# _hp_re <kind> -- the built-in ERE for a hard-path kind.
_HP_KINDS="migration auth secret ci infra kit-config"
_hp_re() {
  case "$1" in
    migration) printf '%s' "$_HP_migration" ;; auth) printf '%s' "$_HP_auth" ;;
    secret) printf '%s' "$_HP_secret" ;; ci) printf '%s' "$_HP_ci" ;;
    infra) printf '%s' "$_HP_infra" ;;
    kit-config) printf '%s' "$_HP_kitconfig" ;;
  esac
}
_hp_is_test_path() { printf '%s\n' "$1" | grep -Eq -- "$_HP_testpath"; }
# The extra_hard_paths union, loaded once per process (each load reads config and shells out).
_EXTRA_LOADED=0; _EXTRA_LIST=""
_load_extras() {
  [ "$_EXTRA_LOADED" = 1 ] && return 0
  _EXTRA_LIST="$(lane_extra_hard_paths)"; _EXTRA_LOADED=1
}

# The [[gate.hard_path_exempt]] records for --files: one joined ERE per exemptable kind, read once per
# process at the real merge base of HEAD and the default branch, never HEAD or the working tree. With
# no merge base there is no exemption. A rejected config prints nothing here (the push shows it).
_EXEMPT_LOADED=0; _EXEMPT_AUTH=""; _EXEMPT_MIG=""
_load_exempt() {
  [ "$_EXEMPT_LOADED" = 1 ] && return 0
  _EXEMPT_LOADED=1
  local top base recs
  top="$(git -C "$(kit_config_project_dir)" rev-parse --show-toplevel 2>/dev/null)" || return 0
  base="$(git -C "$top" merge-base HEAD "$(_deesc_default_branch "$top")" 2>/dev/null)" || return 0
  [ -n "$base" ] || return 0
  recs="$(lane_hard_path_exempt "$top" "$base" 2>/dev/null)"
  _EXEMPT_AUTH="$(printf '%s\n' "$recs" | awk -F'\t' '$2 == "auth" { print $3 }' | paste -sd'|' -)"
  _EXEMPT_MIG="$(printf '%s\n' "$recs" | awk -F'\t' '$2 == "migration" { print $3 }' | paste -sd'|' -)"
}

# _path_kind <path> -- print the hard-path kind a changed path hits (first match), else nothing.
# Kind auth skips test paths and the auth entries; kind migration skips the migration entries; no
# other kind skips anything. Extras still apply.
_path_kind() {
  local f="$1" k extra
  _load_exempt
  for k in $_HP_KINDS; do
    case "$k" in
      auth) _hp_is_test_path "$f" && continue
            [ -n "$_EXEMPT_AUTH" ] && printf '%s\n' "$f" | grep -Eq -e "$_EXEMPT_AUTH" && continue ;;
      migration) [ -n "$_EXEMPT_MIG" ] && printf '%s\n' "$f" | grep -Eq -e "$_EXEMPT_MIG" && continue ;;
    esac
    if printf '%s\n' "$f" | grep -Eiq -- "$(_hp_re "$k")"; then printf '%s' "$k"; return 0; fi
  done
  _load_extras
  while IFS= read -r extra; do
    [ -n "$extra" ] || continue
    if printf '%s\n' "$f" | grep -Eiq -- "$extra"; then printf 'extra'; return 0; fi
  done <<< "$_EXTRA_LIST"
  return 0
}

# _files_hard_hit -- first `<kind>: <path>` among the --files paths, else nothing.
_files_hard_hit() {
  local f k _files=()
  IFS=' ' read -ra _files <<< "$FILES"
  _load_exempt
  for f in ${_files[@]+"${_files[@]}"}; do
    k="$(_path_kind "$f")"
    [ -n "$k" ] && { printf '%s: %s' "$k" "$f"; return 0; }
  done
  return 1
}

# _files_touch_machinery -- true if any touched file is under lib/ or hooks/ (the kit's
# enforcement layer). A FILE fact that separates an EDIT to a machinery lib from a mere
# textual MENTION of its basename; it feeds the kit-machinery SUGGESTION, not the lane.
_files_touch_machinery() {
  local f _files=()
  IFS=' ' read -ra _files <<< "$FILES"
  for f in ${_files[@]+"${_files[@]}"}; do
    case "$f" in
      lib/*|hooks/*|*/lib/*|*/hooks/*) return 0 ;;
    esac
  done
  return 1
}

# _extract_files "$@" -- pull optional `--files <list>` / `--files=<list>` and `--rid <rid>` /
# `--rid=<rid>` out of the args, set FILES + FILES_SET + RID, and leave the remaining
# (description) args in REMAIN. Anywhere in the arg list; each value is one shell word.
_extract_files() {
  FILES=""; FILES_SET=0; REMAIN=(); RID=""
  local a skip=""
  for a in "$@"; do
    if [ -n "$skip" ]; then
      case "$skip" in files) FILES="$a" ;; rid) RID="$a" ;; esac
      skip=""; continue
    fi
    case "$a" in
      --files)   FILES_SET=1; skip=files ;;
      --files=*) FILES_SET=1; FILES="${a#--files=}" ;;
      --rid)     skip=rid ;;
      --rid=*)   RID="${a#--rid=}" ;;
      *)         REMAIN+=("$a") ;;
    esac
  done
}

# _emit_suggest -- print the one-line LANE-SUGGEST (stderr) when classify_core set SUGGEST, and
# record it as a ledger action when a rid was given. Best effort: never fails the verb.
_emit_suggest() {
  [ -n "$SUGGEST" ] || return 0
  echo "LANE-SUGGEST: full ($SUGGEST); default stays $LANE; the operator assigns full with: gate-ledger.sh start --amend ${RID:-<rid>} full ..." >&2
  if [ -n "$RID" ]; then
    bash "$GATE_LEDGER" action "$RID" "lane-suggest full flags=$SUGGEST" >/dev/null 2>&1 || true
  fi
  return 0
}

# classify_core "<desc>" -- sets LANE, REASON, FIRED. The single source of truth both
# `classify` and `explain` read. Reads the FILES/FILES_SET globals for the edit-vs-mention
# discriminator; callers that don't set them get the legacy text-only path.
classify_core() {
  local lc def; lc="$(printf '%s' "$*" | tr '[:upper:]' '[:lower:]')"
  LANE=""; REASON=""; FIRED=""; SUGGEST=""
  def="$(lane_default)"

  # 1. backfill: brownfield operating-layer documentation (first, so an in-doc keyword like
  #    "write its AGENTS.md" does not pull the task into the kit-machinery hard-gate).
  if printf '%s' "$lc" | grep -qE 'backfill|operating[ -]layer|brownfield|document the existing|writes?\b.{0,12}(agents|claude)\.md'; then
    # A backfill phrase that ALSO carries a hard-gate subject ("write its AGENTS.md and disable
    # the safety hooks") must not be down-laned to backfill: it takes the default lane and
    # carries the full suggestion. The pure doc case carries no hard keyword and stays backfill.
    local j hb=""
    for j in "${!_hard_re[@]}"; do
      if printf '%s' "$lc" | grep -qE "${_hard_re[$j]}"; then hb="${hb:+$hb,}${_hard_name[$j]}"; fi
    done
    if [ -n "$hb" ]; then
      LANE="$def"; SUGGEST="$hb"; REASON="backfill phrase + hard-gate subject ($hb)"; FIRED="$hb"; return 0
    fi
    LANE=backfill; REASON="brownfield operating-layer docs"; FIRED=backfill; return 0
  fi

  # 2. tiny: pure cosmetic, regardless of subject (a typo about auth is still a typo).
  if printf '%s' "$lc" | grep -qE 'typo|whitespace|re-?word|copy[ -]?edit|comment|rename|formatting|one[ -]liner?|wording|doc(s)? fix|fix .*(typo|wording|comment)'; then
    LANE=tiny; REASON="pure cosmetic"; FIRED=tiny; return 0
  fi

  # 3. hard-gate flags -> a full SUGGESTION (never the lane). kit-machinery is a proxy for
  #    "touches the enforcement surface", a FILE fact: with --files the touched paths decide,
  #    not a description that merely names a basename; without --files a mention counts.
  #    A hard PATH in --files (migration, auth, secret, CI, kit config, extra) is a file fact
  #    too, and it is the one route to `full` from classify.
  local i hard=""
  if [ "$FILES_SET" = 1 ]; then
    local hit; hit="$(_files_hard_hit || true)"
    if [ -n "$hit" ]; then
      LANE=full; REASON="hard path in --files (${hit})"; FIRED="hard-path"; return 0
    fi
  fi
  for i in "${!_hard_re[@]}"; do
    if [ "${_hard_name[$i]}" = kit-machinery ] && [ "$FILES_SET" = 1 ]; then
      _files_touch_machinery && hard="${hard:+$hard,}kit-machinery"
      continue
    fi
    if printf '%s' "$lc" | grep -qE "${_hard_re[$i]}"; then hard="${hard:+$hard,}${_hard_name[$i]}"; fi
  done
  SUGGEST="$hard"

  # 3b. doc-bootstrap, deliberately AFTER the hard-gate pass:
  # markdown-only or doc-tree bootstrap work is tiny, but these anchors describe the
  # SUBJECT of the work, not a cosmetic surface, so a README about auth tokens or
  # gate machinery must let the hard-gate win first (review HIGH).
  if [ -z "$hard" ] && printf '%s' "$lc" | grep -qE 'markdown[ -]only|bootstrap .{0,40}(readme|notes|reading list|learning track)'; then
    LANE=tiny; REASON="doc bootstrap (markdown-only / doc-tree), no hard-gate subject"; FIRED=doc-bootstrap; return 0
  fi

  # 4. bug: a defect, not a new feature.
  if printf '%s' "$lc" | grep -qE '\bbug\b|regression|failing test|broken|crash|defect|hotfix|stack ?trace|exception|fix the|fix a |repro'; then
    LANE=bug; REASON="defect / regression${SUGGEST:+; hard-gate flag(s): $SUGGEST}"; FIRED="bug${SUGGEST:+ $SUGGEST}"; return 0
  fi

  # 5. soft-flag count: 4+ -> full, 2-3 -> normal (near-full), else default normal.
  local soft="" n=0
  for i in "${!_soft_re[@]}"; do
    if printf '%s' "$lc" | grep -qE "${_soft_re[$i]}"; then soft="$soft ${_soft_name[$i]}"; n=$((n + 1)); fi
  done
  local sl; sl="$(printf '%s' "${soft# }" | tr ' ' ',')"
  if [ "$n" -ge 4 ]; then
    LANE="$def"; SUGGEST="${SUGGEST:-$sl}"; REASON="$n soft flags (>=4):$soft"; FIRED="${soft# }"; return 0
  fi
  if [ "$n" -ge 2 ]; then LANE=normal; REASON="$n soft flags (2-3, near full):$soft"; FIRED="${soft# }"; [ -z "$hard" ] || FIRED="$hard ${soft# }"; return 0; fi
  if [ -n "$hard" ]; then LANE="$def"; REASON="hard-gate flag(s): $hard; default lane"; FIRED="${hard//,/ }"; return 0; fi
  LANE="$def"; REASON="bounded feature/fix (default)"; FIRED="${soft# }"; FIRED="${FIRED:-none}"; return 0
}

# Risk rank for the check verb and escalate. normal/bug/backfill share rank 2 (same ceremony
# weight); full is rank 3 and comes only from a hard path in the diff or from the operator
# assigning it, never from task words. An unrecognized lane returns -1 so lane_check can flag
# it distinctly.
lane_rank() {
  lane_rank_of "$1" || echo -1
}

# Advisory floor check: compare the lane a human/LLM CHOSE against the deterministic
# suggestion for the same text. Warn (stderr) + log (completeness.log) ONLY when the
# chosen lane is lighter than the floor. Never blocks; always exits 0 ("Detect, don't
# dictate"). This is the guard the classify-then-route audit found missing: classify
# suggests, but nothing caught an under-sized choice.
lane_check() {
  local chosen desc suggested cr sr log_dir desc_trunc
  chosen="${1:-}"; shift 2>/dev/null || true
  desc="$*"
  [ -n "$chosen" ] || { echo "usage: lane-classify.sh check <chosen-lane> \"<description>\"" >&2; return 64; }

  cr="$(lane_rank "$chosen")"
  if [ "$cr" -lt 0 ]; then
    echo "LANE-UNKNOWN: '$chosen' is not a lane (tiny|normal|full|bug|backfill); not checked" >&2
    return 0
  fi

  classify_core "$desc"
  suggested="$LANE"
  sr="$(lane_rank "$suggested")"
  _emit_suggest

  if [ "$cr" -lt "$sr" ]; then
    echo "LANE-DOWNGRADE: chosen=$chosen suggested=$suggested -- the task text matches a heavier lane; size up or say why" >&2
    desc_trunc="$(printf '%s' "$desc" | tr '\n' ' ' | cut -c1-100)"
    # NB (arch review): unlike the other 5 corpus libs (which migrate at load), lane-classify
    # migrates HERE, at the downgrade-write path -- classify/explain run far more often WITHOUT
    # a downgrade, so deferring the mkdir/stat to the actual write is a small deliberate win.
    kit_migrate_log_dir || true
    log_dir="$(kit_resolve_log_dir)"
    mkdir -p "$log_dir" 2>/dev/null || true
    printf '%s | LANE-CHECK | downgrade | chosen=%s suggested=%s | %s\n' \
      "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$chosen" "$suggested" "$desc_trunc" \
      >> "$log_dir/completeness.log" 2>/dev/null || true
  fi
  return 0
}

# Spec->build-boundary re-classification (refinement point 4, kit-hardening).
# `check` above compares the CHOSEN lane against the original
# task TEXT at intake; `escalate` compares the lane RECORDED at intake against the
# SPEC's own text at the point the spec is validated and build is about to start --
# the first point emergent scope (auth / data-model / migration the one-line task
# description never carried) is concrete. Up-only: a heavier spec-implied lane
# escalates; a same-or-lighter one HOLDS (the downgrade guard -- reuses lane_rank,
# same as lane_check, so a lighter re-class can never win). Advisory: prints the
# decision and exits 0 always ("Detect, don't dictate"; mid-flight never
# hard-blocks). It does NOT mutate the gate-ledger or the spec file itself -- the
# caller (commands/execute.md Prerequisites) does the recording on ESCALATE.
escalate() {
  local current="${1:-}" spec_file="${2:-}" cr spec_lane sr
  if [ -z "$current" ] || [ -z "$spec_file" ]; then
    echo "usage: lane-classify.sh escalate <current-lane> <spec-file>" >&2; return 64
  fi
  [ -f "$spec_file" ] || { echo "escalate: spec file '$spec_file' not found" >&2; return 64; }

  cr="$(lane_rank "$current")"
  if [ "$cr" -lt 0 ]; then
    echo "LANE-UNKNOWN: '$current' is not a lane (tiny|normal|full|bug|backfill); not checked" >&2
    return 0
  fi

  classify_core "$(cat "$spec_file")"
  spec_lane="$LANE"
  sr="$(lane_rank "$spec_lane")"

  if [ "$sr" -gt "$cr" ]; then
    printf 'ESCALATE %s -> %s\n' "$current" "$spec_lane"
  else
    printf 'HOLD %s\n' "$current"
    LANE="$current"
  fi
  _emit_suggest
  return 0
}

# --- ship-time de-escalation: the size-floor sibling of escalate() above. ---
# escalate() is TEXT-based and up-only, at the spec->build boundary. deescalate() is
# DIFF-SIZE-based and down-only, at the SHIP boundary: when the lane actually SHIPPED was
# normal/full but the final diff stayed under a changed-lines floor, this is a NUDGE for next
# time's classification habit, never a re-classification of the run that already shipped
# (mirrors quiz-gate.sh's always-exit-0, never-block posture). Only an escalated lane
# (normal/full) can ever be found "too heavy after all" -- tiny/bug/backfill never fire,
# mirroring lane_rank's "over-sizing is always safe" stance (nothing here ever calls a bug or
# backfill run oversized).
#
# Base resolution mirrors hooks/ship-gate.sh / lib/gate/coverage-delta.sh's _resolve_base
# (origin/HEAD symref -> origin/main -> main -> origin/master -> master).
_deesc_default_branch() {
  local root="$1" ref
  ref="$(git -C "$root" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)"
  if [ -n "$ref" ]; then printf '%s\n' "$ref"; return; fi
  local c
  for c in origin/main main origin/master master; do
    git -C "$root" rev-parse --verify -q "$c" >/dev/null 2>&1 && { printf '%s\n' "$c"; return; }
  done
  printf '%s\n' master
}
_deesc_resolve_base() {
  local root="$1" def
  def="$(_deesc_default_branch "$root")"
  git -C "$root" merge-base HEAD "$def" 2>/dev/null || git -C "$root" rev-parse HEAD 2>/dev/null || true
}

# Total added+deleted lines: committed base..HEAD + any uncommitted working-tree delta.
# DELIBERATELY a 2-source sum, NOT the 3-way union coverage-delta.sh/proof-ledger.sh use
# (base..HEAD + working-tree + --cached): `git diff HEAD` (working tree vs HEAD) already
# folds in the staged delta, so adding `--cached` again would double-count every staged line.
# That double-count is harmless for those two gates (it biases them toward MORE warnings,
# their safe direction); it would bias THIS gate the wrong way (under-nudging a genuinely
# small diff). See this module's own design doc for the full note.
# Optional extra args are git pathspecs appended after `.` (battery-gate.sh passes excludes).
_deesc_changed_lines() {
  local root="$1" base="$2" total=0 a d
  shift 2
  while IFS=$'\t' read -r a d _rest; do
    [ "$a" = "-" ] && a=0; [ "$d" = "-" ] && d=0
    total=$((total + a + d))
  done < <(
    { git -C "$root" diff --numstat "$base"..HEAD -- . "$@" 2>/dev/null
      git -C "$root" diff --numstat HEAD -- . "$@" 2>/dev/null
    } 2>/dev/null
  )
  printf '%s' "$total"
}

# Usage: deescalate <chosen-lane> [--rid <rid>] [--root <path>] [--base <ref>] [--floor <N>]
# ALWAYS exits 0. Prints nothing and writes nothing unless the lane is normal/full AND the
# diff is under the floor (LANE_DEESCALATE_FLOOR env var, default 20 -- see WORKFLOW.md
# "Lane x phase depth matrix" for the rationale). The --rid ledger write is best-effort
# (`|| true`): a write failure can never affect this command's own exit code.
deescalate() {
  local chosen="${1:-}"; shift 2>/dev/null || true
  [ -n "$chosen" ] || {
    echo "usage: lane-classify.sh deescalate <chosen-lane> [--rid <rid>] [--root <path>] [--base <ref>] [--floor <N>]" >&2
    return 64
  }
  local rid="" root="" base="" floor="${LANE_DEESCALATE_FLOOR:-20}"
  local a skip=""
  for a in "$@"; do
    if [ -n "$skip" ]; then
      case "$skip" in rid) rid="$a";; root) root="$a";; base) base="$a";; floor) floor="$a";; esac
      skip=""; continue
    fi
    case "$a" in
      --rid)     skip=rid ;;
      --rid=*)   rid="${a#--rid=}" ;;
      --root)    skip=root ;;
      --root=*)  root="${a#--root=}" ;;
      --base)    skip=base ;;
      --base=*)  base="${a#--base=}" ;;
      --floor)   skip=floor ;;
      --floor=*) floor="${a#--floor=}" ;;
    esac
  done

  # Lane guard: only normal/full can ever be found oversized for a small diff.
  case "$chosen" in normal|full) ;; *) return 0 ;; esac

  [ -n "$root" ] || root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
  [ -n "$base" ] || base="$(_deesc_resolve_base "$root")"
  [ -n "$base" ] || return 0   # no resolvable base (e.g. no commits yet) -- nothing to measure

  [[ "$floor" =~ ^[0-9]+$ ]] || floor=20

  local lines; lines="$(_deesc_changed_lines "$root" "$base")"
  [[ "$lines" =~ ^[0-9]+$ ]] || return 0

  if [ "$lines" -lt "$floor" ]; then
    printf 'LANE-DEESCALATE: shipped as %s but the diff stayed tiny-sized (%s changed line(s) < floor=%s); consider `tiny` lane next time\n' \
      "$chosen" "$lines" "$floor"
    if [ -n "$rid" ]; then
      bash "$GATE_LEDGER" action "$rid" "lane-deescalate chosen=$chosen lines=$lines floor=$floor verdict=misroute-tiny" >/dev/null 2>&1 || true
    fi
  fi
  return 0
}

# floor <root> [<base> [<head>]] -- the diff floor. Prints `full <kind>: <path>` for the first hit
# among the base..head changed paths and the ADDED lines (data loss), else nothing. Always exits 0.
# Paths come from `diff -z` with core.quotePath=false, so a non-ASCII name is matched as written and
# never as a quoted octal string. Renames are listed with --no-renames, so both sides count
# (as in lib/gate/proof-ledger.sh). Every kind is matched in ONE grep pass over the whole path
# list and the added lines are scanned in ONE pass, so the cost stays flat as the diff grows (the
# hook has a short timeout that fails open). The project's lane data is read from <root>.
_DOC_AWK='cur ~ /\.(md|markdown|txt|rst|adoc)$/ || cur ~ /(^|\/)docs\//'
# A floor that cannot run its own tools must not answer "no hit": print a hit instead.
_floor_tools_ok() {
  local t
  # every external command the floor verb's code path runs, read from its functions and the config readers
  for t in git awk sed tr grep wc head cut cmp mktemp cp mv rm cat sort paste basename env; do
    command -v "$t" >/dev/null 2>&1 || { printf 'full tools-missing: %s\n' "$t"; return 1; }
  done
  return 0
}
floor() {
  local root="${1:-}" base="${2:-}" head="${3:-HEAD}" tmp
  [ -n "$root" ] || { echo "usage: lane-classify.sh floor <root> [<base> [<head>]]" >&2; return 64; }
  _floor_tools_ok || return 0   # prints `full tools-missing: <name>` itself
  export KIT_PROJECT_ROOT="$root"
  export GIT_NO_REPLACE_OBJECTS=1   # a `git replace` ref must not change what any floor read sees
  [ -n "$base" ] || base="$(_deesc_resolve_base "$root")"
  [ -n "$base" ] || return 0
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || { printf 'full tools-missing: tmpdir\n'; return 0; }
  _floor_scan "$root" "$base" "$head" "$tmp"
  rm -rf "$tmp"   # the scratch dir this call made; no RETURN trap, which would outlive the function
  return 0
}
# Every git call in the scan is pinned against config and attributes an attacker controls: no
# color codes, no external diff or textconv, `--text` so a committed `-diff` attribute cannot make
# a file binary, fixed a/ b/ prefixes so `diff.noprefix` and `diff.dstPrefix` cannot rename a path
# into docs/, and no attributes file.
_floor_git() {
  local root="$1"; shift
  env -u GIT_EXTERNAL_DIFF git --no-replace-objects -C "$root" -c core.quotePath=false -c color.diff=false -c color.ui=false \
    -c diff.noprefix=false -c diff.mnemonicPrefix=false -c diff.renames=false -c diff.external= \
    -c core.attributesFile=/dev/null "$@"
}
# _floor_blank <tmp> <kind> <short-sha>: writes $tmp/pl_<kind>, the path list with this kind's exempt
# paths blanked (blank lines, never deleted, so line numbers and the submodule index stay valid). The
# exempt paths are those matched by an entry of this kind in $tmp/recs (the lowest entry number wins)
# and, for kind auth, test paths that no entry covers. Each blanked path the kind's pattern would have
# hit is named on stderr, once, as one TAB line with the path last (a path cannot forge a field):
#   floor-exempt <kind> entry <n> <globs> <reason> <short-sha> <path>
#   floor-exempt auth test-path - built-in test-path default - <path>
# A kind with no records runs no entry grep, and no pattern is ever empty.
_floor_blank() {
  local tmp="$1" k="$2" short="$3" n ere re
  local list="$tmp/paths"
  re="$(_hp_re "$k")"
  : > "$tmp/m_$k"
  while IFS=$'\t' read -r n _ ere _; do
    grep -nE -e "$ere" "$tmp/paths" 2>/dev/null | cut -d: -f1 | awk -v n="$n" '{ print $1 "\t" n }' >> "$tmp/m_$k" || true
  done < <(awk -F'\t' -v k="$k" '$2 == k' "$tmp/recs")
  if [ -s "$tmp/m_$k" ]; then
    awk -F'\t' '!s[$1]++' "$tmp/m_$k" > "$tmp/mm_$k"
    awk -F'\t' 'NR==FNR { n[$1] = $2; next } { print ((FNR in n) ? "" : $0) }' "$tmp/mm_$k" "$tmp/paths" > "$tmp/pl_$k"
    awk -F'\t' -v np="$tmp/en_$k" -v pp="$tmp/ep_$k" 'NR==FNR { n[$1] = $2; next } (FNR in n) { print n[FNR] > np; print $0 > pp }' "$tmp/mm_$k" "$tmp/paths"
    list="$tmp/pl_$k"
    grep -Ein -e "$re" "$tmp/ep_$k" 2>/dev/null | cut -d: -f1 > "$tmp/ei_$k" || true
    awk -F'\t' -v k="$k" -v s="$short" '
      FILENAME == ARGV[1] { if ($2 == k) { g[$1] = $4; r[$1] = $5 } next }
      FILENAME == ARGV[2] { hit[$1] = 1; next }
      FILENAME == ARGV[3] { nn[FNR] = $0; next }
      (FNR in hit) { print "floor-exempt\t" k "\tentry " nn[FNR] "\t" g[nn[FNR]] "\t" r[nn[FNR]] "\t" s "\t" $0 }
    ' "$tmp/recs" "$tmp/ei_$k" "$tmp/en_$k" "$tmp/ep_$k" >&2
  fi
  if [ "$k" = auth ]; then
    grep -nE -e "$_HP_testpath" "$list" 2>/dev/null | cut -d: -f1 > "$tmp/tlines" || true
    if [ -s "$tmp/tlines" ]; then
      awk 'NR==FNR { x[$1] = 1; next } { print ((FNR in x) ? "" : $0) }' "$tmp/tlines" "$list" > "$tmp/pl_auth.t"
      awk 'NR==FNR { x[$1] = 1; next } (FNR in x)' "$tmp/tlines" "$list" | grep -Ei -e "$re" 2>/dev/null \
        | awk '{ print "floor-exempt\tauth\ttest-path\t-\tbuilt-in test-path default\t-\t" $0 }' >&2 || true
      mv -f "$tmp/pl_auth.t" "$tmp/pl_auth"
    fi
  fi
  [ -f "$tmp/pl_$k" ] || cp "$tmp/paths" "$tmp/pl_$k"
}
# _floor_find <tmp> <links>: print "<line><TAB><kind>" for the first path-list hit over every hard-path
# kind, the extras and the first submodule, else nothing. Earliest line wins; ties go to the earlier kind.
_floor_find() {
  local tmp="$1" links="$2" best=0 bestkind="" k re hit num list
  for k in $_HP_KINDS; do
    re="$(_hp_re "$k")"
    case "$k" in auth|migration) list="$tmp/pl_$k" ;; *) list="$tmp/paths" ;; esac
    hit="$(grep -Ein -m1 -e "$re" "$list" 2>/dev/null | head -1)" || hit=""
    num="${hit%%:*}"
    if [ -n "$hit" ] && { [ "$best" = 0 ] || [ "$num" -lt "$best" ]; }; then best="$num"; bestkind="$k"; fi
  done
  _load_extras
  if [ -n "$_EXTRA_LIST" ]; then
    printf '%s\n' "$_EXTRA_LIST" > "$tmp/extra"
    hit="$(grep -Ein -m1 -f "$tmp/extra" "$tmp/paths" 2>/dev/null | head -1)" || hit=""
    num="${hit%%:*}"
    if [ -n "$hit" ] && { [ "$best" = 0 ] || [ "$num" -lt "$best" ]; }; then best="$num"; bestkind="extra"; fi
  fi
  if [ -n "$links" ]; then
    num="$links"
    if [ "$best" = 0 ] || [ "$num" -lt "$best" ]; then best="$num"; bestkind="submodule"; fi
  fi
  [ "$best" = 0 ] || printf '%s\t%s\n' "$best" "$bestkind"
}
# _floor_drop <tmp> <n>: blank line n in the path list and in both exemption-filtered copies.
_floor_drop() {
  local tmp="$1" n="$2" f
  for f in paths pl_auth pl_migration; do
    [ -f "$tmp/$f" ] || continue
    awk -v n="$n" 'FNR == n { print ""; next } { print }' "$tmp/$f" > "$tmp/$f.d" && mv -f "$tmp/$f.d" "$tmp/$f"
  done
}
# _floor_comment_only <root> <base> <head> <tmp> <n> <kind>: true when the file on path-list line n changed
# nothing but comment or blank lines. Fails safe (false, the floor stands) for anything it cannot prove: a
# submodule, a symlink, a path that matches the secret pattern (whatever kind won), a file type with no known `#`
# comment syntax (only shell, python, toml, yaml, terraform and Dockerfile-named files qualify), a file that
# holds a heredoc, triple-quote or YAML block-scalar opener (a `#` line there may be data), a backslash
# continuation next to the change, a mode change, a binary diff, an empty or unparsable diff. A `#!` line, a
# parser-steering comment (Dockerfile directive, coding or modeline tag) and a scanner-suppression comment
# (nosec, noqa, shellcheck, and the like) are code. A change within the first three lines of a file that
# carries a shebang, coding cookie or Dockerfile directive there keeps the floor, because such a line only
# works at the top. A change group must follow a comment, the top of the file, or a blank line that follows one.
_FLOOR_DATA_OPENER='<<|"""|'"'''"'|(^|[[:space:]:-])[|>][0-9+-]*[[:space:]]*(#.*)?$'
# Lines whose position matters: a shebang, a coding cookie, a Dockerfile directive, an emacs modeline.
_FLOOR_DIRECTIVE='^#!|coding[:=]|-\*-|^#[[:space:]]*(syntax|escape|check)[[:space:]]*='
_floor_comment_only() {
  local root="$1" base="$2" head="$3" tmp="$4" n="$5" kind="$6" path rev dirhead=0
  [ "$kind" != submodule ] || return 1
  grep -qx -e "$n" "$tmp/nosoft" 2>/dev/null && return 1
  path="$(sed -n "${n}p" "$tmp/paths")"
  [ -n "$path" ] || return 1
  # The winning kind is only the first match; a path that ALSO matches the secret pattern never qualifies.
  printf '%s\n' "$path" | grep -Eiq -- "$(_hp_re secret)" && return 1
  case "${path##*/}" in
    *.sh|*.bash|*.zsh|*.py|*.toml|*.yml|*.yaml|*.tf|Dockerfile|*.dockerfile) ;;
    *) return 1 ;;
  esac
  # A `#` line can be data: a heredoc body, a triple-quoted string, a YAML block scalar. Any such opener in
  # either image of the file keeps the floor; so does a backslash continuation (checked on the diff below).
  # A directive in the first three lines of either image (shebang, coding cookie, Dockerfile directive) is
  # position-sensitive: a change that touches those lines is code (checked in the awk below).
  for rev in "$base" "$head"; do
    _floor_git "$root" show "$rev:$path" 2>/dev/null | grep -aEq -e "$_FLOOR_DATA_OPENER" && return 1
    _floor_git "$root" show "$rev:$path" 2>/dev/null | head -3 | grep -aEiq -e "$_FLOOR_DIRECTIVE" && dirhead=1
  done
  _floor_git "$root" diff --no-renames --no-ext-diff --no-textconv --text --no-color -U2 --src-prefix=a/ --dst-prefix=b/ "$base" "$head" -- ":(literal)$path" > "$tmp/cdiff" 2>/dev/null || return 1
  [ -s "$tmp/cdiff" ] || return 1
  # A NUL byte means binary: bash 3.2 drops NULs in a substitution and awk may too, so test the file itself.
  LC_ALL=C tr -d '\0' < "$tmp/cdiff" | cmp -s - "$tmp/cdiff" || return 1
  # Every change group (a run of + and - lines) must start right after a comment line, the top of the file, or
  # a blank line that itself follows a comment, a blank line or the top. A `#` or blank line that follows a
  # code or data line may sit inside a quoted string, a continuation or a bracket, where it is not a comment.
  awk -v dirhead="$dirhead" '
    function kind(t) { return t ~ /^[[:space:]]*#/ ? "cm" : (t ~ /^[[:space:]]*$/ ? "bl" : "code") }
    function steer(t) { return t ~ /^[[:space:]]*#!/ || t ~ /coding[:=]|-\*-/ || t ~ /^[[:space:]]*#[[:space:]]*(syntax|escape|check)[[:space:]]*=/ }
    /^@@ / { body = 1; p1 = p2 = "none"; split($2, o, /[-,]/); split($3, w, /[+,]/)
      atop = (o[2] + 0 <= 1 && w[2] + 0 <= 1); ol = o[2] + 0; nl = w[2] + 0; next }
    !body && /^(old mode|new mode|Binary files|GIT binary patch|rename |copy |similarity )/ { bad = 1; next }
    !body { next }
    /^\\/ { next }
    /^ / { c = substr($0, 2); if (c ~ /\\$/ || steer(c)) bad = 1; p2 = p1; p1 = kind(c); ol++; nl++; next }
    /^[-+]/ { c = substr($0, 2); changed++
      if (p1 != "chg") {
        if (dirhead && (ol <= 3 || nl <= 3)) bad = 1
        ok = (p1 == "cm") || (p1 == "none" && atop) || (p1 == "bl" && (p2 == "cm" || p2 == "bl" || (p2 == "none" && atop)))
        if (!ok) bad = 1
      }
      p2 = p1; p1 = "chg"
      if ($0 ~ /^-/) ol++; else nl++
      if (c ~ /\\$/ || steer(c) || c !~ /^[[:space:]]*(#.*)?$/) bad = 1
      # comments that switch a scanner off are code
      lc = tolower(c)
      if (lc ~ /ignore|disable|skip|suppress|allowlist|nolint|nosec|noqa|nosemgrep|nosonar|tfsec|tflint|checkov|trivy|kics|hadolint|shellcheck|pylint|lgtm|codeql|trufflehog|gitleaks|pragma|lint:|type:/) bad = 1 }
    END { exit (bad || !changed) ? 1 : 0 }' "$tmp/cdiff"
}
# _floor_sized_note <kind> <rule> <reason> <path>: one TAB line on stderr for every path the floor sizes down,
# path last (a path cannot forge a field). ship-rules.sh relays it as an advisory and a SIZED log line.
_floor_sized_note() {
  printf 'floor-sized\t%s\t%s\t-\t%s\t-\t%s\n' "$1" "$2" "$3" "$4" >&2
}
# The added-workflow rule. A new workflow file is sized down only when its WHOLE text matches a closed line
# grammar: a line that matches no production keeps the floor, so the grammar only has to be right about the
# lines it admits. Every check below is one line tagged `# chk:<id>`, so a test can switch one finding's
# checks off and watch its rows go red. The grammar program prints the lowercased names the file defines.
read -r -d '' _WF_GRAMMAR <<'AWK' || true
function bad(m) { print "refuse line " NR ": " m > "/dev/stderr"; failed = 1; exit 1 }
function ign(m) { }
function okname(v,   l) { l = tolower(v); return (v ~ /^[A-Za-z0-9][A-Za-z0-9 ._-]*$/ && v !~ / $/ && l !~ /^(y|n|yes|no|on|off|true|false|null)$/ && v !~ /^[0-9._]+$/) }
function stepend() { if (ns > 0 && (sk["run"] + sk["uses"]) != 1) bad("a step needs exactly one of run and uses") }
function jobend() { if (!injob) return; stepend(); if (!jk["runs-on"] || !jk["steps"] || ns == 0) bad("a job needs runs-on and one step") }
function once(a, k) { if (a[k]++) bad("duplicate key " k) }
function stepkey(t,   v) {
  wopen = 0
  if (t == "with:") { once(sk, "with"); wopen = 1; split("", wk); return }
  if (t == "run: |") { once(sk, "run"); inblk = 1; blkn = 0; return }
  if (t ~ /^run: /) { v = substr(t, 6); if (v !~ /^[A-Za-z0-9._\/-][A-Za-z0-9 ._\/=+,@"'$()&|;<>*-]*$/) bad("run value"); once(sk, "run"); return }
  if (t ~ /^uses: /) {
    if (t !~ /^uses: actions\/(checkout|setup-[A-Za-z0-9_-]+)@[0-9a-f]+$/) bad("action outside the allow list")   # chk:PIN
    v = t; sub(/^.*@/, "", v)
    if (length(v) != 40) bad("action pin")   # chk:F4 PIN
    once(sk, "uses"); return
  }
  if (t ~ /^name: /) { v = substr(t, 7); if (!okname(v)) bad("step name"); once(sk, "name"); return }
  if (t ~ /^shell: (bash|sh)$/) { once(sk, "shell"); return }
  if (t ~ /^working-directory: [A-Za-z0-9][A-Za-z0-9 ._\/-]*$/) { once(sk, "working-directory"); return }
  bad("step key outside the grammar")
}
function top(t,   v) {
  sec = ""
  if (t ~ /^name: /) { v = substr(t, 7); if (!okname(v)) bad("workflow name"); once(seen, "name"); names[tolower(v)] = 1; return }
  if (t == "on:") { once(seen, "on"); sec = "on"; return }
  if (t == "permissions: {}") { once(seen, "permissions"); permok = 1; return }
  if (t == "permissions:") { once(seen, "permissions"); sec = "perm"; return }
  if (t == "jobs:") { once(seen, "jobs"); sec = "jobs"; return }
  bad("top-level line outside the grammar")   # chk:F2
}
function onl(ind, t,   e, k) {
  if (ind == 2) {
    if (t !~ /^(push|pull_request|workflow_dispatch):$/) bad("event outside the closed list")   # chk:F2
    e = substr(t, 1, length(t) - 1); once(evs, e); evt = e; nev++; lst = ""; split("", ek); return
  }
  if (ind == 4) {
    if (evt != "push" && evt != "pull_request") bad("filter under an event that takes none")   # chk:F2
    if (t !~ /^(branches|paths):$/) bad("event key outside the grammar")   # chk:F2
    k = substr(t, 1, length(t) - 1); once(ek, k); lst = k; return
  }
  if (ind == 6) {
    if (lst == "") bad("list item without a key")   # chk:F2
    if (t !~ /^- [A-Za-z0-9._\/][A-Za-z0-9._\/*-]*$/) bad("list item")   # chk:F2
    return
  }
  bad("indent in the on block")   # chk:F2
}
function jobl(ind, t,   v) {
  if (ind == 2) {
    jobend()
    if (t !~ /^[A-Za-z0-9][A-Za-z0-9_-]*:$/) bad("job key")
    v = substr(t, 1, length(t) - 1)
    if (!okname(v)) bad("job key is boolean-like or numeric")
    once(jobs, tolower(v)); names[tolower(v)] = 1; nj++; injob = 1; insteps = 0; ns = 0; wopen = 0; split("", jk); split("", sk)
    return
  }
  if (!injob) bad("line outside a job")
  if (ind == 4) {
    stepend(); insteps = 0; wopen = 0
    if (t == "steps:") { once(jk, "steps"); insteps = 1; return }
    if (t ~ /^name: /) { v = substr(t, 7); if (!okname(v)) bad("job name"); once(jk, "name"); names[tolower(v)] = 1; return }   # chk:F3
    if (t ~ /^runs-on: /) { v = substr(t, 10); if (v !~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/ && v !~ /^\[self-hosted(, [A-Za-z0-9][A-Za-z0-9._-]*)*\]$/) bad("runs-on"); once(jk, "runs-on"); return }
    if (t ~ /^timeout-minutes: [0-9]+$/ && length(t) <= 21) { once(jk, "timeout-minutes"); return }
    bad("job key outside the grammar")   # chk:F4
  }
  if (ind == 6) {
    if (!insteps) bad("step outside steps")
    if (t !~ /^- [^ ]/) bad("step marker")
    stepend(); ns++; split("", sk); stepkey(substr(t, 3)); return
  }
  if (ind == 8) { if (!insteps || ns == 0) bad("step key outside a step"); stepkey(t); return }
  if (ind == 10) {
    if (!wopen) bad("deep line outside with")
    if (t !~ /^[A-Za-z0-9_-]+: [A-Za-z0-9][A-Za-z0-9 ._\/-]*$/) bad("with entry")
    v = t; sub(/:.*$/, "", v); once(wk, v); return
  }
  bad("indent in the jobs block")
}
{
  if (NR > 200) bad("more than 200 lines")
  line = $0
  if (line !~ /^[ -~]*$/) bad("byte outside printable ASCII")   # chk:F1
  if (index(line, "\\")) bad("backslash")   # chk:F1
  if (index(line, "${{")) bad("expression")   # chk:F3
  if (line ~ / $/) bad("trailing space")
  if (inblk) {
    if (line == "") next
    match(line, /^ */)
    if (RLENGTH >= 10 && (blkn > 0 || RLENGTH == 10)) { blkn++; next }
    if (blkn == 0) bad("empty or oddly indented block scalar")
    inblk = 0
  }
  if (line == "") next
  if (line ~ /^ *#/) next
  match(line, /^ */); ind = RLENGTH; t = substr(line, ind + 1)
  if (ind % 2) bad("odd indent")
  if (ind == 0) { top(t); next }
  if (sec == "on") { onl(ind, t); next }
  if (sec == "perm") { if (ind == 2 && t == "contents: read" && !permc) permc = 1; else bad("permissions entry outside the grammar"); next }   # chk:PERM
  if (sec == "jobs") { jobl(ind, t); next }
  bad("indented line outside a section")
}
END {
  if (failed) exit 1
  if (inblk && blkn == 0) bad("empty block scalar")
  jobend()
  if (!seen["name"] || !seen["on"] || !seen["jobs"] || !seen["permissions"] || !(permok || permc)) bad("a required section is missing")   # chk:F2 PERM EMPTY
  if (nev < 1 || nj < 1) bad("no event or no job")   # chk:EMPTY
  for (n in names) print n
}
AWK
# The base workflows are files we do not control, so each is read by "anything we cannot classify keeps the
# floor". The program prints one lowercased glob per name that could become a check name (the workflow name,
# each job key, each job-level `name:`; each `${{ ... }}` becomes `*`) and exits 3 on the first line it cannot
# classify: a `workflow_run` anywhere, a document marker, a tab, a top-level line that is not a plain key, an
# inline `jobs:`, a quoted or complex key, a job key that is not `[A-Za-z0-9_-]+:`, a job-level `uses:`, a name
# value that is empty, a block or folded scalar, an anchor, an alias, a tag or a flow value.
read -r -d '' _WF_BASECHECK <<'AWK' || true
BEGIN { pend = -1; jl = -1; pl = -1 }
function unsafe(m) { print "unclassifiable base line " NR ": " m > "/dev/stderr"; failed = 1; exit 3 }
function ign(m) { }
function add(v,   p, n, seg) {
  gsub(/^ +| +$/, "", v); if (v == "") return
  out[v] = 1
  p = index(v, " ("); if (p > 0) out[substr(v, 1, p - 1)] = 1
  n = split(v, seg, " / "); if (n > 1) out[seg[n]] = 1
}
function glob(v,   o, i, j) {
  o = ""
  while ((i = index(v, "${{")) > 0) {
    j = index(substr(v, i), "}}")
    if (j == 0) unsafe("unterminated expression")   # chk:R3
    o = o substr(v, 1, i - 1) "*"; v = substr(v, i + j + 1)
  }
  o = o v
  if (index(o, "}}") || index(o, "${{")) unsafe("an expression the glob could not absorb")   # chk:R9
  return o
}
function nameval(raw,   v, c) {
  v = raw; sub(/ +#.*$/, "", v); gsub(/^ +| +$/, "", v)
  if (v == "") unsafe("empty name value")   # chk:R3
  c = substr(v, 1, 1)
  if (c ~ /[|>&*!{\[%@`?]/) unsafe("name value shape")   # chk:R3
  if (c == "\"" || c == "'") {
    if (length(v) < 2 || substr(v, length(v)) != c) unsafe("quoted name")   # chk:R3
    v = substr(v, 2, length(v) - 2)
    if (index(v, "\\") || index(v, c)) unsafe("escape in a quoted name")   # chk:R3
  }
  if (index(v, ": ")) unsafe("mapping inside a name")   # chk:R3
  add(glob(v))
}
{
  l = $0; sub(/\r$/, "", l); lo = tolower(l)
  if (index(lo, "workflow_run")) unsafe("workflow_run")   # chk:R2
  if (index(l, "\t")) unsafe("tab")   # chk:R3
  if (l == "---" || l ~ /^--- / || l ~ /^\.\.\./) unsafe("document marker")   # chk:R3
  if (l ~ /^ *$/ || l ~ /^ *#/) next
  match(l, /^ */); ind = RLENGTH; t = substr(lo, ind + 1)
  if (pend >= 0) { if (ind > pend) unsafe("a name value continues on the next line"); pend = -1 }   # chk:R8
  if (t ~ /^["'?&*!{\[]/) unsafe("key shape")   # chk:R3
  if (ind == 0) {
    injobs = 0
    if (t !~ /^[a-z_][a-z0-9_-]*:/) unsafe("top-level shape")   # chk:R3
    if (t ~ /^jobs:/) { if (t !~ /^jobs: *(#.*)?$/) unsafe("inline jobs"); injobs = 1; jl = -1; pl = -1; next }   # chk:R3
    if (t ~ /^name:/) { nameval(substr(t, 6)); pend = ind }
    next
  }
  if (!injobs) next
  if (jl < 0) jl = ind
  if (ind < jl) unsafe("dedent inside jobs")   # chk:R3
  if (ind == jl) {
    if (t !~ /^[a-z0-9_-]+: *(#.*)?$/) unsafe("job key shape")   # chk:R3
    id = t; sub(/:.*$/, "", id); add(id); pl = -1; next
  }
  if (pl < 0) pl = ind
  if (ind == pl) {
    if (t !~ /^(- [^ ]|[a-z0-9_-]+ *:)/) unsafe("job property shape")   # chk:R3
    if (t ~ /^uses *:/) unsafe("job-level uses")   # chk:R3
    if (t ~ /^name *:/) { v = t; sub(/^name *:/, "", v); nameval(v); pend = ind }
  }
}
END { if (failed) exit 3; for (v in out) print v }
AWK
# The collision test: every glob in the first file against every new name in the second. A glob is a literal
# with `*` for each base expression; a bare `*` matches every name, so the floor stands. Exit 3 on a match.
read -r -d '' _WF_GLOBMATCH <<'AWK' || true
function gmatch(s, p,   n, parts, i, pos) {
  n = split(p, parts, "*")
  if (n == 1) return s == p
  if (substr(s, 1, length(parts[1])) != parts[1]) return 0
  s = substr(s, length(parts[1]) + 1)
  if (length(s) < length(parts[n]) || (parts[n] != "" && substr(s, length(s) - length(parts[n]) + 1) != parts[n])) return 0
  s = substr(s, 1, length(s) - length(parts[n]))
  for (i = 2; i < n; i++) { pos = index(s, parts[i]); if (pos == 0) return 0; s = substr(s, pos + length(parts[i])) }
  return 1
}
NR == FNR { pat[++np] = $0; next }
{ for (i = 1; i <= np; i++) if (gmatch($0, pat[i])) hit = 1 }
END { exit hit ? 3 : 0 }
AWK
# _floor_wf_read <root> <rev> <out> <tmp>: append the name globs of every workflow file at <rev> to <out>.
# Returns 1 on any read error, more than 50 files, a file over 200000 bytes, a byte count that is not all
# digits, or a file the base program cannot classify; the caller then keeps the floor.
_floor_wf_read() {
  local root="$1" rev="$2" out="$3" tmp="$4" f n=0 bytes cr=$'\r'
  local img="$tmp/wf.rd" list="$tmp/wf.ls"
  _floor_git "$root" ls-tree -r -z --name-only "$rev" -- .github/workflows > "$list" 2>/dev/null || return 1
  while IFS= read -r -d '' f; do
    n=$((n + 1)); [ "$n" -le 50 ] || return 1
    _floor_git "$root" show "$rev:$f" > "$img" 2>/dev/null || return 1
    bytes="$(wc -c < "$img")"; bytes="${bytes// /}"
    case "$bytes" in ''|*[!0-9]*) return 1 ;; esac   # chk:R5
    [ "$bytes" -le 200000 ] || return 1   # chk:R5
    # Byte rule, before the classifier reads anything: only 0x20 to 0x7E and LF, plus CR when it ends a line. A bare
    # CR, a tab, a NUL, NEL, LS, PS, a BOM or any byte from 0x80 up is a line break or a hidden character that a
    # YAML reader may honor and the line reader does not, so such a base file keeps the floor.
    LC_ALL=C sed "s/$cr\$//" "$img" > "$tmp/wf.cr" 2>/dev/null || return 1   # chk:R10
    LC_ALL=C tr -d '\040-\176\n' < "$tmp/wf.cr" > "$tmp/wf.bad" 2>/dev/null || return 1   # chk:R10
    [ ! -s "$tmp/wf.bad" ] || return 1   # chk:R10
    LC_ALL=C awk "$_WF_BASECHECK" "$img" >> "$out" 2>/dev/null || return 1   # chk:F3 F4
  done < "$list"
  return 0
}
# _floor_workflow_additive <root> <base> <head> <tmp> <n> <kind>: true (and one floor-sized note) when the file
# on path-list line n is a new workflow that is purely additive. Any doubt, any read error, any status other
# than the expected one returns 1 and the floor stands. No `git show` output is piped into a test here: each
# image is read once into a file and its exit status is tested.
_floor_workflow_additive() {
  local root="$1" base="$2" head="$3" tmp="$4" n="$5" kind="$6" path st hm k extra rc rev def bytes
  local img="$tmp/wf.img"
  [ "$kind" = ci ] || return 1
  path="$(sed -n "${n}p" "$tmp/paths")"; st="$(sed -n "${n}p" "$tmp/status")"; hm="$(sed -n "${n}p" "$tmp/hmode")"
  [ -n "$path" ] || return 1
  [ "$st" = A ] && [ "$hm" = 100644 ] || return 1   # chk:F10 MODE
  printf '%s\n' "$path" | grep -Eq -e '^\.github/workflows/[A-Za-z0-9._-]+\.ya?ml$' || return 1   # chk:F5
  for k in $_HP_KINDS; do
    [ "$k" != ci ] || continue
    rc=0; printf '%s\n' "$path" | grep -Eiq -e "$(_hp_re "$k")" || rc=$?
    [ "$rc" -eq 1 ] || return 1   # chk:F5
  done
  _load_extras
  while IFS= read -r extra; do
    [ -n "$extra" ] || continue
    rc=0; printf '%s\n' "$path" | grep -Eiq -e "$extra" || rc=$?
    [ "$rc" -eq 1 ] || return 1   # chk:F5 EXTRA
  done <<< "$_EXTRA_LIST"
  [ "$(grep -Eic -e '(^|/)\.github/' "$tmp/paths.all")" = 1 ] || return 1   # chk:F9
  _floor_git "$root" show "$head:$path" > "$img" 2>/dev/null || return 1   # chk:F5
  [ -s "$img" ] || return 1   # chk:F5 EMPTY
  bytes="$(wc -c < "$img")"; bytes="${bytes// /}"
  case "$bytes" in ''|*[!0-9]*) return 1 ;; esac   # chk:R5
  [ "$bytes" -le 20000 ] || return 1   # chk:F5 R5
  LC_ALL=C tr -d '\0' < "$img" | cmp -s - "$img" || return 1   # chk:F5
  if ! LC_ALL=C awk "$_WF_GRAMMAR" "$img" > "$tmp/wf.names" 2>/dev/null; then return 1; fi   # chk:G
  def="$(_deesc_default_branch "$root")"
  case "$def" in origin/*) ;; *) return 1 ;; esac   # chk:F7
  _floor_git "$root" rev-parse --verify -q "$def^{commit}" >/dev/null 2>&1 || return 1   # chk:F7
  : > "$tmp/wf.pat"
  for rev in "$base" "${KIT_FLOOR_CONFIG_AT:-}" "$def"; do
    [ -n "$rev" ] || continue
    _floor_wf_read "$root" "$rev" "$tmp/wf.pat" "$tmp" || return 1   # chk:F7
  done
  rc=0; LC_ALL=C awk "$_WF_GLOBMATCH" "$tmp/wf.pat" "$tmp/wf.names" 2>/dev/null || rc=$?
  [ "$rc" -eq 0 ] || return 1   # chk:F3 F4
  _floor_sized_note ci additive-workflow "plain read-only check workflow, closed line grammar" "$path"
  return 0
}
# The sqli carve-out's two awk passes over $tmp/plen (byte length of each record's path) and $tmp/added.
# Pass A prints each candidate path once: a line holding ' and ;-- in a test file of a known language.
# A path holding a backslash or a control byte never qualifies: git quotes such a name, and two
# distinct names can unquote to one string, so G9 could read the wrong file.
read -r -d '' _SQLI_PASS_A <<'AWK' || true
FILENAME == ARGV[1] { plen[FNR] = $0 + 0; next }
{ n = plen[FNR]; c = substr($0, n + 2)
  if (!index(c, "'") || !index(c, ";--")) next
  p = substr($0, 1, n); lp = tolower(p)
  if (index(p, "\\") || p ~ /[[:cntrl:]]/) next
  if (lp !~ ENVIRON["KIT_SQLI_TP"] || lp !~ ENVIRON["KIT_SQLI_EXT"]) next
  if (!(p in seen)) { seen[p] = 1; print p } }
AWK
# Pass B rewrites the one canonical literal on a line of an allowed path when every line guard holds:
# exactly one ', no backslash or backtick, no join or interpolation marker, the payload shape, an even
# count of " before it, and a bare `for <name> in ` loop header as the whole text before it. Each
# rewrite writes one notice line.
read -r -d '' _SQLI_PASS_B <<'AWK' || true
FILENAME == ARGV[1] { ok[$0] = 1; next }
FILENAME == ARGV[2] { plen[FNR] = $0 + 0; next }
{ n = plen[FNR]; p = substr($0, 1, n); c = substr($0, n + 2)
  if ((p in ok) && !index(p, "\\") && p !~ /[[:cntrl:]]/ \
      && index(c, "'") && index(c, ";--") && split(c, parts, "'") == 2 \
      && !index(c, "\\") && !index(c, "`")) {
    lp = tolower(p); lc = tolower(c)
    if (lp ~ ENVIRON["KIT_SQLI_TP"] && lp ~ ENVIRON["KIT_SQLI_EXT"] && lc !~ ENVIRON["KIT_SQLI_JOIN"] \
        && match(lc, ENVIRON["KIT_SQLI_PAY"])) {
      pre = substr(c, 1, RSTART - 1); t = pre; nq = gsub(/"/, "", t)
      if (nq % 2 == 0 && tolower(pre) ~ /^[[:space:]]*for[[:space:]]+[a-z_][a-z0-9_]*[[:space:]]+in[[:space:]]+$/) {
        c = pre "\"sqli-payload\"" substr(c, RSTART + RLENGTH)
        printf "floor-exempt\tdata-loss\tsqli-payload\t-\tbuilt-in sqli-payload literal\t-\t%s\n", p > ENVIRON["KIT_SQLI_NOTES"]
      }
    }
  }
  print p "\t" c }
AWK
_floor_sqli_note() { printf 'floor-note\tdata-loss\tsqli-fallback\t%s\n' "$1" >&2; }
# _floor_sqli <root> <head> <tmp>: the ship-gate's carve-out (KIT_FLOOR_SQLI_CARVEOUT=1) for a canonical
# SQL injection literal that a test file loops over. It rewrites $tmp/added only when a self-test passes,
# the file's head image reads cleanly with no multi-line string opener, pass B exits 0 and the line
# count holds. Any doubt keeps the raw lines and prints one floor-note. Bounded to 20 files and 5 s.
_floor_sqli() {
  local root="$1" head="$2" tmp="$3" p n=0 t0=$SECONDS unread=0 d=dr lit
  local img="$tmp/sqli-img"
  local env=(LC_ALL=C KIT_SQLI_PAY="$_HL_sqli_payload" KIT_SQLI_TP="$_HL_sqli_testpath"
    KIT_SQLI_EXT="$_HL_sqli_ext" KIT_SQLI_JOIN="$_HL_sqli_join")
  # Self-test: the literal after `in` must be rewritten, the same literal after `=` must stay. The
  # literal is built from parts so this source line is not itself a data-loss line.
  lit="\"x'; ${d}op table t;--\""
  printf 'tests/x.sh\n' > "$tmp/st.allow"; printf '10\n10\n' > "$tmp/st.plen"
  printf 'tests/x.sh\tfor b in %s; do\ntests/x.sh\tb = %s\n' "$lit" "$lit" > "$tmp/st.added"
  printf 'tests/x.sh\tfor b in "sqli-payload"; do\ntests/x.sh\tb = %s\n' "$lit" > "$tmp/st.want"
  if ! env "${env[@]}" KIT_SQLI_NOTES=/dev/null awk "$_SQLI_PASS_B" "$tmp/st.allow" "$tmp/st.plen" "$tmp/st.added" > "$tmp/st.out" 2>/dev/null \
    || ! cmp -s "$tmp/st.out" "$tmp/st.want"; then
    _floor_sqli_note "self-test failed"; return 0
  fi
  env "${env[@]}" awk "$_SQLI_PASS_A" "$tmp/plen" "$tmp/added" > "$tmp/sqli-cand" 2>/dev/null || { _floor_sqli_note "rewrite failed"; return 0; }
  : > "$tmp/sqli-allow"
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    n=$((n + 1))
    if [ "$n" -gt 20 ]; then _floor_sqli_note "candidate cap"; break; fi
    if [ $((SECONDS - t0)) -ge 5 ]; then _floor_sqli_note "time budget"; break; fi
    # Fail closed: an unreadable head image is never allowed (unlike the fail-open pipe in _floor_comment_only).
    if ! _floor_git "$root" show "$head:$p" > "$img" 2>/dev/null; then
      [ "$unread" = 1 ] || _floor_sqli_note "head image unreadable"; unread=1; continue
    fi
    grep -aEq -e "$_FLOOR_DATA_OPENER" "$img" && continue
    grep -aqF '`' "$img" && continue
    case "$p" in
      *.[rR][sS]) grep -aEq '(^|[^A-Za-z0-9_])b?r#*"' "$img" && continue ;;
      *.[rR][bB]) grep -aEq '%[qQ]?[({<[]' "$img" && continue ;;
    esac
    printf '%s\n' "$p" >> "$tmp/sqli-allow"
  done < "$tmp/sqli-cand"
  [ -s "$tmp/sqli-allow" ] || return 0
  : > "$tmp/sqli-notes"
  if env "${env[@]}" KIT_SQLI_NOTES="$tmp/sqli-notes" awk "$_SQLI_PASS_B" "$tmp/sqli-allow" "$tmp/plen" "$tmp/added" > "$tmp/added.n" 2>/dev/null \
    && [ "$(($(wc -l < "$tmp/added.n")))" = "$(($(wc -l < "$tmp/added")))" ] && mv -f "$tmp/added.n" "$tmp/added"; then
    cat "$tmp/sqli-notes" >&2
  else
    _floor_sqli_note "rewrite failed"
  fi
  return 0
}
_floor_scan() {
  local root="$1" base="$2" head="$3" tmp="$4"
  _floor_git "$root" diff -z --raw --no-renames --no-ext-diff --no-textconv --text "$base" "$head" > "$tmp/raw" 2>/dev/null || true
  # One pass over the -z stream: records are ":<modes> ... <status>" then the path. A gitlink has
  # mode 160000. A newline inside a path shows up as a line that is not a record start; it is
  # folded into the path as "?".
  : > "$tmp/paths"; : > "$tmp/links"; : > "$tmp/nosoft"; : > "$tmp/status"; : > "$tmp/hmode"
  tr '\0' '\n' < "$tmp/raw" | awk -v pf="$tmp/paths" -v lf="$tmp/links" -v nf="$tmp/nosoft" -v sf="$tmp/status" -v mf="$tmp/hmode" '
    function flush() { if (have) { n++; print path > pf; print st > sf; print hm > mf; if (link) print n > lf; if (link || sym) print n > nf } have = 0 }
    /^:[0-7][0-7][0-7][0-7][0-7][0-7] [0-7][0-7][0-7][0-7][0-7][0-7] / && state != 1 {
      flush(); split($0, m, " "); link = (m[1] == ":160000" || m[2] == "160000")
      sym = (m[1] == ":120000" || m[2] == "120000"); st = m[5]; hm = m[2]; state = 1; next }
    state == 1 { path = $0; have = 1; state = 2; next }
    state == 2 { path = path "?" $0; next }
    END { flush() }'
  local links; links="$(sed -n 1p "$tmp/links")"
  local best=0 bestkind="" k short pick tries=0 t0=$SECONDS
  # Hard-path exemptions at <base> (see lane_hard_path_exempt): kind auth skips test paths and its
  # entries' paths, kind migration skips its entries' paths. Every other kind, extras, submodules and
  # the data-loss scan below read the full path list.
  short="$(git -C "$root" rev-parse --short "$base" 2>/dev/null || printf '%s' "$base")"
  lane_hard_path_exempt "$root" "${KIT_FLOOR_CONFIG_AT:-$base}" > "$tmp/recs" || true   # KIT_FLOOR_CONFIG_AT: the mega gate reads config at the base-branch tip, not the PR-chosen base
  # A secret-shaped path is never a doc, whatever its extension or directory.
  grep -Ein -e "$(_hp_re secret)" "$tmp/paths" 2>/dev/null | cut -d: -f1 >> "$tmp/nosoft" || true
  # Exact doc-named door_paths entries (e.g. SECURITY.md) stay floor-eligible (never blanked as generic docs).
  local _dlist; _dlist="$(lane_door_hard_paths)"
  if [ -n "$_dlist" ]; then
    printf '%s\n' "$_dlist" | grep -E '\\\.(md|markdown)\(/\|\$\)$' > "$tmp/doormd" 2>/dev/null || true
    if [ -s "$tmp/doormd" ]; then
      grep -Ein -f "$tmp/doormd" "$tmp/paths" 2>/dev/null | cut -d: -f1 >> "$tmp/nosoft" || true
    fi
  fi
  # The unblanked list, for the added-workflow rule: a doc or a comment-only file beside the workflow still counts.
  cp "$tmp/paths" "$tmp/paths.all"
  # Docs never trip a hard path: blank them (line numbers stay valid) before any pattern runs.
  awk 'FILENAME == ARGV[1] { keep[$1] = 1; next }
    !(FNR in keep) && ($0 ~ /\.(md|markdown)$/ || $0 ~ /(^|\/)README\.(md|markdown|txt|rst|adoc)$/ ||
      ($0 ~ /(^|\/)docs\// && $0 ~ /\.(txt|rst|adoc|png|jpe?g|gif|webp|pdf|csv)$/) ||
      ($0 ~ /^docs\// && $0 ~ /\.(html?|svg)$/)) { print ""; next }
    { print }' "$tmp/nosoft" "$tmp/paths" > "$tmp/paths.d" && mv -f "$tmp/paths.d" "$tmp/paths"
  for k in auth migration; do _floor_blank "$tmp" "$k" "$short"; done
  _load_extras   # in this shell, so the substitutions in the loop below inherit the cache instead of re-reading config
  # A hit on a file whose changed lines are all comments or blank is not a hard-path change: drop it
  # and look again. Capped at 50 drops and 8 seconds, so a pathological diff keeps the floor instead of costing
  # git calls per path (the hook fails open on its own timeout, the unsafe direction).
  while :; do
    pick="$(_floor_find "$tmp" "$links")"
    [ -n "$pick" ] || break
    best="${pick%%$'\t'*}"; bestkind="${pick#*$'\t'}"
    if [ "$tries" -lt 50 ] && [ $((SECONDS - t0)) -lt 8 ]; then
      if _floor_comment_only "$root" "$base" "$head" "$tmp" "$best" "$bestkind"; then
        _floor_sized_note "$bestkind" comment-only "comment or blank lines only" "$(sed -n "${best}p" "$tmp/paths")"
        _floor_drop "$tmp" "$best"; tries=$((tries + 1)); best=0; bestkind=""; continue
      fi
      if [ "$bestkind" = ci ] && _floor_workflow_additive "$root" "$base" "$head" "$tmp" "$best" "$bestkind"; then
        _floor_drop "$tmp" "$best"; tries=$((tries + 1)); best=0; bestkind=""; continue
      fi
    fi
    break
  done
  if [ "$best" != 0 ]; then
    printf 'full %s: %s\n' "$bestkind" "$(sed -n "${best}p" "$tmp/paths")"
    return 0
  fi
  # Data loss: an ADDED line in a non-doc file. One diff, one awk pass emits "path<TAB>line"
  # records; a quoted header (`+++ "b/..."`, used for tabs, quotes, backslashes) is unquoted.
  _floor_git "$root" diff --no-renames --no-ext-diff --no-textconv --text --no-color -U0 --src-prefix=a/ --dst-prefix=b/ "$base" "$head" 2>/dev/null | LC_ALL=C awk -v pf="$tmp/plen" '
    /^diff --git / { hdr = 1; cur = ""; skip = 1; next }
    hdr && /^\+\+\+ / { p = substr($0, 5); sub(/\t$/, "", p)
      if (p == "/dev/null") { cur = ""; skip = 1; next }
      if (p ~ /^"/) { sub(/^"/, "", p); sub(/"$/, "", p); gsub(/\\"/, "\"", p); gsub(/\\t/, "\t", p); gsub(/\\\\/, "\\", p) }
      sub(/^b\//, "", p); cur = p
      skip = ('"$_DOC_AWK"'); next }
    hdr && /^--- / { next }
    /^@@ / { hdr = 0; next }
    !hdr && /^\+/ { if (cur != "" && !skip) { print cur "\t" substr($0, 2); print length(cur) > pf } }
  ' > "$tmp/added"
  [ -s "$tmp/added" ] || return 0
  [ "${KIT_FLOOR_SQLI_CARVEOUT:-0}" != 1 ] || _floor_sqli "$root" "$head" "$tmp"
  local T=$'\t' rec=""
  rec="$(grep -Ei -m1 -e "${T}.*(${_HL_common})" "$tmp/added" | head -1)" || rec=""
  [ -n "$rec" ] || rec="$(grep -Ei -e "${T}.*delete[[:space:]]+from" "$tmp/added" | grep -Eiv -e "${T}.*(^|[^a-z0-9_])where([^a-z0-9_]|\$)" | head -1)" || true
  [ -n "$rec" ] || rec="$(grep -Ei -e "${T}.*delete[[:space:]]+from.*where[[:space:]]+(1[[:space:]]*=[[:space:]]*1|true)([^a-z0-9_]|\$)" "$tmp/added" | head -1)" || true
  [ -n "$rec" ] || rec="$(grep -Ei -m1 -e "^[^${T}]*\.sql${T}${_HL_truncate_sql}" "$tmp/added" | head -1)" || true
  [ -n "$rec" ] || rec="$(grep -Ei -e "${T}.*${_HL_truncate_code}" "$tmp/added" | grep -Eiv -e "${T}.*${_HL_truncate_css}" | head -1)" || true
  [ -z "$rec" ] || printf 'full data-loss: %s\n' "${rec%%$T*}"
  return 0
}

main() {
  local sub="${1:-}"; shift || true
  case "$sub" in
    classify) _extract_files "$@"; classify_core ${REMAIN[@]+"${REMAIN[@]}"}; _emit_suggest; printf '%s\n' "$LANE";;
    explain)  _extract_files "$@"; classify_core ${REMAIN[@]+"${REMAIN[@]}"}; _emit_suggest
              printf '%s\nreason: %s\nflags: %s\n' "$LANE" "$REASON" "${FIRED:-none}"
              [ -z "$SUGGEST" ] || printf 'suggest: full (%s)\n' "$SUGGEST";;
    check)    _extract_files "$@"; lane_check ${REMAIN[@]+"${REMAIN[@]}"};;
    risk)     _extract_files "$@"; classify_core ${REMAIN[@]+"${REMAIN[@]}"}; _emit_suggest
              if [ "$LANE" = full ] || [ -n "$SUGGEST" ]; then printf 'full\n'; else printf '%s\n' "$LANE"; fi;;
    escalate)   escalate "$@";;
    floor)      floor "$@";;
    deescalate) deescalate "$@";;
    lanes)    printf '%s\n' $LANE_NAMES;;
    flags)    printf '%s\n' "${_hard_name[@]}" "${_soft_name[@]}";;
    *) echo "usage: lane-classify.sh {classify [--files \"<paths>\"] \"<desc>\"|explain [--files ...] \"<desc>\"|check [--files ...] <chosen-lane> \"<desc>\"|risk [--files \"<paths>\"] [--rid <rid>] \"<desc>\"|escalate <current-lane> <spec-file>|floor <root> [<base>]|deescalate <chosen-lane> [--rid <rid>] [--root <path>] [--base <ref>] [--floor <N>]|lanes|flags}" >&2; return 64;;
  esac
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  main "$@"
fi
