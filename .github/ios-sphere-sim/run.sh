#!/bin/bash
# The 360° player tests in the iOS simulator (issue 28): runs each case in the simulator and keeps the app's output,
# the requests the server saw, the system log lines of the app and its screenshots (3, 6, 10, 16 and 25 s after the
# launch, 40 s too with LONG, or the times of SHOTS). The workflow immuch360-ios-sphere-sim.yml runs the cases of
# CASES; the scene and probe cases stay for the investigation of a new fault. Each case is watched by watch.py, which
# samples an app that stops writing and says when one dies (see run_case). With ROUNDS above 1 the cases of CASES run
# that many rounds, each in OUT_DIR/round-NN, until one where the app went silent or died.
# Usage: [CASES=...] [ROUNDS=N] run.sh APP MEDIA_DIR OUT_DIR
set -uo pipefail
app="$1"
media="$2"
out="$3"
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out"
bundle=app.immuch360.issue28harness
token=issue28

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
names = [d["identifier"] for d in types if d["name"] in ("iPhone 14", "iPhone 15", "iPhone 16")]
names += [d["identifier"] for d in types if d["name"].startswith("iPhone")]
print(names[0])')
echo "runtime $runtime, device $devtype" | tee "$out/device.txt"
wanted="${RUNTIME:-}"
case "$runtime" in
  *"iOS-${wanted//./-}") ;;
  *) [ -n "$wanted" ] && echo "::warning::no iOS $wanted simulator runtime on this image: the cases run on $runtime" ;;
esac
dev=$(xcrun simctl create i28 "$devtype" "$runtime")
xcrun simctl boot "$dev"
xcrun simctl bootstatus "$dev" -b > /dev/null
xcrun simctl install "$dev" "$app"
data=$(xcrun simctl get_app_container "$dev" "$bundle" data)
mkdir -p "$data/Documents"
cp "$media/x5.insv" "$data/Documents/VID_20250416_143628_00_005.insv"
cp "$media/x5-1024.insv" "$data/Documents/x5-1024.insv"
fileX5="file://$data/Documents/VID_20250416_143628_00_005.insv"
fileSmall="file://$data/Documents/x5-1024.insv"
server_url=http://127.0.0.1:8099/api/assets
# A first launch of the app is slow in a new simulator (about 45 s in run 48276372181): one launch before the cases
xcrun simctl launch "$dev" "$bundle" -mode none > /dev/null
sleep 20
xcrun simctl terminate "$dev" "$bundle" > /dev/null 2>&1

server_log="$out/server.log"
reports="$HOME/Library/Logs/DiagnosticReports"

# One case: its system log, the app launched with its output in NAME.out, watch.py on that output and on the app's
# process (two samples if it stops writing for 5 s, "gone" if it ends), the screenshots, then the watcher stopped and
# waited for, so that its samples come before the app is terminated; the crash reports of the app written meanwhile are
# kept as NAME-*.ips, and NAME.system has what the simulator's own services said of the app (its end, if it ended)
run_case() {
  local name="$1"
  shift
  echo "== $name: $*" | tee -a "$out/cases.txt"
  echo "== $name" >> "$server_log"
  touch "$out/$name.start"
  xcrun simctl spawn "$dev" log stream --style compact --level debug --predicate 'process == "I28Harness"' \
    > "$out/$name.syslog" 2>&1 &
  local logger=$!
  xcrun simctl spawn "$dev" log stream --style compact \
    --predicate 'process != "I28Harness" AND eventMessage CONTAINS[c] "issue28harness"' > "$out/$name.system" 2>&1 &
  local services=$!
  local launched pid
  launched=$(xcrun simctl launch --terminate-running-process --stdout="$out/$name.out" --stderr="$out/$name.err" \
    "$dev" "$bundle" -cookie "$token" "$@")
  pid=${launched##*: }
  case "$pid" in '' | *[!0-9]*) pid=0 ;; esac
  echo "$name launch returned at $(date +%T): $launched" >> "$out/cases.txt"
  python3 "$here/watch.py" "$out/$name.out" "$pid" "$out/$name" --stop "$out/$name.stop" &
  local watcher=$!
  local t=0
  for at in ${SHOTS:-3 6 10 16 25 ${LONG:+40}}; do
    sleep $((at - t))
    t=$at
    xcrun simctl io "$dev" screenshot "$out/$name-$(printf %02d $at)s.png" > /dev/null 2>&1
    echo "$name screenshot at $at s after the launch returned, $(date +%T)" >> "$out/cases.txt"
  done
  touch "$out/$name.stop"
  wait "$watcher"
  xcrun simctl terminate "$dev" "$bundle" > /dev/null 2>&1
  sleep 1
  kill "$logger" "$services" 2> /dev/null
  wait "$logger" "$services" 2> /dev/null
  # An app that ended during the case: its crash report may come after the case (38 s after the crash of the self-test
  # in job 158909357646, taken by the next case), so it is waited for, 90 s at most
  if grep -qs '^gone:' "$out/$name.watch"; then
    local waited=0
    until find "$reports" -maxdepth 1 -name 'I28Harness*' -newer "$out/$name.start" 2> /dev/null | grep -q . \
      || [ "$waited" -ge 90 ]; do
      sleep 2
      waited=$((waited + 2))
    done
    echo "$name: the app ended during the case, its crash report waited for $waited s" >> "$out/cases.txt"
  fi
  local report
  while IFS= read -r report; do
    cp "$report" "$out/$name-$(basename "$report")"
  done < <(find "$reports" -maxdepth 1 -name 'I28Harness*' -newer "$out/$name.start" 2> /dev/null)
}

cases="${CASES:-all}"
want() { [ "$cases" = all ] || [[ " $cases " == *" $1 "* ]]; }

# The links of the n cases below: half and a quarter of the bit rate of two640.insv
rate640=$(ffprobe -v error -show_entries format=bit_rate -of default=nw=1:nk=1 "$media/two640.insv" 2> /dev/null || echo 6300000)
half=$(python3 -c "import sys; print(f'{int(sys.argv[1]) / 2e6:.2f}')" "$rate640")
quarter=$(python3 -c "import sys; print(f'{int(sys.argv[1]) / 4e6:.2f}')" "$rate640")
echo "two640.insv: $rate640 bit/s; half $half Mbit/s, quarter $quarter Mbit/s" | tee -a "$out/cases.txt"

# Every case of CASES once, into $out
run_wanted() {
# A case thrown away first: in run 48279409926 the launch of the first case returned about 24 s after the app started
want z-warm && run_case z-warm -mode scene -order early -item plain -url "$server_url/equirect.mp4/original"
# The report: a real X5 file of the server, its original opened by the player with the JSON of the Dart side
want a-vc-x5-http && LONG=1 run_case a-vc-x5-http -mode vc -projection x5 -url "$server_url/x5.insv/original"
# Neighbours: the same tracks scaled to 1024, the same file from the disk, an equirectangular video of the server
want b-vc-x5small-http && run_case b-vc-x5small-http -mode vc -projection x5 -url "$server_url/x5-1024.insv/original"
want c-vc-equirect-http && run_case c-vc-equirect-http -mode vc -projection none -url "$server_url/equirect.mp4/original"
want d-vc-x5-file && LONG=1 run_case d-vc-x5-file -mode vc -projection x5 -url "$fileX5"
want d2-vc-x5small-file && run_case d2-vc-x5small-file -mode vc -projection x5 -url "$fileSmall"
# The compositor alone, its frames read without SceneKit
want e-probe-x5-http && run_case e-probe-x5-http -mode probe -projection x5 -url "$server_url/x5.insv/original"
want f-probe-x5small-http && run_case f-probe-x5small-http -mode probe -projection x5 -url "$server_url/x5-1024.insv/original"
# SceneKit alone: a player without an item, items given before or after the material
want g-scene-noitem && run_case g-scene-noitem -mode scene -order none -item plain -url "$server_url/equirect.mp4/original"
want h-scene-early-plain && run_case h-scene-early-plain -mode scene -order early -item plain -url "$server_url/equirect.mp4/original"
want i-scene-late-plain && run_case i-scene-late-plain -mode scene -order late -item plain -url "$server_url/equirect.mp4/original"
want j-scene-early-stitched && run_case j-scene-early-stitched -mode scene -order early -item stitched -projection x5 -url "$server_url/x5-1024.insv/original"
want k-scene-late-stitched && run_case k-scene-late-stitched -mode scene -order late -item stitched -projection x5 -url "$server_url/x5-1024.insv/original"
# The experiment: the same late items, the material given the player again once it has its item
want l-scene-rebind-plain && run_case l-scene-rebind-plain -mode scene -order late-rebind -item plain -url "$server_url/equirect.mp4/original"
want m-scene-rebind-stitched && run_case m-scene-rebind-stitched -mode scene -order late-rebind -item stitched -projection x5 -url "$server_url/x5-1024.insv/original"

# Run 3: the late item of the full X5 file over HTTP, and later items of the scaled one
want n-scene-late-stitched-x5 && run_case n-scene-late-stitched-x5 -mode scene -order late -item stitched -projection x5 -url "$server_url/x5.insv/original"
want o-scene-late05-stitched && run_case o-scene-late05-stitched -mode scene -order late -delay 0.5 -item stitched -projection x5 -url "$server_url/x5-1024.insv/original"
want p-scene-late6-stitched && run_case p-scene-late6-stitched -mode scene -order late -delay 6 -item stitched -projection x5 -url "$server_url/x5-1024.insv/original"
want q-scene-early-stitched-x5 && run_case q-scene-early-stitched-x5 -mode scene -order early -item stitched -projection x5 -url "$server_url/x5.insv/original"

# Issue 28 fix: an equirectangular original AVFoundation cannot open (application/octet-stream, no extension), with a
# working fallback stream: the player switches to it after the scene exists (switchToFallback, a late item)
want r-vc-equirect-fallback && run_case r-vc-equirect-fallback -mode vc -projection none \
  -url "$server_url/octet-equirect.mp4/original" -fallback "$server_url/equirect.mp4/original"

# Issue 28, between two sources: once the stitched side by side copy draws, the server holds every new request for 15 s
# and the item fails as on a dropped network; the player moves to the transcoded stream, whose build waits for the
# server (switchStitch). Side by side: one lens track, so no "lens track is not decoded" switch of its own first
want s-vc-sbs-switch && LONG=1 run_case s-vc-sbs-switch -mode vc -projection x5sbs \
  -url "$server_url/x5-sbs.insv/original" -fallback "$server_url/x5-sbs-transcoded.mp4/original" -switchAfter 2 -hold 15
# Issue 28, a load that never ends: the server answers the headers, then one byte every two seconds. The build of the
# stitched item is given its time limit, then the next source, then the message
want h-vc-x5small-stall && SHOTS="10 30 70 100 140" run_case h-vc-x5small-stall -mode vc -projection x5 \
  -url "$server_url/stall-x5-1024.insv/original"
# The white sphere of iOS 18.6 (release 59 kit): a stitched item given to the player draws nothing until its first
# frame. The server sends the boxes of the X5 copy at once and holds its media for 12 s: the item is built and given
# to the player, which waits for its first frame, then the media comes and the picture must show
want w-vc-x5small-late-media && SHOTS="5 9 30 40" run_case w-vc-x5small-late-media -mode vc -projection x5 \
  -url "$server_url/late-x5-1024.insv/original"

# The stitched side by side copy released 60 times while its frames are on the GPU, as a switch of source or the close
# of the player releases it: round 16 of case s on iOS 26.2 (run 51344214320) died there, SIGSEGV in
# CVMetalTextureCache::bufferBackingNotInUse once the compositor and its texture cache were gone
want u-churn-sbs-release && SHOTS="5 80" run_case u-churn-sbs-release -mode churn -projection x5sbs -releases 60 \
  -url "$server_url/x5-sbs.insv/original"

# The catcher's own tests (watch.py): the main thread of the harness asleep 25 s while an equirectangular video plays,
# which both samples must show; then the harness stopped by a crash, whose report must be kept
want x-vc-hang-selftest && SHOTS="5 40" run_case x-vc-hang-selftest -mode vc -projection none \
  -url "$server_url/equirect.mp4/original" -hangAt 6 -hangFor 25
want y-vc-crash-selftest && SHOTS="5 20" run_case y-vc-crash-selftest -mode vc -projection none \
  -url "$server_url/equirect.mp4/original" -crashAt 6

# Lot IOS-INSV-STALL: a two track file the simulator decodes with room to spare (two640.insv, media.sh) on a fast link,
# then on a link of half and of a quarter of its bit rate (serve.py r<N>, one link shared by every connection of the
# case), then the same file whose source dies 10 s after its first request (dead10), and a file the simulator cannot
# decode in real time on a fast link (two3840.insv). n5 plays the fast file with the lens tracks left as the item has
# them (-noEnableLens, a switch of build.sh), n6 the stitched item without the player (candidate C: does the direct
# mode lose a lens?); n7 and n8 play the decoder case and the quarter link the same way, for the ticks of the direct
# mode without candidate C
want n0-vc-two640-fast && SHOTS="3 6 10 16 25" run_case n0-vc-two640-fast -mode vc -projection x5 \
  -url "$server_url/two640.insv/original"
want n1-vc-two640-half && SHOTS="5 10 20 30 45 60" run_case n1-vc-two640-half -mode vc -projection x5 \
  -url "$server_url/r${half}_n1--two640.insv/original"
want n2-vc-two640-quarter && SHOTS="5 10 20 30 45 60 75 90 110" run_case n2-vc-two640-quarter -mode vc -projection x5 \
  -url "$server_url/r${quarter}_n2--two640.insv/original"
want n3-vc-two3840-fast && SHOTS="5 10 20 30 45" run_case n3-vc-two3840-fast -mode vc -projection x5 \
  -url "$server_url/two3840.insv/original"
want n4-vc-two640-dead && SHOTS="10 30 60 90 120 150 180 210" run_case n4-vc-two640-dead -mode vc -projection x5 \
  -url "$server_url/r${half}_dead10_n4--two640.insv/original"
want n5-vc-two640-noenable && SHOTS="3 6 10 16 25" run_case n5-vc-two640-noenable -mode vc -projection x5 -noEnableLens \
  -url "$server_url/two640.insv/original"
want n7-vc-two3840-noenable && SHOTS="5 10 20 30 45" run_case n7-vc-two3840-noenable -mode vc -projection x5 \
  -noEnableLens -url "$server_url/two3840.insv/original"
want n8-vc-two640-quarter-noenable && SHOTS="5 10 20 30 45 60 75 90 110" run_case n8-vc-two640-quarter-noenable \
  -mode vc -projection x5 -noEnableLens -url "$server_url/r${quarter}_n8--two640.insv/original"
want n6-probe-two640-fast && SHOTS="3 6 10 16" run_case n6-probe-two640-fast -mode probe -projection x5 \
  -url "$server_url/two640.insv/original"
}

rounds="${ROUNDS:-1}"
if [ "$rounds" -gt 1 ]; then
  # Rounds of the cases of CASES (the workflow's input: one case named by hand), each into its own folder round-NN,
  # after one run of the catcher's hang self-test on this runner (folder selftest): they stop at the first round where
  # the app went silent or died, its samples and crash report kept
  base="$out"
  out="$base/selftest"
  mkdir -p "$out"
  cases=x-vc-hang-selftest
  run_wanted
  cases="${CASES:-all}"
  for round in $(seq 1 "$rounds"); do
    out="$base/round-$(printf %02d "$round")"
    mkdir -p "$out"
    run_wanted
    if grep -qsE '^(silent|gone):' "$out"/*.watch; then
      echo "round $round: the app went silent or died, the rounds stop here" | tee -a "$base/cases.txt"
      break
    fi
  done
  out="$base"
else
  run_wanted
fi

xcrun simctl shutdown "$dev" > /dev/null 2>&1
xcrun simctl delete "$dev" > /dev/null 2>&1
kill "$server" 2> /dev/null
ls -la "$out"
