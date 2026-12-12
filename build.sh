#!/bin/zsh
# Build Rynamic.app (release) ke ./build/Rynamic.app
set -e
cd "$(dirname "$0")"
swift build -c release --product Rynamic
swift build -c release --product MediaRemoteAdapter
APP=build/Rynamic.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp .build/release/Rynamic "$APP/Contents/MacOS/Rynamic"
# Now playing: dylib + script perl (lihat Vendor/MediaRemoteAdapter, BSD-3).
mkdir -p "$APP/Contents/Frameworks"
cp .build/release/libMediaRemoteAdapter.dylib "$APP/Contents/Frameworks/"
cp Resources/mediaremote-run.pl "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.rynamic.app</string>
  <key>CFBundleName</key><string>Rynamic</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>Rynamic</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Rynamic shows your upcoming events in the island.</string>
  <key>NSCameraUsageDescription</key><string>Rynamic shows a camera mirror in the island.</string>
</dict></plist>
PLIST
# Tanda tangan: pakai sertifikat lokal kalau ada (identitas stabil -> izin Full Disk
# Access tidak hilang tiap build). Kalau tidak ada (mis. kontributor lain), pakai ad-hoc.
SIGN_IDENTITY="${SIGN_IDENTITY:-Rynamic Local Signing}"
if security find-certificate -c "$SIGN_IDENTITY" >/dev/null 2>&1; then
  codesign --force --sign "$SIGN_IDENTITY" "$APP/Contents/Frameworks/libMediaRemoteAdapter.dylib"
  codesign --force --sign "$SIGN_IDENTITY" "$APP"
  echo "Signed with: $SIGN_IDENTITY"
else
  codesign --force --sign - "$APP/Contents/Frameworks/libMediaRemoteAdapter.dylib"
  codesign --force --sign - "$APP"
  echo "Signed ad-hoc (sertifikat '$SIGN_IDENTITY' not found)"
fi
echo "OK -> $APP"

# ./build.sh install -> salin ke /Applications dan jalankan ulang
if [[ "$1" == "install" ]]; then
  pkill -x Rynamic || true
  rm -rf /Applications/Rynamic.app
  ditto "$APP" /Applications/Rynamic.app
  open /Applications/Rynamic.app
  echo "Installed -> /Applications/Rynamic.app"
fi
