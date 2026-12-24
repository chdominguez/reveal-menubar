#!/bin/bash
# ./build.sh           build a universal, ad-hoc signed build/Reveal.app
# ./build.sh install   ...then install it to /Applications and relaunch
# ./build.sh dmg       ...then package build/Reveal-<version>.dmg
set -euo pipefail
cd "$(dirname "$0")"

MODE="${1:-app}"
case "$MODE" in app|install|dmg) ;; *) sed -n '2,4p' "$0"; exit 2 ;; esac

# One build per architecture, merged with lipo: SwiftPM's own multi-arch build fails on Xcode 16.
build() { swift build -c release --triple "$1-apple-macosx15.0" --scratch-path ".build/$1" "${@:2}"; }
build arm64 & ARM=$!
build x86_64 & INTEL=$!
wait $ARM
wait $INTEL

APP=build/Reveal.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create -output "$APP/Contents/MacOS/Reveal" \
    "$(build arm64 --show-bin-path)/Reveal" "$(build x86_64 --show-bin-path)/Reveal"
strip -S -x "$APP/Contents/MacOS/Reveal" 2>/dev/null
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns LICENSE "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"

if [ "$MODE" = install ]; then
    pkill -x Reveal || true
    rm -rf /Applications/Reveal.app
    cp -R "$APP" /Applications/Reveal.app
    open /Applications/Reveal.app
    echo "Installed /Applications/Reveal.app"
elif [ "$MODE" = dmg ]; then
    VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
    DMG="build/Reveal-$VERSION.dmg"
    STAGE=$(mktemp -d)
    trap 'rm -rf "$STAGE"' EXIT
    cp -R "$APP" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    rm -f "$DMG"
    hdiutil create -quiet -volname "Reveal $VERSION" -srcfolder "$STAGE" -format UDZO "$DMG"
    hdiutil verify -quiet "$DMG"
    (cd build && shasum -a 256 "Reveal-$VERSION.dmg" | tee "Reveal-$VERSION.dmg.sha256")
fi
