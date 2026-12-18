#!/usr/bin/env bash
# The tests of the Android lab workflow (immuch360-android-lab.yml), run by the emulator action once the emulator of
# the runner is up, from the root of the repository: debug.checkjni set, logcat recorded, the fake Immich server of the
# lab tests started on the runner (fake_immich.py, port 2283, which the emulator reaches at 10.0.2.2 and which runs the
# LAB_HOST commands of the tests), then the stress test of the vendored ok_http (required), upstream's background sync
# teardown test (reported only), the lab smoke test, the background run test, the Plex film download test and the
# invitation to rate the app (required); then the fake server again, answering as a server set to JPEG XL thumbnails
# and previews (--image-format jxl, its records in the jxl folder), for the JPEG XL test and the test of previous and
# next on the flat screen of the headset (both required), then the photos of a folder of a share on the flat screen
# and a folder converted to AI relief through the platform channel (lab_share_flat_screen_test.dart, required, its
# share served inside the app); and at the end
# logcat read by check_logcat.py, whose verdict is the result of the step: a crash, an ANR or a death of the app in any
# scenario fails it, and so does a "Not decoded" line of the app in a jxl scenario. Never on a device of the owner,
# never on a real Plex server. A test file in which no test began five minutes after the install of the app
# (first_test_watch.py) is stopped, the activities and the event log of the emulator are kept beside logcat, and the
# lab ends there, so the job fails in minutes with its record rather than at its 60 minute limit.
set -uo pipefail

serial=emulator-5554
app=com.aprogsys.immuch360.debug
port=2283
out="${RUNNER_TEMP:-/tmp}/android-lab"
adb="${ANDROID_HOME:?}/platform-tools/adb"
mkdir -p "$out"
: > "$out/results.txt"

"$adb" -s "$serial" shell setprop debug.checkjni 1
echo "debug.checkjni=$("$adb" -s "$serial" shell getprop debug.checkjni | tr -d '\r')"
"$adb" -s "$serial" logcat -c || true
"$adb" -s "$serial" logcat -v threadtime > "$out/logcat.txt" 2>&1 &
logcat=$!

# The fake Immich server in the format of thumbnails $1 (jpeg or jxl), its records in the folder $2, its output in the
# file $3; returns once it answers
start_server() {
  local format=$1 records=$2 output=$3
  mkdir -p "$records"
  python3 .github/android-lab/fake_immich.py --port "$port" --fixtures mobile/test/fixtures/android_lab \
    --spec open-api/immich-openapi-specs.json --out "$records" --adb "$adb" --serial "$serial" --package "$app" \
    --image-format "$format" > "$output" 2>&1 &
  server=$!
  for _ in $(seq 1 40); do
    curl -sf -o /dev/null "http://127.0.0.1:$port/lab/state" && break
    sleep 0.5
  done
  cat "$output"
}

# The state of the fake server saved to the file $1, then the server stopped and the port free again
stop_server() {
  curl -sf "http://127.0.0.1:$port/lab/state" > "$1" || true
  kill "$server" 2>/dev/null || true
  wait "$server" 2>/dev/null || true
  for _ in $(seq 1 20); do
    curl -sf -o /dev/null "http://127.0.0.1:$port/lab/state" || break
    sleep 0.5
  done
}

start_server jpeg "$out" "$out/server.txt"

stalled=
# One test file: its output kept, its exit status written as name=status; none once a test file stalled
run() {
  local name=$1 file=$2 status=0 started=$SECONDS
  if [ -n "$stalled" ]; then
    echo "$name: not run, $stalled stalled"
    return
  fi
  echo "::group::$name ($file)"
  python3 .github/android-lab/first_test_watch.py --limit 300 --log "$out/$name.txt" --cwd mobile -- \
    mise exec -- flutter test "$file" -d "$serial" --flavor phone --reporter expanded || status=$?
  echo "::endgroup::"
  echo "$name: exit status $status, $((SECONDS - started)) s"
  echo "$name=$status" >> "$out/results.txt"
  if [ "$status" = 124 ]; then
    stalled=$name
    "$adb" -s "$serial" shell dumpsys activity activities > "$out/$name-stalled-activities.txt" 2>&1 || true
    "$adb" -s "$serial" logcat -b events -d -v threadtime > "$out/$name-stalled-events.txt" 2>&1 || true
    echo "::error::$name: no test began five minutes after the install; the activities and the event log of the emulator are in the android-lab artifact"
  fi
}

run stress integration_test/ok_http_receiver_stress_test.dart
run teardown integration_test/background_sync_teardown_test.dart
run smoke integration_test/lab_server_smoke_test.dart
run background integration_test/lab_background_worker_test.dart
run plexdownload integration_test/lab_plex_download_test.dart
run rate integration_test/lab_rate_app_test.dart
stop_server "$out/server-state.json"

start_server jxl "$out/jxl" "$out/server-jxl.txt"
run jxl integration_test/lab_jxl_server_test.dart
run flatbrowse integration_test/lab_flat_screen_browse_test.dart
run sharebrowse integration_test/lab_share_flat_screen_test.dart
stop_server "$out/server-jxl-state.json"

sleep 3
kill "$logcat" 2>/dev/null || true
wait "$logcat" 2>/dev/null || true

python3 .github/android-lab/check_logcat.py --app "$app" --results "$out/results.txt" \
  --required stress --required smoke --required background --required plexdownload --required rate --required jxl --required flatbrowse --required sharebrowse \
  --scenarios redirect,timeline,originals,native-decode,upload,background-end,background-cancel,plex-download-pause,plex-download-background,rate-early,rate-due,rate-crash \
  --scenarios jxl-grid,jxl-viewer,jxl-360,jxl-native-decode --not-decoded jxl- \
  --scenarios flat-browse-open,flat-browse-next,flat-browse-previous,flat-browse-close \
  --scenarios share-flat-next,share-flat-previous,share-relief-batch \
  --out "$out" "$out/logcat.txt"
