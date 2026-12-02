#!/usr/bin/env bash
# always: checks every shipped shell file parses under macOS /bin/bash 3.2
# test-bash32-parse.sh -- every shell file the kit ships (bin/, hooks/, lib/,
# scripts/, install.sh) must parse cleanly under Apple's stock /bin/bash 3.2.
#
# CI on macOS prepends Homebrew bash 5 to PATH, so `#!/usr/bin/env bash` runs
# under bash 5 there, while end-user Macs without Homebrew bash run `/bin/bash`
# (3.2). A 3.2-only parse error therefore ships undetected unless `/bin/bash -n`
# runs explicitly. Skips cleanly with exit 0 when `/bin/bash` is not 3.2
# (for example, Ubuntu CI where `/bin/bash` is 5.x).
set -uo pipefail
KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$KIT_DIR" || exit 1

BASH32="/bin/bash"
if [ ! -x "$BASH32" ]; then
  echo "SKIP: $BASH32 not found; bash 3.2 parse check runs on macOS"
  exit 0
fi

ver="$("$BASH32" -c 'printf "%s.%s" "${BASH_VERSINFO[0]:-0}" "${BASH_VERSINFO[1]:-0}"' 2>/dev/null || true)"
if [ "$ver" != "3.2" ]; then
  echo "SKIP: $BASH32 is ${ver:-unknown}, not 3.2; bash 3.2 parse check runs on macOS"
  exit 0
fi

checked=0
failed=0
failed_files=""

while IFS= read -r f; do
  [ -n "$f" ] || continue
  [ -f "$f" ] && [ ! -L "$f" ] || continue
  is_shell=0
  case "$f" in
    *.sh) is_shell=1 ;;
    *)
      IFS= read -r first_line < "$f" 2>/dev/null || first_line=""
      case "$first_line" in
        '#!'*bash*|'#!'*/sh|'#!'*' sh'|'#!'*' sh '*) is_shell=1 ;;
      esac
      ;;
  esac
  [ "$is_shell" -eq 1 ] || continue
  checked=$((checked + 1))
  if ! err="$("$BASH32" -n "$f" 2>&1)"; then
    failed=$((failed + 1))
    failed_files="${failed_files}${f}
"
    echo "FAIL: $f"
    printf '%s\n' "$err" | sed 's/^/  /'
  fi
done < <(git ls-files --cached --others --exclude-standard -- install.sh bin hooks lib scripts | LC_ALL=C sort -u)

if [ "$checked" -eq 0 ]; then
  echo "FAIL: no shipped shell files found to check" >&2
  exit 1
fi

if [ "$failed" -gt 0 ]; then
  echo ""
  echo "test-bash32-parse: $failed of $checked shipped shell file(s) failed /bin/bash ($ver) -n:"
  printf '%s' "$failed_files" | sed 's/^/  - /'
  exit 1
fi

echo "test-bash32-parse: all $checked shipped shell files parsed cleanly under /bin/bash $ver"
exit 0
