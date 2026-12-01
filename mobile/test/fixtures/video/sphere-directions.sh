#!/bin/sh
# sphere-directions-60s.mp4, the equirectangular clip of integration_test/desktop_spherical_linux_test.dart: 1024 x 512,
# 5 frames a second, 60 s, one still picture whose colour is its own direction on the sphere: red the longitude (0 at
# the left edge, 255 at the right, 128 ahead), green the latitude (255 at the top, 0 at the bottom), blue 128. Made for
# these tests, CC0 like the other fixtures of this folder. H.264 4:4:4 at a low CRF, so that the colours read back
# within a degree or so after mpv and the view pass.
#   sh sphere-directions.sh && sha256sum sphere-directions-60s.mp4
set -eu
cd "$(dirname "$0")"
ffmpeg -hide_banner -loglevel error -y -f lavfi \
  -i "nullsrc=s=1024x512:r=5:d=60,format=gbrp,geq=r='255*(X+0.5)/W':g='255*(1-(Y+0.5)/H)':b='128'" \
  -c:v libx264 -preset slow -tune stillimage -crf 4 -g 300 -pix_fmt yuv444p -threads 1 -an -bitexact -map_metadata -1 \
  -movflags +faststart sphere-directions-60s.mp4
