#!/bin/bash
source "$(dirname "$0")/env.sh"
target="${1:-$APP}"
cd "$target"
codesign --verify --deep --strict --verbose=2 .
helper="Contents/Helpers/OpenXRay Game.app/Contents"
engine="$helper/MacOS/xr_3da"
for plist in Contents/Info.plist "$helper/Info.plist"; do
    [[ "$(plutil -extract LSApplicationCategoryType raw -expect string "$plist")" == public.app-category.games ]]
    [[ "$(plutil -extract LSSupportsGameMode raw -expect bool "$plist")" == true ]]
done
# The player and its helper must never ship the offscreen developer runtime.
for binary in Contents/MacOS/OpenXRay "$engine"; do
    if LC_ALL=C grep -aEq -- '--benchmark|-mac_bench|OPENXRAY_BENCH_|Mac offscreen surface|Offscreen window invariant failed|Mac benchmark finished' "$binary"; then
        echo "Background FPS testing found in $binary" >&2
        exit 1
    fi
done
for flag in -mac_showflight -mac_counter -mac_nocounter; do
    LC_ALL=C grep -aFq -- "$flag" "$engine"
done
if LC_ALL=C grep -aEq 'QAPERF27|TRILOGY27|B26_|BRIDGE26|TIMER26|OPTIONS26|RB26 |TREE26 |FUSE26 |PPTEST26 |COST26 |AO26 |RAY26 ' "$engine"; then
    echo "Unexpected profiling code in the game executable" >&2
    exit 1
fi
if LC_ALL=C grep -aEq 'OX_FORESTER_TEST|OX_DOOR_PHOTOS|OX_UI_CHECK|UI_PROBE screenshot|OPENXRAY_STORY_VIEW|XR_DIAG_SEQUENCE|XR_RUN_BASE|XR_TORCH|OPENXRAY_STILLS|OPENXRAY_FREEZE_CLOCK|XR_DEPTH|XR_GC_CAP|XR_GC_POLICY|XR_PREPARE|XR_LOCK|@@ATOMIC|@@SWEEP|@@BATCH|XR_SHADER_VARIANT|XR_LIVE_TIMING|-mac_perflive|XR_BAR_SWEEP|Lprobe ' "$engine"; then
    echo "Unexpected diagnostic instrumentation in the production engine" >&2
    exit 1
fi
for license in OpenXRay GLI GLM; do
    [[ -s "Contents/Resources/Licenses/$license.txt" ]]
done
build="$(plutil -extract CFBundleVersion raw -expect string Contents/Info.plist)"
executables=(Contents/MacOS/OpenXRay "$engine" "$helper"/Frameworks/*.dylib)
if [[ "$build" -ge 18 ]]; then
    for tool in innoextract unar; do
        binary="Contents/Helpers/$tool"
        [[ -x "$binary" ]]
        codesign --verify --strict "$binary"
        executables+=("$binary")
    done
    for license in Unpackers GOG-sources XADMaster-1.10.8 universal-detector-1.1 innoextract-1.9 Boost liblzma; do
        [[ -s "Contents/Resources/Licenses/$license.txt" ]]
    done
fi
for executable in "${executables[@]}"; do
    lipo -verify_arch "$ARCH" "$executable"
    otool -l "$executable" | awk -v allowed="$MACOSX_DEPLOYMENT_TARGET" '
        $1 == "minos" { found = 1; if ($2 + 0 > allowed + 0) exit 2 }
        END { if (!found) exit 1 }' || { echo "Check deployment target of $executable" >&2; exit 1; }
    otool -L "$executable" | tail -n +2 | awk '{ print $1 }' | while read -r link; do
        case "$link" in
            /usr/lib/*|/System/Library/*|@rpath/libswift*.dylib) ;;
            @rpath/*) [[ -f "$helper/Frameworks/${link#@rpath/}" ]] || { echo "Missing $link" >&2; exit 1; } ;;
            *) echo "Non-relocatable dependency of $executable $link" >&2; exit 1 ;;
        esac
    done
    if otool -l "$executable" | grep -E '^[[:space:]]*path (/opt/homebrew/|/Users/|/usr/local/)' >/dev/null; then
        echo "Non-relocatable search path in $executable" >&2
        exit 1
    fi
done
if [[ "$build" -ge 18 ]]; then
    /usr/bin/python3 -B "$ROOT/Tests/LocalizationTests.py" "$PWD/Contents/Resources"
    for binary in "${executables[@]}"; do
        if LC_ALL=C grep -aFq -e '/Users/' -e '/private/var/folders/' "$binary"; then
            echo "Local build path found in $binary" >&2
            exit 1
        fi
    done
fi
games=(cs cop)
if [[ "$build" -ge 17 ]]; then
    # Clang can inline the short XRDetailRows name comparison. Check the
    # generated GLSL definition and the corresponding Metal code paths.
    for marker in '#define XR_METAL_DETAIL_ROWS ' 'Invalid vegetation instance batch' \
                  'Static index range exceeds buffer' 'Invalid order of sun cascades'; do
        LC_ALL=C grep -aFq "$marker" "$engine" || { echo "Missing Metal code for $marker" >&2; exit 1; }
    done
    if LC_ALL=C grep -aEq 'GRASS17|PLANTS17|QA_PACK_|QA_DUAL17|auditGrass|HISTORY17|MESH17|QA_HISTORY|QA_ROW_AUDIT|CASCADE17|POINT17|QA_POINT|QA_SORT|MT_SHADOW_PACK|MT_CHOICE_COUNT|mesh17\.csv|CASTDIFF17|QA_PROOF17|QA_INTERVAL17|PIPE17 |FRAME17 |GPU17 ' "$engine"; then
        echo "Unexpected geometry diagnostics in the release build" >&2
        exit 1
    fi
fi
if [[ "$build" -ge 16 ]]; then
    LC_ALL=C grep -aFq 'traceTiles' "$engine"
    for game in soc cs cop; do
        grep -q 'readonly buffer XRSunBounds' "Contents/Resources/$game/gamedata/shaders/gl/accum_volumetric_sun.ps"
    done
    if LC_ALL=C grep -aEq 'SCHEDTRIAL|QA_STREAM|QA_TOGGLE|MT_FIXED|QA_JOB|READY16|PROVEN |FALL16|LIFE16 |SLEEP16 |ROWS16 |ORDER16 |SLOTS16 |QA_GATHER|QA_GAME_CPU|QA_CYCLE|LIFECHECK16 |MICRO16 |CONST16 |getTaskRest16' "$engine"; then
        echo "Unexpected experimental render controls in release bundle" >&2
        exit 1
    fi
fi
if [[ "$build" -ge 15 ]]; then
    # The compiler can fold the short block name into immediate comparisons.
    LC_ALL=C grep -aFq 'Missing SSAO offset table' "$engine"
    for game in soc cs cop; do
        grep -q 'readonly buffer XRAoOffsets' "Contents/Resources/$game/gamedata/shaders/gl/ssao.ps"
    done
    if LC_ALL=C grep -aEq 'FENCEQA|CHECKGRASS|DETWAIT|SAMEANGLES|PROFILEJOB|QA_TRACE|MT_CHOICE_COUNT|MT_PROF|PROFILE pass|MASK coverage' "$engine"; then
        echo "Unexpected performance test code in release bundle" >&2
        exit 1
    fi
fi
if [[ "$build" -ge 14 ]]; then
    for marker in OPENXRAY_METAL OPENXRAY_TESSELLATION xrPatch renderer_r4 renderer_r3; do
        LC_ALL=C grep -aFq "$marker" "$engine" || { echo "Missing Metal support: $marker" >&2; exit 1; }
    done
    otool -L "$engine" | grep -F 'Metal.framework/' >/dev/null
    [[ -s Contents/Resources/Licenses/SPIRV-Cross.txt ]]
    [[ -s Contents/Resources/Licenses/glslang-vulkan-sdk-1.4.313.0-LICENSE.txt ]]
    for game in soc cs cop; do
        grep -q XR_METAL "Contents/Resources/$game/gamedata/shaders/gl/iostructs/v_model_def_lplanes.h"
    done
fi
if [[ "$build" -ge 13 ]]; then
    LC_ALL=C grep -aFq 'deffer_face_bump' "$engine"
    LC_ALL=C grep -aFq 'OPENXRAY_FIXED_4K' "$engine"
    LC_ALL=C grep -aFq 'OPENXRAY_FIXED_4K' Contents/MacOS/OpenXRay
    if LC_ALL=C grep -aEq 'STORMTRACKS|STORMCAM|STORMWINDOW|QAFACE|QAface|QAseam|REPEAT27|FOLLOW27|DARK27|CLEANFACE|SHADERFACE|SEAM27' "$engine"; then
        echo "Unexpected scene capture or test controls in release bundle" >&2
        exit 1
    fi
fi
if [[ "$build" -ge 12 ]]; then
    LC_ALL=C grep -aq -- "effect offset exceeds duration" "$engine"
    if LC_ALL=C grep -aqE 'QAPERF27|B26_RCHECK|B26_TEST' "$engine"; then
        echo "Profiling build found in release bundle" >&2
        exit 1
    fi
fi
if [[ "$build" -ge 11 ]]; then
    games+=(soc)
    for game in "${games[@]}"; do
        awk 'NR == 1 { if ($1 != "XRFLIGHT1" || $3 != 4) exit 1; next }
             NF != 20 || $3 != 9 || $4 != 1.5 || $5 != 0 { exit 1 }
             END { if (NR != 5) exit 1 }' "Contents/Resources/$game/flight.txt"
    done
    soc="Contents/Resources/soc"
    grep -Eq '^\$game_config\$.*[[:space:]]config\\$' "$soc/fsgame.ltx"
    grep -q 'back_movie' "$soc/gamedata/scripts/ui_main_menu.script"
    for dlg in save load; do
        grep -Fq "self.${dlg}_dlg:GetListWnd(\"list_window\"):RemoveAll()" "$soc/gamedata/scripts/ui_main_menu.script"
    done
    grep -q 'water_normal.seq' "$soc/gamedata/shaders/gl/rain_patch_normal.ps"
    for later in cs cop; do
        grep -q 'tex3D( s_water,' "Contents/Resources/$later/gamedata/shaders/gl/rain_patch_normal.ps"
    done
    [[ "$(find "$soc/gamedata/scripts" -type f | wc -l)" -eq 1 ]]
    [[ ! -d "$soc/gamedata/configs" && -s "Contents/Resources/Licenses/Shadow-of-Chernobyl.txt" ]]
fi
if [[ "$build" -ge 10 ]]; then
    [[ "$(plutil -extract CFBundleVersion raw -expect string "$helper/Info.plist")" == "$build" ]]
    # Optimized builds can split shader macro strings across instructions.
    # The sampler and uniform names are looked up by the engine at runtime.
    for marker in mac_tree_lit macAoTaps macNeutralPost; do
        LC_ALL=C grep -aFq "$marker" "$engine" || { echo "Missing renderer option $marker" >&2; exit 1; }
    done
    for game in "${games[@]}"; do
        gl="Contents/Resources/$game/gamedata/shaders/gl"
        if [[ "$build" -ge 13 ]]; then
            grep -Fq '#define XR_MAC_FACE' "$gl/deffer_face_bump.ps"
            grep -Fq '#include "deffer_base_bump-hq.ps"' "$gl/deffer_face_bump.ps"
            grep -Fq '#ifdef XR_MAC_FACE' "$gl/deffer_base_bump.ps"
            grep -Fq 'macResolveSkin' "$gl/mac_face_resolve.h"
            grep -Fq 'macResolveSkin' "$gl/combine_2_naa.ps"
        fi
        grep -Fq mac_tree_lit "$gl/deffer_tree_flat.vs"
        grep -Fq mac_tree_lit "$gl/deffer_tree_bump.vs"
        grep -Fq macAoTaps "$gl/ssao.ps"
        grep -Fq XR_MAC_SUN_RAYS "$gl/accum_volumetric_sun.ps"
        if [[ "$build" -ge 12 ]]; then
            grep -Fq 'current.w == 1.0 && delta.w == 0.0' "$gl/accum_volumetric_sun.ps"
            grep -Fq 'texelFetch(macAoTaps, tile + int2(i / 2, 0), 0)' "$gl/ssao.ps"
        fi
        grep -Fq macNeutralPost "$gl/combine_2_naa.ps"
    done
fi
if [[ "$build" -ge 7 ]]; then
    [[ -s "Contents/Resources/Licenses/LuaJIT-COPYRIGHT.txt" ]]
    for marker in 'Mac Clear Sky Lua load cleanup complete' 'Mac Clear Sky simulation' 'xr_cs_assign' 'xr_cs_sort_front'; do
        LC_ALL=C grep -aFq "$marker" "$engine" || { echo "Missing simulation feature: $marker" >&2; exit 1; }
    done
fi
for game in "${games[@]}"; do
    [[ -s "Contents/Resources/$game/gamedata/shaders/gl/common.h" ]]
    /usr/bin/python3 -B "$ROOT/Tests/ShadowTests.py" "Contents/Resources/$game/gamedata/shaders/gl/shadow.h"
    grep -q 'mac_tree_rows' "Contents/Resources/$game/gamedata/shaders/gl/shadow_direct_tree.vs"
    # Older builds use a fixed-size uniform array. A larger CPU batch needs
    # both the animated and the still shader to honor the engine's capacity.
    if [[ "$build" -ge 5 ]] || grep -q 'XR_MAC_DETAIL_BATCH' "Contents/Resources/$game/gamedata/shaders/gl/deffer_detail_w_flat.vs"; then
        for variant in s w; do
            if [[ "$build" -ge 17 ]]; then
                grep -Fq 'readonly buffer XRDetailRows' \
                    "Contents/Resources/$game/gamedata/shaders/gl/deffer_detail_${variant}_flat.vs"
            fi
            grep -Fq 'array[XR_MAC_DETAIL_BATCH * 4]' \
                "Contents/Resources/$game/gamedata/shaders/gl/deffer_detail_${variant}_flat.vs"
        done
    fi
    config=configs
    if [[ "$game" == soc ]]; then config=config; fi
    grep -Eq "^game_mode[[:space:]]*=[[:space:]]*$game[[:space:]]*$" "Contents/Resources/$game/gamedata/$config/openxray.ltx"
done
if [[ -n "$(find . \( -type l -o -iname '*.db*' -o -iname '*.xdb*' -o -iname '*.exe' -o -iname '*.dll' -o -iname '*.sav' -o -iname '*.scop' -o -name user.ltx -o -iname '*.7z' -o -iname 'level_weathers.script' -o -iname '*.dds' \) -print -quit)" ]]; then
    echo 'Unexpected game files or symlinks in bundle' >&2
    exit 1
fi
