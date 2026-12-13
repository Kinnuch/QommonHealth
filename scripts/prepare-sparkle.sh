#!/bin/bash
# Run from the repository before xcodebuild. Only the Mac target needs Sparkle.
set -euo pipefail
cd "$(dirname "$0")/.."
source_plist=${1:?Supply the macOS Info.plist template}
version=2.10.1
checksum=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
mkdir -p build
archive="build/Sparkle-$version.tar.xz"
if ! echo "$checksum  $archive" | shasum -a 256 -c --status 2>/dev/null; then
    curl --fail --location --retry 3 --max-time 180 --output "$archive" \
        "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz"
fi
echo "$checksum  $archive" | shasum -a 256 -c
# Extract from the checked archive on each build. Do not trust a cached framework.
work=$(mktemp -d "$PWD/build/sparkle.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
tar -xJf "$archive" -C "$work" ./Sparkle.framework ./LICENSE
xcrun lipo "$work/Sparkle.framework/Sparkle" -verify_arch arm64 x86_64
if [ -e build/Sparkle.framework ]; then mv build/Sparkle.framework "$work/old.framework"; fi
mv "$work/Sparkle.framework" build/Sparkle.framework
cp "$work/LICENSE" build/Sparkle-LICENSE.txt

python3 - "$source_plist" <<'PYTHON'
import base64
import plistlib
import sys
from pathlib import Path

info = plistlib.loads(Path(sys.argv[1]).read_bytes())
public_key = Path("updates/ed25519.pub").read_text().strip()
if len(base64.b64decode(public_key, validate=True)) != 32:
    sys.exit("Expected a 32-byte Ed25519 update public key")
info.update(
    SUFeedURL="https://raw.githubusercontent.com/Kinnuch/QommonHealth/main/updates/appcast.xml",
    SUPublicEDKey=public_key,
    SUEnableAutomaticChecks=True,
    SUScheduledCheckInterval=3600,
    SUAllowsAutomaticUpdates=False,
    SUAutomaticallyUpdate=False,
    SUEnableInstallerLauncherService=True,
    SUEnableDownloaderService=True,
    SUVerifyUpdateBeforeExtraction=True,
    SURequireSignedFeed=True,
    SUSendProfileInfo=False,
)
Path("build/MacUpdateInfo.plist").write_bytes(plistlib.dumps(info))
PYTHON
plutil -lint build/MacUpdateInfo.plist
