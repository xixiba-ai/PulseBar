#!/bin/zsh
set -euo pipefail
TASK_ROOT="${0:A:h}"
TASK_BUILD="${PULSEBAR_WIDGET_BUILD_DIR:-$TASK_ROOT/build/Widgets}"
TASK_DEST="${1:-$TASK_BUILD/PulseBarWidgets.appex}"
TASK_XCODE="${PULSEBAR_XCODE_DIR:-${DEVELOPER_DIR:-$(xcode-select -p)}}"
if [[ "$TASK_XCODE" == *.app ]]; then TASK_XCODE="$TASK_XCODE/Contents/Developer"; fi
if [[ "$TASK_XCODE" == */CommandLineTools && -d /Applications/Xcode.app/Contents/Developer ]]; then
  TASK_XCODE=/Applications/Xcode.app/Contents/Developer
fi
export DEVELOPER_DIR="$TASK_XCODE"
TASK_SDK="$(xcrun --sdk macosx --show-sdk-path)"
if [[ ! -d "$TASK_SDK/System/Library/Frameworks/WidgetKit.framework/Modules/WidgetKit.swiftmodule" ]]; then
  print -u2 "The selected macOS SDK has no WidgetKit module. Set PULSEBAR_XCODE_DIR to an Xcode installation, or build the main app with PULSEBAR_WIDGETS=0."
  exit 1
fi
mkdir -p "$TASK_BUILD/ModuleCache" "$TASK_DEST/Contents/MacOS"
xcrun --sdk macosx swiftc -swift-version 5 -O -parse-as-library -application-extension \
  -module-cache-path "$TASK_BUILD/ModuleCache" -sdk "$TASK_SDK" -target arm64-apple-macosx14.0 \
  "$TASK_ROOT/Widgets/WidgetLocalization.swift" "$TASK_ROOT/Widgets/WidgetMetrics.swift" "$TASK_ROOT/Widgets/PulseBarWidgets.swift" \
  -framework SwiftUI -framework WidgetKit -framework IOKit \
  -o "$TASK_DEST/Contents/MacOS/PulseBarWidgets"
cp "$TASK_ROOT/Widgets/Info.plist" "$TASK_DEST/Contents/Info.plist"
if [[ "${PULSEBAR_CHANNEL:-development}" == stable ]]; then
  plutil -replace CFBundleVersion -string 13 "$TASK_DEST/Contents/Info.plist"
fi
xattr -cr "$TASK_DEST"
codesign --force --sign "${PULSEBAR_SIGNING_IDENTITY:--}" --entitlements "$TASK_ROOT/Widgets/Widgets.entitlements" "$TASK_DEST"
codesign --verify --strict "$TASK_DEST"
plutil -lint "$TASK_DEST/Contents/Info.plist"
print "Built native widgets: $TASK_DEST"
print "Embed under PulseBar.app/Contents/PlugIns, then sign the containing app with the same identity."
print "This script does not install, register, or claim that WidgetKit has loaded the extension."
if [[ "${PULSEBAR_WIDGET_PROBE:-0}" != 0 ]]; then
  TASK_PROBE_APP="$TASK_BUILD/MetricsProbe.app"
  TASK_PROBE="$TASK_PROBE_APP/Contents/MacOS/MetricsProbe"
  mkdir -p "$TASK_PROBE_APP/Contents/MacOS"
  xcrun --sdk macosx swiftc -swift-version 5 -O -parse-as-library \
    -module-cache-path "$TASK_BUILD/ModuleCache" -sdk "$TASK_SDK" -target arm64-apple-macosx14.0 \
    "$TASK_ROOT/Widgets/WidgetLocalization.swift" "$TASK_ROOT/Widgets/WidgetMetrics.swift" "$TASK_ROOT/Widgets/MetricsProbe.swift" \
    -framework IOKit -o "$TASK_PROBE"
  cat > "$TASK_PROBE_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>MetricsProbe</string>
<key>CFBundleIdentifier</key><string>local.pulsebar.monitor.metricsprobe</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
  codesign --force --sign - --entitlements "$TASK_ROOT/Widgets/Widgets.entitlements" "$TASK_PROBE_APP"
  if [[ "$PULSEBAR_WIDGET_PROBE" == build ]]; then
    print "Built sandboxed metrics probe: $TASK_PROBE"
  else
    "$TASK_PROBE"
  fi
fi
