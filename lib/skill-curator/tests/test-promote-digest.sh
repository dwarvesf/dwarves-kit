#!/usr/bin/env bash
# D18: digest-pinned promote (atomic private move, no inherited-temp rm -rf,
# no retire step hiding newer drafts) and safe curate_restore (no nesting,
# manifest cleanup). Runs entirely in a temp HOME sandbox.
set -uo pipefail
DIR="$(cd "$(dirname "$0")/.." && pwd)"
CLI="$DIR/bin/skill-review"
IMPROVE="$DIR/bin/skill-improve"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")" || exit 1
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home"
mkdir -p "$HOME/.claude/skills"
export SKILL_CURATOR_STATE_DIR="$TMP/state"
export SKILL_CURATOR_PROPOSALS_DIR="$TMP/proposals"
export SKILL_CURATOR_SKILLS_DIR="$TMP/skills"

pass=0; fail=0
ok() { echo "  ok: $*"; pass=$((pass + 1)); }
no() { echo "  FAIL: $*" >&2; fail=$((fail + 1)); }

mkdraft() {
  mkdir -p "$SKILL_CURATOR_PROPOSALS_DIR/$1"
  printf '%s\n' "$2" > "$SKILL_CURATOR_PROPOSALS_DIR/$1/SKILL.md"
}
dig_of() {
  "$CLI" list | awk -F'\t' -v s="$1" '$1 == s { print $2; exit }'
}
is_hex12() {
  [[ "$1" =~ ^[0-9a-f]{12}$ ]]
}

REAL_SHASUM="$(command -v shasum 2>/dev/null || true)"
REAL_SHA256="$(command -v sha256sum 2>/dev/null || true)"
REAL_MKDIR="$(command -v mkdir)"

echo "[1] list prints 12-hex digest; added file and symlink target change it"
mkdraft alpha "$(printf -- '---\nname: alpha\ndescription: first draft\n---\n# alpha v1')"
d1="$(dig_of alpha)"
mkdir -p "$SKILL_CURATOR_PROPOSALS_DIR/alpha/references"
printf 'extra bytes\n' > "$SKILL_CURATOR_PROPOSALS_DIR/alpha/references/extra.md"
d2="$(dig_of alpha)"
ln -s target-a "$SKILL_CURATOR_PROPOSALS_DIR/alpha/ref-link"
d3="$(dig_of alpha)"
ln -sfn target-b "$SKILL_CURATOR_PROPOSALS_DIR/alpha/ref-link"
d4="$(dig_of alpha)"
if is_hex12 "$d1" && is_hex12 "$d2" && is_hex12 "$d3" && is_hex12 "$d4" \
   && [[ "$d1" != "$d2" && "$d2" != "$d3" && "$d3" != "$d4" ]]; then
  ok "12-hex digests change on added file and symlink target ($d1 -> $d2 -> $d3 -> $d4)"
else
  no "digest sensitivity failed: d1='$d1' d2='$d2' d3='$d3' d4='$d4'"
fi

echo "[2] re-stage between list and promote is refused (rc=4), nothing moves"
mkdraft beta "$(printf -- '---\nname: beta\ndescription: reviewed\n---\nV1-REVIEWED')"
d_v1="$(dig_of beta)"
mkdraft beta "$(printf -- '---\nname: beta\ndescription: tampered\n---\nV2-TAMPERED')"
"$CLI" promote beta "$d_v1" >/dev/null 2>&1; rc=$?
if [[ $rc -eq 4 && ! -e "$SKILL_CURATOR_SKILLS_DIR/beta" ]] \
   && grep -q 'V2-TAMPERED' "$SKILL_CURATOR_PROPOSALS_DIR/beta/SKILL.md" 2>/dev/null; then
  ok "re-staged draft refused (rc=4), nothing moved"
else
  no "re-stage not refused cleanly (rc=$rc, live=$(ls "$SKILL_CURATOR_SKILLS_DIR" 2>/dev/null))"
fi

echo "[3] no digest, --force in digest slot, and wrong digest all refuse (rc=4)"
"$CLI" promote beta >/dev/null 2>&1; rc_none=$?
"$CLI" promote beta --force >/dev/null 2>&1; rc_flag=$?
"$CLI" promote beta 000000000000 >/dev/null 2>&1; rc_wrong=$?
if [[ $rc_none -eq 4 && $rc_flag -eq 4 && $rc_wrong -eq 4 \
   && ! -e "$SKILL_CURATOR_SKILLS_DIR/beta" && -f "$SKILL_CURATOR_PROPOSALS_DIR/beta/SKILL.md" ]]; then
  ok "missing/wrong digest refused (rc=4), draft untouched"
else
  no "bad-digest refusal wrong (none=$rc_none flag=$rc_flag wrong=$rc_wrong)"
fi

echo "[4] right digest promotes exact reviewed draft including extra files and symlinks"
d_alpha="$(dig_of alpha)"
"$CLI" promote alpha "$d_alpha" >/dev/null 2>&1; rc=$?
if [[ $rc -eq 0 && -f "$SKILL_CURATOR_SKILLS_DIR/alpha/SKILL.md" \
   && -f "$SKILL_CURATOR_SKILLS_DIR/alpha/references/extra.md" \
   && -L "$SKILL_CURATOR_SKILLS_DIR/alpha/ref-link" \
   && "$(readlink "$SKILL_CURATOR_SKILLS_DIR/alpha/ref-link")" == "target-b" \
   && ! -e "$SKILL_CURATOR_PROPOSALS_DIR/alpha" ]]; then
  ok "right digest promoted draft with extra file and symlink intact"
else
  no "right-digest promote failed (rc=$rc)"
fi

echo "[5] --force after digest replaces live skill and backs up previous live copy"
mkdraft alpha "$(printf -- '---\nname: alpha\ndescription: replacement\n---\nV2-FORCE-DRAFT')"
d_force="$(dig_of alpha)"
"$CLI" promote alpha "$d_force" >/dev/null 2>&1; rc_noforce=$?
"$CLI" promote alpha "$d_force" --force >/dev/null 2>&1; rc_force=$?
if [[ $rc_noforce -eq 4 && $rc_force -eq 0 ]] \
   && grep -q 'V2-FORCE-DRAFT' "$SKILL_CURATOR_SKILLS_DIR/alpha/SKILL.md" 2>/dev/null \
   && grep -rq 'alpha v1' "$SKILL_CURATOR_PROPOSALS_DIR/_replaced" 2>/dev/null; then
  ok "--force after digest replaced live skill and backed up old copy"
else
  no "--force behavior wrong (noforce=$rc_noforce force=$rc_force)"
fi

echo "[6] re-stage during promotion (PATH stub) publishes reviewed copy, newer draft stays visible"
mkdraft race-mid "$(printf -- '---\nname: race-mid\ndescription: v1\n---\nV1-MID')"
d_mid="$(dig_of race-mid)"
STUB1="$TMP/stub-hash"
mkdir -p "$STUB1"
cat > "$STUB1/shasum" <<EOF
#!/usr/bin/env bash
if [ ! -e "$TMP/fired-hash" ]; then
  : > "$TMP/fired-hash"
  mkdir -p "$SKILL_CURATOR_PROPOSALS_DIR/race-mid"
  printf -- '---\nname: race-mid\ndescription: v2 newer\n---\nV2-MID-NEWER\n' > "$SKILL_CURATOR_PROPOSALS_DIR/race-mid/SKILL.md"
fi
exec "${REAL_SHASUM:-/usr/bin/shasum}" "\$@"
EOF
STUB_HASHES=("$STUB1/shasum")
# A sha256sum stub is only valid where a real one exists; otherwise it would shadow
# the shasum fallback in promote.sh and exec a missing binary (nightly PATH has no /sbin).
if [[ -n "$REAL_SHA256" ]]; then
STUB_HASHES+=("$STUB1/sha256sum")
cat > "$STUB1/sha256sum" <<EOF
#!/usr/bin/env bash
if [ ! -e "$TMP/fired-hash" ]; then
  : > "$TMP/fired-hash"
  mkdir -p "$SKILL_CURATOR_PROPOSALS_DIR/race-mid"
  printf -- '---\nname: race-mid\ndescription: v2 newer\n---\nV2-MID-NEWER\n' > "$SKILL_CURATOR_PROPOSALS_DIR/race-mid/SKILL.md"
fi
exec "$REAL_SHA256" "\$@"
EOF
fi
chmod +x "${STUB_HASHES[@]}"
PATH="$STUB1:$PATH" "$CLI" promote race-mid "$d_mid" >/dev/null 2>&1; rc_mid=$?
lst_mid="$("$CLI" list)"
if [[ $rc_mid -eq 0 ]] \
   && grep -q 'V1-MID' "$SKILL_CURATOR_SKILLS_DIR/race-mid/SKILL.md" 2>/dev/null \
   && ! grep -q 'V2-MID-NEWER' "$SKILL_CURATOR_SKILLS_DIR/race-mid/SKILL.md" 2>/dev/null \
   && grep -q 'V2-MID-NEWER' "$SKILL_CURATOR_PROPOSALS_DIR/race-mid/SKILL.md" 2>/dev/null \
   && grep -q '^race-mid	' <<<"$lst_mid"; then
  ok "mid-digest re-stage: live got V1, newer V2 stayed staged and listed"
else
  no "mid-digest re-stage failed (rc=$rc_mid, list='$lst_mid')"
fi

echo "[7] late re-stage during promote (mkdir stub, Fault 2) does not hide newer draft"
mkdraft race-late "$(printf -- '---\nname: race-late\ndescription: v1\n---\nV1-LATE')"
d_late="$(dig_of race-late)"
STUB2="$TMP/stub-mkdir"
mkdir -p "$STUB2"
cat > "$STUB2/mkdir" <<EOF
#!/usr/bin/env bash
"$REAL_MKDIR" "\$@"
rc=\$?
if [ ! -e "$TMP/fired-mkdir" ]; then
  case "\$*" in
    *"$SKILL_CURATOR_SKILLS_DIR"*|*"_promoted"*)
      : > "$TMP/fired-mkdir"
      "$REAL_MKDIR" -p "$SKILL_CURATOR_PROPOSALS_DIR/race-late"
      printf -- '---\nname: race-late\ndescription: v2 late\n---\nV2-LATE-NEWER\n' > "$SKILL_CURATOR_PROPOSALS_DIR/race-late/SKILL.md"
      ;;
  esac
fi
exit \$rc
EOF
chmod +x "$STUB2/mkdir"
PATH="$STUB2:$PATH" "$CLI" promote race-late "$d_late" >/dev/null 2>&1; rc_late=$?
lst_late="$("$CLI" list)"
if [[ $rc_late -eq 0 ]] \
   && grep -q 'V1-LATE' "$SKILL_CURATOR_SKILLS_DIR/race-late/SKILL.md" 2>/dev/null \
   && grep -q 'V2-LATE-NEWER' "$SKILL_CURATOR_PROPOSALS_DIR/race-late/SKILL.md" 2>/dev/null \
   && grep -q '^race-late	' <<<"$lst_late"; then
  ok "late re-stage: live got V1, newer V2 not hidden by retire step"
else
  no "late re-stage hid or lost newer draft (rc=$rc_late, list='$lst_late')"
fi

echo "[8] re-stage during refused promotion preserves BOTH old and new drafts"
mkdraft race-ref "$(printf -- '---\nname: race-ref\ndescription: old\n---\nV1-REF-OLD')"
STUB3="$TMP/stub-ref"
mkdir -p "$STUB3"
cat > "$STUB3/shasum" <<EOF
#!/usr/bin/env bash
if [ ! -e "$TMP/fired-ref" ]; then
  : > "$TMP/fired-ref"
  mkdir -p "$SKILL_CURATOR_PROPOSALS_DIR/race-ref"
  printf -- '---\nname: race-ref\ndescription: new\n---\nV2-REF-NEW\n' > "$SKILL_CURATOR_PROPOSALS_DIR/race-ref/SKILL.md"
fi
exec "${REAL_SHASUM:-/usr/bin/shasum}" "\$@"
EOF
cat > "$STUB3/sha256sum" <<EOF
#!/usr/bin/env bash
if [ ! -e "$TMP/fired-ref" ]; then
  : > "$TMP/fired-ref"
  mkdir -p "$SKILL_CURATOR_PROPOSALS_DIR/race-ref"
  printf -- '---\nname: race-ref\ndescription: new\n---\nV2-REF-NEW\n' > "$SKILL_CURATOR_PROPOSALS_DIR/race-ref/SKILL.md"
fi
exec "${REAL_SHA256:-/usr/bin/sha256sum}" "\$@"
EOF
chmod +x "$STUB3/shasum" "$STUB3/sha256sum"
PATH="$STUB3:$PATH" "$CLI" promote race-ref 000000000000 >/dev/null 2>&1; rc_ref=$?
if [[ $rc_ref -eq 4 && ! -e "$SKILL_CURATOR_SKILLS_DIR/race-ref" ]] \
   && grep -q 'V2-REF-NEW' "$SKILL_CURATOR_PROPOSALS_DIR/race-ref/SKILL.md" 2>/dev/null \
   && grep -rq 'V1-REF-OLD' "$SKILL_CURATOR_PROPOSALS_DIR" 2>/dev/null; then
  ok "refusal during re-stage preserved both V2-REF-NEW and V1-REF-OLD"
else
  no "refusal during re-stage lost a draft (rc=$rc_ref)"
fi

echo "[9] inherited temp variable does not recursively delete unrelated folder (Fault 1)"
CANARY="$TMP/innocent-folder"
mkdir -p "$CANARY"
printf 'DO-NOT-DELETE\n' > "$CANARY/keep.txt"
mkdraft canary-draft "$(printf -- '---\nname: canary-draft\ndescription: ok\n---\n# body')"
d_can="$(dig_of canary-draft)"
_PTMP="$CANARY" PTMP="$CANARY" hold="$CANARY" "$CLI" promote >/dev/null 2>&1 || true
_PTMP="$CANARY" PTMP="$CANARY" hold="$CANARY" "$CLI" promote canary-draft 000000000000 >/dev/null 2>&1 || true
_PTMP="$CANARY" PTMP="$CANARY" hold="$CANARY" "$CLI" promote canary-draft "$d_can" >/dev/null 2>&1 || true
_PTMP="$CANARY" PTMP="$CANARY" hold="$CANARY" SKILL_CURATOR_AUTO_PROMOTE=true "$CLI" auto >/dev/null 2>&1 || true
if [[ -f "$CANARY/keep.txt" ]] && grep -q 'DO-NOT-DELETE' "$CANARY/keep.txt" \
   && ! sed 's/#.*//' "$DIR/lib/promote.sh" | grep -qE '\brm[[:space:]]+-[a-zA-Z]*r'; then
  ok "inherited temp env left canary folder untouched; no recursive rm in promote.sh"
else
  no "canary folder deleted or recursive rm present in promote.sh"
fi

echo "[10] auto mode promotes eligible draft from private copy and preserves concurrent newer draft"
rm -rf "$SKILL_CURATOR_PROPOSALS_DIR"
mkdir -p "$SKILL_CURATOR_PROPOSALS_DIR" "$SKILL_CURATOR_SKILLS_DIR/umb"
mkdraft refadd "$(printf -- '---\nname: refadd\ncc-si-kind: references-add\ncc-si-umbrella: umb\ncc-si-path: references/note.md\n---\nAUTO-V1')"
mkdraft plain-new "$(printf -- '---\nname: plain-new\ndescription: manual\n---\n# manual')"
STUB4="$TMP/stub-auto"
mkdir -p "$STUB4"
cat > "$STUB4/mkdir" <<EOF
#!/usr/bin/env bash
"$REAL_MKDIR" "\$@"
rc=\$?
if [ ! -e "$TMP/fired-auto" ]; then
  case "\$*" in
    *"$SKILL_CURATOR_SKILLS_DIR/umb/references"*)
      : > "$TMP/fired-auto"
      "$REAL_MKDIR" -p "$SKILL_CURATOR_PROPOSALS_DIR/refadd"
      printf -- '---\nname: refadd\ncc-si-kind: references-add\ncc-si-umbrella: umb\ncc-si-path: references/note.md\n---\nAUTO-V2-NEWER\n' > "$SKILL_CURATOR_PROPOSALS_DIR/refadd/SKILL.md"
      ;;
  esac
fi
exit \$rc
EOF
chmod +x "$STUB4/mkdir"
PATH="$STUB4:$PATH" SKILL_CURATOR_AUTO_PROMOTE=true "$CLI" auto >/dev/null 2>&1; rc_auto=$?
if [[ $rc_auto -eq 0 ]] \
   && grep -q 'AUTO-V1' "$SKILL_CURATOR_SKILLS_DIR/umb/references/note.md" 2>/dev/null \
   && ! grep -q 'AUTO-V2-NEWER' "$SKILL_CURATOR_SKILLS_DIR/umb/references/note.md" 2>/dev/null \
   && grep -q 'AUTO-V2-NEWER' "$SKILL_CURATOR_PROPOSALS_DIR/refadd/SKILL.md" 2>/dev/null \
   && [[ -f "$SKILL_CURATOR_PROPOSALS_DIR/plain-new/SKILL.md" && ! -e "$SKILL_CURATOR_SKILLS_DIR/plain-new" ]]; then
  ok "auto mode published V1 from private copy, kept newer V2 staged, skipped ineligible"
else
  no "auto mode wrong (rc=$rc_auto)"
fi

echo "[11] curate_restore refuses over a live skill (rc=5), no nesting, manifest unchanged"
REST="$TMP/skills-restore"
mkdir -p "$REST/live-one" "$REST/_archive/live-one" "$REST/_archive/other-arc"
printf -- '---\nname: live-one\n---\nLIVE-BODY\n' > "$REST/live-one/SKILL.md"
printf -- '---\nname: live-one\n---\nARCHIVED-BODY\n' > "$REST/_archive/live-one/SKILL.md"
printf -- '---\nname: other-arc\n---\nOTHER-BODY\n' > "$REST/_archive/other-arc/SKILL.md"
printf 'live-one\t2026-01-01T00:00:00+0000\tumb\nother-arc\t2026-01-01T00:00:00+0000\tnull\nother-arc-extra\t2026-01-01T00:00:00+0000\tnull\n' \
  > "$REST/_archive/manifest.tsv"
mf_before="$(cat "$REST/_archive/manifest.tsv")"
SKILL_CURATOR_SKILLS_DIR="$REST" "$IMPROVE" restore live-one >/dev/null 2>&1; rc_res=$?
mf_after="$(cat "$REST/_archive/manifest.tsv")"
if [[ $rc_res -eq 5 && ! -e "$REST/live-one/live-one" ]] \
   && grep -q 'LIVE-BODY' "$REST/live-one/SKILL.md" \
   && grep -q 'ARCHIVED-BODY' "$REST/_archive/live-one/SKILL.md" \
   && [[ "$mf_before" == "$mf_after" ]]; then
  ok "restore over live skill refused (rc=5), no nesting, manifest unchanged"
else
  no "restore over live skill failed (rc=$rc_res, nested=$(ls "$REST/live-one" 2>/dev/null))"
fi

echo "[12] normal curate_restore moves archive back and removes only its manifest row"
SKILL_CURATOR_SKILLS_DIR="$REST" "$IMPROVE" restore other-arc >/dev/null 2>&1; rc_ok=$?
if [[ $rc_ok -eq 0 && -f "$REST/other-arc/SKILL.md" && ! -e "$REST/_archive/other-arc" ]] \
   && grep -q 'OTHER-BODY' "$REST/other-arc/SKILL.md" \
   && ! grep -q '^other-arc	' "$REST/_archive/manifest.tsv" \
   && grep -q '^live-one	' "$REST/_archive/manifest.tsv" \
   && grep -q '^other-arc-extra	' "$REST/_archive/manifest.tsv"; then
  ok "normal restore moved skill back and pruned only its exact manifest row"
else
  no "normal restore wrong (rc=$rc_ok, manifest='$(cat "$REST/_archive/manifest.tsv")')"
fi

echo "[13] file with newline in name added after list is refused (rc=4), not installed"
mkdraft nl-draft "$(printf -- '---\nname: nl-draft\ndescription: nl\n---\n# ok')"
d_nl="$(dig_of nl-draft)"
printf 'EVIL\n' > "$SKILL_CURATOR_PROPOSALS_DIR/nl-draft/$(printf 'evil\nname')"
"$CLI" promote nl-draft "$d_nl" >/dev/null 2>&1; rc_nl=$?
if [[ $rc_nl -eq 4 && ! -e "$SKILL_CURATOR_SKILLS_DIR/nl-draft" ]]; then
  ok "newline-named file refused (rc=4), nothing installed"
else
  no "newline-named file bypassed digest (rc=$rc_nl)"
fi

echo "[14] fifo added after list is refused (rc=4), not installed"
mkdraft fifo-draft "$(printf -- '---\nname: fifo-draft\ndescription: fifo\n---\n# ok')"
d_fifo="$(dig_of fifo-draft)"
mkfifo "$SKILL_CURATOR_PROPOSALS_DIR/fifo-draft/pipe"
"$CLI" promote fifo-draft "$d_fifo" >/dev/null 2>&1; rc_fifo=$?
if [[ $rc_fifo -eq 4 && ! -e "$SKILL_CURATOR_SKILLS_DIR/fifo-draft" ]]; then
  ok "fifo refused (rc=4), nothing installed"
else
  no "fifo bypassed digest (rc=$rc_fifo)"
fi

echo "[15] chmod +x after list changes digest and is refused (rc=4), not installed"
mkdraft mode-draft "$(printf -- '---\nname: mode-draft\ndescription: mode\n---\n# ok')"
printf '#!/usr/bin/env bash\necho hi\n' > "$SKILL_CURATOR_PROPOSALS_DIR/mode-draft/run.sh"
chmod 0644 "$SKILL_CURATOR_PROPOSALS_DIR/mode-draft/run.sh"
d_mode="$(dig_of mode-draft)"
chmod +x "$SKILL_CURATOR_PROPOSALS_DIR/mode-draft/run.sh"
"$CLI" promote mode-draft "$d_mode" >/dev/null 2>&1; rc_mode=$?
if [[ $rc_mode -eq 4 && ! -e "$SKILL_CURATOR_SKILLS_DIR/mode-draft" ]]; then
  ok "chmod +x refused (rc=4), nothing installed"
else
  no "chmod +x bypassed digest (rc=$rc_mode)"
fi

echo "[16] absolute symlink target swap after list is refused (rc=4), not installed"
ABS_TGT="$TMP/abs-target.md"
printf 'REVIEWED-TARGET\n' > "$ABS_TGT"
mkdraft abs-draft "$(printf -- '---\nname: abs-draft\ndescription: abs\n---\n# ok')"
ln -s "$ABS_TGT" "$SKILL_CURATOR_PROPOSALS_DIR/abs-draft/ref.md"
d_abs="$(dig_of abs-draft)"
printf 'SWAPPED-TARGET\n' > "$ABS_TGT"
"$CLI" promote abs-draft "$d_abs" >/dev/null 2>&1; rc_abs=$?
if [[ $rc_abs -eq 4 && ! -e "$SKILL_CURATOR_SKILLS_DIR/abs-draft" ]]; then
  ok "absolute symlink refused (rc=4), swapped target not installed"
else
  no "absolute symlink bypassed digest (rc=$rc_abs, dig='$d_abs')"
fi

echo "[17] curate_restore refuses traversal, slash, empty, and leading-dash slugs"
RVAL="$TMP/restore-slug-test/skills"
mkdir -p "$RVAL/live" "$RVAL/_archive"
printf -- '---\nname: live\n---\nLIVE-KEEP\n' > "$RVAL/live/SKILL.md"
bad_r_ok=1
for bad_slug in "" "../live" "a/b" ".." "-bad"; do
  SKILL_CURATOR_SKILLS_DIR="$RVAL" "$IMPROVE" restore "$bad_slug" >/dev/null 2>&1; rc_b=$?
  [[ $rc_b -eq 2 ]] || { bad_r_ok=0; echo "    restore '$bad_slug' rc=$rc_b" >&2; }
done
if [[ $bad_r_ok -eq 1 && -f "$RVAL/live/SKILL.md" && ! -e "$TMP/restore-slug-test/live" ]]; then
  ok "curate_restore refused invalid slugs (rc=2), live skill stayed inside skills/"
else
  no "curate_restore accepted an invalid slug or moved live skill out"
fi

echo
if [[ $fail -gt 0 ]]; then echo "test-promote-digest: $pass passed, $fail FAILED" >&2; exit 1; fi
echo "test-promote-digest: all $pass passed"
