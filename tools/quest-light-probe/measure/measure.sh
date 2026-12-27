#!/usr/bin/env bash
# The measure protocol of the light probe on the Meta Quest 3 (lot QUEST-LIGHT-RX-0), for the main session, with
# FreeKC. NOTE-FreeKC.md says the order, the go rule and what each step needs of him. The headset sits on its stand,
# awake, nobody wearing it; every step that installs or starts something asks for CONFIRM=stand first.
#
#   ADB=<adb or adb.exe> QUEST=<serial> OUT=<folder on D:> measure.sh <step> [arguments]
#
# Steps:
#   p0                      read only, before any install: OS version, cameras, features, free space (p0.txt)
#   guard                   read only: what is in front, the last uses, the proximity; run before each step below
#   install <apk folder>    the two probe APKs beside his apps (a new package: his Immuch360 and its data untouched)
#   grant [camera]          pm grant HEADSET_CAMERA (and CAMERA with "camera"), the answer written down
#   awake start|stop        Meta's proximity override re-sent every 20 s, then undone (automation_disable)
#   logcat start|stop       the probe's log lines (tag Immuch360Probe) to logcat.txt
#   run <flavour> <mode> <run name> [am extras]   one mode of the probe, for example
#                           run optional receive m3-tv-130 --ei seconds 120 --es sender tv --es distance 1.3 \
#                             --es size 1728x1728 --es sha256 <the original's SHA-256>
#                           (always give the original's sha256: without it the file is only compared with the
#                           sender's own manifest)
#   wait <run name> [s]     waits for the end of the run started by "run" under that name (300 s at most by default;
#                           a matrix lasts up to 15 min: give 1000), then prints its summaries and its end line, which
#                           names the run's folder (name-2 and so on when the name was taken)
#   focus <s> [flavour]     another app (Android settings) in front for that long, then the probe again
#   pull                    the probe's files (both flavours) to OUT, with their total size
#   uninstall               both probe packages removed (their files on the headset with them), awake stop
#
# Nothing here deletes a file on the PC; the frames pulled stay on D: until FreeKC deletes them.

set -euo pipefail

PKG=com.aprogsys.immuch360.lightprobe
PKG_REQUIRED=$PKG.required
ACTIVITY=.LightProbeActivity
: "${ADB:?ADB: the adb to use (Windows adb.exe from WSL works)}"
: "${QUEST:?QUEST: the headset serial (adb devices), never written into a note}"
OUT=${OUT:-/mnt/d/DEV/immuch/quest-light-probe/$(date +%Y-%m-%d)}
mkdir -p "$OUT"

qadb() { "$ADB" -s "$QUEST" "$@" | tr -d '\r'; }
qsh() { qadb shell "$@"; }
pkg_of() { case "$1" in optional) echo "$PKG" ;; required) echo "$PKG_REQUIRED" ;; *) echo "flavour $1: optional or required" >&2; exit 2 ;; esac; }
winpath() { if command -v wslpath > /dev/null && [[ "$ADB" == *.exe ]]; then wslpath -w "$1"; else echo "$1"; fi; }
need_stand() {
  if [ "${CONFIRM:-}" != "stand" ]; then
    echo "Run 'guard' first, check that nobody wears the headset and that it sits on its stand, then CONFIRM=stand." >&2
    exit 3
  fi
}

step=${1:-}
shift || true
case "$step" in
  p0)
    f="$OUT/p0.txt"
    {
      echo "# P0, read only, $(date -Iseconds)"
      echo "## Build properties (no serial)"
      qsh getprop | grep -E '^\[(ro\.build\.(version\.|display|id|fingerprint|date)|ro\.product\.(model|name|device|brand)|ro\.vros|ro\.ovr|ro\.oculus|persist\.oculus\.version)' \
        | grep -viE 'serial' || true
      echo "## pm list features"
      qsh pm list features | sort
      echo "## dumpsys media.camera"
      qsh dumpsys media.camera | grep -viE 'serial' || true
      echo "## df /sdcard"
      qsh df -h /sdcard
    } > "$f"
    echo "Written $f ($(wc -l < "$f") lines). Cameras listed: $(grep -cE '^\s*Device [0-9]+ is open|Camera ID: ' "$f" || true)"
    echo "If dumpsys lists no camera, it may mean that the shell is not shown them (seen by others on a 3S), or that"
    echo "this OS does not give them to apps yet (cameras from v74, Camera2 from v76: see the version above). The probe"
    echo "app's inventory answers instead."
    ;;
  guard)
    echo "## In front"
    qsh dumpsys activity activities | grep -E 'topResumedActivity|mResumedActivity|ResumedActivity:' | head -5 || true
    echo "## Panel apps foregrounded in the last lines of logcat"
    qadb logcat -d -t 3000 | grep -E 'PanelAppsManager.*foregrounded|headset (on|off)|HMD (mounted|unmounted)|prox' | tail -8 || true
    echo "## Power"
    qsh dumpsys power | grep -iE 'mWakefulness=|Display Power: state' | head -3 || true
    echo "Nobody may wear the headset for the steps below; if the lines above show use in the last minutes, ask first."
    ;;
  install)
    need_stand
    dir=${1:?the folder of the downloaded artifact}
    for flavour in optional required; do
      apk="$dir/quest-light-probe-$flavour-debug.apk"
      pkg=$(pkg_of "$flavour")
      echo "Installing $apk as $pkg"
      if ! out=$(qadb install -r "$(winpath "$apk")" 2>&1); then
        echo "$out"
        if grep -q INSTALL_FAILED_UPDATE_INCOMPATIBLE <<< "$out"; then
          # A probe of an earlier run, signed by another debug key: the probe only is removed, never his app
          qadb uninstall "$pkg"
          qadb install "$(winpath "$apk")"
        else
          exit 1
        fi
      else
        echo "$out"
      fi
    done
    echo "If Horizon shows its unknown app dialog: Fermer, never Restaurer."
    ;;
  grant)
    need_stand
    for pkg in "$PKG" "$PKG_REQUIRED"; do
      echo "pm grant $pkg horizonos.permission.HEADSET_CAMERA:"
      qsh pm grant "$pkg" horizonos.permission.HEADSET_CAMERA && echo granted || echo "refused: FreeKC accepts the dialog (mode ask) once"
      if [ "${1:-}" = camera ]; then
        qsh pm grant "$pkg" android.permission.CAMERA && echo "CAMERA granted" || echo "CAMERA refused"
      fi
      qsh dumpsys package "$pkg" | grep -E 'HEADSET_CAMERA|android.permission.CAMERA' | sort -u || true
      # The permissions are read when the process starts: a fresh one for the next inventory
      qsh am force-stop "$pkg"
    done
    ;;
  awake)
    case "${1:-}" in
      start)
        need_stand
        (
          while true; do
            "$ADB" -s "$QUEST" shell am broadcast -a com.oculus.vrpowermanager.prox_close > /dev/null 2>&1 || true
            sleep 20
          done
        ) &
        echo $! > "$OUT/awake.pid"
        echo "Proximity override re-sent every 20 s, loop PID $(cat "$OUT/awake.pid")"
        ;;
      stop)
        if [ -f "$OUT/awake.pid" ]; then
          kill "$(cat "$OUT/awake.pid")" 2> /dev/null || true
          : > "$OUT/awake.pid"
        fi
        qsh am broadcast -a com.oculus.vrpowermanager.automation_disable
        echo "Proximity override undone"
        ;;
      *) echo "awake start|stop" >&2; exit 2 ;;
    esac
    ;;
  logcat)
    case "${1:-}" in
      start)
        setsid nohup "$ADB" -s "$QUEST" logcat -v threadtime -s Immuch360Probe:I CameraService:I Camera3-Device:W \
          > "$OUT/logcat.txt" 2>&1 < /dev/null &
        echo $! > "$OUT/logcat.pid"
        echo "logcat to $OUT/logcat.txt, PID $(cat "$OUT/logcat.pid")"
        ;;
      stop)
        if [ -f "$OUT/logcat.pid" ]; then
          kill "$(cat "$OUT/logcat.pid")" 2> /dev/null || true
          : > "$OUT/logcat.pid"
        fi
        echo "logcat stopped ($(wc -l < "$OUT/logcat.txt") lines)"
        ;;
      *) echo "logcat start|stop" >&2; exit 2 ;;
    esac
    ;;
  run)
    need_stand
    flavour=${1:?optional or required}
    mode=${2:?the mode}
    name=${3:?the run name}
    shift 3
    pkg=$(pkg_of "$flavour")
    # The headset's clock when the run starts: wait reads the log from there, never an earlier run of the same name
    qsh "date '+%m-%d %H:%M:%S.000'" > "$OUT/since-$name.txt"
    qsh am start -n "$pkg/$PKG$ACTIVITY" --es mode "$mode" --es run "$name" "$@"
    ;;
  wait)
    name=${1:?the run name}
    limit=${2:-300}
    since=""
    if [ -s "$OUT/since-$name.txt" ]; then
      since=$(cat "$OUT/since-$name.txt")
    else
      echo "no start time for $name (not started by 'run'): the whole log is read" >&2
    fi
    for _ in $(seq 1 "$limit"); do
      if [ -n "$since" ]; then
        log=$(qadb logcat -d -T "$since" -s Immuch360Probe:I || true)
      else
        log=$(qadb logcat -d -s Immuch360Probe:I || true)
      fi
      end=$(grep -F '"kind":"end"' <<< "$log" | grep -F "\"asked\":\"$name\"" | tail -1 || true)
      if [ -n "$end" ]; then
        # The summaries of the run (one per entry for a matrix), its inventory or verdict line, then its end
        grep -E ' (summary \{|inventory |verdict over )' <<< "$log" | tail -60 || true
        echo "$end"
        if grep -qF '"error":null' <<< "$end"; then exit 0; fi
        exit 4
      fi
      sleep 1
    done
    echo "no end of $name after $limit s" >&2
    exit 1
    ;;
  focus)
    need_stand
    seconds=${1:-10}
    pkg=$(pkg_of "${2:-optional}")
    qsh am start -a android.settings.SETTINGS > /dev/null
    sleep "$seconds"
    qsh am start -n "$pkg/$PKG$ACTIVITY" > /dev/null
    echo "Settings were in front for $seconds s; the probe's log shows whether the frames stopped and came back."
    ;;
  pull)
    for pkg in "$PKG" "$PKG_REQUIRED"; do
      dest="$OUT/$pkg"
      mkdir -p "$dest"
      qadb pull "/sdcard/Android/data/$pkg/files/probe" "$(winpath "$dest")" || echo "nothing to pull for $pkg"
    done
    echo "Pulled to $OUT: $(du -sh "$OUT" | cut -f1). The saved frames show his room: they stay on D:, for him to delete."
    ;;
  uninstall)
    need_stand
    qadb uninstall "$PKG" || true
    qadb uninstall "$PKG_REQUIRED" || true
    "$0" awake stop || true
    echo "Both probe packages removed with their files on the headset."
    ;;
  *)
    sed -n '2,27p' "$0"
    exit 2
    ;;
esac
