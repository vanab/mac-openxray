"""Exercise the developer tool with two stub executables and no game data."""
import os
import struct
import subprocess
import tempfile
from pathlib import Path

MEASURE = Path(__file__).resolve().parents[1] / '.build' / 'measure'
STUB = r'''#!/bin/bash
set -eu
grep -qx 'vid_mode 3840x2160' _appdata_/user.ltx
echo 'Selected renderer: renderer_r4'
echo 'Mac render resolution 3840x2160'
if [[ "$*" == *"-mac_flight"* ]]; then
    grep -qx 'XRFLIGHT1 l01_escape 4' flight.txt
    echo 'shot,clock_ms,frame,update,render,extra' > flight.csv
    for i in 0 1 2 3; do echo "$i,0,9000,0,0,0" >> flight.csv; done
else
    test -s _appdata_/savedgames/benchmark.sav
    printf 'frame,update,render\n12000,1,1\n' > frames.csv
fi
'''


def put(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    game, app, kit = root / 'Game', root / 'Mock.app', root / 'External tools'
    save, report = root / 'test.sav', root / 'report.csv'
    put(save, b'\xff' * 32)
    for suffix in '0123456789abcd':
        put(game / ('gamedata.db' + suffix), struct.pack('<IIIIB', 0, 0, 1, 1, 5))
    soc = app / 'Contents/Resources/soc'
    for name in ['fsgame.ltx', 'gamedata/shaders/gl/common.h', 'gamedata/config/openxray.ltx']:
        put(soc / name, b'')
    put(soc / 'flight.txt', b'XRFLIGHT1 l01_escape 4\n')

    visible = app / 'Contents/Helpers/OpenXRay Game.app/Contents/MacOS/xr_3da'
    private = kit / 'runtime/MacOS/xr_3da'
    put(visible, (STUB + '''
[[ "$*" == *"-mac_showbench"* || "$*" == *"-mac_showflight"* ]]
[[ -z "${OPENXRAY_BENCH_SURFACE:-}" && -z "${SDL_MAC_BACKGROUND_APP:-}" ]]
echo "fullscreen 1, focus 1"
echo "Mac show finished. 3840x2160, hidden 0, focus 1, grabbed 0"
''').encode())
    put(private, (STUB + '''
[[ "$*" == *"-mac_bench"* && "$OPENXRAY_BENCH_SURFACE" == 3840x2160 && "$SDL_MAC_BACKGROUND_APP" == 1 ]]
echo "Mac offscreen surface 3840x2160"
echo "Mac benchmark finished. 3840x2160 offscreen, hidden 1, focus 0, grabbed 0"
''').encode())
    for executable in (visible, private):
        executable.chmod(0o700)

    for flags, valid in [([], False), (['--offscreen', root / 'missing'], False),
                         (['--offscreen', kit], True), (['--fullscreen'], True)]:
        for extra in ([save], []):
            command = [MEASURE, *flags, app, 'soc', game, 'metal', '2160', report, *extra]
            result = subprocess.run(command, capture_output=True, text=True, timeout=10,
                                    env=dict(os.environ, OPENXRAY_BENCH_SURFACE='ignore', SDL_MAC_BACKGROUND_APP='ignore'))
            assert (result.returncode == 0) == valid, (command, result.stderr, result.stdout)
            assert ('Engine PID' in result.stdout) == valid
            assert report.exists() == valid and save.read_bytes() == b'\xff' * 32
            if valid:
                report.unlink()

print('Visible and offscreen tool selection, save copies and flight setup passed')
