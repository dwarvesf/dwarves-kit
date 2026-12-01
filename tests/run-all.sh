#!/usr/bin/env bash
# run-all.sh -- run every suite and report each: tests/test-*.sh plus the module suites under
# lib/<m>/tests/ (test-*.sh and smoke.sh). tests/lib/suites.sh defines the collection, shared
# with bin/test-affected; a module suite goes by its path-derived id (lib-stats-test-feedback).
#
# CI used to list one step per suite by hand. That list drifted to 74 of 131 files, so 57
# suites never ran anywhere and four of them had been red on master for some time. A green
# CI was checking 57% of what the repo had. A glob cannot drift.
#
# Suites run in PARALLEL, one process per core. They used to run one at a time, which cost
# 6m44s on ubuntu and 15m15s on macOS while the runner sat mostly idle: almost every suite
# is sub-second, and the wall clock was the sum of 146 of them. Output stays deterministic
# because results are collated in glob order after the run, not as each suite finishes.
#
# Usage: bash tests/run-all.sh [--all | --only <pattern> | --changed [<base>] | --failed] [--shard <k>/<n>] [--list] [--time]
#        Any other mode or flag is refused (exit 64, one usage line on stderr) before the host lock
#        is taken and before any suite starts. -h and --help print this header and exit 0.
#        Bare (no argument) is --changed: only the suites the diff against <base> touches
#        (default base: the merge-base with origin/master), plus the always-on lints. The
#        local check. --all is the full glob, what CI and the nightly job run; it refuses
#        (exit 64) unless CI is non-empty or KIT_RUN_ALL=1.
#        --failed reruns only the suites whose latest line in the suite timing history has exit != 0
#        (a 124 timeout counts), plus the same always-on lints --changed adds. It reads the history
#        and never runs a suite to find failures, so run it after a red run, in a fix loop. A suite
#        that failed and later passed is not rerun; a suite no longer on disk is dropped. No history,
#        or no failed suite: it prints one line and exits 0 with nothing run.
#        --shard <k>/<n> runs only shard k of n (1 <= k <= n), balanced by recorded seconds in
#        tests/run-all.timings (longest-first greedy bin-packing). Every suite lands in exactly one
#        shard; a suite absent from the timing file gets a default weight and still lands in a shard.
#        Serial suites stay serial inside their shard.
#        --list prints the selected suite paths (after any mode and --shard filter), one per line,
#        and exits 0 without taking the host lock or running any suite.
#        --time appends each suite's elapsed seconds to its report line and prints a
#        slowest-10 block after the report. It may appear before or after the mode
#        argument, and combines with --all, --only and --changed.
#        --times <verb> reads the suite timing history instead of running anything: p95 (per-suite
#        p95), runs (the last 20 runs, p50 and p95 wall per entry point), expected (wall of a full
#        run), tune [--write] [--allow-lower] (bin/test-affected.timeouts from the p95s, D4's rule). Every run appends one line per suite to that history, see
#        tests/lib/suite-times.sh. A write failure there never changes this script's exit code.
# Env:   KIT_RUN_ALL=1             allow --all outside CI (the nightly job sets it)
#        RUN_ALL_JOBS=<n>         parallel suites (default: auto on macOS, 1 elsewhere)
#        RUN_ALL_TIMINGS_FILE=<f> per-suite seconds for --shard balancing (default tests/run-all.timings)
#        RUN_ALL_TIMEOUT_SECS=<n>  per-suite ceiling (default: 300; bin/test-affected.timeouts lists the
#                                  per-suite values). When set it applies to every suite.
#        RUN_ALL_TIMEOUT_FLOOR_SECS=<n>  a minimum for every suite's ceiling: a suite listed lower runs
#                                  under <n>, one listed higher keeps its own. For a runner far slower
#                                  than the host the file was measured on. Empty or non-numeric: unset.
#                                  RUN_ALL_TIMEOUT_SECS, when set, still wins over both.
#        KIT_TEST_HOST_SLOTS=<n>  suites running at once across EVERY run on the host (tests/lib/host-slots.sh;
#                                  each suite worker takes a slot, serial suites too). Default: cores / 2,
#                                  minimum 2; 0 turns the gate off. RUN_ALL_JOBS only caps this one run.
#        KIT_TEST_SLOT_DIR=<dir>  where the slots live (default dwarves-kit-test-slots under the per-user temp dir, else ${TMPDIR:-/tmp})
#        DWARVES_KIT_LOG_DIR / KIT_LEDGER_DIR  the kit log root (lib/telemetry/kit-log-dir.sh); a failed
#                                  suite's full output is kept under <root>/run-all/<stamp>/<suite>.out
# Exit:  0 all green, 1 one or more failed (every failure is listed at the end).

set -uo pipefail
KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$KIT_DIR" || exit 1

# History verbs read a log and run no suite: no refusal, no lock.
if [ "${1:-}" = "--times" ]; then
  shift; exec bash "$KIT_DIR/tests/lib/suite-times.sh" "${@:-p95}"
fi

# An unknown mode or flag used to fall through to the full glob, so `--help` started the 25 minute
# run under the host lock. Refuse it (exit 64) before the lock and before any suite. --time,
# --list and --shard <k>/<n> are order-free, so they are pulled out first; --times is handled above,
# and --run-one is the xargs worker this script starts on itself.
_m=()
_shard=""
_list=0
_ok=1
_i=1
while [ "$_i" -le "$#" ]; do
  _a="${!_i}"
  case "$_a" in
    --time) ;;
    --list) _list=1 ;;
    --shard)
      if [ -n "$_shard" ] || [ "$_i" -ge "$#" ]; then _ok=0; break; fi
      _i=$((_i + 1)); _shard="${!_i}"
      ;;
    --shard=*)
      if [ -n "$_shard" ]; then _ok=0; break; fi
      _shard="${_a#--shard=}"
      ;;
    *) _m+=("$_a") ;;
  esac
  _i=$((_i + 1))
done
if [ "$_ok" -eq 1 ] && [ -n "$_shard" ]; then
  case "$_shard" in
    *[!0-9/]*|*/*/*) _ok=0 ;;
    */*)
      _sk="${_shard%/*}"; _sn="${_shard#*/}"
      case "$_sk:$_sn" in
        :*|*:|0*:*|*:0*) _ok=0 ;;
        *) [ "$_sk" -ge 1 ] && [ "$_sn" -ge 1 ] && [ "$_sk" -le "$_sn" ] || _ok=0 ;;
      esac
      ;;
    *) _ok=0 ;;
  esac
fi
if [ "$_ok" -eq 1 ]; then
  case "${_m[0]:-}" in
    -h|--help)
      if [ "${#_m[@]}" -eq 1 ] && [ -z "$_shard" ] && [ "$_list" -eq 0 ]; then
        sed -n '2,/^set -uo/p' "$0" | sed '$d;s/^# \{0,1\}//'; exit 0
      fi
      _ok=0 ;;
    --run-one) ;;
    ""|--all|--failed) _ok=$(( ${#_m[@]} <= 1 )) ;;
    --changed) _ok=$(( ${#_m[@]} <= 2 )) ;;
    --only) _ok=$(( ${#_m[@]} == 2 )) ;;
    *) _ok=0 ;;
  esac
  # A flag where a base or a pattern belongs (`--changed --bogus`, `--only --bogus`) is a typo too.
  case "${_m[0]:-}:${_m[1]:-x}" in --changed:-*|--only:-*) _ok=0 ;; esac
fi
if [ "${_ok:-1}" -ne 1 ]; then
  echo "run-all: unknown or misplaced argument; usage: bash tests/run-all.sh [--all | --only <pattern> | --changed [<base>] | --failed] [--shard <k>/<n>] [--list] [--time] | --times <verb> | --help" >&2
  exit 64
fi

# --all is the ~25 minute full glob, and it holds the per-host test lock below for all of it,
# so one session's --all queued every other session's run behind it. A README line saying
# "release only" did not stop that; this refusal does. GitHub Actions sets CI=true, the
# nightly job sets KIT_RUN_ALL=1. Checked before the lock, so a refused run never waits on it.
# --list runs no suites and takes no lock.
if [ "$_list" -ne 1 ]; then
  for _a in ${_m[@]+"${_m[@]}"}; do
    if [ "$_a" = "--all" ] && [ -z "${CI:-}" ] && [ "${KIT_RUN_ALL:-}" != "1" ]; then
      echo "run-all: --all is for CI and the nightly job (KIT_RUN_ALL=1); locally run: bash tests/run-all.sh --changed --time" >&2
      exit 64
    fi
  done

  # One heavy run at a time per host (tests/lib/run-lock.sh); re-execs this script under the lock.
  source "$KIT_DIR/tests/lib/run-lock.sh"; run_lock_exec "$KIT_DIR/tests/run-all.sh" "$@"
fi

# Order-free options are pulled out of the argument list before the positional parsing below
# ($1 is the mode, $2 is --only's pattern or --changed's base) rather than being threaded through it.
TIME=0
LIST=0
SHARD_K=""
SHARD_N=""
_args=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --time) TIME=1 ;;
    --list) LIST=1 ;;
    --shard) shift; SHARD_K="${1%/*}"; SHARD_N="${1#*/}" ;;
    --shard=*) _sv="${1#--shard=}"; SHARD_K="${_sv%/*}"; SHARD_N="${_sv#*/}" ;;
    *) _args+=("$1") ;;
  esac
  shift
done
set -- ${_args[@]+"${_args[@]}"}

# Per-suite ceiling. One hung suite must not burn the whole CI job's budget.
TIMEOUT_SECS="${RUN_ALL_TIMEOUT_SECS:-300}"
# Per-suite ceilings live in ONE data file, bin/test-affected.timeouts (`<suite> <seconds>`, 2 x the
# measured p95 wall time under a parallel run, floor 60; the header there says how and when). bin/test-affected
# reads the same file. A suite with no line gets the default above.
# An explicit RUN_ALL_TIMEOUT_SECS wins for every suite (it is the operator's override).
suite_timeout() {
  if [ -n "${RUN_ALL_TIMEOUT_SECS:-}" ]; then echo "$RUN_ALL_TIMEOUT_SECS"; return; fi
  local listed=""
  if [ -r "$KIT_DIR/bin/test-affected.timeouts" ]; then
    listed="$(awk -v n="$1" '$1 == n && $2 ~ /^[0-9]+$/ { print $2; exit }' "$KIT_DIR/bin/test-affected.timeouts")"
  fi
  local limit="${listed:-$TIMEOUT_SECS}"
  case "${RUN_ALL_TIMEOUT_FLOOR_SECS:-}" in
    ''|*[!0-9]*) ;;
    *) [ "$limit" -ge "$RUN_ALL_TIMEOUT_FLOOR_SECS" ] || limit="$RUN_ALL_TIMEOUT_FLOOR_SECS" ;;
  esac
  echo "$limit"
}
# kit_timeout: GNU timeout, else a perl one, so a stock macOS enforces the limits too.
source "$KIT_DIR/tests/lib/timeout.sh"
_timeout() { kit_timeout "$@"; }
# suite_list / suite_id / suite_path: what counts as a suite, shared with bin/test-affected.
source "$KIT_DIR/tests/lib/suites.sh"

# --- worker mode -------------------------------------------------------------
# The script re-invokes ITSELF as the xargs worker, so the parallel runner needs
# no second file on disk to keep in sync. Each worker owns its own log and status
# file, named after the suite: the old single /tmp/run-all-$$.log was one shared
# path per runner, which two concurrent suites would interleave into nonsense.
if [ "${1:-}" = "--run-one" ]; then
  suite="$2"; outdir="$3"
  name="$(suite_id "$suite")"
  # Take a host-wide slot first (tests/lib/host-slots.sh): RUN_ALL_JOBS caps this run only, so
  # concurrent runs would otherwise add up. Released by the EXIT trap. The clock starts after the wait.
  # A fixture kit that lacks the helper runs ungated.
  if [ -f "$KIT_DIR/tests/lib/host-slots.sh" ]; then
    source "$KIT_DIR/tests/lib/host-slots.sh"
    trap host_slot_release EXIT
    host_slot_acquire "$outdir/$name.log"
  fi
  # Whole seconds via date, not EPOCHREALTIME: Apple ships bash 3.2, which has neither
  # that variable nor the arithmetic to make sub-second numbers worth the trouble. The
  # stamp is written unconditionally; only the collate loop cares whether --time was given.
  _t0="$(date +%s)"
  _limit="$(suite_timeout "$name")"
  echo "$_limit" >"$outdir/$name.limit"
  # The host operator kit.toml never reaches a suite (tests/test-operator-pin.sh). A suite that needs
  # its own operator file sets the variable itself.
  export KIT_CONFIG_OPERATOR="$outdir/no-operator-config"
  # A suite that pins only HOME would still resolve kit data through a real host's XDG dirs (the
  # data-path resolver honors them) and write there. Take them away from every suite; a suite that
  # tests the resolver sets what it needs itself.
  unset XDG_STATE_HOME XDG_CACHE_HOME XDG_CONFIG_HOME KIT_DATA_ROOT
  if _timeout "$_limit" bash "$suite" >>"$outdir/$name.log" 2>&1; then
    echo "ok" >"$outdir/$name.status"
    mark="."
  else
    echo "$?" >"$outdir/$name.status"
    mark="F"
  fi
  echo "$(( $(date +%s) - _t0 ))" >"$outdir/$name.time"
  # Per-suite lines cannot stream: they are printed in glob order after the run.
  # Without this the terminal sits silent for the whole run. One character per
  # finished suite, on stderr so it never pollutes the parsable stdout report.
  printf '%s' "$mark" >&2
  exit 0
fi

ONLY=""
[ "${1:-}" = "--only" ] && ONLY="${2:-}"
# Bare invocation is --changed. The full glob is what CI runs and takes 13-15 minutes
# sequential on a Mac; nobody types that by accident, so it is spelled --all.
MODE="${1:-}"
[ -z "$MODE" ] && MODE="--changed"

# Job count (RUN_ALL_JOBS, default and cap) lives in tests/lib/job-count.sh, shared with bin/test-affected.
source "$KIT_DIR/tests/lib/job-count.sh"
JOBS="$(job_count "${RUN_ALL_JOBS:-}")"

# Explicit template: macOS `mktemp -d` ignores $TMPDIR and lands in /var/folders, which a
# sandbox may deny. An empty OUTDIR would send every write to /runlist, /parallel, ... and run
# zero suites, so a failed mkdir stops the run.
OUTDIR="$(mktemp -d "${TMPDIR:-/tmp}/run-all.XXXXXX" 2>/dev/null)" || OUTDIR=""
if [ -z "$OUTDIR" ] || [ ! -d "$OUTDIR" ]; then
  echo "run-all: cannot create a scratch dir under ${TMPDIR:-/tmp}; set TMPDIR to a writable directory" >&2
  exit 1
fi
trap 'rm -rf "$OUTDIR"' EXIT

# --- --changed: pick suites by the diff ---------------------------------------
# The full glob is 13-15 minutes sequential on a Mac, and a branch that touches one lib
# file needs a handful of those suites. The selection rule lives in ONE place,
# bin/test-affected --list (path or long-basename references, changed suites, lib/<mod>
# suites, tests/test-meta.sh when the diff touches what it reads); this runner only executes
# what it names, in parallel.
#
# A suite may also declare that it must run on every diff:
#   # always: lints every KIT_* env read in the tree against the module registry
# Those are the tree-wide lints (naming contract, config registry, personal paths,
# scattered ids, engine boundary, the registry pin). They fail on a file you ADDED while
# naming no file you touched, so no diff-derived pick can reach them.
# Over-picking is fine; a suite this misses is one the changed file never appears in.
PICKED=""
if [ "$MODE" = "--changed" ]; then
  base="${2:-}"
  if [ -z "$base" ]; then
    base="$(git merge-base HEAD origin/master 2>/dev/null \
         || git merge-base HEAD master 2>/dev/null \
         || echo HEAD)"
  fi
  listing="$OUTDIR/listing"
  if ! bash "$KIT_DIR/bin/test-affected" --base "$base" --list >"$listing" 2>&1; then
    echo "run-all: bin/test-affected --list failed; running everything"
    sed 's/^/  /' "$listing"
  elif grep -q '^test-affected: no changes' "$listing"; then
    echo "run-all: --changed found no diff against $(git rev-parse --short "$base"); running everything"
  else
    PICKED="$OUTDIR/picked"
    # A picked path is a suite when it has a suite's shape: tests/test-*.sh or a module suite.
    suite_re='^(tests/test-[^/]*|lib/([^/]+/){1,2}tests/(test-[^/]*|smoke))\.sh$'
    awk -v re="$suite_re" '$1 ~ re {print $1}' "$listing" | sort -u >"$PICKED"
    named=$(awk -v re="$suite_re" '$1 ~ re && $0 !~ /\(always\)/ {print $1}' "$listing" | sort -u | wc -l | tr -d ' ')
    nchanged=$(sed -n 's/^test-affected: \([0-9]*\) changed files.*/\1/p' "$listing")
    suite_list | xargs grep -l '^# always:' >>"$PICKED" 2>/dev/null
    sort -u -o "$PICKED" "$PICKED"
    # A picked `# runner:` file only relays sibling suites; the runner itself is
    # skipped below, so a pick naming it (bin/test-affected's meta_input picks
    # tests/test-meta.sh) would silently drop the whole group. Expand it into the
    # suites its `# runner-suites:` line names (sibling glob when it has none).
    # Done here, before the glob loop, because the runners' siblings sort before
    # the runner in glob order ('-' < '.'), too late for in-loop expansion.
    while IFS= read -r t; do
      [ -f "$t" ] && grep -q '^# runner:' "$t" || continue
      _sibs="$(sed -n 's/^# runner-suites: //p' "$t" | tr ' ' '\n' \
        | sed -n "s/^\\(..*\\)$/tests\\/$(basename "$t" .sh)-\\1.sh/p")"
      if [ -n "$_sibs" ]; then printf '%s\n' "$_sibs" >>"$PICKED"
      else printf '%s\n' "${t%.sh}"-*.sh >>"$PICKED"; fi
      sort -u -o "$PICKED" "$PICKED"
    done <"$PICKED"
    if [ "$LIST" != 1 ]; then
      echo "run-all: --changed against $(git rev-parse --short "$base"): ${nchanged:-0} changed files -> $(wc -l <"$PICKED" | tr -d ' ') suites ($named named, the rest always-on)"
      sed 's/^/  /' "$PICKED"
      if [ "$named" -eq 0 ]; then
        echo "run-all: no suite names any of the changed files; only the always-on lints run"
        sed -n 's/^  UNCOVERED //p' "$listing" | sed 's/^/  /'
      fi
    fi
    [ -s "$PICKED" ] || exit 0
  fi
fi

# --- --failed: pick suites by the history -------------------------------------
# A fix loop used to rerun the whole --changed set (or worse) when only the red suites needed it.
# The history (tests/lib/suite-times.sh) already records every suite's exit, so the failed ones
# are a read, not a run. Same shape as --changed: build $PICKED, let phase 1 filter it, and add
# the `# always:` lints, which no failure list can name. They are added only when a suite is
# rerun: an all-green history runs nothing at all.
if [ "$MODE" = "--failed" ]; then
  if [ ! -f "$KIT_DIR/tests/lib/suite-times.sh" ]; then
    echo "run-all: --failed needs tests/lib/suite-times.sh, which this tree lacks" >&2
    exit 1
  fi
  _failed_err="$OUTDIR/failed.err"
  _failed_all="$(bash "$KIT_DIR/tests/lib/suite-times.sh" failed 2>"$_failed_err")"
  PICKED="$OUTDIR/picked"
  : >"$PICKED"
  _dropped=""
  for _n in $_failed_all; do
    if _p="$(suite_path "$_n")"; then printf '%s\n' "$_p" >>"$PICKED"; else _dropped="$_dropped $_n"; fi
  done
  if [ ! -s "$PICKED" ]; then
    if [ -s "$_failed_err" ]; then echo "run-all: --failed: $(sed 's/^suite-times: //' "$_failed_err" | head -1); nothing run"
    else echo "run-all: --failed: no failed suite in the history${_dropped:+ that is still on disk}; nothing run"; fi
    exit 0
  fi
  _nfailed="$(wc -l <"$PICKED" | tr -d ' ')"
  suite_list | xargs grep -l '^# always:' >>"$PICKED" 2>/dev/null
  sort -u -o "$PICKED" "$PICKED"
  if [ "$LIST" != 1 ]; then
    echo "run-all: --failed: $_nfailed suites whose latest run did not pass${_dropped:+ (gone from disk, skipped:$_dropped)}, $(( $(wc -l <"$PICKED" | tr -d ' ') - _nfailed )) always-on added"
    sed 's/^/  /' "$PICKED"
  fi
fi

# --- phase 1: decide what runs, sequentially and cheaply ---------------------
# A suite may declare external tooling it cannot run without:
#   # requires: claude codex
# Missing tooling is a SKIP with the reason, never a failure. Some suites exercise agent
# CLIs that exist on an operator's machine and never on a CI runner; globbing everything
# without this turns "cannot run here" into "broken", which is how a green suite gets
# deleted for being noisy.
candidates="$OUTDIR/candidates"
_cand_ids="$OUTDIR/cand-ids"
_runners="$OUTDIR/runners"
suite_list >"$OUTDIR/all-suites"
: >"$_runners"
[ -s "$OUTDIR/all-suites" ] && xargs grep -l '^# runner:' <"$OUTDIR/all-suites" >"$_runners" 2>/dev/null || true
_picked_f="${PICKED:-/dev/null}"
awk -v only="$ONLY" -v use_picked="${PICKED:+1}" '
  FILENAME == ARGV[1] { runner[$0] = 1 }
  FILENAME == ARGV[2] { picked[$0] = 1 }
  FILENAME == ARGV[3] {
    t = $0
    if (!(t in runner) && (!use_picked || (t in picked))) {
      p = t; sub(/\.sh$/, "", p)
      if (index(p, "tests/") == 1) {
        id = substr(p, 7)
      } else {
        sub(/\/tests\//, "/", p)
        gsub(/\//, "-", p)
        id = p
      }
      if (only == "" || index(id, only) > 0) {
        idx++
        printf "%d\t%s\t%s\n", idx, id, t
      }
    }
  }' "$_runners" "$_picked_f" "$OUTDIR/all-suites" >"$_cand_ids"

# Shard assignment runs BEFORE `# requires:` skips so every shard owns the same suite set
# across OSes regardless of optional local tooling, and a skipped suite reports once instead
# of once per shard. Longest-first greedy bin-packing over recorded seconds keeps shard wall
# times close; suites missing from the timing file get a default weight and still land in one shard.
if [ -n "$SHARD_N" ] && [ -s "$_cand_ids" ]; then
  _timings="${RUN_ALL_TIMINGS_FILE:-$KIT_DIR/tests/run-all.timings}"
  [ -r "$_timings" ] || _timings="/dev/null"
  _tab="$(printf '\t')"
  _idx="$(wc -l <"$_cand_ids" | tr -d ' ')"
  awk -F'\t' -v def_w=10 '
    FILENAME == ARGV[1] {
      if ($0 !~ /^[[:space:]]*#/ && $0 !~ /^[[:space:]]*$/) {
        split($0, f, /[[:space:]]+/)
        if (f[1] != "" && f[2] ~ /^[0-9]+$/) rec[f[1]] = f[2] + 0
      }
    }
    FILENAME == ARGV[2] {
      w = ($2 in rec) ? (rec[$2] > 0 ? rec[$2] : 1) : def_w
      printf "%d\t%s\t%s\t%s\n", w, $2, $1, $3
    }' "$_timings" "$_cand_ids" \
    | LC_ALL=C sort -t "$_tab" -k1,1nr -k2,2 \
    | awk -F'\t' -v k="$SHARD_K" -v n="$SHARD_N" -v total="$_idx" '
      BEGIN { for (b = 1; b <= n; b++) load[b] = 0 }
      {
        w = $1 + 0; idx = $3 + 0; p = $4
        best = 1
        for (b = 2; b <= n; b++) if (load[b] < load[best]) best = b
        load[best] += w
        if (best == k) keep[idx] = p
      }
      END {
        for (i = 1; i <= total; i++) if (i in keep) print keep[i]
      }' >"$candidates"
else
  awk -F'\t' '{ print $3 }' "$_cand_ids" >"$candidates"
fi

if [ "$LIST" -eq 1 ]; then
  cat "$candidates"
  exit 0
fi

runlist="$OUTDIR/runlist"
parallellist="$OUTDIR/parallel"
seriallist="$OUTDIR/serial"
: >"$runlist"; : >"$parallellist"; : >"$seriallist"
skipped=0
while IFS= read -r t; do
  [ -n "$t" ] || continue
  name="$(suite_id "$t")"
  reqs="$(sed -n 's/^# requires:[[:space:]]*//p' "$t" | head -1)"
  missing=""
  for r in $reqs; do command -v "$r" >/dev/null 2>&1 || missing="$missing $r"; done
  if [ -n "$missing" ]; then
    printf '%-46s skip (needs%s)\n' "$name" "$missing"
    skipped=$((skipped + 1))
    continue
  fi
  printf '%s\n' "$t" >>"$runlist"
  # A suite may declare that it cannot share the machine:
  #   # serial: asserts kill timing, background load makes it flake
  # Such a suite measures WALL CLOCK behaviour, so a loaded box changes the thing
  # under test rather than just slowing it down. These run alone, after the
  # parallel batch drains.
  if sed -n 's/^# serial:[[:space:]]*//p' "$t" | head -1 | grep -q .; then
    printf '%s\n' "$t" >>"$seriallist"
  else
    printf '%s\n' "$t" >>"$parallellist"
  fi
done <"$candidates"
count=$(wc -l <"$runlist" | tr -d ' ')
n_serial=$(wc -l <"$seriallist" | tr -d ' ')

# One warning line on a loaded host, once, before the parallel phase (warning only; it exits 0).
[ -f "$KIT_DIR/lib/host/load-warn.sh" ] && { bash "$KIT_DIR/lib/host/load-warn.sh" "this run-all run" || true; }

# --- phase 2: run them, JOBS at a time ---------------------------------------
_run_t0="$(date +%s)"
if [ -n "$SHARD_N" ]; then
  echo "run-all: shard $SHARD_K/$SHARD_N, $count suites, $JOBS at a time${n_serial:+, $n_serial serial}"
else
  echo "run-all: $count suites, $JOBS at a time${n_serial:+, $n_serial serial}"
fi
# --all outside CI is the expensive run; say how long the history expects it to take.
# Silent without a history (or without the helper), never a failure.
if [ "$MODE" = "--all" ] && [ -z "${CI:-}" ] && [ "${KIT_RUN_ALL:-}" = "1" ] && [ -f "$KIT_DIR/tests/lib/suite-times.sh" ]; then
  while IFS= read -r t; do suite_id "$t"; done <"$runlist" | bash "$KIT_DIR/tests/lib/suite-times.sh" expected "$JOBS" 2>/dev/null || true
fi
_load_start="$(sysctl -n vm.loadavg 2>/dev/null | tr -d '{}' | awk '{print $1}')"
[ -n "$_load_start" ] || _load_start="$(awk '{print $1}' /proc/loadavg 2>/dev/null)"
[ -n "$_load_start" ] || _load_start=0
: >"$OUTDIR/times.tsv"
# Longest-first. With a few heavy suites among many trivial ones, the wall clock
# is decided by when the heaviest one STARTS: pick it up last and every worker
# waits on it alone at the end. Real per-suite cost is not known up front, so
# file size stands in for it, which ranks the known-heavy suites correctly.
# Reporting still reads $runlist, so the printed order stays glob order.
# wc -c, not stat: stat's format flag differs between BSD and GNU and this runs
# on both.
while IFS= read -r t; do
  printf '%s %s\n' "$(wc -c <"$t" | tr -d ' ')" "$t"
done <"$parallellist" | sort -rn | awk '{print $2}' >"$OUTDIR/schedule"
[ -s "$OUTDIR/schedule" ] && xargs -P "$JOBS" -I{} "$BASH" "$0" --run-one {} "$OUTDIR" <"$OUTDIR/schedule"

# Serial lane, after the parallel batch has fully drained, so the box is quiet.
while IFS= read -r t; do
  [ -n "$t" ] || continue
  "$BASH" "$0" --run-one "$t" "$OUTDIR"
done <"$seriallist"
echo "" >&2

# --- phase 3: collate in glob order ------------------------------------------
# A timeout and a red assertion are DIFFERENT facts and are accumulated separately. Both
# still exit 1, but a ceiling hit under load is not a broken suite, and flattening the two
# into one "FAILED ->" line cost two full re-runs to tell apart on 2026-09-12.
failed=""
timedout=""
# A failed suite's FAIL lines and 8-line tail can miss the line that names the cause (a detail
# line such as `expected '0' got '1'` that never says FAIL), and $OUTDIR is deleted on exit. Keep
# the whole output under the kit log root, in one dir per run, created only when something failed.
_keep_dir=""
keep_failed_log() {  # $1 = suite name, $2 = its captured log
  [ -f "$KIT_DIR/lib/telemetry/kit-log-dir.sh" ] && [ -f "$2" ] || return 0
  local base
  base="$( source "$KIT_DIR/lib/telemetry/kit-log-dir.sh" 2>/dev/null && kit_resolve_log_dir 2>/dev/null )" || return 0
  [ -n "$base" ] || return 0
  [ -n "$_keep_dir" ] || _keep_dir="$base/run-all/$(date -u +%Y%m%dT%H%M%SZ)-$$"
  mkdir -p "$_keep_dir" 2>/dev/null && cp "$2" "$_keep_dir/$1.out" 2>/dev/null \
    && echo "      full output: $_keep_dir/$1.out"
  return 0
}
while IFS= read -r t; do
  name="$(suite_id "$t")"
  log="$OUTDIR/$name.log"
  rc="$(cat "$OUTDIR/$name.status" 2>/dev/null || echo "missing")"
  # One history row per suite (suite, seconds, exit); suite-times.sh adds the time, sha and load.
  _trc="$rc"; case "$rc" in ok) _trc=0 ;; missing) _trc=255 ;; esac
  printf '%s\t%s\t%s\n' "$name" "$(cat "$OUTDIR/$name.time" 2>/dev/null || echo 0)" "$_trc" >>"$OUTDIR/times.tsv" 2>/dev/null
  secs=""
  [ "$TIME" = 1 ] && secs=" ($(cat "$OUTDIR/$name.time" 2>/dev/null || echo 0)s)"
  printf '%-46s ' "$name"
  case "$rc" in
    ok)
      echo "ok$secs"
      ;;
    124)
      limit="$(cat "$OUTDIR/$name.limit" 2>/dev/null || echo "$TIMEOUT_SECS")"
      echo "TIMEOUT (${limit}s)$secs"
      timedout="$timedout $name"
      [ "$limit" = "$TIMEOUT_SECS" ] || timedout="${timedout}(${limit}s)"
      # A killed suite printed no assertion, so the FAIL grep below would show nothing and
      # read as "failed for no reason". Say what actually happened and skip it.
      echo "      ! killed at ${limit}s; no assertion failed, the suite ran out of time"
      sed 's/^/      | /' "$log" | tail -8
      ;;
    missing)
      echo "FAIL (no status written; the worker died)$secs"
      failed="$failed $name"
      ;;
    *)
      echo "FAIL (rc=$rc)$secs"
      failed="$failed $name"
      # Show the FAILING lines, then a short tail for context. A plain tail hid the real
      # assertion in a suite with 840 of them: the failure was 700 lines above the summary.
      # Strip ANSI colour BEFORE matching. Suites print "\033[0;31mFAIL\033[0m", so the
      # character before FAIL is `m`, and a [^a-z] guard never matches it. The first version
      # of this grep silently matched the word "fail" inside PASSING assertions instead
      # ("## Failure modes", "fail-safe present") and showed no real failure at all.
      _clean="$(sed $'s/\033\[[0-9;]*m//g' "$log")"
      if printf '%s\n' "$_clean" | grep -qE '(^|[[:space:]])FAIL([[:space:]]|:|$)'; then
        printf '%s\n' "$_clean" | grep -E '(^|[[:space:]])FAIL([[:space:]]|:|$)' | head -20 | sed 's/^/      ! /'
      fi
      sed 's/^/      | /' "$log" | tail -8
      keep_failed_log "$name" "$log"
      ;;
  esac
done <"$runlist"

# Append this run to the per-host timing history. Best effort: any failure is swallowed so the
# exit code below stays the suites' verdict.
if [ -f "$KIT_DIR/tests/lib/suite-times.sh" ]; then
  _hist_sha="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
  _hist_rc=0; { [ -z "$failed" ] && [ -z "$timedout" ]; } || _hist_rc=1
  bash "$KIT_DIR/tests/lib/suite-times.sh" append "$OUTDIR/times.tsv" "$_hist_sha" "$_load_start" >/dev/null 2>&1 || true
  bash "$KIT_DIR/tests/lib/suite-times.sh" append-run run-all "$count" "$(( $(date +%s) - _run_t0 ))" "$_hist_rc" "$_hist_sha" "$_load_start" >/dev/null 2>&1 || true
fi

# The ten worst offenders, so a slow run says where the time went without reading the
# whole report. Ten, not all of them: the tail is a long list of sub-second suites.
if [ "$TIME" = 1 ]; then
  echo ""
  echo "run-all: slowest:"
  while IFS= read -r t; do
    name="$(suite_id "$t")"
    printf '%s %s\n' "$(cat "$OUTDIR/$name.time" 2>/dev/null || echo 0)" "$name"
  done <"$runlist" | sort -rn | head -10 | while read -r s n; do printf '  %ss %s\n' "$s" "$n"; done
fi

echo ""
if [ -n "$failed" ] || [ -n "$timedout" ]; then
  [ -n "$failed" ] && echo "run-all: FAILED ->$failed"
  if [ -n "$timedout" ]; then
    echo "run-all: TIMED OUT at ${TIMEOUT_SECS}s ->$timedout"
    echo "run-all: a timeout is this runner's ceiling, NOT an assertion failure; re-run the suite alone, or with RUN_ALL_TIMEOUT_SECS=<n>, before treating it as broken"
  fi
  echo "run-all: $count suites run${skipped:+, $skipped skipped for missing tooling}"
  exit 1
fi
echo "run-all: all $count suites passed${skipped:+, $skipped skipped for missing tooling}"
