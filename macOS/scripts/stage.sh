#!/bin/bash
source "$(dirname "$0")/env.sh"
contents="${1:-$APP/Contents}"
mac="$contents/MacOS"
frameworks="$contents/Frameworks"
res="$contents/Resources"
licenses="$res/Licenses"
mkdir -p "$mac" "$frameworks" "$licenses" "$res"/{cop,cs}/gamedata/{shaders,configs}
mkdir -p "$res/soc/gamedata"/{shaders,config,scripts}

cp Info.plist "$contents/"
cp "${2:-$SOURCE/bin/$ARCH/ReleaseMasterGold/xr_3da}" "$mac/"
xcrun strip -x "$mac/xr_3da"
# All external libraries are compiled locally with @rpath install names.
otool -L "$mac/xr_3da" | awk '/@rpath\// {sub("@rpath/","",$1); print $1}' | while read -r name; do
    cp -L "$PREFIX/lib/$name" "$frameworks/$name"
    codesign --force --sign - --timestamp=none "$frameworks/$name"
done
codesign --force --sign - --timestamp=none "$mac/xr_3da"
cp "$SOURCE/res/fsgame.ltx" "$res/"
cp "$SOURCE/misc/media/OpenXRayCover.png" "$res/"
# The three games share the renderer. Keep their scripts and settings isolated.
for game in soc cs cop; do
    cp -R "$SOURCE/res/gamedata/shaders/gl" "$res/$game/gamedata/shaders/"
    cp "$ROOT/Flights/Window/$game.txt" "$res/$game/flight.txt"
done
cp -R "$SOURCE/res/gamedata/"{configs,scripts} "$res/cop/gamedata/"
unzip -p "$BUILD/downloads/cs-gamedata.zip" gamedata/configs/openxray.ltx > "$res/cs/gamedata/configs/openxray.ltx"
# SoC uses a singular config directory and its own scripts from the game
# archives. Only the menu requires a compatibility script from OpenXRay.
soc="$ROOT/Compatibility/soc"
sed 's/configs\\/config\\/' "$res/fsgame.ltx" > "$res/soc/fsgame.ltx"
cp "$soc/openxray.ltx" "$res/soc/gamedata/config/"
/usr/bin/patch -s -f -o "$res/soc/gamedata/scripts/ui_main_menu.script" \
    "$SOURCE/res/gamedata/scripts/ui_main_menu.script" < "$soc/menu.patch"
/usr/bin/patch -s -f -o "$res/soc/gamedata/shaders/gl/rain_patch_normal.ps" \
    "$SOURCE/res/gamedata/shaders/gl/rain_patch_normal.ps" < "$soc/rain.patch"
cp "$soc/NOTICE.txt" "$licenses/Shadow-of-Chernobyl.txt"
cp "$SOURCE/License.txt" "$licenses/OpenXRay.txt"
cross="$BUILD/sources/SPIRV-Cross-vulkan-sdk-1.4.313.0"
cp "$cross/LICENSE" "$licenses/SPIRV-Cross.txt"
cp -R "$cross/LICENSES" "$licenses/SPIRV-Cross"
sed -n '50,71p' "$SOURCE/Externals/gli/manual.md" > "$licenses/GLI.txt"
grep -q 'Copyright' "$licenses/GLI.txt"
cp "$BUILD/downloads/glm-copying.txt" "$licenses/GLM.txt"
cp scripts/sources.lock "$licenses/sources.txt"
printf 'https://github.com/OpenXRay/xray-16/tree/%s\n' "$REVISION" > "$licenses/revision.txt"
printf 'https://github.com/vanab/mac-openxray/tree/%s\n' "$(git -C "$SOURCE" rev-parse HEAD)" >> "$licenses/revision.txt"
for item in GameSpy/license.txt imgui/LICENSE.txt luabind/LICENSE LuaJIT/COPYRIGHT sse2neon/LICENSE xrLuaFix/Licence.txt xrLuaFix/lua-pack/LICENSE xrLuaFix/lfs/LICENSE; do
    name="${item//\//-}"
    cp "$SOURCE/Externals/$item" "$licenses/${name%.txt}.txt"
done
for file in "$BUILD"/sources/*/{COPYING,LICENSE.txt,README.ijg,LICENSE.md,LICENSE-pffft}; do
    [[ -f "$file" ]] || continue
    cp "$file" "$licenses/$(basename "$(dirname "$file")")-$(basename "$file")"
done
