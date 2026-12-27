#!/usr/bin/env bash
# Open OBS ready to stream (does not go live).
# Optional arguments: saved broadcast settings (see broadcast.py), then the starting scene.
exec "$(dirname "$0")/launch.sh" 'YouTube Streaming' "$@"
