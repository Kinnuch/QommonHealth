#!/bin/bash
# Last Run Script phase of the macOS application target, before Xcode signs the host.
set -euo pipefail
src="$SRCROOT/build"
dest="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
framework="$dest/Sparkle.framework"
mkdir -p "$dest" "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
ditto "$src/Sparkle.framework" "$framework"
cp "$src/Sparkle-LICENSE.txt" "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/"
identity="${EXPANDED_CODE_SIGN_IDENTITY:--}"
helpers="$framework/Versions/B"
for service in Installer Downloader; do
    codesign --force --sign "$identity" --options runtime --preserve-metadata=entitlements \
        "$helpers/XPCServices/$service.xpc"
done
codesign --force --sign "$identity" --options runtime "$helpers/Autoupdate"
codesign --force --sign "$identity" --options runtime "$helpers/Updater.app"
codesign --force --sign "$identity" "$framework"
codesign --verify --deep --strict --verbose=2 "$framework"
