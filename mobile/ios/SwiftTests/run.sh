#!/bin/sh
# Compiles the pure Swift of the 360° player's stabilisation (Runner/Spherical/StabilizationTable.swift and
# PlayerStabilization.swift) and of its view (SphereLook.swift, issue 20) with the tests of main.swift, and runs them: no
# simulator, no target in the Xcode project. Then the pure Foundation code of Runner/Core that iOS alone runs (the lines
# of the 360° player kept for the log the app exports, NativeLog.swift, and the copy of a picked file,
# PickedFileCopy.swift) with the tests of core/main.swift, which also read the text of DocumentPickerChannel.swift.
# Then the rules of the light page of Send by light (LightPageRules.swift) with the tests of light/main.swift, which
# also read the text of LightPageViewController.swift and LightPageApiImpl.swift.
# Then what the player reads of a stitched raw video that stops (Runner/Spherical/StitchStall.swift: the verdict from
# its ticks, the words of the failure, the line of the log) with the tests of stall/main.swift.
# Then the pure part of the camera of Receive by light (LightCapturePlan.swift) with the tests of
# light_receive/main.swift, which also read the text of LightCapture.swift and LightReceiveIosApiImpl.swift.
# On macOS with Xcode (the CI's macOS job), or anywhere a Swift toolchain with Foundation is installed.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
spherical="$here/../Runner/Spherical"
core="$here/../Runner/Core"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
if command -v xcrun >/dev/null 2>&1; then
  compiler="xcrun --sdk macosx swiftc"
else
  compiler="swiftc"
fi
$compiler -swift-version 5 -O -o "$out/stabilization-tests" \
  "$spherical/StabilizationTable.swift" "$spherical/PlayerStabilization.swift" "$spherical/SphereLook.swift" \
  "$here/main.swift"
"$out/stabilization-tests" "$spherical/RawStitchShaders.metal" "$spherical/RawStitchRenderer.swift" \
  "$spherical/SphericalVideoViewController.swift"
$compiler -swift-version 5 -O -o "$out/core-tests" "$core/NativeLog.swift" "$core/PickedFileCopy.swift" \
  "$here/core/main.swift"
"$out/core-tests" "$core/DocumentPickerChannel.swift"
$compiler -swift-version 5 -O -o "$out/light-tests" "$core/LightPageRules.swift" "$here/light/main.swift"
"$out/light-tests" "$core/LightPageViewController.swift" "$core/LightPageApiImpl.swift"
$compiler -swift-version 5 -O -o "$out/stall-tests" "$spherical/StitchStall.swift" "$here/stall/main.swift"
"$out/stall-tests"
$compiler -swift-version 5 -O -o "$out/light-receive-tests" "$core/LightCapturePlan.swift" \
  "$here/light_receive/main.swift"
"$out/light-receive-tests" "$core/LightCapture.swift" "$core/LightReceiveIosApiImpl.swift"
