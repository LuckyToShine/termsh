#!/usr/bin/env bash
# Runs a copy of cleansm whose ROOT points at a throwaway fixture tree.
set -euo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/cleansm"
WORK="$(mktemp -d)"
trap 'chmod -R u+rwx "$WORK"; rm -rf "$WORK"' EXIT
ROOT="$WORK/storage"
COPY="$WORK/cleansm"
OUT="$WORK/out"

sed "s|^ROOT=.*|ROOT='$ROOT'|" "$SCRIPT" > "$COPY"
# Stop here unless the copy really points at the fixture.
[[ "$(grep -c '^ROOT=' "$COPY")" -eq 1 ]] && grep -qxF "ROOT='$ROOT'" "$COPY"
! grep -q /storage/emulated "$COPY"

# A PATH with everything cleansm needs except fd.
NOFD="$WORK/nofd" STUB="$WORK/stub"
mkdir "$NOFD" "$STUB"
for tool in bash cat find grep ls mktemp numfmt rm sed sort stat xargs; do
  ln -s "$(type -P "$tool")" "$NOFD/$tool"
done

MEDIA=(
  top.jpg
  "DCIM/Camera/IMG 1.JPG"
  DCIM/Camera/clip.Mp4
  DCIM/Camera/-rf.png
  $'DCIM/Camera/new\nline.webp'
  'DCIM/Camera/*[a]?.gif'
  'DCIM/$(touch pwned)]/x.HEIC'
  $'DCIM/bad\xffbyte.jpeg'
  DCIM/.hidden/.jpg
  Ignored/a.mkv
  Pictures/Termux/decoy.mov
  Pictures/Documents/obsidian/decoy.webm
  Documents/obsidian2/a.heif
  Termux2/a.bmp
  Download/obsidian/a.dng
)
KEPT=(
  Documents/Obsidian/vault/note.png
  termux/keep.mp4
  Documents/report.pdf
  DCIM/Camera/notjpg
  DCIM/Camera/a.jpg.txt
  $'DCIM/Camera/a.jpg\nb.txt'
)

build() {
  if [[ -d "$ROOT" ]]; then
    chmod -R u+rwx "$ROOT"
    rm -rf "$ROOT"
  fi
  local file
  for file in "${MEDIA[@]}" "${KEPT[@]}"; do
    mkdir -p "$ROOT/$(dirname -- "$file")"
    printf '0123456789' > "$ROOT/$file"
  done
  echo '*' > "$ROOT/.ignore"
  mkdir -p "$ROOT/folder.jpg" "$ROOT/Android/data" "$WORK/outside"
  echo x > "$WORK/outside/linked.jpg"
  ln -s "$WORK/outside" "$ROOT/linkdir"
  ln -s "$WORK/outside/linked.jpg" "$ROOT/link.jpg"
  chmod 000 "$ROOT/Android/data"
}

snapshot() { { find "$ROOT" -print0 2>/dev/null || true; } | sort -z | cksum; }
ok() { echo "ok - $1"; }
fail() { echo "FAIL - $1" >&2; cat "$OUT" >&2; exit 1; }
expect() { grep -qF -- "$1" "$OUT" || fail "expected output: $1"; }
run() { ( cd "$WORK" && PATH="$1" bash "$COPY" "${@:2}" ) > "$OUT" 2>&1; }

check_finder() {
  local name="$1" path="$2" before file
  build
  before="$(snapshot)"
  run "$path" || fail "$name: dry run failed"
  expect "Media files: ${#MEDIA[@]}"
  expect "Reclaimable: 150B"
  ! grep -q 'Permission denied' "$OUT" || fail "$name: noise about Android/data"
  [[ "$(snapshot)" == "$before" ]] || fail "$name: dry run changed files"
  cp "$OUT" "$WORK/$name.report"
  ok "$name: dry run counts media and deletes nothing"

  run "$path" --apply || fail "$name: apply failed"
  expect "Files deleted: ${#MEDIA[@]}"
  expect "Space freed: 150B"
  for file in "${MEDIA[@]}"; do
    [[ ! -e "$ROOT/$file" ]] || fail "$name: not deleted: $file"
  done
  for file in "${KEPT[@]}" folder.jpg link.jpg linkdir/linked.jpg; do
    [[ -e "$ROOT/$file" ]] || fail "$name: wrongly deleted: $file"
  done
  [[ ! -e "$WORK/pwned" ]] || fail "$name: a folder name was executed"
  ok "$name: apply deletes only matching media and keeps protected folders"
}

if command -v fd >/dev/null 2>&1; then
  check_finder fd "$PATH"
  check_finder find "$NOFD"
  cmp "$WORK/fd.report" "$WORK/find.report" || fail "fd and find reports differ"
  ok "fd and find select the same set"
else
  check_finder find "$NOFD"
  echo "skip - fd is not installed"
fi

build
before="$(snapshot)"
for args in "--bogus" "--apply --bogus" "--bogus --apply" "extra"; do
  # shellcheck disable=SC2086
  ! run "$PATH" $args || fail "accepted: $args"
  [[ "$(snapshot)" == "$before" ]] || fail "deleted files with: $args"
done
ok "unknown arguments fail and delete nothing"

run "$PATH" --help || fail "help failed"
expect "Usage: cleansm"
ok "help prints usage"

# This fd reports one real file and then dies.
printf '#!%s\nprintf "%%s\\0" "%s"\necho "[fd error]: broken" >&2\nexit 1\n' \
  "$(type -P bash)" "$ROOT/top.jpg" > "$STUB/fd"
chmod +x "$STUB/fd"
! run "$STUB:$PATH" --apply || fail "a failed search was accepted"
expect "file search failed"
[[ "$(snapshot)" == "$before" ]] || fail "deleted files after a failed search"
ok "a failed search deletes nothing"

# This fd wrongly returns protected files, so only the last guard is left.
printf '#!%s\nprintf "%%s\\0" "%s" "%s"\n' "$(type -P bash)" \
  "$ROOT/termux/keep.mp4" "$ROOT/Documents/Obsidian/vault/note.png" > "$STUB/fd"
! run "$STUB:$PATH" --apply || fail "protected files were accepted"
expect "Files deleted: 0"
[[ "$(snapshot)" == "$before" ]] || fail "the guard let a protected file go"
ok "the guard before deletion refuses protected files"

chmod 500 "$ROOT/Ignored"
! run "$PATH" --apply || fail "a failed deletion exited zero"
expect "Files deleted: $((${#MEDIA[@]} - 1))"
expect "Space freed: 140B"
expect "1 files could not be deleted"
ok "failed deletions are reported and not counted"

chmod 000 "$ROOT"
! run "$PATH" || fail "an unreadable root was accepted"
expect "termux-setup-storage"
chmod 700 "$ROOT"
ok "an unreadable root fails with advice"

echo "All tests passed."
