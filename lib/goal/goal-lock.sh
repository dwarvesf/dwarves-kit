#!/usr/bin/env bash
# Kernel flock(2) mutual exclusion on fd 9 for goal state scripts.
# Lock files stay in place; the kernel releases the lock when fd 9 closes.
goal_lock() {
  local lf="${1:-}" limit="${GOAL_LOCK_TIMEOUT:-20}" tool="" start rc
  if command -v flock >/dev/null 2>&1; then tool=flock
  elif command -v perl >/dev/null 2>&1; then tool=perl
  else echo "REFUSED: goal-lock: neither flock nor perl is available" >&2; return 1; fi
  case "$limit" in ''|*[!0-9]*) limit=20 ;; esac
  case "$lf" in */*) [ -z "${lf%/*}" ] || mkdir -p "${lf%/*}" 2>/dev/null || { echo "REFUSED: goal-lock: cannot open '$lf'" >&2; return 1; } ;; esac
  if [ -z "$lf" ] || [ -d "$lf" ] || ! { exec 9>>"$lf"; } 2>/dev/null; then
    echo "REFUSED: goal-lock: cannot open '$lf'" >&2; return 1
  fi
  start="$SECONDS"
  while :; do
    rc=0
    if [ "$tool" = flock ]; then
      flock -n 9 2>/dev/null || rc=$?
    else
      perl -MFcntl=:flock -e 'open(my $f, ">&=", 9) or exit 3; exit(flock($f, LOCK_EX|LOCK_NB) ? 0 : 1)' 2>/dev/null || rc=$?
    fi
    [ "$rc" -eq 0 ] && return 0
    [ "$rc" -ne 1 ] && break
    if [ "$limit" -eq 0 ] || [ $((SECONDS - start)) -gt "$limit" ]; then break; fi
    sleep 0.1
  done
  exec 9>&- || true
  echo "REFUSED: goal-lock: could not lock '$lf' (rc=$rc)" >&2
  return 1
}
