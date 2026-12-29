#!/bin/bash
# Build in a unique directory. Publish only after validating both nested bundles.
source "$(dirname "$0")/env.sh"
mkdir -p "$ROOT/dist"
tmp="$(mktemp -d "$BUILD/package.XXXXXXXX")"
cleanup_package() { if [[ "$tmp" == "$BUILD"/package.* ]]; then /bin/rm -r -- "$tmp"; fi; }
trap cleanup_package EXIT
name="OpenXRay"
launcherID=local.openxray.launcher
engineID=local.openxray.engine
archive="OpenXRay-macOS-$ARCH.zip"
swift_flags=(-swift-version 6 -O -target "$ARCH-apple-macosx$MACOSX_DEPLOYMENT_TARGET")
if [[ $# -ne 0 ]]; then
    echo "Usage: $0" >&2
    exit 1
fi
next="$tmp/$name.app"
contents="$next/Contents"
scripts/stage.sh "$contents"
mkdir -p "$contents/Helpers"
for tool in innoextract unar; do
    cp "$BUILD/import/bin/$tool" "$contents/Helpers/"
done
notices="$contents/Resources/Licenses"
cp scripts/gog.lock "$notices/GOG-sources.txt"
cp Compatibility/Unpackers.txt "$notices/Unpackers.txt"
for library in XADMaster-1.10.8 universal-detector-1.1 innoextract-1.9; do
    cp "$BUILD/import-src/$library/LICENSE" "$notices/$library.txt"
done
cp "$BUILD/import-src/boost-1.92.0/LICENSE_1_0.txt" "$notices/Boost.txt"
cp "$BUILD/import-src/xz-5.8.3/COPYING.0BSD" "$notices/liblzma.txt"
xcrun swift -module-cache-path "$BUILD/ModuleCache" Artwork/Icon.swift "$tmp/OpenXRay.iconset"
iconutil -c icns "$tmp/OpenXRay.iconset" -o "$contents/Resources/OpenXRay.icns"
xcrun xcstringstool compile Resources/Localizable.xcstrings --serialization-format binary \
    --output-directory "$contents/Resources"
xcrun swiftc "${swift_flags[@]}" \
    -module-cache-path "$BUILD/ModuleCache" -o "$contents/MacOS/OpenXRay" Core/*.swift Launcher/*.swift

# Give SDL its own application identity and Dock icon. The launcher hides
# while this process is running, then comes back even if the game crashes.
helper="$contents/Helpers/OpenXRay Game.app"
hc="$helper/Contents"
mkdir -p "$hc/MacOS" "$hc/Resources"
mv "$contents/MacOS/xr_3da" "$hc/MacOS/"
mv "$contents/Frameworks" "$hc/"
cp "$contents/Resources/OpenXRay.icns" "$hc/Resources/"
cp "$contents/Info.plist" "$hc/"
plutil -replace CFBundleIdentifier -string "$engineID" "$hc/Info.plist"
plutil -replace CFBundleName -string "$name Game" "$hc/Info.plist"
plutil -replace CFBundleDisplayName -string "$name Game" "$hc/Info.plist"
plutil -replace CFBundleExecutable -string xr_3da "$hc/Info.plist"
plutil -lint "$contents/Info.plist" "$hc/Info.plist"
codesign --force --sign - --timestamp=none "$helper"
codesign --force --sign - --timestamp=none "$next"
scripts/verify.sh "$next"

ditto -c -k --norsrc --noextattr --noqtn --keepParent "$next" "$tmp/$archive"
if [[ -e "$APP" || -L "$APP" ]]; then
    [[ ! -L "$APP" && "$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist")" == "$launcherID" ]] || {
        echo "Unexpected application at $APP" >&2
        exit 1
    }
    mv "$APP" "$tmp/previous.app"
fi
mv "$next" "$APP"
mv "$tmp/$archive" "$ROOT/dist/$archive"
(cd dist && shasum -a 256 "$archive" > "$archive.sha256")
echo "$APP"
