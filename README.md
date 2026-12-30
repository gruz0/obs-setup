<p align="center">
  <a href="https://www.youtube.com/@AlexKadyrov"><img src="docs/banner.jpg" alt="Mostly Shipping with Alex Kadyrov. Building software with AI. Mostly."></a>
</p>

<h1 align="center">My opinionated OBS setup</h1>

<p align="center">One monitor, one window at a time, a webcam, and a few scripts so I can think about the code instead of OBS.</p>

<p align="center">
  <a href="https://www.youtube.com/@AlexKadyrov"><img src="https://img.shields.io/badge/YouTube-%40AlexKadyrov-FF0000?logo=youtube&logoColor=white" alt="YouTube: @AlexKadyrov"></a>
  <img src="https://img.shields.io/badge/OBS_Studio-30.1.2-302E31?logo=obsstudio&logoColor=white" alt="OBS Studio 30.1.2">
  <img src="https://img.shields.io/badge/Windows-10_+_WSL-0078D4" alt="Windows 10 with WSL">
  <a href="LICENSE"><img src="https://img.shields.io/badge/code-MIT-E0A85A" alt="Code license: MIT"></a>
</p>

> [!WARNING]
> **I'm not a professional streamer, and some of these settings may be wrong.** This is how *I* like it, on *my* hardware, in *my* room. Take ideas from it, but don't copy a setting until you understand what it does.

![The monitor: the captured window on the left at 2560x1440, OBS in the strip on the right, status badges near the top](docs/layout.png)

<sub>The layout on a 3440x1440 monitor. The OBS window and the badges are real captures; the big area is a placeholder.</sub>

## What I stream

I build software with AI, in public. Hence *Mostly Shipping*. First up is [Say42](https://say42.com), my social post scheduler.

That shapes the scenes:

| Scene | What viewers see | When I use it |
|---|---|---|
| `01 - Privacy / Break` | A "back shortly" card with the cat, no microphone | Secrets, breaks, anything private |
| `02 - Talk` | Mostly me, on camera, next to today's title | Saying hello, explaining a decision, answering chat |
| `03 - Browser` | Chrome (`stream-chrome` only) and a small camera | Showing the product, docs, results |
| `04 - Terminal` | Windows Terminal (`stream-tmux` only) and a small camera | Writing code with AI agents |
| `05 - Files` | File Explorer or Photos and a small camera | Looking through screenshots from test runs |
| `06 - Starting` | Today's title and a 5-minute countdown | Before I start talking |
| `07 - Ending` | Me on camera and where to follow | Saying goodbye |

<table>
<tr>
<td width="50%"><img src="docs/scene-talk.jpg" alt="The camera on the left, today's title and links on the right"><br><sub>Talk</sub></td>
<td width="50%"><img src="docs/scene-starting.jpg" alt="Today's title, a countdown, links and the cat"><br><sub>Starting</sub></td>
</tr>
<tr>
<td width="50%"><img src="docs/scene-browser.jpg" alt="say42.com in the stream browser with a small camera in the corner"><br><sub>Browser</sub></td>
<td width="50%"><img src="docs/scene-terminal.jpg" alt="A terminal showing this repo's commits with a small camera in the corner"><br><sub>Terminal</sub></td>
</tr>
<tr>
<td width="50%"><img src="docs/scene-privacy.jpg" alt="A Back shortly card with the cat"><br><sub>Privacy / Break</sub></td>
</tr>
</table>

**Why capture single windows?** Each is captured on its own, never the whole screen, so notifications, other apps and OBS itself stay out of the picture. Whatever is *inside* those windows still shows, including tabs, bookmarks, terminal output, and in File Explorer the folder path, drive names and sidebar, and in Photos the file name.

The Files scene shows only a File Explorer or Photos window you have focused. Focusing any folder or picture switches to it, so use Privacy before opening a private one. Close or minimise that window and OBS goes back to the last Browser or Terminal scene.

**Why `stream-tmux`?** My everyday terminal has history, autosuggestions and work in it, so OBS only captures a window titled `stream-tmux`: a separate tmux server whose shells start with no history. The Terminal scene stays empty for any other terminal, and goes empty when that window stops being `stream-tmux`. Keep it in its own window, not a tab. In `~/.zshrc`:

```sh
stream-tmux() {
  if [[ -n $TMUX ]]; then
    print -u2 "stream-tmux: run this outside tmux"
    return 1
  fi
  # A session left from before still holds its commands and output.
  if tmux -L stream has-session 2>/dev/null; then
    if read -q "?A stream session is still running. Close it and start empty? [y/N] "; then
      print
      # Wait for the old server to exit, or the new one fails to start.
      local server=$(tmux -L stream display -p '#{pid}')
      tmux -L stream kill-server
      while kill -0 $server 2>/dev/null; do sleep 0.1; done
    else
      print
      tmux -L stream attach
      return
    fi
  fi
  HISTFILE=/dev/null tmux -L stream new-session \; set -g status-style 'bg=colour179,fg=black' \
    \; set -g set-titles on \; set -g set-titles-string stream-tmux
}
# Its shells must not save history, or zsh fails to lock /dev/null. Keep this below
# oh-my-zsh, which raises SAVEHIST.
[[ $HISTFILE == /dev/null ]] && SAVEHIST=0
```

**Why `stream-chrome`?** The same reason. `recording.sh` and `streaming.sh` open Chrome with its own profile, so my history, bookmarks and autofill can't appear in the address bar, and name its window `stream-chrome`, which is the only browser window OBS captures. Don't turn on Chrome sync in that profile, or all of that comes back. A second window there (Ctrl+N) isn't captured.

**Why 2560x1440 on a 3440x1440 monitor?** The windows are exactly the size of the video, so text isn't rescaled, the picture is a normal 16:9, and 880 px are left over for OBS.

## What the scripts do for me

- **Recordings file themselves.** Close OBS and the session's videos move into a folder named by date and title, with the thumbnail, broadcast settings, announcement posts and chapter marks. Nothing is deleted.
- **One command to start.** `./recording.sh` or `./streaming.sh`, each with its own profile.
- **The broadcast form fills itself.** Title, description, thumbnail and the rest come from a saved folder.
- **The title is on screen too.** The Talk and Starting pages show the title from that folder.
- **Viewers know why I answer late.** When streaming, shield-style badges show the delay, an invitation to chat and 18+: under the text on Starting, Talk and Privacy, with delay and chat in place of the name under the small camera. Recordings have none.
- **The camera sets itself.** A Windows restart resets it, so every start puts my values back, and White Balance follows the daylight while OBS runs: it changes gradually, from 07:00 to 09:00 and from 16:30 to 18:30.
- **Windows place themselves.** Chrome, Edge, Terminal, File Explorer and Photos go to 0,0 at full size, OBS takes the strip on the right.
- **Scenes follow my focus** between browser, terminal and files, but never leave Privacy, Starting or Ending on their own.
- **Music comes from OBS**, not a browser: shuffled [StreamBeats](https://streambeats.com) synthwave on every scene. It pauses once both recording and stream have stopped, and the next one starts it again.
- **Good moments are one key away.** Ctrl+Alt+B notes where you are in the video, 30 seconds back since you press late, in a `.markers.txt` next to the recording. The panel confirms it.
- **A fun fact on demand.** Ctrl+Alt+J shows one for 10 to 25 seconds, longer for longer ones, picked from `D:\Streams\fun-facts.md`, a list such as `- [ ] I once ...`. A fact that went out on a stream or recording is ticked and skipped until you untick it. You get the same card on your own screen, where viewers see it, so you can read it (turn it off in `status_badges.lua`). The panel shows how many are left. Tools > Scripts (`fun_facts.lua`) sets the file, the shortest time on screen and, if you like, one every few minutes.
- **What I'm open to, on repeat.** Lines under an `## Open to` heading in the same file take turns every 15 minutes while streaming or recording, under an "open to / founding roles" label, and are never ticked. `fun_facts.lua` sets how often.
- **The camera gets out of the way.** Ctrl+Alt+Up moves the small camera to the top right when it covers something, and back.
- **I see what the camera hides.** A dashed outline on my screen shows where viewers see the camera. It is not in the video, and clicks pass through it.
- **No detour to a far server.** YouTube's address sometimes points at a server across the world, and the upload can't keep up. During the stream delay a script asks again until it gets a near one.
- **Trouble leaves a trace.** While I'm live, the PC's load, the upload and the lost frames go into a log, so a warning from YouTube can be matched with what was happening.
- **Shortcuts stay in OBS.** Ctrl+Alt+M doesn't also type into the terminal.
- **Badges I can't miss**, so I don't talk into a muted mic, think I'm on camera when I'm not or forget I'm recording. The panel stays small: holding Ctrl+Alt opens the scene, mark, camera and music shortcuts underneath, with the current scene lit. Mic, camera and music each show on or off at all times.
- **One glance says where I stand.** The panel's edge is red while I'm live or recording, and amber on Privacy, where it also counts how long the break has been.
- **I don't miss my own start.** The last ten seconds of the Starting countdown show large in the middle of my screen, with beeps at 10, 3, 2 and 1, then what to press. Viewers don't see it. It runs only while I'm live or recording.
- **The mic is checked, not just switched on.** Its badge has a level meter that moves even while muted, and the panel warns in amber if I talk with the mic off, if the mic is on but sends nothing, or if it is unplugged. Privacy and Starting mute on purpose, so talking there is fine.
- **It tells me when I've gone quiet.** After 3 minutes on stream without a word that viewers hear, muted or not, the panel reminds me to say what I'm doing, and goes away when I do. Not on Privacy or Starting. Set the time, or turn it off, under Tools > Scripts (`status_badges.lua`).

Recording, mic on:

![Badges with a red edge: stream setup, mic on, camera on, music on, recording, offline, Browser](docs/badges-mic-on.png)

Upright, after Ctrl+Alt+9:

![The same badges stacked in one narrow column](docs/badges-upright.png)

On a break, while holding Ctrl+Alt:

![Badges with an amber edge: stream setup, mic off, camera off, music on, rec off, offline, Privacy 3:12; shortcuts with Privacy lit in amber](docs/badges-mic-off.png)

Only I see them: no scene captures them, and clicks pass through. Under Tools > Scripts, untick **Show them only while I hold Ctrl+Alt** to keep the shortcuts always open, or **Show the scene shortcuts under the badges** to have none.

<details>
<summary><b>The OBS window up close</b></summary>
<br>

<img src="docs/obs-window.png" width="440" alt="OBS with the preview on top, the YouTube control panel and controls on the left, scenes, sources and mixer on the right">

The preview stays on top, so I always see what is going out.

</details>

## Shortcuts

| Keys | Action |
|---|---|
| Ctrl+Alt+1 or 0 | Privacy **and** mute. Coming back does not unmute |
| Ctrl+Alt+2 / 3 / 4 / 5 | Talk / Browser / Terminal / Files |
| Ctrl+Alt+6 | Starting **and** mute |
| Ctrl+Alt+7 | Ending |
| Ctrl+Alt+8 | Move the status panel from the center to the right, then the left, when it covers something. It stays there until the next press |
| Ctrl+Alt+9 | Stack the status panel in one narrow column, or lay it flat again. It stays that way until the next press |
| Ctrl+Alt+M | Mute or unmute |
| Ctrl+Alt+F | Refit the focused window |
| Ctrl+Alt+B | Mark this moment, for chapters and Shorts |
| Ctrl+Alt+J | Show viewers a fun fact; again to take it away |
| Ctrl+Alt+Left / Right | Previous or next music track |
| Ctrl+Alt+Down | Pause or resume the music |
| Ctrl+Alt+End | **Panic:** stop the stream and drop the delayed part viewers haven't seen (streaming profile) |
| Ctrl+Alt+Up | Move the small camera between the bottom and top right (Browser, Terminal and Files). It stays there until the next press |
| F8 | Show or hide the camera |
| F9 | Start or stop recording |

## The choices, and when to change them

| I use | Because | Change it if |
|---|---|---|
| 2560x1440 at 60 fps | Text is captured 1:1 | Your monitor is smaller, or your PC or upload can't keep up |
| Recording in HEVC 4:4:4 (CQP 20); while streaming, a copy of the stream instead | Coloured text stays crisp in the file, and a stream costs one encode, not two | Your editor can't open it, or your GPU can't encode it |
| Streaming in HEVC at 24000 kbps | A screen full of small text needs the bits | Your upload can't hold well above 24 Mbps |
| 30 s stream delay | Time to drop a secret before viewers get it | You want to chat live |
| Window capture with **Client Area** off | With it on, mine was 2 px narrow and the stretch blurred text | Your own test recording looks better with it on |
| MKV, remuxed to MP4 | MKV survives a crash, MP4 is more widely supported | Disk space matters: you get two copies |

YouTube plays 4:2:0, so coloured text looks a bit softer there than in the local file.

### Audio tracks

Recordings have two. Track 1 is what the stream hears: mic and music. Track 2 is the mic alone, for editing tools that look for pauses, such as `pare --audio-track 2`. What they make from track 2 has no music.

### Microphone

A USB condenser mic, spoken into from the side with the volume knob, 10-15 cm away, pop filter on.

Filters, in order: Noise Suppression (NVIDIA Noise Removal, intensity 1), Expander (ratio 2, threshold -45 dB), Compressor (ratio 2, threshold -14 dB, output gain 6 dB), Limiter (-3 dB).

I picked these by ear for this mic and this room. Record a test and listen before trusting them in yours.

RNNoise made my voice sound like I was in a barrel with the balcony door open, and NVIDIA's noise removal sounds more natural. Its room echo removal made my voice thin, so it stays off. It needs an RTX card and NVIDIA's free Audio Effects SDK from the [Broadcast download page](https://www.nvidia.com/en-us/geforce/broadcasting/broadcast-sdk/resources/). Without it the mic comes through unfiltered, so pick RNNoise instead. OBS 30.1.2 finds the SDK through `NVAFX_SDK_DIR`, which `launch.sh` reads from Windows, as WSL may not have it yet.

### Music

A VLC Video Source plays [StreamBeats](https://streambeats.com/genre/synthwave/) synthwave from `D:\Streams\Music`, shuffled and looping, at -18 dB. A Compressor on it listens to the mic (sidechain: ratio 2, threshold -40 dB, attack 50 ms, release 1000 ms) and lowers it about 11 dB while I talk; with the mic muted it stays up. It is set to Monitor and Output, so I hear it too: wear headphones, or the mic picks it up. It needs 64-bit VLC. It sits in the `Shared Microphone` scene, so every scene with the mic has it, and on its own in Privacy, so a break is not silent. Muting the mic leaves the music playing, at full level.

`music_pause.lua` pauses it when both recording and stream have stopped, and resumes it when either starts. Music I pause myself stays paused.

StreamBeats publishes its own [licence](https://streambeats.com/licensing/): read it before using the music. I credit it in every stream description. The files are not in this repo.

Desktop sound isn't captured, so anything played in a browser is silent for viewers.

## Using it yourself

**My hardware:** Windows 10, RTX 3060 Ti, 3440x1440 monitor, Logitech C922, USB condenser mic. The microphone filter needs NVIDIA's Audio Effects SDK. The scripts also expect WSL with Python 3, Chrome, and Windows Terminal with tmux and the `stream-tmux` function above.

| Path | Contents |
|---|---|
| `obs/` | Profiles, scenes, scripts and `global.ini`, laid out like `%APPDATA%\obs-studio` |
| `overlays/` | The pages and pictures the scenes show, all 2560x1440 |
| `overlays.py` | Copies them to `D:\Streams\Overlays` with today's title; `--stream` adds the viewers' badges (`overlays/badges.js`), `--background` redraws the background |
| `recording.sh`, `streaming.sh` | Start OBS |
| `broadcast.py`, `open_broadcast.ps1` | Save broadcast settings and pre-fill the dialog |
| `organize.ps1` | After OBS closes, moves that session's recordings into their own folder |
| `transcript.sh` | Transcribes the newest recording's microphone track with [Parley](https://github.com/gruz0/parley), which it expects in `~/Projects/parley` (set `PARLEY_DIR`) |
| `make_short.py` | Makes a vertical Short from a recording and its transcript: title, camera, captions and mic. `./make_short.py SPEC.json`; the settings are described at the top of the script |
| `set_camera.ps1` | Sets the webcam, and while OBS runs moves White Balance with the daylight; `-WhiteBalance 4500` overrides the choice by the clock at start |
| `open_chrome.ps1` | Opens the stream browser: its own profile, window named `stream-chrome`, with the pages I show most in tabs and animations on |
| `export.py` | Refreshes `obs/` from the live settings |

### Restore

1. Close OBS and **back up your own `%APPDATA%\obs-studio`**. The next step replaces your files, including saved logins.
2. Copy the contents of `obs/` into `%APPDATA%\obs-studio`.
3. Run `python3 overlays.py`. The scenes expect the pages in `D:\Streams\Overlays`.
4. Open OBS and connect your own YouTube account.

### Change these first

They are mine and won't work for you as they are:

- **Script paths** point into `C:/Users/T-800/`. Add the scripts again under Tools > Scripts.
- **Overlay paths** point into `D:/Streams/Overlays/`. Without a `D:` drive, set `OVERLAYS_DIR` and pick the files again in their sources.
- **Music:** download your own into `D:\Streams\Music`, one folder per album, and list the folders in the `Music` source.
- **Talking level:** -20 dB suits my mic, which hisses at about -29. Watch the meter and move it under Tools > Scripts (`status_badges.lua`).
- **Camera and microphone:** select your own devices. The camera values and name are in `set_camera.ps1`.
- **Folders:** OBS is in `D:\Soft\obs-studio` (set `OBS_DIR`), recordings go to `D:\Streams\Recordings` (Settings > Output), thumbnails to `D:\Streams\Thumbnails` (set `THUMBNAIL_DIR`), broadcast settings to `D:\Streams\Broadcasts` (set `STREAM_SETTINGS_DIR`).
- **Screen size:** window size in the `fit_stream_window.lua` settings, badge position (`CentreX`, `Top`) in `status_badges.ps1`, and the camera outline (`CAMERA`) in `status_badges.lua`, which assumes 100% display scaling.
- **Branding:** my name, links and artwork, in `overlays/` and `.claude/skills/stream-prep/`. The links are in `overlays/common.js`.

## Starting OBS

From WSL, with OBS closed:

```sh
./recording.sh                          # profile YouTube 1440p
./streaming.sh                          # profile YouTube Streaming (does not go live)
./streaming.sh '06 - Starting'        # optional: another starting scene
./streaming.sh 'D:\Streams\Broadcasts\<folder>'   # optional: saved broadcast settings
```

`./streaming.sh` also opens the pre-stream checklist and YouTube Studio in Edge, which no scene captures.

Both use the `Founder Live 1440p` scenes and start on `02 - Talk`. They also unmute the mic, which OBS otherwise remembers as muted, except when starting on Privacy or `06 - Starting`: there it is muted. Keep scene names plain ASCII: OBS garbles other characters in its command-line options.

Before going live, set the broadcast's privacy and choose **Vertical stream off** in YouTube Studio.

## Preparing a stream

In [Claude Code](https://claude.com/claude-code), run `/stream-prep`. It drafts the title and description, makes a thumbnail, saves the broadcast settings, writes the Threads and LinkedIn announcements and opens a pre-stream [checklist](.claude/skills/stream-prep/checklist.html) next to YouTube Studio.

Without Claude Code, write the settings yourself and save them with `python3 broadcast.py save draft.json`:

```json
{
  "title": "My stream",
  "description": "What I'm building today.",
  "privacy": "private",
  "category": "Science & Technology",
  "thumbnail": "D:\\Streams\\Thumbnails\\my-stream.png"
}
```

That makes a dated folder in `D:\Streams\Broadcasts`. Start with it and OBS opens **Manage Broadcast** already filled in. The script writes OBS's own "Remember these settings" values, then `open_broadcast.ps1` presses the button, and nothing else.

> [!IMPORTANT]
> For a broadcast that starts now, OBS 30.1.2 forces auto-start on. **Create broadcast and start streaming** goes live once the delay has passed, with no preview step in YouTube Studio.

## How the scripts work

| Script | What it does |
|---|---|
| `fit_stream_window.lua` | Sizes Chrome, Edge, Terminal, File Explorer and Photos when OBS starts, and Explorer and Photos whenever you focus them (Edge 1 px narrower, or Chrome stops drawing underneath it and the stream freezes), then puts OBS to their right and keeps it on screen, as the delay countdown would widen it |
| `scene_switcher.lua` | Follows the focused window. Keep OBS's built-in Automatic Scene Switcher stopped: it would switch away from Privacy, Starting and Ending |
| `claim_hotkeys.lua` | Claims Ctrl+Alt 0-9, number pad, M, F, B, J, End and the four arrows, plus F8 and F9, while OBS is open. If you change shortcuts in OBS, change its list too |
| `music_pause.lua` | Pauses the music once both recording and stream have stopped |
| `stream_log.lua` and `.ps1` | While streaming, write the PC's load, upload and lost frames to a CSV in `D:\Streams\Logs`, one row every 2 s, one file per stream |
| `near_server.lua` and `.ps1` | When a stream starts, make sure Windows answers the YouTube server name with a near address before OBS connects, and log it to `D:\Streams\Logs\server.log`. Needs the stream delay |
| `camera_corner.lua` | Moves the small camera between the bottom and top right corners |
| `fun_facts.lua` | Picks an unticked fact, sends it to the `Fun Fact` browser source (`overlays/fact.html`) on top of every scene, and ticks it |
| `status_badges.lua` and `.ps1` | Draw the badges: setup, mic, camera, recording time, stream state, dropped frames, and, while Ctrl+Alt is held, the scene shortcuts with the current one lit, plus the panic key in the streaming setup. The panel reads the mic level from Windows, before OBS's filters; set what counts as talking under Tools > Scripts. While a stream goes out, it also reminds me to talk after a long quiet. With a delay they count down until viewers see the start and the end. On Browser, Terminal and Files they also outline where the camera covers the window, and on Starting they count down the last ten seconds; untick either under Tools > Scripts. The countdown's length is set twice: in `starting.html` and in `status_badges.lua` |

## Saving changes back

OBS does not read this repo. After changing something in OBS, close it and run:

```sh
python3 export.py
git diff
```

Logins, stream keys and cookies are left out. Scene files are copied as they are, so the export stops when they hold a window title or web address the repo doesn't have yet, or use a file it would newly copy in. Check it for anything private, then run `python3 export.py --allow-new`.

## Follow along

[YouTube](https://www.youtube.com/@AlexKadyrov) · [LinkedIn](https://www.linkedin.com/in/alexanderkadyrov) · [Threads](https://www.threads.com/@alexkadyrovcom) · [X](https://x.com/alexkadyrovcom)

If you know a better way to set something up, open an issue. I'd like to hear it.

## License

[MIT](LICENSE) for the code and settings. The "Mostly Shipping" name, artwork and pictures of it are not included, and the fonts have their own license: see [NOTICE.md](NOTICE.md).
