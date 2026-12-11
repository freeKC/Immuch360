#!/bin/bash
# The media of the 360° player tests in the iOS simulator (issue 28), made on the runner only (never committed):
#   x5.insv          a real Insta360 X5 recording as the camera wrote it, two HEVC 3840 x 3840 tracks, AAC, the trailer
#                    after the moov: the public download of the Bennetts BikeSocial review of the Insta360 X5 (608 MB,
#                    24.4 s), checked by its SHA-256
#   x5-1024.insv     the same two tracks, 5 s, scaled to 1024 x 1024 (HEVC 8 bit, as many tracks, moov at the end)
#   x5-sbs.insv      the same two lenses side by side in one 1920 x 960 HEVC track, 12 s (x5sbs.json, the sideBySide
#                    layout), and x5-sbs-transcoded.mp4, a copy served as its transcoded stream: a stitched video with a
#                    next source to move to (case s), within the simulator's software decoder (up to 1920 x 1080)
#   equirect.mp4     an equirectangular 2048 x 1024 H.264 clip, 10 s: the kind of video the iOS player is known to play
# If that download goes away or changes, this step fails with an error that says so, and the run is red: the tests are
# not skipped. Another public raw recording of a two-track Insta360 camera, with its rawProjection JSON written by the
# app's Dart side in place of x5.json, is the way back.
# Usage: media.sh OUT_DIR
set -euo pipefail
out="$1"
mkdir -p "$out"
url=https://cdn.bennetts.co.uk/bikesocial/1745586212-vid_20250416_143628_00_005.insv
sha256=d28d879d44bae5a4c37835e878b2be3e40ffa68545c36b05ad0ea01217afedc7
if ! curl -fsSL --retry 4 -o "$out/x5.insv" "$url"; then
  echo "::error::the public Insta360 X5 sample is no longer at $url: the 360° player tests cannot run (media.sh says what to do)"
  exit 1
fi
ls -la "$out/x5.insv"
if [ "$(shasum -a 256 "$out/x5.insv" | cut -d' ' -f1)" != "$sha256" ]; then
  echo "::error::the file at $url is no longer the Insta360 X5 sample of these tests (SHA-256 $(shasum -a 256 "$out/x5.insv" | cut -d' ' -f1))"
  exit 1
fi
echo "x5.insv: SHA-256 $sha256"
ffprobe -v error -show_entries stream=index,codec_name,codec_tag_string,width,height,pix_fmt,profile,level,r_frame_rate,nb_frames:stream_tags=handler_name \
  -of compact "$out/x5.insv"
ffmpeg -v error -y -t 5 -i "$out/x5.insv" -map 0:v:0 -map 0:v:1 -map 0:a:0 \
  -c:v libx265 -preset ultrafast -x265-params log-level=error -vf scale=1024:1024:out_range=full -pix_fmt yuv420p \
  -color_range pc -tag:v hvc1 -disposition:v:0 default -disposition:v:1 default -c:a copy -f mp4 "$out/x5-1024.insv"
ffprobe -v error -show_entries stream=index,codec_name,codec_tag_string,width,height,pix_fmt:stream_disposition=default \
  -of compact "$out/x5-1024.insv"
# Lens 0 of x5.json (texture 1, the second video track) on the left, lens 1 (the first track) on the right
ffmpeg -v error -y -t 12 -i "$out/x5.insv" \
  -filter_complex "[0:v:1]scale=960:960:out_range=full[l];[0:v:0]scale=960:960:out_range=full[r];[l][r]hstack=inputs=2[v]" \
  -map "[v]" -map 0:a:0 -c:v libx265 -preset ultrafast -x265-params log-level=error -pix_fmt yuv420p -color_range pc \
  -tag:v hvc1 -c:a copy -f mp4 "$out/x5-sbs.insv"
cp "$out/x5-sbs.insv" "$out/x5-sbs-transcoded.mp4"
ffprobe -v error -show_entries stream=index,codec_name,width,height -of compact "$out/x5-sbs.insv"
ffmpeg -v error -y -f lavfi -i "testsrc2=size=2048x1024:rate=30" -t 10 -c:v libx264 -preset veryfast -pix_fmt yuv420p \
  "$out/equirect.mp4"
ls -la "$out"
