#!/bin/zsh
# Xcode 없이 이 Mac에서 돌려 볼 수 있는 앱(Mac Catalyst)을 만든다.
# 사용: scripts/build-mac.sh [출력 폴더]   기본값은 build/
set -euo pipefail
root="${0:A:h}/.."
out="${1:-$root/build}"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
support="$sdk/System/iOSSupport"
app="$out/안내문 정리.app"
mkdir -p "$out/obj" "$app/Contents/MacOS" "$app/Contents/Resources"
flags=(-sdk "$sdk" -target "$(uname -m)-apple-ios17.0-macabi" -Fsystem "$support/System/Library/Frameworks"
       -I "$support/usr/lib/swift" -L "$support/usr/lib/swift" -parse-as-library -O -wmo)

swiftc $flags -swift-version 6 -module-name NoticeCore -emit-module -emit-module-path "$out/obj/NoticeCore.swiftmodule" \
  -c -o "$out/obj/NoticeCore.o" "$root"/Packages/NoticeCore/Sources/NoticeCore/*.swift
swiftc $flags -swift-version 5 -module-name NoticeChecklist -I "$out/obj" -o "$app/Contents/MacOS/NoticeChecklist" \
  "$out/obj/NoticeCore.o" "$root"/NoticeChecklist/**/*.swift

cp "$root/Config/Info.plist" "$app/Contents/Info.plist"
plist() { /usr/libexec/PlistBuddy -c "$1" "$app/Contents/Info.plist"; }
plist "Add :CFBundleExecutable string NoticeChecklist"
plist "Add :CFBundleIdentifier string com.noticechecklist.app.mac"
plist "Add :CFBundlePackageType string APPL"
plist "Add :CFBundleShortVersionString string 1.0"
plist "Add :CFBundleVersion string 1"
plist "Add :LSMinimumSystemVersion string 14.0"
codesign --force --sign - "$app"
echo "$app"
