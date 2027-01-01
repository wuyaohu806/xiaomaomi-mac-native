#!/bin/bash
# GitHub Actions macOS 编译：产物是编译好的小猫咪.app，打开直接用，不再首次编译。
set -euo pipefail
VERSION="${1:?版本号，如 1.23}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
# 版本号以标签为准，写进源码和 Info.plist，保证三处一致
sed -i '' "s/let APP_VERSION = \".*\"/let APP_VERSION = \"$VERSION\"/" Sources/XiaomaomiNative/Model.swift
grep -q "APP_VERSION = \"$VERSION\"" Sources/XiaomaomiNative/Model.swift

APP="dist/小猫咪.app"
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns Resources/AppIcon.png "$APP/Contents/Resources/"

# 内核与规则集：从 Mac App 版已发布包里取 cores（不把二进制塞进仓库）
curl -fL --retry 3 -o /tmp/app.zip \
  "https://github.com/wuyaohu806/xiaomaomi-mac/releases/download/mac-v1.07/xiaomaomi-mac-app-v1.07.zip"
mkdir -p /tmp/appx && ditto -x -k /tmp/app.zip /tmp/appx
CORES="$(find /tmp/appx -type d -name cores | head -1)"
[ -n "$CORES" ] || { echo "没找到 cores"; exit 1; }
cp -R "$CORES" "$APP/Contents/Resources/cores"

# 双架构编译后合并，Intel 和 Apple 芯片都能直接打开
for ARCH in x86_64 arm64; do
  swiftc -O -num-threads "$(sysctl -n hw.ncpu)" -swift-version 5 -parse-as-library \
    -module-name XiaomaomiNative -suppress-warnings \
    -o "/tmp/xiaomaomi-$ARCH" Sources/XiaomaomiNative/*.swift \
    -framework SwiftUI -framework AppKit -framework ServiceManagement -target "$ARCH-apple-macosx13.0"
done
lipo -create /tmp/xiaomaomi-x86_64 /tmp/xiaomaomi-arm64 -output "$APP/Contents/MacOS/小猫咪"
chmod +x "$APP/Contents/MacOS/小猫咪"
lipo -info "$APP/Contents/MacOS/小猫咪"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>小猫咪</string>
<key>CFBundleDisplayName</key><string>小猫咪</string>
<key>CFBundleIdentifier</key><string>com.wuyaohu.xiaomaomi</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleExecutable</key><string>小猫咪</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
<key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
<key>CFBundleLocalizations</key><array><string>zh-Hans</string><string>zh_CN</string></array>
</dict></plist>
PLIST

codesign --force --deep --sign - "$APP"
"$APP/Contents/MacOS/小猫咪" --check
# 包里不带源码启动器，证明打开不编译；不带任何配置/订阅
test ! -d "$APP/Contents/Resources/Sources"
if find "$APP" -name '*.yaml' -o -name '*.yml' | grep -q .; then echo "包里有配置文件，停"; exit 1; fi
ditto -c -k --keepParent "$APP" "dist/xiaomaomi-mac-native-v$VERSION.zip"
shasum -a 256 "dist/xiaomaomi-mac-native-v$VERSION.zip"
ls -lh dist/
