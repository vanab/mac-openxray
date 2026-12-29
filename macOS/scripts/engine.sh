#!/bin/bash
source "$(dirname "$0")/env.sh"

native="$BUILD/native"
flightbench=OFF
if [[ $# == 1 && "$1" == --flightbench ]]; then
    native="$BUILD/native-flightbench"
    flightbench=ON
elif [[ $# != 0 ]]; then
    echo "Usage: $0 [--flightbench]" >&2
    exit 64
fi

# Skip Windows/RISC-V SDKs and the separate luabind CI test plugin.
git -C "$SOURCE" submodule update --init --depth 1 --jobs 4 \
    Externals/{LuaJIT,luabind,GameSpy,gli,sse2neon,imgui}
git -C "$SOURCE" submodule update --init --recursive --depth 1 --jobs 3 Externals/xrLuaFix

# Patch a private copy of the pinned LuaJIT sources. Keep the submodule clean.
vm="$BUILD/LuaJIT"
patch="$ROOT/patches/macos-luajit.patch"
key="$(git -C "$SOURCE/Externals/LuaJIT" rev-parse HEAD)-$(git hash-object "$patch")"
if [[ ! -f "$vm/.$key" ]]; then
    tmp="$(mktemp -d "$BUILD/lua.XXXXXXXX")"
    trap 'if [[ -d "$tmp" && "$tmp" == "$BUILD"/lua.* ]]; then /bin/rm -r -- "$tmp"; fi' EXIT
    git -C "$SOURCE/Externals/LuaJIT" archive HEAD | tar -x -C "$tmp"
    (cd "$tmp" && /usr/bin/patch -p1 -s -f < "$patch")
    touch "$tmp/.$key"
    if [[ -d "$vm" ]]; then /bin/rm -r -- "$vm"; fi
    mv "$tmp" "$vm"
fi

cmake -S "$SOURCE" -B "$native" -G Ninja -DXRAY_MACOS_FLIGHTBENCH="$flightbench" \
    -DCMAKE_C_FLAGS="-ffile-prefix-map=\"$SOURCE\"=." -DCMAKE_CXX_FLAGS="-ffile-prefix-map=\"$SOURCE\"=." \
    -DCMAKE_OBJCXX_FLAGS="-ffile-prefix-map=\"$SOURCE\"=." \
    -DCMAKE_OSX_ARCHITECTURES="$ARCH" -DCMAKE_OSX_SYSROOT="$SDKROOT" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
    -DCMAKE_PREFIX_PATH="$PREFIX" -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local" \
    -DLUAJIT_DIR="$vm/src" -DXRAY_METAL_DIR="$ROOT/Metal" -DXRAY_DEPS="$PREFIX" \
    -DOPENAL_LIBRARY="$PREFIX/lib/libopenal.dylib" -DOPENAL_INCLUDE_DIR="$PREFIX/include/AL" \
    -DLZO_ROOT_DIR="$PREFIX" -DMEMORY_ALLOCATOR=standard \
    -DCMAKE_BUILD_TYPE=ReleaseMasterGold -DCMAKE_UNITY_BUILD=ON -DBUILD_SHARED_LIBS=OFF \
    -DCMAKE_C_FLAGS_RELEASEMASTERGOLD="-O2 -DNDEBUG" -DCMAKE_CXX_FLAGS_RELEASEMASTERGOLD="-O2 -DNDEBUG" \
    -DCMAKE_OBJCXX_FLAGS_RELEASEMASTERGOLD="-O2 -DNDEBUG" \
    -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON -DCMAKE_INSTALL_RPATH=@executable_path/../Frameworks \
    -DCPACK_GENERATOR=ZIP -DXRAY_MACOS_PROBE="$ROOT/Probe.cpp"
cmake --build "$native" --target xr_3da --parallel "$JOBS"
