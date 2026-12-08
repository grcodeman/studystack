#!/bin/zsh
# Builds Study Stack, installs it to ~/Applications and opens it.
set -euo pipefail
cd "${0:A:h}"

support="$HOME/Library/Application Support/StudyStack"
app="build/Study Stack.app"
installed="$HOME/Applications/Study Stack.app"

[[ -x "$support/venv/bin/python" ]] || uv venv --python 3.12 "$support/venv"
uv pip install --quiet --python "$support/venv/bin/python" -r requirements.txt
"$support/venv/bin/python" solve.py --check

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc -O -parse-as-library -swift-version 5 -target arm64-apple-macos26.0 \
  StudyStack.swift -o "$app/Contents/MacOS/StudyStack"
cp solve.py "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.studystack</string>
  <key>CFBundleName</key><string>Study Stack</string>
  <key>CFBundleExecutable</key><string>StudyStack</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
  <key>NSDocumentsFolderUsageDescription</key><string>The capture toolbar saves snapshots here. Study Stack picks up the one you just took.</string>
  <key>NSDesktopFolderUsageDescription</key><string>The capture toolbar saves snapshots here. Study Stack picks up the one you just took.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>The capture toolbar saves snapshots here. Study Stack picks up the one you just took.</string>
</dict></plist>
PLIST

# A real identity keeps the Screen Recording permission across rebuilds; ad-hoc signing loses it.
identity=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
codesign --force --sign "${identity:--}" "$app"

pkill -x StudyStack || true
mkdir -p "$HOME/Applications"
rm -rf "$installed"
cp -R "$app" "$installed"
open "$installed"
echo "Study Stack is in your menu bar."
