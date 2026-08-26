#!/usr/bin/env bash
# Screen a candidate field recording for use as a murmur scene, and suggest the
# best stretch of it to keep.
#
#   tools/screen-candidate.sh recording.mp3 [--window 360]
#
# A good scene is a *stationary bed*: steady level, energy concentrated in the
# chatter band, no sudden events that would draw your attention. This measures
# all three, then slides a window over the recording to find the calmest stretch
# and prints the prep-scene.sh command for it.
set -euo pipefail

[ $# -ge 1 ] || { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 64; }
INPUT="$1"; shift
WINDOW=360
while [ $# -gt 0 ]; do
  case "$1" in
    --window) WINDOW="$2"; shift 2 ;;
    *) echo "unknown option: $1" >&2; exit 64 ;;
  esac
done

command -v ffmpeg >/dev/null || { echo "ffmpeg not found" >&2; exit 69; }
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT

# 20 Hz amplitude envelope per band. Cheap, and enough resolution to see both
# level drift and individual events.
env_for() { # $1 = label, $2 = pre-filter chain
  ffmpeg -hide_banner -v error -i "$INPUT" \
    -af "${2:+$2,}aeval=exprs=abs(val(0)),lowpass=f=4,aresample=20" \
    -ac 1 -f f32le "$WORK/$1.f32" 2>/dev/null
}
env_for full   ""
env_for speech "highpass=f=300,lowpass=f=3000"
env_for bright "highpass=f=6000"
env_for rumble "lowpass=f=200"

WORK="$WORK" WINDOW="$WINDOW" INPUT="$INPUT" python3 <<'PY'
import array, math, os, statistics

work, window, src = os.environ['WORK'], float(os.environ['WINDOW']), os.environ['INPUT']
RATE = 20

def load(name):
    a = array.array('f')
    with open(f"{work}/{name}.f32", 'rb') as f:
        a.frombytes(f.read())
    return a

def db(x): return 20 * math.log10(max(x, 1e-9))

bands = {n: load(n) for n in ('full', 'speech', 'bright', 'rumble')}
full = bands['full']
dur = len(full) / RATE
print(f"{src}")
print(f"  length {dur/60:.1f} min\n")

med = {n: statistics.median(v) for n, v in bands.items()}
print("  BAND BALANCE (relative to the whole signal)")
print(f"    chatter 300 Hz-3 kHz   {db(med['speech']) - db(med['full']):+6.1f} dB   "
      "(this is where indistinct voices live)")
print(f"    bright  above 6 kHz    {db(med['bright']) - db(med['full']):+6.1f} dB   "
      "(cups, hiss, room air)")
print(f"    rumble  below 200 Hz   {db(med['rumble']) - db(med['full']):+6.1f} dB   "
      "(traffic, handling, HVAC)")

fdb = sorted(db(x) for x in full)
def pct(p): return fdb[min(len(fdb) - 1, int(len(fdb) * p))]
spread = pct(0.90) - pct(0.10)
base = statistics.median([db(x) for x in full])
events = sum(1 for x in full if db(x) > base + 12)
print("\n  STEADINESS")
print(f"    p10-p90 spread         {spread:6.1f} dB   (under ~12 dB reads as a bed)")
print(f"    events >12 dB over med {events / (dur / 60):6.1f} /min  (each one pulls focus)")

# Slide a window; prefer the stretch that is both steady and event-free.
w = int(window * RATE)
if w < len(full):
    best = None
    for start in range(0, len(full) - w, 5 * RATE):
        seg = [db(x) for x in full[start:start + w]]
        s = sorted(seg)
        sp = s[int(len(s) * 0.90)] - s[int(len(s) * 0.10)]
        m = statistics.median(seg)
        ev = sum(1 for x in seg if x > m + 12) / window * 60
        score = sp + 2 * ev
        if best is None or score < best[0]:
            best = (score, start / RATE, sp, ev)
    _, at, sp, ev = best
    print(f"\n  BEST {window/60:.0f}-MIN STRETCH  starting {at:.0f}s "
          f"({at/60:.1f} min) - spread {sp:.1f} dB, {ev:.1f} events/min")
    print(f"    tools/prep-scene.sh '{src}' cafe.m4a --start {at:.0f} --duration {window:.0f}")
else:
    print(f"\n  shorter than the {window/60:.0f}-min window; usable whole or not at all")
print()
PY
