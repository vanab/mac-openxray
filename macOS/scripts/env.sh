# Shared build settings. All intermediates stay inside this checkout.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$ROOT"
BUILD="$ROOT/.build"
SOURCE="$(cd "$ROOT/.." && pwd -P)"
PREFIX="$BUILD/deps"
APP="$ROOT/dist/OpenXRay.app"
REVISION=e973013044fd9afcfa4eb214a811988d14b71a0d
ARCH="$(uname -m)"
JOBS="${JOBS:-6}"
if [[ "$ARCH" != arm64 ]]; then
    echo "The macOS port requires a native Apple silicon shell." >&2
    exit 1
fi
export MACOSX_DEPLOYMENT_TARGET=14.0
SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
export SDKROOT
export CLANG_MODULE_CACHE_PATH="$BUILD/ModuleCache"
export PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig"
unset PKG_CONFIG_PATH CMAKE_PREFIX_PATH CPATH LIBRARY_PATH CFLAGS CPPFLAGS CXXFLAGS LDFLAGS
mkdir -p "$BUILD"
