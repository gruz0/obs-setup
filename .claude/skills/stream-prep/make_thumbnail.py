#!/usr/bin/env python3
"""Render a 1280x720 stream thumbnail with Edge, from WSL.

Usage: make_thumbnail.py "Headline" [--kicker "LIVE BUILD"]
Writes D:\\Streams\\Thumbnails\\<date>-<headline>.png and prints its path.
"""
import argparse
import datetime
import html
import os
import re
import shutil
import subprocess
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
EDGE = os.environ.get("EDGE", "/mnt/c/Program Files (x86)/Microsoft/Edge/Application/msedge.exe")
OUT_DIR = Path(os.environ.get("THUMBNAIL_DIR", "/mnt/d/Streams/Thumbnails"))
MAX_BYTES = 2 * 1024 * 1024  # OBS refuses larger thumbnails


def windows(path):
    return subprocess.check_output(["wslpath", "-w", str(path)], text=True).strip()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("title")
    parser.add_argument("--kicker", default="LIVE")
    args = parser.parse_args()

    slug = re.sub(r"[^a-z0-9]+", "-", args.title.lower()).strip("-")[:40] or "stream"
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    out = OUT_DIR / f"{datetime.date.today()}-{slug}.png"
    out.unlink(missing_ok=True)

    temp = subprocess.check_output(
        ["powershell.exe", "-NoProfile", "-Command", "$env:TEMP"], text=True).strip()
    temp = subprocess.check_output(["wslpath", "-u", temp], text=True).strip()
    # Edge runs on Windows, so the page and its picture have to be there too.
    with tempfile.TemporaryDirectory(dir=temp, ignore_cleanup_errors=True) as work:
        work = Path(work)
        page = (HERE / "thumbnail.html").read_text(encoding="utf-8")
        page = page.replace("{{KICKER}}", html.escape(args.kicker))
        page = page.replace("{{TITLE}}", html.escape(args.title))
        (work / "page.html").write_text(page, encoding="utf-8")
        shutil.copyfile(HERE / "cat.png", work / "cat.png")
        subprocess.run(
            [EDGE, "--headless", "--disable-gpu", "--hide-scrollbars",
             "--force-device-scale-factor=1", "--window-size=1280,720",
             f"--user-data-dir={windows(work / 'profile')}",
             f"--screenshot={windows(out)}",
             "file:///" + windows(work / "page.html").replace("\\", "/")],
            check=True, capture_output=True, timeout=60)
        for _ in range(50):  # Edge may still be writing when it returns
            if out.exists() and out.stat().st_size:
                break
            time.sleep(0.2)

    if not out.exists():
        raise SystemExit("Edge did not write the thumbnail.")
    size = out.stat().st_size
    if size > MAX_BYTES:
        raise SystemExit(f"{out} is {size / 1e6:.1f} MB, over OBS's 2 MB limit.")
    print(f"{out} ({size // 1024} KB)")
    print(windows(out))


if __name__ == "__main__":
    main()
