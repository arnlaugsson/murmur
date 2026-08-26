#!/usr/bin/env bash
# Turn a raw field recording into a murmur scene: trimmed, level-matched, and
# seam-crossfaded so it loops without a click.
#
#   tools/prep-scene.sh input.wav cafe.m4a [--start 12] [--duration 360] [--crossfade 4]
#
# Field recordings are usually bottom-heavy — handling noise, HVAC, wind on the
# mic — none of which is the cafe. A high-pass clears it, which also lets the
# loudness pass bring up the midrange where the chatter actually is.
#
# The crossfade is the important step. murmur wraps the file back to frame 0 at
# runtime with no crossfade of its own, so the file has to loop cleanly on its
# own: we lay its first N seconds over its last N seconds. Output is therefore
# N seconds shorter than the trimmed input.
set -euo pipefail

if [ $# -lt 2 ]; then
  sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
  exit 64
fi

INPUT="$1"; OUTPUT="$2"; shift 2
START=0
DURATION=""
CROSSFADE=4
HIGHPASS=70
LUFS=-23
BITRATE=128k

while [ $# -gt 0 ]; do
  case "$1" in
    --start)     START="$2"; shift 2 ;;
    --duration)  DURATION="$2"; shift 2 ;;
    --crossfade) CROSSFADE="$2"; shift 2 ;;
    --highpass)  HIGHPASS="$2"; shift 2 ;;
    --lufs)      LUFS="$2"; shift 2 ;;
    --bitrate)   BITRATE="$2"; shift 2 ;;
    *) echo "unknown option: $1" >&2; exit 64 ;;
  esac
done

command -v ffmpeg >/dev/null || { echo "ffmpeg not found (brew install ffmpeg)" >&2; exit 69; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# 1 + 2 — trim to the usable region, force 48 kHz stereo, and normalise to a
# level that sits *under* whatever else you're listening to.
TRIM_ARGS=(-ss "$START")
[ -n "$DURATION" ] && TRIM_ARGS+=(-t "$DURATION")
echo "▸ trimming from ${START}s${DURATION:+ for ${DURATION}s}, high-passing at ${HIGHPASS} Hz, normalising to ${LUFS} LUFS"
ffmpeg -hide_banner -loglevel error -y "${TRIM_ARGS[@]}" -i "$INPUT" \
  -af "highpass=f=${HIGHPASS}:poles=2,loudnorm=I=${LUFS}:TP=-2:LRA=7,aformat=sample_fmts=fltp:sample_rates=48000:channel_layouts=stereo" \
  "$WORK/trimmed.wav"

LENGTH=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$WORK/trimmed.wav")
echo "▸ trimmed length: ${LENGTH}s"

# 3 — lay the head over the tail so the loop point is seamless.
echo "▸ crossfading a ${CROSSFADE}s seam"
ffmpeg -hide_banner -loglevel error -y -i "$WORK/trimmed.wav" -filter_complex \
  "[0]atrim=0:${CROSSFADE},asetpts=N/SR/TB[head];\
   [0]atrim=${CROSSFADE},asetpts=N/SR/TB[body];\
   [body][head]acrossfade=d=${CROSSFADE}:c1=tri:c2=tri[out]" \
  -map "[out]" "$WORK/looped.wav"

# 4 — encode.
echo "▸ encoding AAC ${BITRATE}"
ffmpeg -hide_banner -loglevel error -y -i "$WORK/looped.wav" \
  -c:a aac -b:a "$BITRATE" -movflags +faststart "$OUTPUT"

# 5 — the digest to paste into Scene.swift.
echo
echo "✅ $OUTPUT"
ffprobe -v error -show_entries format=duration,size -of default=nw=1 "$OUTPUT"
echo "sha256=$(shasum -a 256 "$OUTPUT" | cut -d' ' -f1)"
