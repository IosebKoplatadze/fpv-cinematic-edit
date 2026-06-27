---
name: fpv-cinematic-edit
description: Turn raw FPV drone footage into a stabilized, color-graded, cinematic video. Analyzes the clip (8/10/12-bit aware), stabilizes realistically via Gyroflow when embedded gyro is present (GPU-fast, rolling-shutter corrected) or ffmpeg vid.stab/deshake otherwise, applies an optional .cube LUT then auto-corrects exposure/saturation per-clip, adds a subtle filmic grade with cinematic bars or crop, and can compress to HEVC for smaller files. Use when the user wants to edit/grade/stabilize/color FPV or drone footage, "make this cinematic", "apply a LUT", "stabilize this video", "fix rolling shutter / jello", "compress the video", or process DJI/GoPro/.mp4/.mov action-cam clips.
---

# FPV Cinematic Edit

Produce a **realistic** cinematic render from FPV footage: stabilized but still alive, colorful but not garish. Every grade decision is derived from the clip, not a fixed preset.

All work is `scripts/fpv-edit.sh` (ffmpeg). Precondition: `ffmpeg` + `ffprobe` on PATH (`brew install ffmpeg`).

**Stabilizer auto-routes** (best first): **Gyroflow** if the clip has embedded gyro AND Gyroflow is installed → **vid.stab** if compiled in → native **`deshake`**.
- **Gyro footage (DJI / GoPro / Insta360) → install Gyroflow** (`brew install --cask gyroflow`). It's GPU-fast (minutes, not the ~1h vid.stab needs at 4K) and the only path that fixes **rolling shutter**. Detected via the `dbgi`/`gpmd` data stream (`ffprobe ... -show_entries stream=codec_tag_string`).
- No gyro: vid.stab two-pass; install a vidstab build (`brew install homebrew-ffmpeg/ffmpeg/ffmpeg --with-libvidstab`, source compile) or it falls back to `deshake`.

## Workflow (preview-gated — do NOT skip the gate)

1. **Analyze** — `fpv-edit.sh analyze IN` → writes `IN.fpvstats` (resolution, fps, avg luma/saturation, derived eq params). Read it; sanity-check the numbers before grading. Handles 8/10/12-bit (normalizes signalstats — a 10-bit clip reports luma 0–1023, not 0–255).
2. **Stabilize** — `fpv-edit.sh stabilize IN stab.mp4 [SMOOTHING]`. Gyro path: Gyroflow's own (realistic) smoothing — SMOOTHING is ignored. vid.stab path: default `10`, raise toward `15` if shaky, never lock off.
3. **Grade → PREVIEW** — `fpv-edit.sh grade stab.mp4 preview.mp4 --stats IN.fpvstats [--lut look.cube] [--cine 2.39] --preview`. Renders first 10s @720p **plus** `preview_before.png` / `preview_after.png` stills. **At 4K, preview from a short trimmed segment** (`ffmpeg -ss T -t 12 ...`) — never the whole clip.
4. **GATE** — show the user the preview + stills. **Wait for approval.** If they want it warmer/cooler/punchier/lifted, adjust and re-preview. Do not proceed on your own.
5. **Full render** — once approved, drop `--preview`: `fpv-edit.sh grade stab.mp4 final.mp4 --stats IN.fpvstats [--lut look.cube] [--cine 2.39] [--cine-mode crop]`.

## What each stage does

- **analyze**: samples ~1 frame/sec, averages luma + saturation (bit-depth normalized), nudges brightness/contrast/saturation toward filmic targets (luma~118, sat~70). Contrast is driven by **flatness** (low saturation = log profile needs pop), floored at 1.0. All clamped to stay realistic.
- **stabilize**: Gyroflow (gyro, GPU, rolling-shutter fix) or vid.stab two-pass (`optzoom=1` + 24px edge-crop & rescale so warped black borders never reach the frame — this kills edge-line flicker) or `deshake`.
- **grade**: optional `lut3d` (.cube) **first**, then analysis-driven `eq` auto-correct, gentle filmic S-curve, subtle teal-orange `colorbalance`, soft `vignette`, optional `--cine` bars **or** crop.

## Defaults & knobs

| Want | Do |
|------|-----|
| No LUT, fully procedural | omit `--lut` |
| Specific look | `--lut /path/look.cube` (applied before auto-correct) |
| Cinematic **bars** (keep frame, black bars) | `--cine 2.39` (default `--cine-mode bars`) |
| Cinematic **crop** (widescreen frame, no bars) | `--cine 1.78 --cine-mode crop` — cuts top/bottom pixels |
| **Vertical / Reels** (9:16) | `--cine 0.5625 --cine-mode crop --scale 1080x1920` — crops the sides, exports phone-vertical |
| Exact output size | `--scale 1080x1920` (applied last; any WxH) |
| More / less colorful | `--sat 1.40` (or lower) |
| Warmer skin tones | `--warm` |
| Recover bright/white sky | `--recover` |
| Lighter vignette | `--vignette PI/6` (smaller divisor = stronger) |
| **Smaller file, same quality** | `FPVEDIT_CODEC=hevc FPVEDIT_VBITRATE=40M` — H.265 ≈ half the size at 4K |
| Faster render | hardware encode is automatic on macOS; `FPVEDIT_HWENC=0` to force libx264 |
| Less stabilized / more raw (vid.stab) | lower SMOOTHING (e.g. `6`) |
| Punchier grade | edit targets in `analyze()` or saturation clamp — see [REFERENCE.md](REFERENCE.md) |

## Realism guardrails (the point of this skill)

- Saturation factor clamped to 1.25× max — no neon.
- Brightness nudge clamped to ±0.08 — no blown look.
- Stabilization smoothing modest — keep micro-motion so it reads as flown, not gimballed.
- S-curve and color balance values are deliberately small. If the user wants extreme, they must ask.
- HEVC compression target a high bitrate (≈40M for 4K60) so "smaller file" doesn't become "visibly worse".

Filter details, LUT sourcing, troubleshooting (jelly, black borders, banding): [REFERENCE.md](REFERENCE.md).
