#!/bin/bash
# Build a script-free product archive. Only the current user's Applications
# directory is eligible, even if a second copy exists on a different volume.
source "$(dirname "$0")/env.sh"
template="$ROOT/Installer"
plist="$APP/Contents/Info.plist"
[[ "$ARCH" == arm64 && ! -L "$APP" && "$(plutil -extract CFBundleIdentifier raw "$plist")" == local.openxray.launcher ]]
version="$(plutil -extract CFBundleShortVersionString raw "$plist")"
build="$(plutil -extract CFBundleVersion raw "$plist")"
minimum="$(plutil -extract LSMinimumSystemVersion raw "$plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[0-9]+$ && "$minimum" == "$MACOSX_DEPLOYMENT_TARGET" ]]
scripts/verify.sh "$APP"

product="OpenXRay-$version-macOS-$ARCH.pkg"
tmp="$(mktemp -d "$BUILD/installer.XXXXXXXX")"
trap 'if [[ "$tmp" == "$BUILD"/installer.* ]]; then /bin/rm -r -- "$tmp"; fi' EXIT
mkdir "$tmp/root" "$tmp/packages"
ditto --noextattr --noqtn --norsrc "$APP" "$tmp/root/OpenXRay.app"
pkgbuild --root "$tmp/root" --install-location /Applications \
    --identifier io.github.vanab.mac-openxray --version "$version.$build" \
    --component-plist "$template/Components.plist" "$tmp/packages/OpenXRay.pkg"
sed -e "s/@VERSION@/$version/g" -e "s/@BUILD@/$build/g" -e "s/@MINIMUM_OS@/$minimum/g" \
    "$template/Distribution.xml" > "$tmp/Distribution"
productbuild --distribution "$tmp/Distribution" --package-path "$tmp/packages" \
    --resources "$template/Resources" "$tmp/$product"

# Inspect the finished archive before replacing a previously verified package.
pkgutil --expand-full "$tmp/$product" "$tmp/expanded"
/usr/bin/python3 -B Tests/InstallerTests.py "$tmp/expanded" "$APP"
/usr/sbin/installer -dominfo -pkg "$tmp/$product" | grep -F CurrentUserHomeDirectory
/usr/sbin/installer -showChoicesXML -pkg "$tmp/$product" -target CurrentUserHomeDirectory > "$tmp/choices.plist"
plutil -lint "$tmp/choices.plist"
mv "$tmp/$product" "$ROOT/dist/$product"
(cd "$ROOT/dist" && shasum -a 256 "$product" > "$product.sha256")
echo "$ROOT/dist/$product"
