#!/usr/bin/env python3
"""Keep YouTube broadcast settings in a folder and pre-fill OBS's dialog with them.

Usage, from WSL:
    python3 broadcast.py save DRAFT.json     # copy the settings and thumbnail to a dated folder
    python3 broadcast.py apply FOLDER        # write them where Manage Broadcast reads them

`apply` needs OBS closed: OBS overwrites its settings when it exits.
"""
import argparse
import datetime
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

LIVE = Path(os.environ.get("OBS_CONFIG", "/mnt/c/Users/T-800/AppData/Roaming/obs-studio"))
STORE = Path(os.environ.get("STREAM_SETTINGS_DIR", "/mnt/d/Videos/StreamSettings"))
PROFILE = "YouTube_Streaming"
MAX_THUMBNAIL = 2 * 1024 * 1024  # OBS refuses larger ones

PRIVACY = ("public", "unlisted", "private")
LATENCY = ("normal", "low", "ultraLow")
CATEGORIES = {
    "Film & Animation": "1", "Autos & Vehicles": "2", "Music": "10", "Pets & Animals": "15",
    "Sports": "17", "Travel & Events": "19", "Gaming": "20", "People & Blogs": "22",
    "Comedy": "23", "Entertainment": "24", "News & Politics": "25", "Howto & Style": "26",
    "Education": "27", "Science & Technology": "28", "Nonprofits & Activism": "29",
}
DEFAULTS = {
    "title": "",
    "description": "",
    "privacy": "private",
    "category": "Science & Technology",
    "made_for_kids": False,
    "latency": "normal",
    "dvr": True,
    "thumbnail": "",
}


def local_path(text):
    """Accept a Windows path (D:\\...) as well as a WSL one."""
    match = re.match(r"^([A-Za-z]):[\\/](.*)$", text)
    if match:
        return Path("/mnt") / match.group(1).lower() / match.group(2).replace("\\", "/")
    return Path(text).expanduser()


def windows_path(path):
    """D:/..., the form OBS stores."""
    match = re.match(r"^/mnt/([a-z])/(.*)$", str(path))
    if match:
        return f"{match.group(1).upper()}:/{match.group(2)}"
    return subprocess.check_output(["wslpath", "-m", str(path)], text=True).strip()


def load(source):
    """Read and check settings. The thumbnail is relative to the JSON file."""
    if source.is_dir():
        source = source / "broadcast.json"
    if not source.is_file():
        sys.exit(f"No broadcast settings at {source}")
    given = json.loads(source.read_text(encoding="utf-8-sig"))
    unknown = sorted(set(given) - set(DEFAULTS))
    if unknown:
        sys.exit(f"Unknown fields in {source}: {', '.join(unknown)}")
    settings = DEFAULTS | given

    for name, default in DEFAULTS.items():
        if not isinstance(settings[name], type(default)):
            sys.exit(f"{name} must be {'true or false' if isinstance(default, bool) else 'text'}")
    settings["title"] = settings["title"].strip()
    settings["description"] = settings["description"].replace("\r\n", "\n").strip()
    if not 1 <= len(settings["title"]) <= 100:
        sys.exit("The title must be 1 to 100 characters.")
    if len(settings["description"]) > 5000:
        sys.exit("The description is over 5000 characters.")
    if re.search(r"[<>]", settings["title"] + settings["description"]):
        sys.exit("YouTube does not accept < or > in the title or description.")
    for name, allowed in (("privacy", PRIVACY), ("latency", LATENCY), ("category", CATEGORIES)):
        if settings[name] not in allowed:
            sys.exit(f"{name} must be one of: {', '.join(allowed)}")

    thumbnail = None
    if settings["thumbnail"]:
        thumbnail = local_path(settings["thumbnail"])
        if not thumbnail.is_absolute():
            thumbnail = source.parent / thumbnail
        if not thumbnail.is_file():
            sys.exit(f"No thumbnail at {thumbnail}")
        if thumbnail.stat().st_size > MAX_THUMBNAIL:
            sys.exit(f"{thumbnail} is over OBS's 2 MB limit.")
    return settings, thumbnail


def save(draft):
    settings, thumbnail = load(draft)
    slug = re.sub(r"[^a-z0-9]+", "-", settings["title"].lower()).strip("-")[:80] or "stream"
    folder = STORE / f"{datetime.date.today()}-{slug}"
    folder.mkdir(parents=True, exist_ok=True)
    if thumbnail:
        target = folder / f"thumbnail{thumbnail.suffix.lower()}"
        if thumbnail.resolve() != target.resolve():
            shutil.copyfile(thumbnail, target)
        settings["thumbnail"] = target.name
    (folder / "broadcast.json").write_text(
        json.dumps(settings, ensure_ascii=False, indent=4) + "\n", encoding="utf-8")
    print(folder)
    print(f"Start with:  ./streaming.sh {folder}")


def escape(value):
    return value.replace("\\", "\\\\").replace("\r", "\\r").replace("\n", "\\n")


def set_keys(text, section, values):
    """Set keys in one ini section and leave every other line as it was."""
    lines = text.split("\n")
    if f"[{section}]" not in lines:
        sys.exit("Connect the YouTube account in OBS first (Settings > Stream).")
    start = lines.index(f"[{section}]") + 1
    end = next((i for i in range(start, len(lines)) if lines[i].startswith("[")), len(lines))
    body = [line for line in lines[start:end] if line.partition("=")[0] not in values]
    while body and not body[-1]:
        body.pop()
    body += [f"{key}={escape(value)}" for key, value in values.items()]
    return "\n".join(lines[:start] + body + [""] + lines[end:])


def apply(source):
    settings, thumbnail = load(source)
    ini = LIVE / "basic/profiles" / PROFILE / "basic.ini"
    if not ini.is_file():
        sys.exit(f"No OBS profile at {ini}")
    flag = lambda value: "true" if value else "false"
    values = {
        "Title": settings["title"],
        "Description": settings["description"],
        "Privacy": settings["privacy"],
        "CategoryID": CATEGORIES[settings["category"]],
        "Latency": settings["latency"],
        "MadeForKids": flag(settings["made_for_kids"]),
        "DVR": flag(settings["dvr"]),
        # For a broadcast that starts now, OBS forces both of these on anyway.
        "AutoStart": "true",
        "AutoStop": "true",
        "ScheduleForLater": "false",
        "Projection": "rectangular",
        "ThumbnailFile": windows_path(thumbnail) if thumbnail else "",
        "RememberSettings": "true",
    }
    # The file has a BOM and holds the login: replace it in one step.
    text = ini.read_bytes().decode("utf-8-sig").replace("\r\n", "\n")
    temporary = ini.with_name("basic.ini.new")
    temporary.write_bytes(set_keys(text, "YouTube", values).encode("utf-8-sig"))
    os.replace(temporary, ini)
    print(f"Manage Broadcast is pre-filled: {settings['title']} ({settings['privacy']})")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("command", choices=("save", "apply"))
    parser.add_argument("path", help="a settings JSON file, or for apply its folder")
    args = parser.parse_args()
    {"save": save, "apply": apply}[args.command](local_path(args.path))


if __name__ == "__main__":
    main()
