#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=1.24.2
ARCHIVE="$PWD/.build/vendor/ipados/onnxruntime-$VERSION.zip"
CHECKSUM=f7100a992d2a8135168c8afd831e6a58b465349101982aa58b3e11d36e600b54
# The same release as published on NuGet (Microsoft.ML.OnnxRuntime), used when
# download.onnxruntime.ai can't be reached securely (its certificate has not matched
# its name since 2026-12-08).
NUGET="$PWD/.build/vendor/ipados/microsoft.ml.onnxruntime.$VERSION.nupkg"
NUGET_CHECKSUM=782564d3d68e87269ea1812cc94710ad06fe014faf093f01a6f89d0bd58719d3
if [ -f iPad/Vendor/.complete ] && [ "$(cat iPad/Vendor/.complete)" = "$CHECKSUM" ] && [ -d iPad/Vendor/onnxruntime.xcframework ]; then exit 0; fi
mkdir -p .build/vendor/ipados iPad/Vendor

from_pod_archive() {
  [ -f "$ARCHIVE" ] || curl -L --fail --retry 3 "https://download.onnxruntime.ai/pod-archive-onnxruntime-c-$VERSION.zip" -o "$ARCHIVE" || { rm -f "$ARCHIVE"; return 1; }
  printf '%s  %s\n' "$CHECKSUM" "$ARCHIVE" | shasum -a 256 -c - || { rm -f "$ARCHIVE"; return 1; }
  unzip -q -o "$ARCHIVE" -d iPad/Vendor || return 1
}

# Builds the same xcframework from the NuGet package: its iOS device and simulator
# frameworks (static, like the pod's), plus a macOS framework made from its macOS
# library so `swift test --package-path iPad` runs on the Mac too.
from_nuget() {
  [ -f "$NUGET" ] || curl -L --fail --retry 3 "https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/$VERSION/microsoft.ml.onnxruntime.$VERSION.nupkg" -o "$NUGET"
  printf '%s  %s\n' "$NUGET_CHECKSUM" "$NUGET" | shasum -a 256 -c -
  local work="$PWD/.build/vendor/ipados/nuget"
  rm -rf "$work" && mkdir -p "$work"
  unzip -q -o "$NUGET" 'runtimes/ios/native/onnxruntime.xcframework.zip' 'runtimes/osx-arm64/native/libonnxruntime.dylib' \
    'build/native/include/*' LICENSE ThirdPartyNotices.txt -d "$work"
  unzip -q -o "$work/runtimes/ios/native/onnxruntime.xcframework.zip" -d "$work/ios"
  local mac="$work/mac/onnxruntime.framework"
  mkdir -p "$mac/Versions/A/Headers" "$mac/Versions/A/Resources"
  cp "$work/runtimes/osx-arm64/native/libonnxruntime.dylib" "$mac/Versions/A/onnxruntime"
  install_name_tool -id @rpath/onnxruntime.framework/Versions/A/onnxruntime "$mac/Versions/A/onnxruntime"
  codesign --force --sign - "$mac/Versions/A/onnxruntime"
  cp "$work"/build/native/include/*.h "$mac/Versions/A/Headers/"
  cat > "$mac/Versions/A/Resources/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>onnxruntime</string>
<key>CFBundleIdentifier</key><string>com.microsoft.onnxruntime</string>
<key>CFBundleName</key><string>onnxruntime</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
</dict></plist>
PLIST
  ln -sfn A "$mac/Versions/Current"
  ln -sfn Versions/Current/onnxruntime "$mac/onnxruntime"
  ln -sfn Versions/Current/Headers "$mac/Headers"
  ln -sfn Versions/Current/Resources "$mac/Resources"
  rm -rf iPad/Vendor/onnxruntime.xcframework
  xcodebuild -create-xcframework \
    -framework "$work/ios/onnxruntime.xcframework/ios-arm64/onnxruntime.framework" \
    -framework "$work/ios/onnxruntime.xcframework/ios-arm64_x86_64-simulator/onnxruntime.framework" \
    -framework "$mac" \
    -output iPad/Vendor/onnxruntime.xcframework
  cp "$work/LICENSE" iPad/Vendor/LICENSE
}

if ! from_pod_archive; then
  echo "Couldn't download the ONNX Runtime pod archive; using the same release from NuGet." >&2
  from_nuget
fi
cp iPad/Vendor/LICENSE iPad/Resources/ONNX-Runtime-LICENSE.txt
printf '%s\n' "$CHECKSUM" > iPad/Vendor/.complete
