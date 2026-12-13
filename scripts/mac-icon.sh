#!/bin/bash
set -euo pipefail
setpath="$DERIVED_FILE_DIR/AppIcon.iconset"
resources="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
source="$SRCROOT/HealthArchive/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
mkdir -p "$setpath" "$resources"
for points in 16 32 128 256 512; do
    sips -z "$points" "$points" "$source" --out "$setpath/icon_${points}x${points}.png" >/dev/null
    retina=$((points * 2))
    sips -z "$retina" "$retina" "$source" --out "$setpath/icon_${points}x${points}@2x.png" >/dev/null
done
iconutil -c icns "$setpath" -o "$resources/AppIcon.icns"
