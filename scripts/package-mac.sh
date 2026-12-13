#!/bin/bash
set -euo pipefail

source_app="${1:?Supply the path to the Release Mac Catalyst app}"
output="${2:?Supply an output directory}"
work=$(mktemp -d)
mountpoint="$work/volume"
cleanup() {
    if mount | grep -Fq " on $mountpoint "; then hdiutil detach "$mountpoint"; fi
    rm -rf "$work"
}
trap cleanup EXIT

app="$work/stage/QommonHealth.app"
mkdir -p "$work/stage" "$mountpoint" "$output"
ditto "$source_app" "$app"
ln -s /Applications "$work/stage/Applications"
plist="$app/Contents/Info.plist"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")
minimum=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$plist")
echo "QommonHealth $version requires macOS $minimum"
binary="$app/Contents/MacOS/QommonHealth"
xcrun lipo "$binary" -verify_arch arm64 x86_64
test "$minimum" = 12.0
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = io.github.kinnuch.QommonHealth
test -f "$app/Contents/Resources/AppIcon.icns"
test -x "$app/Contents/Frameworks/Sparkle.framework/Sparkle"
for arch in arm64 x86_64; do
    for file in "$binary" "$app/Contents/Frameworks/Sparkle.framework/Sparkle"; do
        details=$(xcrun vtool -arch "$arch" -show-build "$file")
        echo "$details"
        grep -Eq 'platform[[:space:]]+MACOS' <<< "$details"
        minos=$(awk '$1 == "minos" {print $2}' <<< "$details")
        python3 -c 'import sys; assert tuple(map(int,sys.argv[1].split(".")))[:2] <= (12, 2)' "$minos"
    done
    echo "Confirmed Monterey deployment target for $arch"
done
codesign --verify --deep --strict --verbose=2 "$app"
codesign -d --entitlements - --xml "$app" > "$work/entitlements.plist"
plutil -p "$work/entitlements.plist"
for key in com.apple.security.app-sandbox com.apple.security.files.user-selected.read-write; do
    test "$(/usr/libexec/PlistBuddy -c "Print :$key" "$work/entitlements.plist")" = true
done

image="QommonHealth-$version-macOS-Monterey-universal.dmg"
hdiutil create -fs HFS+ -volname QommonHealth -srcfolder "$work/stage" -format UDZO "$output/$image"
hdiutil verify "$output/$image"
hdiutil attach -readonly -nobrowse -mountpoint "$mountpoint" "$output/$image"
test "$(readlink "$mountpoint/Applications")" = /Applications
ditto "$mountpoint/QommonHealth.app" "$work/QommonHealth.app"
hdiutil detach "$mountpoint"
codesign --verify --deep --strict --verbose=2 "$work/QommonHealth.app"

# Launch the copy a user gets when dragging the app out of the DMG.
open -n "$work/QommonHealth.app"
sleep 10
swift - <<'SWIFT'
import AppKit
let candidates = NSWorkspace.shared.runningApplications.filter {
    $0.bundleURL?.lastPathComponent == "QommonHealth.app" && $0.isFinishedLaunching
}
guard let app = candidates.first else { fatalError("QommonHealth failed to launch") }
let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
let visible = windows.contains {
    ($0[kCGWindowOwnerPID as String] as? Int32) == app.processIdentifier &&
    ($0[kCGWindowLayer as String] as? Int) == 0
}
guard visible else { fatalError("QommonHealth opened without a visible window") }
print("Verified Mac application launch and window on macOS", ProcessInfo.processInfo.operatingSystemVersionString)
app.terminate()
SWIFT
(cd "$output" && shasum -a 256 "$image" > "$image.sha256")
