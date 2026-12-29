#!/bin/bash
# Run only diagnostics. No transition into the game or an onscreen launcher.
source "$(dirname "$0")/env.sh"
binary="$APP/Contents/MacOS/OpenXRay"
export SDL_MAC_BACKGROUND_APP=1 ALSOFT_DRIVERS=null
for game in soc cs cop; do
    OPENXRAY_METAL=0 "$binary" --diagnose "$game"
    OPENXRAY_METAL=1 "$binary" --diagnose "$game"
done
if [[ -n "${CLEAR_SKY_ROOT:-}" ]]; then
    "$binary" --check cs "$CLEAR_SKY_ROOT"
fi
if [[ -n "${SHADOW_OF_CHERNOBYL_ROOT:-}" ]]; then
    "$binary" --check soc "$SHADOW_OF_CHERNOBYL_ROOT"
fi
if [[ -n "${CALL_OF_PRIPYAT_ROOT:-}" ]]; then
    "$binary" --check cop "$CALL_OF_PRIPYAT_ROOT"
fi
