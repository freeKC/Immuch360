#!/bin/bash
# E3 probe of 22 Dec 2026 (temporary branch probe-insv-remote-ios): plays the synthetic .insv files of media.sh, served
# by serve.py as an Immich server serves an original, in the iOS simulator, through the app's own 360° player (mode vc,
# SphericalVideoViewController with the rawProjection of a two track Insta360 file) or the flat viewer's player (mode
# flat), and keeps per case the harness output (a tick a second), the server's log of every request, the system log
# lines of the app and screenshots at the times of SHOTS.
# Usage: run.sh APP MEDIA_DIR OUT_DIR
set -uo pipefail
app="$1"
media="$2"
out="$3"
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out"
bundle=app.immuch360.issue28harness
token=e3probe

python3 "$here/serve.py" "$media" 8099 "$token" "$out/server.log" &
server=$!
sleep 1

runtime=$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
runtimes = [r for r in json.load(sys.stdin)["runtimes"] if r.get("isAvailable") and r["platform"] == "iOS"]
wanted = sys.argv[1] if len(sys.argv) > 1 else ""
runtimes = [r for r in runtimes if r["version"].startswith(wanted)] or runtimes
print(sorted(runtimes, key=lambda r: [int(x) for x in r["version"].split(".")])[-1]["identifier"])' "${RUNTIME:-}")
devtype=$(xcrun simctl list devicetypes -j | python3 -c '
import json, sys
types = json.load(sys.stdin)["devicetypes"]
names = [d["identifier"] for d in types if d["name"] in ("iPhone 16", "iPhone 15", "iPhone 14", "iPhone 17")]
names += [d["identifier"] for d in types if d["name"].startswith("iPhone")]
print(names[0])')
echo "runtime $runtime, device $devtype" | tee "$out/device.txt"
dev=$(xcrun simctl create e3 "$devtype" "$runtime")
xcrun simctl boot "$dev"
xcrun simctl bootstatus "$dev" -b > /dev/null
xcrun simctl install "$dev" "$app"
api=http://127.0.0.1:8099/api/assets
# A first launch of the app is slow in a new simulator: one launch before the cases
xcrun simctl launch "$dev" "$bundle" -mode none > /dev/null
sleep 20
xcrun simctl terminate "$dev" "$bundle" > /dev/null 2>&1

run_case() {
  local name="$1"
  shift
  echo "== $name: $* (shots ${SHOTS:-3 6 10 16 25})" | tee -a "$out/cases.txt"
  echo "== $name $(date +%T)" >> "$out/server.log"
  xcrun simctl spawn "$dev" log stream --style compact --level debug --predicate 'process == "I28Harness"' \
    > "$out/$name.syslog" 2>&1 &
  local logger=$!
  local launched
  launched=$(date +%s)
  xcrun simctl launch --terminate-running-process --stdout="$out/$name.out" --stderr="$out/$name.err" \
    "$dev" "$bundle" -cookie "$token" "$@" > /dev/null
  echo "$name launch returned after $(( $(date +%s) - launched )) s" >> "$out/cases.txt"
  local t=0
  for at in ${SHOTS:-3 6 10 16 25}; do
    sleep $((at - t))
    t=$at
    xcrun simctl io "$dev" screenshot "$out/$name-$(printf %03d $at)s.png" > /dev/null 2>&1
  done
  xcrun simctl terminate "$dev" "$bundle" > /dev/null 2>&1
  echo "== $name terminated $(date +%T)" >> "$out/server.log"
  sleep 2
  kill "$logger" 2> /dev/null
  wait "$logger" 2> /dev/null
}

cases="${CASES:-all}"
want() { [ "$cases" = all ] || [[ " $cases " == *" $1 "* ]]; }
long="10 20 30 45 60 90 120 150 180 240"
mid="5 10 20 30 45 60 90"

# A case thrown away first
want z-warm && run_case z-warm -mode flat -url "$api/small-start.insv/original"
# (a) the control: small, two tracks, moov at the start, fast link
want a-vc-small-start && run_case a-vc-small-start -mode vc -projection x5 -url "$api/small-start.insv/original"
# (b) moov at the end, trailer after it (X4 layout); and the hvcC of an X4
want b-vc-small-end && run_case b-vc-small-end -mode vc -projection x5 -url "$api/small-end.insv/original"
want b2-vc-small-x4hvcc && run_case b2-vc-small-x4hvcc -mode vc -projection x5 -url "$api/small-x4hvcc.insv/original"
# (c) large files on a fast link: 8K (two 3840 tracks, over 4 GiB), 5.7K (two 2880 tracks), and the 8K bit rate at a
# size the simulator decodes
want c1-vc-big8k-fast && SHOTS="$mid" run_case c1-vc-big8k-fast -mode vc -projection x5 -url "$api/big8k.insv/original"
want c2-vc-big57k-fast && SHOTS="$mid" run_case c2-vc-big57k-fast -mode vc -projection x5 -url "$api/big57k.insv/original"
want c3-vc-heavy-fast && SHOTS="$mid" run_case c3-vc-heavy-fast -mode vc -projection x5 -url "$api/heavy.insv/original"
# (d) the same over a link of 20 and of 5 Mbit/s
want d1-vc-heavy-r20 && SHOTS="$long" run_case d1-vc-heavy-r20 -mode vc -projection x5 -url "$api/r20_d1--heavy.insv/original"
want d2-vc-heavy-r5 && SHOTS="$long" run_case d2-vc-heavy-r5 -mode vc -projection x5 -url "$api/r5_d2--heavy.insv/original"
want d3-vc-big8k-r20 && SHOTS="$long" run_case d3-vc-big8k-r20 -mode vc -projection x5 -url "$api/r20_d3--big8k.insv/original"
want d4-vc-big8k-r5 && SHOTS="$long" run_case d4-vc-big8k-r5 -mode vc -projection x5 -url "$api/r5_d4--big8k.insv/original"
# The flat viewer's player on the original (what it loads when the server made no copy, or the original is chosen)
want d5-flat-heavy-r20 && SHOTS="$mid 120" run_case d5-flat-heavy-r20 -mode flat -url "$api/r20_d5--heavy.insv/video/playback"
want d6-flat-heavy-r5 && SHOTS="$mid 120" run_case d6-flat-heavy-r5 -mode flat -url "$api/r5_d6--heavy.insv/video/playback"
want d7-flat-big8k-fast && SHOTS="$mid" run_case d7-flat-big8k-fast -mode flat -url "$api/big8k.insv/video/playback"
# (e) a server slow to answer a range at the end of the file (the moov): 20 s, then 70 s (beyond the 60 s build limit)
want e1-vc-small-tail20 && SHOTS="$mid" run_case e1-vc-small-tail20 -mode vc -projection x5 -url "$api/tail20_e1--small-end.insv/original"
want e2-vc-small-tail70 && SHOTS="10 30 60 70 90 120 135 150 165" run_case e2-vc-small-tail70 -mode vc -projection x5 -url "$api/tail70_e2--small-end.insv/original"
# (f) the _00_ file of an X3 split pair alone: the Dart side opens no 360° player for it (sibling missing), the flat
# viewer plays it
want f1-flat-x3-00-fast && run_case f1-flat-x3-00-fast -mode flat -url "$api/VID_20241201_120000_00_001.insv/video/playback"
want f2-flat-x3-00-r20 && SHOTS="$mid" run_case f2-flat-x3-00-r20 -mode flat -url "$api/r20_f2--VID_20241201_120000_00_001.insv/video/playback"
# (g) 10 bit HEVC, two tracks (X6); the 8K HEVC is c1
want g1-vc-small10 && run_case g1-vc-small10 -mode vc -projection x5 -url "$api/small10.insv/original"
# The flat viewer under the default source (the server's transcoded copy, H.264 720 x 720): the control of that path
want h1-flat-transcoded && run_case h1-flat-transcoded -mode flat -url "$api/transcoded720.mp4/video/playback"
want h2-flat-transcoded-r5 && run_case h2-flat-transcoded-r5 -mode flat -url "$api/r5_h2--transcoded720.mp4/video/playback"

# Run 2: the network alone. The small two track file (2 x 8.7 Mbit/s, which the simulator decodes in composition, cases
# a and b) over a link above its bit rate (40 Mbit/s) and below it (10 and 5 Mbit/s), each below-case twice; the
# flat viewer's player on it at 5 Mbit/s; and case d1 again (the 8K bit rate at 20 Mbit/s)
want s1-vc-small-r40 && SHOTS="$mid" run_case s1-vc-small-r40 -mode vc -projection x5 -url "$api/r40_s1--small-end.insv/original"
want s2-vc-small-r10 && SHOTS="$long" run_case s2-vc-small-r10 -mode vc -projection x5 -url "$api/r10_s2--small-end.insv/original"
want s2b-vc-small-r10 && SHOTS="$long" run_case s2b-vc-small-r10 -mode vc -projection x5 -url "$api/r10_s2b--small-end.insv/original"
want s3-vc-small-r5 && SHOTS="$long" run_case s3-vc-small-r5 -mode vc -projection x5 -url "$api/r5_s3--small-end.insv/original"
want s3b-vc-small-r5 && SHOTS="$long" run_case s3b-vc-small-r5 -mode vc -projection x5 -url "$api/r5_s3b--small-end.insv/original"
want s4-flat-small-r5 && SHOTS="$mid 120" run_case s4-flat-small-r5 -mode flat -url "$api/r5_s4--small-end.insv/video/playback"
want d1b-vc-heavy-r20 && SHOTS="$long" run_case d1b-vc-heavy-r20 -mode vc -projection x5 -url "$api/r20_d1b--heavy.insv/original"

xcrun simctl shutdown "$dev" > /dev/null 2>&1
xcrun simctl delete "$dev" > /dev/null 2>&1
kill "$server" 2> /dev/null
ls -la "$out"
