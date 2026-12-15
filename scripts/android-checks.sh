#!/bin/bash
# Runs the engine's checks on Android, for the "Checks on Android" job in .github/workflows/checks.yml (CI only).
#   scripts/android-checks.sh build   in the Swift image, with the repo at /data/local/tmp/financy and the NDK at
#                                     $ANDROID_NDK_HOME: installs the Swift SDK for Android and builds EngineChecks.
#   scripts/android-checks.sh run     on the runner, with an emulator up: pushes the checks and the repo to it, runs
#                                     them, and writes checks.txt.
# The repo sits at the same path on the device as at build time, so the checks that read files beside them
# (#filePath) find them.
set -euo pipefail

DEVICE_ROOT=/data/local/tmp/financy
SWIFT_SDK_URL=https://download.swift.org/swift-6.4.3-release/android-sdk/swift-6.4.3-RELEASE/swift-6.4.3-RELEASE_android.artifactbundle.tar.gz
SWIFT_SDK_CHECKSUM=a78839edf4ec161e03b9f1e22a0ef94e565ece3f3ce5c03e3c79246c6b71f0a9
SWIFT_SDK=swift-6.4.3-RELEASE_android
TRIPLE=x86_64-unknown-linux-android28
BUILD=(swift build -c release --product EngineChecks --swift-sdk "$SWIFT_SDK" --triple "$TRIPLE")
# The Swift runtime linked in, so only the NDK's libc++ goes beside the checks. The SDK's static libcurl (for
# FoundationNetworking) leaves out the OpenSSL and zlib it needs, so they're named here.
STATIC=(--static-swift-stdlib -Xlinker -lssl -Xlinker -lcrypto -Xlinker -lz)

build() {
  cd "$DEVICE_ROOT"
  swift sdk install "$SWIFT_SDK_URL" --checksum "$SWIFT_SDK_CHECKSUM"
  swift sdk list
  # Older bundles link the NDK in with a script of their own; newer ones read ANDROID_NDK_HOME.
  setup=$(find "$HOME/.swiftpm" "$HOME/.config/swiftpm" -name setup-android-sdk.sh 2>/dev/null | head -1 || true)
  if [[ -n "$setup" ]]; then "$setup"; fi
  rm -rf .build/android-libs
  if "${BUILD[@]}" "${STATIC[@]}"; then
    bin="$("${BUILD[@]}" "${STATIC[@]}" --show-bin-path)/EngineChecks"
  else
    # Linked against the SDK's shared runtime instead: those libraries go beside the checks on the device.
    echo "The static link failed: linking the Swift runtime as shared libraries instead."
    "${BUILD[@]}"
    bin="$("${BUILD[@]}" --show-bin-path)/EngineChecks"
    mkdir -p .build/android-libs
    find "$HOME/.swiftpm/swift-sdks/$SWIFT_SDK.artifactbundle" -path '*x86_64*' -name '*.so*' ! -path '*/ndk-sysroot/*' \
      -exec cp -L {} .build/android-libs/ \;
    ls .build/android-libs
  fi
  cp "$bin" .build/EngineChecks-android
  # The container builds as root; the runner's user pushes the result.
  chmod -R a+rX .build
}

run() {
  libcxx=$(ls "$ANDROID_NDK_HOME"/toolchains/llvm/prebuilt/*/sysroot/usr/lib/x86_64-linux-android/libc++_shared.so)
  git ls-files -z | tar --null -T - -cf "$RUNNER_TEMP/tree.tar"
  adb shell -T "rm -rf $DEVICE_ROOT && mkdir -p $DEVICE_ROOT/.tmp $DEVICE_ROOT/.home"
  adb push "$RUNNER_TEMP/tree.tar" /data/local/tmp/tree.tar
  adb shell -T "cd $DEVICE_ROOT && tar xf /data/local/tmp/tree.tar && rm /data/local/tmp/tree.tar"
  adb push .build/EngineChecks-android "$DEVICE_ROOT/EngineChecks"
  adb push "$libcxx" /data/local/tmp/libc++_shared.so
  if [[ -d .build/android-libs ]]; then adb push .build/android-libs/. /data/local/tmp/; fi
  adb shell -T "getprop ro.build.version.release; getprop ro.product.cpu.abi"
  # One process: the checks' own workers are a Mac and Linux speed-up, not part of what's checked here.
  adb shell -T "cd $DEVICE_ROOT && chmod 755 EngineChecks && TMPDIR=$DEVICE_ROOT/.tmp HOME=$DEVICE_ROOT/.home \
    LD_LIBRARY_PATH=/data/local/tmp CHECKS_JOBS=1 ./EngineChecks; echo \"exit status \$?\"" > checks.txt || true
  tail -5 checks.txt
}

"$@"
