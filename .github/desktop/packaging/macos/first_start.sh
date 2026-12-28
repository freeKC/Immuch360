#!/bin/bash
# The first start of Immuch360 Desktop on a macOS runner, where nobody clicks: run by the macos job of
# immuch360-desktop.yml on the app it built (signed to run locally) and by the sign-macos job of
# immuch360-desktop-release.yml on the app signed with the Developer ID of the project and the hardened runtime, so
# that the signed app is known to start, load its libraries and play as the build did.
#
# The app is started without a server, with what a user would give it, and with the self check of
# lib/desktop/window/self_check.dart (IMMUCH360_SELF_CHECK), which writes what it found to a JSON file. First a start
# without arguments or self check, 30 s; then the folder of a photo and a video made here (make_test_media.swift) on
# the command line, with the secure storage written and read back and the video played five seconds by libmpv; then
# the video alone, which opens in the viewer; then the photo the way the Finder opens a file ("Open with", a double
# click): Launch Services starts the app and hands the photo over by an Apple event (AppDelegate.application(_:open:)),
# after which the video is handed to the copy that runs. Last, a start without arguments that plays the 10 bit y4m of
# check_y4m.py over HTTP from 127.0.0.1, the stream the AV2 decoder serves, in the app's own player. A capture of the
# screen each time, and the crash reports of macOS copied. self_check_summary.py OUT --strict then says what passed.
#
#   first_start.sh APP OUT
#
# APP is the absolute path of the .app, OUT a folder that does not exist yet or is empty (the reports of an earlier
# start would be read as this one's). The commands run under set -e, as in the step of the workflow they come from.
set -e
here=$(cd "$(dirname "$0")" && pwd)
app=$1
out=$2
exe="$app/Contents/MacOS/Immuch360 Desktop"
media="${RUNNER_TEMP:-$(mktemp -d)}/Immuch360 test media"
if [ -d "$out" ] && [ -n "$(ls -A "$out")" ]; then
  echo "::error::first_start.sh: $out is not empty"
  exit 2
fi
mkdir -p "$out"
swift "$here/make_test_media.swift" "$media" 12
security list-keychains -d user || true
security show-keychain-info login.keychain 2>&1 || true

# Starts the app with the arguments given, waits for its report (at most 150 s), captures the screen
run_app() {
  local name=$1
  shift
  IMMUCH360_SELF_CHECK="$out/$name.json" "$exe" "$@" > "$out/$name.log" 2>&1 &
  local pid=$!
  for _ in $(seq 1 150); do
    [ -s "$out/$name.json" ] && break
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
  done
  sleep 3
  screencapture -x "$out/$name.png" || echo "no screen capture"
  if [ "$name" = video ]; then
    sleep 2
    screencapture -x "$out/$name-2s-later.png" || true
  fi
  if kill -0 "$pid" 2>/dev/null; then
    echo "$name: still running" > "$out/$name.state"
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  else
    local status=0
    wait "$pid" || status=$?
    echo "$name: ended by itself (exit $status)" > "$out/$name.state"
  fi
  cat "$out/$name.state"
  tail -n 40 "$out/$name.log"
}

# The start of the earlier first start, without arguments and without the self check: 30 s, then a capture
"$exe" > "$out/plain.log" 2>&1 &
pid=$!
sleep 30
screencapture -x "$out/plain.png" || echo "no screen capture"
if kill -0 "$pid" 2>/dev/null; then
  echo "plain: still running after 30 seconds" > "$out/plain.state"
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
else
  status=0
  wait "$pid" || status=$?
  echo "plain: ended by itself within 30 seconds (exit $status)" > "$out/plain.state"
fi
cat "$out/plain.state"

IMMUCH360_SELF_CHECK_VIDEO="$media/test-video.mp4" run_app folder "$media"
run_app video "$media/test-video.mp4"

# The Finder's way. open waits for the start only; the copy that runs is found by its executable path
if open -a "$app" --env "IMMUCH360_SELF_CHECK=$out/finder.json" --stdout "$out/finder.log" \
  --stderr "$out/finder.log" "$media/test-photo.jpg"; then
  for _ in $(seq 1 150); do
    [ -s "$out/finder.json" ] && break
    sleep 1
  done
  sleep 3
  screencapture -x "$out/finder.png" || echo "no screen capture"
  open -a "$app" "$media/test-video.mp4" || echo "open could not hand the video over"
  sleep 8
  screencapture -x "$out/finder-then-video.png" || true
  finder_pid=$(ps -axo pid=,command= | awk -v exe="$exe" 'index($0, exe) {print $1; exit}')
  if [ -n "$finder_pid" ]; then
    echo "finder: still running" > "$out/finder.state"
    kill "$finder_pid" 2>/dev/null || true
  else
    echo "finder: ended by itself" > "$out/finder.state"
  fi
else
  echo "finder: open did not start the app" > "$out/finder.state"
fi
cat "$out/finder.state"
tail -n 40 "$out/finder.log" 2>/dev/null || true

# The y4m over HTTP, ten seconds of it, from a server on 127.0.0.1 that answers ranges as the AV2 decoder does.
# It once took more than 10 s to start on a busy runner (22 November 2026): up to 60 s, the time it took said
port_file="$out/.y4m.port"
python3 "$here/../../libmpv-macos/check_y4m.py" serve --seconds 10 --port-file "$port_file" \
  > "$out/y4m-server.log" 2>&1 &
y4m_server=$!
waited=0
while [ ! -s "$port_file" ] && [ "$waited" -lt 120 ] && kill -0 "$y4m_server" 2>/dev/null; do
  sleep 0.5
  waited=$((waited + 1))
done
echo "y4m server: $((waited / 2)) s to give its port"
if [ -s "$port_file" ]; then
  IMMUCH360_SELF_CHECK_VIDEO="http://127.0.0.1:$(cat "$port_file")/fixture-10bit.y4m" run_app y4m
else
  echo "y4m: the server of the fixture did not start" > "$out/y4m.state"
  cat "$out/y4m-server.log"
fi
kill "$y4m_server" 2>/dev/null || true
cp "$media/test-photo.jpg" "$out/"
# The crash reports macOS wrote meanwhile, if any (ReportCrash writes them a few seconds after the crash)
sleep 10
find "$HOME/Library/Logs/DiagnosticReports" /Library/Logs/DiagnosticReports -name 'Immuch360*' \
  -exec cp {} "$out/" \; 2>/dev/null || true
ls "$out"
