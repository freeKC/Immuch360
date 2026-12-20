#!/bin/bash
# The steps of the light transfer (VORQALUX, mobile/packages/immuch_vorqalux) in an iOS build, in one place for the free
# iOS compile check (.github/workflows/immuch360-ios-check.yml, its "off" and "on" legs) and for the paid build of
# codemagic.yaml once its lot calls it (plan of 20 December 2026, M1: VQ-STORES' "flip App Store" makes ios-testflight
# call this script with "on", the leg the free check already built). Run from the root of the repository.
#
#   light_steps.sh prepare on|off   on: the sources of VORQALUX (the submodule, pinned, fetched alone without
#                                   credentials, its line endings as they are), then the switch; off: the switch alone,
#                                   which leaves git's pubspec as it is. The switch writes LIGHT_LINK_DEFINE
#                                   (--dart-define=IMMUCH360_LIGHT_LINK=true, or empty) for the "flutter build ios" of
#                                   the next steps: into $GITHUB_ENV on GitHub, into $CM_ENV on Codemagic
#   light_steps.sh key              the key of the libraries an earlier build kept (~/.cache/immuch-vorqalux): the pin
#                                   and the Rust toolchain; the CI adds the hash of vorqalux_build.dart
#   light_steps.sh check on|off APP after the build: the light transfer is in the app (the library's framework, the
#                                   Dart code that carries it, the three files of the web sender), or none of it
set -euo pipefail

submodule=mobile/packages/immuch_vorqalux/third_party/vorqalux
switch=.github/desktop/light_link_switch.py
# The tests point the switch at a fixture pubspec (LIGHT_STEPS_PUBSPEC); no array, for the bash 3.2 of macOS

usage() {
  echo "usage: light_steps.sh prepare on|off | key | check on|off APP" >&2
  exit 2
}

setting() {
  case "${1:-}" in
    on | off) echo "$1" ;;
    *) usage ;;
  esac
}

case "${1:-}" in
  prepare)
    light=$(setting "${2:-}")
    if [ "$light" = on ]; then
      git -c core.autocrlf=false submodule update --init --depth 1 "$submodule"
      echo "VORQALUX at $(git rev-parse HEAD:"$submodule")"
    fi
    if [ -n "${CM_ENV:-}" ] && [ -z "${GITHUB_ENV:-}" ]; then
      # Codemagic reads the variables of the next scripts from $CM_ENV
      GITHUB_ENV="$CM_ENV" python3 "$switch" "$light" ${LIGHT_STEPS_PUBSPEC:+--pubspec "$LIGHT_STEPS_PUBSPEC"}
    else
      python3 "$switch" "$light" ${LIGHT_STEPS_PUBSPEC:+--pubspec "$LIGHT_STEPS_PUBSPEC"}
    fi
    ;;
  key)
    pin=$(git rev-parse HEAD:"$submodule")
    channel=$(sed -n 's/^channel = "\([^"]*\)".*/\1/p' native/crates/native_core_ffi/rust-toolchain.toml)
    echo "vorqalux-rx-ios-$pin-$channel"
    ;;
  check)
    light=$(setting "${2:-}")
    app="${3:-}"
    [ -d "$app" ] || usage
    python3 "$switch" check --expect "$light" "$app"
    ;;
  *)
    usage
    ;;
esac
