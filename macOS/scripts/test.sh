#!/bin/bash
source "$(dirname "$0")/env.sh"
xcrun xcstringstool compile Resources/Localizable.xcstrings --serialization-format binary --output-directory "$BUILD"
/usr/bin/python3 -B Tests/LocalizationTests.py
xcrun swiftc -swift-version 6 -target "$ARCH-apple-macosx$MACOSX_DEPLOYMENT_TARGET" \
    -module-cache-path "$BUILD/ModuleCache" -o "$BUILD/core-tests" Core/*.swift Flights/CampaignSave.swift Tests/CoreTests.swift
"$BUILD/core-tests"
xcrun swiftc -swift-version 6 -target "$ARCH-apple-macosx$MACOSX_DEPLOYMENT_TARGET" \
    -module-cache-path "$BUILD/ModuleCache" -o "$BUILD/gog-tests" Core/*.swift Tests/GOGImportTests.swift
"$BUILD/gog-tests" "$BUILD/import/bin"
if command -v node >/dev/null 2>&1; then
    node Tests/FPS.test.js
fi

/usr/bin/python3 -B Tests/FlightTests.py
/usr/bin/python3 -B Tests/GOGTests.py
if [[ -f "$SOURCE/src/xrCore/MacSavePath.cpp" ]]; then
    xcrun clang++ -std=c++17 -O2 -Wall -Wextra -arch "$ARCH" -I"$SOURCE/src/xrCore" \
        Tests/SavePathTests.cpp "$SOURCE/src/xrCore/MacSavePath.cpp" -framework CoreFoundation -o "$BUILD/save-tests"
    "$BUILD/save-tests"
fi
if [[ -f "$SOURCE/res/gamedata/shaders/gl/shadow.h" ]]; then
    /usr/bin/python3 -B Tests/ShadowTests.py "$SOURCE/res/gamedata/shaders/gl/shadow.h"
    /usr/bin/python3 -B Tests/RenderTests.py "$SOURCE"
    /usr/bin/python3 -B Tests/AssetTests.py "$SOURCE"
    /usr/bin/python3 -B Tests/HudTests.py "$SOURCE"
    /usr/bin/python3 -B Tests/PickingTests.py "$SOURCE"
fi

if [[ -f "$SOURCE/src/Layers/xrRenderGL/MacGrassRows.h" ]]; then
    xcrun clang++ -std=c++20 -O2 -Wall -Wextra -arch "$ARCH" -I"$SOURCE/src/Layers/xrRenderGL" \
        Tests/GrassRowsTests.cpp -o "$BUILD/grass-rows-tests"
    "$BUILD/grass-rows-tests"
fi

if [[ -f "$SOURCE/src/xrServerEntities/MacObjectNames.h" ]]; then
    xcrun clang++ -std=c++20 -O2 -Wall -Wextra -arch "$ARCH" -I"$SOURCE/src/xrServerEntities" \
        Tests/ObjectNamesTests.cpp -o "$BUILD/object-names-tests"
    "$BUILD/object-names-tests"
fi

vm="$BUILD/native/Externals/LuaJIT-proj/xrLuaJIT.a"
if [[ "$ARCH" == arm64 && -f "$vm" ]]; then
    xcrun clang++ -std=c++20 -O2 -Wall -Wextra -arch "$ARCH" \
        -I"$BUILD/LuaJIT/src" -I"$SOURCE/src/xrAICore/Navigation" -I"$SOURCE/src/xrScriptEngine" \
        Tests/SimulationTests.cpp "$vm" -o "$BUILD/simulation-tests"
    "$BUILD/simulation-tests"
fi

ode="$SOURCE/Externals/ode"
library="$BUILD/native/Externals/ode/xrODE.a"
if [[ -f "$library" ]]; then
    xcrun clang++ -std=c++17 -O2 -arch "$ARCH" -DdSINGLE -DdNODEBUG \
        -I"$ode/include" -I"$ode/ode/src" Tests/PhysicsTests.cpp "$library" -o "$BUILD/physics-tests"
    "$BUILD/physics-tests"
fi
