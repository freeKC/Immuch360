#!/bin/bash
# The 360° player tests in the iOS simulator (issue 28): builds I28Harness.app for the iOS simulator from the 360°
# player's own Swift and Metal files (mobile/ios/Runner of the commit under test, copied unchanged but for two lines:
# the import of the native_video_player plugin, whose one type the player uses is in Stubs.swift, and the Pigeon class
# at the top of VideoDecoderApiImpl.swift) and the harness. A new Swift file the player needs goes into the list below.
# Usage: build.sh OUT_DIR PROJECTION_JSON...
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
runner="$here/../../mobile/ios/Runner"
out="$1"
shift
src="$out/src"
app="$out/I28Harness.app"
mkdir -p "$src" "$app"

for file in \
  Spherical/SphericalVideoViewController.swift Spherical/PlayerStabilization.swift Spherical/RawStitchCompositor.swift \
  Spherical/RawStitchItemBuilder.swift Spherical/RawStitchRenderer.swift Spherical/SphereLook.swift \
  Spherical/StabilizationTable.swift Spherical/StitchStall.swift Core/RawStitchSpec.swift Core/RawProjection.swift \
  Core/DualFisheyeCalibration.swift Core/AudioTrackChooser.swift Core/BufferingIndicator.swift; do
  grep -v '^import native_video_player$' "$runner/$file" > "$src/$(basename "$file")"
done
# VideoDecoderSupport and its helpers, without the Pigeon host API class (lines 8 to 51 at v3.4.8-53)
awk 'BEGIN{skip=0} /^\/\/\/ Answers Flutter/{skip=1} skip && /^}$/{skip=0; next} !skip' \
  "$runner/Core/VideoDecoderApiImpl.swift" > "$src/VideoDecoderApiImpl.swift"
grep -c "class VideoDecoderApiImpl" "$src/VideoDecoderApiImpl.swift" && { echo "the Pigeon class is still there"; exit 1; } || true
# One switch of the harness, read only when the launch argument is given (lot IOS-INSV-STALL, candidate C: does the
# direct mode lose a lens because the player enables the lens tracks of the item late?)
python3 - "$src/SphericalVideoViewController.swift" <<'PY'
import sys
path = sys.argv[1]
text = open(path).read()
anchor = '  private func enableLensTracks() {\n'
assert anchor in text, 'enableLensTracks not found'
text = text.replace(anchor, anchor + '    if CommandLine.arguments.contains("-noEnableLens") {\n'
                    '      NativeLog.player("HARNESS: the lens tracks are left as the item has them (-noEnableLens)")\n'
                    '      return\n    }\n', 1)
open(path, 'w').write(text)
PY
cp "$here/Stubs.swift" "$src/Stubs.swift"
cp "$here/Harness.swift" "$src/main.swift"
diff "$runner/Spherical/SphericalVideoViewController.swift" "$src/SphericalVideoViewController.swift" || true

sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
arch=$(uname -m)
target="$arch-apple-ios17.0-simulator"
echo "swiftc for $target, SDK $sdk"
xcrun --sdk iphonesimulator swiftc -swift-version 5 -Onone -g -target "$target" -sdk "$sdk" \
  -module-name I28Harness -o "$app/I28Harness" "$src"/*.swift

# Every .metal file of the Runner target goes into its default library: the stitch shaders are the ones used here
xcrun -sdk iphonesimulator metal -target "air64-apple-ios17.0-simulator" -c "$runner/Spherical/RawStitchShaders.metal" \
  -o "$out/RawStitchShaders.air"
xcrun -sdk iphonesimulator metallib "$out/RawStitchShaders.air" -o "$app/default.metallib"

for json in "$@"; do
  if [ -f "$json" ]; then cp "$json" "$app/"; else echo "no $json yet"; fi
done
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>app.immuch360.issue28harness</string>
  <key>CFBundleName</key><string>I28Harness</string>
  <key>CFBundleExecutable</key><string>I28Harness</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>MinimumOSVersion</key><string>17.0</string>
  <key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
  <key>UIRequiresFullScreen</key><true/>
  <key>UILaunchScreen</key><dict/>
  <key>UISupportedInterfaceOrientations</key>
  <array><string>UIInterfaceOrientationPortrait</string><string>UIInterfaceOrientationLandscapeLeft</string><string>UIInterfaceOrientationLandscapeRight</string></array>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/><key>NSAllowsLocalNetworking</key><true/></dict>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
ls -la "$app"
