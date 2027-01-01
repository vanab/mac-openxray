# OpenXRay for Mac

[Русский](README.ru.md) · [Project overview](../README.md)

Version 1.3.1 (20) targets Apple silicon Macs running macOS 14 or later.
You need the original retail files of at least one classic game. The engine
and launcher include no commercial game archives, saves or third-party mods.

## Install the application

[Installer (PKG)](https://github.com/vanab/mac-openxray/releases/download/macos-v1.3.1/OpenXRay-1.3.1-macOS-arm64.pkg) · [Portable app (ZIP)](https://github.com/vanab/mac-openxray/releases/download/macos-v1.3.1/OpenXRay-macOS-arm64.zip) · [Checksums and release notes](https://github.com/vanab/mac-openxray/releases/tag/macos-v1.3.1)

1. Quit the standard OpenXRay launcher and game.
2. Open `OpenXRay-1.3.1-macOS-arm64.pkg`. The per-user installer targets
   `~/Applications/OpenXRay.app`. Alternatively, unzip the app archive and
   copy the application into your user Applications folder.
3. Open OpenXRay. The globe in the upper right switches the launcher between
   English, Russian, Ukrainian, German, Polish and the system preference.
4. Choose a game and point the launcher to a classic installation, or import
   your offline GOG installer. Click **Check**, then **Play**.

The current build uses local ad hoc signatures. The package is unsigned and
has not been notarized. You can build your own copy using the steps below.
Check a local package against its companion SHA-256 file in the same directory.

```sh
shasum -a 256 -c OpenXRay-1.3.1-macOS-arm64.pkg.sha256
```

## Add an installed game

Drag the game folder into the launcher or click **Choose**. The original files
remain where they are. Folder names may contain spaces and non-Latin characters.
The launcher can also find common Steam, GOG and CrossOver installations.

| Game | Classic version | Select a folder containing |
| --- | --- | --- |
| Shadow of Chernobyl | 1.0006 | All 14 files from `gamedata.db0` through `gamedata.dbd` |
| Clear Sky | 1.5.10 | `levels` and `resources` with the original .db archives |
| Call of Pripyat | 1.6.02 | `levels` and `resources` with the original .db archives |

Enhanced Edition has a different data layout. Shadow of Chernobyl support is
experimental. Testing covers single-player scenarios and does not establish
that all campaigns, saves from other engines or multiplayer work.

## Import an offline GOG installer

Choose the matching game first. Click **GOG…** or drop the setup file onto the
window. Keep all parts together under their original names. Confirm the language
where available and the destination. Only import media from a trusted source.

| Game | Supported classic GOG layout | Game language |
| --- | --- | --- |
| Shadow of Chernobyl | 2.1.0.10 setup .exe with its -1.bin | Determined by the installer |
| Clear Sky | `setup_stalker_cs_2.1.0.10.exe` and -1.bin, or select the first .bin directly | English, Russian, German or Polish |
| Call of Pripyat | 2.1.0.17 setup .exe with -1.bin and -2.bin | English, Russian, Ukrainian, German or Polish |

The app includes its own copies of innoextract and unar. It reads the Windows
installer as data. No Wine, Windows tools, Python or Homebrew are needed at
runtime. The launcher extracts selected databases into a temporary directory
on the destination volume. It checks Inno Setup sizes and checksums where
available and validates the X-Ray database layout for all three games.
It publishes a new folder only after verification and refuses to overwrite
an existing directory. The cancel button removes the temporary import.

The default destination is `~/Games/STALKER <English title>`. Changing launcher
language leaves existing game text and audio alone. To use an existing
installation in a different language, select its folder.

## Play and troubleshoot

- **Metal R4** is the default on supported hardware. Tessellation can be toggled
  independently. **OpenGL R3** remains available in the renderer menu.
- **Maximum** selects the Extreme preset at launch, either at 60 FPS or uncapped.
  Actual frame rates depend on the hardware and scene. Select **In-game
  settings** under **Graphics** to adjust quality in the game. Select it under
  **Display** as well to keep the game's saved resolution and window mode.
  Other display modes retain the launcher scale or fixed 4K (3840 × 2160).
- The **Check** menu offers a windowed flythrough. **Show FPS** controls the
  in-game counter. Background benchmarks are available separately to developers.
- **Profile** opens settings, logs and saves for this game under
  `~/Library/Application Support/OpenXRay/`. The subdirectories are `soc`, `cs`
  and `cop`. When switching engines or editions, back up your saves first.
- **Check** tests the engine and, when selected, the game archives. If the check
  fails, inspect the log in the launcher and confirm the classic version.
- To uninstall the app, remove `~/Applications/OpenXRay.app`. Game data and
  profiles are separate and remain on disk.

## Performance

See [4K AVG FPS on an M2 Max](../README.md#4k-avg-fps-on-apple-m2-max) for
the three classic games and [how to repeat the comparison](docs/Performance.md)
with a copy of your own save.

## Build from source

Install full Xcode with Swift 6 and the macOS SDK, Git, CMake, Ninja and
pkg-config. The tested toolchain used Xcode 27.3 and CMake 4.5.1. The first
build needs network access for pinned submodules and dependency archives.
Start in a Git checkout so the build can initialize those submodules.

```sh
git clone --branch macos-v1.3.1 https://github.com/vanab/mac-openxray.git
cd mac-openxray
brew install cmake ninja pkgconf
JOBS=4 make -C macOS installer
make -C macOS test
make -C macOS verify
```

The build uses the engine in this checkout. It applies the LuaJIT changes to
a private copy and builds dependencies below `macOS/.build`. The application,
ZIP, package and SHA-256 files are written to `macOS/dist`. No target installs
the result automatically.

| Target in the macOS directory | Purpose |
| --- | --- |
| `make package` | Build the portable app and ZIP |
| `make installer` | Build, expand and verify the package and its allowed installation domain |
| `make test` | Check launcher state, localizations, import fixtures and engine regressions |
| `make preview` | Render the launcher and import dialog in all five languages off screen |
| `make metal-test` | Exercise Metal draws and pixel readback without a visible window |
| `make measure` | Build the frame timing tool without launching a game |
| `make smoke` | Run engine diagnostics in both renderers for all three games |

Use `macOS/dist/OpenXRay.app/Contents/MacOS/OpenXRay --help` for CLI options.
For example, use `--diagnose cs` to check the engine without game data.

## Credits and redistribution

This unofficial port builds on [OpenXRay](https://github.com/OpenXRay/xray-16)
and the work of its contributors. See [the project terms](../License.txt),
[Shadow of Chernobyl credits](Compatibility/soc/NOTICE.txt) and
[import helper notices](Compatibility/Unpackers.txt).
The app includes license texts in `Contents/Resources/Licenses`.
Dependency archives and hashes are listed in [sources.lock](scripts/sources.lock)
and [gog.lock](scripts/gog.lock). The helper build script records the sources,
patch order and compiler settings. Retain the corresponding third-party notices
and sources when distributing binaries.
