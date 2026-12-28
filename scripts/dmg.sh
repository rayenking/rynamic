#!/bin/zsh
# Packs a built Rynamic.app into a disk image: ./scripts/dmg.sh build/Rynamic.app Rynamic.dmg
# assets/dmg/window-layout is the .DS_Store Finder wrote for the window (icon positions and
# background). It only works with the volume name and file names used here.
set -e
app="${1:?usage: dmg.sh <Rynamic.app> <out.dmg>}"
out="${2:?usage: dmg.sh <Rynamic.app> <out.dmg>}"
assets="$(cd "$(dirname "$0")/.." && pwd)/assets/dmg"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/Rynamic.app"
ln -s /Applications "$stage/Applications"
mkdir "$stage/.background"
cp "$assets/background.png" "$stage/.background/background.png"
cp "$assets/window-layout" "$stage/.DS_Store"
# hdiutil sometimes fails with "Resource busy" on CI, so try again.
for i in 1 2 3; do
  hdiutil create -quiet -volname Rynamic -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$out" && break
  [[ $i == 3 ]] && { echo "Could not create $out" >&2; exit 1; }
  sleep 5
done
hdiutil verify -quiet "$out"
echo "OK -> $out"
