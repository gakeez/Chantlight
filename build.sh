#!/bin/bash
# 编译 Chantlight.app（同时支持 Apple 芯片和 Intel 芯片的 Mac）
# 需要：Xcode 命令行工具（xcode-select --install），macOS 14 及以上
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Chantlight.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj

for ARCH in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$ARCH-apple-macos14.0" \
    Sources/main.swift -o "build/obj/Chantlight-$ARCH"
done
lipo -create build/obj/Chantlight-arm64 build/obj/Chantlight-x86_64 \
  -output "$APP/Contents/MacOS/Chantlight"

cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# 中文系统下显示中文名「声人勿近」
cp -R Resources/zh-Hans.lproj Resources/zh-Hant.lproj "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/en.lproj"
codesign --force --sign - "$APP"

(cd build && ditto -c -k --keepParent Chantlight.app Chantlight.zip)
echo "完成：$APP"
