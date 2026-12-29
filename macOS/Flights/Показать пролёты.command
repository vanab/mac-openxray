#!/bin/bash
# Finder shortcut for explicit fullscreen playback only.
set -euo pipefail
cd "$(dirname "$0")"
exec /usr/bin/python3 -B ./show.py "$@"
