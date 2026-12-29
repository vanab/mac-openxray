#!/bin/bash
# Use pinned sources so a newer Homebrew bottle cannot raise the minimum OS.
source "$(dirname "$0")/env.sh"

mkdir -p "$BUILD"/{sources,downloads} "$PREFIX"/{include,lib}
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
    if [[ "$name" == *.tar.* && ! -f "$BUILD/sources/.$hash" ]]; then
        tar -xf "$archive" -C "$BUILD/sources"
        touch "$BUILD/sources/.$hash"
    fi
done < scripts/sources.lock

build_library() {
    local name="$1" dir="$BUILD/lib-build/$1"
    shift
    echo "Building $name"
    cmake -S "$BUILD/sources/$name" -B "$dir" -G Ninja \
        -DCMAKE_C_FLAGS="-ffile-prefix-map=\"$ROOT\"=." -DCMAKE_CXX_FLAGS="-ffile-prefix-map=\"$ROOT\"=." \
        -DCMAKE_OBJC_FLAGS="-ffile-prefix-map=\"$ROOT\"=." -DCMAKE_OBJCXX_FLAGS="-ffile-prefix-map=\"$ROOT\"=." \
        -DCMAKE_POLICY_VERSION_MINIMUM=3.10 -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_OSX_SYSROOT="$SDKROOT" -DCMAKE_OSX_ARCHITECTURES="$ARCH" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
        -DCMAKE_INSTALL_PREFIX="$PREFIX" -DCMAKE_PREFIX_PATH="$PREFIX" \
        -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_INSTALL_NAME_DIR=@rpath -DCMAKE_SKIP_INSTALL_RPATH=ON \
        -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON -DCMAKE_BUILD_WITH_INSTALL_NAME_DIR=ON \
        -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local" \
        -DBUILD_SHARED_LIBS=ON -DBUILD_TESTING=OFF "$@"
    cmake --build "$dir" --parallel "$JOBS"
    cmake --install "$dir"
}

build_library libogg-1.3.6
build_library libvorbis-1.3.7
# Theora ships only an autotools build. Use its portable decoder source list
# (lib/Makefile.am) with the same SDK, install name and paths as the CMake libs.
(
    cd "$BUILD/sources/libtheora-1.2.0"
    cp -R include/theora "$PREFIX/include/"
    xcrun clang -O3 "-ffile-prefix-map=$ROOT=." -arch "$ARCH" -dynamiclib -install_name @rpath/libtheora.dylib \
        -Iinclude -I"$PREFIX/include" -L"$PREFIX/lib" -logg -o "$PREFIX/lib/libtheora.dylib" \
        lib/{apiwrapper,bitpack,decapiwrapper,decinfo,decode,dequant,fragment,huffdec,idct,info,internal,quant,state,encoder_disabled}.c
)
build_library lzo-2.10 -DENABLE_SHARED=ON -DENABLE_STATIC=OFF
build_library libjpeg-turbo-3.2.0 -DENABLE_STATIC=OFF -DWITH_JPEG8=ON \
    -DWITH_TOOLS=OFF -DWITH_TESTS=OFF -DWITH_TURBOJPEG=OFF
# Background checks and offscreen runs never receive keyboard focus. Skip
# AppKit's automatic shortcut updates for their otherwise unused menus.
sdl_tree=macOS/.build/sources/SDL2-2.32.10
sdl_patch="$ROOT"/patches/macos-sdl-background.patch
if ! git -C "$SOURCE" apply --directory="$sdl_tree" --reverse --check "$sdl_patch" 2>/dev/null; then
    git -C "$SOURCE" apply --directory="$sdl_tree" --whitespace=error "$sdl_patch"
fi
build_library SDL2-2.32.10 -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_TEST=OFF \
    -DSDL_X11=OFF -DSDL_WAYLAND=OFF
# CoreAudio in SDK 27 marks callbacks as nonblocking. OpenAL 1.25 treats
# this new Clang warning as an error even when ALSOFT_WERROR is disabled.
build_library openal-soft-1.25.2 -DHAVE_WFUNCTION_EFFECTS:BOOL=OFF -DALSOFT_EXAMPLES=OFF -DALSOFT_UTILS=OFF \
    -DALSOFT_BACKEND_JACK=OFF -DALSOFT_BACKEND_PULSEAUDIO=OFF \
    -DALSOFT_BACKEND_PORTAUDIO=OFF -DALSOFT_REQUIRE_COREAUDIO=ON

# Translate the engine's material shaders in process. No Vulkan runtime or
# external compiler executable is needed on the player's machine.
build_library glslang-vulkan-sdk-1.4.313.0 -DBUILD_SHARED_LIBS=OFF -DBUILD_EXTERNAL=OFF \
    -DGLSLANG_TESTS=OFF -DENABLE_GLSLANG_BINARIES=OFF -DENABLE_HLSL=OFF \
    -DENABLE_SPVREMAPPER=OFF -DENABLE_OPT=OFF -DENABLE_RTTI=ON -DENABLE_EXCEPTIONS=ON
build_library SPIRV-Cross-vulkan-sdk-1.4.313.0 -DBUILD_SHARED_LIBS=OFF \
    -DSPIRV_CROSS_CLI=OFF -DSPIRV_CROSS_ENABLE_TESTS=OFF -DSPIRV_CROSS_ENABLE_HLSL=OFF \
    -DSPIRV_CROSS_ENABLE_CPP=OFF -DSPIRV_CROSS_ENABLE_C_API=OFF \
    -DSPIRV_CROSS_ENABLE_UTIL=OFF -DSPIRV_CROSS_ENABLE_REFLECT=OFF
