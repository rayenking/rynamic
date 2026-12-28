#!/bin/zsh
# Tries the in-app update on this Mac: ./scripts/test-update.sh build/Rynamic.app
# For CI and throwaway accounts: it replaces /Applications/Rynamic.app and quits Rynamic.
# The build has to be older than the newest release (CI builds are 0.0.0).
set -e
app="${1:?usage: test-update.sh <Rynamic.app>}"
[[ -n "$CI" || "$2" == --replace ]] || { echo "This replaces /Applications/Rynamic.app. Add --replace if that is fine." >&2; exit 1; }
app="$(cd "$app" && pwd)"
work="$(mktemp -d)"
installed=/Applications/Rynamic.app
log=~/Library/Logs/Rynamic.log
rm -f "$log"
trap 'pkill -x Rynamic || true; rm -rf "$work"' EXIT

version() { /usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$1/Contents/Info.plist" }
fail() { echo "FAILED: $1" >&2; tail -40 "$log" >&2 || true; exit 1 }
running() { pgrep -f "^$installed/Contents/MacOS/Rynamic" > /dev/null }
until_true() { local end=$((SECONDS + $1)); shift; until eval "$1"; do (( SECONDS < end )) || return 1; sleep 0.5; done }
tell() {
  osascript -l JavaScript -e 'ObjC.import("Foundation"); $.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately("dev.rynamic.demo", "'"$1"'", $(), true)' > /dev/null
}
refuses() { ! "$app/Contents/MacOS/Rynamic" --verify-update "$1" "$2" > /dev/null || fail "$3 was accepted" }

echo "== What counts as an update"
curl -fsSL -o "$work/release.zip" https://github.com/rayenking/rynamic/releases/latest/download/Rynamic.zip
ditto -x -k "$work/release.zip" "$work/release"
release="$work/release/Rynamic.app"
newest="$(version "$release")"
"$app/Contents/MacOS/Rynamic" --verify-update "$release" "$newest" || fail "the newest release was refused"
refuses "$release" 9.9.9 "a release with another version number"
refuses "$app" "$(version "$app")" "a build without the release certificate"
ditto "$release" "$work/changed.app"
echo "# changed" >> "$work/changed.app/Contents/Resources/mediaremote-run.pl"
refuses "$work/changed.app" "$newest" "a changed release"
ditto "$release" "$work/resigned.app"
codesign --force --deep --sign - "$work/resigned.app" 2> /dev/null
refuses "$work/resigned.app" "$newest" "a release signed again by someone else"
echo "OK, only the untouched $newest is accepted"

echo "== An update that doesn't start"
pkill -x Rynamic || true
rm -rf "$installed"
mkdir "$work/old"
ditto "$app" "$work/old/Rynamic.app"
ditto "$app" "$installed"
cp /usr/bin/false "$installed/Contents/MacOS/Rynamic"
/usr/libexec/PlistBuddy -c "Set CFBundleShortVersionString 9.9.9" "$installed/Contents/Info.plist"
codesign --force --sign - "$installed" 2> /dev/null
defaults write dev.rynamic.app updatePending 9.9.9
sleep 1 & gone=$!; wait $gone
"$work/old/Rynamic.app/Contents/MacOS/Rynamic" --finish-update $gone "$installed" "$work/old/Rynamic.app" "$work/old" || true
[[ "$(version "$installed")" == "$(version "$app")" ]] || fail "the old version was not put back"
until_true 20 running || fail "the old version was not opened again"
[[ ! -e "$work/old" ]] || fail "the folder of the update was left behind"
echo "OK, $(version "$installed") is back and open"

echo "== A folder this account can't change"
pkill -x Rynamic || true
mkdir "$work/locked"
ditto "$app" "$work/locked/Rynamic.app"
chmod 555 "$work/locked"
open -n "$work/locked/Rynamic.app" --args --demo
sleep 4
tell update:check
until_true 30 '[[ "$(grep -c "update: $newest is out" "$log")" == 1 ]]' || fail "the newest release was not found"
tell update:install
until_true 10 'grep -q "update: Your account can.t change" "$log"' || fail "it didn't say that the folder is locked"
chmod 755 "$work/locked"
[[ "$(version "$work/locked/Rynamic.app")" == "$(version "$app")" ]] || fail "the app was changed"
echo "OK, it says so and leaves the app alone"

echo "== An update from $(version "$app") to $newest"
pkill -x Rynamic || true
until_true 10 '! running'
open -n "$installed" --args --demo
until_true 20 running || fail "Rynamic didn't open"
sleep 4
tell update:check
until_true 30 '[[ "$(grep -c "update: $newest is out" "$log")" == 2 ]]' || fail "the newest release was not found"
source "$SHOTS"
tell timer:600
tell update:install
until_true 60 'grep -q "update: ready, waiting" "$log"' || fail "it didn't wait for the timer"
[[ "$(version "$installed")" == "$(version "$app")" ]] || fail "it didn't wait for the timer"
tell stoptimer
tell update:install
until_true 90 '[[ "$(version "$installed")" == "$newest" ]]' || fail "the update was not installed"
until_true 40 'grep -q "update: the new version runs" "$log"' || fail "the new version didn't stay open"
running || fail "the new version is not running"
codesign --verify --deep --strict "$installed" || fail "the installed app is damaged"
grep "update:" "$log"
echo "OK, $newest is installed and open"
