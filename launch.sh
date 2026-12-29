#!/usr/bin/env bash
# Start OBS with a profile and a starting scene. Used by recording.sh and streaming.sh.
# Usage: launch.sh PROFILE [SETTINGS] [SCENE]
# SETTINGS is a folder or JSON file from broadcast.py: Manage Broadcast opens pre-filled.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)

obs_dir=${OBS_DIR:-'D:\Soft\obs-studio\bin\64bit'}
collection='Founder Live 1440p'
profile=$1
shift
settings=
if [[ ${1:-} == *.json || -d ${1:-} || ${1:-} == [A-Za-z]:* ]]; then
    settings=$1
    shift
    if [[ $profile != 'YouTube Streaming' ]]; then
        echo "Broadcast settings only work with ./streaming.sh." >&2
        exit 1
    fi
fi
scene=${1:-02 - Talk}

# A second copy would not switch the running one, so stop here.
if tasklist.exe /FI "IMAGENAME eq obs64.exe" | grep -q obs64.exe; then
    echo "OBS is already running. Close it first." >&2
    exit 1
fi

# Written now, while OBS is closed: it would overwrite them on exit.
if [[ -n $settings ]]; then
    python3 -I "$here/broadcast.py" apply "$settings"
fi

# OBS remembers a muted mic across restarts, so set it before OBS reads the file: off when
# starting on Privacy or Starting, on for any other scene.
config=${OBS_CONFIG:-/mnt/c/Users/T-800/AppData/Roaming/obs-studio}
python3 -I - "$config/basic/scenes/${collection// /_}.json" "$scene" <<'PY'
import json, sys
from pathlib import Path

path = Path(sys.argv[1])
data = json.loads(path.read_text(encoding="utf-8-sig"))
mute = any(name in sys.argv[2] for name in ("Privacy", "Starting"))
changed = [s for s in data["sources"]
           if s["id"] == "wasapi_input_capture" and s.get("muted", False) != mute]
for source in changed:
    source["muted"] = mute
    print(f"{source['name']} " + ("muted for this starting scene." if mute else "was muted, switched on."))
if changed:
    path.write_bytes(json.dumps(data, ensure_ascii=False, indent=4).encode())
PY

# The overlay pages, with today's topic and, for a stream, the badges for viewers. A failure
# here should not stop OBS from starting.
stream=
[[ $profile != 'YouTube Streaming' ]] || stream=--stream
python3 -I "$here/overlays.py" ${stream:+"$stream"} "$settings" || echo "The overlay pages were not updated." >&2

# The browser the Browser scene shows. Opened before OBS, so it is there to be placed.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(wslpath -w "$here/open_chrome.ps1")" ||
    echo "Could not open the stream browser; run open_chrome.ps1 yourself." >&2

# A Windows restart or replugging resets the webcam, so it is set on every start.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(wslpath -w "$here/set_camera.ps1")" ||
    echo "Set the camera yourself: Properties > Configure Video." >&2

# For streams: the checklist and YouTube Studio, in Edge, which no scene captures. Opened
# before OBS, so the window is already there to be placed when OBS starts.
if [[ $profile == 'YouTube Streaming' ]]; then
    checklist=$(wslpath -w "$here/.claude/skills/stream-prep/checklist.html")
    powershell.exe -NoProfile -Command \
        "Start-Process msedge.exe -ArgumentList '--new-window', '\"${checklist//\'/\'\'}\"', 'https://studio.youtube.com/'" ||
        echo "Could not open Edge; open the checklist yourself." >&2
fi

# Files the recordings into a folder once OBS closes.
organize=$(wslpath -w "$here/organize.ps1")
organize_args="-NoProfile -ExecutionPolicy Bypass -File \"$organize\""
if [[ -n $settings ]]; then
    folder=$settings
    [[ $folder == [A-Za-z]:* ]] || folder=$(wslpath -w "$folder")
    organize_args+=" -Settings \"${folder%\\}\""
fi

# Moves the camera's White Balance with the daylight while OBS runs.
camera_args="-NoProfile -ExecutionPolicy Bypass -File \"$(wslpath -w "$here/set_camera.ps1")\""

args="--profile \"$profile\" --collection \"$collection\" --scene \"$scene\""
# Start through PowerShell so OBS stays open when this terminal closes.
# Scene names must be plain ASCII: OBS garbles other characters in its options.
# The microphone's NVIDIA noise removal is found through a variable that WSL may not have yet,
# and without it OBS lets the mic through unfiltered, so read it from Windows.
powershell.exe -NoProfile -Command \
    "\$env:NVAFX_SDK_DIR = [Environment]::GetEnvironmentVariable('NVAFX_SDK_DIR', 'Machine')
     if (-not \$env:NVAFX_SDK_DIR) { 'WARNING: NVIDIA Audio Effects SDK not found, the mic has no noise removal.' }
     \$obs = Start-Process '$obs_dir\\obs64.exe' -WorkingDirectory '$obs_dir' -ArgumentList '${args//\'/\'\'}' -PassThru
     Start-Process powershell.exe -WindowStyle Hidden -ArgumentList ('${organize_args//\'/\'\'} -ObsPid ' + \$obs.Id)
     Start-Process powershell.exe -WindowStyle Hidden -ArgumentList ('${camera_args//\'/\'\'} -ObsPid ' + \$obs.Id)"

echo "Starting OBS: $profile, scene $scene"

if [[ -n $settings ]]; then
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(wslpath -w "$here/open_broadcast.ps1")" ||
        echo "OBS is running; open Manage Broadcast yourself." >&2
fi
