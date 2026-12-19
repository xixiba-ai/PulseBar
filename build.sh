#!/bin/zsh
set -euo pipefail
TASK_CHANNEL="${PULSEBAR_CHANNEL:-development}"
case "$TASK_CHANNEL" in
  development) TASK_NUMBER=12 ;;
  stable) TASK_NUMBER=13 ;;
  *) print -u2 "PULSEBAR_CHANNEL must be development or stable"; exit 1 ;;
esac
TASK_ROOT="${0:A:h}"
TASK_BUILD="${PULSEBAR_BUILD_DIR:-$TASK_ROOT/build-v2}"
TASK_STAGE="$(mktemp -d "${TMPDIR:-/tmp}/pulsebar-build.XXXXXX")"
trap 'rm -rf "$TASK_STAGE"' EXIT
TASK_APP="$TASK_STAGE/PulseBar.app"
mkdir -p "$TASK_BUILD" "$TASK_APP/Contents/MacOS" "$TASK_APP/Contents/Resources"
"$TASK_ROOT/build-icons.sh" "$TASK_APP/Contents/Resources/AppIcon.icns"
SDK_PATH="$(xcrun --show-sdk-path)"
xcrun clang -O2 -isysroot "$SDK_PATH" -mmacosx-version-min=13.0 -c "$TASK_ROOT/Sources/Bridge.c" -o "$TASK_BUILD/Bridge.o"
xcrun clang -O2 -isysroot "$SDK_PATH" -mmacosx-version-min=13.0 -c "$TASK_ROOT/Sources/HardwareBridge.c" -o "$TASK_BUILD/HardwareBridge.o"
xcrun swiftc -swift-version 5 -O -module-cache-path "$TASK_BUILD/ModuleCache" -sdk "$SDK_PATH" -target arm64-apple-macosx13.0 -import-objc-header "$TASK_ROOT/Sources/Bridge.h" "$TASK_ROOT"/Sources/*.swift "$TASK_BUILD/Bridge.o" "$TASK_BUILD/HardwareBridge.o" -framework AppKit -framework SwiftUI -framework IOKit -framework ServiceManagement -o "$TASK_APP/Contents/MacOS/PulseBar"
cat > "$TASK_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>PulseBar</string>
<key>CFBundleIdentifier</key><string>local.pulsebar.monitor</string>
<key>CFBundleName</key><string>PulseBar</string>
<key>CFBundleDisplayName</key><string>PulseBar</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.3.0</string>
<key>CFBundleVersion</key><string>12</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hans</string></array>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
plutil -replace CFBundleVersion -string "$TASK_NUMBER" "$TASK_APP/Contents/Info.plist"
plutil -insert PulseBarChannel -string "$TASK_CHANNEL" "$TASK_APP/Contents/Info.plist"
if [[ "${PULSEBAR_WIDGETS:-1}" == 1 && "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ]]; then
  PULSEBAR_CHANNEL="$TASK_CHANNEL" "$TASK_ROOT/build-widgets.sh" "$TASK_APP/Contents/PlugIns/PulseBarWidgets.appex"
fi
xattr -cr "$TASK_APP"
codesign --force --sign "${PULSEBAR_SIGNING_IDENTITY:--}" "$TASK_APP"
codesign --verify --deep --strict "$TASK_APP"
ditto -c -k --norsrc --keepParent "$TASK_APP" "$TASK_BUILD/PulseBar.zip"
if [[ -e "$TASK_BUILD/PulseBar.app" ]]; then rm -rf "$TASK_BUILD/PulseBar.app"; fi
ditto --norsrc "$TASK_APP" "$TASK_BUILD/PulseBar.app"
print "Built: $TASK_BUILD/PulseBar.app"
print "Packaged: $TASK_BUILD/PulseBar.zip"
