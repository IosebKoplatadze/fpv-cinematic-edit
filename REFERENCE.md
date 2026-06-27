# FPV Cinematic Edit — Reference

## Why this filter order

LUT → eq → curves → colorbalance → vignette → letterbox.

- **LUT first**: a `.cube` is a creative look authored for log/flat input. Apply it before any correction so it sees footage close to what its author expected.
- **eq after LUT**: per-clip exposure/saturation varies shot to shot; auto-correcting *after* the look normalises brightness regardless of which LUT is used. This is why "Both — LUT then auto-correct" beats LUT-only.
- **curves**: a mild filmic S-curve (lift shadows ~0.02, roll highlights to ~0.98) gives the "film" feel without crushing.
- **colorbalance**: tiny teal-in-shadows / orange-in-mids push. Numbers are intentionally ≤0.05.
- **vignette / letterbox** last, as finishing.

## Stabilization — pick the tool by what the footage carries

The script auto-routes: **Gyroflow (gyro) → vid.stab → deshake**. Override: `FPVEDIT_NOGYRO=1`.

### Gyroflow (preferred for any gyro-equipped cam) — THE field lesson

DJI / GoPro / Insta360 embed per-frame IMU data. Detect it: `ffprobe -v error -show_entries stream=codec_tag_string -of csv=p=0 IN` → look for `dbgi` (DJI debug/IMU), `gpmd` (GoPro). DJI files also expose `djmd` (telemetry) and a `comment` like `EIS:RS` meaning RockSteady gyro is present but **not baked in** — exactly the file you want for post stabilization.

Why it wins:
- **Speed**: GPU pass. A 2:46 4K60 clip stabilized in **~3.7 min**. The same clip in vid.stab spent **54+ min in detect alone** and wasn't done — vidstabdetect is single-threaded and decodes every full-res frame. At 4K, vid.stab is effectively a non-starter.
- **Rolling shutter**: Gyroflow corrects the FPV "jello"/wavy-line wobble. vid.stab fundamentally cannot (it only warps whole frames).
- **No black borders**: gyro + lens profile fill the frame; drone footage needs almost no crop.

CLI (Gyroflow 1.6, headless): `gyroflow IN -f --stdout-progress -r "apple m" -p "{ 'codec':'H.265/HEVC','bitrate':100,'use_gpu':true,'audio':true }" -t _gftmp`. It auto-loads the lens profile from file metadata (12k+ profiles bundled) and applies its default realistic smoothing. Output is written next to the input with the `-t` suffix; the script moves it to the requested path. Binary on macOS: `/Applications/Gyroflow.app/Contents/MacOS/gyroflow` (or `gyroflow` on PATH, or `FPVEDIT_GYROFLOW`).

### vid.stab (no gyro data) — two-pass

1. `vidstabdetect=shakiness=6:accuracy=15:result=transforms.trf` — analysis only (`-f null -`).
2. `vidstabtransform=input=...:smoothing=N:zoom=1:optzoom=1:crop=black:interpol=bilinear` → then **`crop=W-48:H-48:24:24,scale=W:H`** → `unsharp`.

- **smoothing N** = frames averaged. 10 ≈ realistic, 15 settles residual shake, 30 ≈ gimbal-locked (avoid for FPV).
- **Edge-line flicker fix**: optzoom alone can still let a 1–2px black border touch the frame as it warps — reads as "lines jumping at the edges". The 24px crop-then-rescale guarantees output is sourced only from interior pixels. Verify objectively: min edge luma should be well above 0 (an un-fixed clip reads YMIN=0 there).
- **Only viable at ≤1080p**: at 4K, downscale to a 1080p30 proxy first, or use Gyroflow.

## LUTs (.cube)

- Match the LUT to your camera's color profile (GoPro Flat, DJI D-Cinelike, etc.). A Rec.709-display LUT on already-rec709 footage will double-contrast.
- Free sources: camera vendor LUT packs. Place the `.cube` anywhere and pass `--lut /path/to.cube`.
- No LUT? The procedural path (eq + curves + colorbalance) alone gives a clean graded look.

## Tuning the procedural grade

In `scripts/fpv-edit.sh`, `analyze()`:
- Target luma `118` → raise for brighter, lower for moodier.
- Saturation target `70` and clamp `1.25` → raise clamp for punchier (risks neon).
- Contrast: stepped by luma band; widen steps for more contrast.

In `grade()`:
- `curves=master=...` control points — steepen the middle for more contrast.
- `colorbalance` rs/bs/rm/bm — increase magnitude for stronger teal-orange.

## Bit depth (10-bit footage)

DJI `_D` / D-Log-M, HLG, and most modern drone footage is **10-bit** (`pix_fmt` ends `10le`). `signalstats` reports luma/saturation on the **source bit-depth scale** — 0–1023 for 10-bit, not 0–255. `analyze()` reads `pix_fmt`, picks `maxval` (1023/4095/65535), and rescales to 8-bit before any grade math. Skip this and a 10-bit clip looks "blown" (luma ~600) and gets a backwards grade. The `eq`/`curves` multipliers themselves are scale-independent, so the same `.fpvstats` applies to any later re-encode of the same content.

## Encoding, speed & compression

- **Hardware encode (macOS)**: `set_venc` auto-picks `h264_videotoolbox` (or `hevc_videotoolbox`). At 4K60 it is *many ×* faster than libx264 `-preset slow` with no effect on stabilization quality. `FPVEDIT_HWENC=0` forces libx264.
- **Smaller files**: `FPVEDIT_CODEC=hevc` → H.265. At 4K, HEVC ≈ **half the size** of H.264 at matched quality. Trade-off: older players/browsers may not decode H.265. Keep H.264 for universal sharing, HEVC for a compact master.
- **Bitrate**: `FPVEDIT_VBITRATE` (e.g. `80M` h264, `40M` hevc for 4K60). "Compress without quality loss" = HEVC at a still-high bitrate, **not** a low H.264 bitrate. VideoToolbox is bitrate-based (no `-crf`); the libx264/libx265 fallback uses CRF.
- **Avoid double generation loss**: re-encoding the already-graded H.264 to compress it stacks two lossy passes. Instead re-run `grade` from the stabilized intermediate with the new codec/crop — one lossy pass.

## Cinematic framing: bars vs crop (`--cine-mode`)

`--cine AR` sets the target aspect (2.39, 1.78…). Mode picks how:
- **`bars`** (default): `drawbox` paints black bars, frame size unchanged. On 4:3 source, 2.39 bars are huge (thin content strip).
- **`crop`**: cuts top/bottom pixels so the *frame itself* is widescreen, no bars baked in. 4:3 → 16:9 = `3840×2880 → 3840×2160`, losing some top/bottom image. Use when the user wants no black borders in the file.

## ffprobe gotchas

- CSV separator override (`-of csv=p=0:s=" "`) is rejected by some builds ("Failed to parse option string"). Use default-comma `-of csv=p=0` and split on `,` with `IFS=,`.
- DJI files carry extra streams (`djmd`, `dbgi` data; an mjpeg thumbnail). Always `-select_streams v:0` for the real video, and expect **no audio** on FPV air units.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| "Lines jumping" at frame edges | warped black border touching the edge; the vid.stab path's 24px crop+rescale fixes it. If still present, raise SMOOTHING. |
| Wavy "jello" lines that bend | rolling shutter — vid.stab/deshake **cannot** fix it. Use Gyroflow (needs embedded gyro). |
| Stabilize taking ~1h at 4K | vid.stab detect is single-threaded; use Gyroflow, or stabilize a 1080p proxy. |
| Output looks fake/over-smooth | lower SMOOTHING (6–8) on vid.stab; Gyroflow uses its own realistic default. |
| Banding in sky | source 8-bit + heavy curves; keep 10-bit through grade or raise bitrate. |
| Colors neon | saturation clamp hit; lower target/clamp in analyze(). |
| LUT washes out | wrong LUT for the source profile, or applied to non-log footage. |
| `No such filter: vidstabdetect` | ffmpeg lacks libvidstab; it auto-falls back to `deshake`, or build `--with-libvidstab`. |
| File too big | `FPVEDIT_CODEC=hevc` (+ lower `FPVEDIT_VBITRATE`); HEVC ≈ half size at 4K. |
| HEVC won't play on old device | expected — re-render with default H.264 for that target. |
| No audio in output | FPV air units record none; not a bug. Real audio: `stabilize` copies it, `grade` re-encodes aac. |

## Self-check

`scripts/selfcheck.sh` generates a synthetic shaky test clip and runs the full pipeline (analyze → stabilize → grade preview + full). Passes if all outputs exist and are non-empty. Stabilize uses vid.stab if present, else `deshake` — no libvidstab required. (The synthetic clip has no embedded gyro, so the Gyroflow path isn't exercised here.)
