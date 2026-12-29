#!/bin/bash
# Build standalone, version-pinned helpers. GOG files are read as archives only.
source "$(dirname "$0")/env.sh"
base="$BUILD/import-src"
output="$BUILD/import"
mkdir -p "$base" "$output/bin" "$BUILD/downloads"
while read -r hash name url; do
    [[ -n "$hash" && "$hash" != \#* ]] || continue
    archive="$BUILD/downloads/$name"
    if [[ ! -f "$archive" ]]; then
        curl --fail --location --show-error --silent --retry 3 --proto '=https' "$url" -o "$archive.part"
        mv "$archive.part" "$archive"
    fi
    if [[ "$(shasum -a 256 "$archive" | cut -d ' ' -f 1)" != "$hash" ]]; then
        echo "SHA-256 mismatch: $archive" >&2
        exit 1
    fi
    if [[ "$name" == *.tar.* && ! -f "$base/.$hash" ]]; then
        tar -xf "$archive" -C "$base"
        touch "$base/.$hash"
    fi
done < scripts/gog.lock

key="$(cat scripts/gog.lock scripts/gog-dependencies.sh | shasum -a 256 | cut -d ' ' -f 1)-$ARCH-$MACOSX_DEPLOYMENT_TARGET"
if [[ -e "$output/.$key" && -x "$output/bin/unar" && -x "$output/bin/innoextract" ]]; then
    exit 0
fi

# UniversalDetector must be next to XADMaster with this exact project name.
if [[ ! -e "$base/UniversalDetector" ]]; then
    ln -s universal-detector-1.1 "$base/UniversalDetector"
fi
(
    cd "$base/XADMaster-1.10.8"
    sed -i '' 's/libstdc++\.6\.dylib/libc++.1.dylib/g' XADMaster.xcodeproj/project.pbxproj
    xcodebuild -project XADMaster.xcodeproj -target unar -configuration Release -jobs "$JOBS" \
        SYMROOT="$output/xad" OBJROOT="$output/xad-obj" ARCHS="$ARCH" ONLY_ACTIVE_ARCH=YES \
        MACOSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" CODE_SIGNING_ALLOWED=NO \
        CLANG_ENABLE_CODE_COVERAGE=NO "OTHER_CFLAGS=-ffile-prefix-map=\"$ROOT\"=." \
        "OTHER_CPLUSPLUSFLAGS=-ffile-prefix-map=\"$ROOT\"=."
    cp "$output/xad/Release/unar" "$output/bin/"
)

# Keep Boost out of the final dependency graph by linking only the static
# libraries used by innoextract. The user's Homebrew prefix is not involved.
boost="$base/boost-1.92.0"
(
    cd "$boost"
    if [[ ! -x ./b2 ]]; then
        ./bootstrap.sh --with-toolset=clang --with-libraries=iostreams,filesystem,date_time,program_options
    fi
    ./b2 -j"$JOBS" --ignore-site-config --user-config=/dev/null --layout=system \
        --with-iostreams --with-filesystem --with-date_time --with-program_options \
        toolset=clang variant=release cxxstd=17 link=static threading=multi \
        -sNO_LZMA=1 -sNO_ZSTD=1 "cxxflags=-ffile-prefix-map=$ROOT=." stage
)
options=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_SYSROOT="$SDKROOT" -DCMAKE_SKIP_RPATH=ON \
    -DCMAKE_OSX_ARCHITECTURES="$ARCH" -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
    -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local" -DCMAKE_C_FLAGS="-ffile-prefix-map=\"$ROOT\"=." \
    -DCMAKE_CXX_FLAGS="-ffile-prefix-map=\"$ROOT\"=.")
cmake -S "$base/xz-5.8.3" -B "$output/lzma" "${options[@]}" \
    -DBUILD_SHARED_LIBS=OFF -DXZ_NLS=OFF -DBUILD_TESTING=OFF -DXZ_DOC=OFF \
    -DXZ_TOOL_XZ=OFF -DXZ_TOOL_XZDEC=OFF -DXZ_TOOL_LZMADEC=OFF -DXZ_TOOL_LZMAINFO=OFF
cmake --build "$output/lzma" --parallel "$JOBS" --target liblzma

(
    cd "$base/innoextract-1.9"
    for patch in inno-cmake inno-boost inno-filesystem; do
        file="$BUILD/downloads/$patch.patch"
        if [[ ! -f ".$patch" ]]; then
            /usr/bin/patch -p1 -f -s < "$file"
            touch ".$patch"
        fi
    done
)
cmake -S "$base/innoextract-1.9" -B "$output/inno" "${options[@]}" \
    -DBoost_USE_STATIC_LIBS=ON -DBoost_NO_SYSTEM_PATHS=ON -DBOOST_ROOT="$boost" \
    -DBOOST_INCLUDEDIR="$boost" -DBOOST_LIBRARYDIR="$boost/stage/lib" \
    -DLZMA_USE_STATIC_LIBS=ON -DLZMA_INCLUDE_DIR="$base/xz-5.8.3/src/liblzma/api" \
    -DLZMA_LIBRARY="$output/lzma/liblzma.a" -DUSE_LZMA=ON
cmake --build "$output/inno" --target innoextract --parallel "$JOBS"
cp "$output/inno/innoextract" "$output/bin/"
for tool in innoextract unar; do
    xcrun strip -x "$output/bin/$tool"
    codesign --force --sign - --timestamp=none "$output/bin/$tool"
done
"$output/bin/innoextract" --version
"$output/bin/unar" -v
touch "$output/.$key"
