#!/bin/zsh
# Builds Do-Re-Mi.app into the repo's build folder. Needs Xcode.
set -euo pipefail
cd "${0:A:h}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swift build -c release --product DoReMi

# Put it together in a temporary folder, because iCloud can add hidden labels that break signing.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app="$work/Do-Re-Mi.app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/DoReMi" "$app/Contents/MacOS/DoReMi"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleName</key><string>Do-Re-Mi</string>
    <key>CFBundleIdentifier</key><string>singing-project.do-re-mi</string>
    <key>CFBundleExecutable</key><string>DoReMi</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSMicrophoneUsageDescription</key><string>Do-Re-Mi listens to you sing and shows your note on the sheet music. Your voice isn't recorded.</string>
</dict></plist>
PLIST
xattr -cr "$app"
codesign --force --sign - "$app"

mkdir -p ../build
rm -rf ../build/Do-Re-Mi.app
ditto "$app" ../build/Do-Re-Mi.app
echo "Built build/Do-Re-Mi.app"
