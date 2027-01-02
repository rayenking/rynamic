#!/bin/zsh
# Build Rynamic.app (release) ke ./build/Rynamic.app
# VERSION=1.2.3 BUILD=45 -> nomor versi; UNIVERSAL=1 -> Apple Silicon + Intel (dipakai saat rilis)
set -e
cd "$(dirname "$0")"
# Hanya build dengan nomor versi yang mengecek update sendiri (lihat Updater.swift).
RELEASE=false; [[ -n "$VERSION" ]] && RELEASE=true
VERSION="${VERSION:-0.1.0}"
BUILD="${BUILD:-1}"
FLAGS=(-c release)
[[ -n "$UNIVERSAL" ]] && FLAGS+=(--arch arm64 --arch x86_64)
swift build "${FLAGS[@]}" --product Rynamic
swift build "${FLAGS[@]}" --product MediaRemoteAdapter
BIN="$(swift build "${FLAGS[@]}" --show-bin-path)"
APP=build/Rynamic.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp "$BIN/Rynamic" "$APP/Contents/MacOS/Rynamic"
# Now playing: dylib + script perl (lihat Vendor/MediaRemoteAdapter, BSD-3).
mkdir -p "$APP/Contents/Frameworks"
cp "$BIN/libMediaRemoteAdapter.dylib" "$APP/Contents/Frameworks/"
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
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>RynamicRelease</key><$RELEASE/>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Rynamic shows your upcoming events in the island.</string>
  <key>NSCameraUsageDescription</key><string>Rynamic shows a camera mirror in the island.</string>
  <key>NSLocalNetworkUsageDescription</key><string>Rynamic finds your other computers and sends files straight to them.</string>
  <key>NSBonjourServices</key><array><string>_rynlink._tcp</string></array>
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
