#!/usr/bin/env bash
# Transcribe a recording with Parley: ./transcript.sh [RECORDING FOLDER OR VIDEO] [LANGUAGE]
# Without a recording it takes the newest one. Only the microphone track is used: track 1
# has the music on it.
set -euo pipefail

recordings=${RECORDINGS_DIR:-/mnt/d/Streams/Recordings}
parley=${PARLEY_DIR:-$HOME/Projects/parley}
video=${1:-$recordings}
language=${2:-en}
[[ $video != [A-Za-z]:* ]] || video=$(wslpath "$video")

if [[ -d $video ]]; then
    video=$(find "$video" -maxdepth 2 -name '*.mkv' -printf '%T@ %p\n' | sort -n | tail -1 | cut -d' ' -f2-)
fi
if [[ ! -f $video ]]; then
    echo "No recording found." >&2
    exit 1
fi

# Named after the recording's folder, which has the date and the title.
name=$(basename "$(dirname "$video")")
[[ $(dirname "$video") != "${recordings%/}" ]] || name=$(basename "${video%.*}")

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
echo "Taking the microphone track from: $video"
ffmpeg -v error -i "$video" -map 0:a:1 -c copy "$work/$name.m4a"
"$parley/transcribe.sh" "$work/$name.m4a" "$language" 1 1
