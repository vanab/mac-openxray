#!/bin/bash
source "$(dirname "$0")/env.sh"
out="$BUILD/launcher-preview"
mkdir -p "$out"
xcrun xcstringstool compile Resources/Localizable.xcstrings --output-directory "$out"
cp "$SOURCE/misc/media/OpenXRayCover.png" "$out/"
views=()
for file in Launcher/*.swift; do
    [[ "$file" == */Main.swift ]] || views+=("$file")
done
xcrun swiftc -swift-version 6 -target "$ARCH-apple-macosx$MACOSX_DEPLOYMENT_TARGET" \
    -module-cache-path "$BUILD/ModuleCache" -o "$out/preview" \
    Core/*.swift "${views[@]}" Tests/LauncherPreview.swift
"$out/preview" "$out"
