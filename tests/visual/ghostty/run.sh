#!/usr/bin/env bash
# Visual tests in a real Ghostty window: each scene runs Neovim with only
# purrview loaded, the window is screenshotted once the scene is ready, and
# the screenshot is compared with tests/visual/golden/<scene>.png (SSIM).
#
#   tests/visual/ghostty/run.sh [scene ...]
#   UPDATE=1 tests/visual/ghostty/run.sh      # (re)write the goldens
#
# macOS only: needs Ghostty.app, swiftc, ffmpeg, the JetBrainsMono Nerd Font
# and Screen Recording permission for the terminal running this script.
# Goldens depend on font rendering and display scale: regenerate them on the
# machine that checks them.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
HERE="$ROOT/tests/visual/ghostty"
GOLDEN="$ROOT/tests/visual/golden"
OUT="$ROOT/tests/visual/.out"
BIN="$OUT/bin"
TITLE=purrview-visual
# Whole window, and the minimap strip on its own: the strip is a small part
# of the window, so a whole-window score alone misses real strip changes.
MIN_SSIM=${PURRVIEW_VISUAL_MIN_SSIM:-0.985}
MIN_STRIP_SSIM=${PURRVIEW_VISUAL_MIN_STRIP_SSIM:-0.98}

die() { printf 'visual: %s\n' "$*" >&2; exit 1; }
[ "$(uname)" = Darwin ] || die "macOS only"
[ -d /Applications/Ghostty.app ] || die "Ghostty.app not in /Applications"
for b in swiftc ffmpeg nvim; do command -v "$b" >/dev/null || die "$b not on PATH"; done

rm -rf "$OUT/run"
mkdir -p "$OUT/run" "$BIN" "$GOLDEN"
if [ ! -x "$BIN/winid" ] || [ "$HERE/winid.swift" -nt "$BIN/winid" ]; then
  swiftc -O "$HERE/winid.swift" -o "$BIN/winid" 2>/dev/null || die "failed to compile winid.swift"
fi
"$BIN/winid" "$TITLE" >/dev/null 2>&1 && die "a $TITLE window is already open; close it first"

if [ $# -gt 0 ]; then
  scenes=("$@")
else
  scenes=()
  for f in "$HERE"/scenes/*.lua; do scenes+=("$(basename "$f" .lua)"); done
fi

# ssim <a.png> <b.png> [crop]: crop is an ffmpeg crop spec applied to both.
ssim() {
  local graph="[0:v][1:v]ssim"
  if [ -n "${3:-}" ]; then
    graph="[0:v]crop=$3[a];[1:v]crop=$3[b];[a][b]ssim"
  fi
  # The SSIM summary is logged at info level: -v error would hide it.
  ffmpeg -v info -nostats -i "$1" -i "$2" -lavfi "$graph" -f null - 2>&1 \
    | sed -n 's/.*All:\([0-9.]*\).*/\1/p' | tail -1
}

# Crop spec for the strip: the rightmost (width + 1) cells plus the window
# padding, full height (from the scene's json: strip width, cell pixels).
strip_crop() {
  nvim --clean --headless -l /dev/stdin "$1" <<'LUA'
local d = vim.json.decode(vim.fn.readfile(_G.arg[1])[1])
local w = ((d.strip or {}).width or 12) + 1
local cw = (d.cell or {}).w or 20
io.stdout:write(string.format("%d:ih:iw-%d:0", w * cw + 2 * cw, w * cw + 2 * cw))
LUA
}

ge() { awk -v s="${1:-0}" -v m="$2" 'BEGIN { exit !(s >= m) }'; }

current=""
# Whatever happens, tell the current scene's Neovim to quit, so no Ghostty
# window is left behind for the next run to trip over.
on_exit() {
  [ -n "$current" ] && touch "$OUT/run/$current.quit"
  for _ in $(seq 1 50); do "$BIN/winid" "$TITLE" >/dev/null 2>&1 || return 0; sleep 0.1; done
  echo "visual: warning: a $TITLE window is still open" >&2
}
trap on_exit EXIT

pass=0
fail=0
for name in "${scenes[@]}"; do
  current=$name
  run="$OUT/run"
  cat >"$run/$name.conf" <<CONF
command = /usr/bin/env PURRVIEW_TEST_SETUP=$ROOT/tests/integration/herdr/driver.lua PURRVIEW_IT_DIR=$HERE/scenes PURRVIEW_IT_SCENARIO=$name PURRVIEW_IT_OUT=$run PURRVIEW_IT_QUIT_ON_MARKER=1 $(command -v nvim) --clean -u $ROOT/tests/minimal_init.lua $ROOT/tests/fixtures/sample.lua
CONF
  open -na Ghostty.app --args --config-default-files=false \
    --config-file="$HERE/ghostty.conf" --config-file="$run/$name.conf"
  info=""
  for _ in $(seq 1 100); do
    info=$("$BIN/winid" "$TITLE" 2>/dev/null) && break
    sleep 0.1
  done
  [ -n "$info" ] || die "Ghostty window never appeared"
  wid=${info%% *}
  for _ in $(seq 1 200); do [ -e "$run/$name.ready" ] && break; sleep 0.1; done
  [ -e "$run/$name.ready" ] || die "$name never became ready"
  if grep -q '"error"' "$run/$name.json"; then
    die "$name failed: $(cat "$run/$name.json")"
  fi
  sleep 0.5
  screencapture -x -o -l"$wid" "$run/$name.png"
  touch "$run/$name.quit"
  closed=0
  for _ in $(seq 1 50); do
    if ! "$BIN/winid" "$TITLE" >/dev/null 2>&1; then closed=1; break; fi
    sleep 0.1
  done
  # The next scene finds its window by title: a window still open would be
  # screenshotted in its place.
  [ $closed = 1 ] || die "$name: Ghostty window did not close"
  current=""

  if [ "${UPDATE:-}" = 1 ]; then
    cp "$run/$name.png" "$GOLDEN/$name.png"
    echo "new  $name (golden written; review it)"
    continue
  fi
  if [ ! -e "$GOLDEN/$name.png" ]; then
    echo "FAIL $name (no golden: run with UPDATE=1 and review it)"
    fail=$((fail + 1))
    continue
  fi
  score=$(ssim "$run/$name.png" "$GOLDEN/$name.png")
  crop=$(strip_crop "$run/$name.json")
  strip=$(ssim "$run/$name.png" "$GOLDEN/$name.png" "$crop")
  if ge "$score" "$MIN_SSIM" && ge "$strip" "$MIN_STRIP_SSIM"; then
    echo "ok   $name (ssim $score, strip $strip)"
    pass=$((pass + 1))
  else
    ffmpeg -v error -y -i "$run/$name.png" -i "$GOLDEN/$name.png" \
      -lavfi "[0:v][1:v]blend=all_mode=difference" "$run/$name.diff.png" || true
    echo "FAIL $name (ssim ${score:-?} >= $MIN_SSIM? strip ${strip:-?} >= $MIN_STRIP_SSIM?; see $run/$name.diff.png)"
    fail=$((fail + 1))
  fi
done
echo "visual: $pass passed, $fail failed"
[ $fail = 0 ]
