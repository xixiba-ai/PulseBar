#!/bin/zsh
set -euo pipefail
TASK_ROOT="${0:A:h}"
TASK_STAGE="$(mktemp -d "${TMPDIR:-/tmp}/pulsebar-sync-tests.XXXXXX")"
trap 'rm -rf "$TASK_STAGE"' EXIT
mkdir -p "$TASK_ROOT/build/ModuleCache"
xcrun swiftc -swift-version 5 -module-cache-path "$TASK_ROOT/build/ModuleCache" \
  "$TASK_ROOT/Sources/Configuration.swift" "$TASK_ROOT/Sources/FolderSync.swift" \
  "$TASK_ROOT/Sources/Localization.swift" "$TASK_ROOT/Sources/LocalizationCore.swift" \
  "$TASK_ROOT/Sources/LocalizationUI.swift" "$TASK_ROOT/Sources/LocalizationMonitoring.swift" \
  "$TASK_ROOT/Sources/AnomalyPreferences.swift" "$TASK_ROOT/Sources/LocalizationEvents.swift" \
  "$TASK_ROOT/Sources/LocalizationProcesses.swift" \
  "$TASK_ROOT/Tests/FolderSync/main.swift" -framework AppKit -o "$TASK_STAGE/check"
"$TASK_STAGE/check"
