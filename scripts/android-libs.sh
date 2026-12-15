#!/bin/bash
# Builds the phone app's native libraries: the engine's bridge (FinanceMobile) with the Swift SDK for Android, the JNI
# shim over it (android/app/src/main/c/financy_jni.c) with the NDK's clang, and the NDK's libc++ beside them.
#   scripts/android-libs.sh <out>   writes <out>/<abi>/libFinanceMobile.so, libfinancy_jni.so and libc++_shared.so
# The Gradle task buildFinanceLibs runs it (android/app/build.gradle.kts). Needs ANDROID_NDK_HOME, and the Swift SDK
# for Android installed for the swift in SWIFT_ANDROID (default: swift). ABIS picks the ABIs (default: both).
set -euo pipefail

out=${1:?usage: scripts/android-libs.sh <out>}
root=$(cd "$(dirname "$0")/.." && pwd)
swift=${SWIFT_ANDROID:-swift}
sdk=${SWIFT_ANDROID_SDK:-swift-6.4.3-RELEASE_android}
abis=${ABIS:-arm64-v8a x86_64}
api=28
ndk=${ANDROID_NDK_HOME:?set ANDROID_NDK_HOME to the NDK the Swift SDK for Android builds against}
bin=$(ls -d "$ndk"/toolchains/llvm/prebuilt/*/bin | head -1)
mkdir -p "$out"
out=$(cd "$out" && pwd)
# Only the bridge's C functions are exported: the engine, runtime and Foundation symbols stay inside, which keeps the
# library smaller (about 1 MB) and its insides private.
exports=$(mktemp)
trap 'rm -f "$exports"' EXIT
echo '{ global: financy_*; local: *; };' > "$exports"

for abi in $abis; do
  case "$abi" in
    arm64-v8a) arch=aarch64 ;;
    x86_64) arch=x86_64 ;;
    *) echo "No build for $abi"; exit 1 ;;
  esac
  # The Swift runtime linked in, so only the NDK's libc++ goes beside it. The SDK's static libcurl leaves out the
  # OpenSSL and zlib it needs, so they're named. 16 KB pages: Android 15 devices may use them.
  build=(build -c release --package-path "$root" --product FinanceMobile --swift-sdk "$sdk"
    --triple "$arch-unknown-linux-android$api" --static-swift-stdlib
    -Xlinker -lssl -Xlinker -lcrypto -Xlinker -lz -Xlinker -z -Xlinker max-page-size=16384
    -Xlinker --version-script="$exports")
  echo "Building FinanceMobile for $abi"
  "$swift" "${build[@]}"
  products=$("$swift" "${build[@]}" --show-bin-path)
  mkdir -p "$out/$abi"
  "$bin/llvm-strip" --strip-unneeded -o "$out/$abi/libFinanceMobile.so" "$products/libFinanceMobile.so"
  "$bin/clang" --target="$arch-linux-android$api" -shared -fPIC -O2 -Wall -Werror -Wl,-z,max-page-size=16384 \
    "$root/android/app/src/main/c/financy_jni.c" -L"$out/$abi" -lFinanceMobile -o "$out/$abi/libfinancy_jni.so"
  "$bin/llvm-strip" --strip-unneeded "$out/$abi/libfinancy_jni.so"
  # The NDK's copy carries its symbol tables: stripped, it's 1.4 MB instead of 9.5.
  "$bin/llvm-strip" --strip-unneeded -o "$out/$abi/libc++_shared.so" \
    "$(ls "$bin"/../sysroot/usr/lib/$arch-linux-android/libc++_shared.so)"
done
ls -l "$out"/*
