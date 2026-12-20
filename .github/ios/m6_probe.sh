#!/bin/bash
# M6's probe of the plan of 20 December 2026 (lot VQ5-IOS-SEND), way 2: VORQALUX's tried path for iOS
# (tools/build-ios-libs.sh at the pin: cargo rustc --crate-type staticlib, then an "ld -r" prelink that keeps only the
# vqrx_ symbols global), done here for the receiving library alone, outside the submodule, for the device and the
# simulator, at iOS 15.0: build time, size, global and undefined symbols; then a small program linked with the prelinked
# object runs in the simulator and asks vqrx_check_abi(3, 0). Way 1 (the dynamic framework of the build hook) is proven
# in the app by the simulator workflow and measured by the iOS compile check. Run from the root of the repository, on
# macOS with Xcode, after light_steps.sh prepare on.
#   m6_probe.sh OUT_DIR
set -euo pipefail
out="$1"
mkdir -p "$out"
root=$(pwd)
vorqalux="$root/mobile/packages/immuch_vorqalux/third_party/vorqalux"
header="$vorqalux/crates/capi/include/vorqalux.h"
toolchain=$(sed -n 's/^channel = "\([^"]*\)".*/\1/p' native/crates/native_core_ffi/rust-toolchain.toml)
export IPHONEOS_DEPLOYMENT_TARGET=15.0
export CARGO_TARGET_DIR="$out/cargo"
export CARGO_PROFILE_RELEASE_DEBUG=false
export CARGO_PROFILE_RELEASE_STRIP=symbols
rustup toolchain install "$toolchain" --profile minimal --no-self-update > /dev/null
rustup target add --toolchain "$toolchain" aarch64-apple-ios aarch64-apple-ios-sim > /dev/null
{ grep -oE 'vqrx_[a-z_]+\(' "$header" || true; } | tr -d '(' | sort -u | sed 's/^/_/' > "$out/rx.syms"
echo "vqrx_ functions of the header: $(wc -l < "$out/rx.syms" | tr -d ' ')"

for case in "aarch64-apple-ios iphoneos ios" "aarch64-apple-ios-sim iphonesimulator ios-simulator"; do
  set -- $case
  triple=$1 sdk=$2 platform=$3
  sdkver=$(xcrun --sdk "$sdk" --show-sdk-version)
  start=$(date +%s)
  (cd "$vorqalux" && rustup run "$toolchain" cargo rustc --locked --release -p vorqalux-capi-rx --lib \
    --target "$triple" --crate-type staticlib -- --print native-static-libs) > "$out/cargo-$triple.log" 2>&1
  built=$(( $(date +%s) - start ))
  lib="$CARGO_TARGET_DIR/$triple/release/libvorqalux_rx.a"
  xcrun --sdk "$sdk" ld -r -arch arm64 -platform_version "$platform" "$IPHONEOS_DEPLOYMENT_TARGET" "$sdkver" \
    -force_load "$lib" -exported_symbols_list "$out/rx.syms" -o "$out/rx-$triple.o"
  xcrun --sdk "$sdk" libtool -static -o "$out/libvorqalux_rx-$triple.a" "$out/rx-$triple.o"
  globals=$(xcrun --sdk "$sdk" nm -gU "$out/rx-$triple.o" | awk 'NF >= 3 { print $3 }')
  echo "== way 2, $triple: cargo $built s; staticlib $(stat -f %z "$lib") bytes; prelinked object" \
    "$(stat -f %z "$out/rx-$triple.o") bytes; archive $(stat -f %z "$out/libvorqalux_rx-$triple.a") bytes;" \
    "global $(echo "$globals" | grep -c '^_vqrx_') vqrx_ and $(echo "$globals" | grep -vc '^_vqrx_') others"
  grep -E 'native-static-libs' "$out/cargo-$triple.log" | sed 's/^.*native-static-libs: */   native libraries: /' || true
  echo "   nm -u of the prelinked object:"
  xcrun --sdk "$sdk" nm -u "$out/rx-$triple.o" | sed 's/^/     /'
done

# Linked and loaded: a program for the simulator with the prelinked object, run in a booted simulator
cat > "$out/probe.c" <<'C'
#include <stdint.h>
#include <stdio.h>
uint32_t vqrx_abi_version(void);
int32_t vqrx_check_abi(uint32_t major, uint32_t min_minor);
int main(void) {
  uint32_t abi = vqrx_abi_version();
  int32_t check = vqrx_check_abi(3, 0);
  printf("way 2 in the simulator: vqrx_abi_version %u.%u, vqrx_check_abi(3, 0) = %d\n", abi >> 16, abi & 0xffff, check);
  return check == 0 ? 0 : 1;
}
C
simsdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator -isysroot "$simsdk" -O2 \
  -o "$out/probe" "$out/probe.c" "$out/rx-aarch64-apple-ios-sim.o" -lSystem -lc -lm -framework Security \
  -framework CoreFoundation
# The newest iOS runtime, and an iPhone it supports
read -r runtime kind < <(xcrun simctl list -j runtimes | python3 -c "
import json, sys
runtimes = [r for r in json.load(sys.stdin)['runtimes'] if r.get('platform') == 'iOS' and r.get('isAvailable')]
newest = sorted(runtimes, key=lambda r: [int(p) for p in r['version'].split('.')])[-1]
kinds = [d['identifier'] for d in newest['supportedDeviceTypes'] if d.get('productFamily') == 'iPhone']
print(newest['identifier'], kinds[-1])")
udid=$(xcrun simctl create vq5-m6-probe "$kind" "$runtime")
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b > /dev/null
xcrun simctl spawn "$udid" "$out/probe"
xcrun simctl shutdown "$udid"
