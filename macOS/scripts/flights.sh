#!/bin/bash
# Stage a separate background CLI. This target never installs or launches the game app.
source "$(dirname "$0")/env.sh"
mkdir -p "$ROOT/dist"
name=FlightBench
stage="$(mktemp -d "$BUILD/flight-build.XXXXXXXX")"
trap 'if [[ "$stage" == "$BUILD"/flight-build.* ]]; then /bin/rm -r -- "$stage"; fi' EXIT
runtime="$stage/$name/runtime"
mkdir -p "$runtime/Resources"
./scripts/stage.sh "$stage/engine" "$BUILD/native-flightbench/bin/xr_3da"
LC_ALL=C grep -aFq 'Offscreen window invariant failed' "$stage/engine/MacOS/xr_3da"
cp -R "$stage/engine/"{MacOS,Frameworks} "$runtime/"
cp -R "$stage/engine/Resources/"{cs,Licenses,fsgame.ltx} "$runtime/Resources/"
cp Flights/*.{py,json,js,css,html,command} "$stage/$name/"
if [[ -f Flights.md ]]; then cp Flights.md "$stage/$name/README.md"; fi
chmod +x "$stage/$name/"{benchmark.py,show.py,recheck.py,"Показать пролёты.command"}
codesign --verify --strict "$runtime/MacOS/xr_3da"
xcrun lipo -verify_arch arm64 "$runtime/MacOS/xr_3da"
/usr/bin/python3 -B "$stage/$name/benchmark.py" --list > "$stage/maps.txt"
(cd "$stage" && /usr/bin/zip -qr "OpenXRay-FlightBench-arm64.zip" "$name" -x '*/.DS_Store')
if [[ -e "$ROOT/dist/$name" ]]; then
    if [[ ! -f "$ROOT/dist/$name/benchmark.py" || -L "$ROOT/dist/$name" ]]; then
        echo "Unexpected directory dist/$name" >&2
        exit 1
    fi
    # Keep the prior tool if restaging. User measurements live outside it.
    mv "$ROOT/dist/$name" "$BUILD/flight-previous-$(date +%s)-$$"
fi
mv "$stage/$name" "$ROOT/dist/"
mv "$stage/OpenXRay-FlightBench-arm64.zip" "$ROOT/dist/"
(cd "$ROOT/dist" && shasum -a 256 OpenXRay-FlightBench-arm64.zip > OpenXRay-FlightBench-arm64.zip.sha256)
