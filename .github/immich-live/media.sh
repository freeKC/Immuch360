#!/usr/bin/env bash
# The media of the seed of the live test (.github/immich-live/seed.py), made here (no file of the repository): a 360 photo with its GPano tags, three flat photos
# (one with a place and a camera), a photo for the partner, a 12 second H.264 video
set -euo pipefail
dir="$1"
mkdir -p "$dir"
cd "$dir"
ff() { ffmpeg -hide_banner -loglevel error -y "$@"; }
ff -f lavfi -i testsrc2=size=4096x2048:rate=1 -frames:v 1 -q:v 3 pano_lilienstein.jpg
ff -f lavfi -i testsrc=size=1600x1066:rate=1 -frames:v 1 -q:v 3 flat_wide_street_01.jpg
ff -f lavfi -i smptehdbars=size=1600x1066:rate=1 -frames:v 1 -q:v 3 flat_the_sky_is_on_fire.jpg
ff -f lavfi -i rgbtestsrc=size=1200x800:rate=1 -frames:v 1 -q:v 3 flat_stack_02.jpg
ff -f lavfi -i mandelbrot=size=1200x800:rate=1 -frames:v 1 -q:v 3 flat_partner.jpg
ff -f lavfi -i testsrc2=size=1280x720:rate=30 -t 12 -c:v libx264 -pix_fmt yuv420p -profile:v main -movflags +faststart clip_probe.mp4
exiftool -q -overwrite_original -XMP-GPano:ProjectionType=equirectangular -XMP-GPano:UsePanoramaViewer=True \
  -XMP-GPano:FullPanoWidthPixels=4096 -XMP-GPano:FullPanoHeightPixels=2048 \
  -XMP-GPano:CroppedAreaImageWidthPixels=4096 -XMP-GPano:CroppedAreaImageHeightPixels=2048 \
  -XMP-GPano:CroppedAreaLeftPixels=0 -XMP-GPano:CroppedAreaTopPixels=0 pano_lilienstein.jpg
exiftool -q -overwrite_original '-DateTimeOriginal=2024:06:01 10:00:00' '-OffsetTimeOriginal=+02:00' -Make=Probe -Model=Cam1 \
  pano_lilienstein.jpg flat_the_sky_is_on_fire.jpg flat_stack_02.jpg flat_partner.jpg
exiftool -q -overwrite_original '-DateTimeOriginal=2024:06:02 11:00:00' '-OffsetTimeOriginal=+02:00' -Make=Probe -Model=Cam2 \
  -GPSLatitude=48.8566 -GPSLatitudeRef=N -GPSLongitude=2.3522 -GPSLongitudeRef=E flat_wide_street_01.jpg
exiftool -q -overwrite_original '-CreateDate=2024:06:03 12:00:00' clip_probe.mp4
ls -l
