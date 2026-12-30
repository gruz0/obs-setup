#!/usr/bin/env python3
"""Make a vertical Short from a stream recording: title, camera, captions, mic only.

    ./make_short.py SPEC.json

SPEC.json (only the first three are required):
{
  "recording": "/mnt/d/Streams/Recordings/<folder>",
  "title": "Two words that hook",
  "ranges": [[605.35, 612.35], [617.80, 622.03]],   seconds of the recording to keep
  "subtitle": "a short second line",
  "name": "my-short",                        file name, default: the title
  "fix": {"Say 42": "Say42"},       caption corrections
  "camera": [424, 424, 2035, 904],   width, height, x, y of the small camera (bottom right)
  "out": "/some/folder"                      default: <recording>/pieces
}

The recording needs a Parley transcript first (./transcript.sh). Set PARLEY_DIR if Parley is
not in ~/Projects/parley.
The camera crop is wrong if the camera was moved to the top corner or the big one was on.
"""
import glob
import json
import os
import shutil
import subprocess
import sys
import tempfile

FONT, FONT_FILE = "Segoe UI Black", "/mnt/c/Windows/Fonts/seguibl.ttf"
CREAM, AMBER, INK, INK_RGB = "&H00D5EDF8", "&H005CACE4", "&H00181A19", "0x191a18"


def probe(*args):
    return subprocess.run(["ffprobe", "-v", "error", *args], check=True,
                          capture_output=True, text=True).stdout.strip()


def clock(t):
    return f"{int(t // 3600)}:{int(t % 3600 // 60):02}:{t % 60:05.2f}"


if len(sys.argv) != 2:
    sys.exit(__doc__)
spec = json.load(open(sys.argv[1]))
recording = spec["recording"].rstrip("/")
folder = os.path.basename(recording)
videos = glob.glob(glob.escape(recording) + "/*.mkv")
parley = os.environ.get("PARLEY_DIR") or os.path.expanduser("~/Projects/parley")
transcripts = glob.glob(glob.escape(f"{parley}/transcripts/{folder}") + "/*.json")
if not videos:
    sys.exit(f"No .mkv in {recording}")
if not transcripts:
    sys.exit(f"No transcript for '{folder}': run ./transcript.sh first.")
source = videos[0]
words = [w for s in json.load(open(transcripts[0]))["segments"]
         for w in s.get("words", []) if "start" in w]

work = tempfile.mkdtemp(prefix="short-")     # no spaces, so ffmpeg's filter can take the path
shutil.copy(FONT_FILE, work)

# Captions: up to three words at a time, breaking at punctuation and pauses.
events, offset = [], 0.0
for a, z in spec["ranges"]:
    inside = [w for w in words if w["start"] >= a - 0.05 and w["end"] <= z + 0.05]
    chunks, group = [], []
    for i, w in enumerate(inside):
        group.append(w)
        following = inside[i + 1] if i + 1 < len(inside) else None
        if (not following or len(group) == 3 or w["word"][-1] in ".?!,"
                or following["start"] - w["end"] > 0.4):
            chunks.append(group)
            group = []
    for i, chunk in enumerate(chunks):
        start = chunk[0]["start"] - a + offset
        end = (chunks[i + 1][0]["start"] if i + 1 < len(chunks) else z) - a + offset
        text = " ".join(w["word"] for w in chunk)
        events.append([max(0, start), end, text])
    offset += z - a
total = offset

# A correction may span two captions, so report any that matched nothing.
for wrong, right in spec.get("fix", {}).items():
    hits = [e for e in events if wrong in e[2]]
    for e in hits:
        e[2] = e[2].replace(wrong, right)
    if not hits:
        print(f"Note: '{wrong}' is in no single caption; fix a shorter piece of it.")

lines = [f"Dialogue: 0,{clock(s)},{clock(e)},Cap,,0,0,0,,{t}" for s, e, t in events]
for style, y, text in [("Title", 230, spec["title"]), ("Sub", 350, spec.get("subtitle", "")),
                       ("Brand", 1755, ">_ MOSTLY SHIPPING")]:
    lines.append(f"Dialogue: 0,{clock(0)},{clock(total)},{style},,0,0,0,,{{\\pos(540,{y})}}{text}")


def style(name, size, colour, align, margin):
    return (f"Style: {name},{FONT},{size},{colour},{colour},{INK},{INK},-1,0,0,0,100,100,0,0,"
            f"1,4,0,{align},90,90,{margin},1")


with open(work + "/short.ass", "w") as ass:
    ass.write("\n".join([
        "[Script Info]", "PlayResX: 1080", "PlayResY: 1920", "WrapStyle: 0", "[V4+ Styles]",
        "Format: Name,Fontname,Fontsize,PrimaryColour,SecondaryColour,OutlineColour,BackColour,"
        "Bold,Italic,Underline,StrikeOut,ScaleX,ScaleY,Spacing,Angle,BorderStyle,Outline,Shadow,"
        "Alignment,MarginL,MarginR,MarginV,Encoding",
        style("Title", 120, CREAM, 5, 0), style("Sub", 66, AMBER, 5, 0),
        style("Brand", 46, AMBER, 5, 0), style("Cap", 96, CREAM, 8, 1500),
        "[Events]", "Format: Layer,Start,End,Style,Name,MarginL,MarginR,MarginV,Effect,Text",
    ] + lines) + "\n")

crop = ":".join(str(n) for n in spec.get("camera", [424, 424, 2035, 904]))
command, graph = ["ffmpeg", "-v", "error", "-y"], []
for i, (a, z) in enumerate(spec["ranges"]):
    length = z - a
    command += ["-ss", str(a), "-t", str(length), "-i", source]
    graph.append(f"[{i}:v]setpts=PTS-STARTPTS,crop={crop}[v{i}]")
    # Track 2 is the mic alone, so the cuts don't make the music jump.
    graph.append(f"[{i}:a:1]asetpts=PTS-STARTPTS,afade=t=in:d=0.03,"
                 f"afade=t=out:st={length - 0.05}:d=0.05[a{i}]")
count = len(spec["ranges"])
graph.append("".join(f"[v{i}][a{i}]" for i in range(count)) + f"concat=n={count}:v=1:a=1[cv][ca]")
graph.append(f"[cv]scale=960:960:flags=lanczos,pad=1080:1920:60:450:color={INK_RGB},"
             f"subtitles={work}/short.ass:fontsdir={work}[v]")
# Without asetpts, loudnorm's output squeezes the audio into a quarter of the video's length.
graph.append("[ca]loudnorm=I=-14:TP=-1.5:LRA=11,"
             "aformat=sample_rates=48000:channel_layouts=stereo,asetpts=N/SR/TB[a]")

out_dir = spec.get("out", recording + "/pieces")
os.makedirs(out_dir, exist_ok=True)
out = f"{out_dir}/short - {spec.get('name', spec['title'])}.mp4"
command += ["-filter_complex", ";".join(graph), "-map", "[v]", "-map", "[a]",
            "-c:v", "libx264", "-crf", "18", "-preset", "medium", "-pix_fmt", "yuv420p",
            "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", out]
subprocess.run(command, check=True)

video = float(probe("-select_streams", "v", "-show_entries", "stream=duration", "-of", "csv=p=0", out))
audio = float(probe("-select_streams", "a", "-show_entries", "stream=duration", "-of", "csv=p=0", out))
if abs(video - audio) > 0.2:
    sys.exit(f"BROKEN: {audio:.1f} s of sound for {video:.1f} s of picture: {out}")

preview = work + "/preview.jpg"
subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", out, "-vf",
                f"fps=4/{total},scale=360:-1,tile=4x1", "-frames:v", "1", preview], check=True)
print(f"{out}\n{video:.1f} s, sound {audio:.1f} s\nPreview: {preview}")
print("Captions:", " | ".join(e[2] for e in events))
