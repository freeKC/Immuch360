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
#   two640.insv      SYNTHETIC (a test pattern with noise, a hue per lens): two HEVC 640 x 640 tracks at 3 Mbit/s each,
#                    30 fps, AAC, 12 s, moov at the end, as a two track Insta360 file is laid out: well within the
#                    simulator's software decoder (25 Mpx/s against its 62), for the slow links of lot IOS-INSV-STALL
#   two3840.insv     the same layout with two 3840 x 3840 tracks at 80 Mbit/s each, 16 s: what the simulator does not
#                    decode in real time (two 2880 x 2880 tracks at 12 Mbit/s still played in real time on iOS 18.6,
#                    run 51137240607; two 3840 x 3840 at 60 Mbit/s gave a third of the frames on iOS 26.2, run
#                    51160926255), the decoder that cannot follow on a fast link, long enough for the player to tell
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

# Two lens tracks in one file (lot IOS-INSV-STALL): a two second segment per lens, looped to the length
segments="${out%/}-segments"
mkdir -p "$segments"
lens_segment() {
  local name="$1" size="$2" rate="$3" hue="$4"
  ffmpeg -v error -y -f lavfi -i "testsrc2=size=${size}:rate=30,hue=h=${hue},noise=alls=20:allf=t+u" -t 2 \
    -vf scale=out_range=full -pix_fmt yuv420p -color_range pc -c:v libx265 -preset ultrafast -b:v "$rate" \
    -maxrate "$rate" -bufsize "$rate" -x265-params keyint=30:min-keyint=30:scenecut=0:log-level=error -tag:v hvc1 \
    "$segments/$name.mp4"
}
two_track() {
  local file="$1" lens0="$2" lens1="$3" seconds="$4"
  ffmpeg -v error -y -stream_loop $(( seconds / 2 )) -i "$segments/$lens0.mp4" \
    -stream_loop $(( seconds / 2 )) -i "$segments/$lens1.mp4" \
    -f lavfi -i "sine=frequency=440:sample_rate=48000" -map 0:v -map 1:v -map 2:a -t "$seconds" -c:v copy -c:a aac \
    -b:a 128k -ac 2 -tag:v hvc1 -metadata:s:v handler_name=INS.HVC -metadata:s:a handler_name=INS.AAC \
    -disposition:v:0 default -disposition:v:1 default -f mp4 "$out/$file"
  echo "$file: $(ffprobe -v error -show_entries format=duration,bit_rate,size -of compact "$out/$file")"
  ffprobe -v error -show_entries stream=index,codec_name,width,height,bit_rate:stream_disposition=default -of compact \
    "$out/$file"
}
lens_segment l640a 640x640 3M 0
lens_segment l640b 640x640 3M 120
two_track two640.insv l640a l640b 12
lens_segment l3840a 3840x3840 80M 0
lens_segment l3840b 3840x3840 80M 120
two_track two3840.insv l3840a l3840b 16
ls -la "$out"
