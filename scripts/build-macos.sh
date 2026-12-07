#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/module-cache"
python3 scripts/package-source.py --verify-vendor-only
mkdir -p "$CLANG_MODULE_CACHE_PATH" dist evidence
swift build --disable-automatic-resolution --skip-update --disable-sandbox --build-system native --cache-path .build/cache --config-path .build/config --security-path .build/security -c release --arch arm64 --scratch-path .build -debug-info-format none
APP="$PWD/dist/ModelShelf.app"
# A fresh bundle each time: files of older builds must not linger.
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources/ThirdParty"
cp Vendor/libsmb2/COPYING "$APP/Contents/Resources/ThirdParty/libsmb2-COPYING.txt"
cp Vendor/libsmb2/LICENCE-LGPL-2.1.txt "$APP/Contents/Resources/ThirdParty/LICENCE-LGPL-2.1.txt"
cp LICENSES.md "$APP/Contents/Resources/ThirdParty/THIRD_PARTY_NOTICES.md"
cp Vendor/libsmb2/SOURCE_LOCK.json "$APP/Contents/Resources/ThirdParty/libsmb2-SOURCE_LOCK.json"
cp .build/arm64-apple-macosx/release/ModelShelf "$APP/Contents/MacOS/ModelShelf"
# The `modelshelf` command for the command line and AI tools. Not in MacOS/:
# on a case-insensitive volume it would be the same file as ModelShelf.
cp .build/arm64-apple-macosx/release/ModelShelfCLI "$APP/Contents/Helpers/modelshelf"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# The Claude Code plugin, as a local marketplace inside the app, so it can be
# installed without access to the repository and matches this version.
PLUGIN_HOME="$APP/Contents/Resources/ClaudeCode"
mkdir -p "$PLUGIN_HOME/.claude-plugin"
ditto integrations/claude-code "$PLUGIN_HOME/modelshelf"
sed 's#"./integrations/claude-code"#"./modelshelf"#' .claude-plugin/marketplace.json > "$PLUGIN_HOME/.claude-plugin/marketplace.json"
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
<key>CFBundleShortVersionString</key><string>0.11.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
# The helper first: signing the bundle does not sign Contents/Helpers.
codesign --force --sign - --identifier local.modelshelf.cli "$APP/Contents/Helpers/modelshelf"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
codesign --verify --strict "$APP/Contents/Helpers/modelshelf"
STAGING="$(mktemp -d "$PWD/.build/package-XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
ditto "$APP" "$STAGING/ModelShelf.app"
cp docs/INSTALL.txt "$STAGING/INSTALL.txt"
# No extended attributes: macOS adds its own to files made here, and users need none.
ditto -c -k --norsrc --noextattr --noacl "$STAGING" dist/ModelShelf-0.11.0-arm64.zip
shasum -a 256 dist/ModelShelf-0.11.0-arm64.zip > dist/SHA256SUMS.txt
