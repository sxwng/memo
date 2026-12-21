#!/bin/zsh
# Builds Memo.app. Usage: ./build.sh [--install]
#   --install  also copies it to /Applications and opens it.
# To test it, use ./test.sh.
set -euo pipefail
cd "$(dirname "$0")"

# The editor page. Resources/web is its built copy, so building the app again doesn't need Node.
if command -v npm >/dev/null; then
  [[ -d web/node_modules ]] || (cd web && npm ci --silent)
  (cd web && npm run -s build)
fi

# The macOS 27 SDK's SwiftUI needs Xcode's macro plugins; the 26.5 SDK builds with Command Line Tools alone.
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
[[ -d $SDK ]] || SDK=$(xcrun --show-sdk-path)
export SDKROOT=$SDK
swift build -c release

APP=build/Memo.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Memo "$APP/Contents/MacOS/Memo"
# The connector the Claude Mac app starts to read notes (Settings → Claude).
cp .build/release/MemoConnector "$APP/Contents/MacOS/memo-connector"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/web Resources/kernels "$APP/Contents/Resources/"

if [[ ! -f Resources/AppIcon.icns ]]; then
  ICONSET=build/AppIcon.iconset
  rm -rf "$ICONSET" && mkdir -p "$ICONSET"
  swift tools/make_icon.swift build/icon_1024.png
  for s in 16 32 128 256 512; do
    sips -z $s $s build/icon_1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s * 2)) $((s * 2)) build/icon_1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
fi
# The same icon with its dark version, which macOS shows when icons are set to Dark (System Settings → Appearance).
if [[ ! -f Resources/Assets.car ]]; then
  swift tools/make_icon.swift build/icon_light.png
  swift tools/make_icon.swift build/icon_dark.png dark
  clang -fobjc-arc -framework AppKit tools/make_catalog.m -o build/make_catalog
  build/make_catalog Resources/Assets.car build/icon_light.png build/icon_dark.png
fi
cp Resources/AppIcon.icns Resources/Assets.car "$APP/Contents/Resources/"

# To keep macOS's permission to use Documents across rebuilds, put the name of a code signing certificate from your
# keychain in a file called .signing-identity (it isn't committed). Without one, Memo is signed ad hoc.
IDENTITY=
if [[ -f .signing-identity ]]; then
  IDENTITY=$(security find-certificate -c "$(<.signing-identity)" -Z 2>/dev/null | awk '/SHA-1/ {print $3; exit}')
fi
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" Resources/Info.plist)
codesign --force --sign "${IDENTITY:--}" --identifier "$BUNDLE_ID.connector" "$APP/Contents/MacOS/memo-connector"
codesign --force --sign "${IDENTITY:--}" --identifier "$BUNDLE_ID" "$APP"
echo "Built $APP"

case ${1:-} in
  --install)
    osascript -e 'if application id "'$BUNDLE_ID'" is running then tell application id "'$BUNDLE_ID'" to quit' 2>/dev/null || true
    for _ in {1..20}; do pgrep -f /Applications/Memo.app/Contents/MacOS/Memo >/dev/null || break; sleep 0.25; done
    rm -rf /Applications/Memo.app
    ditto "$APP" /Applications/Memo.app
    open /Applications/Memo.app
    echo "Installed to /Applications/Memo.app"
    ;;
esac
