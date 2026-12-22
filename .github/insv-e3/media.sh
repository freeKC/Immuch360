#!/bin/bash
# E3 probe of 22 Dec 2026 (temporary branch probe-insv-remote-ios): SYNTHETIC files shaped like Insta360 recordings,
# made on the runner only (test patterns and noise, nothing of a real recording). Layouts as read on real files (an X4
# of 10 s: ftyp, free, mdat, moov at the end, 13.1 MB trailer after the moov; two hvc1 3840 x 3840 tracks, handler
# INS.HVC, full range, AAC 48 kHz; an X3 split pair: one avc1 2880 x 2880 track per file) and the bit rates of
# Insta360's specifications (X4 200 Mbit/s, X5 and X6 180 Mbit/s, X3 120 Mbit/s for both files).
#   small-start.insv   two HEVC 1024 x 1024 tracks, 8 Mbit/s each, 10 s, moov at the start, no trailer (the control)
#   small-end.insv     the same streams, moov at the end, then a trailer as an X4 writes it (raw bytes after the moov)
#   small-x4hvcc.insv  small-end with the hvcC profile and level bytes zeroed, as an X4 writes them
#   small10.insv       two HEVC Main 10 1024 x 1024 tracks (10 bit, as the X6 can record), moov at the end, trailer
#   heavy.insv         two HEVC 1024 x 1024 tracks at about 100 Mbit/s each (the bit rate of an 8K recording at a size
#                      the simulator's software decoder keeps up with), 60 s, moov at the end, trailer in an inst box
#   big8k.insv         two HEVC 3840 x 3840 tracks at about 100 Mbit/s each, moov at the end, trailer in an inst box;
#                      over 4 GiB when the disk allows (64 bit chunk offsets, as a recording of more than 3 minutes)
#   big57k.insv        two HEVC 2880 x 2880 tracks at about 60 Mbit/s each (a 5.7K two track recording), 60 s
#   VID_20241201_120000_00_001.insv  the _00_ file of an X3 split pair alone: one H.264 High 2880 x 2880 track at
#                      60 Mbit/s and AAC, 10 s, moov at the end, trailer
#   transcoded720.mp4  what an Immich server makes by default from such a file (the first video track, H.264, 720 x
#                      720, moov at the start)
# MEDIA_SET=small: only small-start, small-end, small-x4hvcc, heavy and transcoded720 (run 2)
# Usage: media.sh OUT_DIR
set -euo pipefail
out="$1"
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out/tmp"
tmp="$out/tmp"
free_gb=$(( $(df -Pk "$out" | awk 'NR==2 {print $4}') / 1048576 ))
echo "free space: ${free_gb} GB"
if [ "$free_gb" -ge 30 ]; then big_bytes=4500000000; elif [ "$free_gb" -ge 18 ]; then big_bytes=3000000000; else big_bytes=1500000000; fi
x265_common="keyint=30:min-keyint=30:scenecut=0:log-level=error"
ff() { ffmpeg -hide_banner -nostdin -v error -y "$@"; }

# Lens segments: a test pattern per lens (another hue for the second), with noise to keep the bit rate of a camera
segment() {
  local name="$1" size="$2" rate="$3" noise="$4" hue="$5"
  ff -f lavfi -i "testsrc2=size=${size}:rate=30,hue=h=${hue},noise=alls=${noise}:allf=t+u" -t 2 \
    -vf "scale=out_range=full" -pix_fmt ${PIXFMT:-yuv420p} -color_range pc \
    -c:v libx265 -preset ultrafast -b:v "$rate" -maxrate "$rate" -bufsize "$rate" -x265-params "$x265_common" \
    -tag:v hvc1 "$tmp/$name.mp4"
  echo "$name: $(ffprobe -v error -show_entries format=bit_rate:stream=width,height,pix_fmt,profile -of compact "$tmp/$name.mp4" | tr '\n' ' ')"
}

# Two lens segments looped to SECONDS, AAC 48 kHz, as one .insv; moov at the end unless FASTSTART
mux() {
  local out_file="$1" lens0="$2" lens1="$3" seconds="$4"
  local loops=$(( (seconds + 1) / 2 ))
  ff -stream_loop "$loops" -i "$tmp/$lens0.mp4" -stream_loop "$loops" -i "$tmp/$lens1.mp4" \
    -f lavfi -i "sine=frequency=440:sample_rate=48000" -map 0:v -map 1:v -map 2:a -t "$seconds" \
    -c:v copy -c:a aac -b:a 128k -ac 2 -tag:v hvc1 \
    -metadata:s:v handler_name=INS.HVC -metadata:s:a handler_name=INS.AAC \
    -disposition:v:0 default -disposition:v:1 default ${FASTSTART:+-movflags +faststart} -f mp4 "$out_file"
}

segment s0 1024x1024 8M 20 0
segment s1 1024x1024 8M 20 120
FASTSTART=1 mux "$out/small-start.insv" s0 s1 10
mux "$out/small-end.insv" s0 s1 10
python3 "$here/trailer.py" append "$out/small-end.insv" 10 raw
mux "$out/small-x4hvcc.insv" s0 s1 10
python3 "$here/trailer.py" zero-hvcc "$out/small-x4hvcc.insv"
python3 "$here/trailer.py" append "$out/small-x4hvcc.insv" 10 raw

# libx265 picks Main 10 for a 10 bit input
if [ "${MEDIA_SET:-all}" = all ]; then
if PIXFMT=yuv420p10le segment t0 1024x1024 8M 20 0 && PIXFMT=yuv420p10le segment t1 1024x1024 8M 20 120; then
  mux "$out/small10.insv" t0 t1 10
  python3 "$here/trailer.py" append "$out/small10.insv" 10 raw
else
  echo "::warning::no 10 bit HEVC from this ffmpeg: small10.insv not made"
fi

fi

segment h0 1024x1024 100M 100 0
segment h1 1024x1024 100M 100 120
mux "$out/heavy.insv" h0 h1 60
python3 "$here/trailer.py" append "$out/heavy.insv" 60 inst

if [ "${MEDIA_SET:-all}" = all ]; then
segment b0 3840x3840 100M 40 0
segment b1 3840x3840 100M 40 120
seg_rate=$(( $(ffprobe -v error -show_entries format=bit_rate -of default=nw=1:nk=1 "$tmp/b0.mp4") + \
  $(ffprobe -v error -show_entries format=bit_rate -of default=nw=1:nk=1 "$tmp/b1.mp4") ))
big_seconds=$(( big_bytes * 8 / seg_rate ))
echo "big8k: $seg_rate bit/s for both tracks, $big_seconds s for $big_bytes bytes"
mux "$out/big8k.insv" b0 b1 "$big_seconds"
python3 "$here/trailer.py" append "$out/big8k.insv" "$big_seconds" inst

segment f0 2880x2880 60M 40 0
segment f1 2880x2880 60M 40 120
mux "$out/big57k.insv" f0 f1 60
python3 "$here/trailer.py" append "$out/big57k.insv" 60 inst

ff -f lavfi -i "testsrc2=size=2880x2880:rate=30,noise=alls=30:allf=t+u" -f lavfi -i "sine=frequency=440:sample_rate=48000" \
  -t 10 -c:v libx264 -preset ultrafast -profile:v high -level 5.1 -b:v 60M -maxrate 60M -bufsize 60M -g 30 \
  -pix_fmt yuv420p -c:a aac -b:a 128k -ac 2 -metadata:s:v "handler_name=Ambarella AVC" -f mp4 \
  "$out/VID_20241201_120000_00_001.insv"
python3 "$here/trailer.py" append "$out/VID_20241201_120000_00_001.insv" 10 raw

fi

ff -f lavfi -i "testsrc2=size=720x720:rate=30" -f lavfi -i "sine=frequency=440:sample_rate=48000" -t 10 \
  -c:v libx264 -preset veryfast -b:v 3M -pix_fmt yuv420p -c:a aac -b:a 128k -ac 2 -movflags +faststart \
  "$out/transcoded720.mp4"

for file in "$out"/*.insv "$out"/*.mp4; do
  echo "== $(basename "$file"): $(ffprobe -v error -show_entries format=duration,bit_rate,size -of compact "$file")"
  ffprobe -v error -show_entries stream=index,codec_name,codec_tag_string,profile,width,height,pix_fmt,color_range,bit_rate -of compact "$file"
  python3 "$here/trailer.py" layout "$file"
done
ls -la "$out"
df -h "$out"
