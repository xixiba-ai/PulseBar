#!/bin/zsh
set -euo pipefail
TASK_ROOT="${0:A:h}"
TASK_DEST="${1:?Provide the destination AppIcon.icns path}"
TASK_STAGE="$(mktemp -d "${TMPDIR:-/tmp}/pulsebar-icons.XXXXXX")"
trap 'rm -rf "$TASK_STAGE"' EXIT
TASK_ICONSET="$TASK_STAGE/AppIcon.iconset"
mkdir -p "$TASK_ICONSET" "${TASK_DEST:h}"
for TASK_SIZE in 16 32 128 256 512; do
  /usr/bin/sips -z "$TASK_SIZE" "$TASK_SIZE" "$TASK_ROOT/Resources/AppIcon.png" --out "$TASK_ICONSET/icon_${TASK_SIZE}x${TASK_SIZE}.png" >/dev/null
  TASK_DOUBLE=$((TASK_SIZE * 2))
  /usr/bin/sips -z "$TASK_DOUBLE" "$TASK_DOUBLE" "$TASK_ROOT/Resources/AppIcon.png" --out "$TASK_ICONSET/icon_${TASK_SIZE}x${TASK_SIZE}@2x.png" >/dev/null
done
/usr/bin/iconutil -c icns "$TASK_ICONSET" -o "$TASK_DEST"
print "Built application icon: $TASK_DEST"
