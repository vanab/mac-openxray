#!/bin/bash
# Run actual Metal draws and pixel checks without creating a visible window.
source "$(dirname "$0")/env.sh"
dir="$BUILD/metal-tests"
cmake -S Metal -B "$dir" -G Ninja \
    -DCMAKE_OSX_ARCHITECTURES="$ARCH" -DCMAKE_OSX_SYSROOT="$SDKROOT" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
    -DCMAKE_BUILD_TYPE=Release -DXRAY_METAL_TESTS=ON \
    -DXRAY_DEPS="$PREFIX" -DXRAY_SDK="$SOURCE/sdk"
cmake --build "$dir" --target xrMetalTests --parallel "$JOBS"
MTL_DEBUG_LAYER=1 MTL_DEBUG_LAYER_WARNING_MODE=ignore "$dir/xrMetalTests"
