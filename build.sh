#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
python3 -B scripts/check_release.py
python3 -B tests/serial.py --release
stage=$(mktemp -d)
trap 'rm -r "$stage"' EXIT
bundle="$stage/Nixia.app/Contents"
res="$bundle/Resources"
mkdir -p "$bundle/MacOS" "$res/scripts" "$res/assets/expressions" "$res/assets/sounds"
cp DragonPet "$bundle/MacOS/Nixia"
cp agent-host.mjs tool-traces.mjs host-tools.mjs ask.mjs brain.mjs bridge.mjs catalog.mjs connections.mjs deepseek.mjs ds-usage.mjs dsh.mjs monitor.mjs session-scan.mjs quota.mjs share.mjs text.mjs cache-file.mjs poses.png night.png RELEASE "$res/"
cp scripts/telemetry.mjs "$res/scripts/"
cp assets/expressions/expression-*.png "$res/assets/expressions/"
cp assets/sounds/{combo_chime,dragon_poke}.wav "$res/assets/sounds/"
cp licenses/codex-dragon-pet-MIT.txt "$res/"
cp launcher/icon.swift "$stage/"
(cd "$stage" && swift icon.swift && iconutil -c icns Nixia.iconset -o "$res/Nixia.icns")
python3 -B - "$bundle" <<'PY'
from pathlib import Path
import sys,plistlib
v=lambda n:Path(n).read_text().strip()
info=dict(CFBundleName='Nixia',CFBundleDisplayName='Nixia',CFBundleExecutable='Nixia',
          CFBundleIdentifier='org.nixia.harness.public',CFBundlePackageType='APPL',
          CFBundleIconFile='Nixia.icns',CFBundleShortVersionString=v('VERSION'),
          CFBundleVersion=v('BUILD'),NixiaRelease=v('RELEASE'),NSHighResolutionCapable=True,
          LSMinimumSystemVersion='15.0',NSAppTransportSecurity=dict(NSAllowsLocalNetworking=True))
(Path(sys.argv[1])/'Info.plist').write_bytes(plistlib.dumps(info))
PY
codesign --force --sign - "$stage/Nixia.app"
codesign --verify --deep --strict "$stage/Nixia.app"
mkdir -p dist
incoming=$(mktemp -d dist/.nixia.XXXXXX)
previous="dist/Nixia-previous-$(date +%s)-$$.app"
installing=0
cleanup() {
    trap '' HUP INT TERM
    if [ "$installing" = 1 ]; then
        # A missing incoming bundle means the final rename already completed.
        if [ ! -e "$incoming/Nixia.app" ] && [ -e dist/Nixia.app ]; then
            mv dist/Nixia.app "$incoming/Nixia.app"
        fi
        if [ -e "$previous" ] && [ ! -e dist/Nixia.app ]; then
            mv "$previous" dist/Nixia.app
        fi
    fi
    rm -r "$stage" "$incoming"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
ditto "$stage/Nixia.app" "$incoming/Nixia.app"
codesign --verify --deep --strict "$incoming/Nixia.app"
installing=1
if [ -e dist/Nixia.app ]; then
    mv dist/Nixia.app "$previous"
fi
mv "$incoming/Nixia.app" dist/Nixia.app
codesign --verify --deep --strict dist/Nixia.app
installing=0
echo "Built dist/Nixia.app"
