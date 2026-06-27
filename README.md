# FPV Cinematic Edit

Turn raw FPV / drone footage into a **stabilized, color-graded, cinematic** video — realistic, not over-cooked. Built around `ffmpeg` for analysis + grading and **Gyroflow** for gyro-based stabilization (GPU-fast, fixes rolling shutter).

It works as a standalone CLI **and** as a [Claude Code](https://claude.com/claude-code) skill, so you can drive it by hand or just say *"make this FPV clip cinematic"*.

## What it does

- **Analyze** — probes the clip (8/10/12-bit aware) and derives a per-clip grade from its actual luma/saturation instead of a fixed preset.
- **Stabilize** — auto-routes to the best available tool:
  - **Gyroflow** if the file carries embedded gyro (DJI `dbgi`, GoPro `gpmd`, …) — GPU, minutes not hours, and the only path that corrects rolling-shutter "jello".
  - **vid.stab** two-pass (with an edge-crop fix that kills border flicker) if no gyro.
  - native **`deshake`** as a last resort.
- **Grade** — optional `.cube` LUT → analysis-driven exposure/saturation correction → filmic S-curve → subtle teal-orange → vignette → cinematic bars or crop. Realistic by default, with knobs for more color, warmer skin, and sky-highlight recovery.
- **Compress** — hardware H.264/H.265 (VideoToolbox on macOS); HEVC ≈ half the size at 4K with no visible loss.

## Prerequisites

- **ffmpeg + ffprobe** (required). vid.stab is optional; the script falls back to `deshake` without it.
- **Gyroflow** (recommended for DJI/GoPro/Insta360 — anything with embedded gyro).
- **macOS** gets hardware encode (VideoToolbox) automatically. On Linux/Windows it falls back to libx264/libx265 (`FPVEDIT_HWENC=0`), slower but identical output.

## Install

```bash
git clone https://github.com/IosebKoplatadze/fpv-cinematic-edit.git
cd fpv-cinematic-edit
./install.sh          # installs ffmpeg + gyroflow (Homebrew) and links the Claude Code skill
```

Or manually:

```bash
brew install ffmpeg
brew install --cask gyroflow
# optional: use as a Claude Code skill
ln -s "$PWD" ~/.claude/skills/fpv-cinematic-edit   # SKILL.md lives at repo root
```

## Quick start (CLI)

```bash
S=scripts/fpv-edit.sh

# 1. Analyze -> writes clip.fpvstats (resolution, fps, derived grade params)
bash $S analyze input.mp4 clip.fpvstats

# 2. Stabilize (auto: Gyroflow if gyro present, else vid.stab/deshake)
bash $S stabilize input.mp4 stab.mp4

# 3. Preview the grade (10s @720p + before/after stills) — review before committing
bash $S grade stab.mp4 preview.mp4 --stats clip.fpvstats --cine 1.78 --cine-mode crop --preview

# 4. Full render once you like the preview
bash $S grade stab.mp4 final.mp4 --stats clip.fpvstats --cine 1.78 --cine-mode crop
```

**At 4K, always preview from a short trimmed segment**, not the whole clip:
```bash
ffmpeg -ss 70 -t 12 -i stab.mp4 -c copy seg.mp4
bash $S grade seg.mp4 preview.mp4 --stats clip.fpvstats --cine 1.78 --cine-mode crop --preview
```

## Grade options

| Flag / env | Effect |
|---|---|
| `--lut look.cube` | apply a creative LUT (before auto-correct) |
| `--cine 1.78` (or 2.39) | target aspect ratio; `>1` landscape, `<1` portrait (e.g. `0.5625` = 9:16) |
| `--cine-mode crop` | cut to the AR (no bars): landscape trims top/bottom, portrait trims sides; `bars` = letterbox (default) |
| `--scale 1080x1920` | resize to an exact delivery size (applied last) — e.g. vertical Reels |
| `--vignette PI/6` | lighter vignette (smaller divisor = stronger) |
| `--sat 1.40` | more (or less) colorful |
| `--warm` | warmer midtones — fixes pale/white skin |
| `--recover` | roll off highlights + bluer sky — fixes blown white sky |
| `FPVEDIT_CODEC=hevc` | H.265 output, ~half the size at 4K |
| `FPVEDIT_VBITRATE=40M` | output bitrate |
| `FPVEDIT_HWENC=0` | force software libx264/libx265 |
| `FPVEDIT_NOGYRO=1` | skip Gyroflow, force vid.stab |

### Example: the "colorful realistic cinematic" look (HEVC, 16:9 crop)

```bash
FPVEDIT_CODEC=hevc FPVEDIT_VBITRATE=40M \
bash scripts/fpv-edit.sh grade stab.mp4 final.mp4 \
  --stats clip.fpvstats --sat 1.40 --warm --recover \
  --cine 1.78 --cine-mode crop --vignette PI/6
```

### Example: vertical 9:16 for Reels / Shorts (a 15s cut)

```bash
# trim the segment from the STABILIZED clip (e.g. 1:30-1:45), then grade vertical
ffmpeg -ss 90 -t 15 -i stab.mp4 -c:v libx264 -crf 14 -preset veryfast -an seg.mp4
bash scripts/fpv-edit.sh analyze seg.mp4 seg.fpvstats

FPVEDIT_CODEC=hevc FPVEDIT_VBITRATE=20M \
bash scripts/fpv-edit.sh grade seg.mp4 reel.mp4 \
  --stats seg.fpvstats --sat 1.40 --warm --recover \
  --cine 0.5625 --cine-mode crop --scale 1080x1920 --vignette PI/6
```

## Self-check

```bash
bash scripts/selfcheck.sh    # synthetic clip through the whole pipeline; prints PASS
```

## How it works / troubleshooting

See [SKILL.md](SKILL.md) for the workflow and guardrails, and [REFERENCE.md](REFERENCE.md) for filter-order rationale, bit-depth handling, the gyro-vs-vidstab decision, 4K performance notes, compression guidance, and a troubleshooting table (jello, edge flicker, neon, banding, file size).

## License

MIT — see [LICENSE](LICENSE).
