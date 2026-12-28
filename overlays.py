#!/usr/bin/env python3
"""Copy the overlay pages to the folder OBS reads them from, with today's topic in them.
With --stream they also get the badges for viewers, with the streaming profile's delay.

Usage (from WSL; launch.sh runs it):
    python3 overlays.py [--stream] [SETTINGS]   # a folder or JSON file from broadcast.py
    python3 overlays.py --background   # redraw background.png from background.html
    OVERLAYS_DIR=/some/folder python3 overlays.py
"""
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

SOURCE = Path(__file__).resolve().parent / "overlays"
TARGET = Path(os.environ.get("OVERLAYS_DIR", "/mnt/d/Streams/Overlays"))
LIVE = Path(os.environ.get("OBS_CONFIG", "/mnt/c/Users/T-800/AppData/Roaming/obs-studio"))
NO_TOPIC = "Live (vibe-)coding and experiments"
EDGE = "/mnt/c/Program Files (x86)/Microsoft/Edge/Application/msedge.exe"


def topic(settings):
    if not settings:
        return NO_TOPIC
    drive = re.match(r"^([A-Za-z]):[\\/](.*)", settings)
    if drive:
        settings = f"/mnt/{drive[1].lower()}/" + drive[2].replace("\\", "/")
    path = Path(settings)
    if path.is_dir():
        path /= "broadcast.json"
    try:
        return json.loads(path.read_text(encoding="utf-8-sig"))["title"]
    except (OSError, ValueError, KeyError):
        sys.exit(f"No broadcast title in {path}")


def stream_delay():
    """Seconds viewers are behind, from the streaming profile. Read by hand: the file holds
    the YouTube login, so no parser's error message may quote it."""
    ini = LIVE / "basic/profiles/YouTube_Streaming/basic.ini"
    values, section = {}, ""
    try:
        for line in ini.read_text(encoding="utf-8-sig").splitlines():
            if line.startswith("["):
                section = line
            elif section == "[Output]":
                key, _, value = line.partition("=")
                values[key] = value
        return int(values.get("DelaySec", 20)) if values.get("DelayEnable") == "true" else 0
    except (OSError, ValueError):
        print("Could not read the stream delay: no delay badge.", file=sys.stderr)
        return 0


def windows_path(path):
    return subprocess.check_output(["wslpath", "-w", str(path)], text=True).strip()


def draw_background():
    """Photograph background.html with a windowless Edge and keep the picture in the repo."""
    shutil.copytree(SOURCE, TARGET, dirs_exist_ok=True)
    picture, profile = TARGET / "background.png", TARGET / "edge-profile"
    picture.unlink(missing_ok=True)
    page = "file:///" + windows_path(TARGET / "background.html").replace("\\", "/")
    subprocess.run([EDGE, "--headless", "--disable-gpu", "--hide-scrollbars",
                    "--force-device-scale-factor=1", "--window-size=2560,1440",
                    "--virtual-time-budget=3000", "--allow-file-access-from-files",
                    f"--user-data-dir={windows_path(profile)}",
                    f"--screenshot={windows_path(picture)}", page],
                   capture_output=True, timeout=60)
    # Edge can return before the picture is on disk.
    for _ in range(60):
        if picture.exists() and picture.stat().st_size:
            break
        time.sleep(0.5)
    else:
        sys.exit("Edge did not produce the picture.")
    time.sleep(1)
    shutil.copyfile(picture, SOURCE / "background.png")
    shutil.rmtree(profile, ignore_errors=True)
    print(f"Drew {SOURCE / 'background.png'}")


def main():
    if sys.argv[1:] == ["--background"]:
        return draw_background()
    arguments = [a for a in sys.argv[1:] if a != "--stream"]
    info = {"title": topic(arguments[0] if arguments else "")}
    if "--stream" in sys.argv:
        info |= {"live": True, "delay": stream_delay()}
    shutil.copytree(SOURCE, TARGET, dirs_exist_ok=True)
    (TARGET / "stream-info.js").write_text(
        f"window.STREAM = {json.dumps(info)};\n", encoding="utf-8")
    print(f"Overlays ready: {info['title']}")


if __name__ == "__main__":
    main()
