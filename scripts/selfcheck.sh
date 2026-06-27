#!/usr/bin/env bash
# selfcheck.sh — synthetic end-to-end test of fpv-edit.sh. Requires ffmpeg + libvidstab.
# Passes iff analyze/stabilize/grade(preview+full) all produce non-empty outputs.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
fpv="$here/fpv-edit.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
ok() { [ -s "$1" ] || { echo "FAIL: $1 missing/empty"; exit 1; }; echo "ok: $1"; }

command -v ffmpeg >/dev/null || { echo "SKIP: ffmpeg not installed"; exit 0; }

# Synthetic 5s clip with injected camera shake (rotate by a time-varying angle).
ffmpeg -y -hide_banner -f lavfi -i testsrc2=size=1280x720:rate=30:duration=5 \
  -vf "rotate=0.03*sin(2*PI*t):c=black,format=yuv420p" "$tmp/in.mp4" 2>/dev/null
ok "$tmp/in.mp4"

bash "$fpv" analyze   "$tmp/in.mp4" "$tmp/in.fpvstats" >/dev/null; ok "$tmp/in.fpvstats"
grep -q '^EQ_CONTRAST=' "$tmp/in.fpvstats" || { echo "FAIL: stats missing derived params"; exit 1; }

bash "$fpv" stabilize "$tmp/in.mp4" "$tmp/stab.mp4" 10 >/dev/null 2>&1; ok "$tmp/stab.mp4"

bash "$fpv" grade "$tmp/stab.mp4" "$tmp/preview.mp4" --stats "$tmp/in.fpvstats" --cine 2.39 --preview >/dev/null 2>&1
ok "$tmp/preview.mp4"; ok "$tmp/preview_after.png"

bash "$fpv" grade "$tmp/stab.mp4" "$tmp/final.mp4" --stats "$tmp/in.fpvstats" --cine 2.39 >/dev/null 2>&1
ok "$tmp/final.mp4"

echo "PASS"
