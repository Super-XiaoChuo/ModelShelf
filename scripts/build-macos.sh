#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/module-cache"
python3 scripts/package-source.py --verify-vendor-only
mkdir -p "$CLANG_MODULE_CACHE_PATH" dist evidence
swift build --disable-automatic-resolution --skip-update --disable-sandbox --build-system native --cache-path .build/cache --config-path .build/config --security-path .build/security -c release --arch arm64 --scratch-path .build -debug-info-format none
APP="$PWD/dist/ModelShelf.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/ThirdParty"
cp Vendor/libsmb2/COPYING "$APP/Contents/Resources/ThirdParty/libsmb2-COPYING.txt"
cp Vendor/libsmb2/LICENCE-LGPL-2.1.txt "$APP/Contents/Resources/ThirdParty/LICENCE-LGPL-2.1.txt"
cp LICENSES.md "$APP/Contents/Resources/ThirdParty/THIRD_PARTY_NOTICES.md"
cp Vendor/libsmb2/SOURCE_LOCK.json "$APP/Contents/Resources/ThirdParty/libsmb2-SOURCE_LOCK.json"
cp .build/arm64-apple-macosx/release/ModelShelf "$APP/Contents/MacOS/ModelShelf"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>ModelShelf</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>local.modelshelf.app</string>
<key>CFBundleName</key><string>ModelShelf</string>
<key>CFBundleDisplayName</key><string>ModelShelf</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.8.10</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
STAGING="$(mktemp -d "$PWD/.build/package-XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
ditto "$APP" "$STAGING/ModelShelf.app"
cp docs/INSTALL.txt "$STAGING/安装说明.txt"
ditto -c -k --sequesterRsrc "$STAGING" dist/ModelShelf-0.8.10-arm64.zip
shasum -a 256 dist/ModelShelf-0.8.10-arm64.zip > dist/SHA256SUMS.txt
