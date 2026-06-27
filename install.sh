#!/usr/bin/env bash
# install.sh — set up the FPV Cinematic Edit toolchain and (optionally) the Claude Code skill.
# macOS: installs via Homebrew. Other OS: prints what to install, still links the skill.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"

echo "== FPV Cinematic Edit installer =="

if command -v brew >/dev/null 2>&1; then
  command -v ffmpeg  >/dev/null 2>&1 || { echo "-> installing ffmpeg";  brew install ffmpeg; }
  [ -x /Applications/Gyroflow.app/Contents/MacOS/gyroflow ] || command -v gyroflow >/dev/null 2>&1 \
    || { echo "-> installing gyroflow"; brew install --cask gyroflow; }
else
  echo "Homebrew not found. Install these manually:"
  echo "  - ffmpeg + ffprobe   (required)   https://ffmpeg.org/download.html"
  echo "  - Gyroflow           (recommended) https://gyroflow.xyz/"
fi

# Optional: link as a Claude Code skill so 'make this FPV clip cinematic' just works.
skills="$HOME/.claude/skills"
if [ -d "$HOME/.claude" ]; then
  mkdir -p "$skills"
  link="$skills/fpv-cinematic-edit"
  if [ -e "$link" ] && [ ! -L "$link" ]; then
    echo "NOTE: $link exists and is not a symlink — leaving it alone."
  else
    ln -sfn "$here" "$link"
    echo "-> linked Claude Code skill: $link -> $here"
  fi
fi

echo ""
echo "== checks =="
command -v ffmpeg >/dev/null 2>&1 && echo "ffmpeg:   $(ffmpeg -version | head -1)" || echo "ffmpeg:   MISSING (required)"
ffmpeg -hide_banner -filters 2>/dev/null | grep -q vidstabdetect && echo "vid.stab: yes" || echo "vid.stab: no (deshake fallback; gyro footage uses Gyroflow anyway)"
{ [ -x /Applications/Gyroflow.app/Contents/MacOS/gyroflow ] || command -v gyroflow >/dev/null 2>&1; } \
  && echo "gyroflow: yes" || echo "gyroflow: no (install for gyro-based stabilization)"

echo ""
echo "Done. Try:  bash $here/scripts/selfcheck.sh"
