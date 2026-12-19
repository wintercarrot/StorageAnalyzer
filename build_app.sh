#!/bin/zsh
# Builds a release binary and wraps it into StorageAnalyzer.app
set -e
cd "$(dirname "$0")"
ARCHS=(--arch arm64 --arch x86_64)
swift build -c release $ARCHS
BIN="$(swift build -c release $ARCHS --show-bin-path)"
APP=StorageAnalyzer.app
rm -rf $APP
mkdir -p $APP/Contents/MacOS
cp "$BIN/StorageAnalyzer" $APP/Contents/MacOS/
cat > $APP/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Storage Analyzer</string>
  <key>CFBundleIdentifier</key><string>local.storageanalyzer</string>
  <key>CFBundleExecutable</key><string>StorageAnalyzer</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force -s - $APP
rm -f StorageAnalyzer.zip
ditto -c -k --keepParent $APP StorageAnalyzer.zip
echo "Built $PWD/$APP and StorageAnalyzer.zip"
