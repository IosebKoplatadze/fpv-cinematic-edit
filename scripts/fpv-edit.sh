#!/usr/bin/env bash
# fpv-edit.sh — analyze / stabilize / grade FPV footage into a cinematic render.
# ffmpeg for analyze/grade; stabilize prefers Gyroflow (gyro footage) then vid.stab then deshake.
#
#   fpv-edit.sh analyze   IN [STATS]
#   fpv-edit.sh stabilize IN OUT [SMOOTHING]
#   fpv-edit.sh grade     IN OUT [--stats F] [--lut F.cube] [--cine 2.39|none] [--cine-mode bars|crop] [--vignette PI/6] [--preview]
#
# Typical flow: analyze -> stabilize -> grade --preview (gate) -> grade (full).
#
# Env knobs: FPVEDIT_CODEC=hevc (smaller files)  FPVEDIT_VBITRATE=80M  FPVEDIT_HWENC=0 (force libx264)
#            FPVEDIT_NOGYRO=1 (skip Gyroflow)     FPVEDIT_GYROFLOW=/path/to/gyroflow
set -euo pipefail

die() { echo "fpv-edit: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "missing '$1' on PATH (install ffmpeg)"; }
has_enc() { ffmpeg -hide_banner -encoders 2>/dev/null | grep -q "$1"; }

# Video-encoder args for the FULL render. Prefer hardware (VideoToolbox) — at 4K/60 it is many times
# faster than libx264 with no effect on stabilization quality. Sets the global VENC array.
# Override: FPVEDIT_HWENC=0 forces libx264; FPVEDIT_VBITRATE sets bitrate (default 60M);
#           FPVEDIT_CODEC=hevc picks H.265 — ~half the size of H.264 at the same quality (4K wins big),
#           at the cost of compatibility with older players. Default h264 for universal playback.
declare -a VENC
set_venc() {
  local br="${FPVEDIT_VBITRATE:-60M}" codec="${FPVEDIT_CODEC:-h264}"
  if [ "${FPVEDIT_HWENC:-1}" = "0" ]; then
    case "$codec" in
      hevc|h265) VENC=(-c:v libx265 -crf 22 -preset slow -tag:v hvc1);;
      *)         VENC=(-c:v libx264 -crf 17 -preset slow);;
    esac
    echo "fpv-edit: encoder = ${VENC[1]} (software)" >&2
  elif [ "$codec" = "hevc" ] || [ "$codec" = "h265" ]; then
    has_enc hevc_videotoolbox || die "hevc_videotoolbox unavailable"
    VENC=(-c:v hevc_videotoolbox -b:v "$br" -tag:v hvc1)
    echo "fpv-edit: encoder = hevc_videotoolbox @ $br (hardware, smaller files)" >&2
  else
    has_enc h264_videotoolbox || die "h264_videotoolbox unavailable"
    VENC=(-c:v h264_videotoolbox -b:v "$br" -tag:v avc1)
    echo "fpv-edit: encoder = h264_videotoolbox @ $br (hardware)" >&2
  fi
}

# --- analyze: probe + sampled signalstats; emit sourceable KEY=VALUE -----------
# Drives the grade so output adapts to THIS clip instead of a fixed look.
analyze() {
  need ffprobe; need ffmpeg
  local in="${1:?usage: analyze IN [STATS]}" stats="${2:-${1%.*}.fpvstats}"
  local probe w h fps dur pixfmt
  probe=$(ffprobe -v error -select_streams v:0 \
    -show_entries stream=width,height,r_frame_rate,pix_fmt -show_entries format=duration \
    -of default=nw=1 "$in")
  w=$(sed -n 's/^width=//p'    <<<"$probe")
  h=$(sed -n 's/^height=//p'   <<<"$probe")
  fps=$(sed -n 's/^r_frame_rate=//p' <<<"$probe"); fps=$(awk -F/ '{printf "%.2f",$2?$1/$2:$1}' <<<"$fps")
  dur=$(sed -n 's/^duration=//p' <<<"$probe")
  pixfmt=$(sed -n 's/^pix_fmt=//p' <<<"$probe")

  # signalstats reports on the source bit-depth scale (10-bit -> 0-1023). Normalise to 8-bit (0-255)
  # so the grade math below is depth-independent. DJI _D / log footage is 10-bit — without this the
  # whole grade is computed against the wrong scale.
  local maxval=255
  case "$pixfmt" in *10le|*10be) maxval=1023;; *12le|*12be) maxval=4095;; *16le|*16be) maxval=65535;; esac

  # Sample ~1 frame/sec, average luma + saturation over the clip.
  # ponytail: mean over samples is crude (ignores distribution); good enough to pick a grade direction.
  local sig luma sat
  sig=$(ffmpeg -nostats -hide_banner -i "$in" \
        -vf "select='not(mod(n\,30))',signalstats,metadata=print:file=-" \
        -map 0:v -f null - 2>/dev/null || true)
  luma=$(awk -F= -v m="$maxval" '/YAVG/{s+=$2;n++} END{printf "%.1f", (n?s/n:120)*255/m}' <<<"$sig")
  sat=$(awk -F=  -v m="$maxval" '/SATAVG/{s+=$2;n++} END{printf "%.1f", (n?s/n:60)*255/m}'  <<<"$sig")

  # Proportional nudge toward filmic targets, clamped so output stays REALISTIC.
  # luma target ~118; saturation target ~70 (rich, not garish).
  # Contrast is driven by FLATNESS (low saturation = log/flat profile needs pop), not brightness —
  # reducing contrast on already-flat footage is the wrong direction. Floored at 1.0 (never flatten).
  local bri con satf
  bri=$(awk -v l="$luma" 'BEGIN{b=(118-l)/255; if(b>0.08)b=0.08; if(b<-0.08)b=-0.08; printf "%.3f",b}')
  con=$(awk -v l="$luma" -v s="$sat" 'BEGIN{
          c=1.0+(s<30?0.12:(s<60?0.06:0.02)); if(l>170)c-=0.04;
          if(c<1.0)c=1.0; if(c>1.18)c=1.18; printf "%.3f",c}')
  satf=$(awk -v s="$sat" 'BEGIN{f=70/(s<1?1:s); if(f>1.25)f=1.25; if(f<0.85)f=0.85; printf "%.3f",f}')

  {
    echo "WIDTH=$w"; echo "HEIGHT=$h"; echo "FPS=$fps"; echo "DURATION=${dur:-?}"; echo "PIXFMT=$pixfmt"
    echo "LUMA_AVG=$luma"; echo "SAT_AVG=$sat"
    echo "EQ_BRIGHTNESS=$bri"; echo "EQ_CONTRAST=$con"; echo "EQ_SATURATION=$satf"
  } | tee "$stats"
  echo "fpv-edit: stats -> $stats" >&2
}

# --- stabilize: gyro (Gyroflow) > vid.stab two-pass > native deshake.
# LESSON FROM THE FIELD: vid.stab DETECT is single-threaded and impractical at 4K (≈1h/clip just to
# detect). If the footage carries embedded gyro (DJI dbgi, GoPro gpmd, Insta360...), Gyroflow does a
# GPU pass in minutes AND corrects rolling shutter, which vid.stab cannot. So gyro footage routes to
# Gyroflow automatically. Force vid.stab with FPVEDIT_NOGYRO=1.
has_vidstab() { ffmpeg -hide_banner -filters 2>/dev/null | grep -q vidstabdetect; }
has_gyro() { ffprobe -v error -show_entries stream=codec_tag_string -of csv=p=0 "$1" 2>/dev/null | grep -qiE 'dbgi|gpmd'; }
find_gyroflow() {
  [ -n "${FPVEDIT_GYROFLOW:-}" ] && { echo "$FPVEDIT_GYROFLOW"; return 0; }
  command -v gyroflow 2>/dev/null && return 0
  [ -x /Applications/Gyroflow.app/Contents/MacOS/gyroflow ] && { echo /Applications/Gyroflow.app/Contents/MacOS/gyroflow; return 0; }
  return 1
}
# Gyroflow auto-loads embedded gyro + the matching lens profile, applies its default (realistic)
# smoothing, and corrects rolling shutter. Output keeps native res/fps. HEVC keeps the intermediate
# small with no visible loss (it gets re-encoded by `grade` anyway).
gyroflow_stabilize() {
  local in="$1" out="$2" gf br; gf=$(find_gyroflow)
  br="${FPVEDIT_VBITRATE:-100M}"; br="${br%M}"   # gyroflow wants a plain Mbps number
  echo "fpv-edit: gyro data found -> Gyroflow GPU stabilize (rolling-shutter corrected)..." >&2
  "$gf" "$in" -f --stdout-progress -t "_gftmp" -r "apple m" \
    -p "{ 'codec': 'H.265/HEVC', 'bitrate': $br, 'use_gpu': true, 'audio': true }" >&2
  local produced="$(dirname "$in")/$(basename "${in%.*}")_gftmp.${in##*.}"
  [ -f "$produced" ] || die "gyroflow produced no output ($produced)"
  mv -f "$produced" "$out"
}
stabilize() {
  need ffmpeg
  local in="${1:?usage: stabilize IN OUT [SMOOTHING]}" out="${2:?need OUT}" sm="${3:-10}"
  if [ "${FPVEDIT_NOGYRO:-0}" != "1" ] && has_gyro "$in" && find_gyroflow >/dev/null; then
    gyroflow_stabilize "$in" "$out"
  elif has_vidstab; then
    local trf w h m=24
    trf="$(dirname "$out")/.$(basename "${out%.*}").trf"
    IFS=, read -r w h < <(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 "$in")
    echo "fpv-edit: vidstabdetect pass 1/2..." >&2
    ffmpeg -y -hide_banner -i "$in" \
      -vf "vidstabdetect=shakiness=6:accuracy=15:result=$trf" -f null - 2>/dev/null
    echo "fpv-edit: vidstabtransform pass 2/2 (smoothing=$sm)..." >&2
    # optzoom=1 picks a static zoom; +zoom=1 adds safety margin; then crop ${m}px off every edge and
    # rescale to full size so warped black borders never reach the frame (kills the edge-line flicker).
    set_venc
    ffmpeg -y -hide_banner -i "$in" \
      -vf "vidstabtransform=input=$trf:smoothing=$sm:zoom=1:optzoom=1:maxshift=-1:interpol=bilinear:crop=black,crop=${w}-2*${m}:${h}-2*${m}:${m}:${m},scale=${w}:${h}:flags=lanczos,unsharp=5:5:0.5:3:3:0.3" \
      "${VENC[@]}" -pix_fmt yuv420p -c:a copy "$out"
    rm -f "$trf"
  else
    # ponytail: deshake fallback — single-pass, native, no libvidstab. Less smooth than vid.stab.
    # Map smoothing(frames) onto an edge mode; deshake has no smoothing knob, so we just run it.
    echo "fpv-edit: libvidstab absent -> native 'deshake' fallback (install vidstab build for better results)" >&2
    ffmpeg -y -hide_banner -i "$in" \
      -vf "deshake=edge=mirror,unsharp=5:5:0.6:3:3:0.3" \
      -c:v libx264 -crf 16 -preset medium -c:a copy "$out"
  fi
  echo "fpv-edit: stabilized -> $out" >&2
}

# --- grade: LUT (optional) -> analysis-driven eq -> filmic curve -> cinematic finish
grade() {
  need ffmpeg
  local in="" out="" stats="" lut="" cine="none" cinemode="bars" preview=0 vig="PI/5"
  local satoverride="" warm=0 recover=0 scaleto=""
  in="${1:?usage: grade IN OUT [--stats F] [--lut F.cube] [--cine 2.39|0.5625|none] [--cine-mode bars|crop] [--scale WxH] [--vignette PI/6] [--sat M] [--warm] [--recover] [--preview]}"; shift
  out="${1:?need OUT}"; shift
  while [ $# -gt 0 ]; do case "$1" in
    --stats)     stats="$2"; shift 2;;
    --lut)       lut="$2";   shift 2;;
    --cine)      cine="$2";  shift 2;;  # target aspect ratio: >1 landscape (2.39,1.78), <1 portrait (0.5625=9:16)
    --cine-mode) cinemode="$2"; shift 2;;  # bars = letterbox (keep frame); crop = cut to AR (no bars)
    --scale)     scaleto="$2"; shift 2;;  # final output size, e.g. 1080x1920 for Reels
    --vignette)  vig="$2";   shift 2;;   # smaller angle = stronger; PI/6 lighter than PI/5
    --sat)       satoverride="$2"; shift 2;;  # override saturation multiplier (more/less colorful)
    --warm)      warm=1;    shift;;      # warmer midtones — fixes pale/white skin tones
    --recover)   recover=1; shift;;      # roll off highlights + bluer sky — fixes blown white sky
    --preview)   preview=1;  shift;;
    *) die "unknown arg: $1";;
  esac; done

  local bri=0 con=1.04 satf=1.08
  if [ -n "$stats" ] && [ -f "$stats" ]; then
    # shellcheck disable=SC1090
    . "$stats"
    bri="${EQ_BRIGHTNESS:-0}"; con="${EQ_CONTRAST:-1.04}"; satf="${EQ_SATURATION:-1.08}"
  fi
  [ -n "$satoverride" ] && satf="$satoverride"

  local fc=""
  [ -n "$lut" ] && { [ -f "$lut" ] || die "LUT not found: $lut"; fc+="lut3d=file='$lut',"; }
  # Auto-correct AFTER the LUT so per-clip exposure/sat is normalised regardless of the look.
  fc+="eq=brightness=${bri}:contrast=${con}:saturation=${satf}:gamma=1.0,"
  # Filmic S-curve. Default lifts shadows + slightly lifts highlights. --recover instead ROLLS OFF
  # highlights so a bright/blown sky comes back to detail (and shadows lift a touch more).
  if [ "$recover" -eq 1 ]; then
    fc+="curves=master='0/0.03 0.25/0.23 0.5/0.5 0.78/0.73 1/0.88',"
  else
    fc+="curves=master='0/0.02 0.25/0.22 0.5/0.5 0.75/0.78 1/0.98',"
  fi
  # Teal-orange split. --warm pushes midtones warmer (skin); --recover cools/blues the highlights (sky).
  local rs=-0.04 bs=0.05 rmid=0.03 bmid=-0.03
  [ "$warm" -eq 1 ]    && { rmid=0.07; bmid=-0.06; }
  [ "$recover" -eq 1 ] && { rs=-0.06;  bs=0.10; }
  fc+="colorbalance=rs=${rs}:gs=0.0:bs=${bs}:rm=${rmid}:bm=${bmid},"
  fc+="vignette=${vig}"
  if [ "$cine" != "none" ]; then
    if [ "$cinemode" = "crop" ]; then
      # Cut to AR, no bars. Landscape (AR>=1): trim top/bottom. Portrait (AR<1, e.g. 0.5625=9:16 Reels):
      # trim the sides. Centered. ow/oh refer to the computed output size.
      fc+=",crop=w='if(gte(${cine}\,1)\,iw\,round(ih*${cine}/2)*2)':h='if(gte(${cine}\,1)\,round(iw/${cine}/2)*2\,ih)':x='(iw-ow)/2':y='(ih-oh)/2'"
    else
      # Letterbox: paint black bars top+bottom, keep frame size. bar = (ih - iw/AR)/2.
      local bh="(ih-iw/${cine})/2"
      fc+=",drawbox=x=0:y=0:w=iw:h='${bh}':color=black:t=fill"
      fc+=",drawbox=x=0:y='ih-${bh}':w=iw:h='${bh}':color=black:t=fill"
    fi
  fi
  # Final resize to an exact delivery size (e.g. 1080x1920 for Reels). Applied last.
  [ -n "$scaleto" ] && fc+=",scale=${scaleto/x/:}:flags=lanczos"

  if [ "$preview" -eq 1 ]; then
    echo "fpv-edit: PREVIEW (first 10s, 720p) -> $out" >&2
    ffmpeg -y -hide_banner -t 10 -i "$in" -vf "${fc},scale=-2:720" \
      -c:v libx264 -crf 20 -preset veryfast -an "$out"
    # before/after stills at t=3s for the gate
    local stem="${out%.*}"
    ffmpeg -y -hide_banner -ss 3 -i "$in" -frames:v 1 "${stem}_before.png" 2>/dev/null || true
    ffmpeg -y -hide_banner -ss 3 -i "$in" -vf "$fc" -frames:v 1 "${stem}_after.png" 2>/dev/null || true
    echo "fpv-edit: stills -> ${stem}_before.png ${stem}_after.png" >&2
  else
    echo "fpv-edit: FULL render -> $out" >&2
    set_venc
    ffmpeg -y -hide_banner -i "$in" -vf "$fc" \
      "${VENC[@]}" -pix_fmt yuv420p -c:a aac -b:a 192k "$out"
  fi
  echo "fpv-edit: graded -> $out" >&2
}

cmd="${1:-}"; [ -n "$cmd" ] || die "usage: fpv-edit.sh {analyze|stabilize|grade} ..."
shift
case "$cmd" in
  analyze)   analyze "$@";;
  stabilize) stabilize "$@";;
  grade)     grade "$@";;
  *) die "unknown command: $cmd";;
esac
