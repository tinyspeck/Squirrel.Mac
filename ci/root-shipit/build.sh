#!/bin/bash
# build.sh — assembles everything the root ShipIt scenarios need under $WORK:
#   stock-1.0.0/    test app with the Squirrel.framework that ships in Electron
#   patched-1.0.0/  same app with the Squirrel.framework from this fork's release
#   serve/          feed.json plus the 2.0.0 update zip
#   lsprobe         prints what Launch Services reports for the test app
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-/tmp/sqtest}
ELECTRON_VERSION=46.0.0-beta.5
ELECTRON_ZIP=electron-v$ELECTRON_VERSION-darwin-arm64.zip
ELECTRON_BASE=https://github.com/electron/electron/releases/download/v$ELECTRON_VERSION
FRAMEWORK_URL=https://github.com/tinyspeck/Squirrel.Mac/releases/download/slack-v1.0.0-e45/Squirrel.framework-arm64.zip
FRAMEWORK_SHA256=7288edd95689e591528289cf864eb28b7a4de2bc4e243e655b7d628560e2bb8d
BID=com.slack.squirrelpidtest

rm -rf "$WORK"; mkdir -p "$WORK/dl" "$WORK/electron" "$WORK/framework" "$WORK/serve"

echo "### download Electron $ELECTRON_VERSION"
curl -fsSL -o "$WORK/dl/$ELECTRON_ZIP" "$ELECTRON_BASE/$ELECTRON_ZIP"
curl -fsSL -o "$WORK/dl/SHASUMS256.txt" "$ELECTRON_BASE/SHASUMS256.txt"
expected=$(awk -v f="*$ELECTRON_ZIP" '$2 == f { print $1 }' "$WORK/dl/SHASUMS256.txt")
actual=$(shasum -a 256 "$WORK/dl/$ELECTRON_ZIP" | awk '{ print $1 }')
[ -n "$expected" ] && [ "$expected" = "$actual" ] || { echo "Electron checksum mismatch: expected '$expected', got '$actual'"; exit 1; }
ditto -x -k "$WORK/dl/$ELECTRON_ZIP" "$WORK/electron"

echo "### download the patched Squirrel.framework"
curl -fsSL -o "$WORK/dl/Squirrel.framework.zip" "$FRAMEWORK_URL"
actual=$(shasum -a 256 "$WORK/dl/Squirrel.framework.zip" | awk '{ print $1 }')
[ "$FRAMEWORK_SHA256" = "$actual" ] || { echo "Squirrel.framework checksum mismatch: got '$actual'"; exit 1; }
ditto -x -k "$WORK/dl/Squirrel.framework.zip" "$WORK/framework"

# build_app <stock|patched> <version> <outdir>
build_app() {
  local variant=$1 version=$2 out=$3
  local app="$out/SquirrelPidTest.app" plist
  rm -rf "$out"; mkdir -p "$out"
  cp -R "$WORK/electron/Electron.app" "$app"
  rm -rf "$app/Contents/Resources/default_app.asar"
  mkdir -p "$app/Contents/Resources/app"
  cp "$HERE/main.js" "$app/Contents/Resources/app/"
  echo "{ \"name\": \"squirrel-pid-test\", \"version\": \"$version\", \"main\": \"main.js\" }" > "$app/Contents/Resources/app/package.json"
  plist="$app/Contents/Info.plist"
  plutil -replace CFBundleIdentifier -string "$BID" "$plist"
  plutil -replace CFBundleName -string SquirrelPidTest "$plist"
  plutil -replace CFBundleDisplayName -string SquirrelPidTest "$plist"
  plutil -replace CFBundleShortVersionString -string "$version" "$plist"
  plutil -replace CFBundleVersion -string "$version" "$plist"
  if [ "$variant" = patched ]; then
    rm -rf "$app/Contents/Frameworks/Squirrel.framework"
    cp -R "$WORK/framework/Squirrel.framework" "$app/Contents/Frameworks/Squirrel.framework"
  fi
  echo "$variant" > "$app/Contents/Resources/squirrel-variant.txt"
  # Ad-hoc signatures get a cdhash designated requirement, which no other build
  # can satisfy. Squirrel checks an update against the running app's designated
  # requirement, so the outer bundle gets one that names only the identifier.
  codesign --force --deep --sign - "$app" 2>/dev/null
  codesign --force --sign - -r="designated => identifier \"$BID\"" "$app" 2>/dev/null
  codesign --verify --deep --strict "$app"
  echo "built $app ($variant $version): $(codesign -d -r- "$app" 2>&1 | grep designated)"
}

echo "### build the test apps"
build_app stock 1.0.0 "$WORK/stock-1.0.0"
build_app patched 1.0.0 "$WORK/patched-1.0.0"
build_app stock 2.0.0 "$WORK/update-2.0.0"

echo "### the update satisfies the installed app's designated requirement"
codesign --verify --deep --strict -R="identifier \"$BID\"" "$WORK/update-2.0.0/SquirrelPidTest.app"

echo "### stage the update feed"
ditto -c -k --keepParent "$WORK/update-2.0.0/SquirrelPidTest.app" "$WORK/serve/SquirrelPidTest-2.0.0.zip"
echo '{ "url": "http://127.0.0.1:8765/SquirrelPidTest-2.0.0.zip", "name": "2.0.0", "notes": "pid wait test", "pub_date": "2026-12-10T00:00:00Z" }' > "$WORK/serve/feed.json"

echo "### build lsprobe"
clang -fobjc-arc -framework AppKit -framework Security -o "$WORK/lsprobe" "$HERE/lsprobe.m"

for v in stock patched; do
  shipit="$WORK/$v-1.0.0/SquirrelPidTest.app/Contents/Frameworks/Squirrel.framework/Versions/A/Resources/ShipIt"
  echo "$v ShipIt: $(lipo -archs "$shipit"), pid-wait strings: $(strings "$shipit" | grep -c 'to terminate before installing' || true)"
done
