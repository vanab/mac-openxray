# Measuring OpenXRay on Apple silicon

[Results](../../README.md#4k-avg-fps-on-apple-m2-max) · [Frame counts and elapsed time](m2-max.csv) · [Build instructions](../README.md#build-from-source)

## Test conditions

We ran one 12-second panorama per game and renderer setting on the same MacBook Pro.
All nine passes used the native arm64 engine, the classic game archives and a
private copy of the same save for each game. NPCs and the A-Life simulation
remained active. The game kept the weather and time from each save.

| Game | Scene | Weather | Approx. game time |
| --- | --- | --- | --- |
| Shadow of Chernobyl 1.0006 | Cordon, above the trader’s bunker | Default cycle | 05:33 |
| Clear Sky 1.5.10 | Great Swamps, Clear Sky base | Clear sunrise | 06:37 |
| Call of Pripyat 1.6.02 | Zaton, outside Skadovsk | Cloudy | 09:33 |

- Apple M2 Max with 12 CPU cores, 38 GPU cores and 32 GB of unified memory.
  macOS 27.2.1 (26B131), AC power, Low Power Mode off.
- Fullscreen on the built-in 120 Hz display. The engine renders at a fixed
  3840 × 2160 and scales the image to fit the display. macOS reported Game
  Mode enabled for each run.
- Maximum (Extreme), extended view distance, grass shadows and sun shafts
  enabled. The weather controls shaft visibility. VSync and the frame cap
  were off. Audio and the FPS overlay were disabled. No video was recorded.
- `metal` uses Metal R4 with tessellation, `metal-no-tess` disables
  tessellation on the same renderer, and `opengl` uses OpenGL R3.

The camera starts 8 metres above the saved viewpoint and turns 360° in
12 seconds. The first 3 seconds after loading are excluded. Each result is
`1000 × counted frames / sum of frame intervals in ms`, rounded once to one
decimal place. The engine measures frame completions, so AVG FPS can exceed
the panel refresh rate. These short runs sample the scenes above. Other areas,
weather, fights and background tasks can change performance substantially.

## Run a pass

Build the app from this branch. From the repository root, substitute paths
to your own classic installation and save.

```sh
make -C macOS measure
macOS/.build/measure --fullscreen macOS/dist/OpenXRay.app soc \
  "/path/to/Shadow of Chernobyl" metal 2160 /tmp/cordon-metal.csv \
  "/path/to/cordon.sav"
```

Use `soc`, `cs` or `cop` with a save from the matching game. Select a fresh
output filename for each pass. The tool copies the save into a temporary
profile, checks the renderer and render resolution, writes frame intervals in
milliseconds and prints AVG FPS. For a comparison, vary only the renderer
setting and keep the save and display mode fixed.

- Fullscreen requires `2160` and uses the built-in display if available.
  Verify Game Mode in macOS. Press Escape or switch apps to cancel.
- Omitting the save selects four 9-second scenery flyovers without a live
  campaign. Keep these results separate from the panoramas above.

## Offscreen measurements for developers

Starting with build 19 the launcher and the game in the installer have no
background FPS test. The measurement tool requires an explicit display mode.
For an offscreen run, build FlightBench and supply its directory. The tool
uses the separate engine from FlightBench and the app's game resources.

```sh
make -C macOS flights measure
macOS/.build/measure --offscreen macOS/dist/FlightBench macOS/dist/OpenXRay.app soc \
  "/path/to/Shadow of Chernobyl" metal 2160 /tmp/cordon-offscreen.csv \
  "/path/to/cordon.sav"
```

Offscreen mode accepts `1080`, `1440` or `2160`. It skips display presentation
and changes the workload. Compare these results only with other offscreen runs.
