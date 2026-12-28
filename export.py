#!/usr/bin/env python3
"""Copy the live OBS settings into this repo, leaving secrets out.

Usage (from WSL, best with OBS closed so its files are up to date):
    python3 export.py
    python3 export.py --allow-new    # accept new window titles, web addresses and files
    OBS_CONFIG=/path/to/obs-studio python3 export.py
"""
import base64
import json
import os
import re
import shutil
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent
LIVE = Path(os.environ.get("OBS_CONFIG", "/mnt/c/Users/T-800/AppData/Roaming/obs-studio"))

# Whole ini sections that hold logins or browser cookies.
SECRET_SECTIONS = {"Twitch", "YouTube", "Restream", "Auth", "Panels"}
# Single keys that are secret or identify this install. LastUpdateCheck is only noise.
SECRET_KEYS = re.compile(r"token|password|secret|cookie|streamkey|guid", re.I)
NOISY_KEYS = {"LastUpdateCheck"}
SERVICE_SECRETS = ("key", "bearer_token", "username", "password")
# Scene files can hold private text in window titles and tokens in web addresses.
TITLE_KEYS = {"window", "last_window", "window_title"}
EXPLORER_TITLE = re.compile(r'("window"\s*:\s*")(?:[^"\\]|\\.)*(:CabinetWClass:explorer\.exe")')
ADDRESS = re.compile(r"(?i)\b(?:https?|wss?|rtmps?|srt)://[^\s\"'<>]+")


def read(path):
    return path.read_bytes().decode("utf-8-sig")


def clean_ini(text, found):
    out, section = [], None
    for line in text.splitlines(keepends=True):
        body = line.rstrip("\r\n")
        if body.startswith("[") and body.endswith("]"):
            section = body[1:-1]
            if section not in SECRET_SECTIONS:
                out.append(line)
            continue
        key, sep, value = body.partition("=")
        if section in SECRET_SECTIONS or (sep and SECRET_KEYS.search(key)):
            if re.search(r"token|password|secret|cookie|key|guid|uuid", key, re.I):
                found.add(value)
            continue
        if key not in NOISY_KEYS:
            out.append(line)
    return "".join(out)


def clean_service(text, found):
    data = json.loads(text)
    for name in SERVICE_SECRETS:
        if data.get("settings", {}).get(name):
            found.add(data["settings"][name])
            data["settings"][name] = ""
    return json.dumps(data, indent=4)


def strings(node):
    if isinstance(node, dict):
        node = list(node.values())
    if isinstance(node, list):
        for item in node:
            yield from strings(item)
    elif isinstance(node, str):
        yield node


def titles_and_addresses(node, key=None):
    if isinstance(node, dict):
        for name, item in node.items():
            yield from titles_and_addresses(item, name)
    elif isinstance(node, list):
        for item in node:
            yield from titles_and_addresses(item, key)
    elif isinstance(node, str):
        if key in TITLE_KEYS and node:
            yield node
        else:
            yield from ADDRESS.findall(node)


def wsl_path(windows_path):
    drive, rest = windows_path[0].lower(), windows_path[2:].replace("\\", "/")
    return Path(f"/mnt/{drive}{rest}")


def asset_target(windows_path):
    """assets/<path below Downloads>, or assets/<drive>/<path> for anything else."""
    path = windows_path.replace("\\", "/")
    match = re.match(r"(?i)[a-z]:/Users/[^/]+/Downloads/(.+)", path)
    return Path("assets") / (match.group(1) if match else path.replace(":", ""))


def main():
    if not (LIVE / "basic").is_dir():
        sys.exit(f"No OBS config at {LIVE}")

    found, files, assets = set(), {}, {}

    files[Path("obs/global.ini")] = clean_ini(read(LIVE / "global.ini"), found)

    for profile in sorted((LIVE / "basic/profiles").iterdir()):
        for name in ("basic.ini", "recordEncoder.json", "streamEncoder.json", "service.json"):
            source = profile / name
            if not source.exists():
                continue
            text = read(source)
            if name == "basic.ini":
                text = clean_ini(text, found)
            elif name == "service.json":
                text = clean_service(text, found)
            files[Path("obs/basic/profiles") / profile.name / name] = text

    for source in sorted((LIVE / "basic/scenes").glob("*.json")):
        # The scene switcher points this capture at whichever folder was focused.
        text = EXPLORER_TITLE.sub(r"\1No window yet\2", read(source))
        files[Path("obs/basic/scenes") / source.name] = text
        for value in strings(json.loads(text)):
            path = value.replace("\\", "/")
            # The overlay pages come from overlays/ in this repo, and the music is not ours to publish.
            ours = not any(part in path for part in ("/obs-studio/", "/Streams/Overlays/", "/Streams/Music/"))
            if re.match(r"^[A-Za-z]:/", path) and ours:
                assets[asset_target(value)] = wsl_path(value)

    for source in sorted((LIVE / "scripts").glob("*.lua")) + sorted((LIVE / "scripts").glob("*.ps1")):
        files[Path("obs/scripts") / source.name] = read(source)

    # Refuse to write anything if a secret value slipped through.
    needles = {value for value in found if len(value) >= 6}
    needles |= {base64.b64encode(value.encode()).decode() for value in needles}
    for target, text in files.items():
        if any(value in text for value in needles):
            sys.exit(f"Stopped: a secret value would end up in {target}. Nothing was written.")

    # Stop on titles, addresses and files that the repo does not have yet.
    known = set()
    for source in (REPO / "obs/basic/scenes").glob("*.json"):
        known.update(titles_and_addresses(json.loads(read(source))))
    new = set()
    for target, text in files.items():
        if target.parent == Path("obs/basic/scenes"):
            new.update(set(titles_and_addresses(json.loads(text))) - known)
    new.update(f"{source} (would be copied to {target})" for target, source in assets.items()
               if not (REPO / target).exists())
    if new and "--allow-new" not in sys.argv[1:]:
        sys.exit("Stopped, new window titles, web addresses or files in the scenes:\n  "
                 + "\n  ".join(sorted(new))
                 + "\nNothing was written. If they are safe to publish, run:"
                 + "\n  python3 export.py --allow-new")

    missing = [str(source) for source in assets.values() if not source.is_file()]
    if missing:
        sys.exit("Stopped, scene files not found:\n  " + "\n  ".join(missing))

    # Rebuild from scratch, so things deleted in OBS also disappear here.
    for folder in ("obs", "assets"):
        shutil.rmtree(REPO / folder, ignore_errors=True)
    for target, text in files.items():
        (REPO / target).parent.mkdir(parents=True, exist_ok=True)
        (REPO / target).write_bytes(text.encode("utf-8"))
    for target, source in assets.items():
        (REPO / target).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, REPO / target)

    print(f"Exported {len(files)} settings files and {len(assets)} overlay files.")


if __name__ == "__main__":
    main()
